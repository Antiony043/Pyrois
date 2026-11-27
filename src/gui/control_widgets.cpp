#include "native.h"
#include "widgets_internal.h"
#include "typography.h"
#include <algorithm>
#include <cstdio>
#include <cfloat>
#include <cstring>

namespace {
void field(const char* label, float width, bool beside) {
    if (beside && pyrois_gui_control_fits_beside(width)) ImGui::SameLine(0, pyrois_px(12));
    ImGui::BeginGroup();
    ImGui::PushID(label);
    // Keep typed values in the UI draft before the user presses Apply.
    ImGui::PushItemFlag(ImGuiItemFlags_LiveEditOnInputScalar, true);
    ImGui::PushStyleVar(ImGuiStyleVar_ItemSpacing, {ImGui::GetStyle().ItemSpacing.x, pyrois_px(5)});
    const char* suffix = std::strstr(label, "##");
    ImGui::PushStyleVar(ImGuiStyleVar_Alpha, 1.f);
    ImGui::PushStyleColor(ImGuiCol_Text, ImGui::GetStyle().Colors[ImGuiCol_TextDisabled]);
    ImGui::PushFont(pyrois_caption_font(), 13);
    if (suffix == label) ImGui::Dummy({0, ImGui::GetTextLineHeight()});
    else ImGui::TextUnformatted(label, suffix);
    ImGui::PopFont();
    ImGui::PopStyleColor();
    ImGui::PopStyleVar();
    ImGui::PushItemWidth(std::min(pyrois_px(width), ImGui::GetContentRegionAvail().x));
}
void end_field() {
    ImGui::PopItemWidth();
    ImGui::Dummy({0, 0});
    ImGui::PopStyleVar();
    ImGui::PopItemFlag();
    ImGui::PopID();
    ImGui::EndGroup();
}
}
bool pyrois_gui_begin_control_scroll() {
    const bool visible = ImGui::BeginChild("ControlScroll", {0, 0});
    ImGui::PushTextWrapPos(0);
    return visible;
}
void pyrois_gui_control_gap(float extra_height) { ImGui::Dummy({0, pyrois_px(extra_height)}); }
void pyrois_gui_control_inline(float gap) { ImGui::SameLine(0, pyrois_px(gap)); }
bool pyrois_gui_control_fits_beside(float width) {
    const float right = ImGui::GetCursorScreenPos().x + ImGui::GetContentRegionAvail().x;
    return ImGui::GetItemRectMax().x + pyrois_px(12 + width) <= right;
}
void pyrois_gui_control_field_hint(const char* hint) {
    const auto bounds = ImGui::GetItemRectMax();
    const auto top = ImGui::GetItemRectMin().y;
    const float right = ImGui::GetCursorScreenPos().x + ImGui::GetContentRegionAvail().x;
    ImGui::PushFont(pyrois_caption_font(), 13);
    const bool fits = bounds.x + pyrois_px(12) + ImGui::CalcTextSize(hint).x <= right;
    ImGui::PopFont();
    if (fits) {
        ImGui::SameLine(0, pyrois_px(12));
        ImGui::SetCursorScreenPos({ImGui::GetCursorScreenPos().x, top + pyrois_px(20)});
    }
    pyrois_gui_muted(hint);
}
void pyrois_gui_end_control_card() {
    pyrois_gui_end_child();
    ImGui::Dummy({0, 0});
}
bool pyrois_gui_begin_control_card(const char* id, float min_height, float padding_x, float padding_y) {
    const bool light = pyrois_is_light_theme();
    ImGui::SetNextWindowSizeConstraints({0, pyrois_px(min_height)}, {FLT_MAX, FLT_MAX});
    ImGui::PushStyleVar(ImGuiStyleVar_WindowPadding, {pyrois_px(padding_x), pyrois_px(padding_y)});
    ImGui::PushStyleVar(ImGuiStyleVar_ChildRounding, pyrois_px(3));
    ImGui::PushStyleColor(ImGuiCol_ChildBg, light ? ImVec4(0xf7 / 255.f, 0xf5 / 255.f, 0xf1 / 255.f, 1.f) : ImVec4(0x2a / 255.f, 0x33 / 255.f, 0x2f / 255.f, 1.f));
    ImGui::PushStyleColor(ImGuiCol_Border, light ? ImVec4(0xd4 / 255.f, 0xd2 / 255.f, 0xcc / 255.f, 1.f) : ImVec4(0x3f / 255.f, 0x4c / 255.f, 0x46 / 255.f, 1.f));
    const bool visible = ImGui::BeginChild(id, {0, 0},
        ImGuiChildFlags_AutoResizeY | ImGuiChildFlags_AlwaysUseWindowPadding | ImGuiChildFlags_Borders | ImGuiChildFlags_NavFlattened,
        ImGuiWindowFlags_NoScrollbar | ImGuiWindowFlags_NoScrollWithMouse);
    ImGui::PopStyleColor(2);
    ImGui::PopStyleVar(2);
    ImGui::PushTextWrapPos(0);
    return visible;
}
bool pyrois_gui_control_toolbar_combo(const char* label, const char* preview, float width) {
    const char* suffix = std::strstr(label, "##");
    const float text_w = (suffix == label) ? 0.f : ImGui::CalcTextSize(label, suffix).x + pyrois_px(8);
    const float combo_w = pyrois_px(width);
    if (pyrois_gui_control_fits_beside(text_w + combo_w)) {
        ImGui::SameLine(0, pyrois_px(14));
    }
    ImGui::BeginGroup();
    if (text_w > 0.f) {
        ImGui::AlignTextToFramePadding();
        ImGui::PushStyleColor(ImGuiCol_Text, ImGui::GetStyle().Colors[ImGuiCol_TextDisabled]);
        ImGui::TextUnformatted(label, suffix);
        ImGui::PopStyleColor();
        ImGui::SameLine(0, pyrois_px(8));
    }
    ImGui::PushID(label);
    ImGui::SetNextItemWidth(std::min(combo_w, ImGui::GetContentRegionAvail().x));
    if (ImGui::BeginCombo("##value", preview)) return true;
    ImGui::PopID();
    ImGui::EndGroup();
    return false;
}
void pyrois_gui_end_control_toolbar_combo() {
    ImGui::EndCombo();
    ImGui::PopID();
    ImGui::EndGroup();
}
bool pyrois_gui_begin_roster_list(const char* id, float min_height) {
    const float avail = ImGui::GetContentRegionAvail().y - pyrois_px(8);
    const float height = std::max(pyrois_px(min_height), avail);
    const bool visible = ImGui::BeginChild(id, {0, height}, ImGuiChildFlags_Borders);
    ImGui::PushTextWrapPos(0);
    return visible;
}
bool pyrois_gui_control_combo(const char* label, const char* preview, float width, bool beside) {
    field(label, width, beside);
    if (ImGui::BeginCombo("##value", preview)) return true;
    end_field();
    return false;
}
bool pyrois_gui_control_checkbox(const char* label, bool* value, bool beside) {
    const char* suffix = std::strstr(label, "##");
    const char* visible_end = suffix ? suffix : label + std::strlen(label);
    const float cb_h = pyrois_compact_checkbox_height();
    const float box_w = cb_h
        + (visible_end > label ? ImGui::GetStyle().ItemInnerSpacing.x + ImGui::CalcTextSize(label, visible_end, true).x : 0.f);
    field("###control-checkbox", box_w / ImGui::GetStyle().FontScaleDpi, beside);
    const float row_h = ImGui::GetFrameHeight();
    if (row_h > cb_h) ImGui::SetCursorPosY(ImGui::GetCursorPosY() + (row_h - cb_h) * 0.5f);
    const bool changed = pyrois_compact_checkbox(label, value);
    end_field();
    return changed;
}
void pyrois_gui_control_value(const char* label, const char* value, float width, bool beside, PyroisStatusTone tone) {
    field(label, width, beside);
    const float min_right = ImGui::GetCursorScreenPos().x + ImGui::CalcItemWidth();
    ImGui::AlignTextToFramePadding();
    pyrois_gui_status_text(value, std::strlen(value), tone);
    const float padding = min_right - ImGui::GetItemRectMax().x;
    if (padding > 0) {
        ImGui::SameLine(0, 0);
        ImGui::Dummy({padding, 0});
    }
    end_field();
}
void pyrois_gui_end_control_combo() { ImGui::EndCombo(); end_field(); }
bool pyrois_gui_control_number(const char* label, unsigned* value, float width, bool beside, bool blank_zero) {
    field(label, width, beside);
    unsigned empty = 0;
    int flags = blank_zero ? ImGuiInputTextFlags_DisplayEmptyRefVal | ImGuiInputTextFlags_ParseEmptyRefVal : 0;
    if (!value) flags |= ImGuiInputTextFlags_ReadOnly;
    const bool changed = ImGui::InputScalar("##value", ImGuiDataType_U32, value ? value : &empty, nullptr, nullptr, "%u", flags);
    end_field();
    return changed;
}
bool pyrois_gui_control_pick_id(const char* label, const char* pick, unsigned* id, float width, bool* changed) {
    field(label, width, false);
    ImGui::PushFont(pyrois_caption_font(), 13);
    const auto origin = ImGui::GetItemRectMin();
    const auto text = ImGui::CalcTextSize(pick);
    const auto input = ImGui::GetCursorScreenPos();
    const float button_width = text.x + pyrois_px(8);
    ImGui::SetCursorScreenPos({origin.x + ImGui::CalcItemWidth() - button_width, origin.y - pyrois_px(4)});
    ImGui::PushStyleVar(ImGuiStyleVar_FramePadding, {pyrois_px(4), pyrois_px(4)});
    ImGui::PushStyleVar(ImGuiStyleVar_FrameBorderSize, 0.f);
    ImGui::PushStyleColor(ImGuiCol_Button, {0, 0, 0, 0});
    ImGui::PushStyleColor(ImGuiCol_Text, ImGui::GetStyle().Colors[ImGuiCol_TextLink]);
    const bool choose = ImGui::Button(pick, {button_width, text.y + pyrois_px(4)});
    ImGui::PopStyleColor(2);
    ImGui::PopStyleVar(2);
    ImGui::PopFont();
    ImGui::SetCursorScreenPos(input);
    *changed = ImGui::InputScalar("##value", ImGuiDataType_U32, id, nullptr, nullptr, "%u",
        ImGuiInputTextFlags_DisplayEmptyRefVal | ImGuiInputTextFlags_ParseEmptyRefVal);
    end_field();
    return choose;
}
void pyrois_gui_control_decimal_text(const char* label, char* buffer, size_t capacity, float width, bool beside) {
    field(label, width, beside);
    ImGui::InputText("##value", buffer, capacity, ImGuiInputTextFlags_CharsDecimal);
    end_field();
}
void pyrois_gui_weapon_count(const char* label, uint8_t* value, uint8_t maximum) {
    field(label, 140, true);
    const float button = ImGui::GetFrameHeight();
    const float gap = ImGui::GetStyle().ItemInnerSpacing.x;
    const float input_width = std::max(pyrois_px(34), ImGui::CalcItemWidth() - 2 * (button + gap));
    ImGui::BeginDisabled(*value <= 1);
    if (ImGui::Button("-", {button, button})) --*value;
    ImGui::EndDisabled();
    ImGui::SameLine(0, gap);
    ImGui::SetNextItemWidth(input_width);
    int count = *value;
    if (ImGui::InputInt("##value", &count, 0, 0))
        *value = static_cast<uint8_t>(std::clamp(count, 1, static_cast<int>(maximum)));
    ImGui::SameLine(0, gap);
    ImGui::BeginDisabled(*value >= maximum);
    if (ImGui::Button("+", {button, button})) ++*value;
    ImGui::EndDisabled();
    end_field();
}
void pyrois_gui_control_byte(const char* label, uint8_t* value, float width, bool beside) {
    field(label, width, beside);
    ImGui::InputScalar("##value", ImGuiDataType_U8, value);
    end_field();
}
int pyrois_gui_control_roll(const char* label, unsigned rolls, unsigned limit, bool can_add) {
    field(label, 150, true);
    const auto pos = ImGui::GetCursorPos();
    ImGui::BeginDisabled(rolls == 0);
    const bool minus = ImGui::Button("-", {pyrois_px(28), ImGui::GetFrameHeight()});
    ImGui::EndDisabled();
    char number[32];
    std::snprintf(number, sizeof(number), "%u / %u", rolls, limit);
    const auto text = ImGui::CalcTextSize(number);
    ImGui::SetCursorPos({pos.x + pyrois_px(68) - text.x / 2.f, pos.y + (ImGui::GetFrameHeight() - text.y) / 2.f});
    ImGui::TextUnformatted(number);
    ImGui::SetCursorPos({pos.x + pyrois_px(108), pos.y});
    ImGui::BeginDisabled(!can_add || rolls >= limit);
    const bool plus = ImGui::Button("+", {pyrois_px(28), ImGui::GetFrameHeight()});
    ImGui::EndDisabled();
    end_field();
    return plus ? 1 : (minus ? -1 : 0);
}
