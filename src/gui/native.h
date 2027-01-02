#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

enum PyroisFrameResult {
    PYROIS_FRAME_FAILED = -1,
    PYROIS_FRAME_CLOSED = 0,
    PYROIS_FRAME_READY = 1,
    PYROIS_FRAME_IDLE = 2,
};

bool pyrois_gui_open(bool hidden);
void pyrois_gui_close(void);
enum PyroisFrameResult pyrois_gui_begin_frame(void);
bool pyrois_gui_render(void);
bool pyrois_gui_begin_workspace(void);
void pyrois_gui_end_workspace(void);
bool pyrois_gui_begin_sidebar(int rows);
bool pyrois_gui_begin_v9_content(const char* id);
void pyrois_gui_end_child(void);
enum PyroisMenuAction { PYROIS_MENU_NONE, PYROIS_MENU_ABOUT };
enum PyroisMenuAction pyrois_gui_take_menu_action(void);
void pyrois_gui_sidebar_footer(const char* version);
enum PyroisNavRow { PYROIS_NAV_PAGE, PYROIS_NAV_CHILD, PYROIS_NAV_CHILD_LAST, PYROIS_NAV_CLOSED, PYROIS_NAV_OPEN };
bool pyrois_gui_navigation_item(const char* label, bool selected, enum PyroisNavRow row, bool has_ok_dot, const char* tag);
void pyrois_gui_muted(const char* text);
enum PyroisStatusTone { PYROIS_STATUS_NEUTRAL, PYROIS_STATUS_ACTIVE, PYROIS_STATUS_PENDING, PYROIS_STATUS_ERROR };
bool pyrois_gui_disclosure(const char* label);
bool pyrois_gui_at_bottom(void);
void pyrois_gui_scroll_bottom(void);
void pyrois_gui_open_popup(const char* id);
bool pyrois_gui_begin_popup(const char* id);
void pyrois_gui_end_popup(void);
void pyrois_gui_close_popup(void);
bool pyrois_gui_open_url(const char* url);
bool pyrois_gui_begin_about_popup(const char* id, float width_logical);
void pyrois_gui_end_about_popup(void);
bool pyrois_gui_about_header(const char* title, const char* version_line, float width_px);
void pyrois_gui_about_full_divider(float width_px);
void pyrois_gui_about_info_row(const char* label, const char* value, bool mono_value, float width_px);
void pyrois_gui_about_note(const char* text, float width_px);
bool pyrois_gui_about_star_banner(const char* message, const char* button_label, float width_px);
void pyrois_gui_set_theme(bool light);
void pyrois_gui_set_reduced_motion(bool reduced);
bool pyrois_gui_system_chinese(void);
void pyrois_gui_set_language(bool english);
struct PyroisGeometry { int32_t x, y, width, height; bool maximized, valid; };
bool pyrois_gui_get_geometry(struct PyroisGeometry* geometry);
void pyrois_gui_set_geometry(const struct PyroisGeometry* geometry);
bool pyrois_gui_hide_to_tray(void);
bool pyrois_gui_take_exit_request(void);
void pyrois_gui_text(const char* text);
void pyrois_gui_text_wrapped(const char* text, size_t length);
void pyrois_gui_separator(void);
void pyrois_gui_same_line(void);
void pyrois_gui_begin_disabled(bool disabled);
void pyrois_gui_end_disabled(void);
uint32_t pyrois_gui_choose_eous(uint16_t* path, uint32_t capacity);
uint32_t pyrois_gui_choose_game(uint16_t* path, uint32_t capacity);
uint32_t pyrois_gui_choose_backup(uint16_t* path, uint32_t capacity, bool save);
uint32_t pyrois_gui_choose_diagnostics(uint16_t* path, uint32_t capacity);
uint32_t pyrois_gui_choose_ziff(uint16_t* path, uint32_t capacity);
bool pyrois_gui_input_text(const char* label, char* buffer, size_t capacity);
bool pyrois_gui_input_password(const char* label, char* buffer, size_t capacity);
void pyrois_gui_picker_search(const char* hint, char* buffer, size_t capacity);
bool pyrois_gui_selectable(const char* label, bool selected);
void pyrois_gui_checkbox(const char* label, bool* value);
bool pyrois_gui_take_close_request(void);
void pyrois_gui_confirm_close(void);
void pyrois_gui_wake(void);
void pyrois_gui_wait_for_update(void);
void pyrois_gui_show_save_retry(const char* detail);
const char* pyrois_gui_version(void);
const char* pyrois_gui_last_error(void);
void pyrois_gui_show_error(void);
void pyrois_gui_show_argument_error(const char* message);

bool pyrois_gui_begin_sized_popup(const char* id, float width, float height, bool* open);
bool pyrois_gui_other_popup_open(const char* id);
bool pyrois_gui_begin_details_body(void);

bool pyrois_gui_begin_console(const char* id, bool reserve_footer);
void pyrois_gui_end_console(void);
void pyrois_gui_begin_console_lines(void);
void pyrois_gui_end_console_lines(void);
void pyrois_gui_console_reserve_width(const char* text, size_t length);
void pyrois_gui_console_line(const char* text, size_t length, enum PyroisStatusTone tone);
typedef void (*PyroisConsoleLineFn)(void* ctx, size_t index);
void pyrois_gui_console_clipped_lines(size_t count, PyroisConsoleLineFn render, void* ctx);
float pyrois_gui_console_scroll_y(void);
void pyrois_gui_scroll_top(void);
void pyrois_gui_item_hint(const char* text);
void pyrois_gui_status_text(const char* text, size_t length, enum PyroisStatusTone tone);
void pyrois_gui_set_clipboard_text(const char* text);

enum PyroisV9ButtonKind {
    PYROIS_V9_BTN_SECONDARY = 0,
    PYROIS_V9_BTN_PRIMARY = 1,
    PYROIS_V9_BTN_SELECTED = 2,
    PYROIS_V9_BTN_SUBTLE = 3,
    PYROIS_V9_BTN_DANGER = 4,
    PYROIS_V9_BTN_DANGER_GHOST = 5,
    PYROIS_V9_BTN_DISABLED = 6,
};

enum PyroisV9BadgeKind {
    PYROIS_V9_BADGE_FOCUS = 0,
    PYROIS_V9_BADGE_WARN = 1,
    PYROIS_V9_BADGE_ERROR = 2,
    PYROIS_V9_BADGE_MUTED = 3,
    PYROIS_V9_BADGE_OUTLINE = 4,
};

enum PyroisV9ElideMode {
    PYROIS_V9_ELIDE_END = 0,
    PYROIS_V9_ELIDE_MIDDLE_PATH = 1,
    PYROIS_V9_ELIDE_PIN_SUFFIX = 2,
    PYROIS_V9_ELIDE_EDGE_FADE = 3,
};

bool pyrois_gui_v9_button(const char* id, const char* label, int kind,
    float min_logical_w, float logical_h, const char* disabled_reason);
bool pyrois_gui_v9_segmented(const char* id, const char* const* labels, int count, int* active_idx,
    float logical_h, float fixed_width_px, bool disabled, const char* disabled_reason);
bool pyrois_gui_v9_toggle(const char* id, const char* label, bool* value,
    bool disabled, const char* disabled_reason);
bool pyrois_gui_v9_direct_select(const char* id, const char* const* labels, int count, int* active_idx,
    bool dirty, float logical_h);
bool pyrois_gui_v9_mindscape_rail(const char* id, int* value, int base_value, float width_px);
bool pyrois_gui_v9_stepper(const char* id, int* value, int min_v, int max_v, int base_v,
    int step_fast, float width_px, bool disabled, const char* disabled_reason);
float pyrois_gui_v9_badge(const char* label, int kind);
void pyrois_gui_v9_rank_badge(char rank, float logical_sz);
void pyrois_gui_v9_dual_bar(const char* id, float direct_ratio, float width_px, float logical_h);
void pyrois_gui_v9_dual_bar_tip(const char* id, float direct_ratio, float width_px, float logical_h, const char* tooltip);
void pyrois_gui_v9_split_legend(const char* left_label, const char* right_label, float row_h_logical);
void pyrois_gui_v9_row_rule(float width_px);
void pyrois_gui_v9_compare_metric(const char* label, const char* pair_text, const char* delta_text,
    int delta_tone, const char* tooltip, float width_px);
bool pyrois_gui_v9_elided_text(const char* text, float max_w, int mode,
    const char* short_form, const char* pin_suffix);
void pyrois_gui_v9_disabled_hint(const char* reason);
float pyrois_gui_v9_readable_width(float available_width, float max_logical_width);
bool pyrois_gui_v9_begin_topbar(const char* id, const char* title);
bool pyrois_gui_v9_begin_topbar_tagged(const char* id, const char* title, const char* tag, const char* tag_hint);
void pyrois_gui_v9_end_topbar(void);
bool pyrois_gui_v9_begin_body(const char* id, float reserve_footer_logical_h, bool scrollable);
void pyrois_gui_v9_end_body(void);
bool pyrois_gui_v9_begin_sticky_footer(const char* id, float logical_h);
void pyrois_gui_v9_end_sticky_footer(void);
bool pyrois_gui_v9_begin_soft_well(const char* id, float pad_x_logical, float pad_y_logical, float height_px);
void pyrois_gui_v9_end_soft_well(void);
bool pyrois_gui_v9_begin_alert_well(const char* id, int badge_kind);
void pyrois_gui_v9_end_alert_well(void);
void pyrois_gui_v9_hairline(bool subtle);
void pyrois_gui_v9_section_label(const char* text);
void pyrois_gui_v9_status_dot_text(const char* label, int tone, bool show_dot);
void pyrois_gui_v9_step_header(int step_number, const char* title, bool active, bool completed);
void pyrois_gui_v9_table_header(const char* const* titles, const float* fracs, const bool* align_right,
    int col_count, float width_px);
bool pyrois_gui_v9_combo_trigger(const char* id, const char* preview_text, float width_px, float logical_h,
    bool disabled, const char* disabled_reason);
float pyrois_gui_v9_px(float logical);
float pyrois_gui_v9_avail_width(void);
float pyrois_gui_v9_measure_button_w(const char* label, float min_logical_w, float logical_h);
float pyrois_gui_v9_measure_toggle_w(const char* label);
void pyrois_gui_v9_align_right_px(float item_width_px, float row_h_logical);
void pyrois_gui_v9_set_cursor_x_rel(float offset_px);
void pyrois_gui_v9_vgap(float logical_px);
void pyrois_gui_v9_same_line_gap(float logical_px);
void pyrois_gui_v9_muted_text(const char* text);
void pyrois_gui_v9_align_right_in_px(float max_width_px, float item_width_px);
void pyrois_gui_v9_hero_metric(const char* label, const char* value, const char* tooltip, float width_px);
bool pyrois_gui_v9_table_row(const char* id, float width_px, float logical_h,
    const float* fracs, const bool* align_right, const char* const* cells,
    int col_count, bool selected, bool mono_numeric);
bool pyrois_gui_v9_selectable_card(const char* id, const char* title, const char* subtitle,
    bool selected, float width_px, bool disabled, const char* disabled_reason);
bool pyrois_gui_v9_begin_split_pane(const char* id, float width_px, bool soft_bg, bool border_right);
void pyrois_gui_v9_end_split_pane(void);
bool pyrois_gui_v9_begin_combo_popup(const char* id, float width_px, float max_h_logical);
void pyrois_gui_v9_end_combo_popup(void);
bool pyrois_gui_v9_skill_bar_card(const char* id, const char* skill_name, int* level, int base_level,
    float width_px, bool disabled);
bool pyrois_gui_v9_begin_hairline_card(const char* id, bool elevated, float pad_x_logical,
    float pad_y_logical, float width_px, float height_px);
void pyrois_gui_v9_end_hairline_card(void);
void pyrois_gui_v9_disc_pip_bar(const char* id, int used, int max_pips, float width_px);
float pyrois_gui_v9_measure_badge_w(const char* label);
float pyrois_gui_v9_badge_vc(const char* label, int kind, float row_h_logical);
void pyrois_gui_v9_muted_text_vc(const char* text, float row_h_logical);
void pyrois_gui_v9_text_vc(const char* text, float row_h_logical, bool semibold);
bool pyrois_gui_v9_elided_text_vc(const char* text, float max_w, float row_h_logical, int mode,
    const char* short_form, const char* pin_suffix);
bool pyrois_gui_v9_inline_input_text(const char* id, const char* hint, char* buffer, size_t capacity,
    float width_px, float logical_h, bool disabled);
bool pyrois_gui_v9_begin_split_host(const char* id, float reserve_footer_logical_h);
void pyrois_gui_v9_end_split_host(void);
bool pyrois_gui_v9_begin_framed_well(const char* id, float pad_x_logical, float pad_y_logical, float height_px);
void pyrois_gui_v9_end_framed_well(void);
void pyrois_gui_v9_stat_pill(const char* label, const char* roll_tag, const char* value,
    bool highlighted, float width_px, float logical_h);
void pyrois_gui_v9_title_text(const char* text);
void pyrois_gui_v9_italic_subtitle_vc(const char* text, float row_h_logical);
void pyrois_gui_v9_heading_label(const char* text);
bool pyrois_gui_v9_toggle_vc(const char* id, const char* label, bool* value, float row_h_logical,
    bool disabled, const char* disabled_reason);
void pyrois_gui_v9_status_dot_text_vc(const char* label, int tone, bool show_dot, float row_h_logical);
bool pyrois_gui_v9_begin_body_pad(const char* id, float reserve_footer_logical_h,
    float pad_x_logical, float pad_y_logical, bool scrollable);
void pyrois_gui_v9_micro_label(const char* text);
void pyrois_gui_v9_item_header(char rank, const char* title, const char* slot_tag, float width_px);
bool pyrois_gui_v9_weapon_picker_item(const char* id, char rank, const char* name, const char* id_text,
    bool selected, float width_px);
bool pyrois_gui_v9_schedule_picker_item(const char* id, const char* period_text, const char* detail_text,
    bool two_line, bool selected, float width_px);
bool pyrois_gui_v9_elided_text_sized_vc(const char* text, float max_w, float row_h_logical,
    float font_sz_logical, bool semibold, bool muted, int mode);
void pyrois_gui_v9_begin_step_block(int step_number, const char* title, const char* status_badge,
    int badge_kind, bool active, bool completed, bool is_last, float width_px);
void pyrois_gui_v9_end_step_block(void);
void pyrois_gui_v9_status_dot_text_sized_vc(const char* label, int tone, bool show_dot,
    float font_sz_logical, float row_h_logical);
void pyrois_gui_v9_muted_text_sized(const char* text, float font_sz_logical);
void pyrois_gui_v9_stat_cell(const char* label, const char* value, const char* delta_text,
    int delta_tone, float width_px);
bool pyrois_gui_v9_setting_toggle_row(const char* id, const char* title, const char* description,
    bool* value, float width_px, bool disabled, const char* disabled_reason);
bool pyrois_gui_v9_begin_clean_modal(const char* id, float width_logical);
void pyrois_gui_v9_end_clean_modal(void);
bool pyrois_gui_v9_clean_modal_header(const char* title, const char* subtitle, float width_px);
bool pyrois_gui_v9_squad_slot_chip(const char* id, int slot_index, const char* agent_name,
    const char* empty_label, float width_px);
bool pyrois_gui_v9_selectable_card_compact(const char* id, const char* title, const char* subtitle,
    bool selected, float width_px, bool disabled, const char* disabled_reason);

#ifdef __cplusplus
}
#endif
