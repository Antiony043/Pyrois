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

pub fn truncateUtf8Boundary(bytes: []const u8) usize {
    if (bytes.len == 0) return 0;
    var i = bytes.len;
    while (i > 0 and (bytes[i - 1] & 0xc0) == 0x80) : (i -= 1) {}
    if (i == 0) return 0;
    const start = i - 1;
    const expected = std.unicode.utf8ByteSequenceLength(bytes[start]) catch return start;
    return if (bytes.len - start >= expected) bytes.len else start;
}

/// Terminates `buffer` with NUL after clamping `written` to a valid UTF-8 codepoint boundary.
/// Callers performing multi-step writes into `buffer[0 .. buffer.len - 1]` must stop on the
/// first `error.WriteFailed` so only the trailing bytes can hold an incomplete UTF-8 sequence.
pub fn finishTruncateZ(buffer: []u8, written: usize) [:0]u8 {
    std.debug.assert(buffer.len >= 1);
    const clamped = @min(written, buffer.len - 1);
    const valid = truncateUtf8Boundary(buffer[0..clamped]);
    buffer[valid] = 0;
    return buffer[0..valid :0];
}

/// Formats into `buffer` without allocating; on overflow truncates cleanly at a UTF-8 codepoint boundary.
pub fn bufPrintTruncate(buffer: []u8, comptime fmt: []const u8, args: anytype) []u8 {
    if (buffer.len == 0) return buffer[0..0];
    var writer: std.Io.Writer = .fixed(buffer);
    writer.print(fmt, args) catch {
        const valid = truncateUtf8Boundary(buffer[0..writer.end]);
        return buffer[0..valid];
    };
    return buffer[0..writer.end];
}

/// Formats into `buffer` with a guaranteed NUL terminator; truncates at a UTF-8 codepoint boundary on overflow.
pub fn bufPrintTruncateZ(buffer: []u8, comptime fmt: []const u8, args: anytype) [:0]u8 {
    std.debug.assert(buffer.len >= 1);
    const body = bufPrintTruncate(buffer[0 .. buffer.len - 1], fmt, args);
    buffer[body.len] = 0;
    return buffer[0..body.len :0];
}

/// Bilingual zero-allocation formatting with UTF-8 boundary truncation and guaranteed NUL termination.
pub fn formatTruncate(buffer: []u8, comptime chinese: []const u8, comptime english: []const u8, args: anytype) [:0]u8 {
    return if (current == .en)
        bufPrintTruncateZ(buffer, english, args)
    else
        bufPrintTruncateZ(buffer, chinese, args);
}

/// Copies UTF-8 text into `buffer`, reserving a NUL terminator and appending `...`
/// without splitting multi-byte UTF-8 sequences when shortened. Returns `true` if truncated.
pub fn copyTruncate(buffer: []u8, source: []const u8) bool {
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

pub fn resolve(language: Language, system_chinese: bool) Language {
    return if (language == .auto) (if (system_chinese) .zh_cn else .en) else language;
}

/// Formats a byte count using a consistent human-readable ladder.
pub fn formatBytesLadder(buffer: []u8, bytes: u64) [:0]u8 {
    if (bytes < 1024) {
        return bufPrintTruncateZ(buffer, "{d} B", .{bytes});
    }
    const fbytes: f64 = @floatFromInt(bytes);
    if (bytes < 1024 * 1024) {
        return bufPrintTruncateZ(buffer, "{d:.1} KB", .{fbytes / 1024.0});
    }
    if (bytes < 1024 * 1024 * 1024) {
        return bufPrintTruncateZ(buffer, "{d:.1} MB", .{fbytes / (1024.0 * 1024.0)});
    }
    return bufPrintTruncateZ(buffer, "{d:.1} GB", .{fbytes / (1024.0 * 1024.0 * 1024.0)});
}

/// Formats combat damage compactly according to the active UI locale.
pub fn formatDamageCompact(buffer: []u8, value: u64) [:0]u8 {
    const fval: f64 = @floatFromInt(value);
    if (current == .en) {
        if (value < 1_000) return bufPrintTruncateZ(buffer, "{d}", .{value});
        if (value < 1_000_000) return bufPrintTruncateZ(buffer, "{d:.1}K", .{fval / 1_000.0});
        if (value < 1_000_000_000) return bufPrintTruncateZ(buffer, "{d:.2}M", .{fval / 1_000_000.0});
        return bufPrintTruncateZ(buffer, "{d:.2}B", .{fval / 1_000_000_000.0});
    }
    if (value < 10_000) return bufPrintTruncateZ(buffer, "{d}", .{value});
    if (value < 100_000_000) return bufPrintTruncateZ(buffer, "{d:.1}万", .{fval / 10_000.0});
    return bufPrintTruncateZ(buffer, "{d:.2}亿", .{fval / 100_000_000.0});
}

fn isAsciiVowel(ch: u8) bool {
    return switch (ch) {
        'a', 'e', 'i', 'o', 'u', 'A', 'E', 'I', 'O', 'U' => true,
        else => false,
    };
}

/// Generates an expanded pseudo-localized string (`[!! ... !!]`) preserving
/// `{...}` placeholders and ImGui `###...` ID suffixes verbatim.
pub fn formatPseudoEnXa(buffer: []u8, source: []const u8) [:0]u8 {
    std.debug.assert(buffer.len >= 1);
    const id_split = std.mem.indexOf(u8, source, "###");
    const visible = if (id_split) |pos| source[0..pos] else source;
    const suffix = if (id_split) |pos| source[pos..] else "";

    var w: std.Io.Writer = .fixed(buffer[0 .. buffer.len - 1]);
    w.writeAll("[!! ") catch return finishTruncateZ(buffer, w.end);

    var i: usize = 0;
    while (i < visible.len) {
        const ch = visible[i];
        if (ch == '{') {
            const close = std.mem.indexOfScalarPos(u8, visible, i + 1, '}') orelse {
                w.writeByte(ch) catch break;
                i += 1;
                continue;
            };
            w.writeAll(visible[i .. close + 1]) catch break;
            i = close + 1;
            continue;
        }
        w.writeByte(ch) catch break;
        if (isAsciiVowel(ch)) {
            w.writeByte(ch) catch break;
        }
        i += 1;
    }

    w.writeAll(" !!]") catch return finishTruncateZ(buffer, w.end);
    if (suffix.len != 0) {
        w.writeAll(suffix) catch return finishTruncateZ(buffer, w.end);
    }
    return finishTruncateZ(buffer, w.end);
}

/// Checks that Chinese and English templates share the exact same `{...}`
/// placeholder sequence (ignoring escaped `{{` and `}}`).
pub fn validatePlaceholderParity(chinese: []const u8, english: []const u8) bool {
    var ci: usize = 0;
    var ei: usize = 0;
    while (true) {
        const ctok = nextPlaceholder(chinese, &ci);
        const etok = nextPlaceholder(english, &ei);
        if (ctok == null and etok == null) return true;
        if (ctok == null or etok == null) return false;
        if (!std.mem.eql(u8, ctok.?, etok.?)) return false;
    }
}

fn nextPlaceholder(text: []const u8, index: *usize) ?[]const u8 {
    var i = index.*;
    while (i < text.len) {
        if (text[i] == '{') {
            if (i + 1 < text.len and text[i + 1] == '{') {
                i += 2;
                continue;
            }
            const close = std.mem.indexOfScalarPos(u8, text, i + 1, '}') orelse {
                index.* = text.len;
                return null;
            };
            index.* = close + 1;
            return text[i .. close + 1];
        } else if (text[i] == '}' and i + 1 < text.len and text[i + 1] == '}') {
            i += 2;
            continue;
        }
        i += 1;
    }
    index.* = text.len;
    return null;
}

/// Rejects banned internal jargon or decorative arrows in user-facing UI copy.
pub fn containsForbiddenUiCopy(text: []const u8) bool {
    const banned = [_][]const u8{
        "Schema 1",
        "schema 1",
        "→",
        "一键配装",
    };
    for (banned) |needle| {
        if (std.mem.indexOf(u8, text, needle) != null) return true;
    }
    return false;
}

test "automatic UI language follows the OS while explicit choices remain stable" {
    try std.testing.expectEqual(Language.zh_cn, resolve(.auto, true));
    try std.testing.expectEqual(Language.en, resolve(.auto, false));
    try std.testing.expectEqual(Language.zh_cn, resolve(.zh_cn, false));
    try std.testing.expectEqual(Language.en, resolve(.en, true));
}

test "bufPrintTruncateZ and formatTruncate preserve UTF-8 boundaries and NUL termination" {
    const prev = current;
    defer current = prev;

    // Normal bilingual formatting without truncation.
    var normal: [64]u8 = undefined;
    current = .zh_cn;
    try std.testing.expectEqualStrings("备份 3 个", formatTruncate(&normal, "备份 {d} 个", "Backups: {d}", .{3}));
    current = .en;
    try std.testing.expectEqualStrings("Backups: 3", formatTruncate(&normal, "备份 {d} 个", "Backups: {d}", .{3}));

    // 3-byte Chinese characters ("中"=3B, "文"=3B, "测"=3B) truncated across 1/2/3-byte boundaries.
    var b1: [1]u8 = undefined;
    try std.testing.expectEqualStrings("", bufPrintTruncateZ(&b1, "{s}", .{"中文测试"}));
    var b2: [2]u8 = undefined;
    try std.testing.expectEqualStrings("", bufPrintTruncateZ(&b2, "{s}", .{"中文测试"}));
    var b3: [3]u8 = undefined;
    try std.testing.expectEqualStrings("", bufPrintTruncateZ(&b3, "{s}", .{"中文测试"}));
    var b4: [4]u8 = undefined;
    try std.testing.expectEqualStrings("中", bufPrintTruncateZ(&b4, "{s}", .{"中文测试"}));
    var b5: [5]u8 = undefined;
    try std.testing.expectEqualStrings("中", bufPrintTruncateZ(&b5, "{s}", .{"中文测试"}));
    var b6: [6]u8 = undefined;
    try std.testing.expectEqualStrings("中", bufPrintTruncateZ(&b6, "{s}", .{"中文测试"}));
    var b7: [7]u8 = undefined;
    try std.testing.expectEqualStrings("中文", bufPrintTruncateZ(&b7, "{s}", .{"中文测试"}));

    // 4-byte emoji ("😀" = 4 bytes) and mixed ASCII + CJK across every tiny buffer size.
    var small: [12]u8 = undefined;
    for (1..small.len + 1) |cap| {
        const out = bufPrintTruncateZ(small[0..cap], "A😀中B", .{});
        try std.testing.expect(out.len < cap);
        try std.testing.expectEqual(@as(u8, 0), small[out.len]);
        try std.testing.expect(std.unicode.utf8ValidateSlice(out));
    }
    try std.testing.expectEqualStrings("A", bufPrintTruncateZ(small[0..5], "A😀中B", .{}));
    try std.testing.expectEqualStrings("A😀", bufPrintTruncateZ(small[0..6], "A😀中B", .{}));

    // Non-sentinel bufPrintTruncate on zero-length and tiny buffers.
    var empty: [0]u8 = .{};
    try std.testing.expectEqualStrings("", bufPrintTruncate(&empty, "abc", .{}));
    try std.testing.expectEqualStrings("中", bufPrintTruncate(small[0..5], "中文", .{}));

    // finishTruncateZ clamps multi-step writer lengths to valid UTF-8 + NUL.
    var multi: [12]u8 = undefined;
    for (1..multi.len + 1) |cap| {
        var writer: std.Io.Writer = .fixed(multi[0 .. cap - 1]);
        writer.writeAll("A😀中B") catch {};
        const out = finishTruncateZ(multi[0..cap], writer.end);
        try std.testing.expect(out.len < cap);
        try std.testing.expectEqual(@as(u8, 0), multi[out.len]);
        try std.testing.expect(std.unicode.utf8ValidateSlice(out));
    }
}

test "copy lint helpers format ladders, pseudo-localize, and verify parity" {
    const prev = current;
    defer current = prev;
    var buf: [128]u8 = undefined;

    try std.testing.expectEqualStrings("512 B", formatBytesLadder(&buf, 512));
    try std.testing.expectEqualStrings("1.5 KB", formatBytesLadder(&buf, 1536));
    try std.testing.expectEqualStrings("12.4 MB", formatBytesLadder(&buf, 13_002_342));
    try std.testing.expectEqualStrings("7.0 GB", formatBytesLadder(&buf, 7 * 1024 * 1024 * 1024));

    current = .zh_cn;
    try std.testing.expectEqualStrings("950", formatDamageCompact(&buf, 950));
    try std.testing.expectEqualStrings("1.2万", formatDamageCompact(&buf, 12_345));
    try std.testing.expectEqualStrings("1.25亿", formatDamageCompact(&buf, 125_000_000));
    current = .en;
    try std.testing.expectEqualStrings("950", formatDamageCompact(&buf, 950));
    try std.testing.expectEqualStrings("12.3K", formatDamageCompact(&buf, 12_345));
    try std.testing.expectEqualStrings("1.25M", formatDamageCompact(&buf, 1_250_000));
    try std.testing.expectEqualStrings("2.50B", formatDamageCompact(&buf, 2_500_000_000));

    // Pseudo-localization expands text while keeping placeholders and ImGui IDs verbatim.
    const xa = formatPseudoEnXa(&buf, "Save {d} items###save_btn");
    try std.testing.expectEqualStrings("[!! Saavee {d} iiteems !!]###save_btn", xa);
    try std.testing.expect(std.mem.endsWith(u8, xa, "###save_btn"));

    // Placeholder parity checks exact sequence and ignores escaped braces.
    try std.testing.expect(validatePlaceholderParity("保存 {d} 项 ({s})", "Save {d} items ({s})"));
    try std.testing.expect(validatePlaceholderParity("{{literal}} {d}", "{{x}} {d}"));
    try std.testing.expect(!validatePlaceholderParity("保存 {d} 项", "Save {s} items"));
    try std.testing.expect(!validatePlaceholderParity("保存 {d} 项", "Save items"));

    // Forbidden UI copy detection.
    try std.testing.expect(containsForbiddenUiCopy("Archive uses Schema 1"));
    try std.testing.expect(containsForbiddenUiCopy("schema 1 format"));
    try std.testing.expect(containsForbiddenUiCopy("Next →"));
    try std.testing.expect(containsForbiddenUiCopy("一键配装"));
    try std.testing.expect(!containsForbiddenUiCopy("配装方案"));
    try std.testing.expect(!containsForbiddenUiCopy("发放 1 件音擎"));

    // copyTruncate preserves UTF-8 codepoint boundaries and appends ellipsis on overflow.
    var small: [9]u8 = undefined;
    try std.testing.expect(copyTruncate(&small, "失败信息很长"));
    const shortened = std.mem.sliceTo(&small, 0);
    try std.testing.expect(std.unicode.utf8ValidateSlice(shortened));
    try std.testing.expectEqualStrings("失...", shortened);
    var fit: [16]u8 = undefined;
    try std.testing.expect(!copyTruncate(&fit, "原始结果"));
    try std.testing.expectEqualStrings("原始结果", std.mem.sliceTo(&fit, 0));
}
