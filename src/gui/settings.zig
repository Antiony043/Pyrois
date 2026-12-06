const std = @import("std");
const game_mod = @import("game");
const gui = @import("native.zig");
const prefs = @import("preferences.zig");
const i18n = @import("i18n.zig");
const tr = i18n.tr;
const core = @import("phaethon");
const Launcher = @import("client_launcher.zig");
const client_process = @import("client_process");
const Notifications = @import("notifications.zig");
const setup = @import("setup.zig");
const Settings = @This();

path: []const u8,
document: ?prefs.Document = null,
saved: prefs.Values = .{},
draft: prefs.Values = .{},
launcher_path: [32768:0]u8 = @splat(0),
message: [1024:0]u8 = @splat(0),
message_en: [1024:0]u8 = @splat(0),
result_revision: u64 = 0,
flushed_revision: u64 = 0,
result_ok: bool = false,
load_error: ?anyerror = null,
wizard: bool = false,
client_check: setup.ClientStatus = .{},
checked_path_hash: u64 = 0,
client_check_seq: u32 = 0,
server_loaded: bool = false,
server_audio_overlay: bool = false,
server_training_saved: game_mod.Training.TrainingOverride = .none,
server_training_draft: game_mod.Training.TrainingOverride = .none,
server_pending_training: bool = false,

pub fn init(allocator: std.mem.Allocator, io: std.Io) !Settings {
    const directory = try std.process.executableDirPathAlloc(io, allocator);
    defer allocator.free(directory);
    const path = try std.fs.path.join(allocator, &.{ directory, "pyrois-ui.zon" });
    var self: Settings = .{ .path = path };
    self.loadPreferences(allocator, io);
    if (self.saved.launcher_path.len != 0) self.refreshClientCheck(allocator, io, self.saved.launcher_path);
    self.applyAppearance();
    gui.pyrois_gui_set_geometry(&self.saved.window);
    return self;
}

fn loadPreferences(self: *Settings, allocator: std.mem.Allocator, io: std.Io) void {
    self.document = prefs.load(allocator, io, self.path) catch |err| switch (err) {
        error.FileNotFound => null,
        else => blk: {
            self.load_error = err;
            self.setMessage(.{ "无法读取桌面设置（{t}）。使用临时默认值；原文件保留。请修复或另存该文件后重试保存。", "Cannot read preferences ({t}). Temporary defaults are in use; the original file is preserved. Repair or move that file before saving." }, .{err});
            break :blk null;
        },
    };
    if (self.document) |document| self.saved = document.value;
    self.wizard = self.load_error == null and !self.saved.wizard_completed and self.saved.launcher_path.len == 0;
    self.cancel();
}

pub fn deinit(self: *Settings, allocator: std.mem.Allocator) void {
    if (self.document) |*document| document.deinit();
    allocator.free(self.path);
}

pub fn setMessage(self: *Settings, comptime translations: struct { []const u8, []const u8 }, args: anytype) void {
    self.setResult(false, translations, args);
}

fn setResult(self: *Settings, ok: bool, comptime translations: struct { []const u8, []const u8 }, args: anytype) void {
    _ = std.fmt.bufPrintSentinel(&self.message, translations[0], args, 0) catch {
        _ = Notifications.copyText(&self.message, "设置结果过长，请查看设置页。");
    };
    _ = std.fmt.bufPrintSentinel(&self.message_en, translations[1], args, 0) catch {
        _ = Notifications.copyText(&self.message_en, "Settings result is too long; see Settings for details.");
    };
    self.result_ok = ok;
    self.result_revision += 1;
}

fn setRawResult(self: *Settings, ok: bool, zh: []const u8, en: []const u8) void {
    _ = Notifications.copyText(&self.message, zh);
    _ = Notifications.copyText(&self.message_en, en);
    self.result_ok = ok;
    self.result_revision += 1;
}

pub fn refreshClientCheck(self: *Settings, allocator: std.mem.Allocator, io: std.Io, path: []const u8) void {
    self.client_check = setup.inspectClientDir(allocator, io, path);
    self.checked_path_hash = std.hash.Wyhash.hash(0, path);
}

pub fn messageText(self: *const Settings) [:0]const u8 {
    return std.mem.sliceTo(if (i18n.current == .en) &self.message_en else &self.message, 0);
}

pub fn flushNotification(self: *Settings, notifications: *Notifications, now_ms: i64) void {
    if (self.result_revision == self.flushed_revision) return;
    self.flushed_revision = self.result_revision;
    notifications.publish(.settings, self.result_ok, std.mem.sliceTo(&self.message, 0), std.mem.sliceTo(&self.message_en, 0), now_ms);
}

fn applyAppearance(self: *Settings) void {
    i18n.current = i18n.resolve(self.saved.language, gui.pyrois_gui_system_chinese());
    gui.pyrois_gui_set_language(i18n.current == .en);
    gui.pyrois_gui_set_theme(self.saved.theme == .light);
}

pub fn dirty(self: *const Settings) bool {
    return self.saved.theme != self.draft.theme or self.saved.language != self.draft.language or
        self.saved.auto_backup != self.draft.auto_backup or self.saved.launch_with_service != self.draft.launch_with_service or
        !std.mem.eql(u8, self.saved.launcher_path, std.mem.sliceTo(&self.launcher_path, 0));
}

pub fn cancel(self: *Settings) void {
    self.draft = self.saved;
    @memcpy(self.launcher_path[0..self.saved.launcher_path.len], self.saved.launcher_path);
    self.launcher_path[self.saved.launcher_path.len] = 0;
}

pub fn save(self: *Settings, host: *core.Host, launcher: *Launcher, client_busy: bool) !void {
    return self.saveChecked(host, launcher, client_busy, client_process.requireStopped);
}

fn saveChecked(self: *Settings, host: *core.Host, launcher: *Launcher, client_busy: bool, comptime require_stopped: anytype) !void {
    if (client_busy) return error.ClientOperationBusy;
    var value = self.draft;
    value.launcher_path = std.mem.sliceTo(&self.launcher_path, 0);
    value.wizard_completed = self.saved.wizard_completed or value.launcher_path.len != 0;
    value.config_path = self.saved.config_path;
    _ = gui.pyrois_gui_get_geometry(&value.window);
    try self.persist(host, launcher, value, require_stopped);
    self.cancel();
    self.refreshClientCheck(host.allocator, host.io, value.launcher_path);
    self.applyAppearance();
    host.auto_backup.store(value.auto_backup, .release);
    std.log.info("Desktop preferences saved", .{});
    if (value.launcher_path.len != 0 and !self.client_check.ready()) {
        self.reportClientCheckSaved("桌面设置已保存，但", "Preferences saved; ");
    } else {
        self.setResult(true, .{ "桌面设置已保存。", "Desktop preferences saved." }, .{});
    }
}

fn reportClientCheckSaved(self: *Settings, prefix_zh: []const u8, prefix_en: []const u8) void {
    var issue_zh_buf: [256]u8 = undefined;
    var issue_en_buf: [256]u8 = undefined;
    const issue_zh = self.client_check.formatIssue(&issue_zh_buf, false);
    const issue_en = self.client_check.formatIssue(&issue_en_buf, true);
    var msg_zh: [512]u8 = undefined;
    var msg_en: [512]u8 = undefined;
    const zh = std.fmt.bufPrint(&msg_zh, "{s}游戏目录{s}。", .{ prefix_zh, issue_zh }) catch prefix_zh;
    const en = std.fmt.bufPrint(&msg_en, "{s}game folder: {s}.", .{ prefix_en, issue_en }) catch prefix_en;
    self.setRawResult(true, zh, en);
}

fn persist(self: *Settings, host: *core.Host, launcher: *Launcher, proposed: prefs.Values, comptime require_stopped: anytype) !void {
    const path = proposed.launcher_path;
    const changed = !std.mem.eql(u8, path, launcher.path orelse "");
    if (changed and launcher.process != null) return error.LaunchInProgress;
    // No existing installation is borrowed on first setup. Later changes must
    // retain the selected path until its game and launcher are known to be idle.
    if (changed and launcher.path != null and launcher.modificationBlocked()) return error.ClientNotConfirmedStopped;
    if (changed) if (launcher.path) |old_path| {
        // Refresh at the action boundary: the frame cache tracks the game, but
        // an externally started Eous may not have created the game process yet.
        try require_stopped(host.allocator, std.fs.path.dirname(old_path) orelse return error.InvalidClientDirectory);
    };
    const launcher_owned = if (changed and path.len != 0) try host.allocator.dupe(u8, path) else null;
    errdefer if (launcher_owned) |owned| host.allocator.free(owned);
    var arena = std.heap.ArenaAllocator.init(host.allocator);
    errdefer arena.deinit();
    var value = proposed;
    value.launcher_path = try arena.allocator().dupe(u8, path);
    value.config_path = try arena.allocator().dupe(u8, proposed.config_path);
    try prefs.save(host.allocator, host.io, self.path, value);
    if (changed) {
        if (launcher.path) |old| host.allocator.free(old);
        launcher.path = launcher_owned;
        launcher.client_state = if (launcher_owned == null) .not_configured else .unknown;
        launcher.launcher_state = launcher.client_state;
        launcher.last_scan = 0;
    }
    if (self.document) |*document| document.deinit();
    self.document = .{ .arena = arena, .value = value };
    self.saved = value;
    self.load_error = null;
    // The saved document owns both path slices referenced by the preferences draft.
    self.draft.launcher_path = value.launcher_path;
    self.draft.config_path = value.config_path;
    self.draft.wizard_completed = value.wizard_completed;
    if (value.wizard_completed) self.wizard = false;
}

pub fn setLaunchWithService(self: *Settings, host: *core.Host, enabled: bool) !void {
    var value = self.saved;
    value.launch_with_service = enabled;
    try prefs.save(host.allocator, host.io, self.path, value);
    self.saved.launch_with_service = enabled;
    self.draft.launch_with_service = enabled;
    if (self.document) |*document| document.value.launch_with_service = enabled;
}

fn saveAppearance(self: *Settings, host: *core.Host, theme: prefs.Theme, language: i18n.Language) !void {
    if (theme == self.saved.theme and language == self.saved.language) return;
    var value = self.saved;
    value.theme = theme;
    value.language = language;
    try prefs.save(host.allocator, host.io, self.path, value);
    self.saved = value;
    self.draft.theme = theme;
    self.draft.language = language;
    if (self.document) |*document| document.value = value;
    self.applyAppearance();
    self.setResult(true, .{ "外观设置已保存。", "Appearance saved." }, .{});
}

pub fn saveWindow(self: *Settings, host: *core.Host) !void {
    // Geometry persistence never commits a settings draft or overwrites an invalid file.
    var value = self.saved;
    if (!gui.pyrois_gui_get_geometry(&value.window)) return error.ReadWindowGeometryFailed;
    try prefs.save(host.allocator, host.io, self.path, value);
    self.saved.window = value.window;
}

fn chooseExecutable(self: *Settings, allocator: std.mem.Allocator, game: bool) !void {
    _ = try self.pickExecutable(allocator, game, &self.launcher_path);
}

fn pickExecutable(self: *Settings, allocator: std.mem.Allocator, game: bool, output: [:0]u8) !bool {
    const wide = try allocator.alloc(u16, 32768);
    defer allocator.free(wide);
    @memset(wide, 0);
    const result = if (game) gui.pyrois_gui_choose_game(wide.ptr, @intCast(wide.len)) else gui.pyrois_gui_choose_eous(wide.ptr, @intCast(wide.len));
    if (result == 1223) return false;
    if (result != 0) {
        self.setMessage(.{ "选择程序失败（系统代码 {d}）。", "Cannot choose executable (system code {d})." }, .{result});
        return false;
    }
    const path = try std.unicode.utf16LeToUtf8Alloc(allocator, std.mem.sliceTo(wide.ptr, 0));
    defer allocator.free(path);
    if (game) {
        try selectGameExecutable(output, allocator, path);
        return true;
    }
    if (path.len > output.len) return error.LauncherPathTooLong;
    if (!std.ascii.eqlIgnoreCase(std.fs.path.basename(path), "Eous.exe")) return error.InvalidLauncherName;
    @memcpy(output[0..path.len], path);
    output[path.len] = 0;
    return true;
}

fn selectGameExecutable(output: [:0]u8, allocator: std.mem.Allocator, game_path: []const u8) !void {
    if (!std.ascii.eqlIgnoreCase(std.fs.path.basename(game_path), "ZenlessZoneZeroBeta.exe")) return error.InvalidGameExecutableName;
    if (!std.fs.path.isAbsolute(game_path) or std.fs.path.getWin32PathType(u8, game_path) == .rooted) return error.AbsoluteGamePathRequired;
    const directory = std.fs.path.dirname(game_path) orelse return error.InvalidGameDirectory;
    const path = try std.fs.path.join(allocator, &.{ directory, "Eous.exe" });
    defer allocator.free(path);
    if (path.len > output.len) return error.LauncherPathTooLong;
    @memcpy(output[0..path.len], path);
    output[path.len] = 0;
}

fn drawGameCard(self: *Settings, host: *core.Host, launcher: *Launcher) void {
    const visible = gui.pyrois_gui_begin_settings_card("preferences-game", tr("游戏", "Game"), 0, false);
    defer gui.pyrois_gui_end_card();
    if (!visible) return;
    const locked = launcher.path != null and launcher.modificationBlocked();
    gui.pyrois_gui_begin_disabled(locked);
    gui.pyrois_gui_muted(tr("游戏启动器路径（Eous.exe）", "Game launcher path (Eous.exe)"));
    const setup_title = tr("首次配置###settings_game_setup", "First-time Setup###settings_game_setup");
    var setup_clicked = false;
    if (gui.pyrois_gui_game_path_row("##client-path", "C:\\Games\\ZZZ\\Eous.exe", &self.launcher_path, self.launcher_path.len + 1, tr("浏览", "Browse"), tr("首次配置", "First-time Setup"), &setup_clicked)) {
        if (self.pickExecutable(host.allocator, false, &self.launcher_path)) |picked| {
            if (picked) self.refreshClientCheck(host.allocator, host.io, std.mem.sliceTo(&self.launcher_path, 0));
        } else |err| self.setMessage(.{ "选择启动器失败（{t}）。", "Cannot select launcher ({t})." }, .{err});
    }
    if (setup_clicked) gui.pyrois_gui_open_popup(setup_title);
    gui.pyrois_gui_end_disabled();
    if (self.launcher_path[0] != 0) {
        const current_path = std.mem.sliceTo(&self.launcher_path, 0);
        if (std.hash.Wyhash.hash(0, current_path) == self.checked_path_hash) {
            if (self.client_check.ready()) {
                const ok_text = tr("已检测到 Eous.exe 与 Corona.dll（运行参数已内置）。", "Detected Eous.exe and Corona.dll (runtime parameters built in).");
                gui.pyrois_gui_status_text(ok_text.ptr, ok_text.len, .active);
            } else {
                var issue_buf: [256]u8 = undefined;
                var line_buf: [320]u8 = undefined;
                const issue = self.client_check.formatIssue(&issue_buf, i18n.current == .en);
                const line = std.fmt.bufPrint(&line_buf, "{s}{s}", .{ tr("目录检查：", "Folder check: "), issue }) catch issue;
                gui.pyrois_gui_status_text(line.ptr, line.len, .pending);
                if (self.client_check.canInstallPatch()) {
                    if (locked) gui.pyrois_gui_begin_disabled(true);
                    defer if (locked) gui.pyrois_gui_end_disabled();
                    const patch_btn_label = if (self.client_check.patch_outdated and self.client_check.eous_exe and self.client_check.corona_dll and !self.client_check.patch_mismatch)
                        tr("更新补丁到游戏目录", "Update patch in game folder")
                    else
                        tr("安装补丁到游戏目录", "Install patch to game folder");
                    if (gui.pyrois_gui_form_button(patch_btn_label, 148, .primary, false)) {
                        self.installPatchToDraft(host, current_path);
                    }
                }
            }
        }
    }
    if (locked) gui.pyrois_gui_text(tr("请先退出游戏与启动器，再更换路径。", "Exit the game and launcher before changing the path."));
    if (gui.pyrois_gui_begin_popup(setup_title)) {
        defer gui.pyrois_gui_end_popup();
        gui.pyrois_gui_text(tr("选择 ZenlessZoneZeroBeta.exe 以定位游戏目录。", "Select ZenlessZoneZeroBeta.exe to locate the game folder."));
        gui.pyrois_gui_begin_disabled(locked);
        if (gui.pyrois_gui_form_button(tr("选择游戏程序…", "Choose game..."), 110, .primary, false)) {
            if (self.pickExecutable(host.allocator, true, &self.launcher_path)) |picked| {
                if (picked) {
                    self.refreshClientCheck(host.allocator, host.io, std.mem.sliceTo(&self.launcher_path, 0));
                    gui.pyrois_gui_close_popup();
                }
            } else |err| self.setMessage(.{ "选择游戏程序失败（{t}）。", "Cannot select game executable ({t})." }, .{err});
        }
        gui.pyrois_gui_end_disabled();
        if (gui.pyrois_gui_form_button(tr("取消", "Cancel"), 84, .ghost, true)) gui.pyrois_gui_close_popup();
    }
}

fn installPatchToDraft(self: *Settings, host: *core.Host, current_path: []const u8) void {
    setup.installPatchToPath(host.allocator, host.io, current_path) catch |err| {
        if (setup.patchInstallErrorText(err)) |pair| {
            self.setRawResult(false, pair.zh, pair.en);
        } else {
            self.setMessage(.{ "安装补丁失败（{t}）。请检查游戏目录写入权限。", "Failed to install patch ({t}). Check write permissions in the game folder." }, .{err});
        }
        return;
    };
    self.refreshClientCheck(host.allocator, host.io, current_path);
    self.client_check_seq +%= 1;
    self.setResult(true, .{ "已将 Eous.exe 和 Corona.dll 安装到游戏目录。", "Installed Eous.exe and Corona.dll to the game folder." }, .{});
}

fn drawBackupCard(self: *Settings) void {
    const visible = gui.pyrois_gui_begin_settings_card("preferences-backup", tr("备份", "Backups"), 0, true);
    defer gui.pyrois_gui_end_card();
    if (!visible) return;
    gui.pyrois_gui_checkbox(tr("开启自动账号备份", "Enable automatic account backups"), &self.draft.auto_backup);
    gui.pyrois_gui_muted(tr("正常停服后自动更新当前备份。", "Updates each account's current backup after a normal stop."));
}

fn syncServerState(self: *Settings, host: *core.Host) void {
    const snapshot = host.snapshot();
    if (self.server_pending_training and !snapshot.admin_pending) {
        self.server_pending_training = false;
        self.server_training_saved = snapshot.training_override;
        self.server_training_draft = snapshot.training_override;
        const raw = std.mem.sliceTo(&snapshot.admin_result, 0);
        self.setRawResult(snapshot.admin_ok, raw, raw);
    }
    if (!self.server_loaded) {
        self.server_loaded = true;
        var doc: ?core.Config.Document = core.Config.readDocument(host.allocator, host.io, host.config_path) catch |err| switch (err) {
            error.FileNotFound => null,
            else => blk: {
                self.setMessage(.{ "无法读取服务器配置（{t}）。", "Cannot read server configuration ({t})." }, .{err});
                break :blk null;
            },
        };
        if (doc) |*d| {
            defer d.deinit();
            self.server_audio_overlay = d.paths.audio_overlay;
            self.server_training_saved = d.paths.training_override;
            self.server_training_draft = d.paths.training_override;
        }
    }
    if (snapshot.state == .running and !self.server_pending_training and !std.meta.eql(self.server_training_saved, snapshot.training_override)) {
        const unchanged = std.meta.eql(self.server_training_draft, self.server_training_saved);
        self.server_training_saved = snapshot.training_override;
        if (unchanged) self.server_training_draft = snapshot.training_override;
    }
}

fn saveServerConfig(self: *Settings, host: *core.Host, new_audio_overlay: bool, new_training: game_mod.Training.TrainingOverride) !void {
    var doc: ?core.Config.Document = core.Config.readDocument(host.allocator, host.io, host.config_path) catch |err| switch (err) {
        error.FileNotFound => null,
        else => return err,
    };
    defer if (doc) |*d| d.deinit();
    var paths = if (doc) |d| d.paths else core.Config.Paths{};
    paths.audio_overlay = new_audio_overlay;
    paths.training_override = new_training;
    try core.Config.savePaths(host.allocator, host.io, host.config_path, paths);
    self.server_audio_overlay = new_audio_overlay;
    self.server_training_saved = new_training;
    self.server_training_draft = new_training;
}

fn drawServerCard(self: *Settings, host: *core.Host) void {
    const visible = gui.pyrois_gui_begin_settings_card("preferences-server", tr("服务端与训练配置", "Server & VR Training"), 0, true);
    defer gui.pyrois_gui_end_card();
    if (!visible) return;

    const stopped = host.done.load(.acquire);
    const snapshot = host.snapshot();

    gui.pyrois_gui_begin_disabled(!stopped);
    var overlay = self.server_audio_overlay;
    gui.pyrois_gui_checkbox(tr("启用外服语音覆盖（Audio Overlay）", "Enable overseas audio overlay (Audio Overlay)"), &overlay);
    gui.pyrois_gui_end_disabled();
    if (stopped and overlay != self.server_audio_overlay) {
        self.saveServerConfig(host, overlay, self.server_training_saved) catch |err| {
            self.setMessage(.{ "保存服务端配置失败（{t}）。请检查 phaethon.zon。", "Could not save server config ({t}). Check phaethon.zon." }, .{err});
            overlay = self.server_audio_overlay;
        };
        if (overlay == self.server_audio_overlay) {
            self.setResult(true, .{ "外服语音覆盖设置已保存，重启服务端生效。", "Audio overlay setting saved; restart the server to take effect." }, .{});
        }
    }
    gui.pyrois_gui_muted(tr("开启后首次登录将从官方 CDN 下载约 8 GB 外服语音资源；仅可在服务停止时切换。", "Downloads ~8 GB of overseas voice data on first login when enabled; change only while the server is stopped."));

    gui.pyrois_gui_control_gap(6);
    const mode_preview = switch (self.server_training_draft) {
        .none => tr("默认 VR 训练（120 关原样映射）", "Default VR Training (120 quests)"),
        .combat_pause => tr("拍照作战模式（v2.3 / v3.1）", "Combat Pause (v2.3 / v3.1)"),
    };
    const mode_longest = tr("默认 VR 训练（120 关原样映射）", "Default VR Training (120 quests)");
    if (gui.pyrois_gui_begin_stacked_combo(tr("VR 训练模式覆写", "VR Training Override"), mode_preview, mode_longest, 260, false)) {
        defer gui.pyrois_gui_end_stacked_combo();
        if (gui.pyrois_gui_selectable(tr("默认 VR 训练（120 关原样映射）", "Default VR Training (120 quests)"), self.server_training_draft == .none)) {
            self.server_training_draft = .none;
        }
        if (gui.pyrois_gui_selectable(tr("拍照作战模式（v2.3 / v3.1）", "Combat Pause (v2.3 / v3.1)"), self.server_training_draft == .combat_pause)) {
            if (self.server_training_draft != .combat_pause) {
                self.server_training_draft = .{ .combat_pause = .{ .revision = .v3_1, .stage_index = 1 } };
            }
        }
    }

    var stage_buf: [192]u8 = undefined;
    switch (self.server_training_draft) {
        .none => {},
        .combat_pause => |*cp| {
            if (gui.pyrois_gui_begin_stacked_combo(tr("拍照活动版本", "Combat Pause Version"), cp.revision.label(), "v3.1", 120, false)) {
                defer gui.pyrois_gui_end_stacked_combo();
                if (gui.pyrois_gui_selectable("v2.3", cp.revision == .v2_3)) cp.revision = .v2_3;
                if (gui.pyrois_gui_selectable("v3.1", cp.revision == .v3_1)) cp.revision = .v3_1;
            }
            const cur_stage = game_mod.Training.combatPauseStage(cp.revision, cp.stage_index);
            const cur_name = if (cur_stage) |s| (if (i18n.current == .en) s.name_en else s.name_zh) else "Unknown";
            const stage_preview = std.fmt.bufPrintSentinel(&stage_buf, "{d} · {s}", .{ cp.stage_index, cur_name }, 0) catch cur_name;
            if (gui.pyrois_gui_begin_stacked_combo(tr("关卡序号（1–6）", "Stage (1–6)"), stage_preview, "6 · Miasma Doppelganger - Rebel", 280, true)) {
                defer gui.pyrois_gui_end_stacked_combo();
                for (1..7) |idx| {
                    const stage_idx: u8 = @intCast(idx);
                    const s = game_mod.Training.combatPauseStage(cp.revision, stage_idx);
                    const name = if (s) |item| (if (i18n.current == .en) item.name_en else item.name_zh) else "Unknown";
                    var item_buf: [192]u8 = undefined;
                    const item_label = std.fmt.bufPrintSentinel(&item_buf, "{d} · {s}###cp-stage-{d}", .{ stage_idx, name, stage_idx }, 0) catch continue;
                    if (gui.pyrois_gui_selectable(item_label, cp.stage_index == stage_idx)) cp.stage_index = stage_idx;
                }
            }
        },
    }

    const unchanged = std.meta.eql(self.server_training_draft, self.server_training_saved);
    const can_apply = !unchanged and !self.server_pending_training and
        ((snapshot.state == .running and !snapshot.admin_pending) or (snapshot.state != .running and stopped));
    gui.pyrois_gui_control_gap(2);
    gui.pyrois_gui_begin_disabled(!can_apply);
    const apply = gui.pyrois_gui_form_button(tr("应用训练覆写###apply-training-override", "Apply training override###apply-training-override"), 132, .primary, false);
    gui.pyrois_gui_end_disabled();
    if (apply) {
        if (snapshot.state == .running) {
            host.submitTrainingOverride(self.server_training_draft) catch |err| {
                self.setMessage(.{ "提交训练覆写失败（{t}）。", "Could not submit training override ({t})." }, .{err});
                return;
            };
            self.server_pending_training = true;
        } else {
            self.saveServerConfig(host, self.server_audio_overlay, self.server_training_draft) catch |err| {
                self.setMessage(.{ "保存训练覆写失败（{t}）。请检查 phaethon.zon。", "Could not save training override ({t}). Check phaethon.zon." }, .{err});
                return;
            };
            self.setResult(true, .{ "VR 训练覆写已保存，下次启动服务后生效。", "VR training override saved; applies on next server start." }, .{});
        }
    }
    gui.pyrois_gui_muted(tr("覆写生效时，在游戏内进入任意 VR 训练关即进入对应拍照作战模式（运行中支持热切换，无需重启）。", "When active, entering any VR training quest launches the selected Combat Pause stage (hot-swappable while running)."));
}

fn drawAppearanceCard(self: *Settings, host: *core.Host) void {
    const visible = gui.pyrois_gui_begin_settings_card("preferences-appearance", tr("外观与窗口", "Appearance & Window"), 0, true);
    defer gui.pyrois_gui_end_card();
    if (!visible) return;
    var theme = self.saved.theme;
    var language = self.saved.language;
    if (gui.pyrois_gui_begin_stacked_combo(tr("主题", "Theme"), if (theme == .dark) tr("深色", "Dark") else tr("浅色", "Light"), tr("浅色", "Light"), 180, false)) {
        defer gui.pyrois_gui_end_stacked_combo();
        if (gui.pyrois_gui_selectable(tr("浅色", "Light"), theme == .light)) theme = .light;
        if (gui.pyrois_gui_selectable(tr("深色", "Dark"), theme == .dark)) theme = .dark;
    }
    const automatic = tr("自动（跟随系统语言）", "Auto (system language)");
    const preview = switch (language) {
        .auto => automatic,
        .zh_cn => "中文",
        .en => "English",
    };
    if (gui.pyrois_gui_begin_stacked_combo(tr("语言", "Language"), preview, automatic, 180, true)) {
        defer gui.pyrois_gui_end_stacked_combo();
        if (gui.pyrois_gui_selectable(automatic, language == .auto)) language = .auto;
        if (gui.pyrois_gui_selectable("English", language == .en)) language = .en;
        if (gui.pyrois_gui_selectable("中文", language == .zh_cn)) language = .zh_cn;
    }
    self.saveAppearance(host, theme, language) catch |err| self.setMessage(.{ "保存外观设置失败（{t}）。请检查桌面设置文件。", "Could not save appearance ({t}). Check the preferences file." }, .{err});
}

fn resetDefaults(self: *Settings) void {
    const defaults: prefs.Values = .{};
    self.launcher_path[0] = 0;
    self.draft.auto_backup = defaults.auto_backup;
}

pub fn draw(self: *Settings, host: *core.Host, launcher: *Launcher, blocked: bool, client_busy: bool) void {
    self.syncServerState(host);
    const scroll = gui.pyrois_gui_begin_settings_scroll();
    defer gui.pyrois_gui_end_child();
    if (!scroll) return;
    gui.pyrois_gui_begin_disabled(blocked or client_busy);
    defer gui.pyrois_gui_end_disabled();
    self.drawGameCard(host, launcher);
    self.drawServerCard(host);
    self.drawBackupCard();
    self.drawAppearanceCard(host);
    if (gui.pyrois_gui_reset_defaults_button(tr("恢复默认", "Reset to Defaults"))) {
        self.resetDefaults();
        const defaults: prefs.Values = .{};
        self.saveAppearance(host, defaults.theme, defaults.language) catch |err| self.setMessage(.{ "恢复默认外观失败（{t}）。请检查桌面设置文件。", "Could not restore the default appearance ({t}). Check the preferences file." }, .{err});
    }
    if (self.dirty() or self.load_error != null) {
        const cancel_label = tr("取消", "Cancel");
        const save_label = tr("保存", "Save");
        gui.pyrois_gui_align_button_pair_inline(cancel_label, save_label, 80);
        if (gui.pyrois_gui_form_button(cancel_label, 80, .ghost, false)) self.cancel();
        if (gui.pyrois_gui_form_button(save_label, 80, .primary, true)) self.save(host, launcher, client_busy) catch |err| self.setMessage(.{ "保存设置失败（{t}）。请检查设置文件和游戏路径。", "Could not save preferences ({t}). Check the preferences file and game path." }, .{err});
    }
    if (self.load_error != null) {
        gui.pyrois_gui_muted(tr("桌面设置文件", "Desktop preferences file"));
        gui.pyrois_gui_text_wrapped(self.path.ptr, self.path.len);
    }
    if (!self.result_ok and self.message[0] != 0) gui.pyrois_gui_text(self.messageText());
}

pub fn finishFirstRun(self: *Settings, host: *core.Host, launcher: *Launcher, choose_game: bool) !void {
    var value = self.saved;
    const selected = try host.allocator.allocSentinel(u8, 32768, 0);
    defer host.allocator.free(selected);
    selected[0] = 0;
    if (choose_game) {
        if (!try self.pickExecutable(host.allocator, true, selected)) return;
        value.launcher_path = std.mem.sliceTo(selected, 0);
    }
    value.wizard_completed = true;
    const editing_path = !std.mem.eql(u8, self.saved.launcher_path, std.mem.sliceTo(&self.launcher_path, 0));
    try self.persist(host, launcher, value, client_process.requireStopped);
    if (choose_game and !editing_path) {
        @memcpy(self.launcher_path[0..value.launcher_path.len], value.launcher_path);
        self.launcher_path[value.launcher_path.len] = 0;
    }
    if (choose_game) {
        self.refreshClientCheck(host.allocator, host.io, value.launcher_path);
        if (self.client_check.ready()) {
            self.setResult(true, .{ "已记住游戏目录，启动补丁已就绪。", "Game folder saved; launch patch ready." }, .{});
        } else {
            self.reportClientCheckSaved("已记住游戏目录，但", "Game folder saved; ");
        }
    }
}

test "cancel restores preferences without changing active values" {
    var settings: Settings = .{ .path = "unused", .saved = .{ .launcher_path = "C:\\game\\Eous.exe", .language = .zh_cn } };
    settings.cancel();
    settings.draft.language = .en;
    settings.draft.theme = .dark;
    settings.draft.auto_backup = false;
    settings.draft.launch_with_service = true;
    settings.launcher_path[0] = 0;
    try std.testing.expect(settings.dirty());
    try std.testing.expectEqual(i18n.Language.zh_cn, settings.saved.language);
    try std.testing.expectEqualStrings("C:\\game\\Eous.exe", settings.saved.launcher_path);
    settings.cancel();
    try std.testing.expect(!settings.dirty());
}

test "game executable selection derives only the launcher draft without requiring deployment" {
    var settings: Settings = .{ .path = "unused", .saved = .{ .launcher_path = "C:\\existing\\Eous.exe" } };
    settings.cancel();
    const cases = [_]struct { game: []const u8, launcher: []const u8 }{
        .{ .game = "C:\\测试目录\\ZenlessZoneZeroBeta.exe", .launcher = "C:\\测试目录\\Eous.exe" },
        .{ .game = "D:\\ZenlessZoneZeroBeta.exe", .launcher = "D:\\Eous.exe" },
        .{ .game = "C:\\test-dir\\ZENLESSZONEZEROBETA.EXE", .launcher = "C:\\test-dir\\Eous.exe" },
        .{ .game = "\\\\test-server\\game share\\ZenlessZoneZeroBeta.exe", .launcher = "\\\\test-server\\game share\\Eous.exe" },
    };
    for (cases) |case| {
        try selectGameExecutable(&settings.launcher_path, std.testing.allocator, case.game);
        try std.testing.expectEqualStrings(case.launcher, std.mem.sliceTo(&settings.launcher_path, 0));
        try std.testing.expectEqualStrings("C:\\existing\\Eous.exe", settings.saved.launcher_path);
        try std.testing.expect(settings.document == null);
        try std.testing.expect(settings.dirty());
    }
    settings.cancel();
    try std.testing.expectEqualStrings("C:\\existing\\Eous.exe", std.mem.sliceTo(&settings.launcher_path, 0));
}

test "invalid game selections preserve the previous launcher draft" {
    const a = std.testing.allocator;
    var settings: Settings = .{ .path = "unused", .saved = .{ .launcher_path = "C:\\existing\\Eous.exe" } };
    settings.cancel();
    for ([_][]const u8{ "C:\\game\\Eous.exe", "C:\\game\\ZenlessZoneZero.exe", "C:\\game\\Other.exe" }) |path| {
        try std.testing.expectError(error.InvalidGameExecutableName, selectGameExecutable(&settings.launcher_path, a, path));
        try std.testing.expectEqualStrings(settings.saved.launcher_path, std.mem.sliceTo(&settings.launcher_path, 0));
    }
    for ([_][]const u8{ "ZenlessZoneZeroBeta.exe", "\\game\\ZenlessZoneZeroBeta.exe", "C:ZenlessZoneZeroBeta.exe" }) |path| {
        try std.testing.expectError(error.AbsoluteGamePathRequired, selectGameExecutable(&settings.launcher_path, a, path));
        try std.testing.expectEqualStrings(settings.saved.launcher_path, std.mem.sliceTo(&settings.launcher_path, 0));
    }
    const directory = try a.alloc(u8, settings.launcher_path.len);
    defer a.free(directory);
    @memset(directory, 'x');
    const oversized = try std.fmt.allocPrint(a, "C:\\{s}\\ZenlessZoneZeroBeta.exe", .{directory});
    defer a.free(oversized);
    try std.testing.expectError(error.LauncherPathTooLong, selectGameExecutable(&settings.launcher_path, a, oversized));
    try std.testing.expectEqualStrings(settings.saved.launcher_path, std.mem.sliceTo(&settings.launcher_path, 0));
}

test "settings notifications publish each result once and keep an undismissed failure" {
    var settings: Settings = .{ .path = "unused" };
    var notices: Notifications = .{};
    settings.setMessage(.{ "保存失败：{t}", "Save failed: {t}" }, .{error.AccessDenied});
    settings.flushNotification(&notices, 1000);
    try std.testing.expect(notices.current.?.source == .settings and !notices.current.?.ok);
    try std.testing.expectEqualStrings("Save failed: AccessDenied", std.mem.sliceTo(&notices.current.?.english, 0));
    settings.flushNotification(&notices, 2000);
    try std.testing.expectEqual(1000, notices.current.?.created_ms);
    settings.setResult(true, .{ "设置已保存", "Preferences saved" }, .{});
    settings.flushNotification(&notices, 3000);
    notices.poll(1000000);
    try std.testing.expect(!notices.current.?.ok);
    try std.testing.expectEqualStrings("Save failed: AccessDenied", std.mem.sliceTo(&notices.current.?.english, 0));
    notices.dismiss();
    settings.flushNotification(&notices, 1000001);
    try std.testing.expect(notices.current == null);
    settings.setResult(true, .{ "设置已保存", "Preferences saved" }, .{});
    settings.flushNotification(&notices, 1000002);
    try std.testing.expect(notices.current.?.ok);
    try std.testing.expectEqualStrings("Preferences saved", std.mem.sliceTo(&notices.current.?.english, 0));
}

const TestNative = struct {
    var picker_result: u32 = 1223;
    var picker_path: []const u16 = &.{};

    fn choose(buffer: [*]u16, capacity: u32) callconv(.c) u32 {
        if (picker_result != 0) return picker_result;
        std.debug.assert(picker_path.len < capacity);
        @memcpy(buffer[0..picker_path.len], picker_path);
        buffer[picker_path.len] = 0;
        return 0;
    }

    fn geometry(value: *gui.Geometry) callconv(.c) bool {
        value.* = .{};
        return true;
    }
    fn theme(_: bool) callconv(.c) void {}
    fn language(_: bool) callconv(.c) void {}
    fn systemChinese() callconv(.c) bool {
        return true;
    }
};

const TestProcesses = struct {
    var result: ?anyerror = null;
    var calls: usize = 0;
    var directory: [256:0]u8 = @splat(0);

    fn requireStopped(_: std.mem.Allocator, path: []const u8) !void {
        calls += 1;
        @memcpy(directory[0..path.len], path);
        directory[path.len] = 0;
        if (result) |err| return err;
    }
};
comptime {
    if (@import("builtin").is_test) {
        @export(&TestNative.geometry, .{ .name = "pyrois_gui_get_geometry" });
        @export(&TestNative.theme, .{ .name = "pyrois_gui_set_theme" });
        @export(&TestNative.language, .{ .name = "pyrois_gui_set_language" });
        @export(&TestNative.systemChinese, .{ .name = "pyrois_gui_system_chinese" });
        @export(&TestNative.choose, .{ .name = "pyrois_gui_choose_game" });
        @export(&TestNative.choose, .{ .name = "pyrois_gui_choose_eous" });
    }
}

test "game picker cancellation and errors keep the draft and existing launcher selection remains available" {
    var settings: Settings = .{ .path = "unused", .saved = .{ .launcher_path = "C:\\existing\\Eous.exe" } };
    settings.cancel();
    defer {
        TestNative.picker_result = 1223;
        TestNative.picker_path = &.{};
    }
    for ([_]u32{ 1223, 5 }) |result| {
        TestNative.picker_result = result;
        try settings.chooseExecutable(std.testing.allocator, true);
        try std.testing.expectEqualStrings(settings.saved.launcher_path, std.mem.sliceTo(&settings.launcher_path, 0));
    }
    TestNative.picker_result = 0;
    TestNative.picker_path = std.unicode.utf8ToUtf16LeStringLiteral("C:\\测试 新目录\\ZenlessZoneZeroBeta.exe");
    try settings.chooseExecutable(std.testing.allocator, true);
    try std.testing.expectEqualStrings("C:\\测试 新目录\\Eous.exe", std.mem.sliceTo(&settings.launcher_path, 0));
    TestNative.picker_path = std.unicode.utf8ToUtf16LeStringLiteral("C:\\another\\Eous.exe");
    try std.testing.expectError(error.InvalidGameExecutableName, settings.chooseExecutable(std.testing.allocator, true));
    try std.testing.expectEqualStrings("C:\\测试 新目录\\Eous.exe", std.mem.sliceTo(&settings.launcher_path, 0));
    try settings.chooseExecutable(std.testing.allocator, false);
    try std.testing.expectEqualStrings("C:\\another\\Eous.exe", std.mem.sliceTo(&settings.launcher_path, 0));
    try std.testing.expectEqualStrings("C:\\existing\\Eous.exe", settings.saved.launcher_path);
}

test "failed settings save preserves active launcher, host path and draft" {
    TestProcesses.result = null;
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "pyrois-ui.zon", .data = "broken preferences" });
    const path = try tmp.dir.realPathFileAlloc(io, "pyrois-ui.zon", allocator);
    defer allocator.free(path);
    var settings: Settings = .{ .path = path };
    defer if (settings.document) |*document| document.deinit();
    settings.cancel();
    settings.draft.language = .en;
    const candidate = "C:\\new game\\Eous.exe";
    @memcpy(settings.launcher_path[0..candidate.len], candidate);
    settings.launcher_path[candidate.len] = 0;
    var launcher: Launcher = .{};
    defer launcher.deinit(allocator);
    try launcher.setPath(allocator, "C:\\old game\\Eous.exe");
    launcher.client_state = .stopped;
    launcher.launcher_state = .stopped;
    var host: core.Host = .{ .allocator = allocator, .io = io, .config_path = "C:\\config\\phaethon.zon" };
    const old_path = host.config_path;
    try std.testing.expectError(error.ParseZon, settings.saveChecked(&host, &launcher, false, TestProcesses.requireStopped));
    try std.testing.expectEqualStrings("C:\\old game\\Eous.exe", launcher.path.?);
    try std.testing.expectEqual(old_path.ptr, host.config_path.ptr);
    try std.testing.expectEqual(i18n.Language.auto, settings.saved.language);
    try std.testing.expectEqual(i18n.Language.en, settings.draft.language);
    try std.testing.expect(settings.dirty());
    try std.testing.expect(!host.auto_backup.load(.acquire));
    const unchanged = try tmp.dir.readFileAlloc(io, "pyrois-ui.zon", allocator, .limited(1024));
    defer allocator.free(unchanged);
    try std.testing.expectEqualStrings("broken preferences", unchanged);
    try tmp.dir.writeFile(io, .{ .sub_path = "pyrois-ui.zon", .data = ".{}" });
    try settings.saveChecked(&host, &launcher, false, TestProcesses.requireStopped);
    defer {
        i18n.current = .zh_cn;
    }
    try std.testing.expectEqualStrings(candidate, launcher.path.?);
    try std.testing.expectEqual(i18n.Language.en, settings.saved.language);
    try std.testing.expect(!settings.dirty());
    try std.testing.expect(host.auto_backup.load(.acquire));
    try std.testing.expectEqual(old_path.ptr, host.config_path.ptr);
    try std.testing.expect(settings.saved.launcher_path.ptr != launcher.path.?.ptr);
    try std.testing.expectEqual(Launcher.ClientState.unknown, launcher.client_state);
    try std.testing.expectEqual(0, launcher.last_scan);
    var reloaded = try prefs.load(allocator, io, path);
    defer reloaded.deinit();
    try std.testing.expectEqualStrings(candidate, reloaded.value.launcher_path);
}

test "first-run choice persists only the chosen game path after a successful save" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const filename = "pyrois-ui.zon";
    const original: prefs.Values = .{ .config_path = "C:\\test-dir\\saved.zon", .theme = .dark, .language = .en, .auto_backup = false };
    const directory = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(directory);
    const path = try std.fs.path.join(a, &.{ directory, filename });
    defer a.free(path);
    try prefs.save(a, io, path, original);
    var settings: Settings = .{ .path = path };
    settings.loadPreferences(a, io);
    defer if (settings.document) |*document| document.deinit();
    try std.testing.expect(settings.wizard);
    settings.draft.language = .zh_cn;
    var launcher: Launcher = .{};
    defer launcher.deinit(a);
    var host: core.Host = .{ .allocator = a, .io = io, .config_path = "C:\\test-dir\\temporary.zon" };
    defer {
        TestNative.picker_result = 1223;
        TestNative.picker_path = &.{};
    }

    for ([_]u32{ 1223, 5 }) |code| {
        TestNative.picker_result = code;
        try settings.finishFirstRun(&host, &launcher, true);
        try std.testing.expect(settings.wizard and launcher.path == null);
        try std.testing.expectEqualDeep(original, settings.saved);
    }
    TestNative.picker_result = 0;
    TestNative.picker_path = std.unicode.utf8ToUtf16LeStringLiteral("C:\\测试 游戏\\ZenlessZoneZeroBeta.exe");
    try tmp.dir.writeFile(io, .{ .sub_path = filename, .data = "broken" });
    try std.testing.expectError(error.ParseZon, settings.finishFirstRun(&host, &launcher, true));
    try std.testing.expect(settings.wizard and launcher.path == null);
    try std.testing.expectEqual(0, settings.launcher_path[0]);
    try std.testing.expectEqualDeep(original, settings.saved);
    const unchanged = try tmp.dir.readFileAlloc(io, filename, a, .limited(1024));
    defer a.free(unchanged);
    try std.testing.expectEqualStrings("broken", unchanged);

    try tmp.dir.deleteFile(io, filename);
    try settings.finishFirstRun(&host, &launcher, true);
    try std.testing.expect(!settings.wizard);
    try std.testing.expectEqualStrings("C:\\测试 游戏\\Eous.exe", launcher.path.?);
    try std.testing.expectEqualStrings(launcher.path.?, std.mem.sliceTo(&settings.launcher_path, 0));
    try std.testing.expectEqual(i18n.Language.zh_cn, settings.draft.language);
    var reloaded = try prefs.load(a, io, path);
    defer reloaded.deinit();
    var expected = original;
    expected.launcher_path = launcher.path.?;
    expected.wizard_completed = true;
    try std.testing.expectEqualDeep(expected, reloaded.value);
}

test "appearance immediately persists independently of path and backup drafts" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    const original_language = i18n.current;
    defer i18n.current = original_language;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "ui.zon", .data = ".{}" });
    const path = try tmp.dir.realPathFileAlloc(io, "ui.zon", a);
    defer a.free(path);
    var host: core.Host = .{ .allocator = a, .io = io, .config_path = "unused" };
    var settings: Settings = .{ .path = path };
    settings.loadPreferences(a, io);
    defer settings.document.?.deinit();
    settings.draft.auto_backup = false;
    try selectGameExecutable(&settings.launcher_path, a, "C:\\pending\\ZenlessZoneZeroBeta.exe");
    try settings.saveAppearance(&host, .dark, .en);
    try std.testing.expectEqual(i18n.Language.en, i18n.current);
    var disk = try prefs.load(a, io, path);
    defer disk.deinit();
    try std.testing.expectEqualDeep(prefs.Values{ .theme = .dark, .language = .en }, disk.value);
    try std.testing.expectEqualDeep(disk.value, settings.saved);
    try std.testing.expectEqualDeep(settings.saved, settings.document.?.value);
    try std.testing.expect(settings.dirty() and !settings.draft.auto_backup);
    try std.testing.expectEqualStrings("C:\\pending\\Eous.exe", std.mem.sliceTo(&settings.launcher_path, 0));
    try tmp.dir.writeFile(io, .{ .sub_path = "ui.zon", .data = "broken" });
    try std.testing.expectError(error.ParseZon, settings.saveAppearance(&host, .light, .zh_cn));
    try std.testing.expectEqualDeep(disk.value, settings.saved);
    try std.testing.expectEqual(i18n.Language.en, i18n.current);
    settings.cancel();
    try std.testing.expectEqualDeep(settings.saved, settings.draft);
}

test "launch toggle saves only its own field and preserves a pending settings draft" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "ui.zon", .data = ".{ .theme = .dark }" });
    const path = try tmp.dir.realPathFileAlloc(io, "ui.zon", a);
    defer a.free(path);
    var host: core.Host = .{ .allocator = a, .io = io, .config_path = "unused" };
    var settings: Settings = .{ .path = path };
    settings.loadPreferences(a, io);
    defer settings.document.?.deinit();
    settings.draft.theme = .light;
    try selectGameExecutable(&settings.launcher_path, a, "C:\\pending\\ZenlessZoneZeroBeta.exe");
    try settings.setLaunchWithService(&host, true);
    try std.testing.expect(settings.saved.launch_with_service and settings.draft.launch_with_service);
    try std.testing.expect(settings.dirty());
    try std.testing.expectEqualStrings("C:\\pending\\Eous.exe", std.mem.sliceTo(&settings.launcher_path, 0));
    var disk = try prefs.load(a, io, path);
    defer disk.deinit();
    try std.testing.expectEqualDeep(prefs.Values{ .launch_with_service = true, .theme = .dark }, disk.value);
    try tmp.dir.writeFile(io, .{ .sub_path = "ui.zon", .data = "broken" });
    try std.testing.expectError(error.ParseZon, settings.setLaunchWithService(&host, false));
    try std.testing.expect(settings.saved.launch_with_service and settings.draft.launch_with_service);
    settings.resetDefaults();
    try std.testing.expect(settings.draft.launch_with_service);
    try std.testing.expectEqual(0, settings.launcher_path[0]);
    try std.testing.expectEqual(prefs.Theme.dark, settings.saved.theme);
}

test "first run can be skipped once without a game or server configuration" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const directory = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(directory);
    const path = try std.fs.path.join(a, &.{ directory, "ui.zon" });
    defer a.free(path);
    var settings: Settings = .{ .path = path };
    settings.loadPreferences(a, io);
    defer if (settings.document) |*document| document.deinit();
    try std.testing.expect(settings.wizard);
    var host: core.Host = .{ .allocator = a, .io = io, .config_path = "missing-config.zon" };
    var launcher: Launcher = .{};
    try settings.finishFirstRun(&host, &launcher, false);
    try std.testing.expect(!settings.wizard and launcher.path == null);
    var reopened: Settings = .{ .path = path };
    reopened.loadPreferences(a, io);
    defer if (reopened.document) |*document| document.deinit();
    try std.testing.expect(!reopened.wizard);
    try std.testing.expectEqualDeep(prefs.Values{ .wizard_completed = true }, reopened.saved);

    // Older settings with a launcher already selected do not need the prompt.
    try prefs.save(a, io, path, .{ .launcher_path = "C:\\existing\\Eous.exe" });
    var legacy: Settings = .{ .path = path };
    legacy.loadPreferences(a, io);
    defer if (legacy.document) |*document| document.deinit();
    try std.testing.expect(!legacy.wizard);
}

test "launcher replacement rechecks external processes and preserves preferences on failure" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const original = ".{ .language = .zh_cn }";
    try tmp.dir.writeFile(io, .{ .sub_path = "pyrois-ui.zon", .data = original });
    const path = try tmp.dir.realPathFileAlloc(io, "pyrois-ui.zon", a);
    defer a.free(path);
    var settings: Settings = .{ .path = path, .saved = .{ .language = .zh_cn } };
    defer if (settings.document) |*document| document.deinit();
    settings.cancel();
    const replacement = "C:\\new test\\Eous.exe";
    try selectGameExecutable(&settings.launcher_path, a, "C:\\new test\\ZenlessZoneZeroBeta.exe");
    settings.draft.language = .en;
    var launcher: Launcher = .{};
    defer launcher.deinit(a);
    try launcher.setPath(a, "C:\\old test\\Eous.exe");
    // A frame scanned the game as stopped, then an external Eous was started.
    // The action must still invoke the fresh game+Eous check before any write.
    launcher.client_state = .stopped;
    launcher.launcher_state = .stopped;
    const old_path = launcher.path.?;
    var host: core.Host = .{ .allocator = a, .io = io, .config_path = "C:\\test-dir\\phaethon.zon" };
    TestProcesses.calls = 0;
    defer TestProcesses.result = null;
    for ([_]anyerror{ error.ClientRunning, error.ClientStateUnknown }, 0..) |err, index| {
        TestProcesses.result = err;
        try std.testing.expectError(err, settings.saveChecked(&host, &launcher, false, TestProcesses.requireStopped));
        try std.testing.expectEqual(index + 1, TestProcesses.calls);
        try std.testing.expectEqualStrings("C:\\old test", std.mem.sliceTo(&TestProcesses.directory, 0));
        try std.testing.expectEqual(old_path.ptr, launcher.path.?.ptr);
        try std.testing.expectEqual(Launcher.ClientState.stopped, launcher.client_state);
        try std.testing.expectEqual(i18n.Language.zh_cn, settings.saved.language);
        try std.testing.expectEqual(i18n.Language.en, settings.draft.language);
        try std.testing.expect(settings.document == null);
        const disk = try tmp.dir.readFileAlloc(io, "pyrois-ui.zon", a, .limited(1024));
        defer a.free(disk);
        try std.testing.expectEqualStrings(original, disk);
    }

    // With no old installation, first-run setup has nothing to check or free.
    try launcher.setPath(a, "");
    const previous_calls = TestProcesses.calls;
    try settings.saveChecked(&host, &launcher, false, TestProcesses.requireStopped);
    defer i18n.current = .zh_cn;
    try std.testing.expectEqual(previous_calls, TestProcesses.calls);
    try std.testing.expectEqualStrings(replacement, launcher.path.?);
    try std.testing.expectEqual(Launcher.ClientState.unknown, launcher.client_state);
}
