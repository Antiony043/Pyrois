const std = @import("std");
const patch = @import("patch.zig");
const win32 = @import("win32.zig");

test "absolute jump preserves all 64 address bits in 14-byte layout" {
    try std.testing.expectEqual(14, patch.size);
    try std.testing.expectEqual(14, @sizeOf(patch.Jump));
    try std.testing.expectEqualSlices(
        u8,
        &.{ 0xff, 0x25, 0, 0, 0, 0, 0x88, 0x77, 0x66, 0x55, 0x44, 0x33, 0x22, 0x11 },
        &patch.jump(0x1122334455667788),
    );
}

fn replacement() callconv(.c) u32 {
    return 42;
}

test "executable memory redirect and restore" {
    var status: win32.Status = .{};
    const memory = win32.kernel32.VirtualAlloc(
        null,
        4096,
        .{ .COMMIT = true, .RESERVE = true },
        .{ .EXECUTE_READ = true },
    ) orelse return error.AllocationFailed;
    defer _ = win32.kernel32.VirtualFree(memory, 0, .{ .RELEASE = true });
    const address = @intFromPtr(memory);
    // mov eax, 7; ret; padding (test code buffer).
    try patch.write(address, &(.{ 0xb8, 7, 0, 0, 0, 0xc3 } ++ @as([8]u8, @splat(0x90))), &status);
    const function: *const fn () callconv(.c) u32 = @ptrFromInt(address);
    try std.testing.expectEqual(7, function());
    const hook = try patch.Hook.install(address, @intFromPtr(&replacement), &status);
    try std.testing.expectEqual(42, function());
    try hook.restore(&status);
    try std.testing.expectEqual(7, function());
}

test "code protection failure retains its Windows error" {
    var status: win32.Status = .{};
    try std.testing.expectError(error.ProtectCodeFailed, patch.write(1, &.{0xc3}, &status));
    try std.testing.expect(status.code != 0);

    status.clear();
    try std.testing.expectError(error.ProtectCodeFailed, patch.write(0, &.{0xc3}, &status));
    try std.testing.expect(status.code != 0);

    status.clear();
    try std.testing.expectError(error.ProtectCodeFailed, patch.write(1, &.{}, &status));
    try std.testing.expect(status.code != 0);

    status.clear();
    try std.testing.expectError(error.ProtectCodeFailed, patch.Hook.install(0, @intFromPtr(&replacement), &status));
    try std.testing.expect(status.code != 0);

    status.clear();
    try std.testing.expectError(error.ProtectCodeFailed, patch.Hook.install(1, @intFromPtr(&replacement), &status));
    try std.testing.expect(status.code != 0);
}

const DeviceQuery = *const fn (usize) callconv(.c) usize;
var device_original: DeviceQuery = undefined;
var device_queries: u32 = 0;

fn repeatQuery(instance: usize) callconv(.c) usize {
    device_queries += 1;
    return device_original(instance);
}

test "fixed device hook uses strict W^X trampoline and forwards each argument and result" {
    var status: win32.Status = .{};
    const memory = win32.kernel32.VirtualAlloc(
        null,
        4096,
        .{ .COMMIT = true, .RESERVE = true },
        .{ .EXECUTE_READ = true },
    ) orelse return error.AllocationFailed;
    defer _ = win32.kernel32.VirtualFree(memory, 0, .{ .RELEASE = true });
    const entry = @intFromPtr(memory);
    const prefix = @import("profile.zig").device_fp_prefix;
    status.code = 5;
    try std.testing.expectError(error.UnexpectedDeviceFpPrologue, patch.prepareDeviceFpOriginal(entry, prefix, &status));
    try std.testing.expectEqual(0, status.code);
    try std.testing.expectError(error.UnexpectedDeviceFpPrologue, patch.prepareDeviceFpOriginal(entry, prefix[0 .. patch.size - 1], &status));
    // Fixed stack frame returning instance + 7 with matching epilogue.
    const body = [_]u8{ 0x48, 0x8d, 0x41, 7, 0x48, 0x83, 0xc4, 0x48, 0x5b, 0x5f, 0x5e, 0x5d, 0xc3 };
    const code_bytes = try std.testing.allocator.alloc(u8, prefix.len + body.len);
    defer std.testing.allocator.free(code_bytes);
    @memcpy(code_bytes[0..prefix.len], prefix);
    @memcpy(code_bytes[prefix.len..], &body);
    try patch.write(entry, code_bytes, &status);
    const original = try patch.prepareDeviceFpOriginal(entry, prefix, &status);
    defer _ = win32.kernel32.VirtualFree(original, 0, .{ .RELEASE = true });

    var info: win32.MemoryBasicInformation = undefined;
    const queried = win32.kernel32.VirtualQuery(original, &info, @sizeOf(win32.MemoryBasicInformation));
    try std.testing.expect(queried >= @sizeOf(win32.MemoryBasicInformation));
    try std.testing.expect(info.protect.EXECUTE_READ);
    try std.testing.expect(!info.protect.EXECUTE_READWRITE);
    try std.testing.expect(!info.protect.READWRITE);

    device_original = @ptrCast(original);
    device_queries = 0;
    _ = try patch.Hook.install(entry, @intFromPtr(&repeatQuery), &status);
    const query: DeviceQuery = @ptrFromInt(entry);
    try std.testing.expectEqual(18, query(11));
    try std.testing.expectEqual(29, query(22));
    try std.testing.expectEqual(2, device_queries);

    // Runtime slice of a different length (>= 14 bytes) also produces a strict RX trampoline.
    const alt_memory = win32.kernel32.VirtualAlloc(
        null,
        4096,
        .{ .COMMIT = true, .RESERVE = true },
        .{ .EXECUTE_READ = true },
    ) orelse return error.AllocationFailed;
    defer _ = win32.kernel32.VirtualFree(alt_memory, 0, .{ .RELEASE = true });
    const alt_entry = @intFromPtr(alt_memory);
    const alt_prefix = [_]u8{
        0x55, 0x48, 0x89, 0xe5, 0x48, 0x83, 0xec, 0x20,
        0x90, 0x90, 0x90, 0x90, 0x90, 0x90, 0x90, 0x90,
    };
    const alt_body = [_]u8{ 0x48, 0x8d, 0x41, 3, 0x48, 0x83, 0xc4, 0x20, 0x5d, 0xc3 };
    try patch.write(alt_entry, &(alt_prefix ++ alt_body), &status);
    const alt_orig = try patch.prepareDeviceFpOriginal(alt_entry, &alt_prefix, &status);
    defer _ = win32.kernel32.VirtualFree(alt_orig, 0, .{ .RELEASE = true });
    var alt_info: win32.MemoryBasicInformation = undefined;
    try std.testing.expect(win32.kernel32.VirtualQuery(alt_orig, &alt_info, @sizeOf(win32.MemoryBasicInformation)) >= @sizeOf(win32.MemoryBasicInformation));
    try std.testing.expect(alt_info.protect.EXECUTE_READ);
    try std.testing.expect(!alt_info.protect.EXECUTE_READWRITE);
    try std.testing.expectEqual(@as(usize, 13), @as(DeviceQuery, @ptrCast(alt_orig))(10));
}

test "prepareDeviceFpOriginal handles empty prefix, exact 14-byte lower bound, and clears stale status on mismatch" {
    var status: win32.Status = .{ .code = 77 };
    const memory = win32.kernel32.VirtualAlloc(
        null,
        4096,
        .{ .COMMIT = true, .RESERVE = true },
        .{ .EXECUTE_READ = true },
    ) orelse return error.AllocationFailed;
    defer _ = win32.kernel32.VirtualFree(memory, 0, .{ .RELEASE = true });
    const entry = @intFromPtr(memory);

    // Empty prefix (len == 0) fails and clears stale status.code.
    try std.testing.expectError(error.UnexpectedDeviceFpPrologue, patch.prepareDeviceFpOriginal(entry, &.{}, &status));
    try std.testing.expectEqual(@as(u32, 0), status.code);

    // Exact 14-byte prefix lower bound produces an executable RX trampoline.
    const exact14_prefix = [_]u8{
        0x55, 0x48, 0x89, 0xe5, 0x48, 0x83, 0xec, 0x20,
        0x90, 0x90, 0x90, 0x90, 0x90, 0x90,
    };
    comptime std.debug.assert(exact14_prefix.len == patch.size);
    const body = [_]u8{ 0x48, 0x8d, 0x41, 5, 0x48, 0x83, 0xc4, 0x20, 0x5d, 0xc3 };
    try patch.write(entry, &(exact14_prefix ++ body), &status);

    // Mismatched byte in prologue fails and clears stale status.code.
    var wrong_prefix = exact14_prefix;
    wrong_prefix[13] = 0xcc;
    status.code = 99;
    try std.testing.expectError(error.UnexpectedDeviceFpPrologue, patch.prepareDeviceFpOriginal(entry, &wrong_prefix, &status));
    try std.testing.expectEqual(@as(u32, 0), status.code);

    const orig = try patch.prepareDeviceFpOriginal(entry, &exact14_prefix, &status);
    defer _ = win32.kernel32.VirtualFree(orig, 0, .{ .RELEASE = true });
    var info: win32.MemoryBasicInformation = undefined;
    try std.testing.expect(win32.kernel32.VirtualQuery(orig, &info, @sizeOf(win32.MemoryBasicInformation)) >= @sizeOf(win32.MemoryBasicInformation));
    try std.testing.expect(info.protect.EXECUTE_READ);
    try std.testing.expect(!info.protect.EXECUTE_READWRITE);
    try std.testing.expectEqual(@as(usize, 15), @as(DeviceQuery, @ptrCast(orig))(10));
}
