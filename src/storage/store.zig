const std = @import("std");
const game = @import("game");
const Player = game.Player;
const Assets = game.Assets;
const pb = @import("protocol").pb;
const Store = @This();
const Allocator = std.mem.Allocator;
const Io = std.Io;
const argon2 = std.crypto.pwhash.argon2;
pub const Backups = @import("backups.zig");
pub const Lease = @import("lease.zig");
pub const Upgrade = @import("upgrade.zig");
pub const LoadDiagnostics = game.LoadDiagnostics;

pub const magic = "PYROIS01";
pub const schema_version: u32 = 1;
pub const header_size = @sizeOf(Header);
pub const max_file_bytes: usize = 64 * 1024 * 1024;
const Field = struct { number: u29, xor: u32 = 0 };

const Header = extern struct {
    magic: [8]u8,
    schema_version: u32,
    payload_len: u32,

    comptime {
        std.debug.assert(@sizeOf(Header) == 16);
        std.debug.assert(std.meta.hasUniqueRepresentation(Header));
    }
};

/// Schema 1 fixes Argon2id parameters to owasp_2id (19 MiB, t=2, p=1),
/// a 16-byte salt, 32-byte hash and 32 random bytes encoded as a 64-byte token.
/// Player descriptors are independent of the game wire schema.
pub const Account = struct {
    id: u32 = 0,
    name: []const u8 = "",
    salt: []const u8 = "",
    password_hash: []const u8 = "",
    token: []const u8 = "",
    player: ?Player = null,
    pub const id_field_desc: Field = .{ .number = 1 };
    pub const name_field_desc: Field = .{ .number = 2 };
    pub const salt_field_desc: Field = .{ .number = 3 };
    pub const password_hash_field_desc: Field = .{ .number = 4 };
    pub const token_field_desc: Field = .{ .number = 5 };
    pub const player_field_desc: Field = .{ .number = 6 };
};

/// Stable address until Store.deinit. All account/player allocations belong to
/// this arena. Only the service executor mutates data and marks it dirty.
pub const Record = struct {
    arena: std.heap.ArenaAllocator,
    data: Account,
    dirty: bool,

    pub fn editPlayer(record: *Record) Player.Edit {
        return .{ .player = &record.data.player.?, .allocator = record.arena.allocator(), .needs_save = &record.dirty };
    }
};

gpa: Allocator,
io: Io,
dir: Io.Dir,
assets: *const Assets,
records: std.ArrayList(*Record) = .empty,
next_id: u64 = 1,

pub const uid_watermark = "last-account-uid.v1";

pub const AtomicCommitOptions = struct {
    replace: bool = true,
    sync: bool = false,
};

const transient_retry_delays_ms = [_]u32{ 10, 20, 40, 80 };

pub fn isTransientCommitError(err: anyerror) bool {
    return err == error.AccessDenied or err == error.Unexpected or err == error.FileBusy;
}

/// Retries a Windows rename/link closure up to 4 times (10 -> 20 -> 40 -> 80 ms, <= 150 ms total)
/// on transient antivirus/indexer/sharing-violation errors.
pub fn retryTransientCommit(io: Io, ctx: anytype, comptime op: anytype) !void {
    var attempt: usize = 0;
    while (true) {
        op(ctx) catch |err| {
            if (!isTransientCommitError(err) or attempt >= transient_retry_delays_ms.len) return err;
            io.sleep(Io.Duration.fromMilliseconds(transient_retry_delays_ms[attempt]), .awake) catch {};
            attempt += 1;
            continue;
        };
        return;
    }
}

/// Optionally flushes file data to disk before atomically publishing via `replace` or `link`,
/// retrying transient Windows sharing-violation / access-denied errors with short backoff.
pub fn commitAtomic(io: Io, atomic: *Io.File.Atomic, options: AtomicCommitOptions) !void {
    if (options.sync) try atomic.file.sync(io);
    const Ctx = struct { io: Io, atomic: *Io.File.Atomic, replace: bool };
    try retryTransientCommit(io, Ctx{ .io = io, .atomic = atomic, .replace = options.replace }, struct {
        fn run(c: Ctx) !void {
            if (c.replace) try c.atomic.replace(c.io) else try c.atomic.link(c.io);
        }
    }.run);
}

/// The caller holds the data-directory lease. Persist the maximum allocated UID
/// before unlinking a save, including when that save is the highest remaining UID.
pub fn preserveAllocatedUids(store: *const Store) !void {
    if (store.next_id <= 1) return;
    var bytes: [4]u8 = undefined;
    std.mem.writeInt(u32, &bytes, @intCast(store.next_id - 1), .little);
    var atomic = try store.dir.createFileAtomic(store.io, uid_watermark, .{ .replace = true });
    defer atomic.deinit(store.io);
    try atomic.file.writePositionalAll(store.io, &bytes, 0);
    try commitAtomic(store.io, &atomic, .{ .replace = true, .sync = true });
}

/// dir is borrowed and must allow iteration; it and assets outlive Store.
/// A bad recognized account file fails startup instead of creating defaults.
/// Writable callers hold Lease from before open through their final save.
pub fn open(gpa: Allocator, io: Io, dir: Io.Dir, assets: *const Assets) !Store {
    return openExcept(gpa, io, dir, assets, null, null);
}

pub fn openWithDiagnostics(gpa: Allocator, io: Io, dir: Io.Dir, assets: *const Assets, diag: ?*LoadDiagnostics) !Store {
    return openExcept(gpa, io, dir, assets, null, diag);
}

/// Restore validates/snapshots exactly this target separately. All other files
/// still use the normal strict startup checks; never use this for service start.
pub fn openForRestoreWithDiagnostics(gpa: Allocator, io: Io, dir: Io.Dir, assets: *const Assets, target_id: u32, diag: ?*LoadDiagnostics) !Store {
    return openExcept(gpa, io, dir, assets, target_id, diag);
}

fn openExcept(gpa: Allocator, io: Io, dir: Io.Dir, assets: *const Assets, target_id: ?u32, diag: ?*LoadDiagnostics) !Store {
    var store: Store = .{ .gpa = gpa, .io = io, .dir = dir, .assets = assets };
    errdefer store.deinit();
    var iterator = dir.iterate();
    while (try iterator.next(io)) |entry| {
        if (std.mem.eql(u8, entry.name, uid_watermark)) {
            if (entry.kind != .file) {
                LoadDiagnostics.recordFile(diag, .save_dir, uid_watermark, 0, 0, "watermark is not a regular file", .{});
                return error.InvalidUidWatermark;
            }
            var buffer: [5]u8 = undefined;
            const bytes = dir.readFile(io, uid_watermark, &buffer) catch |err| {
                LoadDiagnostics.recordFile(diag, .save_dir, uid_watermark, 0, 0, "watermark read failed: {t}", .{err});
                return err;
            };
            if (bytes.len != 4) {
                LoadDiagnostics.recordFile(diag, .save_dir, uid_watermark, 0, 0, "watermark size={d}", .{bytes.len});
                return error.InvalidUidWatermark;
            }
            const highest = std.mem.readInt(u32, bytes[0..4], .little);
            if (highest == 0) {
                LoadDiagnostics.recordFile(diag, .save_dir, uid_watermark, 0, 0, "watermark value is zero", .{});
                return error.InvalidUidWatermark;
            }
            store.next_id = @max(store.next_id, @as(u64, highest) + 1);
            continue;
        }
        const id = parseAccountFilename(entry.name) catch |err| {
            LoadDiagnostics.recordFile(diag, .save_dir, entry.name, 0, 0, "invalid account filename", .{});
            return err;
        } orelse continue;
        if (target_id != null and id == target_id.?) continue;
        const record = try readRecordWithDiagnostics(gpa, io, dir, id, assets, diag);
        errdefer destroyRecord(gpa, record);
        for (store.records.items) |existing| {
            if (existing.data.id == record.data.id or std.mem.eql(u8, existing.data.name, record.data.name)) {
                LoadDiagnostics.record(diag, .save_dir, record.data.id, null, null, "duplicate account id or name", .{});
                return error.DuplicateAccount;
            }
        }
        try store.records.append(gpa, record);
        store.next_id = @max(store.next_id, @as(u64, id) + 1);
    }
    return store;
}

pub fn deinit(store: *Store) void {
    for (store.records.items) |record| destroyRecord(store.gpa, record);
    store.records.deinit(store.gpa);
    store.* = undefined;
}

pub fn getById(store: *const Store, id: u32) ?*Record {
    for (store.records.items) |record| if (record.data.id == id) return record;
    return null;
}

pub fn verifyToken(store: *const Store, id: u32, token: []const u8) ?*Record {
    const record = store.getById(id) orelse return null;
    if (token.len != 64) return null;
    return if (std.crypto.timing_safe.eql([64]u8, record.data.token[0..64].*, token[0..64].*)) record else null;
}

pub const Credentials = struct {
    salt: [16]u8,
    password_hash: [32]u8,
    token: [64]u8,
};

pub fn generateToken(io: Io) ![64]u8 {
    var random_token: [32]u8 = undefined;
    try io.randomSecure(&random_token);
    return std.fmt.bytesToHex(random_token, .lower);
}

pub fn deriveCredentials(gpa: Allocator, io: Io, password: []const u8) !Credentials {
    var credentials: Credentials = undefined;
    try io.randomSecure(&credentials.salt);
    credentials.token = try generateToken(io);
    try argon2.kdf(gpa, &credentials.password_hash, password, &credentials.salt, .owasp_2id, .argon2id, io);
    return credentials;
}

pub fn validatePassword(password: []const u8) error{InvalidPassword}!void {
    if (password.len == 0 or std.mem.indexOfScalar(u8, password, 0) != null or !std.unicode.utf8ValidateSlice(password)) {
        return error.InvalidPassword;
    }
}

pub fn createOrLogin(store: *Store, name: []const u8, password: []const u8) !*Record {
    try validateName(name);
    for (store.records.items) |record| {
        if (!std.mem.eql(u8, record.data.name, name)) continue;
        var hash: [32]u8 = undefined;
        defer std.crypto.secureZero(u8, &hash);
        try argon2.kdf(store.gpa, &hash, password, record.data.salt, .owasp_2id, .argon2id, store.io);
        if (!std.crypto.timing_safe.eql([32]u8, hash, record.data.password_hash[0..32].*)) return error.WrongPassword;
        return record;
    }
    try validatePassword(password);
    if (store.next_id > std.math.maxInt(u32)) return error.AccountIdsExhausted;
    try store.records.ensureUnusedCapacity(store.gpa, 1);
    const record = try store.gpa.create(Record);
    record.* = .{ .arena = .init(store.gpa), .data = .{}, .dirty = true };
    errdefer destroyRecord(store.gpa, record);
    const arena = record.arena.allocator();
    var credentials = try deriveCredentials(store.gpa, store.io, password);
    defer std.crypto.secureZero(u8, std.mem.asBytes(&credentials));
    record.data = .{
        .id = @intCast(store.next_id),
        .name = try arena.dupe(u8, name),
        .salt = try arena.dupe(u8, &credentials.salt),
        .password_hash = try arena.dupe(u8, &credentials.password_hash),
        .token = try arena.dupe(u8, &credentials.token),
    };
    try store.saveNew(record);
    store.records.appendAssumeCapacity(record);
    store.next_id += 1;
    return record;
}

pub fn createPresetAccount(store: *Store, name: []const u8, password: []const u8, entries: []const game.Preset.Entry) !*Record {
    try validateName(name);
    try validatePassword(password);
    for (store.records.items) |existing| {
        if (std.mem.eql(u8, existing.data.name, name)) return error.AccountNameConflict;
    }
    if (store.next_id > std.math.maxInt(u32)) return error.AccountIdsExhausted;
    try store.records.ensureUnusedCapacity(store.gpa, 1);
    const record = try store.gpa.create(Record);
    record.* = .{ .arena = .init(store.gpa), .data = .{}, .dirty = true };
    errdefer destroyRecord(store.gpa, record);
    const arena = record.arena.allocator();
    var credentials = try deriveCredentials(store.gpa, store.io, password);
    defer std.crypto.secureZero(u8, std.mem.asBytes(&credentials));
    const id: u32 = @intCast(store.next_id);
    record.data = .{
        .id = id,
        .name = try arena.dupe(u8, name),
        .salt = try arena.dupe(u8, &credentials.salt),
        .password_hash = try arena.dupe(u8, &credentials.password_hash),
        .token = try arena.dupe(u8, &credentials.token),
        .player = try Player.initNew(arena, store.assets, @fromBackingInt(id)),
    };
    try game.Preset.applyGraduation(arena, &record.data.player.?, store.assets, entries);
    try store.saveNew(record);
    store.records.appendAssumeCapacity(record);
    store.next_id += 1;
    return record;
}

/// Account id and PlayerUid deliberately have different types. Creating a
/// player maps the same positive account id into PlayerUid.
/// Existing players receive only missing current default avatars at game login.
/// Failed saves retain both the player and dirty flag, including on a retry.
pub fn ensurePlayer(store: *Store, record: *Record) !*Player {
    if (record.data.player == null) {
        record.data.player = try Player.initNew(record.arena.allocator(), store.assets, @fromBackingInt(@intCast(record.data.id)));
        record.dirty = true;
    } else {
        const player = &record.data.player.?;
        const missing = player.missingDefaultAvatarCount(store.assets);
        if (missing != 0) {
            // Allocate first so an allocation failure cannot leave an extra
            // snapshot on every retry. Owned progress has not changed yet.
            try player.avatars.ensureUnusedCapacity(record.arena.allocator(), missing);
            try Backups.beforeContentUpgrade(store, record);
            _ = try player.addMissingDefaultAvatars(record.arena.allocator(), store.assets);
            record.dirty = true;
        }
    }
    if (record.dirty) try store.save(record);
    return &record.data.player.?;
}

/// Always writes the current object; errors leave it owned, dirty and retryable.
/// Atomic.replace closes the temporary file before renaming over the old file.
/// Does not call `FlushFileBuffers` so coalesced runtime autosaves stay responsive.
pub fn save(store: *Store, record: *Record) !void {
    return store.writeRecord(record, true, false);
}

/// Durable variant for low-frequency critical writes (manual save, admin edit, disconnect, shutdown).
pub fn saveSynced(store: *Store, record: *Record) !void {
    return store.writeRecord(record, true, true);
}

/// Creating or importing an identity must leave any existing account file intact.
pub fn saveNew(store: *Store, record: *Record) !void {
    return store.writeRecord(record, false, true);
}

/// Writes fixed header and payload through an 8 KiB stack-buffered writer so
/// both small Windows writes and vectored POSIX writes coalesce syscalls cleanly.
pub fn writeHeaderAndPayload(io: Io, file: Io.File, header: []const u8, payload: []const u8) Io.File.Writer.Error!void {
    var write_buf: [8192]u8 = undefined;
    var writer = file.writer(io, &write_buf);
    var vecs = [_][]const u8{ header, payload };
    writer.interface.writeVecAll(&vecs) catch |err| switch (err) {
        error.WriteFailed => return writer.err orelse error.Unexpected,
    };
    writer.interface.flush() catch |err| switch (err) {
        error.WriteFailed => return writer.err orelse error.Unexpected,
    };
}

pub fn checkedPayloadLength(len: usize) error{SaveTooLarge}!u32 {
    if (len > max_file_bytes - header_size) return error.SaveTooLarge;
    return @intCast(len);
}

fn writeRecord(store: *Store, record: *Record, replace: bool, sync: bool) !void {
    record.dirty = true;
    const payload = try pb.encodeAlloc(.stable, store.gpa, record.data);
    defer store.gpa.free(payload);
    const length = try checkedPayloadLength(payload.len);
    var header: [header_size]u8 = undefined;
    @memcpy(header[0..8], magic);
    std.mem.writeInt(u32, header[8..12], schema_version, .little);
    std.mem.writeInt(u32, header[12..16], length, .little);
    var filename_buffer: [32]u8 = undefined;
    var atomic = try store.dir.createFileAtomic(store.io, filename(record.data.id, &filename_buffer), .{ .replace = replace });
    defer atomic.deinit(store.io);
    try writeHeaderAndPayload(store.io, atomic.file, &header, payload);
    try commitAtomic(store.io, &atomic, .{ .replace = replace, .sync = sync });
    record.dirty = false;
}

pub fn saveAll(store: *Store) !void {
    for (store.records.items) |record| if (record.dirty) try store.saveSynced(record);
}

pub fn filename(id: u32, buffer: *[32]u8) []const u8 {
    return std.fmt.bufPrint(buffer, "account-{d}.pyrois", .{id}) catch unreachable;
}

pub fn parseAccountFilename(name: []const u8) !?u32 {
    if (!std.mem.startsWith(u8, name, "account-") or !std.mem.endsWith(u8, name, ".pyrois")) return null;
    const id = std.fmt.parseInt(u32, name["account-".len .. name.len - ".pyrois".len], 10) catch return error.InvalidSaveFilename;
    var buffer: [32]u8 = undefined;
    if (id == 0 or !std.mem.eql(u8, name, filename(id, &buffer))) return error.InvalidSaveFilename;
    return id;
}

pub fn validateName(name: []const u8) !void {
    if (name.len > 31) return error.NameTooLong;
    if (name.len == 0 or !std.unicode.utf8ValidateSlice(name)) return error.InvalidAccountName;
    for (name) |b| {
        if (b < 0x20 or b == 0x7f) return error.InvalidAccountName;
    }
}

pub fn destroyRecord(gpa: Allocator, record: *Record) void {
    record.arena.deinit();
    gpa.destroy(record);
}

pub fn readRecord(gpa: Allocator, io: Io, dir: Io.Dir, id: u32, assets: *const Assets) !*Record {
    return readRecordWithDiagnostics(gpa, io, dir, id, assets, null);
}

pub fn readRecordWithDiagnostics(gpa: Allocator, io: Io, dir: Io.Dir, id: u32, assets: *const Assets, diag: ?*LoadDiagnostics) !*Record {
    var filename_buffer: [32]u8 = undefined;
    const name = filename(id, &filename_buffer);
    if (diag) |d| d.setFile(name);
    const bytes = dir.readFileAlloc(io, name, gpa, .limited(max_file_bytes)) catch |err| {
        LoadDiagnostics.record(diag, .save_file, id, null, null, "read failed: {t}", .{err});
        return err;
    };
    defer gpa.free(bytes);
    return decodeRecordWithDiagnostics(gpa, bytes, id, assets, diag);
}

/// Shared save/backup boundary; the returned record owns all decoded fields.
pub fn decodeRecord(gpa: Allocator, bytes: []const u8, expected_id: ?u32, assets: *const Assets) !*Record {
    return decodeRecordWithDiagnostics(gpa, bytes, expected_id, assets, null);
}

pub fn decodeRecordWithDiagnostics(gpa: Allocator, bytes: []const u8, expected_id: ?u32, assets: *const Assets, diag: ?*LoadDiagnostics) !*Record {
    const uid_hint = expected_id;
    if (bytes.len < header_size or !std.mem.eql(u8, bytes[0..8], magic)) {
        LoadDiagnostics.record(diag, .save_header, uid_hint, null, null, "save header magic or size invalid", .{});
        return error.InvalidSaveHeader;
    }
    const found_version = std.mem.readInt(u32, bytes[8..12], .little);
    if (found_version != schema_version) {
        LoadDiagnostics.record(diag, .save_header, uid_hint, null, null, "unsupported schema_version={d}", .{found_version});
        return error.UnsupportedSchemaVersion;
    }
    const declared_len = std.mem.readInt(u32, bytes[12..16], .little);
    if (declared_len != bytes.len - header_size) {
        LoadDiagnostics.record(diag, .save_header, uid_hint, null, null, "declared_len={d} actual={d}", .{ declared_len, bytes.len - header_size });
        return error.InvalidSaveLength;
    }
    const record = try gpa.create(Record);
    record.* = .{ .arena = .init(gpa), .data = .{}, .dirty = false };
    errdefer destroyRecord(gpa, record);
    var reader: Io.Reader = .fixed(bytes[header_size..]);
    record.data = pb.decode(.stable, Account, record.arena.allocator(), &reader) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => {
            LoadDiagnostics.record(diag, .save_payload, uid_hint, null, null, "protobuf decode failed: {t}", .{err});
            return error.InvalidSavePayload;
        },
    };
    try validateAccountData(&record.data, expected_id, assets, diag);
    return record;
}

pub fn validateAccountData(data: *const Account, expected_id: ?u32, assets: *const Assets, diag: ?*LoadDiagnostics) !void {
    const id = data.id;
    if (id == 0 or (expected_id != null and id != expected_id.?)) {
        LoadDiagnostics.record(diag, .save_payload, id, null, null, "account_id mismatch", .{});
        return error.InvalidAccountIdentity;
    }
    validateName(data.name) catch |err| {
        LoadDiagnostics.record(diag, .save_payload, id, null, null, "account_name invalid: {t}", .{err});
        return err;
    };
    if (data.salt.len != 16 or data.password_hash.len != 32 or data.token.len != 64) {
        LoadDiagnostics.record(diag, .save_payload, id, null, null, "auth_fields length invalid", .{});
        return error.InvalidSavedCredentials;
    }
    for (data.token) |byte| if (!std.ascii.isHex(byte)) {
        LoadDiagnostics.record(diag, .save_payload, id, null, null, "auth_fields hex invalid", .{});
        return error.InvalidSavedCredentials;
    };
    if (data.player) |*player| {
        if (@backingInt(player.uid) != id) {
            LoadDiagnostics.record(diag, .player_validate, id, null, null, "player_uid={d} differs from account_id={d}", .{ @backingInt(player.uid), id });
            return error.InvalidPlayerIdentity;
        }
        try player.validateWithDiagnostics(assets, diag);
    }
}

const ZonExport = struct {
    format: []const u8,
    schema_version: u32,
    account_id: u32,
    account_name: []const u8,
    player: ?ZonPlayer = null,
};

const ZonBasicInfo = struct {
    level: u32 = 0,
    avatar_id: u32 = 0,
    control_avatar_id: u32 = 0,
    guise_id: u32 = 0,
    guise_skin_id: u32 = 0,
    wise_skin_id: u32 = 0,
    belle_skin_id: u32 = 0,
};

const ZonEquipmentSlots = struct {
    one: u32 = 0,
    two: u32 = 0,
    three: u32 = 0,
    four: u32 = 0,
    five: u32 = 0,
    six: u32 = 0,
};

const ZonAvatar = struct {
    id: u32 = 0,
    level: u32 = 0,
    exp: u32 = 0,
    rank: u32 = 0,
    talents: u32 = 0,
    mindscape_tabs: u32 = 0,
    favorite: bool = false,
    skills: Player.AvatarSkills = .{},
    skin_id: u32 = 0,
    awake_available: bool = false,
    awake_enabled: bool = false,
    awakening_id: u32 = 0,
    awakening_materials: ?u32 = null,
    show_weapon: u32 = 0,
    weapon_uid: u32 = 0,
    equipment: ZonEquipmentSlots = .{},
    form_id: u32 = 0,
};

const ZonBuddy = struct {
    id: u32 = 0,
    level: u32 = 0,
    exp: u32 = 0,
    rank: u32 = 0,
    star: u32 = 0,
    favorite: bool = false,
    skills: Player.BuddySkills = .{},
};

const ZonWeapon = struct {
    uid: u32 = 0,
    id: u32 = 0,
    level: u32 = 0,
    star: u32 = 0,
    refine: u32 = 0,
};

const ZonEquipment = struct {
    uid: u32 = 0,
    id: u32 = 0,
    level: u32 = 0,
    star: u32 = 0,
    properties: []const Player.Equipment.Property = &.{},
    locked: bool = false,
    trashed: bool = false,
};

const ZonHall = struct {
    section_id: u32 = 0,
    transform_id: []const u8 = "",
    transform: ?Player.Transform = null,
};

const ZonQuickTeam = struct {
    name: []const u8 = "",
    first: u32 = 0,
    second: u32 = 0,
    third: u32 = 0,
    buddy: u32 = 0,
};

const ZonBigScene = struct {
    cur_floor_id: u32 = 0,
    position: Player.IntVec3 = .{},
    rotation: Player.IntVec3 = .{},
    lineup_1: u32 = 0,
    lineup_2: u32 = 0,
    lineup_3: u32 = 0,
    buddy: u32 = 0,
};

const ZonPostGirl = struct {
    show_ids: []const u32 = &.{},
    random_toggle: bool = false,
};

const ZonSystemSettings = struct {
    keyboard: []const Player.KeyBinding = &.{},
    mouse: []const Player.KeyBinding = &.{},
};

const ZonPlayer = struct {
    uid: u32 = 0,
    nickname: []const u8 = "",
    basic: ZonBasicInfo = .{},
    avatars: []const ZonAvatar = &.{},
    buddies: []const ZonBuddy = &.{},
    weapons: []const ZonWeapon = &.{},
    equipment: []const ZonEquipment = &.{},
    hall: ZonHall = .{},
    city_time: Player.CityTime = .{},
    quick_teams: []const ZonQuickTeam = &.{},
    big_scene: ZonBigScene = .{},
    post_girl: ZonPostGirl = .{},
    camera_master_mode: bool = false,
    system_settings: ZonSystemSettings = .{},

    comptime {
        std.debug.assert(@typeInfo(ZonPlayer).@"struct".field_names.len == @typeInfo(Player).@"struct".field_names.len);
        std.debug.assert(@typeInfo(ZonBasicInfo).@"struct".field_names.len == @typeInfo(Player.BasicInfo).@"struct".field_names.len);
        std.debug.assert(@typeInfo(ZonEquipmentSlots).@"struct".field_names.len == @typeInfo(Player.EquipmentSlots).@"struct".field_names.len);
        std.debug.assert(@typeInfo(ZonAvatar).@"struct".field_names.len == @typeInfo(Player.Avatar).@"struct".field_names.len);
        std.debug.assert(@typeInfo(ZonBuddy).@"struct".field_names.len == @typeInfo(Player.Buddy).@"struct".field_names.len);
        std.debug.assert(@typeInfo(ZonWeapon).@"struct".field_names.len == @typeInfo(Player.Weapon).@"struct".field_names.len);
        std.debug.assert(@typeInfo(ZonEquipment).@"struct".field_names.len == @typeInfo(Player.Equipment).@"struct".field_names.len);
        std.debug.assert(@typeInfo(ZonHall).@"struct".field_names.len == @typeInfo(Player.Hall).@"struct".field_names.len);
        std.debug.assert(@typeInfo(ZonQuickTeam).@"struct".field_names.len == @typeInfo(Player.QuickTeam).@"struct".field_names.len);
        std.debug.assert(@typeInfo(ZonBigScene).@"struct".field_names.len == @typeInfo(Player.BigScene).@"struct".field_names.len);
        std.debug.assert(@typeInfo(ZonPostGirl).@"struct".field_names.len == @typeInfo(Player.PostGirl).@"struct".field_names.len);
        std.debug.assert(@typeInfo(ZonSystemSettings).@"struct".field_names.len == @typeInfo(Player.SystemSettings).@"struct".field_names.len);
    }
};

fn cloneZonPlayer(allocator: Allocator, uid: u32, raw: ZonPlayer, diag: ?*LoadDiagnostics) !Player {
    var player: Player = .{
        .uid = @fromBackingInt(uid),
        .nickname = try allocator.dupe(u8, raw.nickname),
        .basic = .{
            .level = raw.basic.level,
            .avatar_id = @fromBackingInt(raw.basic.avatar_id),
            .control_avatar_id = @fromBackingInt(raw.basic.control_avatar_id),
            .guise_id = @fromBackingInt(raw.basic.guise_id),
            .guise_skin_id = @fromBackingInt(raw.basic.guise_skin_id),
            .wise_skin_id = @fromBackingInt(raw.basic.wise_skin_id),
            .belle_skin_id = @fromBackingInt(raw.basic.belle_skin_id),
        },
        .hall = .{
            .section_id = @fromBackingInt(raw.hall.section_id),
            .transform_id = try allocator.dupe(u8, raw.hall.transform_id),
            .transform = raw.hall.transform,
        },
        .city_time = raw.city_time,
        .big_scene = .{
            .cur_floor_id = raw.big_scene.cur_floor_id,
            .position = raw.big_scene.position,
            .rotation = raw.big_scene.rotation,
            .lineup_1 = @fromBackingInt(raw.big_scene.lineup_1),
            .lineup_2 = @fromBackingInt(raw.big_scene.lineup_2),
            .lineup_3 = @fromBackingInt(raw.big_scene.lineup_3),
            .buddy = @fromBackingInt(raw.big_scene.buddy),
        },
        .camera_master_mode = raw.camera_master_mode,
    };

    try player.avatars.ensureTotalCapacity(allocator, raw.avatars.len);
    for (raw.avatars) |av| {
        player.avatars.appendAssumeCapacity(.{
            .id = @fromBackingInt(av.id),
            .level = av.level,
            .exp = av.exp,
            .rank = av.rank,
            .talents = av.talents,
            .mindscape_tabs = av.mindscape_tabs,
            .favorite = av.favorite,
            .skills = av.skills,
            .skin_id = @fromBackingInt(av.skin_id),
            .awake_available = av.awake_available,
            .awake_enabled = av.awake_enabled,
            .awakening_id = @fromBackingInt(av.awakening_id),
            .awakening_materials = av.awakening_materials,
            .show_weapon = av.show_weapon,
            .weapon_uid = @fromBackingInt(av.weapon_uid),
            .equipment = .{
                .one = @fromBackingInt(av.equipment.one),
                .two = @fromBackingInt(av.equipment.two),
                .three = @fromBackingInt(av.equipment.three),
                .four = @fromBackingInt(av.equipment.four),
                .five = @fromBackingInt(av.equipment.five),
                .six = @fromBackingInt(av.equipment.six),
            },
            .form_id = @fromBackingInt(av.form_id),
        });
    }

    try player.buddies.ensureTotalCapacity(allocator, raw.buddies.len);
    for (raw.buddies) |buddy| {
        player.buddies.appendAssumeCapacity(.{
            .id = @fromBackingInt(buddy.id),
            .level = buddy.level,
            .exp = buddy.exp,
            .rank = buddy.rank,
            .star = buddy.star,
            .favorite = buddy.favorite,
            .skills = buddy.skills,
        });
    }

    try player.weapons.ensureTotalCapacity(allocator, raw.weapons.len);
    for (raw.weapons) |item| {
        player.weapons.appendAssumeCapacity(.{
            .uid = @fromBackingInt(item.uid),
            .id = @fromBackingInt(item.id),
            .level = item.level,
            .star = item.star,
            .refine = item.refine,
        });
    }

    try player.equipment.ensureTotalCapacity(allocator, raw.equipment.len);
    for (raw.equipment) |disc| {
        var props: Player.Equipment.Properties = .empty;
        if (disc.properties.len > Player.Equipment.max_properties) {
            LoadDiagnostics.record(diag, .player_validate, uid, disc.id, disc.uid, "equipment property count exceeds {d}", .{Player.Equipment.max_properties});
            return error.InvalidItem;
        }
        for (disc.properties) |prop| props.append(prop) catch unreachable;
        player.equipment.appendAssumeCapacity(.{
            .uid = @fromBackingInt(disc.uid),
            .id = @fromBackingInt(disc.id),
            .level = disc.level,
            .star = disc.star,
            .properties = props,
            .locked = disc.locked,
            .trashed = disc.trashed,
        });
    }

    try player.quick_teams.ensureTotalCapacity(allocator, raw.quick_teams.len);
    for (raw.quick_teams) |team| {
        player.quick_teams.appendAssumeCapacity(.{
            .name = try allocator.dupe(u8, team.name),
            .first = @fromBackingInt(team.first),
            .second = @fromBackingInt(team.second),
            .third = @fromBackingInt(team.third),
            .buddy = @fromBackingInt(team.buddy),
        });
    }

    try player.post_girl.show_ids.appendSlice(allocator, raw.post_girl.show_ids);
    player.post_girl.random_toggle = raw.post_girl.random_toggle;
    try player.system_settings.keyboard.appendSlice(allocator, raw.system_settings.keyboard);
    try player.system_settings.mouse.appendSlice(allocator, raw.system_settings.mouse);
    return player;
}

/// Validates a readable ZON save export and atomically applies its player state
/// to an existing account while preserving stored login credentials and taking
/// a pre-import backup under `backups/`.
pub fn importZon(store: *Store, source: [:0]const u8, target_uid_override: ?u32) !u32 {
    return importZonWithDiagnostics(store, source, target_uid_override, null);
}

pub fn importZonWithDiagnostics(store: *Store, source: [:0]const u8, target_uid_override: ?u32, diag: ?*LoadDiagnostics) !u32 {
    var parse_arena: std.heap.ArenaAllocator = .init(store.gpa);
    defer parse_arena.deinit();
    var zon_diag: std.zon.parse.Diagnostics = undefined;
    const doc = std.zon.parse.fromSlice(ZonExport, .{
        .gpa = store.gpa,
        .arena = parse_arena.allocator(),
        .source = source,
        .diagnostics = &zon_diag,
        .ignore_unknown_fields = false,
    }) catch |err| {
        if (err == error.ParseZon and zon_diag.errors.len != 0) {
            const loc = zon_diag.errors[0].loc;
            LoadDiagnostics.record(diag, .save_payload, target_uid_override, null, null, "ZON import failed line={d} col={d}", .{ loc.line + 1, loc.column + 1 });
        } else {
            LoadDiagnostics.record(diag, .save_payload, target_uid_override, null, null, "ZON import failed: {t}", .{err});
        }
        return err;
    };

    if (!std.mem.eql(u8, doc.format, "Pyrois")) {
        LoadDiagnostics.record(diag, .save_header, target_uid_override orelse doc.account_id, null, null, "unexpected ZON export format", .{});
        return error.InvalidZonExport;
    }
    if (doc.schema_version != schema_version) {
        LoadDiagnostics.record(diag, .save_header, target_uid_override orelse doc.account_id, null, null, "unsupported schema_version={d}", .{doc.schema_version});
        return error.UnsupportedSchemaVersion;
    }

    const uid = target_uid_override orelse doc.account_id;
    if (uid == 0) {
        LoadDiagnostics.record(diag, .save_payload, uid, null, null, "account_id must be positive", .{});
        return error.InvalidAccountIdentity;
    }
    if (target_uid_override == null) {
        if (doc.player) |p| if (p.uid != uid) {
            LoadDiagnostics.record(diag, .player_validate, uid, null, null, "player_uid={d} differs from account_id={d}", .{ p.uid, uid });
            return error.InvalidPlayerIdentity;
        };
    }

    const target_idx = for (store.records.items, 0..) |item, i| {
        if (item.data.id == uid) break i;
    } else {
        LoadDiagnostics.record(diag, .save_file, uid, null, null, "target account not found", .{});
        return error.AccountNotFound;
    };
    const existing = store.records.items[target_idx];

    const staged = try store.gpa.create(Record);
    staged.* = .{ .arena = .init(store.gpa), .data = .{}, .dirty = true };
    errdefer destroyRecord(store.gpa, staged);
    const a = staged.arena.allocator();
    staged.data = .{
        .id = existing.data.id,
        .name = try a.dupe(u8, existing.data.name),
        .salt = try a.dupe(u8, existing.data.salt),
        .password_hash = try a.dupe(u8, existing.data.password_hash),
        .token = try a.dupe(u8, existing.data.token),
        .player = if (doc.player) |raw_player| try cloneZonPlayer(a, uid, raw_player, diag) else null,
    };
    if (staged.data.player) |*player| {
        try player.validateWithDiagnostics(store.assets, diag);
    }

    _ = try Backups.createNamed(store, uid, false, "before-zon-import");
    try store.saveSynced(staged);
    store.records.items[target_idx] = staged;
    destroyRecord(store.gpa, existing);
    return uid;
}

/// Export one atomically committed save. To include pending game progress,
/// save and stop first. Credentials are never passed to the ZON writer.
pub fn exportSaved(io: Io, dir: Io.Dir, id: u32, assets: *const Assets, gpa: Allocator, writer: *Io.Writer) !void {
    return exportSavedWithDiagnostics(io, dir, id, assets, gpa, writer, null);
}

pub fn exportSavedWithDiagnostics(io: Io, dir: Io.Dir, id: u32, assets: *const Assets, gpa: Allocator, writer: *Io.Writer, diag: ?*LoadDiagnostics) !void {
    const record = try readRecordWithDiagnostics(gpa, io, dir, id, assets, diag);
    defer destroyRecord(gpa, record);
    try writer.print(".{{\n    .format = \"Pyrois\",\n    .schema_version = {d},\n    .account_id = {d},\n    .account_name = ", .{ schema_version, record.data.id });
    try std.zon.stringify.serialize(record.data.name, .{}, writer);
    try writer.writeAll(",\n    .player = ");
    try writePlayerZon(writer, record.data.player);
    try writer.writeAll(",\n}\n");
}

// Only the Player model uses this private traversal: open enum IDs become their
// numeric values and ArrayLists become element lists. No capacity/allocator state.
fn writePlayerZon(writer: *Io.Writer, value: anytype) Io.Writer.Error!void {
    const T = @TypeOf(value);
    switch (@typeInfo(T)) {
        .@"enum" => try std.zon.stringify.serialize(@backingInt(value), .{}, writer),
        .optional => if (value) |some| try writePlayerZon(writer, some) else try writer.writeAll("null"),
        .@"struct" => |info| {
            if (@hasDecl(T, "is_bounded_list") and T.is_bounded_list) {
                try writePlayerZon(writer, value.constSlice());
            } else if (@hasField(T, "items") and @hasField(T, "capacity")) {
                try writePlayerZon(writer, value.items);
            } else {
                try writer.writeAll(".{ ");
                inline for (info.field_names) |name| {
                    try writer.writeAll("." ++ name ++ " = ");
                    try writePlayerZon(writer, @field(value, name));
                    try writer.writeAll(", ");
                }
                try writer.writeByte('}');
            }
        },
        .pointer => |pointer| {
            if (pointer.size != .slice) @compileError("unsupported Player pointer");
            if (pointer.child == u8) {
                try std.zon.stringify.serialize(value, .{}, writer);
            } else {
                try writer.writeAll(".{ ");
                for (value) |item| {
                    try writePlayerZon(writer, item);
                    try writer.writeAll(", ");
                }
                try writer.writeByte('}');
            }
        },
        .int, .float, .bool => try std.zon.stringify.serialize(value, .{}, writer),
        else => @compileError("unsupported Player field"),
    }
}
