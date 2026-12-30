// SPDX-License-Identifier: AGPL-3.0-only

//! Isolated Character workbench state and v9 native renderer.
//! Exposes Mindscape (0-6), the 6 combat skills (1-12), outfit/awakening IDs,
//! and favorite toggle. Intentionally omits Lv.60 and Core Skill editors.

const std = @import("std");
const game = @import("game");
const gui = @import("native.zig");
const i18n = @import("i18n.zig");
const tr = i18n.tr;
const Names = @import("names.zig");
const PlayerState = @import("management_state.zig");

pub const SkillField = std.meta.FieldEnum(game.Player.AvatarSkills);
pub const AvatarField = PlayerState.AvatarField;

pub const combat_skills = [6]SkillField{
    .common,
    .evade,
    .assist,
    .special,
    .cooperate,
    .unique,
};

pub const max_changes: usize = 10;

pub const Action = enum {
    none,
    apply_changes,
    reset_draft,
    apply_admin_file,
};

pub const FooterFeedback = struct {
    pending: bool = false,
    active: bool = false,
    ok: bool = true,
    text: [:0]const u8 = "",
};

fn skillValue(skills: game.Player.AvatarSkills, tag: SkillField) u32 {
    return switch (tag) {
        inline else => |t| @field(skills, @tagName(t)),
    };
}

fn skillLabel(tag: SkillField) [:0]const u8 {
    return switch (tag) {
        .common => tr("普攻", "Basic"),
        .evade => tr("闪避", "Dodge"),
        .assist => tr("支援技", "Assist"),
        .special => tr("特殊技", "Special"),
        .cooperate => tr("连携技", "Chain"),
        .unique => tr("终结技", "Ultimate"),
        .core => tr("核心技", "Core"),
    };
}

pub const Draft = struct {
    avatar_id: u32 = 0,
    talents: u32 = 0,
    skills: [6]u32 = .{ 1, 1, 1, 1, 1, 1 },
    skin: u32 = 0,
    awakening: u32 = 0,
    favorite: bool = false,
    initialized: bool = false,
    search: [128:0]u8 = @splat(0),

    pub fn reset(self: *Draft) void {
        self.* = .{};
    }

    pub fn loadFromAvatar(self: *Draft, item: game.Player.Avatar) void {
        self.avatar_id = @backingInt(item.id);
        self.talents = @min(item.talents, 6);
        for (combat_skills, 0..) |tag, i| {
            self.skills[i] = std.math.clamp(skillValue(item.skills, tag), 1, 12);
        }
        self.skin = @backingInt(item.skin_id);
        self.awakening = @backingInt(item.awakening_id);
        self.favorite = item.favorite;
        self.initialized = true;
    }

    pub fn syncFromAvatar(self: *Draft, item: game.Player.Avatar) void {
        if (!self.initialized or self.avatar_id != @backingInt(item.id)) {
            self.loadFromAvatar(item);
        }
    }

    pub fn maxAllSkills(self: *Draft) void {
        for (&self.skills) |*lv| lv.* = 12;
    }

    pub fn collectChanges(
        self: *const Draft,
        item: game.Player.Avatar,
        out: *[max_changes]AvatarField,
    ) []const AvatarField {
        var count: usize = 0;
        if (self.talents != item.talents) {
            out[count] = .{ .talents = self.talents };
            count += 1;
        }
        for (combat_skills, 0..) |tag, i| {
            if (self.skills[i] != skillValue(item.skills, tag)) {
                out[count] = .{ .skill = .{ .kind = tag, .level = self.skills[i] } };
                count += 1;
            }
        }
        if (self.skin != @backingInt(item.skin_id)) {
            out[count] = .{ .skin = self.skin };
            count += 1;
        }
        if (self.awakening != @backingInt(item.awakening_id)) {
            out[count] = .{ .awakening = self.awakening };
            count += 1;
        }
        if (self.favorite != item.favorite) {
            out[count] = .{ .favorite = self.favorite };
            count += 1;
        }
        return out[0..count];
    }

    pub fn dirtyCount(self: *const Draft, item: game.Player.Avatar) usize {
        var buf: [max_changes]AvatarField = undefined;
        return self.collectChanges(item, &buf).len;
    }
};

fn matchesSearch(search: []const u8, chs: ?[:0]const u8, en: ?[:0]const u8, id: u32) bool {
    if (search.len == 0) return true;
    if (chs) |n| if (std.ascii.findIgnoreCase(n, search) != null) return true;
    if (en) |n| if (std.ascii.findIgnoreCase(n, search) != null) return true;
    var buf: [32]u8 = undefined;
    const digits = i18n.bufPrintTruncate(&buf, "{d}", .{id});
    return std.mem.find(u8, digits, search) != null;
}

pub fn draw(
    draft: *Draft,
    data: *PlayerState,
    ready: bool,
    running: bool,
    has_admin_file: bool,
    feedback: FooterFeedback,
) Action {
    var action: Action = .none;
    const locale = Names.currentLocale();
    if (data.avatar()) |item| draft.syncFromAvatar(item);

    const active_avatar = data.avatar();
    const dirty_n: usize = if (active_avatar) |item| draft.dirtyCount(item) else 0;

    {
        // Full-bleed split host eliminates the inset-box look so the agent search & roster
        // occupies a full edge-to-edge column from topbar hairline down to the sticky footer.
        const host_open = gui.pyrois_gui_v9_begin_split_host("control_agent_body", 56.0);
        defer gui.pyrois_gui_v9_end_split_host();
        if (host_open) {
            const left_open = gui.pyrois_gui_v9_begin_split_pane("control_agent_list", gui.pyrois_gui_v9_px(248), false, true);
            if (left_open) {
                const row_w = @max(gui.pyrois_gui_v9_px(120), gui.pyrois_gui_v9_avail_width());
                _ = gui.pyrois_gui_v9_inline_input_text(
                    "##agent_search_input",
                    tr("搜索已拥有角色…", "Search owned agents..."),
                    &draft.search,
                    draft.search.len + 1,
                    row_w,
                    34,
                    false,
                );
                gui.pyrois_gui_v9_vgap(10);

                const search = std.mem.sliceTo(&draft.search, 0);
                if (data.view == null) {
                    gui.pyrois_gui_v9_muted_text(if (running)
                        tr("正在读取账号角色…", "Loading agents...")
                    else
                        tr("请先启动服务器。", "Start the server first."));
                } else {
                    var found: usize = 0;
                    for (data.avatar_choices) |item| {
                        const owned_id = @backingInt(item.id);
                        const entry = Names.lookupEntry(.avatar, owned_id);
                        if (!matchesSearch(search, if (entry) |e| e.chs else null, if (entry) |e| e.en else null, owned_id)) continue;
                        found += 1;

                        var id_buf: [32]u8 = undefined;
                        var name_buf: [64]u8 = undefined;
                        var sub_buf: [64]u8 = undefined;
                        const label = if (entry) |e| blk: {
                            const txt = e.label(locale);
                            break :blk if (txt.len != 0) txt else i18n.bufPrintTruncateZ(&name_buf, "ID {d}", .{owned_id});
                        } else i18n.bufPrintTruncateZ(&name_buf, "ID {d}", .{owned_id});
                        const sub = i18n.formatTruncate(&sub_buf, "ID {d} · 影画 {d}", "ID {d} · M{d}", .{ owned_id, item.talents });
                        const selected = data.editor.avatar_id == owned_id;
                        if (gui.pyrois_gui_v9_selectable_card(
                            i18n.bufPrintTruncateZ(&id_buf, "ag_item_{d}", .{owned_id}),
                            label,
                            sub,
                            selected,
                            row_w,
                            false,
                            null,
                        ) and !selected) {
                            data.editor.fill(item.*);
                            draft.loadFromAvatar(item.*);
                        }
                        gui.pyrois_gui_v9_vgap(6);
                    }
                    if (found == 0) {
                        gui.pyrois_gui_v9_muted_text(tr("没有匹配的角色。", "No matching agents."));
                    }
                }
            }
            gui.pyrois_gui_v9_end_split_pane();

            gui.pyrois_gui_v9_same_line_gap(0);

            const right_open = gui.pyrois_gui_v9_begin_split_pane("control_agent_detail", 0, false, false);
            if (right_open) {
                if (active_avatar) |item| {
                    const owned_id = @backingInt(item.id);
                    const avail = gui.pyrois_gui_v9_avail_width();
                    const content_w = gui.pyrois_gui_v9_readable_width(avail, 840);

                    var name_buf: [64]u8 = undefined;
                    var id_meta_buf: [48]u8 = undefined;
                    const ag_name = Names.lookupLocale(.avatar, owned_id, locale) orelse
                        i18n.bufPrintTruncateZ(&name_buf, "ID {d}", .{owned_id});
                    const fav_lbl = tr("收藏", "Favorite");

                    gui.pyrois_gui_v9_title_text(ag_name);
                    gui.pyrois_gui_v9_same_line_gap(12);
                    _ = gui.pyrois_gui_v9_badge_vc(i18n.bufPrintTruncateZ(&id_meta_buf, "ID {d}", .{owned_id}), .muted, 28);
                    const fav_w = gui.pyrois_gui_v9_measure_toggle_w(fav_lbl);
                    gui.pyrois_gui_same_line();
                    gui.pyrois_gui_v9_align_right_in_px(content_w, fav_w);
                    _ = gui.pyrois_gui_v9_toggle_vc("agent_favorite", fav_lbl, &draft.favorite, 28, !ready, if (!ready) tr("请先启动服务器并读取账号", "Start the server and load an account first") else null);

                    gui.pyrois_gui_v9_hairline(true);

                    // Mindscape card (full-width rail + quick 0 / 6 toggles)
                    {
                        const ms_card = gui.pyrois_gui_v9_begin_hairline_card("agent_mindscape_card", false, 16, 10, content_w, 0);
                        defer gui.pyrois_gui_v9_end_hairline_card();
                        if (ms_card) {
                            const inner_w = @max(gui.pyrois_gui_v9_px(200), gui.pyrois_gui_v9_avail_width());
                            var ms_badge_buf: [32]u8 = undefined;
                            gui.pyrois_gui_v9_section_label(tr("影画", "Mindscape"));
                            gui.pyrois_gui_v9_same_line_gap(10);
                            _ = gui.pyrois_gui_v9_badge_vc(
                                i18n.formatTruncate(&ms_badge_buf, "当前 {d} / 6", "M{d} / 6", .{draft.talents}),
                                if (draft.talents != item.talents) .focus else .muted,
                                24,
                            );
                            const m0_lbl = tr("0 影画", "Base (0)");
                            const m6_lbl = tr("满影画 (6)", "Max (6)");
                            const gap_q = gui.pyrois_gui_v9_px(6);
                            const q_w = gui.pyrois_gui_v9_measure_button_w(m0_lbl, 64, 28) + gap_q + gui.pyrois_gui_v9_measure_button_w(m6_lbl, 86, 28);
                            gui.pyrois_gui_same_line();
                            gui.pyrois_gui_v9_align_right_in_px(inner_w, q_w);
                            if (gui.pyrois_gui_v9_button("agent_m0", m0_lbl, if (!ready) .disabled else if (draft.talents == 0) .selected else .subtle, 64, 28, null)) {
                                draft.talents = 0;
                            }
                            gui.pyrois_gui_v9_same_line_gap(6);
                            if (gui.pyrois_gui_v9_button("agent_m6", m6_lbl, if (!ready) .disabled else if (draft.talents == 6) .selected else .subtle, 86, 28, null)) {
                                draft.talents = 6;
                            }

                            var ms_id_buf: [32]u8 = undefined;
                            var ms_i: c_int = @intCast(@min(draft.talents, 6));
                            if (gui.pyrois_gui_v9_mindscape_rail(i18n.bufPrintTruncateZ(&ms_id_buf, "ag_{d}_ms", .{owned_id}), &ms_i, @intCast(@min(item.talents, 6)), inner_w)) {
                                draft.talents = @intCast(std.math.clamp(ms_i, 0, 6));
                            }
                        }
                    }

                    gui.pyrois_gui_v9_vgap(2);

                    // 6 combat skills grid (2x3 enlarged cards)
                    const max_btn_lbl = tr("全部满级 (12)", "Max all (12)");
                    gui.pyrois_gui_v9_section_label(tr("技能等级", "Combat Skills"));
                    gui.pyrois_gui_same_line();
                    gui.pyrois_gui_v9_align_right_in_px(content_w, gui.pyrois_gui_v9_measure_button_w(max_btn_lbl, 112, 30));
                    if (gui.pyrois_gui_v9_button("agent_max_skills", max_btn_lbl, if (ready) .subtle else .disabled, 112, 30, if (!ready) tr("请先启动服务器并读取账号", "Start the server and load an account first") else null)) {
                        draft.maxAllSkills();
                    }

                    const gap_px = gui.pyrois_gui_v9_px(12);
                    const cell_w = @max(gui.pyrois_gui_v9_px(160), (content_w - gap_px * 2) / 3.0);
                    for (combat_skills, 0..) |tag, idx| {
                        if (idx % 3 != 0) {
                            gui.pyrois_gui_v9_same_line_gap(12);
                        }
                        var sid_buf: [32]u8 = undefined;
                        var lv_i: c_int = @intCast(std.math.clamp(draft.skills[idx], 1, 12));
                        const base_i: c_int = @intCast(std.math.clamp(skillValue(item.skills, tag), 1, 12));
                        if (gui.pyrois_gui_v9_skill_bar_card(
                            i18n.bufPrintTruncateZ(&sid_buf, "ag_{d}_sk_{s}", .{ owned_id, @tagName(tag) }),
                            skillLabel(tag),
                            &lv_i,
                            base_i,
                            cell_w,
                            !ready,
                        )) {
                            draft.skills[idx] = @intCast(std.math.clamp(lv_i, 1, 12));
                        }
                    }

                    gui.pyrois_gui_v9_vgap(2);

                    // Outfit & Special Awakening as balanced side-by-side structured cards
                    gui.pyrois_gui_v9_section_label(tr("外观与觉醒", "Outfit & Awakening"));
                    const two_col = content_w >= gui.pyrois_gui_v9_px(440);
                    const card_w = if (two_col) (content_w - gap_px) / 2.0 else content_w;
                    var skin_i: c_int = @intCast(@min(draft.skin, 9_999_999));
                    var awake_i: c_int = @intCast(@min(draft.awakening, 9_999_999));
                    const dis_reason: ?[*:0]const u8 = if (!ready) tr("请先启动服务器", "Start the server first") else null;

                    {
                        const skin_card = gui.pyrois_gui_v9_begin_hairline_card("agent_skin_card", false, 14, 10, card_w, 0);
                        defer gui.pyrois_gui_v9_end_hairline_card();
                        if (skin_card) {
                            const cw = @max(gui.pyrois_gui_v9_px(140), gui.pyrois_gui_v9_avail_width());
                            gui.pyrois_gui_v9_heading_label(tr("时装 ID", "Outfit ID"));
                            if (gui.pyrois_gui_v9_stepper("agent_skin_step", &skin_i, 0, 9_999_999, @intCast(@min(@backingInt(item.skin_id), 9_999_999)), 10, cw, !ready, dis_reason)) {
                                draft.skin = @intCast(std.math.clamp(skin_i, 0, 9_999_999));
                            }
                            gui.pyrois_gui_v9_micro_label(tr("0 表示角色默认外观", "0 = Default outfit"));
                        }
                    }
                    if (two_col) {
                        gui.pyrois_gui_v9_same_line_gap(12);
                    }
                    {
                        const awake_card = gui.pyrois_gui_v9_begin_hairline_card("agent_awake_card", false, 14, 10, card_w, 0);
                        defer gui.pyrois_gui_v9_end_hairline_card();
                        if (awake_card) {
                            const cw = @max(gui.pyrois_gui_v9_px(140), gui.pyrois_gui_v9_avail_width());
                            gui.pyrois_gui_v9_heading_label(tr("特殊觉醒 ID", "Awakening ID"));
                            if (gui.pyrois_gui_v9_stepper("agent_awake_step", &awake_i, 0, 9_999_999, @intCast(@min(@backingInt(item.awakening_id), 9_999_999)), 10, cw, !ready, dis_reason)) {
                                draft.awakening = @intCast(std.math.clamp(awake_i, 0, 9_999_999));
                            }
                            gui.pyrois_gui_v9_micro_label(tr("0 表示未启用觉醒状态", "0 = Awakening disabled"));
                        }
                    }

                    if (has_admin_file) {
                        gui.pyrois_gui_v9_vgap(14);
                        gui.pyrois_gui_v9_hairline(true);
                        gui.pyrois_gui_v9_vgap(10);
                        if (gui.pyrois_gui_v9_button("agent_admin_file", tr("应用操作文件", "Apply operation file"), if (ready) .secondary else .disabled, 132, 32, if (!ready) tr("请先启动服务器并读取账号", "Start the server and load an account first") else null)) {
                            action = .apply_admin_file;
                        }
                    }
                } else {
                    gui.pyrois_gui_v9_vgap(16);
                    gui.pyrois_gui_v9_muted_text(if (!running)
                        tr("启动服务器并选择账号后可编辑角色。", "Start the server and select an account to edit agents.")
                    else if (data.view == null)
                        tr("正在读取账号角色数据…", "Loading account agents...")
                    else
                        tr("请选择左侧角色。", "Select an agent on the left."));
                }
            }
            gui.pyrois_gui_v9_end_split_pane();
        }
    }

    {
        const footer_open = gui.pyrois_gui_v9_begin_sticky_footer("control_agent_footer", 56.0);
        defer gui.pyrois_gui_v9_end_sticky_footer();
        if (footer_open) {
            if (feedback.pending) {
                gui.pyrois_gui_v9_status_dot_text_vc(tr("正在应用修改…", "Applying changes..."), .pending, true, 34);
                gui.pyrois_gui_same_line();
            } else if (dirty_n > 0) {
                var dbuf: [64]u8 = undefined;
                _ = gui.pyrois_gui_v9_badge_vc(i18n.formatTruncate(&dbuf, "{d} 项待应用", "{d} pending", .{dirty_n}), .focus, 34);
                gui.pyrois_gui_same_line();
            } else if (feedback.active and feedback.text.len != 0) {
                gui.pyrois_gui_v9_status_dot_text_vc(feedback.text, if (feedback.ok) .active else .failure, true, 34);
                gui.pyrois_gui_same_line();
            } else if (!running) {
                gui.pyrois_gui_v9_muted_text_vc(tr("服务器未运行", "Server stopped"), 34);
                gui.pyrois_gui_same_line();
            }

            const reset_lbl = tr("还原", "Reset");
            const apply_lbl = tr("应用修改", "Apply changes");
            const gap_px = gui.pyrois_gui_v9_px(8);
            const reset_w = gui.pyrois_gui_v9_measure_button_w(reset_lbl, 76, 34);
            const apply_w = gui.pyrois_gui_v9_measure_button_w(apply_lbl, 108, 34);
            gui.pyrois_gui_v9_align_right_px(reset_w + gap_px + apply_w, 34);

            if (gui.pyrois_gui_v9_button("agent_reset", reset_lbl, if (dirty_n > 0 and active_avatar != null) .secondary else .disabled, 76, 34, if (dirty_n == 0) tr("当前无待还原修改", "No changes to reset") else null)) {
                action = .reset_draft;
            }
            gui.pyrois_gui_v9_same_line_gap(8);
            const can_apply = ready and active_avatar != null and dirty_n > 0;
            const apply_reason: ?[*:0]const u8 = if (!running)
                tr("请先启动服务器", "Start the server first")
            else if (active_avatar == null)
                tr("请先选择角色", "Select an agent first")
            else if (dirty_n == 0)
                tr("请先修改至少一项属性", "Change at least one attribute first")
            else if (!ready)
                tr("后台操作进行中", "Operation in progress")
            else
                null;
            if (gui.pyrois_gui_v9_button("agent_apply", apply_lbl, if (can_apply) .primary else .disabled, 108, 34, apply_reason)) {
                action = .apply_changes;
            }
        }
    }

    return action;
}

test "character draft loads avatar fields, computes dirty count, and never emits level or core" {
    const avatar: game.Player.Avatar = .{
        .id = @fromBackingInt(1091),
        .level = 50,
        .talents = 2,
        .skin_id = @fromBackingInt(311),
        .awakening_id = @fromBackingInt(0),
        .favorite = false,
        .skills = .{ .common = 7, .evade = 5, .assist = 6, .special = 8, .cooperate = 9, .unique = 10, .core = 3 },
    };
    var draft: Draft = .{};
    draft.loadFromAvatar(avatar);
    try std.testing.expect(draft.initialized);
    try std.testing.expectEqual(@as(usize, 0), draft.dirtyCount(avatar));

    draft.talents = 6;
    draft.skin = 312;
    draft.awakening = 421;
    draft.favorite = true;
    draft.skills[0] = 12; // common
    draft.skills[3] = 12; // special

    var out: [max_changes]AvatarField = undefined;
    const changes = draft.collectChanges(avatar, &out);
    try std.testing.expectEqual(@as(usize, 6), changes.len);
    for (changes) |chg| {
        try std.testing.expect(chg != .level);
        if (chg == .skill) {
            try std.testing.expect(chg.skill.kind != .core);
        }
    }
    try std.testing.expectEqual(@as(u32, 6), changes[0].talents);
    try std.testing.expectEqual(SkillField.common, changes[1].skill.kind);
    try std.testing.expectEqual(@as(u32, 12), changes[1].skill.level);
    try std.testing.expectEqual(SkillField.special, changes[2].skill.kind);
    try std.testing.expectEqual(@as(u32, 312), changes[3].skin);
    try std.testing.expectEqual(@as(u32, 421), changes[4].awakening);
    try std.testing.expect(changes[5].favorite);
}

test "maxAllSkills only touches the 6 combat skills and preserves identity fields" {
    const avatar: game.Player.Avatar = .{
        .id = @fromBackingInt(1011),
        .talents = 1,
        .skin_id = @fromBackingInt(100),
        .awakening_id = @fromBackingInt(200),
        .favorite = true,
        .skills = .{ .common = 1, .evade = 12, .assist = 4, .special = 5, .cooperate = 6, .unique = 7, .core = 2 },
    };
    var draft: Draft = .{};
    draft.loadFromAvatar(avatar);
    draft.maxAllSkills();

    var out: [max_changes]AvatarField = undefined;
    const changes = draft.collectChanges(avatar, &out);
    // evade was already 12, so only 5 skills change.
    try std.testing.expectEqual(@as(usize, 5), changes.len);
    for (changes) |chg| {
        try std.testing.expect(chg == .skill);
        try std.testing.expect(chg.skill.kind != .core);
        try std.testing.expect(chg.skill.kind != .evade);
        try std.testing.expectEqual(@as(u32, 12), chg.skill.level);
    }
    try std.testing.expectEqual(@as(u32, 1), draft.talents);
    try std.testing.expectEqual(@as(u32, 100), draft.skin);
    try std.testing.expectEqual(@as(u32, 200), draft.awakening);
    try std.testing.expect(draft.favorite);
}
