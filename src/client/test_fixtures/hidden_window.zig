const std = @import("std");
const win = std.os.windows;

pub const W = std.unicode.utf8ToUtf16LeStringLiteral;

const WNDCLASSEXW = extern struct {
    cbSize: u32 = @sizeOf(WNDCLASSEXW),
    style: u32 = 0,
    lpfnWndProc: *const fn (win.HWND, u32, usize, isize) callconv(.winapi) isize,
    cbClsExtra: i32 = 0,
    cbWndExtra: i32 = 0,
    hInstance: ?win.HINSTANCE = null,
    hIcon: ?win.HANDLE = null,
    hCursor: ?win.HANDLE = null,
    hbrBackground: ?win.HANDLE = null,
    lpszMenuName: ?[*:0]const u16 = null,
    lpszClassName: [*:0]const u16,
    hIconSm: ?win.HANDLE = null,
};

const POINT = extern struct { x: i32 = 0, y: i32 = 0 };
const MSG = extern struct {
    hwnd: ?win.HWND = null,
    message: u32 = 0,
    wParam: usize = 0,
    lParam: isize = 0,
    time: u32 = 0,
    pt: POINT = .{},
};

extern "kernel32" fn GetModuleFileNameW(?win.HMODULE, [*]u16, u32) callconv(.winapi) u32;
extern "kernel32" fn SetCurrentDirectoryW([*:0]const u16) callconv(.winapi) win.BOOL;
extern "kernel32" fn GetModuleHandleW(?[*:0]const u16) callconv(.winapi) ?win.HINSTANCE;
pub extern "kernel32" fn GetTickCount64() callconv(.winapi) u64;
extern "kernel32" fn QueryPerformanceCounter(*i64) callconv(.winapi) win.BOOL;
pub extern "kernel32" fn Sleep(u32) callconv(.winapi) void;
pub extern "kernel32" fn GetStdHandle(u32) callconv(.winapi) ?win.HANDLE;
pub extern "kernel32" fn WriteFile(win.HANDLE, [*]const u8, u32, *u32, ?*anyopaque) callconv(.winapi) win.BOOL;
pub extern "kernel32" fn GetProcessId(win.HANDLE) callconv(.winapi) u32;
extern "user32" fn RegisterClassExW(*const WNDCLASSEXW) callconv(.winapi) u16;
extern "user32" fn CreateWindowExW(u32, [*:0]const u16, [*:0]const u16, u32, i32, i32, i32, i32, ?win.HWND, ?win.HANDLE, ?win.HINSTANCE, ?*anyopaque) callconv(.winapi) ?win.HWND;
extern "user32" fn DestroyWindow(win.HWND) callconv(.winapi) win.BOOL;
extern "user32" fn DefWindowProcW(win.HWND, u32, usize, isize) callconv(.winapi) isize;
extern "user32" fn PeekMessageW(*MSG, ?win.HWND, u32, u32, u32) callconv(.winapi) win.BOOL;
extern "user32" fn TranslateMessage(*const MSG) callconv(.winapi) win.BOOL;
extern "user32" fn DispatchMessageW(*const MSG) callconv(.winapi) isize;

var g_io: std.Io = undefined;
var g_role: []const u8 = "";
var g_timestamp_close: bool = false;
var g_done: bool = false;

fn wndProc(hwnd: win.HWND, msg: u32, wparam: usize, lparam: isize) callconv(.winapi) isize {
    if (msg == 0x0010) { // WM_CLOSE
        var name_buf: [256]u8 = undefined;
        const closed_name = std.fmt.bufPrint(&name_buf, "{s}.closed", .{g_role}) catch "fixture.closed";
        var content_buf: [32]u8 = undefined;
        const data: []const u8 = if (g_timestamp_close) blk: {
            var qpc: i64 = 0;
            _ = QueryPerformanceCounter(&qpc);
            break :blk std.fmt.bufPrint(&content_buf, "{d}", .{qpc}) catch "0";
        } else "1";
        std.Io.Dir.cwd().writeFile(g_io, .{ .sub_path = closed_name, .data = data }) catch {};
        g_done = true;
        return 0;
    }
    return DefWindowProcW(hwnd, msg, wparam, lparam);
}

pub fn executableDirAndSetCwd(allocator: std.mem.Allocator) ![]const u8 {
    const buf = try allocator.alloc(u16, 32768);
    defer allocator.free(buf);
    const len = GetModuleFileNameW(null, buf.ptr, @intCast(buf.len));
    if (len == 0 or len >= buf.len) return error.ModulePathUnavailable;
    const exe_utf8 = try std.unicode.utf16LeToUtf8Alloc(allocator, buf[0..len]);
    const dir = std.fs.path.dirname(exe_utf8) orelse return error.InvalidExecutableDir;
    const dir_w = try std.unicode.utf8ToUtf16LeAllocZ(allocator, dir);
    defer allocator.free(dir_w);
    _ = SetCurrentDirectoryW(dir_w);
    return exe_utf8;
}

pub fn fileExists(io: std.Io, sub_path: []const u8) bool {
    std.Io.Dir.cwd().access(io, sub_path, .{}) catch return false;
    return true;
}

pub fn spawnDetached(io: std.Io, argv: []const []const u8) !void {
    const child = try std.process.spawn(io, .{
        .argv = argv,
        .stdin = .ignore,
        .stdout = .ignore,
        .stderr = .ignore,
        .create_no_window = true,
    });
    win.CloseHandle(child.thread_handle);
    if (child.id) |handle| win.CloseHandle(handle);
}

pub fn spawnAndWait(io: std.Io, argv: []const []const u8) !void {
    var child = try std.process.spawn(io, .{
        .argv = argv,
        .stdin = .ignore,
        .stdout = .ignore,
        .stderr = .ignore,
        .create_no_window = true,
    });
    _ = try child.wait(io);
}

pub fn runWindow(io: std.Io, role: []const u8, write_ready: bool, timestamp_close: bool) !void {
    g_io = io;
    g_role = role;
    g_timestamp_close = timestamp_close;
    g_done = false;

    const hinst = GetModuleHandleW(null);
    const class_name = W("PyroisStubWindow");
    const wc: WNDCLASSEXW = .{
        .lpfnWndProc = wndProc,
        .hInstance = hinst,
        .lpszClassName = class_name,
    };
    _ = RegisterClassExW(&wc);
    const hwnd = CreateWindowExW(
        0,
        class_name,
        W("Pyrois stub fixture"),
        0x00CF0000, // WS_OVERLAPPEDWINDOW
        0,
        0,
        100,
        100,
        null,
        null,
        hinst,
        null,
    ) orelse return error.CreateWindowFailed;

    if (write_ready) {
        var name_buf: [256]u8 = undefined;
        const ready_name = std.fmt.bufPrint(&name_buf, "{s}.ready", .{role}) catch return error.NameTooLong;
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = ready_name, .data = "ready" });
    }

    const start = GetTickCount64();
    var msg: MSG = .{};
    while (!g_done and !fileExists(io, "cleanup") and GetTickCount64() - start < 15_000) {
        while (PeekMessageW(&msg, null, 0, 0, 1) != .FALSE) {
            _ = TranslateMessage(&msg);
            _ = DispatchMessageW(&msg);
        }
        Sleep(5);
    }
    _ = DestroyWindow(hwnd);
}
