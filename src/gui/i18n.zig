const std = @import("std");

pub const Language = enum { auto, zh_cn, en };
pub var current: Language = .zh_cn;

pub fn tr(comptime chinese: [:0]const u8, comptime english: [:0]const u8) [:0]const u8 {
    return if (current == .en) english else chinese;
}

pub fn format(buffer: []u8, comptime chinese: []const u8, comptime english: []const u8, args: anytype) ![:0]u8 {
    return if (current == .en)
        std.fmt.bufPrintSentinel(buffer, english, args, 0)
    else
        std.fmt.bufPrintSentinel(buffer, chinese, args, 0);
}

pub fn resolve(language: Language, system_chinese: bool) Language {
    return if (language == .auto) (if (system_chinese) .zh_cn else .en) else language;
}

test "automatic UI language follows the OS while explicit choices remain stable" {
    try std.testing.expectEqual(Language.zh_cn, resolve(.auto, true));
    try std.testing.expectEqual(Language.en, resolve(.auto, false));
    try std.testing.expectEqual(Language.zh_cn, resolve(.zh_cn, false));
    try std.testing.expectEqual(Language.en, resolve(.en, true));
}
