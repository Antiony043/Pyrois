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
} // namespace

bool pyrois_gui_begin_console(const char* id, bool reserve_footer) {
    const float footer_h = std::max(pyrois_px(28), ImGui::GetFrameHeight());
    const float height = reserve_footer ? std::max(ImGui::GetTextLineHeight(),
        ImGui::GetContentRegionAvail().y - footer_h - pyrois_px(10)) : 0.f;
    ImGui::PushStyleColor(ImGuiCol_ChildBg, reserve_footer ? ImGui::GetStyle().Colors[ImGuiCol_WindowBg] : ImVec4(0.f, 0.f, 0.f, 0.f));
    ImGui::PushStyleVar(ImGuiStyleVar_ChildRounding, 0.f);
    const bool visible = ImGui::BeginChild(id, {0, height}, ImGuiChildFlags_None, ImGuiWindowFlags_HorizontalScrollbar);
    ImGui::PopStyleVar();
    ImGui::PopStyleColor();
    return visible;
}
void pyrois_gui_end_console() { ImGui::EndChild(); }

void pyrois_gui_begin_console_lines() {
    ImGui::PushFont(pyrois_console_font(), 12.8f);
    ImGui::PushStyleVar(ImGuiStyleVar_ItemSpacing, {0, 0});
    ImGui::Dummy({0.f, pyrois_px(3.f)});
}
void pyrois_gui_end_console_lines() {
    ImGui::Dummy({0.f, pyrois_px(3.f)});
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
    const float line_h = ImGui::GetTextLineHeight() + pyrois_px(4.5f);
    ImGui::Dummy({size.x, line_h});
    // Measure even clipped lines to keep the scrollable width stable.
    if (!ImGui::IsItemVisible()) return;
    ImDrawList* dl = ImGui::GetWindowDrawList();
    const float y = std::floor(pos.y + pyrois_px(2.f));
    const float x = std::floor(pos.x);
    // Standard live log lines start with "HH:MM:SS LEVEL " (15 bytes): subtle syntax tinting
    // keeps ASCII art and timestamps aligned pixel-for-pixel while improving scannability.
    const bool is_live_prefix = length >= 15 && text[2] == ':' && text[5] == ':' && text[8] == ' ' && text[14] == ' ';
    if (is_live_prefix) {
        const ImU32 ts_col = ImGui::GetColorU32(color(0x7d8682, 0x88968f));
        const ImU32 body_col = ImGui::GetColorU32(
            tone == PYROIS_STATUS_NEUTRAL
                ? (std::memcmp(text + 9, "DEBUG", 5) == 0 ? color(0x5b6461, 0xa8b5ae) : color(0x1e2423, 0xe8efeb))
                : status_color(tone));
        ImU32 lvl_col = ImGui::GetColorU32(color(0x2d6e4c, 0x84cca0));
        if (tone == PYROIS_STATUS_ERROR) {
            lvl_col = ImGui::GetColorU32(color(0xb03025, 0xf49b96));
        } else if (tone == PYROIS_STATUS_PENDING) {
            lvl_col = ImGui::GetColorU32(color(0x9a620b, 0xf0cc7f));
        } else if (std::memcmp(text + 9, "DEBUG", 5) == 0) {
            lvl_col = ImGui::GetColorU32(color(0x4c6882, 0x90b3d4));
        }
        const float ts_w = ImGui::CalcTextSize(text, text + 9, false).x;
        const float lvl_w = ImGui::CalcTextSize(text + 9, text + 15, false).x;
        dl->AddText({x, y}, ts_col, text, text + 9);
        dl->AddText({x + ts_w, y}, lvl_col, text + 9, text + 15);
        dl->AddText({x + ts_w + lvl_w, y}, body_col, text + 15, end);
        return;
    }
    // Persisted history lines start with "[YYYY-MM-DD HH:MM:SS.mmm ...] level: "
    if (length > 4 && text[0] == '[') {
        const char* bracket = static_cast<const char*>(std::memchr(text, ']', length));
        if (bracket && static_cast<size_t>(bracket - text) + 2 < length && bracket[1] == ' ') {
            const char* lvl_start = bracket + 2;
            const char* colon = static_cast<const char*>(std::memchr(lvl_start, ':', static_cast<size_t>(end - lvl_start)));
            if (colon && static_cast<size_t>(colon - lvl_start) <= 8 && colon + 1 < end && colon[1] == ' ') {
                const char* body_start = colon + 2;
                const bool is_debug = (colon - lvl_start == 5 && std::memcmp(lvl_start, "debug", 5) == 0);
                const ImU32 ts_col = ImGui::GetColorU32(color(0x7d8682, 0x88968f));
                const ImU32 body_col = ImGui::GetColorU32(
                    tone == PYROIS_STATUS_NEUTRAL
                        ? (is_debug ? color(0x5b6461, 0xa8b5ae) : color(0x1e2423, 0xe8efeb))
                        : status_color(tone));
                ImU32 lvl_col = ImGui::GetColorU32(color(0x2d6e4c, 0x84cca0));
                if (tone == PYROIS_STATUS_ERROR) {
                    lvl_col = ImGui::GetColorU32(color(0xb03025, 0xf49b96));
                } else if (tone == PYROIS_STATUS_PENDING) {
                    lvl_col = ImGui::GetColorU32(color(0x9a620b, 0xf0cc7f));
                } else if (is_debug) {
                    lvl_col = ImGui::GetColorU32(color(0x4c6882, 0x90b3d4));
                }
                const float ts_w = ImGui::CalcTextSize(text, lvl_start, false).x;
                const float lvl_w = ImGui::CalcTextSize(lvl_start, body_start, false).x;
                dl->AddText({x, y}, ts_col, text, lvl_start);
                dl->AddText({x + ts_w, y}, lvl_col, lvl_start, body_start);
                dl->AddText({x + ts_w + lvl_w, y}, body_col, body_start, end);
                return;
            }
        }
    }
    dl->AddText({x, y}, ImGui::GetColorU32(status_color(tone)), text, end);
}
void pyrois_gui_console_clipped_lines(size_t count, PyroisConsoleLineFn render, void* ctx) {
    if (count == 0) return;
    const float line_height = ImGui::GetTextLineHeight() + pyrois_px(4.5f);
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

