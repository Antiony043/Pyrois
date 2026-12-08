const std = @import("std");
const patch = @import("client_patch");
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
