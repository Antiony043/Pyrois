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
};

pub fn packUnit(arena: std.mem.Allocator, assets: *const Assets, player: *const Player, avatar: *const Player.Avatar) !pb.AvatarUnitInfo {
    const id = @backingInt(avatar.id);
    const tpl = findBattleTemplate(assets, id) orelse return error.MissingBattleTemplate;
    const adv = findAdvanceTemplate(assets, id, avatar.rank) orelse return error.MissingAdvanceTemplate;

    var stats: Property.Map = .empty;
    try stats.ensureTotalCapacity(arena, @typeInfo(Property).@"enum".field_names.len);

    loadAvatarBase(&stats, tpl, adv, avatar.level);
    applyCorePassive(&stats, assets, id, avatar.skills.core);
    applyEquippedWeapon(&stats, assets, player, avatar);
    applyEquippedDiscs(&stats, assets, player, avatar);

    // Reject oversized custom-disc modifiers before derived scaling amplifies them.
    for (stats.values()) |value| {
        if (std.math.cast(i32, value) == null) return error.BattlePropertyOutOfRange;
    }

    resolveDerivedStats(&stats);
    applyCoreConversions(&stats, id, avatar.skills.core);
    if (tpl.weapon_type == rupture_weapon_type) {
        addStat(&stats, .SkipDefAtk, @divFloor(getStat(&stats, .Atk) * 30, 100));
    }
    populateBattleStats(&stats);

    var unit: pb.AvatarUnitInfo = .{ .avatar_id = id };
    try unit.properties.ensureTotalCapacity(arena, stats.count());
    var it = stats.iterator();
    while (it.next()) |entry| {
        const clamped = std.math.cast(i32, entry.value_ptr.*) orelse return error.BattlePropertyOutOfRange;
        unit.properties.appendAssumeCapacity(.{ .key = @backingInt(entry.key_ptr.*), .value = clamped });
    }
    return unit;
}

fn findBattleTemplate(assets: *const Assets, id: u32) ?*const Assets.BattleAvatar {
    for (assets.battle_avatars) |*row| if (row.id == id) return row;
    return null;
}

fn findAdvanceTemplate(assets: *const Assets, id: u32, rank: u32) ?*const Assets.Advance {
    for (assets.advances) |*row| if (row.avatar_id == id and row.id == rank) return row;
    return null;
}

fn scaledGrowth(level: u32, growth: i32, advance: i32) i64 {
    const steps: f32 = @floatFromInt(level - 1);
    const step_rate: f32 = @floatFromInt(growth);
    const delta: i32 = @intFromFloat((steps * step_rate) / rate_scale);
    return @as(i64, delta) + advance;
}

fn loadAvatarBase(stats: *Property.Map, tpl: *const Assets.BattleAvatar, adv: *const Assets.Advance, level: u32) void {
    const entries = [_]struct { Property, i64 }{
        .{ .HpMaxBase, tpl.hp_max + scaledGrowth(level, tpl.health_growth, adv.hp_max) },
        .{ .AtkBase, tpl.attack + scaledGrowth(level, tpl.attack_growth, adv.attack) },
        .{ .DefBase, tpl.defence + scaledGrowth(level, tpl.defence_growth, adv.defence) },
        .{ .BreakStunBase, tpl.break_stun },
        .{ .CritBase, tpl.crit },
        .{ .CritDmgBase, tpl.crit_damage },
        .{ .SharpCriticalDamageBase, tpl.sharp_critical_damage },
        .{ .PenBase, 0 },
        .{ .PenValueBase, 0 },
        .{ .SpMaxBase, tpl.sp_bar_point },
        .{ .SpRecoverBase, tpl.sp_recover },
        .{ .ElementMysteryBase, tpl.element_mystery },
        .{ .ElementAbnormalPowerBase, tpl.element_abnormal_power },
        .{ .RpMaxBase, tpl.rp_max },
        .{ .RpRecoverBase, tpl.rp_recover },
        .{ .EpMaxBase, tpl.ep_max },
        .{ .EpRecoverBase, tpl.ep_recover },
    };
    for (entries) |entry| setStat(stats, entry[0], entry[1]);
}

fn applyCorePassive(stats: *Property.Map, assets: *const Assets, avatar_id: u32, core_level: u32) void {
    const target_skill_id = avatar_id * 1000 + core_level - 1;
    for (assets.passives) |*row| {
        if (row.skill_id != target_skill_id) continue;
        for (row.propertys) |prop| {
            const key = std.enums.fromInt(Property, prop.property) orelse continue;
            addStat(stats, key, prop.value);
        }
        return;
    }
}

fn applyEquippedWeapon(stats: *Property.Map, assets: *const Assets, player: *const Player, avatar: *const Player.Avatar) void {
    const uid = avatar.weapon_uid.get() orelse return;
    const weapon = player.weapon(uid).?;
    const wid = @backingInt(weapon.id);
    const rarity = wid / 1000 % 10;

    const lvl = for (assets.weapon_levels) |*row| {
        if (row.rarity == rarity and row.level == weapon.level) break row;
    } else return;
    const star = for (assets.weapon_stars) |*row| {
        if (row.rarity == rarity and row.star == weapon.star) break row;
    } else return;

    const tpl = assets.findWeapon(wid).?;
    const lvl_rate: f32 = @floatFromInt(lvl.rate);
    const star_rate: f32 = @floatFromInt(star.star_rate);
    const rand_rate: f32 = @floatFromInt(star.rand_rate);

    const base_val: f32 = @floatFromInt(tpl.base_property.value);
    const lvl_add: i32 = @intFromFloat((base_val * lvl_rate) / rate_scale);
    const star_add: i32 = @intFromFloat((base_val * star_rate) / rate_scale);
    if (std.enums.fromInt(Property, tpl.base_property.property)) |key| {
        addStat(stats, key, @as(i64, tpl.base_property.value) + lvl_add + star_add);
    }

    const rand_val: f32 = @floatFromInt(tpl.rand_property.value);
    const rand_add: i32 = @intFromFloat((rand_val * rand_rate) / rate_scale);
    if (std.enums.fromInt(Property, tpl.rand_property.property)) |key| {
        addStat(stats, key, @as(i64, tpl.rand_property.value) + rand_add);
    }
}

fn applyEquippedDiscs(stats: *Property.Map, assets: *const Assets, player: *const Player, avatar: *const Player.Avatar) void {
    var equipped_suits: [6]u32 = undefined;
    var disc_count: usize = 0;

    for (avatar.equipment.values()) |slot_uid| {
        const disc = player.equip(slot_uid.get() orelse continue).?;
        const id = @backingInt(disc.id);
        equipped_suits[disc_count] = id / 100 * 100;
        disc_count += 1;

        const rarity = id / 10 % 10;
        const main_rate: f32 = for (assets.disc_levels) |row| {
            if (row.rarity == rarity and row.level == disc.level) break @floatFromInt(row.property_rate);
        } else 1;

        for (disc.properties.items, 0..) |prop, index| {
            if (prop.key == 0) continue;
            const key = std.enums.fromInt(Property, prop.key) orelse {
                if (index == 0) break;
                continue;
            };
            const base: f32 = @floatFromInt(prop.base_value);
            const rolls: f32 = @floatFromInt(prop.add_value);
            const scaled: i64 = @intFromFloat(if (index == 0) base + base * main_rate / rate_scale else base * rolls);
            addStat(stats, key, scaled);
        }
    }

    const active_suits = equipped_suits[0..disc_count];
    for (active_suits, 0..) |suit_id, idx| {
        if (std.mem.findScalar(u32, active_suits[0..idx], suit_id) != null) continue;
        for (assets.suits) |suit| {
            if (suit.id != suit_id) continue;
            if (std.mem.countScalar(u32, active_suits, suit_id) >= suit.primary_condition) {
                for (suit.primary_suit_propertys) |prop| {
                    const key = std.enums.fromInt(Property, prop.property) orelse continue;
                    addStat(stats, key, prop.value);
                }
            }
            break;
        }
    }
}

fn resolveDerivedStats(stats: *Property.Map) void {
    for (derived_rules) |rule| {
        const base = getStat(stats, rule.base);
        const delta = getStat(stats, rule.delta);
        const ratio: f32 = @floatFromInt(getStat(stats, rule.ratio));
        const raw_scaled = (@as(f32, @floatFromInt(base)) * ratio) / rate_scale;
        const scaled = if (rule.ceil_scaled) @ceil(raw_scaled) else raw_scaled;
        setStat(stats, rule.target, base + @as(i64, @intFromFloat(scaled)) + delta);
    }
}

fn applyCoreConversions(stats: *Property.Map, avatar_id: u32, core_level: u32) void {
    for (core_conversions) |conv| {
        if (conv.avatar_id != avatar_id) continue;
        const bonus = @divFloor(getStat(stats, conv.source) * conv.rates[core_level - 1], 100);
        addStat(stats, conv.dest, bonus);
    }
}

fn populateBattleStats(stats: *Property.Map) void {
    for (direct_mirrors) |mirror| {
        setStat(stats, mirror.dest, getStat(stats, mirror.source));
    }
    addStat(stats, .PenRatioBattle, getStat(stats, .Pen));
    addStat(stats, .PenDeltaBattle, getStat(stats, .PenValue));
    addStat(stats, .Hp, getStat(stats, .HpMax));
}

fn addStat(stats: *Property.Map, key: Property, delta: i64) void {
    setStat(stats, key, getStat(stats, key) + delta);
}

fn setStat(stats: *Property.Map, key: Property, value: i64) void {
    stats.putAssumeCapacity(key, value);
}

fn getStat(stats: *const Property.Map, key: Property) i64 {
    return stats.get(key) orelse 0;
}

pub const Property = enum(u32) {
    pub const Map = std.array_hash_map.Auto(Property, i64);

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
