const std = @import("std");
const game_mod = @import("game");
const gui = @import("native.zig");
const prefs = @import("preferences.zig");
const i18n = @import("i18n.zig");
const tr = i18n.tr;
const core = @import("phaethon");
const Launcher = @import("client_launcher.zig");
const client_process = @import("client_process");
const setup = @import("setup.zig");
const Settings = @This();

pub const Subpage = enum {
    game_assets,
    preferences_backup,

    pub fn label(sub: Subpage) [:0]const u8 {
        return switch (sub) {
            .game_assets => tr("游戏与资源", "Game & Assets"),
            .preferences_backup => tr("偏好与备份", "Preferences & Backups"),
        };
    }
};

path: []const u8,
subpage: Subpage = .game_assets,
setup_popup_requested: bool = false,
document: ?prefs.Document = null,
saved: prefs.Values = .{},
draft: prefs.Values = .{},
launcher_path: [32768:0]u8 = @splat(0),
message: [1024:0]u8 = @splat(0),
message_en: [1024:0]u8 = @splat(0),
result_revision: u64 = 0,
result_ok: bool = false,
training_message: [512:0]u8 = @splat(0),
training_message_en: [512:0]u8 = @splat(0),
training_result_revision: u64 = 0,
training_result_ok: bool = false,
load_error: ?anyerror = null,
wizard: bool = false,
saved_client_check: setup.ClientStatus = .{},
saved_checked_path_hash: u64 = 0,
client_check: setup.ClientStatus = .{},
checked_path_hash: u64 = 0,
client_check_seq: u32 = 0,
server_loaded: bool = false,
server_audio_overlay_mode: core.Profile.AudioOverlayMode = .off,
server_audio_overlay_explicit: bool = false,
server_legacy_audio_3_3_fallback: bool = false,
server_hotfix_path: ?[]u8 = null,
server_hotfix_path_explicit: bool = false,
hotfix_summary: core.Hotfix.Summary = .{},
hotfix_load_error: ?anyerror = null,
hotfix_fetch_task: ?std.Io.Future(void) = null,
hotfix_fetch_done: std.atomic.Value(bool) = .init(false),
hotfix_fetch_cancel: core.Hotfix.CancelControl = .{},
hotfix_fetch_io: ?std.Io = null,
hotfix_fetch_allocator: ?std.mem.Allocator = null,
hotfix_fetch_wake: ?*const fn () void = null,
hotfix_fetch_baseline: core.Hotfix.RevisionBaseline = .builtin,
hotfix_fetch_result: ?core.Hotfix.UpdateCheckResult = null,
hotfix_available_doc: ?core.Hotfix.Document = null,
server_training_saved: game_mod.Training.TrainingOverride = .none,
server_training_draft: game_mod.Training.TrainingOverride = .none,
server_pending_training_token: ?u64 = null,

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
    if (self.hotfix_fetch_task) |*task| {
        self.hotfix_fetch_cancel.cancel();
        task.await(self.hotfix_fetch_io.?);
    }
    if (self.hotfix_fetch_result) |*res| res.deinit();
    if (self.hotfix_available_doc) |*doc| doc.deinit();
    if (self.server_hotfix_path) |hp| allocator.free(hp);
    if (self.document) |*document| document.deinit();
    allocator.free(self.path);
}

pub fn cancelHotfixCheck(self: *Settings) void {
    if (self.hotfix_fetch_task != null) {
        self.hotfix_fetch_cancel.cancel();
    }
}

pub fn hotfixBusy(self: *const Settings) bool {
    return self.hotfix_fetch_task != null;
}

pub fn trainingPending(self: *const Settings) bool {
    return self.server_pending_training_token != null;
}

pub fn busy(self: *const Settings) bool {
    return self.hotfix_fetch_task != null or self.server_pending_training_token != null;
}

pub fn poll(self: *Settings, host: *core.Host, snapshot: core.Snapshot) void {
    self.pollTrainingOverride(snapshot);
    if (self.hotfix_fetch_task == null or !self.hotfix_fetch_done.load(.acquire)) return;
    self.hotfix_fetch_task.?.await(host.io);
    self.hotfix_fetch_task = null;
    var check = self.hotfix_fetch_result orelse return;
    self.hotfix_fetch_result = null;

    if (check.manifest) |doc| {
        check.manifest = null;
        self.receiveCheckedHotfix(host, doc);
        return;
    }

    if (check.manifest_err) |failure| if (failure == error.Cancelled) return;

    if (check.manifest_http_status) |code| {
        if (code == 404) {
            self.setMessage(.{ "在线热更清单暂未发布（HTTP 404），请稍后再试。", "Online hotfix manifest is not published yet (HTTP 404). Please try again later." }, .{});
        } else {
            self.setMessage(.{ "检查热更失败：远端返回状态码 {d}。", "Hotfix check failed: remote returned HTTP {d}." }, .{code});
        }
    } else if (check.manifest_err) |failure| {
        self.setMessage(.{ "检查热更失败（{t}），请检查网络连接。", "Hotfix check failed ({t}). Check your network connection." }, .{failure});
    } else {
        self.setMessage(.{ "检查热更失败，请稍后重试。", "Hotfix check failed. Please try again later." }, .{});
    }
}

fn pollTrainingOverride(self: *Settings, snapshot: core.Snapshot) void {
    if (self.server_pending_training_token) |token| {
        if (!snapshot.admin_pending and snapshot.admin_token >= token) {
            self.server_pending_training_token = null;
            if (snapshot.admin_token == token) {
                self.server_training_saved = snapshot.training_override;
                self.server_training_draft = snapshot.training_override;
                if (snapshot.admin_ok) {
                    self.setTrainingResult(true, .{
                        "VR 训练覆写已更新，下次进入 VR 训练生效。",
                        "VR training override updated; takes effect on next VR training entry.",
                    }, .{});
                } else {
                    const raw = std.mem.sliceTo(&snapshot.admin_result, 0);
                    self.setTrainingRawResult(false, raw, raw);
                }
            }
        }
    }
    if (snapshot.state == .running and self.server_pending_training_token == null and !std.meta.eql(self.server_training_saved, snapshot.training_override)) {
        const unchanged = std.meta.eql(self.server_training_draft, self.server_training_saved);
        self.server_training_saved = snapshot.training_override;
        if (unchanged) self.server_training_draft = snapshot.training_override;
    }
}

fn receiveCheckedHotfix(self: *Settings, host: *core.Host, doc: core.Hotfix.Document) void {
    if (!doc.data.versionMatches()) {
        var owned_doc = doc;
        defer owned_doc.deinit();
        self.clearAvailableHotfix();
        self.setMessage(.{
            "在线热更面向 {s}，与当前游戏版本不匹配，已忽略。",
            "Online hotfix targets {s} and does not match the current game version; ignored.",
        }, .{owned_doc.data.client_version});
        return;
    }
    var current_eff: core.Hotfix.Effective = if (self.server_hotfix_path) |hp|
        core.Hotfix.resolveEffective(host.allocator, host.io, hp, self.server_hotfix_path_explicit) catch .{}
    else
        .{};
    defer current_eff.deinit();
    const current_ov = core.Profile.resolveAudioOverlay(self.server_audio_overlay_mode, current_eff.custom_overlay);
    const current_baseline = core.Hotfix.RevisionBaseline.fromCdn(
        current_eff.cdn,
        if (self.server_audio_overlay_mode == .latest) current_ov else null,
    );
    if (core.Hotfix.detectDowngrade(doc.data, current_baseline, true)) |dg| {
        var owned_doc = doc;
        defer owned_doc.deinit();
        self.clearAvailableHotfix();
        var zh_buf: [256]u8 = undefined;
        var en_buf: [256]u8 = undefined;
        const zh = i18n.bufPrintTruncate(&zh_buf, "在线镜像返回的{s}（{s}）旧于当前配置（{d}），已忽略。", .{ dg.field.chinese(), dg.candidate, dg.baseline });
        const en = i18n.bufPrintTruncate(&en_buf, "Online mirror returned an older {s} ({s}) than current ({d}); ignored.", .{ dg.field.english(), dg.candidate, dg.baseline });
        self.setRawResult(false, zh, en);
        return;
    }
    const cdn_changed = core.Hotfix.dataChangesCdn(doc.data, current_eff.cdn);
    const audio_changed = self.server_audio_overlay_mode == .latest and core.Hotfix.overlayChanges(doc.data.audio_overlay, current_ov);
    if (!cdn_changed and !audio_changed) {
        var owned_doc = doc;
        defer owned_doc.deinit();
        self.clearAvailableHotfix();
        self.setResult(true, .{
            "当前已是最新游戏资源（{s}），无需更新。",
            "Already on the latest game resources ({s}); no update needed.",
        }, .{std.mem.sliceTo(&self.hotfix_summary.res_revision, 0)});
        return;
    }
    self.setAvailableHotfix(doc);
    self.setResult(true, .{
        "发现新资源版本 {s}，点击「一键更新」即可应用。",
        "New resource revision {s} is available; click Update now to apply.",
    }, .{self.hotfix_available_doc.?.data.game_res.res_revision});
}

fn setAvailableHotfix(self: *Settings, doc: core.Hotfix.Document) void {
    if (self.hotfix_available_doc) |*prev| prev.deinit();
    self.hotfix_available_doc = doc;
}

fn clearAvailableHotfix(self: *Settings) void {
    if (self.hotfix_available_doc) |*prev| prev.deinit();
    self.hotfix_available_doc = null;
}

pub fn setMessage(self: *Settings, comptime translations: struct { []const u8, []const u8 }, args: anytype) void {
    self.setResult(false, translations, args);
}

fn setResult(self: *Settings, ok: bool, comptime translations: struct { []const u8, []const u8 }, args: anytype) void {
    _ = std.fmt.bufPrintSentinel(&self.message, translations[0], args, 0) catch {
        _ = i18n.copyTruncate(&self.message, "设置结果过长，请查看设置页。");
    };
    _ = std.fmt.bufPrintSentinel(&self.message_en, translations[1], args, 0) catch {
        _ = i18n.copyTruncate(&self.message_en, "Settings result is too long; see Settings for details.");
    };
    self.result_ok = ok;
    self.result_revision += 1;
}

fn setRawResult(self: *Settings, ok: bool, zh: []const u8, en: []const u8) void {
    _ = i18n.copyTruncate(&self.message, zh);
    _ = i18n.copyTruncate(&self.message_en, en);
    self.result_ok = ok;
    self.result_revision += 1;
}

fn setTrainingMessage(self: *Settings, comptime translations: struct { []const u8, []const u8 }, args: anytype) void {
    self.setTrainingResult(false, translations, args);
}

fn setTrainingResult(self: *Settings, ok: bool, comptime translations: struct { []const u8, []const u8 }, args: anytype) void {
    _ = std.fmt.bufPrintSentinel(&self.training_message, translations[0], args, 0) catch {
        _ = i18n.copyTruncate(&self.training_message, "VR 训练覆写结果过长。");
    };
    _ = std.fmt.bufPrintSentinel(&self.training_message_en, translations[1], args, 0) catch {
        _ = i18n.copyTruncate(&self.training_message_en, "VR training override result is too long.");
    };
    self.training_result_ok = ok;
    self.training_result_revision += 1;
}

fn setTrainingRawResult(self: *Settings, ok: bool, zh: []const u8, en: []const u8) void {
    _ = i18n.copyTruncate(&self.training_message, zh);
    _ = i18n.copyTruncate(&self.training_message_en, en);
    self.training_result_ok = ok;
    self.training_result_revision += 1;
}

pub fn trainingMessageText(self: *const Settings) [:0]const u8 {
    return std.mem.sliceTo(if (i18n.current == .en) &self.training_message_en else &self.training_message, 0);
}

pub fn refreshClientCheck(self: *Settings, allocator: std.mem.Allocator, io: std.Io, path: []const u8) void {
    const status = setup.inspectClientDir(allocator, io, path);
    const hash = std.hash.Wyhash.hash(0, path);
    self.saved_client_check = status;
    self.saved_checked_path_hash = hash;
    if (std.mem.eql(u8, std.mem.sliceTo(&self.launcher_path, 0), path)) {
        self.client_check = status;
        self.checked_path_hash = hash;
    }
}

fn refreshDraftClientCheck(self: *Settings, allocator: std.mem.Allocator, io: std.Io, path: []const u8) void {
    const status = setup.inspectClientDir(allocator, io, path);
    const hash = std.hash.Wyhash.hash(0, path);
    self.client_check = status;
    self.checked_path_hash = hash;
    if (std.mem.eql(u8, path, self.saved.launcher_path)) {
        self.saved_client_check = status;
        self.saved_checked_path_hash = hash;
    }
}

fn activeSavedClientCheck(self: *const Settings) ?setup.ClientStatus {
    if (self.saved.launcher_path.len == 0) return null;
    if (std.hash.Wyhash.hash(0, self.saved.launcher_path) != self.saved_checked_path_hash) return null;
    if (!self.saved_client_check.configured or !self.saved_client_check.dir_exists) return null;
    return self.saved_client_check;
}

pub fn messageText(self: *const Settings) [:0]const u8 {
    return std.mem.sliceTo(if (i18n.current == .en) &self.message_en else &self.message, 0);
}

fn applyAppearance(self: *Settings) void {
    i18n.current = i18n.resolve(self.saved.language, gui.pyrois_gui_system_chinese());
    gui.pyrois_gui_set_language(i18n.current == .en);
    gui.pyrois_gui_set_theme(self.saved.theme == .light);
    gui.pyrois_gui_set_reduced_motion(self.saved.reduced_motion);
}

pub fn dirty(self: *const Settings) bool {
    return self.saved.theme != self.draft.theme or self.saved.language != self.draft.language or
        self.saved.auto_backup != self.draft.auto_backup or self.saved.launch_with_service != self.draft.launch_with_service or
        self.saved.reduced_motion != self.draft.reduced_motion or
        !std.mem.eql(u8, self.saved.launcher_path, std.mem.sliceTo(&self.launcher_path, 0));
}

pub fn cancel(self: *Settings) void {
    self.draft = self.saved;
    @memcpy(self.launcher_path[0..self.saved.launcher_path.len], self.saved.launcher_path);
    self.launcher_path[self.saved.launcher_path.len] = 0;
    self.client_check = self.saved_client_check;
    self.checked_path_hash = self.saved_checked_path_hash;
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
    if (value.launcher_path.len != 0 and !self.saved_client_check.ready()) {
        self.reportClientCheckSaved("桌面设置已保存，但", "Preferences saved; ");
    } else {
        self.setResult(true, .{ "桌面设置已保存。", "Desktop preferences saved." }, .{});
    }
}

fn reportClientCheckSaved(self: *Settings, prefix_zh: []const u8, prefix_en: []const u8) void {
    var issue_zh_buf: [256]u8 = undefined;
    var issue_en_buf: [256]u8 = undefined;
    const issue_zh = self.saved_client_check.formatIssue(&issue_zh_buf, false);
    const issue_en = self.saved_client_check.formatIssue(&issue_en_buf, true);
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

pub fn setBattleMonitor(self: *Settings, host: *core.Host, enabled: bool, include_vr: bool) !void {
    var value = self.saved;
    value.battle_monitor_enabled = enabled;
    value.battle_monitor_vr = include_vr;
    try prefs.save(host.allocator, host.io, self.path, value);
    self.saved.battle_monitor_enabled = enabled;
    self.saved.battle_monitor_vr = include_vr;
    self.draft.battle_monitor_enabled = enabled;
    self.draft.battle_monitor_vr = include_vr;
    if (self.document) |*document| {
        document.value.battle_monitor_enabled = enabled;
        document.value.battle_monitor_vr = include_vr;
    }
    host.setBattleMonitor(.{
        .enabled = enabled,
        .filter_test_stages = true,
        .include_vr = include_vr,
        .auto_save_reports = enabled,
    });
}

fn saveAppearance(self: *Settings, host: *core.Host, theme: prefs.Theme, language: i18n.Language, reduced_motion: bool) !void {
    if (theme == self.saved.theme and language == self.saved.language and reduced_motion == self.saved.reduced_motion) return;
    var value = self.saved;
    value.theme = theme;
    value.language = language;
    value.reduced_motion = reduced_motion;
    try prefs.save(host.allocator, host.io, self.path, value);
    self.saved = value;
    self.draft.theme = theme;
    self.draft.language = language;
    self.draft.reduced_motion = reduced_motion;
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
    const path = try std.unicode.utf16LeToUtf8Alloc(allocator, std.mem.sliceTo(wide, 0));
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

fn drawGameSection(self: *Settings, host: *core.Host, launcher: *Launcher, max_w: f32) void {
    const locked = launcher.path != null and launcher.modificationBlocked();
    const locked_reason: ?[*:0]const u8 = if (locked) tr("请先退出游戏与启动器，再更换路径", "Exit the game and launcher before changing the path") else null;

    const card_open = gui.pyrois_gui_v9_begin_hairline_card("settings_game_card", false, 20, 16, max_w, 0);
    defer gui.pyrois_gui_v9_end_hairline_card();
    if (!card_open) return;

    const inner_w = @max(gui.pyrois_gui_v9_px(240), gui.pyrois_gui_v9_avail_width());
    gui.pyrois_gui_v9_section_label(tr("游戏启动器与补丁", "Game launcher & patch"));
    gui.pyrois_gui_v9_same_line_gap(10);
    gui.pyrois_gui_v9_muted_text_vc(tr("Eous.exe", "Eous.exe"), 24);
    gui.pyrois_gui_v9_vgap(4);

    const gap_px = gui.pyrois_gui_v9_px(8);
    const browse_label = tr("浏览###settings-browse-eous", "Browse###settings-browse-eous");
    const setup_label = tr("首次配置###settings-open-setup", "First-time Setup###settings-open-setup");
    const browse_w = gui.pyrois_gui_v9_measure_button_w(browse_label, 80, 34);
    const setup_w = gui.pyrois_gui_v9_measure_button_w(setup_label, 102, 34);
    const path_w = @max(gui.pyrois_gui_v9_px(120), inner_w - browse_w - setup_w - gap_px * 2);

    const current_path = std.mem.sliceTo(&self.launcher_path, 0);
    const display_path: [*:0]const u8 = if (current_path.len == 0) tr("尚未选择 Eous.exe", "Eous.exe not selected") else current_path.ptr;
    _ = gui.pyrois_gui_v9_elided_text_sized_vc(display_path, path_w, 34, 15.5, false, current_path.len == 0, .middle_path);
    gui.pyrois_gui_same_line();
    gui.pyrois_gui_v9_align_right_in_px(inner_w, browse_w + gap_px + setup_w);
    if (gui.pyrois_gui_v9_button("settings_browse", browse_label, if (locked) .disabled else .secondary, 80, 34, locked_reason)) {
        if (self.pickExecutable(host.allocator, false, &self.launcher_path)) |picked| {
            if (picked) self.refreshDraftClientCheck(host.allocator, host.io, std.mem.sliceTo(&self.launcher_path, 0));
        } else |err| self.setMessage(.{ "选择启动器失败（{t}）。", "Cannot select launcher ({t})." }, .{err});
    }
    gui.pyrois_gui_v9_same_line_gap(8);
    if (gui.pyrois_gui_v9_button("settings_setup", setup_label, if (locked) .disabled else .secondary, 102, 34, locked_reason)) {
        self.setup_popup_requested = true;
    }

    if (locked) {
        gui.pyrois_gui_v9_muted_text(tr("游戏或启动器运行中，退出后可更换路径或更新补丁。", "Exit the game and launcher to change the path or update the patch."));
    }

    if (self.launcher_path[0] != 0 and std.hash.Wyhash.hash(0, current_path) == self.checked_path_hash) {
        if (self.client_check.ready()) {
            gui.pyrois_gui_v9_status_dot_text(tr("已检测到 Eous.exe 与 Corona.dll（运行参数已内置）。", "Detected Eous.exe and Corona.dll (runtime parameters built in)."), .active, true);
        } else {
            var issue_buf: [256]u8 = undefined;
            var line_buf: [320]u8 = undefined;
            const issue = self.client_check.formatIssue(&issue_buf, i18n.current == .en);
            const line = i18n.bufPrintTruncateZ(&line_buf, "{s}{s}", .{ tr("目录检查：", "Folder check: "), issue });
            const severity: gui.V9BadgeKind = if (self.client_check.patch_mismatch or !self.client_check.dir_exists) .err else .warn;
            const open_alert = gui.pyrois_gui_v9_begin_alert_well("settings_client_alert", severity);
            defer gui.pyrois_gui_v9_end_alert_well();
            if (open_alert) {
                gui.pyrois_gui_text_wrapped(line.ptr, line.len);
                if (self.client_check.canInstallPatch()) {
                    gui.pyrois_gui_v9_vgap(8);
                    const patch_btn_label = if (self.client_check.patch_outdated and self.client_check.eous_exe and self.client_check.corona_dll and !self.client_check.patch_mismatch)
                        tr("更新补丁到游戏目录", "Update patch in game folder")
                    else
                        tr("安装补丁到游戏目录", "Install patch to game folder");
                    if (gui.pyrois_gui_v9_button("settings_install_patch", patch_btn_label, if (locked) .disabled else .primary, 156, 32, locked_reason)) {
                        self.installPatchToDraft(host, current_path);
                    }
                }
            }
        }
    }
}

fn drawSetupPopupModal(self: *Settings, host: *core.Host, launcher: *Launcher) void {
    const setup_title = tr("首次配置###settings_game_setup", "First-time Setup###settings_game_setup");
    if (self.setup_popup_requested) {
        self.setup_popup_requested = false;
        gui.pyrois_gui_open_popup(setup_title);
    }
    if (!gui.pyrois_gui_begin_popup(setup_title)) return;
    defer gui.pyrois_gui_end_popup();
    const locked = launcher.path != null and launcher.modificationBlocked();
    const locked_reason: ?[*:0]const u8 = if (locked) tr("请先退出游戏与启动器，再更换路径", "Exit the game and launcher before changing the path") else null;
    gui.pyrois_gui_text(tr("选择 ZenlessZoneZeroBeta.exe 以定位游戏目录。", "Select ZenlessZoneZeroBeta.exe to locate the game folder."));
    gui.pyrois_gui_v9_vgap(4);
    gui.pyrois_gui_v9_hairline(true);
    gui.pyrois_gui_v9_vgap(4);
    const cancel_lbl = tr("取消", "Cancel");
    const pick_lbl = tr("选择游戏程序…", "Choose game...");
    gui.pyrois_gui_v9_align_right_px(gui.pyrois_gui_v9_measure_button_w(cancel_lbl, 80, 32) + gui.pyrois_gui_v9_px(8) + gui.pyrois_gui_v9_measure_button_w(pick_lbl, 126, 32), 0);
    if (gui.pyrois_gui_v9_button("setup_modal_cancel", cancel_lbl, .secondary, 80, 32, null)) {
        gui.pyrois_gui_close_popup();
    }
    gui.pyrois_gui_v9_same_line_gap(8);
    if (gui.pyrois_gui_v9_button("setup_modal_pick", pick_lbl, if (locked) .disabled else .primary, 126, 32, locked_reason)) {
        if (self.pickExecutable(host.allocator, true, &self.launcher_path)) |picked| {
            if (picked) {
                self.refreshDraftClientCheck(host.allocator, host.io, std.mem.sliceTo(&self.launcher_path, 0));
                gui.pyrois_gui_close_popup();
            }
        } else |err| self.setMessage(.{ "选择游戏程序失败（{t}）。", "Cannot select game executable ({t})." }, .{err});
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
    self.refreshDraftClientCheck(host.allocator, host.io, current_path);
    self.client_check_seq +%= 1;
    self.setResult(true, .{ "已将 Eous.exe 和 Corona.dll 安装到游戏目录。", "Installed Eous.exe and Corona.dll to the game folder." }, .{});
}

fn syncServerState(self: *Settings, host: *core.Host, snapshot: core.Snapshot) void {
    self.pollTrainingOverride(snapshot);
    self.ensureServerLoaded(host);
}

pub fn ensureServerConfigLoaded(self: *Settings, host: *core.Host) void {
    self.ensureServerLoaded(host);
}

pub fn applyTrainingOverride(self: *Settings, host: *core.Host, snapshot: core.Snapshot) void {
    const stopped = host.done.load(.acquire);
    const unchanged = std.meta.eql(self.server_training_draft, self.server_training_saved);
    const can_apply = !unchanged and self.server_pending_training_token == null and
        ((snapshot.state == .running and !snapshot.admin_pending) or (snapshot.state != .running and stopped));
    if (!can_apply) return;
    if (snapshot.state == .running) {
        const token = host.submitTrainingOverride(self.server_training_draft) catch |err| {
            self.setTrainingMessage(.{ "提交训练覆写失败（{t}）。", "Could not submit training override ({t})." }, .{err});
            return;
        };
        self.server_pending_training_token = token;
    } else {
        self.saveServerConfig(host, .{ .training_override = self.server_training_draft }) catch |err| {
            self.setTrainingMessage(.{ "保存训练覆写失败（{t}）。请检查 phaethon.zon。", "Could not save training override ({t}). Check phaethon.zon." }, .{err});
            return;
        };
        self.setTrainingResult(true, .{ "VR 训练覆写已保存，下次启动服务后生效。", "VR training override saved; applies on next server start." }, .{});
    }
}

fn ensureServerLoaded(self: *Settings, host: *core.Host) void {
    if (self.server_loaded) return;
    self.server_loaded = true;
    var doc: ?core.Config.Document = core.Config.readDocument(host.allocator, host.io, host.config_path) catch |err| switch (err) {
        error.FileNotFound => null,
        else => blk: {
            self.setMessage(.{ "无法读取服务器配置（{t}）。", "Cannot read server configuration ({t})." }, .{err});
            break :blk null;
        },
    };
    var configured_hotfix_path: ?[]const u8 = null;
    if (doc) |*d| {
        defer d.deinit();
        self.server_audio_overlay_mode = d.paths.audio_overlay_mode;
        self.server_audio_overlay_explicit = d.audio_overlay_explicit;
        self.server_legacy_audio_3_3_fallback = d.legacy_audio_3_3_fallback;
        self.server_training_saved = d.paths.training_override;
        self.server_training_draft = d.paths.training_override;
        configured_hotfix_path = d.paths.hotfix_path;
        self.server_hotfix_path_explicit = d.paths.hotfix_path != null;
        if (self.server_hotfix_path) |prev| host.allocator.free(prev);
        self.server_hotfix_path = core.Config.resolveHotfixPath(host.allocator, host.io, host.config_path, configured_hotfix_path) catch null;
    } else {
        self.server_audio_overlay_explicit = false;
        self.server_legacy_audio_3_3_fallback = false;
        self.server_hotfix_path_explicit = false;
        if (self.server_hotfix_path) |prev| host.allocator.free(prev);
        self.server_hotfix_path = core.Config.resolveHotfixPath(host.allocator, host.io, host.config_path, null) catch null;
    }
    self.refreshHotfixSummary(host);
}

fn refreshHotfixSummary(self: *Settings, host: *core.Host) void {
    self.hotfix_load_error = null;
    const hp = self.server_hotfix_path orelse {
        self.hotfix_summary = (core.Hotfix.Effective{}).toSummaryWithFallback(self.server_audio_overlay_mode, self.server_legacy_audio_3_3_fallback);
        return;
    };
    var eff = core.Hotfix.resolveEffective(host.allocator, host.io, hp, self.server_hotfix_path_explicit) catch |err| {
        self.hotfix_load_error = err;
        self.hotfix_summary = (core.Hotfix.Effective{}).toSummaryWithFallback(self.server_audio_overlay_mode, self.server_legacy_audio_3_3_fallback);
        return;
    };
    defer eff.deinit();
    self.hotfix_summary = eff.toSummaryWithFallback(self.server_audio_overlay_mode, self.server_legacy_audio_3_3_fallback);
}

const ServerConfigUpdate = struct {
    audio_mode: ?core.Profile.AudioOverlayMode = null,
    training_override: ?game_mod.Training.TrainingOverride = null,
};

fn saveServerConfig(
    self: *Settings,
    host: *core.Host,
    update: ServerConfigUpdate,
) !void {
    var doc: ?core.Config.Document = core.Config.readDocument(host.allocator, host.io, host.config_path) catch |err| switch (err) {
        error.FileNotFound => null,
        else => return err,
    };
    defer if (doc) |*d| d.deinit();
    var paths = if (doc) |d| d.paths else core.Config.Paths{};
    if (update.audio_mode) |mode| paths.audio_overlay_mode = mode;
    if (update.training_override) |training| paths.training_override = training;
    try core.Config.savePathsWithOptions(host.allocator, host.io, host.config_path, paths, .{
        .explicit_audio_overlay = update.audio_mode != null,
    });
    if (update.audio_mode) |mode| {
        self.server_audio_overlay_mode = mode;
        self.server_audio_overlay_explicit = true;
        self.server_legacy_audio_3_3_fallback = false;
    }
    if (update.training_override) |training| {
        self.server_training_saved = training;
        self.server_training_draft = training;
    }
    self.refreshHotfixSummary(host);
}

fn hotfixFetchWorker(self: *Settings) void {
    defer {
        self.hotfix_fetch_done.store(true, .release);
        if (self.hotfix_fetch_wake) |wake| wake();
    }
    self.hotfix_fetch_result = core.Hotfix.checkUpdatesWithCancel(
        self.hotfix_fetch_allocator.?,
        self.hotfix_fetch_io.?,
        null,
        self.hotfix_fetch_baseline,
        &self.hotfix_fetch_cancel,
    );
}

fn beginHotfixCheck(self: *Settings, host: *core.Host) void {
    if (self.hotfix_fetch_task != null) return;
    self.hotfix_fetch_io = host.io;
    self.hotfix_fetch_allocator = host.allocator;
    self.hotfix_fetch_wake = host.on_update;
    var current_eff: core.Hotfix.Effective = if (self.server_hotfix_path) |hp|
        core.Hotfix.resolveEffective(host.allocator, host.io, hp, self.server_hotfix_path_explicit) catch .{}
    else
        .{};
    defer current_eff.deinit();
    const current_ov = if (self.server_audio_overlay_mode == .latest)
        core.Profile.resolveAudioOverlay(.latest, current_eff.custom_overlay)
    else
        null;
    self.hotfix_fetch_baseline = core.Hotfix.RevisionBaseline.fromCdn(current_eff.cdn, current_ov);
    if (self.hotfix_fetch_result) |*res| res.deinit();
    self.hotfix_fetch_result = null;
    self.hotfix_fetch_done.store(false, .release);
    self.hotfix_fetch_cancel.reset();
    self.hotfix_fetch_task = host.io.concurrent(hotfixFetchWorker, .{self}) catch |err| {
        self.setMessage(.{ "无法启动热更检查（{t}）。", "Could not start hotfix check ({t})." }, .{err});
        return;
    };
}

const HotfixSnapshot = struct {
    existed: bool = false,
    bytes: ?[]u8 = null,

    fn capture(allocator: std.mem.Allocator, io: std.Io, path: []const u8) !HotfixSnapshot {
        const raw = if (std.fs.path.isAbsolute(path)) blk: {
            const parent = std.fs.path.dirname(path) orelse return error.InvalidHotfixPath;
            const base = std.fs.path.basename(path);
            var dir = try std.Io.Dir.openDirAbsolute(io, parent, .{});
            defer dir.close(io);
            break :blk dir.readFileAlloc(io, base, allocator, .limited(core.Hotfix.max_source_bytes + 1)) catch |err| switch (err) {
                error.FileNotFound => return .{ .existed = false, .bytes = null },
                else => return err,
            };
        } else std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(core.Hotfix.max_source_bytes + 1)) catch |err| switch (err) {
            error.FileNotFound => return .{ .existed = false, .bytes = null },
            else => return err,
        };
        if (raw.len > core.Hotfix.max_source_bytes) {
            allocator.free(raw);
            return error.StreamTooLong;
        }
        return .{ .existed = true, .bytes = raw };
    }

    fn deinit(self: *HotfixSnapshot, allocator: std.mem.Allocator) void {
        if (self.bytes) |b| allocator.free(b);
        self.* = .{};
    }

    fn restore(self: *const HotfixSnapshot, allocator: std.mem.Allocator, io: std.Io, path: []const u8) !void {
        if (!self.existed) {
            _ = try core.Hotfix.removeFile(io, path);
            return;
        }
        const raw = self.bytes orelse return;
        const cwd = try std.process.currentPathAlloc(io, allocator);
        defer allocator.free(cwd);
        const absolute = try std.fs.path.resolve(allocator, &.{ cwd, path });
        defer allocator.free(absolute);
        var atomic = try std.Io.Dir.cwd().createFileAtomic(io, absolute, .{ .replace = true });
        defer atomic.deinit(io);
        try atomic.file.writePositionalAll(io, raw, 0);
        try core.Store.commitAtomic(io, &atomic, .{ .replace = true, .sync = true });
    }
};

fn rollbackHotfixAfterConfigFailure(
    self: *Settings,
    host: *core.Host,
    hp: ?[]const u8,
    backup: ?HotfixSnapshot,
    save_err: anyerror,
    fallback_zh: []const u8,
    fallback_en: []const u8,
) void {
    defer self.refreshHotfixSummary(host);
    if (hp) |path| if (backup) |snap| {
        snap.restore(host.allocator, host.io, path) catch |rollback_err| {
            self.setMessage(.{
                "保存服务器配置失败（{t}），且回滚 hotfix.zon 也失败（{t}）；磁盘上的 hotfix.zon 可能已与配置不一致，请检查配置目录。",
                "Could not save server config ({t}) and rolling back hotfix.zon also failed ({t}); hotfix.zon on disk may be out of sync with phaethon.zon.",
            }, .{ save_err, rollback_err });
            return;
        };
    };
    var zh_buf: [256]u8 = undefined;
    var en_buf: [256]u8 = undefined;
    const zh = i18n.bufPrintTruncate(&zh_buf, "{s}（{t}）。请检查配置目录写入权限。", .{ fallback_zh, save_err });
    const en = i18n.bufPrintTruncate(&en_buf, "{s} ({t}). Check write permissions.", .{ fallback_en, save_err });
    self.setRawResult(false, zh, en);
}

fn clearHotfixOverlayIfNeeded(self: *Settings, host: *core.Host, hp: []const u8, only_legacy_3_3: bool) bool {
    var doc: ?core.Hotfix.Document = core.Hotfix.loadFile(host.allocator, host.io, hp) catch |err| switch (err) {
        error.FileNotFound => null,
        else => {
            self.setMessage(.{ "无法读取现有热更配置（{t}），已中止修改以免覆盖原文件。", "Cannot read existing hotfix config ({t}); aborted to avoid overwriting it." }, .{err});
            return false;
        },
    };
    defer if (doc) |*d| d.deinit();
    if (doc) |d| {
        if (d.data.versionMatches()) {
            if (d.data.audio_overlay) |ov| {
                const should_clear = if (only_legacy_3_3)
                    std.mem.eql(u8, ov.upstream_url_overlay, core.Profile.audio_overlay_legacy_3_3.upstream_url_overlay)
                else
                    ov.audio_version_size != core.Profile.audio_overlay_default.audio_version_size;
                if (should_clear) {
                    var cleared = d.data;
                    cleared.audio_overlay = null;
                    if (!core.Hotfix.dataChangesCdn(cleared, core.Profile.cdn)) {
                        _ = core.Hotfix.removeFile(host.io, hp) catch |err| {
                            self.setMessage(.{ "清理热更配置失败（{t}）。请检查配置目录写入权限。", "Could not remove hotfix config ({t}). Check write permissions." }, .{err});
                            return false;
                        };
                    } else {
                        core.Hotfix.saveFile(host.allocator, host.io, hp, cleared) catch |err| {
                            self.setMessage(.{ "保存热更配置失败（{t}）。请检查配置目录写入权限。", "Could not save hotfix config ({t}). Check write permissions." }, .{err});
                            return false;
                        };
                    }
                }
            }
        }
    }
    return true;
}

fn pinHotfixOverlay(self: *Settings, host: *core.Host, hp: []const u8, overlay: core.Profile.AudioOverlayProfile) bool {
    var doc: ?core.Hotfix.Document = core.Hotfix.loadFile(host.allocator, host.io, hp) catch |err| switch (err) {
        error.FileNotFound => null,
        else => {
            self.setMessage(.{ "无法读取现有热更配置（{t}），已中止修改以免覆盖原文件。", "Cannot read existing hotfix config ({t}); aborted to avoid overwriting it." }, .{err});
            return false;
        },
    };
    defer if (doc) |*d| d.deinit();
    var data: core.Hotfix.Data = if (doc) |d|
        (if (d.data.versionMatches()) d.data else .{
            .client_version = core.client_version,
            .design_data = core.Profile.cdn.design_data,
            .game_res = core.Profile.cdn.game_res,
            .silence_data = core.Profile.cdn.silence_data,
        })
    else
        .{
            .client_version = core.client_version,
            .design_data = core.Profile.cdn.design_data,
            .game_res = core.Profile.cdn.game_res,
            .silence_data = core.Profile.cdn.silence_data,
        };
    data.audio_overlay = overlay;
    core.Hotfix.saveFile(host.allocator, host.io, hp, data) catch |err| {
        self.setMessage(.{ "保存热更配置失败（{t}）。请检查配置目录写入权限。", "Could not save hotfix config ({t}). Check write permissions." }, .{err});
        return false;
    };
    return true;
}

/// For brand-new installations whose phaethon.zon has never explicitly configured
/// `audio_overlay_mode`, automatically align to an existing local 3.4_live or 3.3_live
/// voice pack cache so out-of-the-box users never wipe 7 GB on first launch.
/// Never overrides an explicit user preference.
pub fn autoAlignAudioOverlayIfUnset(self: *Settings, host: *core.Host, cached_size: ?u64) bool {
    if (!host.done.load(.acquire) or self.busy()) return false;
    self.ensureServerLoaded(host);
    if (self.server_audio_overlay_explicit) return false;
    const cached = core.Profile.classifyCachedAudioVersionSize(cached_size);
    if (cached != .overlay_3_4 and cached != .overlay_3_3) return false;
    var hotfix_backup: ?HotfixSnapshot = null;
    defer if (hotfix_backup) |*b| b.deinit(host.allocator);
    if (self.server_hotfix_path) |hp| {
        hotfix_backup = HotfixSnapshot.capture(host.allocator, host.io, hp) catch return false;
        if (cached == .overlay_3_3) {
            if (!self.pinHotfixOverlay(host, hp, core.Profile.audio_overlay_legacy_3_3)) return false;
        } else {
            if (!self.clearHotfixOverlayIfNeeded(host, hp, false)) return false;
        }
    }
    self.saveServerConfig(host, .{ .audio_mode = .keep_current }) catch |err| {
        self.rollbackHotfixAfterConfigFailure(host, self.server_hotfix_path, hotfix_backup, err, "自动对齐语音包设置失败", "Could not auto-align voice pack setting");
        return false;
    };
    self.client_check_seq +%= 1;
    const label: []const u8 = if (cached == .overlay_3_3) "3.3_live" else "3.4_live";
    self.setResult(
        true,
        .{ "检测到游戏目录已缓存 {s} 语音包，已自动设为「保持当前语音包」以避免重新下载。", "Detected cached {s} voice pack in game folder; automatically set to Keep current voice pack to avoid redownload." },
        .{label},
    );
    return true;
}

pub fn alignAudioOverlayToCached(self: *Settings, host: *core.Host, cached: core.Profile.CachedAudioKind) void {
    self.ensureServerLoaded(host);
    const target_mode: core.Profile.AudioOverlayMode = switch (cached) {
        .overlay_3_4, .overlay_3_3 => .keep_current,
        .native_beta => .off,
        else => return,
    };
    var hotfix_backup: ?HotfixSnapshot = null;
    defer if (hotfix_backup) |*b| b.deinit(host.allocator);
    if (self.server_hotfix_path) |hp| {
        switch (cached) {
            .overlay_3_4 => {
                hotfix_backup = HotfixSnapshot.capture(host.allocator, host.io, hp) catch |err| {
                    self.setMessage(.{ "无法读取现有热更配置（{t}），已中止修改以免覆盖原文件。", "Cannot read existing hotfix config ({t}); aborted to avoid overwriting it." }, .{err});
                    return;
                };
                if (!self.clearHotfixOverlayIfNeeded(host, hp, false)) return;
            },
            .overlay_3_3 => {
                hotfix_backup = HotfixSnapshot.capture(host.allocator, host.io, hp) catch |err| {
                    self.setMessage(.{ "无法读取现有热更配置（{t}），已中止修改以免覆盖原文件。", "Cannot read existing hotfix config ({t}); aborted to avoid overwriting it." }, .{err});
                    return;
                };
                if (!self.pinHotfixOverlay(host, hp, core.Profile.audio_overlay_legacy_3_3)) return;
            },
            else => {},
        }
    }
    self.saveServerConfig(host, .{ .audio_mode = target_mode }) catch |err| {
        self.rollbackHotfixAfterConfigFailure(host, self.server_hotfix_path, hotfix_backup, err, "对齐语音包设置失败", "Could not align voice pack setting");
        return;
    };
    self.client_check_seq +%= 1;
    self.setResult(true, .{ "已将语音包设置对齐至游戏本地缓存，重启服务后生效。", "Aligned voice pack setting to local game cache; restart the server to apply." }, .{});
}

fn switchAudioOverlayMode(self: *Settings, host: *core.Host, new_mode: core.Profile.AudioOverlayMode) void {
    const prev_mode = self.server_audio_overlay_mode;
    if (new_mode == prev_mode) return;
    var hotfix_backup: ?HotfixSnapshot = null;
    defer if (hotfix_backup) |*b| b.deinit(host.allocator);
    if (self.server_hotfix_path) |hp| {
        if (new_mode == .latest) {
            // Unpin any legacy 3.3_live override when switching to "always latest".
            hotfix_backup = HotfixSnapshot.capture(host.allocator, host.io, hp) catch |err| {
                self.setMessage(.{ "无法读取现有热更配置（{t}），已中止修改以免覆盖原文件。", "Cannot read existing hotfix config ({t}); aborted to avoid overwriting it." }, .{err});
                return;
            };
            if (!self.clearHotfixOverlayIfNeeded(host, hp, true)) return;
        } else if (new_mode == .keep_current) if (self.activeSavedClientCheck()) |saved_check| {
            // Honor the client's existing local voice pack cache when switching to "keep current".
            switch (core.Profile.classifyCachedAudioVersionSize(saved_check.cached_audio_version_size)) {
                .overlay_3_3 => {
                    hotfix_backup = HotfixSnapshot.capture(host.allocator, host.io, hp) catch |err| {
                        self.setMessage(.{ "无法读取现有热更配置（{t}），已中止修改以免覆盖原文件。", "Cannot read existing hotfix config ({t}); aborted to avoid overwriting it." }, .{err});
                        return;
                    };
                    if (!self.pinHotfixOverlay(host, hp, core.Profile.audio_overlay_legacy_3_3)) return;
                },
                .overlay_3_4 => {
                    hotfix_backup = HotfixSnapshot.capture(host.allocator, host.io, hp) catch |err| {
                        self.setMessage(.{ "无法读取现有热更配置（{t}），已中止修改以免覆盖原文件。", "Cannot read existing hotfix config ({t}); aborted to avoid overwriting it." }, .{err});
                        return;
                    };
                    if (!self.clearHotfixOverlayIfNeeded(host, hp, true)) return;
                },
                else => {},
            }
        };
    }
    self.saveServerConfig(host, .{ .audio_mode = new_mode }) catch |err| {
        self.rollbackHotfixAfterConfigFailure(host, self.server_hotfix_path, hotfix_backup, err, "保存语音包设置失败", "Could not save voice pack setting");
        return;
    };
    self.client_check_seq +%= 1;
    self.setResult(true, .{ "语音包设置已保存，重启服务后生效。", "Voice pack setting saved; restart the server to apply." }, .{});
}

fn applyAvailableHotfix(self: *Settings, host: *core.Host) void {
    const incoming = self.hotfix_available_doc orelse return;
    if (!incoming.data.versionMatches()) {
        self.setMessage(.{ "该热更适用于 {s}，与当前支持的 " ++ core.client_version ++ " 不匹配，已拒绝应用。", "This hotfix targets {s} and does not match " ++ core.client_version ++ "." }, .{incoming.data.client_version});
        self.clearAvailableHotfix();
        return;
    }
    const target_path = self.server_hotfix_path orelse {
        self.setMessage(.{ "无法确定热更保存路径。", "Cannot resolve hotfix save path." }, .{});
        return;
    };
    var existing_doc: ?core.Hotfix.Document = core.Hotfix.loadFile(host.allocator, host.io, target_path) catch |err| switch (err) {
        error.FileNotFound => null,
        else => {
            self.setMessage(.{ "无法读取现有热更配置（{t}），已中止更新以免丢失原配置。请先修复或重置 hotfix.zon。", "Cannot read existing hotfix config ({t}); aborted to preserve it. Repair or reset hotfix.zon first." }, .{err});
            return;
        },
    };
    defer if (existing_doc) |*d| d.deinit();
    const existing_data: ?core.Hotfix.Data = if (existing_doc) |d| (if (d.data.versionMatches()) d.data else null) else null;
    // Automatically follow the user's Voice Pack mode:
    // - latest: adopt incoming audio overlay if present
    // - keep_current / off: keep any pinned overlay intact (never trigger unexpected voice redownload)
    const apply_audio = self.server_audio_overlay_mode == .latest and incoming.data.audio_overlay != null;
    const merged = core.Hotfix.mergeForApply(incoming.data, existing_data, true, apply_audio);
    core.Hotfix.saveFile(host.allocator, host.io, target_path, merged) catch |err| {
        self.setMessage(.{ "保存热更配置失败（{t}）。请检查程序目录写入权限。", "Could not save hotfix ({t}). Check write permissions." }, .{err});
        return;
    };
    var rev_buf: [32]u8 = undefined;
    const rev_len = @min(rev_buf.len, merged.game_res.res_revision.len);
    @memcpy(rev_buf[0..rev_len], merged.game_res.res_revision[0..rev_len]);
    const rev_slice = rev_buf[0..rev_len];

    self.refreshHotfixSummary(host);
    self.clearAvailableHotfix();
    self.client_check_seq +%= 1;
    if (self.server_audio_overlay_mode == .keep_current) {
        self.setResult(true, .{ "已一键更新至 {s}（已保持当前语音包不变），重启服务后生效。", "Updated to {s} (current voice pack preserved); restart the server to apply." }, .{rev_slice});
    } else {
        self.setResult(true, .{ "已一键更新至 {s}，重启服务后生效。", "Updated to {s}; restart the server to apply." }, .{rev_slice});
    }
}

fn audioOverlayModeLabel(mode: core.Profile.AudioOverlayMode) [:0]const u8 {
    return switch (mode) {
        .keep_current => tr("保持当前语音包", "Keep current voice pack"),
        .latest => tr("保持获取最新语音包", "Always get latest voice pack"),
        .off => tr("不启用语音包覆盖", "Disable voice pack overlay"),
    };
}

fn audioOverlayModeHint(mode: core.Profile.AudioOverlayMode) [:0]const u8 {
    return switch (mode) {
        .keep_current => tr("沿用当前语音包，升级游戏热更时不会重复下载 7-8 GB 语音包；仅停服可修改。", "Keeps your current voice pack across game hotfixes without redownloading 7-8 GB; change only while stopped."),
        .latest => tr("自动同步最新可用语音包，跨版本时可能从海外 CDN 下载约 7-8 GB 语音；仅停服可修改。", "Always syncs the newest voice pack; major updates may download ~7-8 GB from overseas CDN; change only while stopped."),
        .off => tr("仅使用测试服原生音频，无需下载额外语音包（部分语音可能缺失）；仅停服可修改。", "Uses native beta audio only with 0 MB extra download (some voice lines may be missing); change only while stopped."),
    };
}

fn drawAssetsSections(self: *Settings, host: *core.Host, snapshot: core.Snapshot, max_w: f32) void {
    const stopped = host.done.load(.acquire);
    const fetching = self.hotfix_fetch_task != null;
    const voice_disabled_reason: ?[*:0]const u8 = if (fetching)
        tr("热更检查进行中，请稍候", "Hotfix check in progress")
    else if (!stopped)
        tr("请先停止服务器再切换语音包", "Stop the server before switching voice pack")
    else
        null;

    // 1. Voice pack card
    {
        const vc_open = gui.pyrois_gui_v9_begin_hairline_card("settings_voice_card", false, 20, 16, max_w, 0);
        defer gui.pyrois_gui_v9_end_hairline_card();
        if (vc_open) {
            gui.pyrois_gui_v9_section_label(tr("语音包与本地缓存", "Voice pack & local cache"));
            gui.pyrois_gui_v9_vgap(4);
            const voice_labels = [_][*:0]const u8{
                tr("保持当前", "Keep current"),
                tr("获取最新", "Latest"),
                tr("不启用", "Disabled"),
            };
            var voice_idx: c_int = switch (self.server_audio_overlay_mode) {
                .keep_current => 0,
                .latest => 1,
                .off => 2,
            };
            if (gui.pyrois_gui_v9_segmented("settings_voice_mode", &voice_labels, 3, &voice_idx, 34, 0, !stopped or fetching, voice_disabled_reason)) {
                const next_mode: core.Profile.AudioOverlayMode = switch (voice_idx) {
                    0 => .keep_current,
                    1 => .latest,
                    else => .off,
                };
                if (stopped and !fetching and next_mode != self.server_audio_overlay_mode) {
                    self.switchAudioOverlayMode(host, next_mode);
                }
            }
            gui.pyrois_gui_v9_muted_text(audioOverlayModeHint(self.server_audio_overlay_mode));

            const effective_summary = if (snapshot.state == .running) snapshot.hotfix else self.hotfix_summary;
            const active_size = effective_summary.overlay_audio_version_size;
            const active_name: []const u8 = if (active_size == 0)
                tr("已关闭（原生音频）", "Disabled (native audio)")
            else
                std.mem.sliceTo(&effective_summary.overlay_label, 0);
            const cached_size = if (self.activeSavedClientCheck()) |saved_check|
                saved_check.cached_audio_version_size
            else
                null;
            const cached_kind = core.Profile.classifyCachedAudioVersionSize(cached_size);
            const destructive = core.Profile.isAudioCacheDestructiveMismatch(cached_size, active_size);
            var voice_buf: [320]u8 = undefined;
            if (destructive) {
                const cached_name: []const u8 = switch (cached_kind) {
                    .overlay_3_4 => "3.4_live",
                    .overlay_3_3 => "3.3_live",
                    else => tr("其他版本语音包", "another voice pack"),
                };
                const warn_text = i18n.formatTruncate(
                    &voice_buf,
                    "当前生效语音包为 {s}，但游戏目录已缓存 {s}；直接启动将清除现有缓存并重新下载约 7 GB。",
                    "Active voice pack is {s}, but the game folder already caches {s}; launching will wipe it and redownload ~7 GB.",
                    .{ active_name, cached_name },
                );
                const open_alert = gui.pyrois_gui_v9_begin_alert_well("settings_voice_mismatch", .err);
                defer gui.pyrois_gui_v9_end_alert_well();
                if (open_alert) {
                    gui.pyrois_gui_text_wrapped(warn_text.ptr, warn_text.len);
                    if (cached_kind == .overlay_3_4 or cached_kind == .overlay_3_3) {
                        gui.pyrois_gui_v9_vgap(8);
                        const align_label = if (cached_kind == .overlay_3_4)
                            tr("一键对齐为本地 3.4_live###settings-align-audio", "Align to local 3.4_live###settings-align-audio")
                        else
                            tr("一键对齐为本地 3.3_live###settings-align-audio", "Align to local 3.3_live###settings-align-audio");
                        if (gui.pyrois_gui_v9_button("settings_align_audio", align_label, if (!stopped or fetching) .disabled else .primary, 176, 32, voice_disabled_reason)) {
                            self.alignAudioOverlayToCached(host, cached_kind);
                        }
                    }
                }
            } else if (cached_kind == .native_beta and active_size != 0) {
                const info_line = if (i18n.current == .en)
                    i18n.bufPrintTruncateZ(&voice_buf, "Active voice pack: {s} (game currently uses native audio; first launch downloads ~7 GB from overseas CDN)", .{active_name})
                else
                    i18n.bufPrintTruncateZ(&voice_buf, "当前生效语音包：{s}（游戏当前为原生音频，首次进入将从海外 CDN 下载约 7 GB 语音）", .{active_name});
                gui.pyrois_gui_v9_status_dot_text(info_line, .pending, true);
            } else if (cached_size != null and ((active_size == 0 and cached_kind == .native_beta) or (active_size != 0 and cached_size.? == active_size))) {
                const ok_line = if (i18n.current == .en)
                    i18n.bufPrintTruncateZ(&voice_buf, "Active voice pack: {s} (matches local game cache)", .{active_name})
                else
                    i18n.bufPrintTruncateZ(&voice_buf, "当前生效语音包：{s}（与游戏本地缓存一致）", .{active_name});
                gui.pyrois_gui_v9_status_dot_text(ok_line, .active, true);
            } else {
                const neutral_line = if (i18n.current == .en)
                    i18n.bufPrintTruncateZ(&voice_buf, "Active voice pack: {s}", .{active_name})
                else
                    i18n.bufPrintTruncateZ(&voice_buf, "当前生效语音包：{s}", .{active_name});
                gui.pyrois_gui_v9_muted_text(neutral_line);
            }
        }
    }

    gui.pyrois_gui_v9_vgap(6);

    // 2. Resource Hotfix card
    {
        const hf_open = gui.pyrois_gui_v9_begin_hairline_card("settings_hotfix_card", false, 20, 16, max_w, 0);
        defer gui.pyrois_gui_v9_end_hairline_card();
        if (hf_open) {
            gui.pyrois_gui_v9_section_label(tr("资源热更", "Resource hotfix"));
            gui.pyrois_gui_v9_vgap(2);
            const active_summary = if (snapshot.state == .running) snapshot.hotfix else self.hotfix_summary;
            var status_buf: [256]u8 = undefined;
            const source_tag = switch (active_summary.source) {
                .builtin => tr("内置默认", "Built-in"),
                .external => tr("已更新", "Updated"),
                .fallback_version_mismatch => tr("旧配置已自动忽略", "Outdated file ignored"),
            };
            const status_line = i18n.formatTruncate(&status_buf, "当前资源版本：{s}（{s}）", "Resource version: {s} ({s})", .{
                std.mem.sliceTo(&active_summary.res_revision, 0),
                source_tag,
            });
            const status_tone: gui.StatusTone = if (self.hotfix_load_error != null)
                .failure
            else if (active_summary.source == .fallback_version_mismatch)
                .pending
            else
                .neutral;
            gui.pyrois_gui_v9_status_dot_text(status_line, status_tone, false);

            if (self.hotfix_available_doc) |avail| {
                var avail_buf: [256]u8 = undefined;
                const avail_line = i18n.formatTruncate(&avail_buf, "发现可用热更：{s} 至 {s}", "Update available: {s} -> {s}", .{
                    std.mem.sliceTo(&active_summary.res_revision, 0),
                    avail.data.game_res.res_revision,
                });
                gui.pyrois_gui_v9_same_line_gap(10);
                _ = gui.pyrois_gui_v9_badge(avail_line, .focus);
            }
            if (self.hotfix_load_error != null) {
                const open_err = gui.pyrois_gui_v9_begin_alert_well("settings_hotfix_err", .err);
                defer gui.pyrois_gui_v9_end_alert_well();
                if (open_err) {
                    gui.pyrois_gui_text(tr("热更配置异常，请点击「恢复默认」或重新检查热更。", "Hotfix config is invalid; click Restore default or check again."));
                }
            }

            const has_available = self.hotfix_available_doc != null;
            if (has_available) {
                const apply_reason: ?[*:0]const u8 = if (fetching)
                    tr("热更检查进行中", "Hotfix check in progress")
                else if (!stopped)
                    tr("请先停止服务器再应用热更", "Stop the server before applying the hotfix")
                else
                    null;
                if (gui.pyrois_gui_v9_button("hotfix_apply", tr("一键更新###hotfix-apply-oneclick", "Update now###hotfix-apply-oneclick"), if (fetching or !stopped) .disabled else .primary, 114, 32, apply_reason)) {
                    self.applyAvailableHotfix(host);
                }
                gui.pyrois_gui_v9_same_line_gap(8);
                if (gui.pyrois_gui_v9_button("hotfix_recheck", tr("重新检查###hotfix-recheck", "Check again###hotfix-recheck"), if (fetching) .disabled else .secondary, 104, 32, if (fetching) tr("正在检查热更", "Checking for hotfix") else null)) {
                    self.beginHotfixCheck(host);
                }
            } else {
                if (gui.pyrois_gui_v9_button("hotfix_check", tr("检查热更###hotfix-check", "Check for hotfix###hotfix-check"), if (fetching) .disabled else .secondary, 114, 32, if (fetching) tr("正在检查热更", "Checking for hotfix") else null)) {
                    self.beginHotfixCheck(host);
                }
            }
            const has_external_file = self.hotfix_summary.source != .builtin or self.hotfix_load_error != null;
            if (has_external_file) {
                gui.pyrois_gui_v9_same_line_gap(8);
                const reset_reason: ?[*:0]const u8 = if (fetching)
                    tr("热更检查进行中", "Hotfix check in progress")
                else if (!stopped)
                    tr("请先停止服务器再恢复默认配置", "Stop the server before restoring defaults")
                else
                    null;
                if (gui.pyrois_gui_v9_button("hotfix_reset", tr("恢复默认###hotfix-reset", "Restore default###hotfix-reset"), if (fetching or !stopped) .disabled else .danger_ghost, 104, 32, reset_reason)) {
                    if (self.server_hotfix_path) |hp| {
                        if (core.Hotfix.removeFile(host.io, hp)) |_| {
                            self.clearAvailableHotfix();
                            self.refreshHotfixSummary(host);
                            self.client_check_seq +%= 1;
                            self.setResult(true, .{ "已恢复默认资源配置，重启服务后生效。", "Restored default resource config; restart the server to apply." }, .{});
                        } else |err| {
                            self.setMessage(.{ "恢复默认配置失败（{t}）。", "Could not restore default config ({t})." }, .{err});
                        }
                    }
                }
            }
            if (fetching) {
                gui.pyrois_gui_v9_same_line_gap(10);
                gui.pyrois_gui_v9_status_dot_text(tr("正在检查最新资源，请稍候…", "Checking for latest resources..."), .pending, false);
            } else {
                gui.pyrois_gui_v9_same_line_gap(12);
                gui.pyrois_gui_v9_muted_text_vc(tr("仅手动点击时联网查询，自动遵循上方语音包设置。", "Connects only when clicked; follows Voice Pack mode."), 32);
            }
        }
    }
}

fn drawPreferencesSections(self: *Settings, host: *core.Host, snapshot: core.Snapshot, launcher: *Launcher, blocked: bool, client_busy: bool, max_w: f32) void {
    var theme = self.saved.theme;
    var language = self.saved.language;
    var reduced_motion = self.saved.reduced_motion;

    {
        const ap_open = gui.pyrois_gui_v9_begin_hairline_card("settings_appearance_card", false, 20, 16, max_w, 0);
        defer gui.pyrois_gui_v9_end_hairline_card();
        if (ap_open) {
            const inner_w = @max(gui.pyrois_gui_v9_px(240), gui.pyrois_gui_v9_avail_width());
            const side_by_side = inner_w >= gui.pyrois_gui_v9_px(460);
            const col2_x = @max(gui.pyrois_gui_v9_px(220), inner_w * 0.44);

            gui.pyrois_gui_v9_section_label(tr("外观与交互", "Appearance & interaction"));
            gui.pyrois_gui_v9_vgap(4);

            gui.pyrois_gui_v9_heading_label(tr("主题", "Theme"));
            if (side_by_side) {
                gui.pyrois_gui_same_line();
                gui.pyrois_gui_v9_set_cursor_x_rel(col2_x);
                gui.pyrois_gui_v9_heading_label(tr("界面语言", "Language"));
            }

            const theme_labels = [_][*:0]const u8{ tr("浅色", "Light"), tr("深色", "Dark") };
            var theme_idx: c_int = if (theme == .light) 0 else 1;
            if (gui.pyrois_gui_v9_segmented("settings_theme", &theme_labels, 2, &theme_idx, 34, 0, false, null)) {
                theme = if (theme_idx == 0) .light else .dark;
            }

            if (side_by_side) {
                gui.pyrois_gui_same_line();
                gui.pyrois_gui_v9_set_cursor_x_rel(col2_x);
            } else {
                gui.pyrois_gui_v9_heading_label(tr("界面语言", "Language"));
            }
            const lang_labels = [_][*:0]const u8{ tr("自动", "Auto"), "中文", "English" };
            var lang_idx: c_int = switch (language) {
                .auto => 0,
                .zh_cn => 1,
                .en => 2,
            };
            if (gui.pyrois_gui_v9_segmented("settings_language", &lang_labels, 3, &lang_idx, 34, 0, false, null)) {
                language = switch (lang_idx) {
                    0 => .auto,
                    1 => .zh_cn,
                    else => .en,
                };
            }

            gui.pyrois_gui_v9_vgap(4);
            gui.pyrois_gui_v9_hairline(true);
            gui.pyrois_gui_v9_vgap(2);
            _ = gui.pyrois_gui_v9_setting_toggle_row(
                "settings_reduced_motion",
                tr("减弱界面动态效果", "Reduce interface motion"),
                tr("开启后跳过过渡动画并立即切换状态；同时自动尊重 Windows 系统的动画偏好。", "Skips transition animations for instant updates; also respects Windows system animation preferences."),
                &reduced_motion,
                inner_w,
                false,
                null,
            );
        }
    }

    self.saveAppearance(host, theme, language, reduced_motion) catch |err|
        self.setMessage(.{ "保存外观设置失败（{t}）。请检查桌面设置文件。", "Could not save appearance ({t}). Check the preferences file." }, .{err});

    gui.pyrois_gui_v9_vgap(6);

    {
        const lc_open = gui.pyrois_gui_v9_begin_hairline_card("settings_lifecycle_card", false, 20, 16, max_w, 0);
        defer gui.pyrois_gui_v9_end_hairline_card();
        if (lc_open) {
            const lc_inner_w = @max(gui.pyrois_gui_v9_px(240), gui.pyrois_gui_v9_avail_width());
            gui.pyrois_gui_v9_section_label(tr("启停与自动备份", "Lifecycle & automatic backups"));
            gui.pyrois_gui_v9_vgap(4);

            const stopped = host.done.load(.acquire);
            const launching = launcher.client_state != .running and (launcher.process != null or launcher.launcher_state == .running);
            const link_disabled = !stopped or blocked or client_busy or launching or launcher.stop != .idle or launcher.client_state == .running or snapshot.state == .running;
            const link_reason: ?[*:0]const u8 = if (link_disabled)
                tr("请先停止服务器并退出游戏后再修改启停联动", "Stop the server and exit the game before changing lifecycle linking")
            else
                null;
            var with_game = self.saved.launch_with_service;
            if (gui.pyrois_gui_v9_setting_toggle_row(
                "settings_launch_with_service",
                tr("随服务启停客户端", "Start and stop client with server"),
                tr("启动服务器时自动拉起游戏客户端，停服时尝试联动关闭客户端。", "Automatically starts the game client with the server and attempts to close it on stop."),
                &with_game,
                lc_inner_w,
                link_disabled,
                link_reason,
            )) {
                self.setLaunchWithService(host, with_game) catch |err|
                    self.setMessage(.{ "未能保存启动选项（{t}）。", "Could not save the launch option ({t})." }, .{err});
            }

            gui.pyrois_gui_v9_vgap(2);
            gui.pyrois_gui_v9_hairline(true);
            gui.pyrois_gui_v9_vgap(2);

            _ = gui.pyrois_gui_v9_setting_toggle_row(
                "settings_auto_backup",
                tr("开启自动账号备份", "Enable automatic account backups"),
                tr("正常停服后自动更新当前备份。", "Updates each account's current backup after a normal stop."),
                &self.draft.auto_backup,
                lc_inner_w,
                false,
                null,
            );
        }
    }

    if (self.load_error != null) {
        gui.pyrois_gui_v9_vgap(12);
        const open_well = gui.pyrois_gui_v9_begin_soft_well("settings_load_err_path", 14, 12, 0);
        defer gui.pyrois_gui_v9_end_soft_well();
        if (open_well) {
            gui.pyrois_gui_v9_muted_text(tr("桌面设置文件", "Desktop preferences file"));
            gui.pyrois_gui_v9_vgap(4);
            var path_buf: [1024:0]u8 = @splat(0);
            const path_z = i18n.bufPrintTruncateZ(&path_buf, "{s}", .{self.path});
            _ = gui.pyrois_gui_v9_elided_text(path_z, @max(gui.pyrois_gui_v9_px(120), max_w - gui.pyrois_gui_v9_px(28)), .middle_path, null, null);
        }
    }
}

fn resetDefaults(self: *Settings) void {
    const defaults: prefs.Values = .{};
    self.launcher_path[0] = 0;
    self.draft.auto_backup = defaults.auto_backup;
    self.draft.reduced_motion = defaults.reduced_motion;
    self.client_check = .{};
    self.checked_path_hash = std.hash.Wyhash.hash(0, "");
}

pub fn draw(self: *Settings, host: *core.Host, snapshot: core.Snapshot, launcher: *Launcher, blocked: bool, client_busy: bool) void {
    self.syncServerState(host, snapshot);

    const is_dirty = self.dirty();
    const can_save = is_dirty or self.load_error != null;

    if (gui.pyrois_gui_v9_begin_topbar("settings_topbar", self.subpage.label())) {
        if (is_dirty) {
            const badge_lbl = tr("有未保存更改", "Unsaved changes");
            const est_w = gui.pyrois_gui_v9_measure_badge_w(badge_lbl);
            gui.pyrois_gui_v9_align_right_px(est_w, 24);
            _ = gui.pyrois_gui_v9_badge(badge_lbl, .focus);
        }
    }
    gui.pyrois_gui_v9_end_topbar();

    {
        const body_visible = gui.pyrois_gui_v9_begin_body("settings_body", 56.0, true);
        defer gui.pyrois_gui_v9_end_body();
        if (body_visible) {
            const max_w = gui.pyrois_gui_v9_readable_width(gui.pyrois_gui_v9_avail_width(), 880.0);
            gui.pyrois_gui_begin_disabled(blocked or client_busy);
            switch (self.subpage) {
                .game_assets => {
                    self.drawGameSection(host, launcher, max_w);
                    gui.pyrois_gui_v9_vgap(6);
                    self.drawAssetsSections(host, snapshot, max_w);
                },
                .preferences_backup => {
                    self.drawPreferencesSections(host, snapshot, launcher, blocked, client_busy, max_w);
                },
            }
            gui.pyrois_gui_end_disabled();
        }
    }

    {
        const footer_visible = gui.pyrois_gui_v9_begin_sticky_footer("settings_footer", 56.0);
        defer gui.pyrois_gui_v9_end_sticky_footer();
        if (footer_visible) {
            const busy_reason: ?[*:0]const u8 = if (blocked or client_busy) tr("后台操作进行中，请稍候", "Background operation in progress") else null;
            if (gui.pyrois_gui_v9_button("settings_reset_defaults", tr("恢复默认", "Reset defaults"), if (blocked or client_busy) .disabled else .danger_ghost, 92, 34, busy_reason)) {
                self.resetDefaults();
                const defaults: prefs.Values = .{};
                self.saveAppearance(host, defaults.theme, defaults.language, defaults.reduced_motion) catch |err|
                    self.setMessage(.{ "恢复默认外观失败（{t}）。请检查桌面设置文件。", "Could not restore the default appearance ({t}). Check the preferences file." }, .{err});
            }
            if (self.message[0] != 0 and (!self.result_ok or !is_dirty)) {
                gui.pyrois_gui_v9_same_line_gap(12);
                gui.pyrois_gui_v9_status_dot_text_vc(self.messageText(), if (self.result_ok) .active else .failure, true, 34);
            }
            const revert_label = tr("还原", "Revert");
            const save_label = tr("保存更改", "Save changes");
            const revert_w = gui.pyrois_gui_v9_measure_button_w(revert_label, 78, 34);
            const save_w = gui.pyrois_gui_v9_measure_button_w(save_label, 102, 34);
            const gap_px = gui.pyrois_gui_v9_px(8);
            const no_changes_reason = tr("暂无未保存更改", "No unsaved changes");
            gui.pyrois_gui_v9_align_right_px(revert_w + gap_px + save_w, 34);
            if (gui.pyrois_gui_v9_button("settings_revert", revert_label, if (!is_dirty or blocked or client_busy) .disabled else .secondary, 78, 34, if (blocked or client_busy) busy_reason else if (!is_dirty) no_changes_reason else null)) {
                self.cancel();
            }
            gui.pyrois_gui_v9_same_line_gap(8);
            if (gui.pyrois_gui_v9_button("settings_save", save_label, if (!can_save or blocked or client_busy) .disabled else .primary, 102, 34, if (blocked or client_busy) busy_reason else if (!can_save) no_changes_reason else null)) {
                self.save(host, launcher, client_busy) catch |err|
                    self.setMessage(.{ "保存设置失败（{t}）。请检查设置文件和游戏路径。", "Could not save preferences ({t}). Check the preferences file and game path." }, .{err});
            }
        }
    }

    // Open & render first-time setup modal in v9_content scope (matching popup ID stack).
    self.drawSetupPopupModal(host, launcher);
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
        if (self.saved_client_check.ready()) {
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
    const oversized = try a.print("C:\\{s}\\ZenlessZoneZeroBeta.exe", .{directory});
    defer a.free(oversized);
    try std.testing.expectError(error.LauncherPathTooLong, selectGameExecutable(&settings.launcher_path, a, oversized));
    try std.testing.expectEqualStrings(settings.saved.launcher_path, std.mem.sliceTo(&settings.launcher_path, 0));
}

test "settings result messages record bilingual status and increment revision" {
    var settings: Settings = .{ .path = "unused" };
    settings.setMessage(.{ "保存失败：{t}", "Save failed: {t}" }, .{error.AccessDenied});
    try std.testing.expect(!settings.result_ok);
    try std.testing.expectEqual(@as(u64, 1), settings.result_revision);
    try std.testing.expectEqualStrings("Save failed: AccessDenied", std.mem.sliceTo(&settings.message_en, 0));
    settings.setResult(true, .{ "设置已保存", "Preferences saved" }, .{});
    try std.testing.expect(settings.result_ok);
    try std.testing.expectEqual(@as(u64, 2), settings.result_revision);
    try std.testing.expectEqualStrings("Preferences saved", std.mem.sliceTo(&settings.message_en, 0));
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
    var reduced_motion: bool = false;
    fn reducedMotion(value: bool) callconv(.c) void {
        reduced_motion = value;
    }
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
        @export(&TestNative.reducedMotion, .{ .name = "pyrois_gui_set_reduced_motion" });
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
    try settings.saveAppearance(&host, .dark, .en, false);
    try std.testing.expectEqual(i18n.Language.en, i18n.current);
    var disk = try prefs.load(a, io, path);
    defer disk.deinit();
    try std.testing.expectEqualDeep(prefs.Values{ .theme = .dark, .language = .en }, disk.value);
    try std.testing.expectEqualDeep(disk.value, settings.saved);
    try std.testing.expectEqualDeep(settings.saved, settings.document.?.value);
    try std.testing.expect(settings.dirty() and !settings.draft.auto_backup);
    try std.testing.expectEqualStrings("C:\\pending\\Eous.exe", std.mem.sliceTo(&settings.launcher_path, 0));
    try tmp.dir.writeFile(io, .{ .sub_path = "ui.zon", .data = "broken" });
    try std.testing.expectError(error.ParseZon, settings.saveAppearance(&host, .light, .zh_cn, false));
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

test "3-option voice pack mode never silently downgrades and supports safe cache alignment" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir_path = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(dir_path);
    const cfg_path = try std.fs.path.join(a, &.{ dir_path, "phaethon.zon" });
    defer a.free(cfg_path);
    try core.Config.savePaths(a, io, cfg_path, .{
        .audio_overlay_mode = .keep_current,
        .training_override = .{ .combat_pause = .{ .revision = .v3_1, .stage_index = 2 } },
    });

    var host: core.Host = .{ .allocator = a, .io = io, .config_path = cfg_path };
    var settings: Settings = .{ .path = try a.dupe(u8, "unused") };
    defer settings.deinit(a);
    settings.syncServerState(&host, host.snapshot());
    try std.testing.expectEqual(core.Profile.AudioOverlayMode.keep_current, settings.server_audio_overlay_mode);
    try std.testing.expectEqual(core.Hotfix.Source.builtin, settings.hotfix_summary.source);
    try std.testing.expectEqualStrings("3.4_live", std.mem.sliceTo(&settings.hotfix_summary.overlay_label, 0));
    try std.testing.expectEqual(core.Profile.audio_overlay_default.audio_version_size, settings.hotfix_summary.overlay_audio_version_size);

    const sample_json =
        "{\n" ++
        "  \"client_version\": \"" ++ core.client_version ++ "\",\n" ++
        "  \"design_data\": {\"base_url\":\"https://autopatchcn.juequling.com/design_data/beta_live/output_21495555_1234567890/client/\",\"data_revision\":\"21495555\",\"md5_files\":\"[{\\\"fileName\\\":\\\"data_version\\\",\\\"fileSize\\\":6923,\\\"fileMD5\\\":\\\"111\\\"}]\"},\n" ++
        "  \"game_res\": {\"audio_revision\":\"" ++ core.Profile.cdn.game_res.audio_revision ++ "\",\"base_url\":\"https://autopatchcn.juequling.com/game_res/beta_live/output_21495555_1234567890/client/\",\"branch\":\"beta_live\",\"md5_files\":\"[{\\\"fileName\\\":\\\"res_version\\\",\\\"fileSize\\\":3280000,\\\"fileMD5\\\":\\\"222\\\"},{\\\"fileName\\\":\\\"audio_version\\\",\\\"fileSize\\\":75206,\\\"fileMD5\\\":\\\"11057453658745331427\\\"}]\",\"res_revision\":\"21495555\"},\n" ++
        "  \"silence_data\": {\"base_url\":\"https://autopatchcn.juequling.com/design_data/beta_live/output_21495555_1234567890/client_silence/\",\"md5_files\":\"[{\\\"fileName\\\":\\\"silence_version\\\",\\\"fileSize\\\":660,\\\"fileMD5\\\":\\\"333\\\"}]\",\"silence_revision\":\"21495555\"},\n" ++
        "  \"audio_overlay\": {\"upstream_url_overlay\":\"https://autopatchos.zenlesszonezero.com/game_res/3.5_live\",\"base_revision_overlayed\":\"output_21100000_aaaaaaaaaa\",\"last_revision_overlayed\":\"output_21111111_bbbbbbbbbb\",\"audio_version_size\":115000,\"audio_version_md5\":\"444\"}\n" ++
        "}\n";

    // Dynamic voice pack hints differ per mode.
    try std.testing.expect(!std.mem.eql(u8, audioOverlayModeHint(.keep_current), audioOverlayModeHint(.latest)));
    try std.testing.expect(!std.mem.eql(u8, audioOverlayModeHint(.latest), audioOverlayModeHint(.off)));

    // In keep_current mode, receiving a newer hotfix exposes it for one-click apply,
    // and applying updates game revisions while keeping built-in 3.4_live untouched (never downgrading to 3.3_live).
    settings.receiveCheckedHotfix(&host, try core.Hotfix.parseSource(a, sample_json));
    try std.testing.expect(settings.hotfix_available_doc != null);
    settings.applyAvailableHotfix(&host);
    try std.testing.expect(settings.result_ok);
    try std.testing.expect(settings.hotfix_available_doc == null);
    try std.testing.expectEqual(core.Profile.AudioOverlayMode.keep_current, settings.server_audio_overlay_mode);
    try std.testing.expectEqual(core.Hotfix.Source.external, settings.hotfix_summary.source);
    try std.testing.expectEqualStrings("21495555", std.mem.sliceTo(&settings.hotfix_summary.res_revision, 0));
    try std.testing.expectEqualStrings("3.4_live", std.mem.sliceTo(&settings.hotfix_summary.overlay_label, 0));
    try std.testing.expect(!settings.hotfix_summary.has_custom_overlay);

    // Re-checking the exact same revision in keep_current mode reports up-to-date and clears pending update.
    settings.receiveCheckedHotfix(&host, try core.Hotfix.parseSource(a, sample_json));
    try std.testing.expect(settings.hotfix_available_doc == null);
    try std.testing.expect(settings.result_ok);

    // Receiving an older revision from a lagging mirror is rejected and never overwrites newer local hotfix.
    const older_json =
        "{\n" ++
        "  \"client_version\": \"" ++ core.client_version ++ "\",\n" ++
        "  \"design_data\": {\"base_url\":\"https://autopatchcn.juequling.com/design_data/beta_live/output_21480000_1234567890/client/\",\"data_revision\":\"21480000\",\"md5_files\":\"[{\\\"fileName\\\":\\\"data_version\\\",\\\"fileSize\\\":6923,\\\"fileMD5\\\":\\\"111\\\"}]\"},\n" ++
        "  \"game_res\": {\"audio_revision\":\"" ++ core.Profile.cdn.game_res.audio_revision ++ "\",\"base_url\":\"https://autopatchcn.juequling.com/game_res/beta_live/output_21480000_1234567890/client/\",\"branch\":\"beta_live\",\"md5_files\":\"[{\\\"fileName\\\":\\\"res_version\\\",\\\"fileSize\\\":3280000,\\\"fileMD5\\\":\\\"222\\\"},{\\\"fileName\\\":\\\"audio_version\\\",\\\"fileSize\\\":75206,\\\"fileMD5\\\":\\\"11057453658745331427\\\"}]\",\"res_revision\":\"21480000\"},\n" ++
        "  \"silence_data\": {\"base_url\":\"https://autopatchcn.juequling.com/design_data/beta_live/output_21480000_1234567890/client_silence/\",\"md5_files\":\"[{\\\"fileName\\\":\\\"silence_version\\\",\\\"fileSize\\\":660,\\\"fileMD5\\\":\\\"333\\\"}]\",\"silence_revision\":\"21480000\"}\n" ++
        "}\n";
    settings.receiveCheckedHotfix(&host, try core.Hotfix.parseSource(a, older_json));
    try std.testing.expect(settings.hotfix_available_doc == null);
    try std.testing.expect(!settings.result_ok);

    // Same res_revision but older data_revision is rejected with an accurate field-specific message.
    const older_data_json =
        "{\n" ++
        "  \"client_version\": \"" ++ core.client_version ++ "\",\n" ++
        "  \"design_data\": {\"base_url\":\"https://autopatchcn.juequling.com/design_data/beta_live/output_21490000_1234567890/client/\",\"data_revision\":\"21490000\",\"md5_files\":\"[{\\\"fileName\\\":\\\"data_version\\\",\\\"fileSize\\\":6923,\\\"fileMD5\\\":\\\"111\\\"}]\"},\n" ++
        "  \"game_res\": {\"audio_revision\":\"" ++ core.Profile.cdn.game_res.audio_revision ++ "\",\"base_url\":\"https://autopatchcn.juequling.com/game_res/beta_live/output_21495555_1234567890/client/\",\"branch\":\"beta_live\",\"md5_files\":\"[{\\\"fileName\\\":\\\"res_version\\\",\\\"fileSize\\\":3280000,\\\"fileMD5\\\":\\\"222\\\"},{\\\"fileName\\\":\\\"audio_version\\\",\\\"fileSize\\\":75206,\\\"fileMD5\\\":\\\"11057453658745331427\\\"}]\",\"res_revision\":\"21495555\"},\n" ++
        "  \"silence_data\": {\"base_url\":\"https://autopatchcn.juequling.com/design_data/beta_live/output_21495555_1234567890/client_silence/\",\"md5_files\":\"[{\\\"fileName\\\":\\\"silence_version\\\",\\\"fileSize\\\":660,\\\"fileMD5\\\":\\\"333\\\"}]\",\"silence_revision\":\"21495555\"}\n" ++
        "}\n";
    settings.receiveCheckedHotfix(&host, try core.Hotfix.parseSource(a, older_data_json));
    try std.testing.expect(settings.hotfix_available_doc == null);
    try std.testing.expect(!settings.result_ok);
    try std.testing.expect(std.mem.indexOf(u8, std.mem.sliceTo(&settings.message, 0), "数据版本") != null);
    try std.testing.expect(std.mem.indexOf(u8, std.mem.sliceTo(&settings.message_en, 0), "data revision") != null);

    // Switching to latest and re-checking detects the newer voice pack (3.5_live), then one-click apply adopts it.
    settings.switchAudioOverlayMode(&host, .latest);
    try std.testing.expectEqual(core.Profile.AudioOverlayMode.latest, settings.server_audio_overlay_mode);
    settings.receiveCheckedHotfix(&host, try core.Hotfix.parseSource(a, sample_json));
    try std.testing.expect(settings.hotfix_available_doc != null);
    settings.applyAvailableHotfix(&host);
    try std.testing.expect(settings.result_ok);
    try std.testing.expect(settings.hotfix_available_doc == null);
    try std.testing.expect(settings.hotfix_summary.has_custom_overlay);
    try std.testing.expectEqualStrings("3.5_live", std.mem.sliceTo(&settings.hotfix_summary.overlay_label, 0));

    // In latest mode, receiving same res_revision with an older audio_overlay (3.4_live < 3.5_live) is rejected.
    const older_overlay_json =
        "{\n" ++
        "  \"client_version\": \"" ++ core.client_version ++ "\",\n" ++
        "  \"design_data\": {\"base_url\":\"https://autopatchcn.juequling.com/design_data/beta_live/output_21495555_1234567890/client/\",\"data_revision\":\"21495555\",\"md5_files\":\"[{\\\"fileName\\\":\\\"data_version\\\",\\\"fileSize\\\":6923,\\\"fileMD5\\\":\\\"111\\\"}]\"},\n" ++
        "  \"game_res\": {\"audio_revision\":\"" ++ core.Profile.cdn.game_res.audio_revision ++ "\",\"base_url\":\"https://autopatchcn.juequling.com/game_res/beta_live/output_21495555_1234567890/client/\",\"branch\":\"beta_live\",\"md5_files\":\"[{\\\"fileName\\\":\\\"res_version\\\",\\\"fileSize\\\":3280000,\\\"fileMD5\\\":\\\"222\\\"},{\\\"fileName\\\":\\\"audio_version\\\",\\\"fileSize\\\":75206,\\\"fileMD5\\\":\\\"11057453658745331427\\\"}]\",\"res_revision\":\"21495555\"},\n" ++
        "  \"silence_data\": {\"base_url\":\"https://autopatchcn.juequling.com/design_data/beta_live/output_21495555_1234567890/client_silence/\",\"md5_files\":\"[{\\\"fileName\\\":\\\"silence_version\\\",\\\"fileSize\\\":660,\\\"fileMD5\\\":\\\"333\\\"}]\",\"silence_revision\":\"21495555\"},\n" ++
        "  \"audio_overlay\": {\"upstream_url_overlay\":\"https://autopatchos.zenlesszonezero.com/game_res/3.4_live\",\"base_revision_overlayed\":\"output_20542020_ad7e38a145\",\"last_revision_overlayed\":\"output_21075048_00ca3a58cf\",\"audio_version_size\":110279,\"audio_version_md5\":\"6833618617740022306\"}\n" ++
        "}\n";
    settings.receiveCheckedHotfix(&host, try core.Hotfix.parseSource(a, older_overlay_json));
    try std.testing.expect(settings.hotfix_available_doc == null);
    try std.testing.expect(!settings.result_ok);
    try std.testing.expect(std.mem.indexOf(u8, std.mem.sliceTo(&settings.message, 0), "语音包版本") != null);
    try std.testing.expect(std.mem.indexOf(u8, std.mem.sliceTo(&settings.message_en, 0), "voice pack revision") != null);

    // Switching from latest back to keep_current preserves the active 3.5_live voice pack in hotfix.zon.
    settings.switchAudioOverlayMode(&host, .keep_current);
    try std.testing.expectEqual(core.Profile.AudioOverlayMode.keep_current, settings.server_audio_overlay_mode);
    try std.testing.expectEqualStrings("3.5_live", std.mem.sliceTo(&settings.hotfix_summary.overlay_label, 0));

    // Aligning to a local 3.3_live cache stays on 3-option keep_current and pins 3.3_live in hotfix.zon
    // without losing res_revision or training_override.
    settings.alignAudioOverlayToCached(&host, .overlay_3_3);
    try std.testing.expect(settings.result_ok);
    try std.testing.expectEqual(core.Profile.AudioOverlayMode.keep_current, settings.server_audio_overlay_mode);
    try std.testing.expectEqualStrings("21495555", std.mem.sliceTo(&settings.hotfix_summary.res_revision, 0));
    try std.testing.expectEqualStrings("3.3_live", std.mem.sliceTo(&settings.hotfix_summary.overlay_label, 0));
    try std.testing.expectEqual(core.Profile.audio_overlay_legacy_3_3.audio_version_size, settings.hotfix_summary.overlay_audio_version_size);

    // Switching to latest unpins legacy 3.3_live and restores built-in latest (3.4_live) while keeping res_revision.
    settings.switchAudioOverlayMode(&host, .latest);
    try std.testing.expectEqual(core.Profile.AudioOverlayMode.latest, settings.server_audio_overlay_mode);
    try std.testing.expectEqualStrings("21495555", std.mem.sliceTo(&settings.hotfix_summary.res_revision, 0));
    try std.testing.expectEqualStrings("3.4_live", std.mem.sliceTo(&settings.hotfix_summary.overlay_label, 0));

    // Aligning from a fresh Settings instance (before Settings page is opened) loads config first,
    // preserves training_override and res_revision, and keeps voice pack aligned to local 3.4_live.
    var fresh: Settings = .{ .path = try a.dupe(u8, "unused") };
    defer fresh.deinit(a);
    fresh.alignAudioOverlayToCached(&host, .overlay_3_4);
    try std.testing.expect(fresh.result_ok);
    try std.testing.expectEqual(core.Profile.AudioOverlayMode.keep_current, fresh.server_audio_overlay_mode);
    try std.testing.expectEqualStrings("21495555", std.mem.sliceTo(&fresh.hotfix_summary.res_revision, 0));
    try std.testing.expectEqualStrings("3.4_live", std.mem.sliceTo(&fresh.hotfix_summary.overlay_label, 0));
    var reread = try core.Config.readDocument(a, io, cfg_path);
    defer reread.deinit();
    try std.testing.expectEqual(core.Profile.AudioOverlayMode.keep_current, reread.paths.audio_overlay_mode);
    try std.testing.expectEqualDeep(
        game_mod.Training.TrainingOverride{ .combat_pause = .{ .revision = .v3_1, .stage_index = 2 } },
        reread.paths.training_override,
    );
}

test "out-of-the-box autoAlignAudioOverlayIfUnset protects all 3 user cache states without overriding explicit choices" {
    const a = std.testing.allocator;
    const io = std.testing.io;

    // 1. Fresh install + no voice pack (null or native 75213): stays .off (0 MB), never rewrites phaethon.zon.
    {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try tmp.dir.writeFile(io, .{ .sub_path = "phaethon.zon", .data = ".{ .data_dir = \"data\", .assets_dir = \"assets/phlegon\" }\n" });
        const cfg_path = try tmp.dir.realPathFileAlloc(io, "phaethon.zon", a);
        defer a.free(cfg_path);
        var host: core.Host = .{ .allocator = a, .io = io, .config_path = cfg_path };
        var s: Settings = .{ .path = try a.dupe(u8, "unused") };
        defer s.deinit(a);
        try std.testing.expect(!s.autoAlignAudioOverlayIfUnset(&host, null));
        try std.testing.expect(!s.autoAlignAudioOverlayIfUnset(&host, core.Profile.native_audio_version_size));
        try std.testing.expectEqual(core.Profile.AudioOverlayMode.off, s.server_audio_overlay_mode);
        try std.testing.expect(!s.server_audio_overlay_explicit);
    }

    // 2. Fresh install + cached 3.3_live: auto-aligns to keep_current + pins 3.3_live in hotfix.zon.
    {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try tmp.dir.writeFile(io, .{ .sub_path = "phaethon.zon", .data = ".{ .data_dir = \"data\", .assets_dir = \"assets/phlegon\" }\n" });
        const cfg_path = try tmp.dir.realPathFileAlloc(io, "phaethon.zon", a);
        defer a.free(cfg_path);
        var host: core.Host = .{ .allocator = a, .io = io, .config_path = cfg_path };
        var s: Settings = .{ .path = try a.dupe(u8, "unused") };
        defer s.deinit(a);
        try std.testing.expect(s.autoAlignAudioOverlayIfUnset(&host, core.Profile.audio_overlay_legacy_3_3.audio_version_size));
        try std.testing.expectEqual(core.Profile.AudioOverlayMode.keep_current, s.server_audio_overlay_mode);
        try std.testing.expectEqualStrings("3.3_live", std.mem.sliceTo(&s.hotfix_summary.overlay_label, 0));
        try std.testing.expect(s.server_audio_overlay_explicit);
    }

    // 3. Fresh install + cached 3.4_live: auto-aligns to keep_current (3.4_live); once explicit .off is saved, never overrides.
    {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try tmp.dir.writeFile(io, .{ .sub_path = "phaethon.zon", .data = ".{ .data_dir = \"data\", .assets_dir = \"assets/phlegon\" }\n" });
        const cfg_path = try tmp.dir.realPathFileAlloc(io, "phaethon.zon", a);
        defer a.free(cfg_path);
        var host: core.Host = .{ .allocator = a, .io = io, .config_path = cfg_path };
        var s: Settings = .{ .path = try a.dupe(u8, "unused") };
        defer s.deinit(a);
        try std.testing.expect(s.autoAlignAudioOverlayIfUnset(&host, core.Profile.audio_overlay_default.audio_version_size));
        try std.testing.expectEqual(core.Profile.AudioOverlayMode.keep_current, s.server_audio_overlay_mode);
        try std.testing.expectEqualStrings("3.4_live", std.mem.sliceTo(&s.hotfix_summary.overlay_label, 0));

        // User explicitly switches to .off -> autoAlign MUST NOT override it.
        s.switchAudioOverlayMode(&host, .off);
        var fresh: Settings = .{ .path = try a.dupe(u8, "unused") };
        defer fresh.deinit(a);
        try std.testing.expect(!fresh.autoAlignAudioOverlayIfUnset(&host, core.Profile.audio_overlay_default.audio_version_size));
        try std.testing.expectEqual(core.Profile.AudioOverlayMode.off, fresh.server_audio_overlay_mode);
    }
}

test "saveServerConfig preserves legacy_3_3 on training save and preserves training draft on audio switch" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{
        .sub_path = "phaethon.zon",
        .data = ".{ .audio_overlay = true, .audio_overlay_mode = .legacy_3_3 }\n",
    });
    const cfg_path = try tmp.dir.realPathFileAlloc(io, "phaethon.zon", a);
    defer a.free(cfg_path);

    var host: core.Host = .{ .allocator = a, .io = io, .config_path = cfg_path };
    var s: Settings = .{ .path = try a.dupe(u8, "unused") };
    defer s.deinit(a);
    s.syncServerState(&host, host.snapshot());
    try std.testing.expect(s.server_legacy_audio_3_3_fallback);
    try std.testing.expectEqualStrings("3.3_live", std.mem.sliceTo(&s.hotfix_summary.overlay_label, 0));

    // Saving training_override while stopped must keep legacy_3_3_fallback in memory AND on disk.
    const next_training: game_mod.Training.TrainingOverride = .{ .combat_pause = .{ .revision = .v3_1, .stage_index = 3 } };
    try s.saveServerConfig(&host, .{ .training_override = next_training });
    try std.testing.expect(s.server_legacy_audio_3_3_fallback);
    try std.testing.expectEqualStrings("3.3_live", std.mem.sliceTo(&s.hotfix_summary.overlay_label, 0));
    var reloaded = try core.Config.load(a, io, cfg_path, null);
    defer reloaded.deinit();
    try std.testing.expect(reloaded.legacy_audio_3_3_fallback);
    try std.testing.expectEqualDeep(next_training, reloaded.training_override);

    // Switching audio mode must NOT clobber an uncommitted server_training_draft.
    const draft_training: game_mod.Training.TrainingOverride = .{ .combat_pause = .{ .revision = .v3_1, .stage_index = 5 } };
    s.server_training_draft = draft_training;
    try s.saveServerConfig(&host, .{ .audio_mode = .latest });
    try std.testing.expect(!s.server_legacy_audio_3_3_fallback);
    try std.testing.expectEqualDeep(draft_training, s.server_training_draft);
    try std.testing.expectEqualDeep(next_training, s.server_training_saved);
}

test "draft client folder browse and cancel never contaminate saved_client_check" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);

    // Dir A: cached 3.4_live audio_version_persist
    try tmp.dir.createDirPath(io, "dirA/ZenlessZoneZeroBeta_Data/Persistent");
    const fake_34 = try a.alloc(u8, @intCast(core.Profile.audio_overlay_default.audio_version_size));
    defer a.free(fake_34);
    @memset(fake_34, 'a');
    try tmp.dir.writeFile(io, .{ .sub_path = "dirA/ZenlessZoneZeroBeta_Data/Persistent/audio_version_persist", .data = fake_34 });

    // Dir B: cached 3.3_live audio_version_persist
    try tmp.dir.createDirPath(io, "dirB/ZenlessZoneZeroBeta_Data/Persistent");
    const fake_33 = try a.alloc(u8, @intCast(core.Profile.audio_overlay_legacy_3_3.audio_version_size));
    defer a.free(fake_33);
    @memset(fake_33, 'b');
    try tmp.dir.writeFile(io, .{ .sub_path = "dirB/ZenlessZoneZeroBeta_Data/Persistent/audio_version_persist", .data = fake_33 });

    const path_a = try std.fs.path.join(a, &.{ root, "dirA", "Eous.exe" });
    defer a.free(path_a);
    const path_b = try std.fs.path.join(a, &.{ root, "dirB", "Eous.exe" });
    defer a.free(path_b);

    var s: Settings = .{ .path = try a.dupe(u8, "unused"), .saved = .{ .launcher_path = path_a } };
    defer s.deinit(a);
    s.cancel();
    s.refreshClientCheck(a, io, path_a);
    try std.testing.expectEqual(@as(?u64, core.Profile.audio_overlay_default.audio_version_size), s.activeSavedClientCheck().?.cached_audio_version_size);

    // Browse dir B as draft only: draft check reflects B, saved check stays A.
    @memcpy(s.launcher_path[0..path_b.len], path_b);
    s.launcher_path[path_b.len] = 0;
    s.refreshDraftClientCheck(a, io, path_b);
    try std.testing.expectEqual(@as(?u64, core.Profile.audio_overlay_legacy_3_3.audio_version_size), s.client_check.cached_audio_version_size);
    try std.testing.expectEqual(@as(?u64, core.Profile.audio_overlay_default.audio_version_size), s.activeSavedClientCheck().?.cached_audio_version_size);

    // Cancel restores draft path and draft client_check back to A.
    s.cancel();
    try std.testing.expectEqualStrings(path_a, std.mem.sliceTo(&s.launcher_path, 0));
    try std.testing.expectEqual(@as(?u64, core.Profile.audio_overlay_default.audio_version_size), s.client_check.cached_audio_version_size);
    try std.testing.expectEqual(@as(?u64, core.Profile.audio_overlay_default.audio_version_size), s.activeSavedClientCheck().?.cached_audio_version_size);
}

test "poll settles training_override across page switches with token guard and bilingual result" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var host: core.Host = .{ .allocator = a, .io = io, .config_path = "unused", .view = .{ .state = .running } };
    var s: Settings = .{ .path = try a.dupe(u8, "unused") };
    defer s.deinit(a);

    const target: game_mod.Training.TrainingOverride = .{ .combat_pause = .{ .revision = .v3_1, .stage_index = 4 } };
    s.server_training_draft = target;
    s.server_pending_training_token = 7;
    try std.testing.expect(s.trainingPending());
    try std.testing.expect(s.busy());

    // While admin_pending is still true, poll does not clear pending.
    s.poll(&host, .{ .state = .running, .admin_pending = true, .admin_token = 7 });
    try std.testing.expect(s.trainingPending());

    // General settings feedback must remain isolated from VR training feedback.
    s.setResult(true, .{ "外观设置已保存。", "Appearance saved." }, .{});
    try std.testing.expectEqual(@as(u8, 0), s.training_message[0]);

    // When admin completes with matching token, poll settles without draw() and emits proper bilingual text.
    var completed: core.Snapshot = .{
        .state = .running,
        .admin_pending = false,
        .admin_ok = true,
        .admin_token = 7,
        .training_override = target,
    };
    _ = std.fmt.bufPrintSentinel(&completed.admin_result, "仅中文服务端原文", .{}, 0) catch unreachable;
    s.poll(&host, completed);
    try std.testing.expect(!s.trainingPending());
    try std.testing.expect(s.training_result_ok);
    try std.testing.expectEqualDeep(target, s.server_training_saved);
    try std.testing.expect(std.mem.indexOf(u8, std.mem.sliceTo(&s.training_message_en, 0), "VR training override updated") != null);
    try std.testing.expectEqualStrings("Appearance saved.", std.mem.sliceTo(&s.message_en, 0));

    // Mismatched newer token clears stale pending without adopting another panel's result.
    const prev_rev = s.training_result_revision;
    s.server_pending_training_token = 8;
    s.poll(&host, .{ .state = .running, .admin_pending = false, .admin_ok = false, .admin_token = 9 });
    try std.testing.expect(!s.trainingPending());
    try std.testing.expectEqual(prev_rev, s.training_result_revision);
}

test "rejects corrupt hotfix.zon without overwriting and rolls back hotfix.zon if phaethon.zon save fails" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);

    // 1. Corrupt hotfix.zon must cause clear/pin/apply to abort without touching disk bytes.
    const cfg_path = try std.fs.path.join(a, &.{ root, "phaethon.zon" });
    defer a.free(cfg_path);
    try core.Config.savePaths(a, io, cfg_path, .{ .audio_overlay_mode = .keep_current });
    const hotfix_path = try std.fs.path.join(a, &.{ root, "hotfix.zon" });
    defer a.free(hotfix_path);
    const corrupt_bytes = "<<<corrupt hotfix content>>>";
    try tmp.dir.writeFile(io, .{ .sub_path = "hotfix.zon", .data = corrupt_bytes });

    var host: core.Host = .{ .allocator = a, .io = io, .config_path = cfg_path };
    var s: Settings = .{ .path = try a.dupe(u8, "unused") };
    defer s.deinit(a);
    s.ensureServerLoaded(&host);

    try std.testing.expect(!s.clearHotfixOverlayIfNeeded(&host, hotfix_path, false));
    try std.testing.expect(!s.pinHotfixOverlay(&host, hotfix_path, core.Profile.audio_overlay_legacy_3_3));
    const valid_doc = try core.Hotfix.loadFile(a, io, "packaging/hotfix.zon");
    s.setAvailableHotfix(valid_doc);
    s.applyAvailableHotfix(&host);
    try std.testing.expect(!s.result_ok);
    const still_corrupt = try tmp.dir.readFileAlloc(io, "hotfix.zon", a, .limited(1024));
    defer a.free(still_corrupt);
    try std.testing.expectEqualStrings(corrupt_bytes, still_corrupt);

    // 2. Dual-write rollback: if phaethon.zon cannot be saved (invalid ZON on disk), hotfix.zon is rolled back.
    try tmp.dir.deleteFile(io, "hotfix.zon");
    try tmp.dir.writeFile(io, .{ .sub_path = "phaethon.zon", .data = "not valid zon" });
    s.server_audio_overlay_mode = .off;
    s.alignAudioOverlayToCached(&host, .overlay_3_3);
    try std.testing.expect(!s.result_ok);
    try std.testing.expectError(error.FileNotFound, tmp.dir.access(io, "hotfix.zon", .{}));
}

test "HotfixSnapshot.capture accepts exact max_source_bytes and rejects max_source_bytes + 1" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);

    const exact = try a.alloc(u8, core.Hotfix.max_source_bytes);
    defer a.free(exact);
    @memset(exact, 'a');
    try tmp.dir.writeFile(io, .{ .sub_path = "exact.zon", .data = exact });
    const exact_path = try std.fs.path.join(a, &.{ root, "exact.zon" });
    defer a.free(exact_path);

    var snap = try HotfixSnapshot.capture(a, io, exact_path);
    defer snap.deinit(a);
    try std.testing.expect(snap.existed);
    try std.testing.expectEqual(core.Hotfix.max_source_bytes, snap.bytes.?.len);

    const over = try a.alloc(u8, core.Hotfix.max_source_bytes + 1);
    defer a.free(over);
    @memset(over, 'a');
    try tmp.dir.writeFile(io, .{ .sub_path = "over.zon", .data = over });
    const over_path = try std.fs.path.join(a, &.{ root, "over.zon" });
    defer a.free(over_path);

    try std.testing.expectError(error.StreamTooLong, HotfixSnapshot.capture(a, io, over_path));
}

test "reduced_motion preference tracks dirty state, persists via saveAppearance and resets to default" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);
    const prefs_path = try std.fs.path.join(a, &.{ root, "pyrois-ui.zon" });
    defer a.free(prefs_path);

    var host: core.Host = .{ .allocator = a, .io = io, .config_path = "unused" };
    var s: Settings = .{ .path = try a.dupe(u8, prefs_path) };
    defer s.deinit(a);

    try std.testing.expect(!s.dirty());
    s.draft.reduced_motion = true;
    try std.testing.expect(s.dirty());
    s.cancel();
    try std.testing.expect(!s.dirty());
    try std.testing.expect(!s.draft.reduced_motion);

    try s.saveAppearance(&host, .dark, .en, true);
    try std.testing.expect(s.saved.reduced_motion);
    try std.testing.expect(s.draft.reduced_motion);
    try std.testing.expect(TestNative.reduced_motion);

    var reloaded = try prefs.load(a, io, prefs_path);
    defer reloaded.deinit();
    try std.testing.expect(reloaded.value.reduced_motion);
    try std.testing.expectEqual(prefs.Theme.dark, reloaded.value.theme);

    s.resetDefaults();
    try std.testing.expect(!s.draft.reduced_motion);
    try std.testing.expect(s.dirty());
    try s.saveAppearance(&host, .light, .auto, false);
    try std.testing.expect(!s.saved.reduced_motion);
    try std.testing.expect(!TestNative.reduced_motion);
}
