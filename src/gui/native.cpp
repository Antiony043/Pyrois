#include <algorithm>
#include <cfloat>
#include <cstdio>
#include <cstring>

#include "imgui.h"
#include "imgui_impl_dx11.h"
#include "imgui_impl_win32.h"
#include "native.h"
#include "platform_internal.h"
#include "typography.h"
#include "ui_primitives.h"
#include "widgets_internal.h"

namespace {
struct UiHost {
    ImGuiContext* imgui = nullptr;
    ImFont* display_font = nullptr;
    ImFont* heading_font = nullptr;
    ImFont* body_font = nullptr;
    ImFont* console_font = nullptr;
    float nav_pitch = 0;
    int nav_row = 0;
    PyroisMenuAction menu_action = PYROIS_MENU_NONE;
    bool platform_ready = false;
    bool renderer_ready = false;
    bool light = true;
    bool reduced_motion = false;
};

// One UI host owns Dear ImGui state, fonts, and theme styling.
UiHost ui;

ImVec4 theme_color(unsigned light, unsigned dark) {
    const unsigned rgb = ui.light ? light : dark;
    return ImVec4(((rgb >> 16) & 255) / 255.f, ((rgb >> 8) & 255) / 255.f, (rgb & 255) / 255.f, 1.f);
}

void apply_dpi() {
    const float scale = pyrois_platform_dpi_scale();
    auto& style = ImGui::GetStyle();
    style = ImGuiStyle{};
    if (ui.light) ImGui::StyleColorsLight(); else ImGui::StyleColorsDark();
    auto* colors = style.Colors;
    colors[ImGuiCol_Text] = theme_color(0x1a1f1e, 0xedf2ef);
    colors[ImGuiCol_TextDisabled] = theme_color(0x76807c, 0x909e97);
    colors[ImGuiCol_WindowBg] = theme_color(0xf6f5f2, 0x1e2422);
    colors[ImGuiCol_ChildBg] = theme_color(0xffffff, 0x27302c);
    colors[ImGuiCol_PopupBg] = theme_color(0xffffff, 0x27302c);
    colors[ImGuiCol_MenuBarBg] = theme_color(0xffffff, 0x27302c);
    colors[ImGuiCol_Border] = theme_color(0xd8d8d4, 0x3f4c46);
    colors[ImGuiCol_Separator] = theme_color(0xe3e2de, 0x35413c);
    colors[ImGuiCol_FrameBg] = theme_color(0xffffff, 0x2d3733);
    colors[ImGuiCol_Button] = theme_color(0xffffff, 0x2d3733);
    colors[ImGuiCol_ButtonHovered] = theme_color(0xf0ede8, 0x36423d);
    colors[ImGuiCol_FrameBgHovered] = theme_color(0xf0ede8, 0x36423d);
    colors[ImGuiCol_ButtonActive] = theme_color(0xeae6df, 0x3f4d47);
    colors[ImGuiCol_FrameBgActive] = theme_color(0xeae6df, 0x3f4d47);
    colors[ImGuiCol_Header] = theme_color(0xfdf1eb, 0x4c3228);
    colors[ImGuiCol_HeaderHovered] = theme_color(0xf6ddd2, 0x573c31);
    colors[ImGuiCol_HeaderActive] = theme_color(0xf6ddd2, 0x573c31);
    colors[ImGuiCol_CheckMark] = theme_color(0xac3d23, 0xe7a186);
    colors[ImGuiCol_NavCursor] = theme_color(0xac3d23, 0xe7a186);
    colors[ImGuiCol_TextLink] = theme_color(0xac3d23, 0xe7a186);
    colors[ImGuiCol_CheckboxSelectedBg] = theme_color(0xffffff, 0x27302c);
    colors[ImGuiCol_ModalWindowDimBg] = ImVec4(0.f, 0.f, 0.f, ui.light ? .24f : .48f);
    colors[ImGuiCol_TextSelectedBg] = theme_color(0xfdf1eb, 0x4c3228);
    colors[ImGuiCol_TitleBg] = theme_color(0xf6f5f2, 0x171c1a);
    colors[ImGuiCol_TitleBgActive] = theme_color(0xf6f5f2, 0x171c1a);
    colors[ImGuiCol_ScrollbarBg] = ImVec4(0.f, 0.f, 0.f, 0.f);
    colors[ImGuiCol_ScrollbarGrab] = theme_color(0xc8c5be, 0x4c5b53);
    colors[ImGuiCol_ScrollbarGrabHovered] = theme_color(0xa3a098, 0x677a70);
    colors[ImGuiCol_ScrollbarGrabActive] = theme_color(0x7d7a73, 0x83968c);
    colors[ImGuiCol_SliderGrab] = theme_color(0xac3d23, 0xe7a186);
    colors[ImGuiCol_SliderGrabActive] = theme_color(0x96321b, 0xf0b49c);
    style.WindowPadding = ImVec2(16, 14);
    style.ItemSpacing = ImVec2(8, 8);
    style.ItemInnerSpacing = ImVec2(7, 5);
    style.FramePadding = ImVec2(10, 6.f);
    style.WindowRounding = 0;
    style.FrameRounding = 7;
    style.ChildRounding = 10;
    style.PopupRounding = 10;
    style.ScrollbarRounding = 3;
    style.GrabRounding = 4;
    style.ScrollbarSize = 7;
    style.GrabMinSize = 12;
    style.WindowBorderSize = 0;
    style.ChildBorderSize = 1;
    style.PopupBorderSize = style.FrameBorderSize = 1;
    style.ScaleAllSizes(scale);
    style.FontSizeBase = 14.5f;
    style.FontScaleDpi = scale;
    pyrois::ui::set_theme(!ui.light, scale);
    pyrois_platform_clear_dpi_dirty();
}

bool begin_form_row(const char* label) {
    ImGui::PushID(label);
    const float available = ImGui::GetContentRegionAvail().x;
    const bool stacked = available < ImGui::GetFontSize() * 18.0f;
    if (!ImGui::BeginTable("##form_row", stacked ? 1 : 2,
            ImGuiTableFlags_SizingStretchProp | ImGuiTableFlags_NoSavedSettings | ImGuiTableFlags_NoPadOuterX)) {
        ImGui::PopID();
        return false;
    }
    if (stacked) {
        // One value column fills the row; its weight must not depend on the
        // first frame's as-yet-empty contents (zero / zero with StretchProp).
        ImGui::TableSetupColumn("value", ImGuiTableColumnFlags_WidthStretch, 1.0f);
    } else {
        ImGui::TableSetupColumn("label", ImGuiTableColumnFlags_WidthFixed,
            std::min(available * 0.26f, 180.0f * ImGui::GetStyle().FontScaleDpi));
        ImGui::TableSetupColumn("value", ImGuiTableColumnFlags_WidthStretch, 1.0f);
    }
    ImGui::TableNextColumn();
    if (!stacked) ImGui::AlignTextToFramePadding();
    ImGui::PushTextWrapPos(0.0f);
    ImGui::TextUnformatted(label, std::strstr(label, "##"));
    ImGui::PopTextWrapPos();
    ImGui::TableNextColumn();
    ImGui::SetNextItemWidth(-FLT_MIN);
    return true;
}

void end_form_row() {
    ImGui::EndTable();
    ImGui::PopID();
}
} // namespace

ImFont* pyrois_display_font() { return ui.display_font ? ui.display_font : pyrois_heading_font(); }
ImFont* pyrois_heading_font() { return ui.heading_font ? ui.heading_font : ui.body_font; }
ImFont* pyrois_caption_font() { return ui.body_font; }
ImFont* pyrois_console_font() { return ui.console_font ? ui.console_font : ui.body_font; }

bool pyrois_gui_open(bool hidden) {
    if (!pyrois_platform_open(hidden)) return false;

    IMGUI_CHECKVERSION();
    ui.imgui = ImGui::CreateContext();
    auto& io = ImGui::GetIO();
    io.ConfigFlags |= ImGuiConfigFlags_NavEnableKeyboard;
    if (hidden) io.ConfigFlags = ImGuiConfigFlags_NoMouse | ImGuiConfigFlags_NoKeyboard | ImGuiConfigFlags_NoMouseCursorChange;
    // Pyrois keeps its own layout; disable imgui.ini/log files.
    io.IniFilename = nullptr;
    io.LogFilename = nullptr;
    apply_dpi();

    constexpr size_t windows_dir_capacity = 260;
    char windows_directory[windows_dir_capacity]{};
    if (!pyrois_platform_resolve_windows_fonts_dir(windows_directory, sizeof(windows_directory))) return false;
    char font_path[windows_dir_capacity + 32]{};
    auto add_ui_font = [&](const char* latin, const char* han, float size, float raster_mul = 1.05f) -> ImFont* {
        ImFontConfig config;
        config.Flags |= ImFontFlags_NoLoadError;
        config.PixelSnapH = true;
        config.OversampleH = 2;
        config.OversampleV = 2;
        config.RasterizerMultiply = raster_mul;
        std::snprintf(font_path, sizeof(font_path), "%s\\Fonts\\%s", windows_directory, latin);
        auto* first = io.Fonts->AddFontFromFileTTF(font_path, size, &config);
        config.MergeMode = first != nullptr;
        std::snprintf(font_path, sizeof(font_path), "%s\\Fonts\\%s", windows_directory, han);
        auto* merged = io.Fonts->AddFontFromFileTTF(font_path, size, &config);
        return merged ? merged : first;
    };
    auto pick_existing_font = [&](const char* const* candidates, size_t count, const char* fallback) -> const char* {
        for (size_t i = 0; i < count; ++i) {
            std::snprintf(font_path, sizeof(font_path), "%s\\Fonts\\%s", windows_directory, candidates[i]);
            if (pyrois_platform_file_exists(font_path)) return candidates[i];
        }
        return fallback;
    };
    ui.body_font = add_ui_font("segoeui.ttf", "msyh.ttc", 14.5f, 1.06f);
    if (!ui.body_font) return pyrois_platform_set_error("Cannot load Windows UI fonts.");
    io.FontDefault = ui.body_font;
    ui.heading_font = add_ui_font("segoeuib.ttf", "msyhbd.ttc", 16.5f, 1.04f);

    // Distinct, refined editorial display typeface for topbar page headings with safe OS fallbacks.
    const char* serif_han_candidates[] = {"STZHONGS.TTF", "NotoSerifSC-VF.ttf"};
    const char* display_han = pick_existing_font(serif_han_candidates, 2, nullptr);
    const char* display_latin = "segoeuib.ttf";
    if (display_han) {
        const char* serif_latin_candidates[] = {"georgiab.ttf", "cambriab.ttf", "segoeuib.ttf"};
        display_latin = pick_existing_font(serif_latin_candidates, 3, "segoeuib.ttf");
    } else {
        const char* modern_han_candidates[] = {"Dengb.ttf", "msyhbd.ttc"};
        const char* modern_latin_candidates[] = {"bahnschrift.ttf", "segoeuib.ttf"};
        display_han = pick_existing_font(modern_han_candidates, 2, "msyhbd.ttc");
        display_latin = pick_existing_font(modern_latin_candidates, 2, "segoeuib.ttf");
    }
    ui.display_font = add_ui_font(display_latin, display_han, 20.0f, 1.04f);

    const char* mono_candidates[] = {"CascadiaMono.ttf", "consola.ttf"};
    const char* mono = pick_existing_font(mono_candidates, 2, "consola.ttf");
    ui.console_font = add_ui_font(mono, "msyh.ttc", 14.0f, 1.05f);
    pyrois::ui::set_fonts(ui.body_font, ui.heading_font, ui.console_font, ui.display_font);

    ui.platform_ready = ImGui_ImplWin32_Init(pyrois_platform_window_handle());
    if (!ui.platform_ready) return pyrois_platform_fail("ImGui_ImplWin32_Init", pyrois_hresult_fail);
    ui.renderer_ready = ImGui_ImplDX11_Init(pyrois_platform_d3d_device(), pyrois_platform_d3d_context());
    if (!ui.renderer_ready) return pyrois_platform_fail("ImGui_ImplDX11_Init", pyrois_hresult_fail);
    if (!ImGui_ImplDX11_CreateDeviceObjects()) return pyrois_platform_fail("ImGui_ImplDX11_CreateDeviceObjects", pyrois_hresult_fail);
    pyrois_platform_show_window();
    return true;
}

void pyrois_gui_close() {
    pyrois_platform_remove_tray_icon();
    pyrois::ui::reset_state();
    if (ui.renderer_ready) ImGui_ImplDX11_Shutdown();
    if (ui.platform_ready) ImGui_ImplWin32_Shutdown();
    if (ui.imgui) ImGui::DestroyContext(ui.imgui);
    ui = UiHost{};
    pyrois_platform_close();
}

PyroisFrameResult pyrois_gui_begin_frame() {
    bool dpi_changed = false;
    const PyroisFrameResult frame = pyrois_platform_begin_frame(&dpi_changed);
    if (frame != PYROIS_FRAME_READY) return frame;
    if (dpi_changed) apply_dpi();
    ImGui_ImplDX11_NewFrame();
    ImGui_ImplWin32_NewFrame();
    ImGui::NewFrame();
    pyrois::ui::begin_frame(ImGui::GetIO(), ui.reduced_motion, pyrois_platform_system_reduced_motion());
    return PYROIS_FRAME_READY;
}

bool pyrois_gui_render() {
    if (!pyrois_platform_hidden_window_valid()) return false;
    pyrois_platform_set_animating(pyrois::ui::needs_repaint());
    ImGui::Render();
    constexpr float clear[] = {0.10f, 0.10f, 0.12f, 1.0f};
    if (!pyrois_platform_begin_render(clear)) return false;
    ImGui_ImplDX11_RenderDrawData(ImGui::GetDrawData());
    return pyrois_platform_present();
}

bool pyrois_gui_begin_workspace() {
    if (ImGui::IsKeyPressed(ImGuiKey_F1, false) && !ImGui::IsPopupOpen(nullptr, ImGuiPopupFlags_AnyPopup)) {
        ui.menu_action = PYROIS_MENU_ABOUT;
    }
    const auto* viewport = ImGui::GetMainViewport();
    ImGui::SetNextWindowPos(viewport->Pos);
    ImGui::SetNextWindowSize(viewport->Size);
    ImGui::PushStyleVar(ImGuiStyleVar_WindowRounding, 0.f);
    ImGui::PushStyleVar(ImGuiStyleVar_WindowPadding, ImVec2(0.f, 0.f));
    const bool visible = ImGui::Begin("Pyrois###Workspace", nullptr,
        ImGuiWindowFlags_NoTitleBar | ImGuiWindowFlags_NoResize | ImGuiWindowFlags_NoCollapse |
        ImGuiWindowFlags_NoMove | ImGuiWindowFlags_NoSavedSettings | ImGuiWindowFlags_NoScrollbar |
        ImGuiWindowFlags_NoScrollWithMouse | ImGuiWindowFlags_NoBringToFrontOnFocus);
    ImGui::PopStyleVar(2);
    return visible;
}

void pyrois_gui_end_workspace() { ImGui::End(); }

bool pyrois_gui_notification(const char* title, const char* message, bool ok, bool* first_draw, const char* scroll_hint, const char* dismiss) {
    // Confirmation dialogs and open selectors keep their normal stacking and hit testing.
    if (ImGui::IsPopupOpen(nullptr, ImGuiPopupFlags_AnyPopup)) return false;
    const auto& viewport = *ImGui::GetMainViewport();
    const auto& style = ImGui::GetStyle();
    const auto& pal = pyrois::ui::palette();
    const float scale = style.FontScaleDpi;
    const float sidebar_w = 200.f * scale;
    const float content_w = std::max(200.f * scale, viewport.WorkSize.x - sidebar_w);
    const char* end = ok ? std::strchr(message, '\n') : nullptr;
    const ImVec2 padding(14.f * scale, 9.f * scale);
    const float heading_width = ok ? 0.f : ImGui::CalcTextSize(title).x;
    const float preferred = 2 * padding.x + std::max(heading_width, ImGui::CalcTextSize(message, end).x) + 10.f * scale;
    const float width = std::min({ 420.f * scale, content_w * 0.78f, std::max(180.f * scale, preferred) });
    const float inner_width = width - 2 * padding.x;
    const float text_height = ImGui::CalcTextSize(message, end, false, inner_width).y;
    const float limit = 3 * ImGui::GetTextLineHeight();
    const bool scrollable = text_height > limit;
    const bool footer = !ok || scrollable;
    const float title_height = ok ? 0.f : ImGui::GetTextLineHeight() + style.ItemSpacing.y;
    const float height = 2 * padding.y + title_height + std::min(text_height, limit) +
        (footer ? ImGui::GetFrameHeight() + style.ItemSpacing.y : 0.f) + 2.f;
    auto& mctx = pyrois::ui::motion();
    auto& pool = pyrois::ui::anim_pool();
    const ImGuiID anim_id = ImGui::GetID("##action_feedback_alpha");
    if (*first_draw) pool.set_immediate(anim_id, mctx.should_snap() ? 1.0f : 0.0f, mctx.frame_index);
    const float toast_t = pool.damp(mctx, anim_id, 1.0f, 24.0f, 0.002f);
    const float slide_y = (1.0f - toast_t) * (8.0f * scale);
    // Anchor centered over the main workspace just above the 56px sticky footer so topbar
    // actions and footer primary buttons are never obscured.
    const float center_x = viewport.WorkPos.x + sidebar_w + content_w * 0.5f;
    const float bottom_y = viewport.WorkPos.y + viewport.WorkSize.y - 68.f * scale;
    ImGui::SetNextWindowPos(ImVec2(std::floor(center_x), std::floor(bottom_y + slide_y)), ImGuiCond_Always, ImVec2(0.5f, 1.0f));
    ImGui::SetNextWindowSize(ImVec2(width, height));
    ImGui::PushStyleVar(ImGuiStyleVar_Alpha, toast_t);
    ImGui::PushStyleColor(ImGuiCol_WindowBg, ImGui::ColorConvertU32ToFloat4(pal.bg_elevated));
    ImGui::PushStyleColor(ImGuiCol_Border, ImGui::ColorConvertU32ToFloat4(pal.border_strong));
    ImGui::PushStyleVar(ImGuiStyleVar_WindowBorderSize, 1.0f);
    ImGui::PushStyleVar(ImGuiStyleVar_WindowRounding, 9.f * scale);
    ImGui::PushStyleVar(ImGuiStyleVar_WindowPadding, padding);
    const bool shown = ImGui::Begin("###ActionFeedback", nullptr, ImGuiWindowFlags_NoDecoration | ImGuiWindowFlags_NoMove |
        ImGuiWindowFlags_NoSavedSettings | ImGuiWindowFlags_NoScrollWithMouse | ImGuiWindowFlags_NoFocusOnAppearing |
        (footer ? 0 : ImGuiWindowFlags_NoInputs));
    ImGui::PopStyleVar(4);
    ImGui::PopStyleColor(2);
    bool closed = false;
    if (shown) {
        ImGui::PushTextWrapPos(0);
        const auto accent = ok ? theme_color(0x256640, 0x7ec99b) : theme_color(0xa33626, 0xffac9b);
        if (!ok) {
            ImGui::PushStyleColor(ImGuiCol_Text, accent);
            ImGui::TextUnformatted(title);
            ImGui::PopStyleColor();
        }
        if (scrollable) {
            // This small child alone owns the wheel and scrollbar over long text.
            if (*first_draw) ImGui::SetNextWindowScroll(ImVec2(0, 0));
            if (ImGui::BeginChild("Details", ImVec2(0, limit), 0, ImGuiWindowFlags_AlwaysVerticalScrollbar)) {
                ImGui::PushTextWrapPos(0);
                ImGui::TextUnformatted(message, end);
                ImGui::PopTextWrapPos();
            }
            ImGui::EndChild();
            ImGui::AlignTextToFramePadding();
            ImGui::TextUnformatted(scroll_hint);
            ImGui::SameLine();
        } else {
            ImGui::TextUnformatted(message, end);
        }
        if (footer) {
            const float button_width = ImGui::CalcTextSize(dismiss).x + 2 * style.FramePadding.x;
            ImGui::SetCursorPosX(std::max(ImGui::GetCursorPosX(), width - padding.x - button_width));
            closed = ImGui::Button(dismiss);
        }
        const auto origin = ImGui::GetWindowPos();
        ImGui::GetWindowDrawList()->AddRectFilled(
            ImVec2(origin.x + 1.f, origin.y + 4.f * scale),
            ImVec2(origin.x + 4.5f * scale, origin.y + height - 4.f * scale),
            ImGui::GetColorU32(accent), 2.f * scale);
        ImGui::PopTextWrapPos();
        *first_draw = false;
    }
    ImGui::End();
    return closed;
}

PyroisMenuAction pyrois_gui_take_menu_action() {
    const auto action = ui.menu_action;
    ui.menu_action = PYROIS_MENU_NONE;
    return action;
}

bool pyrois_gui_begin_sidebar(int rows) {
    const float scale = ImGui::GetStyle().FontScaleDpi;
    const auto& pal = pyrois::ui::palette();
    ImGui::PushStyleColor(ImGuiCol_ChildBg, ImGui::ColorConvertU32ToFloat4(pal.bg_sidebar));
    ImGui::PushStyleVar(ImGuiStyleVar_ChildRounding, 0.0f);
    ImGui::PushStyleVar(ImGuiStyleVar_WindowPadding, ImVec2(0.0f, 0.0f));
    const bool visible = ImGui::BeginChild("Navigation", ImVec2(200 * scale, 0), 0,
        ImGuiWindowFlags_NoScrollbar | ImGuiWindowFlags_NoScrollWithMouse);
    ImGui::PopStyleVar(2);
    ImGui::PopStyleColor();
    const ImVec2 win_pos = ImGui::GetWindowPos();
    const ImVec2 win_sz = ImGui::GetWindowSize();
    ImDrawList* dl = ImGui::GetWindowDrawList();
    pyrois::ui::draw_hairline_v(dl, win_pos.x + win_sz.x - 1.0f, win_pos.y, win_pos.y + win_sz.y, false);

    ui.nav_row = 0;
    const int safe_rows = std::max(1, rows);
    ui.nav_pitch = std::min(44.f * scale, std::max(33.f * scale, (win_sz.y - (14.f + 50.f) * scale) / safe_rows));
    ImGui::SetCursorPos(ImVec2(12 * scale, 14 * scale));
    ImGui::PushTextWrapPos(0);
    return visible;
}

bool pyrois_gui_begin_v9_content(const char* id) {
    ImGui::SameLine(0, 0);
    const auto& pal = pyrois::ui::palette();
    ImGui::PushStyleColor(ImGuiCol_ChildBg, ImGui::ColorConvertU32ToFloat4(pal.bg_canvas));
    ImGui::PushStyleVar(ImGuiStyleVar_ChildRounding, 0.0f);
    ImGui::PushStyleVar(ImGuiStyleVar_WindowPadding, ImVec2(0.0f, 0.0f));
    const bool visible = ImGui::BeginChild(id, ImVec2(0, 0), 0,
        ImGuiWindowFlags_NoScrollbar | ImGuiWindowFlags_NoScrollWithMouse);
    ImGui::PopStyleVar(2);
    ImGui::PopStyleColor();
    ImGui::PushTextWrapPos(0);
    return visible;
}

void pyrois_gui_end_child() {
    ImGui::PopTextWrapPos();
    ImGui::EndChild();
}

bool pyrois_gui_navigation_item(const char* label, bool selected, PyroisNavRow row, bool has_ok_dot) {
    const float scale = ImGui::GetStyle().FontScaleDpi;
    const float y = 14.f * scale + ui.nav_row++ * ui.nav_pitch;
    ImGui::SetCursorPos({12 * scale, y});
    const float width = 176 * scale;
    const float row_h = ui.nav_pitch - 4.f * scale;
    const bool is_child = (row == PYROIS_NAV_CHILD || row == PYROIS_NAV_CHILD_LAST);
    const bool is_last_child = (row == PYROIS_NAV_CHILD_LAST);
    const int expand_state = (row == PYROIS_NAV_OPEN) ? 1 : (row == PYROIS_NAV_CLOSED ? -1 : 0);
    return pyrois::ui::sidebar_item(label, selected, is_child, expand_state, has_ok_dot, width, row_h, is_last_child);
}

void pyrois_gui_muted(const char* text) {
    ImGui::PushFont(pyrois_caption_font(), 13.5f);
    ImGui::PushStyleColor(ImGuiCol_Text, ImGui::GetStyle().Colors[ImGuiCol_TextDisabled]);
    ImGui::TextUnformatted(text);
    ImGui::PopStyleColor();
    ImGui::PopFont();
}

void pyrois_gui_sidebar_footer(const char* version) {
    const float scale = ImGui::GetStyle().FontScaleDpi;
    const float y = std::max(ImGui::GetCursorPosY() + 8 * scale, ImGui::GetWindowHeight() - 40 * scale);
    const ImVec2 origin = ImGui::GetWindowPos();
    const float line_y = origin.y + y - 8 * scale;
    pyrois::ui::draw_hairline_h(ImGui::GetWindowDrawList(), origin.x + 12 * scale, origin.x + ImGui::GetWindowWidth() - 12 * scale, line_y, true);
    ImGui::SetCursorPos(ImVec2(12 * scale, y));
    char footer_label[96]{};
    const bool english = pyrois_platform_is_english();
    std::snprintf(footer_label, sizeof(footer_label), "%s \xC2\xB7 %s###sidebar_about", version ? version : "", english ? "About" : "\xE5\x85\xB3\xE4\xBA\x8E");
    const float w = std::max(40.0f, ImGui::GetWindowWidth() - 24 * scale);
    const float h = 28 * scale;
    const ImVec2 a = ImGui::GetCursorScreenPos();
    const bool clicked = ImGui::InvisibleButton("##sidebar_about_btn", {w, h});
    const bool hovered = ImGui::IsItemHovered();
    const auto& pal = pyrois::ui::palette();
    const auto& fonts = pyrois::ui::fonts();
    const auto& metrics = pyrois::ui::metrics();
    if (hovered) {
        ImGui::GetWindowDrawList()->AddRectFilled(a, {a.x + w, a.y + h}, pal.bg_hover, metrics.px(6.0f));
    }
    pyrois::ui::draw_text_vc(ImGui::GetWindowDrawList(), fonts.body, metrics.fs_meta, a.x + 8 * scale, a.y, a.y + h,
                             hovered ? pal.text_primary : pal.text_muted, footer_label);
    if (clicked) ui.menu_action = PYROIS_MENU_ABOUT;
}

bool pyrois_gui_at_bottom() { return ImGui::GetScrollY() >= ImGui::GetScrollMaxY() - 2; }
void pyrois_gui_scroll_bottom() { ImGui::SetScrollHereY(1); }
void pyrois_gui_open_popup(const char* id) { ImGui::OpenPopup(id); }

bool pyrois_gui_begin_popup(const char* id) {
    ImGui::SetNextWindowSizeConstraints(ImVec2(ImGui::GetFontSize() * 25, 0), ImVec2(ImGui::GetFontSize() * 46, FLT_MAX));
    const bool visible = ImGui::BeginPopupModal(id, nullptr, ImGuiWindowFlags_AlwaysAutoResize);
    if (visible) ImGui::PushTextWrapPos(ImGui::GetFontSize() * 42);
    return visible;
}

void pyrois_gui_end_popup() { ImGui::PopTextWrapPos(); ImGui::EndPopup(); }
void pyrois_gui_close_popup() { ImGui::CloseCurrentPopup(); }

void pyrois_gui_set_theme(bool light) {
    if (ui.light != light) {
        ui.light = light;
        pyrois_platform_mark_dpi_dirty();
    }
}

void pyrois_gui_set_reduced_motion(bool reduced) {
    ui.reduced_motion = reduced;
}

void pyrois_gui_text(const char* text) { ImGui::TextUnformatted(text); }

void pyrois_gui_text_wrapped(const char* text, size_t length) {
    ImGui::PushTextWrapPos(0.0f);
    ImGui::TextUnformatted(text, text + length);
    ImGui::PopTextWrapPos();
}

void pyrois_gui_separator() { ImGui::Separator(); }
void pyrois_gui_same_line() { ImGui::SameLine(); }
void pyrois_gui_begin_disabled(bool disabled) { ImGui::BeginDisabled(disabled); }
void pyrois_gui_end_disabled() { ImGui::EndDisabled(); }

bool pyrois_gui_disclosure(const char* label) {
    const auto& colors = ImGui::GetStyle().Colors;
    ImGui::PushStyleColor(ImGuiCol_Header, colors[ImGuiCol_ChildBg]);
    ImGui::PushStyleColor(ImGuiCol_HeaderHovered, colors[ImGuiCol_FrameBgHovered]);
    ImGui::PushStyleColor(ImGuiCol_HeaderActive, colors[ImGuiCol_FrameBgActive]);
    const bool open = ImGui::CollapsingHeader(label);
    ImGui::PopStyleColor(3);
    return open;
}

bool pyrois_gui_input_text(const char* label, char* buffer, size_t capacity) {
    if (!begin_form_row(label)) return false;
    const bool changed = ImGui::InputText("##value", buffer, capacity);
    end_form_row();
    return changed;
}

bool pyrois_gui_input_password(const char* label, char* buffer, size_t capacity) {
    if (!begin_form_row(label)) return false;
    const bool changed = ImGui::InputText("##value", buffer, capacity, ImGuiInputTextFlags_Password);
    end_form_row();
    return changed;
}

bool pyrois_gui_selectable(const char* label, bool selected) {
    const bool chosen = ImGui::Selectable(label, selected);
    if (selected) ImGui::SetItemDefaultFocus();
    return chosen;
}

void pyrois_gui_checkbox(const char* label, bool* value) {
    const auto cursor = ImGui::GetCursorScreenPos();
    const auto last = ImGui::GetItemRectMax();
    const float width = pyrois_compact_checkbox_height() + ImGui::GetStyle().ItemInnerSpacing.x + ImGui::CalcTextSize(label, nullptr, true).x;
    if (cursor.x >= last.x && cursor.y < last.y && width > ImGui::GetContentRegionAvail().x) ImGui::NewLine();
    pyrois_compact_checkbox(label, value);
}

void pyrois_gui_picker_search(const char* hint, char* buffer, size_t capacity) {
    if (ImGui::IsWindowAppearing()) ImGui::SetKeyboardFocusHere();
    ImGui::SetNextItemWidth(-FLT_MIN);
    ImGui::InputTextWithHint("##search", hint, buffer, capacity);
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
    const float btn_h = std::max(pyrois_px(30.f), ImGui::GetFrameHeight());
    const bool visible = ImGui::BeginChild("DetailsBody", {0, -btn_h - pyrois_px(12)}, ImGuiChildFlags_NavFlattened);
    ImGui::PushTextWrapPos(0);
    return visible;
}

void pyrois_gui_set_clipboard_text(const char* text) { ImGui::SetClipboardText(text); }
const char* pyrois_gui_version() { return ImGui::GetVersion(); }
