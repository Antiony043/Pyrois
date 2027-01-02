// SPDX-License-Identifier: AGPL-3.0-only
// Native C++17 Dear ImGui 1.93.0 primitive library for Pyrois.
// Provides palette tokens, 4-tier typography metrics, zero-allocation frame-time
// motion damping, smart UTF-8 text truncation, and interactive controls.
#pragma once

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>

#include "imgui.h"
#include "native.h"

namespace pyrois::ui {

constexpr ImU32 rgb(uint32_t hex, uint8_t alpha = 255) noexcept {
    return IM_COL32((hex >> 16) & 0xFFu, (hex >> 8) & 0xFFu, hex & 0xFFu, alpha);
}

// Typography scale (logical px) + page display heading and concentric corner radii.
struct Metrics {
    float dpi_scale = 1.0f;
    float fs_hero = 25.0f;
    float fs_page = 23.5f;
    float fs_title = 17.5f;
    float fs_body = 15.0f;
    float fs_meta = 13.8f;
    float fs_micro = 12.2f;

    float r_window = 12.0f;
    float r_panel = 10.0f;
    float r_segmented = 8.0f;
    float r_control = 7.0f;
    float r_inner = 5.0f;

    float px(float logical) const noexcept { return std::round(logical * dpi_scale); }
    float font_px(float logical) const noexcept { return std::max(11.5f, logical) * dpi_scale; }
};

struct Fonts {
    ImFont* body = nullptr;
    ImFont* semi = nullptr;
    ImFont* mono = nullptr;
    ImFont* display = nullptr;
    ImFont* rank = nullptr;
    ImFont* serif_display = nullptr;
    ImFont* italic_serif = nullptr;
};

struct Palette {
    bool dark = false;

    ImU32 bg_sidebar;
    ImU32 bg_canvas;
    ImU32 bg_card;
    ImU32 bg_well;
    ImU32 bg_hover;
    ImU32 bg_active;
    ImU32 bg_elevated;

    ImU32 border;
    ImU32 border_strong;
    ImU32 border_subtle;
    ImU32 tree_line;

    ImU32 text_primary;
    ImU32 text_secondary;
    ImU32 text_muted;

    ImU32 ink;
    ImU32 ink_hover;
    ImU32 ink_fg;

    ImU32 sel_bg;
    ImU32 sel_bd;
    ImU32 sel_fg;

    ImU32 focus;
    ImU32 focus_soft;
    ImU32 focus_bd;
    ImU32 focus_text;

    ImU32 ok;
    ImU32 ok_dot;
    ImU32 ok_bg;

    ImU32 warn;
    ImU32 warn_bg;
    ImU32 warn_bd;

    ImU32 err;
    ImU32 err_btn_fg;
    ImU32 err_bg;
    ImU32 err_bd;

    ImU32 rank_s;
    ImU32 rank_s_bg;
    ImU32 rank_s_bd;
    ImU32 rank_a;
    ImU32 rank_a_bg;
    ImU32 rank_a_bd;

    ImU32 chart_direct;
    ImU32 chart_anomaly;
    ImU32 pip_off;
    ImU32 skill_fill;
    ImU32 toggle_off;

    ImU32 disabled_bg;
    ImU32 disabled_fg;
    ImU32 disabled_bd;

    ImU32 shadow_lift;
};

Palette make_light_palette() noexcept;
Palette make_dark_palette() noexcept;

struct MotionContext {
    bool reduced_motion = false;
    bool instant_capture = false;
    bool low_fps_snap = false;
    float dt = 1.0f / 60.0f;
    uint32_t frame_index = 0;
    bool any_active = false;

    void begin_frame(const ImGuiIO& io, bool user_reduced, bool sys_reduced) noexcept {
        ++frame_index;
        any_active = false;
        reduced_motion = user_reduced || sys_reduced;
        const float raw = io.DeltaTime;
        low_fps_snap = (raw > 0.08f);
        dt = (raw > 0.0f && std::isfinite(raw)) ? std::min(raw, 0.05f) : (1.0f / 60.0f);
    }

    bool should_snap() const noexcept {
        return reduced_motion || instant_capture || low_fps_snap;
    }
};

struct AnimSlot {
    ImGuiID id = 0;
    float value = 0.0f;
    uint32_t last_used_frame = 0;
};

template <size_t Capacity = 96>
class AnimPool {
public:
    float damp(MotionContext& ctx, ImGuiID id, float target, float lambda, float eps = 0.002f) noexcept {
        AnimSlot& slot = find_or_init(id, target, ctx.frame_index);
        if (ctx.should_snap() || std::fabs(target - slot.value) <= eps) {
            slot.value = target;
            return target;
        }
        const float alpha = 1.0f - std::exp(-lambda * ctx.dt);
        slot.value += (target - slot.value) * alpha;
        if (std::fabs(target - slot.value) <= eps) {
            slot.value = target;
        } else {
            ctx.any_active = true;
        }
        return slot.value;
    }

    void set_immediate(ImGuiID id, float value, uint32_t frame) noexcept {
        AnimSlot& slot = find_or_init(id, value, frame);
        slot.value = value;
        slot.last_used_frame = frame;
    }

    void reset() noexcept {
        for (size_t i = 0; i < Capacity; ++i) slots_[i] = AnimSlot{};
    }

private:
    AnimSlot slots_[Capacity]{};

    AnimSlot& find_or_init(ImGuiID id, float initial, uint32_t frame) noexcept {
        size_t lru_idx = 0;
        uint32_t oldest = UINT32_MAX;
        for (size_t i = 0; i < Capacity; ++i) {
            if (slots_[i].id == id) {
                slots_[i].last_used_frame = frame;
                return slots_[i];
            }
            if (slots_[i].id == 0) {
                slots_[i] = AnimSlot{id, initial, frame};
                return slots_[i];
            }
            if (slots_[i].last_used_frame < oldest) {
                oldest = slots_[i].last_used_frame;
                lru_idx = i;
            }
        }
        slots_[lru_idx] = AnimSlot{id, initial, frame};
        return slots_[lru_idx];
    }
};

inline ImU32 lerp_col(ImU32 a, ImU32 b, float t) noexcept {
    t = std::clamp(t, 0.0f, 1.0f);
    auto mix = [t](int shift, ImU32 c0, ImU32 c1) -> ImU32 {
        const float v0 = static_cast<float>((c0 >> shift) & 0xFFu);
        const float v1 = static_cast<float>((c1 >> shift) & 0xFFu);
        return static_cast<ImU32>(std::lround(v0 + (v1 - v0) * t)) << shift;
    };
    return mix(0, a, b) | mix(8, a, b) | mix(16, a, b) | mix(24, a, b);
}

enum class ElideMode : uint8_t {
    End = 0,
    MiddlePath = 1,
    PinSuffix = 2,
    EdgeFade = 3,
};

struct ElideResult {
    bool truncated = false;
    float drawn_width = 0.0f;
};

enum class ButtonKind : uint8_t {
    Secondary = 0,
    Primary = 1,
    Selected = 2,
    Subtle = 3,
    Danger = 4,
    DangerGhost = 5,
    Disabled = 6,
};

enum class BadgeKind : uint8_t {
    Focus = 0,
    Warn = 1,
    Error = 2,
    Muted = 3,
    Outline = 4,
};

struct TableCol {
    const char* title;
    float frac;
    bool align_right;
};

// Process-wide UI primitive state owned by ui_primitives.cpp.
void set_theme(bool dark, float dpi_scale) noexcept;
void set_fonts(ImFont* body, ImFont* semi, ImFont* mono, ImFont* display = nullptr, ImFont* rank = nullptr, ImFont* serif_display = nullptr, ImFont* italic_serif = nullptr) noexcept;
void reset_state() noexcept;
void begin_frame(const ImGuiIO& io, bool user_reduced_motion, bool system_reduced_motion) noexcept;
bool needs_repaint() noexcept;
const Palette& palette() noexcept;
const Metrics& metrics() noexcept;
const Fonts& fonts() noexcept;
MotionContext& motion() noexcept;
AnimPool<96>& anim_pool() noexcept;

float readable_content_width(float available_width, float max_logical_width = 840.0f) noexcept;

// Typography and smart UTF-8 text truncation helpers.
ImVec2 measure_text(ImFont* font, float logical_sz, const char* text, const char* text_end = nullptr) noexcept;
void draw_text(ImDrawList* dl, ImFont* font, float logical_sz, ImVec2 pos, ImU32 col, const char* text, const char* text_end = nullptr) noexcept;
void draw_text_vc(ImDrawList* dl, ImFont* font, float logical_sz, float x, float y0, float y1, ImU32 col, const char* text) noexcept;
void draw_text_right_vc(ImDrawList* dl, ImFont* font, float logical_sz, float x_right, float y0, float y1, ImU32 col, const char* text) noexcept;
void draw_text_center(ImDrawList* dl, ImFont* font, float logical_sz, ImVec2 p0, ImVec2 p1, ImU32 col, const char* text) noexcept;

ElideResult draw_text_elided(ImDrawList* dl, ImFont* font, float logical_sz, ImVec2 pos, float max_w,
                             ImU32 col, const char* text, ElideMode mode,
                             const char* short_form = nullptr, const char* pin_suffix = nullptr,
                             ImU32 fade_bg_col = 0) noexcept;

ElideResult draw_list_elided(ImDrawList* dl, ImFont* font, float logical_sz, ImVec2 pos, float max_w,
                             ImU32 col, const char* const* items, int count, bool english) noexcept;

void attach_truncated_tooltip(bool truncated, const char* full_text) noexcept;
void attach_disabled_tooltip(const char* reason) noexcept;

// Surfaces & hairline rules.
void draw_hairline_card(ImDrawList* dl, ImVec2 p0, ImVec2 p1, float logical_r = 10.0f, bool elevated = false) noexcept;
void draw_soft_well(ImDrawList* dl, ImVec2 p0, ImVec2 p1, float logical_r = 10.0f) noexcept;
void draw_hairline_h(ImDrawList* dl, float x0, float x1, float y, bool subtle = false) noexcept;
void draw_hairline_v(ImDrawList* dl, float x, float y0, float y1, bool subtle = false) noexcept;
void draw_chevron_icon(ImDrawList* dl, ImVec2 center, float logical_size, ImU32 col, bool open = true) noexcept;

// Interactive controls built on Dear ImGui hit-testing and ImDrawList.
bool button(const char* id, const char* label, ButtonKind kind,
            float min_logical_w = 0.0f, float logical_h = 30.0f,
            const char* disabled_reason = nullptr) noexcept;

bool segmented_control(const char* id, const char* const* labels, int count, int* active_idx,
                       float logical_h = 28.0f, float fixed_width_px = 0.0f,
                       bool disabled = false, const char* disabled_reason = nullptr) noexcept;

bool toggle_switch(const char* id, const char* label, bool* value,
                   bool disabled = false, const char* disabled_reason = nullptr,
                   float row_h_logical = 22.0f) noexcept;

bool direct_select_bar(const char* id, const char* const* labels, int count, int* active_idx,
                       bool dirty, float logical_h = 28.0f) noexcept;

bool mindscape_rail(const char* id, int* value, int base_value, float width_px) noexcept;

bool number_stepper(const char* id, int* value, int min_v, int max_v, int base_v,
                    int step_fast, float width_px, bool disabled = false,
                    const char* disabled_reason = nullptr) noexcept;

float badge(const char* label, BadgeKind kind) noexcept;
void rank_badge(char rank, float logical_sz = 24.0f) noexcept;

bool combo_trigger(const char* id, const char* preview_text, float width_px, float logical_h = 30.0f,
                   bool disabled = false, const char* disabled_reason = nullptr) noexcept;

void skill_bar_card(const char* id, const char* skill_name, int* level, int base_level,
                    ImVec2 p0, ImVec2 p1, bool disabled = false) noexcept;

void dual_proportion_bar(const char* id, float direct_ratio, float width_px, float logical_h = 10.0f,
                         const char* tooltip = nullptr) noexcept;

float table_header(ImDrawList* dl, ImVec2 p0, float width_px, const TableCol* cols, int col_count) noexcept;
float table_row(ImDrawList* dl, ImVec2 p0, float width_px, float logical_h,
                const TableCol* cols, const char* const* cells, int col_count,
                bool active, bool mono_numeric = true) noexcept;

bool sidebar_item(const char* label, bool active, bool is_child, int expand_state,
                  bool has_ok_dot, float width_px, float row_h_px, bool is_last_child = false,
                  const char* tag = nullptr) noexcept;

bool begin_sticky_footer(const char* id, float logical_h = 56.0f) noexcept;
void end_sticky_footer() noexcept;

void stat_pill(const char* label, const char* roll_tag, const char* value,
               bool highlighted, float width_px, float logical_h = 34.0f) noexcept;

} // namespace pyrois::ui
