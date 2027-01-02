const std = @import("std");
const Store = @import("store.zig");
const game = @import("game");
const Player = game.Player;
const pb = @import("protocol").pb;
const io = std.testing.io;

test "upgrade marker protects raw accounts and calendar before a version change" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const dir = tmp.dir;
    try Store.Upgrade.protect(io, dir, "first");
    try std.testing.expectError(error.FileNotFound, dir.openDir(io, Store.Upgrade.snapshots_dir, .{}));
    const names = [_][]const u8{ "account-1.pyrois", "account-4294967295.pyrois", "calendar.pyrois", Store.uid_watermark };
    const raw = [_][]const u8{ "legacy\x00one", "\xff\x01second", "earlier calendar", "\xff\xff\xff\xff" };
    for (names, raw) |name, bytes| try dir.writeFile(io, .{ .sub_path = name, .data = bytes });
    try dir.writeFile(io, .{ .sub_path = "account-01.pyrois", .data = "noncanonical" });
    try dir.writeFile(io, .{ .sub_path = "unrelated.txt", .data = "unrelated" });
    try Store.Upgrade.protect(io, dir, "first");
    try std.testing.expectError(error.FileNotFound, dir.openDir(io, Store.Upgrade.snapshots_dir, .{}));
    try Store.Upgrade.protect(io, dir, "second");
    try Store.Upgrade.protect(io, dir, "second");
    const snapshots = try dir.openDir(io, Store.Upgrade.snapshots_dir, .{ .iterate = true });
    defer snapshots.close(io);
    var iter = snapshots.iterate();
    const snapshot = (try iter.next(io)).?;
    try std.testing.expect(std.mem.startsWith(u8, snapshot.name, "snapshot-"));
    const copy = try snapshots.openDir(io, snapshot.name, .{ .iterate = true });
    defer copy.close(io);
    try std.testing.expect(try iter.next(io) == null);
    var files = copy.iterate();
    var count: usize = 0;
    while (try files.next(io)) |_| count += 1;
    try std.testing.expectEqual(names.len, count);
    var buf: [64]u8 = undefined;
    for (names, raw) |name, bytes| {
        try std.testing.expectEqualSlices(u8, bytes, try copy.readFile(io, name, &buf));
        try std.testing.expectEqualSlices(u8, bytes, try dir.readFile(io, name, &buf));
    }
}

test "old unmarked data and damaged version markers take a snapshot and failures can retry" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const dir = tmp.dir;
    try dir.writeFile(io, .{ .sub_path = "calendar.pyrois", .data = "raw bytes" });
    try Store.Upgrade.protect(io, dir, "first");
    try dir.writeFile(io, .{ .sub_path = Store.Upgrade.marker, .data = "first plus damage" });
    try dir.createDir(io, "account-2.pyrois", .default_dir);
    try std.testing.expectError(error.InvalidUpgradeDataFile, Store.Upgrade.protect(io, dir, "first"));
    var buf: [32]u8 = undefined;
    try std.testing.expectEqualStrings("first plus damage", try dir.readFile(io, Store.Upgrade.marker, &buf));
    const snapshots = try dir.openDir(io, Store.Upgrade.snapshots_dir, .{ .iterate = true });
    defer snapshots.close(io);
    var iter = snapshots.iterate();
    const old = (try iter.next(io)).?;
    try std.testing.expect(std.mem.startsWith(u8, old.name, "snapshot-"));
    const old_copy = try snapshots.openDir(io, old.name, .{});
    defer old_copy.close(io);
    try std.testing.expectEqualStrings("raw bytes", try old_copy.readFile(io, "calendar.pyrois", &buf));
    try std.testing.expect(try iter.next(io) == null);
    try dir.deleteDir(io, "account-2.pyrois");
    try Store.Upgrade.protect(io, dir, "first");
    try Store.Upgrade.protect(io, dir, "first");
    try std.testing.expectEqualStrings("first", try dir.readFile(io, Store.Upgrade.marker, &buf));
    iter = snapshots.iterate();
    var count: usize = 0;
    while (try iter.next(io)) |entry| {
        try std.testing.expect(std.mem.startsWith(u8, entry.name, "snapshot-"));
        count += 1;
    }
    try std.testing.expectEqual(2, count);
}

test "an unreadable marker cannot prevent protection of existing data" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const dir = tmp.dir;
    try dir.createDir(io, Store.Upgrade.marker, .default_dir);
    try dir.writeFile(io, .{ .sub_path = "account-1.pyrois", .data = "raw save" });
    if (Store.Upgrade.protect(io, dir, "new version")) return error.ExpectedMarkerWriteFailure else |_| {}
    const marker_dir = try dir.openDir(io, Store.Upgrade.marker, .{});
    marker_dir.close(io);
    const snapshots = try dir.openDir(io, Store.Upgrade.snapshots_dir, .{ .iterate = true });
    defer snapshots.close(io);
    var iter = snapshots.iterate();
    const snapshot = (try iter.next(io)).?;
    try std.testing.expect(std.mem.startsWith(u8, snapshot.name, "snapshot-"));
    const copy = try snapshots.openDir(io, snapshot.name, .{});
    defer copy.close(io);
    var buf: [16]u8 = undefined;
    try std.testing.expectEqualStrings("raw save", try copy.readFile(io, "account-1.pyrois", &buf));
    try std.testing.expectEqualStrings("raw save", try dir.readFile(io, "account-1.pyrois", &buf));
    try dir.deleteDir(io, Store.Upgrade.marker);
    try Store.Upgrade.protect(io, dir, "new version");
    try std.testing.expectEqualStrings("new version", try dir.readFile(io, Store.Upgrade.marker, &buf));
}

fn loadAssets() !game.Assets {
    var dir = try std.Io.Dir.cwd().openDir(io, "assets/phlegon", .{});
    defer dir.close(io);
    return game.Assets.load(std.testing.allocator, io, dir);
}

fn contentBackupCount(dir: std.Io.Dir) !usize {
    const backups = dir.openDir(io, "backups", .{ .iterate = true }) catch |err| switch (err) {
        error.FileNotFound => return 0,
        else => return err,
    };
    defer backups.close(io);
    var count: usize = 0;
    var iterator = backups.iterate();
    while (try iterator.next(io)) |entry| {
        if (std.mem.startsWith(u8, entry.name, "before-content-") and std.mem.endsWith(u8, entry.name, ".pbackup")) count += 1;
    }
    return count;
}

// An older content snapshot in the current Pyrois schema. The last default avatar (1691) is omitted.
fn saveOlderRoster(store: *Store) !*Store.Record {
    const record = try store.createOrLogin("test-old-roster", "test-password");
    const player = try store.ensurePlayer(record);
    try std.testing.expectEqual(67, player.avatars.items.len);
    try std.testing.expectEqual(1691, @backingInt(player.avatars.items[66].id));
    player.avatars.items.len = 66;
    player.avatars.items[0].level = 12;
    player.avatars.items[0].exp = 123;
    player.avatars.items[0].rank = 2;
    player.avatars.items[0].talents = 1;
    player.avatars.items[0].favorite = true;
    player.avatars.items[0].skills.common = 3;
    player.avatars.items[0].mindscape_tabs = 1;
    player.avatars.items[0].weapon_uid = .fromUid(player.weapons.items[0].uid);
    player.avatars.items[0].equipment.one = @fromBackingInt(@as(u32, 0x20011));
    player.avatars.items[1].awakening_materials = 1;
    var has_skin = false;
    for (store.assets.skins) |skin| {
        for (player.avatars.items) |*avatar| {
            if (@backingInt(avatar.id) == skin.avatar_id) {
                avatar.skin_id = @fromBackingInt(skin.id);
                has_skin = true;
                break;
            }
        } else continue;
        break;
    }
    try std.testing.expect(has_skin);
    // Existing inventory can differ from current new-account defaults.
    player.buddies.items.len -= 1;
    player.weapons.items[0].level = 4;
    player.weapons.items.len -= 1;
    const allocator = record.arena.allocator();
    try player.equipment.append(allocator, .{
        .uid = @fromBackingInt(@as(u32, 0x20011)),
        .id = @fromBackingInt(@as(u32, 31021)),
        .level = 10,
        .star = 5,
    });
    try player.equipment.items[0].properties.append(.{ .key = 12101, .base_value = 100, .add_value = 5 });
    player.hall.transform = .{ .position = .{ .x = 12.5, .y = 1, .z = -3 }, .rotation = .{ .y = 90 } };
    player.city_time = .{ .minutes = 720, .day = 2 };
    try player.quick_teams.append(allocator, .{
        .name = try allocator.dupe(u8, "旧配队"),
        .first = player.avatars.items[0].id,
        .second = player.avatars.items[1].id,
        .buddy = player.buddies.items[0].id,
    });
    try player.validate(store.assets);
    try store.save(record);
    return record;
}

test "login adds missing default avatars once and preserves the complete saved account" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var assets = try loadAssets();
    defer assets.deinit();
    var old_store = try Store.open(std.testing.allocator, io, tmp.dir, &assets);
    defer old_store.deinit();
    const old_record = try saveOlderRoster(&old_store);
    try std.testing.expectEqual(0, try contentBackupCount(tmp.dir));
    const saved_before = try tmp.dir.readFileAlloc(io, "account-1.pyrois", std.testing.allocator, .unlimited);
    defer std.testing.allocator.free(saved_before);
    const original = try pb.encodeAlloc(.stable, std.testing.allocator, old_record.data);
    defer std.testing.allocator.free(original);
    var store = try Store.open(std.testing.allocator, io, tmp.dir, &assets);
    defer store.deinit();
    const record = store.getById(1).?;
    try std.testing.expectEqual(66, record.data.player.?.avatars.items.len);
    const player = try store.ensurePlayer(record);
    try std.testing.expectEqual(1, try contentBackupCount(tmp.dir));
    const backups = try tmp.dir.openDir(io, "backups", .{ .iterate = true });
    defer backups.close(io);
    var entries = try Store.Backups.list(std.testing.allocator, io, backups, &assets);
    defer entries.deinit();
    try std.testing.expectEqual(1, entries.entries.len);
    var safety = try Store.Backups.load(std.testing.allocator, io, backups, entries.entries[0].filename, &assets);
    defer safety.deinit(std.testing.allocator);
    try std.testing.expectEqual(66, safety.summary.avatars);
    try std.testing.expectEqualSlices(u8, saved_before, safety.bytes[Store.Backups.header_size..]);
    try std.testing.expectEqual(67, player.avatars.items.len);
    try std.testing.expectEqual(1691, @backingInt(player.avatars.items[66].id));
    try std.testing.expectEqual(60, player.avatars.items[66].level);
    try std.testing.expectEqual(6, player.avatars.items[66].rank);
    try std.testing.expectEqual(6, player.avatars.items[66].talents);
    try player.validate(&assets);
    // Encode a shallow view excluding the appended entry: every original field,
    // including credentials, item UIDs, cosmetics and teams, must stay identical.
    var prior_content = record.data;
    prior_content.player.?.avatars.items = player.avatars.items[0..66];
    const preserved = try pb.encodeAlloc(.stable, std.testing.allocator, prior_content);
    defer std.testing.allocator.free(preserved);
    try std.testing.expectEqualSlices(u8, original, preserved);
    var restarted = try Store.open(std.testing.allocator, io, tmp.dir, &assets);
    defer restarted.deinit();
    const restored = restarted.getById(1).?;
    try std.testing.expectEqual(67, restored.data.player.?.avatars.items.len);
    // Once persisted, another ensure must not even attempt a replacement write.
    var failing_vtable = io.vtable.*;
    failing_vtable.dirRename = failRename;
    store.io = .{ .userdata = io.userdata, .vtable = &failing_vtable };
    restarted.io = store.io;
    try std.testing.expectEqual(67, (try store.ensurePlayer(record)).avatars.items.len);
    try std.testing.expectEqual(67, (try restarted.ensurePlayer(restored)).avatars.items.len);
    try std.testing.expect(!record.dirty and !restored.dirty);
    try std.testing.expectEqual(1, try contentBackupCount(tmp.dir));
    store.io = io;
    _ = try Store.Backups.create(&store, 1, true);
    var current = try Store.Backups.load(std.testing.allocator, io, backups, "current-1.pbackup", &assets);
    defer current.deinit(std.testing.allocator);
    try std.testing.expectEqual(67, current.summary.avatars);
    var retained = try Store.Backups.load(std.testing.allocator, io, backups, entries.entries[0].filename, &assets);
    defer retained.deinit(std.testing.allocator);
    try std.testing.expectEqualSlices(u8, saved_before, retained.bytes[Store.Backups.header_size..]);
    try std.testing.expectEqual(1, try contentBackupCount(tmp.dir));
}

fn failRename(_: ?*anyopaque, _: std.Io.Dir, _: []const u8, _: std.Io.Dir, _: []const u8) std.Io.Dir.RenameError!void {
    return error.AccessDenied;
}

test "content upgrade accepts alternate protobuf encodings and backs up their exact bytes" {
    const allocator = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var assets = try loadAssets();
    defer assets.deinit();
    var old_store = try Store.open(allocator, io, tmp.dir, &assets);
    defer old_store.deinit();
    const old_record = try saveOlderRoster(&old_store);
    const canonical = try tmp.dir.readFileAlloc(io, "account-1.pyrois", allocator, .unlimited);
    defer allocator.free(canonical);
    var file: std.Io.Writer.Allocating = .init(allocator);
    defer file.deinit();
    try file.writer.writeAll(canonical[0..Store.header_size]);
    // Write the player before the identity fields. Its second quick team omits all defaults.
    const player = old_record.data.player.?;
    const empty_team = "\x52\x00"; // Player.quick_teams, empty length-delimited message
    try file.writer.writeByte(0x32); // Account.player
    try file.writer.writeUleb128(pb.encodingLength(.stable, player) + empty_team.len);
    try pb.encode(.stable, &file.writer, player);
    try file.writer.writeAll(empty_team);
    var identity = old_record.data;
    identity.player = null;
    try pb.encode(.stable, &file.writer, identity);
    try file.writer.writeAll("\x80\xe2\x09\x07"); // unknown field 20000 = 7
    const original = file.written();
    std.mem.writeInt(u32, original[12..16], @intCast(original.len - Store.header_size), .little);
    try tmp.dir.writeFile(io, .{ .sub_path = "account-1.pyrois", .data = original });

    var store = try Store.open(allocator, io, tmp.dir, &assets);
    defer store.deinit();
    const record = store.getById(1).?;
    try std.testing.expectEqual(66, record.data.player.?.avatars.items.len);
    try std.testing.expectEqual(2, record.data.player.?.quick_teams.items.len);
    try std.testing.expectEqualDeep(Player.QuickTeam{}, record.data.player.?.quick_teams.items[1]);
    const upgraded = try store.ensurePlayer(record);
    try std.testing.expectEqual(67, upgraded.avatars.items.len);
    try std.testing.expectEqualDeep(Player.QuickTeam{}, upgraded.quick_teams.items[1]);
    const backups = try tmp.dir.openDir(io, "backups", .{ .iterate = true });
    defer backups.close(io);
    var entries = try Store.Backups.list(allocator, io, backups, &assets);
    defer entries.deinit();
    try std.testing.expectEqual(1, entries.entries.len);
    var safety = try Store.Backups.load(allocator, io, backups, entries.entries[0].filename, &assets);
    defer safety.deinit(allocator);
    try std.testing.expect(std.mem.eql(u8, original, safety.bytes[Store.Backups.header_size..]));
}

test "failed roster upgrade preserves disk and retries without duplicate avatars" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var assets = try loadAssets();
    defer assets.deinit();
    var store = try Store.open(std.testing.allocator, io, tmp.dir, &assets);
    defer store.deinit();
    const record = try saveOlderRoster(&store);
    const before = try tmp.dir.readFileAlloc(io, "account-1.pyrois", std.testing.allocator, .unlimited);
    defer std.testing.allocator.free(before);
    var failing_vtable = io.vtable.*;
    failing_vtable.dirRename = failRename;
    store.io = .{ .userdata = io.userdata, .vtable = &failing_vtable };
    try std.testing.expectError(error.AccessDenied, store.ensurePlayer(record));
    try std.testing.expect(record.dirty);
    try std.testing.expectEqual(1, try contentBackupCount(tmp.dir));
    try std.testing.expectEqual(67, record.data.player.?.avatars.items.len);
    try std.testing.expectError(error.AccessDenied, store.ensurePlayer(record));
    try std.testing.expectEqual(67, record.data.player.?.avatars.items.len);
    const after = try tmp.dir.readFileAlloc(io, "account-1.pyrois", std.testing.allocator, .unlimited);
    defer std.testing.allocator.free(after);
    try std.testing.expectEqualSlices(u8, before, after);
    store.io = io;
    _ = try store.ensurePlayer(record);
    try std.testing.expect(!record.dirty);
    var restarted = try Store.open(std.testing.allocator, io, tmp.dir, &assets);
    defer restarted.deinit();
    try std.testing.expectEqual(67, restarted.getById(1).?.data.player.?.avatars.items.len);
    try std.testing.expectEqual(1, try contentBackupCount(tmp.dir));
}

test "read-only export leaves older roster untouched and invalid old state is rejected" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var assets = try loadAssets();
    defer assets.deinit();
    var store = try Store.open(std.testing.allocator, io, tmp.dir, &assets);
    defer store.deinit();
    const record = try saveOlderRoster(&store);
    const before = try tmp.dir.readFileAlloc(io, "account-1.pyrois", std.testing.allocator, .unlimited);
    defer std.testing.allocator.free(before);
    var output: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer output.deinit();
    try Store.exportSaved(io, tmp.dir, 1, &assets, std.testing.allocator, &output.writer);
    const Export = struct { player: struct { avatars: []const struct { id: u32 } } };
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const source = try arena.allocator().dupeSentinel(u8, output.written(), 0);
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    const exported = try std.zon.parse.fromSlice(Export, .{ .gpa = std.testing.allocator, .arena = arena.allocator(), .source = source, .ignore_unknown_fields = true, .diagnostics = &diagnostics });
    try std.testing.expectEqual(66, exported.player.avatars.len);
    const after = try tmp.dir.readFileAlloc(io, "account-1.pyrois", std.testing.allocator, .unlimited);
    defer std.testing.allocator.free(after);
    try std.testing.expectEqualSlices(u8, before, after);
    try std.testing.expectEqual(0, try contentBackupCount(tmp.dir));
    record.data.player.?.avatars.items[0].level = 0;
    try store.save(record);
    try std.testing.expectError(error.InvalidAvatar, Store.open(std.testing.allocator, io, tmp.dir, &assets));
}

test "accounts authenticate independently and loaded player state is never defaulted" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var assets = try loadAssets();
    defer assets.deinit();
    var store = try Store.open(std.testing.allocator, io, tmp.dir, &assets);
    defer store.deinit();
    // Account names never participate in constructing a filesystem path.
    const first = try store.createOrLogin("../test-one", "test-password");
    const second = try store.createOrLogin("test-two", "different-password");
    try std.testing.expectEqual(1, first.data.id);
    try std.testing.expectEqual(2, second.data.id);
    try std.testing.expect(first == try store.createOrLogin("../test-one", "test-password"));
    try std.testing.expectError(error.WrongPassword, store.createOrLogin("../test-one", "wrong-password"));
    try std.testing.expect(store.verifyToken(first.data.id, first.data.token) == first);
    try std.testing.expect(store.verifyToken(first.data.id, second.data.token) == null);
    try std.testing.expect(store.verifyToken(first.data.id, "wrong-token") == null);
    const player = try store.ensurePlayer(first);
    player.avatars.items[0].level = 12;
    player.city_time = .{ .minutes = 720, .day = 2 };
    // Preserve an intentionally absent roster entry rather than refill defaults.
    player.buddies.items.len -= 1;
    const buddy_count = player.buddies.items.len;
    first.dirty = true;
    try store.saveAll();
    var reloaded = try Store.open(std.testing.allocator, io, tmp.dir, &assets);
    defer reloaded.deinit();
    const restored = reloaded.getById(1).?;
    try std.testing.expect(restored.data.player != null);
    try std.testing.expectEqual(12, restored.data.player.?.avatars.items[0].level);
    try std.testing.expectEqual(buddy_count, restored.data.player.?.buddies.items.len);
    try std.testing.expectEqual(720, restored.data.player.?.city_time.minutes);
    try std.testing.expect(reloaded.getById(2).?.data.player == null);
    try std.testing.expect(reloaded.verifyToken(1, first.data.token) == restored);
    try std.testing.expect(restored == try reloaded.createOrLogin("../test-one", "test-password"));
    const third = try reloaded.createOrLogin("test-three", "third-password");
    try std.testing.expectEqual(3, third.data.id);
}

test "unsigned player id range" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var assets = try loadAssets();
    defer assets.deinit();
    var store = try Store.open(std.testing.allocator, io, tmp.dir, &assets);
    defer store.deinit();
    store.next_id = 0x80000000;
    const record = try store.createOrLogin("test-high-id", "test-password");
    _ = try store.ensurePlayer(record);
    var reloaded = try Store.open(std.testing.allocator, io, tmp.dir, &assets);
    defer reloaded.deinit();
    try std.testing.expectEqual(0x80000000, @backingInt(reloaded.getById(0x80000000).?.data.player.?.uid));
}

test "bad header newer schema and truncated payload are rejected without rewriting" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var assets = try loadAssets();
    defer assets.deinit();
    var store = try Store.open(std.testing.allocator, io, tmp.dir, &assets);
    defer store.deinit();
    _ = try store.createOrLogin("test-user", "test-password");
    const bytes = try tmp.dir.readFileAlloc(io, "account-1.pyrois", std.testing.allocator, .unlimited);
    defer std.testing.allocator.free(bytes);
    std.mem.writeInt(u32, bytes[8..12], 2, .little);
    try tmp.dir.writeFile(io, .{ .sub_path = "account-1.pyrois", .data = bytes });
    try std.testing.expectError(error.UnsupportedSchemaVersion, Store.open(std.testing.allocator, io, tmp.dir, &assets));
    const untouched = try tmp.dir.readFileAlloc(io, "account-1.pyrois", std.testing.allocator, .unlimited);
    defer std.testing.allocator.free(untouched);
    try std.testing.expect(std.mem.eql(u8, bytes, untouched));
    std.mem.writeInt(u32, bytes[8..12], 1, .little);
    try tmp.dir.writeFile(io, .{ .sub_path = "account-1.pyrois", .data = bytes[0 .. bytes.len - 1] });
    try std.testing.expectError(error.InvalidSaveLength, Store.open(std.testing.allocator, io, tmp.dir, &assets));
    bytes[0] = 'X';
    try tmp.dir.writeFile(io, .{ .sub_path = "account-1.pyrois", .data = bytes });
    try std.testing.expectError(error.InvalidSaveHeader, Store.open(std.testing.allocator, io, tmp.dir, &assets));
    bytes[0] = 'P';
    bytes[Store.header_size] = 0; // Invalid protobuf tag, with otherwise valid header.
    try tmp.dir.writeFile(io, .{ .sub_path = "account-1.pyrois", .data = bytes });
    try std.testing.expectError(error.InvalidSavePayload, Store.open(std.testing.allocator, io, tmp.dir, &assets));
}

test "failed replacement preserves old file and first player until retry" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var assets = try loadAssets();
    defer assets.deinit();
    var store = try Store.open(std.testing.allocator, io, tmp.dir, &assets);
    defer store.deinit();
    const record = try store.createOrLogin("test-user", "test-password");
    const before = try tmp.dir.readFileAlloc(io, "account-1.pyrois", std.testing.allocator, .unlimited);
    defer std.testing.allocator.free(before);
    // Real temporary files with one precise failure at Atomic.replace's rename.
    // Windows rename ignores read-only attributes, so those cannot induce this.
    var failing_vtable = io.vtable.*;
    failing_vtable.dirRename = struct {
        fn fail(_: ?*anyopaque, _: std.Io.Dir, _: []const u8, _: std.Io.Dir, _: []const u8) std.Io.Dir.RenameError!void {
            return error.AccessDenied;
        }
    }.fail;
    store.io = .{ .userdata = io.userdata, .vtable = &failing_vtable };
    try std.testing.expectError(error.AccessDenied, store.ensurePlayer(record));
    try std.testing.expect(record.data.player != null);
    try std.testing.expect(record.dirty);
    record.data.player.?.city_time.minutes = 960;
    // The non-null in-memory player does not bypass the pending failed save.
    try std.testing.expectError(error.AccessDenied, store.ensurePlayer(record));
    const after = try tmp.dir.readFileAlloc(io, "account-1.pyrois", std.testing.allocator, .unlimited);
    defer std.testing.allocator.free(after);
    try std.testing.expect(std.mem.eql(u8, before, after));
    store.io = io;
    const player = try store.ensurePlayer(record);
    try std.testing.expectEqual(960, player.city_time.minutes);
    try std.testing.expect(!record.dirty);
    var reloaded = try Store.open(std.testing.allocator, io, tmp.dir, &assets);
    defer reloaded.deinit();
    try std.testing.expectEqual(960, reloaded.getById(1).?.data.player.?.city_time.minutes);
}

test "new account is not accepted if initial save fails" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var assets = try loadAssets();
    defer assets.deinit();
    var store = try Store.open(std.testing.allocator, io, tmp.dir, &assets);
    defer store.deinit();
    // An intervening copy or a Windows filename alias can occupy the next UID.
    const original = "existing account payload";
    try tmp.dir.writeFile(io, .{ .sub_path = "account-1.pyrois", .data = original });
    if (store.createOrLogin("test-user", "test-password")) |_| {
        return error.ExistingSaveOverwritten;
    } else |err| {
        try std.testing.expectEqual(error.PathAlreadyExists, err);
    }
    try std.testing.expect(store.getById(1) == null);
    var buffer: [original.len]u8 = undefined;
    try std.testing.expectEqualStrings(original, try tmp.dir.readFile(io, "account-1.pyrois", &buffer));
    try tmp.dir.rename("account-1.pyrois", tmp.dir, "original.saved", io);
    try std.testing.expectEqual(1, (try store.createOrLogin("test-user", "test-password")).data.id);
}

test "read-only ZON export preserves item identities references and omits credentials" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var assets = try loadAssets();
    defer assets.deinit();
    var store = try Store.open(std.testing.allocator, io, tmp.dir, &assets);
    defer store.deinit();
    const record = try store.createOrLogin("test-user", "test-password");
    const player = try store.ensurePlayer(record);
    var equipment_id: u32 = 0;
    for (assets.equipment) |item| if (item.item_id % 10 == 1) {
        equipment_id = item.item_id;
        break;
    };
    try std.testing.expect(equipment_id != 0);
    try player.equipment.append(record.arena.allocator(), .{
        .uid = @fromBackingInt(@intCast(0x20001)),
        .id = @fromBackingInt(@intCast(equipment_id)),
        .level = 10,
        .star = 5,
    });
    try player.equipment.items[0].properties.append(.{ .key = 12101, .base_value = 100, .add_value = 5 });
    player.avatars.items[0].weapon_uid = .fromUid(player.weapons.items[0].uid);
    player.avatars.items[0].equipment.one = .fromUid(player.equipment.items[0].uid);
    player.hall.transform = .{ .position = .{ .x = 12.5, .y = 1, .z = -3 }, .rotation = .{ .y = 90 } };
    try store.save(record);
    var output: std.Io.Writer.Allocating = .init(std.testing.allocator);
    defer output.deinit();
    try Store.exportSaved(io, tmp.dir, record.data.id, &assets, std.testing.allocator, &output.writer);
    const text = output.written();
    for ([_][]const u8{ "password", "salt", "token", "capacity", "allocator" }) |forbidden| try std.testing.expect(std.mem.find(u8, text, forbidden) == null);
    // Parse the exported ZON independently rather than trusting substring matches.
    const Export = struct {
        format: []const u8,
        schema_version: u32,
        account_id: u32,
        account_name: []const u8,
        player: struct {
            uid: u32,
            avatars: []const struct { id: u32, weapon_uid: u32, equipment: struct { one: u32 } },
            equipment: []const struct { uid: u32, id: u32, properties: []const Player.Equipment.Property },
            hall: struct { transform: ?Player.Transform },
        },
    };
    var export_arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer export_arena.deinit();
    const source = try export_arena.allocator().dupeSentinel(u8, text, 0);
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    const exported = try std.zon.parse.fromSlice(Export, .{ .gpa = std.testing.allocator, .arena = export_arena.allocator(), .source = source, .ignore_unknown_fields = true, .diagnostics = &diagnostics });
    try std.testing.expectEqualStrings("Pyrois", exported.format);
    try std.testing.expectEqual(1, exported.schema_version);
    try std.testing.expectEqual(1, exported.account_id);
    try std.testing.expectEqual(1, exported.player.uid);
    try std.testing.expectEqual(0x10000, exported.player.avatars[0].weapon_uid);
    try std.testing.expectEqual(0x20001, exported.player.avatars[0].equipment.one);
    try std.testing.expectEqual(equipment_id, exported.player.equipment[0].id);
    try std.testing.expectEqual(0x20001, exported.player.equipment[0].uid);
    try std.testing.expectEqual(5, exported.player.equipment[0].properties[0].add_value);
    try std.testing.expectEqual(12.5, exported.player.hall.transform.?.position.x);
}

test "content upgrade protection failure leaves old roster and original save untouched" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var assets = try loadAssets();
    defer assets.deinit();
    var store = try Store.open(std.testing.allocator, io, tmp.dir, &assets);
    defer store.deinit();
    const record = try saveOlderRoster(&store);
    const before = try tmp.dir.readFileAlloc(io, "account-1.pyrois", std.testing.allocator, .unlimited);
    defer std.testing.allocator.free(before);
    // A real filesystem obstacle prevents publication of the protective package.
    try tmp.dir.writeFile(io, .{ .sub_path = "backups", .data = "blocking file" });
    if (store.ensurePlayer(record)) |_| return error.ExpectedProtectionFailure else |_| {}
    try std.testing.expectEqual(66, record.data.player.?.avatars.items.len);
    try std.testing.expect(!record.dirty);
    const after = try tmp.dir.readFileAlloc(io, "account-1.pyrois", std.testing.allocator, .unlimited);
    defer std.testing.allocator.free(after);
    try std.testing.expectEqualSlices(u8, before, after);
    try tmp.dir.rename("backups", tmp.dir, "blocker.saved", io);
    _ = try store.ensurePlayer(record);
    try std.testing.expectEqual(67, record.data.player.?.avatars.items.len);
    try std.testing.expectEqual(1, try contentBackupCount(tmp.dir));
}

test "content upgrade refuses missing or changed saved sources instead of manufacturing a backup" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var assets = try loadAssets();
    defer assets.deinit();
    var store = try Store.open(std.testing.allocator, io, tmp.dir, &assets);
    defer store.deinit();
    const record = try saveOlderRoster(&store);
    try tmp.dir.rename("account-1.pyrois", tmp.dir, "original.saved", io);
    try std.testing.expectError(error.ContentUpgradeSourceMissing, store.ensurePlayer(record));
    try std.testing.expectEqual(66, record.data.player.?.avatars.items.len);
    try std.testing.expect(!record.dirty);
    try std.testing.expectEqual(0, try contentBackupCount(tmp.dir));
    try tmp.dir.rename("original.saved", tmp.dir, "account-1.pyrois", io);
    var changed = try Store.open(std.testing.allocator, io, tmp.dir, &assets);
    defer changed.deinit();
    const changed_record = changed.getById(1).?;
    changed_record.data.player.?.city_time.day = 3;
    try changed.save(changed_record);
    const before = try tmp.dir.readFileAlloc(io, "account-1.pyrois", std.testing.allocator, .unlimited);
    defer std.testing.allocator.free(before);
    try std.testing.expectError(error.ContentUpgradeSourceChanged, store.ensurePlayer(record));
    try std.testing.expectEqual(66, record.data.player.?.avatars.items.len);
    try std.testing.expectEqual(2, record.data.player.?.city_time.day);
    try std.testing.expect(!record.dirty);
    try std.testing.expectEqual(0, try contentBackupCount(tmp.dir));
    const after = try tmp.dir.readFileAlloc(io, "account-1.pyrois", std.testing.allocator, .unlimited);
    defer std.testing.allocator.free(after);
    try std.testing.expectEqualSlices(u8, before, after);
}

test "createPresetAccount builds graduated roster, prevents name collisions and reloads cleanly" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var assets = try loadAssets();
    defer assets.deinit();
    var preset = try game.Preset.loadFromFile(std.testing.allocator, io, "assets/presets/graduation.zon");
    defer preset.deinit();

    var store = try Store.open(std.testing.allocator, io, tmp.dir, &assets);
    defer store.deinit();
    const record = try store.createPresetAccount("grad-user", "strong-pass", preset.entries);
    try std.testing.expectEqual(@as(u32, 1), record.data.id);
    try std.testing.expectEqual(@as(usize, 67), record.data.player.?.avatars.items.len);
    try std.testing.expectEqual(@as(usize, 396), record.data.player.?.equipment.items.len);
    try std.testing.expectError(error.AccountNameConflict, store.createPresetAccount("grad-user", "other-pass", preset.entries));

    var reopened = try Store.open(std.testing.allocator, io, tmp.dir, &assets);
    defer reopened.deinit();
    const loaded = reopened.getById(1).?;
    try std.testing.expectEqual(@as(usize, 67), loaded.data.player.?.avatars.items.len);
    try std.testing.expectEqual(@as(usize, 396), loaded.data.player.?.equipment.items.len);
    for (loaded.data.player.?.equipment.items) |disc| try std.testing.expect(disc.locked);
}

test "LoadDiagnostics pinpoints save failures without emitting redaction trigger words" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var assets = try loadAssets();
    defer assets.deinit();

    // 1. Corrupt header magic.
    var diag: game.LoadDiagnostics = .{};
    try std.testing.expectError(error.InvalidSaveHeader, Store.decodeRecordWithDiagnostics(std.testing.allocator, "BADMAGIC00000000", 5, &assets, &diag));
    var summary_buf: [320]u8 = undefined;
    const header_summary = diag.formatSummary(&summary_buf);
    try std.testing.expect(std.mem.find(u8, header_summary, "uid=5") != null);
    try std.testing.expect(std.mem.find(u8, header_summary, "save header") != null);

    // 2. Corrupt player disc template inside a saved account.
    var store = try Store.open(std.testing.allocator, io, tmp.dir, &assets);
    defer store.deinit();
    const record = try store.createOrLogin("diaguser", "strong-pass");
    const player = try store.ensurePlayer(record);
    try player.equipment.append(record.arena.allocator(), .{
        .uid = @fromBackingInt(@as(u32, 0x20005)),
        .id = @fromBackingInt(@as(u32, 99999999)),
        .level = 1,
        .star = 5,
    });
    try store.save(record);
    const saved_bytes = try tmp.dir.readFileAlloc(io, "account-1.pyrois", std.testing.allocator, .unlimited);
    defer std.testing.allocator.free(saved_bytes);

    diag.reset();
    diag.setFile("C:\\private\\account-1.pyrois");
    try std.testing.expectError(error.UnknownTemplate, Store.decodeRecordWithDiagnostics(std.testing.allocator, saved_bytes, 1, &assets, &diag));
    const player_summary = diag.formatSummary(&summary_buf);
    try std.testing.expectEqual(@as(?u32, 1), diag.uid);
    try std.testing.expectEqual(@as(?u32, 99999999), diag.template_id);
    try std.testing.expectEqual(@as(?u32, 0x20005), diag.entity_uid);
    try std.testing.expect(std.mem.find(u8, player_summary, "file=account-1.pyrois") != null);
    try std.testing.expect(std.mem.find(u8, player_summary, "tpl=99999999") != null);

    // 3. Corrupt auth field length and ensure diagnostic summary avoids log redaction keywords.
    var broken_data = record.data;
    broken_data.player = null;
    broken_data.token = "short";
    const payload = try pb.encodeAlloc(.stable, std.testing.allocator, broken_data);
    defer std.testing.allocator.free(payload);
    var header: [Store.header_size]u8 = undefined;
    @memcpy(header[0..8], Store.magic);
    std.mem.writeInt(u32, header[8..12], Store.schema_version, .little);
    std.mem.writeInt(u32, header[12..16], @intCast(payload.len), .little);
    const framed = try std.mem.concat(std.testing.allocator, u8, &.{ &header, payload });
    defer std.testing.allocator.free(framed);

    diag.reset();
    try std.testing.expectError(error.InvalidSavedCredentials, Store.decodeRecordWithDiagnostics(std.testing.allocator, framed, 1, &assets, &diag));
    const auth_summary = diag.formatSummary(&summary_buf);
    try std.testing.expect(std.mem.find(u8, auth_summary, "auth_fields") != null);
    for ([_][]const u8{ "password", "token", "secret", "private", ":\\", ":/" }) |forbidden| {
        try std.testing.expect(std.mem.find(u8, auth_summary, forbidden) == null);
    }
}

test "exportSaved and importZon round-trip edits, preserve credentials, and reject invalid ZON" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var assets = try loadAssets();
    defer assets.deinit();

    var store = try Store.open(std.testing.allocator, io, tmp.dir, &assets);
    defer store.deinit();
    const record1 = try store.createOrLogin("alice", "pass-alice");
    const p1 = try store.ensurePlayer(record1);
    p1.camera_master_mode = true;
    try p1.system_settings.keyboard.append(record1.arena.allocator(), .{ .input = 11, .key = 32 });
    try p1.equipment.append(record1.arena.allocator(), .{
        .uid = @fromBackingInt(@as(u32, 0x20001)),
        .id = @fromBackingInt(@as(u32, 31021)),
        .level = 15,
        .star = 5,
        .locked = true,
        .properties = blk: {
            var props: game.Player.Equipment.Properties = .empty;
            try props.append(.{ .key = 11102, .base_value = 400, .add_value = 200 });
            break :blk props;
        },
    });
    try store.save(record1);

    const record2 = try store.createOrLogin("bob", "pass-bob");
    _ = try store.ensurePlayer(record2);

    var exported = std.Io.Writer.Allocating.init(std.testing.allocator);
    defer exported.deinit();
    try Store.exportSaved(io, tmp.dir, 1, &assets, std.testing.allocator, &exported.writer);
    try std.testing.expect(std.mem.find(u8, exported.written(), "pass-alice") == null);

    // Edit readable ZON nickname and import back into UID 1.
    const edited = try std.mem.replaceOwned(u8, std.testing.allocator, exported.written(), "\"Proxy\"", "\"EditedProxy\"");
    defer std.testing.allocator.free(edited);
    const edited_z = try std.testing.allocator.dupeSentinel(u8, edited, 0);
    defer std.testing.allocator.free(edited_z);

    var diag: game.LoadDiagnostics = .{};
    try std.testing.expectEqual(@as(u32, 1), try store.importZonWithDiagnostics(edited_z, null, &diag));
    try std.testing.expectEqualStrings("EditedProxy", store.getById(1).?.data.player.?.nickname);
    try std.testing.expect(store.getById(1).?.data.player.?.camera_master_mode);

    // Check pre-import backup was created under backups/.
    var bdir = try tmp.dir.openDir(io, "backups", .{ .iterate = true });
    defer bdir.close(io);
    var listing = try Store.Backups.list(std.testing.allocator, io, bdir, &assets);
    defer listing.deinit();
    try std.testing.expect(listing.entries.len >= 1);
    var found_pre_import = false;
    for (listing.entries) |entry| {
        if (std.mem.find(u8, entry.filename, "--before-zon-import.pbackup") != null) found_pre_import = true;
    }
    try std.testing.expect(found_pre_import);

    // Remap UID 1 export onto UID 2, keeping bob's credentials intact.
    try std.testing.expectEqual(@as(u32, 2), try store.importZonWithDiagnostics(edited_z, 2, &diag));

    // Reject unknown ZON fields, invalid format, and >5 disc properties without altering disk save.
    const bad_field: [:0]const u8 = ".{ .format = \"Pyrois\", .schema_version = 1, .account_id = 1, .account_name = \"alice\", .extra = 1, .player = null }";
    try std.testing.expectError(error.ParseZon, store.importZonWithDiagnostics(bad_field, null, &diag));

    const bad_format = try std.mem.replaceOwned(u8, std.testing.allocator, edited, "\"Pyrois\"", "\"OtherServer\"");
    defer std.testing.allocator.free(bad_format);
    const bad_format_z = try std.testing.allocator.dupeSentinel(u8, bad_format, 0);
    defer std.testing.allocator.free(bad_format_z);
    try std.testing.expectError(error.InvalidZonExport, store.importZonWithDiagnostics(bad_format_z, null, &diag));

    const bad_tpl = try std.mem.replaceOwned(u8, std.testing.allocator, edited, ".id = 31021", ".id = 99999999");
    defer std.testing.allocator.free(bad_tpl);
    const bad_tpl_z = try std.testing.allocator.dupeSentinel(u8, bad_tpl, 0);
    defer std.testing.allocator.free(bad_tpl_z);
    try std.testing.expectError(error.UnknownTemplate, store.importZonWithDiagnostics(bad_tpl_z, null, &diag));

    const six_props = try std.mem.replaceOwned(
        u8,
        std.testing.allocator,
        edited,
        ".properties = .{ .{ .key = 11102, .base_value = 400, .add_value = 200, }, }",
        ".properties = .{ .{ .key = 11102, .base_value = 1, .add_value = 0 }, .{ .key = 11102, .base_value = 1, .add_value = 0 }, .{ .key = 11102, .base_value = 1, .add_value = 0 }, .{ .key = 11102, .base_value = 1, .add_value = 0 }, .{ .key = 11102, .base_value = 1, .add_value = 0 }, .{ .key = 11102, .base_value = 1, .add_value = 0 } }",
    );
    defer std.testing.allocator.free(six_props);
    const six_props_z = try std.testing.allocator.dupeSentinel(u8, six_props, 0);
    defer std.testing.allocator.free(six_props_z);
    try std.testing.expectError(error.InvalidItem, store.importZonWithDiagnostics(six_props_z, null, &diag));

    var reopened = try Store.open(std.testing.allocator, io, tmp.dir, &assets);
    defer reopened.deinit();
    try std.testing.expectEqualStrings("EditedProxy", reopened.getById(1).?.data.player.?.nickname);
    try std.testing.expectEqualStrings("EditedProxy", reopened.getById(2).?.data.player.?.nickname);
    try std.testing.expectEqual(reopened.getById(1).?, try reopened.createOrLogin("alice", "pass-alice"));
    try std.testing.expectEqual(reopened.getById(2).?, try reopened.createOrLogin("bob", "pass-bob"));
}

test "retryTransientCommit retries transient Windows lock errors and fails fast on permanent errors" {
    const State = struct {
        calls: usize = 0,
        fail_until: usize = 0,
        err: anyerror = error.Unexpected,

        fn op(self: *@This()) !void {
            self.calls += 1;
            if (self.calls <= self.fail_until) return self.err;
        }
    };

    // Recovers after 2 transient AccessDenied / Unexpected failures.
    var recovering: State = .{ .fail_until = 2, .err = error.AccessDenied };
    try Store.retryTransientCommit(io, &recovering, State.op);
    try std.testing.expectEqual(@as(usize, 3), recovering.calls);

    // Exhausts all 4 retries (5 attempts total) and surfaces the original error.
    var permanent_lock: State = .{ .fail_until = 99, .err = error.Unexpected };
    try std.testing.expectError(error.Unexpected, Store.retryTransientCommit(io, &permanent_lock, State.op));
    try std.testing.expectEqual(@as(usize, 5), permanent_lock.calls);

    // Non-transient errors fail immediately on attempt 1 without retrying.
    var non_transient: State = .{ .fail_until = 99, .err = error.PathAlreadyExists };
    try std.testing.expectError(error.PathAlreadyExists, Store.retryTransientCommit(io, &non_transient, State.op));
    try std.testing.expectEqual(@as(usize, 1), non_transient.calls);
}

test "big_scene.buddy persists across binary schema 1 save and ZON export/import round-trip" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var assets = try loadAssets();
    defer assets.deinit();

    var store = try Store.open(std.testing.allocator, io, tmp.dir, &assets);
    defer store.deinit();
    const record = try store.createOrLogin("bs-buddy", "pass-buddy");
    const player = try store.ensurePlayer(record);
    const owned_buddy = player.buddies.items[0].id;
    player.big_scene.buddy = owned_buddy;
    try store.save(record);

    // Binary schema 1 reload preserves big_scene.buddy.
    {
        var reopened = try Store.open(std.testing.allocator, io, tmp.dir, &assets);
        defer reopened.deinit();
        try std.testing.expectEqual(owned_buddy, reopened.getById(1).?.data.player.?.big_scene.buddy);
    }

    // ZON export and import round-trip preserves big_scene.buddy.
    var exported = std.Io.Writer.Allocating.init(std.testing.allocator);
    defer exported.deinit();
    try Store.exportSaved(io, tmp.dir, 1, &assets, std.testing.allocator, &exported.writer);
    const exported_z = try std.testing.allocator.dupeSentinel(u8, exported.written(), 0);
    defer std.testing.allocator.free(exported_z);

    var diag: game.LoadDiagnostics = .{};
    try std.testing.expectEqual(@as(u32, 1), try store.importZonWithDiagnostics(exported_z, null, &diag));
    try std.testing.expectEqual(owned_buddy, store.getById(1).?.data.player.?.big_scene.buddy);

    // Reject unowned big_scene.buddy in ZON without modifying disk save.
    const buddy_needle = try std.testing.allocator.print(".buddy = {d},", .{@backingInt(owned_buddy)});
    defer std.testing.allocator.free(buddy_needle);
    const bad_zon = try std.mem.replaceOwned(u8, std.testing.allocator, exported.written(), buddy_needle, ".buddy = 999999,");
    defer std.testing.allocator.free(bad_zon);
    const bad_zon_z = try std.testing.allocator.dupeSentinel(u8, bad_zon, 0);
    defer std.testing.allocator.free(bad_zon_z);
    try std.testing.expectError(error.InvalidReference, store.importZonWithDiagnostics(bad_zon_z, null, &diag));
    try std.testing.expectEqual(owned_buddy, store.getById(1).?.data.player.?.big_scene.buddy);

    // Legacy ZON without .buddy in big_scene imports cleanly with .none.
    const legacy_zon = try std.mem.replaceOwned(u8, std.testing.allocator, exported.written(), buddy_needle, "");
    defer std.testing.allocator.free(legacy_zon);
    const legacy_zon_z = try std.testing.allocator.dupeSentinel(u8, legacy_zon, 0);
    defer std.testing.allocator.free(legacy_zon_z);
    try std.testing.expectEqual(@as(u32, 1), try store.importZonWithDiagnostics(legacy_zon_z, null, &diag));
    try std.testing.expectEqual(game.Player.TemplateId.none, store.getById(1).?.data.player.?.big_scene.buddy);
}

fn decodeRecordOomCase(allocator: std.mem.Allocator, bytes: []const u8, assets: *const game.Assets) !void {
    const rec = try Store.decodeRecord(allocator, bytes, 1, assets);
    defer Store.destroyRecord(allocator, rec);
    try std.testing.expectEqual(@as(u32, 1), rec.data.id);
    try std.testing.expect(rec.data.player != null);
}

fn openAndExportStoreOomCase(allocator: std.mem.Allocator, dir: std.Io.Dir, assets: *const game.Assets) !void {
    var opened = try Store.open(allocator, io, dir, assets);
    defer opened.deinit();
    try std.testing.expectEqual(@as(usize, 1), opened.records.items.len);
    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();
    Store.exportSaved(io, dir, 1, assets, allocator, &out.writer) catch |err| switch (err) {
        error.WriteFailed => return error.OutOfMemory,
        else => return err,
    };
    try std.testing.expect(out.written().len > 0);
}

test "store rejects truncated headers/payloads, illegal lengths, bad watermarks, and leaks nothing on OOM" {
    const gpa = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var assets = try loadAssets();
    defer assets.deinit();

    var store = try Store.open(gpa, io, tmp.dir, &assets);
    defer store.deinit();
    const record = try store.createOrLogin("oom-save", "pass-save");
    const player = try store.ensurePlayer(record);
    try player.equipment.append(record.arena.allocator(), .{
        .uid = @fromBackingInt(@as(u32, 0x20001)),
        .id = @fromBackingInt(@as(u32, 31041)),
        .level = 15,
        .star = 5,
        .properties = blk: {
            var p: Player.Equipment.Properties = .empty;
            try p.append(.{ .key = 11103, .base_value = 550, .add_value = 1 });
            break :blk p;
        },
    });
    try store.saveSynced(record);
    const valid = try tmp.dir.readFileAlloc(io, "account-1.pyrois", gpa, .unlimited);
    defer gpa.free(valid);

    // 1. Every header truncation 0..header_size-1 fails with InvalidSaveHeader.
    for (0..Store.header_size) |cut| {
        try std.testing.expectError(error.InvalidSaveHeader, Store.decodeRecord(gpa, valid[0..cut], 1, &assets));
    }

    // 2. Unsupported schema versions (0, 2, maxInt(u32)) and illegal length prefixes (0, -1, +1, maxInt(u32)).
    const mutated = try gpa.dupe(u8, valid);
    defer gpa.free(mutated);
    for ([_]u32{ 0, 2, std.math.maxInt(u32) }) |bad_ver| {
        @memcpy(mutated, valid);
        std.mem.writeInt(u32, mutated[8..12], bad_ver, .little);
        try std.testing.expectError(error.UnsupportedSchemaVersion, Store.decodeRecord(gpa, mutated, 1, &assets));
    }
    const payload_len: u32 = @intCast(valid.len - Store.header_size);
    for ([_]u32{ 0, payload_len - 1, payload_len + 1, std.math.maxInt(u32) }) |bad_len| {
        @memcpy(mutated, valid);
        std.mem.writeInt(u32, mutated[12..16], bad_len, .little);
        try std.testing.expectError(error.InvalidSaveLength, Store.decodeRecord(gpa, mutated, 1, &assets));
    }

    // 3. Truncated protobuf payload inside a matching length header fails cleanly without leaks.
    for ([_]usize{ 0, 1, 2, 16, payload_len / 2, payload_len - 1 }) |trunc_payload| {
        const sliced = try gpa.alloc(u8, Store.header_size + trunc_payload);
        defer gpa.free(sliced);
        @memcpy(sliced[0..Store.header_size], valid[0..Store.header_size]);
        @memcpy(sliced[Store.header_size..], valid[Store.header_size..][0..trunc_payload]);
        std.mem.writeInt(u32, sliced[12..16], @intCast(trunc_payload), .little);
        if (Store.decodeRecord(gpa, sliced, 1, &assets)) |rec| {
            Store.destroyRecord(gpa, rec);
            return error.TestExpectedError;
        } else |err| {
            try std.testing.expect(err == error.InvalidSavePayload or
                err == error.InvalidAccountIdentity or
                err == error.InvalidAccountName or
                err == error.InvalidSavedCredentials or
                err == error.InvalidPlayerIdentity or
                err == error.InvalidAvatar);
        }
    }

    // 4. Corrupt uid_watermark files (0B, 3B, 5B, zero value, directory) rejected cleanly by Store.open.
    for ([_][]const u8{ "", "\x01\x00\x00", "\x01\x00\x00\x00\x00", "\x00\x00\x00\x00" }) |bad_wm| {
        var wm_tmp = std.testing.tmpDir(.{ .iterate = true });
        defer wm_tmp.cleanup();
        try wm_tmp.dir.writeFile(io, .{ .sub_path = Store.uid_watermark, .data = bad_wm });
        try std.testing.expectError(error.InvalidUidWatermark, Store.open(gpa, io, wm_tmp.dir, &assets));
    }
    {
        var wm_dir = std.testing.tmpDir(.{ .iterate = true });
        defer wm_dir.cleanup();
        try wm_dir.dir.createDir(io, Store.uid_watermark, .default_dir);
        try std.testing.expectError(error.InvalidUidWatermark, Store.open(gpa, io, wm_dir.dir, &assets));
    }

    // 5. Incremental FailingAllocator injection across decodeRecord, Store.open, exportSaved, and Store.save.
    try std.testing.checkAllAllocationFailures(gpa, decodeRecordOomCase, .{ valid, &assets });
    try std.testing.checkAllAllocationFailures(gpa, openAndExportStoreOomCase, .{ tmp.dir, &assets });

    // OOM during Store.save leaves record.dirty == true and disk file byte-for-byte untouched.
    var failing = std.testing.FailingAllocator.init(gpa, .{ .fail_index = 0 });
    var oom_store = store;
    oom_store.gpa = failing.allocator();
    record.dirty = false;
    try std.testing.expectError(error.OutOfMemory, oom_store.save(record));
    try std.testing.expect(record.dirty);
    const disk_after = try tmp.dir.readFileAlloc(io, "account-1.pyrois", gpa, .unlimited);
    defer gpa.free(disk_after);
    try std.testing.expectEqualSlices(u8, valid, disk_after);
}

test "Store.validateName rejects embedded NUL and ASCII control characters" {
    try Store.validateName("alice");
    try Store.validateName("绳匠 Proxy-1");
    for ([_][]const u8{
        "alice\x00x",
        "\x00",
        "bad\nname",
        "bad\rname",
        "bad\tname",
        "bad\x1fname",
        "bad\x7fname",
    }) |bad| {
        try std.testing.expectError(error.InvalidAccountName, Store.validateName(bad));
    }
}

test "Store enforces password contract on creation, symmetric 64 MiB payload cap, and empty-store watermark guard" {
    const gpa = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var assets = try loadAssets();
    defer assets.deinit();

    var store = try Store.open(gpa, io, tmp.dir, &assets);
    defer store.deinit();

    // Empty store preserveAllocatedUids must be a safe no-op (must not emit a zero watermark).
    try store.preserveAllocatedUids();
    try std.testing.expectError(error.FileNotFound, tmp.dir.access(io, Store.uid_watermark, .{}));

    // New account creation rejects empty, embedded-NUL, and invalid-UTF-8 passwords.
    for ([_][]const u8{ "", "abc\x00def", "\xff\xfe" }) |bad_pw| {
        try std.testing.expectError(error.InvalidPassword, store.createOrLogin("pw-check-user", bad_pw));
    }
    try std.testing.expectEqual(@as(usize, 0), store.records.items.len);

    // Valid creation succeeds, and wrong password on existing account still yields WrongPassword.
    const rec = try store.createOrLogin("pw-check-user", "valid-pass");
    try std.testing.expectEqual(@as(u32, 1), rec.data.id);
    try std.testing.expectError(error.WrongPassword, store.createOrLogin("pw-check-user", ""));

    // Symmetric write payload limit matches max_file_bytes - header_size.
    const limit = Store.max_file_bytes - Store.header_size;
    try std.testing.expectEqual(@as(u32, limit), try Store.checkedPayloadLength(limit));
    try std.testing.expectError(error.SaveTooLarge, Store.checkedPayloadLength(limit + 1));
}
