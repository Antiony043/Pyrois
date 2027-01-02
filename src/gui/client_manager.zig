const std = @import("std");
const gui = @import("native.zig");
const tr = @import("i18n.zig").tr;
const core = @import("phaethon");
const Launcher = @import("client_launcher.zig");
const update = @import("../client/update.zig");
const processes = @import("client_process");
const Panel = @This();
const Job = enum { review_update, update };

const WorkerResult = struct {
    preview: ?update.Preview = null,
    ok: bool = false,
    message: [4096:0]u8 = @splat(0),
};

future: ?std.Io.Future(void) = null,
done: std.atomic.Value(bool) = .init(false),
mutex: std.Io.Mutex = .init,
job: Job = .review_update,
package: [4096:0]u8 = @splat(0),
target: [4096:0]u8 = @splat(0),
source: [4096:0]u8 = @splat(0),
message: [4096:0]u8 = @splat(0),
progress: [16384]u8 = undefined,
progress_len: usize = 0,
preview: ?update.Preview = null,
job_preview: ?update.Preview = null,
worker_result: WorkerResult = .{},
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

pub fn commitWorkerResult(self: *Panel) void {
    self.ok = self.worker_result.ok;
    self.message = self.worker_result.message;
    if (self.job == .review_update) {
        self.preview = self.worker_result.preview;
        if (self.ok) {
            self.confirmation_ready = true;
            self.show_confirmation = true;
        }
    }
}

pub fn poll(self: *Panel, host: *core.Host) void {
    if (self.future != null and self.done.load(.acquire)) {
        self.future.?.await(host.io);
        self.future = null;
        self.commitWorkerResult();
    }
}

fn formatMessage(dest: *[4096:0]u8, english: bool, comptime zh: []const u8, comptime en: []const u8, args: anytype) void {
    const formatted = if (english)
        std.fmt.bufPrintSentinel(dest, en, args, 0)
    else
        std.fmt.bufPrintSentinel(dest, zh, args, 0);
    _ = formatted catch {
        const text = if (english)
            "The result is too long to display. Check the paths and output below."
        else
            "结果过长，请在下方核对路径和输出。";
        @memcpy(dest[0..text.len], text);
        dest[text.len] = 0;
    };
}

fn report(self: *Panel, ok: bool, comptime zh: []const u8, comptime en: []const u8, args: anytype) void {
    self.ok = ok;
    formatMessage(&self.message, self.english, zh, en, args);
}

fn reportWorker(self: *Panel, ok: bool, comptime zh: []const u8, comptime en: []const u8, args: anytype) void {
    self.worker_result.ok = ok;
    formatMessage(&self.worker_result.message, self.english, zh, en, args);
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
    self.resetPackageSelection();
}

fn resetPackageSelection(self: *Panel) void {
    self.dismissConfirmation();
    self.preview = null;
    self.ok = false;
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
    var frozen_preview: ?update.Preview = null;
    if (job == .update) {
        if (!self.confirmation_ready or !std.mem.eql(u8, target, std.mem.sliceTo(&self.target, 0))) return error.ReviewRequired;
        frozen_preview = self.preview orelse return error.ReviewRequired;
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
    self.job_preview = frozen_preview;
    self.worker_result = .{};
    self.io = host.io;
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
        .review_update => self.reportWorker(false, "更新包检查失败（{t}）。请核对所选 .ziff 文件与游戏目录。", "Update package check failed ({t}). Check the .ziff file and game folder.", .{err}),
        .update => self.reportWorker(false, "客户端更新未完成（{t}）。请查看下方日志；若途中中断，可保留原更新包重试。", "Client update incomplete ({t}). See log output below; if interrupted, retry with the same package.", .{err}),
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
            const inspected = try update.inspect(a, io, source, target);
            self.worker_result.preview = inspected;
            self.reportWorker(
                true,
                "更新包检查通过：{s} 至 {s}（{d} 字节）\n目标目录：{s}{s}",
                "Package checked: {s} -> {s} ({d} bytes)\nTarget folder: {s}{s}",
                .{
                    inspected.from(),
                    inspected.to(),
                    inspected.package_size,
                    target,
                    if (inspected.resuming) (if (self.english) "\nInterrupted update state found; Zift will resume and verify." else "\n检测到未完成的更新记录，Zift 将继续并校验完整性。") else "",
                },
            );
        },
        .update => {
            const preview = self.job_preview orelse return error.ReviewRequired;
            const self_exe = try std.process.executablePathAlloc(io, a);
            defer a.free(self_exe);
            const exe_dir = std.fs.path.dirname(self_exe) orelse return error.InvalidExecutablePath;
            const logs = try std.fs.path.join(a, &.{ exe_dir, "logs" });
            defer a.free(logs);
            try std.Io.Dir.cwd().createDirPath(io, logs);
            try update.run(a, io, self_exe, source, target, preview, line, self);
            self.reportWorker(true, "更新已完成，当前游戏目录版本为 {s}。", "Update complete. Installed client version: {s}.", .{preview.to()});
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
    const i18n = @import("i18n.zig");
    if (!self.busy()) self.english = i18n.current == .en;
    const target: ?[]const u8 = if (self.busy()) std.mem.sliceTo(&self.target, 0) else if (launcher.path) |path| std.fs.path.dirname(path) else null;
    const disabled = target == null or self.maintenanceBlocked(host, launcher, blocked);
    const package = std.mem.sliceTo(&self.package, 0);
    var open_settings = false;

    const short_client_version = comptime if (std.mem.startsWith(u8, core.client_version, "CNBetaWin"))
        core.client_version["CNBetaWin".len..]
    else
        core.client_version;

    if (gui.pyrois_gui_v9_begin_topbar("updates_topbar", tr("更新", "Updates"))) {
        _ = gui.pyrois_gui_v9_badge_vc(short_client_version, .muted, 30);
        const exp_lbl = tr("导出诊断", "Export diagnostics");
        const exp_w = gui.pyrois_gui_v9_measure_button_w(exp_lbl, 88, 30);
        const exp_disabled = blocked or logs.task != null;
        gui.pyrois_gui_v9_align_right_px(exp_w, 30);
        if (gui.pyrois_gui_v9_button("upd_export_diag", exp_lbl, if (exp_disabled) .disabled else .secondary, 88, 30, if (exp_disabled) tr("日志任务或关闭流程进行中", "Log task or shutdown in progress") else null)) {
            logs.triggerExport(diagnostics);
        }
    }
    gui.pyrois_gui_v9_end_topbar();

    {
        const body_open = gui.pyrois_gui_v9_begin_body("updates_body", 0, true);
        defer gui.pyrois_gui_v9_end_body();
        if (body_open) {
            const avail_w = gui.pyrois_gui_v9_avail_width();
            const max_w = gui.pyrois_gui_v9_readable_width(avail_w, 920.0);
            const btn_min_w: f32 = 122.0;
            const btn_px = gui.pyrois_gui_v9_px(btn_min_w);
            const pick_disabled = blocked or self.busy();
            const pick_reason: ?[*:0]const u8 = if (self.busy()) tr("更新任务进行中", "Update task in progress") else if (blocked) tr("后台操作进行中", "Background task in progress") else null;

            const step1_done = target != null and package.len > 0;
            const check_disabled = disabled or package.len == 0;
            const check_reason: ?[*:0]const u8 = if (target == null)
                tr("请先在设置中配置游戏目录", "Configure the game folder in Settings first")
            else if (package.len == 0)
                tr("请先选择 .ziff 更新包", "Choose a .ziff update package first")
            else if (!host.done.load(.acquire) or launcher.modificationBlocked())
                tr("请先关闭游戏并停止服务器再检查", "Close the game and stop the server first")
            else if (self.busy())
                tr("正在处理更新任务", "Update task is running")
            else if (blocked)
                tr("后台操作进行中", "Background task in progress")
            else
                null;
            const step2_done = self.preview != null;
            const step3_active = self.confirmation_ready or (self.busy() and self.job == .update);
            const step3_done = !self.busy() and self.ok and self.job == .update;

            // Unified continuous 3-step vertical stepper card
            {
                const card = gui.pyrois_gui_v9_begin_hairline_card("upd_stepper_card", false, 26, 20, max_w, 0);
                defer gui.pyrois_gui_v9_end_hairline_card();
                if (card) {
                    const card_w = @max(gui.pyrois_gui_v9_px(280), gui.pyrois_gui_v9_avail_width());
                    const rail_indent = gui.pyrois_gui_v9_px(46);
                    const content_w = @max(gui.pyrois_gui_v9_px(220), card_w - rail_indent);

                    // Step 1: Select game folder & .ziff package
                    {
                        const s1_badge: [*:0]const u8 = if (step1_done) tr("已就绪", "Ready") else tr("待选择", "Select");
                        gui.pyrois_gui_v9_begin_step_block(1, tr("选择游戏目录与更新包", "Select game folder & package"), s1_badge, if (step1_done) .focus else .muted, !step1_done, step1_done, false, card_w);
                        defer gui.pyrois_gui_v9_end_step_block();

                        gui.pyrois_gui_v9_vgap(2);
                        const well_open = gui.pyrois_gui_v9_begin_soft_well("upd_step1_well", 16, 8, 0);
                        defer gui.pyrois_gui_v9_end_soft_well();
                        if (well_open) {
                            const well_w = @max(gui.pyrois_gui_v9_px(200), gui.pyrois_gui_v9_avail_width());
                            const lbl_col = gui.pyrois_gui_v9_px(86);
                            const path_w = @max(gui.pyrois_gui_v9_px(120), well_w - lbl_col - btn_px - gui.pyrois_gui_v9_px(20));

                            _ = gui.pyrois_gui_v9_elided_text_sized_vc(tr("游戏目录", "Game folder"), lbl_col - gui.pyrois_gui_v9_px(8), 30, 16.4, true, false, .end);
                            gui.pyrois_gui_same_line();
                            gui.pyrois_gui_v9_set_cursor_x_rel(lbl_col);
                            if (target) |dir| {
                                var dir_buf: [4096:0]u8 = @splat(0);
                                const dir_z = i18n.bufPrintTruncateZ(&dir_buf, "{s}", .{dir});
                                _ = gui.pyrois_gui_v9_elided_text_sized_vc(dir_z, path_w, 30, 16.2, false, false, .middle_path);
                            } else {
                                _ = gui.pyrois_gui_v9_elided_text_sized_vc(tr("尚未配置游戏路径", "Game path not configured"), path_w, 30, 16.2, false, true, .end);
                            }
                            gui.pyrois_gui_same_line();
                            gui.pyrois_gui_v9_align_right_in_px(well_w, btn_px);
                            if (gui.pyrois_gui_v9_button("upd_open_settings", tr("前往设置", "Settings"), if (pick_disabled) .disabled else .secondary, btn_min_w, 30, pick_reason)) {
                                open_settings = true;
                            }

                            gui.pyrois_gui_v9_row_rule(well_w);

                            _ = gui.pyrois_gui_v9_elided_text_sized_vc(tr("更新包", "Package"), lbl_col - gui.pyrois_gui_v9_px(8), 30, 16.4, true, false, .end);
                            gui.pyrois_gui_same_line();
                            gui.pyrois_gui_v9_set_cursor_x_rel(lbl_col);
                            if (package.len == 0) {
                                _ = gui.pyrois_gui_v9_elided_text_sized_vc(tr("尚未选择 .ziff 更新包", "No .ziff package selected"), path_w, 30, 16.2, false, true, .end);
                            } else {
                                var pkg_buf: [4096:0]u8 = @splat(0);
                                const pkg_z = i18n.bufPrintTruncateZ(&pkg_buf, "{s}", .{package});
                                _ = gui.pyrois_gui_v9_elided_text_sized_vc(pkg_z, path_w, 30, 16.2, false, false, .middle_path);
                            }
                            gui.pyrois_gui_same_line();
                            gui.pyrois_gui_v9_align_right_in_px(well_w, btn_px);
                            if (gui.pyrois_gui_v9_button("upd_choose_ziff", tr("选择文件…###browse-ziff", "Choose…###browse-ziff"), if (pick_disabled) .disabled else .secondary, btn_min_w, 30, pick_reason)) {
                                self.pick(host.allocator) catch |err| self.report(false, "选择文件失败（{t}）。", "File selection failed ({t}).", .{err});
                            }
                        }
                    }

                    // Step 2: Verify version & recovery point
                    {
                        const s2_checking = self.busy() and self.job == .review_update;
                        const s2_badge: [*:0]const u8 = if (s2_checking)
                            tr("检查中", "Checking")
                        else if (step2_done)
                            tr("校验通过", "Verified")
                        else if (step1_done)
                            tr("待核对", "Verify")
                        else
                            tr("等待第 1 步", "Waiting");
                        const s2_bkind: gui.V9BadgeKind = if (s2_checking) .warn else if (step2_done) .focus else .muted;
                        gui.pyrois_gui_v9_begin_step_block(2, tr("核对版本与恢复点", "Verify version & recovery point"), s2_badge, s2_bkind, step1_done and !step2_done, step2_done, false, card_w);
                        defer gui.pyrois_gui_v9_end_step_block();

                        gui.pyrois_gui_v9_vgap(4);
                        const s2_text_w = @max(gui.pyrois_gui_v9_px(160), content_w - btn_px - gui.pyrois_gui_v9_px(16));
                        if (s2_checking) {
                            gui.pyrois_gui_v9_status_dot_text_sized_vc(tr("正在检查更新包与游戏目录版本，请稍候…", "Checking update package and client version..."), .pending, true, 16.4, 36);
                        } else if (!host.done.load(.acquire) or (target != null and launcher.modificationBlocked())) {
                            gui.pyrois_gui_v9_status_dot_text_sized_vc(tr("请先关闭游戏并停止服务器，再执行核对。", "Close the game and stop the server before verifying."), .pending, true, 16.4, 36);
                        } else if (self.message[0] != 0 and !self.ok) {
                            gui.pyrois_gui_status_text(&self.message, std.mem.sliceTo(&self.message, 0).len, .failure);
                        } else if (self.preview) |pv| {
                            var size_buf: [64]u8 = undefined;
                            var sum_buf: [192]u8 = undefined;
                            const size_str = i18n.formatBytesLadder(&size_buf, pv.package_size);
                            const sum_txt = i18n.formatTruncate(&sum_buf, "{s} 至 {s} · {s}", "{s} -> {s} · {s}", .{ pv.from(), pv.to(), size_str });
                            _ = gui.pyrois_gui_v9_elided_text_sized_vc(sum_txt, s2_text_w, 36, 16.6, true, false, .end);
                        } else {
                            _ = gui.pyrois_gui_v9_elided_text_sized_vc(
                                if (package.len == 0) tr("选择 .ziff 更新包后，可在此核对版本与断点恢复状态。", "Select a .ziff package above to verify target version and resume state.") else tr("已就绪，点击右侧按钮核对版本与完整性。", "Ready — click Check on the right to verify versions and integrity."),
                                s2_text_w,
                                36,
                                16.2,
                                false,
                                true,
                                .end,
                            );
                        }
                        gui.pyrois_gui_same_line();
                        gui.pyrois_gui_v9_align_right_in_px(card_w, btn_px);
                        if (gui.pyrois_gui_v9_button("upd_review", tr("检查更新包", "Check"), if (check_disabled) .disabled else .primary, btn_min_w, 36, check_reason)) {
                            self.start(host, launcher, .review_update);
                        }
                    }

                    // Step 3: Apply delta update
                    {
                        const s3_running = self.busy() and self.job == .update;
                        const s3_badge: [*:0]const u8 = if (s3_running)
                            tr("更新中", "Updating")
                        else if (step3_done)
                            tr("已完成", "Done")
                        else if (self.confirmation_ready)
                            tr("待确认", "Ready")
                        else
                            tr("等待第 2 步", "Locked");
                        const s3_bkind: gui.V9BadgeKind = if (s3_running) .warn else if (step3_done or self.confirmation_ready) .focus else .muted;
                        gui.pyrois_gui_v9_begin_step_block(3, tr("应用增量更新", "Apply delta update"), s3_badge, s3_bkind, step3_active, step3_done, true, card_w);
                        defer gui.pyrois_gui_v9_end_step_block();

                        gui.pyrois_gui_v9_vgap(10);
                        const s3_text_w = @max(gui.pyrois_gui_v9_px(160), content_w - btn_px - gui.pyrois_gui_v9_px(16));
                        if (s3_running) {
                            gui.pyrois_gui_v9_status_dot_text_sized_vc(tr("Zift 正在应用增量更新，请勿关闭程序…", "Zift is applying the delta update. Please wait..."), .pending, true, 16.4, 36);
                        } else if (self.confirmation_ready) {
                            if (self.preview) |pv| {
                                var size_buf: [64]u8 = undefined;
                                var ready_buf: [192]u8 = undefined;
                                const size_str = i18n.formatBytesLadder(&size_buf, pv.package_size);
                                const ready_txt = i18n.formatTruncate(&ready_buf, "{s} 至 {s}（{s}）", "{s} -> {s} ({s})", .{ pv.from(), pv.to(), size_str });
                                _ = gui.pyrois_gui_v9_elided_text_sized_vc(ready_txt, s3_text_w, 36, 16.6, true, false, .end);
                            } else {
                                _ = gui.pyrois_gui_v9_elided_text_sized_vc(tr("预检通过，请在确认弹窗中开始更新。", "Package verified. Confirm in the dialog to start."), s3_text_w, 36, 16.4, false, false, .end);
                            }
                            gui.pyrois_gui_same_line();
                            gui.pyrois_gui_v9_align_right_in_px(card_w, btn_px);
                            if (gui.pyrois_gui_v9_button("upd_open_confirm", tr("确认更新", "Confirm"), if (disabled) .disabled else .primary, btn_min_w, 36, check_reason)) {
                                self.show_confirmation = true;
                            }
                        } else if (step3_done) {
                            gui.pyrois_gui_v9_status_dot_text_sized_vc(tr("更新已完成，可直接启动服务器并校验补丁。", "Update complete. Ready to start the server and verify patch."), .active, true, 16.4, 36);
                        } else {
                            _ = gui.pyrois_gui_v9_elided_text_sized_vc(tr("完成第 2 步核对后即可开始应用更新。", "Complete step 2 verification to start applying the update."), s3_text_w, 32, 16.4, false, false, .end);
                            gui.pyrois_gui_v9_vgap(4);
                            gui.pyrois_gui_v9_muted_text_sized(tr("Zift 会原地增量打补丁；若中途断电或中断，保留原包重新核对即可断点续更。", "Zift patches files in place and supports resumable recovery if interrupted."), 15.0);
                        }
                    }
                }
            }

            var has_output = self.busy();
            {
                self.mutex.lockUncancelable(host.io);
                defer self.mutex.unlock(host.io);
                if (self.progress_len != 0) has_output = true;
            }

            if (has_output) {
                gui.pyrois_gui_v9_vgap(14);
                gui.pyrois_gui_v9_heading_label(tr("更新输出", "Update output"));
                gui.pyrois_gui_v9_vgap(6);
                const well_open = gui.pyrois_gui_v9_begin_framed_well("update_output_well", 14, 10, gui.pyrois_gui_v9_px(240));
                defer gui.pyrois_gui_v9_end_framed_well();
                if (well_open) {
                    self.mutex.lockUncancelable(host.io);
                    defer self.mutex.unlock(host.io);
                    if (self.progress_len > 0) {
                        if (gui.pyrois_gui_begin_console("client-update-output", false)) {
                            gui.pyrois_gui_text_wrapped(&self.progress, self.progress_len);
                            if (self.busy()) gui.pyrois_gui_scroll_bottom();
                        }
                        gui.pyrois_gui_end_console();
                    } else {
                        gui.pyrois_gui_v9_muted_text(tr("等待输出…", "Waiting for output..."));
                    }
                }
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
                    gui.pyrois_gui_v9_muted_text(tr("游戏目录", "Game folder"));
                    gui.pyrois_gui_text_wrapped(&self.target, std.mem.sliceTo(&self.target, 0).len);
                    gui.pyrois_gui_v9_vgap(6);
                    gui.pyrois_gui_v9_muted_text(tr("更新文件（.ziff）", "Update file (.ziff)"));
                    gui.pyrois_gui_text_wrapped(&self.source, std.mem.sliceTo(&self.source, 0).len);
                    gui.pyrois_gui_v9_vgap(8);
                    gui.pyrois_gui_text_wrapped(&self.message, std.mem.sliceTo(&self.message, 0).len);
                    gui.pyrois_gui_v9_vgap(6);
                    gui.pyrois_gui_v9_muted_text(tr("Zift 将原地应用补丁并校验文件完整性。", "Zift patches files in place and verifies integrity."));
                }
            }
            if (gui.pyrois_gui_v9_button("upd_modal_cancel", tr("取消", "Cancel"), .secondary, 88, 32, null)) {
                open = false;
                gui.pyrois_gui_close_popup();
            }
            gui.pyrois_gui_v9_same_line_gap(8);
            const start_disabled = disabled or !open;
            if (gui.pyrois_gui_v9_button("upd_modal_start", tr("开始更新", "Start update"), if (start_disabled) .disabled else .primary, 102, 32, if (start_disabled) tr("请确认服务与游戏均已停止", "Ensure the service and game are stopped") else null)) {
                self.start(host, launcher, .update);
                open = false;
                gui.pyrois_gui_close_popup();
            }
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

test "client update worker results stay isolated until poll commits and reselecting clears stale preview" {
    var panel: Panel = .{};
    var pv: update.Preview = .{
        .package_size = 4096,
        .header_hash = @splat(0),
        .resuming = false,
    };
    @memcpy(pv.source[0..5], "3.5.1");
    pv.source_len = 5;
    @memcpy(pv.target[0..5], "3.5.3");
    pv.target_len = 5;

    // Review worker writes only to worker_result; UI fields stay untouched until commitWorkerResult.
    panel.job = .review_update;
    panel.worker_result.preview = pv;
    panel.reportWorker(true, "检查通过", "Checked", .{});
    try std.testing.expect(panel.preview == null);
    try std.testing.expect(!panel.ok);
    try std.testing.expectEqual(@as(u8, 0), panel.message[0]);

    panel.commitWorkerResult();
    try std.testing.expect(panel.preview != null);
    try std.testing.expect(panel.ok);
    try std.testing.expect(panel.confirmation_ready);
    try std.testing.expect(panel.show_confirmation);

    // Starting an update keeps Step 2 preview and ok intact while worker_result holds fresh state.
    panel.job = .update;
    panel.job_preview = panel.preview;
    panel.worker_result = .{};
    panel.dismissConfirmation();
    try std.testing.expect(panel.preview != null);
    try std.testing.expect(panel.ok);

    // Failed update commits ok=false and error message while retaining the verified preview.
    panel.reportFailure(error.UpdateFailed);
    try std.testing.expect(panel.ok);
    panel.commitWorkerResult();
    try std.testing.expect(!panel.ok);
    try std.testing.expect(panel.preview != null);
    try std.testing.expect(panel.message[0] != 0);

    // Failed review clears stale preview on commit.
    panel.job = .review_update;
    panel.worker_result = .{};
    panel.reportFailure(error.InvalidPackage);
    panel.commitWorkerResult();
    try std.testing.expect(panel.preview == null);
    try std.testing.expect(!panel.ok);

    // Re-selecting a package clears preview, ok, confirmation, and message.
    panel.preview = pv;
    panel.ok = true;
    panel.confirmation_ready = true;
    panel.resetPackageSelection();
    try std.testing.expect(panel.preview == null);
    try std.testing.expect(!panel.ok);
    try std.testing.expect(!panel.confirmation_ready);
    try std.testing.expectEqual(@as(u8, 0), panel.message[0]);
}
