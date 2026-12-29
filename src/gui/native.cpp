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
#include "widgets_internal.h"

namespace {
struct UiHost {
    ImGuiContext* imgui = nullptr;
    ImFont* heading_font = nullptr;
    ImFont* body_font = nullptr;
    ImFont* console_font = nullptr;
    float nav_pitch = 0;
    int nav_row = 0;
    PyroisMenuAction menu_action = PYROIS_MENU_NONE;
    bool platform_ready = false;
    bool renderer_ready = false;
    bool light = true;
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
    colors[ImGuiCol_Text] = theme_color(0x1f2524, 0xedf2ef);
    colors[ImGuiCol_TextDisabled] = theme_color(0x646e6b, 0xa5b2ab);
    colors[ImGuiCol_WindowBg] = theme_color(0xf3f1ed, 0x1e2422);
    colors[ImGuiCol_ChildBg] = theme_color(0xffffff, 0x252d2a);
    colors[ImGuiCol_PopupBg] = theme_color(0xffffff, 0x252d2a);
    colors[ImGuiCol_MenuBarBg] = theme_color(0xffffff, 0x252d2a);
    colors[ImGuiCol_Border] = theme_color(0xcfd3ce, 0x404e48);
    colors[ImGuiCol_Separator] = theme_color(0xdcded9, 0x37433e);
    colors[ImGuiCol_FrameBg] = theme_color(0xffffff, 0x303a36);
    colors[ImGuiCol_Button] = theme_color(0xffffff, 0x303a36);
    colors[ImGuiCol_ButtonHovered] = theme_color(0xf4eeea, 0x3b4741);
    colors[ImGuiCol_FrameBgHovered] = theme_color(0xf4eeea, 0x3b4741);
    colors[ImGuiCol_ButtonActive] = theme_color(0xebe2dc, 0x46544d);
    colors[ImGuiCol_FrameBgActive] = theme_color(0xebe2dc, 0x46544d);
    colors[ImGuiCol_Header] = theme_color(0xfbe3d9, 0x4c3228);
    colors[ImGuiCol_HeaderHovered] = theme_color(0xf2cbbc, 0x573c31);
    colors[ImGuiCol_HeaderActive] = theme_color(0xf2cbbc, 0x573c31);
    colors[ImGuiCol_CheckMark] = theme_color(0xb03f24, 0xe8a186);
    colors[ImGuiCol_NavCursor] = theme_color(0xb03f24, 0xe8a186);
    colors[ImGuiCol_TextLink] = theme_color(0xb03f24, 0xe8a186);
    colors[ImGuiCol_CheckboxSelectedBg] = theme_color(0xffffff, 0x252d2a);
    colors[ImGuiCol_ModalWindowDimBg] = ImVec4(0.f, 0.f, 0.f, ui.light ? .25f : .5f);
    colors[ImGuiCol_TextSelectedBg] = theme_color(0xfbe3d9, 0x4c3228);
    colors[ImGuiCol_TitleBg] = theme_color(0xf3f1ed, 0x1e2422);
    colors[ImGuiCol_TitleBgActive] = theme_color(0xf3f1ed, 0x1e2422);
    colors[ImGuiCol_ScrollbarBg] = theme_color(0xf3f1ed, 0x1e2422);
    colors[ImGuiCol_ScrollbarGrab] = theme_color(0xb2b9b5, 0x59675f);
    colors[ImGuiCol_ScrollbarGrabHovered] = theme_color(0x919e96, 0x74857b);
    colors[ImGuiCol_ScrollbarGrabActive] = theme_color(0x758279, 0x91a198);
    colors[ImGuiCol_SliderGrab] = theme_color(0xc38d75, 0x805843);
    colors[ImGuiCol_SliderGrabActive] = theme_color(0xbe886f, 0x895b47);
    style.WindowPadding = ImVec2(14, 12);
    style.ItemSpacing = ImVec2(8, 7);
    style.ItemInnerSpacing = ImVec2(7, 5);
    style.FramePadding = ImVec2(9, 5.f);
    style.WindowRounding = 4;
    style.FrameRounding = 3;
    style.ChildRounding = 3;
    style.PopupRounding = 4;
    style.ScrollbarRounding = 3;
    style.GrabRounding = 2;
    style.ScrollbarSize = 10;
    style.GrabMinSize = 12;
    style.WindowBorderSize = 0;
    style.ChildBorderSize = 1;
    style.PopupBorderSize = style.FrameBorderSize = 1;
    style.ScaleAllSizes(scale);
    style.FontSizeBase = 15.0f;
    style.FontScaleDpi = scale;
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
    auto add_ui_font = [&](const char* latin, const char* han, float size) -> ImFont* {
        ImFontConfig config;
        config.Flags |= ImFontFlags_NoLoadError;
        std::snprintf(font_path, sizeof(font_path), "%s\\Fonts\\%s", windows_directory, latin);
        auto* first = io.Fonts->AddFontFromFileTTF(font_path, size, &config);
        config.MergeMode = first != nullptr;
        std::snprintf(font_path, sizeof(font_path), "%s\\Fonts\\%s", windows_directory, han);
        auto* merged = io.Fonts->AddFontFromFileTTF(font_path, size, &config);
        return merged ? merged : first;
    };
    ui.body_font = add_ui_font("segoeui.ttf", "msyh.ttc", 15.f);
    if (!ui.body_font) return pyrois_platform_set_error("Cannot load Windows UI fonts.");
    io.FontDefault = ui.body_font;
    ui.heading_font = add_ui_font("segoeuib.ttf", "msyhbd.ttc", 21.f);
    std::snprintf(font_path, sizeof(font_path), "%s\\Fonts\\CascadiaMono.ttf", windows_directory);
    const char* mono = pyrois_platform_file_exists(font_path) ? "CascadiaMono.ttf" : "consola.ttf";
    ui.console_font = add_ui_font(mono, "msyh.ttc", 13.5f);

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
    return PYROIS_FRAME_READY;
}

bool pyrois_gui_render() {
    if (!pyrois_platform_hidden_window_valid()) return false;
    ImGui::Render();
    constexpr float clear[] = {0.10f, 0.10f, 0.12f, 1.0f};
    if (!pyrois_platform_begin_render(clear)) return false;
    ImGui_ImplDX11_RenderDrawData(ImGui::GetDrawData());
    return pyrois_platform_present();
}

bool pyrois_gui_begin_workspace() {
    const float scale = ImGui::GetStyle().FontScaleDpi;
    const bool english = pyrois_platform_is_english();
    float menu = ImGui::GetFrameHeight();
    ImGui::PushStyleVar(ImGuiStyleVar_FramePadding, ImVec2(10 * scale, 6 * scale));
    if (ImGui::BeginMainMenuBar()) {
        menu = ImGui::GetWindowHeight();
        if (ImGui::BeginMenu(english ? "File" : "文件")) {
            if (ImGui::MenuItem(english ? "Exit" : "退出", "Alt+F4")) pyrois_platform_request_close();
            ImGui::EndMenu();
        }
        if (ImGui::BeginMenu(english ? "Help" : "帮助")) {
            if (ImGui::MenuItem(english ? "About" : "关于", "F1")) ui.menu_action = PYROIS_MENU_ABOUT;
            ImGui::EndMenu();
        }
        ImGui::EndMainMenuBar();
    }
    ImGui::PopStyleVar();
    if (ImGui::IsKeyPressed(ImGuiKey_F1, false) && !ImGui::IsPopupOpen(nullptr, ImGuiPopupFlags_AnyPopup)) ui.menu_action = PYROIS_MENU_ABOUT;
    const auto* viewport = ImGui::GetMainViewport();
    ImGui::SetNextWindowPos(ImVec2(viewport->Pos.x, viewport->Pos.y + menu));
    ImGui::SetNextWindowSize(ImVec2(viewport->Size.x, viewport->Size.y - menu));
    ImGui::PushStyleVar(ImGuiStyleVar_WindowRounding, 0.f);
    const bool visible = ImGui::Begin("Pyrois###Workspace", nullptr,
        ImGuiWindowFlags_NoTitleBar | ImGuiWindowFlags_NoResize | ImGuiWindowFlags_NoCollapse |
        ImGuiWindowFlags_NoMove | ImGuiWindowFlags_NoSavedSettings | ImGuiWindowFlags_NoScrollbar |
        ImGuiWindowFlags_NoScrollWithMouse | ImGuiWindowFlags_NoBringToFrontOnFocus);
    ImGui::PopStyleVar();
    return visible;
}

void pyrois_gui_end_workspace() { ImGui::End(); }

bool pyrois_gui_notification(const char* title, const char* message, bool ok, bool* first_draw, const char* scroll_hint, const char* dismiss) {
    // Confirmation dialogs and open selectors keep their normal stacking and hit testing.
    if (ImGui::IsPopupOpen(nullptr, ImGuiPopupFlags_AnyPopup)) return false;
    const auto& viewport = *ImGui::GetMainViewport();
    const auto& style = ImGui::GetStyle();
    const float margin = 12.f * style.FontScaleDpi;
    const char* end = ok ? std::strchr(message, '\n') : nullptr;
    const ImVec2 padding(10.f * style.FontScaleDpi, 7.f * style.FontScaleDpi);
    const float heading_width = ok ? 0.f : ImGui::CalcTextSize(title).x;
    const float preferred = 2 * padding.x + std::max(heading_width, ImGui::CalcTextSize(message, end).x) + 2.f;
    const float width = std::min({ 310.f * style.FontScaleDpi, viewport.WorkSize.x * .60f, std::max(132.f * style.FontScaleDpi, preferred) });
    const float inner_width = width - 2 * padding.x;
    const float text_height = ImGui::CalcTextSize(message, end, false, inner_width).y;
    const float limit = 3 * ImGui::GetTextLineHeight();
    const bool scrollable = text_height > limit;
    const bool footer = !ok || scrollable;
    const float title_height = ok ? 0.f : ImGui::GetTextLineHeight() + style.ItemSpacing.y;
    const float height = 2 * padding.y + title_height + std::min(text_height, limit) +
        (footer ? ImGui::GetFrameHeight() + style.ItemSpacing.y : 0.f) + 2.f;
    ImGui::SetNextWindowPos(ImVec2(viewport.WorkPos.x + viewport.WorkSize.x - margin, viewport.WorkPos.y + margin), ImGuiCond_Always, ImVec2(1, 0));
    ImGui::SetNextWindowSize(ImVec2(width, height));
    ImGui::PushStyleColor(ImGuiCol_WindowBg, style.Colors[ImGuiCol_ChildBg]);
    ImGui::PushStyleVar(ImGuiStyleVar_WindowRounding, style.ChildRounding);
    ImGui::PushStyleVar(ImGuiStyleVar_WindowPadding, padding);
    const bool shown = ImGui::Begin("###ActionFeedback", nullptr, ImGuiWindowFlags_NoDecoration | ImGuiWindowFlags_NoMove |
        ImGuiWindowFlags_NoSavedSettings | ImGuiWindowFlags_NoScrollWithMouse | ImGuiWindowFlags_NoFocusOnAppearing |
        (footer ? 0 : ImGuiWindowFlags_NoInputs));
    ImGui::PopStyleVar(2);
    ImGui::PopStyleColor();
    bool closed = false;
    if (shown) {
        ImGui::PushTextWrapPos(0);
        const auto accent = ok ? theme_color(0x316349, 0xa1d6b5) : theme_color(0xa33626, 0xffac9b);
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
        } else {
            const auto origin = ImGui::GetWindowPos();
            ImGui::GetWindowDrawList()->AddRectFilled(origin, ImVec2(origin.x + 3.f * style.FontScaleDpi, origin.y + height), ImGui::GetColorU32(accent));
        }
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
    const bool visible = ImGui::BeginChild("Navigation", ImVec2(156 * scale, 0));
    ui.nav_row = 0;
    ui.nav_pitch = std::min(38.f * scale, std::max(ImGui::GetTextLineHeight() + 6 * scale, (ImGui::GetContentRegionAvail().y - 52 * scale) / rows));
    ImGui::SetCursorPos(ImVec2(10 * scale, 10 * scale));
    ImGui::PushTextWrapPos(0);
    return visible;
}

bool pyrois_gui_begin_content(const char* id) {
    ImGui::SameLine(0, 0);
    const float scale = ImGui::GetStyle().FontScaleDpi;
    ImGui::PushStyleVar(ImGuiStyleVar_WindowPadding, ImVec2(22 * scale, 18 * scale));
    const bool visible = ImGui::BeginChild(id, ImVec2(0, 0), ImGuiChildFlags_AlwaysUseWindowPadding);
    ImGui::PopStyleVar();
    ImGui::PushTextWrapPos(0);
    return visible;
}

void pyrois_gui_end_child() {
    ImGui::PopTextWrapPos();
    ImGui::EndChild();
}

bool pyrois_gui_navigation_item(const char* label, bool selected, PyroisNavRow row) {
    const auto& style = ImGui::GetStyle();
    const float scale = style.FontScaleDpi;
    const float indent = row == PYROIS_NAV_CHILD ? 18.f * scale : 0.f;
    const float y = 10.f * scale + ui.nav_row++ * ui.nav_pitch;
    ImGui::SetCursorPos({10 * scale, y});
    const ImVec2 lo = ImGui::GetCursorScreenPos();
    const float width = 136 * scale;
    const ImVec2 hi(lo.x + width, lo.y + ui.nav_pitch - 4.f * scale);
    const bool hovered = ImGui::IsMouseHoveringRect(lo, hi);
    auto* draw = ImGui::GetWindowDrawList();
    if (hovered || selected) draw->AddRectFilled(lo, hi, ImGui::GetColorU32(selected ? ImGuiCol_Header : ImGuiCol_FrameBgHovered), 3 * scale);
    if (selected) draw->AddRectFilled({lo.x + 1 * scale, lo.y + 5 * scale}, {lo.x + 3.5f * scale, hi.y - 5 * scale}, ImGui::GetColorU32(ImGuiCol_TextLink), 1.f * scale);
    const float spare = std::max(1.f, width - ImGui::CalcTextSize(label, nullptr, true).x);
    ImGui::PushStyleVar(ImGuiStyleVar_SelectableTextAlign, ImVec2(std::min(1.f, (10 * scale + indent) / spare), .5f));
    ImGui::PushStyleColor(ImGuiCol_Text, style.Colors[selected ? ImGuiCol_TextLink : hovered ? ImGuiCol_Text : ImGuiCol_TextDisabled]);
    ImGui::PushStyleColor(ImGuiCol_Header, ImU32(0));
    ImGui::PushStyleColor(ImGuiCol_HeaderHovered, ImU32(0));
    ImGui::PushStyleColor(ImGuiCol_HeaderActive, ImU32(0));
    const bool chosen = ImGui::Selectable(label, selected, 0, ImVec2(width, hi.y - lo.y));
    if (row == PYROIS_NAV_OPEN || row == PYROIS_NAV_CLOSED) {
        const ImVec2 c(hi.x - 12 * scale, (lo.y + hi.y) * .5f);
        const float r = 3.5f * scale;
        const auto ink = ImGui::GetColorU32(selected ? ImGuiCol_TextLink : ImGuiCol_TextDisabled);
        if (row == PYROIS_NAV_OPEN)
            draw->AddTriangleFilled({c.x - r, c.y - r / 2}, {c.x + r, c.y - r / 2}, {c.x, c.y + r}, ink);
        else
            draw->AddTriangleFilled({c.x - r / 2, c.y - r}, {c.x + r, c.y}, {c.x - r / 2, c.y + r}, ink);
    }
    ImGui::PopStyleColor(4);
    ImGui::PopStyleVar();
    return chosen;
}

void pyrois_gui_heading(const char* text) {
    ImGui::PushFont(pyrois_heading_font(), 21.f);
    ImGui::TextUnformatted(text);
    ImGui::PopFont();
}

void pyrois_gui_section_title(const char* text) {
    ImGui::PushFont(pyrois_heading_font(), 15.5f);
    ImGui::TextUnformatted(text);
    ImGui::PopFont();
}

void pyrois_gui_muted(const char* text) {
    ImGui::PushFont(pyrois_caption_font(), 13.f);
    ImGui::PushStyleColor(ImGuiCol_Text, ImGui::GetStyle().Colors[ImGuiCol_TextDisabled]);
    ImGui::TextUnformatted(text);
    ImGui::PopStyleColor();
    ImGui::PopFont();
}

void pyrois_gui_inline_muted(const char* text) {
    ImGui::AlignTextToFramePadding();
    pyrois_gui_muted(text);
}

void pyrois_gui_sidebar_footer(const char* version) {
    const float scale = ImGui::GetStyle().FontScaleDpi;
    const float y = std::max(ImGui::GetCursorPosY() + 8 * scale, ImGui::GetWindowHeight() - 28 * scale);
    const ImVec2 origin = ImGui::GetWindowPos();
    const float line_y = origin.y + y - 6 * scale;
    ImGui::GetWindowDrawList()->AddLine({origin.x + 12 * scale, line_y}, {origin.x + ImGui::GetWindowWidth() - 12 * scale, line_y}, ImGui::GetColorU32(ImGuiCol_Separator));
    ImGui::SetCursorPos(ImVec2(14 * scale, y));
    pyrois_gui_muted(version);
}

bool pyrois_gui_begin_card(const char* id, const char* title, const char* description) {
    const float scale = ImGui::GetStyle().FontScaleDpi;
    ImGui::PushStyleColor(ImGuiCol_ChildBg, theme_color(0xf7f5f1, 0x2a332f));
    ImGui::PushStyleColor(ImGuiCol_Border, theme_color(0xd4d2cc, 0x3f4c46));
    ImGui::PushStyleVar(ImGuiStyleVar_ChildRounding, 3.f * scale);
    ImGui::PushStyleVar(ImGuiStyleVar_WindowPadding, ImVec2(14 * scale, 12 * scale));
    const bool visible = ImGui::BeginChild(id, ImVec2(0, 0),
        ImGuiChildFlags_AutoResizeY | ImGuiChildFlags_AlwaysUseWindowPadding | ImGuiChildFlags_Borders | ImGuiChildFlags_NavFlattened,
        ImGuiWindowFlags_NoScrollbar | ImGuiWindowFlags_NoScrollWithMouse);
    ImGui::PopStyleVar(2);
    ImGui::PopStyleColor(2);
    ImGui::PushTextWrapPos(0.f);
    if (visible) {
        if (*title) pyrois_gui_section_title(title);
        if (*description) pyrois_gui_muted(description);
        if (*title || *description) ImGui::Dummy({0, 2 * scale});
    }
    return visible;
}

void pyrois_gui_end_card() { pyrois_gui_end_child(); }

bool pyrois_gui_begin_log(const char* id) {
    const bool visible = ImGui::BeginChild(id, ImVec2(0, ImGui::GetFontSize() * 18), ImGuiChildFlags_Borders);
    ImGui::PushTextWrapPos(0);
    return visible;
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

void pyrois_gui_slider_u8(const char* label, uint8_t* value, uint8_t min, uint8_t max) {
    if (!begin_form_row(label)) return;
    ImGui::SliderScalar("##value", ImGuiDataType_U8, value, &min, &max, "%u", ImGuiSliderFlags_AlwaysClamp);
    end_form_row();
}

void pyrois_gui_checkbox(const char* label, bool* value) {
    const auto cursor = ImGui::GetCursorScreenPos();
    const auto last = ImGui::GetItemRectMax();
    const float width = pyrois_compact_checkbox_height() + ImGui::GetStyle().ItemInnerSpacing.x + ImGui::CalcTextSize(label, nullptr, true).x;
    if (cursor.x >= last.x && cursor.y < last.y && width > ImGui::GetContentRegionAvail().x) ImGui::NewLine();
    pyrois_compact_checkbox(label, value);
}

void pyrois_gui_set_clipboard_text(const char* text) { ImGui::SetClipboardText(text); }
const char* pyrois_gui_version() { return ImGui::GetVersion(); }
