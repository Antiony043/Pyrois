// Display-name helpers backed by the external Phlegon catalog (`templates.bin` or `filecfg/*.zon`).
// Optional labels never change gameplay IDs or override current templates.
const std = @import("std");
const game = @import("game");
const core = @import("phaethon");
const i18n = @import("i18n.zig");
const Disc = @import("disc.zig");

pub const Catalog = game.Assets.TemplateBin.GuiCatalog;
pub const Entry = game.Assets.TemplateBin.NameEntry;
pub const Kind = enum { avatar, weapon, disc, buddy };

var active: ?Catalog = null;

pub fn currentLocale() game.Assets.Locale {
    return if (i18n.current == .en) .en else .zh_cn;
}

pub fn loadFromDir(allocator: std.mem.Allocator, io: std.Io, assets_dir: std.Io.Dir) !void {
    const next = try game.Assets.TemplateBin.loadGuiCatalog(allocator, io, assets_dir);
    if (active) |*old| old.deinit();
    active = next;
    Disc.syncFromCatalog(&active.?);
}

pub fn loadFromDirPath(allocator: std.mem.Allocator, io: std.Io, path: []const u8) !void {
    var dir = if (std.fs.path.isAbsolute(path))
        try std.Io.Dir.openDirAbsolute(io, path, .{})
    else
        try std.Io.Dir.cwd().openDir(io, path, .{});
    defer dir.close(io);
    try loadFromDir(allocator, io, dir);
}

pub fn reloadForHost(host: *const core.Host) void {
    var config = core.Config.load(host.allocator, host.io, host.config_path, host.data_override) catch |err| {
        std.log.warn("Catalog config load skipped: {t}", .{err});
        return;
    };
    defer config.deinit();
    loadFromDirPath(host.allocator, host.io, config.assets_dir) catch |err| {
        std.log.warn("Catalog load failed ({s}): {t}", .{ config.assets_dir, err });
    };
}

pub fn deinit() void {
    if (active) |*old| old.deinit();
    active = null;
    Disc.resetRules();
}

pub fn isLoaded() bool {
    return active != null;
}

pub fn activeCatalog() ?*const Catalog {
    return if (active) |*c| c else null;
}

pub fn entries(kind: Kind) []const Entry {
    const c = active orelse return &.{};
    return switch (kind) {
        .avatar => c.avatars,
        .weapon => c.weapons,
        .disc => c.discs,
        .buddy => c.buddies,
    };
}

pub fn byDescendingId(kind: Kind) std.mem.ReverseIterator([]const Entry) {
    return std.mem.reverseIterator(entries(kind));
}

pub fn lookupEntry(kind: Kind, id: u32) ?Entry {
    const key = if (kind == .disc) id / 100 * 100 else id;
    const list = entries(kind);
    var lo: usize = 0;
    var hi: usize = list.len;
    while (lo < hi) {
        const mid = lo + (hi - lo) / 2;
        const cur = list[mid].id;
        if (cur == key) return list[mid];
        if (cur < key) lo = mid + 1 else hi = mid;
    }
    return null;
}

pub fn lookupLocale(kind: Kind, id: u32, locale: game.Assets.Locale) ?[:0]const u8 {
    const entry = lookupEntry(kind, id) orelse return null;
    const text = entry.label(locale);
    return if (text.len != 0) text else null;
}

pub fn isPlaceholderText(text: []const u8) bool {
    const trimmed = std.mem.trim(u8, text, " \t\r\n");
    return trimmed.len == 0 or std.mem.eql(u8, trimmed, "...") or std.mem.eql(u8, trimmed, "\xe2\x80\xa6");
}

pub fn lookup(kind: Kind, id: u32) ?[:0]const u8 {
    return lookupLocale(kind, id, currentLocale());
}

pub fn lookupOrId(kind: Kind, id: u32, buf: *[32]u8) [:0]const u8 {
    return lookup(kind, id) orelse i18n.bufPrintTruncateZ(buf, "ID {d}", .{id});
}

/// WeaponTemplateTb marks the 12xxx templates Weapon_B_*.
/// 14001..14003 (Cannon Rotor / Unfettered Game Ball / Electro-Lip Gloss) are
/// Battle Pass A-Rank W-Engines (`exp_recycle = 6000`), while S-Rank begins at 141xx.
pub fn isBRankWeapon(id: u32) bool {
    return id / 1000 % 10 == 2;
}

pub fn weaponRank(id: u32) u8 {
    if (id >= 14000 and id < 14100) return 'A';
    return switch (id / 1000 % 10) {
        4 => 'S',
        3 => 'A',
        2 => 'B',
        else => '?',
    };
}

test "weaponRank classifies 14001..14003 Battle Pass W-Engines as A-Rank and 141xx as S-Rank" {
    try std.testing.expectEqual(@as(u8, 'A'), weaponRank(14001));
    try std.testing.expectEqual(@as(u8, 'A'), weaponRank(14002));
    try std.testing.expectEqual(@as(u8, 'A'), weaponRank(14003));
    try std.testing.expectEqual(@as(u8, 'A'), weaponRank(13101));
    try std.testing.expectEqual(@as(u8, 'S'), weaponRank(14102));
    try std.testing.expectEqual(@as(u8, 'S'), weaponRank(14109));
    try std.testing.expectEqual(@as(u8, 'S'), weaponRank(14167));
    try std.testing.expectEqual(@as(u8, 'B'), weaponRank(12001));
    try std.testing.expect(isBRankWeapon(12001));
    try std.testing.expect(!isBRankWeapon(14001));
}
