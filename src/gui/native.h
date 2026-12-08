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
bool pyrois_gui_notification(const char* title, const char* message, bool ok, bool* first_draw, const char* scroll_hint, const char* dismiss);
bool pyrois_gui_begin_sidebar(int rows);
bool pyrois_gui_begin_content(const char* id);
void pyrois_gui_end_child(void);
enum PyroisMenuAction { PYROIS_MENU_NONE, PYROIS_MENU_ABOUT };
enum PyroisMenuAction pyrois_gui_take_menu_action(void);
void pyrois_gui_sidebar_footer(const char* version);
enum PyroisNavRow { PYROIS_NAV_PAGE, PYROIS_NAV_CHILD, PYROIS_NAV_CLOSED, PYROIS_NAV_OPEN };
bool pyrois_gui_navigation_item(const char* label, bool selected, enum PyroisNavRow row);
void pyrois_gui_heading(const char* text);
void pyrois_gui_section_title(const char* text);
void pyrois_gui_muted(const char* text);
void pyrois_gui_inline_muted(const char* text);
enum PyroisStatusTone { PYROIS_STATUS_NEUTRAL, PYROIS_STATUS_ACTIVE, PYROIS_STATUS_PENDING, PYROIS_STATUS_ERROR };
bool pyrois_gui_disclosure(const char* label);
// Always pair begin_card with end_card; pass "" for an omitted title or description.
bool pyrois_gui_begin_card(const char* id, const char* title, const char* description);
void pyrois_gui_end_card(void);
bool pyrois_gui_begin_log(const char* id);
bool pyrois_gui_at_bottom(void);
void pyrois_gui_scroll_bottom(void);
void pyrois_gui_open_popup(const char* id);
bool pyrois_gui_begin_popup(const char* id);
void pyrois_gui_end_popup(void);
void pyrois_gui_close_popup(void);
void pyrois_gui_set_theme(bool light);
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
void pyrois_gui_slider_u8(const char* label, uint8_t* value, uint8_t min, uint8_t max);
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

enum PyroisBackupRowAction { PYROIS_ROW_NONE, PYROIS_ROW_BACKUP, PYROIS_ROW_EXPORT, PYROIS_ROW_RESTORE, PYROIS_ROW_DELETE };
enum PyroisFormButton { PYROIS_GHOST, PYROIS_PRIMARY, PYROIS_DANGER_GHOST, PYROIS_DANGER };
bool pyrois_gui_form_button(const char* label, float min_width, enum PyroisFormButton kind, bool inline_if_fits);
bool pyrois_gui_tab_button(const char* label, bool active, bool inline_tab);
void pyrois_gui_align_button_pair_inline(const char* first, const char* second, float min_width);
bool pyrois_gui_begin_settings_scroll(void);
bool pyrois_gui_begin_settings_card(const char* id, const char* title, float min_height, bool separated);
bool pyrois_gui_begin_backup_list(void);
bool pyrois_gui_reset_defaults_button(const char* label);
void pyrois_gui_success_text(const char* text);
bool pyrois_gui_game_path_row(const char* id, const char* hint, char* buffer, size_t capacity, const char* browse, const char* setup, bool* setup_clicked);
bool pyrois_gui_begin_stacked_combo(const char* label, const char* preview, const char* longest, float min_width, bool beside);
void pyrois_gui_end_stacked_combo(void);
enum PyroisBackupRowAction pyrois_gui_backup_row(const char* id, const char* title, const char* player, const char* time, const char* backup, const char* export_label, const char* restore, const char* delete_label, bool has_package, bool account_row, bool stopped);
bool pyrois_gui_begin_sized_popup(const char* id, float width, float height, bool* open);
bool pyrois_gui_other_popup_open(const char* id);
bool pyrois_gui_begin_details_body(void);
bool pyrois_gui_begin_control_scroll(void);
void pyrois_gui_control_gap(float extra_height);
void pyrois_gui_control_inline(float gap);
bool pyrois_gui_control_fits_beside(float width);
void pyrois_gui_control_field_hint(const char* hint);
bool pyrois_gui_begin_control_card(const char* id, float min_height, float padding_x, float padding_y);
void pyrois_gui_end_control_card(void);
bool pyrois_gui_control_toolbar_combo(const char* label, const char* preview, float width);
void pyrois_gui_end_control_toolbar_combo(void);
bool pyrois_gui_begin_roster_list(const char* id, float min_height);
bool pyrois_gui_control_combo(const char* label, const char* preview, float width, bool beside);
bool pyrois_gui_control_checkbox(const char* label, bool* value, bool beside);
void pyrois_gui_control_value(const char* label, const char* value, float width, bool beside, enum PyroisStatusTone tone);
void pyrois_gui_end_control_combo(void);
bool pyrois_gui_control_number(const char* label, unsigned* value, float width, bool beside, bool blank_zero);
bool pyrois_gui_control_pick_id(const char* label, const char* pick, unsigned* id, float width, bool* changed);
int pyrois_gui_control_roll(const char* label, unsigned rolls, unsigned limit, bool can_add);
void pyrois_gui_control_decimal_text(const char* label, char* buffer, size_t capacity, float width, bool beside);
void pyrois_gui_weapon_count(const char* label, uint8_t* value, uint8_t maximum);
void pyrois_gui_control_byte(const char* label, uint8_t* value, float width, bool beside);

bool pyrois_gui_run_header(const char* title, const char* server, enum PyroisStatusTone server_tone,
    const char* game, enum PyroisStatusTone game_tone, const char* action, bool danger, bool action_disabled,
    const char* launch_label, bool show_launch, bool launch_disabled, bool* launch_clicked,
    const char* option, bool* with_game, bool option_disabled);
bool pyrois_gui_begin_console_panel(void);
void pyrois_gui_end_console_panel(void);
void pyrois_gui_begin_console_toolbar(void);
void pyrois_gui_end_console_toolbar(void);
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
bool pyrois_gui_action_button(const char* label, enum PyroisFormButton kind, float min_width, float height);
void pyrois_gui_status_text(const char* text, size_t length, enum PyroisStatusTone tone);
void pyrois_gui_set_clipboard_text(const char* text);

#ifdef __cplusplus
}
#endif
