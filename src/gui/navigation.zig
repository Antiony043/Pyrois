const gui = @import("native.zig");
const std = @import("std");
const Navigation = @This();
const Management = @import("management.zig");
const Combat = @import("combat.zig");
const Settings = @import("settings.zig");
const i18n = @import("i18n.zig");
const tr = i18n.tr;

pub const Page = enum {
    run,
    control,
    combat,
    backup,
    updates,
    settings,

    pub fn label(page: Page) [:0]const u8 {
        return switch (page) {
            .run => tr("运行", "Run"),
            .control => tr("控制", "Control"),
            .combat => tr("实战", "Combat"),
            .backup => tr("账号", "Accounts"),
            .updates => tr("更新", "Updates"),
            .settings => tr("设置", "Settings"),
        };
    }
};

page: Page = .run,
control_expanded: bool = false,
combat_expanded: bool = false,
settings_expanded: bool = false,

pub const Request = union(enum) {
    page: Page,
    child: Management.Page,
    combat_child: Combat.Subpage,
    settings_child: Settings.Subpage,
};
const control_children = [_]Management.Page{ .avatar, .discs, .schedule };
const combat_children = [_]Combat.Subpage{ .vr_training, .boss_practice, .battle_stats, .loadouts };
const settings_children = [_]Settings.Subpage{ .game_assets, .preferences_backup };

pub fn rowCount(self: *const Navigation) usize {
    return std.meta.tags(Page).len +
        (if (self.control_expanded) control_children.len else @as(usize, 0)) +
        (if (self.combat_expanded) combat_children.len else @as(usize, 0)) +
        (if (self.settings_expanded) settings_children.len else @as(usize, 0));
}

pub fn draw(self: *Navigation, management: *const Management, combat: *const Combat, settings: *const Settings, service_running: bool) ?Request {
    var request: ?Request = null;
    inline for (std.meta.tags(Page)) |page| {
        const is_control = page == .control;
        const is_combat = page == .combat;
        const is_settings = page == .settings;
        const is_parent = is_control or is_combat or is_settings;
        const expanded = if (is_control) self.control_expanded else if (is_combat) self.combat_expanded else if (is_settings) self.settings_expanded else false;
        const kind: gui.NavRow = if (!is_parent) .page else if (expanded) .open else .closed;
        var label_buf: [96]u8 = undefined;
        const label = i18n.bufPrintTruncateZ(&label_buf, "{s}###nav_{s}", .{ page.label(), @tagName(page) });
        const has_ok_dot = (page == .run and service_running);
        if (gui.pyrois_gui_navigation_item(label, self.page == page and !(is_parent and expanded), kind, has_ok_dot, null)) {
            if (is_control) self.control_expanded = !self.control_expanded;
            if (is_combat) self.combat_expanded = !self.combat_expanded;
            if (is_settings) self.settings_expanded = !self.settings_expanded;
            request = .{ .page = page };
        }
        if (is_control and self.control_expanded) {
            for (control_children, 0..) |child, idx| {
                const row_kind: gui.NavRow = if (idx + 1 == control_children.len) .child_last else .child;
                const row = i18n.bufPrintTruncateZ(&label_buf, "{s}###nav_{s}", .{ child.label(), @tagName(child) });
                if (gui.pyrois_gui_navigation_item(row, self.page == .control and management.page == child, row_kind, false, null)) request = .{ .child = child };
            }
        }
        if (is_combat and self.combat_expanded) {
            for (combat_children, 0..) |child, idx| {
                const row_kind: gui.NavRow = if (idx + 1 == combat_children.len) .child_last else .child;
                const row = i18n.bufPrintTruncateZ(&label_buf, "{s}###nav_cbt_{s}", .{ child.label(), @tagName(child) });
                const tag: ?[*:0]const u8 = if (child == .battle_stats) "Beta" else null;
                if (gui.pyrois_gui_navigation_item(row, self.page == .combat and combat.subpage == child, row_kind, false, tag)) request = .{ .combat_child = child };
            }
        }
        if (is_settings and self.settings_expanded) {
            for (settings_children, 0..) |child, idx| {
                const row_kind: gui.NavRow = if (idx + 1 == settings_children.len) .child_last else .child;
                const row = i18n.bufPrintTruncateZ(&label_buf, "{s}###nav_set_{s}", .{ child.label(), @tagName(child) });
                if (gui.pyrois_gui_navigation_item(row, self.page == .settings and settings.subpage == child, row_kind, false, null)) request = .{ .settings_child = child };
            }
        }
    }
    return request;
}
