const std = @import("std");
const core = @import("phaethon");
const game = @import("game");
const gui = @import("native.zig");
const i18n = @import("i18n.zig");
const tr = i18n.tr;
const logging = @import("logging");
const Disc = @import("disc.zig");
const Names = @import("names.zig");
const PlayerState = @import("management_state.zig");
const ControlAgent = @import("control_agent.zig");
const DiscState = @import("disc_state.zig");
const ScheduleState = @import("schedule_state.zig");
const BossPracticeState = @import("boss_practice_state.zig");
const Panel = @This();

const AvatarField = PlayerState.AvatarField;
const Weapon = std.meta.Child(@FieldType(game.Admin.Operation, "weapons"));
const max_weapon_batch = 40;
const Property = game.Player.Equipment.Property;
const nodes = core.schedule_nodes;
const shiyu_nodes = core.shiyu_schedule_nodes;
const Action = enum { avatar, weapons, discs, random_discs };
pub const Page = enum {
    avatar,
    discs,
    schedule,

    pub fn label(page: Page) [:0]const u8 {
        return switch (page) {
            .avatar => tr("角色＆音擎", "Agents & W-Engines"),
            .discs => tr("驱动盘", "Drive Discs"),
            .schedule => tr("危局＆防卫战", "Assault & Shiyu"),
        };
    }
};
const Kind = enum {
    avatar,
    weapons,
    discs,
    random_discs,
    cleanup_discs,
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
            .cleanup_discs => "清理闲置驱动盘",
            .save => "保存玩家",
            .disconnect => "断开玩家",
            .schedule => "修改日程期号",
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
            .cleanup_discs => "Clean up idle discs",
            .save => "Save player",
            .disconnect => "Disconnect player",
            .schedule => "Change schedule rotation",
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

pub const AvatarTab = enum { agents, weapons };
const InlineReceipt = struct {
    active: bool = false,
    page: Page = .avatar,
    avatar_tab: AvatarTab = .agents,
    ok: bool = true,
    zh: [200:0]u8 = @splat(0),
    en: [200:0]u8 = @splat(0),

    fn text(self: *const InlineReceipt) [:0]const u8 {
        return std.mem.sliceTo(if (i18n.current == .en) &self.en else &self.zh, 0);
    }

    fn matches(self: *const InlineReceipt, page: Page, tab: AvatarTab) bool {
        if (!self.active or self.page != page) return false;
        if (page == .avatar and self.avatar_tab != tab) return false;
        return true;
    }
};

ids: []u32 = &.{},
listed_player: ?u32 = null,
list_error: ?anyerror = null,
player: PlayerDraft = .{},
data: PlayerState = .{},
pending: ?enum { inspect, edit, save, other } = null,
pending_context: ?Context = null,
submitted_avatar: bool = false,
submitted_count: usize = 0,
submitted_item_id: u32 = 0,
receipt: InlineReceipt = .{},
history: History = .{},
history_open: bool = false,
history_page_only: bool = true,
history_uid_only: bool = false,
page: Page = .avatar,
avatar_tab: AvatarTab = .agents,
weapon_rank_filter: enum { all, s_only, a_only } = .all,
agent_draft: ControlAgent.Draft = .{},
agent_queue: [ControlAgent.max_changes]AvatarField = undefined,
agent_queue_len: u8 = 0,
agent_queue_pos: u8 = 0,
agent_queue_avatar_id: u32 = 0,
cleanup: DiscState.CleanupState = .{},
cleanup_modal_requested: bool = false,
slot5_grouping: ?DiscState.Slot5Grouping = null,
slot5_selector: DiscState.Slot5Selector = .{},
disc_search: [96:0]u8 = @splat(0),
rotation_ids: [nodes.len][32:0]u8 = @splat(@splat(0)),
rotations: []game.Assets.Rotation = &.{},
rotations_loaded: bool = false,
shiyu_rotations: []game.Assets.Rotation = &.{},
shiyu_rotations_loaded: bool = false,
schedule: ScheduleState = ScheduleState.init(),
schedule_inputs: [ScheduleState.total_rows][32:0]u8 = @splat(@splat(0)),
schedule_syntax_err: [ScheduleState.total_rows]bool = @splat(false),
schedule_inputs_synced: bool = false,
local_error: [256:0]u8 = @splat(0),
local_error_en: [256:0]u8 = @splat(0),

pub fn deinit(panel: *Panel, allocator: std.mem.Allocator) void {
    panel.data.clearView(allocator);
    allocator.free(panel.ids);
    if (panel.rotations_loaded) allocator.free(panel.rotations);
    panel.rotations = &.{};
    panel.rotations_loaded = false;
    if (panel.shiyu_rotations_loaded) allocator.free(panel.shiyu_rotations);
    panel.shiyu_rotations = &.{};
    panel.shiyu_rotations_loaded = false;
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
    panel.agent_draft.reset();
    panel.agent_queue_len = 0;
    panel.agent_queue_pos = 0;
    panel.agent_queue_avatar_id = 0;
    panel.cleanup.syncFromView(null);
    panel.disc_search = @splat(0);
    panel.local_error[0] = 0;
    panel.clearReceipt();
    if (uid != 0) panel.inspect(host);
}

fn clearReceipt(panel: *Panel) void {
    panel.receipt.active = false;
    panel.receipt.zh[0] = 0;
    panel.receipt.en[0] = 0;
}

fn setReceipt(panel: *Panel, page: Page, tab: AvatarTab, ok: bool, zh: []const u8, en: []const u8) void {
    panel.receipt.active = true;
    panel.receipt.page = page;
    panel.receipt.avatar_tab = tab;
    panel.receipt.ok = ok;
    _ = i18n.copyTruncate(&panel.receipt.zh, zh);
    _ = i18n.copyTruncate(&panel.receipt.en, en);
}

/// Resets Drive Disc editing state after a confirmed creation so users get clear
/// visual confirmation without accidental duplicate minting: preserves the selected
/// set (and slot/main stat), resets substats/rolls to blank, and resets count to 1.
pub fn resetDiscDraftAfterSubmit(p: *PlayerDraft, random_mode: bool) void {
    p.disc_count_text = @splat(0);
    p.disc_count_text[0] = '1';
    if (random_mode) return;
    if (!p.free_disc) {
        p.normal_disc.subs = @splat(.{});
    } else {
        p.custom_disc.sub_count = 0;
        p.free_omitted = @splat(false);
        for (1..p.custom_disc.properties.len) |idx| {
            p.custom_disc.properties[idx] = .{};
        }
    }
}

fn recordInlineCompletion(panel: *Panel, target: Context, ok: bool, original: []const u8) void {
    const tab: AvatarTab = if (target.kind == .weapons) .weapons else .agents;
    if (!ok) {
        const msg = if (original.len != 0) original else "Operation failed";
        panel.setReceipt(target.page, tab, false, if (original.len != 0) original else "操作未完成", msg);
        return;
    }
    var zh_buf: [200]u8 = undefined;
    var en_buf: [200]u8 = undefined;
    const n = @max(@as(usize, 1), panel.submitted_count);
    switch (target.kind) {
        .avatar => panel.setReceipt(.avatar, .agents, true, "已保存角色修改", "Agent changes saved"),
        .weapons => {
            var wn_zh: [64]u8 = undefined;
            var wn_en: [64]u8 = undefined;
            const name_zh = weaponDisplayName(panel.submitted_item_id, .zh_cn, &wn_zh);
            const name_en = weaponDisplayName(panel.submitted_item_id, .en, &wn_en);
            panel.setReceipt(
                .avatar,
                .weapons,
                true,
                i18n.bufPrintTruncate(&zh_buf, "已发放 {d} 件「{s}」", .{ n, name_zh }),
                i18n.bufPrintTruncate(&en_buf, "Created {d} x \"{s}\"", .{ n, name_en }),
            );
        },
        .discs => {
            var sn_zh: [64]u8 = undefined;
            var sn_en: [64]u8 = undefined;
            const name_zh = Names.lookupLocale(.disc, panel.submitted_item_id, .zh_cn) orelse i18n.bufPrintTruncateZ(&sn_zh, "ID {d}", .{panel.submitted_item_id});
            const name_en = Names.lookupLocale(.disc, panel.submitted_item_id, .en) orelse i18n.bufPrintTruncateZ(&sn_en, "ID {d}", .{panel.submitted_item_id});
            panel.setReceipt(
                .discs,
                .agents,
                true,
                i18n.bufPrintTruncate(&zh_buf, "已发放 {d} 件「{s}」（副词条已重置）", .{ n, name_zh }),
                i18n.bufPrintTruncate(&en_buf, "Created {d} x \"{s}\" (substats reset)", .{ n, name_en }),
            );
        },
        .random_discs => {
            var sn_zh: [64]u8 = undefined;
            var sn_en: [64]u8 = undefined;
            const name_zh = Names.lookupLocale(.disc, panel.submitted_item_id, .zh_cn) orelse i18n.bufPrintTruncateZ(&sn_zh, "ID {d}", .{panel.submitted_item_id});
            const name_en = Names.lookupLocale(.disc, panel.submitted_item_id, .en) orelse i18n.bufPrintTruncateZ(&sn_en, "ID {d}", .{panel.submitted_item_id});
            panel.setReceipt(
                .discs,
                .agents,
                true,
                i18n.bufPrintTruncate(&zh_buf, "已生成 {d} 件「{s}」随机盘", .{ n, name_zh }),
                i18n.bufPrintTruncate(&en_buf, "Rolled {d} random \"{s}\" discs", .{ n, name_en }),
            );
        },
        .cleanup_discs => panel.setReceipt(.discs, .agents, true, "已清理闲置驱动盘", "Idle discs cleaned"),
        .schedule => panel.setReceipt(.schedule, .agents, true, "日程已保存，重登游戏生效", "Schedule saved; sign back in to apply"),
        else => {},
    }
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
        if (target.kind == .schedule and snapshot.admin_ok) {
            panel.rotation_ids = @splat(@splat(0));
            panel.schedule.syncFromSnapshot(snapshot, panel.rotations, panel.shiyu_rotations);
            panel.schedule.resetDraft(panel.rotations, panel.shiyu_rotations);
            panel.schedule_syntax_err = @splat(false);
            panel.schedule_inputs_synced = false;
        }
        if (snapshot.admin_ok) {
            switch (target.kind) {
                .discs => resetDiscDraftAfterSubmit(&panel.player, false),
                .random_discs => resetDiscDraftAfterSubmit(&panel.player, true),
                .weapons => panel.player.weapon_count = 1,
                else => {},
            }
        }
        const is_mid_agent_batch = pending == .edit and snapshot.admin_ok and panel.agent_queue_pos < panel.agent_queue_len and !closing and snapshot.state == .running;
        if (!is_mid_agent_batch) {
            panel.recordInlineCompletion(target, snapshot.admin_ok, original);
        }
    }
    switch (pending) {
        .inspect => {
            if (host.takePlayerView()) |view| {
                panel.data.accept(host.allocator, view) catch |err| {
                    panel.data.failRead(host.allocator);
                    panel.cleanup.syncFromView(null);
                    panel.reportError(host, null, "载入玩家数据", "Load player data", err);
                    return;
                };
                panel.cleanup.syncFromView(if (panel.data.view) |*v| v else null);
                if (panel.data.avatar()) |item| panel.agent_draft.syncFromAvatar(item);
            } else {
                panel.data.failRead(host.allocator);
                panel.cleanup.syncFromView(null);
                if (!snapshot.admin_ok) {
                    panel.local_error = snapshot.admin_result;
                    panel.local_error_en = snapshot.admin_result;
                }
            }
        },
        .edit, .save => {
            const is_cleanup = if (context) |target| target.kind == .cleanup_discs else false;
            if (is_cleanup) {
                panel.cleanup.markCompleted(if (panel.data.view) |*v| v else null);
            }
            if (pending == .edit and snapshot.admin_ok and panel.agent_queue_pos < panel.agent_queue_len and !closing and snapshot.state == .running) {
                const next_field = panel.agent_queue[panel.agent_queue_pos];
                panel.agent_queue_pos += 1;
                if (panel.sendEdit(host, .{ .avatar = .{ .id = panel.agent_queue_avatar_id, .field = next_field } })) |_| {
                    return;
                } else |err| {
                    panel.agent_queue_len = 0;
                    panel.agent_queue_pos = 0;
                    panel.reportError(host, .avatar, "编辑角色", "Edit agent", err);
                }
            } else {
                panel.agent_queue_len = 0;
                panel.agent_queue_pos = 0;
            }
            const same_player = if (context) |target| target.uid == panel.data.uid else false;
            if (same_player and pending == .edit and snapshot.admin_ok and panel.submitted_avatar) {
                panel.data.editor.dirty = false;
                panel.agent_draft.initialized = false;
            }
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
        if (panel.listed_player != null or panel.hasScheduleDraft() or panel.schedule.hasDirty() or panel.data.uid != 0 or panel.rotations_loaded or panel.shiyu_rotations_loaded) {
            panel.deinit(host.allocator);
            panel.* = .{
                .page = panel.page,
                .avatar_tab = panel.avatar_tab,
                .history = panel.history,
                .history_open = panel.history_open,
                .history_page_only = panel.history_page_only,
                .history_uid_only = panel.history_uid_only,
            };
        }
    }
}

fn editOperationKind(panel: *const Panel, operation: game.Admin.Operation) Kind {
    return switch (operation) {
        .avatar => .avatar,
        .weapons, .equipped_weapon => .weapons,
        .discs => if (panel.player.random_discs) .random_discs else .discs,
        .equipped_disc => .discs,
    };
}

fn record(panel: *Panel, when_ms: i64, context: Context, ok: bool, chinese: []const u8, english: []const u8, original: bool) void {
    var entry: Entry = .{ .when_ms = when_ms, .context = context, .ok = ok, .original = original };
    const shortened_chinese = i18n.copyTruncate(&entry.chinese, chinese);
    const shortened_english = i18n.copyTruncate(&entry.english, english);
    entry.truncated = shortened_chinese or shortened_english;
    panel.history.append(entry);
}

fn drawEntry(entry: *const Entry) void {
    var buffer: [256]u8 = undefined;
    var time: [40]u8 = undefined;
    const status = if (entry.ok) tr("已完成", "Completed") else tr("失败", "Failed");
    const title = if (entry.context.uid) |uid|
        i18n.bufPrintTruncateZ(&buffer, "{s} · UID {d} · {s} · {s}", .{ logging.formatTime(&time, entry.when_ms), uid, entry.context.kind.label(), status })
    else
        i18n.bufPrintTruncateZ(&buffer, "{s} · {s} · {s} · {s}", .{ logging.formatTime(&time, entry.when_ms), tr("全局", "Global"), entry.context.kind.label(), status });
    gui.pyrois_gui_text_wrapped(title.ptr, title.len);
    const message = std.mem.sliceTo(if (i18n.current == .en) &entry.english else &entry.chinese, 0);
    if (message.len == 0) {
        gui.pyrois_gui_v9_muted_text(tr("无额外说明。", "No additional details."));
    } else {
        gui.pyrois_gui_text_wrapped(message.ptr, message.len);
    }
    if (entry.truncated) gui.pyrois_gui_v9_muted_text(tr("（内容过长已截断）", "(Truncated)"));
}

fn drawHistoryModal(panel: *Panel, trigger_open: bool) void {
    const popup_id = tr("操作历史###management-history", "Operation history###management-history");
    if (trigger_open) gui.pyrois_gui_open_popup(popup_id);
    if (!panel.history_open) return;
    if (!gui.pyrois_gui_begin_sized_popup(popup_id, 640, 440, &panel.history_open)) return;
    defer gui.pyrois_gui_end_popup();
    if (panel.history.len == 0) {
        gui.pyrois_gui_v9_muted_text(tr("本次会话暂无修改记录。", "No operations recorded in this session yet."));
    } else {
        var buffer: [160]u8 = undefined;
        _ = gui.pyrois_gui_v9_toggle("history_page_toggle", tr("仅当前子页", "Current subpage only"), &panel.history_page_only, false, null);
        gui.pyrois_gui_v9_same_line_gap(16);
        _ = gui.pyrois_gui_v9_toggle("history_uid_toggle", tr("仅当前 UID", "Current UID only"), &panel.history_uid_only, false, null);
        gui.pyrois_gui_v9_vgap(4);
        const summary = format(&buffer, "保留最近 {d} 条（已淘汰 {d} 条）", "Showing {d} recent entries ({d} older dropped)", .{ panel.history.len, panel.history.dropped });
        gui.pyrois_gui_v9_muted_text(summary);
        gui.pyrois_gui_v9_vgap(6);
        const visible = gui.pyrois_gui_v9_begin_soft_well("history_scroll", 12, 10, gui.pyrois_gui_v9_px(290));
        defer gui.pyrois_gui_v9_end_soft_well();
        if (visible) {
            var count: usize = 0;
            var index = panel.history.len;
            while (index > 0) {
                index -= 1;
                const entry = &panel.history.entries[index];
                if (!entry.matches(if (panel.history_page_only) panel.page else null, if (panel.history_uid_only) panel.data.uid else null)) continue;
                if (count != 0) {
                    gui.pyrois_gui_v9_vgap(6);
                    gui.pyrois_gui_v9_hairline(true);
                    gui.pyrois_gui_v9_vgap(6);
                }
                drawEntry(entry);
                count += 1;
            }
            if (count == 0) gui.pyrois_gui_v9_muted_text(tr("没有符合筛选条件的记录。", "No records match the current filters."));
        }
    }
    gui.pyrois_gui_v9_vgap(8);
    if (gui.pyrois_gui_v9_button("history_close", tr("关闭", "Close"), .primary, 88, 32, null)) {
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

    var header_buf: [224]u8 = undefined;
    var open_history = false;

    if (gui.pyrois_gui_v9_begin_topbar("control_topbar", panel.page.label())) {
        // Inline sub-mode segmented control
        switch (panel.page) {
            .avatar => {
                const seg_labels = [_][*:0]const u8{
                    tr("角色", "Agents"),
                    tr("音擎", "W-Engines"),
                };
                var seg_idx: c_int = @backingInt(panel.avatar_tab);
                if (gui.pyrois_gui_v9_segmented("ctrl_avatar_seg", &seg_labels, 2, &seg_idx, 30, 0, false, null)) {
                    const next_tab: AvatarTab = if (seg_idx == 1) .weapons else .agents;
                    if (next_tab != panel.avatar_tab) {
                        panel.avatar_tab = next_tab;
                        panel.clearReceipt();
                    }
                }
            },
            .discs => {
                const seg_labels = [_][*:0]const u8{
                    tr("常规精调", "Standard"),
                    tr("自由定制", "Custom"),
                    tr("批量随机", "Random"),
                };
                var mode_idx: c_int = if (panel.player.random_discs) 2 else if (panel.player.free_disc) 1 else 0;
                const prev_mode = mode_idx;
                if (gui.pyrois_gui_v9_segmented("ctrl_disc_seg", &seg_labels, 3, &mode_idx, 30, 0, false, null) and mode_idx != prev_mode) {
                    panel.clearReceipt();
                    const was_free = panel.player.free_disc;
                    switch (mode_idx) {
                        0 => {
                            panel.player.random_discs = false;
                            panel.player.free_disc = false;
                            if (was_free and panel.player.normal_disc.suit == 0) {
                                panel.player.normal_disc.suit = panel.player.custom_disc.suit;
                                panel.player.normal_disc.slot = panel.player.custom_disc.slot;
                                updateMain(&panel.player.normal_disc);
                            }
                        },
                        1 => {
                            panel.player.random_discs = false;
                            panel.player.free_disc = true;
                            if (!was_free) seedFreeDraft(&panel.player);
                        },
                        2 => {
                            panel.player.random_discs = true;
                        },
                        else => {},
                    }
                }
            },
            .schedule => {
                gui.pyrois_gui_v9_muted_text_vc(tr("全局生效", "Global scope"), 30);
            },
        }

        // Right-aligned toolbar cluster
        const hist_lbl = tr("操作历史", "History");
        const refresh_lbl = tr("刷新", "Refresh");
        const cleanup_lbl = tr("清理闲置盘", "Clean up discs");
        const gap_px = gui.pyrois_gui_v9_px(8);
        const hist_w = gui.pyrois_gui_v9_measure_button_w(hist_lbl, 82, 30);

        if (!global_scope) {
            const combo_w = gui.pyrois_gui_v9_px(164);
            const ref_w = gui.pyrois_gui_v9_measure_button_w(refresh_lbl, 62, 30);
            const show_cleanup = panel.page == .discs;
            const cl_w = if (show_cleanup) gui.pyrois_gui_v9_measure_button_w(cleanup_lbl, 98, 30) + gap_px else 0;
            const total_w = combo_w + gap_px + ref_w + gap_px + cl_w + hist_w;
            gui.pyrois_gui_same_line();
            gui.pyrois_gui_v9_align_right_px(total_w, 30);

            const uid = panel.data.uid;
            const selectable = running and panel.list_error == null and panel.ids.len != 0 and !busy and panel.pending == null;
            const uid_preview: [:0]const u8 = if (!running)
                tr("服务器未运行", "Server offline")
            else if (panel.list_error != null)
                tr("读取失败", "Read failed")
            else if (panel.ids.len == 0)
                tr("暂无玩家", "No players")
            else if (uid == 0)
                tr("请选择玩家", "Select a player")
            else
                uidLabel(&header_buf, uid, snapshot);
            const uid_reason: ?[*:0]const u8 = if (!running)
                tr("请先启动服务器", "Start the server first")
            else if (busy)
                tr("后台操作进行中", "Operation in progress")
            else
                null;
            if (gui.pyrois_gui_v9_combo_trigger("ctrl_uid_combo", uid_preview, combo_w, 30, !selectable, uid_reason)) {
                gui.pyrois_gui_open_popup("ctrl_uid_popup");
            }
            if (gui.pyrois_gui_v9_begin_combo_popup("ctrl_uid_popup", combo_w, 240)) {
                defer gui.pyrois_gui_v9_end_combo_popup();
                for (panel.ids) |id| {
                    var ub: [64]u8 = undefined;
                    if (gui.pyrois_gui_selectable(uidLabel(&ub, id, snapshot), id == uid) and id != uid) {
                        panel.selectUid(host, id);
                    }
                }
            }
            gui.pyrois_gui_v9_same_line_gap(8);
            if (gui.pyrois_gui_v9_button("ctrl_refresh", refresh_lbl, if (!running or busy) .disabled else .subtle, 62, 30, if (!running) tr("请先启动服务器", "Start the server first") else if (busy) tr("后台操作进行中", "Operation in progress") else null)) {
                panel.refreshTarget(host, snapshot.player_uid);
            }
            if (show_cleanup) {
                gui.pyrois_gui_v9_same_line_gap(8);
                const can_open_cleanup = running and !busy and panel.data.view != null;
                if (gui.pyrois_gui_v9_button("ctrl_cleanup_discs", cleanup_lbl, if (can_open_cleanup) .danger_ghost else .disabled, 98, 30, if (!running) tr("请先启动服务器", "Start the server first") else if (panel.data.view == null) tr("请先读取账号数据", "Load account data first") else if (busy) tr("后台操作进行中", "Operation in progress") else null)) {
                    panel.cleanup.syncFromView(if (panel.data.view) |*v| v else null);
                    panel.cleanup_modal_requested = true;
                }
            }
            gui.pyrois_gui_v9_same_line_gap(8);
        } else {
            gui.pyrois_gui_same_line();
            gui.pyrois_gui_v9_align_right_px(hist_w, 30);
        }

        if (gui.pyrois_gui_v9_button("ctrl_history", hist_lbl, .subtle, 82, 30, null)) {
            panel.history_open = true;
            open_history = true;
        }
    }
    gui.pyrois_gui_v9_end_topbar();

    panel.drawHistoryModal(open_history);
    if (panel.page == .discs) {
        panel.drawCleanupDiscsModal(host, running and !busy);
    }

    // Inline error alert strip (if any)
    if (panel.list_error) |err| {
        const open_err = gui.pyrois_gui_v9_begin_alert_well("ctrl_list_err", .err);
        defer gui.pyrois_gui_v9_end_alert_well();
        if (open_err) {
            gui.pyrois_gui_text(format(&header_buf, "玩家名单读取失败（{t}），请点「刷新」重试。", "Could not read player list ({t}). Click Refresh.", .{err}));
        }
    } else if (panel.local_error[0] != 0) {
        const open_err = gui.pyrois_gui_v9_begin_alert_well("ctrl_local_err", .err);
        defer gui.pyrois_gui_v9_end_alert_well();
        if (open_err) {
            const err_text = std.mem.sliceTo(if (i18n.current == .en) &panel.local_error_en else &panel.local_error, 0);
            gui.pyrois_gui_v9_status_dot_text(err_text, .failure, true);
        }
    }

    const ready = running and !closing and !snapshot.admin_pending and panel.pending == null and (global_scope or (panel.list_error == null and panel.data.view != null));

    switch (panel.page) {
        .avatar => switch (panel.avatar_tab) {
            .agents => panel.drawAgentsTab(host, ready, running),
            .weapons => panel.drawWeaponsTab(host, ready, running),
        },
        .discs => panel.drawDiscsPage(host, ready, running),
        .schedule => panel.drawSchedulePage(host, snapshot, ready) catch |err|
            panel.reportError(host, .schedule, "全局日程", "Edit schedule", err),
    }
}

fn drawAgentsTab(panel: *Panel, host: *core.Host, ready: bool, running: bool) void {
    const fb: ControlAgent.FooterFeedback = .{
        .pending = panel.pending == .edit and (if (panel.pending_context) |c| c.kind == .avatar else false),
        .active = panel.receipt.matches(.avatar, .agents),
        .ok = panel.receipt.ok,
        .text = panel.receipt.text(),
    };
    const act = ControlAgent.draw(&panel.agent_draft, &panel.data, ready, running, host.admin_path != null, fb);
    switch (act) {
        .none => {},
        .reset_draft => {
            panel.clearReceipt();
            if (panel.data.avatar()) |item| panel.agent_draft.loadFromAvatar(item);
        },
        .apply_admin_file => if (host.admin_path) |file| {
            panel.clearReceipt();
            panel.applyFile(host, file) catch |err| panel.reportError(host, .operation_file, "应用操作文件", "Apply operation file", err);
        },
        .apply_changes => if (panel.data.avatar()) |item| {
            panel.clearReceipt();
            const changes = panel.agent_draft.collectChanges(item, &panel.agent_queue);
            if (changes.len == 0) return;
            panel.agent_queue_avatar_id = @backingInt(item.id);
            panel.agent_queue_len = @intCast(changes.len);
            panel.agent_queue_pos = 1;
            panel.sendEdit(host, .{ .avatar = .{ .id = panel.agent_queue_avatar_id, .field = changes[0] } }) catch |err| {
                panel.agent_queue_len = 0;
                panel.agent_queue_pos = 0;
                panel.reportError(host, .avatar, "编辑角色", "Edit agent", err);
            };
        },
    }
}

fn drawWeaponsTab(panel: *Panel, host: *core.Host, ready: bool, running: bool) void {
    const p = &panel.player;
    const locale = Names.currentLocale();
    // Promotion tier always follows level automatically (1..20 -> 1, 21..30 -> 2, ..., 51..60 -> 5).
    p.weapon.star = Disc.weaponStarForLevel(p.weapon.level);

    const side_by_side = gui.pyrois_gui_v9_avail_width() >= gui.pyrois_gui_v9_px(680);
    if (side_by_side) {
        const host_open = gui.pyrois_gui_v9_begin_split_host("control_weapons_host", 56.0);
        defer gui.pyrois_gui_v9_end_split_host();
        if (host_open) {
            const avail = gui.pyrois_gui_v9_avail_width();
            const right_pane_w = gui.pyrois_gui_v9_px(336);
            const left_w = @max(gui.pyrois_gui_v9_px(360), avail - right_pane_w);

            const left_open = gui.pyrois_gui_v9_begin_split_pane("weapon_config_pane", left_w, false, true);
            if (left_open) {
                drawWeaponConfigFields(panel, host, ready, locale);
            }
            gui.pyrois_gui_v9_end_split_pane();

            gui.pyrois_gui_v9_same_line_gap(0);

            const right_open = gui.pyrois_gui_v9_begin_split_pane("weapon_preview_pane", 0, false, false);
            if (right_open) {
                drawWeaponPreviewCard(panel, false, 0);
            }
            gui.pyrois_gui_v9_end_split_pane();
        }
    } else {
        const body_open = gui.pyrois_gui_v9_begin_body("control_weapons_body", 56.0, true);
        defer gui.pyrois_gui_v9_end_body();
        if (body_open) {
            drawWeaponConfigFields(panel, host, ready, locale);
            gui.pyrois_gui_v9_vgap(16);
            drawWeaponPreviewCard(panel, false, 0);
        }
    }

    {
        const footer_open = gui.pyrois_gui_v9_begin_sticky_footer("control_weapons_footer", 56.0);
        defer gui.pyrois_gui_v9_end_sticky_footer();
        if (footer_open) {
            const is_submitting = panel.pending == .edit and (if (panel.pending_context) |c| c.kind == .weapons else false);
            if (is_submitting) {
                gui.pyrois_gui_v9_status_dot_text_vc(tr("正在发放音擎…", "Creating W-Engines..."), .pending, true, 34);
            } else if (panel.receipt.matches(.avatar, .weapons)) {
                gui.pyrois_gui_v9_status_dot_text_vc(panel.receipt.text(), if (panel.receipt.ok) .active else .failure, true, 34);
            } else {
                var sum_buf: [128]u8 = undefined;
                gui.pyrois_gui_v9_muted_text_vc(i18n.formatTruncate(&sum_buf, "Lv.{d} · 精炼 {d} · 共 {d} 件", "Lv.{d} · R{d} · x{d}", .{
                    p.weapon.level,
                    p.weapon.refine,
                    p.weapon_count,
                }), 34);
            }

            const count = weaponBatchCount(p);
            const can_create = ready and count != null;
            var cta_buf: [160]u8 = undefined;
            const cta_lbl: [:0]const u8 = if (p.weapon.id != 0 and !Names.isBRankWeapon(p.weapon.id)) blk: {
                var wname_cta_buf: [64]u8 = undefined;
                const nm = weaponDisplayName(p.weapon.id, locale, &wname_cta_buf);
                break :blk i18n.formatTruncate(&cta_buf, "发放 {d} 件「{s}」", "Create {d} x \"{s}\"", .{ p.weapon_count, nm });
            } else tr("发放音擎", "Create W-Engines");
            const cta_w = gui.pyrois_gui_v9_measure_button_w(cta_lbl, 128, 34);
            gui.pyrois_gui_same_line();
            gui.pyrois_gui_v9_align_right_px(cta_w, 34);
            const reason: ?[*:0]const u8 = if (!running)
                tr("请先启动服务器", "Start the server first")
            else if (p.weapon.id == 0 or Names.isBRankWeapon(p.weapon.id))
                tr("请先选择 A 级或 S 级音擎", "Select an A- or S-Rank W-Engine first")
            else if (!ready)
                tr("请先读取账号或等待当前操作完成", "Load an account or wait for current operation")
            else
                null;
            if (gui.pyrois_gui_v9_button("weapon_create_cta", cta_lbl, if (can_create) .primary else .disabled, 128, 34, reason)) {
                var item = p.weapon;
                item.star = Disc.weaponStarForLevel(item.level);
                const items: [max_weapon_batch]Weapon = @splat(item);
                panel.submitted_count = count.?;
                panel.submitted_item_id = item.id;
                panel.clearReceipt();
                panel.sendEdit(host, .{ .weapons = items[0..count.?] }) catch |err|
                    panel.reportError(host, .weapons, "创建音擎", "Create W-Engines", err);
            }
        }
    }
}

fn drawWeaponConfigFields(panel: *Panel, host: *core.Host, ready: bool, locale: game.Assets.Locale) void {
    const p = &panel.player;
    const prev_weapon = p.weapon;
    const prev_count = p.weapon_count;
    defer {
        if (!std.meta.eql(prev_weapon, p.weapon) or prev_count != p.weapon_count) {
            panel.clearReceipt();
        }
    }
    const inner_w = @max(gui.pyrois_gui_v9_px(220), gui.pyrois_gui_v9_avail_width());

    // Compact header row: section title on left + All/S/A filter inline on right
    gui.pyrois_gui_v9_section_label(tr("选择音擎", "Select W-Engine"));
    gui.pyrois_gui_v9_same_line_gap(14);
    const rank_labels = [_][*:0]const u8{
        tr("全部", "All"),
        "S",
        "A",
    };
    var rank_idx: c_int = @backingInt(panel.weapon_rank_filter);
    if (gui.pyrois_gui_v9_segmented("weapon_rank_seg", &rank_labels, 3, &rank_idx, 28, 0, false, null)) {
        panel.weapon_rank_filter = switch (rank_idx) {
            1 => .s_only,
            2 => .a_only,
            else => .all,
        };
    }

    var preview_buf: [200]u8 = undefined;
    var wname_buf: [64]u8 = undefined;
    const w_preview: [:0]const u8 = if (p.weapon.id == 0 or Names.isBRankWeapon(p.weapon.id))
        tr("请选择 A 级或 S 级音擎…", "Select an A- or S-Rank W-Engine...")
    else blk: {
        const raw_nm = Names.lookupLocale(.weapon, p.weapon.id, locale);
        if (raw_nm != null and !Names.isPlaceholderText(raw_nm.?)) {
            break :blk i18n.bufPrintTruncateZ(&preview_buf, "[{c}]  {s}  ·  #{d}", .{ Names.weaponRank(p.weapon.id), raw_nm.?, p.weapon.id });
        }
        const fallback = weaponDisplayName(p.weapon.id, locale, &wname_buf);
        break :blk i18n.bufPrintTruncateZ(&preview_buf, "[{c}]  {s}", .{ Names.weaponRank(p.weapon.id), fallback });
    };
    if (gui.pyrois_gui_v9_combo_trigger("weapon_select_combo", w_preview, inner_w, 36, false, null)) {
        gui.pyrois_gui_open_popup("weapon_select_popup");
    }
    if (gui.pyrois_gui_v9_begin_combo_popup("weapon_select_popup", @max(inner_w, gui.pyrois_gui_v9_px(360)), 360)) {
        defer gui.pyrois_gui_v9_end_combo_popup();
        gui.pyrois_gui_picker_search(tr("搜索音擎名称或 ID…", "Search name or ID..."), &p.weapon_search, p.weapon_search.len + 1);
        gui.pyrois_gui_v9_vgap(4);
        const pop_w = @max(gui.pyrois_gui_v9_px(240), gui.pyrois_gui_v9_avail_width());
        const search = std.mem.sliceTo(&p.weapon_search, 0);
        var found: usize = 0;
        var choices = Names.byDescendingId(.weapon);
        var id_key_buf: [32]u8 = undefined;
        var id_tag_buf: [32]u8 = undefined;
        while (choices.next()) |entry| {
            if (Names.isBRankWeapon(entry.id)) continue;
            const rk = Names.weaponRank(entry.id);
            if (panel.weapon_rank_filter == .s_only and rk != 'S') continue;
            if (panel.weapon_rank_filter == .a_only and rk != 'A') continue;
            if (!matchesEntry(search, entry.chs, entry.en, entry.id)) continue;
            found += 1;
            const raw_lbl = entry.label(locale);
            const unnamed = Names.isPlaceholderText(raw_lbl);
            const disp_name: [:0]const u8 = if (unnamed)
                tr("未命名音擎", "Unnamed W-Engine")
            else
                raw_lbl;
            const id_tag = i18n.bufPrintTruncateZ(&id_tag_buf, "#{d}", .{entry.id});
            const row_id = i18n.bufPrintTruncateZ(&id_key_buf, "wp_{d}", .{entry.id});
            if (gui.pyrois_gui_v9_weapon_picker_item(row_id, rk, disp_name, id_tag, p.weapon.id == entry.id, pop_w)) {
                p.weapon.id = entry.id;
                gui.pyrois_gui_close_popup();
            }
        }
        if (found == 0) gui.pyrois_gui_v9_muted_text(tr("没有匹配的音擎。", "No matching W-Engines."));
    }

    gui.pyrois_gui_v9_hairline(true);

    // Level (promotion tier automatically follows level)
    gui.pyrois_gui_v9_section_label(tr("等级", "Level"));
    gui.pyrois_gui_v9_same_line_gap(10);
    gui.pyrois_gui_v9_muted_text_vc(tr("突破随等级自动匹配", "Promotion matches level"), 22);
    var lv_i: c_int = @intCast(std.math.clamp(p.weapon.level, 1, 60));
    if (gui.pyrois_gui_v9_stepper("weapon_lv", &lv_i, 1, 60, 60, 10, gui.pyrois_gui_v9_px(142), false, null)) {
        p.weapon.level = @intCast(std.math.clamp(lv_i, 1, 60));
        p.weapon.star = Disc.weaponStarForLevel(p.weapon.level);
    }
    gui.pyrois_gui_v9_same_line_gap(10);
    if (gui.pyrois_gui_v9_button("weapon_preset_base", tr("白板 (1)", "Base (1)"), if (p.weapon.level == 1 and p.weapon.refine == 1) .selected else .subtle, 84, 32, null)) {
        p.weapon.level = 1;
        p.weapon.star = Disc.weaponStarForLevel(1);
        p.weapon.refine = 1;
    }
    gui.pyrois_gui_v9_same_line_gap(8);
    if (gui.pyrois_gui_v9_button("weapon_preset_max", tr("满配 (60)", "Max (60)"), if (p.weapon.level == 60 and p.weapon.refine == 5) .selected else .subtle, 88, 32, null)) {
        p.weapon.level = 60;
        p.weapon.star = Disc.weaponStarForLevel(60);
        p.weapon.refine = 5;
    }

    gui.pyrois_gui_v9_vgap(10);

    // Refinement (1-5)
    const digits5 = [_][*:0]const u8{ "1", "2", "3", "4", "5" };
    gui.pyrois_gui_v9_section_label(tr("精炼等级", "Refinement"));
    var ref_idx: c_int = @intCast(std.math.clamp(p.weapon.refine, 1, 5) - 1);
    if (gui.pyrois_gui_v9_direct_select("weapon_refine", &digits5, 5, &ref_idx, false, 36)) {
        p.weapon.refine = @intCast(std.math.clamp(ref_idx, 0, 4) + 1);
    }

    gui.pyrois_gui_v9_vgap(10);

    // Batch count
    gui.pyrois_gui_v9_section_label(tr("发放件数", "Count"));
    gui.pyrois_gui_v9_same_line_gap(10);
    _ = gui.pyrois_gui_v9_badge_vc(tr("单次最多 40 件", "Max 40"), .muted, 24);
    var cnt_i: c_int = @intCast(std.math.clamp(p.weapon_count, 1, max_weapon_batch));
    if (gui.pyrois_gui_v9_stepper("weapon_cnt", &cnt_i, 1, max_weapon_batch, 1, 5, gui.pyrois_gui_v9_px(142), false, null)) {
        p.weapon_count = @intCast(std.math.clamp(cnt_i, 1, max_weapon_batch));
    }
    const quick_counts = [_]u8{ 1, 5, 10 };
    for (quick_counts) |q| {
        gui.pyrois_gui_v9_same_line_gap(8);
        var qid_buf: [24]u8 = undefined;
        var qlbl_buf: [16]u8 = undefined;
        const qid = i18n.bufPrintTruncateZ(&qid_buf, "weapon_cnt_q_{d}", .{q});
        const qlbl = i18n.bufPrintTruncateZ(&qlbl_buf, "{d}", .{q});
        if (gui.pyrois_gui_v9_button(qid, qlbl, if (p.weapon_count == q) .selected else .subtle, 42, 32, null)) {
            p.weapon_count = q;
        }
    }

    if (host.admin_path) |file| {
        gui.pyrois_gui_v9_vgap(12);
        gui.pyrois_gui_v9_hairline(true);
        if (gui.pyrois_gui_v9_button("weapon_admin_file", tr("应用操作文件", "Apply operation file"), if (ready) .secondary else .disabled, 132, 32, if (!ready) tr("请先启动服务器并读取账号", "Start the server and load an account first") else null)) {
            panel.applyFile(host, file) catch |err| panel.reportError(host, .operation_file, "应用操作文件", "Apply operation file", err);
        }
    }
}

fn drawWeaponPreviewCard(panel: *const Panel, side_by_side: bool, width_px: f32) void {
    _ = side_by_side;
    _ = width_px;
    const p = &panel.player;
    const locale = Names.currentLocale();
    const open = gui.pyrois_gui_v9_begin_framed_well("weapon_preview_card", 18, 16, 0);
    defer gui.pyrois_gui_v9_end_framed_well();
    if (!open) return;

    const inner_w = @max(gui.pyrois_gui_v9_px(140), gui.pyrois_gui_v9_avail_width());
    if (p.weapon.id == 0 or Names.isBRankWeapon(p.weapon.id)) {
        gui.pyrois_gui_v9_section_label(tr("音擎属性预览", "W-Engine Preview"));
        gui.pyrois_gui_v9_vgap(6);
        const well = gui.pyrois_gui_v9_begin_soft_well("weapon_prev_empty", 14, 14, 0);
        defer gui.pyrois_gui_v9_end_soft_well();
        if (well) {
            gui.pyrois_gui_v9_muted_text(tr("在左侧选择 A 级或 S 级音擎后，此处将实时展示对应等级的基础攻击力、高级属性与精炼状态。", "Choose an A- or S-Rank W-Engine on the left to preview its live base ATK, advanced stat, and refinement."));
        }
        return;
    }

    var wname_buf: [64]u8 = undefined;
    var id_tag_buf: [24]u8 = undefined;
    const nm = weaponDisplayName(p.weapon.id, locale, &wname_buf);
    const id_tag = i18n.bufPrintTruncateZ(&id_tag_buf, "#{d}", .{p.weapon.id});
    gui.pyrois_gui_v9_item_header(Names.weaponRank(p.weapon.id), nm, id_tag, inner_w);

    var meta_buf: [96]u8 = undefined;
    gui.pyrois_gui_v9_muted_text(i18n.formatTruncate(&meta_buf, "Lv.{d} / 60  ·  精炼 {d}", "Lv.{d} / 60  ·  R{d}", .{
        p.weapon.level,
        p.weapon.refine,
    }));

    gui.pyrois_gui_v9_hairline(true);
    gui.pyrois_gui_v9_micro_label(tr("属性面板", "Stats"));

    const eff_star = Disc.weaponStarForLevel(p.weapon.level);
    if (Names.activeCatalog()) |cat| {
        if (Disc.calcWeaponStats(cat, p.weapon.id, p.weapon.level, eff_star)) |st| {
            var base_v_buf: [32]u8 = undefined;
            var rand_v_buf: [32]u8 = undefined;
            const base_v = Disc.formatPropertyValue(&base_v_buf, st.base_key, st.base_value);
            const rand_v = Disc.formatPropertyValue(&rand_v_buf, st.rand_key, st.rand_value);
            gui.pyrois_gui_v9_stat_pill(Disc.propertyShortLabel(st.base_key), null, base_v, true, inner_w, 36);
            gui.pyrois_gui_v9_stat_pill(Disc.propertyShortLabel(st.rand_key), null, rand_v, false, inner_w, 36);
        } else {
            gui.pyrois_gui_v9_muted_text(tr("当前模板暂无属性明细。", "No stat preview available for this template."));
        }
    } else {
        gui.pyrois_gui_v9_muted_text(tr("资源目录加载后将显示实时属性。", "Stats preview available once catalog loads."));
    }

    gui.pyrois_gui_v9_vgap(4);
    var ref_buf: [64]u8 = undefined;
    gui.pyrois_gui_v9_micro_label(i18n.formatTruncate(&ref_buf, "精炼阶段 {d} / 5", "Refinement {d} / 5", .{p.weapon.refine}));
    gui.pyrois_gui_v9_disc_pip_bar("weapon_refine_pips", p.weapon.refine, 5, inner_w);
}

fn ensureSlot5Grouping(panel: *Panel) *const DiscState.Slot5Grouping {
    if (panel.slot5_grouping == null) {
        if (Names.activeCatalog()) |cat| {
            panel.slot5_grouping = DiscState.Slot5Grouping.fromCatalog(cat) catch DiscState.Slot5Grouping.fromActiveDiscRules();
        } else {
            panel.slot5_grouping = DiscState.Slot5Grouping.fromActiveDiscRules();
        }
        panel.slot5_selector = DiscState.Slot5Selector.init(&panel.slot5_grouping.?, panel.player.normal_disc.main);
    }
    return &panel.slot5_grouping.?;
}

fn drawDiscSetCombo(panel: *Panel, suit: *u32, width_px: f32) void {
    const locale = Names.currentLocale();
    var preview_buf: [200]u8 = undefined;
    const preview: [:0]const u8 = if (suit.* == 0)
        tr("请选择驱动盘套装…", "Choose a Drive Disc set...")
    else blk: {
        const nm = Names.lookupLocale(.disc, suit.*, locale) orelse i18n.bufPrintTruncateZ(&preview_buf, "ID {d}", .{suit.*});
        break :blk i18n.bufPrintTruncateZ(&preview_buf, "{s} · ID {d}", .{ nm, suit.* });
    };
    if (gui.pyrois_gui_v9_combo_trigger("disc_set_combo", preview, width_px, 34, false, null)) {
        gui.pyrois_gui_open_popup("disc_set_popup");
    }
    if (gui.pyrois_gui_v9_begin_combo_popup("disc_set_popup", @max(width_px, gui.pyrois_gui_v9_px(340)), 340)) {
        defer gui.pyrois_gui_v9_end_combo_popup();
        gui.pyrois_gui_picker_search(tr("搜索套装名称或 ID…", "Search set name or ID..."), &panel.disc_search, panel.disc_search.len + 1);
        gui.pyrois_gui_v9_vgap(4);
        const pop_w = @max(gui.pyrois_gui_v9_px(220), gui.pyrois_gui_v9_avail_width());
        const search = std.mem.sliceTo(&panel.disc_search, 0);
        var choices = Names.byDescendingId(.disc);
        var row_id_buf: [32]u8 = undefined;
        var id_tag_buf: [32]u8 = undefined;
        var found: usize = 0;
        while (choices.next()) |entry| {
            if (!matchesEntry(search, entry.chs, entry.en, entry.id)) continue;
            found += 1;
            const raw_lbl = entry.label(locale);
            const disp_name: [:0]const u8 = if (Names.isPlaceholderText(raw_lbl)) tr("未命名套装", "Unnamed set") else raw_lbl;
            if (gui.pyrois_gui_v9_weapon_picker_item(
                i18n.bufPrintTruncateZ(&row_id_buf, "ds_{d}", .{entry.id}),
                'S',
                disp_name,
                i18n.bufPrintTruncateZ(&id_tag_buf, "#{d}", .{entry.id}),
                suit.* == entry.id,
                pop_w,
            )) {
                suit.* = entry.id;
                gui.pyrois_gui_close_popup();
            }
        }
        if (found == 0) gui.pyrois_gui_v9_muted_text(tr("没有匹配的套装。", "No matching sets."));
    }
}

fn drawDiscConfigFields(
    panel: *Panel,
    host: *core.Host,
    ready: bool,
    properties: *[5]Property,
    count: ?usize,
) ?game.Admin.DiscSpec {
    const p = &panel.player;
    const prev_normal = p.normal_disc;
    const prev_custom = p.custom_disc;
    const prev_suit = p.suit;
    const prev_rslot = p.random_slot;
    const prev_cnt_text = p.disc_count_text;
    defer {
        if (!std.meta.eql(prev_normal, p.normal_disc) or
            !std.meta.eql(prev_custom, p.custom_disc) or
            prev_suit != p.suit or
            prev_rslot != p.random_slot or
            !std.mem.eql(u8, &prev_cnt_text, &p.disc_count_text))
        {
            panel.clearReceipt();
        }
    }
    var built_spec: ?game.Admin.DiscSpec = null;
    const inner_w = @max(gui.pyrois_gui_v9_px(220), gui.pyrois_gui_v9_avail_width());
    const suit_ptr = if (p.random_discs) &p.suit else if (p.free_disc) &p.custom_disc.suit else &p.normal_disc.suit;

    // 1. Set
    gui.pyrois_gui_v9_heading_label(tr("套装", "Set"));
    drawDiscSetCombo(panel, suit_ptr, inner_w);

    gui.pyrois_gui_v9_vgap(2);

    // 2. Slot
    gui.pyrois_gui_v9_heading_label(tr("盘位", "Slot"));
    if (p.random_discs) {
        const rlabels = [_][*:0]const u8{ tr("随机", "Random"), "1", "2", "3", "4", "5", "6" };
        var ridx: c_int = if (p.random_slot) |s| @intCast(s) else 0;
        if (gui.pyrois_gui_v9_direct_select("disc_rand_slot", &rlabels, 7, &ridx, false, 34)) {
            p.random_slot = if (ridx == 0) null else @intCast(ridx);
        }
        gui.pyrois_gui_v9_vgap(6);
        const well = gui.pyrois_gui_v9_begin_soft_well("disc_rand_left_well", 14, 12, 0);
        defer gui.pyrois_gui_v9_end_soft_well();
        if (well) {
            gui.pyrois_gui_v9_heading_label(tr("随机生成策略", "Random Roll Rules"));
            gui.pyrois_gui_v9_muted_text(tr("• 固定生成 S 级 15 级驱动盘，可直接用于实战配装测试。", "• Guaranteed S-Rank Lv.15 discs ready for combat testing."));
            gui.pyrois_gui_v9_muted_text(tr("• 主属性按槽位合法词条池随机抽取，副属性自动生成 4 条不重复词条。", "• Valid slot main stat with 4 unique random substats."));
            gui.pyrois_gui_v9_muted_text(tr("• 副属性合计额外强化 4–5 次，模拟真实成品强化波动。", "• 4–5 total extra substat rolls mirroring real upgrades."));
        }
    } else {
        const slot_ptr = if (p.free_disc) &p.custom_disc.slot else &p.normal_disc.slot;
        const prev_slot = slot_ptr.*;
        const slabels = [_][*:0]const u8{ "1", "2", "3", "4", "5", "6" };
        var sidx: c_int = @intCast(std.math.clamp(slot_ptr.*, 1, 6) - 1);
        if (gui.pyrois_gui_v9_direct_select("disc_slot_bar", &slabels, 6, &sidx, false, 32)) {
            slot_ptr.* = @intCast(std.math.clamp(sidx, 0, 5) + 1);
        }
        if (!p.free_disc and prev_slot != slot_ptr.*) {
            updateMain(&p.normal_disc);
            if (slot_ptr.* == 5) {
                const grp = ensureSlot5Grouping(panel);
                _ = panel.slot5_selector.syncFromMainKey(grp, p.normal_disc.main);
            }
        }

        gui.pyrois_gui_v9_vgap(2);
        if (!p.free_disc) {
            built_spec = drawNormalDiscV9(panel, &p.normal_disc, properties, inner_w);
        } else {
            built_spec = drawFreeDiscV9(p, properties, inner_w);
        }
    }

    // 3. Batch count + quick presets
    gui.pyrois_gui_v9_vgap(4);
    gui.pyrois_gui_v9_text_vc(tr("发放件数", "Count"), 32, true);
    gui.pyrois_gui_v9_same_line_gap(10);
    var dc_i: c_int = @intCast(count orelse 1);
    if (gui.pyrois_gui_v9_stepper("disc_cnt_step", &dc_i, 1, 40, 1, 5, gui.pyrois_gui_v9_px(124), false, null)) {
        const clamped: usize = @intCast(std.math.clamp(dc_i, 1, 40));
        _ = std.fmt.bufPrintSentinel(&p.disc_count_text, "{d}", .{clamped}, 0) catch {};
    }
    const quick_list: []const usize = if (p.random_discs) &.{ 1, 5, 10, 20, 40 } else &.{ 1, 5, 10 };
    for (quick_list) |q| {
        gui.pyrois_gui_v9_same_line_gap(6);
        var qid_buf: [24]u8 = undefined;
        var qlbl_buf: [16]u8 = undefined;
        const qid = i18n.bufPrintTruncateZ(&qid_buf, "disc_cnt_q_{d}", .{q});
        const qlbl = i18n.bufPrintTruncateZ(&qlbl_buf, "{d}", .{q});
        if (gui.pyrois_gui_v9_button(qid, qlbl, if (count == q) .selected else .subtle, 38, 32, null)) {
            _ = std.fmt.bufPrintSentinel(&p.disc_count_text, "{d}", .{q}, 0) catch {};
        }
    }
    if (!p.random_discs) {
        gui.pyrois_gui_v9_same_line_gap(8);
        gui.pyrois_gui_v9_muted_text_vc(tr("上限 40", "Max 40"), 32);
    }

    if (host.admin_path) |file| {
        gui.pyrois_gui_v9_vgap(14);
        gui.pyrois_gui_v9_hairline(true);
        gui.pyrois_gui_v9_vgap(10);
        if (gui.pyrois_gui_v9_button("disc_admin_file", tr("应用操作文件", "Apply operation file"), if (ready) .secondary else .disabled, 132, 32, if (!ready) tr("请先启动服务器并读取账号", "Start the server and load an account first") else null)) {
            panel.applyFile(host, file) catch |err| panel.reportError(host, .operation_file, "应用操作文件", "Apply operation file", err);
        }
    }
    return built_spec;
}

fn drawDiscsPage(panel: *Panel, host: *core.Host, ready: bool, running: bool) void {
    const p = &panel.player;
    var properties: [5]Property = undefined;
    var built_spec: ?game.Admin.DiscSpec = null;
    const count = batchCount(std.mem.sliceTo(&p.disc_count_text, 0));

    const side_by_side = gui.pyrois_gui_v9_avail_width() >= gui.pyrois_gui_v9_px(680);
    if (side_by_side) {
        const host_open = gui.pyrois_gui_v9_begin_split_host("control_discs_host", 56.0);
        defer gui.pyrois_gui_v9_end_split_host();
        if (host_open) {
            const avail = gui.pyrois_gui_v9_avail_width();
            const right_pane_w = gui.pyrois_gui_v9_px(344);
            const left_w = @max(gui.pyrois_gui_v9_px(360), avail - right_pane_w);

            const left_open = gui.pyrois_gui_v9_begin_split_pane("disc_config_pane", left_w, false, true);
            if (left_open) {
                built_spec = drawDiscConfigFields(panel, host, ready, &properties, count);
            }
            gui.pyrois_gui_v9_end_split_pane();

            gui.pyrois_gui_v9_same_line_gap(0);

            const right_open = gui.pyrois_gui_v9_begin_split_pane("disc_preview_pane", 0, false, false);
            if (right_open) {
                drawDiscPreviewCard(panel, false, 0, count orelse 1);
            }
            gui.pyrois_gui_v9_end_split_pane();
        }
    } else {
        const body_open = gui.pyrois_gui_v9_begin_body("control_discs_body", 56.0, true);
        defer gui.pyrois_gui_v9_end_body();
        if (body_open) {
            built_spec = drawDiscConfigFields(panel, host, ready, &properties, count);
            gui.pyrois_gui_v9_vgap(16);
            drawDiscPreviewCard(panel, false, 0, count orelse 1);
        }
    }

    {
        const footer_open = gui.pyrois_gui_v9_begin_sticky_footer("control_discs_footer", 56.0);
        defer gui.pyrois_gui_v9_end_sticky_footer();
        if (footer_open) {
            const is_submitting = panel.pending == .edit and (if (panel.pending_context) |c| (c.kind == .discs or c.kind == .random_discs or c.kind == .cleanup_discs) else false);
            if (is_submitting) {
                gui.pyrois_gui_v9_status_dot_text_vc(tr("正在发放驱动盘…", "Creating Drive Discs..."), .pending, true, 34);
            } else if (panel.receipt.matches(.discs, .agents)) {
                gui.pyrois_gui_v9_status_dot_text_vc(panel.receipt.text(), if (panel.receipt.ok) .active else .failure, true, 34);
            } else if (p.random_discs) {
                var sbuf: [128]u8 = undefined;
                gui.pyrois_gui_v9_muted_text_vc(if (p.random_slot) |s|
                    i18n.formatTruncate(&sbuf, "S 级 15 级 · {d} 号位 · 随机词条", "S-Rank Lv.15 · Slot {d} · Random stats", .{s})
                else
                    tr("S 级 15 级 · 随机槽位与词条", "S-Rank Lv.15 · Random slot & stats"), 34);
            } else if (!p.free_disc) {
                var used: u32 = 0;
                for (p.normal_disc.subs) |s| used += s.rolls;
                var sbuf: [96]u8 = undefined;
                gui.pyrois_gui_v9_muted_text_vc(i18n.formatTruncate(&sbuf, "S 级 15 级 · 强化分配 {d} / 5", "S-Rank Lv.15 · Rolls {d} / 5", .{used}), 34);
            } else {
                const q: []const u8 = switch (p.custom_disc.quality) {
                    .s => "S",
                    .a => "A",
                    .b => "B",
                };
                var sbuf: [96]u8 = undefined;
                gui.pyrois_gui_v9_muted_text_vc(i18n.formatTruncate(&sbuf, "自由定制 · {s} 级 Lv.{d}", "Custom · {s}-Rank Lv.{d}", .{ q, p.custom_disc.level }), 34);
            }

            const valid_rand = p.suit != 0 and p.suit % 100 == 0;
            const can_create = ready and count != null and (if (p.random_discs) valid_rand else built_spec != null);
            var cta_buf: [96]u8 = undefined;
            const cta_lbl: [:0]const u8 = if (p.random_discs)
                i18n.formatTruncate(&cta_buf, "生成 {d} 件随机盘", "Roll {d} random discs", .{count orelse 1})
            else
                i18n.formatTruncate(&cta_buf, "发放 {d} 件驱动盘", "Create {d} discs", .{count orelse 1});
            const cta_w = gui.pyrois_gui_v9_measure_button_w(cta_lbl, 132, 34);
            gui.pyrois_gui_same_line();
            gui.pyrois_gui_v9_align_right_px(cta_w, 34);
            const reason: ?[*:0]const u8 = if (!running)
                tr("请先启动服务器", "Start the server first")
            else if (!ready)
                tr("请先读取账号或等待当前操作完成", "Load an account or wait for current operation")
            else if (p.random_discs and !valid_rand)
                tr("请先选择有效套装", "Select a valid set first")
            else if (!p.random_discs and built_spec == null)
                tr("请先选择有效套装和主属性", "Select a valid set and main stat first")
            else
                null;
            if (gui.pyrois_gui_v9_button("disc_create_cta", cta_lbl, if (can_create) .primary else .disabled, 132, 34, reason)) {
                if (p.random_discs) {
                    var seed: u64 = undefined;
                    host.io.random(std.mem.asBytes(&seed));
                    var prng = std.Random.DefaultPrng.init(seed);
                    var items: [40]game.Admin.DiscSpec = undefined;
                    var props_arr: [40][5]Property = undefined;
                    var ok_build = true;
                    for (items[0..count.?], props_arr[0..count.?]) |*item, *dst| {
                        item.* = Disc.random(prng.random(), p.suit, p.random_slot, dst) catch |err| {
                            panel.reportError(host, .random_discs, "创建随机盘", "Create random discs", err);
                            ok_build = false;
                            break;
                        };
                    }
                    if (ok_build) {
                        panel.submitted_count = count.?;
                        panel.submitted_item_id = p.suit;
                        panel.clearReceipt();
                        panel.sendEdit(host, .{ .discs = items[0..count.?] }) catch |err|
                            panel.reportError(host, .random_discs, "创建随机盘", "Create random discs", err);
                    }
                } else {
                    const items: [40]game.Admin.DiscSpec = @splat(built_spec.?);
                    panel.submitted_count = count.?;
                    panel.submitted_item_id = if (p.free_disc) p.custom_disc.suit else p.normal_disc.suit;
                    panel.clearReceipt();
                    panel.sendEdit(host, .{ .discs = items[0..count.?] }) catch |err|
                        panel.reportError(host, .discs, "创建驱动盘", "Create Drive Discs", err);
                }
            }
        }
    }
}

fn drawNormalDiscV9(panel: *Panel, draft: *Disc.Normal, properties: *[5]Property, inner_w: f32) ?game.Admin.DiscSpec {
    const english = i18n.current == .en;
    const prev_main = draft.main;

    gui.pyrois_gui_v9_heading_label(tr("主属性", "Main Stat"));

    if (draft.slot <= 3) {
        if (Disc.statByKey(draft.main)) |s| {
            var vbuf: [32]u8 = undefined;
            const lv15_v = Disc.calcDiscMainValue(Names.activeCatalog(), .s, 15, s.main_base);
            const vstr = Disc.formatPropertyValue(&vbuf, s.key, lv15_v);
            gui.pyrois_gui_v9_stat_pill(Disc.propertyShortLabel(s.key), null, vstr, false, @min(inner_w, gui.pyrois_gui_v9_px(260)), 32);
            gui.pyrois_gui_v9_same_line_gap(10);
            gui.pyrois_gui_v9_muted_text_vc(tr("固定主属性", "Fixed slot stat"), 32);
        } else {
            _ = gui.pyrois_gui_v9_badge(tr("固定主属性", "Fixed main stat"), .muted);
        }
    } else if (draft.slot == 5) {
        const grp = ensureSlot5Grouping(panel);
        const has_main = draft.main != 0 and panel.slot5_selector.syncFromMainKey(grp, draft.main);

        var cat_labels: [DiscState.Slot5Grouping.max_direct + 1][*:0]const u8 = undefined;
        var cat_count: usize = 0;
        var active_idx: c_int = -1;
        for (grp.directEntries()) |entry| {
            cat_labels[cat_count] = entry.label().ptr;
            if (has_main and panel.slot5_selector.category == .direct and panel.slot5_selector.category.direct == entry.key) {
                active_idx = @intCast(cat_count);
            }
            cat_count += 1;
        }
        const elem_idx = cat_count;
        if (grp.hasElementalGroup()) {
            cat_labels[cat_count] = DiscState.Slot5Grouping.elementalCategoryLabel(english).ptr;
            if (has_main and panel.slot5_selector.category == .elemental_dmg) {
                active_idx = @intCast(cat_count);
            }
            cat_count += 1;
        }
        if (cat_count > 0) {
            if (gui.pyrois_gui_v9_direct_select("disc_s5_cat", &cat_labels, @intCast(cat_count), &active_idx, false, 32)) {
                const chosen: usize = @intCast(std.math.clamp(active_idx, 0, @as(c_int, @intCast(cat_count - 1))));
                if (grp.hasElementalGroup() and chosen == elem_idx) {
                    if (panel.slot5_selector.selectCategory(grp, .elemental_dmg)) |k| draft.main = k else |_| {}
                } else {
                    const entry = grp.directEntries()[chosen];
                    if (panel.slot5_selector.selectCategory(grp, .{ .direct = entry.key })) |k| draft.main = k else |_| {}
                }
            }
        }
        if (has_main and panel.slot5_selector.category == .elemental_dmg and grp.hasElementalGroup()) {
            var el_bufs: [DiscState.Slot5Grouping.max_elements][32]u8 = undefined;
            var el_labels: [DiscState.Slot5Grouping.max_elements][*:0]const u8 = undefined;
            var el_active: c_int = 0;
            const elems = grp.elementEntries();
            for (elems, 0..) |el, idx| {
                el_labels[idx] = el.formatShortLabel(&el_bufs[idx], english).ptr;
                if (panel.slot5_selector.selected_element_key == el.key) el_active = @intCast(idx);
            }
            if (gui.pyrois_gui_v9_direct_select("disc_s5_elem", &el_labels, @intCast(elems.len), &el_active, false, 30)) {
                const eidx: usize = @intCast(std.math.clamp(el_active, 0, @as(c_int, @intCast(elems.len - 1))));
                if (panel.slot5_selector.selectElement(grp, elems[eidx].key)) |k| draft.main = k else |_| {}
            }
        }
    } else {
        // Slots 4 & 6: direct select if <= 5 stats, else combo
        var m_keys: [12]u32 = undefined;
        var m_labels: [12][*:0]const u8 = undefined;
        var m_len: usize = 0;
        var m_active: c_int = -1;
        for (Disc.activeStats()) |s| {
            if (!s.acceptsMain(draft.slot) or m_len >= m_keys.len) continue;
            m_keys[m_len] = s.key;
            m_labels[m_len] = s.label().ptr;
            if (draft.main == s.key) m_active = @intCast(m_len);
            m_len += 1;
        }
        if (m_len > 0 and m_len <= 5) {
            if (gui.pyrois_gui_v9_direct_select("disc_main_bar", &m_labels, @intCast(m_len), &m_active, false, 32)) {
                const midx: usize = @intCast(std.math.clamp(m_active, 0, @as(c_int, @intCast(m_len - 1))));
                draft.main = m_keys[midx];
            }
        } else {
            const cur_lbl = if (Disc.statByKey(draft.main)) |s| s.label() else tr("请选择主属性", "Choose a main stat");
            const mw = @min(inner_w, gui.pyrois_gui_v9_px(320));
            if (gui.pyrois_gui_v9_combo_trigger("disc_main_combo", cur_lbl, mw, 32, draft.suit == 0, null)) {
                gui.pyrois_gui_open_popup("disc_main_popup");
            }
            if (gui.pyrois_gui_v9_begin_combo_popup("disc_main_popup", mw, 280)) {
                defer gui.pyrois_gui_v9_end_combo_popup();
                for (Disc.activeStats()) |s| if (s.acceptsMain(draft.slot) and gui.pyrois_gui_selectable(s.label(), draft.main == s.key)) {
                    draft.main = s.key;
                    gui.pyrois_gui_close_popup();
                };
            }
        }
    }
    if (prev_main != draft.main) clearMatchingSub(draft);

    // Substats x4
    var total_used: u32 = 0;
    for (draft.subs) |s| total_used += s.rolls;
    const max_up = Disc.maxSubUpgrades(.s);

    gui.pyrois_gui_v9_vgap(2);
    gui.pyrois_gui_v9_heading_label(tr("副属性", "Substats"));
    gui.pyrois_gui_v9_same_line_gap(10);
    var up_buf: [64]u8 = undefined;
    _ = gui.pyrois_gui_v9_badge_vc(i18n.formatTruncate(&up_buf, "额外强化 {d} / {d}", "Extra rolls {d} / {d}", .{ total_used, max_up }), .muted, 22);

    const sub_step_w = gui.pyrois_gui_v9_px(110);
    const sub_combo_w = @max(gui.pyrois_gui_v9_px(140), inner_w - sub_step_w - gui.pyrois_gui_v9_px(10));
    for (&draft.subs, 0..) |*sub, i| {
        var cid_buf: [24]u8 = undefined;
        var pid_buf: [24]u8 = undefined;
        var sid_buf: [24]u8 = undefined;
        const cid = i18n.bufPrintTruncateZ(&cid_buf, "nsub_c_{d}", .{i});
        const pid = i18n.bufPrintTruncateZ(&pid_buf, "nsub_p_{d}", .{i});
        const sid = i18n.bufPrintTruncateZ(&sid_buf, "nsub_s_{d}", .{i});
        const s_lbl = if (Disc.statByKey(sub.key)) |s| s.label() else tr("不添加", "None");
        const dis = draft.suit == 0 or draft.main == 0;
        if (gui.pyrois_gui_v9_combo_trigger(cid, s_lbl, sub_combo_w, 32, dis, if (draft.suit == 0) tr("请先选择套装", "Choose a set first") else tr("请先选择主属性", "Choose a main stat first"))) {
            gui.pyrois_gui_open_popup(pid);
        }
        if (gui.pyrois_gui_v9_begin_combo_popup(pid, sub_combo_w, 280)) {
            defer gui.pyrois_gui_v9_end_combo_popup();
            if (gui.pyrois_gui_selectable(tr("不添加", "None"), sub.key == 0)) {
                sub.* = .{};
                gui.pyrois_gui_close_popup();
            }
            for (Disc.activeStats()) |s| {
                if (s.sub_base == 0 or s.key == draft.main) continue;
                const other_row = for (draft.subs, 0..) |other, j| {
                    if (j != i and other.key == s.key) break true;
                } else false;
                if (!other_row and gui.pyrois_gui_selectable(s.label(), sub.key == s.key)) {
                    sub.key = s.key;
                    gui.pyrois_gui_close_popup();
                }
            }
        }
        gui.pyrois_gui_v9_same_line_gap(10);
        const remaining = max_up -| (total_used -| sub.rolls);
        var rolls_i: c_int = @intCast(sub.rolls);
        if (gui.pyrois_gui_v9_stepper(sid, &rolls_i, 0, @intCast(remaining), 0, 1, sub_step_w, dis or sub.key == 0, if (sub.key == 0) tr("请先选择副属性", "Choose a substat first") else null)) {
            const next_r: u8 = @intCast(std.math.clamp(rolls_i, 0, @as(c_int, @intCast(remaining))));
            total_used = total_used -| sub.rolls + next_r;
            sub.rolls = next_r;
        }
    }

    return draft.build(properties) catch |err| {
        if (err == error.InvalidSuitId and draft.suit != 0) {
            gui.pyrois_gui_v9_vgap(4);
            gui.pyrois_gui_v9_muted_text(tr("请从列表中选择有效套装。", "Choose a valid set from the list."));
        }
        return null;
    };
}

fn drawFreeDiscV9(p: *PlayerDraft, properties: *[5]Property, inner_w: f32) ?game.Admin.DiscSpec {
    const draft = &p.custom_disc;
    const sub_step_w = gui.pyrois_gui_v9_px(110);
    const sub_combo_w = @max(gui.pyrois_gui_v9_px(140), inner_w - sub_step_w - gui.pyrois_gui_v9_px(10));

    gui.pyrois_gui_v9_heading_label(tr("主属性", "Main Stat"));
    {
        const key = draft.properties[0].key;
        var kbuf: [64]u8 = undefined;
        const preview = if (Disc.statByKey(key)) |s| s.label() else if (key == 0) tr("请选择主属性", "Choose main stat") else format(&kbuf, "属性 ID {d}", "Stat ID {d}", .{key});
        if (gui.pyrois_gui_v9_combo_trigger("fmain_c", preview, inner_w, 32, draft.suit == 0, tr("请先选择套装", "Choose a set first"))) {
            gui.pyrois_gui_open_popup("fmain_p");
        }
        if (gui.pyrois_gui_v9_begin_combo_popup("fmain_p", inner_w, 280)) {
            defer gui.pyrois_gui_v9_end_combo_popup();
            for (Disc.activeStats()) |stat| {
                if (gui.pyrois_gui_selectable(stat.label(), key == stat.key) and key != stat.key) {
                    selectFreeRow(p, 0, stat);
                    gui.pyrois_gui_close_popup();
                }
            }
        }
    }

    gui.pyrois_gui_v9_vgap(2);
    gui.pyrois_gui_v9_heading_label(tr("副属性", "Substats"));
    gui.pyrois_gui_v9_same_line_gap(10);
    _ = gui.pyrois_gui_v9_badge_vc(tr("可重复 · 单项 ≤ 14", "Duplicates ok · ≤ 14"), .muted, 22);
    for (0..4) |index| {
        const row = index + 1;
        const key = if (row <= draft.sub_count and !p.free_omitted[index]) draft.properties[row].key else 0;
        var kbuf: [64]u8 = undefined;
        var cid_buf: [24]u8 = undefined;
        var pid_buf: [24]u8 = undefined;
        var sid_buf: [24]u8 = undefined;
        const cid = i18n.bufPrintTruncateZ(&cid_buf, "fsub_c_{d}", .{index});
        const pid = i18n.bufPrintTruncateZ(&pid_buf, "fsub_p_{d}", .{index});
        const sid = i18n.bufPrintTruncateZ(&sid_buf, "fsub_s_{d}", .{index});
        const preview = if (Disc.statByKey(key)) |s| s.label() else if (key == 0) tr("不添加", "None") else format(&kbuf, "属性 ID {d}", "Stat ID {d}", .{key});
        if (gui.pyrois_gui_v9_combo_trigger(cid, preview, sub_combo_w, 32, draft.suit == 0, tr("请先选择套装", "Choose a set first"))) {
            gui.pyrois_gui_open_popup(pid);
        }
        if (gui.pyrois_gui_v9_begin_combo_popup(pid, sub_combo_w, 280)) {
            defer gui.pyrois_gui_v9_end_combo_popup();
            if (gui.pyrois_gui_selectable(tr("不添加", "None"), key == 0)) {
                selectFreeRow(p, row, null);
                gui.pyrois_gui_close_popup();
            }
            for (Disc.activeStats()) |stat| {
                if (gui.pyrois_gui_selectable(stat.label(), key == stat.key) and key != stat.key) {
                    selectFreeRow(p, row, stat);
                    gui.pyrois_gui_close_popup();
                }
            }
        }
        gui.pyrois_gui_v9_same_line_gap(10);
        const prop = &draft.properties[row];
        const present = row <= draft.sub_count and !p.free_omitted[index] and prop.key != 0;
        var rolls_i: c_int = @intCast(if (present) prop.add_value -| 1 else 0);
        if (gui.pyrois_gui_v9_stepper(sid, &rolls_i, 0, 14, 0, 1, sub_step_w, draft.suit == 0 or !present, null)) {
            prop.add_value = @intCast(std.math.clamp(rolls_i, 0, 14) + 1);
        }
    }

    gui.pyrois_gui_v9_vgap(2);
    _ = gui.pyrois_gui_v9_toggle("disc_free_adv", tr("高级数值", "Advanced values"), &p.disc_advanced, false, null);
    if (p.disc_advanced) {
        gui.pyrois_gui_v9_vgap(8);
        const open_adv = gui.pyrois_gui_v9_begin_soft_well("disc_adv_well", 14, 12, 0);
        defer gui.pyrois_gui_v9_end_soft_well();
        if (open_adv) {
            const qlabels = [_][*:0]const u8{ "B", "A", "S" };
            var qidx: c_int = @backingInt(draft.quality);
            if (gui.pyrois_gui_v9_direct_select("disc_adv_q", &qlabels, 3, &qidx, false, 30)) {
                draft.quality = switch (qidx) {
                    0 => .b,
                    1 => .a,
                    else => .s,
                };
            }
            gui.pyrois_gui_v9_vgap(10);
            var lv_i: c_int = draft.level;
            var star_i: c_int = draft.star;
            var sc_i: c_int = draft.sub_count;
            gui.pyrois_gui_v9_muted_text(tr("等级 (0–15) · star (0–5) · 副词条数 (0–4)", "Level (0–15) · star (0–5) · Substats (0–4)"));
            gui.pyrois_gui_v9_vgap(6);
            if (gui.pyrois_gui_v9_stepper("disc_adv_lv", &lv_i, 0, 15, 15, 1, gui.pyrois_gui_v9_px(104), false, null)) draft.level = @intCast(std.math.clamp(lv_i, 0, 15));
            gui.pyrois_gui_v9_same_line_gap(8);
            if (gui.pyrois_gui_v9_stepper("disc_adv_star", &star_i, 0, 5, 5, 1, gui.pyrois_gui_v9_px(104), false, null)) draft.star = @intCast(std.math.clamp(star_i, 0, 5));
            gui.pyrois_gui_v9_same_line_gap(8);
            const old_sc = draft.sub_count;
            if (gui.pyrois_gui_v9_stepper("disc_adv_sc", &sc_i, 0, 4, 4, 1, gui.pyrois_gui_v9_px(104), false, null)) {
                draft.sub_count = @intCast(std.math.clamp(sc_i, 0, 4));
                if (draft.sub_count > old_sc) @memset(p.free_omitted[old_sc..draft.sub_count], false);
            }
            gui.pyrois_gui_v9_vgap(10);
            gui.pyrois_gui_v9_muted_text(tr("副属性 = 基础值 × 倍率", "Substat = base * multiplier"));
            var buf: [96]u8 = undefined;
            for (draft.properties[0 .. 1 + draft.sub_count], 0..) |*prop, r_idx| {
                gui.pyrois_gui_v9_vgap(6);
                gui.pyrois_gui_text(if (r_idx == 0) tr("主属性", "Main stat") else subLabel(@intCast(r_idx - 1)));
                var key_i: c_int = @intCast(@min(prop.key, 65535));
                var base_i: c_int = @intCast(@min(prop.base_value, 65535));
                var add_i: c_int = @intCast(@min(prop.add_value, 65535));
                if (gui.pyrois_gui_v9_stepper(i18n.bufPrintTruncateZ(&buf, "adv_k_{d}", .{r_idx}), &key_i, 0, 65535, 0, 100, gui.pyrois_gui_v9_px(112), false, null)) {
                    prop.key = @intCast(std.math.clamp(key_i, 0, 65535));
                    if (r_idx > 0) p.free_omitted[r_idx - 1] = false;
                }
                gui.pyrois_gui_v9_same_line_gap(6);
                if (gui.pyrois_gui_v9_stepper(i18n.bufPrintTruncateZ(&buf, "adv_b_{d}", .{r_idx}), &base_i, 0, 65535, 0, 10, gui.pyrois_gui_v9_px(112), false, null)) {
                    prop.base_value = @intCast(std.math.clamp(base_i, 0, 65535));
                }
                gui.pyrois_gui_v9_same_line_gap(6);
                if (gui.pyrois_gui_v9_stepper(i18n.bufPrintTruncateZ(&buf, "adv_a_{d}", .{r_idx}), &add_i, 0, 65535, 1, 1, gui.pyrois_gui_v9_px(98), false, null)) {
                    prop.add_value = @intCast(std.math.clamp(add_i, 0, 65535));
                }
            }
        }
    }

    if (draft.suit == 0) return null;
    return buildFreeRows(p, properties) catch |err| {
        gui.pyrois_gui_v9_vgap(6);
        const detail = switch (err) {
            error.InvalidSuitId => tr("请选择有效套装。", "Choose a valid set."),
            error.InvalidSlot => tr("请选择 1 至 6 号盘位。", "Choose a slot from 1 to 6."),
            error.InvalidMetadata => tr("等级须为 0–15、star 为 0–5、副词条最多 4 条。", "Level 0-15, star 0-5, max 4 substats."),
            error.InvalidProperty => tr("属性 ID、基础值和倍率须为 0–65535。", "Stat values must be within 0-65535."),
        };
        gui.pyrois_gui_v9_muted_text(detail);
        return null;
    };
}

fn drawDiscSetBonusSection(suit_id: u32, inner_w: f32) void {
    const cat = Names.activeCatalog() orelse return;
    const suit_tpl = cat.findSuit(suit_id) orelse return;
    if (suit_tpl.primary_suit_propertys.len == 0) return;

    gui.pyrois_gui_v9_hairline(true);
    gui.pyrois_gui_v9_micro_label(tr("套装效果", "Set Bonus"));
    for (suit_tpl.primary_suit_propertys) |st| {
        var lbl_buf: [64]u8 = undefined;
        var val_buf: [32]u8 = undefined;
        var raw_val_buf: [32]u8 = undefined;
        const lbl = i18n.formatTruncate(&lbl_buf, "{d}件套 · {s}", "{d}-Pc · {s}", .{
            suit_tpl.primary_condition,
            Disc.propertyShortLabel(st.property),
        });
        const v_only = Disc.formatPropertyValue(&raw_val_buf, st.property, st.value);
        const val = i18n.bufPrintTruncateZ(&val_buf, "+{s}", .{v_only});
        gui.pyrois_gui_v9_stat_pill(lbl, null, val, false, inner_w, 30);
    }
}

fn drawDiscPreviewCard(panel: *const Panel, side_by_side: bool, width_px: f32, batch_n: usize) void {
    _ = side_by_side;
    _ = width_px;
    _ = batch_n;
    const p = &panel.player;
    const locale = Names.currentLocale();
    const open = gui.pyrois_gui_v9_begin_framed_well("disc_preview_card", 18, 16, 0);
    defer gui.pyrois_gui_v9_end_framed_well();
    if (!open) return;

    const inner_w = @max(gui.pyrois_gui_v9_px(140), gui.pyrois_gui_v9_avail_width());
    if (p.random_discs) {
        var set_buf: [64]u8 = undefined;
        var slot_buf: [24]u8 = undefined;
        const set_nm = if (p.suit == 0) tr("未选择套装", "No set selected") else Names.lookupLocale(.disc, p.suit, locale) orelse i18n.bufPrintTruncateZ(&set_buf, "ID {d}", .{p.suit});
        const slot_tag: [:0]const u8 = if (p.random_slot) |s|
            i18n.bufPrintTruncateZ(&slot_buf, "[{d}]", .{s})
        else
            tr("随机", "Rnd");
        gui.pyrois_gui_v9_item_header('S', set_nm, slot_tag, inner_w);
        gui.pyrois_gui_v9_hairline(true);
        gui.pyrois_gui_v9_micro_label(tr("主属性", "Main Stat"));
        if (p.random_slot) |s| {
            if (s <= 3) {
                const fixed_key: u32 = switch (s) {
                    1 => 11103,
                    2 => 12103,
                    else => 13103,
                };
                const base_v: u32 = if (Disc.statByKey(fixed_key)) |st| st.main_base else 0;
                var vbuf: [32]u8 = undefined;
                const val = Disc.formatPropertyValue(&vbuf, fixed_key, Disc.calcDiscMainValue(Names.activeCatalog(), .s, 15, base_v));
                gui.pyrois_gui_v9_stat_pill(Disc.propertyShortLabel(fixed_key), null, val, true, inner_w, 34);
            } else {
                gui.pyrois_gui_v9_stat_pill(tr("槽位合法池随机", "Random slot pool"), null, "Lv.15", true, inner_w, 34);
            }
        } else {
            gui.pyrois_gui_v9_stat_pill(tr("按随机盘位生成", "Matches rolled slot"), null, "Lv.15", true, inner_w, 34);
        }
        gui.pyrois_gui_v9_micro_label(tr("副属性", "Substats"));
        gui.pyrois_gui_v9_stat_pill(tr("不重复副词条", "Unique substats"), null, tr("4 条", "4 lines"), false, inner_w, 32);
        gui.pyrois_gui_v9_stat_pill(tr("额外强化总计", "Extra upgrades"), null, "+4 ~ +5", false, inner_w, 32);
        if (p.suit != 0) drawDiscSetBonusSection(p.suit, inner_w);
        return;
    }

    const is_free = p.free_disc;
    const suit = if (is_free) p.custom_disc.suit else p.normal_disc.suit;
    const slot = if (is_free) p.custom_disc.slot else p.normal_disc.slot;
    const lv: u8 = if (is_free) p.custom_disc.level else 15;
    const quality: Disc.Quality = if (is_free) p.custom_disc.quality else .s;
    const rank_ch: u8 = switch (quality) {
        .s => 'S',
        .a => 'A',
        .b => 'B',
    };

    var set_buf: [64]u8 = undefined;
    var slot_buf: [16]u8 = undefined;
    const set_nm = if (suit == 0) tr("未选择套装", "No set selected") else Names.lookupLocale(.disc, suit, locale) orelse i18n.bufPrintTruncateZ(&set_buf, "ID {d}", .{suit});
    const slot_tag = i18n.bufPrintTruncateZ(&slot_buf, "[{d}]", .{slot});

    gui.pyrois_gui_v9_item_header(rank_ch, set_nm, slot_tag, inner_w);
    gui.pyrois_gui_v9_hairline(true);

    gui.pyrois_gui_v9_micro_label(tr("主属性", "Main Stat"));
    {
        const main_key: u32 = if (is_free) p.custom_disc.properties[0].key else p.normal_disc.main;
        const main_base: u32 = if (is_free)
            p.custom_disc.properties[0].base_value
        else if (Disc.statByKey(main_key)) |s|
            s.main_base
        else
            0;
        var mbuf: [64]u8 = undefined;
        var vbuf: [32]u8 = undefined;
        const main_lbl: [:0]const u8 = if (main_key == 0)
            tr("未选择", "Unselected")
        else if (Disc.statByKey(main_key) != null)
            Disc.propertyShortLabel(main_key)
        else
            i18n.formatTruncate(&mbuf, "ID {d}", "ID {d}", .{main_key});
        const val_str: [:0]const u8 = if (main_key == 0 or main_base == 0)
            "—"
        else
            Disc.formatPropertyValue(&vbuf, main_key, Disc.calcDiscMainValue(Names.activeCatalog(), quality, lv, main_base));
        gui.pyrois_gui_v9_stat_pill(main_lbl, null, val_str, true, inner_w, 34);
    }

    gui.pyrois_gui_v9_micro_label(tr("副属性", "Substats"));
    if (!is_free) {
        var used: u32 = 0;
        var any = false;
        for (p.normal_disc.subs) |sub| {
            used += sub.rolls;
            if (sub.key == 0) continue;
            any = true;
            const st = Disc.statByKey(sub.key);
            const sl = if (st != null) Disc.propertyShortLabel(sub.key) else "?";
            var rb: [16]u8 = undefined;
            var vb: [32]u8 = undefined;
            const roll_tag: ?[*:0]const u8 = if (sub.rolls > 0) i18n.bufPrintTruncateZ(&rb, "+{d}", .{sub.rolls}).ptr else null;
            const v_str: [:0]const u8 = if (st) |info|
                Disc.formatPropertyValue(&vb, sub.key, Disc.calcDiscSubValue(info.sub_base, 1 + sub.rolls))
            else
                "—";
            gui.pyrois_gui_v9_stat_pill(sl, roll_tag, v_str, false, inner_w, 32);
        }
        if (!any) gui.pyrois_gui_v9_muted_text(tr("未添加副属性", "No substats"));
        var pb: [64]u8 = undefined;
        gui.pyrois_gui_v9_micro_label(i18n.formatTruncate(&pb, "强化分配 {d} / 5", "Upgrades {d} / 5", .{used}));
        gui.pyrois_gui_v9_disc_pip_bar("disc_preview_pips", @intCast(used), 5, inner_w);
    } else {
        var any = false;
        for (0..4) |idx| {
            const row = idx + 1;
            if (row > p.custom_disc.sub_count or p.free_omitted[idx]) continue;
            const prop = p.custom_disc.properties[row];
            if (prop.key == 0) continue;
            any = true;
            var kb: [32]u8 = undefined;
            var rb: [16]u8 = undefined;
            var vb: [32]u8 = undefined;
            const sl: [:0]const u8 = if (Disc.statByKey(prop.key) != null)
                Disc.propertyShortLabel(prop.key)
            else
                i18n.bufPrintTruncateZ(&kb, "ID {d}", .{prop.key});
            const rolls = prop.add_value -| 1;
            const roll_tag: ?[*:0]const u8 = if (rolls > 0) i18n.bufPrintTruncateZ(&rb, "+{d}", .{rolls}).ptr else null;
            const v_str = Disc.formatPropertyValue(&vb, prop.key, Disc.calcDiscSubValue(prop.base_value, prop.add_value));
            gui.pyrois_gui_v9_stat_pill(sl, roll_tag, v_str, false, inner_w, 32);
        }
        if (!any) gui.pyrois_gui_v9_muted_text(tr("未添加副属性", "No substats"));
    }

    if (suit != 0) drawDiscSetBonusSection(suit, inner_w);
}

fn drawCleanupDiscsModal(panel: *Panel, host: *core.Host, can_submit: bool) void {
    const popup_id = tr("清理闲置驱动盘###cleanup_discs_modal", "Clean up idle Drive Discs###cleanup_discs_modal");
    if (panel.cleanup_modal_requested) {
        panel.cleanup_modal_requested = false;
        panel.cleanup.syncFromView(if (panel.data.view) |*v| v else null);
        gui.pyrois_gui_open_popup(popup_id);
    }
    var open = true;
    if (!gui.pyrois_gui_begin_sized_popup(popup_id, 460, 0, &open)) return;
    defer gui.pyrois_gui_end_popup();

    const mode_labels = [_][*:0]const u8{
        tr("仅已弃置", "Trashed only"),
        tr("未装备且未锁定", "Unequipped & unlocked"),
    };
    var mode_idx: c_int = if (panel.cleanup.mode == .unequipped_unlocked) 1 else 0;
    const prev_idx = mode_idx;
    if (gui.pyrois_gui_v9_segmented("cleanup_mode_seg", &mode_labels, 2, &mode_idx, 28, 0, false, null) and mode_idx != prev_idx) {
        const next_mode: game.DiscCleanup.Mode = if (mode_idx == 1) .unequipped_unlocked else .trashed;
        panel.cleanup.setMode(next_mode, if (panel.data.view) |*v| v else null);
    }
    gui.pyrois_gui_v9_vgap(8);
    gui.pyrois_gui_v9_muted_text(tr("已装备与已锁定的驱动盘始终受到保护，不会被删除。", "Equipped and locked discs are always protected and never deleted."));
    gui.pyrois_gui_v9_vgap(8);

    {
        const well = gui.pyrois_gui_v9_begin_soft_well("cleanup_preview_well", 12, 10, 0);
        defer gui.pyrois_gui_v9_end_soft_well();
        if (well) {
            const pv = panel.cleanup.preview;
            var b1: [96]u8 = undefined;
            var b2: [96]u8 = undefined;
            var b3: [96]u8 = undefined;
            gui.pyrois_gui_text(i18n.formatTruncate(&b1, "总计 {d} 件 · 将清理 {d} 件", "Total {d} · To delete {d}", .{ pv.total, pv.delete_count }));
            gui.pyrois_gui_v9_vgap(4);
            gui.pyrois_gui_v9_muted_text(i18n.formatTruncate(&b2, "保留已装备 {d} 件 · 已锁定 {d} 件", "Keeping {d} equipped · {d} locked", .{ pv.equipped_kept, pv.locked_kept }));
            gui.pyrois_gui_v9_muted_text(i18n.formatTruncate(&b3, "其他保留 {d} 件", "Other kept {d}", .{pv.other_kept}));
        }
    }

    gui.pyrois_gui_v9_vgap(10);
    if (gui.pyrois_gui_v9_button("cleanup_cancel", tr("取消", "Cancel"), .secondary, 84, 32, null)) {
        panel.cleanup.cancelConfirm();
        gui.pyrois_gui_close_popup();
    }
    gui.pyrois_gui_v9_same_line_gap(8);
    var cta_buf: [64]u8 = undefined;
    const cta_lbl = i18n.formatTruncate(&cta_buf, "清理 {d} 件驱动盘", "Delete {d} discs", .{panel.cleanup.preview.delete_count});
    const enabled = can_submit and panel.cleanup.canCleanup();
    const reason: ?[*:0]const u8 = if (!can_submit)
        tr("请先等待当前操作完成", "Wait for the current operation to finish")
    else if (panel.cleanup.preview.delete_count == 0)
        tr("当前模式下没有可清理的驱动盘", "No discs match the selected cleanup mode")
    else
        null;
    if (gui.pyrois_gui_v9_button("cleanup_confirm", cta_lbl, if (enabled) .danger else .disabled, 136, 32, reason)) {
        if (panel.cleanup.buildSubmitPayload()) |payload| {
            panel.submit(host, .{ .cleanup_discs = .{ .uid = payload.uid, .mode = payload.mode } }, null) catch |err| {
                panel.reportError(host, .cleanup_discs, "清理闲置驱动盘", "Clean up idle discs", err);
                return;
            };
            panel.cleanup.markSubmitted();
            gui.pyrois_gui_close_popup();
        } else |_| {}
    }
}

fn scheduleRowLabel(kind: ScheduleState.RowKind) [:0]const u8 {
    return switch (kind) {
        .assault_trial => tr("危局试炼 1", "Deadly Assault Trial 1"),
        .assault_extreme => tr("危局绝境 1", "Deadly Assault Extreme 1"),
        .shiyu_critical => tr("式舆剧变节点", "Shiyu Critical Node"),
    };
}

fn scheduleRowDefaultZone(row: *const ScheduleState.RowState) u32 {
    for (nodes) |n| {
        if (n.entrance.id == row.entrance_id) return game.Hadal.displayZoneId(n.entrance.zone);
    }
    for (shiyu_nodes) |n| {
        if (n.entrance.id == row.entrance_id) return n.entrance.zone;
    }
    return 0;
}

fn syncScheduleInputText(panel: *Panel, index: usize) void {
    const val = panel.schedule.rows[index].draft_input;
    if (val != 0) {
        _ = std.fmt.bufPrintSentinel(&panel.schedule_inputs[index], "{d}", .{val}, 0) catch {};
    } else {
        panel.schedule_inputs[index][0] = 0;
    }
    panel.schedule_syntax_err[index] = false;
}

fn drawSchedulePage(panel: *Panel, host: *core.Host, snapshot: core.Snapshot, ready: bool) !void {
    const running = snapshot.state == .running;
    if (!running) {
        if (panel.rotations_loaded) {
            host.allocator.free(panel.rotations);
            panel.rotations = &.{};
            panel.rotations_loaded = false;
        }
        if (panel.shiyu_rotations_loaded) {
            host.allocator.free(panel.shiyu_rotations);
            panel.shiyu_rotations = &.{};
            panel.shiyu_rotations_loaded = false;
        }
        panel.schedule_inputs_synced = false;
    } else {
        if (!panel.rotations_loaded) {
            panel.rotations = try host.rotationOptions(host.allocator);
            panel.rotations_loaded = true;
        }
        if (!panel.shiyu_rotations_loaded) {
            panel.shiyu_rotations = try host.shiyuRotationOptions(host.allocator);
            panel.shiyu_rotations_loaded = true;
        }
    }

    panel.schedule.syncFromSnapshot(snapshot, panel.rotations, panel.shiyu_rotations);
    for (panel.schedule.rows, 0..) |row, i| {
        if (!panel.schedule_inputs_synced or (!row.dirty and !panel.schedule_syntax_err[i])) {
            syncScheduleInputText(panel, i);
        }
    }
    panel.schedule_inputs_synced = true;

    const locale = Names.currentLocale();
    const any_syntax_err = blk: {
        for (panel.schedule_syntax_err) |e| if (e) break :blk true;
        break :blk false;
    };

    {
        const body_open = gui.pyrois_gui_v9_begin_body("control_schedule_body", 56.0, true);
        defer gui.pyrois_gui_v9_end_body();
        if (body_open) {
            const avail = gui.pyrois_gui_v9_avail_width();
            const content_w = gui.pyrois_gui_v9_readable_width(avail, 880);
            const cat = Names.activeCatalog();

            const def_btn_lbl = tr("恢复默认", "Default");
            const def_w = gui.pyrois_gui_v9_measure_button_w(def_btn_lbl, 86, 34);
            const inp_w = gui.pyrois_gui_v9_px(116);
            const gap_px = gui.pyrois_gui_v9_px(8);

            for (&panel.schedule.rows, 0..) |*row, i| {
                if (i != 0) gui.pyrois_gui_v9_vgap(2);
                var card_id_buf: [24]u8 = undefined;
                const card_open = gui.pyrois_gui_v9_begin_hairline_card(i18n.bufPrintTruncateZ(&card_id_buf, "sch_card_{d}", .{i}), false, 18, 12, content_w, 0);
                defer gui.pyrois_gui_v9_end_hairline_card();
                if (!card_open) continue;

                const inner_w = @max(gui.pyrois_gui_v9_px(260), gui.pyrois_gui_v9_avail_width());
                const combo_w = @max(gui.pyrois_gui_v9_px(180), inner_w - inp_w - def_w - gap_px * 2);

                // Row 1: Title + active ID subtitle + right status badge
                gui.pyrois_gui_v9_section_label(scheduleRowLabel(row.kind));
                gui.pyrois_gui_v9_same_line_gap(12);
                var cur_buf: [64]u8 = undefined;
                const cur_str: [:0]const u8 = if (snapshot.state != .running or row.saved_zone_id == 0)
                    tr("服务器未运行", "Server offline")
                else switch (row.kind) {
                    .assault_trial, .assault_extreme => i18n.formatTruncate(&cur_buf, "当前生效：{d}", "Active: {d}", .{game.Hadal.displayZoneId(row.saved_zone_id)}),
                    .shiyu_critical => i18n.formatTruncate(&cur_buf, "当前生效：{d}", "Active: {d}", .{row.saved_zone_id}),
                };
                gui.pyrois_gui_v9_muted_text_vc(cur_str, 24);

                const b_info: struct { lbl: [:0]const u8, kind: gui.V9BadgeKind } = if (panel.schedule_syntax_err[i] or row.issue != .none)
                    .{ .lbl = tr("无效", "Invalid"), .kind = .err }
                else if (row.dirty)
                    .{ .lbl = tr("已修改", "Modified"), .kind = .focus }
                else
                    .{ .lbl = tr("当前生效", "Active"), .kind = .muted };
                const bw = gui.pyrois_gui_v9_measure_badge_w(b_info.lbl);
                gui.pyrois_gui_same_line();
                gui.pyrois_gui_v9_align_right_in_px(inner_w, bw);
                _ = gui.pyrois_gui_v9_badge_vc(b_info.lbl, b_info.kind, 24);

                // Row 2: Wide searchable rotation combo + manual ID input + restore default button
                var cid_buf: [24]u8 = undefined;
                var pid_buf: [24]u8 = undefined;
                var inp_buf: [24]u8 = undefined;
                var def_id_buf: [24]u8 = undefined;
                var prev_buf: [256]u8 = undefined;
                const cid = i18n.bufPrintTruncateZ(&cid_buf, "sch_c_{d}", .{i});
                const pid = i18n.bufPrintTruncateZ(&pid_buf, "sch_p_{d}", .{i});

                const target_zone: u32 = row.resolved_zone_id orelse row.saved_zone_id;
                var prev_detail_buf: [192]u8 = undefined;
                const preview: [:0]const u8 = if (row.draft_input == 0)
                    tr("选择期号…", "Select rotation...")
                else switch (row.kind) {
                    .assault_trial, .assault_extreme => blk: {
                        if (cat) |c| {
                            if (target_zone != 0) {
                                const bp = ScheduleState.formatZoneBossPreview(c, target_zone, locale, &prev_detail_buf);
                                if (bp.len > 0) break :blk i18n.bufPrintTruncateZ(&prev_buf, "{d}  ·  {s}", .{ row.draft_input, bp });
                            }
                        }
                        break :blk i18n.bufPrintTruncateZ(&prev_buf, "{d}", .{row.draft_input});
                    },
                    .shiyu_critical => blk: {
                        for (panel.shiyu_rotations) |sr| {
                            if (sr.zone_id == target_zone) {
                                break :blk i18n.bufPrintTruncateZ(&prev_buf, "{d}  ·  {s}", .{ row.draft_input, ScheduleState.formatShiyuLayerTag(sr, locale) });
                            }
                        }
                        break :blk i18n.bufPrintTruncateZ(&prev_buf, "{d}", .{row.draft_input});
                    },
                };

                if (gui.pyrois_gui_v9_combo_trigger(cid, preview, combo_w, 34, !ready, if (!ready) tr("请先启动服务器", "Start the server first") else null)) {
                    gui.pyrois_gui_open_popup(pid);
                }
                if (gui.pyrois_gui_v9_begin_combo_popup(pid, @max(combo_w, gui.pyrois_gui_v9_px(420)), 360)) {
                    defer gui.pyrois_gui_v9_end_combo_popup();
                    gui.pyrois_gui_picker_search(tr("搜索期号或首领名称…", "Search ID or Boss..."), &row.search, row.search.len + 1);
                    gui.pyrois_gui_v9_vgap(4);
                    const pop_w = @max(gui.pyrois_gui_v9_px(260), gui.pyrois_gui_v9_avail_width());
                    const q = std.mem.sliceTo(&row.search, 0);
                    switch (row.kind) {
                        .assault_trial, .assault_extreme => {
                            const want_group = game.Hadal.entranceGroup(row.entrance_id);
                            const ZonePair = struct { disp: u32, raw: u32 };
                            var shown_zones: [128]ZonePair = undefined;
                            var shown_len: usize = 0;
                            for (panel.rotations) |r| {
                                if (game.Hadal.entranceGroup(r.entrance_id) != want_group) continue;
                                const disp = game.Hadal.displayZoneId(r.zone_id);
                                const dup = for (shown_zones[0..shown_len]) |ex| {
                                    if (ex.disp == disp) break true;
                                } else false;
                                if (dup) continue;
                                if (shown_len < shown_zones.len) {
                                    shown_zones[shown_len] = .{ .disp = disp, .raw = r.zone_id };
                                    shown_len += 1;
                                }
                            }
                            const SortZP = struct {
                                fn desc(_: void, a: ZonePair, b: ZonePair) bool {
                                    return a.disp > b.disp;
                                }
                            };
                            std.mem.sort(ZonePair, shown_zones[0..shown_len], {}, SortZP.desc);
                            var found: usize = 0;
                            for (shown_zones[0..shown_len]) |zp| {
                                var boss_b: [192]u8 = undefined;
                                var per_b: [24]u8 = undefined;
                                var opt_id_b: [32]u8 = undefined;
                                var search_b: [256]u8 = undefined;
                                const boss_txt: [:0]const u8 = if (cat) |c| ScheduleState.formatZoneBossPreview(c, zp.raw, locale, &boss_b) else "";
                                const per_txt = i18n.bufPrintTruncateZ(&per_b, "{d}", .{zp.disp});
                                const searchable = i18n.bufPrintTruncateZ(&search_b, "{s} {s}", .{ per_txt, boss_txt });
                                if (q.len != 0 and std.ascii.findIgnoreCase(searchable, q) == null) continue;
                                found += 1;
                                const opt_id = i18n.bufPrintTruncateZ(&opt_id_b, "sopt_{d}_{d}", .{ i, zp.disp });
                                const detail_ptr: ?[*:0]const u8 = if (boss_txt.len > 0) boss_txt.ptr else null;
                                if (gui.pyrois_gui_v9_schedule_picker_item(opt_id, per_txt, detail_ptr, row.kind == .assault_trial, row.draft_input == zp.disp, pop_w)) {
                                    panel.schedule.setDraft(i, zp.disp, panel.rotations, panel.shiyu_rotations);
                                    syncScheduleInputText(panel, i);
                                    gui.pyrois_gui_close_popup();
                                }
                            }
                            if (found == 0) gui.pyrois_gui_v9_muted_text(tr("没有匹配的期号。", "No matching rotations."));
                        },
                        .shiyu_critical => {
                            var sh_idx: [128]usize = undefined;
                            var sh_len: usize = 0;
                            for (panel.shiyu_rotations, 0..) |_, ri| {
                                if (sh_len < sh_idx.len) {
                                    sh_idx[sh_len] = ri;
                                    sh_len += 1;
                                }
                            }
                            const SortCtx = struct {
                                list: []const game.Assets.Rotation,
                                fn desc(ctx: @This(), a: usize, b: usize) bool {
                                    return ctx.list[a].zone_id > ctx.list[b].zone_id;
                                }
                            };
                            std.mem.sort(usize, sh_idx[0..sh_len], SortCtx{ .list = panel.shiyu_rotations }, SortCtx.desc);
                            var found: usize = 0;
                            for (sh_idx[0..sh_len]) |ri| {
                                const r = panel.shiyu_rotations[ri];
                                var per_b: [24]u8 = undefined;
                                var opt_id_b: [32]u8 = undefined;
                                var search_b: [96]u8 = undefined;
                                const per_txt = i18n.bufPrintTruncateZ(&per_b, "{d}", .{r.zone_id});
                                const tag = ScheduleState.formatShiyuLayerTag(r, locale);
                                const searchable = i18n.bufPrintTruncateZ(&search_b, "{s} {s}", .{ per_txt, tag });
                                if (q.len != 0 and std.ascii.findIgnoreCase(searchable, q) == null) continue;
                                found += 1;
                                if (gui.pyrois_gui_v9_schedule_picker_item(
                                    i18n.bufPrintTruncateZ(&opt_id_b, "shopt_{d}", .{r.zone_id}),
                                    per_txt,
                                    tag.ptr,
                                    false,
                                    row.draft_input == r.zone_id,
                                    pop_w,
                                )) {
                                    panel.schedule.setDraft(i, r.zone_id, panel.rotations, panel.shiyu_rotations);
                                    syncScheduleInputText(panel, i);
                                    gui.pyrois_gui_close_popup();
                                }
                            }
                            if (found == 0) gui.pyrois_gui_v9_muted_text(tr("没有匹配的期号。", "No matching rotations."));
                        },
                    }
                }

                gui.pyrois_gui_v9_same_line_gap(8);
                const inp_lbl = i18n.bufPrintTruncateZ(&inp_buf, "###sch_in_{d}", .{i});
                const changed = gui.pyrois_gui_v9_inline_input_text(inp_lbl, tr("手动 ID", "ID"), &panel.schedule_inputs[i], panel.schedule_inputs[i].len + 1, inp_w, 34, !ready);
                if (changed) {
                    const txt = std.mem.trim(u8, std.mem.sliceTo(&panel.schedule_inputs[i], 0), " \t");
                    if (txt.len == 0) {
                        panel.schedule_syntax_err[i] = true;
                    } else if (std.fmt.parseInt(u32, txt, 10)) |parsed| {
                        if (parsed == 0) {
                            panel.schedule_syntax_err[i] = true;
                        } else {
                            panel.schedule_syntax_err[i] = false;
                            panel.schedule.setDraft(i, parsed, panel.rotations, panel.shiyu_rotations);
                        }
                    } else |_| {
                        panel.schedule_syntax_err[i] = true;
                    }
                }

                const def_val = scheduleRowDefaultZone(row);
                const can_default = ready and def_val != 0 and row.draft_input != def_val;
                gui.pyrois_gui_v9_same_line_gap(8);
                if (gui.pyrois_gui_v9_button(
                    i18n.bufPrintTruncateZ(&def_id_buf, "sch_def_{d}", .{i}),
                    def_btn_lbl,
                    if (can_default) .subtle else .disabled,
                    86,
                    34,
                    if (!ready) tr("请先启动服务器", "Start the server first") else if (row.draft_input == def_val) tr("已是当前默认期号", "Already using default rotation") else null,
                )) {
                    panel.schedule.setDraft(i, def_val, panel.rotations, panel.shiyu_rotations);
                    syncScheduleInputText(panel, i);
                }

                // Row 3: Active Buffs (Deadly Assault) / Quick-pick chips (Shiyu) / Validation feedback
                gui.pyrois_gui_v9_hairline(true);
                if (panel.schedule_syntax_err[i]) {
                    gui.pyrois_gui_v9_status_dot_text_vc(tr("请输入正整数期号 ID。", "Enter a positive integer rotation ID."), .failure, true, 26);
                } else if (row.issue != .none) {
                    const imsg: [:0]const u8 = switch (row.issue) {
                        .none => "",
                        .empty => tr("期号不能为空。", "Rotation ID cannot be empty."),
                        .unknown_zone => tr("当前版本不存在该期号，请核对 ID。", "Rotation ID not found in current templates."),
                        .wrong_group => tr("该期号属于其他玩法入口，不能用于此项。", "This rotation ID belongs to a different mode."),
                        .no_extreme_for_period => tr("该期号仅有危局试炼，没有对应的危局绝境。", "This Trial period has no matching Extreme rotation."),
                    };
                    gui.pyrois_gui_v9_status_dot_text_vc(imsg, .failure, true, 26);
                } else switch (row.kind) {
                    .assault_trial, .assault_extreme => {
                        var buff_ids: [6]u32 = undefined;
                        const buffs: []const u32 = if (cat) |c|
                            (if (target_zone != 0) ScheduleState.collectZoneBuffIds(c, target_zone, &buff_ids) else &.{})
                        else
                            &.{};
                        if (buffs.len > 0) {
                            gui.pyrois_gui_v9_muted_text_vc(tr("本期 Buff", "Active Buffs"), 26);
                            for (buffs) |bid| {
                                var btitle_buf: [64]u8 = undefined;
                                const btitle = BossPracticeState.resolveBuffTitle(cat.?, bid, locale, &btitle_buf);
                                gui.pyrois_gui_v9_same_line_gap(8);
                                _ = gui.pyrois_gui_v9_badge_vc(btitle, .muted, 26);
                            }
                        } else {
                            gui.pyrois_gui_v9_muted_text_vc(if (running)
                                tr("选择期号以预览当期增益词条。", "Choose a rotation to preview its active buffs.")
                            else
                                tr("启动服务器后自动加载全部可选期号与当期增益。", "Start the server to load available rotations and buffs."), 26);
                        }
                    },
                    .shiyu_critical => {
                        var picks_buf: [4]ScheduleState.ShiyuQuickPick = undefined;
                        const picks = ScheduleState.collectShiyuQuickPicks(panel.shiyu_rotations, def_val, &picks_buf);
                        if (picks.len > 0) {
                            gui.pyrois_gui_v9_muted_text_vc(tr("快捷期号", "Quick picks"), 28);
                            for (picks) |pk| {
                                var qid_buf: [28]u8 = undefined;
                                var qlbl_buf: [64]u8 = undefined;
                                const qid = i18n.bufPrintTruncateZ(&qid_buf, "sh_qp_{d}", .{pk.zone_id});
                                const qlbl = i18n.bufPrintTruncateZ(&qlbl_buf, "{s} · {d}", .{ pk.tag(locale), pk.zone_id });
                                gui.pyrois_gui_v9_same_line_gap(8);
                                if (gui.pyrois_gui_v9_button(qid, qlbl, if (!ready) .disabled else if (row.draft_input == pk.zone_id) .selected else .subtle, 0, 28, null)) {
                                    panel.schedule.setDraft(i, pk.zone_id, panel.rotations, panel.shiyu_rotations);
                                    syncScheduleInputText(panel, i);
                                }
                            }
                        } else {
                            gui.pyrois_gui_v9_muted_text_vc(if (running)
                                tr("暂无可选式舆期号。", "No Shiyu rotations loaded.")
                            else
                                tr("启动服务器后自动加载全部式舆防卫战期号。", "Start the server to load Shiyu Defense rotations."), 26);
                        }
                    },
                }
            }
        }
    }

    {
        const footer_open = gui.pyrois_gui_v9_begin_sticky_footer("control_schedule_footer", 56.0);
        defer gui.pyrois_gui_v9_end_sticky_footer();
        if (footer_open) {
            const dis_reason = panel.schedule.disabledReason(running, panel.pending != null);
            var dirty_count: usize = 0;
            for (panel.schedule.rows) |r| if (r.dirty) {
                dirty_count += 1;
            };
            const is_submitting = panel.pending == .other and (if (panel.pending_context) |c| c.kind == .schedule else false);
            if (is_submitting) {
                gui.pyrois_gui_v9_status_dot_text_vc(tr("正在保存日程…", "Saving schedule..."), .pending, true, 34);
            } else if (any_syntax_err or dis_reason == .validation_error) {
                gui.pyrois_gui_v9_status_dot_text_vc(tr("请先修正无效的期号输入", "Fix invalid rotation IDs before saving"), .failure, true, 34);
            } else if (!running) {
                gui.pyrois_gui_v9_muted_text_vc(tr("请先启动服务器后再保存日程", "Start the server before saving schedule changes"), 34);
            } else if (dirty_count > 0) {
                var dbuf: [64]u8 = undefined;
                _ = gui.pyrois_gui_v9_badge_vc(i18n.formatTruncate(&dbuf, "{d} 项待保存 · 重登生效", "{d} pending · sign in to apply", .{dirty_count}), .focus, 34);
            } else if (panel.receipt.matches(.schedule, .agents)) {
                gui.pyrois_gui_v9_status_dot_text_vc(panel.receipt.text(), if (panel.receipt.ok) .active else .failure, true, 34);
            } else {
                gui.pyrois_gui_v9_muted_text_vc(tr("保存后重新登录游戏生效", "Sign back in after saving"), 34);
            }

            const reset_lbl = tr("撤销更改", "Discard");
            const save_lbl = tr("保存日程", "Save schedule");
            const gap_px = gui.pyrois_gui_v9_px(8);
            const reset_w = gui.pyrois_gui_v9_measure_button_w(reset_lbl, 86, 34);
            const save_w = gui.pyrois_gui_v9_measure_button_w(save_lbl, 104, 34);
            gui.pyrois_gui_same_line();
            gui.pyrois_gui_v9_align_right_px(reset_w + gap_px + save_w, 34);

            const has_edits = panel.schedule.hasDirty() or any_syntax_err;
            if (gui.pyrois_gui_v9_button("sch_discard", reset_lbl, if (has_edits) .secondary else .disabled, 86, 34, if (!has_edits) tr("当前没有未保存更改", "No changes to discard") else null)) {
                panel.schedule.resetDraft(panel.rotations, panel.shiyu_rotations);
                panel.schedule_syntax_err = @splat(false);
                for (0..ScheduleState.total_rows) |idx| syncScheduleInputText(panel, idx);
            }
            gui.pyrois_gui_v9_same_line_gap(8);
            const can_save = ready and !any_syntax_err and panel.schedule.canSubmit(running, panel.pending != null);
            const save_reason: ?[*:0]const u8 = if (any_syntax_err)
                tr("请先修正无效的期号输入", "Fix invalid rotation IDs before saving")
            else if (dis_reason) |r|
                r.message()
            else
                null;
            if (gui.pyrois_gui_v9_button("sch_save", save_lbl, if (can_save) .primary else .disabled, 104, 34, save_reason)) {
                var chg_buf: [ScheduleState.total_rows]game.Hadal.Change = undefined;
                if (panel.schedule.buildSubmitChanges(&chg_buf)) |changes| {
                    try panel.submitSchedule(host, changes);
                } else |_| {}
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
    panel.clearReceipt();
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
        .edit, .cleanup_discs => .edit,
        .save => .save,
        .kick, .schedule, .backup => .other,
        .delete_account, .training_override, .practice_override, .apply_loadout => unreachable,
    };
    panel.pending_context = switch (cmd) {
        .inspect => null,
        .edit => |edit| .{ .page = panel.page, .uid = edit.uid, .kind = override_kind.? },
        .cleanup_discs => |req| .{ .page = .discs, .uid = req.uid, .kind = .cleanup_discs },
        .save => |uid| .{ .page = panel.page, .uid = uid, .kind = .save },
        .kick => |uid| .{ .page = panel.page, .uid = uid, .kind = .disconnect },
        .schedule => .{ .page = .schedule, .uid = null, .kind = .schedule },
        .backup => |req| .{ .page = panel.page, .uid = req.uid, .kind = .backup },
        .delete_account, .training_override, .practice_override, .apply_loadout => unreachable,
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

fn matchesEntry(search: []const u8, chs: ?[:0]const u8, en: ?[:0]const u8, id: u32) bool {
    if (search.len == 0) return true;
    if (chs) |n| if (std.ascii.findIgnoreCase(n, search) != null) return true;
    if (en) |n| if (std.ascii.findIgnoreCase(n, search) != null) return true;
    var buffer: [32]u8 = undefined;
    const digits = i18n.bufPrintTruncate(&buffer, "{d}", .{id});
    return std.mem.find(u8, digits, search) != null;
}

fn weaponDisplayName(id: u32, locale: game.Assets.Locale, buf: *[64]u8) [:0]const u8 {
    if (Names.lookupLocale(.weapon, id, locale)) |nm| {
        if (!Names.isPlaceholderText(nm)) return nm;
    }
    return i18n.bufPrintTruncateZ(buf, "ID {d}", .{id});
}

fn entryLabel(buffer: []u8, name: ?[:0]const u8, id: u32) [:0]const u8 {
    return i18n.bufPrintTruncateZ(buffer, "{s} · ID {d}###template{d}", .{ name orelse tr("未知名称", "Unknown name"), id, id });
}

fn toggleRandomSlot(selected: *?u8, slot: ?u8) void {
    if (slot == null or selected.* == slot) {
        selected.* = null;
    } else {
        selected.* = slot;
    }
}

fn batchCount(text: []const u8) ?usize {
    const input = std.mem.trim(u8, text, " \t");
    if (input.len == 0) return 1;
    const count = std.fmt.parseInt(usize, input, 10) catch return null;
    return if (count > 0 and count <= 40) count else null;
}

fn weaponBatchCount(p: *const PlayerDraft) ?usize {
    if (p.weapon.id == 0 or Names.isBRankWeapon(p.weapon.id) or p.weapon_count == 0 or p.weapon_count > max_weapon_batch) return null;
    if (p.weapon.level == 0 or p.weapon.level > 60 or p.weapon.star == 0 or p.weapon.star > 5 or p.weapon.refine == 0 or p.weapon.refine > 5) return null;
    return p.weapon_count;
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
    panel.clearReceipt();
    var bytes = std.Io.Writer.Allocating.init(host.allocator);
    defer bytes.deinit();
    try std.zon.stringify.serialize(changes, .{ .whitespace = false }, &bytes.writer);
    try panel.submit(host, .{ .schedule = bytes.written() }, null);
}

test "resetDiscDraftAfterSubmit preserves suit while clearing substats and batch count" {
    var draft: PlayerDraft = .{};
    draft.normal_disc.suit = 34400;
    draft.normal_disc.slot = 4;
    draft.normal_disc.main = 20103;
    draft.normal_disc.subs[0] = .{ .key = 21103, .rolls = 3 };
    draft.normal_disc.subs[1] = .{ .key = 12102, .rolls = 2 };
    _ = try std.fmt.bufPrintSentinel(&draft.disc_count_text, "5", .{}, 0);

    resetDiscDraftAfterSubmit(&draft, false);
    try std.testing.expectEqual(@as(u32, 34400), draft.normal_disc.suit);
    try std.testing.expectEqual(@as(u8, 4), draft.normal_disc.slot);
    try std.testing.expectEqual(@as(u32, 20103), draft.normal_disc.main);
    for (draft.normal_disc.subs) |s| {
        try std.testing.expectEqual(@as(u32, 0), s.key);
        try std.testing.expectEqual(@as(u8, 0), s.rolls);
    }
    try std.testing.expectEqualStrings("1", std.mem.sliceTo(&draft.disc_count_text, 0));

    // Custom mode preserves suit/slot/main while clearing substats & count.
    draft.free_disc = true;
    draft.custom_disc.suit = 34400;
    draft.custom_disc.slot = 6;
    draft.custom_disc.sub_count = 2;
    draft.custom_disc.properties[0] = .{ .key = 12102, .base_value = 750, .add_value = 1 };
    draft.custom_disc.properties[1] = .{ .key = 20103, .base_value = 240, .add_value = 4 };
    _ = try std.fmt.bufPrintSentinel(&draft.disc_count_text, "10", .{}, 0);
    resetDiscDraftAfterSubmit(&draft, false);
    try std.testing.expectEqual(@as(u32, 34400), draft.custom_disc.suit);
    try std.testing.expectEqual(@as(u32, 12102), draft.custom_disc.properties[0].key);
    try std.testing.expectEqual(@as(u8, 0), draft.custom_disc.sub_count);
    try std.testing.expectEqual(@as(u32, 0), draft.custom_disc.properties[1].key);
    try std.testing.expectEqualStrings("1", std.mem.sliceTo(&draft.disc_count_text, 0));

    // Random mode keeps suit/slot and resets count to 1.
    draft.suit = 34400;
    draft.random_slot = 5;
    _ = try std.fmt.bufPrintSentinel(&draft.disc_count_text, "20", .{}, 0);
    resetDiscDraftAfterSubmit(&draft, true);
    try std.testing.expectEqual(@as(u32, 34400), draft.suit);
    try std.testing.expectEqual(@as(?u8, 5), draft.random_slot);
    try std.testing.expectEqualStrings("1", std.mem.sliceTo(&draft.disc_count_text, 0));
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

test "successful edit records the server detail in operation history" {
    var panel: Panel = .{};
    const detail = "UID 17：已处理角色，在线同步已入队。";
    panel.record(12, .{ .page = .avatar, .uid = 17, .kind = .avatar }, true, detail, detail, true);
    try std.testing.expectEqual(@as(usize, 1), panel.history.len);
    try std.testing.expectEqualStrings(detail, std.mem.sliceTo(&panel.history.entries[0].chinese, 0));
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

test "cleanup_discs submission routes through edit pending state and settles cleanly" {
    const allocator = std.testing.allocator;
    var host: core.Host = .{ .io = std.testing.io, .allocator = allocator, .config_path = "unused", .view = .{ .state = .running } };
    defer if (host.player_view) |*view| view.deinit(allocator);
    var panel: Panel = .{ .page = .discs };
    defer panel.deinit(allocator);
    panel.data.uid = 7;

    try panel.submit(&host, .{ .cleanup_discs = .{ .uid = 7, .mode = .trashed } }, null);
    panel.cleanup.markSubmitted();
    try std.testing.expect(panel.pending == .edit);
    try std.testing.expect(panel.pending_context != null and panel.pending_context.?.kind == .cleanup_discs);
    try std.testing.expect(panel.cleanup.in_flight);

    host.pending_command = null;
    host.view.admin_pending = false;
    host.view.admin_ok = true;
    panel.update(&host, host.snapshot(), true);
    try std.testing.expect(!panel.cleanup.in_flight);
    try std.testing.expectEqual(@as(usize, 1), panel.history.len);
    try std.testing.expect(panel.history.entries[0].context.kind == .cleanup_discs);
}

test "agent edit queue drains sequentially and refreshes after final edit" {
    const allocator = std.testing.allocator;
    var host: core.Host = .{ .io = std.testing.io, .allocator = allocator, .config_path = "unused", .view = .{ .state = .running } };
    defer if (host.player_view) |*view| view.deinit(allocator);
    var panel: Panel = .{ .page = .avatar };
    defer panel.deinit(allocator);
    panel.data.uid = 9;

    panel.agent_queue_avatar_id = 1091;
    panel.agent_queue[0] = .{ .talents = 6 };
    panel.agent_queue[1] = .{ .favorite = true };
    panel.agent_queue_len = 2;
    panel.agent_queue_pos = 1;
    try panel.sendEdit(&host, .{ .avatar = .{ .id = 1091, .field = panel.agent_queue[0] } });
    allocator.free(host.pending_command.?.edit.source);
    host.pending_command = null;
    host.view.admin_pending = false;
    host.view.admin_ok = true;

    // First completion drains second item before queueing inspect refresh.
    panel.update(&host, host.snapshot(), false);
    try std.testing.expect(panel.pending == .edit);
    try std.testing.expect(host.pending_command != null and host.pending_command.? == .edit);
    allocator.free(host.pending_command.?.edit.source);
    host.pending_command = null;
    host.view.admin_pending = false;
    host.view.admin_ok = true;

    // Second completion clears queue and queues inspect refresh.
    panel.update(&host, host.snapshot(), false);
    try std.testing.expect(panel.pending == .inspect);
    try std.testing.expectEqual(@as(u8, 0), panel.agent_queue_len);
    try std.testing.expectEqual(@as(u8, 0), panel.agent_queue_pos);
    try std.testing.expect(host.pending_command != null and host.pending_command.? == .inspect);
    try std.testing.expectEqual(@as(usize, 2), panel.history.len);
}
