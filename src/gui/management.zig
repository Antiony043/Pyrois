const std = @import("std");
const core = @import("phaethon");
const game = @import("game");
const gui = @import("native.zig");
const i18n = @import("i18n.zig");
const tr = i18n.tr;
const Notifications = @import("notifications.zig");
const logging = @import("logging");
const Disc = @import("disc.zig");
const Names = @import("names.zig");
const PlayerState = @import("management_state.zig");
const Panel = @This();

const AvatarField = PlayerState.AvatarField;
const Weapon = std.meta.Child(@FieldType(game.Admin.Operation, "weapons"));
const max_weapon_batch = 40;
const Property = game.Player.Equipment.Property;
const nodes = core.schedule_nodes;
const Action = enum { avatar, weapons, discs, random_discs };
pub const Page = enum {
    avatar,
    discs,
    schedule,

    pub fn label(page: Page) [:0]const u8 {
        return switch (page) {
            .avatar => tr("角色与音擎", "Agents & W-Engines"),
            .discs => tr("驱动盘", "Drive Discs"),
            .schedule => tr("危局", "Deadly Assault"),
        };
    }
};
const Kind = enum {
    avatar,
    weapons,
    discs,
    random_discs,
    save,
    disconnect,
    schedule,
    operation_file,
    backup,

    fn label(kind: Kind) [:0]const u8 {
        return if (i18n.current == .en) kind.english() else kind.chinese();
    }

    fn chinese(kind: Kind) [:0]const u8 {
        return switch (kind) {
            .avatar => "编辑角色",
            .weapons => "创建音擎",
            .discs => "创建定制盘",
            .random_discs => "创建随机盘",
            .save => "保存玩家",
            .disconnect => "断开玩家",
            .schedule => "修改危局期号",
            .operation_file => "应用操作文件",
            .backup => "备份账号",
        };
    }

    fn english(kind: Kind) [:0]const u8 {
        return switch (kind) {
            .avatar => "Edit agent",
            .weapons => "Create W-Engines",
            .discs => "Create custom discs",
            .random_discs => "Create random discs",
            .save => "Save player",
            .disconnect => "Disconnect player",
            .schedule => "Change Deadly Assault rotation",
            .operation_file => "Apply operation file",
            .backup => "Back up account",
        };
    }
};
const Context = struct { page: Page, uid: ?u32, kind: Kind };
const Entry = struct {
    when_ms: i64,
    context: Context,
    ok: bool,
    original: bool,
    truncated: bool = false,
    chinese: [512:0]u8 = @splat(0),
    english: [512:0]u8 = @splat(0),

    fn matches(entry: *const Entry, page: ?Page, uid: ?u32) bool {
        if (page) |selected| if (entry.context.page != selected) return false;
        if (uid) |selected| if (entry.context.uid != selected) return false;
        return true;
    }
};
const History = struct {
    const capacity = 64;
    entries: [capacity]Entry = undefined,
    len: usize = 0,
    dropped: usize = 0,

    fn append(history: *History, entry: Entry) void {
        if (history.len == capacity) {
            // Failures retain their partial-effect explanation across later
            // successful operations. An all-failure history still stays bounded.
            const remove = for (history.entries, 0..) |old, index| {
                if (old.ok) break index;
            } else 0;
            std.mem.copyForwards(Entry, history.entries[remove .. capacity - 1], history.entries[remove + 1 ..]);
            history.len -= 1;
            history.dropped +|= 1;
        }
        history.entries[history.len] = entry;
        history.len += 1;
    }
};
const PlayerDraft = struct {
    random_discs: bool = false,
    search: [128:0]u8 = @splat(0),
    weapon_search: [128:0]u8 = @splat(0),
    weapon: Weapon = .{ .id = 0, .level = 60, .star = 5, .refine = 5 },
    weapon_count: u8 = 1,
    avatar_input: ?u32 = null,
    free_disc: bool = false,
    normal_disc: Disc.Normal = .{ .suit = 0 },
    custom_disc: Disc.Free = .{ .suit = 0 },
    disc_advanced: bool = false,
    free_omitted: [4]bool = @splat(false),
    suit: u32 = 31000,
    random_slot: ?u8 = null,
    disc_count_text: [12:0]u8 = blk: {
        var text: [12:0]u8 = @splat(0);
        text[0] = '1';
        break :blk text;
    },
};

ids: []u32 = &.{},
listed_player: ?u32 = null,
list_error: ?anyerror = null,
player: PlayerDraft = .{},
data: PlayerState = .{},
pending: ?enum { inspect, edit, save, other } = null,
pending_context: ?Context = null,
submitted_avatar: bool = false,
history: History = .{},
history_open: bool = false,
history_page_only: bool = true,
history_uid_only: bool = false,
notification: ?Entry = null,
page: Page = .avatar,
rotation_ids: [nodes.len][32:0]u8 = @splat(@splat(0)),
rotations: []game.Assets.Rotation = &.{},
rotations_loaded: bool = false,
local_error: [256:0]u8 = @splat(0),
local_error_en: [256:0]u8 = @splat(0),

pub fn deinit(panel: *Panel, allocator: std.mem.Allocator) void {
    panel.data.clearView(allocator);
    allocator.free(panel.ids);
    if (panel.rotations_loaded) allocator.free(panel.rotations);
    panel.rotations = &.{};
    panel.rotations_loaded = false;
}

const format = i18n.formatTruncate;

fn refreshAccounts(panel: *Panel, host: *core.Host, active: u32) void {
    const ids = host.accountIds(host.allocator) catch |err| {
        panel.list_error = err;
        return;
    };
    host.allocator.free(panel.ids);
    panel.ids = ids;
    panel.list_error = null;
    const next = preferredUid(ids, panel.data.uid, active);
    if (panel.data.uid != next) panel.selectUid(host, next);
}

fn preferredUid(ids: []const u32, selected: u32, active: u32) u32 {
    if (selected != 0 and std.mem.findScalar(u32, ids, selected) != null) return selected;
    if (active != 0 and std.mem.findScalar(u32, ids, active) != null) return active;
    return if (ids.len != 0) ids[0] else 0;
}

fn selectUid(panel: *Panel, host: *core.Host, uid: u32) void {
    const previous = panel.data.uid;
    panel.data.selectUid(host.allocator, uid);
    if (previous != 0 or uid == 0) panel.player = .{};
    panel.player.avatar_input = null;
    panel.local_error[0] = 0;
    if (uid != 0) panel.inspect(host);
}

fn inspect(panel: *Panel, host: *core.Host) void {
    panel.submit(host, .{ .inspect = panel.data.uid }, null) catch |err| {
        panel.data.failRead(host.allocator);
        panel.reportError(host, null, "读取玩家", "Read player", err);
    };
}

fn finishRequest(panel: *Panel, host: *core.Host, snapshot: core.Snapshot, closing: bool) void {
    const pending = panel.pending orelse return;
    if (snapshot.admin_pending) return;
    const context = panel.pending_context;
    panel.pending = null;
    panel.pending_context = null;
    if (context) |target| {
        const original = std.mem.sliceTo(&snapshot.admin_result, 0);
        panel.record(std.Io.Clock.real.now(host.io).toMilliseconds(), target, snapshot.admin_ok, original, original, true);
        if (target.kind == .schedule and snapshot.admin_ok) panel.rotation_ids = @splat(@splat(0));
    }
    switch (pending) {
        .inspect => {
            if (host.takePlayerView()) |view| {
                panel.data.accept(host.allocator, view) catch |err| {
                    panel.data.failRead(host.allocator);
                    panel.reportError(host, null, "载入玩家数据", "Load player data", err);
                };
            } else {
                panel.data.failRead(host.allocator);
                if (!snapshot.admin_ok) {
                    panel.local_error = snapshot.admin_result;
                    panel.local_error_en = snapshot.admin_result;
                }
            }
        },
        .edit, .save => {
            const same_player = if (context) |target| target.uid == panel.data.uid else false;
            if (same_player and pending == .edit and snapshot.admin_ok and panel.submitted_avatar) panel.data.editor.dirty = false;
            // A failed save or notification can follow an actual memory change.
            if (!closing and snapshot.state == .running and panel.data.uid != 0) panel.inspect(host);
        },
        .other => {},
    }
}

pub fn update(panel: *Panel, host: *core.Host, snapshot: core.Snapshot, closing: bool) void {
    // A stop can finish the outstanding command with a failure. Consume its
    // confirmed result before clearing the service-dependent editor state.
    panel.finishRequest(host, snapshot, closing);
    if (snapshot.state != .running) {
        if (panel.pending != null) return;
        if (panel.listed_player != null or panel.hasScheduleDraft() or panel.data.uid != 0 or panel.rotations_loaded) {
            panel.deinit(host.allocator);
            panel.* = .{
                .page = panel.page,
                .history = panel.history,
                .history_open = panel.history_open,
                .history_page_only = panel.history_page_only,
                .history_uid_only = panel.history_uid_only,
                .notification = panel.notification,
            };
        }
    }
}

fn editOperationKind(panel: *const Panel, operation: game.Admin.Operation) Kind {
    return switch (operation) {
        .avatar => .avatar,
        .weapons => .weapons,
        .discs => if (panel.player.random_discs) .random_discs else .discs,
    };
}

fn record(panel: *Panel, when_ms: i64, context: Context, ok: bool, chinese: []const u8, english: []const u8, original: bool) void {
    var entry: Entry = .{ .when_ms = when_ms, .context = context, .ok = ok, .original = original };
    const shortened_chinese = Notifications.copyText(&entry.chinese, chinese);
    const shortened_english = Notifications.copyText(&entry.english, english);
    entry.truncated = shortened_chinese or shortened_english;
    panel.history.append(entry);
    panel.notification = entry;
}

/// Main calls after update and after drawing to include synchronous rejections.
pub fn flushNotification(panel: *Panel, notifications: *Notifications, now_ms: i64) void {
    const entry = panel.notification orelse return;
    panel.notification = null;
    var chinese: [1024]u8 = undefined;
    var english: [1024]u8 = undefined;
    const target = entry.context.uid;
    if (entry.ok) {
        const result: struct { []const u8, []const u8 } = switch (entry.context.kind) {
            .avatar => .{ "角色已修改", "Agent updated" },
            .weapons => .{ "音擎已创建", "W-Engines created" },
            .discs, .random_discs => .{ "驱动盘已创建", "Drive Discs created" },
            .schedule => .{ "危局期号已保存，重登生效", "Rotation saved. Sign in again to apply." },
            .save => .{ "账号已保存", "Account saved" },
            .disconnect => .{ "玩家已断开", "Player disconnected" },
            .backup => .{ "账号已备份", "Account backed up" },
            .operation_file => .{ "操作已应用", "Changes applied" },
        };
        const zh = if (target) |uid| i18n.bufPrintTruncate(&chinese, "{s} · UID {d}", .{ result[0], uid }) else result[0];
        const en = if (target) |uid| i18n.bufPrintTruncate(&english, "{s} / UID {d}", .{ result[1], uid }) else result[1];
        notifications.publish(.management, true, zh, en, now_ms);
        return;
    }
    const zh = if (target) |uid|
        i18n.bufPrintTruncate(&chinese, "UID {d} · {s}\n{s}{s}", .{ uid, entry.context.kind.chinese(), if (entry.original) "服务原文：" else "", std.mem.sliceTo(&entry.chinese, 0) })
    else
        i18n.bufPrintTruncate(&chinese, "全局 · {s}\n{s}{s}", .{ entry.context.kind.chinese(), if (entry.original) "服务原文：" else "", std.mem.sliceTo(&entry.chinese, 0) });
    const en = if (target) |uid|
        i18n.bufPrintTruncate(&english, "UID {d} / {s}\n{s}{s}", .{ uid, entry.context.kind.english(), if (entry.original) "Original service message: " else "", std.mem.sliceTo(&entry.english, 0) })
    else
        i18n.bufPrintTruncate(&english, "Global / {s}\n{s}{s}", .{ entry.context.kind.english(), if (entry.original) "Original service message: " else "", std.mem.sliceTo(&entry.english, 0) });
    notifications.publish(.management, entry.ok, zh, en, now_ms);
}

fn drawEntry(entry: *const Entry) void {
    var buffer: [256]u8 = undefined;
    var time: [40]u8 = undefined;
    const status = if (entry.ok) tr("已完成", "Completed") else tr("失败", "Failed");
    const title = if (entry.context.uid) |uid|
        i18n.bufPrintTruncateZ(&buffer, "{s} / UID {d} / {s} / {s}", .{ logging.formatTime(&time, entry.when_ms), uid, entry.context.kind.label(), status })
    else
        i18n.bufPrintTruncateZ(&buffer, "{s} / {s} / {s} / {s}", .{ logging.formatTime(&time, entry.when_ms), tr("全局", "Global"), entry.context.kind.label(), status });
    gui.pyrois_gui_text_wrapped(title.ptr, title.len);
    if (entry.original) gui.pyrois_gui_text(tr("详情：", "Details:"));
    const message = std.mem.sliceTo(if (i18n.current == .en) &entry.english else &entry.chinese, 0);
    if (message.len == 0) gui.pyrois_gui_text(tr("无额外说明。", "No additional details.")) else gui.pyrois_gui_text_wrapped(message.ptr, message.len);
    if (entry.truncated) gui.pyrois_gui_text(tr("（内容过长已截断）", "(Truncated)"));
}

fn drawHistoryModal(panel: *Panel, trigger_open: bool) void {
    const popup_id = tr("操作历史###management-history", "Operation history###management-history");
    if (trigger_open) gui.pyrois_gui_open_popup(popup_id);
    if (!panel.history_open) return;
    if (!gui.pyrois_gui_begin_sized_popup(popup_id, 640, 440, &panel.history_open)) return;
    defer gui.pyrois_gui_end_popup();
    if (panel.history.len == 0) {
        gui.pyrois_gui_muted(tr("本次会话暂无修改记录。", "No operations recorded in this session yet."));
    } else {
        var buffer: [160]u8 = undefined;
        gui.pyrois_gui_checkbox(tr("仅当前子页###history_page", "Current subpage only###history_page"), &panel.history_page_only);
        gui.pyrois_gui_same_line();
        gui.pyrois_gui_checkbox(tr("仅当前 UID###history_uid", "Current UID only###history_uid"), &panel.history_uid_only);
        const summary = format(&buffer, "保留最近 {d} 条（已淘汰 {d} 条）", "Showing {d} recent entries ({d} older dropped)", .{ panel.history.len, panel.history.dropped });
        gui.pyrois_gui_muted(summary);
        const visible = gui.pyrois_gui_begin_details_body();
        defer gui.pyrois_gui_end_child();
        if (visible) {
            var count: usize = 0;
            var index = panel.history.len;
            while (index > 0) {
                index -= 1;
                const entry = &panel.history.entries[index];
                if (!entry.matches(if (panel.history_page_only) panel.page else null, if (panel.history_uid_only) panel.data.uid else null)) continue;
                if (count != 0) gui.pyrois_gui_separator();
                drawEntry(entry);
                count += 1;
            }
            if (count == 0) gui.pyrois_gui_muted(tr("没有符合筛选条件的记录。", "No records match the current filters."));
        }
    }
    if (gui.pyrois_gui_form_button(tr("关闭", "Close"), 84, .primary, false)) {
        panel.history_open = false;
        gui.pyrois_gui_close_popup();
    }
}

pub fn draw(panel: *Panel, host: *core.Host, snapshot: core.Snapshot, closing: bool) void {
    const running = snapshot.state == .running;
    const busy = closing or snapshot.admin_pending or panel.pending != null;
    const global_scope = panel.page == .schedule;
    if (running and !busy and !global_scope and panel.listed_player != snapshot.player_uid) {
        panel.listed_player = snapshot.player_uid;
        panel.refreshAccounts(host, snapshot.player_uid);
    }

    gui.pyrois_gui_heading(panel.page.label());
    var header_buf: [224]u8 = undefined;
    if (!global_scope) {
        const uid = panel.data.uid;
        const selectable = running and panel.list_error == null and panel.ids.len != 0 and !busy and panel.pending == null;
        const selected = if (!running)
            tr("服务器未运行", "Server offline")
        else if (panel.list_error != null)
            tr("读取失败", "Read failed")
        else if (panel.ids.len == 0)
            tr("暂无玩家", "No players")
        else if (uid == 0)
            tr("请选择玩家", "Select a player")
        else
            uidLabel(&header_buf, uid, snapshot);
        gui.pyrois_gui_begin_disabled(!selectable);
        if (gui.pyrois_gui_control_toolbar_combo(tr("目标玩家###target-player", "Player###target-player"), selected, 210)) {
            defer gui.pyrois_gui_end_control_toolbar_combo();
            for (panel.ids) |id| {
                if (gui.pyrois_gui_selectable(uidLabel(&header_buf, id, snapshot), id == uid) and id != uid) panel.selectUid(host, id);
            }
        }
        gui.pyrois_gui_end_disabled();
        gui.pyrois_gui_begin_disabled(!running or busy or panel.pending != null);
        if (gui.pyrois_gui_control_fits_beside(72)) gui.pyrois_gui_control_inline(8);
        if (gui.pyrois_gui_action_button(tr("刷新", "Refresh"), .ghost, 72, 0)) panel.refreshTarget(host, snapshot.player_uid);
        gui.pyrois_gui_end_disabled();
    } else {
        gui.pyrois_gui_control_inline(14);
        gui.pyrois_gui_inline_muted(tr("全局生效（当前数据目录）", "Global scope (active data folder)"));
    }
    var open_history = false;
    if (gui.pyrois_gui_control_fits_beside(78)) gui.pyrois_gui_control_inline(8);
    if (gui.pyrois_gui_action_button(tr("操作历史###management_history_toggle", "History###management_history_toggle"), .ghost, 78, 0)) {
        panel.history_open = true;
        open_history = true;
    }
    panel.drawHistoryModal(open_history);
    if (panel.list_error) |err| {
        gui.pyrois_gui_muted(format(&header_buf, "玩家名单读取失败（{t}），请点「刷新」重试。", "Could not read player list ({t}). Click Refresh.", .{err}));
    } else if (panel.local_error[0] != 0) {
        const err_text = std.mem.sliceTo(if (i18n.current == .en) &panel.local_error_en else &panel.local_error, 0);
        gui.pyrois_gui_status_text(err_text.ptr, err_text.len, .failure);
    }
    gui.pyrois_gui_control_gap(6);

    const scroll = gui.pyrois_gui_begin_control_scroll();
    defer gui.pyrois_gui_end_child();
    if (!scroll) return;
    const ready = running and !closing and !snapshot.admin_pending and panel.pending == null and (global_scope or (panel.list_error == null and panel.data.view != null));
    if (panel.page == .avatar) {
        {
            const visible = gui.pyrois_gui_begin_control_card("agent-editor", 0, 18, 14);
            defer gui.pyrois_gui_end_control_card();
            if (visible) {
                gui.pyrois_gui_section_title(tr("角色属性修改", "Edit Agent Attributes"));
                gui.pyrois_gui_control_gap(4);
                gui.pyrois_gui_begin_disabled(busy);
                defer gui.pyrois_gui_end_disabled();
                panel.drawAction(host, .avatar, ready, running) catch |err| panel.reportError(host, .avatar, "编辑角色", "Edit agent", err);
            }
        }
        gui.pyrois_gui_control_gap(10);
        {
            const visible = gui.pyrois_gui_begin_control_card("weapon-editor", 0, 18, 14);
            defer gui.pyrois_gui_end_control_card();
            if (visible) {
                gui.pyrois_gui_section_title(tr("批量创建音擎", "Create W-Engines"));
                gui.pyrois_gui_control_gap(4);
                gui.pyrois_gui_begin_disabled(busy);
                defer gui.pyrois_gui_end_disabled();
                panel.drawAction(host, .weapons, ready, running) catch |err| panel.reportError(host, .weapons, "创建音擎", "Create W-Engines", err);
            }
        }
        if (host.admin_path) |file| {
            gui.pyrois_gui_control_gap(10);
            const visible = gui.pyrois_gui_begin_control_card("admin-file-editor", 0, 18, 14);
            defer gui.pyrois_gui_end_control_card();
            if (visible) {
                gui.pyrois_gui_begin_disabled(busy or !ready);
                defer gui.pyrois_gui_end_disabled();
                gui.pyrois_gui_text_wrapped(file.ptr, file.len);
                if (gui.pyrois_gui_form_button(tr("应用操作文件", "Apply operation file"), 120, .ghost, false)) panel.applyFile(host, file) catch |err| panel.reportError(host, .operation_file, "应用操作文件", "Apply operation file", err);
            }
        }
    } else {
        {
            const visible = gui.pyrois_gui_begin_control_card("editor", 0, 18, 14);
            defer gui.pyrois_gui_end_control_card();
            if (visible) {
                gui.pyrois_gui_section_title(if (panel.page == .discs) tr("创建驱动盘", "Create Drive Disc") else tr("修改期号", "Edit rotation"));
                gui.pyrois_gui_begin_disabled(busy);
                defer gui.pyrois_gui_end_disabled();
                if (panel.page == .schedule) {
                    gui.pyrois_gui_control_gap(2);
                    panel.drawSchedule(host, snapshot, ready) catch |err| panel.reportError(host, .schedule, "全局日程", "Edit schedule", err);
                } else {
                    if (!panel.player.random_discs) {
                        gui.pyrois_gui_control_inline(20);
                        const was_free = panel.player.free_disc;
                        gui.pyrois_gui_checkbox(tr("自由模式", "Free mode"), &panel.player.free_disc);
                        if (!was_free and panel.player.free_disc) seedFreeDraft(&panel.player);
                        if (was_free and !panel.player.free_disc and panel.player.normal_disc.suit == 0) {
                            panel.player.normal_disc.suit = panel.player.custom_disc.suit;
                            panel.player.normal_disc.slot = panel.player.custom_disc.slot;
                            updateMain(&panel.player.normal_disc);
                        }
                    }
                    gui.pyrois_gui_control_gap(2);
                    const disc_action: Action = if (panel.player.random_discs) .random_discs else .discs;
                    const disc_kind: Kind = if (panel.player.random_discs) .random_discs else .discs;
                    panel.drawAction(host, disc_action, ready, running) catch |err| panel.reportError(host, disc_kind, "创建驱动盘", "Create Drive Discs", err);
                    if (panel.player.free_disc and !panel.player.random_discs) {
                        if (gui.pyrois_gui_form_button(tr("高级数值###free_disc_advanced", "Advanced values###free_disc_advanced"), 96, .ghost, true)) panel.player.disc_advanced = !panel.player.disc_advanced;
                    }
                    if (gui.pyrois_gui_form_button(if (panel.player.random_discs) tr("返回定制驱动盘", "Back to custom discs") else tr("批量随机盘…", "Random disc batch…"), 120, .ghost, true)) panel.player.random_discs = !panel.player.random_discs;
                    if (host.admin_path) |file| {
                        gui.pyrois_gui_begin_disabled(!ready);
                        defer gui.pyrois_gui_end_disabled();
                        gui.pyrois_gui_text_wrapped(file.ptr, file.len);
                        if (gui.pyrois_gui_form_button(tr("应用操作文件", "Apply operation file"), 120, .ghost, false)) panel.applyFile(host, file) catch |err| panel.reportError(host, .operation_file, "应用操作文件", "Apply operation file", err);
                    }
                }
            }
        }
    }
}

fn refreshTarget(panel: *Panel, host: *core.Host, active: u32) void {
    const previous = panel.data.uid;
    panel.refreshAccounts(host, active);
    // selectUid already attempted the read if the list changed the selection.
    if (panel.list_error == null and previous != 0 and panel.data.uid == previous and panel.pending == null) panel.inspect(host);
}

pub fn selectPage(panel: *Panel, page: Page) void {
    if (panel.page == page) return;
    panel.page = page;
    panel.player.search[0] = 0;
    panel.player.weapon_search[0] = 0;
}

fn uidLabel(buffer: []u8, uid: u32, snapshot: core.Snapshot) [:0]const u8 {
    const status = if (snapshot.online and uid == snapshot.player_uid) tr("在线", "Online") else tr("离线", "Offline");
    return i18n.bufPrintTruncateZ(buffer, "UID {d} · {s}###uid{d}", .{ uid, status, uid });
}

fn reportError(panel: *Panel, host: *core.Host, kind: ?Kind, comptime chinese: []const u8, comptime english: []const u8, err: anyerror) void {
    if (panel.page != .schedule) {
        _ = i18n.bufPrintTruncateZ(&panel.local_error, "UID {d} " ++ chinese ++ "未提交：{t}", .{ panel.data.uid, err });
        _ = i18n.bufPrintTruncateZ(&panel.local_error_en, "UID {d}: " ++ english ++ " was not submitted: {t}", .{ panel.data.uid, err });
    } else {
        _ = i18n.bufPrintTruncateZ(&panel.local_error, chinese ++ "未提交：{t}", .{err});
        _ = i18n.bufPrintTruncateZ(&panel.local_error_en, english ++ " was not submitted: {t}", .{err});
    }
    if (kind) |operation| panel.record(std.Io.Clock.real.now(host.io).toMilliseconds(), .{
        .page = panel.page,
        .uid = if (operation == .schedule) null else panel.data.uid,
        .kind = operation,
    }, false, std.mem.sliceTo(&panel.local_error, 0), std.mem.sliceTo(&panel.local_error_en, 0), false);
}

fn submit(panel: *Panel, host: *core.Host, cmd: core.ManagementCommand, override_kind: ?Kind) !void {
    try host.submit(cmd);
    panel.pending = switch (cmd) {
        .inspect => .inspect,
        .edit => .edit,
        .save => .save,
        .kick, .schedule, .backup => .other,
        .delete_account, .training_override, .practice_override, .apply_loadout, .cleanup_discs => unreachable,
    };
    panel.pending_context = switch (cmd) {
        .inspect => null,
        .edit => |edit| .{ .page = panel.page, .uid = edit.uid, .kind = override_kind.? },
        .save => |uid| .{ .page = panel.page, .uid = uid, .kind = .save },
        .kick => |uid| .{ .page = panel.page, .uid = uid, .kind = .disconnect },
        .schedule => .{ .page = .schedule, .uid = null, .kind = .schedule },
        .backup => |req| .{ .page = panel.page, .uid = req.uid, .kind = .backup },
        .delete_account, .training_override, .practice_override, .apply_loadout, .cleanup_discs => unreachable,
    };
    panel.local_error[0] = 0;
}

fn applyFile(panel: *Panel, host: *core.Host, path: []const u8) !void {
    const bytes = try std.Io.Dir.cwd().readFileAlloc(host.io, path, host.allocator, .limited(128 * 1024 + 1));
    defer host.allocator.free(bytes);
    if (bytes.len > 128 * 1024) return error.StreamTooLong;
    try panel.submit(host, .{ .edit = .{ .uid = panel.data.uid, .source = bytes } }, .operation_file);
    panel.submitted_avatar = false;
}

fn sendEdit(panel: *Panel, host: *core.Host, operation: game.Admin.Operation) !void {
    var bytes = std.Io.Writer.Allocating.init(host.allocator);
    defer bytes.deinit();
    try std.zon.stringify.serialize(game.Admin.Request{ .uid = panel.data.uid, .operation = operation }, .{ .whitespace = false }, &bytes.writer);
    try panel.submit(host, .{ .edit = .{ .uid = panel.data.uid, .source = bytes.written() } }, panel.editOperationKind(operation));
    panel.submitted_avatar = operation == .avatar;
}

fn drawAction(panel: *Panel, host: *core.Host, action: Action, ready: bool, running: bool) !void {
    const p = &panel.player;
    switch (action) {
        .avatar => {
            panel.chooseAvatar();
            const avatar = if (p.avatar_input == null) panel.data.avatar() else null;
            const editor = &panel.data.editor;
            const previous_field = editor.field;
            const previous_skill = editor.skill;
            chooseField(tr("修改项目", "Attribute"), &editor.field, .{
                .level = tr("角色等级", "Agent level"),
                .talents = tr("影画解锁数", "Unlocked Mindscapes"),
                .skill = tr("技能等级", "Skill level"),
                .skin = tr("角色时装", "Agent outfit"),
                .awakening = tr("特殊觉醒", "Special awakening"),
                .favorite = tr("收藏角色", "Favorite agent"),
            }, 175, true);
            if (editor.field == .skill) chooseField(tr("技能", "Skill"), &editor.skill, .{
                .common = tr("普通攻击", "Basic Attack"),
                .special = tr("特殊技", "Special Attack"),
                .evade = tr("闪避", "Dodge"),
                .cooperate = tr("连携技", "Chain Attack"),
                .unique = tr("终结技", "Ultimate"),
                .core = tr("核心技", "Core Skill"),
                .assist = tr("支援技", "Assist"),
            }, 135, true);
            if (avatar) |item| if (editor.field != previous_field or editor.skill != previous_skill) editor.fill(item);
            if (editor.field == .favorite) {
                gui.pyrois_gui_begin_disabled(avatar == null);
                defer gui.pyrois_gui_end_disabled();
                const before = editor.favorite;
                _ = gui.pyrois_gui_control_checkbox(tr("已收藏", "Favorite"), &editor.favorite, true);
                if (avatar) |item| if (before != editor.favorite) {
                    editor.dirty = editor.favorite != item.favorite;
                };
            } else {
                if (gui.pyrois_gui_control_number(tr("数值", "Value"), if (avatar != null) &editor.value else null, 125, true, avatar == null)) {
                    if (avatar) |item| editor.dirty = editor.value != editor.current(item);
                }
            }
            var buffer: [180]u8 = undefined;
            if (p.avatar_input != null) {
                gui.pyrois_gui_muted(tr("所选账号中未找到这个角色 ID。", "This account does not own the selected agent ID."));
            } else if (avatar) |item| {
                const name = Names.lookup(.avatar, @backingInt(item.id)) orelse tr("未知角色", "Unknown agent");
                const range: [:0]const u8 = switch (editor.field) {
                    .level => tr("范围 1–60", "Range 1–60"),
                    .talents => tr("范围 0–6", "Range 0–6"),
                    .skill => if (editor.skill == .core) tr("范围 1–7", "Range 1–7") else tr("范围 1–12", "Range 1–12"),
                    else => "",
                };
                if (editor.field == .favorite) {
                    const fav_state = if (item.favorite) tr("当前已收藏", "Currently favorite") else tr("当前未收藏", "Not favorite");
                    gui.pyrois_gui_muted(format(&buffer, "{s}  ·  {s}", "{s}  ·  {s}", .{ name, fav_state }));
                } else if (range.len != 0) {
                    gui.pyrois_gui_muted(format(&buffer, "{s}  ·  {s}  ·  当前值：{d}", "{s}  ·  {s}  ·  Current: {d}", .{ name, range, editor.current(item) }));
                } else {
                    gui.pyrois_gui_muted(format(&buffer, "{s}  ·  当前值：{d}", "{s}  ·  Current: {d}", .{ name, editor.current(item) }));
                }
            } else {
                gui.pyrois_gui_muted(tr("范围：等级 1–60 · 影画 0–6 · 技能 1–12（核心技 1–7）。", "Ranges: Level 1–60 · Mindscapes 0–6 · Skills 1–12 (Core 1–7)."));
            }
            gui.pyrois_gui_control_gap(2);
            const in_range = switch (editor.field) {
                .level => editor.value >= 1 and editor.value <= 60,
                .talents => editor.value <= 6,
                .skill => editor.value >= 1 and editor.value <= @as(u32, if (editor.skill == .core) 7 else 12),
                else => true,
            };
            gui.pyrois_gui_begin_disabled(!ready or avatar == null or !editor.dirty or !in_range);
            const apply = gui.pyrois_gui_action_button(tr("修改###apply_agent", "Modify###apply_agent"), .primary, 100, 32);
            gui.pyrois_gui_end_disabled();
            if (avatar) |item| if (editor.dirty) {
                gui.pyrois_gui_same_line();
                if (gui.pyrois_gui_form_button(tr("恢复当前值###reset_agent", "Reset###reset_agent"), 84, .ghost, false)) editor.fill(item);
            };
            if (!running) {
                gui.pyrois_gui_same_line();
                gui.pyrois_gui_inline_muted(tr("服务器未运行", "Server stopped"));
            }
            if (apply and avatar != null) {
                const field: AvatarField = switch (editor.field) {
                    .skill => .{ .skill = .{ .kind = editor.skill, .level = editor.value } },
                    .favorite => .{ .favorite = editor.favorite },
                    inline else => |tag| @unionInit(AvatarField, @tagName(tag), editor.value),
                };
                try panel.sendEdit(host, .{ .avatar = .{ .id = editor.avatar_id, .field = field } });
            }
        },
        .weapons => {
            panel.pickWeapon();
            gui.pyrois_gui_weapon_count(tr("件数", "Count"), &p.weapon_count, max_weapon_batch);
            gui.pyrois_gui_control_byte(tr("等级（1–60）", "Level (1–60)"), &p.weapon.level, 140, false);
            gui.pyrois_gui_control_byte(tr("突破阶段（1–5）", "Promotion (1–5)"), &p.weapon.star, 140, true);
            gui.pyrois_gui_control_byte(tr("叠影（1–5）", "Refinement (1–5)"), &p.weapon.refine, 140, true);
            var wbuf: [160]u8 = undefined;
            if (p.weapon.id == 0 or Names.isBRankWeapon(p.weapon.id)) {
                gui.pyrois_gui_muted(tr("请选择 A 级或 S 级音擎模板。", "Choose an A-Rank or S-Rank W-Engine template."));
            } else {
                const wname = Names.lookup(.weapon, p.weapon.id) orelse tr("未知音擎", "Unknown W-Engine");
                gui.pyrois_gui_muted(format(&wbuf, "{s}  (模板 ID {d})", "{s}  (Template ID {d})", .{ wname, p.weapon.id }));
            }
            gui.pyrois_gui_control_gap(2);
            const count = weaponBatchCount(p);
            gui.pyrois_gui_begin_disabled(!ready or count == null);
            const create = gui.pyrois_gui_action_button(tr("创建###create_weapons", "Create###create_weapons"), .primary, 100, 32);
            gui.pyrois_gui_end_disabled();
            if (!running) {
                gui.pyrois_gui_same_line();
                gui.pyrois_gui_inline_muted(tr("服务器未运行", "Server stopped"));
            }
            if (create) {
                const items: [max_weapon_batch]Weapon = @splat(p.weapon);
                try panel.sendEdit(host, .{ .weapons = items[0..count.?] });
            }
        },
        .discs => {
            var properties: [5]Property = undefined;
            const free = &p.custom_disc;
            const normal = &p.normal_disc;
            chooseSet(if (p.free_disc) &free.suit else &normal.suit);
            const slot = if (p.free_disc) &free.slot else &normal.slot;
            const previous_slot = slot.*;
            gui.pyrois_gui_begin_disabled((if (p.free_disc) free.suit else normal.suit) == 0);
            chooseSlot(slot);
            gui.pyrois_gui_end_disabled();
            if (!p.free_disc and previous_slot != slot.*) updateMain(normal);
            const count = drawDiscCount(p);
            const spec = if (p.free_disc) drawFreeDisc(p, &properties) else drawNormalDisc(normal, &properties);
            gui.pyrois_gui_control_gap(0);
            gui.pyrois_gui_begin_disabled(!ready or count == null or spec == null);
            const create = gui.pyrois_gui_action_button(tr("创建###create_custom_discs", "Create###create_custom_discs"), .primary, 100, 32);
            gui.pyrois_gui_end_disabled();
            if (!running) {
                gui.pyrois_gui_same_line();
                gui.pyrois_gui_inline_muted(tr("服务器未运行", "Server stopped"));
            }
            if (create) {
                const items: [40]game.Admin.DiscSpec = @splat(spec.?);
                try panel.sendEdit(host, .{ .discs = items[0..count.?] });
            }
        },
        .random_discs => {
            chooseSet(&p.suit);
            const count = drawDiscCount(p);
            gui.pyrois_gui_control_gap(2);
            drawRandomSlotButtons(&p.random_slot);
            gui.pyrois_gui_control_gap(2);
            var desc_buf: [256]u8 = undefined;
            if (p.random_slot) |slot| {
                gui.pyrois_gui_text(format(&desc_buf, "每张为所选套装的 {d} 号位 15 级 S 级盘，主副词条随机分配，副词条合计强化 4–5 次。", "Each disc is a level 15 S-Rank slot {d} disc from this set, with random stats and 4–5 total substat upgrades.", .{slot}));
            } else {
                gui.pyrois_gui_text(tr("每张为所选套装的 15 级 S 级盘，槽位、主副词条随机分配，副词条合计强化 4–5 次。", "Each disc is a level 15 S-Rank disc from this set, with random slot, stats, and 4–5 total substat upgrades."));
            }
            gui.pyrois_gui_begin_disabled(!ready or count == null or p.suit == 0 or p.suit % 100 != 0);
            const create = gui.pyrois_gui_action_button(tr("提交创建随机盘###create_random_discs", "Create random discs###create_random_discs"), .primary, 130, 32);
            gui.pyrois_gui_end_disabled();
            if (!running) {
                gui.pyrois_gui_same_line();
                gui.pyrois_gui_inline_muted(tr("服务器未运行", "Server stopped"));
            }
            if (create) {
                var seed: u64 = undefined;
                host.io.random(std.mem.asBytes(&seed));
                var prng = std.Random.DefaultPrng.init(seed);
                var items: [40]game.Admin.DiscSpec = undefined;
                var props: [40][5]Property = undefined;
                for (items[0..count.?], props[0..count.?]) |*item, *dst| item.* = try Disc.random(prng.random(), p.suit, p.random_slot, dst);
                try panel.sendEdit(host, .{ .discs = items[0..count.?] });
            }
        },
    }
}

fn matchesEntry(search: []const u8, chs: ?[:0]const u8, en: ?[:0]const u8, id: u32) bool {
    if (search.len == 0) return true;
    if (chs) |n| if (std.ascii.findIgnoreCase(n, search) != null) return true;
    if (en) |n| if (std.ascii.findIgnoreCase(n, search) != null) return true;
    var buffer: [32]u8 = undefined;
    const digits = i18n.bufPrintTruncate(&buffer, "{d}", .{id});
    return std.mem.find(u8, digits, search) != null;
}

fn entryLabel(buffer: []u8, name: ?[:0]const u8, id: u32) [:0]const u8 {
    return i18n.bufPrintTruncateZ(buffer, "{s} · ID {d}###template{d}", .{ name orelse tr("未知名称", "Unknown name"), id, id });
}

fn chooseField(label: [:0]const u8, selected: anytype, names: std.enums.EnumFieldStruct(@TypeOf(selected.*), [:0]const u8, null), width: f32, beside: bool) void {
    const E = @TypeOf(selected.*);
    const labels = std.enums.EnumArray(E, [:0]const u8).init(names);
    if (!gui.pyrois_gui_control_combo(label, labels.get(selected.*), width, beside)) return;
    defer gui.pyrois_gui_end_control_combo();
    inline for (std.meta.tags(E)) |tag| {
        if (gui.pyrois_gui_selectable(labels.get(tag), selected.* == tag)) selected.* = tag;
    }
}

fn toggleRandomSlot(selected: *?u8, slot: ?u8) void {
    if (slot == null or selected.* == slot) {
        selected.* = null;
    } else {
        selected.* = slot;
    }
}

fn drawRandomSlotButtons(selected: *?u8) void {
    gui.pyrois_gui_muted(tr("固定位置（可选，不选则随机 1–6 号位）", "Fixed slot (optional; unselected rolls slots 1–6)"));
    if (gui.pyrois_gui_form_button(tr("随机###random-slot-any", "Random###random-slot-any"), 64, if (selected.* == null) .primary else .ghost, false)) {
        toggleRandomSlot(selected, null);
    }
    const labels = [_][:0]const u8{
        "1###random-slot-1",
        "2###random-slot-2",
        "3###random-slot-3",
        "4###random-slot-4",
        "5###random-slot-5",
        "6###random-slot-6",
    };
    for (labels, 1..) |label, idx| {
        const slot: u8 = @intCast(idx);
        if (gui.pyrois_gui_form_button(label, 40, if (selected.* == slot) .primary else .ghost, true)) {
            toggleRandomSlot(selected, slot);
        }
    }
}

fn batchCount(text: []const u8) ?usize {
    const input = std.mem.trim(u8, text, " \t");
    if (input.len == 0) return 1;
    const count = std.fmt.parseInt(usize, input, 10) catch return null;
    return if (count > 0 and count <= 40) count else null;
}

fn drawDiscCount(p: *PlayerDraft) ?usize {
    gui.pyrois_gui_control_decimal_text(tr("件数", "Count"), &p.disc_count_text, p.disc_count_text.len + 1, 80, true);
    const count = batchCount(std.mem.sliceTo(&p.disc_count_text, 0));
    if (count == null) gui.pyrois_gui_muted(tr("件数须为 1–40，留空为 1。", "Enter 1–40 items, or leave blank for one."));
    return count;
}

fn weaponBatchCount(p: *const PlayerDraft) ?usize {
    if (p.weapon.id == 0 or Names.isBRankWeapon(p.weapon.id) or p.weapon_count == 0 or p.weapon_count > max_weapon_batch) return null;
    if (p.weapon.level == 0 or p.weapon.level > 60 or p.weapon.star == 0 or p.weapon.star > 5 or p.weapon.refine == 0 or p.weapon.refine > 5) return null;
    return p.weapon_count;
}

fn pickWeapon(panel: *Panel) void {
    const draft = &panel.player;
    var changed = false;
    const popup = tr("选择音擎###weapon-picker", "Choose W-Engine###weapon-picker");
    if (gui.pyrois_gui_control_pick_id(tr("音擎模板 ID", "W-Engine template ID"), tr("选择…", "Choose…"), &draft.weapon.id, 200, &changed)) {
        draft.weapon_search[0] = 0;
        gui.pyrois_gui_open_popup(popup);
    }
    var open = true;
    if (!gui.pyrois_gui_begin_sized_popup(popup, 460, 386, &open)) return;
    defer gui.pyrois_gui_end_popup();
    gui.pyrois_gui_picker_search(tr("搜索名称或 ID", "Search name or ID"), &draft.weapon_search, draft.weapon_search.len + 1);
    var buffer: [256]u8 = undefined;
    const visible = gui.pyrois_gui_begin_details_body();
    var choices = Names.byDescendingId(.weapon);
    var found = false;
    const search = std.mem.sliceTo(&draft.weapon_search, 0);
    if (visible) while (choices.next()) |entry| {
        if (Names.isBRankWeapon(entry.id) or !matchesEntry(search, entry.chs, entry.en, entry.id)) continue;
        found = true;
        if (gui.pyrois_gui_selectable(entryLabel(&buffer, entry.label(Names.currentLocale()), entry.id), draft.weapon.id == entry.id)) {
            draft.weapon.id = entry.id;
            gui.pyrois_gui_close_popup();
        }
    };
    if (visible and !found) gui.pyrois_gui_muted(tr("没有匹配的音擎。试试其他名称或 ID。", "No matching W-Engines. Try another name or ID."));
    gui.pyrois_gui_end_child();
    if (gui.pyrois_gui_form_button(tr("取消", "Cancel"), 84, .ghost, false)) gui.pyrois_gui_close_popup();
}

fn chooseAvatar(panel: *Panel) void {
    const editor = &panel.data.editor;
    const draft = &panel.player;
    const popup = tr("选择角色###agent-picker", "Choose agent###agent-picker");
    var id = draft.avatar_input orelse if (panel.data.view != null) editor.avatar_id else 0;
    var changed = false;
    if (gui.pyrois_gui_control_pick_id(tr("角色 ID", "Agent ID"), tr("选择…", "Choose…"), &id, 160, &changed)) {
        draft.search[0] = 0;
        gui.pyrois_gui_open_popup(popup);
    }
    if (changed) {
        draft.avatar_input = id;
        if (panel.data.view) |view| for (view.avatars) |item| {
            if (@backingInt(item.id) != id) continue;
            editor.fill(item);
            draft.avatar_input = null;
            break;
        };
    }
    var open = true;
    if (!gui.pyrois_gui_begin_sized_popup(popup, 460, 386, &open)) return;
    defer gui.pyrois_gui_end_popup();
    gui.pyrois_gui_picker_search(tr("搜索名称或 ID", "Search name or ID"), &draft.search, draft.search.len + 1);
    var buffer: [256]u8 = undefined;
    const visible = gui.pyrois_gui_begin_details_body();
    if (visible) {
        var found = false;
        const search = std.mem.sliceTo(&draft.search, 0);
        for (panel.data.avatar_choices) |item| {
            const owned_id = @backingInt(item.id);
            const entry = Names.lookupEntry(.avatar, owned_id);
            if (!matchesEntry(search, if (entry) |e| e.chs else null, if (entry) |e| e.en else null, owned_id)) continue;
            found = true;
            const label = format(&buffer, "{s} · ID {d} · 等级 {d}###agent-{d}", "{s} · ID {d} · Level {d}###agent-{d}", .{ if (entry) |e| e.label(Names.currentLocale()) else tr("未知名称", "Unknown name"), owned_id, item.level, owned_id });
            if (gui.pyrois_gui_selectable(label, id == owned_id)) {
                editor.fill(item.*);
                draft.avatar_input = null;
                gui.pyrois_gui_close_popup();
            }
        }
        if (!found) gui.pyrois_gui_muted(if (panel.data.view == null) tr("请先启动服务器并读取玩家数据。", "Start the server and load a player first.") else tr("没有匹配的角色。试试其他名称或 ID。", "No matching agents. Try another name or ID."));
    }
    gui.pyrois_gui_end_child();
    if (gui.pyrois_gui_form_button(tr("取消", "Cancel"), 84, .ghost, false)) gui.pyrois_gui_close_popup();
}

fn chooseSet(suit: *u32) void {
    var buffer: [256]u8 = undefined;
    const preview = if (suit.* == 0) tr("请选择套装", "Choose a set") else Names.lookup(.disc, suit.*) orelse i18n.bufPrintTruncateZ(&buffer, "ID {d}", .{suit.*});
    if (!gui.pyrois_gui_control_combo(tr("驱动盘套装", "Drive Disc set"), preview, 300, false)) return;
    defer gui.pyrois_gui_end_control_combo();
    var choices = Names.byDescendingId(.disc);
    while (choices.next()) |entry| {
        if (gui.pyrois_gui_selectable(entryLabel(&buffer, entry.label(Names.currentLocale()), entry.id), suit.* == entry.id)) suit.* = entry.id;
    }
}

fn chooseSlot(slot: *u8) void {
    const slots = [_][:0]const u8{ "1", "2", "3", "4", "5", "6" };
    if (!gui.pyrois_gui_control_combo(tr("位置", "Slot"), slots[slot.* - 1], 80, true)) return;
    defer gui.pyrois_gui_end_control_combo();
    for (slots, 1..) |text, index| if (gui.pyrois_gui_selectable(text, slot.* == index)) {
        slot.* = @intCast(index);
    };
}

fn updateMain(draft: *Disc.Normal) void {
    if (Disc.statByKey(draft.main)) |current| if (current.acceptsMain(draft.slot)) return;
    draft.main = 0;
    if (draft.slot <= 3) for (Disc.activeStats()) |stat| {
        if (stat.acceptsMain(draft.slot)) {
            draft.main = stat.key;
            break;
        }
    };
    clearMatchingSub(draft);
}

fn clearMatchingSub(draft: *Disc.Normal) void {
    for (&draft.subs) |*sub| if (sub.key == draft.main) {
        sub.* = .{};
    };
}

fn subLabel(i: u2) [:0]const u8 {
    return switch (i) {
        0 => tr("副属性 1", "Substat 1"),
        1 => tr("副属性 2", "Substat 2"),
        2 => tr("副属性 3", "Substat 3"),
        3 => tr("副属性 4", "Substat 4"),
    };
}

fn stepRoll(i: usize, current: u32, free: bool, can_add: bool) c_int {
    var buf: [96]u8 = undefined;
    const label = i18n.bufPrintTruncateZ(&buf, "{s}###roll-{d}", .{ if (free) tr("额外强化次数 (0–14)", "Extra rolls (0–14)") else tr("额外强化次数 (0–5)", "Extra rolls (0–5)"), i });
    return gui.pyrois_gui_control_roll(label, current, if (free) 14 else 5, can_add);
}

fn drawNormalDisc(draft: *Disc.Normal, properties: *[5]Property) ?game.Admin.DiscSpec {
    const previous = draft.main;
    {
        gui.pyrois_gui_begin_disabled(draft.suit == 0 or draft.slot <= 3);
        defer gui.pyrois_gui_end_disabled();
        const label = if (Disc.statByKey(draft.main)) |s| s.label() else tr("请选择主属性", "Choose a main stat");
        if (gui.pyrois_gui_control_combo(tr("主属性", "Main stat"), label, 300, false)) {
            defer gui.pyrois_gui_end_control_combo();
            for (Disc.activeStats()) |s| if (s.acceptsMain(draft.slot) and gui.pyrois_gui_selectable(s.label(), draft.main == s.key)) {
                draft.main = s.key;
            };
        }
    }
    if (previous != draft.main) clearMatchingSub(draft);
    if (draft.slot <= 3) {
        gui.pyrois_gui_control_field_hint(tr("此位置的主属性固定。", "This slot has a fixed main stat."));
    }
    for (&draft.subs, 0..) |*sub, i| {
        gui.pyrois_gui_begin_disabled(draft.suit == 0 or draft.main == 0);
        const name = if (Disc.statByKey(sub.key)) |s| s.label() else tr("不添加", "None");
        if (gui.pyrois_gui_control_combo(subLabel(@intCast(i)), name, 300, false)) {
            defer gui.pyrois_gui_end_control_combo();
            if (gui.pyrois_gui_selectable(tr("不添加", "None"), sub.key == 0)) sub.* = .{};
            for (Disc.activeStats()) |s| {
                if (s.sub_base == 0 or s.key == draft.main) continue;
                const other_row = for (draft.subs, 0..) |other, j| {
                    if (j != i and other.key == s.key) break true;
                } else false;
                if (!other_row and gui.pyrois_gui_selectable(s.label(), sub.key == s.key)) sub.key = s.key;
            }
        }
        gui.pyrois_gui_begin_disabled(sub.key == 0);
        var total: u32 = 0;
        for (draft.subs) |item| total += item.rolls;
        switch (stepRoll(i, sub.rolls, false, total < Disc.maxSubUpgrades(.s))) {
            -1 => sub.rolls -= 1,
            1 => sub.rolls += 1,
            else => {},
        }
        gui.pyrois_gui_end_disabled();
        gui.pyrois_gui_end_disabled();
    }
    gui.pyrois_gui_muted(tr("S 级 15 级 · 最多 4 条副属性，额外强化合计 ≤ 5。", "S-Rank Lv.15 · Up to 4 substats, max 5 extra rolls total."));
    return draft.build(properties) catch |err| {
        if (err == error.InvalidSuitId and draft.suit != 0)
            gui.pyrois_gui_muted(tr("请从列表中选择有效套装。", "Choose a valid set from the list."));
        return null;
    };
}

fn seedFreeDraft(p: *PlayerDraft) void {
    if (p.custom_disc.suit != 0 or p.normal_disc.suit == 0) return;
    p.custom_disc.suit = p.normal_disc.suit;
    p.custom_disc.slot = p.normal_disc.slot;
    var properties: [5]Property = undefined;
    const source = p.normal_disc.build(&properties) catch return;
    p.custom_disc.properties[0] = source.properties[0];
    var next: usize = 1;
    for (p.normal_disc.subs, 0..) |sub, i| {
        p.free_omitted[i] = sub.key == 0;
        if (sub.key == 0) continue;
        p.custom_disc.properties[i + 1] = source.properties[next];
        p.custom_disc.sub_count = @intCast(i + 1);
        next += 1;
    }
}

// Omitted rows keep their positions in the form. An explicitly entered raw
// property with ID zero remains distinct from the "None" menu selection.
fn selectFreeRow(p: *PlayerDraft, row: usize, stat: ?Disc.Stat) void {
    const draft = &p.custom_disc;
    if (stat) |s| {
        if (row > draft.sub_count) {
            for (draft.sub_count..row - 1) |gap| p.free_omitted[gap] = true;
            draft.sub_count = @intCast(row);
        }
        if (row > 0) p.free_omitted[row - 1] = false;
        draft.selectStat(row, s);
    } else if (row != 0 and row <= draft.sub_count) {
        p.free_omitted[row - 1] = true;
        draft.properties[row] = .{};
        while (draft.sub_count > 0 and p.free_omitted[draft.sub_count - 1]) draft.sub_count -= 1;
    }
}

fn chooseFreeStat(label: [*:0]const u8, p: *PlayerDraft, row: usize) void {
    const draft = &p.custom_disc;
    const key = if (row <= draft.sub_count and (row == 0 or !p.free_omitted[row - 1])) draft.properties[row].key else 0;
    var buffer: [128]u8 = undefined;
    const preview = if (Disc.statByKey(key)) |stat| stat.label() else if (key == 0)
        tr("不添加", "None")
    else
        format(&buffer, "高级属性 ID {d}", "Advanced stat ID {d}", .{key});
    if (!gui.pyrois_gui_control_combo(label, preview, 300, false)) return;
    defer gui.pyrois_gui_end_control_combo();
    if (row != 0 and gui.pyrois_gui_selectable(tr("不添加", "None"), key == 0)) selectFreeRow(p, row, null);
    for (Disc.activeStats()) |stat| {
        if (gui.pyrois_gui_selectable(stat.label(), key == stat.key) and key != stat.key) selectFreeRow(p, row, stat);
    }
}

fn buildFreeRows(p: *const PlayerDraft, output: *[5]Property) !game.Admin.DiscSpec {
    var spec = try p.custom_disc.build();
    output[0] = spec.properties[0];
    var count: usize = 1;
    for (spec.properties[1..], 0..) |prop, row| {
        if (p.free_omitted[row]) continue;
        output[count] = prop;
        count += 1;
    }
    spec.properties = output[0..count];
    return spec;
}

fn drawFreeDisc(p: *PlayerDraft, properties: *[5]Property) ?game.Admin.DiscSpec {
    const draft = &p.custom_disc;
    var buffer: [256]u8 = undefined;
    gui.pyrois_gui_begin_disabled(draft.suit == 0);
    chooseFreeStat(tr("主属性", "Main stat"), p, 0);
    for (0..4) |index| {
        const row = index + 1;
        chooseFreeStat(subLabel(@intCast(index)), p, row);
        const property = &draft.properties[row];
        const present = row <= draft.sub_count and !p.free_omitted[index] and property.key != 0;
        const rolls = if (present) property.add_value -| 1 else 0;
        gui.pyrois_gui_begin_disabled(!present);
        switch (stepRoll(index, rolls, true, true)) {
            -1 => property.add_value -= 1,
            1 => property.add_value = rolls + 2,
            else => {},
        }
        gui.pyrois_gui_end_disabled();
    }
    gui.pyrois_gui_end_disabled();
    const quality: []const u8 = switch (draft.quality) {
        .s => "S",
        .a => "A",
        .b => "B",
    };
    gui.pyrois_gui_muted(format(&buffer, "{s} 级 {d} 级 · 属性可重复，单项额外强化 ≤ 14。", "{s}-Rank Lv.{d} · Stats may repeat (<= 14 extra rolls each).", .{ quality, draft.level }));
    if (p.disc_advanced) {
        chooseField(tr("品质", "Quality"), &draft.quality, .{ .b = "B", .a = "A", .s = "S" }, 80, false);
        gui.pyrois_gui_slider_u8(tr("驱动盘等级", "Drive Disc level"), &draft.level, 0, 15);
        gui.pyrois_gui_slider_u8(tr("元数据 star", "Metadata star"), &draft.star, 0, 5);
        const old_count = draft.sub_count;
        gui.pyrois_gui_slider_u8(tr("副词条数", "Substat count"), &draft.sub_count, 0, 4);
        if (draft.sub_count > old_count) @memset(p.free_omitted[old_count..draft.sub_count], false);
        gui.pyrois_gui_muted(tr("副属性 = 基础值 × 倍率。", "Substat = base * multiplier."));
        for (draft.properties[0 .. 1 + draft.sub_count], 0..) |*prop, row| {
            const name = if (row == 0) tr("主属性", "Main stat") else subLabel(@intCast(row - 1));
            gui.pyrois_gui_text(name);
            const key = i18n.bufPrintTruncateZ(&buffer, "{s}###free-key-{d}", .{ tr("属性 ID", "Stat ID"), row });
            if (gui.pyrois_gui_control_number(key, &prop.key, 120, false, false) and row > 0) p.free_omitted[row - 1] = false;
            const base = i18n.bufPrintTruncateZ(&buffer, "{s}###free-base-{d}", .{ tr("基础值", "Base value"), row });
            _ = gui.pyrois_gui_control_number(base, &prop.base_value, 120, true, false);
            const add = i18n.bufPrintTruncateZ(&buffer, "{s}###free-mult-{d}", .{ if (row == 0) tr("主属性 add_value", "Main add_value") else tr("倍率", "Multiplier"), row });
            _ = gui.pyrois_gui_control_number(add, &prop.add_value, 140, true, false);
            if (row != 0) gui.pyrois_gui_muted(format(&buffer, "合计 {d} × {d} = {d}", "Total {d} × {d} = {d}", .{ prop.base_value, prop.add_value, @as(u64, prop.base_value) * prop.add_value }));
            if (Disc.statByKey(prop.key)) |stat| {
                const reset = format(&buffer, "填入参考基础值 {d}###free-reference-{d}", "Use reference base {d}###free-reference-{d}", .{ stat.referenceBase(row == 0), row });
                if (gui.pyrois_gui_form_button(reset, 140, .ghost, false)) prop.base_value = stat.referenceBase(row == 0);
            }
        }
    }
    if (draft.suit == 0) return null;
    return buildFreeRows(p, properties) catch |err| {
        const detail = switch (err) {
            error.InvalidSuitId => tr("请选择有效套装。", "Choose a valid set."),
            error.InvalidSlot => tr("请选择 1 至 6 号盘位。", "Choose a slot from 1 to 6."),
            error.InvalidMetadata => tr("等级须为 0–15、star 为 0–5、副词条最多 4 条。", "Level must be 0-15, star 0-5, with at most 4 substats."),
            error.InvalidProperty => tr("属性 ID、基础值和倍率须为 0–65535。", "Stat IDs, base values and multipliers must be within 0-65535."),
        };
        gui.pyrois_gui_text(detail);
        return null;
    };
}

fn nodeName(id: u32) [:0]const u8 {
    return switch (id) {
        9 => tr("危局试炼 1", "Deadly Assault Trial 1"),
        16 => tr("危局绝境 1", "Deadly Assault Extreme 1"),
        else => tr("未知入口", "Unknown entrance"),
    };
}

fn hasScheduleDraft(panel: *const Panel) bool {
    for (&panel.rotation_ids) |*text| if (text[0] != 0) return true;
    return false;
}

const ScheduleIssue = struct {
    slot: usize,
    zone_id: u32 = 0,
    kind: enum { syntax, wrong_group, no_extreme_for_period, unknown_zone },
};
const ScheduleSlot = union(enum) {
    empty,
    invalid: ScheduleIssue,
    exact: u32,
    completed_seven_digit: u32,
    mapped_extreme: u32,

    fn resolvedZone(slot: ScheduleSlot) ?u32 {
        return switch (slot) {
            .exact, .completed_seven_digit, .mapped_extreme => |z| z,
            .empty, .invalid => null,
        };
    }
};
const ScheduleChanges = union(enum) { invalid: ScheduleIssue, valid: []const game.Hadal.Change };

fn evaluateScheduleSlot(panel: *const Panel, slot: usize) ScheduleSlot {
    const text = std.mem.sliceTo(&panel.rotation_ids[slot], 0);
    if (text.len == 0) return .empty;
    if (text.len > 10) return .{ .invalid = .{ .slot = slot, .kind = .syntax } };
    for (text) |digit| if (!std.ascii.isDigit(digit)) return .{ .invalid = .{ .slot = slot, .kind = .syntax } };
    const zone = std.fmt.parseInt(u32, text, 10) catch return .{ .invalid = .{ .slot = slot, .kind = .syntax } };
    if (zone == 0) return .{ .invalid = .{ .slot = slot, .kind = .syntax } };
    if (!panel.rotations_loaded) return .{ .exact = zone };
    return switch (game.Hadal.resolveRotation(panel.rotations, nodes[slot].entrance.id, zone)) {
        .exact => |z| .{ .exact = z },
        .completed_seven_digit => |z| .{ .completed_seven_digit = z },
        .mapped_extreme => |z| .{ .mapped_extreme = z },
        .wrong_group => .{ .invalid = .{ .slot = slot, .zone_id = zone, .kind = .wrong_group } },
        .no_extreme_for_period => .{ .invalid = .{ .slot = slot, .zone_id = zone, .kind = .no_extreme_for_period } },
        .unknown_zone => .{ .invalid = .{ .slot = slot, .zone_id = zone, .kind = .unknown_zone } },
    };
}

fn scheduleChanges(panel: *const Panel, current: [nodes.len]u32, changes: *[nodes.len]game.Hadal.Change) ScheduleChanges {
    var count: usize = 0;
    for (current, nodes, 0..) |active, node, i| {
        const slot_state = panel.evaluateScheduleSlot(i);
        const zone = switch (slot_state) {
            .empty => continue,
            .invalid => |issue| return .{ .invalid = issue },
            .exact, .completed_seven_digit, .mapped_extreme => |z| z,
        };
        if (zone == active) continue;
        changes[count] = .{ .entrance_id = node.entrance.id, .zone_id = zone };
        count += 1;
    }
    return .{ .valid = changes[0..count] };
}

fn submitSchedule(panel: *Panel, host: *core.Host, changes: []const game.Hadal.Change) !void {
    var bytes = std.Io.Writer.Allocating.init(host.allocator);
    defer bytes.deinit();
    try std.zon.stringify.serialize(changes, .{ .whitespace = false }, &bytes.writer);
    try panel.submit(host, .{ .schedule = bytes.written() }, null);
}

fn drawSchedule(panel: *Panel, host: *core.Host, snapshot: core.Snapshot, ready: bool) !void {
    if (snapshot.state != .running) {
        if (panel.rotations_loaded) {
            host.allocator.free(panel.rotations);
            panel.rotations = &.{};
            panel.rotations_loaded = false;
        }
    } else if (!panel.rotations_loaded) {
        panel.rotations = try host.rotationOptions(host.allocator);
        panel.rotations_loaded = true;
    }

    gui.pyrois_gui_muted(tr(
        "直接输入想挑战的危局期号（如 690571、690541）；修改危局绝境 1 时也可直接填对应试炼期号。",
        "Enter the Deadly Assault rotation ID you want to play (e.g. 690571 or 690541). Extreme 1 also accepts the matching Trial ID.",
    ));
    gui.pyrois_gui_control_gap(4);

    var buf: [256]u8 = undefined;
    var label_buf: [128]u8 = undefined;
    var val_buf: [64]u8 = undefined;
    for (nodes, 0..) |node, i| {
        if (i != 0) {
            gui.pyrois_gui_control_gap(4);
            gui.pyrois_gui_separator();
            gui.pyrois_gui_control_gap(4);
        }
        const entrance = node.entrance;
        const input_label = format(&label_buf, "{s} · 新期号 ID###rotation{d}", "{s} · New rotation ID###rotation{d}", .{ nodeName(entrance.id), entrance.id });
        gui.pyrois_gui_begin_disabled(!ready);
        gui.pyrois_gui_control_decimal_text(input_label, &panel.rotation_ids[i], panel.rotation_ids[i].len + 1, 182, false);
        gui.pyrois_gui_end_disabled();

        const current = if (snapshot.state == .running and snapshot.schedule_zones[i] != 0)
            i18n.bufPrintTruncateZ(&val_buf, "{d}", .{game.Hadal.displayZoneId(snapshot.schedule_zones[i])})
        else
            "—";
        const same_row = gui.pyrois_gui_control_fits_beside(110 + 12 + 110);
        const cur_label = format(&label_buf, "当前期号###cur{d}", "Current###cur{d}", .{entrance.id});
        gui.pyrois_gui_control_value(cur_label, current, 110, same_row, .neutral);
        const def_label = format(&label_buf, "默认期号###def{d}", "Default###def{d}", .{entrance.id});
        const default_display = game.Hadal.displayZoneId(entrance.zone);
        const default_text = i18n.bufPrintTruncateZ(&val_buf, "{d}", .{default_display});
        gui.pyrois_gui_control_value(def_label, default_text, 110, true, .neutral);

        const slot_state = panel.evaluateScheduleSlot(i);
        const active = if (snapshot.state == .running) snapshot.schedule_zones[i] else 0;
        switch (slot_state) {
            .empty => {},
            .invalid => |issue| {
                const msg = switch (issue.kind) {
                    .syntax => tr("期号须为 1–10 位数字，范围 1–4294967295。", "Enter 1–10 digits, from 1 to 4294967295."),
                    .wrong_group => blk: {
                        const is_trial = game.Hadal.entranceGroup(entrance.id) == 1001;
                        const other = if (is_trial) tr("危局绝境", "Deadly Assault Extreme") else tr("危局试炼", "Deadly Assault Trial");
                        break :blk format(&buf, "期号 {d} 属于{s}，不能填到当前入口。", "Rotation {d} belongs to {s} and cannot be used here.", .{ issue.zone_id, other });
                    },
                    .no_extreme_for_period => format(&buf, "期号 {d} 仅有危局试炼，没有对应的危局绝境。", "Rotation {d} has only a Trial stage and no matching Extreme stage.", .{issue.zone_id}),
                    .unknown_zone => format(&buf, "当前版本不存在期号 {d}，请核对期号 ID。", "Rotation {d} does not exist in the current templates.", .{issue.zone_id}),
                };
                gui.pyrois_gui_status_text(msg.ptr, msg.len, .failure);
            },
            .exact, .completed_seven_digit => |z| {
                if (active != 0 and z == active)
                    gui.pyrois_gui_muted(tr("所填期号已是当前期号。", "The entered rotation is already active."));
            },
            .mapped_extreme => |z| {
                const shown = game.Hadal.displayZoneId(z);
                if (active != 0 and z == active)
                    gui.pyrois_gui_muted(format(&buf, "同期绝境 {d} 已是当前期号。", "Matching Extreme rotation {d} is already active.", .{shown}))
                else
                    gui.pyrois_gui_muted(format(&buf, "将按同期绝境 {d} 提交。", "Will apply matching Extreme rotation {d}.", .{shown}));
            },
        }

        if (ready and snapshot.schedule_zones[i] != entrance.zone and slot_state.resolvedZone() != entrance.zone) {
            const btn_label = format(&label_buf, "填入默认期号###default_rotation{d}", "Use default ID###default_rotation{d}", .{entrance.id});
            if (gui.pyrois_gui_form_button(btn_label, 100, .ghost, false)) {
                _ = try std.fmt.bufPrintSentinel(&panel.rotation_ids[i], "{d}", .{default_display}, 0);
            }
        }
    }

    gui.pyrois_gui_control_gap(4);
    gui.pyrois_gui_separator();
    gui.pyrois_gui_control_gap(4);
    gui.pyrois_gui_muted(if (snapshot.state == .running)
        tr("修改后重新登录游戏生效。", "Sign back into the game after saving.")
    else
        tr("启动服务后可查看和修改当前期号。", "Start the service to view and change the current rotation."));
    gui.pyrois_gui_control_gap(0);

    var buffer: [nodes.len]game.Hadal.Change = undefined;
    const changes = panel.scheduleChanges(snapshot.schedule_zones, &buffer);
    gui.pyrois_gui_begin_disabled(!ready or changes == .invalid or changes.valid.len == 0);
    const submit_changes = gui.pyrois_gui_action_button(tr("提交修改###apply_rotation", "Apply changes###apply_rotation"), .primary, 100, 32);
    gui.pyrois_gui_end_disabled();
    if (snapshot.state != .running) {
        gui.pyrois_gui_same_line();
        gui.pyrois_gui_inline_muted(tr("服务器未运行", "Server stopped"));
    }
    if (submit_changes) try panel.submitSchedule(host, changes.valid);
    if (panel.hasScheduleDraft()) {
        if (gui.pyrois_gui_form_button(tr("撤销草稿###discard_schedule", "Discard draft###discard_schedule"), 96, .ghost, true)) panel.rotation_ids = @splat(@splat(0));
    }
}

test "manual rotation IDs keep entrance drafts independent and reject an invalid batch" {
    var panel: Panel = .{ .page = .schedule };
    var changes: [nodes.len]game.Hadal.Change = undefined;
    const active = (game.Hadal.Calendar{}).zones;
    try std.testing.expect(!panel.hasScheduleDraft());
    try std.testing.expectEqual(0, panel.scheduleChanges(active, &changes).valid.len);
    _ = try std.fmt.bufPrintSentinel(&panel.rotation_ids[0], "{d}", .{active[0]}, 0);
    try std.testing.expectEqual(0, panel.scheduleChanges(active, &changes).valid.len);
    _ = try std.fmt.bufPrintSentinel(&panel.rotation_ids[0], "690431", .{}, 0);
    _ = try std.fmt.bufPrintSentinel(&panel.rotation_ids[1], "690432", .{}, 0);
    try std.testing.expectEqualSlices(game.Hadal.Change, &.{
        .{ .entrance_id = 9, .zone_id = 690431 },
        .{ .entrance_id = 16, .zone_id = 690432 },
    }, panel.scheduleChanges(active, &changes).valid);
    for ([_][]const u8{ "0", "-1", "1.2", "1_23", "4294967296", "1234567890000000" }) |bad| {
        _ = try std.fmt.bufPrintSentinel(&panel.rotation_ids[1], "{s}", .{bad}, 0);
        try std.testing.expectEqual(ScheduleIssue{ .slot = 1, .kind = .syntax }, panel.scheduleChanges(active, &changes).invalid);
    }
    var host: core.Host = .{ .io = std.testing.io, .allocator = std.testing.allocator, .config_path = "unused" };
    panel.update(&host, host.snapshot(), false);
    try std.testing.expect(!panel.hasScheduleDraft());
}

test "schedule draft resolves wiki 6-digit IDs and Extreme mappings while rejecting mismatches" {
    const allocator = std.testing.allocator;
    var panel: Panel = .{ .page = .schedule };
    defer panel.deinit(allocator);
    panel.rotations = try allocator.dupe(game.Assets.Rotation, &.{
        .{ .entrance_id = 9, .group_id = 1001, .zone_id = 690531, .last_layer = 3 },
        .{ .entrance_id = 9, .group_id = 1001, .zone_id = 6905411, .last_layer = 3 },
        .{ .entrance_id = 21, .group_id = 1001, .zone_id = 6905711, .last_layer = 3 },
        .{ .entrance_id = 16, .group_id = 1002, .zone_id = 690532, .last_layer = 1 },
        .{ .entrance_id = 17, .group_id = 1002, .zone_id = 6905421, .last_layer = 1 },
    });
    panel.rotations_loaded = true;
    const active = (game.Hadal.Calendar{}).zones; // { 6905411, 690502 }
    var changes: [nodes.len]game.Hadal.Change = undefined;

    // Entering 690541 in Trial 1 resolves to active 6905411 -> no-op.
    _ = try std.fmt.bufPrintSentinel(&panel.rotation_ids[0], "690541", .{}, 0);
    try std.testing.expectEqual(ScheduleSlot{ .completed_seven_digit = 6905411 }, panel.evaluateScheduleSlot(0));
    try std.testing.expectEqual(0, panel.scheduleChanges(active, &changes).valid.len);

    // Entering 690571 (Trial 1) + 690541 (Extreme 1) resolves to 6905711 and 6905421.
    _ = try std.fmt.bufPrintSentinel(&panel.rotation_ids[0], "690571", .{}, 0);
    _ = try std.fmt.bufPrintSentinel(&panel.rotation_ids[1], "690541", .{}, 0);
    try std.testing.expectEqual(ScheduleSlot{ .completed_seven_digit = 6905711 }, panel.evaluateScheduleSlot(0));
    try std.testing.expectEqual(ScheduleSlot{ .mapped_extreme = 6905421 }, panel.evaluateScheduleSlot(1));
    try std.testing.expectEqualSlices(game.Hadal.Change, &.{
        .{ .entrance_id = 9, .zone_id = 6905711 },
        .{ .entrance_id = 16, .zone_id = 6905421 },
    }, panel.scheduleChanges(active, &changes).valid);

    // Entering 690531 in Extreme 1 maps to 690532.
    _ = try std.fmt.bufPrintSentinel(&panel.rotation_ids[1], "690531", .{}, 0);
    try std.testing.expectEqual(ScheduleSlot{ .mapped_extreme = 690532 }, panel.evaluateScheduleSlot(1));

    // Trial-only period 690571 in Extreme 1 reports no_extreme_for_period.
    _ = try std.fmt.bufPrintSentinel(&panel.rotation_ids[1], "690571", .{}, 0);
    try std.testing.expectEqual(ScheduleIssue{ .slot = 1, .zone_id = 690571, .kind = .no_extreme_for_period }, panel.scheduleChanges(active, &changes).invalid);

    // Extreme ID 690532 in Trial 1 reports wrong_group.
    _ = try std.fmt.bufPrintSentinel(&panel.rotation_ids[0], "690532", .{}, 0);
    _ = try std.fmt.bufPrintSentinel(&panel.rotation_ids[1], "", .{}, 0);
    try std.testing.expectEqual(ScheduleIssue{ .slot = 0, .zone_id = 690532, .kind = .wrong_group }, panel.scheduleChanges(active, &changes).invalid);
}

test "manual rotation request survives rejection and clears only after confirmed success" {
    const a = std.testing.allocator;
    var host: core.Host = .{ .io = std.testing.io, .allocator = a, .config_path = "unused", .view = .{ .state = .running } };
    var panel: Panel = .{ .page = .schedule };
    defer panel.deinit(a);
    const calendar: game.Hadal.Calendar = .{};
    var assets: game.Assets = .{ .arena = .init(a), .rotations = &.{
        .{ .entrance_id = 9, .group_id = 1001, .zone_id = 690431, .last_layer = 1 },
        .{ .entrance_id = 16, .group_id = 1002, .zone_id = 690432, .last_layer = 1 },
    } };
    defer assets.deinit();
    for ([_]u32{ 690432, 690431 }) |id| {
        panel.selectPage(.schedule);
        _ = try std.fmt.bufPrintSentinel(&panel.rotation_ids[0], "{d}", .{id}, 0);
        var changes: [nodes.len]game.Hadal.Change = undefined;
        try panel.submitSchedule(&host, panel.scheduleChanges(calendar.zones, &changes).valid);
        const source = host.pending_command.?.schedule;
        defer a.free(source);
        host.pending_command = null;
        var arena: std.heap.ArenaAllocator = .init(a);
        defer arena.deinit();
        var diagnostics: std.zon.parse.Diagnostics = undefined;
        const actual = try std.zon.parse.fromSlice([]const game.Hadal.Change, .{
            .gpa = a,
            .arena = arena.allocator(),
            .source = try arena.allocator().dupeSentinel(u8, source, 0),
            .diagnostics = &diagnostics,
        });
        try std.testing.expectEqualSlices(game.Hadal.Change, &.{.{ .entrance_id = 9, .zone_id = id }}, actual);
        const result = calendar.updated(&assets, actual);
        if (id == 690431) {
            host.view.schedule_zones = (try result).zones;
            host.view.admin_ok = true;
        } else {
            try std.testing.expectError(error.ZoneEntranceMismatch, result);
            host.view.admin_ok = false;
        }
        host.view.admin_pending = false;
        panel.selectPage(.avatar);
        panel.update(&host, host.snapshot(), false);
        try std.testing.expectEqual(id != 690431, panel.hasScheduleDraft());
    }
    try std.testing.expectEqual(690431, host.snapshot().schedule_zones[0]);
}

test "target selection keeps the offline choice and batch quantity defaults to one" {
    const ids = [_]u32{ 17, 31 };
    try std.testing.expectEqual(17, preferredUid(&ids, 17, 31));
    try std.testing.expectEqual(31, preferredUid(&ids, 0, 31));
    try std.testing.expectEqual(17, preferredUid(&ids, 0, 0));
    try std.testing.expectEqual(1, batchCount(""));
    try std.testing.expectEqual(40, batchCount("40"));
    try std.testing.expect(batchCount("0") == null and batchCount("41") == null);
}

test "refresh reads the retained offline target and inspects a new selection only once" {
    const a = std.testing.allocator;
    var host: core.Host = .{ .io = std.testing.io, .allocator = a, .config_path = "unused", .view = .{ .state = .running, .player_uid = 31, .online = true } };
    defer host.player_ids.deinit(a);
    try host.player_ids.appendSlice(a, &.{ 17, 31 });
    var panel: Panel = .{};
    defer panel.deinit(a);
    panel.data.selectUid(a, 17);
    panel.refreshTarget(&host, 31);
    try std.testing.expectEqual(17, host.pending_command.?.inspect);
    try std.testing.expect(panel.pending == .inspect and !panel.data.read_failed);

    const player: game.Player = .{ .uid = @fromBackingInt(17) };
    host.player_view = try core.PlayerView.init(a, &player);
    host.pending_command = null;
    host.view.admin_pending = false;
    host.view.admin_ok = true;
    panel.update(&host, host.snapshot(), false);
    try std.testing.expect(panel.pending == null and panel.data.view.?.uid == 17);

    _ = host.player_ids.orderedRemove(0);
    panel.refreshTarget(&host, 31);
    try std.testing.expectEqual(31, host.pending_command.?.inspect);
    try std.testing.expect(panel.pending == .inspect and !panel.data.read_failed);
    try std.testing.expect(panel.data.view == null and panel.local_error[0] == 0);
}

test "equipment pickers list descending IDs and manual W-Engine creation excludes fixed B ranks" {
    const a = std.testing.allocator;
    try Names.loadFromDirPath(a, std.testing.io, "assets/phlegon");
    defer Names.deinit();
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    const source = try std.Io.Dir.cwd().readFileAllocOptions(std.testing.io, "assets/phlegon/filecfg/WeaponTemplateTb.zon", a, .unlimited, .of(u8), 0);
    defer a.free(source);
    const templates = try game.Assets.parseTable(struct { item_id: u32, weapon_name: []const u8 }, a, arena.allocator(), source);
    var p: PlayerDraft = .{};
    for (templates) |row| {
        // A blocked creation template can still label an existing inventory item.
        try std.testing.expect(Names.lookup(.weapon, row.item_id) != null);
        p.weapon.id = row.item_id;
        const is_b = std.mem.startsWith(u8, row.weapon_name, "Weapon_B_");
        try std.testing.expectEqual(is_b, Names.isBRankWeapon(row.item_id));
        try std.testing.expectEqual(!is_b, weaponBatchCount(&p) != null);
    }
    for ([_]Names.Kind{ .weapon, .disc }) |kind| {
        var previous: u32 = std.math.maxInt(u32);
        var choices = Names.byDescendingId(kind);
        while (choices.next()) |entry| {
            try std.testing.expect(entry.id < previous);
            previous = entry.id;
        }
    }
}

test "W-Engine batch quantity defaults to one and is independent from disc quantity" {
    var p: PlayerDraft = .{};
    try std.testing.expectEqualStrings("1", std.mem.sliceTo(&p.disc_count_text, 0));
    p.weapon.id = 14001;
    _ = try std.fmt.bufPrintSentinel(&p.disc_count_text, "17", .{}, 0);
    try std.testing.expectEqual(1, weaponBatchCount(&p));
    p.weapon_count = 40;
    try std.testing.expectEqual(40, weaponBatchCount(&p));
    try std.testing.expectEqual(17, batchCount(std.mem.sliceTo(&p.disc_count_text, 0)));
    p.weapon_count = 41;
    try std.testing.expect(weaponBatchCount(&p) == null);
    p.weapon_count = 0;
    try std.testing.expect(weaponBatchCount(&p) == null);
}

test "free rows retain positions and advanced raw data when skipping optional substats" {
    var p: PlayerDraft = .{};
    p.normal_disc.suit = 31000;
    p.normal_disc.subs[2] = .{ .key = 12103, .rolls = 2 };
    seedFreeDraft(&p);
    try std.testing.expectEqual(3, p.custom_disc.properties[3].add_value);
    selectFreeRow(&p, 4, Disc.statByKey(12103));
    selectFreeRow(&p, 3, null);
    p.custom_disc.properties[4].base_value = 37;
    p.custom_disc.properties[4].add_value = 26;
    var output: [5]Property = undefined;
    const spec = try buildFreeRows(&p, &output);
    try std.testing.expectEqual(2, spec.properties.len);
    try std.testing.expectEqual(37, spec.properties[1].base_value);
    try std.testing.expectEqual(26, spec.properties[1].add_value);
    p.custom_disc.properties[4].key = 0;
    try std.testing.expectEqual(0, (try buildFreeRows(&p, &output)).properties[1].key);
}

test "hidden control page settles requests while retaining failed edit and draft; save also refreshes" {
    const allocator = std.testing.allocator;
    var host: core.Host = .{ .io = std.testing.io, .allocator = allocator, .config_path = "unused", .view = .{ .state = .running } };
    defer if (host.player_view) |*view| view.deinit(allocator);
    var panel: Panel = .{ .pending = .edit, .pending_context = .{ .page = .avatar, .uid = 1, .kind = .avatar }, .submitted_avatar = true, .page = .discs };
    defer panel.deinit(allocator);
    var player: game.Player = .{ .uid = @fromBackingInt(1) };
    defer player.avatars.deinit(allocator);
    try player.avatars.append(allocator, .{ .id = @fromBackingInt(1011), .level = 17 });
    panel.data.selectUid(allocator, 1);
    try panel.data.accept(allocator, try core.PlayerView.init(allocator, &player));
    panel.data.editor.value = 23;
    panel.data.editor.dirty = true;
    player.avatars.items[0].level = 22;
    const failure = "内存已修改，保存失败";
    @memcpy(host.view.admin_result[0..failure.len], failure);
    panel.update(&host, host.snapshot(), false);
    try std.testing.expect(panel.pending.? == .inspect);
    try std.testing.expectEqual(1, host.pending_command.?.inspect);
    try std.testing.expect(!panel.history.entries[0].ok);
    try std.testing.expectEqual(1, panel.history.len);

    host.player_view = try core.PlayerView.init(allocator, &player);
    host.view.admin_pending = false;
    host.view.admin_ok = true;
    host.view.admin_result[0] = 0;
    panel.update(&host, host.snapshot(), false);
    try std.testing.expectEqual(22, panel.data.avatar().?.level);
    try std.testing.expectEqual(23, panel.data.editor.value);
    try std.testing.expect(panel.data.editor.dirty);
    try std.testing.expectEqualStrings(failure, std.mem.sliceTo(&panel.history.entries[0].chinese, 0));
    try std.testing.expectEqual(1, panel.history.len);

    panel.pending = .save;
    panel.pending_context = .{ .page = .discs, .uid = 1, .kind = .save };
    panel.update(&host, host.snapshot(), false);
    try std.testing.expect(panel.pending.? == .inspect);
    try std.testing.expect(panel.data.editor.dirty);
    host.view.admin_pending = false;
    host.view.admin_ok = true;
    panel.pending = .edit;
    panel.pending_context = .{ .page = .avatar, .uid = 1, .kind = .avatar };
    panel.update(&host, host.snapshot(), false);
    try std.testing.expect(panel.pending.? == .inspect);
    try std.testing.expect(!panel.data.editor.dirty);
}

test "failed player inspection keeps the service reason after switching control pages" {
    const allocator = std.testing.allocator;
    var host: core.Host = .{ .io = std.testing.io, .allocator = allocator, .config_path = "unused", .view = .{ .state = .running } };
    var panel: Panel = .{};
    defer panel.deinit(allocator);
    panel.selectUid(&host, 17);
    try std.testing.expectEqual(17, host.pending_command.?.inspect);
    panel.selectPage(.discs);
    const failure = "UID 17: PlayerNotFound";
    host.view.admin_pending = false;
    @memcpy(host.view.admin_result[0..failure.len], failure);
    panel.update(&host, host.snapshot(), false);
    try std.testing.expect(panel.pending == null and panel.data.read_failed and panel.data.view == null);
    try std.testing.expectEqualStrings(failure, std.mem.sliceTo(&panel.local_error, 0));
    try std.testing.expectEqualStrings(failure, std.mem.sliceTo(&panel.local_error_en, 0));
    try std.testing.expectEqual(0, panel.history.len);
}

test "control subpages retain the target and draft; changing target clears them" {
    const allocator = std.testing.allocator;
    var host: core.Host = .{ .io = std.testing.io, .allocator = allocator, .config_path = "unused", .view = .{ .state = .running } };
    var panel: Panel = .{};
    defer panel.deinit(allocator);
    panel.data.selectUid(allocator, 17);
    panel.data.editor.value = 23;
    panel.data.editor.dirty = true;
    panel.player.weapon.id = 14002;
    panel.selectPage(.discs);
    panel.selectPage(.schedule);
    panel.selectPage(.avatar);
    try std.testing.expectEqual(17, panel.data.uid);
    try std.testing.expectEqual(23, panel.data.editor.value);
    try std.testing.expect(panel.data.editor.dirty);
    try std.testing.expectEqual(14002, panel.player.weapon.id);
    panel.selectPage(.discs);
    panel.selectUid(&host, 0);
    try std.testing.expect(panel.page == .discs);
    try std.testing.expectEqual(0, panel.data.uid);
    try std.testing.expect(!panel.data.editor.dirty);
    try std.testing.expectEqual(0, panel.player.weapon.id);
}

test "language changes retain player IDs and drafts and local errors have both translations" {
    const previous_language = i18n.current;
    defer i18n.current = previous_language;
    var panel: Panel = .{};
    panel.data.uid = 17;
    panel.data.editor.value = 23;
    panel.data.editor.dirty = true;
    var chinese: [80]u8 = undefined;
    var english: [80]u8 = undefined;
    const snapshot: core.Snapshot = .{ .player_uid = 17, .online = true };
    i18n.current = .zh_cn;
    const zh_label = uidLabel(&chinese, panel.data.uid, snapshot);
    var host: core.Host = .{ .io = std.testing.io, .allocator = std.testing.allocator, .config_path = "unused" };
    panel.reportError(&host, .save, "保存玩家", "Save player", error.RequestPending);
    i18n.current = .en;
    const en_label = uidLabel(&english, panel.data.uid, snapshot);
    try std.testing.expect(std.mem.find(u8, zh_label, "在线") != null);
    try std.testing.expect(std.mem.find(u8, en_label, "Online") != null);
    try std.testing.expectEqualStrings(zh_label[std.mem.find(u8, zh_label, "###").?..], en_label[std.mem.find(u8, en_label, "###").?..]);
    try std.testing.expectEqualStrings("UID 17 保存玩家未提交：RequestPending", std.mem.sliceTo(&panel.local_error, 0));
    try std.testing.expectEqualStrings("UID 17: Save player was not submitted: RequestPending", std.mem.sliceTo(&panel.local_error_en, 0));
    try std.testing.expectEqual(17, panel.data.uid);
    try std.testing.expectEqual(23, panel.data.editor.value);
    try std.testing.expect(panel.data.editor.dirty);
}

test "successful edit toast shows the result once and retains the server detail in history" {
    var panel: Panel = .{};
    var notices: Notifications = .{};
    const detail = "UID 17：已处理角色，在线同步已入队。";
    panel.record(12, .{ .page = .avatar, .uid = 17, .kind = .avatar }, true, detail, detail, true);
    panel.flushNotification(&notices, 14);
    try std.testing.expectEqualStrings("角色已修改 · UID 17", std.mem.sliceTo(&notices.current.?.chinese, 0));
    try std.testing.expectEqualStrings(detail, std.mem.sliceTo(&panel.history.entries[0].chinese, 0));
    notices.dismiss();
    panel.flushNotification(&notices, 15);
    try std.testing.expect(notices.current == null);
}

test "management result keeps submitted target and category after page and selection changes" {
    const a = std.testing.allocator;
    var host: core.Host = .{ .io = std.testing.io, .allocator = a, .config_path = "unused", .view = .{ .state = .running } };
    var panel: Panel = .{ .page = .avatar };
    defer panel.deinit(a);
    panel.data.uid = 17;
    // submit captures the source page, target and operation; no worker is run.
    try panel.submit(&host, .{ .save = 17 }, null);
    panel.page = .discs;
    panel.data.uid = 29;
    panel.data.editor.dirty = true;
    const failure = "内存已修改，保存失败；请重试保存";
    @memcpy(host.view.admin_result[0..failure.len], failure);
    host.view.admin_pending = false;
    host.view.admin_ok = false;
    panel.update(&host, host.snapshot(), true);
    try std.testing.expectEqual(1, panel.history.len);
    const entry = &panel.history.entries[0];
    try std.testing.expectEqual(17, entry.context.uid);
    try std.testing.expect(entry.context.page == .avatar);
    try std.testing.expect(entry.context.kind == .save);
    try std.testing.expect(!entry.ok and entry.original);
    try std.testing.expect(entry.matches(.avatar, 17));
    try std.testing.expect(!entry.matches(.discs, 17));
    try std.testing.expect(!entry.matches(null, 29));
    try std.testing.expect(panel.data.editor.dirty);
    @memset(&host.view.admin_result, 0);
    try std.testing.expectEqualStrings(failure, std.mem.sliceTo(&entry.chinese, 0));

    var notices: Notifications = .{};
    panel.flushNotification(&notices, 1000);
    try std.testing.expect(std.mem.find(u8, std.mem.sliceTo(&notices.current.?.english, 0), "UID 17 / Save player") != null);
    try std.testing.expect(std.mem.find(u8, std.mem.sliceTo(&notices.current.?.english, 0), failure) != null);
    notices.dismiss();
    panel.flushNotification(&notices, 1001);
    try std.testing.expect(notices.current == null);
    try std.testing.expectEqualStrings(failure, std.mem.sliceTo(&entry.chinese, 0));
}

test "stopping settles an outstanding management failure before resetting the editor" {
    const a = std.testing.allocator;
    var host: core.Host = .{ .io = std.testing.io, .allocator = a, .config_path = "unused", .view = .{ .state = .running } };
    var panel: Panel = .{ .page = .avatar };
    defer panel.deinit(a);
    panel.data.uid = 17;
    try panel.submit(&host, .{ .kick = 17 }, null);
    host.view.state = .stopping;
    panel.update(&host, host.snapshot(), true);
    try std.testing.expect(panel.pending != null);
    try std.testing.expectEqual(0, panel.history.len);
    host.view.state = .stopped;
    host.view.admin_pending = false;
    const stopped = "服务停止，管理操作未执行。";
    @memcpy(host.view.admin_result[0..stopped.len], stopped);
    panel.update(&host, host.snapshot(), true);
    try std.testing.expect(panel.pending == null);
    try std.testing.expectEqual(0, panel.data.uid);
    try std.testing.expectEqual(1, panel.history.len);
    try std.testing.expect(panel.history.entries[0].context.kind == .disconnect);
    try std.testing.expectEqualStrings(stopped, std.mem.sliceTo(&panel.history.entries[0].chinese, 0));
    panel.update(&host, host.snapshot(), true);
    try std.testing.expectEqual(1, panel.history.len);
}

test "history stays bounded and retains failures ahead of later successful results" {
    var panel: Panel = .{};
    const context: Context = .{ .page = .avatar, .uid = 17, .kind = .avatar };
    panel.record(1, context, false, "已修改内存，但未保存", "Changed in memory but not saved", true);
    for (0..History.capacity + 10) |index| panel.record(@intCast(index + 2), context, true, "完成", "Done", true);
    try std.testing.expectEqual(History.capacity, panel.history.len);
    try std.testing.expect(!panel.history.entries[0].ok);
    try std.testing.expectEqualStrings("已修改内存，但未保存", std.mem.sliceTo(&panel.history.entries[0].chinese, 0));
    try std.testing.expectEqual(11, panel.history.dropped);

    panel.history = .{};
    for (0..History.capacity + 1) |index| panel.record(@intCast(index), context, false, "失败", "Failed", true);
    try std.testing.expectEqual(History.capacity, panel.history.len);
    try std.testing.expectEqual(1, panel.history.entries[0].when_ms);
    try std.testing.expectEqual(1, panel.history.dropped);
}

test "history owns and marks shortened messages and global operations do not match a player" {
    var panel: Panel = .{};
    var long_message: [720]u8 = undefined;
    for (0..60) |index| @memcpy(long_message[index * 12 ..][0..12], "失败原因");
    panel.record(17, .{ .page = .schedule, .uid = null, .kind = .schedule }, false, &long_message, &long_message, true);
    @memset(&long_message, 'x');
    const entry = &panel.history.entries[0];
    const message = std.mem.sliceTo(&entry.chinese, 0);
    try std.testing.expect(entry.truncated);
    try std.testing.expect(std.unicode.utf8ValidateSlice(message));
    try std.testing.expect(std.mem.endsWith(u8, message, "..."));
    try std.testing.expect(std.mem.startsWith(u8, message, "失败原因"));
    try std.testing.expect(entry.matches(.schedule, null));
    try std.testing.expect(!entry.matches(null, 17));
}

test "random disc fixed slot selection toggles cleanly and resets on target change" {
    const allocator = std.testing.allocator;
    var host: core.Host = .{ .io = std.testing.io, .allocator = allocator, .config_path = "unused", .view = .{ .state = .running } };
    var panel: Panel = .{};
    defer panel.deinit(allocator);

    try std.testing.expectEqual(@as(?u8, null), panel.player.random_slot);
    toggleRandomSlot(&panel.player.random_slot, 4);
    try std.testing.expectEqual(@as(?u8, 4), panel.player.random_slot);
    toggleRandomSlot(&panel.player.random_slot, 6);
    try std.testing.expectEqual(@as(?u8, 6), panel.player.random_slot);
    toggleRandomSlot(&panel.player.random_slot, 6);
    try std.testing.expectEqual(@as(?u8, null), panel.player.random_slot);
    toggleRandomSlot(&panel.player.random_slot, 2);
    try std.testing.expectEqual(@as(?u8, 2), panel.player.random_slot);
    toggleRandomSlot(&panel.player.random_slot, null);
    try std.testing.expectEqual(@as(?u8, null), panel.player.random_slot);

    panel.selectUid(&host, 17);
    toggleRandomSlot(&panel.player.random_slot, 3);
    panel.selectUid(&host, 0);
    try std.testing.expectEqual(@as(?u8, null), panel.player.random_slot);
}

test "stopping service clears cached rotations even when no player or draft is active" {
    const allocator = std.testing.allocator;
    var host: core.Host = .{ .io = std.testing.io, .allocator = allocator, .config_path = "unused", .view = .{ .state = .running } };
    var panel: Panel = .{};
    defer panel.deinit(allocator);

    panel.rotations = try allocator.dupe(game.Assets.Rotation, &.{
        .{ .entrance_id = 9, .group_id = 1001, .zone_id = 690431, .last_layer = 1 },
    });
    panel.rotations_loaded = true;
    try std.testing.expect(panel.listed_player == null);
    try std.testing.expectEqual(0, panel.data.uid);
    try std.testing.expect(!panel.hasScheduleDraft());

    panel.update(&host, .{ .state = .stopped }, false);
    try std.testing.expect(!panel.rotations_loaded);
    try std.testing.expectEqual(@as(usize, 0), panel.rotations.len);
}

test "applyFile accepts exact 128 KiB input and rejects 128 KiB + 1 byte" {
    const allocator = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", allocator);
    defer allocator.free(root);

    const exact = try allocator.alloc(u8, 128 * 1024);
    defer allocator.free(exact);
    @memset(exact, ' ');
    try tmp.dir.writeFile(io, .{ .sub_path = "exact.zon", .data = exact });
    const exact_path = try std.fs.path.join(allocator, &.{ root, "exact.zon" });
    defer allocator.free(exact_path);

    const over = try allocator.alloc(u8, 128 * 1024 + 1);
    defer allocator.free(over);
    @memset(over, ' ');
    try tmp.dir.writeFile(io, .{ .sub_path = "over.zon", .data = over });
    const over_path = try std.fs.path.join(allocator, &.{ root, "over.zon" });
    defer allocator.free(over_path);

    var host: core.Host = .{ .io = io, .allocator = allocator, .config_path = "unused" };
    host.view.state = .running;
    var panel: Panel = .{};
    defer panel.deinit(allocator);
    panel.data.uid = 7;

    try panel.applyFile(&host, exact_path);
    try std.testing.expect(panel.pending == .edit);
    try std.testing.expect(host.pending_command != null and host.pending_command.? == .edit);
    try std.testing.expectEqual(@as(usize, 128 * 1024), host.pending_command.?.edit.source.len);
    host.allocator.free(host.pending_command.?.edit.source);
    host.pending_command = null;
    host.view.admin_pending = false;

    try std.testing.expectError(error.StreamTooLong, panel.applyFile(&host, over_path));
}
