const gui = @import("native.zig");
const std = @import("std");
const Navigation = @This();
const Management = @import("management.zig");
const tr = @import("i18n.zig").tr;

pub const Page = enum {
    run,
    backup,
    control,
    updates,
    settings,

    pub fn label(page: Page) [:0]const u8 {
        return switch (page) {
            .run => tr("运行", "Run"),
            .backup => tr("账号", "Accounts"),
            .control => tr("控制", "Control"),
            .updates => tr("更新", "Updates"),
            .settings => tr("设置", "Settings"),
        };
    }
};

page: Page = .run,

control_expanded: bool = false,

pub const Request = union(enum) { page: Page, child: Management.Page };
const children = [_]Management.Page{ .avatar, .discs, .schedule };

pub fn rowCount(self: *const Navigation) usize {
    return std.meta.tags(Page).len + if (self.control_expanded) children.len else @as(usize, 0);
}

pub fn draw(self: *Navigation, management: *const Management) ?Request {
    var request: ?Request = null;
    inline for (std.meta.tags(Page)) |page| {
        const parent = page == .control;
        const kind: gui.NavRow = if (!parent) .page else if (self.control_expanded) .open else .closed;
        var label_buf: [96]u8 = undefined;
        const label = std.fmt.bufPrintSentinel(&label_buf, "{s}###nav_{s}", .{ page.label(), @tagName(page) }, 0) catch unreachable;
        if (gui.pyrois_gui_navigation_item(label, self.page == page and !(parent and self.control_expanded), kind)) {
            if (parent) self.control_expanded = !self.control_expanded;
            request = .{ .page = page };
        }
        if (parent and self.control_expanded) {
            for (children) |child| {
                const row = std.fmt.bufPrintSentinel(&label_buf, "{s}###nav_{s}", .{ child.label(), @tagName(child) }, 0) catch unreachable;
                if (gui.pyrois_gui_navigation_item(row, self.page == .control and management.page == child, .child)) request = .{ .child = child };
            }
        }
    }
    return request;
}
