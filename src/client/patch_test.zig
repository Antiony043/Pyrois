const std = @import("std");
const patch = @import("client_patch");
const files = @import("client_files");
const profile = @import("client_profile");
const test_paths = @import("patch_test_paths");
const Io = std.Io;

test "Corona export verification accepts matching DLL and rejects mismatched or invalid files" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);

    try Io.Dir.cwd().copyFile(test_paths.current_corona, tmp.dir, "Corona.dll", io, .{});
    try patch.verifyCoronaVersion(a, root);

    // previous_corona exports CoronaClientVersion = 0x00030403 and @trap() in CoronaInitialize.
    try Io.Dir.cwd().copyFile(test_paths.previous_corona, tmp.dir, "Corona.dll", io, .{ .replace = true });
    try std.testing.expectError(error.CoronaVersionMismatch, patch.verifyCoronaVersion(a, root));

    try tmp.dir.writeFile(io, .{ .sub_path = "Corona.dll", .data = "not a PE DLL" });
    try std.testing.expectError(error.CoronaVersionMismatch, patch.verifyCoronaVersion(a, root));
}

test "checkLauncherVersion rejects mismatched sibling Corona.dll while allowing missing DLL" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);
    try tmp.dir.writeFile(io, .{ .sub_path = "Eous.exe", .data = "stub launcher" });
    const launcher = try std.fs.path.join(a, &.{ root, "Eous.exe" });
    defer a.free(launcher);

    // A missing Corona.dll beside Eous.exe is accepted; version is checked when present.
    try patch.checkLauncherVersion(a, io, launcher, profile.version);

    try Io.Dir.cwd().copyFile(test_paths.current_corona, tmp.dir, "Corona.dll", io, .{});
    try patch.checkLauncherVersion(a, io, launcher, profile.version);

    try Io.Dir.cwd().copyFile(test_paths.previous_corona, tmp.dir, "Corona.dll", io, .{ .replace = true });
    try std.testing.expectError(error.PreviousLauncherVersion, patch.checkLauncherVersion(a, io, launcher, profile.version));

    try tmp.dir.writeFile(io, .{ .sub_path = "Corona.dll", .data = "corrupted non-PE bytes" });
    try std.testing.expectError(error.PreviousLauncherVersion, patch.checkLauncherVersion(a, io, launcher, profile.version));
}

test "A16 client_files.version skips invalid decoy versions and handles 64 KiB chunk boundary splits" {
    const a = std.testing.allocator;
    const io = std.testing.io;

    // 1. Decoy invalid version string before real version string must be skipped, not abort.
    {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try tmp.dir.createDirPath(io, "ZenlessZoneZeroBeta_Data");
        const payload = "app_version {\"DispatchVersion\":\"bad version!\"} padding app_version {\"DispatchVersion\":\"CNBetaWin3.5.1\"}";
        try tmp.dir.writeFile(io, .{ .sub_path = "ZenlessZoneZeroBeta_Data/resources.assets", .data = payload });
        const found = try files.version(a, io, tmp.dir);
        defer a.free(found);
        try std.testing.expectEqualStrings("CNBetaWin3.5.1", found);
    }

    // 2. Anchor "app_version" split right across the first read buffer boundary (offset 65536 + 8202 - 5 = 73733).
    {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try tmp.dir.createDirPath(io, "ZenlessZoneZeroBeta_Data");
        var data = try a.alloc(u8, 80000);
        defer a.free(data);
        @memset(data, '0');
        const split_pos = 65536 + 8202 - 5;
        const snippet = "app_version {\"DispatchVersion\":\"CNBetaWin3.5.1\"}";
        @memcpy(data[split_pos .. split_pos + snippet.len], snippet);
        try tmp.dir.writeFile(io, .{ .sub_path = "ZenlessZoneZeroBeta_Data/resources.assets", .data = data });
        const found = try files.version(a, io, tmp.dir);
        defer a.free(found);
        try std.testing.expectEqualStrings("CNBetaWin3.5.1", found);
    }

    // 3. Anchor inside the last 8202 bytes of read 1 with DispatchVersion crossing the 73738-byte boundary (within 8192 B of anchor).
    {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try tmp.dir.createDirPath(io, "ZenlessZoneZeroBeta_Data");
        var data = try a.alloc(u8, 80000);
        defer a.free(data);
        @memset(data, '0');
        const buf_end = 65536 + 8202;
        const anchor_pos = buf_end - 8160;
        @memcpy(data[anchor_pos .. anchor_pos + 11], "app_version");
        const field = "\"DispatchVersion\":\"CNBetaWin3.5.1\"";
        @memcpy(data[buf_end - 4 .. buf_end - 4 + field.len], field);
        try tmp.dir.writeFile(io, .{ .sub_path = "ZenlessZoneZeroBeta_Data/resources.assets", .data = data });
        const found = try files.version(a, io, tmp.dir);
        defer a.free(found);
        try std.testing.expectEqualStrings("CNBetaWin3.5.1", found);
    }
}
