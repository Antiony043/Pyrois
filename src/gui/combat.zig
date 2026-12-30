// SPDX-License-Identifier: AGPL-3.0-only

//! Combat desktop module (`实战`): unifies VR Training Override, Boss Practice,
//! Damage Stats (16-slot history, direct vs anomaly split, Top 5 skills, report export),
//! and Loadout Presets (`.zon` library, diff preview, create-from-team, idempotent apply).

const std = @import("std");
const core = @import("phaethon");
const game = @import("game");
const gui = @import("native.zig");
const i18n = @import("i18n.zig");
const tr = i18n.tr;
const Names = @import("names.zig");
const Disc = @import("disc.zig");
const Settings = @import("settings.zig");
const BossPracticeState = @import("boss_practice_state.zig");
const BattleStatsState = @import("battle_stats_state.zig");
const LoadoutState = @import("loadout_state.zig");

const Combat = @This();

pub const Subpage = enum {
    vr_training,
    boss_practice,
    battle_stats,
    loadouts,

    pub fn label(sub: Subpage) [:0]const u8 {
        return switch (sub) {
            .vr_training => tr("VR 训练", "VR Training"),
            .boss_practice => tr("Boss 练习", "Boss Practice"),
            .battle_stats => tr("伤害统计", "Damage Stats"),
            .loadouts => tr("配装方案", "Loadouts"),
        };
    }
};

subpage: Subpage = .vr_training,
boss_practice: BossPracticeState = .{},
boss_catalog_loaded: bool = false,
boss_synced_override: bool = false,
battle_stats: BattleStatsState = .{},
loadout: LoadoutState,
loadouts_dir: ?[]u8 = null,
reports_dir: ?[]u8 = null,
library_loaded: bool = false,
accounts: []u32 = &.{},
selected_uid: u32 = 0,
player_view: ?core.PlayerView = null,
player_view_uid: u32 = 0,
expanded_avatar_id: ?u32 = null,
dps_show_sample: bool = true,
dps_sample_idx: usize = 0,
dps_sample_member_idx: usize = 0,
loadout_show_sample: bool = true,
loadout_sample_idx: usize = 0,
loadout_sample_expanded_init: bool = false,
pending_practice_token: ?u64 = null,
pending_loadout_token: ?u64 = null,
pending_inspect_token: ?u64 = null,
pending_inspect_uid: u32 = 0,
needs_reinspect_after_apply: bool = false,
create_modal_requested: bool = false,
save_battle_modal_requested: bool = false,
feedback: [512:0]u8 = @splat(0),
feedback_en: [512:0]u8 = @splat(0),
feedback_ok: bool = false,
feedback_seq: u32 = 0,

pub fn init(allocator: std.mem.Allocator) Combat {
    return .{
        .loadout = LoadoutState.init(allocator),
    };
}

pub fn deinit(self: *Combat, allocator: std.mem.Allocator) void {
    if (self.player_view) |*pv| pv.deinit(allocator);
    self.player_view = null;
    if (self.accounts.len != 0) allocator.free(self.accounts);
    self.accounts = &.{};
    if (self.loadouts_dir) |d| allocator.free(d);
    self.loadouts_dir = null;
    if (self.reports_dir) |d| allocator.free(d);
    self.reports_dir = null;
    self.loadout.deinit(allocator);
    self.battle_stats.deinit(allocator);
    self.boss_practice.deinit(allocator);
}

pub fn busy(self: *const Combat) bool {
    return self.pending_practice_token != null or
        self.pending_loadout_token != null or
        self.pending_inspect_token != null;
}

fn setFeedback(self: *Combat, ok: bool, zh: []const u8, en: []const u8) void {
    self.feedback_ok = ok;
    _ = i18n.copyTruncate(&self.feedback, zh);
    _ = i18n.copyTruncate(&self.feedback_en, en);
    self.feedback_seq +%= 1;
}

fn clearRuntimeView(self: *Combat, allocator: std.mem.Allocator) void {
    if (self.player_view) |*pv| pv.deinit(allocator);
    self.player_view = null;
    self.player_view_uid = 0;
    if (self.accounts.len != 0) allocator.free(self.accounts);
    self.accounts = &.{};
    self.pending_practice_token = null;
    self.pending_loadout_token = null;
    self.pending_inspect_token = null;
    self.pending_inspect_uid = 0;
    self.needs_reinspect_after_apply = false;
    self.boss_synced_override = false;
}

pub fn poll(self: *Combat, host: *core.Host, snapshot: core.Snapshot) void {
    if (snapshot.state != .running) {
        if (self.player_view != null or self.accounts.len != 0 or self.busy() or self.boss_synced_override) {
            self.clearRuntimeView(host.allocator);
            self.loadout.diff.ready_to_apply = false;
        }
        return;
    }

    if (self.pending_practice_token) |token| {
        if (!snapshot.admin_pending and snapshot.admin_token >= token) {
            self.pending_practice_token = null;
            if (snapshot.admin_token == token) {
                if (snapshot.admin_ok) {
                    self.boss_practice.commitApplied(snapshot.practice_override);
                    self.boss_practice.syncFromServerOverride(snapshot.practice_override);
                    self.boss_synced_override = true;
                    if (snapshot.practice_override == .none) {
                        self.setFeedback(true, "已恢复默认木桩练习。", "Restored default practice dummy.");
                    } else {
                        self.setFeedback(true, "Boss 练习覆写已生效，重新进入练习房即可。", "Boss practice override applied.");
                    }
                } else {
                    const raw = std.mem.sliceTo(&snapshot.admin_result, 0);
                    self.setFeedback(false, raw, raw);
                }
            }
        }
    }

    if (self.pending_loadout_token) |token| {
        if (!snapshot.admin_pending and snapshot.admin_token >= token) {
            self.pending_loadout_token = null;
            if (snapshot.admin_token == token) {
                const raw = std.mem.sliceTo(&snapshot.admin_result, 0);
                self.setFeedback(snapshot.admin_ok, raw, raw);
                if (snapshot.admin_ok) {
                    self.needs_reinspect_after_apply = true;
                }
            }
        }
    }

    if (self.pending_inspect_token) |token| {
        if (!snapshot.admin_pending and snapshot.admin_token >= token) {
            const inspected_uid = self.pending_inspect_uid;
            self.pending_inspect_token = null;
            self.pending_inspect_uid = 0;
            if (snapshot.admin_token == token and snapshot.admin_ok) {
                if (host.takePlayerView()) |new_view| {
                    if (self.player_view) |*old| old.deinit(host.allocator);
                    self.player_view = new_view;
                    self.player_view_uid = inspected_uid;
                    self.loadout.create_draft.pruneAgainstView(&self.player_view.?);
                    self.loadout.recomputeDiffWithHost(host.allocator, host, &self.player_view.?) catch |err| {
                        std.log.warn("Loadout diff recompute failed: {t}", .{err});
                    };
                }
            }
        }
    }

    if (self.needs_reinspect_after_apply and !snapshot.admin_pending and !self.busy() and self.selected_uid != 0) {
        self.needs_reinspect_after_apply = false;
        if (host.submitInspect(self.selected_uid)) |tok| {
            self.pending_inspect_token = tok;
            self.pending_inspect_uid = self.selected_uid;
        } else |err| {
            std.log.warn("Post-loadout inspect skipped: {t}", .{err});
        }
    }

    if (self.battle_stats.needsSync(snapshot)) {
        _ = self.battle_stats.syncFromHost(host.allocator, host, snapshot) catch |err| {
            std.log.warn("Battle stats sync skipped: {t}", .{err});
        };
    }
}

fn ensureDirs(self: *Combat, host: *core.Host) void {
    if (self.loadouts_dir != null and self.reports_dir != null) return;
    var cfg = core.Config.load(host.allocator, host.io, host.config_path, host.data_override) catch |err| {
        std.log.warn("Combat directory resolve skipped: {t}", .{err});
        return;
    };
    defer cfg.deinit();
    if (self.loadouts_dir == null) {
        self.loadouts_dir = std.fs.path.join(host.allocator, &.{ cfg.data_dir, "loadouts" }) catch null;
    }
    if (self.reports_dir == null) {
        self.reports_dir = std.fs.path.join(host.allocator, &.{ cfg.data_dir, "battle-reports" }) catch null;
    }
}

fn ensureBossCatalog(self: *Combat, host: *core.Host) void {
    if (self.boss_catalog_loaded) return;
    const cat = Names.activeCatalog() orelse return;
    self.boss_practice.loadCatalog(host.allocator, cat) catch |err| {
        std.log.warn("Boss practice catalog load failed: {t}", .{err});
        return;
    };
    self.boss_catalog_loaded = true;
}

fn ensureLoadoutLibrary(self: *Combat, host: *core.Host) void {
    if (self.library_loaded) return;
    self.ensureDirs(host);
    const dir = self.loadouts_dir orelse return;
    self.loadout.refreshLibrary(host.allocator, host.io, dir) catch |err| {
        std.log.warn("Loadout library scan failed: {t}", .{err});
        return;
    };
    self.library_loaded = true;
    if (self.loadout.selectedName() == null and self.loadout.library.names.len > 0) {
        const view_ptr: ?*const core.PlayerView = if (self.player_view) |*pv| pv else null;
        self.loadout.selectPresetWithHost(host.allocator, host.io, dir, self.loadout.library.names[0], host, view_ptr) catch |err| {
            std.log.warn("Default loadout preview failed: {t}", .{err});
        };
    }
}

fn syncAccounts(self: *Combat, host: *core.Host, snapshot: core.Snapshot) void {
    if (snapshot.state != .running) return;
    const fresh = host.accountIds(host.allocator) catch return;
    if (self.accounts.len != 0) host.allocator.free(self.accounts);
    self.accounts = fresh;
    if (self.selected_uid == 0) {
        if (snapshot.player_uid != 0) {
            self.selected_uid = snapshot.player_uid;
        } else if (self.accounts.len > 0) {
            self.selected_uid = self.accounts[0];
        }
    } else if (self.accounts.len > 0 and std.mem.indexOfScalar(u32, self.accounts, self.selected_uid) == null) {
        self.selected_uid = if (snapshot.player_uid != 0) snapshot.player_uid else self.accounts[0];
    }
}

pub fn draw(self: *Combat, host: *core.Host, snapshot: core.Snapshot, settings: *Settings, blocked: bool) void {
    switch (self.subpage) {
        .vr_training => self.drawVrTraining(host, snapshot, settings, blocked),
        .boss_practice => self.drawBossPractice(host, snapshot, blocked),
        .battle_stats => self.drawBattleStats(host, snapshot, blocked),
        .loadouts => self.drawLoadouts(host, snapshot, blocked),
    }
}

// -----------------------------------------------------------------------------
// 1. VR Training Override
// -----------------------------------------------------------------------------

fn drawVrTraining(self: *Combat, host: *core.Host, snapshot: core.Snapshot, settings: *Settings, blocked: bool) void {
    _ = self;
    settings.ensureServerConfigLoaded(host);

    const stopped = host.done.load(.acquire);
    const unchanged = std.meta.eql(settings.server_training_draft, settings.server_training_saved);
    const pending = settings.server_pending_training_token != null;
    const can_apply = !blocked and !unchanged and !pending and
        ((snapshot.state == .running and !snapshot.admin_pending) or (snapshot.state != .running and stopped));

    if (gui.pyrois_gui_v9_begin_topbar("combat_vr_topbar", Subpage.vr_training.label())) {
        if (!unchanged) {
            const b_lbl = tr("待应用", "Pending");
            gui.pyrois_gui_v9_align_right_px(gui.pyrois_gui_v9_measure_badge_w(b_lbl), 24);
            _ = gui.pyrois_gui_v9_badge(b_lbl, .focus);
        }
    }
    gui.pyrois_gui_v9_end_topbar();

    {
        const body_open = gui.pyrois_gui_v9_begin_body("combat_vr_body", 56.0, true);
        defer gui.pyrois_gui_v9_end_body();
        if (body_open) {
            const max_w = gui.pyrois_gui_v9_readable_width(gui.pyrois_gui_v9_avail_width(), 880.0);
            const busy_reason: ?[*:0]const u8 = if (blocked) tr("后台操作进行中", "Background operation in progress") else null;

            gui.pyrois_gui_v9_section_label(tr("训练模式", "Training Mode"));
            gui.pyrois_gui_v9_vgap(8);

            if (gui.pyrois_gui_v9_selectable_card(
                "vr_mode_default",
                tr("默认 VR 训练", "Default VR Training"),
                tr("保持 120 关原生训练映射", "Standard 120-quest training mapping"),
                settings.server_training_draft == .none,
                max_w,
                blocked,
                busy_reason,
            )) {
                settings.server_training_draft = .none;
            }
            gui.pyrois_gui_v9_vgap(10);
            if (gui.pyrois_gui_v9_selectable_card(
                "vr_mode_cp",
                tr("拍照作战模式", "Combat Pause Mode"),
                tr("进入任意 VR 训练关即进入所选拍照作战关卡（v2.3 / v3.1）", "Entering any VR training quest launches the selected Combat Pause stage"),
                settings.server_training_draft == .combat_pause,
                max_w,
                blocked,
                busy_reason,
            )) {
                if (settings.server_training_draft != .combat_pause) {
                    settings.server_training_draft = .{ .combat_pause = .{ .revision = .v3_1, .stage_index = 1 } };
                }
            }

            gui.pyrois_gui_v9_vgap(14);
            switch (settings.server_training_draft) {
                .none => {
                    const info_open = gui.pyrois_gui_v9_begin_hairline_card("vr_default_info", false, 18, 14, max_w, 0);
                    defer gui.pyrois_gui_v9_end_hairline_card();
                    if (info_open) {
                        gui.pyrois_gui_v9_heading_label(tr("当前行为说明", "Current Behavior"));
                        gui.pyrois_gui_v9_vgap(2);
                        gui.pyrois_gui_v9_muted_text(tr("• 游戏内进入实战模拟室 / VR 自由训练将按原生 120 关配置加载。", "• VR Free Training loads its original 120-stage native mapping."));
                        gui.pyrois_gui_v9_muted_text(tr("• 如需自由定格拍照与多镜头预览，请切换上方「拍照作战模式」并选择对应版本与关卡。", "• Switch to Combat Pause Mode above to launch photo-mode combat stages (v2.3 / v3.1)."));
                        gui.pyrois_gui_v9_muted_text(tr("• 练习房木桩覆写请前往左侧「Boss 练习」子页配置。", "• Use the Boss Practice subpage on the left to override the training dummy."));
                    }
                },
                .combat_pause => |*cp| {
                    const card_open = gui.pyrois_gui_v9_begin_hairline_card("vr_cp_card", false, 18, 16, max_w, 0);
                    defer gui.pyrois_gui_v9_end_hairline_card();
                    if (card_open) {
                        const inner_w = @max(gui.pyrois_gui_v9_px(240), gui.pyrois_gui_v9_avail_width());
                        gui.pyrois_gui_v9_section_label(tr("拍照作战版本与关卡", "Revision & Stage"));
                        gui.pyrois_gui_v9_same_line_gap(14);
                        const rev_labels = [_][*:0]const u8{ "v2.3", "v3.1" };
                        var rev_idx: c_int = if (cp.revision == .v2_3) 0 else 1;
                        if (gui.pyrois_gui_v9_segmented("combat_vr_rev", &rev_labels, 2, &rev_idx, 30, 0, blocked, busy_reason)) {
                            cp.revision = if (rev_idx == 0) .v2_3 else .v3_1;
                        }
                        gui.pyrois_gui_v9_vgap(12);
                        const two_col = inner_w >= gui.pyrois_gui_v9_px(480);
                        const gap_px = gui.pyrois_gui_v9_px(10);
                        const cell_w = if (two_col) (inner_w - gap_px) / 2.0 else inner_w;
                        for (1..7) |idx| {
                            if (two_col) {
                                if ((idx - 1) % 2 != 0) {
                                    gui.pyrois_gui_v9_same_line_gap(10);
                                } else if (idx > 1) {
                                    gui.pyrois_gui_v9_vgap(8);
                                }
                            } else if (idx > 1) {
                                gui.pyrois_gui_v9_vgap(6);
                            }
                            const stage_idx: u8 = @intCast(idx);
                            const maybe_stage = game.Training.combatPauseStage(cp.revision, stage_idx);
                            const stage_name = if (maybe_stage) |s| (if (i18n.current == .en) s.name_en else s.name_zh) else "Unknown";
                            var id_buf: [24]u8 = undefined;
                            var title_buf: [192]u8 = undefined;
                            const card_id = i18n.bufPrintTruncateZ(&id_buf, "vr_stage_{d}", .{stage_idx});
                            const card_title = i18n.bufPrintTruncateZ(&title_buf, "{d} · {s}", .{ stage_idx, stage_name });
                            if (gui.pyrois_gui_v9_selectable_card(card_id, card_title, null, cp.stage_index == stage_idx, cell_w, blocked, busy_reason)) {
                                cp.stage_index = stage_idx;
                            }
                        }
                    }
                },
            }
        }
    }

    {
        const footer_open = gui.pyrois_gui_v9_begin_sticky_footer("combat_vr_footer", 56.0);
        defer gui.pyrois_gui_v9_end_sticky_footer();
        if (footer_open) {
            const hint = if (snapshot.state == .running)
                tr("运行中支持热切换，无需重启服务", "Hot-swappable while running; no restart needed")
            else
                tr("停服修改将保存至配置，下次启动服务生效", "Saved to config; applies on next server start");
            gui.pyrois_gui_v9_muted_text_vc(hint, 34);

            const revert_lbl = tr("还原", "Revert");
            const apply_lbl = tr("应用训练覆写", "Apply override");
            const gap_px = gui.pyrois_gui_v9_px(8);
            const total_w = gui.pyrois_gui_v9_measure_button_w(revert_lbl, 74, 34) + gap_px + gui.pyrois_gui_v9_measure_button_w(apply_lbl, 124, 34);
            gui.pyrois_gui_same_line();
            gui.pyrois_gui_v9_align_right_px(total_w, 34);

            const disable_reason: ?[*:0]const u8 = if (blocked)
                tr("后台操作进行中", "Background operation in progress")
            else if (unchanged)
                tr("当前与已生效设置一致", "Matches active setting")
            else if (pending)
                tr("正在提交上一项训练覆写", "Previous override is pending")
            else if (snapshot.state == .running and snapshot.admin_pending)
                tr("后台管理操作正在处理", "Another management operation is pending")
            else if (snapshot.state != .running and !stopped)
                tr("请等待服务状态稳定后再应用", "Wait for service transition to finish")
            else
                null;

            if (gui.pyrois_gui_v9_button("vr_revert", revert_lbl, if (unchanged or blocked) .disabled else .secondary, 74, 34, if (unchanged) tr("当前与已生效设置一致", "No pending changes") else null)) {
                settings.server_training_draft = settings.server_training_saved;
            }
            gui.pyrois_gui_v9_same_line_gap(8);
            if (gui.pyrois_gui_v9_button("vr_apply", apply_lbl, if (can_apply) .primary else .disabled, 124, 34, disable_reason)) {
                settings.applyTrainingOverride(host, snapshot);
            }
        }
    }
}

// -----------------------------------------------------------------------------
// 2. Boss Practice Override
// -----------------------------------------------------------------------------

fn drawBossPractice(self: *Combat, host: *core.Host, snapshot: core.Snapshot, blocked: bool) void {
    self.ensureBossCatalog(host);
    const catalog = Names.activeCatalog();
    const running = snapshot.state == .running;
    if (running and self.boss_catalog_loaded and !self.boss_synced_override) {
        self.boss_practice.syncFromServerOverride(snapshot.practice_override);
        self.boss_synced_override = true;
    }

    const can_reset = running and snapshot.practice_override != .none and !blocked and !snapshot.admin_pending and !self.busy();
    const reset_reason: ?[*:0]const u8 = if (!running)
        tr("请先启动服务器", "Start the server first")
    else if (snapshot.practice_override == .none)
        tr("当前已是默认木桩", "Already using default dummy")
    else if (blocked or snapshot.admin_pending or self.busy())
        tr("后台操作进行中", "Operation in progress")
    else
        null;

    if (gui.pyrois_gui_v9_begin_topbar("combat_boss_topbar", Subpage.boss_practice.label())) {
        const rst_lbl = tr("恢复默认木桩", "Reset dummy");
        gui.pyrois_gui_v9_align_right_px(gui.pyrois_gui_v9_measure_button_w(rst_lbl, 108, 30), 30);
        if (gui.pyrois_gui_v9_button("boss_reset_dummy", rst_lbl, if (can_reset) .danger_ghost else .disabled, 108, 30, reset_reason)) {
            if (host.submitPracticeOverride(BossPracticeState.buildDisablePayload())) |tok| {
                self.pending_practice_token = tok;
            } else |err| {
                var ebuf_zh: [160]u8 = undefined;
                var ebuf_en: [160]u8 = undefined;
                self.setFeedback(false, i18n.bufPrintTruncateZ(&ebuf_zh, "恢复默认木桩失败：{t}", .{err}), i18n.bufPrintTruncateZ(&ebuf_en, "Failed to reset practice dummy: {t}", .{err}));
            }
        }
    }
    gui.pyrois_gui_v9_end_topbar();

    {
        const host_open = gui.pyrois_gui_v9_begin_split_host("combat_boss_body", 56.0);
        defer gui.pyrois_gui_v9_end_split_host();
        if (host_open) {
            const locale = Names.currentLocale();

            // Left full-bleed Boss catalog & filter column (canvas surface decoupled from sidebar)
            const left_open = gui.pyrois_gui_v9_begin_split_pane("boss_list_pane", gui.pyrois_gui_v9_px(296), false, true);
            if (left_open) {
                const row_w = @max(gui.pyrois_gui_v9_px(140), gui.pyrois_gui_v9_avail_width());
                if (catalog == null or !self.boss_catalog_loaded) {
                    gui.pyrois_gui_v9_muted_text(tr("正在等待资源目录加载…", "Waiting for template catalog..."));
                } else {
                    const cat = catalog.?;
                    const grp_labels = [_][*:0]const u8{
                        tr("全部", "All"),
                        tr("试炼", "Trial"),
                        tr("绝境", "Extreme"),
                    };
                    var grp_idx: c_int = switch (self.boss_practice.group_filter) {
                        .all => 0,
                        .trial => 1,
                        .extreme => 2,
                    };
                    if (gui.pyrois_gui_v9_segmented("boss_group_filter", &grp_labels, 3, &grp_idx, 32, row_w, false, null)) {
                        const next_filter: BossPracticeState.GroupFilter = switch (grp_idx) {
                            1 => .trial,
                            2 => .extreme,
                            else => .all,
                        };
                        self.boss_practice.setGroupFilter(cat, next_filter);
                    }
                    gui.pyrois_gui_v9_vgap(8);
                    const prev_hash = std.hash.Wyhash.hash(0, self.boss_practice.searchSlice());
                    _ = gui.pyrois_gui_v9_inline_input_text(
                        "##boss_search_input",
                        tr("搜索 Boss 名称、期号或层数…", "Search Boss, zone, or stage..."),
                        &self.boss_practice.search,
                        self.boss_practice.search.len + 1,
                        row_w,
                        34,
                        false,
                    );
                    if (std.hash.Wyhash.hash(0, self.boss_practice.searchSlice()) != prev_hash) {
                        self.boss_practice.refreshFilter(cat);
                    }
                    gui.pyrois_gui_v9_vgap(10);

                    const filtered = self.boss_practice.filteredIndices();
                    if (filtered.len == 0) {
                        gui.pyrois_gui_v9_muted_text(tr("没有匹配的 Boss 关卡。", "No matching Boss stages."));
                    } else {
                        for (filtered) |st_idx| {
                            const st = self.boss_practice.stages[st_idx];
                            var name_buf: [160]u8 = undefined;
                            var sub_buf: [96]u8 = undefined;
                            var id_buf: [32]u8 = undefined;
                            const name_z = st.resolveName(cat, locale, &name_buf);
                            const kind_lbl = if (st.isTrial()) tr("危局试炼", "Trial") else tr("危局绝境", "Extreme");
                            const sub_z = i18n.bufPrintTruncateZ(&sub_buf, "{s} · #{d} · L{d}", .{ kind_lbl, st.display_zone_id, st.layer_index });
                            const is_sel = (self.boss_practice.selected_stage == st_idx);
                            if (gui.pyrois_gui_v9_selectable_card(i18n.bufPrintTruncateZ(&id_buf, "boss_st_{d}", .{st_idx}), name_z, sub_z, is_sel, row_w, false, null)) {
                                self.boss_practice.selectStageIndex(st_idx) catch {};
                            }
                            gui.pyrois_gui_v9_vgap(6);
                        }
                    }
                }
            }
            gui.pyrois_gui_v9_end_split_pane();

            gui.pyrois_gui_v9_same_line_gap(0);

            // Right detail & room buff inspector
            const right_open = gui.pyrois_gui_v9_begin_split_pane("boss_detail_pane", 0, false, false);
            if (right_open) {
                const max_w = gui.pyrois_gui_v9_readable_width(gui.pyrois_gui_v9_avail_width(), 820.0);
                if (!running) {
                    const open_warn = gui.pyrois_gui_v9_begin_alert_well("boss_stopped_warn", .warn);
                    defer gui.pyrois_gui_v9_end_alert_well();
                    if (open_warn) {
                        gui.pyrois_gui_text(tr("请先启动服务器以启用 Boss 练习覆写。", "Start the server to enable Boss practice overrides."));
                    }
                    gui.pyrois_gui_v9_vgap(10);
                }

                if (catalog == null or !self.boss_catalog_loaded) {
                    gui.pyrois_gui_v9_muted_text(tr("正在等待资源目录加载（启动服务或确认 assets 目录就绪后可用）。", "Waiting for template catalog to load."));
                } else {
                    const cat = catalog.?;

                    // Recent 5 quick capsules
                    const recents = self.boss_practice.recent.slice();
                    if (recents.len > 0) {
                        const rec_card = gui.pyrois_gui_v9_begin_hairline_card("boss_rec_card", false, 16, 12, max_w, 0);
                        defer gui.pyrois_gui_v9_end_hairline_card();
                        if (rec_card) {
                            gui.pyrois_gui_v9_heading_label(tr("最近常用", "Recent"));
                            gui.pyrois_gui_v9_vgap(6);
                            for (recents, 0..) |rec, r_idx| {
                                if (r_idx > 0) gui.pyrois_gui_v9_same_line_gap(6);
                                var name_buf: [160]u8 = undefined;
                                var id_buf: [24]u8 = undefined;
                                const label: [:0]const u8 = if (self.boss_practice.findStageIndex(rec.zone_id, rec.layer_index)) |st_idx|
                                    self.boss_practice.stages[st_idx].resolveName(cat, locale, &name_buf)
                                else
                                    i18n.bufPrintTruncateZ(&name_buf, "{d}-L{d}", .{ rec.zone_id, rec.layer_index });
                                const is_sel = if (self.boss_practice.selectedStage()) |sel|
                                    sel.zone_id == rec.zone_id and sel.layer_index == rec.layer_index and self.boss_practice.selected_buff_id == rec.layer_item_id
                                else
                                    false;
                                if (gui.pyrois_gui_v9_button(i18n.bufPrintTruncateZ(&id_buf, "boss_rec_{d}", .{r_idx}), label, if (is_sel) .selected else .subtle, 0, 30, null)) {
                                    self.boss_practice.applyRecent(r_idx) catch {};
                                }
                            }
                        }
                        gui.pyrois_gui_v9_vgap(12);
                    }

                    if (self.boss_practice.selectedStage()) |st| {
                        var name_buf: [160]u8 = undefined;
                        var badge_buf: [96]u8 = undefined;
                        const name_z = st.resolveName(cat, locale, &name_buf);
                        const kind_lbl = if (st.isTrial()) tr("危局试炼", "Trial") else tr("危局绝境", "Extreme");
                        const badge_z = i18n.bufPrintTruncateZ(&badge_buf, "{s} · #{d} · L{d}", .{ kind_lbl, st.display_zone_id, st.layer_index });

                        gui.pyrois_gui_v9_title_text(name_z);
                        gui.pyrois_gui_v9_same_line_gap(12);
                        _ = gui.pyrois_gui_v9_badge_vc(badge_z, .muted, 28);
                        gui.pyrois_gui_v9_vgap(6);
                        gui.pyrois_gui_v9_muted_text(tr("应用后进入游戏内练习房（木桩）将直接加载所选 Boss 与房间词条。", "Once applied, entering the in-game practice dummy room loads the chosen Boss and room buff."));

                        gui.pyrois_gui_v9_vgap(12);
                        const buff_card = gui.pyrois_gui_v9_begin_hairline_card("boss_buff_card", false, 16, 14, max_w, 0);
                        defer gui.pyrois_gui_v9_end_hairline_card();
                        if (buff_card) {
                            const inner_w = @max(gui.pyrois_gui_v9_px(180), gui.pyrois_gui_v9_avail_width());
                            gui.pyrois_gui_v9_section_label(tr("房间词条", "Room Buff"));
                            gui.pyrois_gui_v9_vgap(8);

                            var none_buf: [64]u8 = undefined;
                            const none_lbl = BossPracticeState.resolveBuffTitle(cat, 0, locale, &none_buf);
                            if (gui.pyrois_gui_v9_selectable_card("boss_buff_none", none_lbl, null, self.boss_practice.selected_buff_id == 0, inner_w, false, null)) {
                                self.boss_practice.selectBuff(0) catch {};
                            }
                            const buffs = self.boss_practice.availableBuffs();
                            for (buffs) |buff_id| {
                                gui.pyrois_gui_v9_vgap(6);
                                var b_buf: [192]u8 = undefined;
                                var bid_buf: [24]u8 = undefined;
                                const b_lbl = BossPracticeState.resolveBuffTitle(cat, buff_id, locale, &b_buf);
                                if (gui.pyrois_gui_v9_selectable_card(i18n.bufPrintTruncateZ(&bid_buf, "boss_buff_{d}", .{buff_id}), b_lbl, null, self.boss_practice.selected_buff_id == buff_id, inner_w, false, null)) {
                                    self.boss_practice.selectBuff(buff_id) catch {};
                                }
                            }
                        }
                    } else {
                        const empty_card = gui.pyrois_gui_v9_begin_soft_well("boss_empty_detail", 16, 16, 0);
                        defer gui.pyrois_gui_v9_end_soft_well();
                        if (empty_card) {
                            gui.pyrois_gui_v9_muted_text(tr("请在左侧选择一个 Boss 关卡，然后配置房间词条并点击右下角应用。", "Select a Boss stage on the left to configure its room buff and apply."));
                        }
                    }
                }
            }
            gui.pyrois_gui_v9_end_split_pane();
        }
    }

    {
        const footer_open = gui.pyrois_gui_v9_begin_sticky_footer("combat_boss_footer", 56.0);
        defer gui.pyrois_gui_v9_end_sticky_footer();
        if (footer_open) {
            var sum_buf: [220]u8 = undefined;
            if (catalog) |cat| {
                if (self.boss_practice.selectedStage()) |st| {
                    var nbuf: [120]u8 = undefined;
                    var bbuf: [96]u8 = undefined;
                    const nm = st.resolveName(cat, Names.currentLocale(), &nbuf);
                    const bm = BossPracticeState.resolveBuffTitle(cat, self.boss_practice.selected_buff_id, Names.currentLocale(), &bbuf);
                    gui.pyrois_gui_v9_muted_text_vc(i18n.bufPrintTruncateZ(&sum_buf, "{s} · L{d} · {s}", .{ nm, st.layer_index, bm }), 34);
                } else {
                    gui.pyrois_gui_v9_muted_text_vc(tr("请选择 Boss 关卡", "Select a Boss stage"), 34);
                }
            } else {
                gui.pyrois_gui_v9_muted_text_vc(tr("未加载模板目录", "Catalog not loaded"), 34);
            }

            const has_sel = self.boss_practice.selectedStage() != null;
            const dirty = self.boss_practice.isDirtyAgainst(snapshot.practice_override);
            const can_apply = running and has_sel and dirty and !blocked and !snapshot.admin_pending and !self.busy();
            const apply_reason: ?[*:0]const u8 = if (!running)
                tr("请先启动服务器", "Start the server first")
            else if (!has_sel)
                tr("请先选择一个 Boss 关卡", "Select a Boss stage first")
            else if (!dirty)
                tr("当前已应用该设置", "Already active")
            else if (blocked or snapshot.admin_pending or self.busy())
                tr("后台操作进行中", "Operation in progress")
            else
                null;

            const apply_lbl = tr("应用 Boss 练习", "Apply Boss practice");
            gui.pyrois_gui_same_line();
            gui.pyrois_gui_v9_align_right_px(gui.pyrois_gui_v9_measure_button_w(apply_lbl, 132, 34), 34);
            if (gui.pyrois_gui_v9_button("boss_apply", apply_lbl, if (can_apply) .primary else .disabled, 132, 34, apply_reason)) {
                if (self.boss_practice.buildApplyPayload()) |payload| {
                    if (host.submitPracticeOverride(payload)) |tok| {
                        self.pending_practice_token = tok;
                    } else |err| {
                        var ebuf_zh: [160]u8 = undefined;
                        var ebuf_en: [160]u8 = undefined;
                        self.setFeedback(false, i18n.bufPrintTruncateZ(&ebuf_zh, "提交 Boss 练习失败：{t}", .{err}), i18n.bufPrintTruncateZ(&ebuf_en, "Failed to submit Boss practice: {t}", .{err}));
                    }
                } else |_| {}
            }
        }
    }
}

// -----------------------------------------------------------------------------
// 3. Damage Stats (Battle History)
// -----------------------------------------------------------------------------

fn battleSummaryModeLabel(summary: *const BattleStatsState.BattleSummary) [:0]const u8 {
    if (summary.from_wood_dummy) return tr("Boss 练习", "Boss Practice");
    if (summary.zone_id >= 620_000 and summary.zone_id < 690_000) return tr("式舆防卫战", "Shiyu Defense");
    return switch (summary.mode) {
        .hadal => tr("危局强袭战", "Deadly Assault"),
        .boss_battle => tr("Boss 战", "Boss Battle"),
        .double_elite => tr("双精英", "Double Elite"),
        .training => tr("VR 训练", "VR Training"),
        .unknown => tr("战斗", "Battle"),
    };
}

fn formatSkillFallbackLocalized(buf: []u8, skill_id: u32, skill_type: u32, english: bool) [:0]const u8 {
    if (english) {
        var raw_buf: [128]u8 = undefined;
        const raw = core.BattleHistory.formatSkillFallback(&raw_buf, skill_id, skill_type);
        return i18n.bufPrintTruncateZ(buf, "{s}", .{raw});
    }
    const kind: [:0]const u8 = switch (skill_type) {
        1 => "普通攻击",
        2 => "闪避",
        3 => "支援技",
        4 => "特殊技",
        5 => "强化特殊技 / 终结技",
        6 => "连携技",
        7 => "核心技",
        else => if (skill_id == 0) "其他 / 被动" else "技能",
    };
    if (skill_id == 0) return kind;
    return i18n.bufPrintTruncateZ(buf, "{s} #{d}", .{ kind, skill_id });
}

fn drawBattleStats(self: *Combat, host: *core.Host, snapshot: core.Snapshot, blocked: bool) void {
    const running = snapshot.state == .running;
    const pre = self.battle_stats.exportPreState();
    const real_records = self.battle_stats.recordSlice();
    const sample_records = BattleStatsState.sampleRecords();
    const using_sample = real_records.len == 0 and self.dps_show_sample;
    const records: []const BattleStatsState.BattleRecord = if (using_sample) &sample_records else real_records;
    if (using_sample and self.dps_sample_idx >= records.len) self.dps_sample_idx = 0;
    const active_summary: ?*const BattleStatsState.BattleSummary = if (using_sample)
        &records[self.dps_sample_idx].summary
    else
        self.battle_stats.selectedSummary();
    if (using_sample) {
        const mlen = active_summary.?.memberSlice().len;
        if (self.dps_sample_member_idx >= mlen) self.dps_sample_member_idx = 0;
    }
    const locale = Names.currentLocale();
    const english = i18n.current == .en;

    if (gui.pyrois_gui_v9_begin_topbar("combat_dps_topbar", Subpage.battle_stats.label())) {
        // Inline battle slot selector (same window scope for OpenPopup + BeginPopup)
        var preview_buf: [128]u8 = undefined;
        const preview: [:0]const u8 = if (active_summary) |sel| blk: {
            var dbuf: [40]u8 = undefined;
            const dmg_str = i18n.formatDamageCompact(&dbuf, sel.total_damage);
            break :blk i18n.bufPrintTruncateZ(&preview_buf, "#{d} · {s} · {s}", .{ sel.seq, battleSummaryModeLabel(sel), dmg_str });
        } else tr("暂无战斗记录", "No battles yet");

        const combo_w = gui.pyrois_gui_v9_px(216);
        if (gui.pyrois_gui_v9_combo_trigger("battle_slot_combo", preview, combo_w, 30, records.len == 0, tr("尚无战斗结算记录", "No battle records yet"))) {
            gui.pyrois_gui_open_popup("battle_slot_popup");
        }
        if (gui.pyrois_gui_v9_begin_combo_popup("battle_slot_popup", combo_w, 280)) {
            defer gui.pyrois_gui_v9_end_combo_popup();
            for (records, 0..) |*rec, i| {
                var item_buf: [160]u8 = undefined;
                var dbuf: [40]u8 = undefined;
                const dmg_str = i18n.formatDamageCompact(&dbuf, rec.summary.total_damage);
                const item_lbl = i18n.bufPrintTruncateZ(&item_buf, "#{d} · {s} · {s}###bslot_{d}", .{ rec.summary.seq, battleSummaryModeLabel(&rec.summary), dmg_str, i });
                const is_sel = if (using_sample) (self.dps_sample_idx == i) else (self.battle_stats.selected_battle_index == i);
                if (gui.pyrois_gui_selectable(item_lbl, is_sel)) {
                    if (using_sample) {
                        self.dps_sample_idx = i;
                        self.dps_sample_member_idx = 0;
                    } else {
                        self.battle_stats.selectBattleIndex(i) catch {};
                    }
                }
            }
        }
        if (using_sample) {
            gui.pyrois_gui_v9_same_line_gap(8);
            _ = gui.pyrois_gui_v9_badge_vc(tr("示例预览", "Sample"), .focus, 30);
        }

        const hide_lbl = tr("隐藏示例", "Hide sample");
        const copy_lbl = tr("复制报告", "Copy");
        const exp_lbl = tr("导出战报", "Export");
        const save_lbl = tr("存为配装方案", "Save loadout");
        const gap_px = gui.pyrois_gui_v9_px(8);
        const total_w =
            (if (using_sample) gui.pyrois_gui_v9_measure_button_w(hide_lbl, 76, 30) + gap_px else 0) +
            gui.pyrois_gui_v9_measure_button_w(copy_lbl, 72, 30) + gap_px +
            gui.pyrois_gui_v9_measure_button_w(exp_lbl, 76, 30) + gap_px +
            gui.pyrois_gui_v9_measure_button_w(save_lbl, 108, 30);
        gui.pyrois_gui_v9_align_right_px(total_w, 30);

        if (using_sample) {
            if (gui.pyrois_gui_v9_button("dps_hide_sample", hide_lbl, .subtle, 76, 30, null)) {
                self.dps_show_sample = false;
            }
            gui.pyrois_gui_v9_same_line_gap(8);
        }

        const no_battle_reason: ?[*:0]const u8 = if (active_summary == null) tr("尚无战斗记录", "No battle selected") else null;
        if (gui.pyrois_gui_v9_button("dps_copy", copy_lbl, if (active_summary == null) .disabled else .subtle, 72, 30, no_battle_reason)) {
            if (active_summary) |sel| self.copyBattleSummary(host.allocator, sel);
        }
        gui.pyrois_gui_v9_same_line_gap(8);
        const sample_readonly_reason = tr("示例数据仅供界面预览；完成真实战斗后可导出与保存", "Sample preview is read-only; complete a real battle to export or save");
        const exp_disabled = using_sample or !pre.can_export_report or blocked;
        if (gui.pyrois_gui_v9_button("dps_export", exp_lbl, if (exp_disabled) .disabled else .secondary, 76, 30, if (using_sample) sample_readonly_reason else if (blocked) tr("后台操作进行中", "Operation in progress") else no_battle_reason)) {
            self.exportBattleReport(host);
        }
        gui.pyrois_gui_v9_same_line_gap(8);
        const save_disabled = using_sample or !pre.can_save_loadout or blocked;
        const save_reason: ?[*:0]const u8 = if (using_sample)
            sample_readonly_reason
        else if (blocked)
            tr("后台操作进行中", "Operation in progress")
        else if (active_summary == null)
            tr("尚无战斗记录", "No battle selected")
        else if (!pre.can_save_loadout)
            tr("本场未捕获角色配装快照", "No loadout snapshot captured")
        else
            null;
        if (gui.pyrois_gui_v9_button("dps_save_loadout", save_lbl, if (save_disabled) .disabled else .primary, 108, 30, save_reason)) {
            self.save_battle_modal_requested = true;
        }
    }
    gui.pyrois_gui_v9_end_topbar();

    {
        const body_open = gui.pyrois_gui_v9_begin_body("combat_dps_body", 0, true);
        defer gui.pyrois_gui_v9_end_body();
        if (body_open) {
            const avail_w = gui.pyrois_gui_v9_avail_width();
            const summary = active_summary orelse {
                const empty_card = gui.pyrois_gui_v9_begin_hairline_card("dps_empty_card", false, 20, 18, avail_w, 0);
                defer gui.pyrois_gui_v9_end_hairline_card();
                if (empty_card) {
                    gui.pyrois_gui_v9_section_label(tr("等待战斗数据", "Waiting for Battle Data"));
                    gui.pyrois_gui_v9_vgap(8);
                    if (!running) {
                        gui.pyrois_gui_v9_muted_text(tr("服务器未启动；启动服务并在游戏内完成任意战斗结算后，伤害明细与队伍配装快照会自动出现在此处。", "Start the server and complete a battle to inspect damage breakdown and team gear snapshots."));
                    } else {
                        gui.pyrois_gui_v9_muted_text(tr("暂无战斗记录；在游戏内完成任意关卡、危局、式舆或 Boss 练习房结算后自动采集（最多保留最近 16 场）。", "No battles recorded yet. Complete any stage, Deadly Assault, Shiyu Defense, or Boss practice session to inspect stats (last 16 kept)."));
                    }
                    gui.pyrois_gui_v9_vgap(10);
                    if (gui.pyrois_gui_v9_button("dps_show_sample_btn", tr("查看示例预览", "Show sample preview"), .secondary, 120, 32, null)) {
                        self.dps_show_sample = true;
                    }
                }
                return;
            };

            const kpi_gap = gui.pyrois_gui_v9_px(12);
            const card_w = @max(gui.pyrois_gui_v9_px(140), (avail_w - kpi_gap * 2) / 3.0);
            const split = BattleStatsState.teamDamageSplit(summary);

            var dmg_buf: [40]u8 = undefined;
            var dmg_full: [40]u8 = undefined;
            var dps_buf: [40]u8 = undefined;
            var dps_full: [40]u8 = undefined;
            var dur_buf: [40]u8 = undefined;
            const dmg_str = i18n.formatDamageCompact(&dmg_buf, summary.total_damage);
            const dmg_tip = i18n.bufPrintTruncateZ(&dmg_full, "{d}", .{summary.total_damage});
            const dps_str = i18n.formatDamageCompact(&dps_buf, summary.total_dps);
            const dps_tip = i18n.bufPrintTruncateZ(&dps_full, "{d}", .{summary.total_dps});
            const secs = summary.duration_ms / 1000;
            const ms = summary.duration_ms % 1000;
            const dur_str = i18n.bufPrintTruncateZ(&dur_buf, "{d}.{d:0>3}s", .{ secs, ms });

            {
                const c1 = gui.pyrois_gui_v9_begin_hairline_card("dps_kpi_1", false, 16, 10, card_w, 0);
                defer gui.pyrois_gui_v9_end_hairline_card();
                if (c1) gui.pyrois_gui_v9_hero_metric(tr("总伤害", "Total DMG"), dmg_str, dmg_tip, gui.pyrois_gui_v9_avail_width());
            }
            gui.pyrois_gui_v9_same_line_gap(12);
            {
                const c2 = gui.pyrois_gui_v9_begin_hairline_card("dps_kpi_2", false, 16, 10, card_w, 0);
                defer gui.pyrois_gui_v9_end_hairline_card();
                if (c2) gui.pyrois_gui_v9_hero_metric(tr("全队 DPS", "Team DPS"), dps_str, dps_tip, gui.pyrois_gui_v9_avail_width());
            }
            gui.pyrois_gui_v9_same_line_gap(12);
            {
                const c3 = gui.pyrois_gui_v9_begin_hairline_card("dps_kpi_3", false, 16, 10, card_w, 0);
                defer gui.pyrois_gui_v9_end_hairline_card();
                if (c3) gui.pyrois_gui_v9_hero_metric(tr("战斗时长", "Duration"), dur_str, null, gui.pyrois_gui_v9_avail_width());
            }

            if (BattleStatsState.hasRawDamageBreakdown(summary) and split.total_damage > 0) {
                gui.pyrois_gui_v9_vgap(8);
                var split_lbl: [128]u8 = undefined;
                const s_txt = i18n.formatTruncate(&split_lbl, "直伤 {d}.{d}%  /  异常与紊乱 {d}.{d}%", "Direct {d}.{d}%  /  Anomaly & Disorder {d}.{d}%", .{
                    split.direct_pct_x10 / 10,
                    split.direct_pct_x10 % 10,
                    split.anomaly_pct_x10 / 10,
                    split.anomaly_pct_x10 % 10,
                });
                gui.pyrois_gui_v9_muted_text(s_txt);
                gui.pyrois_gui_v9_vgap(4);
                const direct_ratio: f32 = @as(f32, @floatFromInt(split.direct_pct_x10)) / 1000.0;
                gui.pyrois_gui_v9_dual_bar("battle_team_split", direct_ratio, avail_w, 10.0);
            }

            gui.pyrois_gui_v9_vgap(8);
            gui.pyrois_gui_v9_hairline(false);
            gui.pyrois_gui_v9_vgap(2);

            // Member breakdown table
            const titles = [_][*:0]const u8{
                tr("成员", "Member"),
                tr("总伤害", "Total DMG"),
                tr("DPS", "DPS"),
                tr("占比", "Share"),
                tr("直伤 / 异常", "Direct / Anom"),
            };
            const fracs = [_]f32{ 0.30, 0.22, 0.18, 0.12, 0.18 };
            const rights = [_]bool{ false, true, true, true, true };
            gui.pyrois_gui_v9_table_header(&titles, &fracs, &rights, 5, avail_w);

            var mb_buf: [BattleStatsState.BattleSummary.max_members]BattleStatsState.MemberBreakdown = undefined;
            const breakdowns = BattleStatsState.memberBreakdowns(summary, &mb_buf);
            for (breakdowns, 0..) |mb, i| {
                var id_buf: [24]u8 = undefined;
                var name_buf: [64]u8 = undefined;
                var m_dmg_buf: [32]u8 = undefined;
                var m_dps_buf: [32]u8 = undefined;
                var m_pct_buf: [24]u8 = undefined;
                var m_spl_buf: [48]u8 = undefined;

                const member_name: [:0]const u8 = if (mb.is_buddy)
                    (Names.lookupLocale(.buddy, mb.id, locale) orelse i18n.bufPrintTruncateZ(&name_buf, "#{d}", .{mb.id}))
                else
                    (Names.lookupLocale(.avatar, mb.id, locale) orelse i18n.bufPrintTruncateZ(&name_buf, "#{d}", .{mb.id}));
                const m_dmg = i18n.formatDamageCompact(&m_dmg_buf, mb.damage);
                const m_dps = i18n.formatDamageCompact(&m_dps_buf, mb.dps);
                const m_pct = i18n.bufPrintTruncateZ(&m_pct_buf, "{d}.{d}%", .{ mb.share_pct_x10 / 10, mb.share_pct_x10 % 10 });
                const m_spl = if (mb.is_buddy or mb.damage == 0)
                    "-"
                else
                    i18n.bufPrintTruncateZ(&m_spl_buf, "{d}.{d}% / {d}.{d}%", .{
                        mb.split.direct_pct_x10 / 10,
                        mb.split.direct_pct_x10 % 10,
                        mb.split.anomaly_pct_x10 / 10,
                        mb.split.anomaly_pct_x10 % 10,
                    });
                const cells = [_][*:0]const u8{ member_name, m_dmg, m_dps, m_pct, m_spl };
                const is_sel = if (using_sample) (self.dps_sample_member_idx == i) else (self.battle_stats.selected_member_index == i);
                if (gui.pyrois_gui_v9_table_row(i18n.bufPrintTruncateZ(&id_buf, "bs_mem_{d}", .{i}), avail_w, 38.0, &fracs, &rights, &cells, 5, is_sel, true)) {
                    if (using_sample) {
                        self.dps_sample_member_idx = i;
                    } else {
                        self.battle_stats.selectMemberIndex(i) catch {};
                    }
                }
            }

            // Selected member Top 5 skills & Anomaly breakdown
            const active_member: ?*const BattleStatsState.BattleSummary.Member = if (using_sample)
                (if (self.dps_sample_member_idx < summary.memberSlice().len) &summary.members[self.dps_sample_member_idx] else null)
            else
                self.battle_stats.selectedMember();
            if (active_member) |member| {
                gui.pyrois_gui_v9_vgap(10);
                const well_open = gui.pyrois_gui_v9_begin_soft_well("dps_member_detail", 16, 12, 0);
                defer gui.pyrois_gui_v9_end_soft_well();
                if (well_open) {
                    const inner_w = gui.pyrois_gui_v9_avail_width();
                    const cat = Names.activeCatalog();

                    gui.pyrois_gui_v9_section_label(tr("技能直伤 Top 5", "Top 5 Direct Skills"));
                    gui.pyrois_gui_v9_vgap(4);
                    var sk_buf: [BattleStatsState.BattleSummary.max_top_skills]BattleStatsState.RankedSkill = undefined;
                    const ranked = BattleStatsState.rankedTopSkills(member, &sk_buf);
                    if (ranked.len == 0) {
                        gui.pyrois_gui_v9_muted_text(tr("本场未记录技能直伤明细。", "No direct skill breakdown recorded."));
                    } else {
                        const sk_fracs = [_]f32{ 0.54, 0.26, 0.20 };
                        const sk_rights = [_]bool{ false, true, true };
                        for (ranked, 0..) |sk, si| {
                            var sid_buf: [24]u8 = undefined;
                            var sname_buf: [128]u8 = undefined;
                            var sdmg_buf: [32]u8 = undefined;
                            var spct_buf: [24]u8 = undefined;
                            const sname: [:0]const u8 = if (cat) |c|
                                (if (c.resolveSkillLabel(sk.skill_id, locale)) |l| i18n.bufPrintTruncateZ(&sname_buf, "{s}", .{l}) else formatSkillFallbackLocalized(&sname_buf, sk.skill_id, sk.skill_type, english))
                            else
                                formatSkillFallbackLocalized(&sname_buf, sk.skill_id, sk.skill_type, english);
                            const sdmg = i18n.formatDamageCompact(&sdmg_buf, sk.damage);
                            const spct = i18n.bufPrintTruncateZ(&spct_buf, "{d}.{d}%", .{ sk.pct_of_member_x10 / 10, sk.pct_of_member_x10 % 10 });
                            const scells = [_][*:0]const u8{ sname, sdmg, spct };
                            _ = gui.pyrois_gui_v9_table_row(i18n.bufPrintTruncateZ(&sid_buf, "sk_r_{d}", .{si}), inner_w, 26.0, &sk_fracs, &sk_rights, &scells, 3, false, true);
                        }
                    }

                    const anomalies = member.topAnomalies();
                    if (anomalies.len > 0) {
                        gui.pyrois_gui_v9_vgap(10);
                        gui.pyrois_gui_v9_section_label(tr("异常与紊乱构成", "Anomaly & Disorder Breakdown"));
                        gui.pyrois_gui_v9_vgap(4);
                        const an_fracs = [_]f32{ 0.54, 0.20, 0.26 };
                        const an_rights = [_]bool{ false, true, true };
                        for (anomalies, 0..) |an, ai| {
                            var aid_buf: [24]u8 = undefined;
                            var an_name_buf: [64]u8 = undefined;
                            var an_cnt_buf: [24]u8 = undefined;
                            var an_dmg_buf: [32]u8 = undefined;
                            const raw_an = game.BattleSummary.formatAnomalyTypeName(&an_name_buf, an.anomaly_type, english);
                            var an_z_buf: [72]u8 = undefined;
                            const an_z = i18n.bufPrintTruncateZ(&an_z_buf, "{s}", .{raw_an});
                            const an_cnt = i18n.bufPrintTruncateZ(&an_cnt_buf, "x{d}", .{an.count});
                            const an_dmg = i18n.formatDamageCompact(&an_dmg_buf, an.damage);
                            const acells = [_][*:0]const u8{ an_z, an_cnt, an_dmg };
                            _ = gui.pyrois_gui_v9_table_row(i18n.bufPrintTruncateZ(&aid_buf, "an_r_{d}", .{ai}), inner_w, 26.0, &an_fracs, &an_rights, &acells, 3, false, true);
                        }
                    }
                }
            }
        }
    }

    // Save-as-loadout modal in v9_content scope
    self.drawSaveBattleLoadoutModal(host, snapshot);
}

fn drawSaveBattleLoadoutModal(self: *Combat, host: *core.Host, snapshot: core.Snapshot) void {
    const popup_id = tr("保存为配装方案###save_battle_loadout", "Save as Loadout###save_battle_loadout");
    if (self.save_battle_modal_requested) {
        self.save_battle_modal_requested = false;
        gui.pyrois_gui_open_popup(popup_id);
    }
    var open = true;
    if (!gui.pyrois_gui_begin_sized_popup(popup_id, 460, 0, &open)) return;
    defer gui.pyrois_gui_end_popup();

    gui.pyrois_gui_text(tr("将本场战斗抓拍的队伍配装保存为本地 .zon 方案。", "Save this battle's team gear snapshot as a local .zon preset."));
    gui.pyrois_gui_v9_vgap(6);
    _ = gui.pyrois_gui_input_text(tr("方案名称", "Preset name"), &self.battle_stats.export_name, self.battle_stats.export_name.len + 1);
    const name_ok = if (self.battle_stats.validateLoadoutExportName()) |_| true else |_| false;
    if (!name_ok) {
        gui.pyrois_gui_v9_status_dot_text(tr("请输入合法的文件名（不含路径符号或保留设备名，最多 64 字节）。", "Enter a valid filename (no path chars or reserved device names, max 64 bytes)."), .failure, false);
    }
    gui.pyrois_gui_v9_vgap(8);
    if (gui.pyrois_gui_v9_button("sbl_cancel", tr("取消", "Cancel"), .secondary, 84, 32, null)) {
        gui.pyrois_gui_close_popup();
    }
    gui.pyrois_gui_v9_same_line_gap(8);
    if (gui.pyrois_gui_v9_button("sbl_save", tr("保存方案", "Save"), if (name_ok) .primary else .disabled, 96, 32, if (!name_ok) tr("方案名称不合法", "Invalid preset name") else null)) {
        self.ensureDirs(host);
        if (self.loadouts_dir) |dir| {
            if (self.battle_stats.selectedRecord()) |rec| {
                const view_ptr: ?*const core.PlayerView = if (snapshot.state == .running and self.player_view != null) &self.player_view.? else null;
                self.loadout.saveFromBattleSnapshotWithHost(
                    host.allocator,
                    host.io,
                    dir,
                    self.battle_stats.exportNameSlice(),
                    &rec.loadout,
                    host,
                    view_ptr,
                ) catch |err| {
                    var ebuf_zh: [160]u8 = undefined;
                    var ebuf_en: [160]u8 = undefined;
                    self.setFeedback(false, i18n.bufPrintTruncateZ(&ebuf_zh, "保存配装方案失败：{t}", .{err}), i18n.bufPrintTruncateZ(&ebuf_en, "Failed to save loadout: {t}", .{err}));
                    return;
                };
                self.library_loaded = true;
                self.setFeedback(true, "已保存为配装方案。", "Saved as loadout preset.");
                gui.pyrois_gui_close_popup();
            }
        }
    }
}

fn copyBattleSummary(self: *Combat, allocator: std.mem.Allocator, summary: *const BattleStatsState.BattleSummary) void {
    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();
    BattleStatsState.formatSummaryReport(&out.writer, summary, Names.activeCatalog(), Names.currentLocale()) catch |err| {
        var ebuf_zh: [128]u8 = undefined;
        var ebuf_en: [128]u8 = undefined;
        self.setFeedback(false, i18n.bufPrintTruncateZ(&ebuf_zh, "复制战报失败：{t}", .{err}), i18n.bufPrintTruncateZ(&ebuf_en, "Failed to format report: {t}", .{err}));
        return;
    };
    out.writer.writeByte(0) catch return;
    const written = out.written();
    gui.pyrois_gui_set_clipboard_text(@ptrCast(written[0 .. written.len - 1 :0].ptr));
    self.setFeedback(true, "已复制战报到剪贴板。", "Copied battle report to clipboard.");
}

const CatalogLookup = struct {
    locale: game.Assets.Locale,

    fn lookup(cl: *CatalogLookup) core.BattleHistory.NameLookup {
        return .{
            .context = @ptrCast(cl),
            .avatar_name = avatarNameCb,
            .skill_name = skillNameCb,
        };
    }

    fn avatarNameCb(ctx: *anyopaque, avatar_id: u32, buf: []u8) ?[]const u8 {
        const cl: *const CatalogLookup = @ptrCast(@alignCast(ctx));
        const name = Names.lookupLocale(.avatar, avatar_id, cl.locale) orelse return null;
        return core.BattleHistory.copyTruncated(buf, name);
    }

    fn skillNameCb(ctx: *anyopaque, skill_id: u32, skill_type: u32, buf: []u8) []const u8 {
        const cl: *const CatalogLookup = @ptrCast(@alignCast(ctx));
        if (Names.activeCatalog()) |cat| {
            if (cat.resolveSkillLabel(skill_id, cl.locale)) |lbl| {
                if (lbl.len != 0) return core.BattleHistory.copyTruncated(buf, lbl);
            }
        }
        return core.BattleHistory.resolveSkillName(null, cl.locale, skill_id, skill_type, buf);
    }
};

fn exportBattleReport(self: *Combat, host: *core.Host) void {
    const rec = self.battle_stats.selectedRecord() orelse return;
    self.ensureDirs(host);
    const dir = self.reports_dir orelse {
        self.setFeedback(false, "无法确定战报输出目录。", "Cannot resolve battle report directory.");
        return;
    };
    std.Io.Dir.cwd().createDirPath(host.io, dir) catch |err| {
        var ebuf_zh: [160]u8 = undefined;
        var ebuf_en: [160]u8 = undefined;
        self.setFeedback(false, i18n.bufPrintTruncateZ(&ebuf_zh, "创建战报目录失败：{t}", .{err}), i18n.bufPrintTruncateZ(&ebuf_en, "Failed to create report directory: {t}", .{err}));
        return;
    };
    var name_buf: [game.LoadoutLibrary.max_name_bytes + 1]u8 = undefined;
    const base_name = BattleStatsState.suggestedLoadoutName(&rec.summary, &name_buf);
    const prefix = std.fs.path.join(host.allocator, &.{ dir, base_name }) catch return;
    defer host.allocator.free(prefix);

    var lookup_state: CatalogLookup = .{ .locale = Names.currentLocale() };
    core.BattleHistory.exportRecord(host.io, host.allocator, rec.*, prefix, lookup_state.lookup()) catch |err| {
        var ebuf_zh: [160]u8 = undefined;
        var ebuf_en: [160]u8 = undefined;
        self.setFeedback(false, i18n.bufPrintTruncateZ(&ebuf_zh, "导出战报失败：{t}", .{err}), i18n.bufPrintTruncateZ(&ebuf_en, "Failed to export battle report: {t}", .{err}));
        return;
    };
    self.setFeedback(true, "已导出战报（.txt 与 .loadout.zon）至 battle-reports 目录。", "Exported .txt and .loadout.zon to battle-reports.");
}

// -----------------------------------------------------------------------------
// 4. Loadout Presets (`配装方案`)
// -----------------------------------------------------------------------------

fn drawLoadouts(self: *Combat, host: *core.Host, snapshot: core.Snapshot, blocked: bool) void {
    self.ensureLoadoutLibrary(host);
    const running = snapshot.state == .running;
    if (running) {
        self.syncAccounts(host, snapshot);
        if (self.selected_uid != 0 and self.selected_uid != self.player_view_uid and !blocked and !snapshot.admin_pending and !self.busy()) {
            if (host.submitInspect(self.selected_uid)) |tok| {
                self.pending_inspect_token = tok;
                self.pending_inspect_uid = self.selected_uid;
            } else |_| {}
        }
    }

    const locale = Names.currentLocale();
    const samples = LoadoutState.samplePresets();
    const using_sample = self.loadout.library.names.len == 0 and self.loadout_show_sample and samples.len > 0;
    if (using_sample) {
        if (self.loadout_sample_idx >= samples.len) self.loadout_sample_idx = 0;
        if (!self.loadout_sample_expanded_init and samples[self.loadout_sample_idx].spec.avatars.len > 0) {
            self.expanded_avatar_id = samples[self.loadout_sample_idx].spec.avatars[0].id;
            self.loadout_sample_expanded_init = true;
        }
    }

    if (gui.pyrois_gui_v9_begin_topbar("combat_loadout_topbar", Subpage.loadouts.label())) {
        var uid_buf: [64]u8 = undefined;
        const uid_preview: [:0]const u8 = if (!running)
            tr("服务未启动", "Server stopped")
        else if (self.selected_uid == 0)
            tr("无账号", "No accounts")
        else
            i18n.bufPrintTruncateZ(&uid_buf, "UID {d}", .{self.selected_uid});

        const combo_w = gui.pyrois_gui_v9_px(152);
        if (gui.pyrois_gui_v9_combo_trigger("loadout_uid_combo", uid_preview, combo_w, 30, !running or self.accounts.len == 0, tr("请先启动服务器", "Start the server first"))) {
            gui.pyrois_gui_open_popup("loadout_uid_popup");
        }
        if (gui.pyrois_gui_v9_begin_combo_popup("loadout_uid_popup", combo_w, 220)) {
            defer gui.pyrois_gui_v9_end_combo_popup();
            for (self.accounts) |uid| {
                var ub: [32]u8 = undefined;
                if (gui.pyrois_gui_selectable(i18n.bufPrintTruncateZ(&ub, "UID {d}###luid_{d}", .{ uid, uid }), self.selected_uid == uid)) {
                    self.selected_uid = uid;
                }
            }
        }
        if (using_sample) {
            gui.pyrois_gui_v9_same_line_gap(8);
            _ = gui.pyrois_gui_v9_badge_vc(tr("示例预览", "Sample"), .focus, 30);
        }

        const hide_lbl = tr("隐藏示例", "Hide sample");
        const refresh_lbl = tr("刷新", "Refresh");
        const create_lbl = tr("新建方案", "New preset");
        const gap_px = gui.pyrois_gui_v9_px(8);
        const total_w =
            (if (using_sample) gui.pyrois_gui_v9_measure_button_w(hide_lbl, 76, 30) + gap_px else 0) +
            gui.pyrois_gui_v9_measure_button_w(refresh_lbl, 62, 30) + gap_px +
            gui.pyrois_gui_v9_measure_button_w(create_lbl, 92, 30);
        gui.pyrois_gui_v9_align_right_px(total_w, 30);

        if (using_sample) {
            if (gui.pyrois_gui_v9_button("lo_hide_sample", hide_lbl, .subtle, 76, 30, null)) {
                self.loadout_show_sample = false;
            }
            gui.pyrois_gui_v9_same_line_gap(8);
        }

        if (gui.pyrois_gui_v9_button("lo_refresh", refresh_lbl, if (blocked) .disabled else .subtle, 62, 30, if (blocked) tr("后台操作进行中", "Operation in progress") else null)) {
            self.library_loaded = false;
            self.ensureLoadoutLibrary(host);
            if (running and self.selected_uid != 0 and !snapshot.admin_pending and !self.busy()) {
                if (host.submitInspect(self.selected_uid)) |tok| {
                    self.pending_inspect_token = tok;
                    self.pending_inspect_uid = self.selected_uid;
                } else |_| {}
            }
        }
        gui.pyrois_gui_v9_same_line_gap(8);
        const can_create = running and self.player_view != null and !blocked;
        if (gui.pyrois_gui_v9_button("lo_create", create_lbl, if (can_create) .secondary else .disabled, 92, 30, if (!running) tr("请先启动服务器并读取账号", "Start server and load an account first") else if (self.player_view == null) tr("正在读取账号配装…", "Loading account loadout...") else null)) {
            self.loadout.create_draft.reset();
            self.create_modal_requested = true;
        }
    }
    gui.pyrois_gui_v9_end_topbar();

    {
        const body_open = gui.pyrois_gui_v9_begin_split_host("combat_loadout_body", 56.0);
        defer gui.pyrois_gui_v9_end_split_host();
        if (body_open) {
            // Left full-bleed preset list column (canvas surface decoupled from sidebar)
            const left_open = gui.pyrois_gui_v9_begin_split_pane("loadout_list_pane", gui.pyrois_gui_v9_px(248), false, true);
            if (left_open) {
                const row_w = @max(gui.pyrois_gui_v9_px(120), gui.pyrois_gui_v9_avail_width());
                const prev_hash = std.hash.Wyhash.hash(0, self.loadout.searchSlice());
                _ = gui.pyrois_gui_v9_inline_input_text(
                    "##loadout_search_input",
                    tr("搜索方案…", "Search presets..."),
                    &self.loadout.search,
                    self.loadout.search.len + 1,
                    row_w,
                    34,
                    false,
                );
                if (std.hash.Wyhash.hash(0, self.loadout.searchSlice()) != prev_hash) {
                    self.loadout.setSearch(host.allocator, self.loadout.searchSlice()) catch {};
                }
                gui.pyrois_gui_v9_vgap(10);

                if (using_sample) {
                    const query = std.mem.trim(u8, self.loadout.searchSlice(), " \t\r\n");
                    var matched: usize = 0;
                    for (samples, 0..) |sp, si| {
                        const nm_z = if (i18n.current == .en) sp.name_en else sp.name_zh;
                        if (query.len != 0 and std.ascii.findIgnoreCase(nm_z, query) == null and std.mem.indexOf(u8, nm_z, query) == null) continue;
                        matched += 1;
                        var id_buf: [48]u8 = undefined;
                        var sub_buf: [64]u8 = undefined;
                        const sub_z = i18n.formatTruncate(&sub_buf, "示例 · {d} 名角色", "Sample · {d} agents", .{sp.spec.avatars.len});
                        const is_sel = (self.loadout_sample_idx == si);
                        if (gui.pyrois_gui_v9_selectable_card(i18n.bufPrintTruncateZ(&id_buf, "lo_sample_{d}", .{si}), nm_z, sub_z, is_sel, row_w, false, null)) {
                            self.loadout_sample_idx = si;
                            self.expanded_avatar_id = if (sp.spec.avatars.len > 0) sp.spec.avatars[0].id else null;
                        }
                        gui.pyrois_gui_v9_vgap(6);
                    }
                    if (matched == 0) {
                        gui.pyrois_gui_v9_muted_text(tr("没有匹配的示例方案。", "No matching sample presets."));
                    }
                } else {
                    const idxs = self.loadout.filteredIndices();
                    if (idxs.len == 0) {
                        gui.pyrois_gui_v9_muted_text(tr("暂无配装方案；点击右上角「新建方案」或从伤害统计保存。", "No presets yet. Create one above or save from Damage Stats."));
                        if (self.loadout.library.names.len == 0) {
                            gui.pyrois_gui_v9_vgap(10);
                            if (gui.pyrois_gui_v9_button("lo_show_sample_btn", tr("查看示例预览", "Show sample preview"), .secondary, 120, 32, null)) {
                                self.loadout_show_sample = true;
                            }
                        }
                    } else {
                        const sel_name = self.loadout.selectedName();
                        for (idxs) |li| {
                            const nm = self.loadout.nameAt(li);
                            var n_buf: [game.LoadoutLibrary.max_name_bytes + 1]u8 = undefined;
                            var id_buf: [80]u8 = undefined;
                            const nm_z = i18n.bufPrintTruncateZ(&n_buf, "{s}", .{nm});
                            const is_sel = if (sel_name) |sn| std.mem.eql(u8, sn, nm) else false;
                            if (gui.pyrois_gui_v9_selectable_card(i18n.bufPrintTruncateZ(&id_buf, "lo_item_{d}", .{li}), nm_z, null, is_sel, row_w, false, null)) {
                                if (self.loadouts_dir) |dir| {
                                    const view_ptr: ?*const core.PlayerView = if (self.player_view) |*pv| pv else null;
                                    self.loadout.selectPresetWithHost(host.allocator, host.io, dir, nm, host, view_ptr) catch |err| {
                                        std.log.warn("Select preset failed: {t}", .{err});
                                    };
                                    self.expanded_avatar_id = null;
                                }
                            }
                            gui.pyrois_gui_v9_vgap(6);
                        }
                    }
                }
            }
            gui.pyrois_gui_v9_end_split_pane();

            gui.pyrois_gui_v9_same_line_gap(0);

            // Right open canvas detail inspector
            const right_open = gui.pyrois_gui_v9_begin_split_pane("loadout_detail_pane", 0, false, false);
            if (right_open) {
                const active_spec: ?game.Loadout.Spec = if (using_sample) samples[self.loadout_sample_idx].spec else self.loadout.selected_spec;
                if (!using_sample and self.loadout.load_error != null) {
                    const err = self.loadout.load_error.?;
                    const open_err = gui.pyrois_gui_v9_begin_alert_well("lo_load_err", .err);
                    defer gui.pyrois_gui_v9_end_alert_well();
                    if (open_err) {
                        var ebuf: [160]u8 = undefined;
                        gui.pyrois_gui_text(i18n.bufPrintTruncateZ(&ebuf, "无法读取所选方案（{t}）。", .{err}));
                    }
                } else if (active_spec) |spec| {
                    var hdr_buf: [160]u8 = undefined;
                    const nm: []const u8 = if (using_sample)
                        (if (i18n.current == .en) samples[self.loadout_sample_idx].name_en else samples[self.loadout_sample_idx].name_zh)
                    else
                        (self.loadout.selectedName() orelse "");
                    gui.pyrois_gui_v9_title_text(i18n.bufPrintTruncateZ(&hdr_buf, "{s}", .{nm}));
                    var av_cnt: usize = spec.avatars.len;
                    var w_cnt: usize = 0;
                    var d_cnt: usize = 0;
                    for (spec.avatars) |av| {
                        if (av.weapon != null) w_cnt += 1;
                        d_cnt += av.discs.len;
                    }
                    if (!using_sample) {
                        av_cnt = self.loadout.diff.avatar_count;
                        w_cnt = self.loadout.diff.weapon_count;
                        d_cnt = self.loadout.diff.disc_count;
                    }
                    var sum_buf: [160]u8 = undefined;
                    gui.pyrois_gui_v9_same_line_gap(12);
                    _ = gui.pyrois_gui_v9_badge_vc(i18n.formatTruncate(&sum_buf, "{d} 角色 · {d} 音擎 · {d} 驱动盘", "{d} agents · {d} W-Engines · {d} discs", .{
                        av_cnt,
                        w_cnt,
                        d_cnt,
                    }), .muted, 28);
                    gui.pyrois_gui_v9_vgap(10);

                    if (!using_sample) if (self.loadout.diff.plan_error) |perr| {
                        const open_pe = gui.pyrois_gui_v9_begin_alert_well("lo_plan_err", .err);
                        defer gui.pyrois_gui_v9_end_alert_well();
                        if (open_pe) {
                            var pbuf: [160]u8 = undefined;
                            gui.pyrois_gui_text(i18n.bufPrintTruncateZ(&pbuf, "方案无法应用到当前账号（{t}）。", .{perr}));
                        }
                        gui.pyrois_gui_v9_vgap(8);
                    };

                    const avail_w = gui.pyrois_gui_v9_avail_width();
                    for (spec.avatars) |av| {
                        var av_id_buf: [32]u8 = undefined;
                        var av_name_buf: [64]u8 = undefined;
                        var sub_buf: [192]u8 = undefined;
                        var w_name_buf: [64]u8 = undefined;
                        const av_name = Names.lookupLocale(.avatar, av.id, locale) orelse i18n.bufPrintTruncateZ(&av_name_buf, "#{d}", .{av.id});
                        const sub_line = if (av.weapon) |w| blk: {
                            const raw_wn = Names.lookupLocale(.weapon, w.id, locale);
                            const wname: [:0]const u8 = if (raw_wn) |n|
                                (if (Names.isPlaceholderText(n)) i18n.bufPrintTruncateZ(&w_name_buf, "#{d}", .{w.id}) else n)
                            else
                                i18n.bufPrintTruncateZ(&w_name_buf, "#{d}", .{w.id});
                            break :blk i18n.formatTruncate(&sub_buf, "{s} Lv.{d} 精{d} · {d} 驱动盘", "{s} Lv.{d} R{d} · {d} discs", .{ wname, w.level, w.refine, av.discs.len });
                        } else i18n.formatTruncate(&sub_buf, "未配音擎 · {d} 驱动盘", "No W-Engine · {d} discs", .{av.discs.len});

                        const expanded = (self.expanded_avatar_id == av.id);
                        if (gui.pyrois_gui_v9_selectable_card(i18n.bufPrintTruncateZ(&av_id_buf, "lo_av_{d}", .{av.id}), av_name, sub_line, expanded, avail_w, false, null)) {
                            self.expanded_avatar_id = if (expanded) null else av.id;
                        }
                        if (expanded and av.discs.len > 0) {
                            gui.pyrois_gui_v9_vgap(6);
                            const gap_px = gui.pyrois_gui_v9_px(8);
                            const cell_w = @max(gui.pyrois_gui_v9_px(136), (avail_w - gap_px * 2) / 3.0);
                            var slot_idx: usize = 0;
                            while (slot_idx < av.discs.len) : (slot_idx += 1) {
                                const d = av.discs[slot_idx];
                                if (slot_idx % 3 != 0) {
                                    gui.pyrois_gui_v9_same_line_gap(8);
                                } else if (slot_idx > 0) {
                                    gui.pyrois_gui_v9_vgap(6);
                                }
                                var d_id_buf: [32]u8 = undefined;
                                var d_title_buf: [96]u8 = undefined;
                                var d_sub_buf: [224]u8 = undefined;
                                var d_name_buf: [48]u8 = undefined;
                                const dname = Names.lookupLocale(.disc, d.id, locale) orelse i18n.bufPrintTruncateZ(&d_name_buf, "#{d}", .{d.id});
                                const dtitle = i18n.bufPrintTruncateZ(&d_title_buf, "{d} · {s} +{d}", .{ d.slot, dname, d.level });
                                const main_lbl: [:0]const u8 = if (d.properties.len > 0)
                                    (if (Disc.statByKey(d.properties[0].key)) |st| st.label() else "-")
                                else
                                    "-";
                                var sub_w: std.Io.Writer = .fixed(d_sub_buf[0 .. d_sub_buf.len - 1]);
                                sub_w.writeAll(main_lbl) catch {};
                                if (d.properties.len > 1) {
                                    for (d.properties[1..], 0..) |sp, spi| {
                                        const st_lbl: []const u8 = if (Disc.statByKey(sp.key)) |st| st.label() else "?";
                                        const sep: []const u8 = if (spi == 0) " · " else " / ";
                                        const rolls = sp.add_value -| 1;
                                        if (rolls > 0) {
                                            sub_w.print("{s}{s}+{d}", .{ sep, st_lbl, rolls }) catch break;
                                        } else {
                                            sub_w.print("{s}{s}", .{ sep, st_lbl }) catch break;
                                        }
                                    }
                                }
                                const written = sub_w.buffered();
                                d_sub_buf[written.len] = 0;
                                const dsub: [:0]const u8 = d_sub_buf[0..written.len :0];
                                _ = gui.pyrois_gui_v9_selectable_card(i18n.bufPrintTruncateZ(&d_id_buf, "lo_d_{d}_{d}", .{ av.id, slot_idx }), dtitle, dsub, false, cell_w, false, null);
                            }
                        }
                        gui.pyrois_gui_v9_vgap(8);
                    }
                } else {
                    const empty_w = gui.pyrois_gui_v9_begin_soft_well("lo_empty_right", 16, 16, 0);
                    defer gui.pyrois_gui_v9_end_soft_well();
                    if (empty_w) {
                        gui.pyrois_gui_v9_muted_text(tr("请选择左侧的配装方案以查看角色音擎与驱动盘明细；也可点击右上角「新建方案」从当前队伍抓拍。", "Select a preset on the left to inspect its gear, or click New preset above to capture from the active account."));
                    }
                }
            }
            gui.pyrois_gui_v9_end_split_pane();
        }
    }

    {
        const footer_open = gui.pyrois_gui_v9_begin_sticky_footer("combat_loadout_footer", 56.0);
        defer gui.pyrois_gui_v9_end_sticky_footer();
        if (footer_open) {
            var diff_buf: [192]u8 = undefined;
            const summary_text: [:0]const u8 = if (using_sample)
                tr("示例方案仅供界面预览；启动服务器并新建或导入方案后可一键换装", "Sample preset preview only; start the server and create or import a preset to apply")
            else if (!running)
                tr("启动服务器并选择账号后可预览换装差异", "Start the server to preview gear diff")
            else if (self.loadout.selected_spec == null)
                tr("未选择配装方案", "No preset selected")
            else if (self.loadout.diff.plan_error != null)
                tr("当前方案无法应用到此账号", "Preset cannot be applied to this account")
            else if (!self.loadout.diff.ready_to_apply)
                tr("正在读取账号配装…", "Loading account gear...")
            else if (self.loadout.diff.no_changes)
                tr("当前配装已与方案完全一致", "Account gear already matches preset")
            else
                i18n.formatTruncate(
                    &diff_buf,
                    "将复用 {d} 件 · 新建补齐 {d} 件 · 保留 {d} 件",
                    "Reuse {d} · Create {d} · Keep {d}",
                    .{ self.loadout.diff.counts.reused, self.loadout.diff.counts.created, self.loadout.diff.counts.kept },
                );
            gui.pyrois_gui_v9_muted_text_vc(summary_text, 34);

            const can_apply = !using_sample and running and self.loadout.diff.ready_to_apply and !self.loadout.diff.no_changes and !blocked and !snapshot.admin_pending and !self.busy();
            const apply_reason: ?[*:0]const u8 = if (using_sample)
                tr("示例方案仅供预览，请新建或导入真实方案后应用", "Sample presets are preview-only; create or import a real preset to apply")
            else if (!running)
                tr("请先启动服务器", "Start the server first")
            else if (self.loadout.selected_spec == null)
                tr("请先选择方案", "Select a preset first")
            else if (self.loadout.diff.no_changes)
                tr("当前配装已一致，无需重复换装", "Already matches preset")
            else if (!self.loadout.diff.ready_to_apply)
                tr("方案尚未通过预览校验", "Diff preview not ready")
            else if (blocked or snapshot.admin_pending or self.busy())
                tr("后台操作进行中", "Operation in progress")
            else
                null;

            const apply_lbl = tr("一键换装", "Apply loadout");
            gui.pyrois_gui_same_line();
            gui.pyrois_gui_v9_align_right_px(gui.pyrois_gui_v9_measure_button_w(apply_lbl, 108, 34), 34);
            if (gui.pyrois_gui_v9_button("lo_apply", apply_lbl, if (can_apply) .primary else .disabled, 108, 34, apply_reason)) {
                if (self.loadout.buildApplyPayload(self.selected_uid)) |payload| {
                    if (host.submitApplyLoadout(payload.uid, payload.source)) |tok| {
                        self.pending_loadout_token = tok;
                    } else |err| {
                        var ebuf_zh: [160]u8 = undefined;
                        var ebuf_en: [160]u8 = undefined;
                        self.setFeedback(false, i18n.bufPrintTruncateZ(&ebuf_zh, "提交换装失败：{t}", .{err}), i18n.bufPrintTruncateZ(&ebuf_en, "Failed to apply loadout: {t}", .{err}));
                    }
                } else |_| {}
            }
        }
    }

    // Create preset modal in v9_content scope
    self.drawCreateLoadoutModal(host);
}

fn drawCreateLoadoutModal(self: *Combat, host: *core.Host) void {
    const popup_id = tr("新建配装方案###create_loadout_modal", "New Loadout Preset###create_loadout_modal");
    if (self.create_modal_requested) {
        self.create_modal_requested = false;
        gui.pyrois_gui_open_popup(popup_id);
    }
    var open = true;
    if (!gui.pyrois_gui_begin_sized_popup(popup_id, 520, 420, &open)) return;
    defer gui.pyrois_gui_end_popup();

    const view = if (self.player_view) |*pv| pv else {
        gui.pyrois_gui_v9_muted_text(tr("未加载账号配装。", "Account view unavailable."));
        if (gui.pyrois_gui_v9_button("clo_close_empty", tr("关闭", "Close"), .secondary, 80, 30, null)) gui.pyrois_gui_close_popup();
        return;
    };

    const body_open = gui.pyrois_gui_begin_details_body();
    if (body_open) {
        _ = gui.pyrois_gui_input_text(tr("方案名称", "Preset name"), &self.loadout.create_draft.name, self.loadout.create_draft.name.len + 1);
        if (self.loadout.create_draft.nameSlice().len != 0 and self.loadout.create_draft.nameError() != null) {
            gui.pyrois_gui_v9_status_dot_text(tr("名称不合法（不含路径符号或保留设备名，最多 64 字节）。", "Invalid name (no path chars or reserved device names, max 64 bytes)."), .failure, false);
        }
        gui.pyrois_gui_v9_vgap(8);
        var hdr_buf: [96]u8 = undefined;
        gui.pyrois_gui_v9_muted_text(i18n.formatTruncate(&hdr_buf, "勾选 1–6 名角色抓拍当前装备（已选 {d}/6）", "Select 1–6 agents ({d}/6 selected)", .{self.loadout.create_draft.selected_count}));
        gui.pyrois_gui_v9_vgap(6);

        const locale = Names.currentLocale();
        const row_w = @max(gui.pyrois_gui_v9_px(180), gui.pyrois_gui_v9_avail_width());
        for (view.avatars) |av| {
            const aid: u32 = @backingInt(av.id);
            const selected = self.loadout.create_draft.isSelected(aid);
            var n_buf: [64]u8 = undefined;
            var s_buf: [96]u8 = undefined;
            var id_buf: [32]u8 = undefined;
            const aname = Names.lookupLocale(.avatar, aid, locale) orelse i18n.bufPrintTruncateZ(&n_buf, "#{d}", .{aid});
            var disc_count: usize = 0;
            for (av.equipment.values()) |dref| {
                if (dref.get() != null) disc_count += 1;
            }
            const sub = i18n.formatTruncate(&s_buf, "{s} · {d}/6 盘", "{s} · {d}/6 discs", .{
                if (av.weapon_uid.get() != null) tr("已装音擎", "W-Engine equipped") else tr("无音擎", "No W-Engine"),
                disc_count,
            });
            if (gui.pyrois_gui_v9_selectable_card(i18n.bufPrintTruncateZ(&id_buf, "clo_av_{d}", .{aid}), aname, sub, selected, row_w, false, null)) {
                _ = self.loadout.create_draft.toggleAvatar(view, aid) catch {};
            }
            gui.pyrois_gui_v9_vgap(4);
        }
    }
    gui.pyrois_gui_end_child();

    if (gui.pyrois_gui_v9_button("clo_cancel", tr("取消", "Cancel"), .secondary, 84, 32, null)) {
        gui.pyrois_gui_close_popup();
    }
    gui.pyrois_gui_v9_same_line_gap(8);
    const can_save = self.loadout.create_draft.canSave();
    var save_buf: [64]u8 = undefined;
    const save_lbl = i18n.formatTruncate(&save_buf, "保存方案 ({d}/6)", "Save ({d}/6)", .{self.loadout.create_draft.selected_count});
    if (gui.pyrois_gui_v9_button("clo_save", save_lbl, if (can_save) .primary else .disabled, 114, 32, if (!can_save) tr("请填写合法名称并至少勾选 1 名角色", "Enter a valid name and select at least 1 agent") else null)) {
        self.ensureDirs(host);
        if (self.loadouts_dir) |dir| {
            self.loadout.exportTeamWithHost(host.allocator, host.io, dir, host, view) catch |err| {
                var ebuf_zh: [160]u8 = undefined;
                var ebuf_en: [160]u8 = undefined;
                self.setFeedback(false, i18n.bufPrintTruncateZ(&ebuf_zh, "保存方案失败：{t}", .{err}), i18n.bufPrintTruncateZ(&ebuf_en, "Failed to save preset: {t}", .{err}));
                return;
            };
            self.library_loaded = true;
            self.expanded_avatar_id = null;
            self.setFeedback(true, "已创建并选中新的配装方案。", "Created and selected new loadout preset.");
            gui.pyrois_gui_close_popup();
        }
    }
}

test "Combat.poll settles practice override, arms loadout reinspect, and clears on stop" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var host: core.Host = .{ .allocator = a, .io = io, .config_path = "unused" };
    var combat = Combat.init(a);
    defer combat.deinit(a);

    // 1. Practice override success records confirmed entry in BossPractice recent LRU.
    combat.pending_practice_token = 3;
    try std.testing.expect(combat.busy());
    const target: game.Hadal.PracticeOverride = .{ .target = .{ .zone_id = 62001, .layer_index = 1, .layer_item_id = 0 } };
    combat.poll(&host, .{ .state = .running, .admin_pending = false, .admin_ok = true, .admin_token = 3, .practice_override = target });
    try std.testing.expect(!combat.busy());
    try std.testing.expectEqual(@as(usize, 1), combat.boss_practice.recent.len);
    try std.testing.expect(combat.feedback_ok and combat.feedback_seq == 1);

    // 2. Loadout apply success arms post-apply reinspect (kept pending when selected_uid == 0).
    combat.pending_loadout_token = 5;
    var done_snap: core.Snapshot = .{ .state = .running, .admin_pending = false, .admin_ok = true, .admin_token = 5 };
    _ = std.fmt.bufPrintSentinel(&done_snap.admin_result, "loadout applied ok", .{}, 0) catch unreachable;
    combat.poll(&host, done_snap);
    try std.testing.expect(!combat.busy());
    try std.testing.expect(combat.needs_reinspect_after_apply);

    // 3. Server stop clears transient tokens and flags cleanly.
    combat.pending_inspect_token = 9;
    combat.poll(&host, .{ .state = .stopped });
    try std.testing.expect(!combat.busy());
    try std.testing.expect(!combat.needs_reinspect_after_apply);
}
