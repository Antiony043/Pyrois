const std = @import("std");
const files = @import("client_files");
const profile = @import("client_profile");
const Io = std.Io;
const win = std.os.windows;

const dont_resolve_dll_references: u32 = 0x00000001;
const get_module_handle_ex_flags: u32 = 0x00000002 | 0x00000004;

extern "kernel32" fn LoadLibraryExW([*:0]const u16, ?win.HANDLE, u32) callconv(.winapi) ?win.HANDLE;
extern "kernel32" fn FreeLibrary(win.HANDLE) callconv(.winapi) win.BOOL;
extern "kernel32" fn GetProcAddress(win.HANDLE, [*:0]const u8) callconv(.winapi) ?*anyopaque;
extern "kernel32" fn GetModuleHandleExW(u32, *const anyopaque, *win.HANDLE) callconv(.winapi) win.BOOL;

fn sha256Hex(comptime text: *const [64]u8) [32]u8 {
    return comptime blk: {
        var bytes: [32]u8 = undefined;
        _ = std.fmt.hexToBytes(&bytes, text) catch @compileError("invalid fixed SHA-256");
        break :blk bytes;
    };
}

const KnownPreviousLauncher = struct {
    version: []const u8,
    sha256: [32]u8,
};

const previous_launchers = [_]KnownPreviousLauncher{
    .{ .version = "CNBetaWin3.4.2", .sha256 = sha256Hex("29c546265f6bead4eeba2c86ceecf41cf7af8094293cd4f84d1a9bccd133ae70") },
    .{ .version = "CNBetaWin3.4.3", .sha256 = sha256Hex("3f8e70f786fbde44f7e967612a1878df91e738b13098516ec74146c7924be42a") },
    .{ .version = "CNBetaWin3.4.5", .sha256 = sha256Hex("8914326ef16358e9689001c83f0f7b983ca81e61542af16d9a882bf2c9cfbd2d") },
};

const CoronaInspection = enum { matched, version_mismatch, unreadable_image };

fn inspectCoronaExportVersion(a: std.mem.Allocator, dll_path: []const u8) !CoronaInspection {
    const wide = try std.unicode.utf8ToUtf16LeAllocZ(a, dll_path);
    defer a.free(wide);
    for (wide) |*ch| if (ch.* == '/') {
        ch.* = '\\';
    };
    const module = LoadLibraryExW(wide, null, dont_resolve_dll_references) orelse return .unreadable_image;
    defer _ = FreeLibrary(module);
    var owner: win.HANDLE = undefined;
    const version = GetProcAddress(module, "CoronaClientVersion") orelse return .version_mismatch;
    if (GetModuleHandleExW(get_module_handle_ex_flags, version, &owner) == .FALSE or owner != module) return .version_mismatch;
    if (std.mem.readInt(u32, @as(*const [4]u8, @ptrCast(version)), .little) != profile.client_version) return .version_mismatch;
    const initialize = GetProcAddress(module, "CoronaInitialize") orelse return .version_mismatch;
    if (GetModuleHandleExW(get_module_handle_ex_flags, initialize, &owner) == .FALSE or owner != module) return .version_mismatch;
    return .matched;
}

pub fn matchesKnownPreviousLauncher(actual: [32]u8, server_version: []const u8) bool {
    for (previous_launchers) |entry| {
        if (!std.mem.eql(u8, server_version, entry.version) and std.mem.eql(u8, &actual, &entry.sha256)) {
            return true;
        }
    }
    return false;
}

/// Reject known prior-version launchers and mismatched sibling Corona.dll
/// exports before Pyrois spawns Eous hidden.
pub fn checkLauncherVersion(a: std.mem.Allocator, io: Io, launcher: []const u8, server_version: []const u8) !void {
    const actual = try files.hash(io, Io.Dir.cwd(), launcher);
    if (matchesKnownPreviousLauncher(actual, server_version)) return error.PreviousLauncherVersion;
    if (std.mem.eql(u8, server_version, profile.version)) {
        if (std.fs.path.dirname(launcher)) |dir| {
            const corona_path = try std.fs.path.join(a, &.{ dir, "Corona.dll" });
            defer a.free(corona_path);
            var has_corona = true;
            Io.Dir.cwd().access(io, corona_path, .{}) catch |err| switch (err) {
                error.FileNotFound => has_corona = false,
                else => return err,
            };
            if (has_corona and try inspectCoronaExportVersion(a, corona_path) == .version_mismatch) {
                return error.PreviousLauncherVersion;
            }
        }
    }
}

pub fn verifyCoronaVersion(a: std.mem.Allocator, bundle_dir: []const u8) !void {
    const corona_path = try std.fs.path.join(a, &.{ bundle_dir, "Corona.dll" });
    defer a.free(corona_path);
    if (try inspectCoronaExportVersion(a, corona_path) != .matched) return error.CoronaVersionMismatch;
}

pub fn matchesBundledPatch(a: std.mem.Allocator, io: Io, target_dir: []const u8, source_dir: []const u8) !bool {
    for ([_][]const u8{ "Eous.exe", "Corona.dll" }) |name| {
        const target_file = try std.fs.path.join(a, &.{ target_dir, name });
        defer a.free(target_file);
        const source_file = try std.fs.path.join(a, &.{ source_dir, name });
        defer a.free(source_file);
        const target_hash = try files.hash(io, Io.Dir.cwd(), target_file);
        const source_hash = try files.hash(io, Io.Dir.cwd(), source_file);
        if (!std.mem.eql(u8, &target_hash, &source_hash)) return false;
    }
    return true;
}

test "known previous launcher hashes reject mismatched server versions" {
    const hash_342 = sha256Hex("29c546265f6bead4eeba2c86ceecf41cf7af8094293cd4f84d1a9bccd133ae70");
    const hash_343 = sha256Hex("3f8e70f786fbde44f7e967612a1878df91e738b13098516ec74146c7924be42a");
    const hash_345 = sha256Hex("8914326ef16358e9689001c83f0f7b983ca81e61542af16d9a882bf2c9cfbd2d");
    try std.testing.expect(matchesKnownPreviousLauncher(hash_342, profile.version));
    try std.testing.expect(matchesKnownPreviousLauncher(hash_343, profile.version));
    try std.testing.expect(matchesKnownPreviousLauncher(hash_345, profile.version));
    try std.testing.expect(!matchesKnownPreviousLauncher(hash_342, "CNBetaWin3.4.2"));
    try std.testing.expect(!matchesKnownPreviousLauncher(hash_343, "CNBetaWin3.4.3"));
    try std.testing.expect(!matchesKnownPreviousLauncher(hash_345, "CNBetaWin3.4.5"));
    try std.testing.expect(!matchesKnownPreviousLauncher(@splat(0), profile.version));
}
