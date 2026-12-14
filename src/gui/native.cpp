#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#define UNICODE
#define _UNICODE
#include <windows.h>
#include <commdlg.h>
#include <shellapi.h>
#include <d3d11.h>
#include <cstdio>
#include <cwchar>
#include <cstring>
#include <algorithm>

#include "imgui.h"
#include "imgui_impl_dx11.h"
#include "imgui_impl_win32.h"
#include "native.h"
#include "typography.h"
#include "widgets_internal.h"

extern IMGUI_IMPL_API LRESULT ImGui_ImplWin32_WndProcHandler(HWND, UINT, WPARAM, LPARAM);

namespace {
constexpr wchar_t window_class[] = L"PyroisMainWindow";
constexpr UINT service_update_message = WM_APP + 1;
constexpr UINT tray_message = WM_APP + 2;
constexpr WORD application_icon = 101;

struct Host {
    HINSTANCE instance = nullptr;
    HWND window = nullptr;
    DWORD thread_id = 0;
    ID3D11Device* device = nullptr;
    ID3D11DeviceContext* device_context = nullptr;
    IDXGISwapChain* swap_chain = nullptr;
    ID3D11RenderTargetView* render_target = nullptr;
    ImGuiContext* imgui = nullptr;
    ImFont* heading_font = nullptr;
    ImFont* body_font = nullptr;
    ImFont* console_font = nullptr;
    float nav_pitch = 0;
    int nav_row = 0;
    PyroisMenuAction menu_action = PYROIS_MENU_NONE;
    UINT resize_width = 0;
    UINT resize_height = 0;
    UINT taskbar_created_message = 0;
    bool class_registered = false;
    bool platform_ready = false;
    bool renderer_ready = false;
    bool dpi_changed = false;
    bool occluded = false;
    bool hidden = false;
    bool close_requested = false;
    bool exit_requested = false;
    bool tray_visible = false;
    bool tray_hidden = false;
    bool light = true;
    bool english = false;
    char error[512]{};
};

// One application host owns the native resources; Zig closes it on every exit.
Host host;

bool fail(const char* operation, HRESULT result) {
    std::snprintf(host.error, sizeof(host.error), "%s failed (code 0x%08lX).", operation,
        static_cast<unsigned long>(result));
    return false;
}

bool hidden_window_valid() {
    if (!host.hidden || !host.window || (GetWindowLongPtrW(host.window, GWL_STYLE) & WS_VISIBLE) != 0 ||
        GetForegroundWindow() == host.window)
        return fail("Hidden window invariant", E_UNEXPECTED);
    return true;
}

bool create_render_target() {
    ID3D11Texture2D* buffer = nullptr;
    HRESULT result = host.swap_chain->GetBuffer(0, IID_PPV_ARGS(&buffer));
    if (FAILED(result)) return fail("GetBuffer", result);
    result = host.device->CreateRenderTargetView(buffer, nullptr, &host.render_target);
    buffer->Release();
    if (FAILED(result)) return fail("CreateRenderTargetView", result);
    return true;
}

ImVec4 theme_color(unsigned light, unsigned dark) {
    const unsigned rgb = host.light ? light : dark;
    return ImVec4(((rgb >> 16) & 255) / 255.f, ((rgb >> 8) & 255) / 255.f, (rgb & 255) / 255.f, 1.f);
}

void apply_dpi() {
    const float scale = ImGui_ImplWin32_GetDpiScaleForHwnd(host.window);
    auto& style = ImGui::GetStyle();
    style = ImGuiStyle{};
    if (host.light) ImGui::StyleColorsLight(); else ImGui::StyleColorsDark();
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
    colors[ImGuiCol_ModalWindowDimBg] = ImVec4(0.f, 0.f, 0.f, host.light ? .25f : .5f);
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
    host.dpi_changed = false;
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

bool add_tray_icon(HWND window) {
    NOTIFYICONDATAW icon{};
    icon.cbSize = sizeof(icon);
    icon.hWnd = window;
    icon.uID = 1;
    icon.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
    icon.uCallbackMessage = tray_message;
    icon.hIcon = LoadIconW(host.instance, MAKEINTRESOURCEW(application_icon));
    std::swprintf(icon.szTip, 128, L"Pyrois");
    return Shell_NotifyIconW(NIM_ADD, &icon) != FALSE;
}

LRESULT WINAPI window_proc(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
    if (host.hidden && message == tray_message) return 0;
    if (host.hidden && message == WM_MOUSEACTIVATE) return MA_NOACTIVATE;
    if (ImGui_ImplWin32_WndProcHandler(window, message, wparam, lparam)) return 1;
    if (host.taskbar_created_message != 0 && message == host.taskbar_created_message) {
        if (host.tray_visible && !host.hidden) {
            if (!add_tray_icon(window)) {
                host.tray_visible = false;
                if (host.tray_hidden) {
                    host.tray_hidden = false;
                    ShowWindow(window, IsZoomed(window) ? SW_SHOWMAXIMIZED : SW_RESTORE);
                    SetForegroundWindow(window);
                }
            }
        }
        return 0;
    }
    switch (message) {
    case tray_message:
        if (lparam == WM_LBUTTONDBLCLK || lparam == WM_LBUTTONUP) {
            host.tray_hidden = false;
            ShowWindow(window, IsZoomed(window) ? SW_SHOWMAXIMIZED : SW_RESTORE);
            SetForegroundWindow(window);
        } else if (lparam == WM_RBUTTONUP || lparam == WM_CONTEXTMENU) {
            HMENU menu = CreatePopupMenu();
            if (!menu) return 0;
            AppendMenuW(menu, MF_STRING, 1, host.english ? L"Show Pyrois" : L"显示 Pyrois");
            AppendMenuW(menu, MF_STRING, 2, host.english ? L"Exit..." : L"退出…");
            POINT point{};
            GetCursorPos(&point);
            SetForegroundWindow(window);
            const UINT choice = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON,
                point.x, point.y, 0, window, nullptr);
            DestroyMenu(menu);
            if (choice == 1 || choice == 2) {
                host.tray_hidden = false;
                ShowWindow(window, IsZoomed(window) ? SW_SHOWMAXIMIZED : SW_RESTORE);
                SetForegroundWindow(window);
                if (choice == 2) host.exit_requested = true;
            }
            PostMessageW(window, WM_NULL, 0, 0);
        }
        return 0;
    case WM_GETMINMAXINFO: {
        auto* limits = reinterpret_cast<MINMAXINFO*>(lparam);
        const float scale = ImGui_ImplWin32_GetDpiScaleForHwnd(window);
        limits->ptMinTrackSize = POINT{static_cast<LONG>(640 * scale), static_cast<LONG>(480 * scale)};
        return 0;
    }
    case WM_CLOSE:
        host.close_requested = true;
        return 0;
    case WM_SIZE:
        if (wparam != SIZE_MINIMIZED) {
            host.resize_width = LOWORD(lparam);
            host.resize_height = HIWORD(lparam);
        }
        return 0;
    case WM_DPICHANGED: {
        const auto* rect = reinterpret_cast<const RECT*>(lparam);
        SetWindowPos(window, nullptr, rect->left, rect->top,
            rect->right - rect->left, rect->bottom - rect->top,
            SWP_NOZORDER | SWP_NOACTIVATE);
        host.dpi_changed = true;
        return 0;
    }
    case WM_SYSCOMMAND:
        if ((wparam & 0xfff0) == SC_KEYMENU) return 0;
        break;
    case WM_DESTROY:
        if (host.tray_visible) {
            NOTIFYICONDATAW icon{};
            icon.cbSize = sizeof(icon);
            icon.hWnd = window;
            icon.uID = 1;
            Shell_NotifyIconW(NIM_DELETE, &icon);
            host.tray_visible = false;
        }
        host.window = nullptr;
        PostQuitMessage(0);
        return 0;
    }
    return DefWindowProcW(window, message, wparam, lparam);
}
} // namespace

ImFont* pyrois_heading_font() { return host.heading_font ? host.heading_font : host.body_font; }
ImFont* pyrois_caption_font() { return host.body_font; }
ImFont* pyrois_console_font() { return host.console_font ? host.console_font : host.body_font; }


bool pyrois_gui_open(bool hidden) {
    host.hidden = hidden;
    host.thread_id = GetCurrentThreadId();
    host.instance = GetModuleHandleW(nullptr);
    WNDCLASSEXW cls{};
    cls.cbSize = sizeof(cls);
    cls.style = CS_CLASSDC;
    cls.lpfnWndProc = window_proc;
    cls.hInstance = host.instance;
    cls.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    // LoadIcon returns a shared resource; the module retains its lifetime.
    cls.hIcon = LoadIconW(host.instance, MAKEINTRESOURCEW(application_icon));
    if (!cls.hIcon) return fail("LoadIconW", HRESULT_FROM_WIN32(GetLastError()));
    cls.hIconSm = cls.hIcon;
    cls.lpszClassName = window_class;
    if (!RegisterClassExW(&cls)) return fail("RegisterClassExW", HRESULT_FROM_WIN32(GetLastError()));
    host.class_registered = true;
    host.window = CreateWindowExW(hidden ? WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW : 0, window_class, L"Pyrois",
        WS_OVERLAPPEDWINDOW, CW_USEDEFAULT, CW_USEDEFAULT, 1280, 800,
        nullptr, nullptr, host.instance, nullptr);
    if (!host.window) return fail("CreateWindowExW", HRESULT_FROM_WIN32(GetLastError()));
    host.taskbar_created_message = hidden ? 0 : RegisterWindowMessageW(L"TaskbarCreated");
    if (hidden && !hidden_window_valid()) return false;

    DXGI_SWAP_CHAIN_DESC swap{};
    swap.BufferCount = 2;
    swap.BufferDesc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
    swap.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
    swap.OutputWindow = host.window;
    swap.SampleDesc.Count = 1;
    swap.Windowed = TRUE;
    swap.SwapEffect = DXGI_SWAP_EFFECT_DISCARD;
    const D3D_FEATURE_LEVEL levels[] = {D3D_FEATURE_LEVEL_11_0, D3D_FEATURE_LEVEL_10_0};
    const HRESULT result = D3D11CreateDeviceAndSwapChain(nullptr, D3D_DRIVER_TYPE_HARDWARE,
        nullptr, 0, levels, 2, D3D11_SDK_VERSION, &swap,
        &host.swap_chain, &host.device, nullptr, &host.device_context);
    if (FAILED(result)) return fail("D3D11CreateDeviceAndSwapChain", result);
    if (!create_render_target()) return false;
    host.resize_width = host.resize_height = 0;

    IMGUI_CHECKVERSION();
    host.imgui = ImGui::CreateContext();
    auto& io = ImGui::GetIO();
    io.ConfigFlags |= ImGuiConfigFlags_NavEnableKeyboard;
    if (hidden) io.ConfigFlags = ImGuiConfigFlags_NoMouse | ImGuiConfigFlags_NoKeyboard | ImGuiConfigFlags_NoMouseCursorChange;
    // Pyrois keeps its own layout; disable imgui.ini/log files.
    io.IniFilename = nullptr;
    io.LogFilename = nullptr;
    apply_dpi();

    char windows_directory[MAX_PATH]{};
    const UINT length = GetWindowsDirectoryA(windows_directory, MAX_PATH);
    if (length == 0) return fail("GetWindowsDirectoryA", HRESULT_FROM_WIN32(GetLastError()));
    if (length >= MAX_PATH) {
        std::snprintf(host.error, sizeof(host.error), "Windows directory path exceeds the font path buffer.");
        return false;
    }
    char font_path[MAX_PATH + 32]{};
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
    host.body_font = add_ui_font("segoeui.ttf", "msyh.ttc", 15.f);
    if (!host.body_font) { std::snprintf(host.error, sizeof(host.error), "Cannot load Windows UI fonts."); return false; }
    io.FontDefault = host.body_font;
    host.heading_font = add_ui_font("segoeuib.ttf", "msyhbd.ttc", 21.f);
    std::snprintf(font_path, sizeof(font_path), "%s\\Fonts\\CascadiaMono.ttf", windows_directory);
    const char* mono = GetFileAttributesA(font_path) != INVALID_FILE_ATTRIBUTES ? "CascadiaMono.ttf" : "consola.ttf";
    host.console_font = add_ui_font(mono, "msyh.ttc", 13.5f);

    host.platform_ready = ImGui_ImplWin32_Init(host.window);
    if (!host.platform_ready) return fail("ImGui_ImplWin32_Init", E_FAIL);
    host.renderer_ready = ImGui_ImplDX11_Init(host.device, host.device_context);
    if (!host.renderer_ready) return fail("ImGui_ImplDX11_Init", E_FAIL);
    if (!ImGui_ImplDX11_CreateDeviceObjects()) return fail("ImGui_ImplDX11_CreateDeviceObjects", E_FAIL);
    if (!hidden) {
        ShowWindow(host.window, SW_SHOWDEFAULT);
        UpdateWindow(host.window);
    }
    return true;
}

void pyrois_gui_close() {
    if (host.tray_visible) {
        NOTIFYICONDATAW icon{};
        icon.cbSize = sizeof(icon);
        icon.hWnd = host.window;
        icon.uID = 1;
        Shell_NotifyIconW(NIM_DELETE, &icon);
        host.tray_visible = false;
    }
    if (host.renderer_ready) ImGui_ImplDX11_Shutdown();
    if (host.platform_ready) ImGui_ImplWin32_Shutdown();
    if (host.imgui) ImGui::DestroyContext(host.imgui);
    if (host.render_target) host.render_target->Release();
    if (host.swap_chain) host.swap_chain->Release();
    if (host.device_context) host.device_context->Release();
    if (host.device) host.device->Release();
    if (host.window) DestroyWindow(host.window);
    if (host.class_registered) UnregisterClassW(window_class, host.instance);
    host = Host{};
}

PyroisFrameResult pyrois_gui_begin_frame() {
    if (host.hidden && !hidden_window_valid()) return PYROIS_FRAME_FAILED;
    for (;;) {
        bool awakened = false;
        MSG message{};
        while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
            if (message.message == WM_QUIT) return PYROIS_FRAME_CLOSED;
            if (message.message == service_update_message) awakened = true;
            TranslateMessage(&message);
            DispatchMessageW(&message);
        }
        if (host.close_requested || host.exit_requested) return PYROIS_FRAME_IDLE;
        if (IsIconic(host.window) || host.tray_hidden) {
            // Return to Zig after a wake so minimized stop completion is observed.
            if (!awakened) MsgWaitForMultipleObjectsEx(0, nullptr, 250, QS_ALLINPUT, MWMO_INPUTAVAILABLE);
            return PYROIS_FRAME_IDLE;
        }
        if (host.occluded && host.swap_chain->Present(0, DXGI_PRESENT_TEST) == DXGI_STATUS_OCCLUDED) {
            if (!awakened) MsgWaitForMultipleObjectsEx(0, nullptr, 10, QS_ALLINPUT, MWMO_INPUTAVAILABLE);
            return PYROIS_FRAME_IDLE;
        }
        host.occluded = false;
        if (host.resize_width != 0 && host.resize_height != 0) {
            host.device_context->OMSetRenderTargets(0, nullptr, nullptr);
            if (host.render_target) {
                host.render_target->Release();
                host.render_target = nullptr;
            }
            const HRESULT result = host.swap_chain->ResizeBuffers(0,
                host.resize_width, host.resize_height, DXGI_FORMAT_UNKNOWN, 0);
            if (FAILED(result)) {
                fail("ResizeBuffers", result);
                return PYROIS_FRAME_FAILED;
            }
            if (!create_render_target()) return PYROIS_FRAME_FAILED;
            host.resize_width = host.resize_height = 0;
        }
        if (host.dpi_changed) apply_dpi();
        ImGui_ImplDX11_NewFrame();
        ImGui_ImplWin32_NewFrame();
        ImGui::NewFrame();
        return PYROIS_FRAME_READY;
    }
}

bool pyrois_gui_render() {
    if (host.hidden && !hidden_window_valid()) return false;
    ImGui::Render();
    constexpr float clear[] = {0.10f, 0.10f, 0.12f, 1.0f};
    host.device_context->OMSetRenderTargets(1, &host.render_target, nullptr);
    host.device_context->ClearRenderTargetView(host.render_target, clear);
    ImGui_ImplDX11_RenderDrawData(ImGui::GetDrawData());
    const HRESULT result = host.swap_chain->Present(1, 0);
    if (FAILED(result)) return fail("Present", result);
    host.occluded = !host.hidden && result == DXGI_STATUS_OCCLUDED;
    return true;
}

bool pyrois_gui_begin_workspace() {
    const float scale = ImGui::GetStyle().FontScaleDpi;
    float menu = ImGui::GetFrameHeight();
    ImGui::PushStyleVar(ImGuiStyleVar_FramePadding, ImVec2(10 * scale, 6 * scale));
    if (ImGui::BeginMainMenuBar()) {
        menu = ImGui::GetWindowHeight();
        if (ImGui::BeginMenu(host.english ? "File" : "文件")) {
            if (ImGui::MenuItem(host.english ? "Exit" : "退出", "Alt+F4")) host.close_requested = true;
            ImGui::EndMenu();
        }
        if (ImGui::BeginMenu(host.english ? "Help" : "帮助")) {
            if (ImGui::MenuItem(host.english ? "About" : "关于", "F1")) host.menu_action = PYROIS_MENU_ABOUT;
            ImGui::EndMenu();
        }
        ImGui::EndMainMenuBar();
    }
    ImGui::PopStyleVar();
    if (ImGui::IsKeyPressed(ImGuiKey_F1, false) && !ImGui::IsPopupOpen(nullptr, ImGuiPopupFlags_AnyPopup)) host.menu_action = PYROIS_MENU_ABOUT;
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
    const auto action = host.menu_action;
    host.menu_action = PYROIS_MENU_NONE;
    return action;
}

bool pyrois_gui_begin_sidebar(int rows) {
    const float scale = ImGui::GetStyle().FontScaleDpi;
    const bool visible = ImGui::BeginChild("Navigation", ImVec2(156 * scale, 0));
    host.nav_row = 0;
    host.nav_pitch = std::min(38.f * scale, std::max(ImGui::GetTextLineHeight() + 6 * scale, (ImGui::GetContentRegionAvail().y - 52 * scale) / rows));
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
    const float y = 10.f * scale + host.nav_row++ * host.nav_pitch;
    ImGui::SetCursorPos({10 * scale, y});
    const ImVec2 lo = ImGui::GetCursorScreenPos();
    const float width = 136 * scale;
    const ImVec2 hi(lo.x + width, lo.y + host.nav_pitch - 4.f * scale);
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
void pyrois_gui_set_theme(bool light) { if (host.light != light) { host.light = light; host.dpi_changed = true; } }
bool pyrois_gui_system_chinese() { return PRIMARYLANGID(GetUserDefaultUILanguage()) == LANG_CHINESE; }
void pyrois_gui_set_language(bool english) { host.english = english; }
bool pyrois_gui_get_geometry(PyroisGeometry* geometry) {
    WINDOWPLACEMENT placement{};
    placement.length = sizeof(placement);
    if (!GetWindowPlacement(host.window, &placement)) return false;
    RECT rect = placement.rcNormalPosition;
    // WINDOWPLACEMENT stores workspace coordinates; persisted coordinates are
    // screen coordinates so a taskbar on the top/left does not cause drift.
    MONITORINFO monitor{};
    monitor.cbSize = sizeof(monitor);
    if (GetMonitorInfoW(MonitorFromWindow(host.window, MONITOR_DEFAULTTONEAREST), &monitor)) {
        OffsetRect(&rect, monitor.rcWork.left - monitor.rcMonitor.left,
            monitor.rcWork.top - monitor.rcMonitor.top);
    }
    *geometry = PyroisGeometry{rect.left, rect.top, rect.right - rect.left, rect.bottom - rect.top,
        placement.showCmd == SW_SHOWMAXIMIZED || (placement.flags & WPF_RESTORETOMAXIMIZED) != 0, true};
    return true;
}
void pyrois_gui_set_geometry(const PyroisGeometry* geometry) {
    if (host.hidden) return;
    if (!geometry->valid) return;
    RECT rect{geometry->x, geometry->y, geometry->x + geometry->width, geometry->y + geometry->height};
    const HMONITOR monitor = MonitorFromRect(&rect, MONITOR_DEFAULTTONEAREST);
    MONITORINFO info{};
    info.cbSize = sizeof(info);
    if (!GetMonitorInfoW(monitor, &info)) return;
    const LONG width = std::min<LONG>(geometry->width, info.rcWork.right - info.rcWork.left);
    const LONG height = std::min<LONG>(geometry->height, info.rcWork.bottom - info.rcWork.top);
    const LONG x = std::max<LONG>(info.rcWork.left, std::min<LONG>(geometry->x, info.rcWork.right - width));
    const LONG y = std::max<LONG>(info.rcWork.top, std::min<LONG>(geometry->y, info.rcWork.bottom - height));
    SetWindowPos(host.window, nullptr, x, y, width, height, SWP_NOZORDER | SWP_NOACTIVATE);
    if (geometry->maximized) ShowWindow(host.window, SW_SHOWMAXIMIZED);
}
bool pyrois_gui_hide_to_tray() {
    if (host.hidden) return fail("Hidden window cannot enter tray", E_UNEXPECTED);
    if (!host.tray_visible) {
        if (!add_tray_icon(host.window)) return fail("Shell_NotifyIconW", HRESULT_FROM_WIN32(GetLastError()));
        host.tray_visible = true;
    }
    ShowWindow(host.window, SW_HIDE);
    host.tray_hidden = true;
    return true;
}
bool pyrois_gui_take_exit_request() { const bool requested = host.exit_requested; host.exit_requested = false; return requested; }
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
namespace {
enum class FileChoice { open, create, replace };
uint32_t choose_file(uint16_t* path, uint32_t capacity, const wchar_t* title, const wchar_t* filter,
                     FileChoice choice = FileChoice::open, const wchar_t* extension = nullptr) {
    if (host.hidden) return ERROR_ACCESS_DENIED;
    OPENFILENAMEW dialog{};
    dialog.lStructSize = sizeof(dialog);
    dialog.hwndOwner = host.window;
    dialog.lpstrTitle = title;
    dialog.lpstrFilter = filter;
    dialog.lpstrDefExt = extension;
    dialog.lpstrFile = reinterpret_cast<wchar_t*>(path);
    dialog.nMaxFile = capacity;
    dialog.Flags = OFN_EXPLORER | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR;
    if (choice == FileChoice::open) dialog.Flags |= OFN_FILEMUSTEXIST;
    if (choice == FileChoice::replace) dialog.Flags |= OFN_OVERWRITEPROMPT;
    if (choice == FileChoice::open ? GetOpenFileNameW(&dialog) : GetSaveFileNameW(&dialog)) return 0;
    const DWORD error = CommDlgExtendedError();
    return error ? error : ERROR_CANCELLED;
}
} // namespace
uint32_t pyrois_gui_choose_eous(uint16_t* path, uint32_t capacity) {
    return choose_file(path, capacity,
        host.english ? L"Choose Eous.exe deployed in the game folder" : L"选择已部署到游戏目录的 Eous.exe",
        L"Eous (Eous.exe)\0Eous.exe\0");
}
uint32_t pyrois_gui_choose_game(uint16_t* path, uint32_t capacity) {
    return choose_file(path, capacity,
        host.english ? L"Choose the game executable to select its folder" : L"选择游戏程序以指定游戏目录",
        L"ZenlessZoneZeroBeta.exe\0ZenlessZoneZeroBeta.exe\0");
}
uint32_t pyrois_gui_choose_backup(uint16_t* path, uint32_t capacity, bool save) {
    return choose_file(path, capacity,
        host.english ? (save ? L"Export account backup" : L"Choose account backup") : (save ? L"导出账号备份" : L"选择账号备份"),
        L"Pyrois account backup (*.pbackup)\0*.pbackup\0", save ? FileChoice::create : FileChoice::open, L"pbackup");
}
uint32_t pyrois_gui_choose_diagnostics(uint16_t* path, uint32_t capacity) {
    return choose_file(path, capacity, host.english ? L"Export diagnostics" : L"导出诊断",
        L"Text (*.txt)\0*.txt\0", FileChoice::replace, L"txt");
}
uint32_t pyrois_gui_choose_ziff(uint16_t* path, uint32_t capacity) {
    return choose_file(path, capacity, host.english ? L"Choose a ZIFF update package" : L"选择 ZIFF 更新包",
        L"ZIFF (*.ziff)\0*.ziff\0");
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
bool pyrois_gui_take_close_request() {
    const bool requested = host.close_requested;
    host.close_requested = false;
    if (!host.hidden && requested && (IsIconic(host.window) || host.tray_hidden)) {
        host.tray_hidden = false;
        ShowWindow(host.window, SW_RESTORE);
        SetForegroundWindow(host.window);
    }
    return requested;
}
void pyrois_gui_confirm_close() { if (host.window) DestroyWindow(host.window); }
void pyrois_gui_set_clipboard_text(const char* text) { ImGui::SetClipboardText(text); }
void pyrois_gui_wake() {
    // thread_id stays valid until Zig has joined the service worker.
    PostThreadMessageW(host.thread_id, service_update_message, 0, 0);
}
void pyrois_gui_wait_for_update() {
    MsgWaitForMultipleObjectsEx(0, nullptr, INFINITE, QS_ALLINPUT, MWMO_INPUTAVAILABLE);
    MSG message{};
    while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
        TranslateMessage(&message);
        DispatchMessageW(&message);
    }
}
void pyrois_gui_show_save_retry(const char* detail) {
    if (host.hidden) return;
    wchar_t converted[512]{};
    if (!MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, detail, -1, converted, 512)) {
        std::swprintf(converted, 512, host.english
            ? L"Saving failed, but the current state remains in memory."
            : L"保存失败，当前内存状态仍保留。");
    }
    wchar_t message[1024]{};
    std::swprintf(message, 1024, host.english
        ? L"%ls\n\nThe UI is unavailable. Fix the write issue and click OK to retry saving; Pyrois will exit once saving succeeds."
        : L"%ls\n\n图形界面不可用。请排除写入问题后点击“确定”重试保存；保存成功后程序才会退出。",
        converted);
    MessageBoxW(host.window, message, host.english ? L"Pyrois - Save Incomplete" : L"Pyrois - 保存未完成", MB_OK | MB_ICONERROR);
}
const char* pyrois_gui_version() { return ImGui::GetVersion(); }
const char* pyrois_gui_last_error() { return host.error; }
void pyrois_gui_show_error() {
    if (host.hidden) return;
    wchar_t converted[512]{};
    if (!MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, host.error, -1, converted, 512)) {
        std::swprintf(converted, 512, host.english ? L"Native GUI initialization or rendering failed." : L"图形界面初始化或渲染失败。");
    }
    MessageBoxW(host.window, converted, L"Pyrois", MB_OK | MB_ICONERROR);
}
void pyrois_gui_show_argument_error(const char* message) {
    if (host.hidden) return;
    wchar_t converted[512]{};
    if (!MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, message, -1, converted, 512))
        std::swprintf(converted, 512, L"启动参数错误。请检查快捷方式或命令行中的参数后重试。");
    // Argument parsing precedes native-window and graphics initialization.
    MessageBoxW(nullptr, converted, L"Pyrois - 启动参数错误", MB_OK | MB_ICONERROR);
}
