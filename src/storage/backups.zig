const std = @import("std");
const Store = @import("store.zig");
const game = @import("game");
const pb = @import("protocol").pb;
const Io = std.Io;
const Allocator = std.mem.Allocator;
const Sha256 = std.crypto.hash.sha2.Sha256;

pub const magic = "PYBACK01";
pub const version: u32 = 1;
pub const header_size = @sizeOf(Header);
pub const extension = ".pbackup";
// Cap individual account backup packages at Store.max_file_bytes + backup header.
pub const max_size: usize = Store.max_file_bytes + header_size;

const Header = extern struct {
    magic: [8]u8,
    version: u32,
    // Offsets 12 and 20 are 4-byte aligned in the v1 header; keep unaligned u64 layout explicit.
    payload_len: u64 align(1),
    created_ms: u64 align(1),
    sha256: [32]u8,

    comptime {
        std.debug.assert(@sizeOf(Header) == 60);
        std.debug.assert(std.meta.hasUniqueRepresentation(Header));
    }
};

pub const Summary = struct {
    uid: u32,
    name: [32:0]u8 = @splat(0),
    has_player: bool,
    avatars: usize = 0,
    buddies: usize = 0,
    weapons: usize = 0,
    discs: usize = 0,
    teams: usize = 0,
    created_ms: u64 = 0,
};

pub const Package = struct {
    bytes: []u8,
    record: *Store.Record,
    summary: Summary,

    pub fn deinit(package: *Package, allocator: Allocator) void {
        Store.destroyRecord(allocator, package.record);
        allocator.free(package.bytes);
        package.* = undefined;
    }
};

pub const Entry = struct {
    filename: []const u8,
    summary: ?Summary,
    failure: ?anyerror,
    diagnostic_buf: [160]u8 = @splat(0),
    diagnostic_len: u8 = 0,

    pub fn diagnostic(self: *const Entry) []const u8 {
        return self.diagnostic_buf[0..self.diagnostic_len];
    }
};
pub const Listing = struct {
    arena: std.heap.ArenaAllocator,
    entries: []const Entry,
    pub fn deinit(listing: *Listing) void {
        listing.arena.deinit();
        listing.* = undefined;
    }
};

pub fn summarize(record: *const Store.Record) Summary {
    var summary: Summary = .{ .uid = record.data.id, .has_player = record.data.player != null };
    @memcpy(summary.name[0..record.data.name.len], record.data.name);
    if (record.data.player) |player| {
        summary.avatars = player.avatars.items.len;
        summary.buddies = player.buddies.items.len;
        summary.weapons = player.weapons.items.len;
        summary.discs = player.equipment.items.len;
        summary.teams = player.quick_teams.items.len;
    }
    return summary;
}

/// Validates package header and payload without modifying directories or saves.
pub fn load(allocator: Allocator, io: Io, dir: Io.Dir, path: []const u8, assets: *const game.Assets) !Package {
    return loadWithDiagnostics(allocator, io, dir, path, assets, null);
}

pub fn loadWithDiagnostics(allocator: Allocator, io: Io, dir: Io.Dir, path: []const u8, assets: *const game.Assets, diag: ?*game.LoadDiagnostics) !Package {
    if (diag) |d| d.setFile(path);
    const bytes = dir.readFileAlloc(io, path, allocator, .limited(max_size)) catch |err| {
        game.LoadDiagnostics.record(diag, .backup_package, null, null, null, "read failed: {t}", .{err});
        return err;
    };
    errdefer allocator.free(bytes);
    if (bytes.len < header_size or !std.mem.eql(u8, bytes[0..8], magic)) {
        game.LoadDiagnostics.record(diag, .backup_package, null, null, null, "backup header magic or size invalid", .{});
        return error.InvalidBackupHeader;
    }
    const pkg_version = std.mem.readInt(u32, bytes[8..12], .little);
    if (pkg_version != version) {
        game.LoadDiagnostics.record(diag, .backup_package, null, null, null, "unsupported backup version={d}", .{pkg_version});
        return error.UnsupportedBackupVersion;
    }
    const declared_len = std.mem.readInt(u64, bytes[12..20], .little);
    if (declared_len != bytes.len - header_size) {
        game.LoadDiagnostics.record(diag, .backup_package, null, null, null, "backup length mismatch", .{});
        return error.InvalidBackupLength;
    }
    var digest: [32]u8 = undefined;
    Sha256.hash(bytes[header_size..], &digest, .{});
    if (!std.mem.eql(u8, &digest, bytes[28..60])) {
        game.LoadDiagnostics.record(diag, .backup_package, null, null, null, "backup sha256 mismatch", .{});
        return error.BackupHashMismatch;
    }
    const record = try Store.decodeRecordWithDiagnostics(allocator, bytes[header_size..], null, assets, diag);
    var summary = summarize(record);
    summary.created_ms = std.mem.readInt(u64, bytes[20..28], .little);
    return .{ .bytes = bytes, .record = record, .summary = summary };
}

pub fn list(allocator: Allocator, io: Io, dir: Io.Dir, assets: *const game.Assets) !Listing {
    var arena: std.heap.ArenaAllocator = .init(allocator);
    errdefer arena.deinit();
    const a = arena.allocator();
    var entries: std.ArrayList(Entry) = .empty;
    var iterator = dir.iterate();
    while (try iterator.next(io)) |entry| {
        if (entry.kind != .file or !std.mem.endsWith(u8, entry.name, extension)) continue;
        const name = try a.dupe(u8, entry.name);
        var diag: game.LoadDiagnostics = .{};
        var package = loadWithDiagnostics(allocator, io, dir, entry.name, assets, &diag) catch |err| {
            if (err == error.OutOfMemory or err == error.Canceled) return err;
            var item: Entry = .{ .filename = name, .summary = null, .failure = err };
            var sum_buf: [160]u8 = undefined;
            const summary_text = diag.formatSummary(&sum_buf);
            @memcpy(item.diagnostic_buf[0..summary_text.len], summary_text);
            item.diagnostic_len = @intCast(summary_text.len);
            try entries.append(a, item);
            continue;
        };
        defer package.deinit(allocator);
        try entries.append(a, .{ .filename = name, .summary = package.summary, .failure = null });
    }
    std.mem.sort(Entry, entries.items, {}, struct {
        fn less(_: void, left: Entry, right: Entry) bool {
            return std.mem.order(u8, left.filename, right.filename) == .gt;
        }
    }.less);
    return .{ .arena = arena, .entries = entries.items };
}

pub fn deleteBackupFile(io: Io, backups_dir: Io.Dir, filename: []const u8) !void {
    if (filename.len == 0 or !std.mem.endsWith(u8, filename, extension)) return error.InvalidBackupPath;
    if (std.mem.indexOfAny(u8, filename, "/\\\x00") != null or std.mem.indexOf(u8, filename, "..") != null) return error.InvalidBackupPath;
    try backups_dir.deleteFile(io, filename);
}

const Publish = enum { create, replace, protect_deletion };

fn writePayload(io: Io, destination: Io.Dir, path: []const u8, payload: []const u8, publish: Publish) !void {
    var header: [header_size]u8 = undefined;
    @memcpy(header[0..8], magic);
    std.mem.writeInt(u32, header[8..12], version, .little);
    std.mem.writeInt(u64, header[12..20], payload.len, .little);
    const ms: u64 = @intCast(@max(0, @divTrunc(Io.Timestamp.now(io, .real).nanoseconds, std.time.ns_per_ms)));
    std.mem.writeInt(u64, header[20..28], ms, .little);
    Sha256.hash(payload, header[28..60], .{});
    var atomic = try destination.createFileAtomic(io, path, .{ .replace = publish == .replace });
    defer atomic.deinit(io);
    try Store.writeHeaderAndPayload(io, atomic.file, &header, payload);
    try Store.commitAtomic(io, &atomic, .{ .replace = publish == .replace, .sync = true });
}

pub fn sanitizeLabel(raw: []const u8, out: *[64]u8) []const u8 {
    const trimmed = std.mem.trim(u8, raw, " \t\r\n");
    if (trimmed.len == 0 or !std.unicode.utf8ValidateSlice(trimmed)) return "";
    var view = std.unicode.Utf8View.initUnchecked(trimmed);
    var it = view.iterator();
    var len: usize = 0;
    while (it.nextCodepointSlice()) |cp| {
        if (cp.len == 1) {
            var c = cp[0];
            if (c < 0x20 or c == 0x7f or std.mem.indexOfScalar(u8, "\\/:*?\"<>|", c) != null) c = '_';
            if (c == '.' and len > 0 and out[len - 1] == '.') c = '_';
            if (len + 1 > out.len) break;
            out[len] = c;
            len += 1;
        } else {
            if (len + cp.len > out.len) break;
            @memcpy(out[len..][0..cp.len], cp);
            len += cp.len;
        }
    }
    return std.mem.trim(u8, out[0..len], " .");
}

pub fn extractLabel(filename: []const u8) ?[]const u8 {
    if (!std.mem.startsWith(u8, filename, "backup-") or !std.mem.endsWith(u8, filename, extension)) return null;
    const stem = filename[0 .. filename.len - extension.len];
    const sep = std.mem.indexOf(u8, stem, "--") orelse return null;
    const label = stem[sep + 2 ..];
    return if (label.len == 0) null else label;
}

fn uniqueName(io: Io, prefix: []const u8, id: u32, suffix: []const u8, buffer: []u8) ![]const u8 {
    var random: [8]u8 = undefined;
    try io.randomSecure(&random);
    const ms: u64 = @intCast(@max(0, @divTrunc(Io.Timestamp.now(io, .real).nanoseconds, std.time.ns_per_ms)));
    return std.fmt.bufPrint(buffer, "{s}-{d}-{d}-{s}{s}", .{ prefix, id, ms, std.fmt.bytesToHex(random, .lower), suffix });
}

/// The service executor or stopped caller already holds the data directory Lease.
/// Commit pending changes, then back up the exact validated file. Clean saves
/// may contain unknown fields that a round trip through Account would discard.
pub fn create(store: *Store, uid: ?u32, current: bool) !usize {
    return createNamed(store, uid, current, "");
}

pub fn createNamed(store: *Store, uid: ?u32, current: bool, raw_label: []const u8) !usize {
    if (uid) |id| if (store.getById(id) == null) return error.AccountNotFound;
    var dir = try store.dir.createDirPathOpen(store.io, "backups", .{});
    defer dir.close(store.io);
    var label_buf: [64]u8 = undefined;
    const label = if (current) "" else sanitizeLabel(raw_label, &label_buf);
    var count: usize = 0;
    for (store.records.items) |record| {
        if (uid != null and uid.? != record.data.id) continue;
        if (record.dirty) try store.save(record);
        const original = try readCommitted(store, record);
        defer store.gpa.free(original);
        var name_buffer: [256]u8 = undefined;
        const name = if (current)
            try std.fmt.bufPrint(&name_buffer, "current-{d}.pbackup", .{record.data.id})
        else if (label.len != 0) blk: {
            var suffix_buf: [80]u8 = undefined;
            const labelled = try std.fmt.bufPrint(&suffix_buf, "--{s}{s}", .{ label, extension });
            break :blk try uniqueName(store.io, "backup", record.data.id, labelled, &name_buffer);
        } else try uniqueName(store.io, "backup", record.data.id, extension, &name_buffer);
        try writePayload(store.io, dir, name, original, if (current) .replace else .create);
        count += 1;
    }
    return count;
}

fn readCommitted(store: *Store, record: *const Store.Record) ![]u8 {
    var filename_buffer: [32]u8 = undefined;
    const original = try store.dir.readFileAlloc(store.io, Store.filename(record.data.id, &filename_buffer), store.gpa, .limited(max_size - header_size));
    errdefer store.gpa.free(original);
    const expected = try pb.encodeAlloc(.stable, store.gpa, record.data);
    defer store.gpa.free(expected);
    // Fast path for normal saves without unknown fields: verify exact header and payload match,
    // then run the identical account/player validation without re-decoding and re-encoding.
    if (original.len >= Store.header_size and
        std.mem.eql(u8, original[0..8], Store.magic) and
        std.mem.readInt(u32, original[8..12], .little) == Store.schema_version and
        std.mem.readInt(u32, original[12..16], .little) == original.len - Store.header_size and
        std.mem.eql(u8, original[Store.header_size..], expected))
    {
        try Store.validateAccountData(&record.data, record.data.id, store.assets, null);
        return original;
    }
    const verified = try Store.decodeRecord(store.gpa, original, record.data.id, store.assets);
    defer Store.destroyRecord(store.gpa, verified);
    // Compare known account fields; the package below preserves the original wire bytes.
    const saved = try pb.encodeAlloc(.stable, store.gpa, verified.data);
    defer store.gpa.free(saved);
    if (!std.mem.eql(u8, saved, expected)) return error.BackupSourceChanged;
    return original;
}

/// The caller holds the directory Lease and has not appended any avatars.
pub fn beforeContentUpgrade(store: *Store, record: *const Store.Record) !void {
    const original = readCommitted(store, record) catch |err| switch (err) {
        error.FileNotFound => return error.ContentUpgradeSourceMissing,
        error.BackupSourceChanged => return error.ContentUpgradeSourceChanged,
        else => return err,
    };
    defer store.gpa.free(original);
    var directory = try store.dir.createDirPathOpen(store.io, "backups", .{});
    defer directory.close(store.io);
    var name_buffer: [128]u8 = undefined;
    const name = try uniqueName(store.io, "before-content", record.data.id, extension, &name_buffer);
    try writePayload(store.io, directory, name, original, .create);
}

pub const Deletion = struct {
    account: Summary,
    fingerprint: [32]u8,
};

pub fn inspectDeletion(a: Allocator, io: Io, dir: Io.Dir, assets: *const game.Assets, row: Summary) !Deletion {
    var filename_buffer: [32]u8 = undefined;
    const bytes = try dir.readFileAlloc(io, Store.filename(row.uid, &filename_buffer), a, .limited(max_size - header_size));
    defer a.free(bytes);
    const record = try Store.decodeRecord(a, bytes, row.uid, assets);
    defer Store.destroyRecord(a, record);
    const account = summarize(record);
    if (!std.mem.eql(u8, &account.name, &row.name)) return error.AccountUidConflict;
    var fingerprint: [32]u8 = undefined;
    Sha256.hash(bytes, &fingerprint, .{});
    return .{ .account = account, .fingerprint = fingerprint };
}

/// Requires the data-directory lease. Once published, a safety package survives
/// every later failure; its name is available even if the account stays live.
pub fn deleteAccount(store: *Store, selection: Deletion, safety_name: *[128:0]u8) !void {
    safety_name[0] = 0;
    const id = selection.account.uid;
    const index = for (store.records.items, 0..) |record, i| {
        if (record.data.id == id) break i;
    } else return error.AccountNotFound;
    const record = store.records.items[index];
    const original = try readCommitted(store, record);
    defer store.gpa.free(original);
    var digest: [32]u8 = undefined;
    Sha256.hash(original, &digest, .{});
    if (!std.mem.eql(u8, &digest, &selection.fingerprint)) return error.AccountChangedPreviewAgain;
    const directory = try store.dir.createDirPathOpen(store.io, "backups", .{});
    defer directory.close(store.io);
    var name_buffer: [128]u8 = undefined;
    const name = try uniqueName(store.io, "before-delete", id, extension, &name_buffer);
    try writePayload(store.io, directory, name, original, .protect_deletion);
    @memcpy(safety_name[0..name.len], name);
    safety_name[name.len] = 0;
    try store.preserveAllocatedUids();
    var filename_buffer: [32]u8 = undefined;
    const filename = Store.filename(id, &filename_buffer);
    const current = try store.dir.readFileAlloc(store.io, filename, store.gpa, .limited(max_size - header_size));
    defer store.gpa.free(current);
    if (!std.mem.eql(u8, original, current)) return error.AccountChangedPreviewAgain;
    try store.dir.deleteFile(store.io, filename);
    Store.destroyRecord(store.gpa, store.records.swapRemove(index));
}

/// Export never silently overwrites an existing user-selected file.
pub fn exportBytes(io: Io, destination: Io.Dir, path: []const u8, bytes: []const u8) !void {
    if (path.len == 0) return error.InvalidPath;
    var abs_dir: ?Io.Dir = null;
    defer if (abs_dir) |*d| d.close(io);
    var target_dir = destination;
    var target_name = path;
    if (std.fs.path.isAbsolute(path)) {
        const parent = std.fs.path.dirname(path) orelse return error.InvalidPath;
        const base = std.fs.path.basename(path);
        if (base.len == 0) return error.InvalidPath;
        abs_dir = try Io.Dir.openDirAbsolute(io, parent, .{});
        target_dir = abs_dir.?;
        target_name = base;
    }
    var atomic = try target_dir.createFileAtomic(io, target_name, .{ .replace = false });
    defer atomic.deinit(io);
    try atomic.file.writePositionalAll(io, bytes, 0);
    try Store.commitAtomic(io, &atomic, .{ .replace = false, .sync = true });
}

/// Export never silently overwrites an existing user-selected file.
pub fn exportPackage(io: Io, destination: Io.Dir, path: []const u8, package: *const Package) !void {
    return exportBytes(io, destination, path, package.bytes);
}

pub const Preview = struct {
    summary: Summary,
    replaces_existing: bool,
    target_damaged: ?anyerror = null,
};

/// One read-only restore inspection. It owns the old raw bytes even when they
/// cannot be decoded. Unrelated accounts must all pass the usual Store checks.
pub const Target = struct {
    store: Store,
    uid: u32,
    original: ?[]u8 = null,
    damaged: ?anyerror = null,

    pub fn open(allocator: Allocator, io: Io, dir: Io.Dir, assets: *const game.Assets, package: *const Package) !Target {
        return openWithDiagnostics(allocator, io, dir, assets, package, null);
    }

    pub fn openWithDiagnostics(allocator: Allocator, io: Io, dir: Io.Dir, assets: *const game.Assets, package: *const Package, diag: ?*game.LoadDiagnostics) !Target {
        var target: Target = .{
            .store = try Store.openForRestoreWithDiagnostics(allocator, io, dir, assets, package.record.data.id, diag),
            .uid = package.record.data.id,
        };
        errdefer target.deinit();
        try checkIdentity(&target.store, package);
        var name: [32]u8 = undefined;
        target.original = dir.readFileAlloc(io, Store.filename(target.uid, &name), allocator, .limited(max_size - header_size)) catch |err| switch (err) {
            error.FileNotFound => return target,
            else => return err,
        };
        // A valid but different identity is a conflict, not a corrupt target.
        const record = Store.decodeRecordWithDiagnostics(allocator, target.original.?, null, assets, diag) catch |err| {
            if (err == error.OutOfMemory or err == error.UnsupportedSchemaVersion) return err;
            target.damaged = err;
            return target;
        };
        errdefer Store.destroyRecord(allocator, record);
        if (record.data.id != target.uid or !std.mem.eql(u8, record.data.name, package.record.data.name)) return error.AccountUidConflict;
        try target.store.records.append(allocator, record);
        return target;
    }

    pub fn deinit(target: *Target) void {
        if (target.original) |bytes| target.store.gpa.free(bytes);
        target.store.deinit();
        target.* = undefined;
    }

    pub fn preview(target: *const Target, package: *const Package) !Preview {
        if (target.uid != package.record.data.id) return error.AccountUidConflict;
        // A package can outlive the selected assets directory. The account
        // structure is already decoded, but template compatibility is current.
        if (package.record.data.player) |*player| try player.validate(target.store.assets);
        try checkIdentity(&target.store, package);
        return .{ .summary = package.summary, .replaces_existing = target.original != null, .target_damaged = target.damaged };
    }
};

/// A UID is not a rename/remap instruction. Both name and UID must agree with
/// any target; otherwise a different account could be overwritten accidentally.
fn checkIdentity(store: *const Store, package: *const Package) !void {
    const incoming = package.record.data;
    for (store.records.items) |record| {
        const same_id = record.data.id == incoming.id;
        const same_name = std.mem.eql(u8, record.data.name, incoming.name);
        if (same_id != same_name) return if (same_id) error.AccountUidConflict else error.AccountNameConflict;
    }
}

pub const RestoreOptions = struct { restore_credentials: bool = false };
pub const RestoreResult = struct {
    safety_name: [128:0]u8 = @splat(0),
    safety_raw: bool = false,
};

/// Restores a validated backup package into `data_dir` while the storage lease is held.
/// Account credentials stay intact unless `restore_credentials` is explicitly requested.
pub fn restore(target: *Target, package: *const Package, options: RestoreOptions, result: *RestoreResult) !void {
    result.* = .{};
    const inspection = try target.preview(package);
    if (target.damaged != null and !options.restore_credentials) return error.DamagedTargetRequiresPackageCredentials;
    const store = &target.store;
    const incoming = package.record;
    var data = incoming.data;
    if (target.original) |original| {
        var directory = try store.dir.createDirPathOpen(store.io, "backups", .{});
        defer directory.close(store.io);
        var name_buffer: [128]u8 = undefined;
        const safety_name = try uniqueName(store.io, "before-restore", data.id, if (target.damaged != null) ".pyrois.raw" else extension, &name_buffer);
        // Snapshot the committed old bytes before attempting the replacement.
        if (target.damaged != null) {
            var atomic = try directory.createFileAtomic(store.io, safety_name, .{});
            defer atomic.deinit(store.io);
            try atomic.file.writePositionalAll(store.io, original, 0);
            try Store.commitAtomic(store.io, &atomic, .{ .replace = false, .sync = true });
            result.safety_raw = true;
        } else try writePayload(store.io, directory, safety_name, original, .create);
        @memcpy(result.safety_name[0..safety_name.len], safety_name);
    }
    if (!options.restore_credentials) if (store.getById(data.id)) |existing| {
        data.salt = existing.data.salt;
        data.password_hash = existing.data.password_hash;
        data.token = existing.data.token;
    };
    // saveSynced() is the single canonical durable serializer and atomic replacement path.
    var borrowed: Store.Record = .{ .arena = undefined, .data = data, .dirty = true };
    if (inspection.replaces_existing) try store.saveSynced(&borrowed) else try store.saveNew(&borrowed);
}

pub const ImportAsNewOptions = struct {
    /// Null keeps the package's original account name.
    name: ?[]const u8 = null,
    /// Null keeps the package's original salt/password hash (rotating the session token).
    /// Non-null derives fresh Argon2id credentials for this password.
    password: ?[]const u8 = null,
};

pub const ImportAsNewPreview = struct {
    next_uid: u32,
    package_name_conflict: bool,
};

pub const ImportAsNewResult = struct {
    uid: u32,
    name: [32:0]u8 = @splat(0),
    used_custom_password: bool = false,
};

/// Inspects whether `package` can be imported into `dir` as a newly allocated UID
/// while keeping strict directory validation intact.
pub fn previewImportAsNew(allocator: Allocator, io: Io, dir: Io.Dir, assets: *const game.Assets, package: *const Package) !ImportAsNewPreview {
    if (package.record.data.player) |*player| try player.validate(assets);
    var store = try Store.open(allocator, io, dir, assets);
    defer store.deinit();
    if (store.next_id > std.math.maxInt(u32)) return error.AccountIdsExhausted;
    var package_name_conflict = false;
    for (store.records.items) |record| {
        if (std.mem.eql(u8, record.data.name, package.record.data.name)) {
            package_name_conflict = true;
            break;
        }
    }
    return .{
        .next_uid = @intCast(store.next_id),
        .package_name_conflict = package_name_conflict,
    };
}

/// Imports `package` as a brand-new account under `Store.next_id`, remapping
/// `Account.id` and `Player.uid` without overwriting any existing save.
/// The caller holds the data-directory Lease.
pub fn importAsNew(store: *Store, package: *const Package, options: ImportAsNewOptions) !ImportAsNewResult {
    if (package.record.data.player) |*player| try player.validate(store.assets);
    const target_name = options.name orelse package.record.data.name;
    try Store.validateName(target_name);
    for (store.records.items) |existing| {
        if (std.mem.eql(u8, existing.data.name, target_name)) return error.AccountNameConflict;
    }
    if (options.password) |password| {
        if (password.len == 0 or std.mem.indexOfScalar(u8, password, 0) != null or !std.unicode.utf8ValidateSlice(password)) {
            return error.InvalidPassword;
        }
    }
    if (store.next_id > std.math.maxInt(u32)) return error.AccountIdsExhausted;
    const new_uid: u32 = @intCast(store.next_id);

    var data = package.record.data;
    data.id = new_uid;
    data.name = target_name;
    if (data.player) |*player| player.uid = @fromBackingInt(new_uid);

    var derived: Store.Credentials = undefined;
    defer std.crypto.secureZero(u8, std.mem.asBytes(&derived));
    var rotated_token: [64]u8 = undefined;
    defer std.crypto.secureZero(u8, &rotated_token);
    if (options.password) |password| {
        derived = try Store.deriveCredentials(store.gpa, store.io, password);
        data.salt = &derived.salt;
        data.password_hash = &derived.password_hash;
        data.token = &derived.token;
    } else {
        rotated_token = try Store.generateToken(store.io);
        data.token = &rotated_token;
    }

    try store.records.ensureUnusedCapacity(store.gpa, 1);
    const encoded = try pb.encodeAlloc(.stable, store.gpa, data);
    defer store.gpa.free(encoded);
    const record = try store.gpa.create(Store.Record);
    record.* = .{ .arena = .init(store.gpa), .data = .{}, .dirty = true };
    errdefer Store.destroyRecord(store.gpa, record);
    var reader: Io.Reader = .fixed(encoded);
    record.data = try pb.decode(.stable, Store.Account, record.arena.allocator(), &reader);

    try store.saveNew(record);
    store.records.appendAssumeCapacity(record);
    store.next_id += 1;

    var result: ImportAsNewResult = .{
        .uid = new_uid,
        .used_custom_password = options.password != null,
    };
    @memcpy(result.name[0..target_name.len], target_name);
    return result;
}
