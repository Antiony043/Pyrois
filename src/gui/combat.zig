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

const PendingGearSyncReason = enum {
    synced,
    user_unchecked,
    non_standard_custom,
};

const PendingGearSync = union(enum) {
    none,
    weapon: struct {
        preset_name: [game.LoadoutLibrary.max_name_bytes]u8 = @splat(0),
        preset_name_len: u8 = 0,
        avatar_id: u32,
        spec: game.Loadout.WeaponSpec,

        fn nameSlice(self: *const @This()) []const u8 {
            return self.preset_name[0..self.preset_name_len];
        }
    },
    disc: struct {
        preset_name: [game.LoadoutLibrary.max_name_bytes]u8 = @splat(0),
        preset_name_len: u8 = 0,
        avatar_id: u32,
        spec: game.Loadout.DiscSpec,
        props_buf: [5]game.Player.Equipment.Property,
        props_len: u8,

        fn nameSlice(self: *const @This()) []const u8 {
            return self.preset_name[0..self.preset_name_len];
        }
    },
};

fn copyPresetName(dst: *[game.LoadoutLibrary.max_name_bytes]u8, src: []const u8) u8 {
    const n = @min(src.len, dst.len);
    @memcpy(dst[0..n], src[0..n]);
    return @intCast(n);
}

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
loadout_view_live: bool = true,
pending_practice_token: ?u64 = null,
pending_loadout_token: ?u64 = null,
pending_gear_edit_token: ?u64 = null,
pending_gear_edit_is_disc: bool = false,
pending_gear_sync: PendingGearSync = .none,
pending_gear_sync_reason: PendingGearSyncReason = .user_unchecked,
pending_inspect_token: ?u64 = null,
pending_inspect_uid: u32 = 0,
needs_reinspect_after_apply: bool = false,
create_modal_requested: bool = false,
delete_loadout_modal_requested: bool = false,
edit_weapon_modal_requested: bool = false,
edit_disc_modal_requested: bool = false,
weapon_edit: LoadoutState.WeaponEditDraft = .{},
disc_edit: LoadoutState.DiscEditDraft = .{},
save_battle_modal_requested: bool = false,
rename_report_modal_requested: bool = false,
delete_report_modal_requested: bool = false,
feedback: [512:0]u8 = @splat(0),
feedback_en: [512:0]u8 = @splat(0),
feedback_subpage: Subpage = .boss_practice,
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
        self.pending_gear_edit_token != null or
        self.pending_inspect_token != null;
}

fn setFeedback(self: *Combat, subpage: Subpage, ok: bool, zh: []const u8, en: []const u8) void {
    self.feedback_subpage = subpage;
    self.feedback_ok = ok;
    _ = i18n.copyTruncate(&self.feedback, zh);
    _ = i18n.copyTruncate(&self.feedback_en, en);
    self.feedback_seq +%= 1;
}

fn clearFeedback(self: *Combat) void {
    self.feedback[0] = 0;
    self.feedback_en[0] = 0;
}

fn activeFeedbackText(self: *const Combat, subpage: Subpage) ?[:0]const u8 {
    if (self.feedback_subpage != subpage or self.feedback[0] == 0) return null;
    return std.mem.sliceTo(if (i18n.current == .en) &self.feedback_en else &self.feedback, 0);
}

fn clearRuntimeView(self: *Combat, allocator: std.mem.Allocator) void {
    if (self.player_view) |*pv| pv.deinit(allocator);
    self.player_view = null;
    self.player_view_uid = 0;
    if (self.accounts.len != 0) allocator.free(self.accounts);
    self.accounts = &.{};
    self.pending_practice_token = null;
    self.pending_loadout_token = null;
    self.pending_gear_edit_token = null;
    self.pending_gear_sync = .none;
    self.pending_gear_sync_reason = .user_unchecked;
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
                        self.setFeedback(.boss_practice, true, "已恢复默认木桩练习。", "Restored default practice dummy.");
                    } else {
                        self.setFeedback(.boss_practice, true, "Boss 练习覆写已生效，重新进入练习房即可。", "Boss practice override applied.");
                    }
                } else {
                    const raw = std.mem.sliceTo(&snapshot.admin_result, 0);
                    self.setFeedback(.boss_practice, false, raw, raw);
                }
            }
        }
    }

    if (self.pending_loadout_token) |token| {
        if (!snapshot.admin_pending and snapshot.admin_token >= token) {
            self.pending_loadout_token = null;
            if (snapshot.admin_token == token) {
                const raw = std.mem.sliceTo(&snapshot.admin_result, 0);
                if (snapshot.admin_ok) {
                    self.setFeedback(.loadouts, true, "一键换装已完成。", "Loadout applied.");
                    self.needs_reinspect_after_apply = true;
                } else {
                    self.setFeedback(.loadouts, false, raw, raw);
                }
            }
        }
    }

    if (self.pending_gear_edit_token) |token| {
        if (!snapshot.admin_pending and snapshot.admin_token >= token) {
            const is_disc = self.pending_gear_edit_is_disc;
            const sync_action = self.pending_gear_sync;
            const sync_reason = self.pending_gear_sync_reason;
            self.pending_gear_edit_token = null;
            self.pending_gear_sync = .none;
            self.pending_gear_sync_reason = .user_unchecked;
            if (snapshot.admin_token == token) {
                const raw = std.mem.sliceTo(&snapshot.admin_result, 0);
                if (snapshot.admin_ok) {
                    var sync_ok = true;
                    var sync_err: ?anyerror = null;
                    if (sync_action != .none) {
                        self.ensureDirs(host);
                        if (self.loadouts_dir) |dir| {
                            const view_ptr: ?*const core.PlayerView = if (self.player_view) |*pv| pv else null;
                            switch (sync_action) {
                                .none => {},
                                .weapon => |*w| {
                                    const target_name = w.nameSlice();
                                    if (target_name.len != 0) {
                                        self.loadout.updateAvatarWeaponInNamedPresetWithHost(host.allocator, host.io, dir, host, view_ptr, target_name, w.avatar_id, w.spec) catch |err| {
                                            sync_ok = false;
                                            sync_err = err;
                                        };
                                    } else {
                                        self.loadout.updateAvatarWeaponInPresetWithHost(host.allocator, host.io, dir, host, view_ptr, w.avatar_id, w.spec) catch |err| {
                                            sync_ok = false;
                                            sync_err = err;
                                        };
                                    }
                                },
                                .disc => |*d| {
                                    var dspec = d.spec;
                                    dspec.properties = d.props_buf[0..d.props_len];
                                    const target_name = d.nameSlice();
                                    if (target_name.len != 0) {
                                        self.loadout.updateAvatarDiscInNamedPresetWithHost(host.allocator, host.io, dir, host, view_ptr, target_name, d.avatar_id, dspec) catch |err| {
                                            sync_ok = false;
                                            sync_err = err;
                                        };
                                    } else {
                                        self.loadout.updateAvatarDiscInPresetWithHost(host.allocator, host.io, dir, host, view_ptr, d.avatar_id, dspec) catch |err| {
                                            sync_ok = false;
                                            sync_err = err;
                                        };
                                    }
                                },
                            }
                        }
                    }
                    self.loadout_view_live = true;
                    self.needs_reinspect_after_apply = true;
                    if (!sync_ok) {
                        var zh_buf: [192]u8 = undefined;
                        var en_buf: [192]u8 = undefined;
                        self.setFeedback(
                            .loadouts,
                            true,
                            i18n.bufPrintTruncateZ(&zh_buf, "已修改角色身上的装备（同步方案文件失败：{t}）。", .{sync_err.?}),
                            i18n.bufPrintTruncateZ(&en_buf, "Updated live equipped gear (preset sync skipped: {t}).", .{sync_err.?}),
                        );
                    } else if (is_disc) {
                        switch (sync_reason) {
                            .synced => self.setFeedback(.loadouts, true, "已修改角色身上的驱动盘并同步更新方案。", "Updated equipped Drive Disc and synced preset."),
                            .user_unchecked => self.setFeedback(.loadouts, true, "已修改角色身上的驱动盘。", "Updated equipped Drive Disc."),
                            .non_standard_custom => self.setFeedback(.loadouts, true, "已修改角色身上的驱动盘（自由定制词条仅生效于角色实装）。", "Updated equipped Drive Disc (custom values kept on live character)."),
                        }
                    } else {
                        switch (sync_reason) {
                            .synced => self.setFeedback(.loadouts, true, "已修改角色身上的音擎并同步更新方案。", "Updated equipped W-Engine and synced preset."),
                            .user_unchecked, .non_standard_custom => self.setFeedback(.loadouts, true, "已修改角色身上的音擎。", "Updated equipped W-Engine."),
                        }
                    }
                } else {
                    self.setFeedback(.loadouts, false, raw, raw);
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
        const changed = self.battle_stats.syncFromHost(host.allocator, host, snapshot) catch |err| blk: {
            std.log.warn("Battle stats sync skipped: {t}", .{err});
            break :blk false;
        };
        if (changed) {
            self.ensureDirs(host);
            if (self.reports_dir) |dir| {
                self.battle_stats.loadStoredReports(host.allocator, host.io, dir) catch |err| {
                    std.log.warn("Battle reports refresh skipped: {t}", .{err});
                };
            }
        }
    }
}

fn ensureStoredReportsLoaded(self: *Combat, host: *core.Host) void {
    if (self.battle_stats.stored_loaded) return;
    self.ensureDirs(host);
    const dir = self.reports_dir orelse return;
    self.battle_stats.loadStoredReports(host.allocator, host.io, dir) catch |err| {
        std.log.warn("Battle reports scan skipped: {t}", .{err});
    };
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
        .battle_stats => self.drawBattleStats(host, snapshot, settings, blocked),
        .loadouts => self.drawLoadouts(host, snapshot, blocked),
    }
}

// -----------------------------------------------------------------------------
// 1. VR Training Override
// -----------------------------------------------------------------------------

fn drawVrInfoRow(label: [*:0]const u8, value: [*:0]const u8, inner_w: f32, label_col_logical: f32) void {
    const label_w = gui.pyrois_gui_v9_px(label_col_logical);
    const val_w = @max(gui.pyrois_gui_v9_px(120), inner_w - label_w);
    _ = gui.pyrois_gui_v9_elided_text_sized_vc(label, label_w - gui.pyrois_gui_v9_px(10), 34, 14.2, true, true, .end);
    gui.pyrois_gui_same_line();
    gui.pyrois_gui_v9_set_cursor_x_rel(label_w);
    _ = gui.pyrois_gui_v9_elided_text_sized_vc(value, val_w, 34, 15.0, false, false, .end);
}

fn drawVrTraining(self: *Combat, host: *core.Host, snapshot: core.Snapshot, settings: *Settings, blocked: bool) void {
    settings.ensureServerConfigLoaded(host);

    const stopped = host.done.load(.acquire);
    const unchanged = std.meta.eql(settings.server_training_draft, settings.server_training_saved);
    const pending = settings.server_pending_training_token != null;
    const can_apply = !blocked and !unchanged and !pending and
        ((snapshot.state == .running and !snapshot.admin_pending) or (snapshot.state != .running and stopped));

    if (gui.pyrois_gui_v9_begin_topbar("combat_vr_topbar", Subpage.vr_training.label())) {
        var active_buf: [64]u8 = undefined;
        const active_lbl: [:0]const u8 = switch (settings.server_training_saved) {
            .none => tr("当前：原生 120 关", "Active: Native 120"),
            .combat_pause => |saved_cp| i18n.formatTruncate(
                &active_buf,
                "当前：拍照作战 {s} · 第 {d} 关",
                "Active: Photo {s} #{d}",
                .{ saved_cp.revision.label(), saved_cp.stage_index },
            ),
        };
        const active_kind: gui.V9BadgeKind = if (settings.server_training_saved == .none) .muted else .focus;
        _ = gui.pyrois_gui_v9_badge_vc(active_lbl, active_kind, 30);

        if (!unchanged) {
            const b_lbl = tr("待应用", "Pending");
            gui.pyrois_gui_same_line();
            gui.pyrois_gui_v9_align_right_px(gui.pyrois_gui_v9_measure_badge_w(b_lbl), 30);
            _ = gui.pyrois_gui_v9_badge_vc(b_lbl, .focus, 30);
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

            const mode_two_col = max_w >= gui.pyrois_gui_v9_px(540);
            const mode_gap = gui.pyrois_gui_v9_px(12);
            const mode_w = if (mode_two_col) (max_w - mode_gap) / 2.0 else max_w;

            if (gui.pyrois_gui_v9_selectable_card_compact(
                "vr_mode_default",
                tr("默认 VR 训练", "Default VR Training"),
                tr("保持 120 关原生自由训练映射", "Standard 120-quest training mapping"),
                settings.server_training_draft == .none,
                mode_w,
                blocked,
                busy_reason,
            )) {
                settings.server_training_draft = .none;
            }
            if (mode_two_col) {
                gui.pyrois_gui_v9_same_line_gap(12);
            } else {
                gui.pyrois_gui_v9_vgap(8);
            }
            if (gui.pyrois_gui_v9_selectable_card_compact(
                "vr_mode_cp",
                tr("拍照作战模式", "Combat Pause Mode"),
                tr("任意 VR 关重定向至拍照作战（v2.3 / v3.1）", "Redirect any VR quest to Combat Pause (v2.3 / v3.1)"),
                settings.server_training_draft == .combat_pause,
                mode_w,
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
                    const info_open = gui.pyrois_gui_v9_begin_hairline_card("vr_default_info", false, 20, 16, max_w, 0);
                    defer gui.pyrois_gui_v9_end_hairline_card();
                    if (info_open) {
                        const inner_w = @max(gui.pyrois_gui_v9_px(260), gui.pyrois_gui_v9_avail_width());
                        const label_col: f32 = if (i18n.current == .en) 136.0 else 108.0;

                        gui.pyrois_gui_v9_section_label(tr("默认模式概览", "Default Mode Overview"));
                        gui.pyrois_gui_v9_vgap(8);

                        drawVrInfoRow(
                            tr("映射范围", "Mapping"),
                            tr("实战模拟室 / VR 自由训练按原生 120 关配置加载", "Loads all 120 native VR Free Training stages as-is"),
                            inner_w,
                            label_col,
                        );
                        gui.pyrois_gui_v9_hairline(true);
                        drawVrInfoRow(
                            tr("生效机制", "Activation"),
                            if (snapshot.state == .running)
                                tr("服务运行中支持热切换，应用覆写后下次进入 VR 生效", "Hot-swappable while running; applies on next VR entry")
                            else
                                tr("停服状态修改会写入配置，下次启动服务后生效", "Saved to config while stopped; applies on next start"),
                            inner_w,
                            label_col,
                        );
                        gui.pyrois_gui_v9_hairline(true);
                        drawVrInfoRow(
                            tr("拍照作战", "Photo Mode"),
                            tr("选择上方「拍照作战模式」可切换至 v2.3 / v3.1 定格关卡", "Pick Combat Pause Mode above to launch v2.3 / v3.1 photo stages"),
                            inner_w,
                            label_col,
                        );
                        gui.pyrois_gui_v9_hairline(true);

                        // Row 4: Wood dummy Boss Practice shortcut
                        const jump_lbl = tr("前往 Boss 练习", "Boss Practice");
                        const jump_w = gui.pyrois_gui_v9_measure_button_w(jump_lbl, 118, 30);
                        const label_px = gui.pyrois_gui_v9_px(label_col);
                        const val_w = @max(gui.pyrois_gui_v9_px(100), inner_w - label_px - jump_w - gui.pyrois_gui_v9_px(12));
                        _ = gui.pyrois_gui_v9_elided_text_sized_vc(tr("木桩覆写", "Dummy Boss"), label_px - gui.pyrois_gui_v9_px(10), 34, 14.2, true, true, .end);
                        gui.pyrois_gui_same_line();
                        gui.pyrois_gui_v9_set_cursor_x_rel(label_px);
                        _ = gui.pyrois_gui_v9_elided_text_sized_vc(
                            tr("练习房木桩 Boss 覆写请在「Boss 练习」子页配置", "Configure training dummy Boss targets in Boss Practice"),
                            val_w,
                            34,
                            15.0,
                            false,
                            false,
                            .end,
                        );
                        gui.pyrois_gui_same_line();
                        gui.pyrois_gui_v9_align_right_in_px(inner_w, jump_w);
                        if (gui.pyrois_gui_v9_button("vr_jump_boss", jump_lbl, .secondary, 118, 30, null)) {
                            self.subpage = .boss_practice;
                        }
                    }
                },
                .combat_pause => |*cp| {
                    const card_open = gui.pyrois_gui_v9_begin_hairline_card("vr_cp_card", false, 20, 16, max_w, 0);
                    defer gui.pyrois_gui_v9_end_hairline_card();
                    if (card_open) {
                        const inner_w = @max(gui.pyrois_gui_v9_px(260), gui.pyrois_gui_v9_avail_width());
                        const rev_labels = [_][*:0]const u8{ "v2.3", "v3.1" };
                        var rev_idx: c_int = if (cp.revision == .v2_3) 0 else 1;
                        const rev_w = gui.pyrois_gui_v9_px(136);
                        _ = gui.pyrois_gui_v9_elided_text_sized_vc(
                            tr("拍照作战版本与关卡", "Revision & Stage"),
                            @max(gui.pyrois_gui_v9_px(100), inner_w - rev_w - gui.pyrois_gui_v9_px(12)),
                            30,
                            16.5,
                            true,
                            false,
                            .end,
                        );
                        gui.pyrois_gui_same_line();
                        gui.pyrois_gui_v9_align_right_in_px(inner_w, rev_w);
                        if (gui.pyrois_gui_v9_segmented("combat_vr_rev", &rev_labels, 2, &rev_idx, 30, rev_w, blocked, busy_reason)) {
                            cp.revision = if (rev_idx == 0) .v2_3 else .v3_1;
                        }
                        gui.pyrois_gui_v9_vgap(2);
                        gui.pyrois_gui_v9_hairline(true);
                        gui.pyrois_gui_v9_vgap(4);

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
                            var sub_buf: [64]u8 = undefined;
                            const card_id = i18n.bufPrintTruncateZ(&id_buf, "vr_stage_{d}", .{stage_idx});
                            const card_sub = i18n.formatTruncate(
                                &sub_buf,
                                "第 {d} 关 · {s}",
                                "Stage {d} · {s}",
                                .{ stage_idx, cp.revision.label() },
                            );
                            if (gui.pyrois_gui_v9_selectable_card_compact(card_id, stage_name, card_sub, cp.stage_index == stage_idx, cell_w, blocked, busy_reason)) {
                                cp.stage_index = stage_idx;
                            }
                        }
                        gui.pyrois_gui_v9_vgap(10);
                        gui.pyrois_gui_v9_muted_text_sized(
                            tr("应用后，在游戏内进入任意 VR 自由训练关卡都会自动跳转至所选拍照作战关卡。", "Once applied, entering any VR Free Training quest launches the selected Combat Pause stage."),
                            13.8,
                        );
                    }
                },
            }
        }
    }

    {
        const footer_open = gui.pyrois_gui_v9_begin_sticky_footer("combat_vr_footer", 56.0);
        defer gui.pyrois_gui_v9_end_sticky_footer();
        if (footer_open) {
            if (pending) {
                gui.pyrois_gui_v9_status_dot_text_vc(tr("正在应用训练覆写…", "Applying training override..."), .pending, true, 34);
            } else if (unchanged and settings.training_message[0] != 0) {
                gui.pyrois_gui_v9_status_dot_text_vc(settings.trainingMessageText(), if (settings.training_result_ok) .active else .failure, true, 34);
            } else {
                const hint = if (snapshot.state == .running)
                    tr("运行中支持热切换，无需重启服务", "Hot-swappable while running; no restart needed")
                else
                    tr("停服修改将保存至配置，下次启动服务生效", "Saved to config; applies on next server start");
                gui.pyrois_gui_v9_muted_text_vc(hint, 34);
            }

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
                self.setFeedback(.boss_practice, false, i18n.bufPrintTruncateZ(&ebuf_zh, "恢复默认木桩失败：{t}", .{err}), i18n.bufPrintTruncateZ(&ebuf_en, "Failed to reset practice dummy: {t}", .{err}));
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
            const has_sel = self.boss_practice.selectedStage() != null;
            const dirty = self.boss_practice.isDirtyAgainst(snapshot.practice_override);
            if (self.pending_practice_token != null) {
                gui.pyrois_gui_v9_status_dot_text_vc(tr("正在提交 Boss 练习覆写…", "Applying Boss practice override..."), .pending, true, 34);
            } else if (!dirty) {
                if (self.activeFeedbackText(.boss_practice)) |fb_txt| {
                    gui.pyrois_gui_v9_status_dot_text_vc(fb_txt, if (self.feedback_ok) .active else .failure, true, 34);
                } else if (catalog) |cat| {
                    var sum_buf: [220]u8 = undefined;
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
            } else if (catalog) |cat| {
                var sum_buf: [220]u8 = undefined;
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
                        self.setFeedback(.boss_practice, false, i18n.bufPrintTruncateZ(&ebuf_zh, "提交 Boss 练习失败：{t}", .{err}), i18n.bufPrintTruncateZ(&ebuf_en, "Failed to submit Boss practice: {t}", .{err}));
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
        5 => "连携 / 终结技",
        6 => "连携技",
        7 => "核心技",
        else => if (skill_id == 0) "被动 / 召唤 / 其他" else "技能",
    };
    if (skill_id == 0) return kind;
    return i18n.bufPrintTruncateZ(buf, "{s} #{d}", .{ kind, skill_id });
}

fn formatBarTooltip(
    buf: []u8,
    summary: *const BattleStatsState.BattleSummary,
    split: BattleStatsState.DamageSplit,
    english: bool,
) [:0]const u8 {
    const secs = summary.duration_ms / 1000;
    const ms = summary.duration_ms % 1000;
    var tr_buf: [48]u8 = undefined;
    const trange = BattleStatsState.formatTimeRangeLocal(&tr_buf, summary.started_unix_ms, summary.ended_unix_ms);
    if (english) {
        if (trange.len > 0) {
            return i18n.bufPrintTruncateZ(
                buf,
                "Time: {s}\nTotal DMG: {d}  (Team DPS: {d} · Duration: {d}.{d:0>3}s)\nDirect DMG: {d} ({d}.{d}%)\nAnomaly & Disorder: {d} ({d}.{d}%)",
                .{
                    trange,
                    summary.total_damage,
                    summary.total_dps,
                    secs,
                    ms,
                    split.direct_damage,
                    split.direct_pct_x10 / 10,
                    split.direct_pct_x10 % 10,
                    split.anomaly_damage,
                    split.anomaly_pct_x10 / 10,
                    split.anomaly_pct_x10 % 10,
                },
            );
        }
        return i18n.bufPrintTruncateZ(
            buf,
            "Total DMG: {d}  (Team DPS: {d} · Duration: {d}.{d:0>3}s)\nDirect DMG: {d} ({d}.{d}%)\nAnomaly & Disorder: {d} ({d}.{d}%)",
            .{
                summary.total_damage,
                summary.total_dps,
                secs,
                ms,
                split.direct_damage,
                split.direct_pct_x10 / 10,
                split.direct_pct_x10 % 10,
                split.anomaly_damage,
                split.anomaly_pct_x10 / 10,
                split.anomaly_pct_x10 % 10,
            },
        );
    }
    if (trange.len > 0) {
        return i18n.bufPrintTruncateZ(
            buf,
            "测试时段：{s}\n全队总伤害：{d}（DPS {d} · 时长 {d}.{d:0>3}s）\n直伤：{d}（{d}.{d}%）\n异常与紊乱：{d}（{d}.{d}%）",
            .{
                trange,
                summary.total_damage,
                summary.total_dps,
                secs,
                ms,
                split.direct_damage,
                split.direct_pct_x10 / 10,
                split.direct_pct_x10 % 10,
                split.anomaly_damage,
                split.anomaly_pct_x10 / 10,
                split.anomaly_pct_x10 % 10,
            },
        );
    }
    return i18n.bufPrintTruncateZ(
        buf,
        "全队总伤害：{d}（DPS {d} · 时长 {d}.{d:0>3}s）\n直伤：{d}（{d}.{d}%）\n异常与紊乱：{d}（{d}.{d}%）",
        .{
            summary.total_damage,
            summary.total_dps,
            secs,
            ms,
            split.direct_damage,
            split.direct_pct_x10 / 10,
            split.direct_pct_x10 % 10,
            split.anomaly_damage,
            split.anomaly_pct_x10 / 10,
            split.anomaly_pct_x10 % 10,
        },
    );
}

fn formatSignedDamageDelta(buf: []u8, dm: BattleStatsState.DeltaMetric, with_pct: bool) [:0]const u8 {
    const abs_val: u64 = @intCast(@abs(dm.delta));
    var mag_buf: [40]u8 = undefined;
    const mag = i18n.formatDamageCompact(&mag_buf, abs_val);
    const sign: []const u8 = if (dm.delta > 0) "+" else if (dm.delta < 0) "-" else "";
    if (!with_pct) return i18n.bufPrintTruncateZ(buf, "{s}{s}", .{ sign, mag });
    if (dm.pct_x10) |p| {
        const p_abs: u32 = @intCast(@abs(p));
        const p_sign: []const u8 = if (p > 0) "+" else if (p < 0) "-" else "";
        return i18n.bufPrintTruncateZ(buf, "{s}{s} ({s}{d}.{d}%)", .{ sign, mag, p_sign, p_abs / 10, p_abs % 10 });
    }
    if (dm.b > 0) return i18n.bufPrintTruncateZ(buf, "+{s}", .{mag});
    return i18n.bufPrintTruncateZ(buf, "0", .{});
}

fn formatSignedDurationDelta(buf: []u8, dm: BattleStatsState.DeltaMetric) [:0]const u8 {
    const abs_ms: u64 = @intCast(@abs(dm.delta));
    const secs = abs_ms / 1000;
    const hundredths = (abs_ms % 1000) / 10;
    const sign: []const u8 = if (dm.delta > 0) "+" else if (dm.delta < 0) "-" else "";
    if (dm.pct_x10) |p| {
        const p_abs: u32 = @intCast(@abs(p));
        const p_sign: []const u8 = if (p > 0) "+" else if (p < 0) "-" else "";
        return i18n.bufPrintTruncateZ(buf, "{s}{d}.{d:0>2}s ({s}{d}.{d}%)", .{ sign, secs, hundredths, p_sign, p_abs / 10, p_abs % 10 });
    }
    return i18n.bufPrintTruncateZ(buf, "{s}{d}.{d:0>2}s", .{ sign, secs, hundredths });
}

fn drawBattleStats(self: *Combat, host: *core.Host, snapshot: core.Snapshot, settings: *Settings, blocked: bool) void {
    self.ensureStoredReportsLoaded(host);
    const running = snapshot.state == .running;
    const pre = self.battle_stats.exportPreState();
    const stored_reports = self.battle_stats.storedSlice();
    const mem_records = self.battle_stats.recordSlice();
    const has_stored = stored_reports.len > 0;

    const tz_offset = BattleStatsState.localTimezoneOffsetMinutes();
    const locale = Names.currentLocale();
    const english = i18n.current == .en;

    const report_count: usize = if (has_stored) stored_reports.len else mem_records.len;

    const active_stored: ?*const BattleStatsState.StoredReport = if (has_stored)
        self.battle_stats.selectedStoredReport()
    else
        null;
    const active_summary: ?*const BattleStatsState.BattleSummary = if (active_stored) |st|
        &st.record.summary
    else
        self.battle_stats.selectedSummary();

    var mon_enabled = settings.saved.battle_monitor_enabled;
    var mon_vr = settings.saved.battle_monitor_vr;

    if (gui.pyrois_gui_v9_begin_topbar("combat_dps_topbar", Subpage.battle_stats.label())) {
        _ = gui.pyrois_gui_v9_badge_vc("Beta", .warn, 30);
        gui.pyrois_gui_item_hint(tr(
            "伤害统计处于 Beta 测试阶段：数据采集自客户端上报的结算统计，极少数技能或机制段可能存在偏差。",
            "Damage Stats is in Beta: metrics come from client-reported battle statistics and some skills or mechanics may vary.",
        ));
        gui.pyrois_gui_v9_same_line_gap(10);
        const view_labels = [_][*:0]const u8{
            tr("单局详情", "Single"),
            tr("双局对比", "Compare"),
        };
        var view_idx: c_int = if (self.battle_stats.view_mode == .compare) 1 else 0;
        if (gui.pyrois_gui_v9_segmented("dps_view_mode", &view_labels, 2, &view_idx, 30, 0, false, null)) {
            self.battle_stats.view_mode = if (view_idx == 1) .compare else .single;
        }

        const mon_lbl = tr("开启伤害监控", "Monitor DPS");
        const vr_lbl = tr("含 VR", "Include VR");
        const gap_px = gui.pyrois_gui_v9_px(14);
        const right_w = gui.pyrois_gui_v9_measure_toggle_w(mon_lbl) + gap_px + gui.pyrois_gui_v9_measure_toggle_w(vr_lbl);
        gui.pyrois_gui_same_line();
        gui.pyrois_gui_v9_align_right_px(right_w, 30);

        const mon_changed = gui.pyrois_gui_v9_toggle_vc("dps_monitor_toggle", mon_lbl, &mon_enabled, 30, blocked, if (blocked) tr("后台操作进行中", "Operation in progress") else null);
        gui.pyrois_gui_v9_same_line_gap(14);
        const vr_changed = gui.pyrois_gui_v9_toggle_vc("dps_monitor_vr_toggle", vr_lbl, &mon_vr, 30, blocked, if (blocked) tr("后台操作进行中", "Operation in progress") else null);
        if (mon_changed or vr_changed) {
            settings.setBattleMonitor(host, mon_enabled, mon_vr) catch |err| {
                var ebuf_zh: [160]u8 = undefined;
                var ebuf_en: [160]u8 = undefined;
                self.setFeedback(.battle_stats, false, i18n.bufPrintTruncateZ(&ebuf_zh, "保存监控开关失败：{t}", .{err}), i18n.bufPrintTruncateZ(&ebuf_en, "Failed to save monitor setting: {t}", .{err}));
            };
        }
    }
    gui.pyrois_gui_v9_end_topbar();

    {
        const body_open = gui.pyrois_gui_v9_begin_body("combat_dps_body", 48.0, true);
        defer gui.pyrois_gui_v9_end_body();
        if (body_open) {
            const avail_w = gui.pyrois_gui_v9_avail_width();
            if (self.battle_stats.view_mode == .compare) {
                self.drawBattleStatsCompare(avail_w, stored_reports, mem_records, has_stored, report_count, tz_offset, locale, english);
            } else {
                self.drawBattleStatsSingle(host, avail_w, running, blocked, pre, stored_reports, mem_records, has_stored, report_count, active_stored, active_summary, tz_offset, locale, english);
            }
        }
    }

    {
        const footer_open = gui.pyrois_gui_v9_begin_sticky_footer("combat_dps_footer", 48.0);
        defer gui.pyrois_gui_v9_end_sticky_footer();
        if (footer_open) {
            if (self.activeFeedbackText(.battle_stats)) |fb_txt| {
                gui.pyrois_gui_v9_status_dot_text_vc(fb_txt, if (self.feedback_ok) .active else .failure, true, 28);
            } else if (mon_enabled) {
                const scope_txt = if (mon_vr)
                    tr("伤害监控已开启 · 自动保存木桩练习、危局试炼、危局绝境与 VR 训练战报", "DPS monitor ON · Auto-saving Dummy, Deadly Assault & VR reports")
                else
                    tr("伤害监控已开启 · 自动保存木桩练习、危局试炼与危局绝境战报", "DPS monitor ON · Auto-saving Dummy & Deadly Assault reports");
                gui.pyrois_gui_v9_status_dot_text_vc(scope_txt, .active, true, 28);
            } else {
                gui.pyrois_gui_v9_status_dot_text_vc(tr("伤害监控未开启 · 开启右上角开关后自动按局记录并保存战报", "DPS monitor OFF · Enable above to record and save per-match reports"), .neutral, true, 28);
            }
        }
    }

    // All modals live in v9_content parent scope
    self.drawSaveBattleLoadoutModal(host, snapshot);
    self.drawRenameBattleReportModal(host);
    self.drawDeleteBattleReportModal(host);
}

fn drawBattleStatsSingle(
    self: *Combat,
    host: *core.Host,
    avail_w: f32,
    running: bool,
    blocked: bool,
    pre: BattleStatsState.ExportPreState,
    stored_reports: []const BattleStatsState.StoredReport,
    mem_records: []const BattleStatsState.BattleRecord,
    has_stored: bool,
    report_count: usize,
    active_stored: ?*const BattleStatsState.StoredReport,
    active_summary: ?*const BattleStatsState.BattleSummary,
    tz_offset: i32,
    locale: game.Assets.Locale,
    english: bool,
) void {
    const summary = active_summary orelse {
        const empty_card = gui.pyrois_gui_v9_begin_hairline_card("dps_empty_card", false, 22, 20, avail_w, 0);
        defer gui.pyrois_gui_v9_end_hairline_card();
        if (empty_card) {
            gui.pyrois_gui_v9_section_label(tr("暂无战斗测试报告", "No Battle Reports Yet"));
            gui.pyrois_gui_v9_vgap(8);
            if (!running) {
                gui.pyrois_gui_v9_muted_text_sized(tr("开启右上角「开启伤害监控」并启动服务器后，每次完成木桩练习、危局试炼或危局绝境（可选 VR 训练）结算时，系统会自动保存带起止时间戳的单局报告，支持重命名与双局对比。", "Enable Monitor DPS above and start the server to auto-save timestamped reports for Practice Dummy and Deadly Assault (plus optional VR Training), with rename and A/B compare."), 15.0);
            } else {
                gui.pyrois_gui_v9_muted_text_sized(tr("开启右上角「开启伤害监控」并在木桩练习、危局试炼或危局绝境完成战斗结算后，单局 DPS 报告会自动出现在此处。", "Enable Monitor DPS above and finish a Practice Dummy or Deadly Assault run to record its per-match DPS report here."), 15.0);
            }
        }
        return;
    };

    // Report selector + management action bar
    {
        const ren_lbl = tr("重命名", "Rename");
        const del_lbl = tr("删除", "Delete");
        const copy_lbl = tr("复制", "Copy");
        const exp_lbl = tr("导出文本", "Export .txt");
        const save_lbl = tr("存为配装", "Save loadout");
        const gap_px = gui.pyrois_gui_v9_px(8);

        var actions_w: f32 =
            gui.pyrois_gui_v9_measure_button_w(copy_lbl, 60, 32) + gap_px +
            gui.pyrois_gui_v9_measure_button_w(exp_lbl, 82, 32) + gap_px +
            gui.pyrois_gui_v9_measure_button_w(save_lbl, 86, 32);
        if (has_stored) {
            actions_w += gui.pyrois_gui_v9_measure_button_w(ren_lbl, 68, 32) + gap_px +
                gui.pyrois_gui_v9_measure_button_w(del_lbl, 58, 32) + gap_px;
        }

        const combo_w = std.math.clamp(avail_w - actions_w - gui.pyrois_gui_v9_px(16), gui.pyrois_gui_v9_px(200), gui.pyrois_gui_v9_px(500));

        var preview_buf: [200]u8 = undefined;
        const preview_title = if (active_stored) |st| st.titleSlice() else "";
        const preview = BattleStatsState.formatReportDisplayLabel(&preview_buf, preview_title, summary, battleSummaryModeLabel(summary), tz_offset);
        if (gui.pyrois_gui_v9_combo_trigger("battle_slot_combo", preview, combo_w, 32, report_count == 0, tr("尚无战斗记录", "No battle reports"))) {
            gui.pyrois_gui_open_popup("battle_slot_popup");
        }
        if (gui.pyrois_gui_v9_begin_combo_popup("battle_slot_popup", @max(combo_w, gui.pyrois_gui_v9_px(380)), 320)) {
            defer gui.pyrois_gui_v9_end_combo_popup();
            if (has_stored) {
                for (stored_reports, 0..) |*rep, i| {
                    var item_buf: [220]u8 = undefined;
                    var sel_buf: [256]u8 = undefined;
                    const disp = BattleStatsState.formatReportDisplayLabel(&item_buf, rep.titleSlice(), &rep.record.summary, battleSummaryModeLabel(&rep.record.summary), tz_offset);
                    const item_lbl = i18n.bufPrintTruncateZ(&sel_buf, "{s}###strep_{d}", .{ disp, i });
                    if (gui.pyrois_gui_selectable(item_lbl, self.battle_stats.selected_stored_index == i)) {
                        self.battle_stats.selectStoredIndex(i) catch {};
                        self.clearFeedback();
                    }
                }
            } else {
                for (mem_records, 0..) |*rec, i| {
                    var item_buf: [220]u8 = undefined;
                    var sel_buf: [256]u8 = undefined;
                    const disp = BattleStatsState.formatReportDisplayLabel(&item_buf, "", &rec.summary, battleSummaryModeLabel(&rec.summary), tz_offset);
                    const item_lbl = i18n.bufPrintTruncateZ(&sel_buf, "{s}###bslot_{d}", .{ disp, i });
                    if (gui.pyrois_gui_selectable(item_lbl, self.battle_stats.selected_battle_index == i)) {
                        self.battle_stats.selectBattleIndex(i) catch {};
                    }
                }
            }
        }

        gui.pyrois_gui_same_line();
        gui.pyrois_gui_v9_align_right_in_px(avail_w, actions_w);

        if (has_stored) {
            if (gui.pyrois_gui_v9_button("dps_rename", ren_lbl, if (blocked) .disabled else .secondary, 68, 32, if (blocked) tr("后台操作进行中", "Operation in progress") else null)) {
                self.battle_stats.prepareRenameDraft();
                self.rename_report_modal_requested = true;
            }
            gui.pyrois_gui_v9_same_line_gap(8);
            if (gui.pyrois_gui_v9_button("dps_delete", del_lbl, if (blocked) .disabled else .danger_ghost, 58, 32, if (blocked) tr("后台操作进行中", "Operation in progress") else null)) {
                self.delete_report_modal_requested = true;
            }
            gui.pyrois_gui_v9_same_line_gap(8);
        }

        if (gui.pyrois_gui_v9_button("dps_copy", copy_lbl, .subtle, 60, 32, null)) {
            self.copyBattleSummary(host.allocator, summary);
        }
        gui.pyrois_gui_v9_same_line_gap(8);
        const exp_disabled = !pre.can_export_report or blocked;
        if (gui.pyrois_gui_v9_button("dps_export", exp_lbl, if (exp_disabled) .disabled else .secondary, 82, 32, if (blocked) tr("后台操作进行中", "Operation in progress") else null)) {
            self.exportBattleReport(host);
        }
        gui.pyrois_gui_v9_same_line_gap(8);
        const save_disabled = !pre.can_save_loadout or blocked;
        const save_reason: ?[*:0]const u8 = if (blocked)
            tr("后台操作进行中", "Operation in progress")
        else if (!pre.can_save_loadout)
            tr("本场未捕获角色配装快照", "No loadout snapshot captured")
        else
            null;
        if (gui.pyrois_gui_v9_button("dps_save_loadout", save_lbl, if (save_disabled) .disabled else .primary, 86, 32, save_reason)) {
            self.save_battle_modal_requested = true;
        }
    }

    gui.pyrois_gui_v9_vgap(10);

    const kpi_gap = gui.pyrois_gui_v9_px(12);
    const card_w = @max(gui.pyrois_gui_v9_px(140), (avail_w - kpi_gap * 2) / 3.0);
    const split = BattleStatsState.teamDamageSplit(summary);

    var dmg_buf: [40]u8 = undefined;
    var dmg_full: [40]u8 = undefined;
    var dps_buf: [40]u8 = undefined;
    var dps_full: [40]u8 = undefined;
    var dur_buf: [40]u8 = undefined;
    var tr_tip_buf: [64]u8 = undefined;
    const dmg_str = i18n.formatDamageCompact(&dmg_buf, summary.total_damage);
    const dmg_tip = i18n.bufPrintTruncateZ(&dmg_full, "{d}", .{summary.total_damage});
    const dps_str = i18n.formatDamageCompact(&dps_buf, summary.total_dps);
    const dps_tip = i18n.bufPrintTruncateZ(&dps_full, "{d}", .{summary.total_dps});
    const secs = summary.duration_ms / 1000;
    const ms = summary.duration_ms % 1000;
    const dur_str = i18n.bufPrintTruncateZ(&dur_buf, "{d}.{d:0>3}s", .{ secs, ms });
    const tr_tip_str = BattleStatsState.formatTimeRangeWithOffset(&tr_tip_buf, summary.started_unix_ms, summary.ended_unix_ms, tz_offset);
    const dur_tip: ?[*:0]const u8 = if (tr_tip_str.len > 0) tr_tip_str.ptr else null;

    {
        const c1 = gui.pyrois_gui_v9_begin_hairline_card("dps_kpi_1", false, 18, 12, card_w, 0);
        defer gui.pyrois_gui_v9_end_hairline_card();
        if (c1) gui.pyrois_gui_v9_hero_metric(tr("总伤害", "Total DMG"), dmg_str, dmg_tip, gui.pyrois_gui_v9_avail_width());
    }
    gui.pyrois_gui_v9_same_line_gap(12);
    {
        const c2 = gui.pyrois_gui_v9_begin_hairline_card("dps_kpi_2", false, 18, 12, card_w, 0);
        defer gui.pyrois_gui_v9_end_hairline_card();
        if (c2) gui.pyrois_gui_v9_hero_metric(tr("全队 DPS", "Team DPS"), dps_str, dps_tip, gui.pyrois_gui_v9_avail_width());
    }
    gui.pyrois_gui_v9_same_line_gap(12);
    {
        const c3 = gui.pyrois_gui_v9_begin_hairline_card("dps_kpi_3", false, 18, 12, card_w, 0);
        defer gui.pyrois_gui_v9_end_hairline_card();
        if (c3) gui.pyrois_gui_v9_hero_metric(tr("战斗时长", "Duration"), dur_str, dur_tip, gui.pyrois_gui_v9_avail_width());
    }

    if (BattleStatsState.hasRawDamageBreakdown(summary) and split.total_damage > 0) {
        gui.pyrois_gui_v9_vgap(10);
        var left_lbl: [64]u8 = undefined;
        var right_lbl: [64]u8 = undefined;
        var tip_buf: [320]u8 = undefined;
        const l_txt = i18n.formatTruncate(&left_lbl, "直伤 {d}.{d}%", "Direct {d}.{d}%", .{
            split.direct_pct_x10 / 10,
            split.direct_pct_x10 % 10,
        });
        const r_txt = i18n.formatTruncate(&right_lbl, "异常与紊乱 {d}.{d}%", "Anomaly & Disorder {d}.{d}%", .{
            split.anomaly_pct_x10 / 10,
            split.anomaly_pct_x10 % 10,
        });
        gui.pyrois_gui_v9_split_legend(l_txt, r_txt, 24);
        gui.pyrois_gui_v9_vgap(4);
        const direct_ratio: f32 = @as(f32, @floatFromInt(split.direct_pct_x10)) / 1000.0;
        const tip_txt = formatBarTooltip(&tip_buf, summary, split, english);
        gui.pyrois_gui_v9_dual_bar_tip("battle_team_split", direct_ratio, avail_w, 12.0, tip_txt);
    }

    gui.pyrois_gui_v9_vgap(10);
    gui.pyrois_gui_v9_hairline(false);
    gui.pyrois_gui_v9_vgap(2);

    // Member breakdown table (tightened column spacing & enlarged typography)
    const titles = [_][*:0]const u8{
        tr("成员", "Member"),
        tr("总伤害", "Total DMG"),
        tr("DPS", "DPS"),
        tr("占比", "Share"),
        tr("直伤 / 异常", "Direct / Anom"),
    };
    const fracs = [_]f32{ 0.18, 0.17, 0.18, 0.17, 0.30 };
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
        const is_sel = (self.battle_stats.selected_member_index == i);
        if (gui.pyrois_gui_v9_table_row(i18n.bufPrintTruncateZ(&id_buf, "bs_mem_{d}", .{i}), avail_w, 44.0, &fracs, &rights, &cells, 5, is_sel, true)) {
            self.battle_stats.selectMemberIndex(i) catch {};
        }
    }

    // Selected member Top 5 skills & Anomaly breakdown
    if (self.battle_stats.selectedMember()) |member| {
        gui.pyrois_gui_v9_vgap(12);
        const well_open = gui.pyrois_gui_v9_begin_soft_well("dps_member_detail", 18, 14, 0);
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
                    const sname: [:0]const u8 = if (cat) |c| blk: {
                        if (c.resolveSkillLabel(sk.skill_id, locale)) |l| break :blk i18n.bufPrintTruncateZ(&sname_buf, "{s}", .{l});
                        const fallback_type: u32 = if (c.findAvatarSkillName(sk.skill_id)) |row| inner: {
                            const mapped = core.BattleHistory.avatarSkillTypeToFallbackKind(row.skill_type);
                            break :inner if (mapped != 0) mapped else sk.skill_type;
                        } else sk.skill_type;
                        break :blk formatSkillFallbackLocalized(&sname_buf, sk.skill_id, fallback_type, english);
                    } else formatSkillFallbackLocalized(&sname_buf, sk.skill_id, sk.skill_type, english);
                    const sdmg = i18n.formatDamageCompact(&sdmg_buf, sk.damage);
                    const spct = i18n.bufPrintTruncateZ(&spct_buf, "{d}.{d}%", .{ sk.pct_of_member_x10 / 10, sk.pct_of_member_x10 % 10 });
                    const scells = [_][*:0]const u8{ sname, sdmg, spct };
                    _ = gui.pyrois_gui_v9_table_row(i18n.bufPrintTruncateZ(&sid_buf, "sk_r_{d}", .{si}), inner_w, 32.0, &sk_fracs, &sk_rights, &scells, 3, false, true);
                }
            }

            const anomalies = member.topAnomalies();
            if (anomalies.len > 0) {
                gui.pyrois_gui_v9_vgap(12);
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
                    _ = gui.pyrois_gui_v9_table_row(i18n.bufPrintTruncateZ(&aid_buf, "an_r_{d}", .{ai}), inner_w, 32.0, &an_fracs, &an_rights, &acells, 3, false, true);
                }
            }
        }
    }
}

fn drawBattleStatsCompare(
    self: *Combat,
    avail_w: f32,
    stored_reports: []const BattleStatsState.StoredReport,
    mem_records: []const BattleStatsState.BattleRecord,
    has_stored: bool,
    report_count: usize,
    tz_offset: i32,
    locale: game.Assets.Locale,
    english: bool,
) void {
    if (report_count < 2) {
        const empty_card = gui.pyrois_gui_v9_begin_hairline_card("dps_cmp_empty", false, 22, 20, avail_w, 0);
        defer gui.pyrois_gui_v9_end_hairline_card();
        if (empty_card) {
            gui.pyrois_gui_v9_section_label(tr("双局对比需要至少 2 份战报", "Compare Mode Requires at Least 2 Reports"));
            gui.pyrois_gui_v9_vgap(8);
            gui.pyrois_gui_v9_muted_text_sized(tr("开启右上角「开启伤害监控」并在木桩练习、危局试炼或危局绝境完成 2 局测试后，可任选两局对比总伤害、全队 DPS、时长与各成员输出变化。", "Enable Monitor DPS above and complete at least 2 monitored runs to compare Total DMG, Team DPS, duration, and per-agent deltas side by side."), 15.0);
        }
        return;
    }

    const idx_a_ptr: *usize = &self.battle_stats.compare_a_index;
    const idx_b_ptr: *usize = &self.battle_stats.compare_b_index;
    if (idx_a_ptr.* >= report_count) idx_a_ptr.* = report_count - 1;
    if (idx_b_ptr.* >= report_count) idx_b_ptr.* = 0;

    const getTitle = struct {
        fn call(idx: usize, has_st: bool, st: []const BattleStatsState.StoredReport) []const u8 {
            return if (has_st) st[idx].titleSlice() else "";
        }
    }.call;
    const getSummary = struct {
        fn call(idx: usize, has_st: bool, st: []const BattleStatsState.StoredReport, mr: []const BattleStatsState.BattleRecord) *const BattleStatsState.BattleSummary {
            return if (has_st) &st[idx].record.summary else &mr[idx].summary;
        }
    }.call;

    // A / B Selector bar + Swap button
    {
        const swap_lbl = tr("对调 A/B", "Swap A/B");
        const swap_w = gui.pyrois_gui_v9_measure_button_w(swap_lbl, 80, 34);
        const gap_px = gui.pyrois_gui_v9_px(10);
        const badge_a_lbl = tr("基准 A", "Base A");
        const badge_b_lbl = tr("对照 B", "Run B");
        const badge_a_w = gui.pyrois_gui_v9_measure_badge_w(badge_a_lbl);
        const badge_b_w = gui.pyrois_gui_v9_measure_badge_w(badge_b_lbl);
        const pair_budget = @max(gui.pyrois_gui_v9_px(320), avail_w - swap_w - badge_a_w - badge_b_w - gap_px * 4);
        const combo_w = pair_budget * 0.5;

        const sum_a = getSummary(idx_a_ptr.*, has_stored, stored_reports, mem_records);
        const sum_b = getSummary(idx_b_ptr.*, has_stored, stored_reports, mem_records);
        var pa_buf: [200]u8 = undefined;
        var pb_buf: [200]u8 = undefined;
        const pa_lbl = BattleStatsState.formatReportDisplayLabel(&pa_buf, getTitle(idx_a_ptr.*, has_stored, stored_reports), sum_a, battleSummaryModeLabel(sum_a), tz_offset);
        const pb_lbl = BattleStatsState.formatReportDisplayLabel(&pb_buf, getTitle(idx_b_ptr.*, has_stored, stored_reports), sum_b, battleSummaryModeLabel(sum_b), tz_offset);

        _ = gui.pyrois_gui_v9_badge_vc(badge_a_lbl, .muted, 34);
        gui.pyrois_gui_v9_same_line_gap(6);
        if (gui.pyrois_gui_v9_combo_trigger("cmp_a_combo", pa_lbl, combo_w, 34, false, null)) {
            gui.pyrois_gui_open_popup("cmp_a_popup");
        }
        if (gui.pyrois_gui_v9_begin_combo_popup("cmp_a_popup", @max(combo_w, gui.pyrois_gui_v9_px(340)), 300)) {
            defer gui.pyrois_gui_v9_end_combo_popup();
            for (0..report_count) |i| {
                const s = getSummary(i, has_stored, stored_reports, mem_records);
                var ib: [200]u8 = undefined;
                var sb: [240]u8 = undefined;
                const d = BattleStatsState.formatReportDisplayLabel(&ib, getTitle(i, has_stored, stored_reports), s, battleSummaryModeLabel(s), tz_offset);
                if (gui.pyrois_gui_selectable(i18n.bufPrintTruncateZ(&sb, "{s}###cmpa_{d}", .{ d, i }), idx_a_ptr.* == i)) {
                    idx_a_ptr.* = i;
                }
            }
        }

        gui.pyrois_gui_v9_same_line_gap(10);
        _ = gui.pyrois_gui_v9_badge_vc(badge_b_lbl, .focus, 34);
        gui.pyrois_gui_v9_same_line_gap(6);
        if (gui.pyrois_gui_v9_combo_trigger("cmp_b_combo", pb_lbl, combo_w, 34, false, null)) {
            gui.pyrois_gui_open_popup("cmp_b_popup");
        }
        if (gui.pyrois_gui_v9_begin_combo_popup("cmp_b_popup", @max(combo_w, gui.pyrois_gui_v9_px(340)), 300)) {
            defer gui.pyrois_gui_v9_end_combo_popup();
            for (0..report_count) |i| {
                const s = getSummary(i, has_stored, stored_reports, mem_records);
                var ib: [200]u8 = undefined;
                var sb: [240]u8 = undefined;
                const d = BattleStatsState.formatReportDisplayLabel(&ib, getTitle(i, has_stored, stored_reports), s, battleSummaryModeLabel(s), tz_offset);
                if (gui.pyrois_gui_selectable(i18n.bufPrintTruncateZ(&sb, "{s}###cmpb_{d}", .{ d, i }), idx_b_ptr.* == i)) {
                    idx_b_ptr.* = i;
                }
            }
        }

        gui.pyrois_gui_same_line();
        gui.pyrois_gui_v9_align_right_in_px(avail_w, swap_w);
        if (gui.pyrois_gui_v9_button("cmp_swap_btn", swap_lbl, .secondary, 80, 34, null)) {
            const tmp = idx_a_ptr.*;
            idx_a_ptr.* = idx_b_ptr.*;
            idx_b_ptr.* = tmp;
        }
    }

    const sum_a = getSummary(idx_a_ptr.*, has_stored, stored_reports, mem_records);
    const sum_b = getSummary(idx_b_ptr.*, has_stored, stored_reports, mem_records);
    const cmp = BattleStatsState.computeComparison(sum_a, sum_b);

    gui.pyrois_gui_v9_vgap(10);

    // 3 Delta KPI Cards
    const kpi_gap = gui.pyrois_gui_v9_px(12);
    const card_w = @max(gui.pyrois_gui_v9_px(160), (avail_w - kpi_gap * 2) / 3.0);

    {
        var d_buf: [64]u8 = undefined;
        var p_buf: [80]u8 = undefined;
        var a_s: [32]u8 = undefined;
        var b_s: [32]u8 = undefined;
        const delta_txt = formatSignedDamageDelta(&d_buf, cmp.total_damage, true);
        const pair_txt = i18n.bufPrintTruncateZ(&p_buf, "A {s}  vs  B {s}", .{
            i18n.formatDamageCompact(&a_s, cmp.total_damage.a),
            i18n.formatDamageCompact(&b_s, cmp.total_damage.b),
        });
        const tone: gui.StatusTone = if (cmp.total_damage.delta > 0) .active else if (cmp.total_damage.delta < 0) .failure else .neutral;
        const c1 = gui.pyrois_gui_v9_begin_hairline_card("cmp_kpi_1", false, 18, 12, card_w, 0);
        defer gui.pyrois_gui_v9_end_hairline_card();
        if (c1) gui.pyrois_gui_v9_compare_metric(tr("总伤害变化 (B vs A)", "Total DMG (B vs A)"), pair_txt, delta_txt, tone, null, gui.pyrois_gui_v9_avail_width());
    }
    gui.pyrois_gui_v9_same_line_gap(12);
    {
        var d_buf: [64]u8 = undefined;
        var p_buf: [80]u8 = undefined;
        var a_s: [32]u8 = undefined;
        var b_s: [32]u8 = undefined;
        const delta_txt = formatSignedDamageDelta(&d_buf, cmp.total_dps, true);
        const pair_txt = i18n.bufPrintTruncateZ(&p_buf, "A {s}  vs  B {s}", .{
            i18n.formatDamageCompact(&a_s, cmp.total_dps.a),
            i18n.formatDamageCompact(&b_s, cmp.total_dps.b),
        });
        const tone: gui.StatusTone = if (cmp.total_dps.delta > 0) .active else if (cmp.total_dps.delta < 0) .failure else .neutral;
        const c2 = gui.pyrois_gui_v9_begin_hairline_card("cmp_kpi_2", false, 18, 12, card_w, 0);
        defer gui.pyrois_gui_v9_end_hairline_card();
        if (c2) gui.pyrois_gui_v9_compare_metric(tr("全队 DPS 变化 (B vs A)", "Team DPS (B vs A)"), pair_txt, delta_txt, tone, null, gui.pyrois_gui_v9_avail_width());
    }
    gui.pyrois_gui_v9_same_line_gap(12);
    {
        var d_buf: [64]u8 = undefined;
        var p_buf: [80]u8 = undefined;
        const delta_txt = formatSignedDurationDelta(&d_buf, cmp.duration_ms);
        const pair_txt = i18n.bufPrintTruncateZ(&p_buf, "A {d}.{d:0>2}s  vs  B {d}.{d:0>2}s", .{
            cmp.duration_ms.a / 1000,
            (cmp.duration_ms.a % 1000) / 10,
            cmp.duration_ms.b / 1000,
            (cmp.duration_ms.b % 1000) / 10,
        });
        // Shorter clear duration is highlighted green; longer duration neutral/amber.
        const tone: gui.StatusTone = if (cmp.duration_ms.delta < 0) .active else if (cmp.duration_ms.delta > 0) .pending else .neutral;
        const c3 = gui.pyrois_gui_v9_begin_hairline_card("cmp_kpi_3", false, 18, 12, card_w, 0);
        defer gui.pyrois_gui_v9_end_hairline_card();
        if (c3) gui.pyrois_gui_v9_compare_metric(tr("战斗时长变化 (B vs A)", "Duration (B vs A)"), pair_txt, delta_txt, tone, null, gui.pyrois_gui_v9_avail_width());
    }

    // Stacked A & B Direct vs Anomaly dual bars with hover tooltips
    if ((BattleStatsState.hasRawDamageBreakdown(sum_a) and cmp.split_a.total_damage > 0) or
        (BattleStatsState.hasRawDamageBreakdown(sum_b) and cmp.split_b.total_damage > 0))
    {
        gui.pyrois_gui_v9_vgap(10);
        const bar_card = gui.pyrois_gui_v9_begin_soft_well("cmp_bars_well", 16, 12, 0);
        defer gui.pyrois_gui_v9_end_soft_well();
        if (bar_card) {
            const inner_w = gui.pyrois_gui_v9_avail_width();
            var la: [64]u8 = undefined;
            var ra: [64]u8 = undefined;
            var tip_a: [320]u8 = undefined;
            gui.pyrois_gui_v9_split_legend(
                i18n.formatTruncate(&la, "基准 A · 直伤 {d}.{d}%", "Base A · Direct {d}.{d}%", .{ cmp.split_a.direct_pct_x10 / 10, cmp.split_a.direct_pct_x10 % 10 }),
                i18n.formatTruncate(&ra, "异常与紊乱 {d}.{d}%", "Anomaly {d}.{d}%", .{ cmp.split_a.anomaly_pct_x10 / 10, cmp.split_a.anomaly_pct_x10 % 10 }),
                22,
            );
            gui.pyrois_gui_v9_vgap(3);
            gui.pyrois_gui_v9_dual_bar_tip("cmp_bar_a", @as(f32, @floatFromInt(cmp.split_a.direct_pct_x10)) / 1000.0, inner_w, 10.0, formatBarTooltip(&tip_a, sum_a, cmp.split_a, english));

            gui.pyrois_gui_v9_vgap(8);
            var lb: [64]u8 = undefined;
            var rb: [64]u8 = undefined;
            var tip_b: [320]u8 = undefined;
            gui.pyrois_gui_v9_split_legend(
                i18n.formatTruncate(&lb, "对照 B · 直伤 {d}.{d}%", "Run B · Direct {d}.{d}%", .{ cmp.split_b.direct_pct_x10 / 10, cmp.split_b.direct_pct_x10 % 10 }),
                i18n.formatTruncate(&rb, "异常与紊乱 {d}.{d}%", "Anomaly {d}.{d}%", .{ cmp.split_b.anomaly_pct_x10 / 10, cmp.split_b.anomaly_pct_x10 % 10 }),
                22,
            );
            gui.pyrois_gui_v9_vgap(3);
            gui.pyrois_gui_v9_dual_bar_tip("cmp_bar_b", @as(f32, @floatFromInt(cmp.split_b.direct_pct_x10)) / 1000.0, inner_w, 10.0, formatBarTooltip(&tip_b, sum_b, cmp.split_b, english));
        }
    }

    gui.pyrois_gui_v9_vgap(10);
    gui.pyrois_gui_v9_hairline(false);
    gui.pyrois_gui_v9_vgap(2);

    // Aligned Member A vs B table
    const titles = [_][*:0]const u8{
        tr("成员", "Member"),
        tr("基准 A (伤害 / DPS)", "Base A (DMG / DPS)"),
        tr("对照 B (伤害 / DPS)", "Run B (DMG / DPS)"),
        tr("伤害变化", "DMG Delta"),
        tr("DPS 变化", "DPS Delta"),
    };
    const fracs = [_]f32{ 0.13, 0.23, 0.22, 0.22, 0.20 };
    const rights = [_]bool{ false, true, true, true, true };
    gui.pyrois_gui_v9_table_header(&titles, &fracs, &rights, 5, avail_w);

    for (cmp.memberSlice(), 0..) |row, ri| {
        var id_buf: [24]u8 = undefined;
        var nm_buf: [64]u8 = undefined;
        var a_col: [64]u8 = undefined;
        var b_col: [64]u8 = undefined;
        var dd_col: [64]u8 = undefined;
        var dps_col: [64]u8 = undefined;
        var ad_s: [32]u8 = undefined;
        var ap_s: [32]u8 = undefined;
        var bd_s: [32]u8 = undefined;
        var bp_s: [32]u8 = undefined;

        const member_name: [:0]const u8 = if (row.is_buddy)
            (Names.lookupLocale(.buddy, row.id, locale) orelse i18n.bufPrintTruncateZ(&nm_buf, "#{d}", .{row.id}))
        else
            (Names.lookupLocale(.avatar, row.id, locale) orelse i18n.bufPrintTruncateZ(&nm_buf, "#{d}", .{row.id}));
        const a_txt: [:0]const u8 = if (row.present_a)
            i18n.bufPrintTruncateZ(&a_col, "{s} / {s}", .{ i18n.formatDamageCompact(&ad_s, row.damage.a), i18n.formatDamageCompact(&ap_s, row.dps.a) })
        else
            "—";
        const b_txt: [:0]const u8 = if (row.present_b)
            i18n.bufPrintTruncateZ(&b_col, "{s} / {s}", .{ i18n.formatDamageCompact(&bd_s, row.damage.b), i18n.formatDamageCompact(&bp_s, row.dps.b) })
        else
            "—";
        const dmg_delta_txt: [:0]const u8 = if (row.present_a and row.present_b)
            formatSignedDamageDelta(&dd_col, row.damage, true)
        else if (row.present_b)
            tr("仅对照局 B", "Run B only")
        else
            tr("仅基准局 A", "Base A only");
        const dps_delta_txt: [:0]const u8 = if (row.present_a and row.present_b)
            formatSignedDamageDelta(&dps_col, row.dps, true)
        else
            "—";

        const cells = [_][*:0]const u8{ member_name, a_txt, b_txt, dmg_delta_txt, dps_delta_txt };
        _ = gui.pyrois_gui_v9_table_row(i18n.bufPrintTruncateZ(&id_buf, "cmp_m_{d}", .{ri}), avail_w, 42.0, &fracs, &rights, &cells, 5, false, true);
    }
}

fn drawRenameBattleReportModal(self: *Combat, host: *core.Host) void {
    const popup_id = tr("重命名战报###rename_battle_report", "Rename Battle Report###rename_battle_report");
    if (self.rename_report_modal_requested) {
        self.rename_report_modal_requested = false;
        gui.pyrois_gui_open_popup(popup_id);
    }
    var open = true;
    if (!gui.pyrois_gui_begin_sized_popup(popup_id, 460, 0, &open)) return;
    defer gui.pyrois_gui_end_popup();

    gui.pyrois_gui_text(tr("为本场测试报告设置自定义名称（留空则仅以起止时间戳区分）。", "Set a custom title for this report (leave empty to display timestamp only)."));
    gui.pyrois_gui_v9_vgap(6);
    _ = gui.pyrois_gui_input_text(tr("战报名称", "Report title"), &self.battle_stats.rename_buf, self.battle_stats.rename_buf.len + 1);
    const trimmed = std.mem.trim(u8, self.battle_stats.renameDraftSlice(), " \t");
    const title_ok = if (core.BattleHistory.validateReportTitle(trimmed)) |_| true else |_| false;
    if (!title_ok) {
        gui.pyrois_gui_v9_status_dot_text(tr("名称最多 64 字节且不可含控制字符。", "Max 64 UTF-8 bytes; no control characters."), .failure, false);
    }
    gui.pyrois_gui_v9_vgap(8);
    if (gui.pyrois_gui_v9_button("ren_br_cancel", tr("取消", "Cancel"), .secondary, 84, 32, null)) {
        gui.pyrois_gui_close_popup();
    }
    gui.pyrois_gui_v9_same_line_gap(8);
    if (gui.pyrois_gui_v9_button("ren_br_save", tr("保存名称", "Save title"), if (title_ok) .primary else .disabled, 96, 32, if (!title_ok) tr("名称不合法", "Invalid title") else null)) {
        self.ensureDirs(host);
        if (self.reports_dir) |dir| {
            self.battle_stats.renameSelectedStored(host.allocator, host.io, dir, trimmed) catch |err| {
                var ebuf_zh: [160]u8 = undefined;
                var ebuf_en: [160]u8 = undefined;
                self.setFeedback(.battle_stats, false, i18n.bufPrintTruncateZ(&ebuf_zh, "重命名战报失败：{t}", .{err}), i18n.bufPrintTruncateZ(&ebuf_en, "Failed to rename report: {t}", .{err}));
                return;
            };
            self.setFeedback(.battle_stats, true, "已更新战报名称。", "Report title updated.");
            gui.pyrois_gui_close_popup();
        }
    }
}

fn drawDeleteBattleReportModal(self: *Combat, host: *core.Host) void {
    const popup_id = tr("删除战报###delete_battle_report", "Delete Battle Report###delete_battle_report");
    if (self.delete_report_modal_requested) {
        self.delete_report_modal_requested = false;
        gui.pyrois_gui_open_popup(popup_id);
    }
    var open = true;
    if (!gui.pyrois_gui_begin_sized_popup(popup_id, 460, 0, &open)) return;
    defer gui.pyrois_gui_end_popup();

    if (self.battle_stats.selectedStoredReport()) |rep| {
        var lbl_buf: [200]u8 = undefined;
        const lbl = BattleStatsState.formatReportDisplayLabel(&lbl_buf, rep.titleSlice(), &rep.record.summary, battleSummaryModeLabel(&rep.record.summary), BattleStatsState.localTimezoneOffsetMinutes());
        gui.pyrois_gui_text_wrapped(lbl.ptr, lbl.len);
        gui.pyrois_gui_v9_vgap(4);
        gui.pyrois_gui_v9_muted_text(tr("将从本地 battle-reports 目录永久删除该战报文件，此操作不可撤销。", "Permanently deletes this report from battle-reports. This cannot be undone."));
    }
    gui.pyrois_gui_v9_vgap(8);
    if (gui.pyrois_gui_v9_button("del_br_cancel", tr("取消", "Cancel"), .secondary, 84, 32, null)) {
        gui.pyrois_gui_close_popup();
    }
    gui.pyrois_gui_v9_same_line_gap(8);
    if (gui.pyrois_gui_v9_button("del_br_confirm", tr("确认删除", "Delete"), .danger, 96, 32, null)) {
        self.ensureDirs(host);
        if (self.reports_dir) |dir| {
            self.battle_stats.deleteSelectedStored(host.allocator, host.io, dir) catch |err| {
                var ebuf_zh: [160]u8 = undefined;
                var ebuf_en: [160]u8 = undefined;
                self.setFeedback(.battle_stats, false, i18n.bufPrintTruncateZ(&ebuf_zh, "删除战报失败：{t}", .{err}), i18n.bufPrintTruncateZ(&ebuf_en, "Failed to delete report: {t}", .{err}));
                return;
            };
            self.setFeedback(.battle_stats, true, "已删除战报。", "Battle report deleted.");
            gui.pyrois_gui_close_popup();
        }
    }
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
                    self.setFeedback(.battle_stats, false, i18n.bufPrintTruncateZ(&ebuf_zh, "保存配装方案失败：{t}", .{err}), i18n.bufPrintTruncateZ(&ebuf_en, "Failed to save loadout: {t}", .{err}));
                    return;
                };
                self.library_loaded = true;
                self.setFeedback(.battle_stats, true, "已保存为配装方案。", "Saved as loadout preset.");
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
        self.setFeedback(.battle_stats, false, i18n.bufPrintTruncateZ(&ebuf_zh, "复制战报失败：{t}", .{err}), i18n.bufPrintTruncateZ(&ebuf_en, "Failed to format report: {t}", .{err}));
        return;
    };
    out.writer.writeByte(0) catch return;
    const written = out.written();
    gui.pyrois_gui_set_clipboard_text(@ptrCast(written[0 .. written.len - 1 :0].ptr));
    self.setFeedback(.battle_stats, true, "已复制战报到剪贴板。", "Copied battle report to clipboard.");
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
        var resolved_type = skill_type;
        if (Names.activeCatalog()) |cat| {
            if (cat.resolveSkillLabel(skill_id, cl.locale)) |lbl| {
                if (lbl.len != 0) return core.BattleHistory.copyTruncated(buf, lbl);
            }
            if (cat.findAvatarSkillName(skill_id)) |row| {
                const mapped = core.BattleHistory.avatarSkillTypeToFallbackKind(row.skill_type);
                if (mapped != 0) resolved_type = mapped;
            }
        }
        return core.BattleHistory.resolveSkillName(null, cl.locale, skill_id, resolved_type, buf);
    }
};

fn exportBattleReport(self: *Combat, host: *core.Host) void {
    const rec = self.battle_stats.selectedRecord() orelse return;
    self.ensureDirs(host);
    const dir = self.reports_dir orelse {
        self.setFeedback(.battle_stats, false, "无法确定战报输出目录。", "Cannot resolve battle report directory.");
        return;
    };
    std.Io.Dir.cwd().createDirPath(host.io, dir) catch |err| {
        var ebuf_zh: [160]u8 = undefined;
        var ebuf_en: [160]u8 = undefined;
        self.setFeedback(.battle_stats, false, i18n.bufPrintTruncateZ(&ebuf_zh, "创建战报目录失败：{t}", .{err}), i18n.bufPrintTruncateZ(&ebuf_en, "Failed to create report directory: {t}", .{err}));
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
        self.setFeedback(.battle_stats, false, i18n.bufPrintTruncateZ(&ebuf_zh, "导出战报失败：{t}", .{err}), i18n.bufPrintTruncateZ(&ebuf_en, "Failed to export battle report: {t}", .{err}));
        return;
    };
    self.setFeedback(.battle_stats, true, "已导出战报（.txt 与 .loadout.zon）至 battle-reports 目录。", "Exported .txt and .loadout.zon to battle-reports.");
}

// -----------------------------------------------------------------------------
// 4. Loadout Presets (`配装方案`)
// -----------------------------------------------------------------------------

fn weaponRankChar(weapon_id: u32) u8 {
    if (weapon_id >= 14000 and weapon_id < 14100) return 'A';
    return switch (weapon_id / 1000 % 10) {
        4 => 'S',
        3 => 'A',
        else => 'B',
    };
}

fn formatBpStat(buf: []u8, raw_bp: i64) [:0]const u8 {
    const neg = raw_bp < 0;
    const abs_v: u64 = if (neg) @intCast(-raw_bp) else @intCast(raw_bp);
    const rounded_tenths = (abs_v + 5) / 10;
    const whole = rounded_tenths / 10;
    const frac = rounded_tenths % 10;
    const sign: []const u8 = if (neg) "-" else "";
    if (frac == 0) return i18n.bufPrintTruncateZ(buf, "{s}{d}%", .{ sign, whole });
    return i18n.bufPrintTruncateZ(buf, "{s}{d}.{d}%", .{ sign, whole, frac });
}

fn formatEnergyRegen(buf: []u8, raw_hundredths: i64) [:0]const u8 {
    const neg = raw_hundredths < 0;
    const abs_v: u64 = if (neg) @intCast(-raw_hundredths) else @intCast(raw_hundredths);
    const sign: []const u8 = if (neg) "-" else "";
    return i18n.bufPrintTruncateZ(buf, "{s}{d}.{d:0>2}", .{ sign, abs_v / 100, abs_v % 100 });
}

fn formatSignedIntDelta(buf: []u8, diff: i64) [:0]const u8 {
    if (diff > 0) return i18n.bufPrintTruncateZ(buf, "+{d}", .{diff});
    return i18n.bufPrintTruncateZ(buf, "{d}", .{diff});
}

fn formatSignedBpDelta(buf: []u8, diff_bp: i64) [:0]const u8 {
    var inner: [32]u8 = undefined;
    const s = formatBpStat(&inner, @intCast(@abs(diff_bp)));
    if (diff_bp > 0) return i18n.bufPrintTruncateZ(buf, "+{s}", .{s});
    return i18n.bufPrintTruncateZ(buf, "-{s}", .{s});
}

fn formatSignedErDelta(buf: []u8, diff_h: i64) [:0]const u8 {
    var inner: [32]u8 = undefined;
    const s = formatEnergyRegen(&inner, @intCast(@abs(diff_h)));
    if (diff_h > 0) return i18n.bufPrintTruncateZ(buf, "+{s}", .{s});
    return i18n.bufPrintTruncateZ(buf, "-{s}", .{s});
}

fn coreRankLetter(core_level: u32) [:0]const u8 {
    return switch (core_level) {
        2 => "A",
        3 => "B",
        4 => "C",
        5 => "D",
        6 => "E",
        7 => "F",
        else => "0",
    };
}

fn matchesSearchQuery(search: []const u8, chs: ?[:0]const u8, en: ?[:0]const u8, id: u32) bool {
    const q = std.mem.trim(u8, search, " \t\r\n");
    if (q.len == 0) return true;
    if (chs) |n| if (std.ascii.findIgnoreCase(n, q) != null or std.mem.indexOf(u8, n, q) != null) return true;
    if (en) |n| if (std.ascii.findIgnoreCase(n, q) != null or std.mem.indexOf(u8, n, q) != null) return true;
    var buf: [32]u8 = undefined;
    const digits = i18n.bufPrintTruncate(&buf, "{d}", .{id});
    return std.mem.indexOf(u8, digits, q) != null;
}

fn drawAvatarStatPanel(
    avail_w: f32,
    catalog: ?*const game.Assets.TemplateBin.GuiCatalog,
    avatar_id: u32,
    live_avatar: ?game.Player.Avatar,
    weapon_input: ?game.Battle.WeaponInput,
    disc_inputs: []const game.Battle.DiscInput,
    locale: game.Assets.Locale,
) void {
    const cat = catalog orelse return;
    const stats = LoadoutState.computeAvatarStatsPreview(cat, avatar_id, live_avatar, weapon_input, disc_inputs) orelse return;

    const well_open = gui.pyrois_gui_v9_begin_framed_well("lo_av_stats_well", 14, 10, 0);
    defer gui.pyrois_gui_v9_end_framed_well();
    if (!well_open) return;

    const inner_w = @max(gui.pyrois_gui_v9_px(220), @min(avail_w - gui.pyrois_gui_v9_px(28), gui.pyrois_gui_v9_avail_width()));
    const lv: u32 = if (live_avatar) |av| @max(av.level, 1) else 60;
    const core_lv: u32 = if (live_avatar) |av| std.math.clamp(av.skills.core, 1, 7) else 7;
    var meta_buf: [64]u8 = undefined;
    const meta_lbl = i18n.formatTruncate(&meta_buf, "Lv.{d} · 核心 {s}", "Lv.{d} · Core {s}", .{ lv, coreRankLetter(core_lv) });

    gui.pyrois_gui_v9_heading_label(tr("角色完整属性预览", "Character Stat Preview"));
    gui.pyrois_gui_same_line();
    gui.pyrois_gui_v9_align_right_in_px(inner_w, gui.pyrois_gui_v9_measure_badge_w(meta_lbl));
    _ = gui.pyrois_gui_v9_badge_vc(meta_lbl, .muted, 22);
    gui.pyrois_gui_v9_vgap(4);

    const StatEntry = struct { label: [:0]const u8, val: [32:0]u8 = @splat(0) };
    var entries: [20]StatEntry = undefined;
    var count: usize = 0;

    const pushInt = struct {
        fn add(arr: *[20]StatEntry, cnt: *usize, lbl: [:0]const u8, v: i64) void {
            if (cnt.* >= arr.len) return;
            arr[cnt.*] = .{ .label = lbl };
            _ = i18n.bufPrintTruncateZ(&arr[cnt.*].val, "{d}", .{v});
            cnt.* += 1;
        }
    }.add;
    const pushBp = struct {
        fn add(arr: *[20]StatEntry, cnt: *usize, lbl: [:0]const u8, v: i64) void {
            if (cnt.* >= arr.len) return;
            arr[cnt.*] = .{ .label = lbl };
            _ = formatBpStat(&arr[cnt.*].val, v);
            cnt.* += 1;
        }
    }.add;
    const pushEr = struct {
        fn add(arr: *[20]StatEntry, cnt: *usize, lbl: [:0]const u8, v: i64) void {
            if (cnt.* >= arr.len) return;
            arr[cnt.*] = .{ .label = lbl };
            _ = formatEnergyRegen(&arr[cnt.*].val, v);
            cnt.* += 1;
        }
    }.add;

    pushInt(&entries, &count, tr("生命值", "HP"), stats.hp_max);
    pushInt(&entries, &count, tr("攻击力", "ATK"), stats.atk);
    pushInt(&entries, &count, tr("防御力", "DEF"), stats.def);
    pushInt(&entries, &count, tr("冲击力", "Impact"), stats.impact);
    pushBp(&entries, &count, tr("暴击率", "CRIT Rate"), stats.crit_rate);
    pushBp(&entries, &count, tr("暴击伤害", "CRIT DMG"), stats.crit_dmg);
    pushInt(&entries, &count, tr("异常掌控", "Anomaly Mastery"), stats.anomaly_mastery);
    pushInt(&entries, &count, tr("异常精通", "Anomaly Prof."), stats.anomaly_proficiency);
    pushEr(&entries, &count, tr("能量自动回复", "Energy Regen"), stats.energy_regen);
    pushBp(&entries, &count, tr("穿透率", "PEN Ratio"), stats.pen_ratio);
    pushInt(&entries, &count, tr("穿透值", "PEN"), stats.pen_flat);
    if (stats.is_rupture_or_sheer) {
        pushInt(&entries, &count, tr("贯穿力", "Sheer Force"), stats.sheer_force);
    }
    if (stats.dmg_physical != 0) pushBp(&entries, &count, tr("物理伤害加成", "Physical DMG"), stats.dmg_physical);
    if (stats.dmg_fire != 0) pushBp(&entries, &count, tr("火属性伤害加成", "Fire DMG"), stats.dmg_fire);
    if (stats.dmg_ice != 0) pushBp(&entries, &count, tr("冰属性伤害加成", "Ice DMG"), stats.dmg_ice);
    if (stats.dmg_electric != 0) pushBp(&entries, &count, tr("电属性伤害加成", "Electric DMG"), stats.dmg_electric);
    if (stats.dmg_ether != 0) pushBp(&entries, &count, tr("以太伤害加成", "Ether DMG"), stats.dmg_ether);
    if (stats.dmg_wind != 0) pushBp(&entries, &count, tr("风属性伤害加成", "Wind DMG"), stats.dmg_wind);
    if (stats.dmg_all != 0) pushBp(&entries, &count, tr("全伤害加成", "All DMG"), stats.dmg_all);

    const cols: usize = if (inner_w >= gui.pyrois_gui_v9_px(420)) 3 else 2;
    const gap_px = gui.pyrois_gui_v9_px(14);
    const cell_w = @max(gui.pyrois_gui_v9_px(116), (inner_w - gap_px * @as(f32, @floatFromInt(cols - 1))) / @as(f32, @floatFromInt(cols)));

    for (entries[0..count], 0..) |*e, idx| {
        if (idx % cols != 0) {
            gui.pyrois_gui_v9_same_line_gap(14);
        } else if (idx > 0) {
            gui.pyrois_gui_v9_vgap(1);
        }
        gui.pyrois_gui_v9_stat_cell(e.label, std.mem.sliceTo(&e.val, 0), null, .neutral, cell_w);
    }

    const active_sets = stats.activeSets();
    if (active_sets.len > 0) {
        gui.pyrois_gui_v9_vgap(8);
        for (active_sets, 0..) |aset, si| {
            if (si > 0) gui.pyrois_gui_v9_same_line_gap(8);
            var s_name_buf: [64]u8 = undefined;
            var badge_buf: [96]u8 = undefined;
            const sname = Names.lookupLocale(.disc, aset.suit_id, locale) orelse i18n.bufPrintTruncateZ(&s_name_buf, "#{d}", .{aset.suit_id});
            const pieces_tier: u8 = if (aset.pieces >= 4) 4 else 2;
            const btxt = i18n.formatTruncate(&badge_buf, "{s} · {d}件套", "{s} · {d}pc", .{ sname, pieces_tier });
            _ = gui.pyrois_gui_v9_badge(btxt, if (pieces_tier >= 4) .focus else .muted);
        }
    }
}

fn drawStatDiffSection(
    width_px: f32,
    before: ?game.Battle.ComputedStats,
    after: ?game.Battle.ComputedStats,
) void {
    const b = before orelse return;
    const a = after orelse return;

    gui.pyrois_gui_v9_heading_label(tr("角色面板变化预览", "Live Character Stat Diff"));
    gui.pyrois_gui_v9_vgap(4);

    const Kind = enum { int, bp, er };
    const DiffRow = struct { label: [:0]const u8, after_val: i64, diff: i64, kind: Kind };
    var rows: [18]DiffRow = undefined;
    var n: usize = 0;

    const check = struct {
        fn push(arr: *[18]DiffRow, cnt: *usize, lbl: [:0]const u8, bv: i64, av: i64, kind: Kind) void {
            if (bv == av or cnt.* >= arr.len) return;
            arr[cnt.*] = .{ .label = lbl, .after_val = av, .diff = av - bv, .kind = kind };
            cnt.* += 1;
        }
    }.push;

    check(&rows, &n, tr("生命值", "HP"), b.hp_max, a.hp_max, .int);
    check(&rows, &n, tr("攻击力", "ATK"), b.atk, a.atk, .int);
    check(&rows, &n, tr("防御力", "DEF"), b.def, a.def, .int);
    check(&rows, &n, tr("冲击力", "Impact"), b.impact, a.impact, .int);
    check(&rows, &n, tr("暴击率", "CRIT Rate"), b.crit_rate, a.crit_rate, .bp);
    check(&rows, &n, tr("暴击伤害", "CRIT DMG"), b.crit_dmg, a.crit_dmg, .bp);
    check(&rows, &n, tr("异常掌控", "Anomaly Mastery"), b.anomaly_mastery, a.anomaly_mastery, .int);
    check(&rows, &n, tr("异常精通", "Anomaly Prof."), b.anomaly_proficiency, a.anomaly_proficiency, .int);
    check(&rows, &n, tr("能量自动回复", "Energy Regen"), b.energy_regen, a.energy_regen, .er);
    check(&rows, &n, tr("穿透率", "PEN Ratio"), b.pen_ratio, a.pen_ratio, .bp);
    check(&rows, &n, tr("穿透值", "PEN"), b.pen_flat, a.pen_flat, .int);
    if (b.is_rupture_or_sheer or a.is_rupture_or_sheer) {
        check(&rows, &n, tr("贯穿力", "Sheer Force"), b.sheer_force, a.sheer_force, .int);
    }
    check(&rows, &n, tr("物理伤害加成", "Physical DMG"), b.dmg_physical, a.dmg_physical, .bp);
    check(&rows, &n, tr("火属性伤害加成", "Fire DMG"), b.dmg_fire, a.dmg_fire, .bp);
    check(&rows, &n, tr("冰属性伤害加成", "Ice DMG"), b.dmg_ice, a.dmg_ice, .bp);
    check(&rows, &n, tr("电属性伤害加成", "Electric DMG"), b.dmg_electric, a.dmg_electric, .bp);
    check(&rows, &n, tr("以太伤害加成", "Ether DMG"), b.dmg_ether, a.dmg_ether, .bp);
    check(&rows, &n, tr("风属性伤害加成", "Wind DMG"), b.dmg_wind, a.dmg_wind, .bp);

    if (n == 0) {
        gui.pyrois_gui_v9_muted_text(tr("调整词条、套装或音擎可在此实时对比角色面板变化。", "Adjust stats, suit, or W-Engine to preview live stat changes here."));
        return;
    }

    for (rows[0..n]) |r| {
        var vbuf: [32]u8 = undefined;
        var dbuf: [32]u8 = undefined;
        const vtxt = switch (r.kind) {
            .int => i18n.bufPrintTruncateZ(&vbuf, "{d}", .{r.after_val}),
            .bp => formatBpStat(&vbuf, r.after_val),
            .er => formatEnergyRegen(&vbuf, r.after_val),
        };
        const dtxt = switch (r.kind) {
            .int => formatSignedIntDelta(&dbuf, r.diff),
            .bp => formatSignedBpDelta(&dbuf, r.diff),
            .er => formatSignedErDelta(&dbuf, r.diff),
        };
        const tone: gui.StatusTone = if (r.diff > 0) .active else .failure;
        gui.pyrois_gui_v9_stat_cell(r.label, vtxt, dtxt, tone, width_px);
    }
}

fn collectLiveAvatarGear(
    view: *const core.PlayerView,
    live_av: game.Player.Avatar,
    weapon_override: ?game.Battle.WeaponInput,
    disc_override_slot: ?u8,
    disc_override: ?game.Battle.DiscInput,
    out_discs: *[6]game.Battle.DiscInput,
) struct { weapon: ?game.Battle.WeaponInput, discs: []const game.Battle.DiscInput } {
    const w_in: ?game.Battle.WeaponInput = weapon_override orelse if (live_av.weapon_uid.get()) |wuid| blk: {
        const w = LoadoutState.findViewWeapon(view, wuid) orelse break :blk null;
        break :blk .{ .id = @backingInt(w.id), .level = w.level, .star = w.star };
    } else null;

    var count: usize = 0;
    const eq_slots = live_av.equipment.values();
    for (0..6) |s| {
        const slot_num: u8 = @intCast(s + 1);
        if (disc_override_slot != null and disc_override_slot.? == slot_num) {
            if (disc_override) |ov| {
                out_discs[count] = ov;
                count += 1;
            }
            continue;
        }
        const duid = eq_slots[s].get() orelse continue;
        // Borrow directly from `view.equipment` slice so `.properties` remains valid during the call.
        for (view.equipment) |*eq| {
            if (eq.uid == duid) {
                out_discs[count] = .{
                    .id = @backingInt(eq.id),
                    .level = eq.level,
                    .properties = eq.properties.constSlice(),
                };
                count += 1;
                break;
            }
        }
    }
    return .{ .weapon = w_in, .discs = out_discs[0..count] };
}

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
    const cat = Names.activeCatalog();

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
                    self.clearFeedback();
                }
            }
        }

        const refresh_lbl = tr("刷新", "Refresh");
        const create_lbl = tr("新建方案", "New preset");
        const gap_px = gui.pyrois_gui_v9_px(8);
        const total_w =
            gui.pyrois_gui_v9_measure_button_w(refresh_lbl, 62, 30) + gap_px +
            gui.pyrois_gui_v9_measure_button_w(create_lbl, 92, 30);
        gui.pyrois_gui_v9_align_right_px(total_w, 30);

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

                const idxs = self.loadout.filteredIndices();
                if (idxs.len == 0) {
                    gui.pyrois_gui_v9_muted_text(tr("暂无配装方案；点击右上角「新建方案」或从伤害统计保存。", "No presets yet. Create one above or save from Damage Stats."));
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
                                self.clearFeedback();
                            }
                        }
                        gui.pyrois_gui_v9_vgap(6);
                    }
                }
            }
            gui.pyrois_gui_v9_end_split_pane();

            gui.pyrois_gui_v9_same_line_gap(0);

            // Right open canvas detail inspector
            const right_open = gui.pyrois_gui_v9_begin_split_pane("loadout_detail_pane", 0, false, false);
            if (right_open) {
                const avail_w = gui.pyrois_gui_v9_avail_width();
                const active_spec: ?game.Loadout.Spec = self.loadout.selected_spec;
                if (self.loadout.load_error != null) {
                    const err = self.loadout.load_error.?;
                    if (self.loadout.selectedName()) |nm| {
                        var hdr_buf: [160]u8 = undefined;
                        gui.pyrois_gui_v9_title_text(i18n.bufPrintTruncateZ(&hdr_buf, "{s}", .{nm}));
                        const del_lbl = tr("删除方案", "Delete");
                        const del_w = gui.pyrois_gui_v9_measure_button_w(del_lbl, 80, 30);
                        gui.pyrois_gui_same_line();
                        gui.pyrois_gui_v9_align_right_in_px(avail_w, del_w);
                        if (gui.pyrois_gui_v9_button("lo_del_err", del_lbl, if (blocked or self.busy()) .disabled else .danger_ghost, 80, 30, if (blocked or self.busy()) tr("后台操作进行中", "Operation in progress") else null)) {
                            self.delete_loadout_modal_requested = true;
                        }
                        gui.pyrois_gui_v9_vgap(10);
                    }
                    const open_err = gui.pyrois_gui_v9_begin_alert_well("lo_load_err", .err);
                    defer gui.pyrois_gui_v9_end_alert_well();
                    if (open_err) {
                        var ebuf: [160]u8 = undefined;
                        gui.pyrois_gui_text(i18n.bufPrintTruncateZ(&ebuf, "无法读取所选方案（{t}）。", .{err}));
                    }
                } else if (active_spec) |spec| {
                    var hdr_buf: [160]u8 = undefined;
                    const nm: []const u8 = self.loadout.selectedName() orelse "";
                    gui.pyrois_gui_v9_title_text(i18n.bufPrintTruncateZ(&hdr_buf, "{s}", .{nm}));
                    var sum_buf: [160]u8 = undefined;
                    gui.pyrois_gui_v9_same_line_gap(12);
                    _ = gui.pyrois_gui_v9_badge_vc(i18n.formatTruncate(&sum_buf, "{d} 角色 · {d} 音擎 · {d} 驱动盘", "{d} agents · {d} W-Engines · {d} discs", .{
                        self.loadout.diff.avatar_count,
                        self.loadout.diff.weapon_count,
                        self.loadout.diff.disc_count,
                    }), .muted, 28);

                    const del_lbl = tr("删除方案", "Delete");
                    const del_w = gui.pyrois_gui_v9_measure_button_w(del_lbl, 80, 30);
                    const del_disabled = blocked or snapshot.admin_pending or self.busy();
                    gui.pyrois_gui_same_line();
                    gui.pyrois_gui_v9_align_right_in_px(avail_w, del_w);
                    if (gui.pyrois_gui_v9_button("lo_delete_preset", del_lbl, if (del_disabled) .disabled else .danger_ghost, 80, 30, if (del_disabled) tr("后台操作进行中", "Operation in progress") else null)) {
                        self.delete_loadout_modal_requested = true;
                    }

                    gui.pyrois_gui_v9_vgap(10);

                    if (self.loadout.diff.plan_error) |perr| {
                        const open_pe = gui.pyrois_gui_v9_begin_alert_well("lo_plan_err", .err);
                        defer gui.pyrois_gui_v9_end_alert_well();
                        if (open_pe) {
                            var pbuf: [160]u8 = undefined;
                            gui.pyrois_gui_text(i18n.bufPrintTruncateZ(&pbuf, "方案无法应用到当前账号（{t}）。", .{perr}));
                        }
                        gui.pyrois_gui_v9_vgap(8);
                    }

                    const view_ptr: ?*const core.PlayerView = if (running) (if (self.player_view) |*pv| pv else null) else null;

                    for (spec.avatars) |av| {
                        const live_av: ?game.Player.Avatar = if (view_ptr) |vp| LoadoutState.findViewAvatar(vp, av.id) else null;
                        const live_matches: bool = if (view_ptr) |vp| LoadoutState.liveAvatarMatchesSpec(vp, av) else true;
                        const show_live: bool = live_av != null and (live_matches or self.loadout_view_live);

                        var av_id_buf: [32]u8 = undefined;
                        var av_name_buf: [64]u8 = undefined;
                        var sub_buf: [192]u8 = undefined;
                        var w_name_buf: [64]u8 = undefined;
                        const av_name = Names.lookupLocale(.avatar, av.id, locale) orelse i18n.bufPrintTruncateZ(&av_name_buf, "#{d}", .{av.id});

                        const disp_w: ?game.Loadout.WeaponSpec = if (show_live) blk: {
                            const wuid = live_av.?.weapon_uid.get() orelse break :blk null;
                            const lw = LoadoutState.findViewWeapon(view_ptr.?, wuid) orelse break :blk null;
                            break :blk .{ .id = @backingInt(lw.id), .level = @intCast(lw.level), .star = @intCast(lw.star), .refine = @intCast(lw.refine) };
                        } else av.weapon;

                        var disp_disc_count: usize = 0;
                        if (show_live) {
                            for (live_av.?.equipment.values()) |dref| if (dref.get() != null) {
                                disp_disc_count += 1;
                            };
                        } else {
                            disp_disc_count = av.discs.len;
                        }

                        const sub_line = if (disp_w) |w| blk: {
                            const raw_wn = Names.lookupLocale(.weapon, w.id, locale);
                            const wname: [:0]const u8 = if (raw_wn) |n|
                                (if (Names.isPlaceholderText(n)) i18n.bufPrintTruncateZ(&w_name_buf, "#{d}", .{w.id}) else n)
                            else
                                i18n.bufPrintTruncateZ(&w_name_buf, "#{d}", .{w.id});
                            break :blk i18n.formatTruncate(&sub_buf, "{s} Lv.{d} 精{d} · {d} 驱动盘", "{s} Lv.{d} R{d} · {d} discs", .{ wname, w.level, w.refine, disp_disc_count });
                        } else i18n.formatTruncate(&sub_buf, "未配音擎 · {d} 驱动盘", "No W-Engine · {d} discs", .{disp_disc_count});

                        const expanded = (self.expanded_avatar_id == av.id);
                        if (gui.pyrois_gui_v9_selectable_card(i18n.bufPrintTruncateZ(&av_id_buf, "lo_av_{d}", .{av.id}), av_name, sub_line, expanded, avail_w, false, null)) {
                            self.expanded_avatar_id = if (expanded) null else av.id;
                        }

                        if (expanded) {
                            gui.pyrois_gui_v9_vgap(8);

                            // When live character gear differs from preset, let user switch between Live & Preset inspection.
                            if (live_av != null and !live_matches) {
                                const src_labels = [_][*:0]const u8{
                                    tr("当前实装", "Live Gear"),
                                    tr("方案配置", "Preset"),
                                };
                                var src_idx: c_int = if (self.loadout_view_live) 0 else 1;
                                if (gui.pyrois_gui_v9_segmented("lo_gear_src", &src_labels, 2, &src_idx, 28, 0, false, null)) {
                                    self.loadout_view_live = (src_idx == 0);
                                }
                                gui.pyrois_gui_v9_same_line_gap(10);
                                gui.pyrois_gui_v9_muted_text_vc(tr("角色实装与方案不同 · 点击音擎或驱动盘将直接修改角色当前穿戴的装备", "Live gear differs from preset · Editing modifies currently equipped gear directly"), 28);
                                gui.pyrois_gui_v9_vgap(6);
                            }

                            // Collect stat inputs for displayed gear (Live or Preset).
                            var stat_discs: [6]game.Battle.DiscInput = undefined;
                            var stat_disc_len: usize = 0;
                            const stat_w: ?game.Battle.WeaponInput = if (disp_w) |w| .{ .id = w.id, .level = w.level, .star = w.star } else null;
                            if (show_live) {
                                const eq_slots = live_av.?.equipment.values();
                                for (0..6) |s| {
                                    const duid = eq_slots[s].get() orelse continue;
                                    for (view_ptr.?.equipment) |*eq| {
                                        if (eq.uid == duid) {
                                            stat_discs[stat_disc_len] = .{
                                                .id = @backingInt(eq.id),
                                                .level = eq.level,
                                                .properties = eq.properties.constSlice(),
                                            };
                                            stat_disc_len += 1;
                                            break;
                                        }
                                    }
                                }
                            } else {
                                for (av.discs) |d| {
                                    if (stat_disc_len >= 6) break;
                                    stat_discs[stat_disc_len] = .{ .id = d.id, .level = d.level, .properties = d.properties };
                                    stat_disc_len += 1;
                                }
                            }

                            // 1. Full Character Stat Preview
                            drawAvatarStatPanel(avail_w, cat, av.id, live_av, stat_w, stat_discs[0..stat_disc_len], locale);
                            gui.pyrois_gui_v9_vgap(8);

                            // 2. Equipped W-Engine Card with direct In-Place Edit trigger
                            {
                                const live_w_opt: ?game.Player.Weapon = if (live_av) |lav| blk: {
                                    const wuid = lav.weapon_uid.get() orelse break :blk null;
                                    break :blk LoadoutState.findViewWeapon(view_ptr.?, wuid);
                                } else null;
                                const can_edit_w = running and live_w_opt != null and !blocked and !snapshot.admin_pending and !self.busy() and !self.needs_reinspect_after_apply;
                                const edit_w_reason: ?[*:0]const u8 = if (!running)
                                    tr("请先启动服务器以修改角色装备", "Start the server to edit equipped gear")
                                else if (live_av == null)
                                    tr("当前账号未拥有此角色", "Account does not own this agent")
                                else if (live_w_opt == null)
                                    tr("该角色当前未装备音擎，请先点击右下角「一键换装」", "No W-Engine equipped on this agent; apply loadout first")
                                else if (self.needs_reinspect_after_apply)
                                    tr("正在同步最新配装状态…", "Refreshing live gear...")
                                else if (blocked or snapshot.admin_pending or self.busy())
                                    tr("后台操作进行中", "Operation in progress")
                                else
                                    null;

                                var wcard_id_buf: [32]u8 = undefined;
                                const wcard = gui.pyrois_gui_v9_begin_hairline_card(i18n.bufPrintTruncateZ(&wcard_id_buf, "lo_wcard_{d}", .{av.id}), false, 14, 10, avail_w, 0);
                                defer gui.pyrois_gui_v9_end_hairline_card();
                                if (wcard) {
                                    const inner_w = @max(gui.pyrois_gui_v9_px(200), gui.pyrois_gui_v9_avail_width());
                                    const edit_lbl = tr("修改音擎", "Edit W-Engine");
                                    const edit_w = gui.pyrois_gui_v9_measure_button_w(edit_lbl, 94, 32);
                                    const info_w = @max(gui.pyrois_gui_v9_px(140), inner_w - edit_w - gui.pyrois_gui_v9_px(16));

                                    if (disp_w) |w| {
                                        gui.pyrois_gui_v9_rank_badge(weaponRankChar(w.id), 30);
                                        gui.pyrois_gui_v9_same_line_gap(10);
                                        var wn_buf: [64]u8 = undefined;
                                        var wline_buf: [192]u8 = undefined;
                                        const raw_wn = Names.lookupLocale(.weapon, w.id, locale);
                                        const wn: [:0]const u8 = if (raw_wn) |n|
                                            (if (Names.isPlaceholderText(n)) i18n.bufPrintTruncateZ(&wn_buf, "#{d}", .{w.id}) else n)
                                        else
                                            i18n.bufPrintTruncateZ(&wn_buf, "#{d}", .{w.id});

                                        const wline = if (cat) |c| blk: {
                                            if (Disc.calcWeaponStats(c, w.id, w.level, w.star)) |ws| {
                                                var bv_buf: [24]u8 = undefined;
                                                var rv_buf: [24]u8 = undefined;
                                                const bv = Disc.formatPropertyValue(&bv_buf, ws.base_key, ws.base_value);
                                                const rv = Disc.formatPropertyValue(&rv_buf, ws.rand_key, ws.rand_value);
                                                break :blk i18n.formatTruncate(&wline_buf, "{s}  ·  Lv.{d} 精{d}  ·  {s} {s} / {s} {s}", "{s}  ·  Lv.{d} R{d}  ·  {s} {s} / {s} {s}", .{
                                                    wn,
                                                    w.level,
                                                    w.refine,
                                                    Disc.propertyShortLabel(ws.base_key),
                                                    bv,
                                                    Disc.propertyShortLabel(ws.rand_key),
                                                    rv,
                                                });
                                            }
                                            break :blk i18n.formatTruncate(&wline_buf, "{s}  ·  Lv.{d} 精{d}", "{s}  ·  Lv.{d} R{d}", .{ wn, w.level, w.refine });
                                        } else i18n.formatTruncate(&wline_buf, "{s}  ·  Lv.{d} 精{d}", "{s}  ·  Lv.{d} R{d}", .{ wn, w.level, w.refine });
                                        _ = gui.pyrois_gui_v9_elided_text_sized_vc(wline, @max(gui.pyrois_gui_v9_px(100), info_w - gui.pyrois_gui_v9_px(40)), 32, 15.2, true, false, .end);
                                    } else {
                                        _ = gui.pyrois_gui_v9_elided_text_sized_vc(tr("未装备音擎", "No W-Engine equipped"), info_w, 32, 15.2, false, true, .end);
                                    }
                                    gui.pyrois_gui_same_line();
                                    gui.pyrois_gui_v9_align_right_in_px(inner_w, edit_w);
                                    var wbtn_id: [32]u8 = undefined;
                                    if (gui.pyrois_gui_v9_button(i18n.bufPrintTruncateZ(&wbtn_id, "lo_wedit_{d}", .{av.id}), edit_lbl, if (can_edit_w) .secondary else .disabled, 94, 32, edit_w_reason)) {
                                        self.weapon_edit = LoadoutState.WeaponEditDraft.initFromWeapon(av.id, live_w_opt.?, true, !live_matches);
                                        self.edit_weapon_modal_requested = true;
                                    }
                                }
                            }

                            // 3. 6-Slot Drive Disc Grid (click any equipped disc for surgical in-place adjustment)
                            gui.pyrois_gui_v9_vgap(8);
                            const gap_px = gui.pyrois_gui_v9_px(8);
                            const cell_w = @max(gui.pyrois_gui_v9_px(136), (avail_w - gap_px * 2) / 3.0);

                            var preset_by_slot: [6]?game.Loadout.DiscSpec = @splat(null);
                            for (av.discs) |d| {
                                if (d.slot >= 1 and d.slot <= 6) preset_by_slot[d.slot - 1] = d;
                            }

                            for (0..6) |slot_idx| {
                                const slot_num: u8 = @intCast(slot_idx + 1);
                                if (slot_idx % 3 != 0) {
                                    gui.pyrois_gui_v9_same_line_gap(8);
                                } else if (slot_idx > 0) {
                                    gui.pyrois_gui_v9_vgap(6);
                                }

                                const live_eq_opt: ?core.PlayerView.Equipment = if (live_av) |lav| blk: {
                                    const duid = lav.equipment.values()[slot_idx].get() orelse break :blk null;
                                    break :blk LoadoutState.findViewEquip(view_ptr.?, duid);
                                } else null;

                                var d_id_buf: [32]u8 = undefined;
                                var d_title_buf: [96]u8 = undefined;
                                var d_sub_buf: [224]u8 = undefined;
                                var d_name_buf: [48]u8 = undefined;

                                const can_edit_disc = running and live_eq_opt != null and !blocked and !snapshot.admin_pending and !self.busy() and !self.needs_reinspect_after_apply;
                                const disc_disabled_reason: ?[*:0]const u8 = if (!running)
                                    tr("启动服务器后点击可精细调整该角色身上的驱动盘", "Start the server to surgically edit equipped discs")
                                else if (live_av == null)
                                    tr("当前账号未拥有此角色", "Account does not own this agent")
                                else if (live_eq_opt == null)
                                    tr("该槽位当前未装备驱动盘，请先点击右下角「一键换装」", "No disc equipped in this slot; apply loadout first")
                                else if (self.needs_reinspect_after_apply)
                                    tr("正在同步最新配装状态…", "Refreshing live gear...")
                                else if (blocked or snapshot.admin_pending or self.busy())
                                    tr("后台操作进行中", "Operation in progress")
                                else
                                    null;

                                const disp_has_disc = if (show_live) (live_eq_opt != null) else (preset_by_slot[slot_idx] != null);
                                if (disp_has_disc) {
                                    const d_raw_id: u32 = if (show_live) @backingInt(live_eq_opt.?.id) else preset_by_slot[slot_idx].?.id;
                                    const d_props: []const game.Player.Equipment.Property = if (show_live) live_eq_opt.?.properties.constSlice() else preset_by_slot[slot_idx].?.properties;

                                    const dname = Names.lookupLocale(.disc, d_raw_id, locale) orelse i18n.bufPrintTruncateZ(&d_name_buf, "#{d}", .{d_raw_id});
                                    const dtitle = i18n.bufPrintTruncateZ(&d_title_buf, "{d} · {s}", .{ slot_num, dname });

                                    const main_lbl: [:0]const u8 = if (d_props.len > 0)
                                        Disc.propertyShortLabel(d_props[0].key)
                                    else
                                        "-";
                                    var sub_w: std.Io.Writer = .fixed(d_sub_buf[0 .. d_sub_buf.len - 1]);
                                    sub_w.writeAll(main_lbl) catch {};
                                    if (d_props.len > 1) {
                                        for (d_props[1..], 0..) |sp, spi| {
                                            const st_lbl: []const u8 = Disc.propertyShortLabel(sp.key);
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
                                    const clicked = gui.pyrois_gui_v9_selectable_card(
                                        i18n.bufPrintTruncateZ(&d_id_buf, "lo_d_{d}_{d}", .{ av.id, slot_idx }),
                                        dtitle,
                                        dsub,
                                        false,
                                        cell_w,
                                        !can_edit_disc,
                                        disc_disabled_reason,
                                    );
                                    if (clicked and can_edit_disc) {
                                        self.disc_edit = LoadoutState.DiscEditDraft.initFromEquipment(av.id, slot_num, live_eq_opt.?, cat, true, !live_matches);
                                        self.edit_disc_modal_requested = true;
                                    }
                                } else {
                                    const empty_title = i18n.formatTruncate(&d_title_buf, "{d} · 未装备", "{d} · Empty", .{slot_num});
                                    _ = gui.pyrois_gui_v9_selectable_card(
                                        i18n.bufPrintTruncateZ(&d_id_buf, "lo_d_{d}_{d}", .{ av.id, slot_idx }),
                                        empty_title,
                                        tr("无驱动盘", "No Drive Disc"),
                                        false,
                                        cell_w,
                                        true,
                                        disc_disabled_reason,
                                    );
                                }
                            }
                        }
                        gui.pyrois_gui_v9_vgap(8);
                    }
                } else {
                    const empty_w = gui.pyrois_gui_v9_begin_soft_well("lo_empty_right", 16, 16, 0);
                    defer gui.pyrois_gui_v9_end_soft_well();
                    if (empty_w) {
                        gui.pyrois_gui_v9_muted_text(tr("请选择左侧的配装方案以查看角色属性、音擎与驱动盘明细；也可点击右上角「新建方案」从当前队伍抓拍。", "Select a preset on the left to inspect stats and gear, or click New preset above to capture from the active account."));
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
            if (self.pending_loadout_token != null) {
                gui.pyrois_gui_v9_status_dot_text_vc(tr("正在执行一键换装…", "Applying loadout..."), .pending, true, 34);
            } else if (self.pending_gear_edit_token != null) {
                gui.pyrois_gui_v9_status_dot_text_vc(tr("正在原地修改角色装备并保存同步…", "Updating equipped gear in place..."), .pending, true, 34);
            } else if (self.activeFeedbackText(.loadouts)) |fb_txt| {
                gui.pyrois_gui_v9_status_dot_text_vc(fb_txt, if (self.feedback_ok) .active else .failure, true, 34);
            } else {
                var diff_buf: [192]u8 = undefined;
                const summary_text: [:0]const u8 = if (!running)
                    tr("启动服务器并选择账号后可预览差异与原地微调装备", "Start the server to preview diff and edit gear in place")
                else if (self.loadout.selected_spec == null)
                    tr("未选择配装方案", "No preset selected")
                else if (self.loadout.diff.plan_error != null)
                    tr("当前方案无法应用到此账号", "Preset cannot be applied to this account")
                else if (!self.loadout.diff.ready_to_apply)
                    tr("正在读取账号配装…", "Loading account gear...")
                else if (self.loadout.diff.no_changes)
                    tr("当前配装已与方案完全一致 · 展开角色可点击音擎或驱动盘原地调整", "Gear matches preset · Expand an agent to edit W-Engine or discs in place")
                else
                    i18n.formatTruncate(
                        &diff_buf,
                        "将复用 {d} 件 · 新建补齐 {d} 件 · 保留 {d} 件",
                        "Reuse {d} · Create {d} · Keep {d}",
                        .{ self.loadout.diff.counts.reused, self.loadout.diff.counts.created, self.loadout.diff.counts.kept },
                    );
                gui.pyrois_gui_v9_muted_text_vc(summary_text, 34);
            }

            const can_apply = running and self.loadout.diff.ready_to_apply and !self.loadout.diff.no_changes and !blocked and !snapshot.admin_pending and !self.busy() and !self.needs_reinspect_after_apply;
            const apply_reason: ?[*:0]const u8 = if (!running)
                tr("请先启动服务器", "Start the server first")
            else if (self.loadout.selected_spec == null)
                tr("请先选择方案", "Select a preset first")
            else if (self.loadout.diff.no_changes)
                tr("当前配装已一致，无需重复换装", "Already matches preset")
            else if (!self.loadout.diff.ready_to_apply)
                tr("方案尚未通过预览校验", "Diff preview not ready")
            else if (self.needs_reinspect_after_apply)
                tr("正在同步最新配装状态…", "Refreshing live gear...")
            else if (blocked or snapshot.admin_pending or self.busy())
                tr("后台操作进行中", "Operation in progress")
            else
                null;

            const apply_lbl = tr("一键换装", "Apply loadout");
            gui.pyrois_gui_same_line();
            gui.pyrois_gui_v9_align_right_px(gui.pyrois_gui_v9_measure_button_w(apply_lbl, 108, 34), 34);
            if (gui.pyrois_gui_v9_button("lo_apply", apply_lbl, if (can_apply) .primary else .disabled, 108, 34, apply_reason)) {
                if (self.loadout.buildApplyPayload(self.selected_uid)) |payload| {
                    self.clearFeedback();
                    if (host.submitApplyLoadout(payload.uid, payload.source)) |tok| {
                        self.pending_loadout_token = tok;
                    } else |err| {
                        var ebuf_zh: [160]u8 = undefined;
                        var ebuf_en: [160]u8 = undefined;
                        self.setFeedback(.loadouts, false, i18n.bufPrintTruncateZ(&ebuf_zh, "提交换装失败：{t}", .{err}), i18n.bufPrintTruncateZ(&ebuf_en, "Failed to apply loadout: {t}", .{err}));
                    }
                } else |_| {}
            }
        }
    }

    // All loadout modals live in v9_content parent scope
    self.drawCreateLoadoutModal(host);
    self.drawDeleteLoadoutModal(host);
    self.drawEditWeaponModal(host, snapshot, blocked);
    self.drawEditDiscModal(host, snapshot, blocked);
}

fn drawDeleteLoadoutModal(self: *Combat, host: *core.Host) void {
    const popup_id = tr("删除配装方案###delete_loadout_modal", "Delete Loadout Preset###delete_loadout_modal");
    if (self.delete_loadout_modal_requested) {
        self.delete_loadout_modal_requested = false;
        gui.pyrois_gui_open_popup(popup_id);
    }
    var open = true;
    if (!gui.pyrois_gui_begin_sized_popup(popup_id, 460, 0, &open)) return;
    defer gui.pyrois_gui_end_popup();

    if (self.loadout.selectedName()) |nm| {
        var msg_buf: [192]u8 = undefined;
        const msg = i18n.formatTruncate(&msg_buf, "确认删除配装方案「{s}」？", "Delete loadout preset \"{s}\"?", .{nm});
        gui.pyrois_gui_text_wrapped(msg.ptr, msg.len);
        gui.pyrois_gui_v9_vgap(4);
        gui.pyrois_gui_v9_muted_text(tr("仅移除本地 loadouts 目录中的 .zon 方案文件，不会改动任何角色的现有装备。", "Only removes the .zon preset file from loadouts/. Your characters' equipped gear is untouched."));
    }
    gui.pyrois_gui_v9_vgap(10);
    if (gui.pyrois_gui_v9_button("dlo_cancel", tr("取消", "Cancel"), .secondary, 84, 32, null)) {
        gui.pyrois_gui_close_popup();
    }
    gui.pyrois_gui_v9_same_line_gap(8);
    if (gui.pyrois_gui_v9_button("dlo_confirm", tr("确认删除", "Delete"), .danger, 96, 32, null)) {
        self.ensureDirs(host);
        if (self.loadouts_dir) |dir| {
            const view_ptr: ?*const core.PlayerView = if (self.player_view) |*pv| pv else null;
            self.loadout.deleteSelectedPresetWithHost(host.allocator, host.io, dir, host, view_ptr) catch |err| {
                var ebuf_zh: [160]u8 = undefined;
                var ebuf_en: [160]u8 = undefined;
                self.setFeedback(.loadouts, false, i18n.bufPrintTruncateZ(&ebuf_zh, "删除配装方案失败：{t}", .{err}), i18n.bufPrintTruncateZ(&ebuf_en, "Failed to delete loadout preset: {t}", .{err}));
                return;
            };
            self.expanded_avatar_id = null;
            self.setFeedback(.loadouts, true, "已删除配装方案。", "Loadout preset deleted.");
            gui.pyrois_gui_close_popup();
        }
    }
}

fn drawCreateLoadoutModal(self: *Combat, host: *core.Host) void {
    const popup_id = tr("新建配装方案###create_loadout_modal", "New Loadout Preset###create_loadout_modal");
    if (self.create_modal_requested) {
        self.create_modal_requested = false;
        gui.pyrois_gui_open_popup(popup_id);
    }
    if (!gui.pyrois_gui_v9_begin_clean_modal(popup_id, 620)) return;
    defer gui.pyrois_gui_v9_end_clean_modal();

    const full_w = gui.pyrois_gui_v9_avail_width();
    const pad_x = gui.pyrois_gui_v9_px(24);
    const inner_w = @max(gui.pyrois_gui_v9_px(260), full_w - pad_x * 2);

    if (gui.pyrois_gui_v9_clean_modal_header(
        tr("新建配装方案", "New Loadout Preset"),
        tr("固定选择 3 名角色，抓拍当前已装备的音擎与驱动盘", "Select 3 agents to snapshot their equipped W-Engines and Drive Discs"),
        full_w,
    )) {
        gui.pyrois_gui_close_popup();
        return;
    }

    const view = if (self.player_view) |*pv| pv else {
        gui.pyrois_gui_v9_vgap(18);
        gui.pyrois_gui_v9_set_cursor_x_rel(pad_x);
        gui.pyrois_gui_v9_muted_text(tr("未加载账号配装。", "Account view unavailable."));
        gui.pyrois_gui_v9_vgap(16);
        gui.pyrois_gui_about_full_divider(full_w);
        gui.pyrois_gui_v9_vgap(12);
        const close_lbl = tr("关闭", "Close");
        const close_w = gui.pyrois_gui_v9_measure_button_w(close_lbl, 86, 34);
        gui.pyrois_gui_v9_set_cursor_x_rel(full_w - pad_x - close_w);
        if (gui.pyrois_gui_v9_button("clo_close_empty", close_lbl, .secondary, 86, 34, null)) gui.pyrois_gui_close_popup();
        gui.pyrois_gui_v9_vgap(14);
        return;
    };

    const draft = &self.loadout.create_draft;
    const locale = Names.currentLocale();
    const req_count = LoadoutState.CreateDraft.required_avatars;
    const name_invalid = draft.nameSlice().len != 0 and draft.nameError() != null;

    // Section 1: Preset name (clean full-width input, zero stray outer scrollbar).
    gui.pyrois_gui_v9_vgap(14);
    gui.pyrois_gui_v9_set_cursor_x_rel(pad_x);
    gui.pyrois_gui_v9_text_vc(tr("方案名称", "Preset Name"), 22, true);
    if (name_invalid) {
        gui.pyrois_gui_v9_same_line_gap(10);
        gui.pyrois_gui_v9_status_dot_text_sized_vc(
            tr("名称不含路径符号或保留名，最多 64 字节", "No path chars or reserved names, max 64 bytes"),
            .failure,
            false,
            13.2,
            22,
        );
    }
    gui.pyrois_gui_v9_vgap(6);
    gui.pyrois_gui_v9_set_cursor_x_rel(pad_x);
    _ = gui.pyrois_gui_v9_inline_input_text(
        "##clo_preset_name",
        tr("输入方案名称，例如：危局异常一队…", "Enter preset name..."),
        &draft.name,
        draft.name.len + 1,
        inner_w,
        36,
        false,
    );

    // Section 2: Fixed 3-agent squad picker + live count hint + 3-slot selected strip.
    gui.pyrois_gui_v9_vgap(14);
    gui.pyrois_gui_v9_set_cursor_x_rel(pad_x);
    gui.pyrois_gui_v9_text_vc(tr("选择出战队伍", "Select Squad (3 Agents)"), 24, true);
    var count_buf: [64]u8 = undefined;
    const count_lbl = i18n.formatTruncate(
        &count_buf,
        "目前已选 {d}/{d} 名角色",
        "Selected {d}/{d} agents",
        .{ draft.selected_count, req_count },
    );
    const count_badge_w = gui.pyrois_gui_v9_measure_badge_w(count_lbl);
    gui.pyrois_gui_same_line();
    gui.pyrois_gui_v9_set_cursor_x_rel(@max(pad_x, full_w - pad_x - count_badge_w));
    _ = gui.pyrois_gui_v9_badge_vc(count_lbl, if (draft.selected_count == req_count) .focus else .muted, 24);

    // 3-slot selected squad strip (click any filled chip to remove directly).
    gui.pyrois_gui_v9_vgap(8);
    const chip_gap = gui.pyrois_gui_v9_px(8);
    const chip_w = @max(gui.pyrois_gui_v9_px(90), (inner_w - chip_gap * 2) / 3.0);
    var remove_id: ?u32 = null;
    for (0..req_count) |slot_i| {
        if (slot_i == 0) {
            gui.pyrois_gui_v9_set_cursor_x_rel(pad_x);
        } else {
            gui.pyrois_gui_v9_same_line_gap(8);
        }
        var cid_buf: [24]u8 = undefined;
        var cname_buf: [64]u8 = undefined;
        var emp_buf: [32]u8 = undefined;
        const cid = i18n.bufPrintTruncateZ(&cid_buf, "clo_slot_{d}", .{slot_i});
        const emp = i18n.formatTruncate(&emp_buf, "空位 {d}", "Slot {d}", .{slot_i + 1});
        if (slot_i < draft.selected_count) {
            const sid = draft.selected_avatars[slot_i];
            const sname = Names.lookupLocale(.avatar, sid, locale) orelse i18n.bufPrintTruncateZ(&cname_buf, "#{d}", .{sid});
            if (gui.pyrois_gui_v9_squad_slot_chip(cid, @intCast(slot_i + 1), sname.ptr, emp, chip_w)) {
                remove_id = sid;
            }
        } else {
            _ = gui.pyrois_gui_v9_squad_slot_chip(cid, @intCast(slot_i + 1), null, emp, chip_w);
        }
    }
    if (remove_id) |rid| {
        _ = draft.toggleAvatar(view, rid) catch {};
    }

    // Search filter input.
    gui.pyrois_gui_v9_vgap(10);
    gui.pyrois_gui_v9_set_cursor_x_rel(pad_x);
    _ = gui.pyrois_gui_v9_inline_input_text(
        "##clo_avatar_search",
        tr("搜索角色名称或 ID（按 ID 倒序）…", "Search agent name or ID (newest first)..."),
        &draft.search,
        draft.search.len + 1,
        inner_w,
        34,
        false,
    );

    // 2-column scrollable roster inside framed well (fits 4 complete rows = 8 cards without bottom clipping).
    gui.pyrois_gui_v9_vgap(8);
    gui.pyrois_gui_v9_set_cursor_x_rel(pad_x);
    const grid_h = gui.pyrois_gui_v9_px(256);
    const grid_open = gui.pyrois_gui_v9_begin_hairline_card("clo_roster_well", false, 10, 10, inner_w, grid_h);
    if (grid_open) {
        const sorted = host.allocator.alloc(*const game.Player.Avatar, view.avatars.len) catch null;
        defer if (sorted) |s| host.allocator.free(s);
        if (sorted) |s| {
            for (s, view.avatars) |*dst, *src| dst.* = src;
            std.mem.sortUnstable(*const game.Player.Avatar, s, {}, struct {
                fn newer(_: void, a: *const game.Player.Avatar, b: *const game.Player.Avatar) bool {
                    return @backingInt(a.id) > @backingInt(b.id);
                }
            }.newer);
        }

        const grid_inner_w = @max(gui.pyrois_gui_v9_px(200), gui.pyrois_gui_v9_avail_width());
        const col_gap = gui.pyrois_gui_v9_px(8);
        const card_w = @max(gui.pyrois_gui_v9_px(120), (grid_inner_w - col_gap) * 0.5);
        const search = draft.searchSlice();
        const squad_full = draft.selected_count >= req_count;
        const full_reason = tr("已选满 3 名角色，取消已选角色后可更换", "3 agents selected; deselect one to swap");
        var shown: usize = 0;
        const count = view.avatars.len;
        for (0..count) |i| {
            const av: *const game.Player.Avatar = if (sorted) |s| s[i] else &view.avatars[count - 1 - i];
            const aid: u32 = @backingInt(av.id);
            const entry = Names.lookupEntry(.avatar, aid);
            if (!matchesSearchQuery(search, if (entry) |e| e.chs else null, if (entry) |e| e.en else null, aid)) continue;

            if (shown % 2 == 1) {
                gui.pyrois_gui_v9_same_line_gap(8);
            } else if (shown > 0) {
                gui.pyrois_gui_v9_vgap(6);
            }
            shown += 1;

            const selected = draft.isSelected(aid);
            const card_disabled = !selected and squad_full;
            var n_buf: [64]u8 = undefined;
            var s_buf: [96]u8 = undefined;
            var id_buf: [32]u8 = undefined;
            const aname = if (entry) |e| blk: {
                const l = e.label(locale);
                break :blk if (l.len != 0) l else i18n.bufPrintTruncateZ(&n_buf, "#{d}", .{aid});
            } else i18n.bufPrintTruncateZ(&n_buf, "#{d}", .{aid});
            var disc_count: usize = 0;
            for (av.equipment.values()) |dref| {
                if (dref.get() != null) disc_count += 1;
            }
            const sub = i18n.formatTruncate(&s_buf, "ID {d} · {s} · {d}/6 盘", "ID {d} · {s} · {d}/6 discs", .{
                aid,
                if (av.weapon_uid.get() != null) tr("已装音擎", "W-Engine") else tr("无音擎", "No W-Engine"),
                disc_count,
            });
            if (gui.pyrois_gui_v9_selectable_card_compact(
                i18n.bufPrintTruncateZ(&id_buf, "clo_av_{d}", .{aid}),
                aname,
                sub,
                selected,
                card_w,
                card_disabled,
                if (card_disabled) full_reason else null,
            )) {
                _ = draft.toggleAvatar(view, aid) catch {};
            }
        }
        if (shown == 0) {
            gui.pyrois_gui_v9_muted_text(tr("没有匹配的角色。", "No matching agents."));
        }
    }
    gui.pyrois_gui_v9_end_hairline_card();

    // Footer bar: count/validation status on left, Cancel + primary Save on right.
    gui.pyrois_gui_v9_vgap(14);
    gui.pyrois_gui_about_full_divider(full_w);
    gui.pyrois_gui_v9_vgap(12);

    const can_save = draft.canSave();
    const cancel_lbl = tr("取消", "Cancel");
    const save_lbl = tr("保存方案", "Save Preset");
    const btn_gap = gui.pyrois_gui_v9_px(8);
    const cancel_w = gui.pyrois_gui_v9_measure_button_w(cancel_lbl, 84, 34);
    const save_w = gui.pyrois_gui_v9_measure_button_w(save_lbl, 108, 34);

    gui.pyrois_gui_v9_set_cursor_x_rel(pad_x);
    if (name_invalid) {
        gui.pyrois_gui_v9_status_dot_text_sized_vc(tr("方案名称不合法", "Invalid preset name"), .failure, true, 13.6, 34);
    } else if (draft.selected_count < req_count) {
        var hint_buf: [96]u8 = undefined;
        gui.pyrois_gui_v9_status_dot_text_sized_vc(
            i18n.formatTruncate(&hint_buf, "目前已选 {d}/{d} 名角色 · 需固定选满 3 名", "Selected {d}/{d} agents · pick 3 to save", .{ draft.selected_count, req_count }),
            .neutral,
            false,
            13.6,
            34,
        );
    } else if (draft.nameSlice().len == 0) {
        gui.pyrois_gui_v9_status_dot_text_sized_vc(
            tr("目前已选 3/3 名角色 · 请填写方案名称", "3/3 agents selected · enter a preset name"),
            .neutral,
            false,
            13.6,
            34,
        );
    } else {
        gui.pyrois_gui_v9_status_dot_text_sized_vc(
            tr("目前已选 3/3 名角色 · 就绪", "3/3 agents selected · ready"),
            .active,
            true,
            13.6,
            34,
        );
    }

    gui.pyrois_gui_same_line();
    gui.pyrois_gui_v9_set_cursor_x_rel(@max(pad_x, full_w - pad_x - cancel_w - btn_gap - save_w));
    if (gui.pyrois_gui_v9_button("clo_cancel", cancel_lbl, .secondary, 84, 34, null)) {
        gui.pyrois_gui_close_popup();
    }
    gui.pyrois_gui_v9_same_line_gap(8);
    const save_reason: ?[*:0]const u8 = if (can_save)
        null
    else if (draft.selected_count != req_count)
        tr("请固定选择 3 名角色后再保存方案", "Select exactly 3 agents before saving")
    else
        tr("请填写合法的方案名称", "Enter a valid preset name");
    if (gui.pyrois_gui_v9_button("clo_save", save_lbl, if (can_save) .primary else .disabled, 108, 34, save_reason)) {
        self.ensureDirs(host);
        if (self.loadouts_dir) |dir| {
            self.loadout.exportTeamWithHost(host.allocator, host.io, dir, host, view) catch |err| {
                var ebuf_zh: [160]u8 = undefined;
                var ebuf_en: [160]u8 = undefined;
                self.setFeedback(.loadouts, false, i18n.bufPrintTruncateZ(&ebuf_zh, "保存方案失败：{t}", .{err}), i18n.bufPrintTruncateZ(&ebuf_en, "Failed to save preset: {t}", .{err}));
                return;
            };
            self.library_loaded = true;
            self.expanded_avatar_id = null;
            self.setFeedback(.loadouts, true, "已创建并选中新的配装方案。", "Created and selected new loadout preset.");
            gui.pyrois_gui_close_popup();
        }
    }
    gui.pyrois_gui_v9_vgap(14);
}

fn drawEditWeaponModal(self: *Combat, host: *core.Host, snapshot: core.Snapshot, blocked: bool) void {
    const popup_id = tr("修改角色音擎###edit_equipped_weapon_modal", "Edit Equipped W-Engine###edit_equipped_weapon_modal");
    if (self.edit_weapon_modal_requested) {
        self.edit_weapon_modal_requested = false;
        gui.pyrois_gui_open_popup(popup_id);
    }
    var open = true;
    if (!gui.pyrois_gui_begin_sized_popup(popup_id, 720, 560, &open)) return;
    defer gui.pyrois_gui_end_popup();

    const locale = Names.currentLocale();
    const cat = Names.activeCatalog();
    const draft = &self.weapon_edit;
    const view_ptr: ?*const core.PlayerView = if (self.player_view) |*pv| pv else null;
    const live_av: ?game.Player.Avatar = if (view_ptr) |vp| LoadoutState.findViewAvatar(vp, draft.avatar_id) else null;

    {
        const host_open = gui.pyrois_gui_v9_begin_split_host("ew_split_host", 54.0);
        defer gui.pyrois_gui_v9_end_split_host();
        if (host_open) {
            // Left pane: Searchable W-Engine catalog picker
            const left_open = gui.pyrois_gui_v9_begin_split_pane("ew_left_pane", gui.pyrois_gui_v9_px(312), false, true);
            if (left_open) {
                const lw = @max(gui.pyrois_gui_v9_px(140), gui.pyrois_gui_v9_avail_width());
                _ = gui.pyrois_gui_v9_inline_input_text(
                    "##ew_search",
                    tr("搜索音擎名称或 ID…", "Search W-Engine name or ID..."),
                    &draft.search,
                    draft.search.len + 1,
                    lw,
                    32,
                    false,
                );
                gui.pyrois_gui_v9_vgap(8);

                const entries = Names.entries(.weapon);
                const query = draft.searchSlice();
                var matched: usize = 0;
                var idx = entries.len;
                while (idx > 0) {
                    idx -= 1;
                    const item = entries[idx];
                    const lbl = item.label(locale);
                    if (lbl.len == 0 or Names.isPlaceholderText(lbl)) continue;
                    if (!matchesSearchQuery(query, item.chs, item.en, item.id)) continue;
                    matched += 1;

                    var id_str_buf: [24]u8 = undefined;
                    var pid_buf: [32]u8 = undefined;
                    const id_txt = i18n.bufPrintTruncateZ(&id_str_buf, "ID {d}", .{item.id});
                    const pid = i18n.bufPrintTruncateZ(&pid_buf, "ew_item_{d}", .{item.id});
                    if (gui.pyrois_gui_v9_weapon_picker_item(pid, weaponRankChar(item.id), lbl, id_txt, draft.id == item.id, lw)) {
                        draft.id = item.id;
                    }
                }
                if (matched == 0) {
                    gui.pyrois_gui_v9_muted_text(tr("没有匹配的音擎。", "No matching W-Engines."));
                }
            }
            gui.pyrois_gui_v9_end_split_pane();

            gui.pyrois_gui_v9_same_line_gap(0);

            // Right pane: Selected W-Engine preview + Refine (1..5) + Live Stat Diff
            const right_open = gui.pyrois_gui_v9_begin_split_pane("ew_right_pane", 0, false, false);
            if (right_open) {
                const rw = @max(gui.pyrois_gui_v9_px(200), gui.pyrois_gui_v9_avail_width());
                var av_nbuf: [64]u8 = undefined;
                var info_buf: [128]u8 = undefined;
                const av_nm = Names.lookupLocale(.avatar, draft.avatar_id, locale) orelse i18n.bufPrintTruncateZ(&av_nbuf, "#{d}", .{draft.avatar_id});
                gui.pyrois_gui_v9_muted_text(i18n.formatTruncate(&info_buf, "{s} · 原地修改音擎种类与精炼（保留 Lv.{d} / 突破 {d}）", "{s} · Edit model & refine in place (keeps Lv.{d} / ★{d})", .{
                    av_nm,
                    draft.orig_level,
                    draft.orig_star,
                }));
                if (draft.live_differs_from_preset) {
                    gui.pyrois_gui_v9_vgap(4);
                    gui.pyrois_gui_v9_status_dot_text(tr("当前实装与方案不同，保存将直接修改角色身上的音擎。", "Live gear differs from preset; saving mutates equipped W-Engine directly."), .pending, true);
                }
                gui.pyrois_gui_v9_vgap(8);

                // Warm preview card for selected W-Engine
                {
                    const pw_open = gui.pyrois_gui_v9_begin_framed_well("ew_preview_well", 14, 10, 0);
                    defer gui.pyrois_gui_v9_end_framed_well();
                    if (pw_open) {
                        const pw = @max(gui.pyrois_gui_v9_px(180), gui.pyrois_gui_v9_avail_width());
                        var wn_buf: [64]u8 = undefined;
                        var ref_tag: [24]u8 = undefined;
                        const wn = Names.lookupLocale(.weapon, draft.id, locale) orelse i18n.bufPrintTruncateZ(&wn_buf, "#{d}", .{draft.id});
                        gui.pyrois_gui_v9_item_header(weaponRankChar(draft.id), wn, i18n.formatTruncate(&ref_tag, "精 {d}", "R{d}", .{draft.refine}), pw);
                        gui.pyrois_gui_v9_vgap(6);
                        if (cat) |c| {
                            if (Disc.calcWeaponStats(c, draft.id, draft.orig_level, draft.orig_star)) |ws| {
                                var bv_buf: [24]u8 = undefined;
                                var rv_buf: [24]u8 = undefined;
                                gui.pyrois_gui_v9_stat_pill(Disc.propertyShortLabel(ws.base_key), null, Disc.formatPropertyValue(&bv_buf, ws.base_key, ws.base_value), true, pw, 30);
                                gui.pyrois_gui_v9_vgap(4);
                                gui.pyrois_gui_v9_stat_pill(Disc.propertyShortLabel(ws.rand_key), null, Disc.formatPropertyValue(&rv_buf, ws.rand_key, ws.rand_value), false, pw, 30);
                            }
                        }
                    }
                }

                gui.pyrois_gui_v9_vgap(8);
                gui.pyrois_gui_v9_heading_label(tr("精炼等级", "Refinement"));
                gui.pyrois_gui_v9_vgap(4);
                const ref_labels = [_][*:0]const u8{ "1", "2", "3", "4", "5" };
                var ref_idx: c_int = @intCast(std.math.clamp(draft.refine, 1, 5) - 1);
                if (gui.pyrois_gui_v9_direct_select("ew_refine_sel", &ref_labels, 5, &ref_idx, draft.refine != draft.orig_refine, 32)) {
                    draft.refine = @intCast(std.math.clamp(ref_idx, 0, 4) + 1);
                }

                gui.pyrois_gui_v9_vgap(8);
                if (cat != null and view_ptr != null and live_av != null) {
                    var b_discs: [6]game.Battle.DiscInput = undefined;
                    var a_discs: [6]game.Battle.DiscInput = undefined;
                    const g_before = collectLiveAvatarGear(view_ptr.?, live_av.?, null, null, null, &b_discs);
                    const g_after = collectLiveAvatarGear(view_ptr.?, live_av.?, draft.toWeaponInput(), null, null, &a_discs);
                    const s_before = LoadoutState.computeAvatarStatsPreview(cat.?, draft.avatar_id, live_av, g_before.weapon, g_before.discs);
                    const s_after = LoadoutState.computeAvatarStatsPreview(cat.?, draft.avatar_id, live_av, g_after.weapon, g_after.discs);
                    drawStatDiffSection(rw, s_before, s_after);
                }

                if (draft.can_sync_preset) {
                    gui.pyrois_gui_v9_vgap(10);
                    _ = gui.pyrois_gui_v9_toggle("ew_sync_preset", tr("同时更新当前配装方案", "Also update selected preset"), &draft.sync_preset, false, null);
                }
            }
            gui.pyrois_gui_v9_end_split_pane();
        }
    }

    gui.pyrois_gui_v9_row_rule(0);
    gui.pyrois_gui_v9_vgap(10);
    if (gui.pyrois_gui_v9_button("ew_cancel", tr("取消", "Cancel"), .secondary, 84, 34, null)) {
        gui.pyrois_gui_close_popup();
    }
    const can_save = draft.isDirty() and snapshot.state == .running and !blocked and !snapshot.admin_pending and !self.busy() and !self.needs_reinspect_after_apply;
    const save_lbl = tr("保存修改", "Save changes");
    gui.pyrois_gui_same_line();
    gui.pyrois_gui_v9_align_right_px(gui.pyrois_gui_v9_measure_button_w(save_lbl, 108, 34), 0);
    if (gui.pyrois_gui_v9_button("ew_save", save_lbl, if (can_save) .primary else .disabled, 108, 34, if (!draft.isDirty()) tr("尚未改动音擎种类或精炼等级", "No changes made") else if (self.needs_reinspect_after_apply) tr("正在同步最新配装状态…", "Refreshing live gear...") else if (blocked or snapshot.admin_pending or self.busy()) tr("后台操作进行中", "Operation in progress") else null)) {
        if (draft.buildAdminZon(host.allocator, self.selected_uid)) |zon| {
            defer host.allocator.free(zon);
            self.clearFeedback();
            if (host.submitEdit(self.selected_uid, zon)) |tok| {
                self.pending_gear_edit_token = tok;
                self.pending_gear_edit_is_disc = false;
                if (draft.can_sync_preset and draft.sync_preset) {
                    var payload: @FieldType(PendingGearSync, "weapon") = .{
                        .avatar_id = draft.avatar_id,
                        .spec = draft.toWeaponSpec(),
                    };
                    if (self.loadout.selectedName()) |sel_name| {
                        payload.preset_name_len = copyPresetName(&payload.preset_name, sel_name);
                    }
                    self.pending_gear_sync = .{ .weapon = payload };
                    self.pending_gear_sync_reason = .synced;
                } else {
                    self.pending_gear_sync = .none;
                    self.pending_gear_sync_reason = .user_unchecked;
                }
                gui.pyrois_gui_close_popup();
            } else |err| {
                var ebuf_zh: [160]u8 = undefined;
                var ebuf_en: [160]u8 = undefined;
                self.setFeedback(.loadouts, false, i18n.bufPrintTruncateZ(&ebuf_zh, "提交修改音擎失败：{t}", .{err}), i18n.bufPrintTruncateZ(&ebuf_en, "Failed to edit W-Engine: {t}", .{err}));
            }
        } else |err| {
            var ebuf_zh: [160]u8 = undefined;
            var ebuf_en: [160]u8 = undefined;
            self.setFeedback(.loadouts, false, i18n.bufPrintTruncateZ(&ebuf_zh, "音擎参数无效：{t}", .{err}), i18n.bufPrintTruncateZ(&ebuf_en, "Invalid W-Engine edit: {t}", .{err}));
        }
    }
}

fn drawEditDiscModal(self: *Combat, host: *core.Host, snapshot: core.Snapshot, blocked: bool) void {
    const popup_id = tr("驱动盘精细调整###edit_equipped_disc_modal", "Surgical Drive Disc Editor###edit_equipped_disc_modal");
    if (self.edit_disc_modal_requested) {
        self.edit_disc_modal_requested = false;
        gui.pyrois_gui_open_popup(popup_id);
    }
    var open = true;
    if (!gui.pyrois_gui_begin_sized_popup(popup_id, 860, 624, &open)) return;
    defer gui.pyrois_gui_end_popup();

    const locale = Names.currentLocale();
    const cat = Names.activeCatalog();
    const draft = &self.disc_edit;
    const view_ptr: ?*const core.PlayerView = if (self.player_view) |*pv| pv else null;
    const live_av: ?game.Player.Avatar = if (view_ptr) |vp| LoadoutState.findViewAvatar(vp, draft.avatar_id) else null;

    {
        const host_open = gui.pyrois_gui_v9_begin_split_host("ed_split_host", 54.0);
        defer gui.pyrois_gui_v9_end_split_host();
        if (host_open) {
            // Left pane: Full surgical Drive Disc controls
            const left_open = gui.pyrois_gui_v9_begin_split_pane("ed_left_pane", gui.pyrois_gui_v9_px(460), false, true);
            if (left_open) {
                const lw = @max(gui.pyrois_gui_v9_px(240), gui.pyrois_gui_v9_avail_width());
                if (draft.live_differs_from_preset) {
                    gui.pyrois_gui_v9_status_dot_text(tr("当前实装与方案不同，保存将直接修改角色身上的驱动盘。", "Live gear differs from preset; saving mutates equipped disc directly."), .pending, true);
                    gui.pyrois_gui_v9_vgap(6);
                }

                // 1. Suit dropdown
                gui.pyrois_gui_v9_heading_label(tr("套装", "Disc Set"));
                {
                    var s_buf: [96]u8 = undefined;
                    const s_preview: [:0]const u8 = if (Names.lookupLocale(.disc, draft.suit, locale)) |sn|
                        i18n.bufPrintTruncateZ(&s_buf, "{s} · ID {d}", .{ sn, draft.suit })
                    else
                        i18n.bufPrintTruncateZ(&s_buf, "ID {d}", .{draft.suit});
                    if (gui.pyrois_gui_v9_combo_trigger("ed_suit_combo", s_preview, lw, 32, false, null)) {
                        gui.pyrois_gui_open_popup("ed_suit_popup");
                    }
                    if (gui.pyrois_gui_v9_begin_combo_popup("ed_suit_popup", lw, 300)) {
                        defer gui.pyrois_gui_v9_end_combo_popup();
                        const disc_entries = Names.entries(.disc);
                        var si = disc_entries.len;
                        while (si > 0) {
                            si -= 1;
                            const entry = disc_entries[si];
                            var item_buf: [128]u8 = undefined;
                            const item_lbl = i18n.bufPrintTruncateZ(&item_buf, "{s} · ID {d}###edsuit_{d}", .{ entry.label(locale), entry.id, entry.id });
                            if (gui.pyrois_gui_selectable(item_lbl, draft.suit == entry.id)) {
                                draft.suit = entry.id;
                                gui.pyrois_gui_close_popup();
                            }
                        }
                    }
                }

                gui.pyrois_gui_v9_vgap(10);

                // 2. Locked / Trashed mutually exclusive toggles (Rank/Level/Star are fixed at S / Lv.15 / ★5)
                {
                    var locked_v = draft.locked;
                    var trashed_v = draft.trashed;
                    if (gui.pyrois_gui_v9_toggle_vc("ed_lock_t", tr("锁定驱动盘", "Locked"), &locked_v, 28, false, null)) {
                        draft.setLocked(locked_v);
                    }
                    gui.pyrois_gui_v9_same_line_gap(18);
                    if (gui.pyrois_gui_v9_toggle_vc("ed_trash_t", tr("标记弃置", "Discarded"), &trashed_v, 28, false, null)) {
                        draft.setTrashed(trashed_v);
                    }
                }

                gui.pyrois_gui_v9_vgap(10);

                // 3. Main Stat
                gui.pyrois_gui_v9_heading_label(tr("主属性", "Main Stat"));
                {
                    const mkey = draft.properties[0].key;
                    var mk_buf: [64]u8 = undefined;
                    const m_preview = if (Disc.statByKey(mkey)) |s| s.label() else i18n.formatTruncate(&mk_buf, "属性 ID {d}", "Stat ID {d}", .{mkey});
                    if (gui.pyrois_gui_v9_combo_trigger("ed_main_combo", m_preview, lw, 32, false, null)) {
                        gui.pyrois_gui_open_popup("ed_main_popup");
                    }
                    if (gui.pyrois_gui_v9_begin_combo_popup("ed_main_popup", lw, 280)) {
                        defer gui.pyrois_gui_v9_end_combo_popup();
                        for (Disc.activeStats()) |stat| {
                            if (!draft.advanced and !stat.acceptsMain(draft.slot)) continue;
                            if (gui.pyrois_gui_selectable(stat.label(), mkey == stat.key)) {
                                draft.selectStat(0, stat);
                                gui.pyrois_gui_close_popup();
                            }
                        }
                    }
                }

                gui.pyrois_gui_v9_vgap(8);

                // 5. Substats (4 rows + rolls steppers)
                {
                    const used_rolls = draft.totalSubUpgrades();
                    const max_rolls = Disc.maxSubUpgrades(draft.quality);
                    var rbadge_buf: [48]u8 = undefined;
                    gui.pyrois_gui_v9_heading_label(tr("副属性", "Substats"));
                    gui.pyrois_gui_v9_same_line_gap(10);
                    _ = gui.pyrois_gui_v9_badge_vc(
                        if (draft.advanced)
                            i18n.formatTruncate(&rbadge_buf, "额外强化 {d}（自由模式）", "Rolls {d} (Free)", .{used_rolls})
                        else
                            i18n.formatTruncate(&rbadge_buf, "额外强化 {d} / {d}", "Rolls {d} / {d}", .{ used_rolls, max_rolls }),
                        if (!draft.advanced and used_rolls > max_rolls) .warn else .muted,
                        22,
                    );

                    const step_w = gui.pyrois_gui_v9_px(108);
                    const combo_w = @max(gui.pyrois_gui_v9_px(140), lw - step_w - gui.pyrois_gui_v9_px(10));

                    for (0..4) |s_idx| {
                        const row = s_idx + 1;
                        const present = row <= draft.sub_count and draft.properties[row].key != 0;
                        const skey: u32 = if (present) draft.properties[row].key else 0;
                        var cid_buf: [24]u8 = undefined;
                        var pid_buf: [24]u8 = undefined;
                        var sid_buf: [24]u8 = undefined;
                        var sk_buf: [64]u8 = undefined;
                        const spreview = if (skey == 0)
                            tr("不添加", "None")
                        else if (Disc.statByKey(skey)) |s|
                            s.label()
                        else
                            i18n.formatTruncate(&sk_buf, "属性 ID {d}", "Stat ID {d}", .{skey});

                        if (gui.pyrois_gui_v9_combo_trigger(i18n.bufPrintTruncateZ(&cid_buf, "ed_sc_{d}", .{s_idx}), spreview, combo_w, 32, false, null)) {
                            gui.pyrois_gui_open_popup(i18n.bufPrintTruncateZ(&pid_buf, "ed_sp_{d}", .{s_idx}));
                        }
                        if (gui.pyrois_gui_v9_begin_combo_popup(i18n.bufPrintTruncateZ(&pid_buf, "ed_sp_{d}", .{s_idx}), combo_w, 260)) {
                            defer gui.pyrois_gui_v9_end_combo_popup();
                            if (gui.pyrois_gui_selectable(tr("不添加", "None"), skey == 0)) {
                                draft.selectStat(row, null);
                                gui.pyrois_gui_close_popup();
                            }
                            for (Disc.activeStats()) |stat| {
                                if (!draft.advanced) {
                                    if (Disc.subBaseFor(draft.quality, stat.key) == null) continue;
                                    var dup = (draft.properties[0].key == stat.key);
                                    for (1..1 + @min(draft.sub_count, 4)) |other_r| {
                                        if (other_r != row and draft.properties[other_r].key == stat.key) dup = true;
                                    }
                                    if (dup) continue;
                                }
                                if (gui.pyrois_gui_selectable(stat.label(), skey == stat.key)) {
                                    draft.selectStat(row, stat);
                                    gui.pyrois_gui_close_popup();
                                }
                            }
                        }

                        gui.pyrois_gui_v9_same_line_gap(10);
                        var rolls_i: c_int = @intCast(if (present) draft.properties[row].add_value -| 1 else 0);
                        const row_max_rolls: c_int = if (draft.advanced)
                            14
                        else blk: {
                            const other_used = used_rolls -| @as(u32, @intCast(rolls_i));
                            const rem = max_rolls -| other_used;
                            break :blk @intCast(@max(rem, @as(u32, @intCast(rolls_i))));
                        };
                        if (gui.pyrois_gui_v9_stepper(i18n.bufPrintTruncateZ(&sid_buf, "ed_ss_{d}", .{s_idx}), &rolls_i, 0, row_max_rolls, 0, 1, step_w, !present, null)) {
                            draft.properties[row].add_value = @intCast(std.math.clamp(rolls_i, 0, row_max_rolls) + 1);
                        }
                    }
                }

                gui.pyrois_gui_v9_vgap(8);

                // 6. Advanced / Free surgical values toggle (arbitrary key, base_value, add_value)
                _ = gui.pyrois_gui_v9_toggle("ed_adv_toggle", tr("高级数值 / 自由词条", "Advanced / Free values"), &draft.advanced, false, null);
                if (draft.advanced) {
                    gui.pyrois_gui_v9_vgap(6);
                    const adv_open = gui.pyrois_gui_v9_begin_soft_well("ed_adv_well", 12, 10, 0);
                    defer gui.pyrois_gui_v9_end_soft_well();
                    if (adv_open) {
                        gui.pyrois_gui_v9_muted_text(tr("可任意修改每条属性的 ID、基础值与倍率（0–65535）。", "Directly edit property ID, base_value, and multiplier (0–65535)."));
                        for (0..1 + @min(draft.sub_count, 4)) |r_idx| {
                            gui.pyrois_gui_v9_vgap(6);
                            var rlbl_buf: [32]u8 = undefined;
                            const rlbl = if (r_idx == 0) tr("主属性", "Main") else i18n.formatTruncate(&rlbl_buf, "副词条 {d}", "Sub {d}", .{r_idx});
                            gui.pyrois_gui_text(rlbl);
                            var prop = &draft.properties[r_idx];
                            var k_i: c_int = @intCast(@min(prop.key, 65535));
                            var b_i: c_int = @intCast(@min(prop.base_value, 65535));
                            var a_i: c_int = @intCast(@min(prop.add_value, 65535));
                            var sid: [24]u8 = undefined;
                            if (gui.pyrois_gui_v9_stepper(i18n.bufPrintTruncateZ(&sid, "ed_ak_{d}", .{r_idx}), &k_i, 0, 65535, 0, 100, gui.pyrois_gui_v9_px(116), false, null)) {
                                prop.key = @intCast(std.math.clamp(k_i, 0, 65535));
                            }
                            gui.pyrois_gui_v9_same_line_gap(6);
                            if (gui.pyrois_gui_v9_stepper(i18n.bufPrintTruncateZ(&sid, "ed_ab_{d}", .{r_idx}), &b_i, 0, 65535, 0, 10, gui.pyrois_gui_v9_px(116), false, null)) {
                                prop.base_value = @intCast(std.math.clamp(b_i, 0, 65535));
                            }
                            gui.pyrois_gui_v9_same_line_gap(6);
                            if (gui.pyrois_gui_v9_stepper(i18n.bufPrintTruncateZ(&sid, "ed_aa_{d}", .{r_idx}), &a_i, 0, 65535, 1, 1, gui.pyrois_gui_v9_px(102), false, null)) {
                                prop.add_value = @intCast(std.math.clamp(a_i, 0, 65535));
                            }
                        }
                    }
                }
            }
            gui.pyrois_gui_v9_end_split_pane();

            gui.pyrois_gui_v9_same_line_gap(0);

            // Right pane: Live Disc Preview + Live Character Stat Diff
            const right_open = gui.pyrois_gui_v9_begin_split_pane("ed_right_pane", 0, false, false);
            if (right_open) {
                const rw = @max(gui.pyrois_gui_v9_px(220), gui.pyrois_gui_v9_avail_width());
                {
                    const pw_open = gui.pyrois_gui_v9_begin_framed_well("ed_preview_well", 14, 10, 0);
                    defer gui.pyrois_gui_v9_end_framed_well();
                    if (pw_open) {
                        const pw = @max(gui.pyrois_gui_v9_px(180), gui.pyrois_gui_v9_avail_width());
                        var s_name_buf: [64]u8 = undefined;
                        var slot_tag_buf: [16]u8 = undefined;
                        const sname = Names.lookupLocale(.disc, draft.suit, locale) orelse i18n.bufPrintTruncateZ(&s_name_buf, "ID {d}", .{draft.suit});
                        gui.pyrois_gui_v9_item_header(0, sname, i18n.bufPrintTruncateZ(&slot_tag_buf, "[{d}]", .{draft.slot}), pw);
                        gui.pyrois_gui_v9_hairline(true);
                        if (draft.locked or draft.trashed) {
                            gui.pyrois_gui_v9_muted_text(if (draft.locked) tr("已锁定", "Locked") else tr("已弃置", "Discarded"));
                        }

                        // Main stat pill
                        const mp = draft.properties[0];
                        var mv_buf: [32]u8 = undefined;
                        const mv = Disc.calcDiscMainValue(cat, draft.quality, draft.level, mp.base_value);
                        gui.pyrois_gui_v9_stat_pill(Disc.propertyShortLabel(mp.key), null, Disc.formatPropertyValue(&mv_buf, mp.key, mv), true, pw, 34);

                        // Substat pills
                        for (draft.properties[1 .. 1 + @min(draft.sub_count, 4)]) |sp| {
                            if (sp.key == 0) continue;
                            var sv_buf: [32]u8 = undefined;
                            var rt_buf: [16]u8 = undefined;
                            const rolls = sp.add_value -| 1;
                            const rtag: ?[*:0]const u8 = if (rolls > 0) i18n.bufPrintTruncateZ(&rt_buf, "+{d}", .{rolls}).ptr else null;
                            const sv = Disc.calcDiscSubValue(sp.base_value, sp.add_value);
                            gui.pyrois_gui_v9_stat_pill(Disc.propertyShortLabel(sp.key), rtag, Disc.formatPropertyValue(&sv_buf, sp.key, sv), false, pw, 30);
                        }
                    }
                }

                gui.pyrois_gui_v9_vgap(8);
                if (cat != null and view_ptr != null and live_av != null) {
                    var b_discs: [6]game.Battle.DiscInput = undefined;
                    var a_discs: [6]game.Battle.DiscInput = undefined;
                    const g_before = collectLiveAvatarGear(view_ptr.?, live_av.?, null, null, null, &b_discs);
                    const edited_in: ?game.Battle.DiscInput = draft.toDiscInput() catch null;
                    const g_after = collectLiveAvatarGear(view_ptr.?, live_av.?, null, draft.slot, edited_in, &a_discs);
                    const s_before = LoadoutState.computeAvatarStatsPreview(cat.?, draft.avatar_id, live_av, g_before.weapon, g_before.discs);
                    const s_after = LoadoutState.computeAvatarStatsPreview(cat.?, draft.avatar_id, live_av, g_after.weapon, g_after.discs);
                    drawStatDiffSection(rw, s_before, s_after);
                }

                const std_valid = draft.isStandardLoadoutValid(cat);
                if (draft.can_sync_preset) {
                    gui.pyrois_gui_v9_vgap(6);
                    if (!std_valid) draft.sync_preset = false;
                    _ = gui.pyrois_gui_v9_toggle(
                        "ed_sync_preset",
                        tr("同时更新当前配装方案", "Also update selected preset"),
                        &draft.sync_preset,
                        !std_valid,
                        if (!std_valid) tr("自由定制词条超出标准方案规则，将仅原地修改角色身上的驱动盘", "Custom values exceed standard preset rules; updates live character only") else null,
                    );
                }
            }
            gui.pyrois_gui_v9_end_split_pane();
        }
    }

    gui.pyrois_gui_v9_row_rule(0);
    gui.pyrois_gui_v9_vgap(10);
    if (gui.pyrois_gui_v9_button("ed_cancel", tr("取消", "Cancel"), .secondary, 84, 34, null)) {
        gui.pyrois_gui_close_popup();
    }
    gui.pyrois_gui_v9_same_line_gap(8);
    if (gui.pyrois_gui_v9_button("ed_reset", tr("还原", "Reset"), if (draft.isDirty()) .subtle else .disabled, 74, 34, if (!draft.isDirty()) tr("当前无改动", "No changes to reset") else null)) {
        if (view_ptr) |vp| if (live_av) |lav| if (lav.equipment.values()[draft.slot - 1].get()) |duid| if (LoadoutState.findViewEquip(vp, duid)) |eq| {
            draft.* = LoadoutState.DiscEditDraft.initFromEquipment(draft.avatar_id, draft.slot, eq, cat, draft.can_sync_preset, draft.live_differs_from_preset);
        };
    }

    const valid_edit = if (draft.validateEdit()) |_| true else |_| false;
    const can_save = draft.isDirty() and valid_edit and snapshot.state == .running and !blocked and !snapshot.admin_pending and !self.busy() and !self.needs_reinspect_after_apply;
    const save_lbl = tr("保存修改", "Save changes");
    gui.pyrois_gui_same_line();
    gui.pyrois_gui_v9_align_right_px(gui.pyrois_gui_v9_measure_button_w(save_lbl, 108, 34), 0);
    if (gui.pyrois_gui_v9_button("ed_save", save_lbl, if (can_save) .primary else .disabled, 108, 34, if (!valid_edit) tr("驱动盘参数不合法，请检查主属性与数值范围", "Invalid disc values") else if (!draft.isDirty()) tr("尚未修改任何属性", "No changes made") else if (self.needs_reinspect_after_apply) tr("正在同步最新配装状态…", "Refreshing live gear...") else if (blocked or snapshot.admin_pending or self.busy()) tr("后台操作进行中", "Operation in progress") else null)) {
        if (draft.buildAdminZon(host.allocator, self.selected_uid)) |zon| {
            defer host.allocator.free(zon);
            self.clearFeedback();
            if (host.submitEdit(self.selected_uid, zon)) |tok| {
                self.pending_gear_edit_token = tok;
                self.pending_gear_edit_is_disc = true;
                const std_ok = draft.isStandardLoadoutValid(cat);
                if (draft.can_sync_preset and draft.sync_preset and std_ok) {
                    if (draft.toDiscSpec()) |dspec| {
                        var pbuf: [5]game.Player.Equipment.Property = @splat(.{});
                        for (dspec.properties, 0..) |p, pi| pbuf[pi] = p;
                        var payload: @FieldType(PendingGearSync, "disc") = .{
                            .avatar_id = draft.avatar_id,
                            .spec = dspec,
                            .props_buf = pbuf,
                            .props_len = @intCast(dspec.properties.len),
                        };
                        if (self.loadout.selectedName()) |sel_name| {
                            payload.preset_name_len = copyPresetName(&payload.preset_name, sel_name);
                        }
                        self.pending_gear_sync = .{ .disc = payload };
                        self.pending_gear_sync_reason = .synced;
                    } else |_| {
                        self.pending_gear_sync = .none;
                        self.pending_gear_sync_reason = .non_standard_custom;
                    }
                } else {
                    self.pending_gear_sync = .none;
                    self.pending_gear_sync_reason = if (!std_ok) .non_standard_custom else .user_unchecked;
                }
                gui.pyrois_gui_close_popup();
            } else |err| {
                var ebuf_zh: [160]u8 = undefined;
                var ebuf_en: [160]u8 = undefined;
                self.setFeedback(.loadouts, false, i18n.bufPrintTruncateZ(&ebuf_zh, "提交修改驱动盘失败：{t}", .{err}), i18n.bufPrintTruncateZ(&ebuf_en, "Failed to edit Drive Disc: {t}", .{err}));
            }
        } else |err| {
            var ebuf_zh: [160]u8 = undefined;
            var ebuf_en: [160]u8 = undefined;
            self.setFeedback(.loadouts, false, i18n.bufPrintTruncateZ(&ebuf_zh, "驱动盘参数无效：{t}", .{err}), i18n.bufPrintTruncateZ(&ebuf_en, "Invalid Drive Disc edit: {t}", .{err}));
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

    // 3. Surgical gear edit distinguishes user_unchecked vs non_standard_custom feedback text.
    combat.needs_reinspect_after_apply = false;
    combat.pending_gear_edit_token = 7;
    combat.pending_gear_edit_is_disc = true;
    combat.pending_gear_sync = .none;
    combat.pending_gear_sync_reason = .user_unchecked;
    combat.poll(&host, .{ .state = .running, .admin_pending = false, .admin_ok = true, .admin_token = 7 });
    try std.testing.expectEqualStrings("已修改角色身上的驱动盘。", std.mem.sliceTo(&combat.feedback, 0));
    try std.testing.expect(combat.needs_reinspect_after_apply);

    combat.needs_reinspect_after_apply = false;
    combat.pending_gear_edit_token = 8;
    combat.pending_gear_edit_is_disc = true;
    combat.pending_gear_sync = .none;
    combat.pending_gear_sync_reason = .non_standard_custom;
    combat.poll(&host, .{ .state = .running, .admin_pending = false, .admin_ok = true, .admin_token = 8 });
    try std.testing.expectEqualStrings("已修改角色身上的驱动盘（自由定制词条仅生效于角色实装）。", std.mem.sliceTo(&combat.feedback, 0));

    // 4. Server stop clears transient tokens and flags cleanly.
    combat.pending_inspect_token = 9;
    combat.poll(&host, .{ .state = .stopped });
    try std.testing.expect(!combat.busy());
    try std.testing.expect(!combat.needs_reinspect_after_apply);
}
