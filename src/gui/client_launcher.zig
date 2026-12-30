const std = @import("std");
const i18n = @import("i18n.zig");
const Notifications = @import("notifications.zig");
const profile = @import("client_profile");
const win = std.os.windows;
const Launcher = @This();
const tracking = @import("client_process");
pub const ClientState = tracking.State;
const close_timeout_ms = 15_000;

const pipe_prefix = "PYROIS_BRIDGE_PID=";
const handle_flag_inherit: u32 = 1;
const SecurityAttributes = extern struct {
    nLength: u32 = @sizeOf(SecurityAttributes),
    lpSecurityDescriptor: ?*anyopaque = null,
    bInheritHandle: win.BOOL = .FALSE,
};
extern "kernel32" fn WaitForSingleObject(win.HANDLE, u32) callconv(.winapi) u32;
extern "kernel32" fn GetExitCodeProcess(win.HANDLE, *u32) callconv(.winapi) win.BOOL;
extern "kernel32" fn CreatePipe(*win.HANDLE, *win.HANDLE, ?*SecurityAttributes, u32) callconv(.winapi) win.BOOL;
extern "kernel32" fn SetHandleInformation(win.HANDLE, u32, u32) callconv(.winapi) win.BOOL;
extern "kernel32" fn PeekNamedPipe(win.HANDLE, ?*anyopaque, u32, ?*u32, ?*u32, ?*u32) callconv(.winapi) win.BOOL;
extern "kernel32" fn ReadFile(win.HANDLE, [*]u8, u32, *u32, ?*anyopaque) callconv(.winapi) win.BOOL;

path: ?[]u8 = null,
process: ?win.HANDLE = null,
// The completed Eous handle remains an identity anchor for its descendants.
origin: ?win.HANDLE = null,
bridge: ?win.HANDLE = null,
bridge_pipe: ?win.HANDLE = null,
bridge_buf: [64]u8 = undefined,
bridge_len: usize = 0,
bridge_discard_line: bool = false,
game: ?win.HANDLE = null,
close_helper: ?win.HANDLE = null,
stop: enum { idle, waiting, elevation, manual } = .idle,
stop_since: u64 = 0,
game_close_sent: bool = false,
origin_close_sent: bool = false,
bridge_close_sent: bool = false,
client_state: ClientState = .not_configured,
launcher_state: ClientState = .not_configured,
last_scan: u64 = 0,
message: [384:0]u8 = @splat(0),
message_en: [384:0]u8 = @splat(0),
last_failed: bool = false,
pending_result: ?bool = null,

pub fn setPath(self: *Launcher, allocator: std.mem.Allocator, path: []const u8) !void {
    if (self.hasRun()) return error.LaunchInProgress;
    const owned = if (path.len == 0) null else try allocator.dupe(u8, path);
    if (self.path) |old| allocator.free(old);
    self.path = owned;
    self.client_state = if (owned == null) .not_configured else .unknown;
    self.launcher_state = self.client_state;
    self.last_scan = 0;
}

pub fn deinit(self: *Launcher, allocator: std.mem.Allocator) void {
    if (self.path) |path| allocator.free(path);
    if (self.process) |process| win.CloseHandle(process);
    self.releaseRun();
}

fn releaseRun(self: *Launcher) void {
    inline for (.{ "origin", "bridge", "bridge_pipe", "game", "close_helper" }) |field| {
        if (@field(self, field)) |handle| win.CloseHandle(handle);
        @field(self, field) = null;
    }
    self.bridge_len = 0;
    self.bridge_discard_line = false;
    self.game_close_sent = false;
    self.origin_close_sent = false;
    self.bridge_close_sent = false;
    self.stop = .idle;
}

pub fn hasRun(self: *const Launcher) bool {
    return self.process != null or self.origin != null;
}

fn report(self: *Launcher, completed: ?bool, comptime chinese: []const u8, comptime english: []const u8, args: anytype) void {
    // Only static messages, error names and Win32 status codes are formatted here.
    _ = i18n.bufPrintTruncateZ(&self.message, chinese, args);
    _ = i18n.bufPrintTruncateZ(&self.message_en, english, args);
    self.last_failed = (completed == false);
    self.pending_result = completed;
}

fn clearNotice(self: *Launcher) void {
    self.message[0] = 0;
    self.message_en[0] = 0;
    self.last_failed = false;
    self.pending_result = null;
}

/// Only errors or active stop-wait states need an inline banner on the Run page;
/// routine launches and clean exits are already reflected by the status indicator.
pub fn showInlineMessage(self: *const Launcher) bool {
    return self.message[0] != 0 and (self.last_failed or self.stop != .idle);
}

pub fn messageText(self: *const Launcher) [:0]const u8 {
    return std.mem.sliceTo(if (i18n.current == .en) &self.message_en else &self.message, 0);
}

pub fn reportStartError(self: *Launcher, err: anyerror) void {
    if (err == error.LauncherCreateFailed) return; // startChecked retained the system error.
    if (err == error.PreviousLauncherVersion) {
        self.report(false, "所选 Eous／Corona 配套版本与当前服务器（" ++ profile.version ++ "）不匹配。请在「运行」或「设置」中点击「安装补丁到游戏目录」，或单独运行服务器。", "The selected Eous/Corona patch does not match the current server (" ++ profile.version ++ "). Click Install patch to game folder in Run or Settings, or run the server on its own.", .{});
        return;
    }
    self.report(false, "无法启动游戏（{t}）。请检查运行状态及所选启动器。", "Cannot launch the game ({t}). Check the service status and selected launcher.", .{err});
}

pub fn flushNotification(self: *Launcher, notifications: *Notifications, now_ms: i64) void {
    const ok = self.pending_result orelse return;
    self.pending_result = null;
    notifications.publish(.client, ok, std.mem.sliceTo(&self.message, 0), std.mem.sliceTo(&self.message_en, 0), now_ms);
}

pub fn start(self: *Launcher, allocator: std.mem.Allocator) !void {
    return self.startWithPair(allocator, tracking.inspectPair);
}

fn startChecked(self: *Launcher, allocator: std.mem.Allocator, comptime inspect: anytype) !void {
    const Adapter = struct {
        fn pair(a: std.mem.Allocator, first: []const u8, second: []const u8) ![2]ClientState {
            return .{
                inspect(a, first) catch .unknown,
                inspect(a, second) catch .unknown,
            };
        }
    };
    return self.startWithPair(allocator, Adapter.pair);
}

fn startWithPair(self: *Launcher, allocator: std.mem.Allocator, comptime inspect_pair: anytype) !void {
    if (self.process != null or self.stop != .idle) return error.LaunchInProgress;
    self.refreshStateWithPair(allocator, inspect_pair);
    if (self.launcher_state == .running) return error.LaunchInProgress;
    if (self.launcher_state == .unknown) return error.LauncherStateUnknown;
    if (self.client_state == .running) return error.ClientRunning;
    if (self.client_state == .unknown) return error.ClientStateUnknown;
    const path = self.path orelse return error.LauncherNotSelected;
    const executable = try std.unicode.utf8ToUtf16LeAllocZ(allocator, path);
    defer allocator.free(executable);
    const directory = try std.unicode.utf8ToUtf16LeAllocZ(allocator, std.fs.path.dirname(path).?);
    defer allocator.free(directory);
    // lpApplicationName selects exactly the picked image. argv[0] has no
    // spaces and Eous resolves its real directory via GetModuleFileNameW.
    var command = std.unicode.utf8ToUtf16LeStringLiteral("Eous.exe").*;
    var startup = std.mem.zeroes(win.STARTUPINFOW);
    startup.cb = @sizeOf(win.STARTUPINFOW);
    var security: SecurityAttributes = .{ .bInheritHandle = .TRUE };
    var read_pipe: ?win.HANDLE = null;
    var write_pipe: ?win.HANDLE = null;
    if (CreatePipe(@ptrCast(&read_pipe), @ptrCast(&write_pipe), &security, 0) != .FALSE) {
        if (SetHandleInformation(read_pipe.?, handle_flag_inherit, 0) == .FALSE) {
            win.CloseHandle(read_pipe.?);
            win.CloseHandle(write_pipe.?);
            read_pipe = null;
            write_pipe = null;
        } else {
            startup.dwFlags = win.STARTF_USESTDHANDLES;
            startup.hStdOutput = write_pipe;
        }
    }
    defer if (write_pipe) |pipe| win.CloseHandle(pipe);
    var child: win.PROCESS.INFORMATION = undefined;
    if (win.kernel32.CreateProcessW(executable, &command, null, null, if (write_pipe != null) .TRUE else .FALSE, .{ .create_no_window = true }, null, directory, &startup, &child) == .FALSE) {
        if (read_pipe) |pipe| win.CloseHandle(pipe);
        self.report(false, "启动 Eous 失败（Win32 {d}）。请核对游戏目录和启动器。", "Cannot start Eous (Win32 {d}). Check the game folder and launcher.", .{@backingInt(win.GetLastError())});
        return error.LauncherCreateFailed;
    }
    win.CloseHandle(child.hThread);
    self.releaseRun();
    self.bridge_pipe = read_pipe;
    self.process = child.hProcess;
    self.launcher_state = .running;
    self.report(null, "Eous 正在启动游戏。", "Eous is launching the game.", .{});
}

pub fn poll(self: *Launcher, io: std.Io) void {
    const now = tracking.GetTickCount64();
    const wait = if (self.process) |process| WaitForSingleObject(process, 0) else 258;
    const interval: u64 = if (self.process != null or self.stop != .idle) 200 else 1000;
    if (self.last_scan != 0 and now - self.last_scan < interval and wait == 258) return;
    self.last_scan = now;
    self.refreshState(std.heap.smp_allocator);
    if (!self.hasRun()) return;
    if (wait != 258) {
        const process = self.process.?;
        self.origin = process;
        self.process = null;
        var code: u32 = undefined;
        if (wait != 0 or GetExitCodeProcess(process, &code) == .FALSE) {
            self.report(false, "无法读取 Eous 结果（Win32 {d}）。请查看游戏目录中的 Eous.log。", "Cannot read the Eous result (Win32 {d}). See Eous.log in the game folder.", .{@backingInt(win.GetLastError())});
        } else if (code != 0) {
            self.report(false, "Eous 启动未完成（退出码 {d}）。请查看游戏目录中的 Eous.log。", "Eous did not finish launching (exit code {d}). See Eous.log in the game folder.", .{code});
        } else if (self.stop == .idle) self.report(true, "Eous 已确认客户端配套就绪。", "Eous confirmed that the client patch is ready.", .{});
    }
    self.pollRun(now, io, tracking.closeWindows, tracking.requestElevatedClose) catch |err| {
        if (self.stop == .waiting) self.stopFailure(err);
    };
}

fn closeBridgePipe(self: *Launcher) void {
    if (self.bridge_pipe) |pipe| win.CloseHandle(pipe);
    self.bridge_pipe = null;
    self.bridge_len = 0;
    self.bridge_discard_line = false;
}

fn parseBridgeLine(raw: []const u8) ?u32 {
    const line = std.mem.trim(u8, raw, "\r \t");
    if (!std.mem.startsWith(u8, line, pipe_prefix)) return null;
    const pid = std.fmt.parseInt(u32, line[pipe_prefix.len..], 10) catch return null;
    return if (pid == 0) null else pid;
}

fn parseBridgeChunk(self: *Launcher, eof: bool) ?u32 {
    while (self.bridge_len > 0) {
        const data = self.bridge_buf[0..self.bridge_len];
        if (std.mem.indexOfScalar(u8, data, '\n')) |line_end| {
            var line_copy: [64]u8 = undefined;
            @memcpy(line_copy[0..line_end], data[0..line_end]);
            const remaining = self.bridge_len - (line_end + 1);
            if (remaining > 0) std.mem.copyForwards(u8, self.bridge_buf[0..remaining], data[line_end + 1 ..]);
            self.bridge_len = remaining;
            if (self.bridge_discard_line) {
                self.bridge_discard_line = false;
                continue;
            }
            if (parseBridgeLine(line_copy[0..line_end])) |pid| {
                self.closeBridgePipe();
                return pid;
            }
            continue;
        }
        if (eof) {
            const pid = if (!self.bridge_discard_line) parseBridgeLine(data) else null;
            self.bridge_len = 0;
            self.bridge_discard_line = false;
            if (pid) |found| {
                self.closeBridgePipe();
                return found;
            }
            return null;
        }
        if (self.bridge_len == self.bridge_buf.len) {
            self.bridge_len = 0;
            self.bridge_discard_line = true;
        }
        return null;
    }
    return null;
}

fn takeBridgePid(self: *Launcher) ?u32 {
    while (true) {
        var avail: u32 = 0;
        if (self.bridge_pipe) |pipe| {
            while (self.bridge_len < self.bridge_buf.len) {
                avail = 0;
                if (PeekNamedPipe(pipe, null, 0, null, &avail, null) == .FALSE) {
                    win.CloseHandle(pipe);
                    self.bridge_pipe = null;
                    break;
                }
                if (avail == 0) break;
                const wanted: u32 = @intCast(@min(@as(usize, avail), self.bridge_buf.len - self.bridge_len));
                var read: u32 = 0;
                if (ReadFile(pipe, self.bridge_buf[self.bridge_len..].ptr, wanted, &read, null) == .FALSE or read == 0) {
                    win.CloseHandle(pipe);
                    self.bridge_pipe = null;
                    break;
                }
                self.bridge_len += read;
            }
        }
        const eof = self.bridge_pipe == null;
        if (self.parseBridgeChunk(eof)) |pid| return pid;
        if (eof or avail == 0) return null;
    }
}

fn pollRun(self: *Launcher, now: u64, io: std.Io, comptime closeWindows: anytype, comptime elevate: anytype) !void {
    const root = self.process orelse self.origin.?;
    const a = std.heap.smp_allocator;
    const launcher_path = self.path orelse return error.LauncherNotSelected;
    const game_path = try std.fs.path.join(a, &.{ std.fs.path.dirname(launcher_path) orelse return error.InvalidClientDirectory, "ZenlessZoneZeroBeta.exe" });
    defer a.free(game_path);
    if (self.game == null) {
        self.game = try tracking.childAt(a, root, game_path);
        if (self.game == null) {
            if (self.bridge == null) {
                if (self.takeBridgePid()) |pid| self.bridge = try tracking.openVerifiedChild(a, root, pid, launcher_path);
                if (self.bridge == null) self.bridge = try tracking.childAt(a, root, launcher_path);
            }
            if (self.bridge) |bridge| self.game = try tracking.childAt(a, bridge, game_path);
        }
        if (self.game != null or self.bridge != null) self.closeBridgePipe();
        // The user may still be deciding a launch UAC prompt at the deadline.
        // Keep their stop intent if a verifiable game subsequently appears.
        if (self.game != null and self.stop == .manual) self.beginStop();
    } else if (self.bridge_pipe != null) {
        self.closeBridgePipe();
    }
    const root_alive = try tracking.alive(root);
    const bridge_alive = if (self.bridge) |h| try tracking.alive(h) else false;
    const game_alive = if (self.game) |h| try tracking.alive(h) else false;
    if (self.close_helper) |helper| {
        if (try tracking.alive(helper)) {
            if (self.stop == .waiting and now -| self.stop_since >= close_timeout_ms) return error.ElevatedCloseTimeout;
            return;
        }
        var code: u32 = 1;
        if (GetExitCodeProcess(helper, &code) == .FALSE) code = 1;
        win.CloseHandle(helper);
        self.close_helper = null;
        if (code != 0 and game_alive) return switch (code) {
            2 => error.InvalidCloseIdentity,
            3 => error.NoClientWindow,
            5 => error.CloseAccessDenied,
            else => error.ElevatedCloseFailed,
        };
        self.game_close_sent = true;
    }
    if (!root_alive and !bridge_alive and !game_alive and self.process == null) {
        if (self.game != null or (self.client_state == .stopped and self.launcher_state == .stopped)) {
            if (self.stop != .idle) {
                // Routine client/launcher exits are reflected by the status dot; avoid noisy banners/toasts.
                self.clearNotice();
            }
            self.releaseRun();
            return;
        }
        if (self.stop == .waiting) return error.ClientOwnershipUnconfirmed;
    }
    if (self.stop != .waiting) return;
    if (now -| self.stop_since >= close_timeout_ms) return error.ClientCloseTimeout;
    if (game_alive and !self.game_close_sent) {
        self.game_close_sent = closeWindows(self.game.?) catch |err| {
            if (err == error.CloseAccessDenied) {
                self.stop = .elevation;
                self.startCloseHelper(a, io, game_path, elevate);
                return;
            }
            return err;
        };
    }
    // A windowless launcher can be creating or resuming the game. Keep watching it
    // and catch the verified game window as soon as it appears.
    if (root_alive and !self.origin_close_sent) {
        self.origin_close_sent = closeWindows(root) catch |err| if (err == error.CloseAccessDenied) true else return err;
    }
    if (bridge_alive and !self.bridge_close_sent) {
        self.bridge_close_sent = closeWindows(self.bridge.?) catch |err| if (err == error.CloseAccessDenied) true else return err;
    }
}

fn stopFailure(self: *Launcher, err: anyerror) void {
    if (!@import("builtin").is_test) std.log.warn("client linked stop failed: {t}", .{err});
    self.stop = .manual;
    switch (err) {
        error.ClientOwnershipUnconfirmed, error.ProcessIdentityUnavailable, error.InvalidCloseIdentity => self.report(false, "无法核实当前进程属于本次启动（{t}）。服务继续停止并保存。请核对游戏目录，手动退出自己的客户端，或选择「不再等待客户端」。", "Process ownership could not be verified ({t}). Service shutdown and saving continue. Check the game folder and close your client manually, or stop waiting.", .{err}),
        error.ClientCloseTimeout, error.ElevatedCloseTimeout => self.report(false, "等待客户端退出已超过 15 秒。请查看游戏内退出确认或取消尚未完成的启动授权，再重试。服务继续停止并保存。", "The client did not exit within 15 seconds. Check for an in-game exit confirmation or cancel a pending launch authorization and retry. Service shutdown and saving continue.", .{}),
        else => self.report(false, "未能确认本次客户端已退出（{t}）。服务继续停止并保存。请手动退出游戏和启动器，然后重试。", "Client exit could not be confirmed ({t}). Service shutdown and saving continue. Close the game and launcher, then retry.", .{err}),
    }
}

pub fn requestStop(self: *Launcher, io: std.Io) void {
    if (!self.hasRun() or self.close_helper != null or self.stop == .waiting or self.stop == .elevation) return;
    self.beginStop();
    // A retained, verified game handle can receive WM_CLOSE in this click.
    // During launch, refresh ancestry and process state before reporting exit.
    if (self.game == null) return self.poll(io);
    self.pollRun(self.stop_since, io, tracking.closeWindows, tracking.requestElevatedClose) catch |err| self.stopFailure(err);
}

fn beginStop(self: *Launcher) void {
    self.stop = .waiting;
    self.stop_since = tracking.GetTickCount64();
    self.last_scan = 0;
    self.game_close_sent = false;
    self.origin_close_sent = false;
    self.bridge_close_sent = false;
    self.report(null, "正在等待本次启动的客户端与启动器退出。", "Waiting for this launch's client and launcher to exit.", .{});
}

pub fn authorizeClose(self: *Launcher, a: std.mem.Allocator, io: std.Io) void {
    if (self.stop != .elevation or self.game == null) return;
    const folder = std.fs.path.dirname(self.path orelse return) orelse return;
    const path = std.fs.path.join(a, &.{ folder, "ZenlessZoneZeroBeta.exe" }) catch |err| {
        self.stopFailure(err);
        return;
    };
    defer a.free(path);
    self.startCloseHelper(a, io, path, tracking.requestElevatedClose);
}

fn startCloseHelper(self: *Launcher, a: std.mem.Allocator, io: std.Io, path: []const u8, comptime elevate: anytype) void {
    self.close_helper = elevate(a, io, self.game.?, path) catch |err| {
        if (err == error.ElevationCancelled) {
            self.report(false, "已取消 Windows 授权。请手动退出游戏，或重新授权关闭。", "Windows authorization was cancelled. Exit the game manually or authorize closing again.", .{});
        } else self.stopFailure(err);
        return;
    };
    self.stop = .waiting;
    self.stop_since = tracking.GetTickCount64();
    self.last_scan = 0;
    self.report(null, "已取得授权，正在等待游戏退出。", "Authorized. Waiting for the game to exit.", .{});
}

pub fn refreshState(self: *Launcher, allocator: std.mem.Allocator) void {
    self.refreshStateWithPair(allocator, tracking.inspectPair);
}

fn refreshStateWithPair(self: *Launcher, allocator: std.mem.Allocator, comptime inspect_pair: anytype) void {
    const path = self.path orelse {
        self.client_state = .not_configured;
        self.launcher_state = .not_configured;
        return;
    };
    const directory = std.fs.path.dirname(path) orelse {
        self.client_state = .unknown;
        self.launcher_state = .unknown;
        return;
    };
    const game = std.fs.path.join(allocator, &.{ directory, "ZenlessZoneZeroBeta.exe" }) catch {
        self.client_state = .unknown;
        self.launcher_state = .unknown;
        return;
    };
    defer allocator.free(game);
    // Eous can spend time validating files or waiting for elevation before any
    // game process exists. Keep its state separate from the actual game.
    const states = inspect_pair(allocator, path, game) catch [2]ClientState{ .unknown, .unknown };
    self.launcher_state = states[0];
    self.client_state = states[1];
}

pub fn modificationBlocked(self: *const Launcher) bool {
    return self.hasRun() or self.client_state != .stopped or self.launcher_state != .stopped;
}

test "external Eous before game startup prevents a duplicate launch only in its own directory" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);
    try std.Io.Dir.cwd().copyFile(@import("client_test_fixtures").sleep_stub, tmp.dir, "Eous.exe", io, .{});
    const first = try std.fs.path.join(a, &.{ root, "Eous.exe" });
    defer a.free(first);
    const second = try std.fs.path.join(a, &.{ root, "另一 目录", "Eous.exe" });
    defer a.free(second);
    try tmp.dir.copyFile("Eous.exe", tmp.dir, "另一 目录/Eous.exe", io, .{ .make_path = true });

    var launcher: Launcher = .{};
    defer launcher.deinit(a);
    try std.testing.expect(launcher.path == null);
    try std.testing.expectEqual(ClientState.not_configured, launcher.launcher_state);
    try launcher.setPath(a, first);
    launcher.refreshState(a);
    try std.testing.expect(!launcher.modificationBlocked());
    // Another launch begins after the last frame's stopped snapshot.
    var external = try std.process.spawn(io, .{ .argv = &.{first}, .stdout = .ignore, .stderr = .ignore, .create_no_window = true });
    defer _ = external.wait(io) catch {};
    try std.testing.expectError(error.LaunchInProgress, launcher.start(a));
    try std.testing.expectEqual(ClientState.running, launcher.launcher_state);
    try std.testing.expectEqual(ClientState.stopped, launcher.client_state);
    try std.testing.expect(launcher.process == null);
    try std.testing.expect(launcher.modificationBlocked());

    // An independent launcher watches another installation with the same name.
    var other: Launcher = .{};
    defer other.deinit(a);
    try other.setPath(a, second);
    other.refreshState(a);
    try std.testing.expectEqual(ClientState.stopped, other.launcher_state);
    try std.testing.expect(!other.modificationBlocked());
    try other.start(a);
    try std.testing.expect(other.process != null);
    try std.testing.expect(other.pending_result == null);
    try std.testing.expectEqual(ClientState.running, other.launcher_state);
    try std.testing.expectEqual(ClientState.stopped, other.client_state);
    try std.testing.expectEqual(0, WaitForSingleObject(other.process.?, 10000));
    other.poll(io);
    other.refreshState(a);
    try std.testing.expect(other.process == null);
    try std.testing.expect(!other.modificationBlocked());
    try std.testing.expectEqual(true, other.pending_result.?);
}

test "an in-flight linked stop closes only the verified hidden game, including via a child launcher" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);
    try std.Io.Dir.cwd().copyFile(@import("client_test_fixtures").launcher_stub, tmp.dir, "Eous.exe", io, .{});
    try tmp.dir.copyFile("Eous.exe", tmp.dir, "ZenlessZoneZeroBeta.exe", io, .{});
    try tmp.dir.copyFile("Eous.exe", tmp.dir, "other/ZenlessZoneZeroBeta.exe", io, .{ .make_path = true });
    const selected = try std.fs.path.join(a, &.{ root, "Eous.exe" });
    defer a.free(selected);
    const game_path = try std.fs.path.join(a, &.{ root, "ZenlessZoneZeroBeta.exe" });
    defer a.free(game_path);
    const other = try std.fs.path.join(a, &.{ root, "other", "ZenlessZoneZeroBeta.exe" });
    defer a.free(other);
    var outside = try std.process.spawn(io, .{ .argv = &.{ other, "external" }, .create_no_window = true, .stdin = .ignore, .stdout = .ignore, .stderr = .ignore });
    defer {
        tmp.dir.writeFile(io, .{ .sub_path = "other/cleanup", .data = "" }) catch {};
        _ = outside.wait(io) catch {};
    }
    var launcher: Launcher = .{};
    defer launcher.deinit(a);
    try launcher.setPath(a, selected);
    // An already-running independent copy in the same directory has no launch anchor.
    var first = try std.process.spawn(io, .{ .argv = &.{ game_path, "before" }, .create_no_window = true, .stdin = .ignore, .stdout = .ignore, .stderr = .ignore });
    try std.testing.expectError(error.ClientRunning, launcher.start(a));
    launcher.requestStop(io);
    try std.testing.expect(launcher.stop == .idle and try tracking.alive(first.id.?));
    try tmp.dir.writeFile(io, .{ .sub_path = "cleanup", .data = "" });
    _ = try first.wait(io);
    try tmp.dir.deleteFile(io, "cleanup");
    try launcher.start(a);
    launcher.requestStop(io); // before delayed child creation
    var concurrent = try std.process.spawn(io, .{ .argv = &.{ game_path, "concurrent" }, .create_no_window = true, .stdin = .ignore, .stdout = .ignore, .stderr = .ignore });
    defer if (concurrent.id != null) {
        tmp.dir.writeFile(io, .{ .sub_path = "cleanup", .data = "" }) catch {};
        _ = concurrent.wait(io) catch {};
    };
    const until = tracking.GetTickCount64() + 10000;
    while (launcher.stop == .waiting and tracking.GetTickCount64() < until) {
        launcher.poll(io);
        try io.sleep(.fromMilliseconds(20), .awake);
    }
    try std.testing.expect(launcher.stop == .idle and !launcher.hasRun());
    try tmp.dir.access(io, "owned.closed", .{});
    try std.testing.expect(try tracking.alive(concurrent.id.?) and try tracking.alive(outside.id.?));
    try std.testing.expectError(error.FileNotFound, tmp.dir.access(io, "concurrent.closed", .{}));
    try std.testing.expectError(error.FileNotFound, tmp.dir.access(io, "other/external.closed", .{}));

    // Repeat with a second Eous in the verified chain, and exercise failure states.
    try tmp.dir.writeFile(io, .{ .sub_path = "cleanup", .data = "" });
    _ = try concurrent.wait(io);
    try tmp.dir.deleteFile(io, "cleanup");
    try tmp.dir.deleteFile(io, "owned.closed");
    try tmp.dir.deleteFile(io, "owned.ready");
    try tmp.dir.writeFile(io, .{ .sub_path = "bridge", .data = "" });
    try launcher.start(a);
    const until_bridge = tracking.GetTickCount64() + 10000;
    while ((launcher.game == null or launcher.process != null) and tracking.GetTickCount64() < until_bridge) {
        launcher.poll(io);
        try io.sleep(.fromMilliseconds(20), .awake);
    }
    try std.testing.expect(launcher.bridge != null and launcher.game != null and launcher.origin != null);
    launcher.beginStop();
    try std.testing.expectError(error.ClientCloseTimeout, launcher.pollRun(launcher.stop_since + 15000, io, tracking.closeWindows, tracking.requestElevatedClose));
    const Denied = struct {
        var requests: usize = 0;
        fn close(_: win.HANDLE) error{CloseAccessDenied}!bool {
            return error.CloseAccessDenied;
        }
        fn elevate(_: std.mem.Allocator, _: std.Io, _: win.HANDLE, _: []const u8) error{ElevationCancelled}!win.HANDLE {
            requests += 1;
            return error.ElevationCancelled;
        }
        fn consent(allocator: std.mem.Allocator, test_io: std.Io, target: win.HANDLE, path: []const u8) !win.HANDLE {
            try tracking.testCloseHelperForOwnedGame(allocator, target, path);
            // Stand in for the successful helper process, without showing UAC.
            const child = try std.process.spawn(test_io, .{ .argv = &.{ "cmd.exe", "/d", "/c", "exit", "0" }, .create_no_window = true });
            win.CloseHandle(child.thread_handle);
            return child.id.?;
        }
    };
    Denied.requests = 0;
    try launcher.pollRun(launcher.stop_since, io, Denied.close, Denied.elevate);
    try std.testing.expectEqual(1, Denied.requests);
    try std.testing.expect(launcher.stop == .elevation and launcher.pending_result == false);
    try launcher.pollRun(launcher.stop_since + 200, io, Denied.close, Denied.elevate);
    try std.testing.expectEqual(1, Denied.requests);
    try std.testing.expect(launcher.stop == .elevation and launcher.close_helper == null and try tracking.alive(launcher.game.?));
    // Retry the linked stop with consent and drive the real identity and window checks.
    launcher.requestStop(io); // Repeated stops cannot open another UAC prompt.
    try std.testing.expect(launcher.stop == .elevation and Denied.requests == 1);
    launcher.beginStop();
    try launcher.pollRun(launcher.stop_since, io, Denied.close, Denied.consent);
    try std.testing.expect(launcher.stop == .waiting and launcher.close_helper != null and launcher.pending_result == null);
    const end = tracking.GetTickCount64() + 5000;
    while (launcher.hasRun() and tracking.GetTickCount64() < end) {
        launcher.poll(io);
        try io.sleep(.fromMilliseconds(20), .awake);
    }
    try std.testing.expect(!launcher.hasRun());
    try tmp.dir.access(io, "owned.closed", .{});
    try std.testing.expect(try tracking.alive(outside.id.?));
    // A verified game already has its window. No further GUI frame or process
    // poll may be needed for that window to receive the first WM_CLOSE.
    try tmp.dir.deleteFile(io, "bridge");
    try tmp.dir.deleteFile(io, "owned.ready");
    try tmp.dir.deleteFile(io, "owned.closed");
    try launcher.start(a);
    const ready_by = tracking.GetTickCount64() + 10000;
    while (launcher.game == null or launcher.process != null) {
        if (tracking.GetTickCount64() >= ready_by) return error.FixtureTimeout;
        launcher.poll(io);
        try io.sleep(.fromMilliseconds(10), .awake);
    }
    try tmp.dir.access(io, "owned.ready", .{});
    var before_click: i64 = undefined;
    var frequency: i64 = undefined;
    try std.testing.expect(win.ntdll.RtlQueryPerformanceFrequency(&frequency).toBool());
    try std.testing.expect(win.ntdll.RtlQueryPerformanceCounter(&before_click).toBool());
    launcher.requestStop(io);
    try std.testing.expect(launcher.game_close_sent);
    try std.testing.expectEqual(0, WaitForSingleObject(launcher.game.?, 5000));
    const counter = try tmp.dir.readFileAlloc(io, "owned.closed", a, .limited(64));
    defer a.free(counter);
    const received = try std.fmt.parseInt(i64, counter, 10);
    try std.testing.expect(received >= before_click);
    std.debug.print("linked stop to hidden WM_CLOSE: {d} us, no intervening GUI poll\n", .{@divTrunc((received - before_click) * std.time.us_per_s, frequency)});
    launcher.last_scan = 0;
    launcher.poll(io);
    try std.testing.expect(!launcher.hasRun());
    // An unrelated same-folder game that appeared while a launcher was running
    // is deliberately not adopted, even after the launcher's successful exit.
    try tmp.dir.writeFile(io, .{ .sub_path = "no-child", .data = "" });
    try launcher.start(a);
    var independent = try std.process.spawn(io, .{ .argv = &.{ game_path, "unverified" }, .create_no_window = true, .stdin = .ignore, .stdout = .ignore, .stderr = .ignore });
    defer {
        tmp.dir.writeFile(io, .{ .sub_path = "cleanup", .data = "" }) catch {};
        _ = independent.wait(io) catch {};
    }
    launcher.requestStop(io);
    const until_unverified = tracking.GetTickCount64() + 5000;
    while (launcher.stop == .waiting and tracking.GetTickCount64() < until_unverified) {
        launcher.poll(io);
        try io.sleep(.fromMilliseconds(20), .awake);
    }
    try std.testing.expect(launcher.stop == .manual and launcher.game == null and try tracking.alive(independent.id.?));
}

test "a missing launcher returns a failure and preserves the Win32 result in both languages" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);
    const missing = try std.fs.path.join(a, &.{ root, "Eous.exe" });
    defer a.free(missing);
    var launcher: Launcher = .{};
    defer launcher.deinit(a);
    try launcher.setPath(a, missing);
    try std.testing.expectError(error.LauncherCreateFailed, launcher.start(a));
    launcher.reportStartError(error.LauncherCreateFailed);
    var notices: Notifications = .{};
    launcher.flushNotification(&notices, 10);
    try std.testing.expect(!notices.current.?.ok);
    try std.testing.expect(std.mem.indexOf(u8, &notices.current.?.chinese, "Win32 2") != null);
    try std.testing.expect(std.mem.indexOf(u8, &notices.current.?.english, "Cannot start Eous (Win32 2)") != null);
    notices.dismiss();
    launcher.flushNotification(&notices, 11);
    try std.testing.expect(notices.current == null);
}

test "inaccessible Eous status is unknown and is rechecked before launch" {
    const a = std.testing.allocator;
    const Denied = struct {
        var requests: usize = 0;
        fn inspect(_: std.mem.Allocator, path: []const u8) !ClientState {
            if (std.ascii.eqlIgnoreCase(std.fs.path.basename(path), "Eous.exe")) return error.AccessDenied;
            return .stopped;
        }
        fn unknown(_: std.mem.Allocator, path: []const u8) !ClientState {
            if (std.ascii.eqlIgnoreCase(std.fs.path.basename(path), "Eous.exe")) return .unknown;
            return .stopped;
        }
    };
    var launcher: Launcher = .{};
    defer launcher.deinit(a);
    try launcher.setPath(a, "C:\\unused-test-installation\\Eous.exe");
    inline for (.{ Denied.inspect, Denied.unknown }) |inspect| {
        launcher.client_state = .stopped;
        launcher.launcher_state = .stopped;
        try std.testing.expectError(error.LauncherStateUnknown, launcher.startChecked(a, inspect));
        try std.testing.expectEqual(ClientState.unknown, launcher.launcher_state);
        try std.testing.expectEqual(ClientState.stopped, launcher.client_state);
        try std.testing.expect(launcher.modificationBlocked());
        try std.testing.expect(launcher.process == null);
    }
    try launcher.setPath(a, "");
    try std.testing.expectEqual(ClientState.not_configured, launcher.launcher_state);
    try std.testing.expectEqual(ClientState.not_configured, launcher.client_state);
}

test "stdout bridge PID handoff resolves a reparented Eous bridge and stops its game" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);
    try std.Io.Dir.cwd().copyFile(@import("client_test_fixtures").bridge_stub, tmp.dir, "Eous.exe", io, .{});
    try tmp.dir.copyFile("Eous.exe", tmp.dir, "ZenlessZoneZeroBeta.exe", io, .{});
    try tmp.dir.copyFile("Eous.exe", tmp.dir, "tramp/helper.exe", io, .{ .make_path = true });
    const selected = try std.fs.path.join(a, &.{ root, "Eous.exe" });
    defer a.free(selected);
    var launcher: Launcher = .{};
    defer launcher.deinit(a);
    try launcher.setPath(a, selected);
    try launcher.start(a);
    const ready_by = tracking.GetTickCount64() + 10000;
    while (launcher.game == null and tracking.GetTickCount64() < ready_by) {
        launcher.poll(io);
        try io.sleep(.fromMilliseconds(20), .awake);
    }
    try std.testing.expect(launcher.bridge != null and launcher.game != null);
    launcher.requestStop(io);
    const stop_by = tracking.GetTickCount64() + 5000;
    while (launcher.hasRun() and tracking.GetTickCount64() < stop_by) {
        launcher.poll(io);
        try io.sleep(.fromMilliseconds(20), .awake);
    }
    try std.testing.expect(!launcher.hasRun());
    try tmp.dir.access(io, "owned.closed", .{});
}

test "previous launcher error feedback matches current server profile version" {
    var launcher: Launcher = .{};
    launcher.reportStartError(error.PreviousLauncherVersion);
    try std.testing.expectEqual(false, launcher.pending_result.?);
    const zh = std.mem.sliceTo(&launcher.message, 0);
    const en = std.mem.sliceTo(&launcher.message_en, 0);
    try std.testing.expect(std.mem.indexOf(u8, zh, profile.version) != null);
    try std.testing.expect(std.mem.indexOf(u8, en, profile.version) != null);
    try std.testing.expect(std.mem.indexOf(u8, zh, "3.4.2") == null);
    try std.testing.expect(std.mem.indexOf(u8, en, "3.4.2") == null);
}

test "parseBridgeChunk handles multi-line noise, EOF trailing line, and overlong lines" {
    // 1. Multi-line output with noise before PYROIS_BRIDGE_PID=12345\n
    {
        var l: Launcher = .{};
        const msg = "info: starting\r\nPYROIS_BRIDGE_PID=12345\r\n";
        @memcpy(l.bridge_buf[0..msg.len], msg);
        l.bridge_len = msg.len;
        try std.testing.expectEqual(@as(?u32, 12345), l.parseBridgeChunk(false));
    }

    // 2. Trailing line at EOF without newline
    {
        var l: Launcher = .{};
        const msg = "PYROIS_BRIDGE_PID=67890";
        @memcpy(l.bridge_buf[0..msg.len], msg);
        l.bridge_len = msg.len;
        try std.testing.expectEqual(@as(?u32, null), l.parseBridgeChunk(false));
        try std.testing.expectEqual(@as(?u32, 67890), l.parseBridgeChunk(true));
    }

    // 3. Overlong noise line (> 64 bytes) is discarded up to '\n', then next line PID is parsed
    {
        var l: Launcher = .{};
        @memset(&l.bridge_buf, 'x');
        l.bridge_len = l.bridge_buf.len;
        try std.testing.expectEqual(@as(?u32, null), l.parseBridgeChunk(false));
        try std.testing.expect(l.bridge_discard_line);
        const tail = "remaining_noise\nPYROIS_BRIDGE_PID=54321\n";
        @memcpy(l.bridge_buf[0..tail.len], tail);
        l.bridge_len = tail.len;
        try std.testing.expectEqual(@as(?u32, 54321), l.parseBridgeChunk(false));
        try std.testing.expect(!l.bridge_discard_line);
    }
}

test "pollRun degrades CloseAccessDenied on root launcher without aborting stop wait" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);
    const selected = try std.fs.path.join(a, &.{ root, "Eous.exe" });
    defer a.free(selected);

    var l: Launcher = .{};
    defer l.deinit(a);
    try l.setPath(a, selected);
    // Use the current process pseudo-handle as a live `origin` and clear it before `deinit`.
    l.origin = win.GetCurrentProcess();
    defer l.origin = null;
    l.game = null;
    l.stop = .waiting;
    l.stop_since = 1000;

    const Stub = struct {
        fn closeDenied(_: win.HANDLE) !bool {
            return error.CloseAccessDenied;
        }
        fn elevateNoop(_: std.mem.Allocator, _: std.Io, _: win.HANDLE, _: []const u8) !win.HANDLE {
            return error.Unexpected;
        }
    };
    try l.pollRun(1100, io, Stub.closeDenied, Stub.elevateNoop);
    try std.testing.expect(l.origin_close_sent);
    try std.testing.expectEqual(@as(@TypeOf(l.stop), .waiting), l.stop);
}
