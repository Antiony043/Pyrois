#include "native.h"
#include "typography.h"
#include "widgets_internal.h"

#include <algorithm>
#include <cfloat>
#include <cstring>

namespace {
float button_width(const char* text, float minimum) {
    return std::max(pyrois_px(minimum), ImGui::CalcTextSize(text, nullptr, true).x + pyrois_px(24));
}
float button_height() { return std::max(pyrois_px(32), ImGui::GetFrameHeight()); }

void inline_if_fits(float width) {
    const float right = ImGui::GetCursorScreenPos().x + ImGui::GetContentRegionAvail().x;
    if (ImGui::GetItemRectMax().x + pyrois_px(8) + width <= right)
        ImGui::SameLine(0, pyrois_px(8));
}
}

bool pyrois_gui_form_button(const char* label, float min_width, PyroisFormButton kind, bool inline_button) {
    const float width = button_width(label, min_width);
    if (inline_button) inline_if_fits(width);
    return pyrois_gui_action_button(label, kind, min_width, 32);
}

bool pyrois_gui_tab_button(const char* label, bool active, bool inline_tab) {
    const float width = button_width(label, 96);
    if (inline_tab) inline_if_fits(width);
    const auto& colors = ImGui::GetStyle().Colors;
    const ImVec4 bg = ImVec4(0, 0, 0, 0);
    const ImVec4 hovered = colors[ImGuiCol_FrameBgHovered];
    const ImVec4 held = colors[ImGuiCol_FrameBgActive];
    const ImVec4 text = active ? colors[ImGuiCol_Text] : colors[ImGuiCol_TextDisabled];
    ImGui::PushStyleVar(ImGuiStyleVar_FrameBorderSize, 0.f);
    ImGui::PushStyleColor(ImGuiCol_Button, bg);
    ImGui::PushStyleColor(ImGuiCol_ButtonHovered, hovered);
    ImGui::PushStyleColor(ImGuiCol_ButtonActive, held);
    ImGui::PushStyleColor(ImGuiCol_Text, text);
    const bool clicked = ImGui::Button(label, {width, button_height()});
    ImGui::PopStyleColor(4);
    ImGui::PopStyleVar();
    if (active) {
        const ImVec2 lo = ImGui::GetItemRectMin();
        const ImVec2 hi = ImGui::GetItemRectMax();
        ImGui::GetWindowDrawList()->AddRectFilled(
            {lo.x, hi.y - pyrois_px(2.f)},
            {hi.x, hi.y},
            ImGui::GetColorU32(colors[ImGuiCol_TextLink]),
            0.f);
    }
    return clicked;
}

void pyrois_gui_align_button_pair_inline(const char* first, const char* second, float min_width) {
    const float width = button_width(first, min_width) + pyrois_px(8) + button_width(second, min_width);
    const float right = ImGui::GetCursorScreenPos().x + ImGui::GetContentRegionAvail().x;
    if (ImGui::GetItemRectMax().x + pyrois_px(8) + width <= right) {
        ImGui::SameLine();
        ImGui::SetCursorPosY(ImGui::GetItemRectMin().y - ImGui::GetWindowPos().y + ImGui::GetScrollY());
    }
    ImGui::SetCursorPosX(ImGui::GetCursorPosX() + std::max(0.f, ImGui::GetContentRegionAvail().x - width));
}

bool pyrois_gui_reset_defaults_button(const char* label) {
    ImGui::Dummy({0, pyrois_px(4)});
    return pyrois_gui_form_button(label, 140, PYROIS_DANGER_GHOST, false);
}

void pyrois_gui_success_text(const char* text) {
    ImGui::PushStyleColor(ImGuiCol_Text, pyrois_is_light_theme() ? IM_COL32(37, 102, 65, 255) : IM_COL32(161, 214, 179, 255));
    ImGui::TextUnformatted(text);
    ImGui::PopStyleColor();
}

bool pyrois_gui_begin_settings_scroll() {
    const bool visible = ImGui::BeginChild("SettingsScroll", {0, 0});
    ImGui::PushTextWrapPos(0);
    return visible;
}

bool pyrois_gui_begin_settings_card(const char* id, const char* title, float min_height, bool separated) {
    if (separated) ImGui::Dummy({0, pyrois_px(6)});
    if (min_height > 0) ImGui::SetNextWindowSizeConstraints({0, pyrois_px(min_height)}, {FLT_MAX, FLT_MAX});
    return pyrois_gui_begin_card(id, title, "");
}

bool pyrois_gui_begin_backup_list() {
    ImGui::Dummy({0, pyrois_px(4)});
    ImGui::PushStyleColor(ImGuiCol_ChildBg, ImGui::GetStyle().Colors[ImGuiCol_WindowBg]);
    const bool visible = ImGui::BeginChild("AccountBackups", {0, 0});
    ImGui::PopStyleColor();
    ImGui::PushTextWrapPos(0);
    return visible;
}

bool pyrois_gui_game_path_row(const char* id, const char* hint, char* buffer, size_t capacity,
    const char* browse, const char* setup, bool* setup_clicked) {
    const float gap = pyrois_px(8);
    const float browse_w = button_width(browse, 80);
    const float setup_w = button_width(setup, 150);
    const float avail = ImGui::GetContentRegionAvail().x;
    const bool inline_setup = avail >= pyrois_px(240) + gap + browse_w + gap + setup_w;
    const float buttons_w = browse_w + (inline_setup ? gap + setup_w : 0.f);
    const float row_y = ImGui::GetCursorPosY();
    ImGui::SetCursorPosY(row_y + (button_height() - ImGui::GetFrameHeight()) / 2);
    ImGui::SetNextItemWidth(std::max(pyrois_px(1), avail - buttons_w - gap));
    ImGui::InputTextWithHint(id, hint, buffer, capacity);
    ImGui::SameLine(0, gap);
    ImGui::SetCursorPosY(row_y);
    const bool picked = pyrois_gui_form_button(browse, 80, PYROIS_GHOST, false);
    if (inline_setup) {
        ImGui::SameLine(0, gap);
        ImGui::SetCursorPosY(row_y);
    }
    *setup_clicked = pyrois_gui_form_button(setup, 150, PYROIS_GHOST, false);
    return picked;
}

bool pyrois_gui_begin_stacked_combo(const char* label, const char* preview, const char* longest, float min_width, bool beside) {
    const float width = std::max(pyrois_px(min_width), ImGui::CalcTextSize(longest).x + ImGui::GetFrameHeight() + pyrois_px(20));
    const float right = ImGui::GetCursorScreenPos().x + ImGui::GetContentRegionAvail().x;
    if (beside && ImGui::GetItemRectMax().x + pyrois_px(12) + width <= right)
        ImGui::SetCursorScreenPos({ImGui::GetItemRectMax().x + pyrois_px(12), ImGui::GetItemRectMin().y});
    ImGui::BeginGroup();
    pyrois_gui_muted(label);
    ImGui::PushID(label);
    ImGui::SetNextItemWidth(std::min(width, ImGui::GetContentRegionAvail().x));
    if (ImGui::BeginCombo("##value", preview)) return true;
    ImGui::PopID();
    ImGui::EndGroup();
    return false;
}

void pyrois_gui_end_stacked_combo() { ImGui::EndCombo(); ImGui::PopID(); ImGui::EndGroup(); }

void pyrois_gui_picker_search(const char* hint, char* buffer, size_t capacity) {
    if (ImGui::IsWindowAppearing()) ImGui::SetKeyboardFocusHere();
    ImGui::SetNextItemWidth(-FLT_MIN);
    ImGui::InputTextWithHint("##search", hint, buffer, capacity);
}

PyroisBackupRowAction pyrois_gui_backup_row(const char* id, const char* title, const char* player, const char* time,
    const char* backup, const char* export_label, const char* restore, const char* delete_label, bool has_package, bool account_row, bool stopped) {
    auto action = PYROIS_ROW_NONE;
    const bool light = pyrois_is_light_theme();
    ImGui::PushStyleColor(ImGuiCol_ChildBg, light ? ImVec4(0xf7 / 255.f, 0xf5 / 255.f, 0xf1 / 255.f, 1.f) : ImVec4(0x2a / 255.f, 0x33 / 255.f, 0x2f / 255.f, 1.f));
    ImGui::PushStyleColor(ImGuiCol_Border, light ? ImVec4(0xd4 / 255.f, 0xd2 / 255.f, 0xcc / 255.f, 1.f) : ImVec4(0x3f / 255.f, 0x4c / 255.f, 0x46 / 255.f, 1.f));
    ImGui::PushStyleVar(ImGuiStyleVar_ChildRounding, pyrois_px(3));
    ImGui::PushStyleVar(ImGuiStyleVar_WindowPadding, {pyrois_px(12), pyrois_px(9)});
    const bool visible = ImGui::BeginChild(id, {0, 0},
        ImGuiChildFlags_AutoResizeY | ImGuiChildFlags_AlwaysUseWindowPadding | ImGuiChildFlags_Borders | ImGuiChildFlags_NavFlattened,
        ImGuiWindowFlags_NoScrollbar | ImGuiWindowFlags_NoScrollWithMouse);
    ImGui::PopStyleVar(2);
    ImGui::PopStyleColor(2);
    if (visible) {
        const ImVec2 start = ImGui::GetCursorPos();
        const float gap = pyrois_px(8);
        const float width = ImGui::GetContentRegionAvail().x;
        const float actions = account_row
            ? (button_width(backup, 84) + button_width(delete_label, 84) + gap)
            : (button_width(export_label, 84) + button_width(restore, 84) + button_width(delete_label, 84) + 2 * gap);
        const bool side_by_side = width >= pyrois_px(240) + actions + 2 * gap;
        ImGui::PushTextWrapPos(side_by_side ? start.x + width - actions - 2 * gap : 0);
        ImGui::PushFont(pyrois_heading_font(), 15.f);
        ImGui::TextUnformatted(title);
        ImGui::PopFont();
        if (*player) pyrois_gui_muted(player);
        if (*time) pyrois_gui_muted(time);
        ImGui::PopTextWrapPos();
        const float bottom = ImGui::GetCursorPosY();
        if (side_by_side)
            ImGui::SetCursorPos({start.x + width - actions, start.y + std::max(0.f, bottom - start.y - button_height()) / 2});
        if (account_row) {
            if (pyrois_gui_form_button(backup, 84, PYROIS_GHOST, false)) action = PYROIS_ROW_BACKUP;
            if (pyrois_gui_form_button(delete_label, 84, PYROIS_DANGER_GHOST, true)) action = PYROIS_ROW_DELETE;
        } else {
            ImGui::BeginDisabled(!has_package);
            if (pyrois_gui_form_button(export_label, 84, PYROIS_GHOST, false)) action = PYROIS_ROW_EXPORT;
            ImGui::EndDisabled();
            ImGui::BeginDisabled(!has_package || !stopped);
            if (pyrois_gui_form_button(restore, 84, PYROIS_DANGER_GHOST, true)) action = PYROIS_ROW_RESTORE;
            ImGui::EndDisabled();
            if (pyrois_gui_form_button(delete_label, 84, PYROIS_DANGER_GHOST, true)) action = PYROIS_ROW_DELETE;
        }
        ImGui::SetCursorPos({start.x, std::max(bottom, ImGui::GetCursorPosY())});
        ImGui::Dummy({0, 0});
    }
    ImGui::EndChild();
    ImGui::Dummy({0, pyrois_px(4)});
    return action;
}

bool pyrois_gui_begin_sized_popup(const char* id, float width, float height, bool* open) {
    const auto* viewport = ImGui::GetMainViewport();
    const float w = std::max(1.f, std::min(pyrois_px(width), viewport->WorkSize.x - pyrois_px(24)));
    const float max_height = std::max(1.f, viewport->WorkSize.y - pyrois_px(24));
    ImGui::SetNextWindowSizeConstraints({w, 0}, {w, max_height});
    ImGui::SetNextWindowSize({w, height > 0 ? std::min(pyrois_px(height), max_height) : 0});
    const float center_y = std::max(viewport->GetCenter().y, viewport->WorkPos.y + std::min(pyrois_px(height), max_height) / 2);
    ImGui::SetNextWindowPos({viewport->GetCenter().x, center_y}, ImGuiCond_Appearing, {0.5f, 0.5f});
    const bool visible = ImGui::BeginPopupModal(id, open, ImGuiWindowFlags_NoResize | ImGuiWindowFlags_NoSavedSettings | (height == 0 ? ImGuiWindowFlags_AlwaysAutoResize : 0));
    if (visible) {
        ImGui::PushTextWrapPos(0);
        if (ImGui::IsKeyPressed(ImGuiKey_Escape, false)) { *open = false; ImGui::CloseCurrentPopup(); }
    }
    return visible;
}

bool pyrois_gui_other_popup_open(const char* id) {
    return ImGui::IsPopupOpen(nullptr, ImGuiPopupFlags_AnyPopupId | ImGuiPopupFlags_AnyPopupLevel)
        && !ImGui::IsPopupOpen(id);
}

bool pyrois_gui_begin_details_body() {
    const bool visible = ImGui::BeginChild("DetailsBody", {0, -button_height() - pyrois_px(12)}, ImGuiChildFlags_NavFlattened);
    ImGui::PushTextWrapPos(0);
    return visible;
}
