// SPDX-License-Identifier: AGPL-3.0-only
// Random disc attributes from Remielle 7491865 rmctl/src/rand_properties.zig,
// also used by tools/New-PyroisRandomDisc.ps1.
// Copyright (c) 2026 ReversedRooms. See ../../vendor/remielle/LICENSE.
// Modified 2026-11 by Antiony043 (Pyrois).
const std = @import("std");
const game = @import("game");
const i18n = @import("i18n.zig");

const Property = game.Player.Equipment.Property;
pub const Stat = struct {
    key: u32,
    name: [:0]const u8,
    english_name: [:0]const u8,
    main_slot_mask: u8,
    main_base: u32,
    sub_base: u32,
    pub fn label(stat: Stat) [:0]const u8 {
        return if (i18n.current == .en) stat.english_name else stat.name;
    }

    pub fn acceptsMain(stat: Stat, slot: u8) bool {
        return slot >= 1 and slot <= 6 and (stat.main_slot_mask & (@as(u8, 1) << @intCast(slot - 1))) != 0;
    }

    pub fn referenceBase(stat: Stat, main: bool) u32 {
        const preferred = if (main) stat.main_base else stat.sub_base;
        return if (preferred != 0) preferred else if (main) stat.sub_base else stat.main_base;
    }
};

fn slotMask(slots: []const u8) u8 {
    var mask: u8 = 0;
    for (slots) |ch| {
        if (ch >= '1' and ch <= '6') mask |= @as(u8, 1) << @intCast(ch - '1');
    }
    return mask;
}

const fallback_stats = [_]Stat{
    // Slot-bound primary & flat/percent core stats
    .{ .key = 11103, .name = "生命值", .english_name = "HP", .main_slot_mask = slotMask("1"), .main_base = 550, .sub_base = 112 },
    .{ .key = 11102, .name = "生命值百分比", .english_name = "HP %", .main_slot_mask = slotMask("456"), .main_base = 750, .sub_base = 300 },
    .{ .key = 12103, .name = "攻击力", .english_name = "ATK", .main_slot_mask = slotMask("2"), .main_base = 79, .sub_base = 19 },
    .{ .key = 12102, .name = "攻击力百分比", .english_name = "ATK %", .main_slot_mask = slotMask("456"), .main_base = 750, .sub_base = 300 },
    .{ .key = 13103, .name = "防御力", .english_name = "DEF", .main_slot_mask = slotMask("3"), .main_base = 46, .sub_base = 15 },
    .{ .key = 13102, .name = "防御力百分比", .english_name = "DEF %", .main_slot_mask = slotMask("456"), .main_base = 1200, .sub_base = 480 },
    // Critical, penetration, anomaly, and utility stats
    .{ .key = 20103, .name = "暴击率", .english_name = "CRIT Rate", .main_slot_mask = slotMask("4"), .main_base = 600, .sub_base = 240 },
    .{ .key = 21103, .name = "暴击伤害", .english_name = "CRIT DMG", .main_slot_mask = slotMask("4"), .main_base = 1200, .sub_base = 480 },
    .{ .key = 23203, .name = "穿透值", .english_name = "PEN", .main_slot_mask = slotMask(""), .main_base = 0, .sub_base = 9 },
    .{ .key = 23103, .name = "穿透率", .english_name = "PEN Ratio", .main_slot_mask = slotMask("5"), .main_base = 600, .sub_base = 0 },
    .{ .key = 31203, .name = "异常精通", .english_name = "Anomaly Proficiency", .main_slot_mask = slotMask("4"), .main_base = 23, .sub_base = 9 },
    .{ .key = 31402, .name = "异常掌控", .english_name = "Anomaly Mastery", .main_slot_mask = slotMask("6"), .main_base = 750, .sub_base = 0 },
    .{ .key = 30502, .name = "能量自动回复", .english_name = "Energy Regen", .main_slot_mask = slotMask("6"), .main_base = 1500, .sub_base = 0 },
    .{ .key = 12202, .name = "冲击力", .english_name = "Impact", .main_slot_mask = slotMask("6"), .main_base = 450, .sub_base = 0 },
    // Elemental DMG bonuses ordered by attribute progression
    .{ .key = 31503, .name = "物理伤害加成", .english_name = "Physical DMG Bonus", .main_slot_mask = slotMask("5"), .main_base = 750, .sub_base = 0 },
    .{ .key = 31603, .name = "火属性伤害加成", .english_name = "Fire DMG Bonus", .main_slot_mask = slotMask("5"), .main_base = 750, .sub_base = 0 },
    .{ .key = 31703, .name = "冰属性伤害加成", .english_name = "Ice DMG Bonus", .main_slot_mask = slotMask("5"), .main_base = 750, .sub_base = 0 },
    .{ .key = 31803, .name = "电属性伤害加成", .english_name = "Electric DMG Bonus", .main_slot_mask = slotMask("5"), .main_base = 750, .sub_base = 0 },
    .{ .key = 31903, .name = "以太伤害加成", .english_name = "Ether DMG Bonus", .main_slot_mask = slotMask("5"), .main_base = 750, .sub_base = 0 },
    .{ .key = 32303, .name = "风属性伤害加成", .english_name = "Wind DMG Bonus", .main_slot_mask = slotMask("5"), .main_base = 750, .sub_base = 0 },
};

pub const max_stats: usize = 32;

pub const Rules = struct {
    stats: [max_stats]Stat = undefined,
    stat_len: usize = 0,
    max_upgrades: [3]u8 = .{ 3, 4, 5 },
    main_bases: [3][max_stats]u32 = @splat(@splat(0)),
    sub_bases: [3][max_stats]u32 = @splat(@splat(0)),

    fn findOrAppend(rules: *Rules, key: u32) !usize {
        for (rules.stats[0..rules.stat_len], 0..) |s, i| {
            if (s.key == key) return i;
        }
        if (rules.stat_len >= max_stats) return error.TooManyDiscStats;
        const idx = rules.stat_len;
        var zh: [:0]const u8 = "未知属性";
        var en: [:0]const u8 = "Unknown Stat";
        for (fallback_stats) |fb| {
            if (fb.key == key) {
                zh = fb.name;
                en = fb.english_name;
                break;
            }
        }
        rules.stats[idx] = .{
            .key = key,
            .name = zh,
            .english_name = en,
            .main_slot_mask = 0,
            .main_base = 0,
            .sub_base = 0,
        };
        rules.stat_len += 1;
        return idx;
    }

    pub fn fromTables(
        pools: []const game.Assets.EquipmentPropertyPool,
        slot_rules: []const game.Assets.EquipmentSlotRule,
    ) !Rules {
        if (pools.len == 0 or slot_rules.len == 0) return error.EmptyDiscRules;
        var out: Rules = .{};
        // Seed known keys in canonical display order so UI dropdowns remain stable.
        for (fallback_stats) |fb| {
            var present = false;
            for (pools) |row| {
                if (row.property_id == fb.key) {
                    present = true;
                    break;
                }
            }
            if (present) _ = try out.findOrAppend(fb.key);
        }
        var seen_quality: [3]bool = @splat(false);
        for (slot_rules) |sr| {
            if (sr.rarity < 2 or sr.rarity > 4 or sr.slot < 1 or sr.slot > 6) continue;
            const qi: usize = @intCast(sr.rarity - 2);
            const cap = sr.maxSubUpgrades();
            if (cap == 0 or cap > 15) return error.InvalidDiscRule;
            out.max_upgrades[qi] = @intCast(cap);
            seen_quality[qi] = true;

            const main_pool = game.Assets.equipmentPropertyPoolIn(pools, sr.main_pool_id);
            for (main_pool) |row| {
                if (row.base_value < 0) return error.InvalidDiscRule;
                const idx = try out.findOrAppend(row.property_id);
                const val: u32 = @intCast(row.base_value);
                out.main_bases[qi][idx] = val;
                if (sr.rarity == 4) {
                    out.stats[idx].main_slot_mask |= @as(u8, 1) << @intCast(sr.slot - 1);
                    out.stats[idx].main_base = val;
                }
            }
            const sub_pool = game.Assets.equipmentPropertyPoolIn(pools, sr.sub_pool_id);
            for (sub_pool) |row| {
                if (row.base_value < 0) return error.InvalidDiscRule;
                const idx = try out.findOrAppend(row.property_id);
                const val: u32 = @intCast(row.base_value);
                out.sub_bases[qi][idx] = val;
                if (sr.rarity == 4) {
                    out.stats[idx].sub_base = val;
                }
            }
        }
        for (seen_quality) |ok| {
            if (!ok) return error.InvalidDiscRule;
        }
        for (1..7) |slot_usize| {
            const slot: u8 = @intCast(slot_usize);
            var main_count: usize = 0;
            for (out.stats[0..out.stat_len]) |stat| {
                if (stat.acceptsMain(slot) and stat.main_base != 0) main_count += 1;
            }
            if (main_count == 0) return error.InvalidDiscRule;
        }
        var sub_count: usize = 0;
        for (out.stats[0..out.stat_len]) |stat| {
            if (stat.sub_base != 0) sub_count += 1;
        }
        if (sub_count < 5) return error.InvalidDiscRule;
        return out;
    }

    pub fn activeSlice(rules: *const Rules) []const Stat {
        return rules.stats[0..rules.stat_len];
    }

    pub fn maxSubUpgrades(rules: *const Rules, quality: Quality) u8 {
        return rules.max_upgrades[@backingInt(quality) - 2];
    }

    pub fn mainBaseFor(rules: *const Rules, quality: Quality, key: u32) ?u32 {
        const qi: usize = @backingInt(quality) - 2;
        for (rules.stats[0..rules.stat_len], 0..) |s, i| {
            if (s.key == key) return if (rules.main_bases[qi][i] != 0) rules.main_bases[qi][i] else null;
        }
        return null;
    }

    pub fn subBaseFor(rules: *const Rules, quality: Quality, key: u32) ?u32 {
        const qi: usize = @backingInt(quality) - 2;
        for (rules.stats[0..rules.stat_len], 0..) |s, i| {
            if (s.key == key) return if (rules.sub_bases[qi][i] != 0) rules.sub_bases[qi][i] else null;
        }
        return null;
    }
};

var active_rules: ?Rules = null;

pub fn syncFromCatalog(catalog: *const game.Assets.TemplateBin.GuiCatalog) void {
    active_rules = Rules.fromTables(catalog.equipment_property_pools, catalog.equipment_slot_rules) catch |err| {
        std.log.warn("Drive disc rules load skipped, using fallback: {t}", .{err});
        return;
    };
}

pub fn resetRules() void {
    active_rules = null;
}

pub fn activeStats() []const Stat {
    if (active_rules) |*r| return r.activeSlice();
    return &fallback_stats;
}

pub fn statByKey(key: u32) ?Stat {
    for (activeStats()) |stat| if (stat.key == key) return stat;
    return null;
}

pub fn maxSubUpgrades(quality: Quality) u8 {
    if (active_rules) |*r| return r.maxSubUpgrades(quality);
    return switch (quality) {
        .b => 3,
        .a => 4,
        .s => 5,
    };
}

pub fn mainBaseFor(quality: Quality, key: u32) ?u32 {
    if (active_rules) |*r| return r.mainBaseFor(quality, key);
    if (quality != .s) return null;
    const s = statByKey(key) orelse return null;
    return if (s.main_base != 0) s.main_base else null;
}

pub fn subBaseFor(quality: Quality, key: u32) ?u32 {
    if (active_rules) |*r| return r.subBaseFor(quality, key);
    if (quality != .s) return null;
    const s = statByKey(key) orelse return null;
    return if (s.sub_base != 0) s.sub_base else null;
}

/// Returns true for basis-point (10,000 = 100%) percentage properties in game templates.
pub fn isPercentProperty(key: u32) bool {
    return switch (key) {
        11103, 12101, 12103, 13101, 13103, 23203, 31203 => false,
        else => true,
    };
}

/// Concise in-game display name for preview cards (e.g., "防御力" alongside "4.8%").
pub fn propertyShortLabel(key: u32) [:0]const u8 {
    return switch (key) {
        11102, 11103 => i18n.tr("生命值", "HP"),
        12101 => i18n.tr("基础攻击力", "Base ATK"),
        12102, 12103 => i18n.tr("攻击力", "ATK"),
        12202 => i18n.tr("冲击力", "Impact"),
        13101 => i18n.tr("基础防御力", "Base DEF"),
        13102, 13103 => i18n.tr("防御力", "DEF"),
        20103 => i18n.tr("暴击率", "CRIT Rate"),
        21103 => i18n.tr("暴击伤害", "CRIT DMG"),
        23103 => i18n.tr("穿透率", "PEN Ratio"),
        23203 => i18n.tr("穿透值", "PEN"),
        30502 => i18n.tr("能量自动回复", "Energy Regen"),
        31203 => i18n.tr("异常精通", "Anomaly Prof."),
        31402 => i18n.tr("异常掌控", "Anomaly Mastery"),
        31503 => i18n.tr("物理伤害加成", "Physical DMG"),
        31603 => i18n.tr("火属性伤害加成", "Fire DMG"),
        31703 => i18n.tr("冰属性伤害加成", "Ice DMG"),
        31803 => i18n.tr("电属性伤害加成", "Electric DMG"),
        31903 => i18n.tr("以太伤害加成", "Ether DMG"),
        32303 => i18n.tr("风属性伤害加成", "Wind DMG"),
        else => if (statByKey(key)) |s| s.label() else i18n.tr("未知属性", "Unknown"),
    };
}

/// Formats a raw combat property value matching in-game presentation:
/// flat integers render as plain numbers (e.g. `2200`, `18`), while basis-point
/// ratios render as `%` with 1 decimal when non-integer (`4.8%`, `14.4%`, `30%`).
pub fn formatPropertyValue(buf: []u8, key: u32, raw_value: i64) [:0]const u8 {
    if (!isPercentProperty(key)) {
        return i18n.bufPrintTruncateZ(buf, "{d}", .{raw_value});
    }
    const neg = raw_value < 0;
    const abs_v: u64 = if (neg) @intCast(-raw_value) else @intCast(raw_value);
    const rounded_tenths = (abs_v + 5) / 10;
    const whole = rounded_tenths / 10;
    const frac = rounded_tenths % 10;
    const sign: []const u8 = if (neg) "-" else "";
    if (frac == 0) {
        return i18n.bufPrintTruncateZ(buf, "{s}{d}%", .{ sign, whole });
    }
    return i18n.bufPrintTruncateZ(buf, "{s}{d}.{d}%", .{ sign, whole, frac });
}

/// Computes Drive Disc main stat value using the exact same formula as `game/battle.zig`.
pub fn calcDiscMainValue(catalog: ?*const game.Assets.TemplateBin.GuiCatalog, quality: Quality, level: u8, base_value: u32) i64 {
    const rarity: u32 = @backingInt(quality);
    const rate: i32 = if (catalog) |cat|
        (if (cat.findDiscLevel(rarity, level)) |row| row.property_rate else 0)
    else switch (quality) {
        .s => @as(i32, @min(level, 15)) * 2000,
        .a => @as(i32, @min(level, 12)) * 2500,
        .b => @divTrunc(@as(i32, @min(level, 9)) * 10000 + 1, 3),
    };
    const base_f: f32 = @floatFromInt(base_value);
    const rate_f: f32 = @floatFromInt(rate);
    return @intFromFloat(base_f + base_f * rate_f / 10_000.0);
}

/// Computes Drive Disc substat value (`base_value * add_value`, where `add_value = 1 + extra_rolls`).
pub fn calcDiscSubValue(base_value: u32, add_value: u32) i64 {
    return @as(i64, base_value) * @as(i64, add_value);
}

/// Maps W-Engine level (1..60) to its corresponding promotion tier (1..5),
/// satisfying both `WeaponStarTemplateTb` caps (20/30/40/50/60) and `Weapon.validateSpec` (star >= 1).
pub fn weaponStarForLevel(level: u8) u8 {
    const lv = std.math.clamp(level, 1, 60);
    return @intCast(std.math.clamp((@as(u32, lv) - 1) / 10, 1, 5));
}

pub const WeaponComputedStats = struct {
    base_key: u32,
    base_value: i64,
    rand_key: u32,
    rand_value: i64,
};

/// Computes W-Engine base and advanced stats using the exact formula from `game/battle.zig`.
pub fn calcWeaponStats(catalog: *const game.Assets.TemplateBin.GuiCatalog, weapon_id: u32, level: u8, star: u8) ?WeaponComputedStats {
    const tpl = catalog.findWeaponSpec(weapon_id) orelse return null;
    const rarity: u32 = if (weapon_id >= 14000 and weapon_id < 14100) 3 else weapon_id / 1000 % 10;
    const lvl_row = catalog.findWeaponLevel(rarity, level) orelse return null;
    const star_row = catalog.findWeaponStar(rarity, star) orelse return null;

    const rate_scale: f32 = 10_000.0;
    const lvl_rate: f32 = @floatFromInt(lvl_row.rate);
    const star_rate: f32 = @floatFromInt(star_row.star_rate);
    const rand_rate: f32 = @floatFromInt(star_row.rand_rate);

    const base_val: f32 = @floatFromInt(tpl.base_property.value);
    const lvl_add: i32 = @intFromFloat((base_val * lvl_rate) / rate_scale);
    const star_add: i32 = @intFromFloat((base_val * star_rate) / rate_scale);

    const rand_val: f32 = @floatFromInt(tpl.rand_property.value);
    const rand_add: i32 = @intFromFloat((rand_val * rand_rate) / rate_scale);

    return .{
        .base_key = tpl.base_property.property,
        .base_value = @as(i64, tpl.base_property.value) + lvl_add + star_add,
        .rand_key = tpl.rand_property.property,
        .rand_value = @as(i64, tpl.rand_property.value) + rand_add,
    };
}

/// Quality digits match equipment/slot/rarity rows in the reference
/// catalog data and the current battle consumer. The separate star metadata
/// is not the disc's quality.
pub const Quality = enum(u8) { b = 2, a = 3, s = 4 };
pub const Free = struct {
    suit: u32 = 31000,
    slot: u8 = 1,
    quality: Quality = .s,
    level: u8 = 15,
    star: u8 = 5,
    sub_count: u8 = 0,
    properties: [5]Property = .{Property{ .key = 11103, .base_value = 550, .add_value = 1 }} ++ @as([4]Property, @splat(.{ .add_value = 1 })),

    pub fn templateId(draft: *const Free) error{ InvalidSuitId, InvalidSlot }!u32 {
        if (draft.suit == 0 or draft.suit % 100 != 0) return error.InvalidSuitId;
        if (draft.slot < 1 or draft.slot > 6) return error.InvalidSlot;
        return std.math.add(u32, draft.suit, @as(u32, @backingInt(draft.quality)) * 10 + draft.slot) catch error.InvalidSuitId;
    }

    /// Called only when the user chooses a different named stat. Reference
    /// values are the same fixed S-disc bases used by normal mode; free mode
    /// can use them on other qualities or overwrite them deliberately.
    pub fn selectStat(draft: *Free, row: usize, stat: Stat) void {
        draft.properties[row] = .{ .key = stat.key, .base_value = stat.referenceBase(row == 0), .add_value = 1 };
    }

    pub fn build(draft: *const Free) !game.Admin.DiscSpec {
        const id = try draft.templateId();
        if (draft.level > 15 or draft.star > 5 or draft.sub_count > 4) return error.InvalidMetadata;
        const properties = draft.properties[0 .. 1 + draft.sub_count];
        for (properties) |property| {
            if (property.key > 65535 or property.base_value > 65535 or property.add_value > 65535) return error.InvalidProperty;
        }
        return .{ .id = id, .level = draft.level, .star = draft.star, .properties = properties };
    }
};

/// Optional substats share a 5-upgrade limit; each populated substat starts at 1 roll.
pub const Normal = struct {
    suit: u32 = 31000,
    slot: u8 = 1,
    main: u32 = 11103,
    subs: [4]Substat = @splat(.{}),
    pub const Substat = struct { key: u32 = 0, rolls: u8 = 0 };

    pub fn build(draft: Normal, properties: *[5]Property) error{ InvalidSuitId, InvalidSlot, InvalidMain, InvalidSubstat, DuplicateStat, TooManyRolls }!game.Admin.DiscSpec {
        // The service checks the resulting piece ID against its loaded templates.
        if (draft.suit == 0 or draft.suit % 100 != 0) return error.InvalidSuitId;
        if (draft.slot < 1 or draft.slot > 6) return error.InvalidSlot;
        const id = std.math.add(u32, draft.suit, 40 + draft.slot) catch return error.InvalidSuitId;
        const main = statByKey(draft.main) orelse return error.InvalidMain;
        if (!main.acceptsMain(draft.slot)) return error.InvalidMain;
        properties[0] = .{ .key = main.key, .base_value = main.main_base, .add_value = 1 };
        var count: usize = 1;
        var remaining: u8 = maxSubUpgrades(.s);
        for (draft.subs) |sub| {
            if (sub.key == 0) {
                if (sub.rolls != 0) return error.InvalidSubstat;
                continue;
            }
            const stat = statByKey(sub.key) orelse return error.InvalidSubstat;
            if (stat.sub_base == 0) return error.InvalidSubstat;
            for (properties[0..count]) |prior| if (prior.key == sub.key) return error.DuplicateStat;
            if (sub.rolls > remaining) return error.TooManyRolls;
            remaining -= sub.rolls;
            properties[count] = .{ .key = sub.key, .base_value = stat.sub_base, .add_value = 1 + sub.rolls };
            count += 1;
        }
        return .{ .id = id, .level = 15, .star = 5, .properties = properties[0..count] };
    }
};

pub fn random(rng: std.Random, suit: u32, fixed_slot: ?u8, properties: *[5]Property) !game.Admin.DiscSpec {
    // S-rank disc IDs place rarity 4 and partition slot 1..6 in the final two digits.
    if (suit == 0 or suit % 100 != 0) return error.InvalidSuitId;
    const slot = if (fixed_slot) |chosen| blk: {
        if (chosen < 1 or chosen > 6) return error.InvalidSlot;
        break :blk chosen;
    } else rng.intRangeAtMost(u8, 1, 6);
    const all_stats = activeStats();
    var pool: [max_stats]Stat = undefined;
    var count: usize = 0;
    for (all_stats) |stat| {
        if (!stat.acceptsMain(slot)) continue;
        pool[count] = stat;
        count += 1;
    }
    if (count == 0) return error.InvalidDiscRule;
    const main = pool[rng.uintLessThan(usize, count)];
    properties[0] = .{ .key = main.key, .base_value = main.main_base, .add_value = 1 };
    count = 0;
    for (all_stats) |stat| {
        if (stat.key == main.key or stat.sub_base == 0) continue;
        pool[count] = stat;
        count += 1;
    }
    if (count < 4) return error.InvalidDiscRule;
    rng.shuffleWithIndex(Stat, pool[0..count], usize);
    const cap = maxSubUpgrades(.s);
    const total_upgrades = rng.intRangeAtMost(usize, if (cap > 1) cap - 1 else cap, cap);
    var upgrades: [4]u32 = .{ 0, 0, 0, 0 };
    for (0..total_upgrades) |_| upgrades[rng.uintLessThan(usize, 4)] += 1;
    for (properties[1..], pool[0..4], upgrades) |*prop, stat, extra| {
        prop.* = .{ .key = stat.key, .base_value = stat.sub_base, .add_value = 1 + extra };
    }
    return .{
        .id = try std.math.add(u32, suit, 40 + slot),
        .level = 15,
        .star = 5,
        .properties = properties,
    };
}

test "disc labels follow language without changing the constructed equipment" {
    const previous_language = i18n.current;
    defer i18n.current = previous_language;
    const draft: Normal = .{};
    var zh_properties: [5]Property = undefined;
    var en_properties: [5]Property = undefined;
    i18n.current = .zh_cn;
    try std.testing.expectEqualStrings("生命值", statByKey(11103).?.label());
    const zh_spec = try draft.build(&zh_properties);
    i18n.current = .en;
    try std.testing.expectEqualStrings("HP", statByKey(11103).?.label());
    const en_spec = try draft.build(&en_properties);
    try std.testing.expectEqual(zh_spec.id, en_spec.id);
    try std.testing.expectEqual(zh_spec.level, en_spec.level);
    try std.testing.expectEqual(zh_spec.star, en_spec.star);
    try std.testing.expectEqualSlices(Property, zh_spec.properties, en_spec.properties);
}

test "free disc selectors compose every quality and slot without using star as quality" {
    var draft: Free = .{ .star = 1 };
    for ([_]Quality{ .b, .a, .s }, [_]u32{ 31020, 31030, 31040 }) |quality, base| {
        draft.quality = quality;
        for (1..7) |slot| {
            draft.slot = @intCast(slot);
            const spec = try draft.build();
            try std.testing.expectEqual(base + @as(u32, @intCast(slot)), spec.id);
            try std.testing.expectEqual(1, spec.star);
        }
    }
    draft.suit = 34400;
    try std.testing.expectEqual(34446, (try draft.build()).id);
}

test "free disc named stat choices preserve nonstandard values and draft across language changes" {
    const previous_language = i18n.current;
    defer i18n.current = previous_language;
    var draft: Free = .{ .slot = 1, .quality = .a, .level = 7, .sub_count = 2 };
    // Percentage attack on slot 1 and the same stat twice are intentional here.
    draft.selectStat(0, statByKey(12102).?);
    draft.selectStat(1, statByKey(12102).?);
    draft.selectStat(2, statByKey(31402).?);
    try std.testing.expectEqual(750, draft.properties[0].base_value);
    try std.testing.expectEqual(300, draft.properties[1].base_value);
    try std.testing.expectEqual(750, draft.properties[2].base_value);
    draft.properties[0].base_value = 755;
    draft.properties[0].add_value = 9; // Advanced metadata remains untouched.
    draft.properties[1].add_value = 17;
    draft.properties[2].base_value = 812;
    i18n.current = .zh_cn;
    const before = try draft.build();
    i18n.current = .en;
    try std.testing.expectEqualStrings("ATK %", statByKey(before.properties[0].key).?.label());
    const after = try draft.build();
    try std.testing.expectEqual(31031, after.id);
    try std.testing.expectEqual(7, after.level);
    try std.testing.expectEqualSlices(Property, &.{
        .{ .key = 12102, .base_value = 755, .add_value = 9 },
        .{ .key = 12102, .base_value = 300, .add_value = 17 },
        .{ .key = 31402, .base_value = 812, .add_value = 1 },
    }, after.properties);
    try std.testing.expectEqual(before.id, after.id);
    const strict: Normal = .{ .slot = 1, .main = 12102 };
    var properties: [5]Property = undefined;
    try std.testing.expectError(error.InvalidMain, strict.build(&properties));
}

test "free disc rejects structural overflow without normal-mode restrictions" {
    var draft: Free = .{ .sub_count = 4 };
    draft.properties[4] = .{ .key = 65535, .base_value = 65535, .add_value = 65535 };
    try std.testing.expectEqual(5, (try draft.build()).properties.len);
    draft.properties[4].base_value = 65536;
    try std.testing.expectError(error.InvalidProperty, draft.build());
    draft.properties[4].base_value = 1;
    draft.properties[4].add_value = 65536;
    try std.testing.expectError(error.InvalidProperty, draft.build());
    draft.properties[4].add_value = 1;
    draft.properties[4].key = 65536;
    try std.testing.expectError(error.InvalidProperty, draft.build());
    draft.properties[4].key = 0;
    draft.sub_count = 5;
    try std.testing.expectError(error.InvalidMetadata, draft.build());
    draft.sub_count = 0;
    draft.slot = 0;
    try std.testing.expectError(error.InvalidSlot, draft.build());
    draft.slot = 1;
    draft.suit = 31041;
    try std.testing.expectError(error.InvalidSuitId, draft.build());
}

test "free disc selection applies and survives save validation with its exact properties" {
    const Store = @import("store");
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var asset_dir = try std.Io.Dir.cwd().openDir(io, "assets/phlegon", .{});
    defer asset_dir.close(io);
    var assets = try game.Assets.load(a, io, asset_dir);
    defer assets.deinit();
    // Every combination offered by the named picker exists in the fixed inputs.
    const Names = @import("names.zig");
    try Names.loadFromDir(a, io, asset_dir);
    defer Names.deinit();
    try std.testing.expect(Names.entries(.disc).len == 32);
    for (Names.entries(.disc)) |set| {
        var choice: Free = .{ .suit = set.id };
        for ([_]Quality{ .b, .a, .s }) |quality| {
            choice.quality = quality;
            for (1..7) |slot| {
                choice.slot = @intCast(slot);
                const piece = try choice.templateId();
                for (assets.equipment) |template| {
                    if (template.item_id == piece) break;
                } else return error.PickerOffersUnknownTemplate;
            }
        }
    }
    var store = try Store.open(a, io, tmp.dir, &assets);
    defer store.deinit();
    const account = try store.createOrLogin("free-disc-fixture", "test-pass");
    const player = try store.ensurePlayer(account);
    var arena: std.heap.ArenaAllocator = .init(a);
    defer arena.deinit();
    var draft: Free = .{ .suit = 31000, .slot = 6, .quality = .b, .level = 7, .star = 2, .sub_count = 1 };
    draft.selectStat(0, statByKey(23203).?); // Nonstandard main uses the sub base.
    draft.selectStat(1, statByKey(20103).?);
    draft.properties[1].base_value = 345;
    draft.properties[1].add_value = 12;
    const spec = try draft.build();
    _ = try game.Admin.apply(arena.allocator(), &assets, account.editPlayer(), .{
        .uid = account.data.id,
        .operation = .{ .discs = &.{spec} },
    });
    const item = player.equipment.items[0];
    try std.testing.expectEqual(31026, @backingInt(item.id));
    try std.testing.expectEqual(2, item.star);
    try std.testing.expectEqual(7, item.level);
    try std.testing.expectEqual(9, item.properties.constSlice()[0].base_value);
    try std.testing.expectEqualSlices(Property, spec.properties, item.properties.constSlice());
    try store.save(account);
    var reloaded = try Store.open(a, io, tmp.dir, &assets);
    defer reloaded.deinit();
    const loaded = reloaded.records.items[0].data.player.?.equipment.items[0];
    try std.testing.expectEqual(31026, @backingInt(loaded.id));
    try std.testing.expectEqual(item.uid, loaded.uid);
    try std.testing.expectEqualSlices(Property, spec.properties, loaded.properties.constSlice());
}

test "Rules.fromTables rejects missing S-rank slot main stats or fewer than 5 rollable substats" {
    const sub_pool_ok = [_]game.Assets.EquipmentPropertyPool{
        .{ .id = 1, .pool_id = 401, .weight = 100, .property_id = 11103, .base_value = 550 },
        .{ .id = 2, .pool_id = 402, .weight = 100, .property_id = 12103, .base_value = 79 },
        .{ .id = 3, .pool_id = 403, .weight = 100, .property_id = 13103, .base_value = 46 },
        .{ .id = 4, .pool_id = 404, .weight = 100, .property_id = 20103, .base_value = 600 },
        .{ .id = 5, .pool_id = 405, .weight = 100, .property_id = 31503, .base_value = 750 },
        .{ .id = 6, .pool_id = 406, .weight = 100, .property_id = 30502, .base_value = 1500 },
        .{ .id = 7, .pool_id = 4000, .weight = 100, .property_id = 11103, .base_value = 112 },
        .{ .id = 8, .pool_id = 4000, .weight = 100, .property_id = 11102, .base_value = 300 },
        .{ .id = 9, .pool_id = 4000, .weight = 100, .property_id = 12103, .base_value = 19 },
        .{ .id = 10, .pool_id = 4000, .weight = 100, .property_id = 12102, .base_value = 300 },
        .{ .id = 11, .pool_id = 4000, .weight = 100, .property_id = 13103, .base_value = 15 },
    };
    const all_slots_rules = [_]game.Assets.EquipmentSlotRule{
        .{ .id = 1, .rarity = 2, .slot = 1, .main_pool_id = 401, .sub_pool_id = 4000, .upgrade_step = 3, .max_level = 9 },
        .{ .id = 2, .rarity = 3, .slot = 1, .main_pool_id = 401, .sub_pool_id = 4000, .upgrade_step = 3, .max_level = 12 },
        .{ .id = 3, .rarity = 4, .slot = 1, .main_pool_id = 401, .sub_pool_id = 4000, .upgrade_step = 3, .max_level = 15 },
        .{ .id = 4, .rarity = 4, .slot = 2, .main_pool_id = 402, .sub_pool_id = 4000, .upgrade_step = 3, .max_level = 15 },
        .{ .id = 5, .rarity = 4, .slot = 3, .main_pool_id = 403, .sub_pool_id = 4000, .upgrade_step = 3, .max_level = 15 },
        .{ .id = 6, .rarity = 4, .slot = 4, .main_pool_id = 404, .sub_pool_id = 4000, .upgrade_step = 3, .max_level = 15 },
        .{ .id = 7, .rarity = 4, .slot = 5, .main_pool_id = 405, .sub_pool_id = 4000, .upgrade_step = 3, .max_level = 15 },
        .{ .id = 8, .rarity = 4, .slot = 6, .main_pool_id = 406, .sub_pool_id = 4000, .upgrade_step = 3, .max_level = 15 },
    };
    _ = try Rules.fromTables(&sub_pool_ok, &all_slots_rules);

    // Missing S-rank slot 6 rule fails with InvalidDiscRule.
    try std.testing.expectError(error.InvalidDiscRule, Rules.fromTables(&sub_pool_ok, all_slots_rules[0..7]));

    // Only 4 rollable substats (< 5 required when main stat overlaps) fails with InvalidDiscRule.
    try std.testing.expectError(error.InvalidDiscRule, Rules.fromTables(sub_pool_ok[0..10], &all_slots_rules));
}

test "disc and weapon preview value helpers match in-game stat formulas" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var dir = try std.Io.Dir.cwd().openDir(io, "assets/phlegon", .{});
    defer dir.close(io);
    var catalog = try game.Assets.TemplateBin.loadGuiCatalog(a, io, dir);
    defer catalog.deinit();

    var buf: [32]u8 = undefined;
    // In-game Lv.15 S-Rank Slot 1 HP: 550 * (1 + 30000/10000) = 2200
    const hp15 = calcDiscMainValue(&catalog, .s, 15, 550);
    try std.testing.expectEqual(@as(i64, 2200), hp15);
    try std.testing.expectEqualStrings("2200", formatPropertyValue(&buf, 11103, hp15));

    // In-game substats: DEF% +0 -> 4.8%, CRIT DMG +2 -> 14.4%, CRIT Rate +2 -> 7.2%, PEN +1 -> 18
    try std.testing.expectEqualStrings("4.8%", formatPropertyValue(&buf, 13102, calcDiscSubValue(480, 1)));
    try std.testing.expectEqualStrings("14.4%", formatPropertyValue(&buf, 21103, calcDiscSubValue(480, 3)));
    try std.testing.expectEqualStrings("7.2%", formatPropertyValue(&buf, 20103, calcDiscSubValue(240, 3)));
    try std.testing.expectEqualStrings("18", formatPropertyValue(&buf, 23203, calcDiscSubValue(9, 2)));
    // Whole percentages omit trailing .0
    try std.testing.expectEqualStrings("30%", formatPropertyValue(&buf, 12102, calcDiscMainValue(&catalog, .s, 15, 750)));
    try std.testing.expectEqualStrings("24%", formatPropertyValue(&buf, 20103, calcDiscMainValue(&catalog, .s, 15, 600)));

    // W-Engine level -> promotion mapping stays strictly within 1..5
    try std.testing.expectEqual(@as(u8, 1), weaponStarForLevel(1));
    try std.testing.expectEqual(@as(u8, 1), weaponStarForLevel(10));
    try std.testing.expectEqual(@as(u8, 1), weaponStarForLevel(20));
    try std.testing.expectEqual(@as(u8, 2), weaponStarForLevel(21));
    try std.testing.expectEqual(@as(u8, 2), weaponStarForLevel(30));
    try std.testing.expectEqual(@as(u8, 3), weaponStarForLevel(40));
    try std.testing.expectEqual(@as(u8, 4), weaponStarForLevel(50));
    try std.testing.expectEqual(@as(u8, 5), weaponStarForLevel(51));
    try std.testing.expectEqual(@as(u8, 5), weaponStarForLevel(60));

    // W-Engine live stat calculation produces positive Lv.60 ATK and advanced stat.
    const wstats = calcWeaponStats(&catalog, 14109, 60, weaponStarForLevel(60)).?;
    try std.testing.expectEqual(@as(u32, 12101), wstats.base_key);
    try std.testing.expect(wstats.base_value >= 600);
    try std.testing.expect(wstats.rand_value > 0);
}
