// SPDX-License-Identifier: AGPL-3.0-only
#include "ui_primitives.h"
#include "platform_internal.h"

#include <cstring>

namespace pyrois::ui {

namespace {
struct StepBlockState {
    bool open = false;
    bool completed = false;
    bool is_last = true;
    float rail_cx = 0.0f;
    float circle_bottom_y = 0.0f;
    float content_x = 0.0f;
    float right_x = 0.0f;
};

struct UiState {
    Palette pal = make_light_palette();
    Metrics m{};
    Fonts f{};
    MotionContext motion{};
    AnimPool<96> pool{};
    StepBlockState step{};
};

UiState g_ui;

inline ImVec2 snap(ImVec2 p) noexcept { return {std::floor(p.x), std::floor(p.y)}; }

inline const char* visible_end(const char* text) noexcept {
    if (!text) return "";
    const char* hash = std::strstr(text, "##");
    return hash ? hash : (text + std::strlen(text));
}

inline size_t utf8_next_boundary(const char* s, size_t len, size_t idx) noexcept {
    if (idx >= len) return len;
    ++idx;
    while (idx < len && (static_cast<unsigned char>(s[idx]) & 0xC0u) == 0x80u) ++idx;
    return idx;
}

inline float calc_width(ImFont* font, float px, const char* begin, const char* end) noexcept {
    if (!begin || begin >= end) return 0.0f;
    ImFont* active = font ? font : ImGui::GetFont();
    return active->CalcTextSizeA(px, FLT_MAX, 0.0f, begin, end).x;
}

inline void copy_slice(char* dst, size_t cap, const char* src, size_t n) noexcept {
    if (cap == 0) return;
    const size_t len = std::min(n, cap - 1);
    if (len > 0) std::memcpy(dst, src, len);
    dst[len] = '\0';
}

inline bool append_slice(char* dst, size_t cap, size_t* pos, const char* src, size_t n) noexcept {
    if (*pos >= cap - 1) return false;
    const size_t room = cap - 1 - *pos;
    if (n > room) return false;
    if (n > 0) std::memcpy(dst + *pos, src, n);
    *pos += n;
    dst[*pos] = '\0';
    return true;
}

inline void draw_chevron_lines(ImDrawList* dl, ImVec2 c, float s, float scale, ImU32 col, bool open) noexcept {
    const float th = std::max(1.2f, 1.3f * scale);
    if (open) {
        dl->AddLine({c.x - s, c.y - s * 0.42f}, {c.x, c.y + s * 0.48f}, col, th);
        dl->AddLine({c.x, c.y + s * 0.48f}, {c.x + s, c.y - s * 0.42f}, col, th);
    } else {
        dl->AddLine({c.x - s * 0.42f, c.y - s}, {c.x + s * 0.48f, c.y}, col, th);
        dl->AddLine({c.x + s * 0.48f, c.y}, {c.x - s * 0.42f, c.y + s}, col, th);
    }
}

inline void draw_rect_fade_right(ImDrawList* dl, ImVec2 p0, ImVec2 p1, ImU32 bg_col) noexcept {
    const ImU32 transparent = bg_col & 0x00FFFFFFu;
    dl->AddRectFilledMultiColor(p0, p1, transparent, bg_col, bg_col, transparent);
}
} // namespace

Palette make_light_palette() noexcept {
    return Palette{
        false,
        rgb(0xF6F5F2), // bg_sidebar
        rgb(0xFFFFFF), // bg_canvas
        rgb(0xFFFFFF), // bg_card
        rgb(0xF6F5F2), // bg_well
        rgb(0xF0EDE8), // bg_hover
        rgb(0xEAE6DF), // bg_active
        rgb(0xFFFFFF), // bg_elevated

        rgb(0x1F2524, 26), // border
        rgb(0x1F2524, 44), // border_strong
        rgb(0x1F2524, 17), // border_subtle
        rgb(0x1F2524, 36), // tree_line

        rgb(0x1A1F1E), // text_primary
        rgb(0x525B58), // text_secondary
        rgb(0x76807C), // text_muted

        rgb(0xAC3D23), // ink
        rgb(0x96321B), // ink_hover
        rgb(0xFFFFFF), // ink_fg

        rgb(0xFDF1EB),      // sel_bg
        rgb(0xB03F24, 118), // sel_bd
        rgb(0x99331C),      // sel_fg

        rgb(0xB03F24),     // focus
        rgb(0xFDF3EE),     // focus_soft
        rgb(0xB03F24, 80), // focus_bd
        rgb(0x9C341C),     // focus_text

        rgb(0x256640), // ok
        rgb(0x2E8555), // ok_dot
        rgb(0xEBF5EE), // ok_bg

        rgb(0x8A5A10),     // warn
        rgb(0xFDF4DF),     // warn_bg
        rgb(0x8A5A10, 64), // warn_bd

        rgb(0xB42318),     // err
        rgb(0xFFFFFF),     // err_btn_fg
        rgb(0xFDECE9),     // err_bg
        rgb(0xD46555),     // err_bd

        rgb(0xC4820C),     // rank_s
        rgb(0xC4820C, 58), // rank_s_bg (subtle offset echo)
        rgb(0xC4820C, 96), // rank_s_bd
        rgb(0x7C47C8),     // rank_a
        rgb(0x7C47C8, 58), // rank_a_bg (subtle offset echo)
        rgb(0x7C47C8, 96), // rank_a_bd

        rgb(0x5C6865), // chart_direct
        rgb(0xB03F24), // chart_anomaly
        rgb(0xE6E3DD), // pip_off
        rgb(0xB5B0A7), // skill_fill
        rgb(0xD2CFC8), // toggle_off

        rgb(0xF3F1ED),     // disabled_bg
        rgb(0x8C9491),     // disabled_fg
        rgb(0x1F2524, 22), // disabled_bd

        rgb(0x1F2524, 14), // shadow_lift
    };
}

Palette make_dark_palette() noexcept {
    return Palette{
        true,
        rgb(0x171C1A), // bg_sidebar
        rgb(0x1E2422), // bg_canvas
        rgb(0x27302C), // bg_card
        rgb(0x232B28), // bg_well
        rgb(0x2E3834), // bg_hover
        rgb(0x36423D), // bg_active
        rgb(0x2D3733), // bg_elevated

        rgb(0xEDF2EF, 28), // border
        rgb(0xEDF2EF, 48), // border_strong
        rgb(0xEDF2EF, 18), // border_subtle
        rgb(0xEDF2EF, 38), // tree_line

        rgb(0xEDF2EF), // text_primary
        rgb(0xBCC7C1), // text_secondary
        rgb(0x909E97), // text_muted

        rgb(0xE7A186), // ink
        rgb(0xF0B49C), // ink_hover
        rgb(0x2B1B15), // ink_fg

        rgb(0xE7A186, 38),  // sel_bg
        rgb(0xE8A186, 124), // sel_bd
        rgb(0xF5C4B0),      // sel_fg

        rgb(0xE8A186),     // focus
        rgb(0xE8A186, 32), // focus_soft
        rgb(0xE8A186, 88), // focus_bd
        rgb(0xF2BCAA),     // focus_text

        rgb(0xA1D5B3),     // ok
        rgb(0x4ADE80),     // ok_dot
        rgb(0x4ADE80, 30), // ok_bg

        rgb(0xECCB86),     // warn
        rgb(0xECCB86, 32), // warn_bg
        rgb(0xECCB86, 72), // warn_bd

        rgb(0xF5ACA9),     // err
        rgb(0x2B1615),     // err_btn_fg
        rgb(0x3E2222),     // err_bg
        rgb(0xD46B67),     // err_bd

        rgb(0xF4C456),     // rank_s
        rgb(0xF4C456, 85), // rank_s_bg (subtle offset echo)
        rgb(0xF4C456, 120), // rank_s_bd
        rgb(0xBD92F8),     // rank_a
        rgb(0xBD92F8, 85), // rank_a_bg (subtle offset echo)
        rgb(0xBD92F8, 120), // rank_a_bd

        rgb(0x8A9A93), // chart_direct
        rgb(0xE7A186), // chart_anomaly
        rgb(0x35413C), // pip_off
        rgb(0x62726B), // skill_fill
        rgb(0x45524C), // toggle_off

        rgb(0x1A201E),     // disabled_bg
        rgb(0x7C8A83),     // disabled_fg
        rgb(0xEDF2EF, 20), // disabled_bd

        rgb(0x000000, 64), // shadow_lift
    };
}

void set_theme(bool dark, float dpi_scale) noexcept {
    g_ui.pal = dark ? make_dark_palette() : make_light_palette();
    g_ui.m.dpi_scale = std::max(0.75f, dpi_scale);
}

void set_fonts(ImFont* body, ImFont* semi, ImFont* mono, ImFont* display, ImFont* rank, ImFont* serif_display, ImFont* italic_serif) noexcept {
    g_ui.f.body = body;
    g_ui.f.semi = semi ? semi : body;
    g_ui.f.mono = mono ? mono : body;
    g_ui.f.display = display ? display : g_ui.f.semi;
    g_ui.f.rank = rank ? rank : g_ui.f.display;
    g_ui.f.serif_display = serif_display ? serif_display : g_ui.f.display;
    g_ui.f.italic_serif = italic_serif ? italic_serif : g_ui.f.body;
}

void reset_state() noexcept {
    g_ui.pool.reset();
    g_ui.motion = MotionContext{};
    g_ui.step = StepBlockState{};
}

void begin_frame(const ImGuiIO& io, bool user_reduced_motion, bool system_reduced_motion) noexcept {
    g_ui.motion.begin_frame(io, user_reduced_motion, system_reduced_motion);
}

bool needs_repaint() noexcept { return g_ui.motion.any_active; }
const Palette& palette() noexcept { return g_ui.pal; }
const Metrics& metrics() noexcept { return g_ui.m; }
const Fonts& fonts() noexcept { return g_ui.f; }
MotionContext& motion() noexcept { return g_ui.motion; }
AnimPool<96>& anim_pool() noexcept { return g_ui.pool; }
static StepBlockState& step_block_state() noexcept { return g_ui.step; }

float readable_content_width(float available_width, float max_logical_width) noexcept {
    if (available_width <= 0.0f) return 0.0f;
    return std::min(available_width, g_ui.m.px(max_logical_width));
}

ImVec2 measure_text(ImFont* font, float logical_sz, const char* text, const char* text_end) noexcept {
    ImFont* active = font ? font : (g_ui.f.body ? g_ui.f.body : ImGui::GetFont());
    const float sz = g_ui.m.font_px(logical_sz);
    return active->CalcTextSizeA(sz, FLT_MAX, 0.0f, text ? text : "", text_end);
}

void draw_text(ImDrawList* dl, ImFont* font, float logical_sz, ImVec2 pos, ImU32 col, const char* text, const char* text_end) noexcept {
    if (!dl || !text) return;
    ImFont* active = font ? font : (g_ui.f.body ? g_ui.f.body : ImGui::GetFont());
    dl->AddText(active, g_ui.m.font_px(logical_sz), snap(pos), col, text, text_end);
}

void draw_text_vc(ImDrawList* dl, ImFont* font, float logical_sz, float x, float y0, float y1, ImU32 col, const char* text) noexcept {
    const char* end = visible_end(text);
    const ImVec2 ts = measure_text(font, logical_sz, text, end);
    draw_text(dl, font, logical_sz, {x, y0 + (y1 - y0 - ts.y) * 0.5f}, col, text, end);
}

void draw_text_right_vc(ImDrawList* dl, ImFont* font, float logical_sz, float x_right, float y0, float y1, ImU32 col, const char* text) noexcept {
    const char* end = visible_end(text);
    const ImVec2 ts = measure_text(font, logical_sz, text, end);
    draw_text(dl, font, logical_sz, {x_right - ts.x, y0 + (y1 - y0 - ts.y) * 0.5f}, col, text, end);
}

void draw_text_center(ImDrawList* dl, ImFont* font, float logical_sz, ImVec2 p0, ImVec2 p1, ImU32 col, const char* text) noexcept {
    const char* end = visible_end(text);
    const ImVec2 ts = measure_text(font, logical_sz, text, end);
    draw_text(dl, font, logical_sz, {p0.x + (p1.x - p0.x - ts.x) * 0.5f, p0.y + (p1.y - p0.y - ts.y) * 0.5f}, col, text, end);
}

ElideResult draw_text_elided(ImDrawList* dl, ImFont* font, float logical_sz, ImVec2 pos, float max_w,
                             ImU32 col, const char* text, ElideMode mode,
                             const char* short_form, const char* pin_suffix,
                             ImU32 fade_bg_col) noexcept {
    ElideResult result{};
    if (!dl || !text || max_w <= 1.0f) return result;
    ImFont* active = font ? font : (g_ui.f.body ? g_ui.f.body : ImGui::GetFont());
    const float px = g_ui.m.font_px(logical_sz);
    const size_t len = std::strlen(text);
    const float full_w = calc_width(active, px, text, text + len);
    if (full_w <= max_w) {
        dl->AddText(active, px, snap(pos), col, text, text + len);
        result.drawn_width = full_w;
        return result;
    }

    if (short_form && short_form[0] != '\0') {
        const size_t slen = std::strlen(short_form);
        const float sw = calc_width(active, px, short_form, short_form + slen);
        if (sw <= max_w) {
            dl->AddText(active, px, snap(pos), col, short_form, short_form + slen);
            result.drawn_width = sw;
            result.truncated = true;
            return result;
        }
    }

    const char* ellipsis = "\xE2\x80\xA6"; // UTF-8 horizontal ellipsis
    const size_t ell_len = 3;
    const float ell_w = calc_width(active, px, ellipsis, ellipsis + ell_len);

    if (mode == ElideMode::EdgeFade) {
        const float line_h = px * 1.35f;
        const ImVec2 a = snap(pos);
        const ImVec2 b{a.x + max_w, a.y + line_h};
        dl->PushClipRect(a, b, true);
        dl->AddText(active, px, a, col, text, text + len);
        const ImU32 bg = (fade_bg_col >> 24) != 0 ? fade_bg_col : g_ui.pal.bg_card;
        const float fade_w = std::min(g_ui.m.px(14.0f), max_w * 0.45f);
        draw_rect_fade_right(dl, {b.x - fade_w, a.y}, b, bg);
        dl->PopClipRect();
        result.truncated = true;
        result.drawn_width = max_w;
        return result;
    }

    // If text barely overflows by less than an ellipsis width, avoid trading 1 glyph for "...".
    if (full_w - max_w < ell_w * 0.65f) {
        const float line_h = px * 1.35f;
        const ImVec2 a = snap(pos);
        dl->PushClipRect(a, {a.x + max_w + 1.0f, a.y + line_h}, true);
        dl->AddText(active, px, a, col, text, text + len);
        dl->PopClipRect();
        result.truncated = true;
        result.drawn_width = max_w;
        return result;
    }

    char out[512]{};

    if (mode == ElideMode::MiddlePath) {
        // Preserve filename and extension by snapping around the last path separator.
        size_t sep = len;
        for (size_t i = len; i > 0; --i) {
            if (text[i - 1] == '\\' || text[i - 1] == '/') {
                sep = i - 1;
                break;
            }
        }
        if (sep < len) {
            const char* tail = text + sep; // includes separator + filename
            const size_t tail_len = len - sep;
            const float tail_w = calc_width(active, px, tail, tail + tail_len);
            if (tail_w + ell_w <= max_w) {
                const float prefix_budget = max_w - tail_w - ell_w;
                size_t best_prefix = 0;
                size_t cur = 0;
                while (cur < sep) {
                    const size_t next = utf8_next_boundary(text, sep, cur);
                    if (calc_width(active, px, text, text + next) > prefix_budget) break;
                    best_prefix = next;
                    if (text[next - 1] == '\\' || text[next - 1] == '/') {
                        // Prefer segment boundary.
                        cur = next;
                        continue;
                    }
                    cur = next;
                }
                // Snap back to separator if one fits with reasonable prefix.
                size_t snap_prefix = best_prefix;
                for (size_t i = best_prefix; i > 0; --i) {
                    if (text[i - 1] == '\\' || text[i - 1] == '/') {
                        snap_prefix = i;
                        break;
                    }
                }
                if (snap_prefix >= 3) best_prefix = snap_prefix;
                size_t pos_out = 0;
                append_slice(out, sizeof(out), &pos_out, text, best_prefix);
                append_slice(out, sizeof(out), &pos_out, ellipsis, ell_len);
                append_slice(out, sizeof(out), &pos_out, tail, tail_len);
                dl->AddText(active, px, snap(pos), col, out, out + pos_out);
                result.truncated = true;
                result.drawn_width = calc_width(active, px, out, out + pos_out);
                return result;
            }
        }
    }

    if (mode == ElideMode::PinSuffix && pin_suffix && pin_suffix[0] != '\0') {
        const size_t suf_len = std::strlen(pin_suffix);
        const float suf_w = calc_width(active, px, pin_suffix, pin_suffix + suf_len);
        if (suf_w + ell_w <= max_w) {
            const float prefix_budget = max_w - suf_w - ell_w;
            size_t end_cut = 0;
            size_t cur = 0;
            const size_t text_body = (len >= suf_len && std::memcmp(text + len - suf_len, pin_suffix, suf_len) == 0)
                                         ? (len - suf_len)
                                         : len;
            while (cur < text_body) {
                const size_t next = utf8_next_boundary(text, text_body, cur);
                if (calc_width(active, px, text, text + next) > prefix_budget) break;
                end_cut = next;
                cur = next;
            }
            size_t pos_out = 0;
            append_slice(out, sizeof(out), &pos_out, text, end_cut);
            append_slice(out, sizeof(out), &pos_out, ellipsis, ell_len);
            append_slice(out, sizeof(out), &pos_out, pin_suffix, suf_len);
            dl->AddText(active, px, snap(pos), col, out, out + pos_out);
            result.truncated = true;
            result.drawn_width = calc_width(active, px, out, out + pos_out);
            return result;
        }
    }

    // Standard UTF-8 safe tail ellipsis.
    const float budget = std::max(0.0f, max_w - ell_w);
    size_t cut = 0;
    size_t cur = 0;
    while (cur < len) {
        const size_t next = utf8_next_boundary(text, len, cur);
        if (calc_width(active, px, text, text + next) > budget) break;
        cut = next;
        cur = next;
    }
    size_t pos_out = 0;
    append_slice(out, sizeof(out), &pos_out, text, cut);
    append_slice(out, sizeof(out), &pos_out, ellipsis, ell_len);
    dl->AddText(active, px, snap(pos), col, out, out + pos_out);
    result.truncated = true;
    result.drawn_width = calc_width(active, px, out, out + pos_out);
    return result;
}

ElideResult draw_list_elided(ImDrawList* dl, ImFont* font, float logical_sz, ImVec2 pos, float max_w,
                             ImU32 col, const char* const* items, int count, bool english) noexcept {
    ElideResult result{};
    if (!dl || !items || count <= 0) return result;
    ImFont* active = font ? font : (g_ui.f.body ? g_ui.f.body : ImGui::GetFont());
    const float px = g_ui.m.font_px(logical_sz);
    const char* sep = english ? ", " : "\xE3\x80\x81";
    const size_t sep_len = std::strlen(sep);

    char full[512]{};
    size_t fpos = 0;
    for (int i = 0; i < count; ++i) {
        if (i > 0) append_slice(full, sizeof(full), &fpos, sep, sep_len);
        append_slice(full, sizeof(full), &fpos, items[i], std::strlen(items[i]));
    }
    const float full_w = calc_width(active, px, full, full + fpos);
    if (full_w <= max_w) {
        dl->AddText(active, px, snap(pos), col, full, full + fpos);
        result.drawn_width = full_w;
        return result;
    }

    char out[512]{};
    for (int keep = count - 1; keep >= 1; --keep) {
        size_t opos = 0;
        for (int i = 0; i < keep; ++i) {
            if (i > 0) append_slice(out, sizeof(out), &opos, sep, sep_len);
            append_slice(out, sizeof(out), &opos, items[i], std::strlen(items[i]));
        }
        char tail[48]{};
        const int hidden = count - keep;
        if (english) {
            std::snprintf(tail, sizeof(tail), " +%d", hidden);
        } else {
            std::snprintf(tail, sizeof(tail), " \xE7\xAD\x89 %d \xE4\xBA\xBA", hidden);
        }
        append_slice(out, sizeof(out), &opos, tail, std::strlen(tail));
        const float w = calc_width(active, px, out, out + opos);
        if (w <= max_w) {
            dl->AddText(active, px, snap(pos), col, out, out + opos);
            result.truncated = true;
            result.drawn_width = w;
            return result;
        }
    }

    char fallback[48]{};
    if (english) {
        std::snprintf(fallback, sizeof(fallback), "%d items", count);
    } else {
        std::snprintf(fallback, sizeof(fallback), "%d \xE9\xA1\xB9", count);
    }
    copy_slice(out, sizeof(out), fallback, std::strlen(fallback));
    dl->AddText(active, px, snap(pos), col, out, out + std::strlen(out));
    result.truncated = true;
    result.drawn_width = calc_width(active, px, out, out + std::strlen(out));
    return result;
}

void attach_truncated_tooltip(bool truncated, const char* full_text) noexcept {
    if (!truncated || !full_text || full_text[0] == '\0') return;
    if (ImGui::IsItemHovered(ImGuiHoveredFlags_AllowWhenDisabled | ImGuiHoveredFlags_DelayNormal)) {
        ImGui::BeginTooltip();
        ImGui::PushTextWrapPos(g_ui.m.px(360.0f));
        ImGui::TextUnformatted(full_text);
        ImGui::PopTextWrapPos();
        ImGui::EndTooltip();
    }
}

void attach_disabled_tooltip(const char* reason) noexcept {
    if (!reason || reason[0] == '\0') return;
    if (ImGui::IsItemHovered(ImGuiHoveredFlags_AllowWhenDisabled)) {
        ImGui::BeginTooltip();
        ImGui::PushTextWrapPos(g_ui.m.px(320.0f));
        ImGui::TextUnformatted(reason);
        ImGui::PopTextWrapPos();
        ImGui::EndTooltip();
    }
}

void draw_hairline_card(ImDrawList* dl, ImVec2 p0, ImVec2 p1, float logical_r, bool elevated) noexcept {
    const ImVec2 a = snap(p0), b = snap(p1);
    const float r = g_ui.m.px(logical_r);
    dl->AddRectFilled({a.x, a.y + 1.0f}, {b.x, b.y + 1.0f}, g_ui.pal.shadow_lift, r);
    dl->AddRectFilled(a, b, elevated ? g_ui.pal.bg_elevated : g_ui.pal.bg_card, r);
    dl->AddRect(a, b, g_ui.pal.border, r, 0, 1.0f);
}

void draw_soft_well(ImDrawList* dl, ImVec2 p0, ImVec2 p1, float logical_r) noexcept {
    const ImVec2 a = snap(p0), b = snap(p1);
    dl->AddRectFilled(a, b, g_ui.pal.bg_well, g_ui.m.px(logical_r));
}

void draw_hairline_h(ImDrawList* dl, float x0, float x1, float y, bool subtle) noexcept {
    const float yy = std::floor(y) + 0.5f;
    dl->AddLine({std::floor(x0), yy}, {std::floor(x1), yy},
                subtle ? g_ui.pal.border_subtle : g_ui.pal.border, 1.0f);
}

void draw_hairline_v(ImDrawList* dl, float x, float y0, float y1, bool subtle) noexcept {
    const float xx = std::floor(x) + 0.5f;
    dl->AddLine({xx, std::floor(y0)}, {xx, std::floor(y1)},
                subtle ? g_ui.pal.border_subtle : g_ui.pal.border, 1.0f);
}

void draw_chevron_icon(ImDrawList* dl, ImVec2 center, float logical_size, ImU32 col, bool open) noexcept {
    draw_chevron_lines(dl, center, g_ui.m.px(logical_size), g_ui.m.dpi_scale, col, open);
}

bool button(const char* id, const char* label, ButtonKind kind,
            float min_logical_w, float logical_h, const char* disabled_reason) noexcept {
    const bool disabled = (kind == ButtonKind::Disabled);
    const bool bold = (kind == ButtonKind::Primary || kind == ButtonKind::Selected ||
                       kind == ButtonKind::Danger || kind == ButtonKind::DangerGhost);
    ImFont* font = bold ? g_ui.f.semi : g_ui.f.body;
    const float fsz = (logical_h <= 25.0f) ? g_ui.m.fs_meta : g_ui.m.fs_body;
    const float pad_x = g_ui.m.px(logical_h <= 25.0f ? 11.0f : 15.0f);
    const char* end = visible_end(label);
    const float natural_w = std::ceil(measure_text(font, fsz, label, end).x + pad_x * 2.0f);
    const float w = std::max(natural_w, min_logical_w > 0.0f ? g_ui.m.px(min_logical_w) : 0.0f);
    const float h = g_ui.m.px(logical_h);

    const ImVec2 a = snap(ImGui::GetCursorScreenPos());
    const ImVec2 b{a.x + w, a.y + h};
    const ImGuiID gid = ImGui::GetID(id && id[0] ? id : label);
    ImGui::PushID(gid);
    const bool pressed = disabled ? false : ImGui::InvisibleButton("##btn", {w, h});
    if (disabled) {
        ImGui::Dummy({w, h});
    }
    const bool hovered = !disabled && ImGui::IsItemHovered();
    const bool active = !disabled && ImGui::IsItemActive();
    ImGui::PopID();

    if (disabled && disabled_reason) {
        attach_disabled_tooltip(disabled_reason);
    }

    ImU32 fill = g_ui.pal.bg_card, hover_fill = g_ui.pal.bg_hover, active_fill = g_ui.pal.bg_active;
    ImU32 bd = g_ui.pal.border_strong, fg = g_ui.pal.text_primary;
    switch (kind) {
        case ButtonKind::Secondary: break;
        case ButtonKind::Primary:
            fill = g_ui.pal.ink; hover_fill = g_ui.pal.ink_hover; active_fill = g_ui.pal.ink_hover;
            bd = g_ui.pal.ink; fg = g_ui.pal.ink_fg; break;
        case ButtonKind::Selected:
            fill = g_ui.pal.sel_bg; hover_fill = g_ui.pal.sel_bg; active_fill = g_ui.pal.sel_bg;
            bd = g_ui.pal.sel_bd; fg = g_ui.pal.sel_fg; break;
        case ButtonKind::Subtle:
            fill = g_ui.pal.bg_well; hover_fill = g_ui.pal.bg_hover; active_fill = g_ui.pal.bg_active;
            bd = 0; fg = g_ui.pal.text_primary; break;
        case ButtonKind::Danger:
            fill = g_ui.pal.err; hover_fill = g_ui.pal.err; active_fill = g_ui.pal.err;
            bd = g_ui.pal.err; fg = g_ui.pal.err_btn_fg; break;
        case ButtonKind::DangerGhost:
            fill = g_ui.pal.err_bg;
            hover_fill = g_ui.pal.dark ? rgb(0x4E2929) : rgb(0xFADCD7);
            active_fill = g_ui.pal.dark ? rgb(0x5B3030) : rgb(0xF5C9C2);
            bd = g_ui.pal.err_bd; fg = g_ui.pal.err; break;
        case ButtonKind::Disabled:
            fill = g_ui.pal.disabled_bg; hover_fill = fill; active_fill = fill;
            bd = g_ui.pal.disabled_bd; fg = g_ui.pal.disabled_fg; break;
    }

    const float ht = g_ui.pool.damp(g_ui.motion, gid ^ 0x11u, hovered ? 1.0f : 0.0f, 28.0f);
    const float pt = g_ui.pool.damp(g_ui.motion, gid ^ 0x22u, active ? 1.0f : 0.0f, active ? 45.0f : 26.0f);
    ImU32 drawn_fill = lerp_col(fill, hover_fill, ht);
    if (pt > 0.001f) drawn_fill = lerp_col(drawn_fill, active_fill, pt);

    const float r = g_ui.m.px(logical_h <= 25.0f ? 6.0f : g_ui.m.r_control);
    ImDrawList* dl = ImGui::GetWindowDrawList();
    if ((drawn_fill >> 24) != 0) dl->AddRectFilled(a, b, drawn_fill, r);
    if ((bd >> 24) != 0) dl->AddRect(a, b, bd, r, 0, 1.0f);
    draw_text_center(dl, font, fsz, a, b, fg, label);
    return pressed;
}

bool segmented_control(const char* id, const char* const* labels, int count, int* active_idx,
                       float logical_h, float fixed_width_px,
                       bool disabled, const char* disabled_reason) noexcept {
    if (!labels || count <= 0 || !active_idx) return false;
    const int n = std::min(count, 8);
    const int cur_idx = std::clamp(*active_idx, 0, n - 1);
    const float pad = g_ui.m.px(3.0f);
    const float gap = g_ui.m.px(2.0f);
    const float h = g_ui.m.px(logical_h);

    const float seg_fsz = (logical_h <= 26.0f) ? g_ui.m.fs_meta : g_ui.m.fs_body;
    float ws[8]{};
    float inner_w = 0.0f;
    if (fixed_width_px > 0.0f) {
        const float avail = std::max(16.0f, fixed_width_px - pad * 2.0f - gap * float(n - 1));
        const float each = avail / float(n);
        for (int i = 0; i < n; ++i) ws[i] = each;
        inner_w = each * float(n) + gap * float(n - 1);
    } else {
        for (int i = 0; i < n; ++i) {
            ws[i] = std::ceil(measure_text(g_ui.f.semi, seg_fsz, labels[i]).x + g_ui.m.px(22.0f));
            inner_w += ws[i] + (i > 0 ? gap : 0.0f);
        }
    }

    const float total_w = (fixed_width_px > 0.0f) ? fixed_width_px : (inner_w + pad * 2.0f);
    const ImVec2 a = snap(ImGui::GetCursorScreenPos());
    const ImVec2 b{a.x + total_w, a.y + h};
    const ImGuiID gid = ImGui::GetID(id);
    ImDrawList* dl = ImGui::GetWindowDrawList();
    dl->AddRectFilled(a, b, disabled ? g_ui.pal.disabled_bg : g_ui.pal.bg_well, g_ui.m.px(g_ui.m.r_segmented));

    float target_x = pad;
    float target_w = ws[cur_idx];
    {
        float off = pad;
        for (int i = 0; i < cur_idx; ++i) off += ws[i] + gap;
        target_x = off;
    }

    const float pill_x = a.x + g_ui.pool.damp(g_ui.motion, gid ^ 0xA1u, target_x, 22.0f, 0.25f);
    const float pill_w = g_ui.pool.damp(g_ui.motion, gid ^ 0xB2u, target_w, 22.0f, 0.25f);
    const float inner_r = g_ui.m.px(g_ui.m.r_inner);
    const ImVec2 pa{std::round(pill_x), a.y + pad};
    const ImVec2 pb{std::round(pill_x + pill_w), b.y - pad};
    if (!disabled) {
        dl->AddRectFilled({pa.x, pa.y + 1.0f}, {pb.x, pb.y + 1.0f}, g_ui.pal.shadow_lift, inner_r);
        dl->AddRectFilled(pa, pb, g_ui.pal.bg_card, inner_r);
        dl->AddRect(pa, pb, g_ui.pal.border, inner_r, 0, 1.0f);
    } else {
        dl->AddRectFilled(pa, pb, g_ui.pal.bg_well, inner_r);
        dl->AddRect(pa, pb, g_ui.pal.disabled_bd, inner_r, 0, 1.0f);
    }

    bool changed = false;
    ImGui::PushID(gid);
    if (disabled) {
        ImGui::Dummy({total_w, h});
        attach_disabled_tooltip(disabled_reason);
        float x = a.x + pad;
        for (int i = 0; i < n; ++i) {
            const bool on = (i == cur_idx);
            draw_text_center(dl, on ? g_ui.f.semi : g_ui.f.body, seg_fsz,
                             {x, a.y + pad}, {x + ws[i], b.y - pad},
                             g_ui.pal.disabled_fg, labels[i]);
            x += ws[i] + gap;
        }
    } else {
        float x = a.x + pad;
        for (int i = 0; i < n; ++i) {
            ImGui::SetCursorScreenPos({x, a.y + pad});
            ImGui::PushID(i);
            if (ImGui::InvisibleButton("##seg", {ws[i], h - pad * 2.0f})) {
                if (*active_idx != i) {
                    *active_idx = i;
                    changed = true;
                }
            }
            if (ImGui::IsItemFocused()) {
                if (ImGui::IsKeyPressed(ImGuiKey_LeftArrow) && *active_idx > 0) {
                    *active_idx -= 1;
                    changed = true;
                } else if (ImGui::IsKeyPressed(ImGuiKey_RightArrow) && *active_idx < n - 1) {
                    *active_idx += 1;
                    changed = true;
                }
            }
            ImGui::PopID();
            const bool on = (i == *active_idx);
            draw_text_center(dl, on ? g_ui.f.semi : g_ui.f.body, seg_fsz,
                             {x, a.y + pad}, {x + ws[i], b.y - pad},
                             on ? g_ui.pal.text_primary : g_ui.pal.text_secondary, labels[i]);
            x += ws[i] + gap;
        }
    }
    ImGui::PopID();
    ImGui::SetCursorScreenPos(a);
    ImGui::Dummy({total_w, h});
    return changed;
}

bool toggle_switch(const char* id, const char* label, bool* value,
                   bool disabled, const char* disabled_reason,
                   float row_h_logical) noexcept {
    if (!value) return false;
    const ImVec2 base = snap(ImGui::GetCursorScreenPos());
    const float sw = g_ui.m.px(38.0f);
    const float sh = g_ui.m.px(22.0f);
    const float row_h = std::max(sh, g_ui.m.px(row_h_logical));
    const ImVec2 a{base.x, std::floor(base.y + (row_h - sh) * 0.5f)};
    const char* end = label ? visible_end(label) : "";
    const float label_w = (label && end > label) ? (g_ui.m.px(9.0f) + measure_text(g_ui.f.body, g_ui.m.fs_body, label, end).x) : 0.0f;
    const float total_w = sw + label_w;
    const ImGuiID gid = ImGui::GetID(id && id[0] ? id : (label ? label : "toggle"));

    ImGui::PushID(gid);
    bool toggled = false;
    if (!disabled) {
        toggled = ImGui::InvisibleButton("##sw", {total_w, row_h});
        if (ImGui::IsItemFocused() && (ImGui::IsKeyPressed(ImGuiKey_Space) || ImGui::IsKeyPressed(ImGuiKey_Enter))) {
            toggled = true;
        }
    } else {
        ImGui::Dummy({total_w, row_h});
    }
    ImGui::PopID();

    if (disabled && disabled_reason) {
        attach_disabled_tooltip(disabled_reason);
    }
    if (toggled) *value = !(*value);

    const float t = g_ui.pool.damp(g_ui.motion, gid ^ 0x33u, *value ? 1.0f : 0.0f, 25.0f);
    const ImU32 track = disabled ? g_ui.pal.disabled_bg : lerp_col(g_ui.pal.toggle_off, g_ui.pal.ink, t);
    ImDrawList* dl = ImGui::GetWindowDrawList();
    dl->AddRectFilled(a, {a.x + sw, a.y + sh}, track, sh * 0.5f);
    const float pad = g_ui.m.px(2.5f);
    const float knob_r = (sh - pad * 2.0f) * 0.5f;
    const float cx = (a.x + pad + knob_r) + t * (sw - pad * 2.0f - knob_r * 2.0f);
    const float cy = a.y + sh * 0.5f;
    const ImU32 knob_col = disabled ? g_ui.pal.disabled_fg : ((g_ui.pal.dark && t > 0.5f) ? g_ui.pal.ink_fg : rgb(0xFFFFFF));
    dl->AddCircleFilled({cx, cy + 0.5f}, knob_r, g_ui.pal.shadow_lift, 18);
    dl->AddCircleFilled({cx, cy}, knob_r, knob_col, 18);

    if (label && end > label) {
        draw_text_vc(dl, g_ui.f.body, g_ui.m.fs_body, a.x + sw + g_ui.m.px(9.0f), base.y, base.y + row_h,
                     disabled ? g_ui.pal.disabled_fg : g_ui.pal.text_primary, label);
    }
    return toggled;
}

bool direct_select_bar(const char* id, const char* const* labels, int count, int* active_idx,
                       bool dirty, float logical_h) noexcept {
    if (!labels || count <= 0 || !active_idx) return false;
    const float width_px = std::max(40.0f, ImGui::GetContentRegionAvail().x);
    const float gap = g_ui.m.px(5.0f);
    const float h = g_ui.m.px(logical_h);
    const float cw = (width_px - gap * float(count - 1)) / float(count);
    const float r = g_ui.m.px(g_ui.m.r_control);
    const ImVec2 a0 = snap(ImGui::GetCursorScreenPos());
    ImDrawList* dl = ImGui::GetWindowDrawList();
    bool changed = false;

    ImGui::PushID(id);
    for (int i = 0; i < count; ++i) {
        const ImVec2 ca{std::floor(a0.x + float(i) * (cw + gap)), a0.y};
        const ImVec2 cb{std::floor(ca.x + cw), a0.y + h};
        ImGui::SetCursorScreenPos(ca);
        ImGui::PushID(i);
        if (ImGui::InvisibleButton("##chip", {cb.x - ca.x, h})) {
            if (*active_idx != i) {
                *active_idx = i;
                changed = true;
            }
        }
        const bool hov = ImGui::IsItemHovered();
        ImGui::PopID();
        const bool is_act = (i == *active_idx);
        const ImU32 act_fill = g_ui.pal.dark ? rgb(0x2F3B36) : rgb(0xF2EFEA);
        const ImU32 act_bd = dirty ? g_ui.pal.ink : (g_ui.pal.dark ? rgb(0xEDF2EF, 165) : rgb(0x232928, 170));
        const ImU32 fill = is_act ? act_fill : (hov ? g_ui.pal.bg_hover : g_ui.pal.bg_card);
        const ImU32 bd = is_act ? act_bd : g_ui.pal.border;
        const ImU32 fg = is_act ? g_ui.pal.text_primary : g_ui.pal.text_secondary;
        dl->AddRectFilled(ca, cb, fill, r);
        dl->AddRect(ca, cb, bd, r, 0, is_act ? 1.3f : 1.0f);
        draw_text_center(dl, is_act ? g_ui.f.semi : g_ui.f.body, g_ui.m.fs_body, ca, cb, fg, labels[i]);
    }
    ImGui::PopID();
    ImGui::SetCursorScreenPos(a0);
    ImGui::Dummy({width_px, h});
    return changed;
}

bool mindscape_rail(const char* id, int* value, int base_value, float width_px) noexcept {
    if (!value) return false;
    const ImVec2 a = snap(ImGui::GetCursorScreenPos());
    const float total_h = g_ui.m.px(54.0f);
    const ImGuiID gid = ImGui::GetID(id);
    const float pad_x = g_ui.m.px(13.0f);
    const float rail_x0 = a.x + pad_x;
    const float rail_x1 = a.x + width_px - pad_x;
    const float rail_w = std::max(1.0f, rail_x1 - rail_x0);

    bool changed = false;
    ImGui::PushID(gid);
    ImGui::InvisibleButton("##rail", {width_px, total_h});
    const bool hovered = ImGui::IsItemHovered();
    const bool active = ImGui::IsItemActive();
    if (hovered || active) {
        ImGui::SetMouseCursor(ImGuiMouseCursor_Hand);
    }
    if (active) {
        const float rel = std::clamp((ImGui::GetIO().MousePos.x - rail_x0) / rail_w, 0.0f, 1.0f);
        const int next = std::clamp(static_cast<int>(std::lround(rel * 6.0f)), 0, 6);
        if (next != *value) {
            *value = next;
            changed = true;
        }
    }
    if (ImGui::IsItemFocused()) {
        if (ImGui::IsKeyPressed(ImGuiKey_LeftArrow) && *value > 0) {
            *value -= 1;
            changed = true;
        } else if (ImGui::IsKeyPressed(ImGuiKey_RightArrow) && *value < 6) {
            *value += 1;
            changed = true;
        } else if (ImGui::IsKeyPressed(ImGuiKey_Home) && *value != 0) {
            *value = 0;
            changed = true;
        } else if (ImGui::IsKeyPressed(ImGuiKey_End) && *value != 6) {
            *value = 6;
            changed = true;
        }
    }
    ImGui::PopID();

    const int val = std::clamp(*value, 0, 6);
    const bool dirty = (val != base_value);
    const float anim_val = g_ui.pool.damp(g_ui.motion, gid ^ 0x44u, static_cast<float>(val), 26.0f, 0.005f);
    const float halo_t = g_ui.pool.damp(g_ui.motion, gid ^ 0x45u, active ? 1.0f : (hovered ? 0.5f : 0.0f), 28.0f);
    const float rail_cy = a.y + g_ui.m.px(18.0f);
    const float rail_half = g_ui.m.px(2.5f);
    const float fill_x = rail_x0 + rail_w * (anim_val / 6.0f);

    ImDrawList* dl = ImGui::GetWindowDrawList();
    dl->AddRectFilled({rail_x0, rail_cy - rail_half}, {rail_x1, rail_cy + rail_half}, g_ui.pal.pip_off, rail_half);
    if (anim_val > 0.01f) {
        dl->AddRectFilled({rail_x0, rail_cy - rail_half}, {fill_x, rail_cy + rail_half},
                          dirty ? g_ui.pal.ink : g_ui.pal.skill_fill, rail_half);
    }

    const float label_y = a.y + g_ui.m.px(35.0f);
    for (int i = 0; i <= 6; ++i) {
        const float cx = rail_x0 + rail_w * (float(i) / 6.0f);
        const bool is_curr = (i == val);
        const bool is_passed = (i < val);
        if (!is_curr) {
            const float rad = g_ui.m.px(3.8f);
            const ImU32 fill = is_passed ? (dirty ? g_ui.pal.ink : g_ui.pal.skill_fill) : g_ui.pal.bg_canvas;
            const ImU32 bd = is_passed ? fill : g_ui.pal.border_strong;
            dl->AddCircleFilled({cx, rail_cy}, rad, fill, 14);
            dl->AddCircle({cx, rail_cy}, rad, bd, 14, 1.4f);
        }
        char buf[8]{};
        std::snprintf(buf, sizeof(buf), "%d", i);
        const ImVec2 ts = measure_text(is_curr ? g_ui.f.semi : g_ui.f.mono, g_ui.m.fs_meta, buf);
        const ImU32 lcol = is_curr ? (dirty ? g_ui.pal.focus_text : g_ui.pal.text_primary) : g_ui.pal.text_muted;
        draw_text(dl, is_curr ? g_ui.f.semi : g_ui.f.mono, g_ui.m.fs_meta, {cx - ts.x * 0.5f, label_y}, lcol, buf);
    }

    const float thumb_r = g_ui.m.px(9.0f);
    if (halo_t > 0.01f) {
        const float halo_r = thumb_r + g_ui.m.px(2.5f + 1.5f * halo_t);
        const ImU32 halo_fill = (g_ui.pal.focus_soft & 0x00FFFFFFu) |
                                (static_cast<ImU32>(std::lround(170.0f * halo_t)) << 24);
        const ImU32 halo_bd = (g_ui.pal.focus_bd & 0x00FFFFFFu) |
                              (static_cast<ImU32>(std::lround(190.0f * halo_t)) << 24);
        dl->AddCircleFilled({fill_x, rail_cy}, halo_r, halo_fill, 24);
        dl->AddCircle({fill_x, rail_cy}, halo_r, halo_bd, 24, 1.0f);
    }
    dl->AddCircleFilled({fill_x, rail_cy + 1.0f}, thumb_r, g_ui.pal.shadow_lift, 20);
    dl->AddCircleFilled({fill_x, rail_cy}, thumb_r, g_ui.pal.bg_card, 20);
    dl->AddCircle({fill_x, rail_cy}, thumb_r, (dirty || active) ? g_ui.pal.ink : g_ui.pal.text_primary,
                  20, std::max(2.0f, 2.2f * g_ui.m.dpi_scale));
    return changed;
}

bool number_stepper(const char* id, int* value, int min_v, int max_v, int base_v,
                    int step_fast, float width_px, bool disabled, const char* disabled_reason) noexcept {
    if (!value) return false;
    const ImVec2 a = snap(ImGui::GetCursorScreenPos());
    const float h = g_ui.m.px(32.0f);
    const ImVec2 b{a.x + width_px, a.y + h};
    const float bw = std::min(g_ui.m.px(30.0f), std::floor(width_px * 0.30f));
    const ImGuiID gid = ImGui::GetID(id);
    bool changed = false;

    ImGui::PushID(gid);
    if (!disabled) {
        const int step = ImGui::GetIO().KeyShift ? std::max(1, step_fast) : 1;
        ImGui::SetCursorScreenPos(a);
        if (ImGui::InvisibleButton("##dec", {bw, h})) {
            const int next = std::clamp(*value - step, min_v, max_v);
            if (next != *value) {
                *value = next;
                changed = true;
            }
        }
        ImGui::SetCursorScreenPos({b.x - bw, a.y});
        if (ImGui::InvisibleButton("##inc", {bw, h})) {
            const int next = std::clamp(*value + step, min_v, max_v);
            if (next != *value) {
                *value = next;
                changed = true;
            }
        }
        ImGui::SetCursorScreenPos({a.x + bw, a.y});
        ImGui::InvisibleButton("##val", {std::max(1.0f, width_px - bw * 2.0f), h});
        if (ImGui::IsItemFocused()) {
            if (ImGui::IsKeyPressed(ImGuiKey_UpArrow)) {
                const int next = std::clamp(*value + step, min_v, max_v);
                if (next != *value) { *value = next; changed = true; }
            } else if (ImGui::IsKeyPressed(ImGuiKey_DownArrow)) {
                const int next = std::clamp(*value - step, min_v, max_v);
                if (next != *value) { *value = next; changed = true; }
            }
        }
    } else {
        ImGui::Dummy({width_px, h});
        attach_disabled_tooltip(disabled_reason);
    }
    ImGui::PopID();
    ImGui::SetCursorScreenPos(a);
    ImGui::Dummy({width_px, h});

    const bool dirty = (*value != base_v);
    const float r = g_ui.m.px(6.0f);
    ImDrawList* dl = ImGui::GetWindowDrawList();
    dl->AddRectFilled(a, b, disabled ? g_ui.pal.disabled_bg : g_ui.pal.bg_card, r);
    dl->AddRect(a, b, disabled ? g_ui.pal.disabled_bd : g_ui.pal.border_strong, r, 0, 1.0f);
    draw_hairline_v(dl, a.x + bw, a.y + 1.0f, b.y - 1.0f, true);
    draw_hairline_v(dl, b.x - bw, a.y + 1.0f, b.y - 1.0f, true);

    const ImU32 sym = disabled ? g_ui.pal.disabled_fg : g_ui.pal.text_primary;
    const float cy = (a.y + b.y) * 0.5f;
    const float arm = g_ui.m.px(3.2f);
    const float th = std::max(1.2f, 1.3f * g_ui.m.dpi_scale);
    const float lx = a.x + bw * 0.5f;
    const float rx = b.x - bw * 0.5f;
    dl->AddLine({lx - arm, cy}, {lx + arm, cy}, sym, th);
    dl->AddLine({rx - arm, cy}, {rx + arm, cy}, sym, th);
    dl->AddLine({rx, cy - arm}, {rx, cy + arm}, sym, th);

    char buf[24]{};
    std::snprintf(buf, sizeof(buf), "%d", *value);
    draw_text_center(dl, dirty ? g_ui.f.semi : g_ui.f.mono, g_ui.m.fs_body, {a.x + bw, a.y}, {b.x - bw, b.y},
                     disabled ? g_ui.pal.disabled_fg : g_ui.pal.text_primary, buf);
    return changed;
}

float badge(const char* label, BadgeKind kind) noexcept {
    const ImVec2 a = snap(ImGui::GetCursorScreenPos());
    const float h = g_ui.m.px(24.0f);
    const char* end = visible_end(label);
    const float w = std::ceil(measure_text(g_ui.f.semi, g_ui.m.fs_meta, label, end).x + g_ui.m.px(16.0f));
    const ImVec2 b{a.x + w, a.y + h};
    ImU32 bg = g_ui.pal.bg_well, fg = g_ui.pal.text_muted, bd = 0;
    switch (kind) {
        case BadgeKind::Focus:   bg = g_ui.pal.focus_soft; fg = g_ui.pal.focus_text; break;
        case BadgeKind::Warn:    bg = g_ui.pal.warn_bg;    fg = g_ui.pal.warn; break;
        case BadgeKind::Error:   bg = g_ui.pal.err_bg;     fg = g_ui.pal.err; break;
        case BadgeKind::Muted:   bg = g_ui.pal.bg_well;    fg = g_ui.pal.text_muted; break;
        case BadgeKind::Outline: bg = 0;                   fg = g_ui.pal.text_secondary; bd = g_ui.pal.border_strong; break;
    }
    ImDrawList* dl = ImGui::GetWindowDrawList();
    const float r = g_ui.m.px(6.0f);
    if ((bg >> 24) != 0) dl->AddRectFilled(a, b, bg, r);
    if ((bd >> 24) != 0) dl->AddRect(a, b, bd, r, 0, 1.0f);
    draw_text_center(dl, g_ui.f.semi, g_ui.m.fs_meta, a, b, fg, label);
    ImGui::Dummy({w, h});
    return w;
}

static void draw_rank_emblem(ImDrawList* dl, ImVec2 a, float sz, char rank) noexcept {
    const ImVec2 b{a.x + sz, a.y + sz};
    const bool is_s = (rank == 'S');
    const bool is_a = (rank == 'A');
    const ImU32 fg = is_s ? g_ui.pal.rank_s : (is_a ? g_ui.pal.rank_a : (g_ui.pal.dark ? rgb(0x78B2E8) : rgb(0x3D75AD)));
    const ImU32 echo = is_s ? g_ui.pal.rank_s_bg : (is_a ? g_ui.pal.rank_a_bg : (g_ui.pal.dark ? rgb(0x78B2E8, 82) : rgb(0x3D75AD, 56)));
    char txt[2] = {rank, 0};
    ImFont* emblem_font = g_ui.f.rank ? g_ui.f.rank : (g_ui.f.display ? g_ui.f.display : g_ui.f.semi);
    const float fsz = std::max(16.0f, (sz / g_ui.m.dpi_scale) * 0.88f);
    const float dx = std::max(1.4f, sz * 0.062f);
    const float dy = std::max(1.2f, sz * 0.055f);
    draw_text_center(dl, emblem_font, fsz, {a.x + dx, a.y + dy}, {b.x + dx, b.y + dy}, echo, txt);
    draw_text_center(dl, emblem_font, fsz, a, b, fg, txt);
}

void rank_badge(char rank, float logical_sz) noexcept {
    const ImVec2 a = snap(ImGui::GetCursorScreenPos());
    const float sz = g_ui.m.px(logical_sz);
    draw_rank_emblem(ImGui::GetWindowDrawList(), a, sz, rank);
    ImGui::Dummy({sz, sz});
}

bool combo_trigger(const char* id, const char* preview_text, float width_px, float logical_h,
                   bool disabled, const char* disabled_reason) noexcept {
    const ImVec2 a = snap(ImGui::GetCursorScreenPos());
    const float h = g_ui.m.px(logical_h);
    const ImVec2 b{a.x + width_px, a.y + h};
    const ImGuiID gid = ImGui::GetID(id);
    bool clicked = false;
    ImGui::PushID(gid);
    if (!disabled) {
        clicked = ImGui::InvisibleButton("##combo", {width_px, h});
    } else {
        ImGui::Dummy({width_px, h});
    }
    const bool hovered = !disabled && ImGui::IsItemHovered();
    ImGui::PopID();

    const float ht = g_ui.pool.damp(g_ui.motion, gid ^ 0x19u, hovered ? 1.0f : 0.0f, 28.0f);
    const float r = g_ui.m.px(g_ui.m.r_control);
    ImDrawList* dl = ImGui::GetWindowDrawList();
    dl->AddRectFilled(a, b, disabled ? g_ui.pal.disabled_bg : lerp_col(g_ui.pal.bg_card, g_ui.pal.bg_hover, ht), r);
    dl->AddRect(a, b, disabled ? g_ui.pal.disabled_bd : g_ui.pal.border_strong, r, 0, 1.0f);

    const char* raw = preview_text ? preview_text : "";
    const char* end = visible_end(raw);
    char vis[256]{};
    copy_slice(vis, sizeof(vis), raw, static_cast<size_t>(end - raw));

    const float text_x = a.x + g_ui.m.px(10.0f);
    const float text_max_w = std::max(8.0f, (b.x - g_ui.m.px(24.0f)) - text_x);
    const ImVec2 ts = measure_text(g_ui.f.body, g_ui.m.fs_body, vis);
    const ElideResult er = draw_text_elided(dl, g_ui.f.body, g_ui.m.fs_body,
                                            {text_x, a.y + (h - ts.y) * 0.5f},
                                            text_max_w,
                                            disabled ? g_ui.pal.disabled_fg : g_ui.pal.text_primary,
                                            vis, ElideMode::End);
    if (disabled && disabled_reason) {
        attach_disabled_tooltip(disabled_reason);
    } else {
        attach_truncated_tooltip(er.truncated, vis);
    }
    draw_chevron_lines(dl, {b.x - g_ui.m.px(12.0f), (a.y + b.y) * 0.5f},
                       g_ui.m.px(3.2f), g_ui.m.dpi_scale,
                       disabled ? g_ui.pal.disabled_fg : g_ui.pal.text_muted, true);
    return clicked;
}

void skill_bar_card(const char* id, const char* skill_name, int* level, int base_level,
                    ImVec2 p0, ImVec2 p1, bool disabled) noexcept {
    if (!level) return;
    const ImVec2 a = snap(p0), b = snap(p1);
    const int lv = std::clamp(*level, 1, 12);
    const bool dirty = (lv != base_level);
    const float r = g_ui.m.px(8.0f);
    ImDrawList* dl = ImGui::GetWindowDrawList();
    dl->AddRectFilled(a, b, disabled ? g_ui.pal.disabled_bg : (dirty ? g_ui.pal.focus_soft : g_ui.pal.bg_card), r);
    dl->AddRect(a, b, disabled ? g_ui.pal.disabled_bd : (dirty ? g_ui.pal.focus_bd : g_ui.pal.border), r, 0, 1.0f);

    const float pad_x = g_ui.m.px(15.0f);
    const float top_y0 = a.y + g_ui.m.px(12.0f);
    const float top_y1 = a.y + g_ui.m.px(42.0f);
    draw_text_vc(dl, g_ui.f.semi, g_ui.m.fs_body + 0.6f, a.x + pad_x, top_y0, top_y1,
                 disabled ? g_ui.pal.disabled_fg : (dirty ? g_ui.pal.focus_text : g_ui.pal.text_primary), skill_name);

    char lv_buf[16]{};
    std::snprintf(lv_buf, sizeof(lv_buf), "Lv.%d", lv);
    const float step_w = g_ui.m.px(56.0f);
    const float step_x = b.x - pad_x - step_w;
    draw_text_right_vc(dl, g_ui.f.mono, g_ui.m.fs_body + 0.4f, step_x - g_ui.m.px(11.0f), top_y0, top_y1,
                       disabled ? g_ui.pal.disabled_fg : (dirty ? g_ui.pal.focus_text : g_ui.pal.text_secondary), lv_buf);

    const float sh = g_ui.m.px(26.0f);
    const ImVec2 sa{step_x, top_y0 + (top_y1 - top_y0 - sh) * 0.5f};
    const ImVec2 sb{sa.x + step_w, sa.y + sh};
    const float bar_x0 = a.x + pad_x;
    const float bar_x1 = b.x - pad_x;
    const float bar_w = std::max(1.0f, bar_x1 - bar_x0);
    const ImGuiID gid = ImGui::GetID(id);
    bool dec_hov = false, inc_hov = false, bar_hov = false, bar_act = false;
    ImGui::PushID(gid);
    if (!disabled) {
        ImGui::SetCursorScreenPos(sa);
        if (ImGui::InvisibleButton("##dec", {step_w * 0.5f, sh}) && *level > 1) *level -= 1;
        dec_hov = ImGui::IsItemHovered();
        ImGui::SetCursorScreenPos({sa.x + step_w * 0.5f, sa.y});
        if (ImGui::InvisibleButton("##inc", {step_w * 0.5f, sh}) && *level < 12) *level += 1;
        inc_hov = ImGui::IsItemHovered();

        const float scrub_y0 = a.y + g_ui.m.px(45.0f);
        const float scrub_h = std::max(g_ui.m.px(18.0f), b.y - scrub_y0);
        ImGui::SetCursorScreenPos({bar_x0, scrub_y0});
        ImGui::InvisibleButton("##scrub", {bar_w, scrub_h});
        bar_hov = ImGui::IsItemHovered();
        bar_act = ImGui::IsItemActive();
        if (bar_hov || bar_act) ImGui::SetMouseCursor(ImGuiMouseCursor_Hand);
        if (bar_act) {
            const float rel = std::clamp((ImGui::GetIO().MousePos.x - bar_x0) / bar_w, 0.0f, 1.0f);
            *level = std::clamp(1 + static_cast<int>(std::lround(rel * 11.0f)), 1, 12);
        }
    }
    ImGui::PopID();

    const float dec_ht = g_ui.pool.damp(g_ui.motion, gid ^ 0x51u, dec_hov ? 1.0f : 0.0f, 28.0f);
    const float inc_ht = g_ui.pool.damp(g_ui.motion, gid ^ 0x52u, inc_hov ? 1.0f : 0.0f, 28.0f);
    const float sr = g_ui.m.px(6.0f);
    dl->AddRectFilled(sa, sb, disabled ? g_ui.pal.disabled_bg : g_ui.pal.bg_card, sr);
    if (!disabled && dec_ht > 0.01f) {
        dl->AddRectFilled(sa, {(sa.x + sb.x) * 0.5f, sb.y}, lerp_col(g_ui.pal.bg_card, g_ui.pal.bg_hover, dec_ht), sr, ImDrawFlags_RoundCornersLeft);
    }
    if (!disabled && inc_ht > 0.01f) {
        dl->AddRectFilled({(sa.x + sb.x) * 0.5f, sa.y}, sb, lerp_col(g_ui.pal.bg_card, g_ui.pal.bg_hover, inc_ht), sr, ImDrawFlags_RoundCornersRight);
    }
    dl->AddRect(sa, sb, disabled ? g_ui.pal.disabled_bd : (dirty ? g_ui.pal.sel_bd : g_ui.pal.border_strong), sr, 0, 1.0f);
    draw_hairline_v(dl, (sa.x + sb.x) * 0.5f, sa.y + 1.0f, sb.y - 1.0f, true);
    const float cy = (sa.y + sb.y) * 0.5f;
    const float arm = g_ui.m.px(3.2f);
    const float th = std::max(1.3f, 1.4f * g_ui.m.dpi_scale);
    const ImU32 sym = disabled ? g_ui.pal.disabled_fg : g_ui.pal.text_primary;
    dl->AddLine({sa.x + step_w * 0.25f - arm, cy}, {sa.x + step_w * 0.25f + arm, cy}, sym, th);
    dl->AddLine({sa.x + step_w * 0.75f - arm, cy}, {sa.x + step_w * 0.75f + arm, cy}, sym, th);
    dl->AddLine({sa.x + step_w * 0.75f, cy - arm}, {sa.x + step_w * 0.75f, cy + arm}, sym, th);

    const float bar_y = b.y - g_ui.m.px(19.0f);
    const float bar_h = std::max(5.0f, g_ui.m.px((bar_hov || bar_act) ? 6.5f : 5.5f));
    const float target_pct = std::clamp(static_cast<float>(*level) / 12.0f, 0.0f, 1.0f);
    const float pct = g_ui.pool.damp(g_ui.motion, gid ^ 0x55u, target_pct, 18.0f, 0.002f);
    dl->AddRectFilled({bar_x0, bar_y}, {bar_x1, bar_y + bar_h}, g_ui.pal.pip_off, bar_h * 0.5f);
    dl->AddRectFilled({bar_x0, bar_y}, {bar_x0 + bar_w * pct, bar_y + bar_h},
                      disabled ? g_ui.pal.disabled_fg : ((dirty || bar_act) ? g_ui.pal.ink : g_ui.pal.skill_fill), bar_h * 0.5f);
}

void dual_proportion_bar(const char* id, float direct_ratio, float width_px, float logical_h,
                         const char* tooltip) noexcept {
    const ImVec2 a = snap(ImGui::GetCursorScreenPos());
    const float h = g_ui.m.px(logical_h);
    const ImVec2 b{a.x + width_px, a.y + h};
    const float r = h * 0.5f;
    const float gap = g_ui.m.px(2.0f);
    const ImGuiID gid = ImGui::GetID(id);
    const float target = std::clamp(direct_ratio, 0.0f, 1.0f);
    const float ratio = g_ui.pool.damp(g_ui.motion, gid ^ 0x66u, target, 18.0f, 0.002f);

    const float hit_pad = (tooltip && tooltip[0] != '\0') ? g_ui.m.px(3.0f) : 0.0f;
    ImGui::SetCursorScreenPos({a.x, a.y - hit_pad});
    ImGui::Dummy({width_px, h + hit_pad * 2.0f});
    const bool hovered = (tooltip && tooltip[0] != '\0') && ImGui::IsItemHovered(ImGuiHoveredFlags_AllowWhenDisabled);
    ImGui::SetCursorScreenPos({a.x, a.y});
    ImGui::Dummy({width_px, h});

    ImDrawList* dl = ImGui::GetWindowDrawList();
    const float draw_grow = hovered ? g_ui.m.px(1.5f) : 0.0f;
    const ImVec2 da{a.x, a.y - draw_grow};
    const ImVec2 db{b.x, b.y + draw_grow};
    const float dr = (db.y - da.y) * 0.5f;
    dl->AddRectFilled(da, db, g_ui.pal.pip_off, dr);
    const float split_x = a.x + std::round(width_px * ratio);
    if (split_x - a.x > 2.0f) {
        dl->AddRectFilled(da, {std::max(a.x + 2.0f, split_x - gap * 0.5f), db.y},
                          g_ui.pal.chart_direct, dr, ImDrawFlags_RoundCornersLeft);
    }
    if (b.x - split_x > 2.0f) {
        dl->AddRectFilled({std::min(b.x - 2.0f, split_x + gap * 0.5f), da.y}, db,
                          g_ui.pal.chart_anomaly, dr, ImDrawFlags_RoundCornersRight);
    }
    if (hovered) {
        dl->AddRect(da, db, g_ui.pal.border_strong, dr, 0, 1.0f);
        ImGui::BeginTooltip();
        ImGui::PushFont(g_ui.f.body, g_ui.m.fs_body);
        ImGui::PushTextWrapPos(g_ui.m.px(420.0f));
        ImGui::TextUnformatted(tooltip);
        ImGui::PopTextWrapPos();
        ImGui::PopFont();
        ImGui::EndTooltip();
    }
}

float table_header(ImDrawList* dl, ImVec2 p0, float width_px, const TableCol* cols, int col_count) noexcept {
    const ImVec2 a = snap(p0);
    const float h = g_ui.m.px(36.0f);
    const ImVec2 b{a.x + width_px, a.y + h};
    float x = a.x;
    for (int i = 0; i < col_count; ++i) {
        const float cw = width_px * cols[i].frac;
        const float pad_l = (i == 0) ? g_ui.m.px(4.0f) : g_ui.m.px(8.0f);
        const float pad_r = (i == col_count - 1) ? g_ui.m.px(4.0f) : g_ui.m.px(8.0f);
        if (cols[i].align_right) {
            draw_text_right_vc(dl, g_ui.f.semi, g_ui.m.fs_body, x + cw - pad_r, a.y, b.y, g_ui.pal.text_secondary, cols[i].title);
        } else {
            draw_text_vc(dl, g_ui.f.semi, g_ui.m.fs_body, x + pad_l, a.y, b.y, g_ui.pal.text_secondary, cols[i].title);
        }
        x += cw;
    }
    draw_hairline_h(dl, a.x, b.x, b.y, false);
    return h;
}

float table_row(ImDrawList* dl, ImVec2 p0, float width_px, float logical_h,
                const TableCol* cols, const char* const* cells, int col_count,
                bool active, bool mono_numeric) noexcept {
    const ImVec2 a = snap(p0);
    const float h = g_ui.m.px(logical_h);
    const ImVec2 b{a.x + width_px, a.y + h};
    if (active) {
        dl->AddRectFilled(a, b, g_ui.pal.sel_bg, g_ui.m.px(4.0f));
        dl->AddRectFilled({a.x + g_ui.m.px(2.0f), a.y + g_ui.m.px(6.0f)},
                          {a.x + g_ui.m.px(5.0f), b.y - g_ui.m.px(6.0f)},
                          g_ui.pal.ink, g_ui.m.px(1.5f));
    }
    const float cell_fsz = (logical_h >= 38.0f) ? (g_ui.m.fs_body + 0.8f) : g_ui.m.fs_body;
    float x = a.x;
    for (int i = 0; i < col_count; ++i) {
        const float cw = width_px * cols[i].frac;
        const float pad_l = (i == 0) ? g_ui.m.px(active ? 11.0f : 4.0f) : g_ui.m.px(8.0f);
        const float pad_r = (i == col_count - 1) ? g_ui.m.px(4.0f) : g_ui.m.px(8.0f);
        ImFont* f = (cols[i].align_right && mono_numeric) ? g_ui.f.mono : (active && i == 0 ? g_ui.f.semi : g_ui.f.body);
        const ImU32 col = (i == 0 || active) ? g_ui.pal.text_primary : g_ui.pal.text_secondary;
        if (cols[i].align_right) {
            draw_text_right_vc(dl, f, cell_fsz, x + cw - pad_r, a.y, b.y, col, cells[i]);
        } else {
            draw_text_vc(dl, f, cell_fsz, x + pad_l, a.y, b.y, col, cells[i]);
        }
        x += cw;
    }
    draw_hairline_h(dl, a.x, b.x, b.y, true);
    return h;
}

bool sidebar_item(const char* label, bool active, bool is_child, int expand_state,
                  bool has_ok_dot, float width_px, float row_h_px, bool is_last_child,
                  const char* tag) noexcept {
    const float indent = is_child ? g_ui.m.px(17.0f) : 0.0f;
    const ImVec2 base = snap(ImGui::GetCursorScreenPos());
    const ImVec2 a{std::floor(base.x + indent), base.y};
    const ImVec2 b{std::floor(base.x + width_px), base.y + row_h_px};
    const ImGuiID gid = ImGui::GetID(label);
    if (is_child) ImGui::SetCursorScreenPos(a);
    const bool clicked = ImGui::InvisibleButton(label, {std::max(1.0f, b.x - a.x), row_h_px});
    const bool hovered = ImGui::IsItemHovered();
    ImDrawList* dl = ImGui::GetWindowDrawList();
    const float r = g_ui.m.px(7.0f);

    if (is_child) {
        const float branch_x = std::floor(base.x + g_ui.m.px(11.0f)) + 0.5f;
        const float mid_y = std::floor((a.y + b.y) * 0.5f) + 0.5f;
        const float y_end = is_last_child ? mid_y : (b.y + g_ui.m.px(3.0f));
        dl->AddLine({branch_x, a.y - g_ui.m.px(3.0f)}, {branch_x, y_end}, g_ui.pal.tree_line, 1.0f);
        dl->AddLine({branch_x, mid_y}, {a.x - 1.0f, mid_y}, g_ui.pal.tree_line, 1.0f);
    }

    const float ht = g_ui.pool.damp(g_ui.motion, gid ^ 0x77u, hovered && !active ? 1.0f : 0.0f, 28.0f);
    if (active) {
        dl->AddRectFilled({a.x, a.y + 1.0f}, {b.x, b.y + 1.0f}, g_ui.pal.shadow_lift, r);
        dl->AddRectFilled(a, b, g_ui.pal.bg_card, r);
        dl->AddRect(a, b, g_ui.pal.border, r, 0, 1.0f);
        const float bar_y = g_ui.pool.damp(g_ui.motion, ImGui::GetID("##nav_indicator_y"), a.y, 22.0f, 0.25f);
        dl->AddRectFilled({a.x + g_ui.m.px(3.0f), std::round(bar_y) + g_ui.m.px(7.0f)},
                          {a.x + g_ui.m.px(6.0f), std::round(bar_y) + row_h_px - g_ui.m.px(7.0f)},
                          g_ui.pal.ink, g_ui.m.px(1.5f));
    } else if (ht > 0.01f) {
        const ImU32 hov = lerp_col(g_ui.pal.bg_sidebar, g_ui.pal.bg_hover, ht);
        dl->AddRectFilled(a, b, hov, r);
    }

    const float text_x = a.x + g_ui.m.px(active ? 14.0f : 12.0f);
    const float item_fsz = is_child ? (g_ui.m.fs_body - 0.3f) : (g_ui.m.fs_body + 1.0f);
    ImFont* item_font = active ? g_ui.f.semi : g_ui.f.body;
    draw_text_vc(dl, item_font, item_fsz,
                 text_x, a.y, b.y, active ? g_ui.pal.text_primary : g_ui.pal.text_secondary, label);

    if (tag && tag[0] != '\0') {
        const char* lbl_end = visible_end(label);
        const float lbl_w = measure_text(item_font, item_fsz, label, lbl_end).x;
        const float tag_fsz = 11.2f;
        const ImVec2 tag_ts = measure_text(g_ui.f.semi, tag_fsz, tag);
        const float max_x = b.x - g_ui.m.px(8.0f) - tag_ts.x;
        const float tag_x = std::floor(std::min(text_x + lbl_w + g_ui.m.px(4.5f), max_x));
        if (tag_x >= text_x + lbl_w + g_ui.m.px(2.5f)) {
            const float lbl_h = measure_text(item_font, item_fsz, label, lbl_end).y;
            const float lbl_top = a.y + (row_h_px - lbl_h) * 0.5f;
            const float tag_y = std::floor(lbl_top + lbl_h - tag_ts.y - g_ui.m.px(0.5f));
            draw_text(dl, g_ui.f.semi, tag_fsz, {tag_x, tag_y},
                      active ? g_ui.pal.text_secondary : g_ui.pal.text_muted, tag);
        }
    }

    if (expand_state != 0) {
        draw_chevron_lines(dl, {b.x - g_ui.m.px(13.0f), (a.y + b.y) * 0.5f},
                           g_ui.m.px(3.6f), g_ui.m.dpi_scale,
                           active ? g_ui.pal.text_primary : g_ui.pal.text_muted,
                           expand_state > 0);
    } else if (has_ok_dot) {
        dl->AddCircleFilled({b.x - g_ui.m.px(12.0f), (a.y + b.y) * 0.5f},
                            g_ui.m.px(4.0f), g_ui.pal.ok_dot, 14);
    }
    ImGui::SetCursorScreenPos(base);
    ImGui::Dummy({width_px, row_h_px});
    return clicked;
}

bool begin_sticky_footer(const char* id, float logical_h) noexcept {
    const float h = g_ui.m.px(logical_h);
    const ImVec2 win_pos = ImGui::GetWindowPos();
    const ImVec2 win_sz = ImGui::GetWindowSize();
    const float footer_y = win_pos.y + win_sz.y - h;
    ImGui::SetCursorScreenPos({win_pos.x, footer_y});
    draw_hairline_h(ImGui::GetWindowDrawList(), win_pos.x, win_pos.x + win_sz.x, footer_y, false);
    ImGui::PushStyleColor(ImGuiCol_ChildBg, g_ui.pal.bg_canvas);
    ImGui::PushStyleVar(ImGuiStyleVar_WindowPadding, ImVec2(g_ui.m.px(20.0f), g_ui.m.px(11.0f)));
    const bool visible = ImGui::BeginChild(id, {win_sz.x, h},
        ImGuiChildFlags_AlwaysUseWindowPadding,
        ImGuiWindowFlags_NoScrollbar | ImGuiWindowFlags_NoScrollWithMouse);
    ImGui::PopStyleVar();
    ImGui::PopStyleColor();
    ImGui::PushTextWrapPos(0.0f);
    return visible;
}

void end_sticky_footer() noexcept {
    ImGui::PopTextWrapPos();
    ImGui::EndChild();
}

void stat_pill(const char* label, const char* roll_tag, const char* value,
               bool highlighted, float width_px, float logical_h) noexcept {
    const ImVec2 a = snap(ImGui::GetCursorScreenPos());
    const float w = std::max(1.0f, width_px);
    const float h = g_ui.m.px(logical_h);
    const ImVec2 b{a.x + w, a.y + h};
    const float r = g_ui.m.px(7.0f);
    ImDrawList* dl = ImGui::GetWindowDrawList();
    const ImU32 bg = highlighted
                         ? (g_ui.pal.dark ? rgb(0x2E3834) : g_ui.pal.bg_card)
                         : (g_ui.pal.dark ? rgb(0x28312D) : g_ui.pal.bg_card);
    const ImU32 bd = highlighted ? g_ui.pal.border_strong : g_ui.pal.border;
    dl->AddRectFilled({a.x, a.y + 1.0f}, {b.x, b.y + 1.0f}, g_ui.pal.shadow_lift, r);
    dl->AddRectFilled(a, b, bg, r);
    dl->AddRect(a, b, bd, r, 0, 1.0f);

    const float pad_x = g_ui.m.px(12.0f);
    const char* val_txt = value ? value : "";
    const float val_w = measure_text(highlighted ? g_ui.f.semi : g_ui.f.mono, g_ui.m.fs_body, val_txt).x;
    const float val_x_right = b.x - pad_x;
    if (val_txt[0] != '\0') {
        draw_text_right_vc(dl, highlighted ? g_ui.f.semi : g_ui.f.mono, g_ui.m.fs_body, val_x_right, a.y, b.y,
                           g_ui.pal.text_primary, val_txt);
    }

    const bool has_roll = (roll_tag && roll_tag[0] != '\0');
    const float roll_w = has_roll ? (measure_text(g_ui.f.mono, g_ui.m.fs_micro, roll_tag).x + g_ui.m.px(11.0f)) : 0.0f;
    const float left_budget = std::max(24.0f, (val_x_right - val_w - g_ui.m.px(10.0f)) - (a.x + pad_x) - (has_roll ? roll_w + g_ui.m.px(6.0f) : 0.0f));
    const char* lbl_txt = label ? label : "";
    ImFont* lbl_font = highlighted ? g_ui.f.semi : g_ui.f.body;
    const ImU32 lbl_col = g_ui.pal.text_primary;
    const ImVec2 lts = measure_text(lbl_font, g_ui.m.fs_body, lbl_txt);
    const ElideResult er = draw_text_elided(dl, lbl_font, g_ui.m.fs_body,
                                            {a.x + pad_x, a.y + (h - lts.y) * 0.5f},
                                            left_budget, lbl_col, lbl_txt, ElideMode::End);
    if (has_roll) {
        const float rx = a.x + pad_x + er.drawn_width + g_ui.m.px(7.0f);
        const float rh = g_ui.m.px(19.0f);
        const ImVec2 ra{std::floor(rx), std::floor(a.y + (h - rh) * 0.5f)};
        const ImVec2 rb{ra.x + roll_w, ra.y + rh};
        const ImU32 roll_bg = g_ui.pal.dark ? rgb(0x362C1E) : rgb(0xF7EFE2);
        const ImU32 roll_fg = g_ui.pal.dark ? rgb(0xE8C27A) : rgb(0x9A5B13);
        dl->AddRectFilled(ra, rb, roll_bg, g_ui.m.px(5.0f));
        draw_text_center(dl, g_ui.f.mono, g_ui.m.fs_micro, ra, rb, roll_fg, roll_tag);
    }
    ImGui::Dummy({w, h});
}

} // namespace pyrois::ui

// Thin C ABI exports matching src/gui/native.h.
extern "C" {

bool pyrois_gui_v9_button(const char* id, const char* label, int kind,
                          float min_logical_w, float logical_h, const char* disabled_reason) {
    return pyrois::ui::button(id, label, static_cast<pyrois::ui::ButtonKind>(kind),
                              min_logical_w, logical_h, disabled_reason);
}

bool pyrois_gui_v9_segmented(const char* id, const char* const* labels, int count, int* active_idx,
                             float logical_h, float fixed_width_px, bool disabled, const char* disabled_reason) {
    return pyrois::ui::segmented_control(id, labels, count, active_idx, logical_h, fixed_width_px, disabled, disabled_reason);
}

bool pyrois_gui_v9_toggle(const char* id, const char* label, bool* value,
                          bool disabled, const char* disabled_reason) {
    return pyrois::ui::toggle_switch(id, label, value, disabled, disabled_reason);
}

bool pyrois_gui_v9_direct_select(const char* id, const char* const* labels, int count, int* active_idx,
                                 bool dirty, float logical_h) {
    return pyrois::ui::direct_select_bar(id, labels, count, active_idx, dirty, logical_h);
}

bool pyrois_gui_v9_mindscape_rail(const char* id, int* value, int base_value, float width_px) {
    return pyrois::ui::mindscape_rail(id, value, base_value, width_px);
}

bool pyrois_gui_v9_stepper(const char* id, int* value, int min_v, int max_v, int base_v,
                           int step_fast, float width_px, bool disabled, const char* disabled_reason) {
    return pyrois::ui::number_stepper(id, value, min_v, max_v, base_v, step_fast, width_px, disabled, disabled_reason);
}

float pyrois_gui_v9_badge(const char* label, int kind) {
    return pyrois::ui::badge(label, static_cast<pyrois::ui::BadgeKind>(kind));
}

void pyrois_gui_v9_rank_badge(char rank, float logical_sz) {
    pyrois::ui::rank_badge(rank, logical_sz);
}

void pyrois_gui_v9_dual_bar(const char* id, float direct_ratio, float width_px, float logical_h) {
    pyrois::ui::dual_proportion_bar(id, direct_ratio, width_px, logical_h, nullptr);
}

void pyrois_gui_v9_dual_bar_tip(const char* id, float direct_ratio, float width_px, float logical_h,
                                const char* tooltip) {
    pyrois::ui::dual_proportion_bar(id, direct_ratio, width_px, logical_h, tooltip);
}

void pyrois_gui_v9_split_legend(const char* left_label, const char* right_label, float row_h_logical) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const auto& f = pyrois::ui::fonts();
    const float h = m.px(row_h_logical);
    const float dot_r = m.px(4.5f);
    const float dot_gap = m.px(8.0f);
    const float mid_gap = m.px(18.0f);
    const float fsz = m.fs_body;
    const ImVec2 p = ImGui::GetCursorScreenPos();
    const float cy = p.y + h * 0.5f;
    ImDrawList* dl = ImGui::GetWindowDrawList();

    float x = p.x;
    const char* l = left_label ? left_label : "";
    const char* r = right_label ? right_label : "";
    dl->AddCircleFilled({x + dot_r, cy}, dot_r, pal.chart_direct, 14);
    x += dot_r * 2.0f + dot_gap;
    pyrois::ui::draw_text_vc(dl, f.semi, fsz, x, p.y, p.y + h, pal.text_primary, l);
    x += pyrois::ui::measure_text(f.semi, fsz, l).x + mid_gap;

    dl->AddCircleFilled({x + dot_r, cy}, dot_r, pal.chart_anomaly, 14);
    x += dot_r * 2.0f + dot_gap;
    pyrois::ui::draw_text_vc(dl, f.semi, fsz, x, p.y, p.y + h, pal.text_primary, r);
    x += pyrois::ui::measure_text(f.semi, fsz, r).x;

    ImGui::Dummy({std::max(1.0f, x - p.x), h});
}

void pyrois_gui_v9_row_rule(float width_px) {
    const float w = (width_px > 0.0f) ? width_px : std::max(1.0f, ImGui::GetContentRegionAvail().x);
    const ImVec2 p = ImGui::GetCursorScreenPos();
    pyrois::ui::draw_hairline_h(ImGui::GetWindowDrawList(), p.x, p.x + w, p.y, true);
    ImGui::Dummy({w, 1.0f});
}

void pyrois_gui_v9_compare_metric(const char* label, const char* pair_text, const char* delta_text,
                                  int delta_tone, const char* tooltip, float width_px) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const auto& f = pyrois::ui::fonts();
    const ImVec2 p = ImGui::GetCursorScreenPos();
    const float h = m.px(68.0f);
    ImDrawList* dl = ImGui::GetWindowDrawList();
    pyrois::ui::draw_text(dl, f.semi, m.fs_meta, p, pal.text_secondary, label ? label : "");
    ImU32 dcol = pal.text_primary;
    switch (static_cast<PyroisStatusTone>(delta_tone)) {
        case PYROIS_STATUS_ACTIVE:  dcol = pal.ok; break;
        case PYROIS_STATUS_PENDING: dcol = pal.warn; break;
        case PYROIS_STATUS_ERROR:   dcol = pal.err; break;
        default:                    dcol = pal.text_primary; break;
    }
    pyrois::ui::draw_text(dl, f.mono, 21.0f, {p.x, p.y + m.px(21.0f)}, dcol, delta_text ? delta_text : "");
    pyrois::ui::draw_text(dl, f.mono, m.fs_meta, {p.x, p.y + m.px(48.0f)}, pal.text_muted, pair_text ? pair_text : "");
    ImGui::Dummy({std::max(1.0f, width_px), h});
    if (tooltip && tooltip[0] != '\0' && ImGui::IsItemHovered(ImGuiHoveredFlags_AllowWhenDisabled)) {
        ImGui::BeginTooltip();
        ImGui::PushFont(f.body, m.fs_body);
        ImGui::TextUnformatted(tooltip);
        ImGui::PopFont();
        ImGui::EndTooltip();
    }
}

bool pyrois_gui_v9_elided_text(const char* text, float max_w, int mode,
                               const char* short_form, const char* pin_suffix) {
    ImDrawList* dl = ImGui::GetWindowDrawList();
    const ImVec2 pos = ImGui::GetCursorScreenPos();
    const auto& f = pyrois::ui::fonts();
    const auto& p = pyrois::ui::palette();
    const auto& m = pyrois::ui::metrics();
    const ImVec2 ts = pyrois::ui::measure_text(f.body, m.fs_body, text ? text : "");
    const auto res = pyrois::ui::draw_text_elided(dl, f.body, m.fs_body, pos, max_w, p.text_primary,
                                                  text, static_cast<pyrois::ui::ElideMode>(mode),
                                                  short_form, pin_suffix, p.bg_card);
    ImGui::Dummy({res.drawn_width, ts.y});
    pyrois::ui::attach_truncated_tooltip(res.truncated, text);
    return res.truncated;
}

void pyrois_gui_v9_disabled_hint(const char* reason) {
    pyrois::ui::attach_disabled_tooltip(reason);
}

float pyrois_gui_v9_readable_width(float available_width, float max_logical_width) {
    return pyrois::ui::readable_content_width(available_width, max_logical_width);
}

static bool begin_topbar_impl(const char* id, const char* title, const char* tag, const char* tag_hint) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const auto& f = pyrois::ui::fonts();
    const float h = m.px(52.0f);
    ImGui::PushStyleColor(ImGuiCol_ChildBg, pal.bg_canvas);
    ImGui::PushStyleVar(ImGuiStyleVar_ChildRounding, 0.0f);
    ImGui::PushStyleVar(ImGuiStyleVar_WindowPadding, ImVec2(m.px(22.0f), 0.0f));
    const bool visible = ImGui::BeginChild(id, {0.0f, h}, ImGuiChildFlags_AlwaysUseWindowPadding,
        ImGuiWindowFlags_NoScrollbar | ImGuiWindowFlags_NoScrollWithMouse);
    ImGui::PopStyleVar(2);
    ImGui::PopStyleColor();
    ImGui::PushTextWrapPos(0.0f);
    if (visible) {
        const ImVec2 win_pos = ImGui::GetWindowPos();
        const ImVec2 win_sz = ImGui::GetWindowSize();
        ImDrawList* dl = ImGui::GetWindowDrawList();
        pyrois::ui::draw_hairline_h(dl, win_pos.x, win_pos.x + win_sz.x, win_pos.y + h - 1.0f, false);
        const float tx = win_pos.x + m.px(22.0f);
        const char* t = title ? title : "";
        ImFont* title_font = f.display ? f.display : f.semi;
        const ImVec2 title_ts = pyrois::ui::measure_text(title_font, m.fs_page, t);
        const float title_y = win_pos.y + (h - title_ts.y) * 0.5f;
        pyrois::ui::draw_text(dl, title_font, m.fs_page, {tx, title_y}, pal.text_primary, t);
        const float row_y = win_pos.y + (h - m.px(32.0f)) * 0.5f;
        if (tag && tag[0] != '\0') {
            const float tag_fsz = 12.8f;
            const ImVec2 tag_ts = pyrois::ui::measure_text(f.semi, tag_fsz, tag);
            const float tag_x = std::floor(tx + title_ts.x + m.px(5.0f));
            const float tag_y = std::floor(title_y + title_ts.y - tag_ts.y - m.px(2.5f));
            pyrois::ui::draw_text(dl, f.semi, tag_fsz, {tag_x, tag_y}, pal.text_muted, tag);
            ImGui::SetCursorScreenPos({tx, row_y});
            ImGui::Dummy({title_ts.x + m.px(5.0f), m.px(32.0f)});
            ImGui::SameLine(0.0f, 0.0f);
            ImGui::Dummy({tag_ts.x + m.px(4.0f), m.px(32.0f)});
            if (tag_hint && tag_hint[0] != '\0') {
                pyrois::ui::attach_disabled_tooltip(tag_hint);
            }
            ImGui::SameLine(0.0f, m.px(12.0f));
        } else {
            ImGui::SetCursorScreenPos({tx, row_y});
            ImGui::Dummy({title_ts.x + m.px(18.0f), m.px(32.0f)});
            ImGui::SameLine(0.0f, 0.0f);
        }
    }
    return visible;
}

bool pyrois_gui_v9_begin_topbar(const char* id, const char* title) {
    return begin_topbar_impl(id, title, nullptr, nullptr);
}

bool pyrois_gui_v9_begin_topbar_tagged(const char* id, const char* title, const char* tag, const char* tag_hint) {
    return begin_topbar_impl(id, title, tag, tag_hint);
}

void pyrois_gui_v9_end_topbar() {
    ImGui::PopTextWrapPos();
    ImGui::EndChild();
}

bool pyrois_gui_v9_begin_body(const char* id, float reserve_footer_logical_h, bool scrollable) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const float h = (reserve_footer_logical_h > 0.0f) ? -m.px(reserve_footer_logical_h) : 0.0f;
    ImGui::PushStyleColor(ImGuiCol_ChildBg, pal.bg_canvas);
    ImGui::PushStyleVar(ImGuiStyleVar_ChildRounding, 0.0f);
    ImGui::PushStyleVar(ImGuiStyleVar_WindowPadding, ImVec2(m.px(22.0f), m.px(16.0f)));
    const ImGuiWindowFlags flags = scrollable ? 0 : (ImGuiWindowFlags_NoScrollbar | ImGuiWindowFlags_NoScrollWithMouse);
    const bool visible = ImGui::BeginChild(id, {0.0f, h}, ImGuiChildFlags_AlwaysUseWindowPadding, flags);
    ImGui::PopStyleVar(2);
    ImGui::PopStyleColor();
    ImGui::PushTextWrapPos(0.0f);
    return visible;
}

void pyrois_gui_v9_end_body() {
    ImGui::PopTextWrapPos();
    ImGui::EndChild();
}

bool pyrois_gui_v9_begin_sticky_footer(const char* id, float logical_h) {
    return pyrois::ui::begin_sticky_footer(id, logical_h);
}

void pyrois_gui_v9_end_sticky_footer() {
    pyrois::ui::end_sticky_footer();
}

bool pyrois_gui_v9_begin_soft_well(const char* id, float pad_x_logical, float pad_y_logical, float height_px) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    ImGuiChildFlags cflags = ImGuiChildFlags_AlwaysUseWindowPadding;
    float h = height_px;
    if (height_px == 0.0f) {
        cflags |= ImGuiChildFlags_AutoResizeY;
    }
    ImGui::PushStyleColor(ImGuiCol_ChildBg, pal.bg_well);
    ImGui::PushStyleVar(ImGuiStyleVar_ChildRounding, m.px(m.r_panel));
    ImGui::PushStyleVar(ImGuiStyleVar_WindowPadding, ImVec2(m.px(pad_x_logical), m.px(pad_y_logical)));
    const bool visible = ImGui::BeginChild(id, {0.0f, h}, cflags,
        height_px == 0.0f ? (ImGuiWindowFlags_NoScrollbar | ImGuiWindowFlags_NoScrollWithMouse) : 0);
    ImGui::PopStyleVar(2);
    ImGui::PopStyleColor();
    ImGui::PushTextWrapPos(0.0f);
    return visible;
}

void pyrois_gui_v9_end_soft_well() {
    ImGui::PopTextWrapPos();
    ImGui::EndChild();
}

bool pyrois_gui_v9_begin_alert_well(const char* id, int badge_kind) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const bool is_err = (static_cast<pyrois::ui::BadgeKind>(badge_kind) == pyrois::ui::BadgeKind::Error);
    ImGui::PushStyleColor(ImGuiCol_ChildBg, is_err ? pal.err_bg : pal.warn_bg);
    ImGui::PushStyleColor(ImGuiCol_Border, is_err ? pal.err_bd : pal.warn_bd);
    ImGui::PushStyleVar(ImGuiStyleVar_ChildRounding, m.px(m.r_panel));
    ImGui::PushStyleVar(ImGuiStyleVar_ChildBorderSize, 1.0f);
    ImGui::PushStyleVar(ImGuiStyleVar_WindowPadding, ImVec2(m.px(14.0f), m.px(11.0f)));
    const bool visible = ImGui::BeginChild(id, {0.0f, 0.0f},
        ImGuiChildFlags_AutoResizeY | ImGuiChildFlags_AlwaysUseWindowPadding | ImGuiChildFlags_Borders | ImGuiChildFlags_NavFlattened,
        ImGuiWindowFlags_NoScrollbar | ImGuiWindowFlags_NoScrollWithMouse);
    ImGui::PopStyleVar(3);
    ImGui::PopStyleColor(2);
    ImGui::PushTextWrapPos(0.0f);
    return visible;
}

void pyrois_gui_v9_end_alert_well() {
    ImGui::PopTextWrapPos();
    ImGui::EndChild();
}

void pyrois_gui_v9_hairline(bool subtle) {
    const auto& m = pyrois::ui::metrics();
    const float gap = m.px(4.0f);
    const float avail = ImGui::GetContentRegionAvail().x;
    ImGui::Dummy({0.0f, gap});
    const ImVec2 p = ImGui::GetCursorScreenPos();
    pyrois::ui::draw_hairline_h(ImGui::GetWindowDrawList(), p.x, p.x + std::max(1.0f, avail), p.y, subtle);
    ImGui::Dummy({0.0f, gap + 1.0f});
}

void pyrois_gui_v9_section_label(const char* text) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const auto& f = pyrois::ui::fonts();
    const char* t = text ? text : "";
    const ImVec2 ts = pyrois::ui::measure_text(f.semi, m.fs_title, t);
    const ImVec2 p = ImGui::GetCursorScreenPos();
    pyrois::ui::draw_text(ImGui::GetWindowDrawList(), f.semi, m.fs_title, p, pal.text_primary, t);
    ImGui::Dummy({ts.x, ts.y + m.px(2.0f)});
}

void pyrois_gui_v9_status_dot_text(const char* label, int tone, bool show_dot) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const auto& f = pyrois::ui::fonts();
    const char* t = label ? label : "";
    ImU32 dot_col = pal.text_muted;
    ImU32 txt_col = pal.text_secondary;
    switch (static_cast<PyroisStatusTone>(tone)) {
        case PYROIS_STATUS_ACTIVE:  dot_col = pal.ok_dot;     txt_col = pal.text_primary; break;
        case PYROIS_STATUS_PENDING: dot_col = pal.warn;       txt_col = pal.warn; break;
        case PYROIS_STATUS_ERROR:   dot_col = pal.err;        txt_col = pal.err; break;
        default:                    dot_col = pal.text_muted; txt_col = pal.text_secondary; break;
    }
    const ImVec2 p = ImGui::GetCursorScreenPos();
    const float h = m.px(26.0f);
    const float dot_space = show_dot ? m.px(15.0f) : 0.0f;
    ImDrawList* dl = ImGui::GetWindowDrawList();
    if (show_dot) {
        dl->AddCircleFilled({p.x + m.px(4.0f), p.y + h * 0.5f}, m.px(4.0f), dot_col, 14);
    }
    pyrois::ui::draw_text_vc(dl, f.body, m.fs_body, p.x + dot_space, p.y, p.y + h, txt_col, t);
    const float tw = pyrois::ui::measure_text(f.body, m.fs_body, t).x;
    ImGui::Dummy({dot_space + tw, h});
}

void pyrois_gui_v9_step_header(int step_number, const char* title, bool active, bool completed) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const auto& f = pyrois::ui::fonts();
    const ImVec2 p = ImGui::GetCursorScreenPos();
    const float d = m.px(26.0f);
    const float h = m.px(28.0f);
    const float r = d * 0.5f;
    const ImVec2 c{p.x + r, p.y + h * 0.5f};
    ImDrawList* dl = ImGui::GetWindowDrawList();
    const ImU32 bg = active ? pal.ink : (completed ? pal.sel_bg : pal.bg_well);
    const ImU32 fg = active ? pal.ink_fg : (completed ? pal.sel_fg : pal.text_muted);
    dl->AddCircleFilled(c, r, bg, 20);
    char num[12]{};
    std::snprintf(num, sizeof(num), "%d", step_number);
    pyrois::ui::draw_text_center(dl, f.mono, m.fs_meta, {c.x - r, c.y - r}, {c.x + r, c.y + r}, fg, num);
    const char* t = title ? title : "";
    const float tx = p.x + d + m.px(10.0f);
    pyrois::ui::draw_text_vc(dl, f.semi, m.fs_title, tx, p.y, p.y + h,
                             (active || completed) ? pal.text_primary : pal.text_secondary, t);
    const float tw = pyrois::ui::measure_text(f.semi, m.fs_title, t).x;
    ImGui::Dummy({d + m.px(10.0f) + tw, h + m.px(2.0f)});
}

void pyrois_gui_v9_table_header(const char* const* titles, const float* fracs, const bool* align_right,
                                int col_count, float width_px) {
    if (!titles || !fracs || !align_right || col_count <= 0) return;
    pyrois::ui::TableCol cols[8]{};
    const int n = std::min(col_count, 8);
    for (int i = 0; i < n; ++i) {
        cols[i] = pyrois::ui::TableCol{titles[i], fracs[i], align_right[i]};
    }
    const ImVec2 p = ImGui::GetCursorScreenPos();
    const float h = pyrois::ui::table_header(ImGui::GetWindowDrawList(), p, width_px, cols, n);
    ImGui::Dummy({width_px, h});
}

bool pyrois_gui_v9_combo_trigger(const char* id, const char* preview_text, float width_px, float logical_h,
                                 bool disabled, const char* disabled_reason) {
    return pyrois::ui::combo_trigger(id, preview_text, width_px, logical_h, disabled, disabled_reason);
}

float pyrois_gui_v9_px(float logical) {
    return pyrois::ui::metrics().px(logical);
}

float pyrois_gui_v9_avail_width() {
    return std::max(0.0f, ImGui::GetContentRegionAvail().x);
}

float pyrois_gui_v9_measure_button_w(const char* label, float min_logical_w, float logical_h) {
    const auto& m = pyrois::ui::metrics();
    const auto& f = pyrois::ui::fonts();
    const float fsz = (logical_h <= 25.0f) ? m.fs_meta : m.fs_body;
    const float pad_x = m.px(logical_h <= 25.0f ? 11.0f : 15.0f);
    const char* t = label ? label : "";
    const char* hash = std::strstr(t, "##");
    const float natural_w = std::ceil(pyrois::ui::measure_text(f.semi, fsz, t, hash).x + pad_x * 2.0f);
    return std::max(natural_w, min_logical_w > 0.0f ? m.px(min_logical_w) : 0.0f);
}

float pyrois_gui_v9_measure_toggle_w(const char* label) {
    const auto& m = pyrois::ui::metrics();
    const auto& f = pyrois::ui::fonts();
    const float sw = m.px(38.0f);
    const char* t = label ? label : "";
    const char* hash = std::strstr(t, "##");
    const bool has_label = hash ? (hash > t) : (t[0] != '\0');
    const float lw = has_label ? (m.px(9.0f) + pyrois::ui::measure_text(f.body, m.fs_body, t, hash).x) : 0.0f;
    return sw + lw;
}

void pyrois_gui_v9_align_right_px(float item_width_px, float row_h_logical) {
    const auto& m = pyrois::ui::metrics();
    const float right_x = ImGui::GetWindowPos().x + ImGui::GetWindowContentRegionMax().x;
    const float target_x = std::max(ImGui::GetCursorScreenPos().x, right_x - item_width_px);
    float target_y = ImGui::GetCursorScreenPos().y;
    if (row_h_logical > 0.0f) {
        const ImVec2 wp = ImGui::GetWindowPos();
        target_y = wp.y + (ImGui::GetWindowSize().y - m.px(row_h_logical)) * 0.5f;
    }
    ImGui::SetCursorScreenPos({std::floor(target_x), std::floor(target_y)});
}

void pyrois_gui_v9_set_cursor_x_rel(float offset_px) {
    ImGui::SetCursorPosX(ImGui::GetWindowContentRegionMin().x + offset_px);
}

void pyrois_gui_v9_vgap(float logical_px) {
    ImGui::Dummy({0.0f, pyrois::ui::metrics().px(logical_px)});
}

void pyrois_gui_v9_same_line_gap(float logical_px) {
    ImGui::SameLine(0.0f, pyrois::ui::metrics().px(logical_px));
}

void pyrois_gui_v9_muted_text(const char* text) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const auto& f = pyrois::ui::fonts();
    // PushFont expects an unscaled logical size; Dear ImGui multiplies by FontScaleDpi.
    ImGui::PushFont(f.body, 13.4f);
    ImGui::PushStyleColor(ImGuiCol_Text, pal.text_muted);
    ImGui::TextUnformatted(text ? text : "");
    ImGui::PopStyleColor();
    ImGui::PopFont();
}

void pyrois_gui_v9_align_right_in_px(float max_width_px, float item_width_px) {
    const float wp_x = ImGui::GetWindowPos().x;
    const float left_x = wp_x + ImGui::GetWindowContentRegionMin().x;
    const float right_x = std::min(wp_x + ImGui::GetWindowContentRegionMax().x, left_x + max_width_px);
    const float target_x = std::max(ImGui::GetCursorScreenPos().x, right_x - item_width_px);
    ImGui::SetCursorScreenPos({std::floor(target_x), std::floor(ImGui::GetCursorScreenPos().y)});
}

void pyrois_gui_v9_hero_metric(const char* label, const char* value, const char* tooltip, float width_px) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const auto& f = pyrois::ui::fonts();
    const ImVec2 p = ImGui::GetCursorScreenPos();
    const float h = m.px(58.0f);
    ImDrawList* dl = ImGui::GetWindowDrawList();
    pyrois::ui::draw_text(dl, f.semi, m.fs_meta, p, pal.text_secondary, label ? label : "");
    pyrois::ui::draw_text(dl, f.mono, m.fs_hero, {p.x, p.y + m.px(22.0f)}, pal.text_primary, value ? value : "");
    ImGui::Dummy({std::max(1.0f, width_px), h});
    if (tooltip && tooltip[0] != '\0' && ImGui::IsItemHovered(ImGuiHoveredFlags_AllowWhenDisabled)) {
        ImGui::BeginTooltip();
        ImGui::TextUnformatted(tooltip);
        ImGui::EndTooltip();
    }
}

bool pyrois_gui_v9_table_row(const char* id, float width_px, float logical_h,
                             const float* fracs, const bool* align_right,
                             const char* const* cells, int col_count,
                             bool selected, bool mono_numeric) {
    if (!fracs || !align_right || !cells || col_count <= 0) return false;
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const int n = std::min(col_count, 8);
    pyrois::ui::TableCol cols[8]{};
    for (int i = 0; i < n; ++i) {
        cols[i] = pyrois::ui::TableCol{"", fracs[i], align_right[i]};
    }
    const ImVec2 p0 = ImGui::GetCursorScreenPos();
    const float h = m.px(logical_h);
    const ImGuiID gid = ImGui::GetID(id && id[0] ? id : "##tbl_row");
    const bool clicked = ImGui::InvisibleButton(id && id[0] ? id : "##tbl_row", {std::max(1.0f, width_px), h});
    const bool hovered = ImGui::IsItemHovered();
    const float ht = pyrois::ui::anim_pool().damp(pyrois::ui::motion(), gid ^ 0x61u, (!selected && hovered) ? 1.0f : 0.0f, 28.0f);
    ImDrawList* dl = ImGui::GetWindowDrawList();
    if (!selected && ht > 0.01f) {
        dl->AddRectFilled(p0, {p0.x + width_px, p0.y + h}, pyrois::ui::lerp_col(pal.bg_canvas, pal.bg_hover, ht), m.px(4.0f));
    }
    (void)pyrois::ui::table_row(dl, p0, width_px, logical_h, cols, cells, n, selected, mono_numeric);
    return clicked;
}

bool pyrois_gui_v9_selectable_card(const char* id, const char* title, const char* subtitle,
                                   bool selected, float width_px,
                                   bool disabled, const char* disabled_reason) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const auto& f = pyrois::ui::fonts();
    const bool has_sub = (subtitle && subtitle[0] != '\0');
    const float h = m.px(has_sub ? 64.0f : 44.0f);
    const float w = std::max(1.0f, width_px);
    const ImVec2 a{std::floor(ImGui::GetCursorScreenPos().x), std::floor(ImGui::GetCursorScreenPos().y)};
    const ImVec2 b{a.x + w, a.y + h};
    const ImGuiID gid = ImGui::GetID(id && id[0] ? id : (title ? title : "scard"));
    bool clicked = false;
    ImGui::PushID(gid);
    if (!disabled) {
        clicked = ImGui::InvisibleButton("##scard", {w, h});
    } else {
        ImGui::Dummy({w, h});
    }
    const bool hovered = !disabled && ImGui::IsItemHovered();
    ImGui::PopID();
    if (disabled && disabled_reason) {
        pyrois::ui::attach_disabled_tooltip(disabled_reason);
    }

    const float ht = pyrois::ui::anim_pool().damp(pyrois::ui::motion(), gid ^ 0x88u, (hovered && !selected) ? 1.0f : 0.0f, 28.0f);
    const ImU32 base_card = pal.dark ? pyrois::ui::rgb(0x232B28) : pyrois::ui::rgb(0xFAF9F7);
    const ImU32 fill = disabled ? pal.disabled_bg : (selected ? pal.sel_bg : pyrois::ui::lerp_col(base_card, pal.bg_hover, ht));
    const ImU32 bd = disabled ? pal.disabled_bd : (selected ? pal.sel_bd : pal.border);
    const float r = m.px(8.0f);
    ImDrawList* dl = ImGui::GetWindowDrawList();
    dl->AddRectFilled(a, b, fill, r);
    dl->AddRect(a, b, bd, r, 0, 1.0f);
    const float tx = a.x + m.px(14.0f);
    const float max_tw = std::max(8.0f, w - m.px(28.0f));
    if (has_sub) {
        const ImU32 tc = disabled ? pal.disabled_fg : (selected ? pal.sel_fg : pal.text_primary);
        (void)pyrois::ui::draw_text_elided(dl, f.semi, 16.0f, {tx, a.y + m.px(11.0f)}, max_tw, tc, title ? title : "", pyrois::ui::ElideMode::End);
        (void)pyrois::ui::draw_text_elided(dl, f.body, m.fs_meta, {tx, a.y + m.px(36.0f)}, max_tw, disabled ? pal.disabled_fg : pal.text_secondary, subtitle, pyrois::ui::ElideMode::End);
    } else {
        const ImU32 tc = disabled ? pal.disabled_fg : (selected ? pal.sel_fg : pal.text_primary);
        const ImVec2 ts = pyrois::ui::measure_text(selected ? f.semi : f.body, m.fs_body, title ? title : "");
        (void)pyrois::ui::draw_text_elided(dl, selected ? f.semi : f.body, m.fs_body, {tx, a.y + (h - ts.y) * 0.5f}, max_tw, tc, title ? title : "", pyrois::ui::ElideMode::End);
    }
    return clicked;
}

bool pyrois_gui_v9_begin_split_pane(const char* id, float width_px, bool soft_bg, bool border_right) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const bool compact_pad = soft_bg || border_right;
    ImGui::PushStyleColor(ImGuiCol_ChildBg, soft_bg ? pal.bg_well : pal.bg_canvas);
    ImGui::PushStyleVar(ImGuiStyleVar_ChildRounding, 0.0f);
    ImGui::PushStyleVar(ImGuiStyleVar_WindowPadding, ImVec2(m.px(compact_pad ? 14.0f : 22.0f), m.px(compact_pad ? 14.0f : 18.0f)));
    const bool visible = ImGui::BeginChild(id, {width_px, 0.0f}, ImGuiChildFlags_AlwaysUseWindowPadding, 0);
    ImGui::PopStyleVar(2);
    ImGui::PopStyleColor();
    ImGui::PushTextWrapPos(0.0f);
    if (visible && border_right) {
        const ImVec2 wp = ImGui::GetWindowPos();
        const ImVec2 ws = ImGui::GetWindowSize();
        ImDrawList* dl = ImGui::GetWindowDrawList();
        // Expand clip rect to full child outer bounds so a vertical scrollbar never hides the divider.
        dl->PushClipRect(wp, {wp.x + ws.x, wp.y + ws.y}, false);
        pyrois::ui::draw_hairline_v(dl, wp.x + ws.x - 1.0f, wp.y, wp.y + ws.y, false);
        dl->PopClipRect();
    }
    return visible;
}

void pyrois_gui_v9_end_split_pane() {
    ImGui::PopTextWrapPos();
    ImGui::EndChild();
}

bool pyrois_gui_v9_begin_combo_popup(const char* id, float width_px, float max_h_logical) {
    const auto& m = pyrois::ui::metrics();
    ImGui::SetNextWindowSizeConstraints({width_px, 0.0f}, {width_px, m.px(max_h_logical)});
    return ImGui::BeginPopup(id);
}

void pyrois_gui_v9_end_combo_popup() {
    ImGui::EndPopup();
}

bool pyrois_gui_v9_skill_bar_card(const char* id, const char* skill_name, int* level, int base_level,
                                  float width_px, bool disabled) {
    const auto& m = pyrois::ui::metrics();
    const ImVec2 a = ImGui::GetCursorScreenPos();
    const float w = std::max(1.0f, width_px);
    const float h = m.px(80.0f);
    const ImVec2 b{a.x + w, a.y + h};
    const int before = level ? *level : 0;
    pyrois::ui::skill_bar_card(id, skill_name, level, base_level, a, b, disabled);
    ImGui::SetCursorScreenPos(a);
    ImGui::Dummy({w, h});
    return level != nullptr && *level != before;
}

bool pyrois_gui_v9_begin_hairline_card(const char* id, bool elevated, float pad_x_logical,
                                       float pad_y_logical, float width_px, float height_px) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    ImGui::PushStyleColor(ImGuiCol_ChildBg, elevated ? pal.bg_elevated : pal.bg_card);
    ImGui::PushStyleColor(ImGuiCol_Border, pal.border);
    ImGui::PushStyleVar(ImGuiStyleVar_ChildRounding, m.px(m.r_panel));
    ImGui::PushStyleVar(ImGuiStyleVar_ChildBorderSize, 1.0f);
    ImGui::PushStyleVar(ImGuiStyleVar_WindowPadding, ImVec2(m.px(pad_x_logical), m.px(pad_y_logical)));
    ImGuiChildFlags flags = ImGuiChildFlags_Borders | ImGuiChildFlags_AlwaysUseWindowPadding;
    if (height_px <= 0.0f) flags |= ImGuiChildFlags_AutoResizeY;
    const bool visible = ImGui::BeginChild(id, {width_px, std::max(0.0f, height_px)}, flags, 0);
    ImGui::PopStyleVar(3);
    ImGui::PopStyleColor(2);
    ImGui::PushTextWrapPos(0.0f);
    return visible;
}

void pyrois_gui_v9_end_hairline_card() {
    ImGui::PopTextWrapPos();
    ImGui::EndChild();
}

void pyrois_gui_v9_disc_pip_bar(const char* id, int used, int max_pips, float width_px) {
    (void)id;
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const int n = std::clamp(max_pips, 1, 16);
    const float w = std::max(1.0f, width_px);
    const float h = m.px(6.0f);
    const float gap = m.px(4.0f);
    const float r = h * 0.5f;
    const float seg_w = std::max(2.0f, (w - gap * static_cast<float>(n - 1)) / static_cast<float>(n));
    const ImVec2 a{std::floor(ImGui::GetCursorScreenPos().x), std::floor(ImGui::GetCursorScreenPos().y)};
    ImDrawList* dl = ImGui::GetWindowDrawList();
    const ImU32 filled_col = (used > max_pips) ? pal.err : pal.ink;
    for (int i = 0; i < n; ++i) {
        const float x0 = a.x + static_cast<float>(i) * (seg_w + gap);
        const float x1 = (i == n - 1) ? (a.x + w) : (x0 + seg_w);
        dl->AddRectFilled({x0, a.y}, {x1, a.y + h}, (i < used) ? filled_col : pal.pip_off, r);
    }
    ImGui::Dummy({w, h});
}

float pyrois_gui_v9_measure_badge_w(const char* label) {
    const auto& m = pyrois::ui::metrics();
    const auto& f = pyrois::ui::fonts();
    const char* t = label ? label : "";
    const char* hash = std::strstr(t, "##");
    return std::ceil(pyrois::ui::measure_text(f.semi, m.fs_meta, t, hash).x + m.px(16.0f));
}

float pyrois_gui_v9_badge_vc(const char* label, int kind, float row_h_logical) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const auto& f = pyrois::ui::fonts();
    const ImVec2 p = ImGui::GetCursorScreenPos();
    const float row_h = m.px(row_h_logical);
    const float bh = m.px(24.0f);
    const char* t = label ? label : "";
    const char* hash = std::strstr(t, "##");
    const float w = std::ceil(pyrois::ui::measure_text(f.semi, m.fs_meta, t, hash).x + m.px(16.0f));
    const ImVec2 a{std::floor(p.x), std::floor(p.y + (row_h - bh) * 0.5f)};
    const ImVec2 b{a.x + w, a.y + bh};
    ImU32 bg = pal.bg_well, fg = pal.text_muted, bd = 0;
    switch (static_cast<pyrois::ui::BadgeKind>(kind)) {
        case pyrois::ui::BadgeKind::Focus:   bg = pal.focus_soft; fg = pal.focus_text; break;
        case pyrois::ui::BadgeKind::Warn:    bg = pal.warn_bg;    fg = pal.warn; break;
        case pyrois::ui::BadgeKind::Error:   bg = pal.err_bg;     fg = pal.err; break;
        case pyrois::ui::BadgeKind::Muted:   bg = pal.bg_well;    fg = pal.text_muted; break;
        case pyrois::ui::BadgeKind::Outline: bg = 0;              fg = pal.text_secondary; bd = pal.border_strong; break;
    }
    ImDrawList* dl = ImGui::GetWindowDrawList();
    const float r = m.px(6.0f);
    if ((bg >> 24) != 0) dl->AddRectFilled(a, b, bg, r);
    if ((bd >> 24) != 0) dl->AddRect(a, b, bd, r, 0, 1.0f);
    pyrois::ui::draw_text_center(dl, f.semi, m.fs_meta, a, b, fg, t);
    ImGui::Dummy({w, row_h});
    return w;
}

void pyrois_gui_v9_muted_text_vc(const char* text, float row_h_logical) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const auto& f = pyrois::ui::fonts();
    const char* t = text ? text : "";
    const float row_h = m.px(row_h_logical);
    const ImVec2 p = ImGui::GetCursorScreenPos();
    const ImVec2 ts = pyrois::ui::measure_text(f.body, m.fs_meta, t);
    pyrois::ui::draw_text_vc(ImGui::GetWindowDrawList(), f.body, m.fs_meta, p.x, p.y, p.y + row_h, pal.text_muted, t);
    ImGui::Dummy({ts.x, row_h});
}

void pyrois_gui_v9_text_vc(const char* text, float row_h_logical, bool semibold) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const auto& f = pyrois::ui::fonts();
    const char* t = text ? text : "";
    ImFont* font = semibold ? f.semi : f.body;
    const float row_h = m.px(row_h_logical);
    const ImVec2 p = ImGui::GetCursorScreenPos();
    const ImVec2 ts = pyrois::ui::measure_text(font, m.fs_body, t);
    pyrois::ui::draw_text_vc(ImGui::GetWindowDrawList(), font, m.fs_body, p.x, p.y, p.y + row_h, pal.text_primary, t);
    ImGui::Dummy({ts.x, row_h});
}

bool pyrois_gui_v9_elided_text_vc(const char* text, float max_w, float row_h_logical, int mode,
                                  const char* short_form, const char* pin_suffix) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const auto& f = pyrois::ui::fonts();
    const char* raw = text ? text : "";
    const char* hash = std::strstr(raw, "##");
    char vis[512]{};
    const size_t vlen = std::min(sizeof(vis) - 1, hash ? static_cast<size_t>(hash - raw) : std::strlen(raw));
    if (vlen > 0) std::memcpy(vis, raw, vlen);
    vis[vlen] = '\0';

    const float row_h = m.px(row_h_logical);
    const ImVec2 p = ImGui::GetCursorScreenPos();
    const ImVec2 ts = pyrois::ui::measure_text(f.body, m.fs_body, vis);
    const auto res = pyrois::ui::draw_text_elided(ImGui::GetWindowDrawList(), f.body, m.fs_body,
                                                  {p.x, p.y + (row_h - ts.y) * 0.5f}, max_w,
                                                  pal.text_primary, vis,
                                                  static_cast<pyrois::ui::ElideMode>(mode),
                                                  short_form, pin_suffix, pal.bg_card);
    ImGui::Dummy({std::max(1.0f, res.drawn_width), row_h});
    pyrois::ui::attach_truncated_tooltip(res.truncated, vis);
    return res.truncated;
}

bool pyrois_gui_v9_inline_input_text(const char* id, const char* hint, char* buffer, size_t capacity,
                                     float width_px, float logical_h, bool disabled) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const float h = m.px(logical_h);
    const float pad_y = std::max(1.0f, (h - ImGui::GetFontSize()) * 0.5f);
    ImGui::BeginDisabled(disabled);
    ImGui::PushStyleVar(ImGuiStyleVar_FramePadding, ImVec2(m.px(10.0f), pad_y));
    ImGui::PushStyleVar(ImGuiStyleVar_FrameRounding, m.px(7.0f));
    ImGui::PushStyleColor(ImGuiCol_FrameBg, disabled ? pal.disabled_bg : pal.bg_card);
    ImGui::PushStyleColor(ImGuiCol_Border, disabled ? pal.disabled_bd : pal.border_strong);
    ImGui::SetNextItemWidth(std::max(m.px(44.0f), width_px));
    const bool changed = ImGui::InputTextWithHint(id, hint ? hint : "", buffer, capacity);
    ImGui::PopStyleColor(2);
    ImGui::PopStyleVar(2);
    ImGui::EndDisabled();
    return changed;
}

bool pyrois_gui_v9_begin_split_host(const char* id, float reserve_footer_logical_h) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const float h = (reserve_footer_logical_h > 0.0f) ? -m.px(reserve_footer_logical_h) : 0.0f;
    ImGui::PushStyleColor(ImGuiCol_ChildBg, pal.bg_canvas);
    ImGui::PushStyleVar(ImGuiStyleVar_ChildRounding, 0.0f);
    ImGui::PushStyleVar(ImGuiStyleVar_WindowPadding, ImVec2(0.0f, 0.0f));
    ImGui::PushStyleVar(ImGuiStyleVar_ItemSpacing, ImVec2(0.0f, 0.0f));
    const bool visible = ImGui::BeginChild(id, {0.0f, h}, ImGuiChildFlags_None,
        ImGuiWindowFlags_NoScrollbar | ImGuiWindowFlags_NoScrollWithMouse);
    ImGui::PopStyleVar(3);
    ImGui::PopStyleColor();
    ImGui::PushTextWrapPos(0.0f);
    return visible;
}

void pyrois_gui_v9_end_split_host() {
    ImGui::PopTextWrapPos();
    ImGui::EndChild();
}

bool pyrois_gui_v9_begin_framed_well(const char* id, float pad_x_logical, float pad_y_logical, float height_px) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    ImGuiChildFlags cflags = ImGuiChildFlags_AlwaysUseWindowPadding | ImGuiChildFlags_Borders;
    float h = height_px;
    if (height_px == 0.0f) {
        cflags |= ImGuiChildFlags_AutoResizeY;
    }
    ImGui::PushStyleColor(ImGuiCol_ChildBg, pal.bg_well);
    ImGui::PushStyleColor(ImGuiCol_Border, pal.border);
    ImGui::PushStyleVar(ImGuiStyleVar_ChildRounding, m.px(m.r_panel));
    ImGui::PushStyleVar(ImGuiStyleVar_ChildBorderSize, 1.0f);
    ImGui::PushStyleVar(ImGuiStyleVar_WindowPadding, ImVec2(m.px(pad_x_logical), m.px(pad_y_logical)));
    const bool visible = ImGui::BeginChild(id, {0.0f, h}, cflags,
        height_px == 0.0f ? (ImGuiWindowFlags_NoScrollbar | ImGuiWindowFlags_NoScrollWithMouse) : 0);
    ImGui::PopStyleVar(3);
    ImGui::PopStyleColor(2);
    ImGui::PushTextWrapPos(0.0f);
    return visible;
}

void pyrois_gui_v9_end_framed_well() {
    ImGui::PopTextWrapPos();
    ImGui::EndChild();
}

void pyrois_gui_v9_stat_pill(const char* label, const char* roll_tag, const char* value,
                             bool highlighted, float width_px, float logical_h) {
    pyrois::ui::stat_pill(label, roll_tag, value, highlighted, width_px, logical_h);
}

void pyrois_gui_v9_title_text(const char* text) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const auto& f = pyrois::ui::fonts();
    const char* t = text ? text : "";
    const ImVec2 ts = pyrois::ui::measure_text(f.semi, m.fs_page, t);
    const ImVec2 p = ImGui::GetCursorScreenPos();
    pyrois::ui::draw_text(ImGui::GetWindowDrawList(), f.semi, m.fs_page, p, pal.text_primary, t);
    ImGui::Dummy({ts.x, ts.y + m.px(2.0f)});
}

void pyrois_gui_v9_italic_subtitle_vc(const char* text, float row_h_logical) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const auto& f = pyrois::ui::fonts();
    const char* t = text ? text : "";
    ImFont* font = f.italic_serif ? f.italic_serif : f.body;
    const float fsz = 16.5f;
    const float h = m.px(row_h_logical);
    const ImVec2 ts = pyrois::ui::measure_text(font, fsz, t);
    const ImVec2 p = ImGui::GetCursorScreenPos();
    // Slight baseline nudge pairs the slender italic serif cleanly with the larger Chinese title.
    const float y = std::floor(p.y + (h - ts.y) * 0.5f + m.px(2.0f));
    pyrois::ui::draw_text(ImGui::GetWindowDrawList(), font, fsz, {std::floor(p.x), y}, pal.text_secondary, t);
    ImGui::Dummy({std::ceil(ts.x) + m.px(2.0f), h});
}

void pyrois_gui_v9_heading_label(const char* text) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const auto& f = pyrois::ui::fonts();
    const char* t = text ? text : "";
    const float fsz = m.fs_body + 0.5f;
    const ImVec2 ts = pyrois::ui::measure_text(f.semi, fsz, t);
    const ImVec2 p = ImGui::GetCursorScreenPos();
    pyrois::ui::draw_text(ImGui::GetWindowDrawList(), f.semi, fsz, p, pal.text_secondary, t);
    ImGui::Dummy({ts.x, ts.y + m.px(2.0f)});
}

bool pyrois_gui_v9_toggle_vc(const char* id, const char* label, bool* value, float row_h_logical,
                             bool disabled, const char* disabled_reason) {
    return pyrois::ui::toggle_switch(id, label, value, disabled, disabled_reason, row_h_logical);
}

void pyrois_gui_v9_status_dot_text_vc(const char* label, int tone, bool show_dot, float row_h_logical) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const auto& f = pyrois::ui::fonts();
    const char* t = label ? label : "";
    ImU32 dot_col = pal.text_muted;
    ImU32 txt_col = pal.text_secondary;
    switch (static_cast<PyroisStatusTone>(tone)) {
        case PYROIS_STATUS_ACTIVE:  dot_col = pal.ok_dot;     txt_col = pal.text_primary; break;
        case PYROIS_STATUS_PENDING: dot_col = pal.warn;       txt_col = pal.warn; break;
        case PYROIS_STATUS_ERROR:   dot_col = pal.err;        txt_col = pal.err; break;
        default:                    dot_col = pal.text_muted; txt_col = pal.text_secondary; break;
    }
    const ImVec2 p = ImGui::GetCursorScreenPos();
    const float h = m.px(row_h_logical);
    const float dot_space = show_dot ? m.px(15.0f) : 0.0f;
    ImDrawList* dl = ImGui::GetWindowDrawList();
    if (show_dot) {
        dl->AddCircleFilled({p.x + m.px(4.0f), p.y + h * 0.5f}, m.px(4.0f), dot_col, 14);
    }
    pyrois::ui::draw_text_vc(dl, f.body, m.fs_body, p.x + dot_space, p.y, p.y + h, txt_col, t);
    const float tw = pyrois::ui::measure_text(f.body, m.fs_body, t).x;
    ImGui::Dummy({dot_space + tw, h});
}

bool pyrois_gui_v9_begin_body_pad(const char* id, float reserve_footer_logical_h,
                                  float pad_x_logical, float pad_y_logical, bool scrollable) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const float h = (reserve_footer_logical_h > 0.0f) ? -m.px(reserve_footer_logical_h) : 0.0f;
    ImGui::PushStyleColor(ImGuiCol_ChildBg, pal.bg_canvas);
    ImGui::PushStyleVar(ImGuiStyleVar_ChildRounding, 0.0f);
    ImGui::PushStyleVar(ImGuiStyleVar_WindowPadding, ImVec2(m.px(pad_x_logical), m.px(pad_y_logical)));
    const ImGuiWindowFlags flags = scrollable ? 0 : (ImGuiWindowFlags_NoScrollbar | ImGuiWindowFlags_NoScrollWithMouse);
    const bool visible = ImGui::BeginChild(id, {0.0f, h}, ImGuiChildFlags_AlwaysUseWindowPadding, flags);
    ImGui::PopStyleVar(2);
    ImGui::PopStyleColor();
    ImGui::PushTextWrapPos(0.0f);
    return visible;
}

void pyrois_gui_v9_micro_label(const char* text) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const auto& f = pyrois::ui::fonts();
    const char* t = text ? text : "";
    const ImVec2 ts = pyrois::ui::measure_text(f.body, m.fs_micro, t);
    const ImVec2 p = ImGui::GetCursorScreenPos();
    pyrois::ui::draw_text(ImGui::GetWindowDrawList(), f.body, m.fs_micro, p, pal.text_muted, t);
    ImGui::Dummy({ts.x, ts.y + m.px(1.0f)});
}

void pyrois_gui_v9_item_header(char rank, const char* title, const char* slot_tag, float width_px) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const auto& f = pyrois::ui::fonts();
    const float w = std::max(1.0f, width_px);
    const bool has_rank = (rank != '\0');
    const float emblem_sz = m.px(36.0f);
    const float h = has_rank ? emblem_sz : m.px(38.0f);
    const ImVec2 a{std::floor(ImGui::GetCursorScreenPos().x), std::floor(ImGui::GetCursorScreenPos().y)};
    ImDrawList* dl = ImGui::GetWindowDrawList();

    const bool has_slot = (slot_tag && slot_tag[0] != '\0');
    const float slot_w = has_slot ? (pyrois::ui::measure_text(f.mono, m.fs_meta, slot_tag).x + m.px(14.0f)) : 0.0f;
    const char* t = title ? title : "";

    if (!has_rank) {
        // Drive Disc header: omit rank emblem, left-align enlarged Georgia Bold / serif title,
        // and place the slot tag pill to the right.
        if (has_slot) {
            const float sh = m.px(25.0f);
            const ImVec2 sa{std::floor(a.x + w - slot_w), std::floor(a.y + (h - sh) * 0.5f)};
            const ImVec2 sb{sa.x + slot_w, sa.y + sh};
            dl->AddRectFilled(sa, sb, pal.bg_card, m.px(6.0f));
            dl->AddRect(sa, sb, pal.border, m.px(6.0f), 0, 1.0f);
            pyrois::ui::draw_text_center(dl, f.mono, m.fs_meta, sa, sb, pal.text_secondary, slot_tag);
        }
        ImFont* title_font = f.serif_display ? f.serif_display : (f.display ? f.display : f.semi);
        const float title_sz = 23.0f;
        const float max_tw = std::max(24.0f, w - (has_slot ? (slot_w + m.px(10.0f)) : 0.0f));
        const ImVec2 ts = pyrois::ui::measure_text(title_font, title_sz, t);
        const float ty = std::floor(a.y + (h - ts.y) * 0.5f);
        const auto er = pyrois::ui::draw_text_elided(dl, title_font, title_sz, {a.x, ty}, max_tw,
                                                     pal.text_primary, t, pyrois::ui::ElideMode::End);
        ImGui::Dummy({w, h});
        pyrois::ui::attach_truncated_tooltip(er.truncated, t);
        return;
    }

    pyrois::ui::draw_rank_emblem(dl, a, emblem_sz, rank);

    if (has_slot) {
        const float sh = m.px(24.0f);
        const ImVec2 sa{std::floor(a.x + w - slot_w), std::floor(a.y + (h - sh) * 0.5f)};
        const ImVec2 sb{sa.x + slot_w, sa.y + sh};
        dl->AddRectFilled(sa, sb, pal.bg_card, m.px(6.0f));
        dl->AddRect(sa, sb, pal.border, m.px(6.0f), 0, 1.0f);
        pyrois::ui::draw_text_center(dl, f.mono, m.fs_meta, sa, sb, pal.text_secondary, slot_tag);
    }

    const float tx = a.x + emblem_sz + m.px(8.0f);
    const float max_tw = std::max(24.0f, (a.x + w - (has_slot ? (slot_w + m.px(8.0f)) : 0.0f)) - tx);
    ImFont* title_font = f.display ? f.display : f.semi;
    const float title_sz = 20.0f;
    const ImVec2 ts = pyrois::ui::measure_text(title_font, title_sz, t);
    const float ty = a.y + (h - ts.y) * 0.5f;
    const auto er = pyrois::ui::draw_text_elided(dl, title_font, title_sz, {tx, ty}, max_tw,
                                                 pal.text_primary, t, pyrois::ui::ElideMode::End);
    ImGui::Dummy({w, h});
    pyrois::ui::attach_truncated_tooltip(er.truncated, t);
}

bool pyrois_gui_v9_weapon_picker_item(const char* id, char rank, const char* name, const char* id_text,
                                      bool selected, float width_px) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const auto& f = pyrois::ui::fonts();
    const float w = std::max(1.0f, width_px);
    const float h = m.px(38.0f);
    const ImVec2 a{std::floor(ImGui::GetCursorScreenPos().x), std::floor(ImGui::GetCursorScreenPos().y)};
    const ImVec2 b{a.x + w, a.y + h};
    const bool clicked = ImGui::InvisibleButton(id && id[0] ? id : "##wp_pick", {w, h});
    const bool hovered = ImGui::IsItemHovered();
    ImDrawList* dl = ImGui::GetWindowDrawList();
    const float r = m.px(7.0f);
    if (selected) {
        dl->AddRectFilled(a, b, pal.sel_bg, r);
        dl->AddRectFilled({a.x + m.px(2.0f), a.y + m.px(7.0f)}, {a.x + m.px(5.0f), b.y - m.px(7.0f)}, pal.ink, m.px(1.5f));
    } else if (hovered) {
        dl->AddRectFilled(a, b, pal.bg_hover, r);
    }

    const bool has_rank = (rank != '\0');
    float tx = a.x + m.px(12.0f);
    if (has_rank) {
        const float emblem_sz = m.px(22.0f);
        const ImVec2 ea{a.x + m.px(10.0f), std::floor(a.y + (h - emblem_sz) * 0.5f)};
        pyrois::ui::draw_rank_emblem(dl, ea, emblem_sz, rank);
        tx = ea.x + emblem_sz + m.px(10.0f);
    }

    const bool has_id = (id_text && id_text[0] != '\0');
    const float id_w = has_id ? pyrois::ui::measure_text(f.mono, m.fs_micro, id_text).x : 0.0f;
    if (has_id) {
        pyrois::ui::draw_text_right_vc(dl, f.mono, m.fs_micro, b.x - m.px(10.0f), a.y, b.y, pal.text_muted, id_text);
    }
    const float max_tw = std::max(24.0f, (b.x - m.px(14.0f) - id_w) - tx);
    ImFont* nf = selected ? f.semi : f.body;
    const char* n = name ? name : "";
    const ImVec2 nts = pyrois::ui::measure_text(nf, m.fs_body, n);
    (void)pyrois::ui::draw_text_elided(dl, nf, m.fs_body, {tx, a.y + (h - nts.y) * 0.5f}, max_tw,
                                       pal.text_primary, n, pyrois::ui::ElideMode::End);
    return clicked;
}

bool pyrois_gui_v9_schedule_picker_item(const char* id, const char* period_text, const char* detail_text,
                                        bool two_line, bool selected, float width_px) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const auto& f = pyrois::ui::fonts();
    const float w = std::max(1.0f, width_px);
    const bool has_detail = (detail_text && detail_text[0] != '\0');
    const float h = m.px((two_line && has_detail) ? 58.0f : 38.0f);
    const ImVec2 a{std::floor(ImGui::GetCursorScreenPos().x), std::floor(ImGui::GetCursorScreenPos().y)};
    const ImVec2 b{a.x + w, a.y + h};
    const bool clicked = ImGui::InvisibleButton(id && id[0] ? id : "##sch_pick", {w, h});
    const bool hovered = ImGui::IsItemHovered();
    ImDrawList* dl = ImGui::GetWindowDrawList();
    const float r = m.px(7.0f);
    if (selected) {
        dl->AddRectFilled(a, b, pal.sel_bg, r);
        dl->AddRectFilled({a.x + m.px(2.0f), a.y + m.px(8.0f)}, {a.x + m.px(5.0f), b.y - m.px(8.0f)}, pal.ink, m.px(1.5f));
    } else if (hovered) {
        dl->AddRectFilled(a, b, pal.bg_hover, r);
    }

    const char* pt = period_text ? period_text : "";
    const float pw = pyrois::ui::measure_text(f.mono, m.fs_meta, pt).x + m.px(14.0f);
    const float ph = m.px(22.0f);
    if (two_line && has_detail) {
        const ImVec2 pa{a.x + m.px(10.0f), a.y + m.px(7.0f)};
        const ImVec2 pb{pa.x + pw, pa.y + ph};
        dl->AddRectFilled(pa, pb, selected ? pal.bg_card : pal.bg_well, m.px(5.0f));
        dl->AddRect(pa, pb, selected ? pal.sel_bd : pal.border_subtle, m.px(5.0f), 0, 1.0f);
        pyrois::ui::draw_text_center(dl, f.mono, m.fs_meta, pa, pb, pal.text_primary, pt);

        const float dx = a.x + m.px(12.0f);
        const float max_dw = std::max(24.0f, w - m.px(24.0f));
        const auto er = pyrois::ui::draw_text_elided(dl, selected ? f.semi : f.body, 13.8f,
                                                     {dx, a.y + m.px(33.0f)}, max_dw,
                                                     selected ? pal.text_primary : pal.text_secondary,
                                                     detail_text, pyrois::ui::ElideMode::End);
        pyrois::ui::attach_truncated_tooltip(er.truncated, detail_text);
    } else {
        const ImVec2 pa{a.x + m.px(10.0f), std::floor(a.y + (h - ph) * 0.5f)};
        const ImVec2 pb{pa.x + pw, pa.y + ph};
        dl->AddRectFilled(pa, pb, selected ? pal.bg_card : pal.bg_well, m.px(5.0f));
        dl->AddRect(pa, pb, selected ? pal.sel_bd : pal.border_subtle, m.px(5.0f), 0, 1.0f);
        pyrois::ui::draw_text_center(dl, f.mono, m.fs_meta, pa, pb, pal.text_primary, pt);
        if (has_detail) {
            const float dx = pb.x + m.px(10.0f);
            const float max_dw = std::max(24.0f, (b.x - m.px(10.0f)) - dx);
            const ImVec2 dts = pyrois::ui::measure_text(f.body, m.fs_body, detail_text);
            (void)pyrois::ui::draw_text_elided(dl, f.body, m.fs_body, {dx, a.y + (h - dts.y) * 0.5f}, max_dw,
                                               selected ? pal.text_primary : pal.text_secondary,
                                               detail_text, pyrois::ui::ElideMode::End);
        }
    }
    pyrois::ui::draw_hairline_h(dl, a.x + m.px(8.0f), b.x - m.px(8.0f), b.y, true);
    return clicked;
}

bool pyrois_gui_v9_elided_text_sized_vc(const char* text, float max_w, float row_h_logical,
                                        float font_sz_logical, bool semibold, bool muted, int mode) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const auto& f = pyrois::ui::fonts();
    const char* raw = text ? text : "";
    const char* hash = std::strstr(raw, "##");
    char vis[512]{};
    const size_t vlen = std::min(sizeof(vis) - 1, hash ? static_cast<size_t>(hash - raw) : std::strlen(raw));
    if (vlen > 0) std::memcpy(vis, raw, vlen);
    vis[vlen] = '\0';

    ImFont* font = semibold ? f.semi : f.body;
    const ImU32 col = muted ? pal.text_secondary : pal.text_primary;
    const float row_h = m.px(row_h_logical);
    const ImVec2 p = ImGui::GetCursorScreenPos();
    const ImVec2 ts = pyrois::ui::measure_text(font, font_sz_logical, vis);
    const auto res = pyrois::ui::draw_text_elided(ImGui::GetWindowDrawList(), font, font_sz_logical,
                                                  {p.x, p.y + (row_h - ts.y) * 0.5f}, max_w,
                                                  col, vis,
                                                  static_cast<pyrois::ui::ElideMode>(mode),
                                                  nullptr, nullptr, pal.bg_card);
    ImGui::Dummy({std::max(1.0f, res.drawn_width), row_h});
    pyrois::ui::attach_truncated_tooltip(res.truncated, vis);
    return res.truncated;
}

void pyrois_gui_v9_begin_step_block(int step_number, const char* title, const char* status_badge,
                                    int badge_kind, bool active, bool completed, bool is_last, float width_px) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const auto& f = pyrois::ui::fonts();
    const float w = std::max(1.0f, width_px);
    const ImVec2 p{std::floor(ImGui::GetCursorScreenPos().x), std::floor(ImGui::GetCursorScreenPos().y)};
    const float d = m.px(32.0f);
    const float h = m.px(36.0f);
    const float r = d * 0.5f;
    const ImVec2 c{p.x + r, p.y + h * 0.5f};
    const float indent_px = m.px(46.0f);

    ImDrawList* dl = ImGui::GetWindowDrawList();
    const ImU32 bg = active ? pal.ink : (completed ? pal.sel_bg : pal.bg_well);
    const ImU32 fg = active ? pal.ink_fg : (completed ? pal.sel_fg : pal.text_muted);
    dl->AddCircleFilled(c, r, bg, 24);
    if (completed && !active) {
        dl->AddCircle(c, r, pal.sel_bd, 24, std::max(1.2f, 1.3f * m.dpi_scale));
    } else if (!active && !completed) {
        dl->AddCircle(c, r, pal.border_strong, 24, 1.0f);
    }

    char num[12]{};
    std::snprintf(num, sizeof(num), "%d", step_number);
    pyrois::ui::draw_text_center(dl, f.mono, 15.5f, {c.x - r, c.y - r}, {c.x + r, c.y + r}, fg, num);

    const char* t = title ? title : "";
    const float tx = p.x + indent_px;
    const bool has_badge = (status_badge && status_badge[0] != '\0');
    const float badge_fsz = m.fs_meta + 0.6f;
    const float badge_w = has_badge ? (pyrois::ui::measure_text(f.semi, badge_fsz, status_badge).x + m.px(20.0f)) : 0.0f;
    const float max_tw = std::max(24.0f, w - indent_px - (has_badge ? (badge_w + m.px(12.0f)) : 0.0f));
    const float step_title_fsz = m.fs_title + 2.0f;
    const ImVec2 ts = pyrois::ui::measure_text(f.semi, step_title_fsz, t);
    (void)pyrois::ui::draw_text_elided(dl, f.semi, step_title_fsz, {tx, p.y + (h - ts.y) * 0.5f}, max_tw,
                                       (active || completed) ? pal.text_primary : pal.text_secondary,
                                       t, pyrois::ui::ElideMode::End);

    if (has_badge) {
        const float bh = m.px(26.0f);
        const ImVec2 ba{std::floor(p.x + w - badge_w), std::floor(p.y + (h - bh) * 0.5f)};
        const ImVec2 bb{ba.x + badge_w, ba.y + bh};
        ImU32 bbg = pal.bg_well, bfg = pal.text_muted, bbd = 0;
        switch (static_cast<pyrois::ui::BadgeKind>(badge_kind)) {
            case pyrois::ui::BadgeKind::Focus:   bbg = pal.focus_soft; bfg = pal.focus_text; break;
            case pyrois::ui::BadgeKind::Warn:    bbg = pal.warn_bg;    bfg = pal.warn; break;
            case pyrois::ui::BadgeKind::Error:   bbg = pal.err_bg;     bfg = pal.err; break;
            case pyrois::ui::BadgeKind::Outline: bbg = 0;              bfg = pal.text_secondary; bbd = pal.border_strong; break;
            default:                             bbg = pal.bg_well;    bfg = pal.text_muted; break;
        }
        const float br = m.px(7.0f);
        if ((bbg >> 24) != 0) dl->AddRectFilled(ba, bb, bbg, br);
        if ((bbd >> 24) != 0) dl->AddRect(ba, bb, bbd, br, 0, 1.0f);
        pyrois::ui::draw_text_center(dl, f.semi, badge_fsz, ba, bb, bfg, status_badge);
    }

    ImGui::Dummy({w, h});

    pyrois::ui::step_block_state() = pyrois::ui::StepBlockState{
        true, completed, is_last,
        c.x, c.y + r,
        tx, p.x + w,
    };
    ImGui::Indent(indent_px);
    ImGui::BeginGroup();
}

void pyrois_gui_v9_end_step_block() {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    ImGui::EndGroup();
    ImGui::Unindent(m.px(46.0f));
    const auto st = pyrois::ui::step_block_state();
    pyrois::ui::step_block_state().open = false;
    if (!st.open) return;

    if (!st.is_last) {
        ImGui::Dummy({0.0f, m.px(10.0f)});
        const float div_y = std::floor(ImGui::GetCursorScreenPos().y);
        ImDrawList* dl = ImGui::GetWindowDrawList();
        pyrois::ui::draw_hairline_h(dl, st.content_x, st.right_x, div_y, true);
        ImGui::Dummy({0.0f, m.px(10.0f)});
        const float next_top_y = std::floor(ImGui::GetCursorScreenPos().y);
        const float rail_y0 = st.circle_bottom_y + m.px(4.0f);
        const float rail_y1 = next_top_y - m.px(2.0f);
        if (rail_y1 > rail_y0 + 1.0f) {
            const ImU32 rail_col = st.completed ? pal.ink : pal.border_strong;
            dl->AddLine({st.rail_cx, rail_y0}, {st.rail_cx, rail_y1}, rail_col, std::max(1.8f, 2.0f * m.dpi_scale));
        }
    }
}

void pyrois_gui_v9_status_dot_text_sized_vc(const char* label, int tone, bool show_dot,
                                            float font_sz_logical, float row_h_logical) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const auto& f = pyrois::ui::fonts();
    const float h = m.px(row_h_logical);
    const ImVec2 p = ImGui::GetCursorScreenPos();
    const char* t = label ? label : "";
    ImDrawList* dl = ImGui::GetWindowDrawList();

    ImU32 dot_col = pal.text_muted;
    ImU32 txt_col = pal.text_primary;
    switch (static_cast<PyroisStatusTone>(tone)) {
        case PYROIS_STATUS_ACTIVE:  dot_col = pal.ok;   txt_col = pal.ok;   break;
        case PYROIS_STATUS_PENDING: dot_col = pal.warn; txt_col = pal.warn; break;
        case PYROIS_STATUS_ERROR:   dot_col = pal.err;  txt_col = pal.err;  break;
        default:                    dot_col = pal.text_muted; txt_col = pal.text_secondary; break;
    }

    float x = p.x;
    if (show_dot) {
        const float dr = m.px(4.5f);
        dl->AddCircleFilled({x + dr, p.y + h * 0.5f}, dr, dot_col, 14);
        x += dr * 2.0f + m.px(8.0f);
    }
    const ImVec2 ts = pyrois::ui::measure_text(f.semi, font_sz_logical, t);
    pyrois::ui::draw_text_vc(dl, f.semi, font_sz_logical, x, p.y, p.y + h, txt_col, t);
    ImGui::Dummy({std::max(1.0f, (x - p.x) + ts.x), h});
}

void pyrois_gui_v9_muted_text_sized(const char* text, float font_sz_logical) {
    const auto& pal = pyrois::ui::palette();
    const auto& f = pyrois::ui::fonts();
    ImGui::PushFont(f.body, font_sz_logical);
    ImGui::PushStyleColor(ImGuiCol_Text, pal.text_secondary);
    ImGui::TextWrapped("%s", text ? text : "");
    ImGui::PopStyleColor();
    ImGui::PopFont();
}

void pyrois_gui_v9_stat_cell(const char* label, const char* value, const char* delta_text,
                             int delta_tone, float width_px) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const auto& f = pyrois::ui::fonts();
    const float w = std::max(1.0f, width_px);
    const float h = m.px(30.0f);
    const ImVec2 a{std::floor(ImGui::GetCursorScreenPos().x), std::floor(ImGui::GetCursorScreenPos().y)};
    const ImVec2 b{a.x + w, a.y + h};
    ImDrawList* dl = ImGui::GetWindowDrawList();

    const char* l = label ? label : "";
    const char* v = value ? value : "";
    ImFont* val_font = f.semi ? f.semi : f.mono;
    const float val_sz = 16.5f;
    const bool has_delta = (delta_text && delta_text[0] != '\0');
    const float delta_w = has_delta ? (pyrois::ui::measure_text(val_font, m.fs_meta, delta_text).x + m.px(8.0f)) : 0.0f;
    const float val_w = pyrois::ui::measure_text(val_font, val_sz, v).x;
    const float right_reserve = val_w + delta_w + m.px(12.0f);

    const float max_lw = std::max(24.0f, w - right_reserve);
    const ImVec2 lts = pyrois::ui::measure_text(f.body, m.fs_meta, l);
    const auto er = pyrois::ui::draw_text_elided(dl, f.body, m.fs_meta, {a.x + m.px(2.0f), a.y + (h - lts.y) * 0.5f},
                                                 max_lw, pal.text_secondary, l, pyrois::ui::ElideMode::End);

    if (has_delta) {
        ImU32 dcol = pal.text_muted;
        switch (static_cast<PyroisStatusTone>(delta_tone)) {
            case PYROIS_STATUS_ACTIVE:  dcol = pal.ok;   break;
            case PYROIS_STATUS_PENDING: dcol = pal.warn; break;
            case PYROIS_STATUS_ERROR:   dcol = pal.err;  break;
            default:                    dcol = pal.text_secondary; break;
        }
        pyrois::ui::draw_text_right_vc(dl, val_font, m.fs_meta, b.x - m.px(2.0f), a.y, b.y, dcol, delta_text);
        pyrois::ui::draw_text_right_vc(dl, val_font, val_sz, b.x - m.px(2.0f) - delta_w, a.y, b.y, pal.text_primary, v);
    } else {
        // Center the bold stat value inside the open space to the right of the label.
        const float blank_left = a.x + m.px(2.0f) + er.drawn_width + m.px(8.0f);
        const float blank_right = b.x - m.px(2.0f);
        const float val_x = std::floor(blank_left + std::max(0.0f, (blank_right - blank_left - val_w) * 0.5f));
        pyrois::ui::draw_text_vc(dl, val_font, val_sz, val_x, a.y, b.y, pal.text_primary, v);
    }

    pyrois::ui::draw_hairline_h(dl, a.x, b.x, b.y - 1.0f, true);
    ImGui::Dummy({w, h});
    pyrois::ui::attach_truncated_tooltip(er.truncated, l);
}

bool pyrois_gui_begin_about_popup(const char* id, float width_logical) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const auto* viewport = ImGui::GetMainViewport();
    const float w = std::max(m.px(320.0f), std::min(m.px(width_logical), viewport->WorkSize.x - m.px(32.0f)));
    const float max_h = std::max(m.px(200.0f), viewport->WorkSize.y - m.px(32.0f));
    ImGui::SetNextWindowPos(viewport->GetCenter(), ImGuiCond_Always, {0.5f, 0.5f});
    ImGui::SetNextWindowSizeConstraints({w, 0.0f}, {w, max_h});
    ImGui::SetNextWindowSize({w, 0.0f}, ImGuiCond_Always);

    const ImU32 dim_col = pal.dark ? pyrois::ui::rgb(0x050706, 148) : pyrois::ui::rgb(0x161B1A, 78);
    ImGui::PushStyleColor(ImGuiCol_PopupBg, pal.bg_card);
    ImGui::PushStyleColor(ImGuiCol_Border, pal.border_strong);
    ImGui::PushStyleColor(ImGuiCol_ModalWindowDimBg, dim_col);
    ImGui::PushStyleVar(ImGuiStyleVar_WindowRounding, m.px(m.r_window));
    ImGui::PushStyleVar(ImGuiStyleVar_WindowBorderSize, 1.0f);
    ImGui::PushStyleVar(ImGuiStyleVar_WindowPadding, ImVec2(0.0f, 0.0f));
    const bool visible = ImGui::BeginPopupModal(
        id, nullptr,
        ImGuiWindowFlags_AlwaysAutoResize | ImGuiWindowFlags_NoTitleBar |
            ImGuiWindowFlags_NoResize | ImGuiWindowFlags_NoMove |
            ImGuiWindowFlags_NoSavedSettings | ImGuiWindowFlags_NoScrollbar |
            ImGuiWindowFlags_NoScrollWithMouse);
    ImGui::PopStyleVar(3);
    ImGui::PopStyleColor(3);
    if (visible) {
        ImGui::PushStyleVar(ImGuiStyleVar_ItemSpacing, ImVec2(m.px(8.0f), 0.0f));
        ImGui::PushTextWrapPos(0.0f);
        if (ImGui::IsKeyPressed(ImGuiKey_Escape, false)) {
            ImGui::CloseCurrentPopup();
        } else if (!ImGui::IsWindowAppearing() && ImGui::IsMouseClicked(ImGuiMouseButton_Left) &&
                   !ImGui::IsWindowHovered(ImGuiHoveredFlags_RootAndChildWindows | ImGuiHoveredFlags_AllowWhenBlockedByPopup)) {
            ImGui::CloseCurrentPopup();
        }
    }
    return visible;
}

void pyrois_gui_end_about_popup() {
    ImGui::PopTextWrapPos();
    ImGui::PopStyleVar();
    ImGui::EndPopup();
}

bool pyrois_gui_about_header(const char* title, const char* version_line, float width_px) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const auto& f = pyrois::ui::fonts();
    const float w = std::max(1.0f, width_px);
    const float pad_x = m.px(28.0f);
    const float pad_y = m.px(22.0f);
    const float icon_sz = m.px(54.0f);
    const float close_sz = m.px(30.0f);
    const float h = icon_sz + pad_y * 2.0f;

    const ImVec2 a{std::floor(ImGui::GetCursorScreenPos().x), std::floor(ImGui::GetCursorScreenPos().y)};
    ImDrawList* dl = ImGui::GetWindowDrawList();

    // Real embedded Pyrois.ico D3D11 texture (no monogram fallback letter).
    const ImVec2 ia{a.x + pad_x, std::floor(a.y + (h - icon_sz) * 0.5f)};
    const ImVec2 ib{ia.x + icon_sz, ia.y + icon_sz};
    if (void* srv = pyrois_platform_app_icon_texture()) {
        dl->AddImage(ImTextureRef(reinterpret_cast<ImTextureID>(srv)), ia, ib);
    }

    const char* t = (title && title[0] != '\0') ? title : "Pyrois";
    const char* ver = (version_line && version_line[0] != '\0') ? version_line : "";
    const float tx = ib.x + m.px(16.0f);
    const float text_max_w = std::max(m.px(80.0f), (a.x + w - pad_x - close_sz - m.px(10.0f)) - tx);

    ImFont* title_font = f.display ? f.display : f.semi;
    const float title_fsz = 26.0f;
    const float ver_fsz = 15.5f;
    const ImVec2 t_ts = pyrois::ui::measure_text(title_font, title_fsz, t);
    const ImVec2 v_ts = (ver[0] != '\0') ? pyrois::ui::measure_text(f.body, ver_fsz, ver) : ImVec2{0.0f, 0.0f};
    const float block_h = t_ts.y + (ver[0] != '\0' ? (m.px(4.0f) + v_ts.y) : 0.0f);
    const float ty0 = std::floor(a.y + (h - block_h) * 0.5f);

    (void)pyrois::ui::draw_text_elided(dl, title_font, title_fsz, {tx, ty0}, text_max_w,
                                       pal.text_primary, t, pyrois::ui::ElideMode::End);
    if (ver[0] != '\0') {
        (void)pyrois::ui::draw_text_elided(dl, f.body, ver_fsz, {tx, std::floor(ty0 + t_ts.y + m.px(4.0f))},
                                           text_max_w, pal.text_secondary, ver, pyrois::ui::ElideMode::End);
    }

    // Minimal top-right close button ("×").
    const ImVec2 ca{std::floor(a.x + w - pad_x - close_sz + m.px(4.0f)), std::floor(a.y + pad_y - m.px(4.0f))};
    const ImVec2 cb{ca.x + close_sz, ca.y + close_sz};
    ImGui::SetCursorScreenPos(ca);
    const ImGuiID close_gid = ImGui::GetID("##about_close_x");
    const bool close_clicked = ImGui::InvisibleButton("##about_close_x", {close_sz, close_sz});
    const bool close_hov = ImGui::IsItemHovered();
    const bool close_held = ImGui::IsItemActive();
    if (close_hov) ImGui::SetMouseCursor(ImGuiMouseCursor_Hand);
    const float ct = pyrois::ui::anim_pool().damp(pyrois::ui::motion(), close_gid ^ 0x91u, close_hov ? 1.0f : 0.0f, 28.0f);
    if (ct > 0.01f || close_held) {
        const ImU32 cbg = close_held ? pal.bg_active : pyrois::ui::lerp_col(pal.bg_card, pal.bg_hover, ct);
        dl->AddRectFilled(ca, cb, cbg, m.px(6.0f));
    }
    const ImU32 x_col = pyrois::ui::lerp_col(pal.text_muted, pal.text_primary, ct);
    const float arm = m.px(5.4f);
    const ImVec2 cc{(ca.x + cb.x) * 0.5f, (ca.y + cb.y) * 0.5f};
    const float xth = std::max(1.4f, 1.6f * m.dpi_scale);
    dl->AddLine({cc.x - arm, cc.y - arm}, {cc.x + arm, cc.y + arm}, x_col, xth);
    dl->AddLine({cc.x + arm, cc.y - arm}, {cc.x - arm, cc.y + arm}, x_col, xth);

    ImGui::SetCursorScreenPos({a.x, a.y + h - 1.0f});
    ImGui::Dummy({w, 1.0f});
    return close_clicked;
}

void pyrois_gui_about_full_divider(float width_px) {
    const float w = std::max(1.0f, width_px);
    const ImVec2 p{std::floor(ImGui::GetCursorScreenPos().x), std::floor(ImGui::GetCursorScreenPos().y)};
    pyrois::ui::draw_hairline_h(ImGui::GetWindowDrawList(), p.x, p.x + w, p.y, false);
    ImGui::Dummy({w, 1.0f});
}

void pyrois_gui_about_info_row(const char* label, const char* value, bool mono_value, float width_px) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const auto& f = pyrois::ui::fonts();
    const float w = std::max(1.0f, width_px);
    const ImVec2 a{std::floor(ImGui::GetCursorScreenPos().x), std::floor(ImGui::GetCursorScreenPos().y)};
    ImDrawList* dl = ImGui::GetWindowDrawList();

    const char* lbl = label ? label : "";
    const char* val = value ? value : "";
    const float lbl_fsz = 15.5f;
    const float val_fsz = mono_value ? 14.8f : 15.5f;
    ImFont* val_font = (mono_value && f.mono) ? f.mono : (f.body ? f.body : ImGui::GetFont());
    const float val_px = m.font_px(val_fsz);

    const float label_col_w = std::min(m.px(108.0f), w * 0.28f);
    const float val_x = a.x + label_col_w + m.px(12.0f);
    const float val_max_w = std::max(m.px(60.0f), (a.x + w) - val_x);

    const float single_line_h = val_font->CalcTextSizeA(val_px, FLT_MAX, 0.0f, "Ag").y;
    const ImVec2 val_ts = (val[0] != '\0')
                              ? val_font->CalcTextSizeA(val_px, val_max_w, val_max_w, val)
                              : ImVec2{0.0f, single_line_h};
    const bool multiline = val_ts.y > single_line_h * 1.35f;
    const float pad_y = m.px(6.0f);
    const float h = std::max(m.px(32.0f), val_ts.y + pad_y * 2.0f);

    const ImVec2 lts = pyrois::ui::measure_text(f.semi, lbl_fsz, lbl);
    if (multiline) {
        const float ly = std::floor(a.y + pad_y + (single_line_h - lts.y) * 0.5f);
        (void)pyrois::ui::draw_text_elided(dl, f.semi, lbl_fsz, {a.x, ly}, label_col_w,
                                           pal.text_secondary, lbl, pyrois::ui::ElideMode::End);
        dl->AddText(val_font, val_px, {std::floor(val_x), std::floor(a.y + pad_y)},
                    pal.text_primary, val, nullptr, val_max_w);
    } else {
        const float ly = std::floor(a.y + (h - lts.y) * 0.5f);
        (void)pyrois::ui::draw_text_elided(dl, f.semi, lbl_fsz, {a.x, ly}, label_col_w,
                                           pal.text_secondary, lbl, pyrois::ui::ElideMode::End);
        dl->AddText(val_font, val_px, {std::floor(val_x), std::floor(a.y + (h - val_ts.y) * 0.5f)},
                    pal.text_primary, val, nullptr, val_max_w);
    }
    ImGui::Dummy({w, h});
}

void pyrois_gui_about_note(const char* text, float width_px) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const auto& f = pyrois::ui::fonts();
    const float w = std::max(1.0f, width_px);
    const char* t = (text && text[0] != '\0') ? text : "";
    ImFont* font = f.body ? f.body : ImGui::GetFont();
    const float px = m.font_px(14.2f);
    const ImVec2 a{std::floor(ImGui::GetCursorScreenPos().x), std::floor(ImGui::GetCursorScreenPos().y)};
    const ImVec2 ts = font->CalcTextSizeA(px, w, w, t);
    ImGui::GetWindowDrawList()->AddText(font, px, a, pal.text_muted, t, nullptr, w);
    ImGui::Dummy({w, std::max(1.0f, ts.y)});
}

bool pyrois_gui_about_star_banner(const char* message, const char* button_label, float width_px) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const auto& f = pyrois::ui::fonts();
    const float w = std::max(1.0f, width_px);
    const float pad_x = m.px(28.0f);
    const float pad_y = m.px(16.0f);

    const char* msg = (message && message[0] != '\0') ? message : "";
    const char* btn = (button_label && button_label[0] != '\0') ? button_label : "Star";

    const float btn_fsz = 14.8f;
    const float btn_h = m.px(34.0f);
    const float btn_pad_x = m.px(16.0f);
    const float btn_w = std::max(m.px(96.0f), std::ceil(pyrois::ui::measure_text(f.semi, btn_fsz, btn).x + btn_pad_x * 2.0f));

    const float star_r = m.px(9.0f);
    const float star_slot = star_r * 2.0f + m.px(12.0f);
    const float msg_fsz = 15.0f;
    ImFont* msg_font = f.body ? f.body : ImGui::GetFont();
    const float msg_px = m.font_px(msg_fsz);
    const float msg_max_w = std::max(m.px(80.0f), w - pad_x * 2.0f - star_slot - btn_w - m.px(14.0f));
    const ImVec2 msg_ts = msg_font->CalcTextSizeA(msg_px, msg_max_w, msg_max_w, msg);
    const float h = std::max(btn_h + pad_y * 2.0f, msg_ts.y + pad_y * 2.0f);

    const ImVec2 a{std::floor(ImGui::GetCursorScreenPos().x), std::floor(ImGui::GetCursorScreenPos().y)};
    const ImVec2 b{a.x + w, a.y + h};
    ImDrawList* dl = ImGui::GetWindowDrawList();

    // Flush warm amber callout background rounded only on the bottom corners to match modal shell.
    const ImU32 banner_bg = pal.dark ? pyrois::ui::rgb(0x32271B) : pyrois::ui::rgb(0xFEF3E2);
    dl->AddRectFilled(a, b, banner_bg, m.px(m.r_window - 1.0f), ImDrawFlags_RoundCornersBottom);

    // Anti-aliased filled 5-point gold star drawn as 10 triangles around center.
    const ImVec2 sc{a.x + pad_x + star_r, a.y + h * 0.5f};
    const float inner_r = star_r * 0.44f;
    const ImU32 star_col = pal.dark ? pyrois::ui::rgb(0xFBBF24) : pyrois::ui::rgb(0xF59E0B);
    ImVec2 pts[10];
    for (int k = 0; k < 10; ++k) {
        const float ang = -1.57079632679f + static_cast<float>(k) * 0.62831853072f;
        const float rad = (k % 2 == 0) ? star_r : inner_r;
        pts[k] = {sc.x + std::cos(ang) * rad, sc.y + std::sin(ang) * rad};
    }
    for (int k = 0; k < 10; ++k) {
        dl->AddTriangleFilled(sc, pts[k], pts[(k + 1) % 10], star_col);
    }

    // Message text vertically centered to the right of the star.
    const float msg_x = a.x + pad_x + star_slot;
    const float msg_y = std::floor(a.y + (h - msg_ts.y) * 0.5f);
    dl->AddText(msg_font, msg_px, {std::floor(msg_x), msg_y}, pal.text_primary, msg, nullptr, msg_max_w);

    // Right-aligned crisp secondary button ("去点 Star").
    const ImVec2 ba{std::floor(b.x - pad_x - btn_w), std::floor(a.y + (h - btn_h) * 0.5f)};
    const ImVec2 bb{ba.x + btn_w, ba.y + btn_h};
    ImGui::SetCursorScreenPos(ba);
    const ImGuiID gid = ImGui::GetID("##about_star_cta");
    const bool clicked = ImGui::InvisibleButton("##about_star_cta", {btn_w, btn_h});
    const bool hovered = ImGui::IsItemHovered();
    const bool held = ImGui::IsItemActive();
    if (hovered) ImGui::SetMouseCursor(ImGuiMouseCursor_Hand);

    const float ht = pyrois::ui::anim_pool().damp(pyrois::ui::motion(), gid ^ 0x5Au, hovered ? 1.0f : 0.0f, 28.0f);
    const float br = m.px(7.0f);
    const ImU32 btn_bg = held ? pal.bg_active : pyrois::ui::lerp_col(pal.bg_card, pal.bg_hover, ht);
    const ImU32 btn_bd = pyrois::ui::lerp_col(pal.border_strong, pal.ink, ht * 0.45f);
    dl->AddRectFilled({ba.x, ba.y + 1.0f}, {bb.x, bb.y + 1.0f}, pal.shadow_lift, br);
    dl->AddRectFilled(ba, bb, btn_bg, br);
    dl->AddRect(ba, bb, btn_bd, br, 0, 1.0f);
    pyrois::ui::draw_text_center(dl, f.semi, btn_fsz, ba, bb, pal.text_primary, btn);

    ImGui::SetCursorScreenPos({a.x, b.y - 1.0f});
    ImGui::Dummy({w, 1.0f});
    return clicked;
}

bool pyrois_gui_v9_setting_toggle_row(const char* id, const char* title, const char* description,
                                      bool* value, float width_px,
                                      bool disabled, const char* disabled_reason) {
    if (!value) return false;
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const auto& f = pyrois::ui::fonts();
    const float w = std::max(1.0f, width_px);

    const char* t = title ? title : "";
    const char* t_end = std::strstr(t, "##");
    const char* desc = (description && description[0] != '\0') ? description : nullptr;

    const float sw = m.px(44.0f);
    const float sh = m.px(24.0f);
    const float text_max_w = std::max(m.px(120.0f), w - sw - m.px(24.0f));

    ImFont* title_font = f.semi ? f.semi : (f.body ? f.body : ImGui::GetFont());
    ImFont* desc_font = f.body ? f.body : ImGui::GetFont();
    const float title_fsz = 16.5f;
    const float desc_fsz = 14.2f;
    const float title_px = m.font_px(title_fsz);
    const float desc_px = m.font_px(desc_fsz);

    const ImVec2 t_ts = title_font->CalcTextSizeA(title_px, text_max_w, text_max_w, t, t_end);
    const ImVec2 d_ts = desc ? desc_font->CalcTextSizeA(desc_px, text_max_w, text_max_w, desc) : ImVec2{0.0f, 0.0f};
    const float gap_y = desc ? m.px(4.0f) : 0.0f;
    const float text_block_h = t_ts.y + gap_y + d_ts.y;
    const float pad_y = m.px(5.0f);
    const float h = std::max(sh + pad_y * 2.0f, text_block_h + pad_y * 2.0f);

    const ImVec2 a{std::floor(ImGui::GetCursorScreenPos().x), std::floor(ImGui::GetCursorScreenPos().y)};
    const ImGuiID gid = ImGui::GetID(id && id[0] ? id : t);

    ImGui::PushID(gid);
    bool toggled = false;
    if (!disabled) {
        toggled = ImGui::InvisibleButton("##stoggle", {w, h});
        if (ImGui::IsItemFocused() && (ImGui::IsKeyPressed(ImGuiKey_Space) || ImGui::IsKeyPressed(ImGuiKey_Enter))) {
            toggled = true;
        }
    } else {
        ImGui::Dummy({w, h});
    }
    const bool hovered = !disabled && ImGui::IsItemHovered();
    ImGui::PopID();
    if (hovered) ImGui::SetMouseCursor(ImGuiMouseCursor_Hand);
    if (disabled && disabled_reason) {
        pyrois::ui::attach_disabled_tooltip(disabled_reason);
    }
    if (toggled) *value = !(*value);

    ImDrawList* dl = ImGui::GetWindowDrawList();
    const float ty0 = std::floor(a.y + (h - text_block_h) * 0.5f);
    const ImU32 title_col = disabled ? pal.disabled_fg : pal.text_primary;
    const ImU32 desc_col = disabled ? pal.disabled_fg : pal.text_secondary;
    dl->AddText(title_font, title_px, {a.x, ty0}, title_col, t, t_end, text_max_w);
    if (desc) {
        dl->AddText(desc_font, desc_px, {a.x, std::floor(ty0 + t_ts.y + gap_y)}, desc_col, desc, nullptr, text_max_w);
    }

    const float anim_t = pyrois::ui::anim_pool().damp(pyrois::ui::motion(), gid ^ 0x33u, *value ? 1.0f : 0.0f, 25.0f);
    const float hov_t = pyrois::ui::anim_pool().damp(pyrois::ui::motion(), gid ^ 0x34u, hovered ? 1.0f : 0.0f, 28.0f);
    const ImVec2 sa{std::floor(a.x + w - sw), std::floor(a.y + (h - sh) * 0.5f)};
    const ImVec2 sb{sa.x + sw, sa.y + sh};
    const ImU32 track_base = disabled ? pal.disabled_bg : pyrois::ui::lerp_col(pal.toggle_off, pal.ink, anim_t);
    const ImU32 track = (!disabled && hov_t > 0.01f)
                            ? pyrois::ui::lerp_col(track_base, *value ? pal.ink_hover : pal.border_strong, hov_t * 0.55f)
                            : track_base;
    dl->AddRectFilled(sa, sb, track, sh * 0.5f);
    const float kpad = m.px(3.0f);
    const float knob_r = (sh - kpad * 2.0f) * 0.5f;
    const float cx = (sa.x + kpad + knob_r) + anim_t * (sw - kpad * 2.0f - knob_r * 2.0f);
    const float cy = sa.y + sh * 0.5f;
    const ImU32 knob_col = disabled ? pal.disabled_fg : ((pal.dark && anim_t > 0.5f) ? pal.ink_fg : pyrois::ui::rgb(0xFFFFFF));
    dl->AddCircleFilled({cx, cy + 0.5f}, knob_r, pal.shadow_lift, 20);
    dl->AddCircleFilled({cx, cy}, knob_r, knob_col, 20);
    return toggled;
}

bool pyrois_gui_v9_begin_clean_modal(const char* id, float width_logical) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const auto* viewport = ImGui::GetMainViewport();
    const float w = std::max(m.px(340.0f), std::min(m.px(width_logical), viewport->WorkSize.x - m.px(32.0f)));
    const float max_h = std::max(m.px(240.0f), viewport->WorkSize.y - m.px(28.0f));
    ImGui::SetNextWindowPos(viewport->GetCenter(), ImGuiCond_Always, {0.5f, 0.5f});
    ImGui::SetNextWindowSizeConstraints({w, 0.0f}, {w, max_h});
    ImGui::SetNextWindowSize({w, 0.0f}, ImGuiCond_Always);

    const ImU32 dim_col = pal.dark ? pyrois::ui::rgb(0x050706, 152) : pyrois::ui::rgb(0x161B1A, 82);
    ImGui::PushStyleColor(ImGuiCol_PopupBg, pal.bg_card);
    ImGui::PushStyleColor(ImGuiCol_Border, pal.border_strong);
    ImGui::PushStyleColor(ImGuiCol_ModalWindowDimBg, dim_col);
    ImGui::PushStyleVar(ImGuiStyleVar_WindowRounding, m.px(m.r_window));
    ImGui::PushStyleVar(ImGuiStyleVar_WindowBorderSize, 1.0f);
    ImGui::PushStyleVar(ImGuiStyleVar_WindowPadding, ImVec2(0.0f, 0.0f));
    const bool visible = ImGui::BeginPopupModal(
        id, nullptr,
        ImGuiWindowFlags_AlwaysAutoResize | ImGuiWindowFlags_NoTitleBar |
            ImGuiWindowFlags_NoResize | ImGuiWindowFlags_NoMove |
            ImGuiWindowFlags_NoSavedSettings | ImGuiWindowFlags_NoScrollbar |
            ImGuiWindowFlags_NoScrollWithMouse);
    ImGui::PopStyleVar(3);
    ImGui::PopStyleColor(3);
    if (visible) {
        ImGui::PushStyleVar(ImGuiStyleVar_ItemSpacing, ImVec2(m.px(8.0f), 0.0f));
        ImGui::PushTextWrapPos(0.0f);
        if (ImGui::IsKeyPressed(ImGuiKey_Escape, false)) {
            ImGui::CloseCurrentPopup();
        }
    }
    return visible;
}

void pyrois_gui_v9_end_clean_modal() {
    ImGui::PopTextWrapPos();
    ImGui::PopStyleVar();
    ImGui::EndPopup();
}

bool pyrois_gui_v9_clean_modal_header(const char* title, const char* subtitle, float width_px) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const auto& f = pyrois::ui::fonts();
    const float w = std::max(1.0f, width_px);
    const float pad_x = m.px(24.0f);
    const float pad_y = m.px(16.0f);
    const float close_sz = m.px(28.0f);

    const char* t = (title && title[0] != '\0') ? title : "";
    const char* sub = (subtitle && subtitle[0] != '\0') ? subtitle : nullptr;
    const float title_fsz = 19.5f;
    const float sub_fsz = 13.6f;
    const ImVec2 t_ts = pyrois::ui::measure_text(f.semi, title_fsz, t);
    const ImVec2 s_ts = sub ? pyrois::ui::measure_text(f.body, sub_fsz, sub) : ImVec2{0.0f, 0.0f};
    const float block_h = t_ts.y + (sub ? (m.px(3.0f) + s_ts.y) : 0.0f);
    const float h = std::max(close_sz + pad_y * 2.0f, block_h + pad_y * 2.0f);

    const ImVec2 a{std::floor(ImGui::GetCursorScreenPos().x), std::floor(ImGui::GetCursorScreenPos().y)};
    ImDrawList* dl = ImGui::GetWindowDrawList();
    const float text_max_w = std::max(m.px(100.0f), w - pad_x * 2.0f - close_sz - m.px(12.0f));
    const float ty0 = std::floor(a.y + (h - block_h) * 0.5f);

    (void)pyrois::ui::draw_text_elided(dl, f.semi, title_fsz, {a.x + pad_x, ty0}, text_max_w,
                                       pal.text_primary, t, pyrois::ui::ElideMode::End);
    if (sub) {
        (void)pyrois::ui::draw_text_elided(dl, f.body, sub_fsz, {a.x + pad_x, std::floor(ty0 + t_ts.y + m.px(3.0f))},
                                           text_max_w, pal.text_muted, sub, pyrois::ui::ElideMode::End);
    }

    const ImVec2 ca{std::floor(a.x + w - pad_x - close_sz + m.px(4.0f)), std::floor(a.y + (h - close_sz) * 0.5f)};
    const ImVec2 cb{ca.x + close_sz, ca.y + close_sz};
    ImGui::SetCursorScreenPos(ca);
    const ImGuiID close_gid = ImGui::GetID("##clean_modal_close_x");
    const bool close_clicked = ImGui::InvisibleButton("##clean_modal_close_x", {close_sz, close_sz});
    const bool close_hov = ImGui::IsItemHovered();
    const bool close_held = ImGui::IsItemActive();
    if (close_hov) ImGui::SetMouseCursor(ImGuiMouseCursor_Hand);
    const float ct = pyrois::ui::anim_pool().damp(pyrois::ui::motion(), close_gid ^ 0x92u, close_hov ? 1.0f : 0.0f, 28.0f);
    if (ct > 0.01f || close_held) {
        const ImU32 cbg = close_held ? pal.bg_active : pyrois::ui::lerp_col(pal.bg_card, pal.bg_hover, ct);
        dl->AddRectFilled(ca, cb, cbg, m.px(6.0f));
    }
    const ImU32 x_col = pyrois::ui::lerp_col(pal.text_muted, pal.text_primary, ct);
    const float arm = m.px(5.0f);
    const ImVec2 cc{(ca.x + cb.x) * 0.5f, (ca.y + cb.y) * 0.5f};
    const float xth = std::max(1.35f, 1.5f * m.dpi_scale);
    dl->AddLine({cc.x - arm, cc.y - arm}, {cc.x + arm, cc.y + arm}, x_col, xth);
    dl->AddLine({cc.x + arm, cc.y - arm}, {cc.x - arm, cc.y + arm}, x_col, xth);

    pyrois::ui::draw_hairline_h(dl, a.x, a.x + w, a.y + h - 1.0f, false);
    ImGui::SetCursorScreenPos({a.x, a.y + h - 1.0f});
    ImGui::Dummy({w, 1.0f});
    return close_clicked;
}

bool pyrois_gui_v9_squad_slot_chip(const char* id, int slot_index, const char* agent_name,
                                   const char* empty_label, float width_px) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const auto& f = pyrois::ui::fonts();
    const float w = std::max(1.0f, width_px);
    const float h = m.px(36.0f);
    const bool filled = (agent_name && agent_name[0] != '\0');
    const ImVec2 a{std::floor(ImGui::GetCursorScreenPos().x), std::floor(ImGui::GetCursorScreenPos().y)};
    const ImVec2 b{a.x + w, a.y + h};
    const ImGuiID gid = ImGui::GetID(id && id[0] ? id : "slot_chip");

    bool clicked = false;
    ImGui::PushID(gid);
    if (filled) {
        clicked = ImGui::InvisibleButton("##schip", {w, h});
    } else {
        ImGui::Dummy({w, h});
    }
    const bool hovered = filled && ImGui::IsItemHovered();
    ImGui::PopID();
    if (hovered) ImGui::SetMouseCursor(ImGuiMouseCursor_Hand);

    const float ht = pyrois::ui::anim_pool().damp(pyrois::ui::motion(), gid ^ 0x73u, hovered ? 1.0f : 0.0f, 28.0f);
    const float r = m.px(8.0f);
    ImDrawList* dl = ImGui::GetWindowDrawList();

    const ImU32 fill = filled ? pyrois::ui::lerp_col(pal.sel_bg, pal.bg_hover, ht * 0.35f) : pal.bg_well;
    const ImU32 bd = filled ? pyrois::ui::lerp_col(pal.sel_bd, pal.ink, ht * 0.45f) : pal.border;
    dl->AddRectFilled(a, b, fill, r);
    dl->AddRect(a, b, bd, r, 0, 1.0f);

    // Circular slot index marker ("1", "2", "3").
    const float pill_d = m.px(19.0f);
    const float pill_r = pill_d * 0.5f;
    const ImVec2 pc{a.x + m.px(10.0f) + pill_r, a.y + h * 0.5f};
    dl->AddCircleFilled(pc, pill_r, filled ? pal.ink : pal.border, 18);
    char idx_buf[8]{};
    std::snprintf(idx_buf, sizeof(idx_buf), "%d", slot_index);
    pyrois::ui::draw_text_center(dl, f.mono, 12.2f, {pc.x - pill_r, pc.y - pill_r}, {pc.x + pill_r, pc.y + pill_r},
                                 filled ? pal.ink_fg : pal.text_muted, idx_buf);

    const float text_x = pc.x + pill_r + m.px(8.0f);
    const float x_reserve = filled ? m.px(24.0f) : m.px(10.0f);
    const float text_max_w = std::max(8.0f, (b.x - x_reserve) - text_x);
    if (filled) {
        const ImVec2 ts = pyrois::ui::measure_text(f.semi, 14.5f, agent_name);
        (void)pyrois::ui::draw_text_elided(dl, f.semi, 14.5f, {text_x, std::floor(a.y + (h - ts.y) * 0.5f)},
                                           text_max_w, pal.sel_fg, agent_name, pyrois::ui::ElideMode::End);
        const ImU32 x_col = pyrois::ui::lerp_col(pal.text_muted, pal.sel_fg, ht);
        const float arm = m.px(3.6f);
        const ImVec2 xc{b.x - m.px(13.0f), a.y + h * 0.5f};
        const float xth = std::max(1.25f, 1.35f * m.dpi_scale);
        dl->AddLine({xc.x - arm, xc.y - arm}, {xc.x + arm, xc.y + arm}, x_col, xth);
        dl->AddLine({xc.x + arm, xc.y - arm}, {xc.x - arm, xc.y + arm}, x_col, xth);
    } else {
        const char* emp = (empty_label && empty_label[0] != '\0') ? empty_label : "";
        const ImVec2 ts = pyrois::ui::measure_text(f.body, 13.6f, emp);
        (void)pyrois::ui::draw_text_elided(dl, f.body, 13.6f, {text_x, std::floor(a.y + (h - ts.y) * 0.5f)},
                                           text_max_w, pal.text_muted, emp, pyrois::ui::ElideMode::End);
    }
    return clicked;
}

bool pyrois_gui_v9_selectable_card_compact(const char* id, const char* title, const char* subtitle,
                                           bool selected, float width_px,
                                           bool disabled, const char* disabled_reason) {
    const auto& m = pyrois::ui::metrics();
    const auto& pal = pyrois::ui::palette();
    const auto& f = pyrois::ui::fonts();
    const bool has_sub = (subtitle && subtitle[0] != '\0');
    const float h = m.px(has_sub ? 54.0f : 40.0f);
    const float w = std::max(1.0f, width_px);
    const ImVec2 a{std::floor(ImGui::GetCursorScreenPos().x), std::floor(ImGui::GetCursorScreenPos().y)};
    const ImVec2 b{a.x + w, a.y + h};
    const ImGuiID gid = ImGui::GetID(id && id[0] ? id : (title ? title : "scard_c"));
    bool clicked = false;
    ImGui::PushID(gid);
    if (!disabled) {
        clicked = ImGui::InvisibleButton("##scard_c", {w, h});
    } else {
        ImGui::Dummy({w, h});
    }
    const bool hovered = !disabled && ImGui::IsItemHovered();
    ImGui::PopID();
    if (hovered) ImGui::SetMouseCursor(ImGuiMouseCursor_Hand);
    if (disabled && disabled_reason) {
        pyrois::ui::attach_disabled_tooltip(disabled_reason);
    }

    const float ht = pyrois::ui::anim_pool().damp(pyrois::ui::motion(), gid ^ 0x89u, (hovered && !selected) ? 1.0f : 0.0f, 28.0f);
    const ImU32 base_card = pal.dark ? pyrois::ui::rgb(0x232B28) : pyrois::ui::rgb(0xFFFFFF);
    const ImU32 fill = disabled ? pal.disabled_bg : (selected ? pal.sel_bg : pyrois::ui::lerp_col(base_card, pal.bg_hover, ht));
    const ImU32 bd = disabled ? pal.disabled_bd : (selected ? pal.sel_bd : pal.border);
    const float r = m.px(8.0f);
    ImDrawList* dl = ImGui::GetWindowDrawList();
    dl->AddRectFilled(a, b, fill, r);
    dl->AddRect(a, b, bd, r, 0, selected ? 1.25f : 1.0f);

    if (selected) {
        const float bar_w = m.px(3.0f);
        dl->AddRectFilled({a.x + m.px(4.0f), a.y + m.px(9.0f)}, {a.x + m.px(4.0f) + bar_w, b.y - m.px(9.0f)}, pal.ink, bar_w * 0.5f);
    }

    const float check_reserve = selected ? m.px(24.0f) : m.px(10.0f);
    const float tx = a.x + m.px(selected ? 14.0f : 12.0f);
    const float max_tw = std::max(8.0f, (b.x - check_reserve) - tx);
    const ImU32 tc = disabled ? pal.disabled_fg : (selected ? pal.sel_fg : pal.text_primary);
    if (has_sub) {
        (void)pyrois::ui::draw_text_elided(dl, f.semi, 15.2f, {tx, a.y + m.px(8.0f)}, max_tw, tc, title ? title : "", pyrois::ui::ElideMode::End);
        (void)pyrois::ui::draw_text_elided(dl, f.body, 13.0f, {tx, a.y + m.px(30.0f)}, max_tw, disabled ? pal.disabled_fg : pal.text_secondary, subtitle, pyrois::ui::ElideMode::End);
    } else {
        const ImVec2 ts = pyrois::ui::measure_text(selected ? f.semi : f.body, 14.8f, title ? title : "");
        (void)pyrois::ui::draw_text_elided(dl, selected ? f.semi : f.body, 14.8f, {tx, a.y + (h - ts.y) * 0.5f}, max_tw, tc, title ? title : "", pyrois::ui::ElideMode::End);
    }

    if (selected) {
        const ImVec2 ck{b.x - m.px(14.0f), a.y + h * 0.5f};
        const float u = m.px(4.0f);
        const float th = std::max(1.6f, 1.8f * m.dpi_scale);
        dl->AddLine({ck.x - u * 1.0f, ck.y + u * 0.1f}, {ck.x - u * 0.2f, ck.y + u * 0.9f}, pal.ink, th);
        dl->AddLine({ck.x - u * 0.2f, ck.y + u * 0.9f}, {ck.x + u * 1.2f, ck.y - u * 0.9f}, pal.ink, th);
    }
    return clicked;
}

} // extern "C"
