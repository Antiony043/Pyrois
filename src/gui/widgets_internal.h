#pragma once

#include "imgui.h"

inline float pyrois_px(float value) {
    return value * ImGui::GetStyle().FontScaleDpi;
}

inline bool pyrois_is_light_theme() {
    return ImGui::GetStyle().Colors[ImGuiCol_WindowBg].x > 0.5f;
}

inline float pyrois_compact_checkbox_height() {
    return ImGui::GetTextLineHeight() + 2.f * pyrois_px(2.5f);
}

inline bool pyrois_compact_checkbox(const char* label, bool* value) {
    ImGui::PushStyleVar(ImGuiStyleVar_FramePadding, ImVec2(pyrois_px(4.f), pyrois_px(2.5f)));
    ImGui::PushStyleVar(ImGuiStyleVar_FrameRounding, pyrois_px(2.5f));
    const bool changed = ImGui::Checkbox(label, value);
    ImGui::PopStyleVar(2);
    return changed;
}
