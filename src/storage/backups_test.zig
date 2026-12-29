const std = @import("std");
const Store = @import("store.zig");
const Backups = Store.Backups;
const game = @import("game");
const io = std.testing.io;
const a = std.testing.allocator;

fn assetsLoad() !game.Assets {
    const dir = try std.Io.Dir.cwd().openDir(io, "assets/phlegon", .{});
    defer dir.close(io);
    return game.Assets.load(a, io, dir);
}

fn restoreSaved(store: *Store, package: *const Backups.Package, result: *Backups.RestoreResult) !void {
    var target = try Backups.Target.open(store.gpa, store.io, store.dir, store.assets, package);
    defer target.deinit();
    try Backups.restore(&target, package, .{}, result);
}

test "deleting the highest account protects exact bytes, leaves neighbors and never reassigns its UID" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var assets = try assetsLoad();
    defer assets.deinit();
    var lease = try Store.Lease.acquire(io, tmp.dir);
    defer lease.release(io);
    var store = try Store.open(a, io, tmp.dir, &assets);
    defer store.deinit();
    _ = try store.createOrLogin("neighbor", "test-pass");
    const chosen = try store.createOrLogin("deleted", "test-pass");
    const player = try store.ensurePlayer(chosen);
    const old = try Backups.inspectDeletion(a, io, tmp.dir, &assets, Backups.summarize(chosen));
    player.avatars.items[0].level = 23;
    try store.save(chosen);
    var safety: [128:0]u8 = @splat(0);
    try std.testing.expectError(error.AccountChangedPreviewAgain, Backups.deleteAccount(&store, old, &safety));
    try std.testing.expectError(error.FileNotFound, tmp.dir.access(io, "backups", .{}));
    const preview = try Backups.inspectDeletion(a, io, tmp.dir, &assets, Backups.summarize(chosen));
    const original = try tmp.dir.readFileAlloc(io, "account-2.pyrois", a, .unlimited);
    defer a.free(original);
    const neighbor = try tmp.dir.readFileAlloc(io, "account-1.pyrois", a, .unlimited);
    defer a.free(neighbor);
    const newer = try a.dupe(u8, original);
    defer a.free(newer);
    std.mem.writeInt(u32, newer[8..12], Store.schema_version + 1, .little);
    for ([_][]const u8{ newer, "damaged save" }, [_]anyerror{ error.UnsupportedSchemaVersion, error.InvalidSaveHeader }) |bad, expected| {
        try tmp.dir.writeFile(io, .{ .sub_path = "account-2.pyrois", .data = bad });
        try std.testing.expectError(expected, Backups.inspectDeletion(a, io, tmp.dir, &assets, preview.account));
        try std.testing.expectError(expected, Backups.deleteAccount(&store, preview, &safety));
        const refused = try tmp.dir.readFileAlloc(io, "account-2.pyrois", a, .unlimited);
        defer a.free(refused);
        try std.testing.expectEqualSlices(u8, bad, refused);
    }
    try tmp.dir.writeFile(io, .{ .sub_path = "account-2.pyrois", .data = original });
    var bad_sync = io.vtable.*;
    bad_sync.fileSync = struct {
        fn fail(_: ?*anyopaque, _: std.Io.File) std.Io.File.SyncError!void {
            return error.NoSpaceLeft;
        }
    }.fail;
    store.io = .{ .userdata = io.userdata, .vtable = &bad_sync };
    try std.testing.expectError(error.NoSpaceLeft, Backups.deleteAccount(&store, preview, &safety));
    try std.testing.expectEqual(0, safety[0]);
    store.io = io;
    const unchanged = try tmp.dir.readFileAlloc(io, "account-2.pyrois", a, .unlimited);
    defer a.free(unchanged);
    try std.testing.expectEqualSlices(u8, original, unchanged);
    // An unpublishable watermark must leave both the live file and the safety package intact.
    try tmp.dir.createDir(io, Store.uid_watermark, .default_dir);
    if (Backups.deleteAccount(&store, preview, &safety)) |_| return error.ExpectedFailure else |_| {}
    try std.testing.expect(safety[0] != 0);
    try tmp.dir.access(io, "account-2.pyrois", .{});
    try tmp.dir.deleteDir(io, Store.uid_watermark);
    try Backups.deleteAccount(&store, preview, &safety);
    try std.testing.expect(store.getById(2) == null);
    try std.testing.expectError(error.FileNotFound, tmp.dir.access(io, "account-2.pyrois", .{}));
    const dir = try tmp.dir.openDir(io, "backups", .{});
    defer dir.close(io);
    var package = try Backups.load(a, io, dir, std.mem.sliceTo(&safety, 0), &assets);
    defer package.deinit(a);
    try std.testing.expectEqualSlices(u8, original, package.bytes[Backups.header_size..]);
    var reopened = try Store.open(a, io, tmp.dir, &assets);
    defer reopened.deinit();
    try std.testing.expectEqual(3, (try reopened.createOrLogin("fresh", "test-pass")).data.id);
    var result: Backups.RestoreResult = .{};
    try restoreSaved(&reopened, &package, &result);
    const restored = try Store.readRecord(a, io, tmp.dir, 2, &assets);
    defer Store.destroyRecord(a, restored);
    try std.testing.expectEqual(23, restored.data.player.?.avatars.items[0].level);
    var current = try Store.open(a, io, tmp.dir, &assets);
    defer current.deinit();
    const again = try Backups.inspectDeletion(a, io, tmp.dir, &assets, Backups.summarize(current.getById(2).?));
    try Backups.deleteAccount(&current, again, &safety);
    try std.testing.expectEqual(4, (try current.createOrLogin("deleted", "test-new")).data.id);
    try std.testing.expectError(error.AccountNameConflict, restoreSaved(&current, &package, &result));
    const still_neighbor = try tmp.dir.readFileAlloc(io, "account-1.pyrois", a, .unlimited);
    defer a.free(still_neighbor);
    try std.testing.expectEqualSlices(u8, neighbor, still_neighbor);
}

test "backing up a clean account preserves its original wire bytes and current package on read failure" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var assets = try assetsLoad();
    defer assets.deinit();
    var source = try Store.open(a, io, tmp.dir, &assets);
    defer source.deinit();
    _ = try source.createOrLogin("test-wire", "test-password");
    const path = "account-1.pyrois";
    const saved = try tmp.dir.readFileAlloc(io, path, a, .unlimited);
    defer a.free(saved);
    const original = try std.mem.concat(a, u8, &.{ saved, "\x80\xe2\x09\x07" }); // unknown field 20000
    defer a.free(original);
    std.mem.writeInt(u32, original[12..16], @intCast(original.len - Store.header_size), .little);
    try tmp.dir.writeFile(io, .{ .sub_path = path, .data = original });

    var store = try Store.open(a, io, tmp.dir, &assets);
    defer store.deinit();
    _ = try Backups.create(&store, 1, true);
    const disk = try tmp.dir.readFileAlloc(io, path, a, .unlimited);
    defer a.free(disk);
    try std.testing.expect(std.mem.eql(u8, original, disk));
    const dir = try tmp.dir.openDir(io, "backups", .{});
    defer dir.close(io);
    var package = try Backups.load(a, io, dir, "current-1.pbackup", &assets);
    defer package.deinit(a);
    try std.testing.expect(std.mem.eql(u8, original, package.bytes[Backups.header_size..]));

    try tmp.dir.writeFile(io, .{ .sub_path = path, .data = "damaged" });
    try std.testing.expectError(error.InvalidSaveHeader, Backups.create(&store, 1, true));
    const retained = try dir.readFileAlloc(io, "current-1.pbackup", a, .unlimited);
    defer a.free(retained);
    try std.testing.expect(std.mem.eql(u8, package.bytes, retained));
}

test "account packages restore complete player content, preserve target credentials and keep safety copy" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var assets = try assetsLoad();
    defer assets.deinit();
    var store = try Store.open(a, io, tmp.dir, &assets);
    defer store.deinit();
    const record = try store.createOrLogin("test-backup", "test-original");
    const player = try store.ensurePlayer(record);
    player.avatars.items[0].level = 23;
    player.avatars.items[0].exp = 42;
    record.dirty = true;
    try std.testing.expectEqual(1, try Backups.create(&store, null, false));
    const dir = try tmp.dir.openDir(io, "backups", .{ .iterate = true });
    defer dir.close(io);
    var listing = try Backups.list(a, io, dir, &assets);
    defer listing.deinit();
    try std.testing.expectEqual(1, listing.entries.len);
    try std.testing.expectEqual(67, listing.entries[0].summary.?.avatars);
    var package = try Backups.load(a, io, dir, listing.entries[0].filename, &assets);
    defer package.deinit(a);
    try std.testing.expectEqual(record.data.id, package.summary.uid);
    try std.testing.expectEqualStrings(record.data.name, std.mem.sliceTo(&package.summary.name, 0));
    try std.testing.expect(package.summary.created_ms != 0);
    try std.testing.expectEqual(player.weapons.items.len, package.summary.weapons);
    try std.testing.expectEqual(player.equipment.items.len, package.summary.discs);
    const saved = try tmp.dir.statFile(io, "account-1.pyrois", .{});
    try std.testing.expectEqual(saved.size, package.bytes.len - Backups.header_size);
    try Backups.exportPackage(io, tmp.dir, "exported.pbackup", &package);
    try std.testing.expectError(error.PathAlreadyExists, Backups.exportPackage(io, tmp.dir, "exported.pbackup", &package));
    const exported = try tmp.dir.readFileAlloc(io, "exported.pbackup", a, .unlimited);
    defer a.free(exported);
    try std.testing.expectEqualSlices(u8, package.bytes, exported);

    // Password change after the backup. Restore must keep these.
    const current_hash = try record.arena.allocator().dupe(u8, &(@as([32]u8, @splat(0x71))));
    record.data.password_hash = current_hash;
    record.data.player.?.avatars.items[0].level = 45;
    try store.save(record);
    var result: Backups.RestoreResult = .{};
    try restoreSaved(&store, &package, &result);
    try std.testing.expect(result.safety_name[0] != 0);
    var reopened = try Store.open(a, io, tmp.dir, &assets);
    defer reopened.deinit();
    const restored = reopened.getById(record.data.id).?;
    try std.testing.expectEqualSlices(u8, current_hash, restored.data.password_hash);
    try std.testing.expectEqual(23, restored.data.player.?.avatars.items[0].level);
    try std.testing.expectEqual(42, restored.data.player.?.avatars.items[0].exp);
    var safety = try Backups.load(a, io, dir, std.mem.sliceTo(&result.safety_name, 0), &assets);
    defer safety.deinit(a);
    try std.testing.expectEqual(45, safety.record.data.player.?.avatars.items[0].level);
    var target = try Backups.Target.open(a, io, tmp.dir, &assets, &package);
    defer target.deinit();
    try Backups.restore(&target, &package, .{ .restore_credentials = true }, &result);
    var with_original_credentials = try Store.open(a, io, tmp.dir, &assets);
    defer with_original_credentials.deinit();
    const original_credentials = with_original_credentials.getById(1).?;
    try std.testing.expectEqualSlices(u8, package.record.data.password_hash, original_credentials.data.password_hash);
    try std.testing.expectEqualSlices(u8, package.record.data.salt, original_credentials.data.salt);
    try std.testing.expectEqualStrings(package.record.data.token, original_credentials.data.token);
}

test "new account import uses package identity, conflicts do not change existing files" {
    var source = std.testing.tmpDir(.{ .iterate = true });
    defer source.cleanup();
    var target = std.testing.tmpDir(.{ .iterate = true });
    defer target.cleanup();
    var assets = try assetsLoad();
    defer assets.deinit();
    var store = try Store.open(a, io, source.dir, &assets);
    defer store.deinit();
    const original = try store.createOrLogin("test-import", "test-password");
    _ = try store.ensurePlayer(original);
    _ = try store.createOrLogin("test-no-player", "test-password");
    {
        // Automatic shutdown backup uses the executor's existing lease without
        // reacquiring it. Other writers remain blocked for this entire operation.
        var lease = try Store.Lease.acquire(io, source.dir);
        defer lease.release(io);
        try std.testing.expectEqual(2, try Backups.create(&store, null, true));
        try std.testing.expectError(error.DataDirectoryInUse, Store.Lease.acquire(io, source.dir));
    }
    const dir = try source.dir.openDir(io, "backups", .{ .iterate = true });
    defer dir.close(io);
    var package = try Backups.load(a, io, dir, "current-1.pbackup", &assets);
    defer package.deinit(a);
    var import_target = try Backups.Target.open(a, io, target.dir, &assets, &package);
    defer import_target.deinit();
    try std.testing.expect(!(try import_target.preview(&package)).replaces_existing);
    var result: Backups.RestoreResult = .{};
    // A file appearing after preview is still a conflict, never an overwrite.
    try target.dir.writeFile(io, .{ .sub_path = "account-1.pyrois", .data = "competing account payload" });
    try std.testing.expectError(error.PathAlreadyExists, Backups.restore(&import_target, &package, .{}, &result));
    const competing = try target.dir.readFileAlloc(io, "account-1.pyrois", a, .unlimited);
    defer a.free(competing);
    try std.testing.expectEqualStrings("competing account payload", competing);
    try target.dir.rename("account-1.pyrois", target.dir, "competing-file.saved", io);
    try Backups.restore(&import_target, &package, .{}, &result);
    try std.testing.expectEqual(0, result.safety_name[0]);
    var imported = try Store.open(a, io, target.dir, &assets);
    defer imported.deinit();
    try std.testing.expectEqualStrings(original.data.token, imported.getById(1).?.data.token);
    const before = try target.dir.readFileAlloc(io, "account-1.pyrois", a, .unlimited);
    defer a.free(before);
    package.record.data.name = "different-account";
    try std.testing.expectError(error.AccountUidConflict, restoreSaved(&imported, &package, &result));
    package.record.data.name = original.data.name;
    package.record.data.id = 99;
    try std.testing.expectError(error.AccountNameConflict, restoreSaved(&imported, &package, &result));
    const after = try target.dir.readFileAlloc(io, "account-1.pyrois", a, .unlimited);
    defer a.free(after);
    try std.testing.expectEqualSlices(u8, before, after);
    try std.testing.expectError(error.FileNotFound, target.dir.openDir(io, "backups", .{}));
}

test "backup rejects tampering, lengths, unknown container and account schemas; listing preserves bad entry" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var assets = try assetsLoad();
    defer assets.deinit();
    var store = try Store.open(a, io, tmp.dir, &assets);
    defer store.deinit();
    _ = try store.createOrLogin("test-validation", "test-password");
    _ = try Backups.create(&store, 1, true);
    const dir = try tmp.dir.openDir(io, "backups", .{ .iterate = true });
    defer dir.close(io);
    const valid = try dir.readFileAlloc(io, "current-1.pbackup", a, .unlimited);
    defer a.free(valid);
    const bytes = try a.dupe(u8, valid);
    defer a.free(bytes);
    bytes[bytes.len - 1] ^= 1;
    try dir.writeFile(io, .{ .sub_path = "bad.pbackup", .data = bytes });
    try std.testing.expectError(error.BackupHashMismatch, Backups.load(a, io, dir, "bad.pbackup", &assets));
    @memcpy(bytes, valid);
    bytes[8] = 99;
    try dir.writeFile(io, .{ .sub_path = "bad.pbackup", .data = bytes });
    try std.testing.expectError(error.UnsupportedBackupVersion, Backups.load(a, io, dir, "bad.pbackup", &assets));
    @memcpy(bytes, valid);
    bytes[12] ^= 1;
    try dir.writeFile(io, .{ .sub_path = "bad.pbackup", .data = bytes });
    try std.testing.expectError(error.InvalidBackupLength, Backups.load(a, io, dir, "bad.pbackup", &assets));
    @memcpy(bytes, valid);
    bytes[Backups.header_size + 8] = 99;
    std.crypto.hash.sha2.Sha256.hash(bytes[Backups.header_size..], bytes[28..60], .{});
    try dir.writeFile(io, .{ .sub_path = "bad.pbackup", .data = bytes });
    try std.testing.expectError(error.UnsupportedSchemaVersion, Backups.load(a, io, dir, "bad.pbackup", &assets));
    var listing = try Backups.list(a, io, dir, &assets);
    defer listing.deinit();
    try std.testing.expectEqual(2, listing.entries.len);
    var bad_count: usize = 0;
    for (listing.entries) |entry| if (entry.failure != null) {
        bad_count += 1;
    };
    try std.testing.expectEqual(1, bad_count);
}

test "failed safety copy leaves target save intact and never reports successful recovery path" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var assets = try assetsLoad();
    defer assets.deinit();
    var store = try Store.open(a, io, tmp.dir, &assets);
    defer store.deinit();
    _ = try store.createOrLogin("test-failure", "test-password");
    _ = try Backups.create(&store, 1, true);
    var dir = try tmp.dir.openDir(io, "backups", .{});
    var package = try Backups.load(a, io, dir, "current-1.pbackup", &assets);
    defer package.deinit(a);
    dir.close(io);
    try tmp.dir.rename("backups", tmp.dir, "saved-backups", io);
    try tmp.dir.writeFile(io, .{ .sub_path = "backups", .data = "blocking file payload" });
    const before = try tmp.dir.readFileAlloc(io, "account-1.pyrois", a, .unlimited);
    defer a.free(before);
    var result: Backups.RestoreResult = .{};
    if (restoreSaved(&store, &package, &result)) |_| return error.ExpectedFailure else |_| {}
    try std.testing.expectEqual(0, result.safety_name[0]);
    const after = try tmp.dir.readFileAlloc(io, "account-1.pyrois", a, .unlimited);
    defer a.free(after);
    try std.testing.expectEqualSlices(u8, before, after);
}

test "failed restore replacement preserves original and reports usable safety package then retries" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var assets = try assetsLoad();
    defer assets.deinit();
    var store = try Store.open(a, io, tmp.dir, &assets);
    defer store.deinit();
    const record = try store.createOrLogin("test-atomic-restore", "test-password");
    const player = try store.ensurePlayer(record);
    player.city_time.minutes = 700;
    record.dirty = true;
    _ = try Backups.create(&store, 1, true);
    const dir = try tmp.dir.openDir(io, "backups", .{});
    defer dir.close(io);
    var package = try Backups.load(a, io, dir, "current-1.pbackup", &assets);
    defer package.deinit(a);
    player.city_time.minutes = 800;
    try store.save(record);
    const before = try tmp.dir.readFileAlloc(io, "account-1.pyrois", a, .unlimited);
    defer a.free(before);
    var failing_vtable = io.vtable.*;
    failing_vtable.dirRename = struct {
        fn fail(_: ?*anyopaque, _: std.Io.Dir, _: []const u8, _: std.Io.Dir, _: []const u8) std.Io.Dir.RenameError!void {
            return error.AccessDenied;
        }
    }.fail;
    store.io = .{ .userdata = io.userdata, .vtable = &failing_vtable };
    var result: Backups.RestoreResult = .{};
    try std.testing.expectError(error.AccessDenied, restoreSaved(&store, &package, &result));
    try std.testing.expect(result.safety_name[0] != 0);
    var safety = try Backups.load(a, io, dir, std.mem.sliceTo(&result.safety_name, 0), &assets);
    defer safety.deinit(a);
    try std.testing.expectEqual(800, safety.record.data.player.?.city_time.minutes);
    const after = try tmp.dir.readFileAlloc(io, "account-1.pyrois", a, .unlimited);
    defer a.free(after);
    try std.testing.expectEqualSlices(u8, before, after);
    store.io = io;
    try restoreSaved(&store, &package, &result);
    var reopened = try Store.open(a, io, tmp.dir, &assets);
    defer reopened.deinit();
    try std.testing.expectEqual(700, reopened.getById(1).?.data.player.?.city_time.minutes);
}

test "damaged target requires explicit package credentials and retains raw bytes through failed replacement and retry" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var assets = try assetsLoad();
    defer assets.deinit();
    var store = try Store.open(a, io, tmp.dir, &assets);
    defer store.deinit();
    const record = try store.createOrLogin("test-damaged-restore", "test-original");
    const player = try store.ensurePlayer(record);
    player.city_time.minutes = 777;
    record.dirty = true;
    _ = try Backups.create(&store, 1, true);
    const directory = try tmp.dir.openDir(io, "backups", .{ .iterate = true });
    defer directory.close(io);
    var package = try Backups.load(a, io, directory, "current-1.pbackup", &assets);
    defer package.deinit(a);
    const damaged = "truncated save payload\x00\xFF";
    try tmp.dir.writeFile(io, .{ .sub_path = "account-1.pyrois", .data = damaged });
    try std.testing.expectError(error.InvalidSaveHeader, Store.open(a, io, tmp.dir, &assets));
    var target = try Backups.Target.open(a, io, tmp.dir, &assets, &package);
    defer target.deinit();
    const preview = try target.preview(&package);
    try std.testing.expect(preview.replaces_existing);
    try std.testing.expectEqual(error.InvalidSaveHeader, preview.target_damaged.?);
    var result: Backups.RestoreResult = .{};
    try std.testing.expectError(error.DamagedTargetRequiresPackageCredentials, Backups.restore(&target, &package, .{}, &result));
    try std.testing.expectEqual(0, result.safety_name[0]);
    var failing_vtable = io.vtable.*;
    failing_vtable.dirRename = struct {
        fn fail(_: ?*anyopaque, _: std.Io.Dir, _: []const u8, _: std.Io.Dir, _: []const u8) std.Io.Dir.RenameError!void {
            return error.AccessDenied;
        }
    }.fail;
    target.store.io = .{ .userdata = io.userdata, .vtable = &failing_vtable };
    try std.testing.expectError(error.AccessDenied, Backups.restore(&target, &package, .{ .restore_credentials = true }, &result));
    try std.testing.expect(result.safety_raw);
    const safety_name = std.mem.sliceTo(&result.safety_name, 0);
    try std.testing.expect(std.mem.startsWith(u8, safety_name, "before-restore-1-"));
    try std.testing.expect(std.mem.endsWith(u8, safety_name, ".pyrois.raw"));
    const saved_original = try directory.readFileAlloc(io, safety_name, a, .unlimited);
    defer a.free(saved_original);
    try std.testing.expectEqualSlices(u8, damaged, saved_original);
    const unchanged = try tmp.dir.readFileAlloc(io, "account-1.pyrois", a, .unlimited);
    defer a.free(unchanged);
    try std.testing.expectEqualSlices(u8, damaged, unchanged);
    target.store.io = io;
    try Backups.restore(&target, &package, .{ .restore_credentials = true }, &result);
    var reopened = try Store.open(a, io, tmp.dir, &assets);
    defer reopened.deinit();
    const restored = try reopened.createOrLogin("test-damaged-restore", "test-original");
    try std.testing.expectEqual(777, restored.data.player.?.city_time.minutes);
    try std.testing.expectEqualStrings(package.record.data.token, restored.data.token);
}

test "damaged restore never skips unrelated bad saves or accepts another valid identity in target filename" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var assets = try assetsLoad();
    defer assets.deinit();
    var store = try Store.open(a, io, tmp.dir, &assets);
    defer store.deinit();
    _ = try store.createOrLogin("test-recovery-target", "test-password");
    _ = try store.createOrLogin("test-other-account", "test-password");
    _ = try Backups.create(&store, 1, true);
    const dir = try tmp.dir.openDir(io, "backups", .{});
    defer dir.close(io);
    var package = try Backups.load(a, io, dir, "current-1.pbackup", &assets);
    defer package.deinit(a);
    const other = try tmp.dir.readFileAlloc(io, "account-2.pyrois", a, .unlimited);
    defer a.free(other);
    // A known header declaring another schema needs a compatible reader.
    const newer = try a.dupe(u8, package.bytes[Backups.header_size..]);
    defer a.free(newer);
    std.mem.writeInt(u32, newer[8..12], Store.schema_version + 1, .little);
    try tmp.dir.writeFile(io, .{ .sub_path = "account-1.pyrois", .data = newer });
    if (Backups.Target.open(a, io, tmp.dir, &assets, &package)) |value| {
        var target = value;
        target.deinit();
        return error.NewerSchemaOfferedAsDamaged;
    } else |err| try std.testing.expectEqual(error.UnsupportedSchemaVersion, err);
    // Valid content with another UID in this path is a conflict, not damage.
    try tmp.dir.writeFile(io, .{ .sub_path = "account-1.pyrois", .data = other });
    try std.testing.expectError(error.AccountUidConflict, Backups.Target.open(a, io, tmp.dir, &assets, &package));
    const corrupt = "corrupt target payload";
    try tmp.dir.writeFile(io, .{ .sub_path = "account-1.pyrois", .data = corrupt });
    try tmp.dir.writeFile(io, .{ .sub_path = "account-2.pyrois", .data = "corrupt unrelated account" });
    try std.testing.expectError(error.InvalidSaveHeader, Backups.Target.open(a, io, tmp.dir, &assets, &package));
    const unchanged = try tmp.dir.readFileAlloc(io, "account-1.pyrois", a, .unlimited);
    defer a.free(unchanged);
    try std.testing.expectEqualSlices(u8, corrupt, unchanged);
}

test "cached package is revalidated against current assets before preview or any restore write" {
    var source = std.testing.tmpDir(.{ .iterate = true });
    defer source.cleanup();
    var destination = std.testing.tmpDir(.{ .iterate = true });
    defer destination.cleanup();
    var current_assets = try assetsLoad();
    defer current_assets.deinit();
    // Both template sets are valid. Only the previously selected set contains
    // this obsolete avatar; the destination directory never changes.
    const old_avatars = try a.alloc(game.Assets.Avatar, current_assets.avatars.len + 1);
    defer a.free(old_avatars);
    @memcpy(old_avatars[0..current_assets.avatars.len], current_assets.avatars);
    const obsolete_id: u32 = 900001;
    try std.testing.expect(current_assets.findAvatar(obsolete_id) == null);
    old_avatars[old_avatars.len - 1] = .{ .id = obsolete_id, .camp = 1, .audio_event_replace_param = "test" };
    var old_assets = current_assets; // borrowed tables/arena; only current_assets owns them
    old_assets.avatars = old_avatars;
    try old_assets.validate();
    try current_assets.validate();
    var source_store = try Store.open(a, io, source.dir, &old_assets);
    defer source_store.deinit();
    const source_record = try source_store.createOrLogin("test-template-change", "test-old-password");
    const source_player = try source_store.ensurePlayer(source_record);
    try source_player.avatars.append(source_record.arena.allocator(), .{
        .id = @fromBackingInt(obsolete_id),
        .level = 1,
        .rank = 1,
        .skills = .{ .common = 1, .special = 1, .evade = 1, .cooperate = 1, .unique = 1, .core = 1, .assist = 1 },
    });
    try source_player.validate(&old_assets);
    source_record.dirty = true;
    _ = try Backups.create(&source_store, 1, true);
    const packages = try source.dir.openDir(io, "backups", .{});
    defer packages.close(io);
    var package = try Backups.load(a, io, packages, "current-1.pbackup", &old_assets);
    defer package.deinit(a);
    var destination_store = try Store.open(a, io, destination.dir, &current_assets);
    defer destination_store.deinit();
    const destination_record = try destination_store.createOrLogin("test-template-change", "test-current-password");
    _ = try destination_store.ensurePlayer(destination_record);
    {
        var old_target = try Backups.Target.open(a, io, destination.dir, &old_assets, &package);
        defer old_target.deinit();
        const preview = try old_target.preview(&package);
        try std.testing.expect(preview.replaces_existing and preview.target_damaged == null);
    }
    const original = try destination.dir.readFileAlloc(io, "account-1.pyrois", a, .unlimited);
    defer a.free(original);
    var current_target = try Backups.Target.open(a, io, destination.dir, &current_assets, &package);
    defer current_target.deinit();
    try std.testing.expect(current_target.damaged == null);
    try std.testing.expectError(error.UnknownTemplate, current_target.preview(&package));
    for ([_]bool{ false, true }) |restore_credentials| {
        var result: Backups.RestoreResult = .{};
        try std.testing.expectError(error.UnknownTemplate, Backups.restore(&current_target, &package, .{ .restore_credentials = restore_credentials }, &result));
        try std.testing.expectEqual(0, result.safety_name[0]);
    }
    const after = try destination.dir.readFileAlloc(io, "account-1.pyrois", a, .unlimited);
    defer a.free(after);
    try std.testing.expectEqualSlices(u8, original, after);
    try std.testing.expectError(error.FileNotFound, destination.dir.openDir(io, "backups", .{}));
}

test "createNamed accepts 64-byte ASCII and 21-CJK-char backup labels" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var assets = try assetsLoad();
    defer assets.deinit();
    var lease = try Store.Lease.acquire(io, tmp.dir);
    defer lease.release(io);
    var store = try Store.open(a, io, tmp.dir, &assets);
    defer store.deinit();
    const record = try store.createOrLogin("max-label", "test-pass");
    _ = try store.ensurePlayer(record);
    try store.save(record);

    const ascii_64: [64]u8 = @splat('a');
    var cjk_21: [63]u8 = undefined;
    for (0..21) |i| @memcpy(cjk_21[i * 3 ..][0..3], "备");
    try std.testing.expectEqual(@as(usize, 1), try Backups.createNamed(&store, record.data.id, false, &ascii_64));
    try std.testing.expectEqual(@as(usize, 1), try Backups.createNamed(&store, record.data.id, false, &cjk_21));

    const dir = try tmp.dir.openDir(io, "backups", .{ .iterate = true });
    defer dir.close(io);
    var listing = try Backups.list(a, io, dir, &assets);
    defer listing.deinit();
    try std.testing.expectEqual(@as(usize, 2), listing.entries.len);
    var found_ascii = false;
    var found_cjk = false;
    for (listing.entries) |entry| {
        const label = Backups.extractLabel(entry.filename) orelse continue;
        if (std.mem.eql(u8, label, &ascii_64)) found_ascii = true;
        if (std.mem.eql(u8, label, &cjk_21)) found_cjk = true;
    }
    try std.testing.expect(found_ascii and found_cjk);
}

test "importAsNew allocates next UID on UID or name conflicts without overwriting existing saves" {
    var source = std.testing.tmpDir(.{ .iterate = true });
    defer source.cleanup();
    var target = std.testing.tmpDir(.{ .iterate = true });
    defer target.cleanup();
    var assets = try assetsLoad();
    defer assets.deinit();

    // Source directory has Alice (UID 1 with progress) and NoPlayer (UID 2 without player).
    var source_store = try Store.open(a, io, source.dir, &assets);
    defer source_store.deinit();
    const alice = try source_store.createOrLogin("Alice", "alice-pass");
    const alice_player = try source_store.ensurePlayer(alice);
    alice_player.avatars.items[0].level = 37;
    alice_player.city_time = .{ .minutes = 640, .day = 4 };
    try alice_player.equipment.append(alice.arena.allocator(), .{
        .uid = @fromBackingInt(@as(u32, 0x20001)),
        .id = @fromBackingInt(@as(u32, 31041)),
        .level = 15,
        .star = 5,
    });
    alice_player.avatars.items[0].equipment.one = .fromUid(@fromBackingInt(@as(u32, 0x20001)));
    alice_player.avatars.items[0].weapon_uid = .fromUid(alice_player.weapons.items[0].uid);
    try alice_player.quick_teams.append(alice.arena.allocator(), .{
        .name = try alice.arena.allocator().dupe(u8, "SquadOne"),
        .first = alice_player.avatars.items[0].id,
    });
    alice.dirty = true;
    _ = try source_store.createOrLogin("NoPlayer", "np-pass");
    try std.testing.expectEqual(2, try Backups.create(&source_store, null, true));

    const source_backups = try source.dir.openDir(io, "backups", .{});
    defer source_backups.close(io);
    var alice_pkg = try Backups.load(a, io, source_backups, "current-1.pbackup", &assets);
    defer alice_pkg.deinit(a);
    var np_pkg = try Backups.load(a, io, source_backups, "current-2.pbackup", &assets);
    defer np_pkg.deinit(a);
    const orig_alice_token = try a.dupe(u8, alice_pkg.record.data.token);
    defer a.free(orig_alice_token);

    // Target directory already has Bob on UID 1.
    var target_lease = try Store.Lease.acquire(io, target.dir);
    defer target_lease.release(io);
    var target_store = try Store.open(a, io, target.dir, &assets);
    defer target_store.deinit();
    _ = try target_store.createOrLogin("Bob", "bob-pass");
    const bob_bytes = try target.dir.readFileAlloc(io, "account-1.pyrois", a, .unlimited);
    defer a.free(bob_bytes);

    // Same-UID overwrite path still blocks on UID conflict.
    try std.testing.expectError(error.AccountUidConflict, Backups.Target.open(a, io, target.dir, &assets, &alice_pkg));

    // Preview detects next_uid = 2 and no name conflict with "Alice".
    const preview1 = try Backups.previewImportAsNew(a, io, target.dir, &assets, &alice_pkg);
    try std.testing.expectEqual(@as(u32, 2), preview1.next_uid);
    try std.testing.expect(!preview1.package_name_conflict);

    // Import Alice as UID 2 keeping package password (token must rotate).
    const res1 = try Backups.importAsNew(&target_store, &alice_pkg, .{});
    try std.testing.expectEqual(@as(u32, 2), res1.uid);
    try std.testing.expectEqualStrings("Alice", std.mem.sliceTo(&res1.name, 0));
    try std.testing.expect(!res1.used_custom_password);
    try std.testing.expectEqual(@as(u32, 1), alice_pkg.record.data.id);
    try std.testing.expectEqual(@as(u32, 1), @backingInt(alice_pkg.record.data.player.?.uid));

    // Account 1 ("Bob") must be byte-for-byte untouched.
    const bob_after = try target.dir.readFileAlloc(io, "account-1.pyrois", a, .unlimited);
    defer a.free(bob_after);
    try std.testing.expectEqualSlices(u8, bob_bytes, bob_after);

    // Name conflict now triggers for Alice; custom name & password allocate UID 3.
    const preview2 = try Backups.previewImportAsNew(a, io, target.dir, &assets, &alice_pkg);
    try std.testing.expectEqual(@as(u32, 3), preview2.next_uid);
    try std.testing.expect(preview2.package_name_conflict);
    try std.testing.expectError(error.AccountNameConflict, Backups.importAsNew(&target_store, &alice_pkg, .{}));

    try std.testing.expectError(error.InvalidAccountName, Backups.importAsNew(&target_store, &alice_pkg, .{ .name = "" }));
    const too_long: [32]u8 = @splat('x');
    try std.testing.expectError(error.NameTooLong, Backups.importAsNew(&target_store, &alice_pkg, .{ .name = &too_long }));
    try std.testing.expectError(error.InvalidPassword, Backups.importAsNew(&target_store, &alice_pkg, .{ .name = "AliceClone", .password = "" }));

    const res2 = try Backups.importAsNew(&target_store, &alice_pkg, .{ .name = "AliceClone", .password = "new-clone-pass" });
    try std.testing.expectEqual(@as(u32, 3), res2.uid);
    try std.testing.expectEqualStrings("AliceClone", std.mem.sliceTo(&res2.name, 0));
    try std.testing.expect(res2.used_custom_password);

    // Player-less account package imports cleanly as UID 4.
    const res3 = try Backups.importAsNew(&target_store, &np_pkg, .{});
    try std.testing.expectEqual(@as(u32, 4), res3.uid);

    // Unexpected file occupying next UID must fail without modifying store.next_id or overwriting file.
    try target.dir.writeFile(io, .{ .sub_path = "account-5.pyrois", .data = "occupying save" });
    try std.testing.expectError(error.PathAlreadyExists, Backups.importAsNew(&target_store, &np_pkg, .{ .name = "BlockedFive" }));
    try std.testing.expectEqual(@as(u64, 5), target_store.next_id);
    const occupied = try target.dir.readFileAlloc(io, "account-5.pyrois", a, .unlimited);
    defer a.free(occupied);
    try std.testing.expectEqualStrings("occupying save", occupied);
    try target.dir.deleteFile(io, "account-5.pyrois");

    // Reopen from disk and authenticate both original-password and custom-password imports.
    var reopened = try Store.open(a, io, target.dir, &assets);
    defer reopened.deinit();
    const loaded_alice = try reopened.createOrLogin("Alice", "alice-pass");
    try std.testing.expectEqual(@as(u32, 2), loaded_alice.data.id);
    try std.testing.expectEqual(@as(u32, 2), @backingInt(loaded_alice.data.player.?.uid));
    try std.testing.expect(!std.mem.eql(u8, orig_alice_token, loaded_alice.data.token));
    try std.testing.expectEqual(@as(u32, 37), loaded_alice.data.player.?.avatars.items[0].level);
    try std.testing.expectEqual(@as(u32, 640), loaded_alice.data.player.?.city_time.minutes);
    try std.testing.expectEqual(@as(usize, 1), loaded_alice.data.player.?.equipment.items.len);
    try std.testing.expectEqualStrings("SquadOne", loaded_alice.data.player.?.quick_teams.items[0].name);

    try std.testing.expectError(error.WrongPassword, reopened.createOrLogin("AliceClone", "alice-pass"));
    const loaded_clone = try reopened.createOrLogin("AliceClone", "new-clone-pass");
    try std.testing.expectEqual(@as(u32, 3), loaded_clone.data.id);
    try std.testing.expectEqual(@as(u32, 3), @backingInt(loaded_clone.data.player.?.uid));
    try std.testing.expectEqual(@as(u32, 37), loaded_clone.data.player.?.avatars.items[0].level);

    const loaded_np = try reopened.createOrLogin("NoPlayer", "np-pass");
    try std.testing.expectEqual(@as(u32, 4), loaded_np.data.id);
    try std.testing.expect(loaded_np.data.player == null);

    // Deleting highest UID 4 persists uid_watermark so the next importAsNew allocates UID 5 (never reuses 4).
    const deletion = try Backups.inspectDeletion(a, io, target.dir, &assets, Backups.summarize(loaded_np));
    var safety: [128:0]u8 = @splat(0);
    try Backups.deleteAccount(&reopened, deletion, &safety);
    var after_delete = try Store.open(a, io, target.dir, &assets);
    defer after_delete.deinit();
    const res4 = try Backups.importAsNew(&after_delete, &np_pkg, .{});
    try std.testing.expectEqual(@as(u32, 5), res4.uid);
}

test "exportBytes writes absolute paths and preserves existing files without overwrite" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir_abs = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(dir_abs);
    const dest_abs = try std.fs.path.join(a, &.{ dir_abs, "exported-backup.pbackup" });
    defer a.free(dest_abs);

    try Backups.exportBytes(io, std.Io.Dir.cwd(), dest_abs, "backup-payload-v1");
    const written = try tmp.dir.readFileAlloc(io, "exported-backup.pbackup", a, .limited(1024));
    defer a.free(written);
    try std.testing.expectEqualStrings("backup-payload-v1", written);

    try std.testing.expectError(error.PathAlreadyExists, Backups.exportBytes(io, std.Io.Dir.cwd(), dest_abs, "overwrite-attempt"));
    const preserved = try tmp.dir.readFileAlloc(io, "exported-backup.pbackup", a, .limited(1024));
    defer a.free(preserved);
    try std.testing.expectEqualStrings("backup-payload-v1", preserved);
}

fn loadAndListBackupOomCase(allocator: std.mem.Allocator, backups_dir: std.Io.Dir, assets: *const game.Assets) !void {
    var pkg = try Backups.load(allocator, io, backups_dir, "current-1.pbackup", assets);
    defer pkg.deinit(allocator);
    try std.testing.expectEqual(@as(u32, 1), pkg.summary.uid);

    var listing = try Backups.list(allocator, io, backups_dir, assets);
    defer listing.deinit();
    try std.testing.expectEqual(@as(usize, 2), listing.entries.len);
}

test "pbackup rejects truncated envelopes, illegal lengths, checksum/inner tampering, and leaks nothing on OOM" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var assets = try assetsLoad();
    defer assets.deinit();

    var store = try Store.open(a, io, tmp.dir, &assets);
    defer store.deinit();
    const record = try store.createOrLogin("backup-stress", "pass-stress");
    _ = try store.ensurePlayer(record);
    try store.saveSynced(record);
    _ = try Backups.create(&store, 1, true);

    const dir = try tmp.dir.openDir(io, "backups", .{ .iterate = true });
    defer dir.close(io);
    const valid = try dir.readFileAlloc(io, "current-1.pbackup", a, .unlimited);
    defer a.free(valid);

    // 1. Truncated headers (0..header_size-1), header-only (60B), truncated payload, extra trailing byte.
    for ([_]usize{ 0, 1, 7, 8, 12, 20, 28, Backups.header_size - 1 }) |cut| {
        try dir.writeFile(io, .{ .sub_path = "malformed.pbackup", .data = valid[0..cut] });
        try std.testing.expectError(error.InvalidBackupHeader, Backups.load(a, io, dir, "malformed.pbackup", &assets));
    }
    try dir.writeFile(io, .{ .sub_path = "malformed.pbackup", .data = valid[0..Backups.header_size] });
    try std.testing.expectError(error.InvalidBackupLength, Backups.load(a, io, dir, "malformed.pbackup", &assets));
    try dir.writeFile(io, .{ .sub_path = "malformed.pbackup", .data = valid[0 .. valid.len - 1] });
    try std.testing.expectError(error.InvalidBackupLength, Backups.load(a, io, dir, "malformed.pbackup", &assets));

    const with_extra = try std.mem.concat(a, u8, &.{ valid, "\x00" });
    defer a.free(with_extra);
    try dir.writeFile(io, .{ .sub_path = "malformed.pbackup", .data = with_extra });
    try std.testing.expectError(error.InvalidBackupLength, Backups.load(a, io, dir, "malformed.pbackup", &assets));

    // 2. Bad magic, bad version (0, 2, maxInt(u32)), illegal payload_len (0, -1, +1, maxInt(u64)).
    const mutated = try a.dupe(u8, valid);
    defer a.free(mutated);
    @memcpy(mutated[0..8], "PYBACK00");
    try dir.writeFile(io, .{ .sub_path = "malformed.pbackup", .data = mutated });
    try std.testing.expectError(error.InvalidBackupHeader, Backups.load(a, io, dir, "malformed.pbackup", &assets));

    for ([_]u32{ 0, 2, std.math.maxInt(u32) }) |bad_ver| {
        @memcpy(mutated, valid);
        std.mem.writeInt(u32, mutated[8..12], bad_ver, .little);
        try dir.writeFile(io, .{ .sub_path = "malformed.pbackup", .data = mutated });
        try std.testing.expectError(error.UnsupportedBackupVersion, Backups.load(a, io, dir, "malformed.pbackup", &assets));
    }

    const payload_len: u64 = valid.len - Backups.header_size;
    for ([_]u64{ 0, payload_len - 1, payload_len + 1, std.math.maxInt(u64) }) |bad_len| {
        @memcpy(mutated, valid);
        std.mem.writeInt(u64, mutated[12..20], bad_len, .little);
        try dir.writeFile(io, .{ .sub_path = "malformed.pbackup", .data = mutated });
        try std.testing.expectError(error.InvalidBackupLength, Backups.load(a, io, dir, "malformed.pbackup", &assets));
    }

    // 3. Bad SHA-256 checksum (flip first payload byte, last payload byte, and digest byte).
    for ([_]usize{ Backups.header_size, valid.len - 1, 28, 59 }) |pos| {
        @memcpy(mutated, valid);
        mutated[pos] ^= 0x80;
        try dir.writeFile(io, .{ .sub_path = "malformed.pbackup", .data = mutated });
        try std.testing.expectError(error.BackupHashMismatch, Backups.load(a, io, dir, "malformed.pbackup", &assets));
    }

    // 4. Valid SHA-256 wrapping a corrupt inner .pyrois header -> fails with InvalidSaveHeader.
    {
        var header_only: [Backups.header_size]u8 = undefined;
        @memcpy(header_only[0..8], Backups.magic);
        std.mem.writeInt(u32, header_only[8..12], Backups.version, .little);
        std.mem.writeInt(u64, header_only[12..20], 0, .little);
        std.mem.writeInt(u64, header_only[20..28], 1, .little);
        std.crypto.hash.sha2.Sha256.hash("", header_only[28..60], .{});
        try dir.writeFile(io, .{ .sub_path = "malformed.pbackup", .data = &header_only });
        try std.testing.expectError(error.InvalidSaveHeader, Backups.load(a, io, dir, "malformed.pbackup", &assets));
    }

    // 5. Incremental FailingAllocator injection across Backups.load and Backups.list (with valid + corrupt files).
    try std.testing.checkAllAllocationFailures(a, loadAndListBackupOomCase, .{ dir, &assets });
}

test "deleteBackupFile rejects NTFS ADS colons, traversal, separators, NUL, and non-pbackup extensions" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "valid-1.pbackup", .data = "payload" });

    for ([_][]const u8{
        "",
        "valid-1.txt",
        "foo:bar.pbackup",
        "C:valid-1.pbackup",
        "../valid-1.pbackup",
        "a/b.pbackup",
        "a\\b.pbackup",
        "a\x00b.pbackup",
    }) |bad| {
        try std.testing.expectError(error.InvalidBackupPath, Backups.deleteBackupFile(io, tmp.dir, bad));
    }

    try Backups.deleteBackupFile(io, tmp.dir, "valid-1.pbackup");
    try std.testing.expectError(error.FileNotFound, tmp.dir.statFile(io, "valid-1.pbackup", .{}));
}
