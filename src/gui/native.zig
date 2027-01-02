pub const FrameResult = enum(c_int) {
    failed = -1,
    closed = 0,
    ready = 1,
    idle = 2,
};

// This small ABI mirrors native.h; no C++ structures cross the boundary.
pub extern fn pyrois_gui_open(hidden: bool) bool;
pub extern fn pyrois_gui_close() void;
pub extern fn pyrois_gui_begin_frame() FrameResult;
pub extern fn pyrois_gui_render() bool;
pub extern fn pyrois_gui_begin_workspace() bool;
pub extern fn pyrois_gui_end_workspace() void;
pub extern fn pyrois_gui_begin_sidebar(rows: c_int) bool;
pub extern fn pyrois_gui_begin_v9_content(id: [*:0]const u8) bool;
pub extern fn pyrois_gui_end_child() void;
pub const MenuAction = enum(c_int) { none, about };
pub extern fn pyrois_gui_take_menu_action() MenuAction;
pub extern fn pyrois_gui_sidebar_footer(version: [*:0]const u8) void;
pub const NavRow = enum(c_int) { page, child, child_last, closed, open };
pub extern fn pyrois_gui_navigation_item(label: [*:0]const u8, selected: bool, row: NavRow, has_ok_dot: bool, tag: ?[*:0]const u8) bool;
pub extern fn pyrois_gui_muted(text: [*:0]const u8) void;
pub const StatusTone = enum(c_int) { neutral, active, pending, failure };
pub extern fn pyrois_gui_disclosure(label: [*:0]const u8) bool;
pub extern fn pyrois_gui_at_bottom() bool;
pub extern fn pyrois_gui_scroll_bottom() void;
pub extern fn pyrois_gui_open_popup(id: [*:0]const u8) void;
pub extern fn pyrois_gui_begin_popup(id: [*:0]const u8) bool;
pub extern fn pyrois_gui_end_popup() void;
pub extern fn pyrois_gui_close_popup() void;
pub extern fn pyrois_gui_open_url(url: [*:0]const u8) bool;
pub extern fn pyrois_gui_begin_about_popup(id: [*:0]const u8, width_logical: f32) bool;
pub extern fn pyrois_gui_end_about_popup() void;
pub extern fn pyrois_gui_about_header(title: [*:0]const u8, version_line: [*:0]const u8, width_px: f32) bool;
pub extern fn pyrois_gui_about_full_divider(width_px: f32) void;
pub extern fn pyrois_gui_about_info_row(label: [*:0]const u8, value: [*:0]const u8, mono_value: bool, width_px: f32) void;
pub extern fn pyrois_gui_about_note(text: [*:0]const u8, width_px: f32) void;
pub extern fn pyrois_gui_about_star_banner(message: [*:0]const u8, button_label: [*:0]const u8, width_px: f32) bool;
pub extern fn pyrois_gui_set_theme(light: bool) void;
pub extern fn pyrois_gui_set_reduced_motion(reduced: bool) void;
pub extern fn pyrois_gui_system_chinese() bool;
pub extern fn pyrois_gui_set_language(english: bool) void;
pub const Geometry = @import("preferences.zig").Geometry;
pub extern fn pyrois_gui_get_geometry(geometry: *Geometry) bool;
pub extern fn pyrois_gui_set_geometry(geometry: *const Geometry) void;
pub extern fn pyrois_gui_hide_to_tray() bool;
pub extern fn pyrois_gui_take_exit_request() bool;
pub extern fn pyrois_gui_text(text: [*:0]const u8) void;
pub extern fn pyrois_gui_text_wrapped(text: [*]const u8, length: usize) void;
pub extern fn pyrois_gui_separator() void;
pub extern fn pyrois_gui_same_line() void;
pub extern fn pyrois_gui_begin_disabled(disabled: bool) void;
pub extern fn pyrois_gui_end_disabled() void;
pub extern fn pyrois_gui_choose_eous(path: [*]u16, capacity: u32) u32;
pub extern fn pyrois_gui_choose_game(path: [*]u16, capacity: u32) u32;
pub extern fn pyrois_gui_choose_backup(path: [*]u16, capacity: u32, save: bool) u32;
pub extern fn pyrois_gui_choose_diagnostics(path: [*]u16, capacity: u32) u32;
pub extern fn pyrois_gui_choose_ziff(path: [*]u16, capacity: u32) u32;
pub extern fn pyrois_gui_input_text(label: [*:0]const u8, buffer: [*]u8, capacity: usize) bool;
pub extern fn pyrois_gui_input_password(label: [*:0]const u8, buffer: [*]u8, capacity: usize) bool;
pub extern fn pyrois_gui_picker_search(hint: [*:0]const u8, buffer: [*]u8, capacity: usize) void;
pub extern fn pyrois_gui_selectable(label: [*:0]const u8, selected: bool) bool;
pub extern fn pyrois_gui_checkbox(label: [*:0]const u8, value: *bool) void;
pub extern fn pyrois_gui_take_close_request() bool;
pub extern fn pyrois_gui_confirm_close() void;
pub extern fn pyrois_gui_wake() void;
pub extern fn pyrois_gui_wait_for_update() void;
pub extern fn pyrois_gui_show_save_retry(detail: [*:0]const u8) void;
pub extern fn pyrois_gui_version() [*:0]const u8;
pub extern fn pyrois_gui_last_error() [*:0]const u8;
pub extern fn pyrois_gui_show_error() void;
pub extern fn pyrois_gui_show_argument_error(message: [*:0]const u8) void;

pub extern fn pyrois_gui_begin_sized_popup(id: [*:0]const u8, width: f32, height: f32, open: *bool) bool;
pub extern fn pyrois_gui_other_popup_open(id: [*:0]const u8) bool;
pub extern fn pyrois_gui_begin_details_body() bool;

pub extern fn pyrois_gui_begin_console(id: [*:0]const u8, reserve_footer: bool) bool;
pub extern fn pyrois_gui_end_console() void;
pub extern fn pyrois_gui_begin_console_lines() void;
pub extern fn pyrois_gui_end_console_lines() void;
pub extern fn pyrois_gui_console_reserve_width(text: [*]const u8, length: usize) void;
pub extern fn pyrois_gui_console_line(text: [*]const u8, length: usize, tone: StatusTone) void;
pub const ConsoleLineFn = *const fn (*anyopaque, usize) callconv(.c) void;
pub extern fn pyrois_gui_console_clipped_lines(count: usize, render: ConsoleLineFn, ctx: *anyopaque) void;
pub extern fn pyrois_gui_console_scroll_y() f32;
pub extern fn pyrois_gui_scroll_top() void;
pub extern fn pyrois_gui_item_hint(text: [*:0]const u8) void;
pub extern fn pyrois_gui_status_text(text: [*]const u8, length: usize, tone: StatusTone) void;
pub extern fn pyrois_gui_set_clipboard_text(text: [*:0]const u8) void;

pub const V9ButtonKind = enum(c_int) {
    secondary = 0,
    primary = 1,
    selected = 2,
    subtle = 3,
    danger = 4,
    danger_ghost = 5,
    disabled = 6,
};

pub const V9BadgeKind = enum(c_int) {
    focus = 0,
    warn = 1,
    err = 2,
    muted = 3,
    outline = 4,
};

pub const V9ElideMode = enum(c_int) {
    end = 0,
    middle_path = 1,
    pin_suffix = 2,
    edge_fade = 3,
};

pub extern fn pyrois_gui_v9_button(id: [*:0]const u8, label: [*:0]const u8, kind: V9ButtonKind, min_logical_w: f32, logical_h: f32, disabled_reason: ?[*:0]const u8) bool;
pub extern fn pyrois_gui_v9_segmented(id: [*:0]const u8, labels: [*]const [*:0]const u8, count: c_int, active_idx: *c_int, logical_h: f32, fixed_width_px: f32, disabled: bool, disabled_reason: ?[*:0]const u8) bool;
pub extern fn pyrois_gui_v9_toggle(id: [*:0]const u8, label: [*:0]const u8, value: *bool, disabled: bool, disabled_reason: ?[*:0]const u8) bool;
pub extern fn pyrois_gui_v9_direct_select(id: [*:0]const u8, labels: [*]const [*:0]const u8, count: c_int, active_idx: *c_int, dirty: bool, logical_h: f32) bool;
pub extern fn pyrois_gui_v9_mindscape_rail(id: [*:0]const u8, value: *c_int, base_value: c_int, width_px: f32) bool;
pub extern fn pyrois_gui_v9_stepper(id: [*:0]const u8, value: *c_int, min_v: c_int, max_v: c_int, base_v: c_int, step_fast: c_int, width_px: f32, disabled: bool, disabled_reason: ?[*:0]const u8) bool;
pub extern fn pyrois_gui_v9_badge(label: [*:0]const u8, kind: V9BadgeKind) f32;
pub extern fn pyrois_gui_v9_rank_badge(rank: u8, logical_sz: f32) void;
pub extern fn pyrois_gui_v9_dual_bar(id: [*:0]const u8, direct_ratio: f32, width_px: f32, logical_h: f32) void;
pub extern fn pyrois_gui_v9_dual_bar_tip(id: [*:0]const u8, direct_ratio: f32, width_px: f32, logical_h: f32, tooltip: ?[*:0]const u8) void;
pub extern fn pyrois_gui_v9_split_legend(left_label: [*:0]const u8, right_label: [*:0]const u8, row_h_logical: f32) void;
pub extern fn pyrois_gui_v9_row_rule(width_px: f32) void;
pub extern fn pyrois_gui_v9_compare_metric(label: [*:0]const u8, pair_text: [*:0]const u8, delta_text: [*:0]const u8, delta_tone: StatusTone, tooltip: ?[*:0]const u8, width_px: f32) void;
pub extern fn pyrois_gui_v9_elided_text(text: [*:0]const u8, max_w: f32, mode: V9ElideMode, short_form: ?[*:0]const u8, pin_suffix: ?[*:0]const u8) bool;
pub extern fn pyrois_gui_v9_disabled_hint(reason: ?[*:0]const u8) void;
pub extern fn pyrois_gui_v9_readable_width(available_width: f32, max_logical_width: f32) f32;
pub extern fn pyrois_gui_v9_begin_topbar(id: [*:0]const u8, title: [*:0]const u8) bool;
pub extern fn pyrois_gui_v9_begin_topbar_tagged(id: [*:0]const u8, title: [*:0]const u8, tag: ?[*:0]const u8, tag_hint: ?[*:0]const u8) bool;
pub extern fn pyrois_gui_v9_end_topbar() void;
pub extern fn pyrois_gui_v9_begin_body(id: [*:0]const u8, reserve_footer_logical_h: f32, scrollable: bool) bool;
pub extern fn pyrois_gui_v9_end_body() void;
pub extern fn pyrois_gui_v9_begin_sticky_footer(id: [*:0]const u8, logical_h: f32) bool;
pub extern fn pyrois_gui_v9_end_sticky_footer() void;
pub extern fn pyrois_gui_v9_begin_soft_well(id: [*:0]const u8, pad_x_logical: f32, pad_y_logical: f32, height_px: f32) bool;
pub extern fn pyrois_gui_v9_end_soft_well() void;
pub extern fn pyrois_gui_v9_begin_alert_well(id: [*:0]const u8, badge_kind: V9BadgeKind) bool;
pub extern fn pyrois_gui_v9_end_alert_well() void;
pub extern fn pyrois_gui_v9_hairline(subtle: bool) void;
pub extern fn pyrois_gui_v9_section_label(text: [*:0]const u8) void;
pub extern fn pyrois_gui_v9_status_dot_text(label: [*:0]const u8, tone: StatusTone, show_dot: bool) void;
pub extern fn pyrois_gui_v9_step_header(step_number: c_int, title: [*:0]const u8, active: bool, completed: bool) void;
pub extern fn pyrois_gui_v9_table_header(titles: [*]const [*:0]const u8, fracs: [*]const f32, align_right: [*]const bool, col_count: c_int, width_px: f32) void;
pub extern fn pyrois_gui_v9_combo_trigger(id: [*:0]const u8, preview_text: [*:0]const u8, width_px: f32, logical_h: f32, disabled: bool, disabled_reason: ?[*:0]const u8) bool;
pub extern fn pyrois_gui_v9_px(logical: f32) f32;
pub extern fn pyrois_gui_v9_avail_width() f32;
pub extern fn pyrois_gui_v9_measure_button_w(label: [*:0]const u8, min_logical_w: f32, logical_h: f32) f32;
pub extern fn pyrois_gui_v9_measure_toggle_w(label: [*:0]const u8) f32;
pub extern fn pyrois_gui_v9_align_right_px(item_width_px: f32, row_h_logical: f32) void;
pub extern fn pyrois_gui_v9_set_cursor_x_rel(offset_px: f32) void;
pub extern fn pyrois_gui_v9_vgap(logical_px: f32) void;
pub extern fn pyrois_gui_v9_same_line_gap(logical_px: f32) void;
pub extern fn pyrois_gui_v9_muted_text(text: [*:0]const u8) void;
pub extern fn pyrois_gui_v9_align_right_in_px(max_width_px: f32, item_width_px: f32) void;
pub extern fn pyrois_gui_v9_hero_metric(label: [*:0]const u8, value: [*:0]const u8, tooltip: ?[*:0]const u8, width_px: f32) void;
pub extern fn pyrois_gui_v9_table_row(id: [*:0]const u8, width_px: f32, logical_h: f32, fracs: [*]const f32, align_right: [*]const bool, cells: [*]const [*:0]const u8, col_count: c_int, selected: bool, mono_numeric: bool) bool;
pub extern fn pyrois_gui_v9_selectable_card(id: [*:0]const u8, title: [*:0]const u8, subtitle: ?[*:0]const u8, selected: bool, width_px: f32, disabled: bool, disabled_reason: ?[*:0]const u8) bool;
pub extern fn pyrois_gui_v9_begin_split_pane(id: [*:0]const u8, width_px: f32, soft_bg: bool, border_right: bool) bool;
pub extern fn pyrois_gui_v9_end_split_pane() void;
pub extern fn pyrois_gui_v9_begin_combo_popup(id: [*:0]const u8, width_px: f32, max_h_logical: f32) bool;
pub extern fn pyrois_gui_v9_end_combo_popup() void;
pub extern fn pyrois_gui_v9_skill_bar_card(id: [*:0]const u8, skill_name: [*:0]const u8, level: *c_int, base_level: c_int, width_px: f32, disabled: bool) bool;
pub extern fn pyrois_gui_v9_begin_hairline_card(id: [*:0]const u8, elevated: bool, pad_x_logical: f32, pad_y_logical: f32, width_px: f32, height_px: f32) bool;
pub extern fn pyrois_gui_v9_end_hairline_card() void;
pub extern fn pyrois_gui_v9_disc_pip_bar(id: [*:0]const u8, used: c_int, max_pips: c_int, width_px: f32) void;
pub extern fn pyrois_gui_v9_measure_badge_w(label: [*:0]const u8) f32;
pub extern fn pyrois_gui_v9_badge_vc(label: [*:0]const u8, kind: V9BadgeKind, row_h_logical: f32) f32;
pub extern fn pyrois_gui_v9_muted_text_vc(text: [*:0]const u8, row_h_logical: f32) void;
pub extern fn pyrois_gui_v9_text_vc(text: [*:0]const u8, row_h_logical: f32, semibold: bool) void;
pub extern fn pyrois_gui_v9_elided_text_vc(text: [*:0]const u8, max_w: f32, row_h_logical: f32, mode: V9ElideMode, short_form: ?[*:0]const u8, pin_suffix: ?[*:0]const u8) bool;
pub extern fn pyrois_gui_v9_inline_input_text(id: [*:0]const u8, hint: ?[*:0]const u8, buffer: [*]u8, capacity: usize, width_px: f32, logical_h: f32, disabled: bool) bool;
pub extern fn pyrois_gui_v9_begin_split_host(id: [*:0]const u8, reserve_footer_logical_h: f32) bool;
pub extern fn pyrois_gui_v9_end_split_host() void;
pub extern fn pyrois_gui_v9_begin_framed_well(id: [*:0]const u8, pad_x_logical: f32, pad_y_logical: f32, height_px: f32) bool;
pub extern fn pyrois_gui_v9_end_framed_well() void;
pub extern fn pyrois_gui_v9_stat_pill(label: [*:0]const u8, roll_tag: ?[*:0]const u8, value: [*:0]const u8, highlighted: bool, width_px: f32, logical_h: f32) void;
pub extern fn pyrois_gui_v9_title_text(text: [*:0]const u8) void;
pub extern fn pyrois_gui_v9_italic_subtitle_vc(text: [*:0]const u8, row_h_logical: f32) void;
pub extern fn pyrois_gui_v9_heading_label(text: [*:0]const u8) void;
pub extern fn pyrois_gui_v9_toggle_vc(id: [*:0]const u8, label: [*:0]const u8, value: *bool, row_h_logical: f32, disabled: bool, disabled_reason: ?[*:0]const u8) bool;
pub extern fn pyrois_gui_v9_status_dot_text_vc(label: [*:0]const u8, tone: StatusTone, show_dot: bool, row_h_logical: f32) void;
pub extern fn pyrois_gui_v9_begin_body_pad(id: [*:0]const u8, reserve_footer_logical_h: f32, pad_x_logical: f32, pad_y_logical: f32, scrollable: bool) bool;
pub extern fn pyrois_gui_v9_micro_label(text: [*:0]const u8) void;
pub extern fn pyrois_gui_v9_item_header(rank: u8, title: [*:0]const u8, slot_tag: ?[*:0]const u8, width_px: f32) void;
pub extern fn pyrois_gui_v9_weapon_picker_item(id: [*:0]const u8, rank: u8, name: [*:0]const u8, id_text: ?[*:0]const u8, selected: bool, width_px: f32) bool;
pub extern fn pyrois_gui_v9_schedule_picker_item(id: [*:0]const u8, period_text: [*:0]const u8, detail_text: ?[*:0]const u8, two_line: bool, selected: bool, width_px: f32) bool;
pub extern fn pyrois_gui_v9_elided_text_sized_vc(text: [*:0]const u8, max_w: f32, row_h_logical: f32, font_sz_logical: f32, semibold: bool, muted: bool, mode: V9ElideMode) bool;
pub extern fn pyrois_gui_v9_begin_step_block(step_number: c_int, title: [*:0]const u8, status_badge: ?[*:0]const u8, badge_kind: V9BadgeKind, active: bool, completed: bool, is_last: bool, width_px: f32) void;
pub extern fn pyrois_gui_v9_end_step_block() void;
pub extern fn pyrois_gui_v9_status_dot_text_sized_vc(label: [*:0]const u8, tone: StatusTone, show_dot: bool, font_sz_logical: f32, row_h_logical: f32) void;
pub extern fn pyrois_gui_v9_muted_text_sized(text: [*:0]const u8, font_sz_logical: f32) void;
pub extern fn pyrois_gui_v9_stat_cell(label: [*:0]const u8, value: [*:0]const u8, delta_text: ?[*:0]const u8, delta_tone: StatusTone, width_px: f32) void;
pub extern fn pyrois_gui_v9_setting_toggle_row(id: [*:0]const u8, title: [*:0]const u8, description: ?[*:0]const u8, value: *bool, width_px: f32, disabled: bool, disabled_reason: ?[*:0]const u8) bool;
pub extern fn pyrois_gui_v9_begin_clean_modal(id: [*:0]const u8, width_logical: f32) bool;
pub extern fn pyrois_gui_v9_end_clean_modal() void;
pub extern fn pyrois_gui_v9_clean_modal_header(title: [*:0]const u8, subtitle: ?[*:0]const u8, width_px: f32) bool;
pub extern fn pyrois_gui_v9_squad_slot_chip(id: [*:0]const u8, slot_index: c_int, agent_name: ?[*:0]const u8, empty_label: [*:0]const u8, width_px: f32) bool;
pub extern fn pyrois_gui_v9_selectable_card_compact(id: [*:0]const u8, title: [*:0]const u8, subtitle: ?[*:0]const u8, selected: bool, width_px: f32, disabled: bool, disabled_reason: ?[*:0]const u8) bool;
