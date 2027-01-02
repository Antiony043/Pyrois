const std = @import("std");
const win32 = @import("win32.zig");

/// 14-byte RIP-relative indirect jump (`ff 25 00 00 00 00 <u64>`);
/// preserves all volatile and argument registers across hook entry.
pub const Jump = extern struct {
    opcode: [2]u8 = .{ 0xff, 0x25 },
    disp: [4]u8 = .{ 0, 0, 0, 0 },
    destination: u64 align(1),

    pub fn init(destination: usize) Jump {
        return .{ .destination = std.mem.nativeToLittle(u64, destination) };
    }

    pub fn bytes(self: Jump) [size]u8 {
        return std.mem.asBytes(&self).*;
    }
};

pub const size = @sizeOf(Jump);

comptime {
    std.debug.assert(size == 14);
    std.debug.assert(@offsetOf(Jump, "opcode") == 0);
    std.debug.assert(@offsetOf(Jump, "disp") == 2);
    std.debug.assert(@offsetOf(Jump, "destination") == 6);
}

pub const WriteError = error{
    ProtectCodeFailed,
    RestoreProtectionFailed,
    FlushInstructionsFailed,
};

pub const TrampolineError = error{
    UnexpectedDeviceFpPrologue,
    AllocationFailed,
    ProtectCodeFailed,
    FlushInstructionsFailed,
};

/// RIP-relative indirect jump; does not clobber an argument or scratch register.
pub fn jump(destination: usize) [size]u8 {
    return Jump.init(destination).bytes();
}

/// The caller publishes this original entry before installing the permanent
/// detour and owns it for as long as the replacement can be called.
/// Uses strict W^X transitions (RW allocation -> copy -> RX + FlushInstructionCache).
pub fn prepareDeviceFpOriginal(entry: usize, prefix: []const u8, status: *win32.Status) TrampolineError!*anyopaque {
    status.clear();
    if (entry == 0 or prefix.len < size) return error.UnexpectedDeviceFpPrologue;
    const total_len = std.math.add(usize, prefix.len, size) catch return error.UnexpectedDeviceFpPrologue;
    if (!std.mem.eql(u8, @as([*]const u8, @ptrFromInt(entry))[0..prefix.len], prefix)) {
        return error.UnexpectedDeviceFpPrologue;
    }
    const detour = jump(entry + prefix.len);
    const code = win32.kernel32.VirtualAlloc(
        null,
        total_len,
        .{ .COMMIT = true, .RESERVE = true },
        .{ .READWRITE = true },
    ) orelse return status.fail(error.AllocationFailed);
    errdefer _ = win32.kernel32.VirtualFree(code, 0, .{ .RELEASE = true });

    const dst: [*]u8 = @ptrCast(code);
    @memcpy(dst[0..prefix.len], prefix);
    @memcpy(dst[prefix.len..total_len], &detour);

    var previous: win32.PAGE = .{};
    if (win32.kernel32.VirtualProtect(code, total_len, .{ .EXECUTE_READ = true }, &previous) == .FALSE) {
        return status.fail(error.ProtectCodeFailed);
    }
    if (win32.kernel32.FlushInstructionCache(win32.kernel32.GetCurrentProcess(), code, total_len) == .FALSE) {
        return status.fail(error.FlushInstructionsFailed);
    }
    return code;
}

fn patchBytes(address: usize, bytes: []const u8, save_original: ?*[size]u8, status: *win32.Status) WriteError!void {
    status.clear();
    if (address == 0 or bytes.len == 0) {
        return status.failWith(error.ProtectCodeFailed, 87);
    }
    const pointer: *anyopaque = @ptrFromInt(address);
    var previous: win32.PAGE = .{};
    if (win32.kernel32.VirtualProtect(pointer, bytes.len, .{ .EXECUTE_READWRITE = true }, &previous) == .FALSE) {
        return status.fail(error.ProtectCodeFailed);
    }
    if (save_original) |dst| {
        dst.* = @as(*const [size]u8, @ptrFromInt(address)).*;
    }
    @memcpy(@as([*]u8, @ptrFromInt(address))[0..bytes.len], bytes);
    var unused: win32.PAGE = .{};
    const restored = win32.kernel32.VirtualProtect(pointer, bytes.len, previous, &unused) != .FALSE;
    const restore_error = if (restored) 0 else win32.lastErrorCode();
    const flushed = win32.kernel32.FlushInstructionCache(win32.kernel32.GetCurrentProcess(), pointer, bytes.len) != .FALSE;
    const flush_error = if (flushed) 0 else win32.lastErrorCode();
    if (!restored) return status.failWith(error.RestoreProtectionFailed, restore_error);
    if (!flushed) return status.failWith(error.FlushInstructionsFailed, flush_error);
}

/// Patch live executable memory by temporarily enabling write access, then
/// restoring prior protection and flushing the instruction cache.
pub fn write(address: usize, bytes: []const u8, status: *win32.Status) WriteError!void {
    return patchBytes(address, bytes, null, status);
}

pub const Hook = struct {
    address: usize,
    original: [size]u8,

    pub fn install(address: usize, destination: usize, status: *win32.Status) WriteError!Hook {
        var original: [size]u8 = undefined;
        try patchBytes(address, &jump(destination), &original, status);
        return .{ .address = address, .original = original };
    }

    pub fn restore(self: Hook, status: *win32.Status) WriteError!void {
        try write(self.address, &self.original, status);
    }
};
