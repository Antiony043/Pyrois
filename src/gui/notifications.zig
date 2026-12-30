const std = @import("std");
const gui = @import("native.zig");
const i18n = @import("i18n.zig");
const tr = i18n.tr;
const Notifications = @This();

pub const Source = enum {
    management,
    combat,
    backups,
    client,
    updates,
    settings,
    service,
    logs,

    fn label(source: Source) [:0]const u8 {
        return switch (source) {
            .management => tr("管理", "Management"),
            .combat => tr("实战", "Combat"),
            .backups => tr("账号", "Accounts"),
            .client => tr("游戏", "Game"),
            .updates => tr("更新", "Updates"),
            .settings => tr("设置", "Settings"),
            .service => tr("服务", "Service"),
            .logs => tr("日志", "Logs"),
        };
    }
};

// Includes a localized heading and the client panel's 4096-byte result.
pub const message_capacity = 4608;

pub const Notice = struct {
    source: Source,
    ok: bool,
    created_ms: i64,
    first_draw: bool = true,
    chinese: [message_capacity:0]u8 = @splat(0),
    english: [message_capacity:0]u8 = @splat(0),
};

current: ?Notice = null,

/// Main-thread confirmed results only. The originating panel retains history.
pub fn publish(self: *Notifications, source: Source, ok: bool, chinese: []const u8, english: []const u8, now_ms: i64) void {
    // A successful background task must not hide an unacknowledged failure.
    if (self.current) |notice| if (!notice.ok and ok) return;
    var notice: Notice = .{ .source = source, .ok = ok, .created_ms = now_ms };
    _ = copyText(&notice.chinese, chinese);
    _ = copyText(&notice.english, english);
    self.current = notice;
}

pub fn poll(self: *Notifications, now_ms: i64) void {
    if (self.current) |notice| if (notice.ok and now_ms -| notice.created_ms >= 6000) self.dismiss();
}

pub fn dismiss(self: *Notifications) void {
    self.current = null;
}

pub fn draw(self: *Notifications) void {
    const notice = if (self.current) |*notice| notice else return;
    var buffer: [160]u8 = undefined;
    const title = i18n.bufPrintTruncateZ(&buffer, "{s} / {s}", .{
        notice.source.label(),
        if (notice.ok) tr("操作完成", "Completed") else tr("未完成", "Incomplete"),
    });
    const message = if (i18n.current == .en) &notice.english else &notice.chinese;
    if (gui.pyrois_gui_notification(title, message, notice.ok, &notice.first_draw, tr("滚动查看详情", "Scroll for details"), tr("关闭", "Dismiss"))) self.dismiss();
}

/// Copies owned UTF-8 text, reserves a terminator and marks shortened messages.
pub fn copyText(buffer: []u8, source: []const u8) bool {
    std.debug.assert(buffer.len >= 4);
    const shortened = source.len >= buffer.len;
    var length = if (shortened) buffer.len - 4 else source.len;
    if (shortened) while (length > 0 and source[length] & 0xc0 == 0x80) : (length -= 1) {};
    @memcpy(buffer[0..length], source[0..length]);
    if (shortened) {
        @memcpy(buffer[length..][0..3], "...");
        length += 3;
    }
    buffer[length] = 0;
    return shortened;
}

test "success feedback expires but failures remain until dismissed and resist success replacement" {
    var notices: Notifications = .{};
    notices.publish(.management, true, "完成", "Done", 1000);
    notices.poll(6999);
    try std.testing.expect(notices.current != null);
    notices.poll(7000);
    try std.testing.expect(notices.current == null);
    notices.publish(.management, false, "保存失败", "Save failed", 8000);
    notices.publish(.settings, true, "已保存设置", "Settings saved", 9000);
    notices.poll(1000000);
    try std.testing.expect(notices.current.?.source == .management);
    try std.testing.expectEqualStrings("Save failed", std.mem.sliceTo(&notices.current.?.english, 0));
    notices.dismiss();
    try std.testing.expect(notices.current == null);
}

test "feedback owns its text and shortening does not split UTF-8" {
    var notices: Notifications = .{};
    var source = "原始结果".*;
    notices.publish(.backups, false, &source, "Original result", 0);
    @memset(&source, 'x');
    try std.testing.expectEqualStrings("原始结果", std.mem.sliceTo(&notices.current.?.chinese, 0));
    var client_result: [4096 + "Original result: ".len]u8 = undefined;
    @memset(&client_result, 'a');
    notices.publish(.client, false, "客户端操作失败", &client_result, 1);
    try std.testing.expectEqualStrings(&client_result, std.mem.sliceTo(&notices.current.?.english, 0));
    var small: [9]u8 = undefined;
    try std.testing.expect(copyText(&small, "失败信息很长"));
    const shortened = std.mem.sliceTo(&small, 0);
    try std.testing.expect(std.unicode.utf8ValidateSlice(shortened));
    try std.testing.expectEqualStrings("失...", shortened);
}
