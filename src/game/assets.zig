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
pub const TemplateBin = @import("template_bin.zig");
pub const LoadDiagnostics = @import("load_diagnostics.zig");
pub const metadata_filename = "metadata.zon";

pub const Metadata = struct {
    client_version: []const u8 = "",
    data_revision: []const u8 = "",

    pub fn isValid(meta: Metadata) bool {
        if (meta.client_version.len == 0 or meta.client_version.len > 64) return false;
        for (meta.client_version) |c| {
            if (c < 0x20 or c == 0x7f) return false;
        }
        if (meta.data_revision.len == 0 or meta.data_revision.len > 32) return false;
        for (meta.data_revision) |c| {
            if (c < '0' or c > '9') return false;
        }
        return true;
    }
};

pub const Locale = enum { zh_cn, en };

pub const Avatar = struct { id: u32, camp: u32, name: []const u8 = "", audio_event_replace_param: []const u8 };
pub const Id = extern struct { id: u32 };
pub const Stat = extern struct { property: u32, value: i32 };
pub const BattleAvatar = extern struct {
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
pub const Advance = extern struct { avatar_id: u32, id: u32, hp_max: i32, attack: i32, defence: i32 };
pub const Passive = struct { skill_id: u32, propertys: []const Stat };
pub const WeaponLevel = extern struct { rarity: u32, level: u32, rate: i32 };
pub const WeaponStar = extern struct { rarity: u32, star: u32, rand_rate: i32, star_rate: i32 };
pub const DiscLevel = extern struct { rarity: u32, level: u32, property_rate: i32 };
pub const Suit = struct { id: u32, name: []const u8 = "", primary_condition: u32, primary_suit_propertys: []const Stat };
pub const Layer = struct {
    entrance_id: u32,
    zone_id: u32,
    layer_id: u32,
    layer_index: u32,
    group_id: u32 = 0,
    sub_layer_index: u32 = 0,
    name: []const u8 = "",
};
pub const Form = extern struct { id: u32, avatar_id: u32 };
pub const BigScenePortal = extern struct { id: u32, area_id: u32 };
pub const BattleEvent = extern struct { id: u32, local_play_type: u32 };
pub const PlayType = extern struct { id: u32, local_play_type: u32 };
pub const LayerInfo = struct {
    layer_id: u32,
    layer_room_ids: []const u32,
    big_scene_id: u32 = 0,
    floor_id: u32 = 0,
    spawn_pos: [3]i32 = .{ 0, 0, 0 },
};
pub const DefaultNpc = extern struct { section_id: u32, tag_id: u32, interact_id: u32 };
pub const Rotation = struct { entrance_id: u32, group_id: u32, zone_id: u32, last_layer: u32 };
pub const ZoneQuest = extern struct { quest_id: u32, layer_id: u32 };
pub const Training = extern struct { id: u32, battle_event_id: u32, training_type: u32 = 0 };
pub const BossBattleDifficulty = extern struct {
    id: u32,
    battle_type: u32,

    pub const boss_type: u32 = 1;
    pub const double_elite_type: u32 = 3;
};
pub const Weapon = struct {
    base_property: Stat,
    rand_property: Stat,
    item_id: u32,
    avatar_id: u32,
    star_limit: u32,
    refine_limit: u32,
    weapon_name: []const u8 = "",
};
pub const Equipment = extern struct { item_id: u32 };
pub const HadalRoomBuff = struct { room_id: u32, buff_ids: []const u32 };
pub const HadalBuff = struct { id: u32, title_key: []const u8 };
pub const EquipmentPropertyPool = extern struct {
    id: u32,
    pool_id: u32,
    weight: u32,
    property_id: u32,
    base_value: i32,
};
pub const EquipmentSlotRule = extern struct {
    id: u32,
    rarity: u32,
    slot: u32,
    main_pool_id: u32,
    sub_pool_id: u32,
    upgrade_step: u32,
    max_level: u32,

    pub fn maxSubUpgrades(rule: EquipmentSlotRule) u32 {
        return if (rule.upgrade_step == 0) 0 else rule.max_level / rule.upgrade_step;
    }
};
pub const AvatarSkillName = struct {
    skill_id: u32,
    avatar_id: u32,
    skill_type: u32,
    title_key: []const u8,
};
pub const TextMapEntry = struct {
    key: []const u8,
    chs: [:0]const u8,
    en: [:0]const u8,
};
pub const Awakening = extern struct { id: u32, avatar_id: u32 };
pub const Skin = extern struct { id: u32, avatar_id: u32 };
pub const Section = struct { section_id: u32, name: []const u8, default_transform: []const u8 };
pub const Teleport = extern struct { teleport_id: u32, section_id: u32, transform_id: u32, client_visible: u32 };
pub const Level = extern struct { level: u32 };
pub const Area = extern struct { area_id: u32 };
pub const AreaGroup = struct { area_group_id: u32, is_map_visible: bool };

comptime {
    for ([_]type{
        Id,         Stat,                  BattleAvatar,      Advance,        WeaponLevel,
        WeaponStar, DiscLevel,             Form,              BigScenePortal, BattleEvent,
        PlayType,   DefaultNpc,            ZoneQuest,         Training,       BossBattleDifficulty,
        Equipment,  Awakening,             Skin,              Teleport,       Level,
        Area,       EquipmentPropertyPool, EquipmentSlotRule,
    }) |Pod| {
        std.debug.assert(@alignOf(Pod) <= 4);
        std.debug.assert(std.meta.hasUniqueRepresentation(Pod));
    }
}

arena: std.heap.ArenaAllocator,
metadata: Metadata = .{},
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
shiyu_rotations: []const Rotation = &.{},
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
play_types_by_local: []const PlayType = &.{},
layer_infos: []const LayerInfo = &.{},
default_npcs: []const DefaultNpc = &.{},
hadal_room_buffs: []const HadalRoomBuff = &.{},
hadal_buffs: []const HadalBuff = &.{},
equipment_property_pools: []const EquipmentPropertyPool = &.{},
equipment_slot_rules: []const EquipmentSlotRule = &.{},
avatar_skill_names: []const AvatarSkillName = &.{},
text_map: []const TextMapEntry = &.{},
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

    if (try readAlignedExactOptional(arena, io, directory, TemplateBin.filename, diag)) |bin_bytes| {
        TemplateBin.decodeAllTables(arena, bin_bytes, &assets) catch |err| {
            LoadDiagnostics.recordFile(diag, .asset_table, TemplateBin.filename, 0, 0, "binary template decode failed: {t}", .{err});
            return err;
        };
    } else {
        try assets.loadAllZonTables(allocator, arena, io, directory, diag);
    }

    // Scene strings borrow these bytes, all with the same Assets lifetime.
    const object_bytes = directory.readFileAlloc(io, Scene.objects_filename, arena, .limited(max_asset_bytes)) catch |err| {
        LoadDiagnostics.recordFile(diag, .asset_scene, Scene.objects_filename, 0, 0, "read failed: {t}", .{err});
        return err;
    };
    assets.objects = Scene.decodeObjects(arena, object_bytes) catch |err| {
        LoadDiagnostics.recordFile(diag, .asset_scene, Scene.objects_filename, 0, 0, "decode failed: {t}", .{err});
        return err;
    };
    try assets.object_index.ensureTotalCapacity(arena, @intCast(assets.objects.len));
    for (assets.objects, 0..) |object, index| {
        const slot = assets.object_index.getOrPutAssumeCapacity(object.tag_id);
        if (slot.found_existing) {
            LoadDiagnostics.recordFile(diag, .asset_scene, Scene.objects_filename, 0, 0, "duplicate tag_id={d}", .{object.tag_id});
            return error.DuplicateSceneId;
        }
        slot.value_ptr.* = index;
    }
    assets.main_city = try loadSceneGraph(allocator, arena, io, directory, Scene.main_city_filename, .main_city, diag);
    assets.interacts = try loadSceneGraph(allocator, arena, io, directory, Scene.interacts_filename, .interacts, diag);
    assets.world = World.load(allocator, arena, io, directory) catch |err| {
        LoadDiagnostics.recordFile(diag, .asset_world, "ConfigFloor_or_Group.bin", 0, 0, "world binary load failed: {t}", .{err});
        return err;
    };
    try assets.validateWithDiagnostics(diag);
    assets.rotations = try buildRotations(arena, assets.zone_layers);
    assets.shiyu_rotations = try buildShiyuRotations(arena, assets.zone_layers);
    assets.free_training = try findFreeTraining(assets.trainings, diag);
    assets.play_types_by_local = try buildPlayTypesByLocal(arena, assets.play_types);
    return assets;
}

/// Parses and validates all 43 `.zon` template tables directly from `directory` (`filecfg/*.zon`)
/// without loading scene graphs or world binaries. Used by `tools/compile_templates.zig`.
pub fn loadZonTablesOnly(allocator: Allocator, io: std.Io, directory: std.Io.Dir) !Assets {
    var assets: Assets = .{ .arena = .init(allocator) };
    errdefer assets.deinit();
    const arena = assets.arena.allocator();
    try assets.loadAllZonTables(allocator, arena, io, directory, null);
    try assets.validateWithDiagnostics(null);
    assets.rotations = try buildRotations(arena, assets.zone_layers);
    assets.shiyu_rotations = try buildShiyuRotations(arena, assets.zone_layers);
    assets.free_training = try findFreeTraining(assets.trainings, null);
    assets.play_types_by_local = try buildPlayTypesByLocal(arena, assets.play_types);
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
    if (try readAlignedExactOptional(arena, io, directory, TemplateBin.filename, diag)) |bin_bytes| {
        TemplateBin.decodeSaveTables(arena, bin_bytes, &assets) catch |err| {
            LoadDiagnostics.recordFile(diag, .asset_table, TemplateBin.filename, 0, 0, "binary template decode failed: {t}", .{err});
            return err;
        };
    } else {
        try assets.loadSaveTables(allocator, arena, io, directory, diag);
    }
    assets.world = World.loadFloorsOnly(allocator, arena, io, directory) catch |err| {
        LoadDiagnostics.recordFile(diag, .asset_world, "ConfigFloor.bin", 0, 0, "world floor load failed: {t}", .{err});
        return err;
    };
    try assets.validateSaveTables(diag);
    return assets;
}

fn loadAllZonTables(assets: *Assets, allocator: Allocator, arena: Allocator, io: std.Io, directory: std.Io.Dir, diag: ?*LoadDiagnostics) !void {
    try assets.loadSaveTables(allocator, arena, io, directory, diag);

    assets.battle_avatars = try loadSortedTable(BattleAvatar, "id", allocator, arena, io, directory, "AvatarBattleTemplateTb", diag);
    assets.advances = try loadSortedTable2(Advance, "avatar_id", "id", allocator, arena, io, directory, "AvatarLevelAdvanceTemplateTb", diag);
    assets.passives = try loadSortedTable(Passive, "skill_id", allocator, arena, io, directory, "AvatarPassiveSkillTemplateTb", diag);
    assets.weapon_levels = try loadSortedTable2(WeaponLevel, "rarity", "level", allocator, arena, io, directory, "WeaponLevelTemplateTb", diag);
    assets.weapon_stars = try loadSortedTable2(WeaponStar, "rarity", "star", allocator, arena, io, directory, "WeaponStarTemplateTb", diag);
    assets.disc_levels = try loadSortedTable2(DiscLevel, "rarity", "level", allocator, arena, io, directory, "EquipmentLevelTemplateTb", diag);
    assets.suits = try loadSortedTable(Suit, "id", allocator, arena, io, directory, "EquipmentSuitTemplateTb", diag);
    const zone_layers = try loadTableMutable(Layer, allocator, arena, io, directory, "ZoneInfoTemplateTb", diag);
    sortZoneLayers(zone_layers);
    assets.zone_layers = zone_layers;
    assets.zone_quests = try loadSortedTable2(ZoneQuest, "layer_id", "quest_id", allocator, arena, io, directory, "HadalZoneQuestTemplateTb", diag);
    assets.trainings = try loadSortedTable(Training, "id", allocator, arena, io, directory, "TrainingQuestTemplateTb", diag);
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
    assets.big_scene_portals = try loadSortedTable(BigScenePortal, "id", allocator, arena, io, directory, "BigScenePortalTemplateTb", diag);
    assets.battle_events = try loadSortedTable(BattleEvent, "id", allocator, arena, io, directory, "BattleEventConfigTemplateTb", diag);
    assets.play_types = try loadSortedTable(PlayType, "id", allocator, arena, io, directory, "PlayTypeMappingTemplateTb", diag);
    assets.layer_infos = try loadSortedTable(LayerInfo, "layer_id", allocator, arena, io, directory, "LayerInfoTemplateTb", diag);
    assets.default_npcs = try loadSortedTable2(DefaultNpc, "section_id", "tag_id", allocator, arena, io, directory, "MainCityDefaultNpcTb", diag);
    assets.hadal_room_buffs = try loadSortedTable(HadalRoomBuff, "room_id", allocator, arena, io, directory, "HadalRoomBuffTemplateTb", diag);
    assets.hadal_buffs = try loadSortedTable(HadalBuff, "id", allocator, arena, io, directory, "HadalBuffTemplateTb", diag);
    assets.equipment_property_pools = try loadSortedTable2(EquipmentPropertyPool, "pool_id", "property_id", allocator, arena, io, directory, "EquipmentPropertyPoolTemplateTb", diag);
    assets.equipment_slot_rules = try loadSortedTable2(EquipmentSlotRule, "rarity", "slot", allocator, arena, io, directory, "EquipmentSlotRuleTemplateTb", diag);
    assets.avatar_skill_names = try loadSortedTable(AvatarSkillName, "skill_id", allocator, arena, io, directory, "AvatarSkillNameTemplateTb", diag);
    assets.text_map = try loadTextMapTable(allocator, arena, io, directory, diag);
}

fn loadTextMapTable(gpa: Allocator, arena: Allocator, io: std.Io, dir: std.Io.Dir, diag: ?*LoadDiagnostics) ![]const TextMapEntry {
    const RawEntry = struct { key: []const u8, chs: []const u8, en: []const u8 };
    const raw = try loadTableMutable(RawEntry, gpa, arena, io, dir, "TextMapTemplateTb", diag);
    const out = try arena.alloc(TextMapEntry, raw.len);
    for (raw, out) |item, *dst| {
        if (std.mem.findScalar(u8, item.key, 0) != null or
            std.mem.findScalar(u8, item.chs, 0) != null or
            std.mem.findScalar(u8, item.en, 0) != null)
        {
            LoadDiagnostics.recordFile(diag, .asset_table, "TextMapTemplateTb.zon", 0, 0, "embedded NUL byte in text map entry", .{});
            return error.InvalidTemplateString;
        }
        dst.* = .{
            .key = item.key,
            .chs = try arena.dupeSentinel(u8, item.chs, 0),
            .en = try arena.dupeSentinel(u8, item.en, 0),
        };
    }
    std.sort.pdq(TextMapEntry, out, {}, struct {
        fn lessThan(_: void, a: TextMapEntry, b: TextMapEntry) bool {
            return std.mem.order(u8, a.key, b.key) == .lt;
        }
    }.lessThan);
    return out;
}

fn findFreeTraining(trainings: []const Training, diag: ?*LoadDiagnostics) !Training {
    var found_free: ?Training = null;
    for (trainings) |entry| {
        if (entry.training_type != 1) continue;
        if (found_free != null or entry.id == 0 or entry.battle_event_id == 0) {
            LoadDiagnostics.recordFile(diag, .asset_table, "TrainingQuestTemplateTb.zon", 0, 0, "invalid or duplicate default training entry", .{});
            return error.MissingDefaultTemplate;
        }
        found_free = entry;
    }
    return found_free orelse {
        LoadDiagnostics.recordFile(diag, .asset_table, "TrainingQuestTemplateTb.zon", 0, 0, "missing default training entry", .{});
        return error.MissingDefaultTemplate;
    };
}

fn readAlignedExactOptional(arena: Allocator, io: std.Io, dir: std.Io.Dir, sub_path: []const u8, diag: ?*LoadDiagnostics) !?[]align(4) u8 {
    var file = dir.openFile(io, sub_path, .{}) catch |err| switch (err) {
        error.FileNotFound => return null,
        else => {
            LoadDiagnostics.recordFile(diag, .asset_table, sub_path, 0, 0, "read failed: {t}", .{err});
            return err;
        },
    };
    defer file.close(io);
    const stat = file.stat(io) catch |err| {
        LoadDiagnostics.recordFile(diag, .asset_table, sub_path, 0, 0, "stat failed: {t}", .{err});
        return err;
    };
    if (stat.size > max_asset_bytes) {
        LoadDiagnostics.recordFile(diag, .asset_table, sub_path, 0, 0, "file exceeds size limit", .{});
        return error.StreamTooLong;
    }
    const size: usize = @intCast(stat.size);
    const buf = try arena.alignedAlloc(u8, .@"4", size);
    var offset: usize = 0;
    while (offset < size) {
        const n = file.readPositionalAll(io, buf[offset..], offset) catch |err| {
            LoadDiagnostics.recordFile(diag, .asset_table, sub_path, 0, 0, "read failed: {t}", .{err});
            return err;
        };
        if (n == 0) {
            LoadDiagnostics.recordFile(diag, .asset_table, sub_path, 0, 0, "unexpected EOF while reading binary template", .{});
            return error.InvalidTemplateBinary;
        }
        offset += n;
    }
    return buf;
}

fn loadSaveTables(assets: *Assets, allocator: Allocator, arena: Allocator, io: std.Io, directory: std.Io.Dir, diag: ?*LoadDiagnostics) !void {
    assets.metadata = try loadMetadata(allocator, arena, io, directory, diag);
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

fn loadMetadata(gpa: Allocator, arena: Allocator, io: std.Io, directory: std.Io.Dir, diag: ?*LoadDiagnostics) !Metadata {
    const source = directory.readFileAllocOptions(io, metadata_filename, gpa, .limited(64 * 1024), .of(u8), 0) catch |err| {
        LoadDiagnostics.recordFile(diag, .asset_table, metadata_filename, 0, 0, "read failed: {t}", .{err});
        return err;
    };
    defer gpa.free(source);
    var zon_diag: std.zon.parse.Diagnostics = undefined;
    const parsed = std.zon.parse.fromSlice(Metadata, .{
        .gpa = gpa,
        .arena = arena,
        .source = source,
        .diagnostics = &zon_diag,
        .ignore_unknown_fields = false,
    }) catch |err| {
        if (err == error.ParseZon and zon_diag.errors.len != 0) {
            const loc = zon_diag.errors[0].loc;
            LoadDiagnostics.recordFile(diag, .asset_table, metadata_filename, @intCast(loc.line + 1), @intCast(loc.column + 1), "ZON parse failed", .{});
        } else {
            LoadDiagnostics.recordFile(diag, .asset_table, metadata_filename, 0, 0, "metadata decode failed: {t}", .{err});
        }
        return err;
    };
    if (!parsed.isValid()) {
        LoadDiagnostics.recordFile(diag, .asset_table, metadata_filename, 0, 0, "invalid client_version or data_revision", .{});
        return error.InvalidAssetMetadata;
    }
    return parsed;
}

pub fn deinit(assets: *Assets) void {
    assets.arena.deinit();
    assets.* = undefined;
}

fn loadSceneGraph(
    gpa: Allocator,
    arena: Allocator,
    io: std.Io,
    directory: std.Io.Dir,
    sub_path: []const u8,
    kind: Scene.GraphKind,
    diag: ?*LoadDiagnostics,
) !Scene.Graph {
    const source = directory.readFileAllocOptions(io, sub_path, gpa, .limited(max_asset_bytes), .of(u8), 0) catch |err| {
        LoadDiagnostics.recordFile(diag, .asset_scene, sub_path, 0, 0, "read failed: {t}", .{err});
        return err;
    };
    defer gpa.free(source);
    var zon_diag: std.zon.parse.Diagnostics = undefined;
    return Scene.parseGraphZon(gpa, arena, source, kind, &zon_diag) catch |err| {
        if (err == error.ParseZon and zon_diag.errors.len != 0) {
            const loc = zon_diag.errors[0].loc;
            LoadDiagnostics.recordFile(diag, .asset_scene, sub_path, @intCast(loc.line + 1), @intCast(loc.column + 1), "ZON parse failed", .{});
        } else {
            LoadDiagnostics.recordFile(diag, .asset_scene, sub_path, 0, 0, "decode failed: {t}", .{err});
        }
        return err;
    };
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

fn buildRotations(arena: Allocator, sorted_layers: []const Layer) ![]const Rotation {
    // Deadly Assault options belong to group 1001 (trial) or 1002 (extreme),
    // excluding entrance 901 (free training, which shares group 1001).
    // `sorted_layers` is sorted by zone_id, so same-zone entries are contiguous.
    var rotations: std.ArrayList(Rotation) = .empty;
    var zone_start: usize = 0;
    var current_zone: u32 = 0;
    for (sorted_layers) |layer| {
        if ((layer.group_id != 1001 and layer.group_id != 1002) or layer.entrance_id == 901) continue;
        if (layer.zone_id != current_zone) {
            current_zone = layer.zone_id;
            zone_start = rotations.items.len;
        }
        for (rotations.items[zone_start..]) |*rotation| {
            if (rotation.group_id != layer.group_id) continue;
            rotation.last_layer = @max(rotation.last_layer, layer.layer_index);
            break;
        } else try rotations.append(arena, .{
            .entrance_id = layer.entrance_id,
            .group_id = layer.group_id,
            .zone_id = layer.zone_id,
            .last_layer = layer.layer_index,
        });
    }
    return rotations.items;
}

pub fn isShiyuZoneId(zone_id: u32) bool {
    return (zone_id >= 62_000 and zone_id <= 62_999) or
        (zone_id >= 620_000 and zone_id <= 629_999) or
        (zone_id >= 6_200_000 and zone_id <= 6_299_999);
}

fn buildShiyuRotations(arena: Allocator, sorted_layers: []const Layer) ![]const Rotation {
    // Shiyu Critical Node periods belong to group 201 (7-layer) or 301 (5-layer)
    // under entrances {1, 13, 14} with 62xxx zone IDs, excluding non-Shiyu 700xxx entries.
    // `sorted_layers` is sorted by zone_id, so same-zone entries are contiguous.
    var rotations: std.ArrayList(Rotation) = .empty;
    var zone_start: usize = 0;
    var current_zone: u32 = 0;
    for (sorted_layers) |layer| {
        const valid_entrance = layer.entrance_id == 1 or layer.entrance_id == 13 or layer.entrance_id == 14;
        const valid_group = layer.group_id == 201 or layer.group_id == 301;
        if (!valid_entrance or !valid_group or !isShiyuZoneId(layer.zone_id)) continue;
        if (layer.zone_id != current_zone) {
            current_zone = layer.zone_id;
            zone_start = rotations.items.len;
        }
        for (rotations.items[zone_start..]) |*rotation| {
            if (rotation.group_id != layer.group_id) continue;
            rotation.last_layer = @max(rotation.last_layer, layer.layer_index);
            break;
        } else try rotations.append(arena, .{
            .entrance_id = layer.entrance_id,
            .group_id = layer.group_id,
            .zone_id = layer.zone_id,
            .last_layer = layer.layer_index,
        });
    }
    return rotations.items;
}

fn buildPlayTypesByLocal(arena: Allocator, sorted_by_id: []const PlayType) ![]const PlayType {
    const copy = try arena.dupe(PlayType, sorted_by_id);
    std.sort.pdq(PlayType, copy, {}, struct {
        fn lessThan(_: void, a: PlayType, b: PlayType) bool {
            if (a.local_play_type != b.local_play_type) return a.local_play_type < b.local_play_type;
            return a.id < b.id;
        }
    }.lessThan);
    // Keep the lowest-id entry per local_play_type to match the original linear-scan semantics.
    var write: usize = 0;
    for (copy) |entry| {
        if (write == 0 or copy[write - 1].local_play_type != entry.local_play_type) {
            copy[write] = entry;
            write += 1;
        }
    }
    return copy[0..write];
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
    if (!assets.metadata.isValid()) {
        LoadDiagnostics.recordFile(diag, .asset_validate, metadata_filename, 0, 0, "invalid client_version or data_revision", .{});
        return error.InvalidAssetMetadata;
    }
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
    try unique(BattleAvatar, assets.battle_avatars, "id", "AvatarBattleTemplateTb.zon", diag);
    try unique2(Advance, assets.advances, "avatar_id", "id", "AvatarLevelAdvanceTemplateTb.zon", diag);
    try unique(Passive, assets.passives, "skill_id", "AvatarPassiveSkillTemplateTb.zon", diag);
    try unique2(WeaponLevel, assets.weapon_levels, "rarity", "level", "WeaponLevelTemplateTb.zon", diag);
    try unique2(WeaponStar, assets.weapon_stars, "rarity", "star", "WeaponStarTemplateTb.zon", diag);
    try unique2(DiscLevel, assets.disc_levels, "rarity", "level", "EquipmentLevelTemplateTb.zon", diag);
    try unique(Suit, assets.suits, "id", "EquipmentSuitTemplateTb.zon", diag);
    try unique3(Layer, assets.zone_layers, "zone_id", "layer_index", "sub_layer_index", "ZoneInfoTemplateTb.zon", diag);
    try unique2(ZoneQuest, assets.zone_quests, "layer_id", "quest_id", "HadalZoneQuestTemplateTb.zon", diag);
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
    for (assets.layer_infos) |info| {
        if (info.big_scene_id != 0) {
            if (info.floor_id == 0) {
                LoadDiagnostics.recordFile(diag, .asset_validate, "LayerInfoTemplateTb.zon", 0, 0, "big scene layer missing floor_id", .{});
                return error.InvalidTemplate;
            }
            if (assets.world.floors.len != 0 and assets.world.findFloor(info.floor_id) == null) {
                LoadDiagnostics.record(diag, .asset_validate, null, info.floor_id, null, "big scene layer references missing floor", .{});
                return error.InvalidReference;
            }
        }
    }
    try unique2(DefaultNpc, assets.default_npcs, "section_id", "tag_id", "MainCityDefaultNpcTb.zon", diag);
    try unique(HadalRoomBuff, assets.hadal_room_buffs, "room_id", "HadalRoomBuffTemplateTb.zon", diag);
    try unique(HadalBuff, assets.hadal_buffs, "id", "HadalBuffTemplateTb.zon", diag);
    try unique2(EquipmentPropertyPool, assets.equipment_property_pools, "pool_id", "property_id", "EquipmentPropertyPoolTemplateTb.zon", diag);
    try unique2(EquipmentSlotRule, assets.equipment_slot_rules, "rarity", "slot", "EquipmentSlotRuleTemplateTb.zon", diag);
    try unique(AvatarSkillName, assets.avatar_skill_names, "skill_id", "AvatarSkillNameTemplateTb.zon", diag);
    try validateTextMap(assets.text_map, diag);
    for (assets.hadal_room_buffs) |room| {
        for (room.buff_ids) |buff_id| {
            if (assets.findHadalBuff(buff_id) == null) {
                LoadDiagnostics.recordFile(diag, .asset_validate, "HadalRoomBuffTemplateTb.zon", 0, 0, "room buff references missing buff metadata", .{});
                return error.InvalidReference;
            }
        }
    }
    for (assets.equipment_slot_rules) |rule| {
        if (rule.slot < 1 or rule.slot > 6 or rule.upgrade_step == 0 or rule.max_level % rule.upgrade_step != 0) {
            LoadDiagnostics.recordFile(diag, .asset_validate, "EquipmentSlotRuleTemplateTb.zon", 0, 0, "invalid disc slot rule", .{});
            return error.InvalidTemplate;
        }
        if (equipmentPropertyPoolIn(assets.equipment_property_pools, rule.main_pool_id).len == 0 or
            equipmentPropertyPoolIn(assets.equipment_property_pools, rule.sub_pool_id).len == 0)
        {
            LoadDiagnostics.recordFile(diag, .asset_validate, "EquipmentSlotRuleTemplateTb.zon", 0, 0, "disc slot rule references empty property pool", .{});
            return error.InvalidReference;
        }
    }
    for (assets.default_npcs) |entry| {
        if (assets.findSection(entry.section_id) == null) {
            LoadDiagnostics.record(diag, .asset_validate, null, entry.section_id, null, "default npc references missing section", .{});
            return error.InvalidReference;
        }
        if (assets.objects.len != 0 and assets.findObject(entry.tag_id) == null) {
            LoadDiagnostics.record(diag, .asset_validate, null, entry.tag_id, null, "default npc references missing object", .{});
            return error.InvalidReference;
        }
    }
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
    for ([_]Scene.Graph{ assets.main_city, assets.interacts }) |graph| {
        for (graph.events) |event| {
            for (event.actions) |action| switch (action) {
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
}

fn validateTextMap(entries: []const TextMapEntry, diag: ?*LoadDiagnostics) !void {
    for (entries, 0..) |entry, i| {
        if (entry.key.len == 0) {
            LoadDiagnostics.recordFile(diag, .asset_validate, "TextMapTemplateTb.zon", 0, 0, "empty text map key", .{});
            return error.InvalidTemplateString;
        }
        if (std.mem.findScalar(u8, entry.key, 0) != null or
            std.mem.findScalar(u8, entry.chs, 0) != null or
            std.mem.findScalar(u8, entry.en, 0) != null)
        {
            LoadDiagnostics.recordFile(diag, .asset_validate, "TextMapTemplateTb.zon", 0, 0, "embedded NUL in text map", .{});
            return error.InvalidTemplateString;
        }
        if (i == 0) continue;
        switch (std.mem.order(u8, entries[i - 1].key, entry.key)) {
            .lt => {},
            .eq => {
                LoadDiagnostics.recordFile(diag, .asset_validate, "TextMapTemplateTb.zon", 0, 0, "duplicate text map key", .{});
                return error.DuplicateTemplateId;
            },
            .gt => {
                LoadDiagnostics.recordFile(diag, .asset_validate, "TextMapTemplateTb.zon", 0, 0, "unsorted text map table", .{});
                return error.UnsortedTemplateTable;
            },
        }
    }
}

fn unique(comptime T: type, items: []const T, comptime key: []const u8, table_name: []const u8, diag: ?*LoadDiagnostics) !void {
    return checkUnique(T, items, key, false, table_name, diag);
}

fn uniqueAllowZero(comptime T: type, items: []const T, comptime key: []const u8, table_name: []const u8, diag: ?*LoadDiagnostics) !void {
    return checkUnique(T, items, key, true, table_name, diag);
}

fn unique2(comptime T: type, items: []const T, comptime k1: []const u8, comptime k2: []const u8, table_name: []const u8, diag: ?*LoadDiagnostics) !void {
    for (items, 0..) |item, i| {
        const v1 = @field(item, k1);
        const v2 = @field(item, k2);
        if (v1 == 0) {
            LoadDiagnostics.recordFile(diag, .asset_validate, table_name, 0, 0, "zero template id", .{});
            return error.InvalidTemplateId;
        }
        if (i == 0) continue;
        const p1 = @field(items[i - 1], k1);
        const p2 = @field(items[i - 1], k2);
        if (p1 == v1 and p2 == v2) {
            if (diag) |d| d.template_id = @intCast(v1);
            LoadDiagnostics.recordFile(diag, .asset_validate, table_name, 0, 0, "duplicate composite template id", .{});
            return error.DuplicateTemplateId;
        }
        if (p1 > v1 or (p1 == v1 and p2 > v2)) {
            if (diag) |d| d.template_id = @intCast(v1);
            LoadDiagnostics.recordFile(diag, .asset_validate, table_name, 0, 0, "unsorted template table", .{});
            return error.UnsortedTemplateTable;
        }
    }
}

fn unique3(comptime T: type, items: []const T, comptime k1: []const u8, comptime k2: []const u8, comptime k3: []const u8, table_name: []const u8, diag: ?*LoadDiagnostics) !void {
    for (items, 0..) |item, i| {
        const v1 = @field(item, k1);
        const v2 = @field(item, k2);
        const v3 = @field(item, k3);
        if (v1 == 0) {
            LoadDiagnostics.recordFile(diag, .asset_validate, table_name, 0, 0, "zero template id", .{});
            return error.InvalidTemplateId;
        }
        if (i == 0) continue;
        const p1 = @field(items[i - 1], k1);
        const p2 = @field(items[i - 1], k2);
        const p3 = @field(items[i - 1], k3);
        if (p1 == v1 and p2 == v2 and p3 == v3) {
            if (diag) |d| d.template_id = @intCast(v1);
            LoadDiagnostics.recordFile(diag, .asset_validate, table_name, 0, 0, "duplicate composite template id", .{});
            return error.DuplicateTemplateId;
        }
        if (p1 > v1 or (p1 == v1 and (p2 > v2 or (p2 == v2 and p3 > v3)))) {
            if (diag) |d| d.template_id = @intCast(v1);
            LoadDiagnostics.recordFile(diag, .asset_validate, table_name, 0, 0, "unsorted template table", .{});
            return error.UnsortedTemplateTable;
        }
    }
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
            if (diag) |d| d.template_id = @intCast(val);
            LoadDiagnostics.recordFile(diag, .asset_validate, table_name, 0, 0, "unsorted template table", .{});
            return error.UnsortedTemplateTable;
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
pub fn findWeaponIn(rows: []const Weapon, id: u32) ?*const Weapon {
    return binaryFind(Weapon, rows, "item_id", id);
}
pub fn findWeapon(assets: *const Assets, id: u32) ?*const Weapon {
    return findWeaponIn(assets.weapons, id);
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
pub fn zoneLayersForZoneIn(rows: []const Layer, zone_id: u32) []const Layer {
    const start = std.sort.lowerBound(Layer, rows, zone_id, struct {
        fn cmp(target: u32, item: Layer) std.math.Order {
            return std.math.order(target, item.zone_id);
        }
    }.cmp);
    var end = start;
    while (end < rows.len and rows[end].zone_id == zone_id) : (end += 1) {}
    return rows[start..end];
}
pub fn zoneLayersForZone(assets: *const Assets, zone_id: u32) []const Layer {
    return zoneLayersForZoneIn(assets.zone_layers, zone_id);
}
pub fn findBattleEvent(assets: *const Assets, id: u32) ?*const BattleEvent {
    return binaryFind(BattleEvent, assets.battle_events, "id", id);
}
pub fn findPlayTypeByLocal(assets: *const Assets, local_play_type: u32) ?*const PlayType {
    return binaryFind(PlayType, assets.play_types_by_local, "local_play_type", local_play_type);
}
pub fn defaultNpcsForSection(assets: *const Assets, section_id: u32) []const DefaultNpc {
    const start = std.sort.lowerBound(DefaultNpc, assets.default_npcs, section_id, struct {
        fn cmp(target: u32, item: DefaultNpc) std.math.Order {
            return std.math.order(target, item.section_id);
        }
    }.cmp);
    var end = start;
    while (end < assets.default_npcs.len and assets.default_npcs[end].section_id == section_id) : (end += 1) {}
    return assets.default_npcs[start..end];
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
pub fn findLayerInfoIn(rows: []const LayerInfo, layer_id: u32) ?*const LayerInfo {
    return binaryFind(LayerInfo, rows, "layer_id", layer_id);
}
pub fn findLayerInfo(assets: *const Assets, layer_id: u32) ?*const LayerInfo {
    return findLayerInfoIn(assets.layer_infos, layer_id);
}
pub fn findBattleAvatarIn(rows: []const BattleAvatar, id: u32) ?*const BattleAvatar {
    return binaryFind(BattleAvatar, rows, "id", id);
}
pub fn findBattleAvatar(assets: *const Assets, id: u32) ?*const BattleAvatar {
    return findBattleAvatarIn(assets.battle_avatars, id);
}
pub fn findAdvanceIn(rows: []const Advance, avatar_id: u32, rank: u32) ?*const Advance {
    return binaryFind2(Advance, rows, "avatar_id", "id", avatar_id, rank);
}
pub fn findAdvance(assets: *const Assets, avatar_id: u32, rank: u32) ?*const Advance {
    return findAdvanceIn(assets.advances, avatar_id, rank);
}
pub fn findPassiveIn(rows: []const Passive, skill_id: u32) ?*const Passive {
    return binaryFind(Passive, rows, "skill_id", skill_id);
}
pub fn findPassive(assets: *const Assets, skill_id: u32) ?*const Passive {
    return findPassiveIn(assets.passives, skill_id);
}
pub fn findWeaponLevelIn(rows: []const WeaponLevel, rarity: u32, level: u32) ?*const WeaponLevel {
    return binaryFind2(WeaponLevel, rows, "rarity", "level", rarity, level);
}
pub fn findWeaponLevel(assets: *const Assets, rarity: u32, level: u32) ?*const WeaponLevel {
    return findWeaponLevelIn(assets.weapon_levels, rarity, level);
}
pub fn findWeaponStarIn(rows: []const WeaponStar, rarity: u32, star: u32) ?*const WeaponStar {
    return binaryFind2(WeaponStar, rows, "rarity", "star", rarity, star);
}
pub fn findWeaponStar(assets: *const Assets, rarity: u32, star: u32) ?*const WeaponStar {
    return findWeaponStarIn(assets.weapon_stars, rarity, star);
}
pub fn findDiscLevelIn(rows: []const DiscLevel, rarity: u32, level: u32) ?*const DiscLevel {
    return binaryFind2(DiscLevel, rows, "rarity", "level", rarity, level);
}
pub fn findDiscLevel(assets: *const Assets, rarity: u32, level: u32) ?*const DiscLevel {
    return findDiscLevelIn(assets.disc_levels, rarity, level);
}
pub fn findSuitIn(rows: []const Suit, id: u32) ?*const Suit {
    return binaryFind(Suit, rows, "id", id);
}
pub fn findSuit(assets: *const Assets, id: u32) ?*const Suit {
    return findSuitIn(assets.suits, id);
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

pub fn findHadalRoomBuffIn(rows: []const HadalRoomBuff, room_id: u32) ?*const HadalRoomBuff {
    return binaryFind(HadalRoomBuff, rows, "room_id", room_id);
}
pub fn findHadalRoomBuff(assets: *const Assets, room_id: u32) ?*const HadalRoomBuff {
    return findHadalRoomBuffIn(assets.hadal_room_buffs, room_id);
}
pub fn findHadalBuffIn(rows: []const HadalBuff, id: u32) ?*const HadalBuff {
    return binaryFind(HadalBuff, rows, "id", id);
}
pub fn findHadalBuff(assets: *const Assets, id: u32) ?*const HadalBuff {
    return findHadalBuffIn(assets.hadal_buffs, id);
}
pub fn isValidHadalRoomBuffIn(room_buffs: []const HadalRoomBuff, room_id: u32, buff_id: u32) bool {
    const row = findHadalRoomBuffIn(room_buffs, room_id) orelse return false;
    return std.mem.findScalar(u32, row.buff_ids, buff_id) != null;
}
pub fn isValidHadalRoomBuff(assets: *const Assets, room_id: u32, buff_id: u32) bool {
    return isValidHadalRoomBuffIn(assets.hadal_room_buffs, room_id, buff_id);
}
pub fn findEquipmentSlotRuleIn(rows: []const EquipmentSlotRule, rarity: u32, slot: u32) ?*const EquipmentSlotRule {
    return binaryFind2(EquipmentSlotRule, rows, "rarity", "slot", rarity, slot);
}
pub fn findEquipmentSlotRule(assets: *const Assets, rarity: u32, slot: u32) ?*const EquipmentSlotRule {
    return findEquipmentSlotRuleIn(assets.equipment_slot_rules, rarity, slot);
}
pub fn equipmentPropertyPoolIn(rows: []const EquipmentPropertyPool, pool_id: u32) []const EquipmentPropertyPool {
    const start = std.sort.lowerBound(EquipmentPropertyPool, rows, pool_id, struct {
        fn cmp(target: u32, item: EquipmentPropertyPool) std.math.Order {
            return std.math.order(target, item.pool_id);
        }
    }.cmp);
    var end = start;
    while (end < rows.len and rows[end].pool_id == pool_id) : (end += 1) {}
    return rows[start..end];
}
pub fn equipmentPropertyPool(assets: *const Assets, pool_id: u32) []const EquipmentPropertyPool {
    return equipmentPropertyPoolIn(assets.equipment_property_pools, pool_id);
}
pub fn findEquipmentPropertyIn(rows: []const EquipmentPropertyPool, pool_id: u32, property_id: u32) ?*const EquipmentPropertyPool {
    return binaryFind2(EquipmentPropertyPool, rows, "pool_id", "property_id", pool_id, property_id);
}
pub fn findEquipmentProperty(assets: *const Assets, pool_id: u32, property_id: u32) ?*const EquipmentPropertyPool {
    return findEquipmentPropertyIn(assets.equipment_property_pools, pool_id, property_id);
}
pub fn findAvatarSkillNameIn(rows: []const AvatarSkillName, skill_id: u32) ?*const AvatarSkillName {
    return binaryFind(AvatarSkillName, rows, "skill_id", skill_id);
}
pub fn findAvatarSkillName(assets: *const Assets, skill_id: u32) ?*const AvatarSkillName {
    return findAvatarSkillNameIn(assets.avatar_skill_names, skill_id);
}
pub fn findTextIn(rows: []const TextMapEntry, key: []const u8) ?*const TextMapEntry {
    const idx = std.sort.binarySearch(TextMapEntry, rows, key, struct {
        fn cmp(target: []const u8, item: TextMapEntry) std.math.Order {
            return std.mem.order(u8, target, item.key);
        }
    }.cmp) orelse return null;
    return &rows[idx];
}
pub fn resolveTextIn(rows: []const TextMapEntry, key: []const u8, locale: Locale) ?[:0]const u8 {
    if (key.len == 0) return null;
    const entry = findTextIn(rows, key) orelse return null;
    return switch (locale) {
        .zh_cn => if (entry.chs.len != 0) entry.chs else if (entry.en.len != 0) entry.en else null,
        .en => if (entry.en.len != 0) entry.en else if (entry.chs.len != 0) entry.chs else null,
    };
}
pub fn resolveText(assets: *const Assets, key: []const u8, locale: Locale) ?[:0]const u8 {
    return resolveTextIn(assets.text_map, key, locale);
}
pub fn resolveSkillLabelIn(skills: []const AvatarSkillName, text_map: []const TextMapEntry, skill_id: u32, locale: Locale) ?[:0]const u8 {
    const skill = findAvatarSkillNameIn(skills, skill_id) orelse return null;
    return resolveTextIn(text_map, skill.title_key, locale);
}
pub fn resolveSkillLabel(assets: *const Assets, skill_id: u32, locale: Locale) ?[:0]const u8 {
    return resolveSkillLabelIn(assets.avatar_skill_names, assets.text_map, skill_id, locale);
}
