const std = @import("std");
const parameters = @import("parameters.zig");
const profile = @import("profile.zig");
const win32 = @import("win32.zig");
const W = std.unicode.utf8ToUtf16LeStringLiteral;

pub const Mode = enum { launch, check, help };

pub const Command = struct {
    mode: Mode,
    allow_dialog: bool = true,
};

pub const supported_version = profile.version;
pub const help_text =
    "Eous [" ++ supported_version ++ "]\n" ++
    "No arguments: launch the game.\n" ++
    "--no-dialog: launch the game without modal error dialogs.\n" ++
    "--check: check the game version and companion files in this folder.\n" ++
    "--help: show this help.\n";

pub const FileCheck = union(enum) {
    sha256: [32]u8,
    non_empty_binary,
};

pub const ParameterKind = enum {
    sdk_json,
    public_key,
    crypto_string,
};

pub const VerifyFileError = error{
    OpenFailed,
    ReadFailed,
    HashFailed,
    VersionMismatch,
    InvalidFileSize,
    InvalidParameterSize,
};

/// A different version can be rejected cheaply by --check. Matching or absent
/// metadata still requires the normal SHA-256 checks of the public binaries.
pub fn checkVersionMarker(io: std.Io, dir: std.Io.Dir) !void {
    var buffer: [128]u8 = undefined;
    const source = dir.readFile(io, "version_info", &buffer) catch |err| switch (err) {
        error.FileNotFound => return,
        else => return err,
    };
    if (source.len == buffer.len) return error.InvalidVersionMarker;
    const value = std.mem.trim(u8, std.mem.cutPrefix(u8, source, "\xef\xbb\xbf") orelse source, " \t\r\n");
    if (!std.mem.eql(u8, value, supported_version)) return error.VersionMismatch;
}

test "check mode accepts an absent or matching version marker and rejects a different release" {
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    const io = std.testing.io;
    try checkVersionMarker(io, temp.dir);
    try temp.dir.writeFile(io, .{ .sub_path = "version_info", .data = "\xef\xbb\xbf" ++ supported_version ++ "\r\n" });
    try checkVersionMarker(io, temp.dir);
    try temp.dir.writeFile(io, .{ .sub_path = "version_info", .data = "CNBetaWin3.4.2\n" });
    try std.testing.expectError(error.VersionMismatch, checkVersionMarker(io, temp.dir));
    var long: [129]u8 = @splat(' ');
    @memcpy(long[0..supported_version.len], supported_version);
    long[128] = 'x';
    try temp.dir.writeFile(io, .{ .sub_path = "version_info", .data = &long });
    try std.testing.expectError(error.InvalidVersionMarker, checkVersionMarker(io, temp.dir));
}

pub const client_sha256: [32]u8 = sha256Hex(profile.client_sha256);
pub const assembly_sha256: [32]u8 = sha256Hex(profile.assembly_sha256);

fn sha256Hex(comptime value: *const [64]u8) [32]u8 {
    var bytes: [32]u8 = undefined;
    _ = std.fmt.hexToBytes(&bytes, value) catch @compileError("invalid fixed SHA256");
    return bytes;
}

pub fn parseArgs(args: []const []const u8) error{InvalidArguments}!Command {
    if (args.len == 0) return .{ .mode = .launch, .allow_dialog = true };
    if (args.len != 1) return error.InvalidArguments;
    if (std.mem.eql(u8, args[0], "--no-dialog")) return .{ .mode = .launch, .allow_dialog = false };
    if (std.mem.eql(u8, args[0], "--check")) return .{ .mode = .check, .allow_dialog = false };
    if (std.mem.eql(u8, args[0], "--help")) return .{ .mode = .help, .allow_dialog = false };
    return error.InvalidArguments;
}

fn checkHashStatus(status_nt: win32.NTSTATUS, status: *win32.Status) error{HashFailed}!void {
    if (status_nt == .SUCCESS) return;
    return status.failWith(error.HashFailed, win32.ntdll.RtlNtStatusToDosError(status_nt));
}

/// Hash public game binaries or verify companion binaries are non-empty.
pub fn verifyFile(path: [:0]const u16, check: FileCheck, status: *win32.Status) VerifyFileError!void {
    status.clear();
    const flags: u32 = switch (check) {
        .sha256 => win32.FILE_ATTRIBUTE_NORMAL | win32.FILE_FLAG_SEQUENTIAL_SCAN,
        .non_empty_binary => win32.FILE_ATTRIBUTE_NORMAL,
    };
    const file = win32.kernel32.CreateFileW(
        path,
        win32.GENERIC_READ,
        win32.FILE_SHARE_READ,
        null,
        win32.OPEN_EXISTING,
        flags,
        null,
    );
    if (file == win32.INVALID_HANDLE_VALUE) return status.fail(error.OpenFailed);
    defer win32.closeHandle(file);

    switch (check) {
        .non_empty_binary => {
            var size: i64 = 0;
            if (win32.kernel32.GetFileSizeEx(file, &size) == .FALSE) return status.fail(error.ReadFailed);
            if (size <= 0) return error.InvalidFileSize;
        },
        .sha256 => |wanted| {
            // The Windows provider selects the available CPU implementation while the
            // executable keeps its baseline x64 target. The hash owns its CNG buffer.
            var algorithm: win32.HANDLE = undefined;
            try checkHashStatus(win32.bcrypt.BCryptOpenAlgorithmProvider(&algorithm, W("SHA256"), null, 0), status);
            defer _ = win32.bcrypt.BCryptCloseAlgorithmProvider(algorithm, 0);
            var hash: win32.HANDLE = undefined;
            try checkHashStatus(win32.bcrypt.BCryptCreateHash(algorithm, &hash, null, 0, null, 0, 0), status);
            defer _ = win32.bcrypt.BCryptDestroyHash(hash);
            var buffer: [64 * 1024]u8 = undefined;
            while (true) {
                var count: u32 = 0;
                if (win32.kernel32.ReadFile(file, &buffer, buffer.len, &count, null) == .FALSE) {
                    return status.fail(error.ReadFailed);
                }
                if (count == 0) break;
                try checkHashStatus(win32.bcrypt.BCryptHashData(hash, &buffer, count, 0), status);
            }
            var actual: [32]u8 = undefined;
            try checkHashStatus(win32.bcrypt.BCryptFinishHash(hash, &actual, actual.len, 0), status);
            if (!std.mem.eql(u8, &actual, &wanted)) return error.VersionMismatch;
        },
    }
}

/// Optional external overrides in eous/ may be omitted cleanly; when present,
/// enforce readability, size bounds, and the same content validation Corona runs.
pub fn verifyOptionalParameter(
    allocator: std.mem.Allocator,
    path: [:0]const u16,
    kind: ParameterKind,
    status: *win32.Status,
) !bool {
    status.clear();
    const file = win32.kernel32.CreateFileW(
        path,
        win32.GENERIC_READ,
        win32.FILE_SHARE_READ,
        null,
        win32.OPEN_EXISTING,
        win32.FILE_ATTRIBUTE_NORMAL,
        null,
    );
    if (file == win32.INVALID_HANDLE_VALUE) {
        const err = win32.getLastError();
        if (err == .FILE_NOT_FOUND or err == .PATH_NOT_FOUND) return false;
        return status.failWith(error.OpenFailed, @backingInt(err));
    }
    defer win32.closeHandle(file);
    var size: i64 = 0;
    if (win32.kernel32.GetFileSizeEx(file, &size) == .FALSE) return status.fail(error.ReadFailed);
    if (size <= 0 or size > parameters.max_file_bytes) return error.InvalidParameterSize;
    const bytes = try allocator.alloc(u8, @intCast(size));
    defer allocator.free(bytes);
    var offset: usize = 0;
    while (offset < bytes.len) {
        var count: u32 = 0;
        if (win32.kernel32.ReadFile(file, bytes.ptr + offset, @intCast(bytes.len - offset), &count, null) == .FALSE) {
            return status.fail(error.ReadFailed);
        }
        if (count == 0) return error.ReadFailed;
        offset += count;
    }
    const text = std.mem.trim(u8, bytes, " \t\r\n");
    switch (kind) {
        .sdk_json => try parameters.validateSdk(allocator, text),
        .public_key => try parameters.validatePublicKey(allocator, text),
        .crypto_string => try parameters.validateCryptoString(text),
    }
    return true;
}
