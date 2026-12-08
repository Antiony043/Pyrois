#include "native.h"
#include "widgets_internal.h"
#include "typography.h"
#include <algorithm>
#include <cstring>

namespace {
ImVec4 color(unsigned light, unsigned dark) {
    const unsigned rgb = pyrois_is_light_theme() ? light : dark;
    return {((rgb >> 16) & 255) / 255.f, ((rgb >> 8) & 255) / 255.f, (rgb & 255) / 255.f, 1.f};
}

ImVec4 status_color(PyroisStatusTone tone) {
    switch (tone) {
    case PYROIS_STATUS_ACTIVE: return color(0x256640, 0xa1d5b3);
    case PYROIS_STATUS_PENDING: return color(0x825811, 0xeccb86);
    case PYROIS_STATUS_ERROR: return color(0xa13232, 0xf4aba7);
    default: return color(0x242929, 0xecf1ed);
    }
}

ImVec4 status_fill(PyroisStatusTone tone) {
    switch (tone) {
    case PYROIS_STATUS_ACTIVE: return color(0xe7f1e8, 0x253c2d);
    case PYROIS_STATUS_PENDING: return color(0xfbf0d6, 0x483c20);
    case PYROIS_STATUS_ERROR: return color(0xfbe7e7, 0x4a2a2a);
    default: return color(0xeae7e1, 0x303a36);
    }
}

ImVec4 status_border(PyroisStatusTone tone) {
    switch (tone) {
    case PYROIS_STATUS_ACTIVE: return color(0xb7d4be, 0x3b6347);
    case PYROIS_STATUS_PENDING: return color(0xe0c58b, 0x6f5b2e);
    case PYROIS_STATUS_ERROR: return color(0xdfb3b3, 0x733f3f);
    default: return color(0xcfd3ce, 0x404e48);
    }
}

void chip(const char* label, PyroisStatusTone tone) {
    const ImVec2 size = ImGui::CalcTextSize(label);
    const float dot_r = pyrois_px(3.f);
    const float pad_l = pyrois_px(8.f);
    const float dot_gap = pyrois_px(6.f);
    const float pad_r = pyrois_px(9.f);
    const ImVec2 box(pad_l + dot_r * 2.f + dot_gap + size.x + pad_r, size.y + pyrois_px(6));
    const auto p = ImGui::GetCursorScreenPos();
    const auto fg = tone == PYROIS_STATUS_NEUTRAL ? color(0x4b5552, 0xbec9c3) : status_color(tone);
    const auto dot = tone == PYROIS_STATUS_NEUTRAL ? color(0x7c8682, 0x7e8c85) : status_color(tone);
    auto* draw = ImGui::GetWindowDrawList();
    draw->AddRectFilled(p, {p.x + box.x, p.y + box.y}, ImGui::GetColorU32(status_fill(tone)), pyrois_px(3.f));
    draw->AddRect(p, {p.x + box.x, p.y + box.y}, ImGui::GetColorU32(status_border(tone)), pyrois_px(3.f));
    draw->AddCircleFilled({p.x + pad_l + dot_r, p.y + box.y * 0.5f}, dot_r, ImGui::GetColorU32(dot));
    draw->AddText({p.x + pad_l + dot_r * 2.f + dot_gap, p.y + pyrois_px(3.f)}, ImGui::GetColorU32(fg), label);
    ImGui::Dummy(box);
}

bool action_button(const char* label, PyroisFormButton kind, float width, float height) {
    const auto& colors = ImGui::GetStyle().Colors;
    ImVec4 fill = color(0xffffff, 0x252e2a);
    ImVec4 hover = colors[ImGuiCol_FrameBgHovered], active = colors[ImGuiCol_FrameBgActive];
    ImVec4 text = colors[ImGuiCol_Text], border = colors[ImGuiCol_Border];
    switch (kind) {
    case PYROIS_PRIMARY:
        fill = color(0xac3d23, 0xe7a186);
        hover = color(0x99331c, 0xf0b49c);
        active = color(0x852b18, 0xd98b6b);
        text = color(0xffffff, 0x2b1b15);
        break;
    case PYROIS_DANGER:
        fill = status_color(PYROIS_STATUS_ERROR);
        hover = color(0x892929, 0xfabfbd);
        active = color(0x732323, 0xe89997);
        text = color(0xffffff, 0x2b1b15);
        break;
    case PYROIS_DANGER_GHOST:
        hover = active = status_fill(PYROIS_STATUS_ERROR);
        text = border = status_color(PYROIS_STATUS_ERROR);
        break;
    default: break;
    }
    ImGui::PushStyleColor(ImGuiCol_Button, fill);
    ImGui::PushStyleColor(ImGuiCol_ButtonHovered, hover);
    ImGui::PushStyleColor(ImGuiCol_ButtonActive, active);
    ImGui::PushStyleColor(ImGuiCol_Border, border);
    ImGui::PushStyleColor(ImGuiCol_Text, text);
    const bool clicked = ImGui::Button(label, {width, height});
    ImGui::PopStyleColor(5);
    return clicked;
}
} // namespace

bool pyrois_gui_action_button(const char* label, PyroisFormButton kind, float min_width, float height) {
    const float width = min_width < 0 ? -FLT_MIN :
        std::max(pyrois_px(min_width), ImGui::CalcTextSize(label, nullptr, true).x + pyrois_px(24));
    const auto cursor = ImGui::GetCursorScreenPos();
    const auto prev = ImGui::GetItemRectMax();
    if (cursor.x >= prev.x && cursor.y < prev.y && (min_width < 0 || width > ImGui::GetContentRegionAvail().x))
        ImGui::NewLine();
    return action_button(label, kind, width, std::max(pyrois_px(height), ImGui::GetFrameHeight()));
}

bool pyrois_gui_run_header(const char* title, const char* server, PyroisStatusTone server_tone,
    const char* game, PyroisStatusTone game_tone, const char* action, bool danger, bool action_disabled,
    const char* launch_label, bool show_launch, bool launch_disabled, bool* launch_clicked,
    const char* option, bool* with_game, bool option_disabled) {
    if (launch_clicked) *launch_clicked = false;
    const float pad = pyrois_px(4), gap = pyrois_px(8), group_gap = pyrois_px(12), row_gap = pyrois_px(10);
    const float full = ImGui::GetContentRegionAvail().x;
    const float inner = full - 2 * pad;
    ImGui::PushFont(pyrois_heading_font(), 21);
    const auto title_size = ImGui::CalcTextSize(title, nullptr, true);
    ImGui::PopFont();
    ImGui::PushFont(pyrois_caption_font(), 13);
    const float chip_h = ImGui::GetTextLineHeight() + pyrois_px(6);
    const float status_h = std::max(title_size.y, chip_h);
    const float status_w = title_size.x + 2 * gap + ImGui::CalcTextSize(server).x + gap + ImGui::CalcTextSize(game).x + pyrois_px(60);
    ImGui::PopFont();
    const float action_h = std::max(pyrois_px(36), ImGui::GetFrameHeight());
    const float action_w = std::max(pyrois_px(164), ImGui::CalcTextSize(action, nullptr, true).x + pyrois_px(28));
    const float launch_w = show_launch ? std::max(pyrois_px(118), ImGui::CalcTextSize(launch_label, nullptr, true).x + pyrois_px(28)) : 0.f;
    const float buttons_w = action_w + (show_launch ? gap + launch_w : 0.f);
    const float cb_h = pyrois_compact_checkbox_height();
    const float option_w = ImGui::CalcTextSize(option, nullptr, true).x + cb_h + ImGui::GetStyle().ItemInnerSpacing.x;
    const bool adjacent = buttons_w + group_gap + option_w <= inner;
    const bool single = status_w + 2 * gap + buttons_w + group_gap + option_w <= inner;
    const float height = 2 * pad + action_h + (single ? 0.f : status_h + row_gap) + (adjacent ? 0.f : cb_h + pyrois_px(8));
    bool clicked = false;
    if (ImGui::BeginChild("RunControls", {0, height}, ImGuiChildFlags_NavFlattened,
            ImGuiWindowFlags_NoScrollbar | ImGuiWindowFlags_NoScrollWithMouse)) {
        const float header_top = pad + (single ? (action_h - status_h) * 0.5f : 0.f);
        ImGui::SetCursorPos({pad, header_top + (status_h - title_size.y) * 0.5f});
        ImGui::PushFont(pyrois_heading_font(), 21);
        ImGui::TextUnformatted(title, std::strstr(title, "##"));
        ImGui::PopFont();
        ImGui::SameLine(0, 2 * gap);
        ImGui::SetCursorPosY(header_top + (status_h - chip_h) * 0.5f);
        ImGui::PushFont(pyrois_caption_font(), 13);
        chip(server, server_tone);
        ImGui::SameLine(0, gap);
        ImGui::SetCursorPosY(header_top + (status_h - chip_h) * 0.5f);
        chip(game, game_tone);
        ImGui::PopFont();
        const float action_y = single ? pad : pad + status_h + row_gap;
        ImGui::SetCursorPos({single ? full - pad - buttons_w - group_gap - option_w : pad, action_y});
        ImGui::BeginDisabled(action_disabled);
        clicked = action_button(action, danger ? PYROIS_DANGER : PYROIS_PRIMARY, action_w, action_h);
        ImGui::EndDisabled();
        if (show_launch) {
            ImGui::SameLine(0, gap);
            ImGui::SetCursorPosY(action_y);
            ImGui::BeginDisabled(launch_disabled);
            const bool launched = action_button(launch_label, PYROIS_PRIMARY, launch_w, action_h);
            ImGui::EndDisabled();
            if (launch_clicked) *launch_clicked = launched;
        }
        if (adjacent) {
            ImGui::SameLine(0, group_gap);
            ImGui::SetCursorPosY(action_y + (action_h - cb_h) * 0.5f);
        } else {
            ImGui::SetCursorPos({pad, action_y + action_h + pyrois_px(8)});
        }
        ImGui::BeginDisabled(option_disabled);
        pyrois_compact_checkbox(option, with_game);
        ImGui::EndDisabled();
    }
    ImGui::EndChild();
    return clicked;
}

bool pyrois_gui_begin_console_panel() {
    ImGui::PushStyleVar(ImGuiStyleVar_ChildRounding, pyrois_px(3));
    ImGui::PushStyleVar(ImGuiStyleVar_WindowPadding, {pyrois_px(12), pyrois_px(10)});
    ImGui::PushStyleColor(ImGuiCol_Border, color(0xd4d2cc, 0x3f4c46));
    const bool visible = ImGui::BeginChild("LogCard", {0, 0},
        ImGuiChildFlags_Borders | ImGuiChildFlags_AlwaysUseWindowPadding | ImGuiChildFlags_NavFlattened,
        ImGuiWindowFlags_NoScrollbar | ImGuiWindowFlags_NoScrollWithMouse);
    ImGui::PopStyleColor();
    ImGui::PopStyleVar(2);
    return visible;
}
void pyrois_gui_end_console_panel() { ImGui::EndChild(); }
void pyrois_gui_begin_console_toolbar() { ImGui::PushFont(pyrois_caption_font(), 13); }
void pyrois_gui_end_console_toolbar() { ImGui::PopFont(); }

bool pyrois_gui_begin_console(const char* id, bool reserve_footer) {
    const float footer_h = std::max(pyrois_px(28), ImGui::GetFrameHeight());
    const float height = reserve_footer ? std::max(ImGui::GetTextLineHeight(),
        ImGui::GetContentRegionAvail().y - footer_h - pyrois_px(10)) : 0.f;
    if (reserve_footer) ImGui::PushStyleColor(ImGuiCol_ChildBg, ImGui::GetStyle().Colors[ImGuiCol_WindowBg]);
    const bool visible = ImGui::BeginChild(id, {0, height}, ImGuiChildFlags_None, ImGuiWindowFlags_HorizontalScrollbar);
    if (reserve_footer) ImGui::PopStyleColor();
    return visible;
}
void pyrois_gui_end_console() { ImGui::EndChild(); }

void pyrois_gui_begin_console_lines() {
    ImGui::PushFont(pyrois_console_font(), 13.5f);
    ImGui::PushStyleVar(ImGuiStyleVar_ItemSpacing, {0, 0});
}
void pyrois_gui_end_console_lines() {
    ImGui::PopStyleVar();
    ImGui::PopFont();
}
void pyrois_gui_console_reserve_width(const char* text, size_t length) {
    const auto size = ImGui::CalcTextSize(text, text + length, false);
    ImGui::Dummy({size.x, 0});
}
void pyrois_gui_console_line(const char* text, size_t length, PyroisStatusTone tone) {
    const char* end = text + length;
    const auto size = ImGui::CalcTextSize(text, end, false);
    const auto pos = ImGui::GetCursorScreenPos();
    ImGui::Dummy({size.x, ImGui::GetTextLineHeight() + pyrois_px(3)});
    // Measure even clipped lines to keep the scrollable width stable.
    if (ImGui::IsItemVisible())
        ImGui::GetWindowDrawList()->AddText(pos, ImGui::GetColorU32(status_color(tone)), text, end);
}
void pyrois_gui_console_clipped_lines(size_t count, PyroisConsoleLineFn render, void* ctx) {
    if (count == 0) return;
    const float line_height = ImGui::GetTextLineHeight() + pyrois_px(3);
    ImGuiListClipper clipper;
    clipper.Begin(static_cast<int>(count), line_height);
    while (clipper.Step()) {
        for (int i = clipper.DisplayStart; i < clipper.DisplayEnd; ++i)
            render(ctx, static_cast<size_t>(i));
    }
}
float pyrois_gui_console_scroll_y() { return ImGui::GetScrollY(); }
void pyrois_gui_scroll_top() { ImGui::SetScrollY(0); }

void pyrois_gui_status_text(const char* text, size_t length, PyroisStatusTone tone) {
    ImGui::PushTextWrapPos(0);
    ImGui::PushStyleColor(ImGuiCol_Text, status_color(tone));
    ImGui::TextUnformatted(text, text + length);
    ImGui::PopStyleColor();
    ImGui::PopTextWrapPos();
}
void pyrois_gui_item_hint(const char* text) {
    if (!ImGui::IsItemHovered(ImGuiHoveredFlags_AllowWhenDisabled)) return;
    if (ImGui::BeginTooltip()) {
        const float width = std::max(1.f, std::min(pyrois_px(360), ImGui::GetMainViewport()->Size.x - pyrois_px(30)));
        ImGui::PushTextWrapPos(ImGui::GetCursorPosX() + width);
        ImGui::TextUnformatted(text);
        ImGui::PopTextWrapPos();
        ImGui::EndTooltip();
    }
}

