#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#define UNICODE
#define _UNICODE
#include <windows.h>
#include <commdlg.h>
#include <shellapi.h>
#include <d3d11.h>
#include <algorithm>
#include <cstdio>
#include <cstring>
#include <cwchar>
#include <vector>

#include "imgui_impl_win32.h"
#include "platform_internal.h"

extern IMGUI_IMPL_API LRESULT ImGui_ImplWin32_WndProcHandler(HWND, UINT, WPARAM, LPARAM);

namespace {
constexpr wchar_t window_class[] = L"PyroisMainWindow";
constexpr UINT service_update_message = WM_APP + 1;
constexpr UINT tray_message = WM_APP + 2;
constexpr WORD application_icon = 101;

struct PlatformHost {
    HINSTANCE instance = nullptr;
    HWND window = nullptr;
    DWORD thread_id = 0;
    ID3D11Device* device = nullptr;
    ID3D11DeviceContext* device_context = nullptr;
    IDXGISwapChain* swap_chain = nullptr;
    ID3D11RenderTargetView* render_target = nullptr;
    ID3D11ShaderResourceView* app_icon_srv = nullptr;
    UINT resize_width = 0;
    UINT resize_height = 0;
    UINT taskbar_created_message = 0;
    bool class_registered = false;
    bool dpi_changed = false;
    bool occluded = false;
    bool hidden = false;
    bool close_requested = false;
    bool exit_requested = false;
    bool tray_visible = false;
    bool tray_hidden = false;
    bool english = false;
    bool system_reduced_motion = false;
    bool animating = false;
    uint32_t idle_frames = 0;
    char error[512]{};
};

// One application host owns the Win32 and D3D11 resources; Zig closes it on every exit.
PlatformHost platform;

bool query_system_reduced_motion() {
    BOOL enabled = TRUE;
    if (SystemParametersInfoW(SPI_GETCLIENTAREAANIMATION, 0, &enabled, 0)) {
        return enabled == FALSE;
    }
    return false;
}

float initial_system_dpi_scale() {
    HDC dc = GetDC(nullptr);
    if (!dc) return 1.0f;
    const int dpi_x = GetDeviceCaps(dc, LOGPIXELSX);
    ReleaseDC(nullptr, dc);
    if (dpi_x <= 0) return 1.0f;
    return std::max(1.0f, static_cast<float>(dpi_x) / 96.0f);
}

bool create_render_target() {
    ID3D11Texture2D* buffer = nullptr;
    HRESULT result = platform.swap_chain->GetBuffer(0, IID_PPV_ARGS(&buffer));
    if (FAILED(result)) return pyrois_platform_fail("GetBuffer", result);
    result = platform.device->CreateRenderTargetView(buffer, nullptr, &platform.render_target);
    buffer->Release();
    if (FAILED(result)) return pyrois_platform_fail("CreateRenderTargetView", result);
    return true;
}

ID3D11ShaderResourceView* create_app_icon_srv(ID3D11Device* device, HINSTANCE instance) {
    if (!device || !instance) return nullptr;
    HICON icon = static_cast<HICON>(LoadImageW(instance, MAKEINTRESOURCEW(application_icon), IMAGE_ICON, 128, 128, LR_DEFAULTCOLOR));
    if (!icon) return nullptr;
    ICONINFO ii{};
    if (!GetIconInfo(icon, &ii)) {
        DestroyIcon(icon);
        return nullptr;
    }
    BITMAP bm{};
    if (!ii.hbmColor || !GetObjectW(ii.hbmColor, sizeof(bm), &bm) || bm.bmWidth <= 0 || bm.bmHeight <= 0) {
        if (ii.hbmColor) DeleteObject(ii.hbmColor);
        if (ii.hbmMask) DeleteObject(ii.hbmMask);
        DestroyIcon(icon);
        return nullptr;
    }
    const int w = bm.bmWidth;
    const int h = bm.bmHeight;
    std::vector<uint8_t> rgba(static_cast<size_t>(w) * static_cast<size_t>(h) * 4u, 0);
    BITMAPINFO bi{};
    bi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    bi.bmiHeader.biWidth = w;
    bi.bmiHeader.biHeight = -h; // top-down DIB
    bi.bmiHeader.biPlanes = 1;
    bi.bmiHeader.biBitCount = 32;
    bi.bmiHeader.biCompression = BI_RGB;
    HDC dc = GetDC(nullptr);
    const int lines = dc ? GetDIBits(dc, ii.hbmColor, 0, static_cast<UINT>(h), rgba.data(), &bi, DIB_RGB_COLORS) : 0;
    if (dc) ReleaseDC(nullptr, dc);
    DeleteObject(ii.hbmColor);
    if (ii.hbmMask) DeleteObject(ii.hbmMask);
    DestroyIcon(icon);
    if (lines != h) return nullptr;

    bool any_alpha = false;
    for (size_t i = 0; i < rgba.size(); i += 4) {
        std::swap(rgba[i], rgba[i + 2]); // BGRA -> RGBA
        if (rgba[i + 3] != 0) any_alpha = true;
    }
    if (!any_alpha) {
        for (size_t i = 0; i < rgba.size(); i += 4) rgba[i + 3] = 255;
    }

    D3D11_TEXTURE2D_DESC td{};
    td.Width = static_cast<UINT>(w);
    td.Height = static_cast<UINT>(h);
    td.MipLevels = 1;
    td.ArraySize = 1;
    td.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
    td.SampleDesc.Count = 1;
    td.Usage = D3D11_USAGE_IMMUTABLE;
    td.BindFlags = D3D11_BIND_SHADER_RESOURCE;
    D3D11_SUBRESOURCE_DATA init{};
    init.pSysMem = rgba.data();
    init.SysMemPitch = static_cast<UINT>(w * 4);
    ID3D11Texture2D* tex = nullptr;
    if (FAILED(device->CreateTexture2D(&td, &init, &tex))) return nullptr;
    ID3D11ShaderResourceView* srv = nullptr;
    D3D11_SHADER_RESOURCE_VIEW_DESC srvd{};
    srvd.Format = td.Format;
    srvd.ViewDimension = D3D11_SRV_DIMENSION_TEXTURE2D;
    srvd.Texture2D.MipLevels = 1;
    if (FAILED(device->CreateShaderResourceView(tex, &srvd, &srv))) srv = nullptr;
    tex->Release();
    return srv;
}

bool add_tray_icon(HWND window) {
    NOTIFYICONDATAW icon{};
    icon.cbSize = sizeof(icon);
    icon.hWnd = window;
    icon.uID = 1;
    icon.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
    icon.uCallbackMessage = tray_message;
    icon.hIcon = LoadIconW(platform.instance, MAKEINTRESOURCEW(application_icon));
    std::swprintf(icon.szTip, 128, L"Pyrois");
    return Shell_NotifyIconW(NIM_ADD, &icon) != FALSE;
}

LRESULT WINAPI window_proc(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
    if (platform.hidden && message == tray_message) return 0;
    if (platform.hidden && message == WM_MOUSEACTIVATE) return MA_NOACTIVATE;
    if (ImGui_ImplWin32_WndProcHandler(window, message, wparam, lparam)) return 1;
    if (platform.taskbar_created_message != 0 && message == platform.taskbar_created_message) {
        if (platform.tray_visible && !platform.hidden) {
            if (!add_tray_icon(window)) {
                platform.tray_visible = false;
                if (platform.tray_hidden) {
                    platform.tray_hidden = false;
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
            platform.tray_hidden = false;
            ShowWindow(window, IsZoomed(window) ? SW_SHOWMAXIMIZED : SW_RESTORE);
            SetForegroundWindow(window);
        } else if (lparam == WM_RBUTTONUP || lparam == WM_CONTEXTMENU) {
            HMENU menu = CreatePopupMenu();
            if (!menu) return 0;
            AppendMenuW(menu, MF_STRING, 1, platform.english ? L"Show Pyrois" : L"显示 Pyrois");
            AppendMenuW(menu, MF_STRING, 2, platform.english ? L"Exit..." : L"退出…");
            POINT point{};
            GetCursorPos(&point);
            SetForegroundWindow(window);
            const UINT choice = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON,
                point.x, point.y, 0, window, nullptr);
            DestroyMenu(menu);
            if (choice == 1 || choice == 2) {
                platform.tray_hidden = false;
                ShowWindow(window, IsZoomed(window) ? SW_SHOWMAXIMIZED : SW_RESTORE);
                SetForegroundWindow(window);
                if (choice == 2) platform.exit_requested = true;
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
        platform.close_requested = true;
        return 0;
    case WM_SIZE:
        if (wparam != SIZE_MINIMIZED) {
            platform.resize_width = LOWORD(lparam);
            platform.resize_height = HIWORD(lparam);
        }
        return 0;
    case WM_DPICHANGED: {
        const auto* rect = reinterpret_cast<const RECT*>(lparam);
        SetWindowPos(window, nullptr, rect->left, rect->top,
            rect->right - rect->left, rect->bottom - rect->top,
            SWP_NOZORDER | SWP_NOACTIVATE);
        platform.dpi_changed = true;
        platform.idle_frames = 0;
        return 0;
    }
    case WM_SETTINGCHANGE:
        platform.system_reduced_motion = query_system_reduced_motion();
        platform.idle_frames = 0;
        break;
    case WM_SYSCOMMAND:
        if ((wparam & 0xfff0) == SC_KEYMENU) return 0;
        break;
    case WM_DESTROY:
        if (platform.tray_visible) {
            NOTIFYICONDATAW icon{};
            icon.cbSize = sizeof(icon);
            icon.hWnd = window;
            icon.uID = 1;
            Shell_NotifyIconW(NIM_DELETE, &icon);
            platform.tray_visible = false;
        }
        platform.window = nullptr;
        PostQuitMessage(0);
        return 0;
    }
    return DefWindowProcW(window, message, wparam, lparam);
}

enum class FileChoice { open, create, replace };

uint32_t choose_file(uint16_t* path, uint32_t capacity, const wchar_t* title, const wchar_t* filter,
                     FileChoice choice = FileChoice::open, const wchar_t* extension = nullptr) {
    if (platform.hidden) return ERROR_ACCESS_DENIED;
    OPENFILENAMEW dialog{};
    dialog.lStructSize = sizeof(dialog);
    dialog.hwndOwner = platform.window;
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

bool pyrois_platform_fail(const char* operation, long hresult) {
    std::snprintf(platform.error, sizeof(platform.error), "%s failed (code 0x%08lX).", operation,
        static_cast<unsigned long>(hresult));
    return false;
}

bool pyrois_platform_set_error(const char* message) {
    std::snprintf(platform.error, sizeof(platform.error), "%s", message);
    return false;
}

bool pyrois_platform_hidden_window_valid() {
    if (!platform.hidden) return true;
    if (!platform.window || (GetWindowLongPtrW(platform.window, GWL_STYLE) & WS_VISIBLE) != 0 ||
        GetForegroundWindow() == platform.window)
        return pyrois_platform_fail("Hidden window invariant", E_UNEXPECTED);
    return true;
}

bool pyrois_platform_open(bool hidden) {
    platform.hidden = hidden;
    platform.thread_id = GetCurrentThreadId();
    platform.instance = GetModuleHandleW(nullptr);
    WNDCLASSEXW cls{};
    cls.cbSize = sizeof(cls);
    cls.style = CS_CLASSDC;
    cls.lpfnWndProc = window_proc;
    cls.hInstance = platform.instance;
    cls.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    // LoadIcon returns a shared resource; the module retains its lifetime.
    cls.hIcon = LoadIconW(platform.instance, MAKEINTRESOURCEW(application_icon));
    if (!cls.hIcon) return pyrois_platform_fail("LoadIconW", HRESULT_FROM_WIN32(GetLastError()));
    cls.hIconSm = cls.hIcon;
    cls.lpszClassName = window_class;
    if (!RegisterClassExW(&cls)) return pyrois_platform_fail("RegisterClassExW", HRESULT_FROM_WIN32(GetLastError()));
    platform.class_registered = true;
    platform.system_reduced_motion = query_system_reduced_motion();
    const float init_scale = initial_system_dpi_scale();
    RECT work{};
    const bool has_work = SystemParametersInfoW(SPI_GETWORKAREA, 0, &work, 0) != 0;
    const int max_w = has_work ? std::max<int>(640, static_cast<int>(work.right - work.left)) : 1920;
    const int max_h = has_work ? std::max<int>(480, static_cast<int>(work.bottom - work.top)) : 1080;
    const int init_w = std::min(max_w, static_cast<int>(981.0f * init_scale));
    const int init_h = std::min(max_h, static_cast<int>(696.0f * init_scale));
    platform.window = CreateWindowExW(hidden ? WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW : 0, window_class, L"Pyrois",
        WS_OVERLAPPEDWINDOW, CW_USEDEFAULT, CW_USEDEFAULT, init_w, init_h,
        nullptr, nullptr, platform.instance, nullptr);
    if (!platform.window) return pyrois_platform_fail("CreateWindowExW", HRESULT_FROM_WIN32(GetLastError()));
    platform.taskbar_created_message = hidden ? 0 : RegisterWindowMessageW(L"TaskbarCreated");
    if (hidden && !pyrois_platform_hidden_window_valid()) return false;

    DXGI_SWAP_CHAIN_DESC swap{};
    swap.BufferCount = 2;
    swap.BufferDesc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
    swap.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
    swap.OutputWindow = platform.window;
    swap.SampleDesc.Count = 1;
    swap.Windowed = TRUE;
    swap.SwapEffect = DXGI_SWAP_EFFECT_DISCARD;
    const D3D_FEATURE_LEVEL levels[] = {D3D_FEATURE_LEVEL_11_0, D3D_FEATURE_LEVEL_10_0};
    const HRESULT result = D3D11CreateDeviceAndSwapChain(nullptr, D3D_DRIVER_TYPE_HARDWARE,
        nullptr, 0, levels, 2, D3D11_SDK_VERSION, &swap,
        &platform.swap_chain, &platform.device, nullptr, &platform.device_context);
    if (FAILED(result)) return pyrois_platform_fail("D3D11CreateDeviceAndSwapChain", result);
    if (!create_render_target()) return false;
    platform.app_icon_srv = create_app_icon_srv(platform.device, platform.instance);
    platform.resize_width = platform.resize_height = 0;
    return true;
}

void pyrois_platform_show_window() {
    if (!platform.hidden && platform.window) {
        ShowWindow(platform.window, SW_SHOWDEFAULT);
        UpdateWindow(platform.window);
    }
}

void pyrois_platform_remove_tray_icon() {
    if (platform.tray_visible) {
        NOTIFYICONDATAW icon{};
        icon.cbSize = sizeof(icon);
        icon.hWnd = platform.window;
        icon.uID = 1;
        Shell_NotifyIconW(NIM_DELETE, &icon);
        platform.tray_visible = false;
    }
}

void pyrois_platform_close() {
    pyrois_platform_remove_tray_icon();
    if (platform.app_icon_srv) platform.app_icon_srv->Release();
    if (platform.render_target) platform.render_target->Release();
    if (platform.swap_chain) platform.swap_chain->Release();
    if (platform.device_context) platform.device_context->Release();
    if (platform.device) platform.device->Release();
    if (platform.window) DestroyWindow(platform.window);
    if (platform.class_registered) UnregisterClassW(window_class, platform.instance);
    platform = PlatformHost{};
}

PyroisFrameResult pyrois_platform_begin_frame(bool* dpi_changed_out) {
    if (dpi_changed_out) *dpi_changed_out = false;
    if (platform.hidden && !pyrois_platform_hidden_window_valid()) return PYROIS_FRAME_FAILED;
    for (;;) {
        bool awakened = false;
        bool had_message = false;
        MSG message{};
        while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
            if (message.message == WM_QUIT) return PYROIS_FRAME_CLOSED;
            if (message.message == service_update_message) awakened = true;
            had_message = true;
            TranslateMessage(&message);
            DispatchMessageW(&message);
        }
        if (had_message || platform.animating || awakened) platform.idle_frames = 0;
        if (platform.close_requested || platform.exit_requested) return PYROIS_FRAME_IDLE;
        if (IsIconic(platform.window) || platform.tray_hidden) {
            // Return to Zig after a wake so minimized stop completion is observed.
            if (!awakened) MsgWaitForMultipleObjectsEx(0, nullptr, 250, QS_ALLINPUT, MWMO_INPUTAVAILABLE);
            return PYROIS_FRAME_IDLE;
        }
        if (platform.occluded && platform.swap_chain->Present(0, DXGI_PRESENT_TEST) == DXGI_STATUS_OCCLUDED) {
            if (!awakened) MsgWaitForMultipleObjectsEx(0, nullptr, 10, QS_ALLINPUT, MWMO_INPUTAVAILABLE);
            return PYROIS_FRAME_IDLE;
        }
        platform.occluded = false;
        if (platform.resize_width != 0 && platform.resize_height != 0) {
            platform.idle_frames = 0;
            platform.device_context->OMSetRenderTargets(0, nullptr, nullptr);
            if (platform.render_target) {
                platform.render_target->Release();
                platform.render_target = nullptr;
            }
            const HRESULT result = platform.swap_chain->ResizeBuffers(0,
                platform.resize_width, platform.resize_height, DXGI_FORMAT_UNKNOWN, 0);
            if (FAILED(result)) {
                pyrois_platform_fail("ResizeBuffers", result);
                return PYROIS_FRAME_FAILED;
            }
            if (!create_render_target()) return PYROIS_FRAME_FAILED;
            platform.resize_width = platform.resize_height = 0;
        }
        if (platform.dpi_changed) {
            platform.dpi_changed = false;
            platform.idle_frames = 0;
            if (dpi_changed_out) *dpi_changed_out = true;
        }
        if (!platform.hidden && !platform.animating && !awakened && platform.idle_frames >= 12) {
            MsgWaitForMultipleObjectsEx(0, nullptr, 100, QS_ALLINPUT, MWMO_INPUTAVAILABLE);
            MSG woke{};
            while (PeekMessageW(&woke, nullptr, 0, 0, PM_REMOVE)) {
                if (woke.message == WM_QUIT) return PYROIS_FRAME_CLOSED;
                if (woke.message == service_update_message) awakened = true;
                had_message = true;
                TranslateMessage(&woke);
                DispatchMessageW(&woke);
            }
            if (had_message || awakened) platform.idle_frames = 0;
            if (platform.close_requested || platform.exit_requested) return PYROIS_FRAME_IDLE;
        } else if (!platform.animating) {
            platform.idle_frames += 1;
        }
        return PYROIS_FRAME_READY;
    }
}

bool pyrois_platform_begin_render(const float clear_rgba[4]) {
    if (!platform.device_context || !platform.render_target) return pyrois_platform_fail("RenderTarget", E_UNEXPECTED);
    platform.device_context->OMSetRenderTargets(1, &platform.render_target, nullptr);
    platform.device_context->ClearRenderTargetView(platform.render_target, clear_rgba);
    return true;
}

bool pyrois_platform_present() {
    const HRESULT result = platform.swap_chain->Present(1, 0);
    if (FAILED(result)) return pyrois_platform_fail("Present", result);
    platform.occluded = !platform.hidden && result == DXGI_STATUS_OCCLUDED;
    return true;
}

void* pyrois_platform_window_handle() { return platform.window; }
ID3D11Device* pyrois_platform_d3d_device() { return platform.device; }
ID3D11DeviceContext* pyrois_platform_d3d_context() { return platform.device_context; }
void* pyrois_platform_app_icon_texture() { return platform.app_icon_srv; }

bool pyrois_platform_open_url(const char* url) {
    if (platform.hidden || !url) return false;
    constexpr const char* allowed_prefix = "https://github.com/Antiony043/";
    if (std::strncmp(url, allowed_prefix, std::strlen(allowed_prefix)) != 0) return false;
    wchar_t wurl[512]{};
    if (!MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, url, -1, wurl, 512)) return false;
    return reinterpret_cast<INT_PTR>(ShellExecuteW(platform.window, L"open", wurl, nullptr, nullptr, SW_SHOWNORMAL)) > 32;
}

float pyrois_platform_dpi_scale() { return ImGui_ImplWin32_GetDpiScaleForHwnd(platform.window); }

bool pyrois_platform_resolve_windows_fonts_dir(char* buffer, size_t capacity) {
    if (!buffer || capacity == 0) return pyrois_platform_set_error("Invalid font directory buffer.");
    const UINT length = GetWindowsDirectoryA(buffer, static_cast<UINT>(capacity));
    if (length == 0) return pyrois_platform_fail("GetWindowsDirectoryA", HRESULT_FROM_WIN32(GetLastError()));
    if (length >= capacity) {
        return pyrois_platform_set_error("Windows directory path exceeds the font path buffer.");
    }
    return true;
}

bool pyrois_platform_file_exists(const char* path) {
    return GetFileAttributesA(path) != INVALID_FILE_ATTRIBUTES;
}

bool pyrois_platform_is_english() { return platform.english; }
bool pyrois_platform_system_reduced_motion() { return platform.system_reduced_motion; }
void pyrois_platform_set_animating(bool active) {
    platform.animating = active;
    if (active) platform.idle_frames = 0;
}
void pyrois_platform_request_close() { platform.close_requested = true; }
void pyrois_platform_mark_dpi_dirty() { platform.dpi_changed = true; }
void pyrois_platform_clear_dpi_dirty() { platform.dpi_changed = false; }

bool pyrois_gui_system_chinese() { return PRIMARYLANGID(GetUserDefaultUILanguage()) == LANG_CHINESE; }
void pyrois_gui_set_language(bool english) { platform.english = english; }

bool pyrois_gui_get_geometry(PyroisGeometry* geometry) {
    WINDOWPLACEMENT placement{};
    placement.length = sizeof(placement);
    if (!GetWindowPlacement(platform.window, &placement)) return false;
    RECT rect = placement.rcNormalPosition;
    // WINDOWPLACEMENT stores workspace coordinates; persisted coordinates are
    // screen coordinates so a taskbar on the top/left does not cause drift.
    MONITORINFO monitor{};
    monitor.cbSize = sizeof(monitor);
    if (GetMonitorInfoW(MonitorFromWindow(platform.window, MONITOR_DEFAULTTONEAREST), &monitor)) {
        OffsetRect(&rect, monitor.rcWork.left - monitor.rcMonitor.left,
            monitor.rcWork.top - monitor.rcMonitor.top);
    }
    *geometry = PyroisGeometry{rect.left, rect.top, rect.right - rect.left, rect.bottom - rect.top,
        placement.showCmd == SW_SHOWMAXIMIZED || (placement.flags & WPF_RESTORETOMAXIMIZED) != 0, true};
    return true;
}

void pyrois_gui_set_geometry(const PyroisGeometry* geometry) {
    if (platform.hidden) return;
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
    SetWindowPos(platform.window, nullptr, x, y, width, height, SWP_NOZORDER | SWP_NOACTIVATE);
    if (geometry->maximized) ShowWindow(platform.window, SW_SHOWMAXIMIZED);
}

bool pyrois_gui_hide_to_tray() {
    if (platform.hidden) return pyrois_platform_fail("Hidden window cannot enter tray", E_UNEXPECTED);
    if (!platform.tray_visible) {
        if (!add_tray_icon(platform.window)) return pyrois_platform_fail("Shell_NotifyIconW", HRESULT_FROM_WIN32(GetLastError()));
        platform.tray_visible = true;
    }
    ShowWindow(platform.window, SW_HIDE);
    platform.tray_hidden = true;
    return true;
}

bool pyrois_gui_take_exit_request() {
    const bool requested = platform.exit_requested;
    platform.exit_requested = false;
    return requested;
}

bool pyrois_gui_take_close_request() {
    const bool requested = platform.close_requested;
    platform.close_requested = false;
    if (!platform.hidden && requested && (IsIconic(platform.window) || platform.tray_hidden)) {
        platform.tray_hidden = false;
        ShowWindow(platform.window, SW_RESTORE);
        SetForegroundWindow(platform.window);
    }
    return requested;
}

void pyrois_gui_confirm_close() {
    if (platform.window) DestroyWindow(platform.window);
}

void pyrois_gui_wake() {
    // thread_id stays valid until Zig has joined the service worker.
    PostThreadMessageW(platform.thread_id, service_update_message, 0, 0);
}

void pyrois_gui_wait_for_update() {
    MsgWaitForMultipleObjectsEx(0, nullptr, INFINITE, QS_ALLINPUT, MWMO_INPUTAVAILABLE);
    MSG message{};
    while (PeekMessageW(&message, nullptr, 0, 0, PM_REMOVE)) {
        TranslateMessage(&message);
        DispatchMessageW(&message);
    }
}

uint32_t pyrois_gui_choose_eous(uint16_t* path, uint32_t capacity) {
    return choose_file(path, capacity,
        platform.english ? L"Choose Eous.exe deployed in the game folder" : L"选择已部署到游戏目录的 Eous.exe",
        L"Eous (Eous.exe)\0Eous.exe\0");
}

uint32_t pyrois_gui_choose_game(uint16_t* path, uint32_t capacity) {
    return choose_file(path, capacity,
        platform.english ? L"Choose the game executable to select its folder" : L"选择游戏程序以指定游戏目录",
        L"ZenlessZoneZeroBeta.exe\0ZenlessZoneZeroBeta.exe\0");
}

uint32_t pyrois_gui_choose_backup(uint16_t* path, uint32_t capacity, bool save) {
    return choose_file(path, capacity,
        platform.english ? (save ? L"Export account backup" : L"Choose account backup") : (save ? L"导出账号备份" : L"选择账号备份"),
        L"Pyrois account backup (*.pbackup)\0*.pbackup\0", save ? FileChoice::create : FileChoice::open, L"pbackup");
}

uint32_t pyrois_gui_choose_diagnostics(uint16_t* path, uint32_t capacity) {
    return choose_file(path, capacity, platform.english ? L"Export diagnostics" : L"导出诊断",
        L"Text (*.txt)\0*.txt\0", FileChoice::replace, L"txt");
}

uint32_t pyrois_gui_choose_ziff(uint16_t* path, uint32_t capacity) {
    return choose_file(path, capacity, platform.english ? L"Choose a ZIFF update package" : L"选择 ZIFF 更新包",
        L"ZIFF (*.ziff)\0*.ziff\0");
}

void pyrois_gui_show_save_retry(const char* detail) {
    if (platform.hidden) return;
    wchar_t converted[512]{};
    if (!MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, detail, -1, converted, 512)) {
        std::swprintf(converted, 512, platform.english
            ? L"Saving failed, but the current state remains in memory."
            : L"保存失败，当前内存状态仍保留。");
    }
    wchar_t message[1024]{};
    std::swprintf(message, 1024, platform.english
        ? L"%ls\n\nThe UI is unavailable. Fix the write issue and click OK to retry saving; Pyrois will exit once saving succeeds."
        : L"%ls\n\n图形界面不可用。请排除写入问题后点击“确定”重试保存；保存成功后程序才会退出。",
        converted);
    MessageBoxW(platform.window, message, platform.english ? L"Pyrois - Save Incomplete" : L"Pyrois - 保存未完成", MB_OK | MB_ICONERROR);
}

const char* pyrois_gui_last_error() { return platform.error; }

void pyrois_gui_show_error() {
    if (platform.hidden) return;
    wchar_t converted[512]{};
    if (!MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, platform.error, -1, converted, 512)) {
        std::swprintf(converted, 512, platform.english ? L"Native GUI initialization or rendering failed." : L"图形界面初始化或渲染失败。");
    }
    MessageBoxW(platform.window, converted, L"Pyrois", MB_OK | MB_ICONERROR);
}

void pyrois_gui_show_argument_error(const char* message) {
    if (platform.hidden) return;
    wchar_t converted[512]{};
    if (!MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, message, -1, converted, 512))
        std::swprintf(converted, 512, L"启动参数错误。请检查快捷方式或命令行中的参数后重试。");
    // Argument parsing precedes native-window and graphics initialization.
    MessageBoxW(nullptr, converted, L"Pyrois - 启动参数错误", MB_OK | MB_ICONERROR);
}
