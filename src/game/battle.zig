// SPDX-License-Identifier: AGPL-3.0-only

//! Combat stat aggregation for playable agents entering battle or Hollow runs.
// Combat conversion tables adapted from Remielle 7491865 gamesv/src/logic/battle/.
// Copyright (c) 2026 ReversedRooms. Modified 2026-11 by Antiony043 (Pyrois).
// See ../../vendor/remielle/LICENSE.

const std = @import("std");
const Assets = @import("assets.zig");
const Player = @import("player.zig");
const pb = @import("protocol").pb.main;

const rate_scale: f32 = 10_000.0;
const rupture_weapon_type: i32 = 6;

const DerivedRule = struct {
    target: Property,
    base: Property,
    ratio: Property = .None,
    delta: Property = .None,
    ceil_scaled: bool = false,
};

const derived_rules = [_]DerivedRule{
    .{ .target = .HpMax, .base = .HpMaxBase, .ratio = .HpMaxRatio, .delta = .HpMaxDelta, .ceil_scaled = true },
    .{ .target = .SpMax, .base = .SpMaxBase, .delta = .SpMaxDelta },
    .{ .target = .RpMax, .base = .RpMaxBase, .delta = .RpMaxDelta },
    .{ .target = .EpMax, .base = .EpMaxBase, .delta = .EpMaxDelta },
    .{ .target = .Atk, .base = .AtkBase, .ratio = .AtkRatio, .delta = .AtkDelta },
    .{ .target = .BreakStun, .base = .BreakStunBase, .ratio = .BreakStunRatio, .delta = .BreakStunDelta },
    .{ .target = .SkipDefAtk, .base = .SkipDefAtkBase, .delta = .SkipDefAtkDelta },
    .{ .target = .Def, .base = .DefBase, .ratio = .DefRatio, .delta = .DefDelta },
    .{ .target = .Crit, .base = .CritBase, .delta = .CritDelta },
    .{ .target = .CritDmg, .base = .CritDmgBase, .delta = .CritDmgDelta },
    .{ .target = .SharpCriticalDamage, .base = .SharpCriticalDamageBase, .delta = .SharpCriticalDamageDelta },
    .{ .target = .Pen, .base = .PenBase, .delta = .PenDelta },
    .{ .target = .PenValue, .base = .PenValueBase, .delta = .PenValueDelta },
    .{ .target = .SpRecover, .base = .SpRecoverBase, .ratio = .SpRecoverRatio, .delta = .SpRecoverDelta },
    .{ .target = .RpRecover, .base = .RpRecoverBase, .ratio = .RpRecoverRatio, .delta = .RpRecoverDelta },
    .{ .target = .EpRecover, .base = .EpRecoverBase, .ratio = .EpRecoverRatio, .delta = .EpRecoverDelta },
    .{ .target = .ElementMystery, .base = .ElementMysteryBase, .delta = .ElementMysteryDelta },
    .{ .target = .ElementAbnormalPower, .base = .ElementAbnormalPowerBase, .ratio = .ElementAbnormalPowerRatio, .delta = .ElementAbnormalPowerDelta },
    .{ .target = .AddedDamageRatio, .base = .AddedDamageRatio1, .delta = .AddedDamageRatio3 },
    .{ .target = .AddedDamageRatioPhysics, .base = .AddedDamageRatioPhysics1, .delta = .AddedDamageRatioPhysics3 },
    .{ .target = .AddedDamageRatioFire, .base = .AddedDamageRatioFire1, .delta = .AddedDamageRatioFire3 },
    .{ .target = .AddedDamageRatioIce, .base = .AddedDamageRatioIce1, .delta = .AddedDamageRatioIce3 },
    .{ .target = .AddedDamageRatioElec, .base = .AddedDamageRatioElec1, .delta = .AddedDamageRatioElec3 },
    .{ .target = .AddedDamageRatioEther, .base = .AddedDamageRatioEther1, .delta = .AddedDamageRatioEther3 },
    .{ .target = .SkipDefDamageRatio, .base = .SkipDefDamageRatio1, .delta = .SkipDefDamageRatio3 },
    .{ .target = .AddedDamageRatioWind, .base = .AddedDamageRatioWind1, .delta = .AddedDamageRatioWind3 },
};

const MirrorRule = struct {
    dest: Property,
    source: Property,
};

const direct_mirrors = [_]MirrorRule{
    .{ .dest = .HpMaxBattle, .source = .HpMax },
    .{ .dest = .AtkBattle, .source = .Atk },
    .{ .dest = .BreakStunBattle, .source = .BreakStun },
    .{ .dest = .SkipDefAtkBattle, .source = .SkipDefAtk },
    .{ .dest = .DefBattle, .source = .Def },
    .{ .dest = .CritBattle, .source = .Crit },
    .{ .dest = .CritDmgBattle, .source = .CritDmg },
    .{ .dest = .SharpCriticalDamageBattle, .source = .SharpCriticalDamage },
    .{ .dest = .SpRecoverBattle, .source = .SpRecover },
    .{ .dest = .ElementMysteryBattle, .source = .ElementMystery },
    .{ .dest = .ElementAbnormalPowerBattle, .source = .ElementAbnormalPower },
    .{ .dest = .AddedDamageRatioBattle, .source = .AddedDamageRatio },
    .{ .dest = .AddedDamageRatioPhysicsBattle, .source = .AddedDamageRatioPhysics },
    .{ .dest = .AddedDamageRatioFireBattle, .source = .AddedDamageRatioFire },
    .{ .dest = .AddedDamageRatioIceBattle, .source = .AddedDamageRatioIce },
    .{ .dest = .AddedDamageRatioElecBattle, .source = .AddedDamageRatioElec },
    .{ .dest = .AddedDamageRatioEtherBattle, .source = .AddedDamageRatioEther },
    .{ .dest = .RpRecoverBattle, .source = .RpRecover },
    .{ .dest = .SkipDefDamageRatioBattle, .source = .SkipDefDamageRatio },
    .{ .dest = .AddedDamageRatioWindBattle, .source = .AddedDamageRatioWind },
    .{ .dest = .EpRecoverBattle, .source = .EpRecover },
};

const CoreConversion = struct {
    avatar_id: u32,
    dest: Property,
    source: Property,
    rates: [7]i32,
};

// Agent-specific core passive stat conversions (percent of `source` added to `dest` per core rank 1..7).
const core_conversions = [_]CoreConversion{
    .{ .avatar_id = 1051, .dest = .SkipDefAtk, .source = .HpMax, .rates = @splat(10) },
    .{ .avatar_id = 1121, .dest = .Atk, .source = .Def, .rates = .{ 40, 46, 52, 60, 66, 72, 80 } },
    .{ .avatar_id = 1371, .dest = .SkipDefAtk, .source = .HpMax, .rates = @splat(10) },
    .{ .avatar_id = 1441, .dest = .SkipDefAtk, .source = .HpMax, .rates = @splat(10) },
    .{ .avatar_id = 1471, .dest = .SkipDefAtk, .source = .HpMax, .rates = @splat(10) },
    .{ .avatar_id = 1531, .dest = .SkipDefAtk, .source = .HpMax, .rates = @splat(10) },
    .{ .avatar_id = 1601, .dest = .Crit, .source = .CritDmg, .rates = @splat(35) },
    .{ .avatar_id = 1611, .dest = .Crit, .source = .CritDmg, .rates = @splat(35) },
    .{ .avatar_id = 1691, .dest = .SkipDefAtk, .source = .HpMax, .rates = @splat(10) },
};

pub fn packUnit(arena: std.mem.Allocator, assets: *const Assets, player: *const Player, avatar: *const Player.Avatar) !pb.AvatarUnitInfo {
    const id = @backingInt(avatar.id);
    const tpl = assets.findBattleAvatar(id) orelse return error.MissingBattleTemplate;
    const adv = assets.findAdvance(id, avatar.rank) orelse return error.MissingAdvanceTemplate;

    var stats: StatTable = .{};
    loadAvatarBase(&stats, tpl, adv, avatar.level);
    applyCorePassive(&stats, assets, id, avatar.skills.core);
    applyEquippedWeapon(&stats, assets, player, avatar);
    applyEquippedDiscs(&stats, assets, player, avatar);

    // Reject oversized custom-disc modifiers before derived scaling amplifies them.
    for (stats.values) |value| {
        if (std.math.cast(i32, value) == null) return error.BattlePropertyOutOfRange;
    }

    resolveDerivedStats(&stats);
    applyCoreConversions(&stats, id, avatar.skills.core);
    if (tpl.weapon_type == rupture_weapon_type) {
        stats.add(.SkipDefAtk, @divFloor(stats.get(.Atk) * 30, 100));
    }
    populateBattleStats(&stats);

    var unit: pb.AvatarUnitInfo = .{ .avatar_id = id };
    try unit.properties.ensureTotalCapacity(arena, stats.present.count());
    var iter = stats.present.iterator(.{});
    while (iter.next()) |idx| {
        const clamped = std.math.cast(i32, stats.values[idx]) orelse return error.BattlePropertyOutOfRange;
        unit.properties.appendAssumeCapacity(.{ .key = StatTable.property_keys[idx], .value = clamped });
    }
    return unit;
}

fn scaledGrowth(level: u32, growth: i32, advance: i32) i64 {
    const steps: f32 = @floatFromInt(level - 1);
    const step_rate: f32 = @floatFromInt(growth);
    const delta: i32 = @intFromFloat((steps * step_rate) / rate_scale);
    return @as(i64, delta) + advance;
}

fn loadAvatarBase(stats: *StatTable, tpl: *const Assets.BattleAvatar, adv: *const Assets.Advance, level: u32) void {
    stats.set(.HpMaxBase, tpl.hp_max + scaledGrowth(level, tpl.health_growth, adv.hp_max));
    stats.set(.AtkBase, tpl.attack + scaledGrowth(level, tpl.attack_growth, adv.attack));
    stats.set(.DefBase, tpl.defence + scaledGrowth(level, tpl.defence_growth, adv.defence));
    stats.set(.BreakStunBase, tpl.break_stun);
    stats.set(.CritBase, tpl.crit);
    stats.set(.CritDmgBase, tpl.crit_damage);
    stats.set(.SharpCriticalDamageBase, tpl.sharp_critical_damage);
    stats.set(.PenBase, 0);
    stats.set(.PenValueBase, 0);
    stats.set(.SpMaxBase, tpl.sp_bar_point);
    stats.set(.SpRecoverBase, tpl.sp_recover);
    stats.set(.ElementMysteryBase, tpl.element_mystery);
    stats.set(.ElementAbnormalPowerBase, tpl.element_abnormal_power);
    stats.set(.RpMaxBase, tpl.rp_max);
    stats.set(.RpRecoverBase, tpl.rp_recover);
    stats.set(.EpMaxBase, tpl.ep_max);
    stats.set(.EpRecoverBase, tpl.ep_recover);
}

fn applyCorePassive(stats: *StatTable, assets: *const Assets, avatar_id: u32, core_level: u32) void {
    const row = assets.findPassive(avatar_id * 1000 + core_level - 1) orelse return;
    for (row.propertys) |prop| {
        const key = std.enums.fromInt(Property, prop.property) orelse continue;
        stats.add(key, prop.value);
    }
}

fn applyEquippedWeapon(stats: *StatTable, assets: *const Assets, player: *const Player, avatar: *const Player.Avatar) void {
    const uid = avatar.weapon_uid.get() orelse return;
    const weapon = player.weapon(uid).?;
    const wid = @backingInt(weapon.id);
    const rarity = wid / 1000 % 10;

    const lvl = assets.findWeaponLevel(rarity, weapon.level) orelse return;
    const star = assets.findWeaponStar(rarity, weapon.star) orelse return;

    const tpl = assets.findWeapon(wid).?;
    const lvl_rate: f32 = @floatFromInt(lvl.rate);
    const star_rate: f32 = @floatFromInt(star.star_rate);
    const rand_rate: f32 = @floatFromInt(star.rand_rate);

    const base_val: f32 = @floatFromInt(tpl.base_property.value);
    const lvl_add: i32 = @intFromFloat((base_val * lvl_rate) / rate_scale);
    const star_add: i32 = @intFromFloat((base_val * star_rate) / rate_scale);
    if (std.enums.fromInt(Property, tpl.base_property.property)) |key| {
        stats.add(key, @as(i64, tpl.base_property.value) + lvl_add + star_add);
    }

    const rand_val: f32 = @floatFromInt(tpl.rand_property.value);
    const rand_add: i32 = @intFromFloat((rand_val * rand_rate) / rate_scale);
    if (std.enums.fromInt(Property, tpl.rand_property.property)) |key| {
        stats.add(key, @as(i64, tpl.rand_property.value) + rand_add);
    }
}

fn applyEquippedDiscs(stats: *StatTable, assets: *const Assets, player: *const Player, avatar: *const Player.Avatar) void {
    var equipped_suits: [6]u32 = undefined;
    var disc_count: usize = 0;

    for (avatar.equipment.values()) |slot_uid| {
        const disc = player.equip(slot_uid.get() orelse continue).?;
        const id = @backingInt(disc.id);
        equipped_suits[disc_count] = id / 100 * 100;
        disc_count += 1;

        const rarity = id / 10 % 10;
        const main_rate: f32 = if (assets.findDiscLevel(rarity, disc.level)) |row| @floatFromInt(row.property_rate) else 0;

        for (disc.properties.constSlice(), 0..) |prop, index| {
            if (prop.key == 0) continue;
            const key = std.enums.fromInt(Property, prop.key) orelse continue;
            const base: f32 = @floatFromInt(prop.base_value);
            const rolls: f32 = @floatFromInt(prop.add_value);
            const scaled: i64 = @intFromFloat(if (index == 0) base + base * main_rate / rate_scale else base * rolls);
            stats.add(key, scaled);
        }
    }

    const active_suits = equipped_suits[0..disc_count];
    for (active_suits, 0..) |suit_id, idx| {
        if (std.mem.findScalar(u32, active_suits[0..idx], suit_id) != null) continue;
        const suit = assets.findSuit(suit_id) orelse continue;
        if (std.mem.countScalar(u32, active_suits, suit_id) >= suit.primary_condition) {
            for (suit.primary_suit_propertys) |prop| {
                const key = std.enums.fromInt(Property, prop.property) orelse continue;
                stats.add(key, prop.value);
            }
        }
    }
}

fn resolveDerivedStats(stats: *StatTable) void {
    inline for (derived_rules) |rule| {
        const base = stats.get(rule.base);
        const delta = stats.get(rule.delta);
        if (comptime rule.ratio != .None) {
            const ratio: f32 = @floatFromInt(stats.get(rule.ratio));
            const raw_scaled = (@as(f32, @floatFromInt(base)) * ratio) / rate_scale;
            const scaled = if (comptime rule.ceil_scaled) @ceil(raw_scaled) else raw_scaled;
            stats.set(rule.target, base + @as(i64, @intFromFloat(scaled)) + delta);
        } else {
            stats.set(rule.target, base + delta);
        }
    }
}

fn applyCoreConversions(stats: *StatTable, avatar_id: u32, core_level: u32) void {
    inline for (core_conversions) |conv| {
        if (conv.avatar_id == avatar_id) {
            const bonus = @divFloor(stats.get(conv.source) * conv.rates[core_level - 1], 100);
            stats.add(conv.dest, bonus);
        }
    }
}

fn populateBattleStats(stats: *StatTable) void {
    inline for (direct_mirrors) |mirror| {
        stats.set(mirror.dest, stats.get(mirror.source));
    }
    stats.add(.PenRatioBattle, stats.get(.Pen));
    stats.add(.PenDeltaBattle, stats.get(.PenValue));
    stats.add(.Hp, stats.get(.HpMax));
}

const StatTable = struct {
    const property_info = @typeInfo(Property).@"enum";
    const property_values = property_info.field_values;
    const count = property_values.len;
    const property_keys: [count]u32 = blk: {
        var out: [count]u32 = undefined;
        for (property_values, 0..) |val, i| out[i] = @intCast(val);
        break :blk out;
    };
    // Dense 0..count-1 index enum constructed with O(N) comptime branch quota (Zig 0.17 @Enum).
    const Index = blk: {
        var dense: [count]u8 = undefined;
        for (0..count) |i| dense[i] = @intCast(i);
        break :blk @Enum(u8, .exhaustive, property_info.field_names, &dense);
    };

    values: [count]i64 = @splat(0),
    present: std.bit_set.Static(count) = .empty,

    fn indexOf(key: Property) usize {
        return switch (key) {
            inline else => |tag| @backingInt(@field(Index, @tagName(tag))),
        };
    }

    fn get(self: *const StatTable, key: Property) i64 {
        return self.values[indexOf(key)];
    }

    fn set(self: *StatTable, key: Property, value: i64) void {
        const idx = indexOf(key);
        self.values[idx] = value;
        self.present.set(idx);
    }

    fn add(self: *StatTable, key: Property, delta: i64) void {
        const idx = indexOf(key);
        self.values[idx] += delta;
        self.present.set(idx);
    }
};

pub const Property = enum(u32) {
    None = 0,
    Hp = 1,
    HpMax = 111,
    SpMax = 115,
    RpMax = 119,
    EpMax = 120,
    Atk = 121,
    BreakStun = 122,
    SkipDefAtk = 123,
    Def = 131,
    Crit = 201,
    CritDmg = 211,
    SharpCriticalDamage = 213,
    Pen = 231,
    PenValue = 232,
    SpRecover = 305,
    AddedDamageRatio = 307,
    ElementMystery = 312,
    ElementAbnormalPower = 314,
    AddedDamageRatioPhysics = 315,
    AddedDamageRatioFire = 316,
    AddedDamageRatioIce = 317,
    AddedDamageRatioElec = 318,
    AddedDamageRatioEther = 319,
    RpRecover = 320,
    SkipDefDamageRatio = 322,
    AddedDamageRatioWind = 323,
    EpRecover = 324,

    HpMaxBattle = 1111,
    AtkBattle = 1121,
    BreakStunBattle = 1122,
    SkipDefAtkBattle = 1123,
    DefBattle = 1131,
    CritBattle = 1201,
    CritDmgBattle = 1211,
    SharpCriticalDamageBattle = 1213,
    PenRatioBattle = 1231,
    PenDeltaBattle = 1232,
    SpRecoverBattle = 1305,
    AddedDamageRatioBattle = 1307,
    ElementMysteryBattle = 1312,
    ElementAbnormalPowerBattle = 1314,
    AddedDamageRatioPhysicsBattle = 1315,
    AddedDamageRatioFireBattle = 1316,
    AddedDamageRatioIceBattle = 1317,
    AddedDamageRatioElecBattle = 1318,
    AddedDamageRatioEtherBattle = 1319,
    RpRecoverBattle = 1320,
    SkipDefDamageRatioBattle = 1322,
    AddedDamageRatioWindBattle = 1323,
    EpRecoverBattle = 1324,

    HpMaxBase = 11101,
    SpMaxBase = 11501,
    RpMaxBase = 11901,
    EpMaxBase = 12001,
    AtkBase = 12101,
    BreakStunBase = 12201,
    SkipDefAtkBase = 12301,
    DefBase = 13101,
    CritBase = 20101,
    CritDmgBase = 21101,
    SharpCriticalDamageBase = 21301,
    PenBase = 23101,
    PenValueBase = 23201,
    SpRecoverBase = 30501,
    ElementMysteryBase = 31201,
    ElementAbnormalPowerBase = 31401,
    RpRecoverBase = 32001,
    EpRecoverBase = 32401,

    HpMaxRatio = 11102,
    AtkRatio = 12102,
    BreakStunRatio = 12202,
    DefRatio = 13102,
    SpRecoverRatio = 30502,
    ElementAbnormalPowerRatio = 31402,
    RpRecoverRatio = 32002,
    EpRecoverRatio = 32402,

    HpMaxDelta = 11103,
    SpMaxDelta = 11503,
    RpMaxDelta = 11903,
    EpMaxDelta = 12003,
    AtkDelta = 12103,
    BreakStunDelta = 12203,
    SkipDefAtkDelta = 12303,
    DefDelta = 13103,
    CritDelta = 20103,
    CritDmgDelta = 21103,
    SharpCriticalDamageDelta = 21303,
    PenDelta = 23103,
    PenValueDelta = 23203,
    SpRecoverDelta = 30503,
    ElementMysteryDelta = 31203,
    ElementAbnormalPowerDelta = 31403,
    RpRecoverDelta = 32003,
    EpRecoverDelta = 32403,

    AddedDamageRatio1 = 30701,
    AddedDamageRatio3 = 30703,
    AddedDamageRatioPhysics1 = 31501,
    AddedDamageRatioPhysics3 = 31503,
    AddedDamageRatioFire1 = 31601,
    AddedDamageRatioFire3 = 31603,
    AddedDamageRatioIce1 = 31701,
    AddedDamageRatioIce3 = 31703,
    AddedDamageRatioElec1 = 31801,
    AddedDamageRatioElec3 = 31803,
    AddedDamageRatioEther1 = 31901,
    AddedDamageRatioEther3 = 31903,
    SkipDefDamageRatio1 = 32201,
    SkipDefDamageRatio3 = 32203,
    AddedDamageRatioWind1 = 32301,
    AddedDamageRatioWind3 = 32303,
};

test "packUnit applies Hugie core HP conversion and Rupture attack conversion to SheerForce" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var directory = try std.Io.Dir.cwd().openDir(io, "assets/phlegon", .{});
    defer directory.close(io);
    var assets = try Assets.load(a, io, directory);
    defer assets.deinit();

    var player: Player = .{};
    defer player.deinit(a);
    const avatar: Player.Avatar = .{
        .id = @fromBackingInt(1691),
        .level = 60,
        .rank = 6,
        .skills = .{ .core = 7 },
    };
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    const unit = try packUnit(arena.allocator(), &assets, &player, &avatar);

    var hp_max: ?i32 = null;
    var atk: ?i32 = null;
    var sheer_force: ?i32 = null;
    for (unit.properties.items) |prop| {
        if (prop.key == @backingInt(Property.HpMax)) hp_max = prop.value;
        if (prop.key == @backingInt(Property.Atk)) atk = prop.value;
        if (prop.key == @backingInt(Property.SkipDefAtk)) sheer_force = prop.value;
    }
    const expected = @divFloor(hp_max.? * 10, 100) + @divFloor(atk.? * 30, 100);
    try std.testing.expectEqual(expected, sheer_force.?);
}

fn findProp(unit: *const pb.AvatarUnitInfo, key: Property) ?i32 {
    const raw = @backingInt(key);
    for (unit.properties.items) |prop| {
        if (prop.key == raw) return prop.value;
    }
    return null;
}

test "packUnit applies Ben DEF-to-ATK, CritDmg-to-Crit conversions, disc edge cases, and overflow guard" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var directory = try std.Io.Dir.cwd().openDir(io, "assets/phlegon", .{});
    defer directory.close(io);
    var assets = try Assets.load(a, io, directory);
    defer assets.deinit();

    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    var player: Player = .{};
    defer player.deinit(a);

    // 1121 (Ben): core rank 1 adds 40% DEF to ATK, core rank 7 adds 80% DEF to ATK.
    const ben_c1: Player.Avatar = .{ .id = @fromBackingInt(1121), .level = 60, .rank = 6, .skills = .{ .core = 1 } };
    const ben_c7: Player.Avatar = .{ .id = @fromBackingInt(1121), .level = 60, .rank = 6, .skills = .{ .core = 7 } };
    const u_c1 = try packUnit(arena.allocator(), &assets, &player, &ben_c1);
    const u_c7 = try packUnit(arena.allocator(), &assets, &player, &ben_c7);
    const def_c1 = findProp(&u_c1, .Def).?;
    const atk_c1 = findProp(&u_c1, .Atk).?;
    const atk_base_c1 = findProp(&u_c1, .AtkBase).?;
    try std.testing.expectEqual(atk_base_c1 + @divFloor(def_c1 * 40, 100), atk_c1);
    try std.testing.expect(findProp(&u_c7, .Atk).? > atk_c1);

    // 1601: CritDmg -> Crit 35% conversion.
    if (assets.findBattleAvatar(1601) != null and assets.findAdvance(1601, 6) != null) {
        const av1601: Player.Avatar = .{ .id = @fromBackingInt(1601), .level = 60, .rank = 6, .skills = .{ .core = 7 } };
        const u_1601 = try packUnit(arena.allocator(), &assets, &player, &av1601);
        const crit_base = findProp(&u_1601, .CritBase).? + (findProp(&u_1601, .CritDelta) orelse 0);
        const crit_dmg = findProp(&u_1601, .CritDmg).?;
        try std.testing.expectEqual(crit_base + @divFloor(crit_dmg * 35, 100), findProp(&u_1601, .Crit).?);
    }

    // Disc with unknown main property must NOT drop valid substats, and missing disc level falls back to 0 rate.
    var disc: Player.Equipment = .{
        .uid = @fromBackingInt(9001),
        .id = @fromBackingInt(31041),
        .level = 99, // missing in EquipmentLevelTemplateTb -> main_rate = 0
    };
    try disc.properties.append(.{ .key = 999999, .base_value = 100, .add_value = 1 });
    try disc.properties.append(.{ .key = @backingInt(Property.AtkDelta), .base_value = 19, .add_value = 3 });
    try player.equipment.append(a, disc);

    var av_with_disc: Player.Avatar = .{ .id = @fromBackingInt(1691), .level = 60, .rank = 6, .skills = .{ .core = 7 } };
    av_with_disc.equipment.at(.one).* = .fromUid(disc.uid);
    const u_disc = try packUnit(arena.allocator(), &assets, &player, &av_with_disc);
    try std.testing.expectEqual(@as(i32, 57), findProp(&u_disc, .AtkDelta).?);

    // Missing disc level with known main property applies base_value with 0% level bonus (not +0.01%).
    player.equipment.items[0].properties.slice()[0] = .{ .key = @backingInt(Property.HpMaxDelta), .base_value = 10000, .add_value = 1 };
    const u_zero_rate = try packUnit(arena.allocator(), &assets, &player, &av_with_disc);
    try std.testing.expectEqual(@as(i32, 10000), findProp(&u_zero_rate, .HpMaxDelta).?);

    // Extreme custom disc overflowing i32 returns BattlePropertyOutOfRange.
    player.equipment.items[0].properties.slice()[0] = .{ .key = @backingInt(Property.AtkDelta), .base_value = 2_000_000_000, .add_value = 1 };
    player.equipment.items[0].properties.slice()[1] = .{ .key = @backingInt(Property.AtkDelta), .base_value = 2_000_000_000, .add_value = 1 };
    try std.testing.expectError(error.BattlePropertyOutOfRange, packUnit(arena.allocator(), &assets, &player, &av_with_disc));
}

test "packUnit applies 21437789 hotfix CRIT Rate for Cecilia core passive and W-Engines 13024/14167" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var directory = try std.Io.Dir.cwd().openDir(io, "assets/phlegon", .{});
    defer directory.close(io);
    var assets = try Assets.load(a, io, directory);
    defer assets.deinit();

    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    var player: Player = .{};
    defer player.deinit(a);

    const w14167_uid: Player.WeaponUid = @fromBackingInt(5001);
    try player.weapons.append(a, .{ .uid = w14167_uid, .id = @fromBackingInt(14167), .level = 60, .star = 5, .refine = 1 });
    const w13024_uid: Player.WeaponUid = @fromBackingInt(5002);
    try player.weapons.append(a, .{ .uid = w13024_uid, .id = @fromBackingInt(13024), .level = 60, .star = 5, .refine = 1 });

    // Cecilia (1671) core rank 7 adds +1440 CritBase (20101), not AtkRatio (12102).
    const bare: Player.Avatar = .{ .id = @fromBackingInt(1671), .level = 60, .rank = 6, .skills = .{ .core = 7 } };
    const bare_unit = try packUnit(arena.allocator(), &assets, &player, &bare);
    const tpl = assets.findBattleAvatar(1671).?;
    try std.testing.expectEqual(tpl.crit + 1440, findProp(&bare_unit, .CritBase).?);
    try std.testing.expectEqual(@as(?i32, null), findProp(&bare_unit, .AtkRatio));

    // Weapon 14167 (Weapon_S_1671) & 13024 (Weapon_A_Common_24) add CritDelta (20103), not SpRecoverRatio (30502).
    var with_sig = bare;
    with_sig.weapon_uid = .fromUid(w14167_uid);
    const sig_unit = try packUnit(arena.allocator(), &assets, &player, &with_sig);
    try std.testing.expectEqual(@as(i32, 2400), findProp(&sig_unit, .CritDelta).?);
    try std.testing.expectEqual(@as(?i32, null), findProp(&sig_unit, .SpRecoverRatio));

    var with_a = bare;
    with_a.weapon_uid = .fromUid(w13024_uid);
    const a_unit = try packUnit(arena.allocator(), &assets, &player, &with_a);
    try std.testing.expectEqual(@as(i32, 1800), findProp(&a_unit, .CritDelta).?);
    try std.testing.expectEqual(@as(?i32, null), findProp(&a_unit, .SpRecoverRatio));
}
