#pragma once

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#include "native.h"

struct ID3D11Device;
struct ID3D11DeviceContext;

constexpr long pyrois_hresult_fail = static_cast<long>(0x80004005L);

// Win32 / D3D11 host lifecycle and frame pump owned by platform_win32.cpp.
bool pyrois_platform_open(bool hidden);
void pyrois_platform_show_window(void);
void pyrois_platform_remove_tray_icon(void);
void pyrois_platform_close(void);
bool pyrois_platform_hidden_window_valid(void);
enum PyroisFrameResult pyrois_platform_begin_frame(bool* dpi_changed_out);
bool pyrois_platform_begin_render(const float clear_rgba[4]);
bool pyrois_platform_present(void);

// Handles and Win32 helpers consumed by the Dear ImGui layer in native.cpp.
void* pyrois_platform_window_handle(void);
struct ID3D11Device* pyrois_platform_d3d_device(void);
struct ID3D11DeviceContext* pyrois_platform_d3d_context(void);
void* pyrois_platform_app_icon_texture(void);
bool pyrois_platform_open_url(const char* url);
float pyrois_platform_dpi_scale(void);
bool pyrois_platform_resolve_windows_fonts_dir(char* buffer, size_t capacity);
bool pyrois_platform_file_exists(const char* path);

// Shared language, close-request, DPI-dirty, motion, idle, and last-error state.
bool pyrois_platform_is_english(void);
bool pyrois_platform_system_reduced_motion(void);
void pyrois_platform_set_animating(bool active);
void pyrois_platform_request_close(void);
void pyrois_platform_mark_dpi_dirty(void);
void pyrois_platform_clear_dpi_dirty(void);
bool pyrois_platform_fail(const char* operation, long hresult);
bool pyrois_platform_set_error(const char* message);
