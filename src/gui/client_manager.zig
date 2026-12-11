const std = @import("std");
const gui = @import("native.zig");
const tr = @import("i18n.zig").tr;
const core = @import("phaethon");
const Launcher = @import("client_launcher.zig");
const update = @import("../client/update.zig");
const processes = @import("client_process");
const Panel = @This();
const Job = enum { review_update, update };

future: ?std.Io.Future(void) = null,
done: std.atomic.Value(bool) = .init(false),
mutex: std.Io.Mutex = .init,
job: Job = .review_update,
package: [4096:0]u8 = @splat(0),
target: [4096:0]u8 = @splat(0),
source: [4096:0]u8 = @splat(0),
message: [4096:0]u8 = @splat(0),
message_seq: u32 = 0,
progress: [16384]u8 = undefined,
progress_len: usize = 0,
preview: ?update.Preview = null,
confirmation_ready: bool = false,
show_confirmation: bool = false,
ok: bool = false,
english: bool = false,
io: std.Io = undefined,

pub fn busy(self: *const Panel) bool {
    return self.future != null;
}

pub fn dismissConfirmation(self: *Panel) void {
    self.confirmation_ready = false;
    self.show_confirmation = false;
}

pub fn deinit(self: *Panel, host: *core.Host) void {
    if (self.future) |*future| future.await(host.io);
}

pub fn poll(self: *Panel, host: *core.Host) void {
    if (self.future != null and self.done.load(.acquire)) {
        self.future.?.await(host.io);
        self.future = null;
        if (self.ok and self.job == .review_update) {
            self.confirmation_ready = true;
            self.show_confirmation = true;
        }
    }
}

fn report(self: *Panel, ok: bool, comptime zh: []const u8, comptime en: []const u8, args: anytype) void {
    self.ok = ok;
    const formatted = if (self.english)
        std.fmt.bufPrintSentinel(&self.message, en, args, 0)
    else
        std.fmt.bufPrintSentinel(&self.message, zh, args, 0);
    _ = formatted catch {
        const text = if (self.english)
            "The result is too long to display. Check the paths and output below."
        else
            "结果过长，请在下方核对路径和输出。";
        @memcpy(self.message[0..text.len], text);
        self.message[text.len] = 0;
    };
    self.message_seq +%= 1;
}

pub fn copy(buffer: []u8, text: []const u8) !void {
    if (text.len >= buffer.len) return error.PathTooLong;
    @memcpy(buffer[0..text.len], text);
    buffer[text.len] = 0;
}

fn pick(self: *Panel, a: std.mem.Allocator) !void {
    const wide = try a.alloc(u16, 32768);
    defer a.free(wide);
    @memset(wide, 0);
    const code = gui.pyrois_gui_choose_ziff(@ptrCast(wide.ptr), @intCast(wide.len));
    if (code == 1223) return;
    if (code != 0) return error.FileDialogFailed;
    const path = try std.unicode.utf16LeToUtf8Alloc(a, std.mem.sliceTo(wide, 0));
    defer a.free(path);
    try copy(&self.package, path);
    self.dismissConfirmation();
    self.message[0] = 0;
    self.progress_len = 0;
}

fn start(self: *Panel, host: *core.Host, launcher: *Launcher, job: Job) void {
    if (self.busy()) return;
    self.begin(host, launcher, job) catch |err|
        self.report(false, "无法开始更新操作（{t}）。请停止服务与游戏并检查路径后重试。", "Cannot start update ({t}). Stop the service and game, check the paths, and retry.", .{err});
}

fn begin(self: *Panel, host: *core.Host, launcher: *Launcher, job: Job) !void {
    const launcher_path = launcher.path orelse return error.LauncherNotSelected;
    const target = std.fs.path.dirname(launcher_path) orelse return error.InvalidClientDirectory;
    launcher.refreshState(host.allocator);
    if (launcher.modificationBlocked()) return error.ClientNotConfirmedStopped;
    if (job == .update) {
        if (!self.confirmation_ready or !std.mem.eql(u8, target, std.mem.sliceTo(&self.target, 0))) return error.ReviewRequired;
    } else {
        try copy(&self.target, target);
        const selected = std.mem.sliceTo(&self.package, 0);
        if (selected.len == 0 or !std.fs.path.isAbsolute(selected)) return error.AbsoluteInputPathRequired;
        try copy(&self.source, selected);
    }
    try host.beginStoppedOperation();
    errdefer host.endStoppedOperation();
    self.dismissConfirmation();
    self.job = job;
    self.io = host.io;
    self.ok = false;
    self.progress_len = 0;
    self.done.store(false, .release);
    self.future = try host.io.concurrent(work, .{ self, host });
}

fn work(self: *Panel, host: *core.Host) void {
    defer {
        host.endStoppedOperation();
        self.done.store(true, .release);
        if (host.on_update) |notify| notify();
    }
    self.execute(host) catch |err| {
        std.log.warn("客户端更新 {t} 失败（{t}）", .{ self.job, err });
        self.reportFailure(err);
        return;
    };
    std.log.info("客户端更新 {t} 完成", .{self.job});
}

pub fn reportFailure(self: *Panel, err: anyerror) void {
    switch (self.job) {
        .review_update => self.report(false, "更新包检查失败（{t}）。请核对所选 .ziff 文件与游戏目录。", "Update package check failed ({t}). Check the .ziff file and game folder.", .{err}),
        .update => self.report(false, "客户端更新未完成（{t}）。请查看下方日志；若途中中断，可保留原更新包重试。", "Client update incomplete ({t}). See log output below; if interrupted, retry with the same package.", .{err}),
    }
}

fn execute(self: *Panel, host: *core.Host) !void {
    const a = host.allocator;
    const io = host.io;
    const target = std.mem.sliceTo(&self.target, 0);
    const source = std.mem.sliceTo(&self.source, 0);
    try processes.requireStopped(a, target);
    switch (self.job) {
        .review_update => {
            self.preview = try update.inspect(a, io, source, target);
            self.report(
                true,
                "更新包检查通过：{s} → {s}（{d} 字节）\n目标目录：{s}{s}",
                "Package checked: {s} -> {s} ({d} bytes)\nTarget folder: {s}{s}",
                .{
                    self.preview.?.from(),
                    self.preview.?.to(),
                    self.preview.?.package_size,
                    target,
                    if (self.preview.?.resuming) (if (self.english) "\nInterrupted update state found; Zift will resume and verify." else "\n检测到未完成的更新记录，Zift 将继续并校验完整性。") else "",
                },
            );
        },
        .update => {
            const self_exe = try std.process.executablePathAlloc(io, a);
            defer a.free(self_exe);
            const exe_dir = std.fs.path.dirname(self_exe) orelse return error.InvalidExecutablePath;
            const logs = try std.fs.path.join(a, &.{ exe_dir, "logs" });
            defer a.free(logs);
            try std.Io.Dir.cwd().createDirPath(io, logs);
            try update.run(a, io, self_exe, source, target, self.preview orelse return error.ReviewRequired, line, self);
            self.report(true, "更新已完成，当前游戏目录版本为 {s}。", "Update complete. Installed client version: {s}.", .{self.preview.?.to()});
        },
    }
}

fn line(ctx: *anyopaque, text: []const u8) void {
    const self: *Panel = @ptrCast(@alignCast(ctx));
    self.mutex.lockUncancelable(self.io);
    defer self.mutex.unlock(self.io);
    var slice_start = text.len - @min(text.len, self.progress.len - 1);
    while (slice_start < text.len and (text[slice_start] & 0xc0) == 0x80) slice_start += 1;
    const value = text[slice_start..];
    const required = value.len + 1;
    if (self.progress_len + required > self.progress.len) {
        var remove = self.progress_len + required - self.progress.len;
        while (remove < self.progress_len and (self.progress[remove] & 0xc0) == 0x80) remove += 1;
        std.mem.copyForwards(u8, self.progress[0 .. self.progress_len - remove], self.progress[remove..self.progress_len]);
        self.progress_len -= remove;
    }
    @memcpy(self.progress[self.progress_len..][0..value.len], value);
    self.progress_len += value.len;
    self.progress[self.progress_len] = '\n';
    self.progress_len += 1;
    gui.pyrois_gui_wake();
}

pub fn maintenanceBlocked(self: *const Panel, host: *core.Host, launcher: *const Launcher, blocked: bool) bool {
    return blocked or self.busy() or launcher.modificationBlocked() or !host.done.load(.acquire);
}

pub fn draw(self: *Panel, host: *core.Host, launcher: *Launcher, blocked: bool, logs: *@import("logs.zig"), diagnostics: @import("logging").Diagnostics) bool {
    if (!self.busy()) self.english = @import("i18n.zig").current == .en;
    const target: ?[]const u8 = if (self.busy()) std.mem.sliceTo(&self.target, 0) else if (launcher.path) |path| std.fs.path.dirname(path) else null;
    const disabled = target == null or self.maintenanceBlocked(host, launcher, blocked);
    const package = std.mem.sliceTo(&self.package, 0);
    var open_settings = false;

    gui.pyrois_gui_heading(tr("客户端更新", "Client update"));
    gui.pyrois_gui_control_gap(4);

    {
        const visible = gui.pyrois_gui_begin_settings_card("update-config", tr("更新配置", "Update setup"), 0, false);
        defer gui.pyrois_gui_end_card();
        if (visible) {
            gui.pyrois_gui_muted(tr("游戏目录", "Game folder"));
            if (target) |dir| {
                gui.pyrois_gui_text_wrapped(dir.ptr, dir.len);
            } else {
                gui.pyrois_gui_text(tr("尚未配置游戏路径，请先前往设置中选择客户端程序。", "Game path not configured. Choose the client executable in Settings first."));
            }
            gui.pyrois_gui_control_gap(2);
            gui.pyrois_gui_begin_disabled(blocked or self.busy());
            open_settings = gui.pyrois_gui_form_button(tr("前往设置", "Open Settings"), 92, .ghost, false);
            gui.pyrois_gui_end_disabled();

            gui.pyrois_gui_control_gap(4);
            gui.pyrois_gui_separator();
            gui.pyrois_gui_control_gap(4);

            gui.pyrois_gui_muted(tr("更新文件（.ziff）", "Update file (.ziff)"));
            if (package.len == 0) {
                gui.pyrois_gui_muted(tr("尚未选择 .ziff 更新包", "No .ziff package selected"));
            } else {
                gui.pyrois_gui_text_wrapped(package.ptr, package.len);
            }
            gui.pyrois_gui_control_gap(2);
            gui.pyrois_gui_begin_disabled(blocked or self.busy());
            if (gui.pyrois_gui_form_button(tr("选择更新包…###browse-ziff", "Choose update file…###browse-ziff"), 110, .ghost, false)) {
                self.pick(host.allocator) catch |err| self.report(false, "选择文件失败（{t}）。", "File selection failed ({t}).", .{err});
            }
            gui.pyrois_gui_end_disabled();

            gui.pyrois_gui_begin_disabled(disabled or package.len == 0);
            if (gui.pyrois_gui_form_button(tr("检查并准备更新", "Check & prepare update"), 130, .primary, true)) {
                self.start(host, launcher, .review_update);
            }
            gui.pyrois_gui_end_disabled();
        }
    }

    {
        const visible = gui.pyrois_gui_begin_settings_card("update-status", tr("更新状态", "Update status"), 0, true);
        defer gui.pyrois_gui_end_card();
        if (visible) {
            const short_client_version = comptime if (std.mem.startsWith(u8, core.client_version, "CNBetaWin"))
                core.client_version["CNBetaWin".len..]
            else
                core.client_version;
            gui.pyrois_gui_text(tr("支持客户端版本：" ++ short_client_version, "Supported client version: " ++ short_client_version));
            gui.pyrois_gui_control_gap(4);
            if (!self.busy()) {
                if (!host.done.load(.acquire) or (target != null and launcher.modificationBlocked())) {
                    const stop_first = tr("请先关闭游戏并停止服务器，再执行更新。", "Close the game and stop the server before updating.");
                    gui.pyrois_gui_status_text(stop_first.ptr, stop_first.len, .pending);
                } else if (blocked) {
                    gui.pyrois_gui_text(tr("后台任务或关闭流程正在进行。", "A background task or shutdown is in progress."));
                }
                if (self.message[0] != 0) {
                    gui.pyrois_gui_status_text(&self.message, std.mem.sliceTo(&self.message, 0).len, if (self.ok) .active else .failure);
                } else if (target != null and !disabled) {
                    gui.pyrois_gui_text(if (package.len == 0) tr("等待选择更新包。", "Waiting for a .ziff update package.") else tr("已就绪，点击「检查并准备更新」核对版本。", "Ready. Click Check & prepare update to verify versions."));
                }
            } else {
                const working = if (self.job == .review_update)
                    tr("正在检查更新包与游戏目录版本，请稍候…", "Checking update package and client version...")
                else
                    tr("Zift 正在应用增量更新，请勿关闭程序…", "Zift is applying the delta update. Please wait...");
                gui.pyrois_gui_status_text(working.ptr, working.len, .pending);
            }
            gui.pyrois_gui_control_gap(2);
            gui.pyrois_gui_begin_disabled(blocked);
            logs.drawExport(diagnostics, true);
            gui.pyrois_gui_end_disabled();
        }
    }

    var has_output = self.busy();
    {
        self.mutex.lockUncancelable(host.io);
        defer self.mutex.unlock(host.io);
        if (self.progress_len != 0) has_output = true;
    }

    if (has_output) {
        const visible = gui.pyrois_gui_begin_settings_card("update-output", tr("更新输出", "Update log"), 0, true);
        defer gui.pyrois_gui_end_card();
        if (visible) {
            self.mutex.lockUncancelable(host.io);
            defer self.mutex.unlock(host.io);
            if (self.progress_len > 0) {
                if (gui.pyrois_gui_begin_log("client-update-output")) {
                    gui.pyrois_gui_text_wrapped(&self.progress, self.progress_len);
                    if (self.busy()) gui.pyrois_gui_scroll_bottom();
                }
                gui.pyrois_gui_end_child();
            } else {
                gui.pyrois_gui_muted(tr("等待输出…", "Waiting for output..."));
            }
        }
    }

    if (self.confirmation_ready) {
        const popup = tr("确认客户端更新###confirm-ziff", "Confirm client update###confirm-ziff");
        if (self.show_confirmation) {
            self.show_confirmation = false;
            gui.pyrois_gui_open_popup(popup);
        }
        var open = true;
        if (gui.pyrois_gui_begin_sized_popup(popup, 600, 360, &open)) {
            defer gui.pyrois_gui_end_popup();
            {
                const visible = gui.pyrois_gui_begin_details_body();
                defer gui.pyrois_gui_end_child();
                if (visible) {
                    gui.pyrois_gui_muted(tr("游戏目录", "Game folder"));
                    gui.pyrois_gui_text_wrapped(&self.target, std.mem.sliceTo(&self.target, 0).len);
                    gui.pyrois_gui_muted(tr("更新文件（.ziff）", "Update file (.ziff)"));
                    gui.pyrois_gui_text_wrapped(&self.source, std.mem.sliceTo(&self.source, 0).len);
                    gui.pyrois_gui_control_gap(2);
                    gui.pyrois_gui_text_wrapped(&self.message, std.mem.sliceTo(&self.message, 0).len);
                    gui.pyrois_gui_control_gap(2);
                    gui.pyrois_gui_muted(tr("Zift 将原地应用补丁并校验文件完整性。", "Zift patches files in place and verifies integrity."));
                }
            }
            if (gui.pyrois_gui_action_button(tr("取消", "Cancel"), .ghost, 84, 32)) {
                open = false;
                gui.pyrois_gui_close_popup();
            }
            gui.pyrois_gui_same_line();
            gui.pyrois_gui_begin_disabled(disabled or !open);
            if (gui.pyrois_gui_action_button(tr("开始更新", "Start update"), .primary, 96, 32)) {
                self.start(host, launcher, .update);
                open = false;
                gui.pyrois_gui_close_popup();
            }
            gui.pyrois_gui_end_disabled();
        } else if (open) {
            self.dismissConfirmation();
        }
        if (!open) self.dismissConfirmation();
    }

    return open_settings;
}

test "client update confirmation popup state arms once and clears on dismiss" {
    var panel: Panel = .{};
    try std.testing.expect(!panel.confirmation_ready);
    try std.testing.expect(!panel.show_confirmation);

    panel.confirmation_ready = true;
    panel.show_confirmation = true;
    try std.testing.expect(panel.confirmation_ready and panel.show_confirmation);

    // Opening consumes show_confirmation while keeping modal ready.
    panel.show_confirmation = false;
    try std.testing.expect(panel.confirmation_ready and !panel.show_confirmation);

    // Dismissing clears both flags (even if dismissed before open was consumed).
    panel.show_confirmation = true;
    panel.dismissConfirmation();
    try std.testing.expect(!panel.confirmation_ready);
    try std.testing.expect(!panel.show_confirmation);
}
