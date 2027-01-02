const std = @import("std");
const Config = @import("config.zig");
const io = std.testing.io;
const allocator = std.testing.allocator;

test "previous packaged asset path follows the new release without rewriting the user's file" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try tmp.dir.realPathFileAlloc(io, ".", allocator);
    defer allocator.free(path);
    const config_file = try std.fs.path.join(allocator, &.{ path, "old.zon" });
    defer allocator.free(config_file);
    for ([_][]const u8{ "assets/cnbeta342", "assets\\cnbeta342", "assets/cnbeta343", "assets\\cnbeta343", "assets/cnbeta345", "assets\\cnbeta345", "assets/cnbeta350", "assets\\cnbeta350" }) |previous| {
        const paths: Config.Paths = .{ .data_dir = "../players", .assets_dir = previous, .keys_path = "test.keys", .client_secret_path = "test.secret" };
        try Config.savePaths(allocator, io, config_file, paths);
        var doc = try Config.readDocument(allocator, io, config_file);
        defer doc.deinit();
        try std.testing.expectEqualStrings("assets/phlegon", doc.paths.assets_dir);
        try std.testing.expectEqualStrings("../players", doc.paths.data_dir);
        const contents = try tmp.dir.readFileAlloc(io, "old.zon", allocator, .limited(4096));
        defer allocator.free(contents);
        try std.testing.expect(std.mem.indexOf(u8, contents, "phlegon") == null);
    }
}

test "empty data override is rejected rather than selecting the working directory" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{
        .sub_path = "phaethon.zon",
        .data = ".{ .keys_path = \"test.keys\", .client_secret_path = \"test.secret\" }",
    });
    const path = try tmp.dir.realPathFileAlloc(io, "phaethon.zon", allocator);
    defer allocator.free(path);

    try std.testing.expectError(error.EmptyConfigurationPath, Config.load(allocator, io, path, ""));
}

test "a drive-relative directory must resolve against its own drive" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const source = ".{ .keys_path = \"keys\", .client_secret_path = \"secret\" }";
    try tmp.dir.writeFile(io, .{ .sub_path = "config.zon", .data = source });
    const path = try tmp.dir.realPathFileAlloc(io, "config.zon", allocator);
    defer allocator.free(path);
    const other = if (std.ascii.toUpper(path[0]) == 'Z') "Y:relative" else "Z:relative";
    const values: Config.Paths = .{ .assets_dir = other, .keys_path = "keys", .client_secret_path = "secret" };

    try std.testing.expectError(error.UnresolvedDriveRelativePath, Config.savePaths(allocator, io, path, values));
    const saved = try tmp.dir.readFileAlloc(io, "config.zon", allocator, .limited(4096));
    defer allocator.free(saved);
    try std.testing.expectEqualStrings(source, saved);
    const cwd = try std.process.currentPathAlloc(io, allocator);
    defer allocator.free(cwd);
    const override = if (std.ascii.toUpper(cwd[0]) == 'Z') "Y:override" else "Z:override";
    try std.testing.expectError(error.UnresolvedDriveRelativePath, Config.load(allocator, io, path, override));

    var bytes: std.Io.Writer.Allocating = .init(allocator);
    defer bytes.deinit();
    try std.zon.stringify.serialize(values, .{}, &bytes.writer);
    try tmp.dir.writeFile(io, .{ .sub_path = "config.zon", .data = bytes.written() });
    try std.testing.expectError(error.UnresolvedDriveRelativePath, Config.load(allocator, io, path, null));

    // A fully qualified path on another drive requires no drive-local cwd.
    // A drive-relative path on the config's own drive uses the config's parent.
    const qualified = try allocator.print("{c}:\\relative", .{other[0]});
    defer allocator.free(qualified);
    var valid = values;
    valid.assets_dir = qualified;
    var local = "d:keys".*;
    if (std.fs.path.parsePathWindows(u8, path).kind == .drive_absolute) {
        local[0] = std.ascii.toLower(path[0]);
        valid.keys_path = &local;
    }
    try Config.savePaths(allocator, io, path, valid);
    var config = try Config.load(allocator, io, path, null);
    defer config.deinit();
    try std.testing.expectEqualStrings(qualified, config.assets_dir);
    const keys = try std.fs.path.join(allocator, &.{ std.fs.path.dirname(path).?, "keys" });
    defer allocator.free(keys);
    try std.testing.expectEqualStrings(keys, config.keys_path.?);
}

test "configuration paths use their file parent and overrides use cwd without leaking long paths" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var config_dir = try tmp.dir.createDirPathOpen(io, "配置 folder", .{});
    defer config_dir.close(io);
    // These are path values only: loading configuration must not open key files.
    // A long value forces multiple arena allocations, including resolved paths.
    const long_keys = comptime blk: {
        @setEvalBranchQuota(10000);
        const segment = "test-segment/";
        var bytes: [segment.len * 512 + "keys.bin".len]u8 = undefined;
        for (0..512) |index| @memcpy(bytes[index * segment.len ..][0..segment.len], segment);
        @memcpy(bytes[segment.len * 512 ..], "keys.bin");
        break :blk bytes;
    };
    try config_dir.writeFile(io, .{
        .sub_path = "phaethon.zon",
        .data = ".{ .data_dir = \"data\", .assets_dir = \"../assets\", .keys_path = \"" ++ long_keys ++ "\", .client_secret_path = \"secret.txt\" }",
    });
    const path = try config_dir.realPathFileAlloc(io, "phaethon.zon", allocator);
    defer allocator.free(path);
    const parent = std.fs.path.dirname(path).?;
    const expected_data = try std.fs.path.join(allocator, &.{ parent, "data" });
    defer allocator.free(expected_data);
    const expected_assets = try std.fs.path.join(allocator, &.{ std.fs.path.dirname(parent).?, "assets" });
    defer allocator.free(expected_assets);
    const expected_secret = try std.fs.path.join(allocator, &.{ parent, "secret.txt" });
    defer allocator.free(expected_secret);

    var config = try Config.load(allocator, io, path, null);
    defer config.deinit();
    try std.testing.expectEqualStrings(expected_data, config.data_dir);
    try std.testing.expectEqualStrings(expected_assets, config.assets_dir);
    try std.testing.expectEqualStrings(expected_secret, config.client_secret_path.?);
    try std.testing.expect(std.mem.startsWith(u8, config.keys_path.?, parent));
    try std.testing.expect(std.mem.endsWith(u8, config.keys_path.?, "keys.bin"));
    try std.testing.expectEqual(parent.len + 1 + long_keys.len, config.keys_path.?.len);

    const cwd = try std.process.currentPathAlloc(io, allocator);
    defer allocator.free(cwd);
    const expected_override = try std.fs.path.join(allocator, &.{ cwd, "test-override" });
    defer allocator.free(expected_override);
    var overridden = try Config.load(allocator, io, path, "test-override");
    defer overridden.deinit();
    try std.testing.expectEqualStrings(expected_override, overridden.data_dir);
    try std.testing.expectEqualStrings(config.assets_dir, overridden.assets_dir);
    try std.testing.expectEqualStrings(config.keys_path.?, overridden.keys_path.?);
    try std.testing.expectEqualStrings(config.client_secret_path.?, overridden.client_secret_path.?);
}

test "malformed ZON releases parsing diagnostics and configuration allocations" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    for ([_][]const u8{
        ".{ .keys_path = ",
        ".{ .keys_path = 17, .client_secret_path = \"test.secret\" }",
    }) |source| {
        try tmp.dir.writeFile(io, .{ .sub_path = "malformed.zon", .data = source });
        const path = try tmp.dir.realPathFileAlloc(io, "malformed.zon", allocator);
        defer allocator.free(path);
        try std.testing.expectError(error.ParseZon, Config.load(allocator, io, path, null));
    }
}

test "path-only save creates and reloads Chinese and space paths without reading private inputs" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var directory = try tmp.dir.createDirPathOpen(io, "配置 路径", .{});
    defer directory.close(io);
    const parent = try directory.realPathFileAlloc(io, ".", allocator);
    defer allocator.free(parent);
    const path = try std.fs.path.join(allocator, &.{ parent, "服务器.zon" });
    defer allocator.free(path);
    const values: Config.Paths = .{
        .data_dir = "玩家 数据",
        .assets_dir = "../模板 目录",
        .keys_path = "不存在的密钥 文件.keys",
        .client_secret_path = "版本 参数.txt",
    };
    try Config.savePaths(allocator, io, path, values);
    var document = try Config.readDocument(allocator, io, path);
    defer document.deinit();
    try std.testing.expectEqualStrings(values.data_dir, document.paths.data_dir);
    try std.testing.expectEqualStrings(values.keys_path.?, document.paths.keys_path.?);
    try std.testing.expectEqualStrings(values.client_secret_path.?, document.paths.client_secret_path.?);
    var config = try Config.load(allocator, io, path, null);
    defer config.deinit();
    const expected_data = try std.fs.path.join(allocator, &.{ parent, values.data_dir });
    defer allocator.free(expected_data);
    try std.testing.expectEqualStrings(expected_data, config.data_dir);

    var changed = values;
    changed.keys_path = "新的 密钥.keys";
    try Config.savePaths(allocator, io, path, changed);
    var reread = try Config.readDocument(allocator, io, path);
    defer reread.deinit();
    try std.testing.expectEqualStrings(changed.keys_path.?, reread.paths.keys_path.?);
    try std.testing.expectEqualStrings(values.assets_dir, reread.paths.assets_dir);
    try std.testing.expectError(error.FileNotFound, directory.openFile(io, values.keys_path.?, .{}));
}

test "saving rejects malformed or unknown configuration without changing its bytes" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const values: Config.Paths = .{ .keys_path = "keys", .client_secret_path = "secret" };
    for ([_][]const u8{
        ".{ .keys_path =",
        ".{ .keys_path = \"keys\", .client_secret_path = \"secret\", .future_option = 1 }",
    }) |source| {
        try tmp.dir.writeFile(io, .{ .sub_path = "existing.zon", .data = source });
        const path = try tmp.dir.realPathFileAlloc(io, "existing.zon", allocator);
        defer allocator.free(path);
        try std.testing.expectError(error.ParseZon, Config.savePaths(allocator, io, path, values));
        const contents = try tmp.dir.readFileAlloc(io, "existing.zon", allocator, .limited(4096));
        defer allocator.free(contents);
        try std.testing.expectEqualStrings(source, contents);
    }
}

test "invalid edits and failed target saves keep the previous configuration" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const source = ".{ .keys_path = \"keys\", .client_secret_path = \"secret\" }";
    try tmp.dir.writeFile(io, .{ .sub_path = "existing.zon", .data = source });
    const path = try tmp.dir.realPathFileAlloc(io, "existing.zon", allocator);
    defer allocator.free(path);
    try std.testing.expectError(error.EmptyConfigurationPath, Config.savePaths(allocator, io, path, .{ .keys_path = "", .client_secret_path = "secret" }));
    try std.testing.expectError(error.InvalidConfigurationPath, Config.savePaths(allocator, io, path, .{ .keys_path = "keys\x00tail", .client_secret_path = "secret" }));
    const missing_path = try std.fs.path.join(allocator, &.{ std.fs.path.dirname(path).?, "missing", "new.zon" });
    defer allocator.free(missing_path);
    try std.testing.expectError(error.FileNotFound, Config.savePaths(allocator, io, missing_path, .{ .keys_path = "keys", .client_secret_path = "secret" }));
    const contents = try tmp.dir.readFileAlloc(io, "existing.zon", allocator, .limited(4096));
    defer allocator.free(contents);
    try std.testing.expectEqualStrings(source, contents);
}

test "omitting keys_path and client_secret_path selects built-in defaults" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try tmp.dir.realPathFileAlloc(io, ".", allocator);
    defer allocator.free(path);
    const config_file = try std.fs.path.join(allocator, &.{ path, "minimal.zon" });
    defer allocator.free(config_file);

    try Config.savePaths(allocator, io, config_file, .{});
    var document = try Config.readDocument(allocator, io, config_file);
    defer document.deinit();
    try std.testing.expectEqualStrings("data", document.paths.data_dir);
    try std.testing.expectEqualStrings("assets/phlegon", document.paths.assets_dir);
    try std.testing.expect(document.paths.keys_path == null);
    try std.testing.expect(document.paths.client_secret_path == null);

    var config = try Config.load(allocator, io, config_file, null);
    defer config.deinit();
    try std.testing.expect(config.keys_path == null);
    try std.testing.expect(config.client_secret_path == null);
}

test "retired boss_duel training override migrates cleanly to none without rewriting disk" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const legacy = ".{ .training_override = .{ .boss_duel = .{ .quest_id = 12840006 } } }\n";
    try tmp.dir.writeFile(io, .{ .sub_path = "phaethon.zon", .data = legacy });
    const path = try tmp.dir.realPathFileAlloc(io, "phaethon.zon", allocator);
    defer allocator.free(path);

    var doc = try Config.readDocument(allocator, io, path);
    defer doc.deinit();
    try std.testing.expect(doc.paths.training_override == .none);

    var config = try Config.load(allocator, io, path, null);
    defer config.deinit();
    try std.testing.expect(config.training_override == .none);

    const unchanged = try tmp.dir.readFileAlloc(io, "phaethon.zon", allocator, .limited(4096));
    defer allocator.free(unchanged);
    try std.testing.expectEqualStrings(legacy, unchanged);

    try Config.savePaths(allocator, io, path, .{ .training_override = .none });
    var reread = try Config.readDocument(allocator, io, path);
    defer reread.deinit();
    try std.testing.expect(reread.paths.training_override == .none);
}

test "legacy audio_overlay bool and older mode names migrate cleanly to 3-option audio_overlay_mode" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{
        .sub_path = "legacy.zon",
        .data = ".{ .audio_overlay = true }\n",
    });
    const path = try tmp.dir.realPathFileAlloc(io, "legacy.zon", allocator);
    defer allocator.free(path);

    var legacy_doc = try Config.readDocument(allocator, io, path);
    defer legacy_doc.deinit();
    try std.testing.expectEqual(@import("profile.zig").AudioOverlayMode.latest, legacy_doc.paths.audio_overlay_mode);

    var legacy_cfg = try Config.load(allocator, io, path, null);
    defer legacy_cfg.deinit();
    try std.testing.expectEqual(@import("profile.zig").AudioOverlayMode.latest, legacy_cfg.audio_overlay_mode);
    try std.testing.expect(!legacy_cfg.hotfix_path_explicit);
    try std.testing.expect(std.mem.endsWith(u8, legacy_cfg.hotfix_path, "hotfix.zon"));

    // Fresh default phaethon.zon has audio_overlay_explicit = false so GUI can safely auto-align to local cache.
    try tmp.dir.writeFile(io, .{
        .sub_path = "fresh.zon",
        .data = ".{ .data_dir = \"data\", .assets_dir = \"assets/phlegon\" }\n",
    });
    const fresh_path = try tmp.dir.realPathFileAlloc(io, "fresh.zon", allocator);
    defer allocator.free(fresh_path);
    var fresh_doc = try Config.readDocument(allocator, io, fresh_path);
    defer fresh_doc.deinit();
    try std.testing.expectEqual(@import("profile.zig").AudioOverlayMode.off, fresh_doc.paths.audio_overlay_mode);
    try std.testing.expect(!fresh_doc.audio_overlay_explicit);
    try std.testing.expect(!fresh_doc.legacy_audio_3_3_fallback);

    // Older .legacy_3_3 configs migrate into the 3-option .keep_current mode while preserving
    // legacy_audio_3_3_fallback so headless Phaethon and upgraded 0.2.1 installs keep serving 3.3_live.
    try tmp.dir.writeFile(io, .{
        .sub_path = "legacy.zon",
        .data = ".{ .audio_overlay = true, .audio_overlay_mode = .legacy_3_3 }\n",
    });
    var alias_doc = try Config.readDocument(allocator, io, path);
    defer alias_doc.deinit();
    try std.testing.expectEqual(@import("profile.zig").AudioOverlayMode.keep_current, alias_doc.paths.audio_overlay_mode);
    try std.testing.expect(alias_doc.audio_overlay_explicit);
    try std.testing.expect(alias_doc.legacy_audio_3_3_fallback);
    const eff_builtin: @import("hotfix.zig").Effective = .{};
    try std.testing.expectEqual(
        @import("profile.zig").audio_overlay_legacy_3_3.audio_version_size,
        eff_builtin.resolvedOverlay(alias_doc.paths.audio_overlay_mode, alias_doc.legacy_audio_3_3_fallback).?.audio_version_size,
    );

    try Config.savePaths(allocator, io, path, .{
        .audio_overlay_mode = .keep_current,
        .hotfix_path = "custom-hotfix.zon",
        .training_override = .{ .combat_pause = .{ .revision = .v3_1, .stage_index = 2 } },
    });
    var updated = try Config.load(allocator, io, path, null);
    defer updated.deinit();
    try std.testing.expectEqual(@import("profile.zig").AudioOverlayMode.keep_current, updated.audio_overlay_mode);
    try std.testing.expect(updated.legacy_audio_3_3_fallback);
    try std.testing.expect(updated.hotfix_path_explicit);
    try std.testing.expect(std.mem.endsWith(u8, updated.hotfix_path, "custom-hotfix.zon"));

    // Explicit audio overlay save exits the legacy_3_3 alias cleanly.
    try Config.savePathsWithOptions(allocator, io, path, .{
        .audio_overlay_mode = .keep_current,
        .hotfix_path = "custom-hotfix.zon",
    }, .{ .explicit_audio_overlay = true });
    var migrated = try Config.load(allocator, io, path, null);
    defer migrated.deinit();
    try std.testing.expectEqual(@import("profile.zig").AudioOverlayMode.keep_current, migrated.audio_overlay_mode);
    try std.testing.expect(!migrated.legacy_audio_3_3_fallback);

    // Non-audio save on a fresh unset phaethon.zon preserves audio_overlay_explicit == false.
    try Config.savePaths(allocator, io, fresh_path, .{
        .data_dir = "data",
        .assets_dir = "assets/phlegon",
        .audio_overlay_mode = .off,
        .training_override = .{ .combat_pause = .{ .revision = .v3_1, .stage_index = 1 } },
    });
    var fresh_after = try Config.readDocument(allocator, io, fresh_path);
    defer fresh_after.deinit();
    try std.testing.expect(!fresh_after.audio_overlay_explicit);
    try std.testing.expectEqual(@import("profile.zig").AudioOverlayMode.off, fresh_after.paths.audio_overlay_mode);
}

test "practice_override defaults to none, round-trips, preserves on unrelated saves, and rejects zero IDs" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{
        .sub_path = "legacy.zon",
        .data = ".{ .data_dir = \"data\", .assets_dir = \"assets/phlegon\" }\n",
    });
    const path = try tmp.dir.realPathFileAlloc(io, "legacy.zon", allocator);
    defer allocator.free(path);

    var doc = try Config.readDocument(allocator, io, path);
    defer doc.deinit();
    try std.testing.expect(doc.paths.practice_override == .none);

    var cfg = try Config.load(allocator, io, path, null);
    defer cfg.deinit();
    try std.testing.expect(cfg.practice_override == .none);

    // Round-trip a valid target.
    try Config.savePaths(allocator, io, path, .{
        .practice_override = .{ .target = .{ .zone_id = 6905411, .layer_index = 1, .layer_item_id = 69015401 } },
    });
    var reread = try Config.load(allocator, io, path, null);
    defer reread.deinit();
    try std.testing.expectEqualDeep(
        @import("game").Hadal.PracticeOverride{ .target = .{ .zone_id = 6905411, .layer_index = 1, .layer_item_id = 69015401 } },
        reread.practice_override,
    );

    // Unrelated save preserves practice_override when caller passes current paths.
    var doc2 = try Config.readDocument(allocator, io, path);
    defer doc2.deinit();
    var next_paths = doc2.paths;
    next_paths.training_override = .{ .combat_pause = .{ .revision = .v3_1, .stage_index = 1 } };
    try Config.savePaths(allocator, io, path, next_paths);
    var after_other = try Config.load(allocator, io, path, null);
    defer after_other.deinit();
    try std.testing.expectEqualDeep(
        @import("game").Hadal.PracticeOverride{ .target = .{ .zone_id = 6905411, .layer_index = 1, .layer_item_id = 69015401 } },
        after_other.practice_override,
    );

    // Zero zone_id or layer_index rejected on save and load.
    const saved_bytes = try tmp.dir.readFileAlloc(io, "legacy.zon", allocator, .limited(4096));
    defer allocator.free(saved_bytes);
    try std.testing.expectError(error.InvalidPracticeOverride, Config.savePaths(allocator, io, path, .{
        .practice_override = .{ .target = .{ .zone_id = 0, .layer_index = 1, .layer_item_id = 0 } },
    }));
    try std.testing.expectError(error.InvalidPracticeOverride, Config.savePaths(allocator, io, path, .{
        .practice_override = .{ .target = .{ .zone_id = 6905411, .layer_index = 0, .layer_item_id = 0 } },
    }));
    const still_bytes = try tmp.dir.readFileAlloc(io, "legacy.zon", allocator, .limited(4096));
    defer allocator.free(still_bytes);
    try std.testing.expectEqualStrings(saved_bytes, still_bytes);

    try tmp.dir.writeFile(io, .{
        .sub_path = "bad.zon",
        .data = ".{ .practice_override = .{ .target = .{ .zone_id = 0, .layer_index = 1, .layer_item_id = 0 } } }\n",
    });
    const bad_path = try tmp.dir.realPathFileAlloc(io, "bad.zon", allocator);
    defer allocator.free(bad_path);
    try std.testing.expectError(error.InvalidPracticeOverride, Config.load(allocator, io, bad_path, null));
}

test "readDocument accepts exact 16 KiB config file and rejects 16 KiB + 1 byte" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const prefix = ".{ .data_dir = \"data\" }";
    const exact = try allocator.alloc(u8, 16 * 1024);
    defer allocator.free(exact);
    @memcpy(exact[0..prefix.len], prefix);
    @memset(exact[prefix.len .. exact.len - 1], ' ');
    exact[exact.len - 1] = '\n';
    try tmp.dir.writeFile(io, .{ .sub_path = "exact16k.zon", .data = exact });
    const exact_path = try tmp.dir.realPathFileAlloc(io, "exact16k.zon", allocator);
    defer allocator.free(exact_path);

    var doc = try Config.readDocument(allocator, io, exact_path);
    defer doc.deinit();
    try std.testing.expectEqualStrings("data", doc.paths.data_dir);

    const over = try allocator.alloc(u8, 16 * 1024 + 1);
    defer allocator.free(over);
    @memcpy(over[0..prefix.len], prefix);
    @memset(over[prefix.len .. over.len - 1], ' ');
    over[over.len - 1] = '\n';
    try tmp.dir.writeFile(io, .{ .sub_path = "over16k.zon", .data = over });
    const over_path = try tmp.dir.realPathFileAlloc(io, "over16k.zon", allocator);
    defer allocator.free(over_path);

    try std.testing.expectError(error.StreamTooLong, Config.readDocument(allocator, io, over_path));
}
