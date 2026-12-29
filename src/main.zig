const std = @import("std");
const gui = @import("gui/native.zig");
const Management = @import("gui/management.zig");
const Names = @import("gui/names.zig");
const ClientLauncher = @import("gui/client_launcher.zig");
const ClientPanel = @import("gui/client_manager.zig");
const Navigation = @import("gui/navigation.zig");
const Settings = @import("gui/settings.zig");
const Setup = @import("gui/setup.zig");
const Backups = @import("gui/backups.zig");
const i18n = @import("gui/i18n.zig");
const tr = i18n.tr;
const logging = @import("logging");
const Logs = @import("gui/logs.zig");
const Notifications = @import("gui/notifications.zig");
const phaethon = @import("phaethon");
const client_profile = @import("client_profile");
const release = @import("release");
pub const std_options: std.Options = .{ .logFn = logging.logFn };

comptime {
    if (!std.mem.eql(u8, phaethon.client_version, client_profile.version)) {
        @compileError("Server profile.version (" ++ phaethon.client_version ++ ") does not match Eous client_profile.version (" ++ client_profile.version ++ ")");
    }
    if (phaethon.protocol_pe_timestamp != client_profile.pe_timestamp) {
        @compileError("Aethon descriptor pe_timestamp does not match Eous client_profile.pe_timestamp");
    }
}

const Options = struct {
    smoke: bool = false,
    trace_game: bool = false,
    config_path: ?[]const u8 = null,
    admin_path: ?[]const u8 = null,
    data_override: ?[]const u8 = null,
};

fn parseArgs(args: []const []const u8) !Options {
    var options: Options = .{};
    var index: usize = 0;
    while (index < args.len) : (index += 1) {
        const arg = args[index];
        if (std.mem.eql(u8, arg, "--smoke")) {
            options.smoke = true;
        } else if (std.mem.eql(u8, arg, "--trace-game")) {
            options.trace_game = true;
        } else if (std.mem.eql(u8, arg, "--config") or std.mem.eql(u8, arg, "--data-dir") or std.mem.eql(u8, arg, "--admin-file")) {
            index += 1;
            if (index == args.len or args[index].len == 0) {
                showArgumentError("参数缺少值", arg);
                return error.MissingArgumentValue;
            }
            if (std.mem.eql(u8, arg, "--config")) {
                options.config_path = args[index];
            } else if (std.mem.eql(u8, arg, "--admin-file")) {
                options.admin_path = args[index];
            } else {
                options.data_override = args[index];
            }
        } else {
            showArgumentError("未知启动参数", arg);
            return error.InvalidArgument;
        }
    }
    return options;
}

fn runEmbeddedZift(arena: std.mem.Allocator, io: std.Io, args: []const []const u8) void {
    var stdout_buf: [4096]u8 = undefined;
    var stderr_buf: [4096]u8 = undefined;
    var stdout_writer = std.Io.File.stdout().writer(io, &stdout_buf);
    var stderr_writer = std.Io.File.stderr().writer(io, &stderr_buf);
    const stdout = &stdout_writer.interface;
    const stderr = &stderr_writer.interface;
    if (args.len != 2 or args[0].len == 0 or args[1].len == 0) {
        stderr.writeAll("Error: InvalidZiftArguments\n") catch {};
        stderr.flush() catch {};
        std.process.exit(1);
    }
    @import("zift").run(arena, io, args[0], args[1], true, true, false, stdout) catch |err| {
        stdout.flush() catch {};
        stderr.print("Error: {s}\n", .{@errorName(err)}) catch {};
        stderr.flush() catch {};
        std.process.exit(1);
    };
    stdout.flush() catch std.process.exit(1);
}

fn showArgumentError(reason: []const u8, arg: []const u8) void {
    var buffer: [512]u8 = undefined;
    const help = "支持 --config <配置文件>、--data-dir <数据目录>、--admin-file <操作文件>、--trace-game、--smoke。";
    const message = std.fmt.bufPrintSentinel(&buffer, "{s}：{s}\n\n" ++ help ++ "\n请修正快捷方式或命令行中的参数后重试。", .{ reason, arg }, 0) catch
        "启动参数过长，无法显示。请检查快捷方式或命令行。" ++ help;
    gui.pyrois_gui_show_argument_error(message);
}

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    const processes = @import("client_process");
    if (args.len >= 2 and std.mem.eql(u8, args[1], processes.close_helper_arg)) {
        processes.runCloseHelper(arena, args[2..]) catch |err| std.process.exit(processes.closeHelperExit(err));
        return;
    }
    const client_update = @import("client/update.zig");
    if (args.len >= 2 and std.mem.eql(u8, args[1], client_update.helper_arg)) {
        runEmbeddedZift(arena, init.io, args[2..]);
        return;
    }
    const options = try parseArgs(args[1..]);
    const smoke = options.smoke;

    const opened = gui.pyrois_gui_open(smoke);
    defer gui.pyrois_gui_close();
    if (!opened) return guiFailure(smoke);
    // Smoke exercises only native graphics: no config, private inputs or service.
    if (smoke) return runSmoke();

    const path = options.config_path orelse try phaethon.Config.defaultPath(arena, init.io);
    const allocator = std.heap.smp_allocator;
    const log_directory = try std.process.executableDirPathAlloc(init.io, arena);
    const log_path = try std.fs.path.join(arena, &.{ log_directory, "logs" });
    var journal = logging.Journal.init(allocator, init.io, log_path, .{}) catch |err| blk: {
        var memory = try logging.Journal.initMemory(allocator, init.io, .{});
        memory.failure = err;
        break :blk memory;
    };
    journal.on_update = wakeGui;
    journal.start() catch |err| {
        journal.failure = err;
    };
    logging.attach(&journal);
    defer {
        logging.detach();
        journal.deinit();
    }
    const host = try allocator.create(phaethon.Host);
    defer allocator.destroy(host);
    host.* = .{
        .io = init.io,
        .allocator = allocator,
        .config_path = path,
        .on_game_trace = if (options.trace_game) phaethon.GameTrace.log else null,
        .data_override = options.data_override,
        .admin_path = options.admin_path,
        .on_update = wakeGui,
    };
    // Host has a stable address until join.
    try runServiceGui(host, &journal);
}

const TestArgumentDialog = struct {
    var calls: usize = 0;
    var message: [512:0]u8 = @splat(0);

    fn show(text: [*:0]const u8) callconv(.c) void {
        const value = std.mem.span(text);
        std.debug.assert(value.len <= message.len);
        @memcpy(message[0..value.len], value);
        message[value.len] = 0;
        calls += 1;
    }
};

comptime {
    if (@import("builtin").is_test) @export(&TestArgumentDialog.show, .{ .name = "pyrois_gui_show_argument_error" });
}

test "invalid desktop arguments show the reason without opening the GUI" {
    TestArgumentDialog.calls = 0;
    try std.testing.expectError(error.InvalidArgument, parseArgs(&.{"--unknown"}));
    try std.testing.expectEqual(1, TestArgumentDialog.calls);
    try std.testing.expect(std.mem.indexOf(u8, std.mem.sliceTo(&TestArgumentDialog.message, 0), "--unknown") != null);
    for ([_][]const u8{ "--config", "--data-dir", "--admin-file" }) |flag| {
        for ([_][]const []const u8{ &.{flag}, &.{ flag, "" } }) |input| {
            const before = TestArgumentDialog.calls;
            try std.testing.expectError(error.MissingArgumentValue, parseArgs(input));
            try std.testing.expectEqual(before + 1, TestArgumentDialog.calls);
            const message = std.mem.sliceTo(&TestArgumentDialog.message, 0);
            try std.testing.expect(std.mem.indexOf(u8, message, flag) != null);
            try std.testing.expect(std.mem.indexOf(u8, message, "缺少值") != null);
        }
    }
}

test "desktop arguments preserve paths and smoke without showing an error" {
    TestArgumentDialog.calls = 0;
    const empty = try parseArgs(&.{});
    try std.testing.expect(!empty.smoke and !empty.trace_game and empty.config_path == null and empty.data_override == null and empty.admin_path == null);
    const options = try parseArgs(&.{ "--config", "中文 配置.zon", "--data-dir", "saved data", "--admin-file", "edit.zon", "--smoke", "--trace-game" });
    try std.testing.expect(options.smoke and options.trace_game);
    try std.testing.expectEqualStrings("中文 配置.zon", options.config_path.?);
    try std.testing.expectEqualStrings("saved data", options.data_override.?);
    try std.testing.expectEqualStrings("edit.zon", options.admin_path.?);
    try std.testing.expectEqual(0, TestArgumentDialog.calls);
}

test "long invalid desktop argument still shows an error" {
    const argument: [1024]u8 = @splat('x');
    TestArgumentDialog.calls = 0;
    try std.testing.expectError(error.InvalidArgument, parseArgs(&.{&argument}));
    try std.testing.expectEqual(1, TestArgumentDialog.calls);
    try std.testing.expect(std.mem.indexOf(u8, std.mem.sliceTo(&TestArgumentDialog.message, 0), "参数过长") != null);
}

fn wakeGui() void {
    gui.pyrois_gui_wake();
}

fn runSmoke() !void {
    var frames: usize = 0;
    while (frames < 3) {
        switch (gui.pyrois_gui_begin_frame()) {
            .closed, .failed => return guiFailure(true),
            .idle => continue,
            .ready => {},
        }
        const visible = gui.pyrois_gui_begin_workspace();
        if (visible) {
            gui.pyrois_gui_text("Pyrois");
            gui.pyrois_gui_text("原生窗口检查：三帧，不启动服务。");
        }
        gui.pyrois_gui_end_workspace();
        if (!gui.pyrois_gui_render()) return guiFailure(true);
        frames += 1;
    }
    std.log.info("Native GUI smoke completed: {d} frames, ImGui {s}", .{ frames, std.mem.span(gui.pyrois_gui_version()) });
}

fn runServiceGui(host: *phaethon.Host, journal: *logging.Journal) !void {
    var closing = false;
    var navigation: Navigation = .{};
    var management: Management = .{};
    defer management.deinit(host.allocator);
    var launcher: ClientLauncher = .{};
    defer launcher.deinit(host.allocator);
    var settings = try Settings.init(host.allocator, host.io);
    defer settings.deinit(host.allocator);
    try launcher.setPath(host.allocator, settings.saved.launcher_path);
    host.auto_backup.store(settings.saved.auto_backup, .release);
    var setup: Setup = .{};
    setup.refresh(host, launcher.path);
    Names.reloadForHost(host);
    defer Names.deinit();
    if (!setup.audio_overlay_explicit and setup.hasAudioCacheMismatch()) {
        if (settings.autoAlignAudioOverlayIfUnset(host, setup.client.cached_audio_version_size)) {
            setup.refresh(host, launcher.path);
        }
    }
    var previous_launcher_hash = std.hash.Wyhash.hash(0, launcher.path orelse "");
    var previous_client_check_seq = settings.client_check_seq;
    var previous_client_state = launcher.client_state;
    var backups: Backups = .{};
    defer backups.deinit(host);
    var clients: ClientPanel = .{};
    defer clients.deinit(host);
    var logs: Logs = .{ .allocator = host.allocator, .io = host.io, .journal = journal, .on_update = wakeGui };
    defer logs.deinit();
    var notifications: Notifications = .{};
    var pending: LeavePrompt = .{};
    var service_request: ?ServiceRequest = null;
    var audio_guard: AudioGuardPrompt = .{};
    var workspace: Workspace = .{
        .host = host,
        .navigation = &navigation,
        .management = &management,
        .launcher = &launcher,
        .settings = &settings,
        .setup = &setup,
        .backups = &backups,
        .clients = &clients,
        .logs = &logs,
        .notifications = &notifications,
        .pending = &pending,
        .service_request = &service_request,
        .audio_guard = &audio_guard,
    };
    var exit_prompt = false;
    var previous_state: phaethon.State = .stopped;
    var previous_save_pending = false;
    while (true) {
        const frame = gui.pyrois_gui_begin_frame();
        switch (frame) {
            .closed => {
                // WM_CLOSE cannot destroy the window; also retain the worker
                // if an external native shutdown destroys the window first.
                stopAfterGuiFailure(host);
                return;
            },
            .failed => {
                const failure = guiFailure(false);
                stopAfterGuiFailure(host);
                return failure;
            },
            .ready, .idle => {},
        }
        const close_requested = gui.pyrois_gui_take_close_request();
        const exit_requested = gui.pyrois_gui_take_exit_request();
        if ((close_requested or exit_requested) and !closing) {
            backups.dismissDialog();
            clients.dismissConfirmation();
            audio_guard.dismiss();
            pending.request(.close);
        }
        const snapshot = host.snapshot();
        const now_ms = std.Io.Clock.awake.now(host.io).toMilliseconds();
        notifications.poll(now_ms);
        const done = host.done.load(.acquire);
        if (done) host.join();
        // Requests and child processes continue to settle while another page
        // is visible or the window is minimized.
        if (snapshot.state == .running and !snapshot.admin_pending) {
            if (management.pending) |operation| if (operation != .inspect) {
                if (snapshot.admin_ok) {
                    std.log.info("Management operation {t} completed", .{operation});
                } else {
                    std.log.warn("Management operation {t} did not fully complete", .{operation});
                }
            };
        }
        management.update(host, snapshot, closing);
        management.flushNotification(&notifications, now_ms);
        launcher.poll(host.io);
        if (closing and (launcher.stop == .manual or launcher.stop == .elevation)) {
            navigation.page = .run;
        }
        launcher.flushNotification(&notifications, now_ms);
        const client_was_busy = clients.busy();
        clients.poll(host);
        if (client_was_busy and !clients.busy()) {
            launcher.refreshState(host.allocator);
            publishClientResult(&notifications, &clients, now_ms);
        }
        if (pollBackupFeedback(&backups, host, snapshot, &notifications, now_ms)) management.listed_player = null;
        const logs_was_busy = logs.task != null;
        logs.poll();
        if (logs_was_busy and logs.task == null) publishLogResult(&notifications, logs.request, logs.result_error, now_ms);
        settings.poll(host, snapshot);
        settings.flushNotification(&notifications, now_ms);
        setup.flushNotification(&notifications, now_ms);
        pollServiceFeedback(&notifications, &service_request, previous_state, previous_save_pending, snapshot, now_ms);
        if (snapshot.state != previous_state) std.log.info("Service state: {t}", .{snapshot.state});
        if (launcher.client_state == .stopped and previous_client_state == .running) {
            if (launcher.path) |p| settings.refreshClientCheck(host.allocator, host.io, p);
            settings.client_check_seq +%= 1;
        }
        previous_client_state = launcher.client_state;
        const launcher_hash = std.hash.Wyhash.hash(0, launcher.path orelse "");
        if (launcher_hash != previous_launcher_hash or settings.client_check_seq != previous_client_check_seq or (snapshot.state == .failed and previous_state != .failed)) {
            setup.refresh(host, launcher.path);
            if (!Names.isLoaded() and setup.assets == .ready) {
                Names.reloadForHost(host);
            }
            if (done and !setup.audio_overlay_explicit and setup.hasAudioCacheMismatch()) {
                if (settings.autoAlignAudioOverlayIfUnset(host, setup.client.cached_audio_version_size)) {
                    setup.refresh(host, launcher.path);
                }
            }
            previous_launcher_hash = launcher_hash;
            previous_client_check_seq = settings.client_check_seq;
        }
        if (!closing and !host.stop_requested.load(.acquire) and !clients.busy() and snapshot.state == .running and previous_state != .running and settings.saved.launch_with_service) {
            startClient(host, &launcher, &clients) catch |err| launcher.reportStartError(err);
        }
        previous_state = snapshot.state;
        previous_save_pending = snapshot.save_pending;
        if (frame == .ready) {
            const visible = gui.pyrois_gui_begin_workspace();
            if (visible) {
                workspace.drawService(snapshot, done, closing, now_ms);
                workspace.drawLeaveDialogs(&exit_prompt, &closing);
                management.flushNotification(&notifications, now_ms);
                settings.flushNotification(&notifications, now_ms);
                setup.flushNotification(&notifications, now_ms);
            }
            gui.pyrois_gui_end_workspace();
            if (visible) notifications.draw();
            if (!gui.pyrois_gui_render()) {
                const failure = guiFailure(false);
                stopAfterGuiFailure(host);
                return failure;
            }
        }
        if (canExit(closing, done, backups.busy(), clients.busy() or launcher.stop != .idle, logs.task != null or settings.busy())) {
            settings.saveWindow(host) catch |err| std.log.warn("窗口位置未能保存（{t}）；已有桌面设置保留。", .{err});
            gui.pyrois_gui_confirm_close();
            return;
        }
    }
}

pub const LeaveAction = union(enum) { page: Navigation.Page, child: Management.Page, close };
pub const LeavePrompt = struct {
    action: ?LeaveAction = null,
    open_requested: bool = false,

    pub fn request(self: *LeavePrompt, action: LeaveAction) void {
        const opening = self.action == null;
        self.action = action;
        if (opening) self.open_requested = true;
    }

    pub fn takeOpenRequest(self: *LeavePrompt) bool {
        if (!self.open_requested) return false;
        self.open_requested = false;
        return self.action != null;
    }

    pub fn dismiss(self: *LeavePrompt) void {
        self.action = null;
        self.open_requested = false;
    }
};
pub const ServiceRequest = enum { start, retry_save };
pub const AudioGuardAction = enum { start_server, launch_game };
pub const AudioGuardPrompt = struct {
    action: ?AudioGuardAction = null,
    open_requested: bool = false,

    pub fn request(self: *AudioGuardPrompt, action: AudioGuardAction) void {
        self.action = action;
        self.open_requested = true;
    }

    pub fn takeOpenRequest(self: *AudioGuardPrompt) bool {
        if (!self.open_requested) return false;
        self.open_requested = false;
        return self.action != null;
    }

    pub fn dismiss(self: *AudioGuardPrompt) void {
        self.action = null;
        self.open_requested = false;
    }
};

pub const Workspace = struct {
    host: *phaethon.Host,
    navigation: *Navigation,
    management: *Management,
    launcher: *ClientLauncher,
    settings: *Settings,
    setup: *Setup,
    backups: *Backups,
    clients: *ClientPanel,
    logs: *Logs,
    notifications: *Notifications,
    pending: *LeavePrompt,
    service_request: *?ServiceRequest,
    audio_guard: *AudioGuardPrompt,

    pub fn drawService(w: *Workspace, snapshot: phaethon.Snapshot, done: bool, closing: bool, now_ms: i64) void {
        const about_id = tr("关于 Pyrois###about_pyrois", "About Pyrois###about_pyrois");
        switch (gui.pyrois_gui_take_menu_action()) {
            .none => {},
            .about => gui.pyrois_gui_open_popup(about_id),
        }
        if (gui.pyrois_gui_begin_popup(about_id)) {
            defer gui.pyrois_gui_end_popup();
            gui.pyrois_gui_heading("Pyrois");
            gui.pyrois_gui_text("v" ++ release.version ++ " · " ++ phaethon.client_version);
            gui.pyrois_gui_muted("Phaethon · Eous / Corona");
            gui.pyrois_gui_text("Copyright (C) 2026 Antiony043");
            gui.pyrois_gui_text(tr("AGPL-3.0-only · 按现状提供，无任何担保", "AGPL-3.0-only · Provided WITHOUT ANY WARRANTY"));
            gui.pyrois_gui_muted(tr("许可与第三方来源见程序目录 LICENSE 与 THIRD_PARTY.md", "See LICENSE and THIRD_PARTY.md for license terms and notices."));
            if (gui.pyrois_gui_form_button(tr("关闭", "Close"), 84, .primary, false)) gui.pyrois_gui_close_popup();
        }
        {
            const visible = gui.pyrois_gui_begin_sidebar(@intCast(w.navigation.rowCount()));
            defer gui.pyrois_gui_end_child();
            if (visible) {
                if (w.navigation.draw(w.management)) |request| w.pending.request(switch (request) {
                    .page => |page| .{ .page = page },
                    .child => |child| .{ .child = child },
                });
                gui.pyrois_gui_sidebar_footer(std.fmt.comptimePrint("v{s}", .{release.version}));
            }
        }
        var content_id: [80]u8 = undefined;
        const subpage: [:0]const u8 = switch (w.navigation.page) {
            .control => @tagName(w.management.page),
            else => "main",
        };
        const id = i18n.bufPrintTruncateZ(&content_id, "page_{s}_{s}", .{ @tagName(w.navigation.page), subpage });
        const visible = gui.pyrois_gui_begin_content(id);
        defer gui.pyrois_gui_end_child();
        if (!visible) return;
        if (w.settings.load_error != null) {
            gui.pyrois_gui_text(tr("桌面设置读取失败，当前使用临时默认值；原文件保留。请在「设置」查看原因和文件位置。", "Preferences could not be loaded. Temporary defaults are active and the original file is preserved. See Settings for details and the file location."));
            gui.pyrois_gui_separator();
        }
        if (w.navigation.page != .run and w.navigation.page != .updates and w.navigation.page != .control)
            gui.pyrois_gui_heading(w.navigation.page.label());
        if (closing) gui.pyrois_gui_text(tr("正在关闭：服务停止并完成保存后，窗口会自动退出。", "Closing: the window will exit after the service stops and saving completes."));
        if (closing and (w.backups.busy() or w.clients.busy() or w.logs.task != null)) gui.pyrois_gui_text(tr("后台文件操作尚未完成；完成后会继续退出。", "A background file operation is still active; exit will continue when it finishes."));
        if (closing and w.clients.busy()) gui.pyrois_gui_text(tr("请到「更新」查看进度，操作完成后将继续退出。", "View progress on Updates. Exit will continue when the operation finishes."));
        if (snapshot.state == .save_failed and w.navigation.page != .run)
            gui.pyrois_gui_text(tr("保存失败，退出尚未完成。请前往「运行」查看原因并重试保存。", "Saving failed. Go to Run to review the error and retry before exiting."));
        switch (w.navigation.page) {
            .run => {
                const files_busy = w.clients.busy() or w.backups.busy();
                w.drawRunControls(snapshot, done, closing, files_busy);
                if (!closing and (w.settings.wizard or w.setup.needsAttention(w.launcher.path != null))) {
                    w.setup.draw(w.host, w.settings, w.launcher, files_busy);
                    gui.pyrois_gui_control_gap(6);
                }
                gui.pyrois_gui_begin_disabled(closing);
                defer gui.pyrois_gui_end_disabled();
                const seq = w.logs.feedback_seq;
                w.logs.draw(.{ .version = release.version, .service_state = @tagName(snapshot.state), .client_running = w.launcher.client_state == .running, .unsaved = snapshot.dirty });
                if (w.logs.task == null and w.logs.feedback_seq != seq) publishOriginal(w.notifications, .logs, false, "日志操作失败，请查看运行日志。", "Log operation failed. See Run for details.", std.mem.sliceTo(&w.logs.feedback, 0), now_ms);
            },
            .backup => {
                if (backupPageBlocked(w.management, w.settings.trainingPending(), closing, w.clients.busy())) {
                    if (w.management.pending != null) gui.pyrois_gui_text(tr("控制页的操作结果尚未处理，处理完成后可使用备份。", "A control result is still pending. Backups become available after it is consumed."));
                    if (w.settings.trainingPending()) gui.pyrois_gui_text(tr("设置页的训练覆写正在提交，完成后可使用备份。", "A training override update from Settings is pending. Backups become available once it finishes."));
                    return;
                }
                // BeginDisabled alone cannot stop draw's first-visit refresh.
                const seq: ?u32 = if (w.backups.busy()) null else w.backups.message_seq;
                w.backups.draw(w.host, snapshot);
                if (seq) |prev| if (!w.backups.busy() and !w.backups.ok and w.backups.message_seq != prev) publishBackupResult(w.notifications, w.backups, false, now_ms);
            },
            .control => {
                if (controlPageBlocked(w.backups, w.settings.trainingPending(), closing)) {
                    if (w.backups.busy()) gui.pyrois_gui_text(tr("备份操作或结果仍在处理中，完成后可使用控制页。", "A backup operation or result is pending. Control becomes available when it finishes."));
                    if (w.settings.trainingPending()) gui.pyrois_gui_text(tr("设置页的训练覆写正在提交，完成后可使用控制页。", "A training override update from Settings is pending. Control becomes available once it finishes."));
                    return;
                }
                // Control drawing may automatically request the selected player.
                w.management.draw(w.host, snapshot, closing);
            },
            .updates => {
                const msg_seq: ?u32 = if (w.clients.busy()) null else w.clients.message_seq;
                const log_seq = w.logs.feedback_seq;
                if (w.clients.draw(w.host, w.launcher, closing or w.backups.busy(), w.logs, .{ .version = release.version, .service_state = @tagName(snapshot.state), .client_running = w.launcher.client_state == .running, .unsaved = snapshot.dirty })) {
                    w.pending.request(.{ .page = .settings });
                }
                if (msg_seq) |prev| if (!w.clients.busy() and !w.clients.ok and w.clients.message[0] != 0 and w.clients.message_seq != prev) publishClientResult(w.notifications, w.clients, now_ms);
                if (w.logs.task == null and w.logs.feedback_seq != log_seq) publishOriginal(w.notifications, .logs, false, "未能导出诊断。", "Cannot export diagnostics.", std.mem.sliceTo(&w.logs.feedback, 0), now_ms);
            },
            .settings => {
                if (w.backups.busy()) gui.pyrois_gui_text(tr("账号文件操作进行中，完成后可修改设置。", "Account file operation in progress. Settings can be changed when it finishes."));
                if (w.clients.busy()) gui.pyrois_gui_text(tr("客户端操作进行中，完成后可修改设置和配置路径。", "A client operation is active. Wait before changing preferences or configuration paths."));
                w.settings.draw(w.host, snapshot, w.launcher, closing or w.backups.busy() or w.management.pending != null, w.clients.busy());
            },
        }
    }

    fn drawLeaveDialogs(w: *Workspace, exit_prompt: *bool, closing: *bool) void {
        if (w.pending.action) |action| {
            if (w.settings.dirty()) {
                if (w.pending.takeOpenRequest()) {
                    gui.pyrois_gui_open_popup(tr("未保存的设置###UnsavedPreferences", "Unsaved preferences###UnsavedPreferences"));
                }
            } else {
                switch (action) {
                    .page => |page| {
                        w.navigation.page = page;
                        if (page == .backup) w.backups.more_files = false;
                    },
                    .child => |child| {
                        w.navigation.page = .control;
                        w.management.selectPage(child);
                    },
                    .close => {
                        if (w.host.done.load(.acquire) and !w.clients.busy() and !w.backups.busy() and !w.settings.busy() and !(w.settings.saved.launch_with_service and w.launcher.hasRun())) {
                            w.settings.cancelHotfixCheck();
                            closing.* = true;
                        } else exit_prompt.* = true;
                    },
                }
                w.pending.dismiss();
            }
        }
        if (gui.pyrois_gui_begin_popup(tr("未保存的设置###UnsavedPreferences", "Unsaved preferences###UnsavedPreferences"))) {
            defer gui.pyrois_gui_end_popup();
            gui.pyrois_gui_text(tr("保存这些修改后继续，或放弃修改。", "Save these changes before continuing, or discard them."));
            const file_busy = w.clients.busy() or w.backups.busy();
            gui.pyrois_gui_begin_disabled(file_busy);
            if (gui.pyrois_gui_form_button(tr("保存并继续", "Save and continue"), 100, .primary, false)) save: {
                w.settings.save(w.host, w.launcher, w.clients.busy()) catch |err| {
                    w.settings.setMessage(.{ "保存设置失败：{t}", "Cannot save preferences: {t}" }, .{err});
                    break :save;
                };
                gui.pyrois_gui_close_popup();
            }
            gui.pyrois_gui_end_disabled();
            if (file_busy) gui.pyrois_gui_text(tr("后台文件操作仍在进行；完成后才能保存设置。", "A background file operation is active. Wait before saving settings."));
            if (gui.pyrois_gui_form_button(tr("放弃修改", "Discard changes"), 92, .danger_ghost, true)) {
                w.settings.cancel();
                gui.pyrois_gui_close_popup();
            }
            if (gui.pyrois_gui_form_button(tr("继续编辑", "Keep editing"), 92, .ghost, true)) {
                w.pending.dismiss();
                gui.pyrois_gui_close_popup();
            }
            if (!w.settings.result_ok and w.settings.message[0] != 0) gui.pyrois_gui_text(w.settings.messageText());
        }
        if (exit_prompt.*) {
            gui.pyrois_gui_open_popup(tr("关闭 Pyrois###ClosePyrois", "Close Pyrois###ClosePyrois"));
            exit_prompt.* = false;
        }
        if (gui.pyrois_gui_begin_popup(tr("关闭 Pyrois###ClosePyrois", "Close Pyrois###ClosePyrois"))) {
            defer gui.pyrois_gui_end_popup();
            gui.pyrois_gui_text(tr("可保留服务并隐藏到托盘，或等待保存完成后退出。", "Keep the service running in the tray, or exit after saving has completed."));
            if (w.backups.busy()) gui.pyrois_gui_text(tr("账号文件操作仍在进行；退出会等待它完成。", "An account file operation is active; exit will wait for it to finish."));
            if (w.clients.busy()) gui.pyrois_gui_text(tr("客户端检查、更新或配套操作仍在进行；退出会等待它完成。", "A client review, update or patch operation is active; exit will wait for it to finish."));
            if (w.settings.hotfixBusy()) gui.pyrois_gui_text(tr("远端热更查询仍在进行；退出会取消并等待它完成。", "A remote hotfix query is active; exit will cancel and wait for it to finish."));
            if (w.settings.trainingPending()) gui.pyrois_gui_text(tr("训练覆写提交仍在进行；退出会等待它完成。", "A training override update is in progress; exit will wait for it to finish."));
            if (gui.pyrois_gui_form_button(tr("隐藏到托盘", "Hide to tray"), 104, .ghost, false)) {
                if (gui.pyrois_gui_hide_to_tray()) {
                    gui.pyrois_gui_close_popup();
                } else {
                    w.settings.setMessage(.{ "无法创建托盘图标，请重试或选择退出。", "Cannot create tray icon. Retry or choose Exit." }, .{});
                }
            }
            if (gui.pyrois_gui_form_button(tr("停服并退出", "Stop service and exit"), 104, .danger, true)) {
                w.settings.cancelHotfixCheck();
                closing.* = true;
                w.navigation.page = .run;
                stopServiceAndClient(w.host, w.launcher, w.settings.saved.launch_with_service);
                gui.pyrois_gui_close_popup();
            }
            if (w.launcher.stop == .manual or w.launcher.stop == .elevation) {
                if (gui.pyrois_gui_form_button(tr("仅退出 Pyrois", "Exit Pyrois only"), 112, .danger_ghost, true)) {
                    w.settings.cancelHotfixCheck();
                    w.launcher.stop = .idle;
                    closing.* = true;
                    w.navigation.page = .run;
                    if (!w.host.done.load(.acquire)) w.host.requestStop();
                    gui.pyrois_gui_close_popup();
                }
            }
            if (gui.pyrois_gui_form_button(tr("取消", "Cancel"), 84, .ghost, true)) gui.pyrois_gui_close_popup();
            if (!w.settings.result_ok and w.settings.message[0] != 0) gui.pyrois_gui_text(w.settings.messageText());
        }
        w.drawAudioCacheGuardPopup();
    }

    fn drawAudioCacheGuardPopup(w: *Workspace) void {
        const guard_id = tr("语音包缓存不一致警告###AudioCacheGuard", "Voice pack cache mismatch###AudioCacheGuard");
        if (w.audio_guard.takeOpenRequest()) {
            gui.pyrois_gui_open_popup(guard_id);
        }
        if (!gui.pyrois_gui_begin_popup(guard_id)) return;
        defer gui.pyrois_gui_end_popup();

        const action = w.audio_guard.action orelse {
            w.audio_guard.dismiss();
            gui.pyrois_gui_close_popup();
            return;
        };
        const cached_kind = phaethon.Profile.classifyCachedAudioVersionSize(w.setup.client.cached_audio_version_size);
        const active_name: []const u8 = if (w.setup.active_overlay_size == 0)
            tr("不启用语音包覆盖", "Disabled (native audio)")
        else
            std.mem.sliceTo(&w.setup.active_overlay_label, 0);
        const cached_name: []const u8 = switch (cached_kind) {
            .overlay_3_4 => "3.4_live",
            .overlay_3_3 => "3.3_live",
            else => tr("另一版本语音包", "another voice pack"),
        };
        var msg_buf: [512]u8 = undefined;
        const msg = i18n.format(
            &msg_buf,
            "当前生效语音包为「{s}」，但游戏目录已缓存「{s}」。\n直接启动将会清除本地约 7 GB 语音缓存并重新下载。",
            "Active voice pack is {s}, while the game folder already caches {s}.\nLaunching directly will wipe ~7 GB of local voice cache and redownload.",
            .{ active_name, cached_name },
        ) catch tr("语音包设置与游戏本地缓存不一致，直接启动将清除本地缓存并重新下载约 7 GB。", "Voice pack config mismatches local game cache (~7 GB redownload).");
        gui.pyrois_gui_status_text(msg.ptr, msg.len, .failure);

        var inline_btn = false;
        const can_align = cached_kind == .overlay_3_4 or cached_kind == .overlay_3_3;
        if (action == .start_server and can_align and w.host.done.load(.acquire) and !w.settings.busy()) {
            const align_label = if (cached_kind == .overlay_3_4)
                tr("一键对齐本地 3.4_live 并启动", "Align to 3.4_live and start")
            else
                tr("一键对齐本地 3.3_live 并启动", "Align to 3.3_live and start");
            if (gui.pyrois_gui_form_button(align_label, 196, .primary, false)) {
                w.settings.alignAudioOverlayToCached(w.host, cached_kind);
                w.setup.refresh(w.host, w.launcher.path);
                w.audio_guard.dismiss();
                gui.pyrois_gui_close_popup();
                if (!w.setup.hasAudioCacheMismatch()) w.beginServerStart();
                return;
            }
            inline_btn = true;
        } else if (action == .launch_game and can_align) {
            gui.pyrois_gui_muted(tr("建议先停止服务器，在「运行」或「设置」页一键对齐本地语音包后再启动游戏。", "Stop the server first, then align to the local voice pack in Run or Settings before launching."));
        }
        if (gui.pyrois_gui_form_button(tr("仍然直接启动", "Launch anyway"), 112, .danger_ghost, inline_btn)) {
            w.audio_guard.dismiss();
            gui.pyrois_gui_close_popup();
            switch (action) {
                .start_server => w.beginServerStart(),
                .launch_game => w.beginGameLaunch(),
            }
            return;
        }
        if (gui.pyrois_gui_form_button(tr("取消", "Cancel"), 84, .ghost, true)) {
            w.audio_guard.dismiss();
            gui.pyrois_gui_close_popup();
        }
    }

    fn beginServerStart(w: *Workspace) void {
        if (w.settings.saved.launch_with_service and w.launcher.path == null) {
            w.settings.setMessage(.{ "请先在设置里配置游戏路径。", "Choose your game path in Settings first." }, .{});
            w.pending.request(.{ .page = .settings });
        } else {
            w.service_request.* = .start;
            w.host.start() catch |err| std.log.err("Could not start the Phaethon worker ({t})", .{err});
        }
    }

    fn beginGameLaunch(w: *Workspace) void {
        if (startClient(w.host, w.launcher, w.clients)) |_| {
            if (!w.settings.saved.launch_with_service) {
                w.settings.setLaunchWithService(w.host, true) catch |err| {
                    w.settings.saved.launch_with_service = true;
                    w.settings.draft.launch_with_service = true;
                    w.settings.setMessage(.{ "已启用本次随服务启停客户端，但未能保存设置（{t}）。", "Linked client shutdown for this session, but could not save preferences ({t})." }, .{err});
                };
            }
        } else |err| w.launcher.reportStartError(err);
    }

    // Keeps server lifecycle and the client-start option together.
    fn drawRunControls(w: *Workspace, snapshot: phaethon.Snapshot, done: bool, closing: bool, files_busy: bool) void {
        const server = switch (snapshot.state) {
            .stopped => tr("Phaethon 服务器: 已停止", "Phaethon server: Stopped"),
            .starting => tr("Phaethon 服务器: 启动中", "Phaethon server: Starting"),
            .running => tr("Phaethon 服务器: 运行中", "Phaethon server: Running"),
            .stopping => tr("Phaethon 服务器: 停止中", "Phaethon server: Stopping"),
            .save_failed => tr("Phaethon 服务器: 保存失败", "Phaethon server: Save failed"),
            .failed => tr("Phaethon 服务器: 失败", "Phaethon server: Failed"),
        };
        const service_tone: gui.StatusTone = switch (snapshot.state) {
            .stopped => .neutral,
            .running => .active,
            .starting, .stopping => .pending,
            .save_failed, .failed => .failure,
        };
        const launching = w.launcher.client_state != .running and (w.launcher.process != null or w.launcher.launcher_state == .running);
        const client = if (launching) tr("客户端: 启动中", "Client: Starting") else switch (w.launcher.client_state) {
            .running => tr("客户端: 运行中", "Client: Running"),
            .stopped => tr("客户端: 已停止", "Client: Stopped"),
            .unknown => tr("客户端: 状态未知", "Client: Unknown"),
            .not_configured => tr("客户端: 未配置", "Client: Not configured"),
        };
        const client_tone: gui.StatusTone = if (launching) .pending else switch (w.launcher.client_state) {
            .running => .active,
            .unknown => .pending,
            .stopped, .not_configured => .neutral,
        };
        const action = switch (snapshot.state) {
            .stopped, .failed => tr("启动服务器", "Start server"),
            .starting, .running, .stopping => tr("停止服务器", "Stop server"),
            .save_failed => tr("重试保存并停止", "Retry save and stop"),
        };
        const disabled = switch (snapshot.state) {
            .stopped, .failed => !done or closing or files_busy or w.launcher.stop != .idle,
            .starting, .running => closing or files_busy,
            .save_failed => snapshot.save_pending,
            .stopping => true,
        };
        var with_game = w.settings.saved.launch_with_service;
        const stopping_action = snapshot.state == .starting or snapshot.state == .running or snapshot.state == .stopping;
        const option_disabled = !done or closing or files_busy or launching or w.launcher.stop != .idle or w.launcher.client_state == .running;
        const show_launch = snapshot.state == .running and !snapshot.online and !w.launcher.modificationBlocked();
        const launch_disabled = closing or files_busy;
        var launch_clicked = false;
        const clicked = gui.pyrois_gui_run_header(
            tr("运行##tab_launch", "Run##tab_launch"),
            server,
            service_tone,
            client,
            client_tone,
            action,
            stopping_action,
            disabled,
            tr("启动游戏##launch_game", "Launch game##launch_game"),
            show_launch,
            launch_disabled,
            &launch_clicked,
            tr("随服务启停客户端##start_client_with_server", "Start and stop client with server##start_client_with_server"),
            &with_game,
            option_disabled,
        );
        if (with_game != w.settings.saved.launch_with_service) {
            w.settings.setLaunchWithService(w.host, with_game) catch |err| w.settings.setMessage(.{ "未能保存启动选项（{t}）。", "Could not save the launch option ({t})." }, .{err});
        }
        if (clicked) switch (snapshot.state) {
            .stopped, .failed => {
                if (w.setup.hasAudioCacheMismatch()) {
                    w.audio_guard.request(.start_server);
                } else {
                    w.beginServerStart();
                }
            },
            .running, .starting => stopServiceAndClient(w.host, w.launcher, w.settings.saved.launch_with_service),
            .save_failed => {
                w.service_request.* = .retry_save;
                w.host.requestSave();
            },
            .stopping => {},
        };
        if (launch_clicked) {
            if (w.setup.hasAudioCacheMismatch()) {
                w.audio_guard.request(.launch_game);
            } else {
                w.beginGameLaunch();
            }
        }
        if (!done and snapshot.player_uid != 0) {
            var info: [160]u8 = undefined;
            const summary = i18n.bufPrintTruncateZ(&info, "UID {d} · {s} · {s}", .{
                snapshot.player_uid,
                if (snapshot.online) tr("在线", "Online") else tr("离线", "Offline"),
                if (snapshot.dirty) tr("有未保存的更改", "Unsaved changes") else tr("已保存", "Saved"),
            });
            gui.pyrois_gui_text(summary);
        } else if (!done and snapshot.dirty) {
            gui.pyrois_gui_text(tr("有未保存的离线账号更改；请在「控制」页重试保存或停止服务时保存。", "Unsaved offline account changes; retry saving in Control or when stopping."));
        }
        if (snapshot.save_pending) gui.pyrois_gui_text(tr("正在保存，请稍候。", "Saving your progress…"));
        const detail = std.mem.sliceTo(&snapshot.detail, 0);
        if (detail.len != 0 and (snapshot.state == .failed or snapshot.state == .save_failed)) gui.pyrois_gui_text_wrapped(detail.ptr, detail.len);
        if (files_busy) {
            gui.pyrois_gui_muted(tr("文件操作进行中，完成后可继续。", "Wait for the current file operation to finish."));
        } else if (w.launcher.client_state == .unknown or w.launcher.launcher_state == .unknown) {
            gui.pyrois_gui_muted(tr("无法确认游戏或启动器状态，请检查所选目录与进程。", "Cannot verify the game or launcher state. Check the selected folder and processes."));
        }
        if (w.launcher.message[0] != 0) gui.pyrois_gui_text(w.launcher.messageText());
        if (w.launcher.stop == .elevation) {
            if (gui.pyrois_gui_form_button(tr("以管理员权限关闭客户端", "Authorize closing the client"), 140, .ghost, false)) w.launcher.authorizeClose(w.host.allocator, w.host.io);
        } else if (w.launcher.stop == .manual) {
            if (gui.pyrois_gui_form_button(tr("重试关闭客户端", "Retry closing client"), 120, .ghost, false)) w.launcher.requestStop(w.host.io);
        }
        if (w.launcher.stop == .manual or w.launcher.stop == .elevation) {
            const leave = if (closing) tr("不再等待客户端并退出", "Stop waiting and exit Pyrois") else tr("不再等待客户端", "Stop waiting for client");
            if (gui.pyrois_gui_form_button(leave, 120, .danger_ghost, true)) w.launcher.stop = .idle;
        }
    }
};

fn publishOriginal(notifications: *Notifications, source: Notifications.Source, ok: bool, chinese: []const u8, english: []const u8, detail: []const u8, now_ms: i64) void {
    var zh_buffer: [Notifications.message_capacity]u8 = undefined;
    var en_buffer: [Notifications.message_capacity]u8 = undefined;
    const zh = std.fmt.bufPrint(&zh_buffer, "{s}\n原始结果：{s}", .{ chinese, detail }) catch "结果过长，请在对应页面查看详细结果。";
    const en = std.fmt.bufPrint(&en_buffer, "{s}\nOriginal result: {s}", .{ english, detail }) catch "Result is too long; see the originating page for details.";
    notifications.publish(source, ok, zh, en, now_ms);
}

fn publishBackupResult(notifications: *Notifications, backups: *const Backups, from_service: bool, now_ms: i64) void {
    if (backups.ok and !from_service and (backups.job == .refresh or backups.job == .inspect_deletion or backups.job == .preview)) return;
    notifications.publish(.backups, backups.ok, std.mem.sliceTo(&backups.message, 0), std.mem.sliceTo(&backups.message_en, 0), now_ms);
}

/// A confirmed deletion invalidates the control panel's cached UID list.
fn pollBackupFeedback(backups: *Backups, host: *phaethon.Host, snapshot: phaethon.Snapshot, notifications: *Notifications, now_ms: i64) bool {
    const was_busy = backups.busy();
    const from_service = backups.pending_host;
    backups.poll(host, snapshot);
    if (!was_busy or backups.busy()) return false;
    const operation = @tagName(backups.job);
    if (backups.ok) std.log.info("Account file operation {s} completed", .{operation}) else std.log.warn("Account file operation {s} failed", .{operation});
    publishBackupResult(notifications, backups, from_service, now_ms);
    return backups.job == .delete_account and backups.ok;
}

fn publishClientResult(notifications: *Notifications, clients: *const ClientPanel, now_ms: i64) void {
    const heading: struct { []const u8, []const u8 } = if (!clients.ok)
        .{ "客户端更新未完成，请到「更新」查看详情。", "Client update did not complete. See Updates for details." }
    else switch (clients.job) {
        .review_update => .{ "更新包检查通过，请到「更新」确认开始。", "Update package checked. Confirm on Updates to start." },
        .update => .{ "客户端更新已完成。", "Client update completed." },
    };
    publishOriginal(notifications, .updates, clients.ok, heading[0], heading[1], std.mem.sliceTo(&clients.message, 0), now_ms);
}

fn publishLogResult(notifications: *Notifications, request: @FieldType(Logs, "request"), result_error: ?anyerror, now_ms: i64) void {
    if (result_error) |err| {
        var chinese: [160]u8 = undefined;
        var english: [160]u8 = undefined;
        const zh = i18n.bufPrintTruncate(&chinese, "日志文件操作失败：{t}。请在「运行」页查看日志。", .{err});
        const en = i18n.bufPrintTruncate(&english, "Log file operation failed: {t}. See the log on Run.", .{err});
        notifications.publish(.logs, false, zh, en, now_ms);
    } else if (request == .export_report) {
        notifications.publish(.logs, true, "诊断报告已导出（敏感信息已省略）。", "Diagnostics report exported (sensitive lines omitted).", now_ms);
    }
}

fn publishServiceCompletion(notifications: *Notifications, previous_state: phaethon.State, previous_save_pending: bool, snapshot: phaethon.Snapshot, now_ms: i64) void {
    const retried_save = previous_save_pending and !snapshot.save_pending and snapshot.state == .save_failed;
    if (previous_state == snapshot.state and !retried_save) return;
    switch (snapshot.state) {
        .running => notifications.publish(.service, true, "服务已启动。", "Service started.", now_ms),
        .stopped => notifications.publish(.service, true, "服务已停止并完成保存。", "Service stopped and saving completed.", now_ms),
        .failed => publishOriginal(notifications, .service, false, "服务启动或运行失败，请在运行页查看详情。", "Service startup or execution failed. See Run for details.", std.mem.sliceTo(&snapshot.detail, 0), now_ms),
        .save_failed => publishOriginal(notifications, .service, false, "保存失败，停止尚未完成；请在运行页重试保存。", "Saving failed and shutdown is incomplete. Retry saving on Run.", std.mem.sliceTo(&snapshot.detail, 0), now_ms),
        .starting, .stopping => {},
    }
}

fn pollServiceFeedback(notifications: *Notifications, requested: *?ServiceRequest, previous_state: phaethon.State, previous_save_pending: bool, snapshot: phaethon.Snapshot, now_ms: i64) void {
    // A retry may fail before the next frame observes starting/save_pending.
    // Keep that explicit request until its terminal result has been published.
    const completed = if (requested.*) |request| switch (request) {
        .start => snapshot.state == .running or snapshot.state == .failed,
        .retry_save => !snapshot.save_pending and (snapshot.state == .stopped or snapshot.state == .save_failed),
    } else false;
    if (completed) {
        requested.* = null;
        publishServiceCompletion(notifications, .starting, true, snapshot, now_ms);
    } else publishServiceCompletion(notifications, previous_state, previous_save_pending, snapshot, now_ms);
}

fn backupPageBlocked(management: *const Management, settings_training_pending: bool, closing: bool, client_busy: bool) bool {
    // Host may already have completed its command after this frame's snapshot.
    // The producing panel still owns that result until update consumes it.
    return closing or client_busy or management.pending != null or settings_training_pending;
}

fn controlPageBlocked(backups: *const Backups, settings_training_pending: bool, closing: bool) bool {
    return closing or backups.busy() or settings_training_pending;
}

fn canExit(closing: bool, service_done: bool, backup_busy: bool, client_busy: bool, diagnostics_busy: bool) bool {
    return closing and service_done and !backup_busy and !client_busy and !diagnostics_busy;
}

test "desktop exit waits for client work even after service save and other file tasks finish" {
    // The stop request can finish while Zift is still writing. Closing the
    // native window must wait for that operation's poll/join as well.
    try std.testing.expect(!canExit(true, false, true, true, true));
    try std.testing.expect(!canExit(true, true, true, true, true));
    try std.testing.expect(!canExit(true, true, false, true, true));
    try std.testing.expect(!canExit(true, true, false, true, false));
    try std.testing.expect(canExit(true, true, false, false, false));
    try std.testing.expect(!canExit(false, true, false, false, false));
    try std.testing.expect(!canExit(true, false, false, false, false));
    try std.testing.expect(!canExit(true, true, true, false, false));
    try std.testing.expect(!canExit(true, true, false, false, true));
}

test "desktop settings preserve the launcher path during client work or uncertain process state" {
    const allocator = std.testing.allocator;
    var launcher: ClientLauncher = .{};
    defer launcher.deinit(allocator);
    try launcher.setPath(allocator, "C:\\test-client\\Eous.exe");
    const original = launcher.path.?;
    // Every rejected branch must stop before reading or writing this path.
    var settings: Settings = .{ .path = "" };
    const replacement = "C:\\new-client\\Eous.exe";
    @memcpy(settings.launcher_path[0..replacement.len], replacement);
    settings.launcher_path[replacement.len] = 0;
    var host: phaethon.Host = .{ .allocator = allocator, .io = std.testing.io, .config_path = "unused" };
    launcher.client_state = .stopped;
    launcher.launcher_state = .stopped;
    try std.testing.expectError(error.ClientOperationBusy, settings.save(&host, &launcher, true));
    for ([_]ClientLauncher.ClientState{ .running, .unknown }) |state| {
        launcher.client_state = state;
        try std.testing.expectError(error.ClientNotConfirmedStopped, settings.save(&host, &launcher, false));
        try std.testing.expectEqual(original.ptr, launcher.path.?.ptr);
        try std.testing.expectEqualStrings("C:\\test-client\\Eous.exe", launcher.path.?);
        try std.testing.expect(settings.document == null);
        try std.testing.expectEqualStrings(replacement, std.mem.sliceTo(&settings.launcher_path, 0));
    }
}

test "desktop panels retain mailbox ownership across stale snapshots and completed worker results" {
    const a = std.testing.allocator;
    var host: phaethon.Host = .{ .allocator = a, .io = std.testing.io, .config_path = "unused" };
    host.view = .{ .state = .running, .admin_pending = true };
    var management: Management = .{ .pending = .save, .pending_context = .{ .page = .avatar, .uid = 17, .kind = .save } };
    management.data.uid = 17;
    defer management.deinit(a);
    var backups: Backups = .{};
    defer backups.deinit(&host);
    const stale = host.snapshot();

    // Force completion after the frame snapshot but before page interaction.
    // Host now accepts commands, while Management has not consumed its result.
    host.view.admin_pending = false;
    host.view.admin_ok = true;
    _ = try std.fmt.bufPrintSentinel(&host.view.admin_result, "management-save-result", .{}, 0);
    management.update(&host, stale, false);
    if (!backupPageBlocked(&management, false, false, false)) {
        try host.submit(.{ .backup = .{} });
        backups.pending_host = true;
    }
    try std.testing.expect(!backups.pending_host);
    try std.testing.expect(!host.snapshot().admin_pending);
    try std.testing.expect(management.pending == .save);
    try std.testing.expect(!backups.initialized);

    // The completed save is consumed and its automatic inspect keeps the same
    // producer in control until that follow-up is also consumed.
    management.update(&host, host.snapshot(), false);
    try std.testing.expectEqualStrings("management-save-result", std.mem.sliceTo(&management.history.entries[0].chinese, 0));
    try std.testing.expect(management.pending == .inspect);
    try std.testing.expect(backupPageBlocked(&management, false, false, false));
    host.pending_command = null;
    host.view.admin_pending = false;
    host.view.admin_ok = false;
    management.update(&host, host.snapshot(), false);
    try std.testing.expect(!backupPageBlocked(&management, false, false, false));
    try std.testing.expect(backupPageBlocked(&management, true, false, false));
    try std.testing.expect(controlPageBlocked(&backups, true, false));

    try host.submit(.{ .backup = .{} });
    backups.pending_host = true;
    const backup_stale = host.snapshot();
    host.pending_command = null;
    host.view.admin_pending = false;
    host.view.admin_ok = true;
    _ = try std.fmt.bufPrintSentinel(&host.view.admin_result, "backup-result", .{}, 0);
    management.update(&host, backup_stale, false);
    try std.testing.expect(controlPageBlocked(&backups, false, false));
    try std.testing.expect(management.pending == null);
    backups.poll(&host, host.snapshot());
    try std.testing.expect(!controlPageBlocked(&backups, false, false));
    try std.testing.expect(std.mem.indexOf(u8, std.mem.sliceTo(&backups.message, 0), "backup-result") != null);
    try std.testing.expectEqualStrings("management-save-result", std.mem.sliceTo(&management.history.entries[0].chinese, 0));
}

test "desktop feedback retains source and errors across unrelated successful completions" {
    const a = std.testing.allocator;
    var host: phaethon.Host = .{ .allocator = a, .io = std.testing.io, .config_path = "unused", .view = .{ .state = .running, .admin_ok = false } };
    _ = try std.fmt.bufPrintSentinel(&host.view.admin_result, "save failed after edit", .{}, 0);
    var management: Management = .{ .pending = .save, .pending_context = .{ .page = .discs, .uid = 17, .kind = .save } };
    defer management.deinit(a);
    var notices: Notifications = .{};
    management.update(&host, host.snapshot(), true);
    management.flushNotification(&notices, 1000);
    try std.testing.expect(notices.current.?.source == .management and !notices.current.?.ok);
    try std.testing.expect(std.mem.indexOf(u8, std.mem.sliceTo(&notices.current.?.english, 0), "UID 17 / Save player") != null);

    var clients: ClientPanel = .{ .ok = true, .job = .update };
    _ = try std.fmt.bufPrintSentinel(&clients.message, "update finished", .{}, 0);
    publishClientResult(&notices, &clients, 2000);
    publishServiceCompletion(&notices, .starting, false, .{ .state = .running }, 3000);
    publishLogResult(&notices, .export_report, null, 4000);
    notices.poll(1000000);
    try std.testing.expect(notices.current.?.source == .management);
    try std.testing.expectEqual(1000, notices.current.?.created_ms);
    try std.testing.expect(std.mem.indexOf(u8, std.mem.sliceTo(&notices.current.?.english, 0), "save failed after edit") != null);

    notices.dismiss();
    management.flushNotification(&notices, 1000001);
    try std.testing.expect(notices.current == null);
    clients.ok = false;
    _ = try std.fmt.bufPrintSentinel(&clients.message, "保留恢复文件", .{}, 0);
    publishClientResult(&notices, &clients, 1000002);
    try std.testing.expect(notices.current.?.source == .updates and !notices.current.?.ok);
    try std.testing.expect(std.mem.indexOf(u8, std.mem.sliceTo(&notices.current.?.english, 0), "Original result: 保留恢复文件") != null);
    try std.testing.expectEqualStrings("保留恢复文件", std.mem.sliceTo(&clients.message, 0));
}

test "desktop completion feedback publishes once and suppresses automatic read successes" {
    var host: phaethon.Host = .{ .allocator = std.testing.allocator, .io = std.testing.io, .config_path = "unused", .view = .{ .state = .running, .admin_ok = true } };
    _ = try std.fmt.bufPrintSentinel(&host.view.admin_result, "backup finished", .{}, 0);
    var backups: Backups = .{ .pending_host = true };
    defer backups.deinit(&host);
    var notices: Notifications = .{};
    try std.testing.expect(!pollBackupFeedback(&backups, &host, host.snapshot(), &notices, 1000));
    try std.testing.expect(notices.current.?.source == .backups and notices.current.?.ok);
    try std.testing.expect(!backups.pending_host);
    notices.dismiss();
    try std.testing.expect(!pollBackupFeedback(&backups, &host, host.snapshot(), &notices, 2000));
    try std.testing.expect(notices.current == null);
    backups.job = .refresh;
    publishBackupResult(&notices, &backups, false, 3000);
    publishLogResult(&notices, .list, null, 3000);
    publishLogResult(&notices, .load, null, 3000);
    try std.testing.expect(notices.current == null);
    publishServiceCompletion(&notices, .running, false, .{ .state = .running }, 3000);
    try std.testing.expect(notices.current == null);
    publishLogResult(&notices, .export_report, error.AccessDenied, 4000);
    try std.testing.expect(notices.current.?.source == .logs and !notices.current.?.ok);
    notices.dismiss();
    publishServiceCompletion(&notices, .stopping, false, .{ .state = .save_failed }, 5000);
    try std.testing.expect(notices.current.?.source == .service and !notices.current.?.ok);
    notices.dismiss();
    var requested: ?ServiceRequest = .start;
    pollServiceFeedback(&notices, &requested, .failed, false, .{ .state = .failed }, 6000);
    try std.testing.expect(notices.current.?.source == .service and !notices.current.?.ok);
    try std.testing.expect(requested == null);
    notices.dismiss();
    pollServiceFeedback(&notices, &requested, .failed, false, .{ .state = .failed }, 6001);
    try std.testing.expect(notices.current == null);
    notices.dismiss();
    publishServiceCompletion(&notices, .save_failed, false, .{ .state = .save_failed }, 5001);
    try std.testing.expect(notices.current == null);
    publishServiceCompletion(&notices, .save_failed, true, .{ .state = .save_failed }, 5002);
    try std.testing.expect(notices.current.?.source == .service and !notices.current.?.ok);
}

fn stopServiceAndClient(host: *phaethon.Host, launcher: *ClientLauncher, linked: bool) void {
    // Wake the saving worker before a verified game might ask Windows for UAC.
    if (!host.done.load(.acquire)) host.requestStop();
    if (linked) launcher.requestStop(host.io);
}

test "a stop requests normal service shutdown and blocks a late automatic client launch" {
    const a = std.testing.allocator;
    var host: phaethon.Host = .{ .allocator = a, .io = std.testing.io, .config_path = "unused", .view = .{ .state = .running } };
    host.done.store(false, .release);
    var launcher: ClientLauncher = .{};
    defer launcher.deinit(a);
    try launcher.setPath(a, "C:\\unused-pyrois-test\\Eous.exe");
    const clients: ClientPanel = .{};
    stopServiceAndClient(&host, &launcher, true);
    try std.testing.expect(host.stop_requested.load(.acquire) and launcher.stop == .idle);
    try std.testing.expectError(error.ServiceNotRunning, startClient(&host, &launcher, &clients));
    try std.testing.expect(launcher.process == null);
}

test "client failure feedback" {
    var panel: ClientPanel = .{ .english = true, .job = .update };
    panel.reportFailure(error.PackageChangedReviewAgain);
    try std.testing.expect(!panel.ok);
    const text = std.mem.sliceTo(&panel.message, 0);
    try std.testing.expect(std.mem.indexOf(u8, text, "PackageChangedReviewAgain") != null);
}

test "client maintenance state" {
    var host: phaethon.Host = .{ .allocator = std.testing.allocator, .io = std.testing.io, .config_path = "unused-test-config" };
    const panel: ClientPanel = .{};
    var launcher: ClientLauncher = .{ .client_state = .stopped, .launcher_state = .stopped };

    host.view.state = .failed;
    try std.testing.expect(!panel.maintenanceBlocked(&host, &launcher, false));
    try host.beginStoppedOperation();
    host.endStoppedOperation();
    try std.testing.expect(panel.maintenanceBlocked(&host, &launcher, true));

    const Finished = struct {
        fn run() void {}
    };
    var pending_panel: ClientPanel = .{ .future = host.io.async(Finished.run, .{}) };
    defer pending_panel.deinit(&host);
    try std.testing.expect(pending_panel.maintenanceBlocked(&host, &launcher, false));

    launcher.client_state = .unknown;
    try std.testing.expect(panel.maintenanceBlocked(&host, &launcher, false));
    launcher.client_state = .stopped;

    host.view.state = .save_failed;
    host.done.store(false, .release);
    try std.testing.expect(panel.maintenanceBlocked(&host, &launcher, false));
    try std.testing.expectError(error.ServiceNotStopped, host.beginStoppedOperation());
}

fn startClient(host: *phaethon.Host, launcher: *ClientLauncher, clients: *const ClientPanel) !void {
    if (clients.busy()) return error.ClientOperationBusy;
    if (launcher.path == null) return error.LauncherNotSelected;
    const current = host.snapshot();
    if (current.state != .running or host.stop_requested.load(.acquire)) return error.ServiceNotRunning;
    if (current.online) return error.PlayerAlreadyOnline;
    try @import("client_patch").checkLauncherVersion(host.allocator, host.io, launcher.path.?, phaethon.client_version);
    try launcher.start(host.allocator);
}

// Rendering failure cannot release a live worker or its unsaved player. The
// native dialog remains available for retry when ImGui itself cannot render.
fn stopAfterGuiFailure(host: *phaethon.Host) void {
    if (!host.done.load(.acquire)) host.requestStop();
    while (!host.done.load(.acquire)) {
        const snapshot = host.snapshot();
        if (snapshot.state == .save_failed and !snapshot.save_pending) {
            gui.pyrois_gui_show_save_retry(&snapshot.detail);
            host.requestSave();
        }
        if (!host.done.load(.acquire)) gui.pyrois_gui_wait_for_update();
    }
    host.join();
}

fn guiFailure(smoke: bool) error{GuiFailure} {
    std.log.err("GUI: {s}", .{std.mem.span(gui.pyrois_gui_last_error())});
    if (!smoke) gui.pyrois_gui_show_error();
    return error.GuiFailure;
}

test "audio cache guard prompt defers popup open to workspace scope and clears on dismiss" {
    var prompt: AudioGuardPrompt = .{};
    try std.testing.expect(!prompt.takeOpenRequest());
    try std.testing.expect(prompt.action == null);

    prompt.request(.start_server);
    try std.testing.expect(prompt.takeOpenRequest());
    try std.testing.expect(!prompt.takeOpenRequest());
    try std.testing.expectEqual(@as(?AudioGuardAction, .start_server), prompt.action);

    prompt.request(.launch_game);
    try std.testing.expect(prompt.takeOpenRequest());
    try std.testing.expectEqual(@as(?AudioGuardAction, .launch_game), prompt.action);

    prompt.dismiss();
    try std.testing.expect(!prompt.takeOpenRequest());
    try std.testing.expect(prompt.action == null);
}

test "leave prompt opens unsaved preferences popup once per session and clears on dismiss" {
    var prompt: LeavePrompt = .{};
    try std.testing.expect(!prompt.takeOpenRequest());
    try std.testing.expect(prompt.action == null);

    prompt.request(.{ .page = .run });
    try std.testing.expect(prompt.takeOpenRequest());
    try std.testing.expect(!prompt.takeOpenRequest());
    try std.testing.expectEqual(@as(?LeaveAction, .{ .page = .run }), prompt.action);

    // Updating the pending action while the modal is already open must not re-fire OpenPopup.
    prompt.request(.close);
    try std.testing.expect(!prompt.takeOpenRequest());
    try std.testing.expectEqual(@as(?LeaveAction, .close), prompt.action);

    prompt.dismiss();
    try std.testing.expect(!prompt.takeOpenRequest());
    try std.testing.expect(prompt.action == null);

    prompt.request(.{ .child = .discs });
    try std.testing.expect(prompt.takeOpenRequest());
    try std.testing.expectEqual(@as(?LeaveAction, .{ .child = .discs }), prompt.action);
}

test "embedded vendor/zift rejects malformed and truncated .ziff containers safely without crashing" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "target");
    try tmp.dir.writeFile(io, .{ .sub_path = "target/sentinel.txt", .data = "untouched" });

    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);
    const target_dir = try std.fs.path.join(a, &.{ root, "target" });
    defer a.free(target_dir);
    const ziff_path = try std.fs.path.join(a, &.{ root, "malformed.ziff" });
    defer a.free(ziff_path);

    const zift = @import("zift");
    var huge_hdr_case: [16 + 64]u8 = @splat(0);
    @memcpy(huge_hdr_case[0..16], "ZIFF\x00\x00\x01\x00\xff\xff\xff\xff\xff\xff\xff\x7f");
    var trunc_body_case: [16 + 80]u8 = @splat(0);
    @memcpy(trunc_body_case[0..16], "ZIFF\x00\x00\x01\x00\x6a\x00\x00\x00\x00\x00\x00\x00");
    var bad_footer_case: [16 + 170]u8 = @splat(0);
    @memcpy(bad_footer_case[0..16], "ZIFF\x00\x00\x01\x00\x6a\x00\x00\x00\x00\x00\x00\x00");

    const cases = [_][]const u8{
        "",
        "ZI",
        "ZIFF",
        "NOTAZIFF00000000",
        // Unfinalized preamble (flag = 0)
        "ZIFF\x00\x00\x00\x00\x6a\x00\x00\x00\x00\x00\x00\x00",
        // Finalized preamble with huge header_len > max_header_bytes
        &huge_hdr_case,
        // Finalized preamble with valid header_len=106 but truncated body & missing footer
        &trunc_body_case,
        // Finalized preamble + zeroed header + bad footer magic
        &bad_footer_case,
    };

    for (cases) |payload| {
        try tmp.dir.writeFile(io, .{ .sub_path = "malformed.ziff", .data = payload });
        var out_buf: std.Io.Writer.Allocating = .init(a);
        defer out_buf.deinit();
        var arena: std.heap.ArenaAllocator = .init(a);
        defer arena.deinit();
        if (zift.run(arena.allocator(), io, ziff_path, target_dir, true, true, false, &out_buf.writer)) |_| {
            return error.TestExpectedError;
        } else |_| {}
    }

    const sentinel = try tmp.dir.readFileAlloc(io, "target/sentinel.txt", a, .limited(64));
    defer a.free(sentinel);
    try std.testing.expectEqualStrings("untouched", sentinel);
}

// `gui/client_manager.zig` imports `../client/update.zig`, so its tests live under the `src/` module root.
test {
    _ = ClientPanel;
}
