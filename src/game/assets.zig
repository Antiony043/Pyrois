// SPDX-License-Identifier: AGPL-3.0-only
// Consumed template fields and scene formats follow Remielle commit
// 749186529dacfdc543cec6af3485802cf9229852, gamesv/src/Assets/.
// Original data identity/license: ../../vendor/remielle/SOURCE.json and LICENSE.
// Copyright (c) 2026 ReversedRooms. Modified 2026-11 by Antiony043 (Pyrois).
// Local changes: runtime typed ZON parsing, validation and explicit ownership.
const std = @import("std");
const Assets = @This();
const Allocator = std.mem.Allocator;
const max_asset_bytes: usize = 64 * 1024 * 1024;
pub const Scene = @import("scene.zig");
pub const World = @import("world.zig");
pub const LoadDiagnostics = @import("load_diagnostics.zig");

pub const Avatar = struct { id: u32, camp: u32, audio_event_replace_param: []const u8 };
pub const Id = struct { id: u32 };
pub const Stat = struct { property: u32, value: i32 };
pub const BattleAvatar = struct {
    id: u32,
    weapon_type: i32,
    hp_max: i32,
    health_growth: i32,
    attack: i32,
    attack_growth: i32,
    break_stun: i32,
    defence: i32,
    defence_growth: i32,
    crit: i32,
    crit_damage: i32,
    sharp_critical_damage: i32,
    sp_bar_point: i32,
    sp_recover: i32,
    element_mystery: i32,
    element_abnormal_power: i32,
    rp_max: i32,
    rp_recover: i32,
    ep_max: i32,
    ep_recover: i32,
};
pub const Advance = struct { avatar_id: u32, id: u32, hp_max: i32, attack: i32, defence: i32 };
pub const Passive = struct { skill_id: u32, propertys: []const Stat };
pub const WeaponLevel = struct { rarity: u32, level: u32, rate: i32 };
pub const WeaponStar = struct { rarity: u32, star: u32, rand_rate: i32, star_rate: i32 };
pub const DiscLevel = struct { rarity: u32, level: u32, property_rate: i32 };
pub const Suit = struct { id: u32, primary_condition: u32, primary_suit_propertys: []const Stat };
pub const Layer = struct {
    entrance_id: u32,
    zone_id: u32,
    layer_id: u32,
    layer_index: u32,
    group_id: u32 = 0,
    sub_layer_index: u32 = 0,
};
pub const Form = struct { id: u32, avatar_id: u32 };
pub const BigScenePortal = struct { id: u32, area_id: u32 };
pub const BattleEvent = struct { id: u32, local_play_type: u32 };
pub const PlayType = struct { id: u32, local_play_type: u32 };
pub const LayerInfo = struct { layer_id: u32, layer_room_ids: []const u32 };
pub const DefaultNpc = struct { section_id: u32, tag_id: u32, interact_id: u32 };
pub const Rotation = struct { entrance_id: u32, group_id: u32, zone_id: u32, last_layer: u32 };
pub const ZoneQuest = struct { quest_id: u32, layer_id: u32 };
pub const Training = struct { id: u32, battle_event_id: u32 };
pub const BossBattleDifficulty = struct {
    id: u32,
    battle_type: u32,

    pub const boss_type: u32 = 1;
    pub const double_elite_type: u32 = 3;
};
pub const Weapon = struct { base_property: Stat, rand_property: Stat, item_id: u32, avatar_id: u32, star_limit: u32, refine_limit: u32 };
pub const Equipment = struct { item_id: u32 };
pub const Awakening = struct { id: u32, avatar_id: u32 };
pub const Skin = struct { id: u32, avatar_id: u32 };
pub const Section = struct { section_id: u32, name: []const u8, default_transform: []const u8 };
pub const Teleport = struct { teleport_id: u32, section_id: u32, transform_id: u32, client_visible: u32 };
pub const Level = struct { level: u32 };
pub const Area = struct { area_id: u32 };
pub const AreaGroup = struct { area_group_id: u32, is_map_visible: bool };

arena: std.heap.ArenaAllocator,
avatars: []const Avatar = &.{},
buddies: []const Id = &.{},
battle_avatars: []const BattleAvatar = &.{},
advances: []const Advance = &.{},
passives: []const Passive = &.{},
weapon_levels: []const WeaponLevel = &.{},
weapon_stars: []const WeaponStar = &.{},
disc_levels: []const DiscLevel = &.{},
suits: []const Suit = &.{},
zone_layers: []const Layer = &.{},
rotations: []const Rotation = &.{},
zone_quests: []const ZoneQuest = &.{},
free_training: Training = .{ .id = 0, .battle_event_id = 0 },
trainings: []const Training = &.{},
activity_battles: []const Training = &.{},
double_elite_quests: []const Training = &.{},
boss_battle_quests: []const Training = &.{},
boss_battle_difficulties: []const BossBattleDifficulty = &.{},
weapons: []const Weapon = &.{},
equipment: []const Equipment = &.{},
awakenings: []const Awakening = &.{},
skins: []const Skin = &.{},
sections: []const Section = &.{},
teleports: []const Teleport = &.{},
levels: []const Level = &.{},
unlocks: []const Id = &.{},
post_girls: []const Id = &.{},
camera_stickers: []const Id = &.{},
photo_frames: []const Id = &.{},
photo_gestures: []const Id = &.{},
photo_filters: []const Id = &.{},
areas: []const Area = &.{},
area_groups: []const AreaGroup = &.{},
objects: []const Scene.Object = &.{},
object_index: std.AutoHashMapUnmanaged(u32, usize) = .empty,
main_city: Scene.Graph = .{},
interacts: Scene.Graph = .{},
forms: []const Form = &.{},
big_scene_portals: []const BigScenePortal = &.{},
battle_events: []const BattleEvent = &.{},
play_types: []const PlayType = &.{},
layer_infos: []const LayerInfo = &.{},
default_npcs: []const DefaultNpc = &.{},
world: World = .{},

/// Directory is borrowed during loading. All tables/strings are subsequently
/// owned by Assets; no application state or account data lives here.
pub fn load(allocator: Allocator, io: std.Io, directory: std.Io.Dir) !Assets {
    return loadWithDiagnostics(allocator, io, directory, null);
}

pub fn loadWithDiagnostics(allocator: Allocator, io: std.Io, directory: std.Io.Dir, diag: ?*LoadDiagnostics) !Assets {
    var assets: Assets = .{ .arena = .init(allocator) };
    errdefer assets.deinit();
    const arena = assets.arena.allocator();
    try assets.loadSaveTables(allocator, arena, io, directory, diag);

    assets.battle_avatars = try loadSortedTable(BattleAvatar, "id", allocator, arena, io, directory, "AvatarBattleTemplateTb", diag);
    assets.advances = try loadSortedTable2(Advance, "avatar_id", "id", allocator, arena, io, directory, "AvatarLevelAdvanceTemplateTb", diag);
    assets.passives = try loadSortedTable(Passive, "skill_id", allocator, arena, io, directory, "AvatarPassiveSkillTemplateTb", diag);
    assets.weapon_levels = try loadSortedTable2(WeaponLevel, "rarity", "level", allocator, arena, io, directory, "WeaponLevelTemplateTb", diag);
    assets.weapon_stars = try loadSortedTable2(WeaponStar, "rarity", "star", allocator, arena, io, directory, "WeaponStarTemplateTb", diag);
    assets.disc_levels = try loadSortedTable2(DiscLevel, "rarity", "level", allocator, arena, io, directory, "EquipmentLevelTemplateTb", diag);
    assets.suits = try loadSortedTable(Suit, "id", allocator, arena, io, directory, "EquipmentSuitTemplateTb", diag);
    const zone_layers = try loadTableMutable(Layer, allocator, arena, io, directory, "ZoneInfoTemplateTb", diag);
    // Deadly Assault options belong to group 1001 (trial) or 1002 (extreme),
    // excluding entrance 901 (free training, which shares group 1001).
    var rotations: std.ArrayList(Rotation) = .empty;
    for (zone_layers) |layer| {
        if ((layer.group_id != 1001 and layer.group_id != 1002) or layer.entrance_id == 901) continue;
        for (rotations.items) |*rotation| {
            if (rotation.group_id != layer.group_id or rotation.zone_id != layer.zone_id) continue;
            rotation.last_layer = @max(rotation.last_layer, layer.layer_index);
            break;
        } else try rotations.append(arena, .{ .entrance_id = layer.entrance_id, .group_id = layer.group_id, .zone_id = layer.zone_id, .last_layer = layer.layer_index });
    }
    assets.rotations = rotations.items;
    sortZoneLayers(zone_layers);
    assets.zone_layers = zone_layers;
    assets.zone_quests = try loadSortedTable2(ZoneQuest, "layer_id", "quest_id", allocator, arena, io, directory, "HadalZoneQuestTemplateTb", diag);
    const training = try loadTableMutable(Training, allocator, arena, io, directory, "TrainingQuestTemplateTb", diag);
    if (training.len == 0 or training[0].id == 0 or training[0].battle_event_id == 0) {
        LoadDiagnostics.recordFile(diag, .asset_table, "TrainingQuestTemplateTb.zon", 0, 0, "missing default training entry", .{});
        return error.MissingDefaultTemplate;
    }
    assets.free_training = training[0];
    sortByKey(Training, training, "id");
    assets.trainings = training;
    assets.activity_battles = try loadSortedTable(Training, "id", allocator, arena, io, directory, "ActivityBattleQuestTemplateTb", diag);
    assets.double_elite_quests = try loadSortedTable(Training, "id", allocator, arena, io, directory, "DoubleEliteQuestTemplateTb", diag);
    assets.boss_battle_quests = try loadSortedTable(Training, "id", allocator, arena, io, directory, "BossBattleQuestTemplateTb", diag);
    assets.boss_battle_difficulties = try loadSortedTable(BossBattleDifficulty, "id", allocator, arena, io, directory, "BossBattleDifficultyTemplateTb", diag);
    assets.teleports = try loadSortedTable(Teleport, "teleport_id", allocator, arena, io, directory, "TeleportConfigTemplateTb", diag);
    assets.unlocks = try loadSortedTable(Id, "id", allocator, arena, io, directory, "UnlockConfigTemplateTb", diag);
    assets.camera_stickers = try loadSortedTable(Id, "id", allocator, arena, io, directory, "CameraStickersTemplateTb", diag);
    assets.photo_frames = try loadSortedTable(Id, "id", allocator, arena, io, directory, "PhotoFrameTemplateTb", diag);
    assets.photo_gestures = try loadSortedTable(Id, "id", allocator, arena, io, directory, "PhotoAvatarSpecialGestureTemplateTb", diag);
    assets.photo_filters = try loadSortedTable(Id, "id", allocator, arena, io, directory, "PhotoFiltersCfgTemplateTb", diag);
    assets.areas = try loadSortedTable(Area, "area_id", allocator, arena, io, directory, "UrbanAreaMapTemplateTb", diag);
    assets.area_groups = try loadSortedTable(AreaGroup, "area_group_id", allocator, arena, io, directory, "UrbanAreaMapGroupTemplateTb", diag);
    // Scene strings borrow these bytes, all with the same Assets lifetime.
    const object_bytes = directory.readFileAlloc(io, "bincfg/main_city_object_template_tb.remi", arena, .limited(max_asset_bytes)) catch |err| {
        LoadDiagnostics.recordFile(diag, .asset_scene, "main_city_object_template_tb.remi", 0, 0, "read failed: {t}", .{err});
        return err;
    };
    assets.objects = Scene.decodeObjects(arena, object_bytes) catch |err| {
        LoadDiagnostics.recordFile(diag, .asset_scene, "main_city_object_template_tb.remi", 0, 0, "decode failed: {t}", .{err});
        return err;
    };
    try assets.object_index.ensureTotalCapacity(arena, @intCast(assets.objects.len));
    for (assets.objects, 0..) |object, index| {
        const slot = assets.object_index.getOrPutAssumeCapacity(object.tag_id);
        if (slot.found_existing) {
            LoadDiagnostics.recordFile(diag, .asset_scene, "main_city_object_template_tb.remi", 0, 0, "duplicate tag_id={d}", .{object.tag_id});
            return error.DuplicateSceneId;
        }
        slot.value_ptr.* = index;
    }
    const main_city_bytes = directory.readFileAlloc(io, "graphs/main_city.remi", arena, .limited(max_asset_bytes)) catch |err| {
        LoadDiagnostics.recordFile(diag, .asset_scene, "main_city.remi", 0, 0, "read failed: {t}", .{err});
        return err;
    };
    assets.main_city = Scene.decodeGraph(arena, main_city_bytes, .main_city) catch |err| {
        LoadDiagnostics.recordFile(diag, .asset_scene, "main_city.remi", 0, 0, "decode failed: {t}", .{err});
        return err;
    };
    const interacts_bytes = directory.readFileAlloc(io, "graphs/interacts.remi", arena, .limited(max_asset_bytes)) catch |err| {
        LoadDiagnostics.recordFile(diag, .asset_scene, "interacts.remi", 0, 0, "read failed: {t}", .{err});
        return err;
    };
    assets.interacts = Scene.decodeGraph(arena, interacts_bytes, .interacts) catch |err| {
        LoadDiagnostics.recordFile(diag, .asset_scene, "interacts.remi", 0, 0, "decode failed: {t}", .{err});
        return err;
    };
    assets.big_scene_portals = try loadSortedTable(BigScenePortal, "id", allocator, arena, io, directory, "BigScenePortalTemplateTb", diag);
    assets.battle_events = try loadSortedTable(BattleEvent, "id", allocator, arena, io, directory, "BattleEventConfigTemplateTb", diag);
    assets.play_types = try loadSortedTable(PlayType, "id", allocator, arena, io, directory, "PlayTypeMappingTemplateTb", diag);
    assets.layer_infos = try loadSortedTable(LayerInfo, "layer_id", allocator, arena, io, directory, "LayerInfoTemplateTb", diag);
    assets.default_npcs = try loadTable(DefaultNpc, allocator, arena, io, directory, "MainCityDefaultNpcTb", diag);
    assets.world = World.load(allocator, arena, io, directory) catch |err| {
        LoadDiagnostics.recordFile(diag, .asset_world, "ConfigFloor_or_Group.bin", 0, 0, "world binary load failed: {t}", .{err});
        return err;
    };
    try assets.validateWithDiagnostics(diag);
    return assets;
}

/// Loads only the tables and floor index required by Player.validate, Player.initNew, and Preset.
pub fn loadForSaveValidation(allocator: Allocator, io: std.Io, directory: std.Io.Dir) !Assets {
    return loadForSaveValidationWithDiagnostics(allocator, io, directory, null);
}

pub fn loadForSaveValidationWithDiagnostics(allocator: Allocator, io: std.Io, directory: std.Io.Dir, diag: ?*LoadDiagnostics) !Assets {
    var assets: Assets = .{ .arena = .init(allocator) };
    errdefer assets.deinit();
    const arena = assets.arena.allocator();
    try assets.loadSaveTables(allocator, arena, io, directory, diag);
    assets.world = World.loadFloorsOnly(allocator, arena, io, directory) catch |err| {
        LoadDiagnostics.recordFile(diag, .asset_world, "ConfigFloor.bin", 0, 0, "world floor load failed: {t}", .{err});
        return err;
    };
    try assets.validateSaveTables(diag);
    return assets;
}

fn loadSaveTables(assets: *Assets, allocator: Allocator, arena: Allocator, io: std.Io, directory: std.Io.Dir, diag: ?*LoadDiagnostics) !void {
    assets.avatars = try loadSortedTable(Avatar, "id", allocator, arena, io, directory, "AvatarBaseTemplateTb", diag);
    assets.buddies = try loadSortedTable(Id, "id", allocator, arena, io, directory, "BuddyBaseTemplateTb", diag);
    assets.weapons = try loadSortedTable(Weapon, "item_id", allocator, arena, io, directory, "WeaponTemplateTb", diag);
    assets.equipment = try loadSortedTable(Equipment, "item_id", allocator, arena, io, directory, "EquipmentTemplateTb", diag);
    assets.awakenings = try loadSortedTable(Awakening, "id", allocator, arena, io, directory, "AvatarSpecialAwakenTemplateTb", diag);
    assets.skins = try loadSortedTable(Skin, "id", allocator, arena, io, directory, "AvatarSkinBaseTemplateTb", diag);
    assets.sections = try loadSortedTable(Section, "section_id", allocator, arena, io, directory, "SectionConfigTemplateTb", diag);
    assets.levels = try loadSortedTable(Level, "level", allocator, arena, io, directory, "YorozuyaLevelTemplateTb", diag);
    assets.post_girls = try loadSortedTable(Id, "id", allocator, arena, io, directory, "PostGirlConfigTemplateTb", diag);
    assets.forms = try loadSortedTable(Form, "id", allocator, arena, io, directory, "AvatarFormTemplateTb", diag);
}

pub fn deinit(assets: *Assets) void {
    assets.arena.deinit();
    assets.* = undefined;
}

fn loadTable(comptime T: type, gpa: Allocator, arena: Allocator, io: std.Io, dir: std.Io.Dir, comptime name: []const u8, diag: ?*LoadDiagnostics) ![]const T {
    return loadTableMutable(T, gpa, arena, io, dir, name, diag);
}

fn loadTableMutable(comptime T: type, gpa: Allocator, arena: Allocator, io: std.Io, dir: std.Io.Dir, comptime name: []const u8, diag: ?*LoadDiagnostics) ![]T {
    const filename = name ++ ".zon";
    const source = dir.readFileAllocOptions(io, "filecfg/" ++ filename, gpa, .limited(max_asset_bytes), .of(u8), 0) catch |err| {
        LoadDiagnostics.recordFile(diag, .asset_table, filename, 0, 0, "read failed: {t}", .{err});
        return err;
    };
    defer gpa.free(source);
    return parseTableWithDiagnostics(T, gpa, arena, source, filename, diag);
}

fn loadSortedTable(comptime T: type, comptime key: []const u8, gpa: Allocator, arena: Allocator, io: std.Io, dir: std.Io.Dir, comptime name: []const u8, diag: ?*LoadDiagnostics) ![]const T {
    const items = try loadTableMutable(T, gpa, arena, io, dir, name, diag);
    sortByKey(T, items, key);
    return items;
}

fn loadSortedTable2(comptime T: type, comptime k1: []const u8, comptime k2: []const u8, gpa: Allocator, arena: Allocator, io: std.Io, dir: std.Io.Dir, comptime name: []const u8, diag: ?*LoadDiagnostics) ![]const T {
    const items = try loadTableMutable(T, gpa, arena, io, dir, name, diag);
    std.sort.pdq(T, items, {}, struct {
        fn lessThan(_: void, a: T, b: T) bool {
            const va1 = @field(a, k1);
            const vb1 = @field(b, k1);
            if (va1 != vb1) return va1 < vb1;
            return @field(a, k2) < @field(b, k2);
        }
    }.lessThan);
    return items;
}

fn sortByKey(comptime T: type, items: []T, comptime key: []const u8) void {
    std.sort.pdq(T, items, {}, struct {
        fn lessThan(_: void, a: T, b: T) bool {
            return @field(a, key) < @field(b, key);
        }
    }.lessThan);
}

fn sortZoneLayers(items: []Layer) void {
    std.sort.pdq(Layer, items, {}, struct {
        fn lessThan(_: void, a: Layer, b: Layer) bool {
            if (a.zone_id != b.zone_id) return a.zone_id < b.zone_id;
            if (a.layer_index != b.layer_index) return a.layer_index < b.layer_index;
            return a.sub_layer_index < b.sub_layer_index;
        }
    }.lessThan);
}

/// Only fields consumed by the server are decoded; unrelated table columns are retained
/// in the fixed input files, not mirrored into an unused runtime database.
pub fn parseTable(comptime T: type, gpa: Allocator, arena: Allocator, source: [:0]const u8) ![]T {
    return parseTableWithDiagnostics(T, gpa, arena, source, "table.zon", null);
}

fn parseTableWithDiagnostics(
    comptime T: type,
    gpa: Allocator,
    arena: Allocator,
    source: [:0]const u8,
    filename: []const u8,
    diag: ?*LoadDiagnostics,
) ![]T {
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    return std.zon.parse.fromSlice([]T, .{
        .gpa = gpa,
        .arena = arena,
        .source = source,
        .diagnostics = &diagnostics,
        .ignore_unknown_fields = true,
    }) catch |err| {
        if (err == error.ParseZon and diagnostics.errors.len != 0) {
            const loc = diagnostics.errors[0].loc;
            LoadDiagnostics.recordFile(diag, .asset_table, filename, @intCast(loc.line + 1), @intCast(loc.column + 1), "ZON parse failed", .{});
        } else {
            LoadDiagnostics.recordFile(diag, .asset_table, filename, 0, 0, "table decode failed: {t}", .{err});
        }
        return err;
    };
}

fn validateSaveTables(assets: *const Assets, diag: ?*LoadDiagnostics) !void {
    try unique(Avatar, assets.avatars, "id", "AvatarBaseTemplateTb.zon", diag);
    try unique(Id, assets.buddies, "id", "BuddyBaseTemplateTb.zon", diag);
    try unique(Weapon, assets.weapons, "item_id", "WeaponTemplateTb.zon", diag);
    try unique(Equipment, assets.equipment, "item_id", "EquipmentTemplateTb.zon", diag);
    try unique(Awakening, assets.awakenings, "id", "AvatarSpecialAwakenTemplateTb.zon", diag);
    try unique(Skin, assets.skins, "id", "AvatarSkinBaseTemplateTb.zon", diag);
    try unique(Section, assets.sections, "section_id", "SectionConfigTemplateTb.zon", diag);
    try unique(Level, assets.levels, "level", "YorozuyaLevelTemplateTb.zon", diag);
    try unique(Id, assets.post_girls, "id", "PostGirlConfigTemplateTb.zon", diag);
    try unique(Form, assets.forms, "id", "AvatarFormTemplateTb.zon", diag);
    if (assets.avatars.len == 0 or assets.buddies.len == 0 or assets.weapons.len == 0 or assets.levels.len == 0) {
        LoadDiagnostics.record(diag, .asset_validate, null, null, null, "empty core template table", .{});
        return error.EmptyTemplate;
    }
    if (assets.findAvatar(2011) == null or assets.findAvatar(2021) == null or assets.findSection(1) == null) {
        LoadDiagnostics.record(diag, .asset_validate, null, null, null, "missing default protagonist or section 1", .{});
        return error.MissingDefaultTemplate;
    }
    for (assets.weapons) |weapon| if (weapon.avatar_id != 0 and assets.findAvatar(weapon.avatar_id) == null) {
        LoadDiagnostics.record(diag, .asset_validate, null, weapon.avatar_id, null, "weapon template references missing avatar", .{});
        return error.InvalidReference;
    };
    for (assets.awakenings) |entry| if (assets.findAvatar(entry.avatar_id) == null) {
        LoadDiagnostics.record(diag, .asset_validate, null, entry.avatar_id, null, "awakening template references missing avatar", .{});
        return error.InvalidReference;
    };
    for (assets.skins) |entry| if (assets.findAvatar(entry.avatar_id) == null) {
        LoadDiagnostics.record(diag, .asset_validate, null, entry.avatar_id, null, "skin template references missing avatar", .{});
        return error.InvalidReference;
    };
    for (assets.forms) |entry| if (assets.findAvatar(entry.avatar_id) == null) {
        LoadDiagnostics.record(diag, .asset_validate, null, entry.avatar_id, null, "form template references missing avatar", .{});
        return error.InvalidReference;
    };
    if (assets.findSection(1).?.default_transform.len == 0) {
        LoadDiagnostics.record(diag, .asset_validate, null, 1, null, "section 1 default transform empty", .{});
        return error.InvalidTemplate;
    }
}

/// Checks identifiers and the relationships consumed by initialization/scene
/// lookup once, at the loading boundary. Does not modify or repair input.
pub fn validate(assets: *const Assets) !void {
    return validateWithDiagnostics(assets, null);
}

pub fn validateWithDiagnostics(assets: *const Assets, diag: ?*LoadDiagnostics) !void {
    try assets.validateSaveTables(diag);
    try unique(Teleport, assets.teleports, "teleport_id", "TeleportConfigTemplateTb.zon", diag);
    try unique(Id, assets.unlocks, "id", "UnlockConfigTemplateTb.zon", diag);
    try unique(Id, assets.camera_stickers, "id", "CameraStickersTemplateTb.zon", diag);
    try uniqueAllowZero(Id, assets.photo_frames, "id", "PhotoFrameTemplateTb.zon", diag);
    try unique(Id, assets.photo_gestures, "id", "PhotoAvatarSpecialGestureTemplateTb.zon", diag);
    try unique(Id, assets.photo_filters, "id", "PhotoFiltersCfgTemplateTb.zon", diag);
    try unique(Training, assets.trainings, "id", "TrainingQuestTemplateTb.zon", diag);
    try unique(Training, assets.activity_battles, "id", "ActivityBattleQuestTemplateTb.zon", diag);
    try unique(Training, assets.double_elite_quests, "id", "DoubleEliteQuestTemplateTb.zon", diag);
    try unique(Training, assets.boss_battle_quests, "id", "BossBattleQuestTemplateTb.zon", diag);
    try unique(BossBattleDifficulty, assets.boss_battle_difficulties, "id", "BossBattleDifficultyTemplateTb.zon", diag);
    if (assets.double_elite_quests.len == 0 or assets.boss_battle_quests.len == 0 or assets.boss_battle_difficulties.len == 0) {
        LoadDiagnostics.record(diag, .asset_validate, null, null, null, "empty boss battle or double elite template table", .{});
        return error.EmptyTemplate;
    }
    var has_boss_diff = false;
    var has_double_elite_diff = false;
    for (assets.boss_battle_difficulties) |entry| {
        if (entry.battle_type == BossBattleDifficulty.boss_type) has_boss_diff = true;
        if (entry.battle_type == BossBattleDifficulty.double_elite_type) has_double_elite_diff = true;
    }
    if (!has_boss_diff or !has_double_elite_diff) {
        LoadDiagnostics.record(diag, .asset_validate, null, null, null, "missing boss or double elite difficulty entries", .{});
        return error.MissingDefaultTemplate;
    }
    try unique(Area, assets.areas, "area_id", "UrbanAreaMapTemplateTb.zon", diag);
    try unique(AreaGroup, assets.area_groups, "area_group_id", "UrbanAreaMapGroupTemplateTb.zon", diag);
    try unique(BigScenePortal, assets.big_scene_portals, "id", "BigScenePortalTemplateTb.zon", diag);
    try unique(BattleEvent, assets.battle_events, "id", "BattleEventConfigTemplateTb.zon", diag);
    try unique(PlayType, assets.play_types, "id", "PlayTypeMappingTemplateTb.zon", diag);
    try unique(LayerInfo, assets.layer_infos, "layer_id", "LayerInfoTemplateTb.zon", diag);
    for (assets.activity_battles) |entry| if (assets.findBattleEvent(entry.battle_event_id) == null) {
        LoadDiagnostics.record(diag, .asset_validate, null, entry.battle_event_id, null, "activity battle references missing battle event", .{});
        return error.InvalidReference;
    };
    for (assets.trainings) |entry| if (assets.findBattleEvent(entry.battle_event_id) == null) {
        LoadDiagnostics.record(diag, .asset_validate, null, entry.battle_event_id, null, "training references missing battle event", .{});
        return error.InvalidReference;
    };
    for (assets.double_elite_quests) |entry| if (assets.findBattleEvent(entry.battle_event_id) == null) {
        LoadDiagnostics.record(diag, .asset_validate, null, entry.battle_event_id, null, "double elite quest references missing battle event", .{});
        return error.InvalidReference;
    };
    // Official BossBattleQuestTemplateTb includes placeholder entries with battle_event_id=0.
    for (assets.boss_battle_quests) |entry| if (entry.battle_event_id != 0 and assets.findBattleEvent(entry.battle_event_id) == null) {
        LoadDiagnostics.record(diag, .asset_validate, null, entry.battle_event_id, null, "boss battle quest references missing battle event", .{});
        return error.InvalidReference;
    };
    // The pinned teleport table includes section_id=0 for non-section entries.
    for (assets.teleports) |entry| if (entry.section_id != 0 and assets.findSection(entry.section_id) == null) {
        LoadDiagnostics.record(diag, .asset_validate, null, entry.section_id, null, "teleport references missing section", .{});
        return error.InvalidReference;
    };
    for (assets.main_city.events) |event| {
        if (assets.findSection(event.id) == null) {
            LoadDiagnostics.record(diag, .asset_validate, null, event.id, null, "main city event references missing section", .{});
            return error.InvalidReference;
        }
    }
    for ([_][]const Scene.Action{ assets.main_city.actions, assets.interacts.actions }) |actions| {
        for (actions) |action| switch (action) {
            .create_npc => |id| if (assets.findObject(id) == null) {
                LoadDiagnostics.record(diag, .asset_validate, null, id, null, "scene action references missing object", .{});
                return error.InvalidReference;
            },
            .change_interact => |change| if (assets.findObject(change.tag_id) == null) {
                LoadDiagnostics.record(diag, .asset_validate, null, change.tag_id, null, "interact action references missing object", .{});
                return error.InvalidReference;
            },
            .switch_section => |change| if (assets.findSection(change.section_id) == null) {
                LoadDiagnostics.record(diag, .asset_validate, null, change.section_id, null, "switch section references missing section", .{});
                return error.InvalidReference;
            },
            .open_ui => {},
        };
    }
}

fn unique(comptime T: type, items: []const T, comptime key: []const u8, table_name: []const u8, diag: ?*LoadDiagnostics) !void {
    return checkUnique(T, items, key, false, table_name, diag);
}

fn uniqueAllowZero(comptime T: type, items: []const T, comptime key: []const u8, table_name: []const u8, diag: ?*LoadDiagnostics) !void {
    return checkUnique(T, items, key, true, table_name, diag);
}

fn checkUnique(comptime T: type, items: []const T, comptime key: []const u8, comptime allow_zero: bool, table_name: []const u8, diag: ?*LoadDiagnostics) !void {
    for (items, 0..) |item, i| {
        const val = @field(item, key);
        if (!allow_zero and val == 0) {
            LoadDiagnostics.recordFile(diag, .asset_validate, table_name, 0, 0, "zero template id", .{});
            return error.InvalidTemplateId;
        }
        if (i == 0) continue;
        const prev = @field(items[i - 1], key);
        if (prev == val) {
            if (diag) |d| d.template_id = @intCast(val);
            LoadDiagnostics.recordFile(diag, .asset_validate, table_name, 0, 0, "duplicate template id", .{});
            return error.DuplicateTemplateId;
        }
        if (prev > val) {
            for (items[0 .. i - 1]) |earlier| if (@field(earlier, key) == val) {
                if (diag) |d| d.template_id = @intCast(val);
                LoadDiagnostics.recordFile(diag, .asset_validate, table_name, 0, 0, "duplicate template id", .{});
                return error.DuplicateTemplateId;
            };
        }
    }
}

fn binaryFind(comptime T: type, items: []const T, comptime key: []const u8, target: u32) ?*const T {
    const idx = std.sort.binarySearch(T, items, target, struct {
        fn cmp(k: u32, item: T) std.math.Order {
            return std.math.order(k, @field(item, key));
        }
    }.cmp) orelse return null;
    return &items[idx];
}

fn binaryFind2(comptime T: type, items: []const T, comptime k1: []const u8, comptime k2: []const u8, v1: u32, v2: u32) ?*const T {
    const idx = std.sort.binarySearch(T, items, .{ v1, v2 }, struct {
        fn cmp(target: struct { u32, u32 }, item: T) std.math.Order {
            const ord1 = std.math.order(target[0], @field(item, k1));
            if (ord1 != .eq) return ord1;
            return std.math.order(target[1], @field(item, k2));
        }
    }.cmp) orelse return null;
    return &items[idx];
}

pub fn maxPlayerLevel(assets: *const Assets) u32 {
    if (assets.levels.len == 0) return 0;
    return assets.levels[assets.levels.len - 1].level;
}
pub fn findObject(assets: *const Assets, id: u32) ?*const Scene.Object {
    const index = assets.object_index.get(id) orelse return null;
    return &assets.objects[index];
}
pub fn findAvatar(assets: *const Assets, id: u32) ?*const Avatar {
    return binaryFind(Avatar, assets.avatars, "id", id);
}
pub fn findBuddy(assets: *const Assets, id: u32) ?*const Id {
    return binaryFind(Id, assets.buddies, "id", id);
}
pub fn findWeapon(assets: *const Assets, id: u32) ?*const Weapon {
    return binaryFind(Weapon, assets.weapons, "item_id", id);
}
pub fn findEquipment(assets: *const Assets, id: u32) ?*const Equipment {
    return binaryFind(Equipment, assets.equipment, "item_id", id);
}
pub fn findSection(assets: *const Assets, id: u32) ?*const Section {
    return binaryFind(Section, assets.sections, "section_id", id);
}
pub fn findSkin(assets: *const Assets, id: u32) ?*const Skin {
    return binaryFind(Skin, assets.skins, "id", id);
}
pub fn findAwakening(assets: *const Assets, id: u32) ?*const Awakening {
    return binaryFind(Awakening, assets.awakenings, "id", id);
}
pub fn findForm(assets: *const Assets, id: u32) ?*const Form {
    return binaryFind(Form, assets.forms, "id", id);
}
pub fn findPostGirl(assets: *const Assets, id: u32) ?*const Id {
    return binaryFind(Id, assets.post_girls, "id", id);
}
pub fn findZoneInfo(assets: *const Assets, zone_id: u32, layer_index: u32, sub_layer_index: u32) ?*const Layer {
    const idx = std.sort.binarySearch(Layer, assets.zone_layers, .{ zone_id, layer_index, sub_layer_index }, struct {
        fn cmp(target: struct { u32, u32, u32 }, item: Layer) std.math.Order {
            const o1 = std.math.order(target[0], item.zone_id);
            if (o1 != .eq) return o1;
            const o2 = std.math.order(target[1], item.layer_index);
            if (o2 != .eq) return o2;
            return std.math.order(target[2], item.sub_layer_index);
        }
    }.cmp) orelse return null;
    return &assets.zone_layers[idx];
}
pub fn zoneLayersForZone(assets: *const Assets, zone_id: u32) []const Layer {
    const start = std.sort.lowerBound(Layer, assets.zone_layers, zone_id, struct {
        fn cmp(target: u32, item: Layer) std.math.Order {
            return std.math.order(target, item.zone_id);
        }
    }.cmp);
    var end = start;
    while (end < assets.zone_layers.len and assets.zone_layers[end].zone_id == zone_id) : (end += 1) {}
    return assets.zone_layers[start..end];
}
pub fn findBattleEvent(assets: *const Assets, id: u32) ?*const BattleEvent {
    return binaryFind(BattleEvent, assets.battle_events, "id", id);
}
pub fn findPlayTypeByLocal(assets: *const Assets, local_play_type: u32) ?*const PlayType {
    for (assets.play_types) |*item| if (item.local_play_type == local_play_type) {
        return item;
    };
    return null;
}
pub fn findTraining(assets: *const Assets, id: u32) ?Training {
    return if (binaryFind(Training, assets.trainings, "id", id)) |ptr| ptr.* else null;
}
pub fn findActivityBattle(assets: *const Assets, id: u32) ?Training {
    return if (binaryFind(Training, assets.activity_battles, "id", id)) |ptr| ptr.* else null;
}
pub fn findDoubleEliteQuest(assets: *const Assets, id: u32) ?Training {
    return if (binaryFind(Training, assets.double_elite_quests, "id", id)) |ptr| ptr.* else null;
}
pub fn findBossBattleQuest(assets: *const Assets, id: u32) ?Training {
    return if (binaryFind(Training, assets.boss_battle_quests, "id", id)) |ptr| ptr.* else null;
}
pub fn hasBossBattleDifficulty(assets: *const Assets, battle_type: u32, difficulty_id: u32) bool {
    const entry = binaryFind(BossBattleDifficulty, assets.boss_battle_difficulties, "id", difficulty_id) orelse return false;
    return entry.battle_type == battle_type;
}
pub fn findLayerInfo(assets: *const Assets, layer_id: u32) ?*const LayerInfo {
    return binaryFind(LayerInfo, assets.layer_infos, "layer_id", layer_id);
}
pub fn findBattleAvatar(assets: *const Assets, id: u32) ?*const BattleAvatar {
    return binaryFind(BattleAvatar, assets.battle_avatars, "id", id);
}
pub fn findAdvance(assets: *const Assets, avatar_id: u32, rank: u32) ?*const Advance {
    return binaryFind2(Advance, assets.advances, "avatar_id", "id", avatar_id, rank);
}
pub fn findPassive(assets: *const Assets, skill_id: u32) ?*const Passive {
    return binaryFind(Passive, assets.passives, "skill_id", skill_id);
}
pub fn findWeaponLevel(assets: *const Assets, rarity: u32, level: u32) ?*const WeaponLevel {
    return binaryFind2(WeaponLevel, assets.weapon_levels, "rarity", "level", rarity, level);
}
pub fn findWeaponStar(assets: *const Assets, rarity: u32, star: u32) ?*const WeaponStar {
    return binaryFind2(WeaponStar, assets.weapon_stars, "rarity", "star", rarity, star);
}
pub fn findDiscLevel(assets: *const Assets, rarity: u32, level: u32) ?*const DiscLevel {
    return binaryFind2(DiscLevel, assets.disc_levels, "rarity", "level", rarity, level);
}
pub fn findSuit(assets: *const Assets, id: u32) ?*const Suit {
    return binaryFind(Suit, assets.suits, "id", id);
}
pub fn findZoneQuest(assets: *const Assets, layer_id: u32) ?*const ZoneQuest {
    const idx = std.sort.lowerBound(ZoneQuest, assets.zone_quests, layer_id, struct {
        fn cmp(target: u32, item: ZoneQuest) std.math.Order {
            return std.math.order(target, item.layer_id);
        }
    }.cmp);
    if (idx < assets.zone_quests.len and assets.zone_quests[idx].layer_id == layer_id) return &assets.zone_quests[idx];
    return null;
}
