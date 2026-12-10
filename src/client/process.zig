const std = @import("std");
const win = std.os.windows;
pub const State = enum { not_configured, stopped, running, unknown };
const Entry = extern struct {
    size: u32 = @sizeOf(Entry),
    usage: u32 = 0,
    pid: u32 = 0,
    heap: usize = 0,
    module: u32 = 0,
    threads: u32 = 0,
    parent: u32 = 0,
    priority: i32 = 0,
    flags: u32 = 0,
    exe: [260]u16 = @splat(0),
};
extern "kernel32" fn CreateToolhelp32Snapshot(u32, u32) callconv(.winapi) win.HANDLE;
extern "kernel32" fn Process32FirstW(win.HANDLE, *Entry) callconv(.winapi) win.BOOL;
extern "kernel32" fn Process32NextW(win.HANDLE, *Entry) callconv(.winapi) win.BOOL;
extern "kernel32" fn OpenProcess(u32, win.BOOL, u32) callconv(.winapi) ?win.HANDLE;
extern "kernel32" fn QueryFullProcessImageNameW(win.HANDLE, u32, [*]u16, *u32) callconv(.winapi) win.BOOL;
extern "kernel32" fn CompareStringOrdinal([*]const u16, i32, [*]const u16, i32, win.BOOL) callconv(.winapi) i32;
pub extern "kernel32" fn GetTickCount64() callconv(.winapi) u64;
extern "kernel32" fn CreateFileW([*:0]const u16, u32, u32, ?*anyopaque, u32, u32, ?win.HANDLE) callconv(.winapi) win.HANDLE;
extern "kernel32" fn GetFinalPathNameByHandleW(win.HANDLE, [*]u16, u32, u32) callconv(.winapi) u32;
extern "kernel32" fn GetFullPathNameW([*:0]const u16, u32, [*]u16, ?*?[*:0]u16) callconv(.winapi) u32;
extern "kernel32" fn GetProcessId(win.HANDLE) callconv(.winapi) u32;
extern "kernel32" fn GetProcessTimes(win.HANDLE, *win.FILETIME, *win.FILETIME, *win.FILETIME, *win.FILETIME) callconv(.winapi) win.BOOL;
extern "kernel32" fn GetSystemTimePreciseAsFileTime(*win.FILETIME) callconv(.winapi) void;
extern "kernel32" fn GetExitCodeProcess(win.HANDLE, *u32) callconv(.winapi) win.BOOL;
extern "user32" fn EnumWindows(*const fn (win.HWND, win.LPARAM) callconv(.winapi) win.BOOL, win.LPARAM) callconv(.winapi) win.BOOL;
extern "user32" fn GetWindowThreadProcessId(win.HWND, *u32) callconv(.winapi) u32;
extern "user32" fn GetWindow(win.HWND, u32) callconv(.winapi) ?win.HWND;
extern "user32" fn PostMessageW(win.HWND, u32, usize, isize) callconv(.winapi) win.BOOL;

pub fn alive(handle: win.HANDLE) !bool {
    var code: u32 = undefined;
    if (GetExitCodeProcess(handle, &code) == .FALSE) return error.ProcessWaitFailed;
    if (code != 259) return false;
    var born: win.FILETIME = undefined;
    var ended: win.FILETIME = undefined;
    var kernel: win.FILETIME = undefined;
    var user: win.FILETIME = undefined;
    if (GetProcessTimes(handle, &born, &ended, &kernel, &user) == .FALSE) return error.ProcessWaitFailed;
    return timestamp(ended) == 0;
}

fn timestamp(t: win.FILETIME) u64 {
    return (@as(u64, t.dwHighDateTime) << 32) | t.dwLowDateTime;
}

const Lifetime = struct { born: u64, ended: u64 };
fn lifetime(handle: win.HANDLE) !Lifetime {
    const running = try alive(handle);
    var born: win.FILETIME = undefined;
    var ended: win.FILETIME = undefined;
    var kernel: win.FILETIME = undefined;
    var user: win.FILETIME = undefined;
    if (GetProcessTimes(handle, &born, &ended, &kernel, &user) == .FALSE) return error.ProcessIdentityUnavailable;
    if (!running and timestamp(ended) == 0) return error.ProcessIdentityUnavailable;
    return .{ .born = timestamp(born), .ended = if (running) 0 else timestamp(ended) };
}

fn bornUnder(parent: Lifetime, child: u64, snapshot_time: u64) bool {
    return child > parent.born and child <= snapshot_time and (parent.ended == 0 or child < parent.ended);
}

fn openTrackedProcess(pid: u32) ?win.HANDLE {
    if (OpenProcess(query_limited | synchronize, .FALSE, pid)) |handle| return handle;
    if (@backingInt(win.GetLastError()) == 5) return OpenProcess(query_limited, .FALSE, pid);
    return null;
}

const path_capacity = 32768;

const PathScratch = struct {
    desired: []u16,
    image: []u16,
    actual: []u16,

    fn init(a: std.mem.Allocator) !PathScratch {
        const desired = try a.alloc(u16, path_capacity);
        errdefer a.free(desired);
        const image = try a.alloc(u16, path_capacity);
        errdefer a.free(image);
        const actual = try a.alloc(u16, path_capacity);
        return .{ .desired = desired, .image = image, .actual = actual };
    }

    fn deinit(self: PathScratch, a: std.mem.Allocator) void {
        a.free(self.actual);
        a.free(self.image);
        a.free(self.desired);
    }
};

/// The caller owns the returned kernel handle. A PID read from Toolhelp is
/// meaningful only during the recorded parent's lifetime and for the image
/// already present when the snapshot was taken.
pub fn childAt(a: std.mem.Allocator, parent: win.HANDLE, executable: []const u8) !?win.HANDLE {
    const parent_pid = GetProcessId(parent);
    if (parent_pid == 0) return error.ProcessIdentityUnavailable;
    const path = try std.unicode.utf8ToUtf16LeAllocZ(a, executable);
    defer a.free(path);
    for (path) |*c| if (c.* == '/') {
        c.* = '\\';
    };
    const scratch = try PathScratch.init(a);
    defer scratch.deinit(a);
    const desired = try canonical(path, scratch.desired);
    const name = try std.unicode.utf8ToUtf16LeAllocZ(a, std.fs.path.basename(executable));
    defer a.free(name);
    var taken: win.FILETIME = undefined;
    GetSystemTimePreciseAsFileTime(&taken);
    const snapshot = CreateToolhelp32Snapshot(2, 0);
    if (snapshot == win.INVALID_HANDLE_VALUE) return error.ProcessScanFailed;
    defer win.CloseHandle(snapshot);
    var entry: Entry = .{};
    if (Process32FirstW(snapshot, &entry) == .FALSE) return error.ProcessScanFailed;
    while (true) {
        if (entry.parent == parent_pid and equal(std.mem.sliceTo(&entry.exe, 0), name)) match: {
            const handle = openTrackedProcess(entry.pid) orelse {
                if (@backingInt(win.GetLastError()) == 87) break :match;
                return error.ProcessIdentityUnavailable;
            };
            var keep = false;
            defer if (!keep) win.CloseHandle(handle);
            if (!try matchesCanonicalImage(handle, desired, scratch.image, scratch.actual)) break :match;
            const times = try lifetime(handle);
            if (times.ended != 0 or !bornUnder(try lifetime(parent), times.born, timestamp(taken))) break :match;
            keep = true;
            return handle;
        }
        if (Process32NextW(snapshot, &entry) == .FALSE) {
            if (@backingInt(win.GetLastError()) != 18) return error.ProcessScanFailed;
            return null;
        }
    }
}

/// Resolves a direct child PID reported by a controlled launcher and accepts
/// it only when its canonical image and start time fall within `parent`'s lifetime.
pub fn openVerifiedChild(a: std.mem.Allocator, parent: win.HANDLE, pid: u32, executable: []const u8) !?win.HANDLE {
    if (pid == 0) return null;
    const path = try std.unicode.utf8ToUtf16LeAllocZ(a, executable);
    defer a.free(path);
    for (path) |*c| if (c.* == '/') {
        c.* = '\\';
    };
    const scratch = try PathScratch.init(a);
    defer scratch.deinit(a);
    const desired = try canonical(path, scratch.desired);
    var taken: win.FILETIME = undefined;
    GetSystemTimePreciseAsFileTime(&taken);
    const handle = openTrackedProcess(pid) orelse {
        if (@backingInt(win.GetLastError()) == 87) return null;
        return error.ProcessIdentityUnavailable;
    };
    var keep = false;
    defer if (!keep) win.CloseHandle(handle);
    if (!try matchesCanonicalImage(handle, desired, scratch.image, scratch.actual)) return null;
    const times = try lifetime(handle);
    if (!bornUnder(try lifetime(parent), times.born, timestamp(taken))) return null;
    keep = true;
    return handle;
}

const Windows = struct {
    handle: win.HANDLE,
    pid: u32,
    sent: bool = false,
    failure: ?anyerror = null,
    fn visit(window: win.HWND, data: win.LPARAM) callconv(.winapi) win.BOOL {
        const self: *Windows = @ptrFromInt(@as(usize, @bitCast(data)));
        var pid: u32 = 0;
        if (GetWindowThreadProcessId(window, &pid) == 0 or pid != self.pid) return .TRUE;
        if (GetWindow(window, 4) != null) return .TRUE; // Leave owned dialogs to the main window.
        const running = alive(self.handle) catch {
            self.failure = error.ProcessWaitFailed;
            return .FALSE;
        };
        if (!running) return .FALSE;
        if (PostMessageW(window, 0x0010, 0, 0) == .FALSE) {
            const code = @backingInt(win.GetLastError());
            if (code == 1400) return .TRUE; // Window closed during enumeration.
            self.failure = if (code == 5) error.CloseAccessDenied else error.WindowCloseFailed;
            return .FALSE;
        }
        self.sent = true;
        return .TRUE;
    }
};

pub fn closeWindows(handle: win.HANDLE) !bool {
    if (!try alive(handle)) return false;
    var ctx: Windows = .{ .handle = handle, .pid = GetProcessId(handle) };
    if (ctx.pid == 0) return error.ProcessIdentityUnavailable;
    const complete = EnumWindows(Windows.visit, @bitCast(@intFromPtr(&ctx)));
    if (ctx.failure) |err| return err;
    if (complete == .FALSE and try alive(handle)) return error.WindowScanFailed;
    return ctx.sent;
}

fn imageName(handle: win.HANDLE, buffer: []u16) ![:0]const u16 {
    var len: u32 = @intCast(buffer.len);
    if (QueryFullProcessImageNameW(handle, 0, buffer.ptr, &len) == .FALSE or len >= buffer.len) return error.ProcessIdentityUnavailable;
    buffer[len] = 0;
    return buffer[0..len :0];
}

fn matchesCanonicalImage(handle: win.HANDLE, desired: []const u16, image_buf: []u16, actual_buf: []u16) !bool {
    return equal(try canonical(try imageName(handle, image_buf), actual_buf), desired);
}

const ShellExec = extern struct {
    size: u32,
    mask: u32,
    window: ?win.HWND,
    verb: ?[*:0]const u16,
    file: ?[*:0]const u16,
    parameters: ?[*:0]const u16,
    directory: ?[*:0]const u16,
    show: i32,
    instance: ?win.HANDLE,
    id_list: ?*anyopaque,
    class: ?[*:0]const u16,
    class_key: ?win.HANDLE,
    hot_key: u32,
    icon: ?win.HANDLE,
    process: ?win.HANDLE,
};
extern "shell32" fn ShellExecuteExW(*ShellExec) callconv(.winapi) win.BOOL;
extern "ole32" fn CoInitializeEx(?*anyopaque, u32) callconv(.winapi) i32;
extern "ole32" fn CoUninitialize() callconv(.winapi) void;
extern "kernel32" fn DuplicateHandle(win.HANDLE, win.HANDLE, win.HANDLE, *win.HANDLE, u32, win.BOOL, u32) callconv(.winapi) win.BOOL;

pub const close_helper_arg = "--close-owned-client";
// SYNCHRONIZE is omitted across Windows integrity levels, so liveness and
// ancestry queries rely on PROCESS_QUERY_LIMITED_INFORMATION with a same-IL
// SYNCHRONIZE attempt when available.
const query_limited = 0x00001000;
const synchronize = 0x00100000;
const process_dup_handle = 0x0040;

pub fn closeHelperExit(err: anyerror) u8 {
    return switch (err) {
        error.InvalidCloseIdentity, error.InvalidCharacter, error.Overflow => 2,
        error.CloseAccessDenied => 5,
        error.NoClientWindow => 3,
        else => 1,
    };
}

/// Windows requests consent when a linked stop needs higher integrity. The helper
/// gets the specific game handle from this Pyrois instance, never a kill right.
pub fn requestElevatedClose(a: std.mem.Allocator, io: std.Io, game: win.HANDLE, path: []const u8) !win.HANDLE {
    if (!std.fs.path.isAbsolute(path) or !std.ascii.eqlIgnoreCase(std.fs.path.basename(path), "ZenlessZoneZeroBeta.exe")) return error.InvalidClientDirectory;
    const expected_path = try std.unicode.utf8ToUtf16LeAllocZ(a, path);
    defer a.free(expected_path);
    const scratch = try PathScratch.init(a);
    defer scratch.deinit(a);
    if (!try matchesCanonicalImage(game, try canonical(expected_path, scratch.desired), scratch.image, scratch.actual)) return error.InvalidCloseIdentity;
    const actual_path = try std.unicode.utf16LeToUtf8Alloc(a, try imageName(game, scratch.image));
    defer a.free(actual_path);
    if (std.mem.indexOfAny(u8, actual_path, "\"\r\n") != null) return error.InvalidClientDirectory;
    const exe = try std.process.executablePathAlloc(io, a);
    defer a.free(exe);
    const file = try std.unicode.utf8ToUtf16LeAllocZ(a, exe);
    defer a.free(file);
    const parameters = try std.fmt.allocPrint(a, "{s} {d} {d} {d} {d} {d} \"{s}\"", .{ close_helper_arg, win.GetCurrentProcessId(), (try lifetime(win.GetCurrentProcess())).born, @intFromPtr(game), GetProcessId(game), (try lifetime(game)).born, actual_path });
    defer a.free(parameters);
    const wide = try std.unicode.utf8ToUtf16LeAllocZ(a, parameters);
    defer a.free(wide);
    const com = CoInitializeEx(null, 2 | 4);
    if (com < 0 and com != @as(i32, @bitCast(@as(u32, 0x80010106)))) return error.ShellInitializationFailed;
    defer if (com >= 0) CoUninitialize();
    var request = std.mem.zeroes(ShellExec);
    request.size = @sizeOf(ShellExec);
    request.mask = 0x40 | 0x100 | 0x400;
    request.verb = std.unicode.utf8ToUtf16LeStringLiteral("runas");
    request.file = file;
    request.parameters = wide;
    if (ShellExecuteExW(&request) == .FALSE) {
        if (@backingInt(win.GetLastError()) == 1223) return error.ElevationCancelled;
        return error.CannotRequestElevation;
    }
    return request.process orelse error.ElevatedHandleMissing;
}

/// No UI, settings, services or arbitrary commands are initialized in this mode.
pub fn runCloseHelper(a: std.mem.Allocator, args: []const []const u8) !void {
    if (args.len != 6) return error.InvalidCloseIdentity;
    const caller_pid = try std.fmt.parseInt(u32, args[0], 10);
    const caller_birth = try std.fmt.parseInt(u64, args[1], 10);
    const remote = try std.fmt.parseInt(usize, args[2], 10);
    const game_pid = try std.fmt.parseInt(u32, args[3], 10);
    const game_birth = try std.fmt.parseInt(u64, args[4], 10);
    if (remote == 0 or caller_pid == 0 or game_pid == 0 or !std.ascii.eqlIgnoreCase(std.fs.path.basename(args[5]), "ZenlessZoneZeroBeta.exe")) return error.InvalidCloseIdentity;
    const caller = OpenProcess(query_limited | process_dup_handle, .FALSE, caller_pid) orelse return error.ProcessIdentityUnavailable;
    defer win.CloseHandle(caller);
    const caller_buf = try a.alloc(u16, path_capacity);
    defer a.free(caller_buf);
    const self_buf = try a.alloc(u16, path_capacity);
    defer a.free(self_buf);
    if (!try alive(caller) or (try lifetime(caller)).born != caller_birth or
        !equal(try imageName(caller, caller_buf), try imageName(win.GetCurrentProcess(), self_buf))) return error.InvalidCloseIdentity;
    var game: win.HANDLE = undefined;
    if (DuplicateHandle(caller, @ptrFromInt(remote), win.GetCurrentProcess(), &game, query_limited, .FALSE, 0) == .FALSE) return error.ProcessIdentityUnavailable;
    defer win.CloseHandle(game);
    const expected = try std.unicode.utf8ToUtf16LeAllocZ(a, args[5]);
    defer a.free(expected);
    // The privileged process never opens a filesystem path supplied by its caller.
    if (GetProcessId(game) != game_pid or (try lifetime(game)).born != game_birth or !equal(try imageName(game, caller_buf), expected)) return error.InvalidCloseIdentity;
    if (try alive(game) and !try closeWindows(game)) return error.NoClientWindow;
}

pub fn testCloseHelperForOwnedGame(a: std.mem.Allocator, game: win.HANDLE, expected: []const u8) !void {
    if (!@import("builtin").is_test) @compileError("Test caller only");
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    const scratch = arena.allocator();
    const made = (try lifetime(game)).born;
    var args = [_][]const u8{
        try std.fmt.allocPrint(scratch, "{d}", .{win.GetCurrentProcessId()}),
        try std.fmt.allocPrint(scratch, "{d}", .{(try lifetime(win.GetCurrentProcess())).born}),
        try std.fmt.allocPrint(scratch, "{d}", .{@intFromPtr(game)}),
        try std.fmt.allocPrint(scratch, "{d}", .{GetProcessId(game)}),
        try std.fmt.allocPrint(scratch, "{d}", .{made + 1}),
        expected,
    };
    try std.testing.expectError(error.InvalidCloseIdentity, runCloseHelper(a, &args));
    args[4] = try std.fmt.allocPrint(scratch, "{d}", .{made});
    const correct_pid = args[3];
    args[3] = "0";
    try std.testing.expectError(error.InvalidCloseIdentity, runCloseHelper(a, &args));
    args[3] = correct_pid;
    args[5] = "C:\\unused-pyrois-close-fixture\\ZenlessZoneZeroBeta.exe";
    try std.testing.expectError(error.InvalidCloseIdentity, runCloseHelper(a, &args));
    try std.testing.expect(try alive(game));
    args[5] = expected;
    try runCloseHelper(a, &args);
}

test "parent PID reuse and a candidate created after the snapshot do not establish ownership" {
    const parent: Lifetime = .{ .born = 100, .ended = 250 };
    try std.testing.expect(bornUnder(parent, 150, 300));
    try std.testing.expect(!bornUnder(parent, 90, 300));
    try std.testing.expect(!bornUnder(parent, 251, 300));
    try std.testing.expect(!bornUnder(parent, 250, 300));
    try std.testing.expect(!bornUnder(parent, 100, 300));
    try std.testing.expect(!bornUnder(.{ .born = 100, .ended = 0 }, 301, 300));
    try std.testing.expect(bornUnder(.{ .born = 100, .ended = 0 }, 300, 300));
}

fn canonical(input: [:0]const u16, buffer: []u16) ![]const u16 {
    const file = CreateFileW(input, 0x80, 7, null, 3, 0, null);
    if (file != win.INVALID_HANDLE_VALUE) {
        defer win.CloseHandle(file);
        const length = GetFinalPathNameByHandleW(file, buffer.ptr, @intCast(buffer.len), 0);
        if (length == 0 or length >= buffer.len) return error.ClientPathUnavailable;
        return buffer[0..length];
    }
    const err = @backingInt(win.GetLastError());
    if (err != 2 and err != 3) return error.ClientPathUnavailable;
    const length = GetFullPathNameW(input, @intCast(buffer.len), buffer.ptr, null);
    if (length == 0 or length >= buffer.len) return error.ClientPathUnavailable;
    return buffer[0..length];
}

const NormalizedPath = struct { slice: []const u16, unc: bool };

fn normalizeComparable(p: []const u16) NormalizedPath {
    const unc_prefix = std.unicode.utf8ToUtf16LeStringLiteral("\\\\?\\UNC\\");
    const ext_prefix = std.unicode.utf8ToUtf16LeStringLiteral("\\\\?\\");
    const slash_prefix = std.unicode.utf8ToUtf16LeStringLiteral("\\\\");
    if (p.len >= unc_prefix.len and CompareStringOrdinal(p.ptr, @intCast(unc_prefix.len), unc_prefix.ptr, @intCast(unc_prefix.len), .TRUE) == 2) {
        return .{ .slice = p[unc_prefix.len..], .unc = true };
    }
    if (std.mem.startsWith(u16, p, ext_prefix)) {
        return .{ .slice = p[ext_prefix.len..], .unc = false };
    }
    if (std.mem.startsWith(u16, p, slash_prefix)) {
        return .{ .slice = p[slash_prefix.len..], .unc = true };
    }
    return .{ .slice = p, .unc = false };
}

fn equal(a: []const u16, b: []const u16) bool {
    const left = normalizeComparable(a);
    const right = normalizeComparable(b);
    if (left.unc != right.unc) return false;
    return CompareStringOrdinal(left.slice.ptr, @intCast(left.slice.len), right.slice.ptr, @intCast(right.slice.len), .TRUE) == 2;
}

fn inspectTargets(a: std.mem.Allocator, comptime N: usize, executables: [N][]const u8) ![N]State {
    for (executables) |exe| {
        if (!std.fs.path.isAbsolute(exe)) return error.AbsoluteClientPathRequired;
    }
    const scratch = try PathScratch.init(a);
    defer scratch.deinit(a);

    var desired: [N]?[]u16 = @splat(null);
    defer for (desired) |d| if (d) |slice| a.free(slice);
    var names: [N]?[:0]u16 = @splat(null);
    defer for (names) |n| if (n) |slice| a.free(slice);

    var states: [N]State = @splat(.stopped);
    var active: usize = 0;
    for (executables, 0..) |exe, i| {
        const expected = try std.unicode.utf8ToUtf16LeAllocZ(a, exe);
        defer a.free(expected);
        for (expected) |*c| if (c.* == '/') {
            c.* = '\\';
        };
        const canon = canonical(expected, scratch.desired) catch {
            states[i] = .unknown;
            continue;
        };
        desired[i] = try a.dupe(u16, canon);
        names[i] = try std.unicode.utf8ToUtf16LeAllocZ(a, std.fs.path.basename(exe));
        active += 1;
    }
    if (active == 0) return states;

    const snapshot = CreateToolhelp32Snapshot(2, 0);
    if (snapshot == win.INVALID_HANDLE_VALUE) return @splat(.unknown);
    defer win.CloseHandle(snapshot);
    var entry: Entry = .{};
    if (Process32FirstW(snapshot, &entry) == .FALSE) return @splat(.unknown);

    var unknown: [N]bool = @splat(false);
    var running_count: usize = 0;
    while (true) {
        const exe_name = std.mem.sliceTo(&entry.exe, 0);
        var matched_mask: [N]bool = @splat(false);
        var any_match = false;
        for (0..N) |i| {
            if (states[i] == .running or desired[i] == null) continue;
            if (equal(exe_name, names[i].?)) {
                matched_mask[i] = true;
                any_match = true;
            }
        }
        if (any_match) {
            if (OpenProcess(query_limited, .FALSE, entry.pid)) |handle| {
                defer win.CloseHandle(handle);
                if (imageName(handle, scratch.image)) |img| {
                    if (canonical(img, scratch.actual)) |actual_path| {
                        for (0..N) |i| {
                            if (!matched_mask[i]) continue;
                            if (equal(actual_path, desired[i].?)) {
                                states[i] = .running;
                                running_count += 1;
                            }
                        }
                    } else |_| {
                        for (0..N) |i| if (matched_mask[i]) {
                            unknown[i] = true;
                        };
                    }
                } else |_| {
                    for (0..N) |i| if (matched_mask[i]) {
                        unknown[i] = true;
                    };
                }
            } else if (@backingInt(win.GetLastError()) != 87) {
                for (0..N) |i| if (matched_mask[i]) {
                    unknown[i] = true;
                };
            }
            if (running_count == active) break;
        }
        if (Process32NextW(snapshot, &entry) == .FALSE) {
            if (@backingInt(win.GetLastError()) != 18) {
                for (0..N) |i| if (states[i] != .running and desired[i] != null) {
                    unknown[i] = true;
                };
            }
            break;
        }
    }
    for (0..N) |i| {
        if (states[i] == .stopped and unknown[i]) states[i] = .unknown;
    }
    return states;
}

/// Checks running processes matching the target executable name.
pub fn inspect(a: std.mem.Allocator, executable: []const u8) !State {
    return (try inspectTargets(a, 1, .{executable}))[0];
}

/// Checks two executables with a single Toolhelp snapshot and one scratch buffer set.
pub fn inspectPair(a: std.mem.Allocator, first: []const u8, second: []const u8) ![2]State {
    return inspectTargets(a, 2, .{ first, second });
}

pub fn requireStopped(a: std.mem.Allocator, directory: []const u8) !void {
    const game = try std.fs.path.join(a, &.{ directory, "ZenlessZoneZeroBeta.exe" });
    defer a.free(game);
    const eous = try std.fs.path.join(a, &.{ directory, "Eous.exe" });
    defer a.free(eous);
    for (try inspectPair(a, game, eous)) |state| {
        switch (state) {
            .stopped => {},
            .running => return error.ClientRunning,
            .unknown, .not_configured => return error.ClientStateUnknown,
        }
    }
}

test "unrelated process basenames do not imply a selected client is running" {
    const state = try inspect(std.testing.allocator, "C:\\pyrois-test-never-installed\\ZenlessZoneZeroBeta.exe");
    try std.testing.expect(state == .stopped or state == .unknown);
    try std.testing.expectError(error.AbsoluteClientPathRequired, inspect(std.testing.allocator, "ZenlessZoneZeroBeta.exe"));
}

test "query-limited handles report process liveness and disambiguate exit code 259" {
    const io = std.testing.io;
    var child = try std.process.spawn(io, .{ .argv = &.{ "cmd.exe", "/d", "/c", "exit", "259" }, .create_no_window = true });
    const limited = OpenProcess(query_limited, .FALSE, GetProcessId(child.id.?)) orelse return error.OpenProcessFailed;
    defer win.CloseHandle(limited);
    _ = try child.wait(io);
    try std.testing.expect(!try alive(limited));
    try std.testing.expect((try lifetime(limited)).ended != 0);
}

test "openVerifiedChild accepts owned child PIDs and rejects unrelated processes" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var sibling = try std.process.spawn(io, .{ .argv = &.{ "cmd.exe", "/d", "/c", "ping -n 3 127.0.0.1 >nul" }, .create_no_window = true });
    defer _ = sibling.wait(io) catch {};
    var parent_proc = try std.process.spawn(io, .{ .argv = &.{ "cmd.exe", "/d", "/c", "ping -n 3 127.0.0.1 >nul" }, .create_no_window = true });
    defer _ = parent_proc.wait(io) catch {};
    const image_buf = try a.alloc(u16, path_capacity);
    defer a.free(image_buf);
    const exe = try std.unicode.utf16LeToUtf8Alloc(a, try imageName(parent_proc.id.?, image_buf));
    defer a.free(exe);
    try std.testing.expect((try openVerifiedChild(a, win.GetCurrentProcess(), 0, exe)) == null);
    try std.testing.expect((try openVerifiedChild(a, parent_proc.id.?, GetProcessId(sibling.id.?), exe)) == null);
    const verified = (try openVerifiedChild(a, win.GetCurrentProcess(), GetProcessId(parent_proc.id.?), exe)).?;
    defer win.CloseHandle(verified);
    try std.testing.expect(try alive(verified));

    // Repeated immediate verification after spawn must never spuriously fail on coarse system ticks.
    for (0..6) |_| {
        var rapid = try std.process.spawn(io, .{ .argv = &.{ "cmd.exe", "/d", "/c", "ping -n 2 127.0.0.1 >nul" }, .create_no_window = true });
        defer _ = rapid.wait(io) catch {};
        const handle = (try openVerifiedChild(a, win.GetCurrentProcess(), GetProcessId(rapid.id.?), exe)) orelse
            return error.ImmediateChildRejected;
        win.CloseHandle(handle);
    }
}

test "equal normalizes extended UNC and local paths without conflating namespaces" {
    const W = std.unicode.utf8ToUtf16LeStringLiteral;
    try std.testing.expect(equal(W("\\\\?\\UNC\\server\\share\\Eous.exe"), W("\\\\server\\share\\eous.exe")));
    try std.testing.expect(equal(W("\\\\?\\unc\\Server\\Share\\a.exe"), W("\\\\SERVER\\share\\A.exe")));
    try std.testing.expect(equal(W("\\\\?\\C:\\Game\\Eous.exe"), W("c:\\game\\eous.exe")));
    try std.testing.expect(!equal(W("\\\\?\\UNC\\C:\\Game\\Eous.exe"), W("C:\\Game\\Eous.exe")));
    const pair = try inspectPair(
        std.testing.allocator,
        "C:\\pyrois-test-never-installed\\Eous.exe",
        "C:\\pyrois-test-never-installed\\ZenlessZoneZeroBeta.exe",
    );
    try std.testing.expect(pair[0] == .stopped or pair[0] == .unknown);
    try std.testing.expect(pair[1] == .stopped or pair[1] == .unknown);
}
