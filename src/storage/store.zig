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

pub const magic = "PYROIS01";
pub const schema_version: u32 = 1;
pub const header_size = 16;
pub const max_file_bytes: usize = 64 * 1024 * 1024;
const Field = struct { number: u29, xor: u32 = 0 };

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

/// The caller holds the data-directory lease. Persist the maximum allocated UID
/// before unlinking a save, including when that save is the highest remaining UID.
pub fn preserveAllocatedUids(store: *const Store) !void {
    var bytes: [4]u8 = undefined;
    std.mem.writeInt(u32, &bytes, @intCast(store.next_id - 1), .little);
    var atomic = try store.dir.createFileAtomic(store.io, uid_watermark, .{ .replace = true });
    defer atomic.deinit(store.io);
    try atomic.file.writePositionalAll(store.io, &bytes, 0);
    try atomic.file.sync(store.io);
    try atomic.replace(store.io);
}

/// dir is borrowed and must allow iteration; it and assets outlive Store.
/// A bad recognized account file fails startup instead of creating defaults.
/// Writable callers hold Lease from before open through their final save.
pub fn open(gpa: Allocator, io: Io, dir: Io.Dir, assets: *const Assets) !Store {
    return openExcept(gpa, io, dir, assets, null);
}

/// Restore validates/snapshots exactly this target separately. All other files
/// still use the normal strict startup checks; never use this for service start.
pub fn openForRestore(gpa: Allocator, io: Io, dir: Io.Dir, assets: *const Assets, target_id: u32) !Store {
    return openExcept(gpa, io, dir, assets, target_id);
}

fn openExcept(gpa: Allocator, io: Io, dir: Io.Dir, assets: *const Assets, target_id: ?u32) !Store {
    var store: Store = .{ .gpa = gpa, .io = io, .dir = dir, .assets = assets };
    errdefer store.deinit();
    var iterator = dir.iterate();
    while (try iterator.next(io)) |entry| {
        if (std.mem.eql(u8, entry.name, uid_watermark)) {
            if (entry.kind != .file) return error.InvalidUidWatermark;
            var buffer: [5]u8 = undefined;
            const bytes = try dir.readFile(io, uid_watermark, &buffer);
            if (bytes.len != 4) return error.InvalidUidWatermark;
            const highest = std.mem.readInt(u32, bytes[0..4], .little);
            if (highest == 0) return error.InvalidUidWatermark;
            store.next_id = @max(store.next_id, @as(u64, highest) + 1);
            continue;
        }
        const id = try parseAccountFilename(entry.name) orelse continue;
        if (target_id != null and id == target_id.?) continue;
        const record = try readRecord(gpa, io, dir, id, assets);
        errdefer destroyRecord(gpa, record);
        for (store.records.items) |existing| {
            if (existing.data.id == record.data.id or std.mem.eql(u8, existing.data.name, record.data.name)) return error.DuplicateAccount;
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

pub fn createOrLogin(store: *Store, name: []const u8, password: []const u8) !*Record {
    try validateName(name);
    for (store.records.items) |record| {
        if (!std.mem.eql(u8, record.data.name, name)) continue;
        var hash: [32]u8 = undefined;
        try argon2.kdf(store.gpa, &hash, password, record.data.salt, .owasp_2id, .argon2id, store.io);
        if (!std.crypto.timing_safe.eql([32]u8, hash, record.data.password_hash[0..32].*)) return error.WrongPassword;
        return record;
    }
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
pub fn save(store: *Store, record: *Record) !void {
    return store.writeRecord(record, true);
}

/// Creating or importing an identity must leave any existing account file intact.
pub fn saveNew(store: *Store, record: *Record) !void {
    return store.writeRecord(record, false);
}

fn writeRecord(store: *Store, record: *Record, replace: bool) !void {
    record.dirty = true;
    const payload = try pb.encodeAlloc(.stable, store.gpa, record.data);
    defer store.gpa.free(payload);
    const length = std.math.cast(u32, payload.len) orelse return error.SaveTooLarge;
    var header: [header_size]u8 = undefined;
    @memcpy(header[0..8], magic);
    std.mem.writeInt(u32, header[8..12], schema_version, .little);
    std.mem.writeInt(u32, header[12..16], length, .little);
    var filename_buffer: [32]u8 = undefined;
    var atomic = try store.dir.createFileAtomic(store.io, filename(record.data.id, &filename_buffer), .{ .replace = replace });
    defer atomic.deinit(store.io);
    try atomic.file.writePositionalAll(store.io, &header, 0);
    try atomic.file.writePositionalAll(store.io, payload, header_size);
    if (replace) try atomic.replace(store.io) else try atomic.link(store.io);
    record.dirty = false;
}

pub fn saveAll(store: *Store) !void {
    for (store.records.items) |record| if (record.dirty) try store.save(record);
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
}

pub fn destroyRecord(gpa: Allocator, record: *Record) void {
    record.arena.deinit();
    gpa.destroy(record);
}

pub fn readRecord(gpa: Allocator, io: Io, dir: Io.Dir, id: u32, assets: *const Assets) !*Record {
    var filename_buffer: [32]u8 = undefined;
    const bytes = try dir.readFileAlloc(io, filename(id, &filename_buffer), gpa, .limited(max_file_bytes));
    defer gpa.free(bytes);
    return decodeRecord(gpa, bytes, id, assets);
}

/// Shared save/backup boundary; the returned record owns all decoded fields.
pub fn decodeRecord(gpa: Allocator, bytes: []const u8, expected_id: ?u32, assets: *const Assets) !*Record {
    if (bytes.len < header_size or !std.mem.eql(u8, bytes[0..8], magic)) return error.InvalidSaveHeader;
    if (std.mem.readInt(u32, bytes[8..12], .little) != schema_version) return error.UnsupportedSchemaVersion;
    if (std.mem.readInt(u32, bytes[12..16], .little) != bytes.len - header_size) return error.InvalidSaveLength;
    const record = try gpa.create(Record);
    record.* = .{ .arena = .init(gpa), .data = .{}, .dirty = false };
    errdefer destroyRecord(gpa, record);
    var reader: Io.Reader = .fixed(bytes[header_size..]);
    record.data = pb.decode(.stable, Account, record.arena.allocator(), &reader) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => return error.InvalidSavePayload,
    };
    const id = record.data.id;
    if (id == 0 or (expected_id != null and id != expected_id.?)) return error.InvalidAccountIdentity;
    try validateName(record.data.name);
    if (record.data.salt.len != 16 or record.data.password_hash.len != 32 or record.data.token.len != 64) return error.InvalidSavedCredentials;
    for (record.data.token) |byte| if (!std.ascii.isHex(byte)) return error.InvalidSavedCredentials;
    if (record.data.player) |*player| {
        if (@backingInt(player.uid) != id) return error.InvalidPlayerIdentity;
        try player.validate(assets);
    }
    return record;
}

/// Export one atomically committed save. To include pending game progress,
/// save and stop first. Credentials are never passed to the ZON writer.
pub fn exportSaved(io: Io, dir: Io.Dir, id: u32, assets: *const Assets, gpa: Allocator, writer: *Io.Writer) !void {
    const record = try readRecord(gpa, io, dir, id, assets);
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
            if (@hasField(T, "items") and @hasField(T, "capacity")) {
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
