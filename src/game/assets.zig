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
pub const Rotation = struct { entrance_id: u32, zone_id: u32, last_layer: u32 };
pub const ZoneQuest = struct { quest_id: u32, layer_id: u32 };
pub const Quest = struct { quest_id: u32, quest_type: u32 };
pub const Training = struct { id: u32, battle_event_id: u32 };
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
quests: []const Quest = &.{},
free_training: Training = .{ .id = 0, .battle_event_id = 0 },
weapons: []const Weapon = &.{},
equipment: []const Equipment = &.{},
awakenings: []const Awakening = &.{},
skins: []const Skin = &.{},
sections: []const Section = &.{},
teleports: []const Teleport = &.{},
levels: []const Level = &.{},
unlocks: []const Id = &.{},
post_girls: []const Id = &.{},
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
    var assets: Assets = .{ .arena = .init(allocator) };
    errdefer assets.deinit();
    const arena = assets.arena.allocator();
    assets.battle_avatars = try loadTable(BattleAvatar, allocator, arena, io, directory, "AvatarBattleTemplateTb");
    assets.advances = try loadTable(Advance, allocator, arena, io, directory, "AvatarLevelAdvanceTemplateTb");
    assets.passives = try loadTable(Passive, allocator, arena, io, directory, "AvatarPassiveSkillTemplateTb");
    assets.weapon_levels = try loadTable(WeaponLevel, allocator, arena, io, directory, "WeaponLevelTemplateTb");
    assets.weapon_stars = try loadTable(WeaponStar, allocator, arena, io, directory, "WeaponStarTemplateTb");
    assets.disc_levels = try loadTable(DiscLevel, allocator, arena, io, directory, "EquipmentLevelTemplateTb");
    assets.suits = try loadTable(Suit, allocator, arena, io, directory, "EquipmentSuitTemplateTb");
    assets.zone_layers = try loadTable(Layer, allocator, arena, io, directory, "ZoneInfoTemplateTb");
    // Deadly Assault options retain their template entrance ownership.
    var rotations: std.ArrayList(Rotation) = .empty;
    for (assets.zone_layers) |layer| {
        switch (layer.entrance_id) {
            9, 10, 11, 16, 17, 18, 19 => {},
            else => continue,
        }
        for (rotations.items) |*rotation| {
            if (rotation.entrance_id != layer.entrance_id or rotation.zone_id != layer.zone_id) continue;
            rotation.last_layer = @max(rotation.last_layer, layer.layer_index);
            break;
        } else try rotations.append(arena, .{ .entrance_id = layer.entrance_id, .zone_id = layer.zone_id, .last_layer = layer.layer_index });
    }
    assets.rotations = rotations.items;
    assets.zone_quests = try loadTable(ZoneQuest, allocator, arena, io, directory, "HadalZoneQuestTemplateTb");
    assets.quests = try loadTable(Quest, allocator, arena, io, directory, "QuestConfigTemplateTb");
    const training = try loadTable(Training, allocator, arena, io, directory, "TrainingQuestTemplateTb");
    if (training.len == 0 or training[0].id == 0 or training[0].battle_event_id == 0) return error.MissingDefaultTemplate;
    assets.free_training = training[0];
    assets.avatars = try loadTable(Avatar, allocator, arena, io, directory, "AvatarBaseTemplateTb");
    assets.buddies = try loadTable(Id, allocator, arena, io, directory, "BuddyBaseTemplateTb");
    assets.weapons = try loadTable(Weapon, allocator, arena, io, directory, "WeaponTemplateTb");
    assets.equipment = try loadTable(Equipment, allocator, arena, io, directory, "EquipmentTemplateTb");
    assets.awakenings = try loadTable(Awakening, allocator, arena, io, directory, "AvatarSpecialAwakenTemplateTb");
    assets.skins = try loadTable(Skin, allocator, arena, io, directory, "AvatarSkinBaseTemplateTb");
    assets.sections = try loadTable(Section, allocator, arena, io, directory, "SectionConfigTemplateTb");
    assets.teleports = try loadTable(Teleport, allocator, arena, io, directory, "TeleportConfigTemplateTb");
    assets.levels = try loadTable(Level, allocator, arena, io, directory, "YorozuyaLevelTemplateTb");
    assets.unlocks = try loadTable(Id, allocator, arena, io, directory, "UnlockConfigTemplateTb");
    assets.post_girls = try loadTable(Id, allocator, arena, io, directory, "PostGirlConfigTemplateTb");
    assets.areas = try loadTable(Area, allocator, arena, io, directory, "UrbanAreaMapTemplateTb");
    assets.area_groups = try loadTable(AreaGroup, allocator, arena, io, directory, "UrbanAreaMapGroupTemplateTb");
    // Scene strings borrow these bytes, all with the same Assets lifetime.
    const object_bytes = try directory.readFileAlloc(io, "bincfg/main_city_object_template_tb.remi", arena, .limited(max_asset_bytes));
    assets.objects = try Scene.decodeObjects(arena, object_bytes);
    for (assets.objects, 0..) |object, index| {
        const slot = try assets.object_index.getOrPut(arena, object.tag_id);
        if (slot.found_existing) return error.DuplicateSceneId;
        slot.value_ptr.* = index;
    }
    assets.main_city = try Scene.decodeGraph(arena, try directory.readFileAlloc(io, "graphs/main_city.remi", arena, .limited(max_asset_bytes)), .main_city);
    assets.interacts = try Scene.decodeGraph(arena, try directory.readFileAlloc(io, "graphs/interacts.remi", arena, .limited(max_asset_bytes)), .interacts);
    assets.forms = try loadTable(Form, allocator, arena, io, directory, "AvatarFormTemplateTb");
    assets.big_scene_portals = try loadTable(BigScenePortal, allocator, arena, io, directory, "BigScenePortalTemplateTb");
    assets.battle_events = try loadTable(BattleEvent, allocator, arena, io, directory, "BattleEventConfigTemplateTb");
    assets.play_types = try loadTable(PlayType, allocator, arena, io, directory, "PlayTypeMappingTemplateTb");
    assets.layer_infos = try loadTable(LayerInfo, allocator, arena, io, directory, "LayerInfoTemplateTb");
    assets.default_npcs = try loadTable(DefaultNpc, allocator, arena, io, directory, "MainCityDefaultNpcTb");
    assets.world = try World.load(arena, io, directory);
    try assets.validate();
    return assets;
}

pub fn deinit(assets: *Assets) void {
    assets.arena.deinit();
    assets.* = undefined;
}

fn loadTable(comptime T: type, gpa: Allocator, arena: Allocator, io: std.Io, dir: std.Io.Dir, comptime name: []const u8) ![]const T {
    const source = try dir.readFileAllocOptions(io, "filecfg/" ++ name ++ ".zon", gpa, .limited(max_asset_bytes), .of(u8), 0);
    defer gpa.free(source);
    return parseTable(T, gpa, arena, source);
}

/// Only fields consumed by the server are decoded; unrelated table columns are retained
/// in the fixed input files, not mirrored into an unused runtime database.
pub fn parseTable(comptime T: type, gpa: Allocator, arena: Allocator, source: [:0]const u8) ![]const T {
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    return std.zon.parse.fromSlice([]const T, .{
        .gpa = gpa,
        .arena = arena,
        .source = source,
        .diagnostics = &diagnostics,
        .ignore_unknown_fields = true,
    });
}

/// Checks identifiers and the relationships consumed by initialization/scene
/// lookup once, at the loading boundary. Does not modify or repair input.
pub fn validate(assets: *const Assets) !void {
    try unique(Avatar, assets.avatars, "id");
    try unique(Id, assets.buddies, "id");
    try unique(Weapon, assets.weapons, "item_id");
    try unique(Equipment, assets.equipment, "item_id");
    try unique(Awakening, assets.awakenings, "id");
    try unique(Skin, assets.skins, "id");
    try unique(Section, assets.sections, "section_id");
    try unique(Teleport, assets.teleports, "teleport_id");
    try unique(Level, assets.levels, "level");
    try unique(Id, assets.unlocks, "id");
    try unique(Id, assets.post_girls, "id");
    try unique(Area, assets.areas, "area_id");
    try unique(AreaGroup, assets.area_groups, "area_group_id");
    try unique(Form, assets.forms, "id");
    try unique(BigScenePortal, assets.big_scene_portals, "id");
    try unique(BattleEvent, assets.battle_events, "id");
    try unique(PlayType, assets.play_types, "id");
    try unique(LayerInfo, assets.layer_infos, "layer_id");
    if (assets.avatars.len == 0 or assets.buddies.len == 0 or assets.weapons.len == 0 or assets.levels.len == 0)
        return error.EmptyTemplate;
    if (assets.findAvatar(2011) == null or assets.findAvatar(2021) == null or assets.findSection(1) == null)
        return error.MissingDefaultTemplate;
    for (assets.weapons) |weapon| if (weapon.avatar_id != 0 and assets.findAvatar(weapon.avatar_id) == null) {
        return error.InvalidReference;
    };
    for (assets.awakenings) |entry| if (assets.findAvatar(entry.avatar_id) == null) {
        return error.InvalidReference;
    };
    for (assets.skins) |entry| if (assets.findAvatar(entry.avatar_id) == null) {
        return error.InvalidReference;
    };
    for (assets.forms) |entry| if (assets.findAvatar(entry.avatar_id) == null) {
        return error.InvalidReference;
    };
    // The pinned teleport table includes section_id=0 for non-section entries.
    for (assets.teleports) |entry| if (entry.section_id != 0 and assets.findSection(entry.section_id) == null) {
        return error.InvalidReference;
    };
    if (assets.findSection(1).?.default_transform.len == 0) return error.InvalidTemplate;
    for (assets.main_city.events) |event| {
        if (assets.findSection(event.id) == null) return error.InvalidReference;
    }
    for ([_][]const Scene.Action{ assets.main_city.actions, assets.interacts.actions }) |actions| {
        for (actions) |action| switch (action) {
            .create_npc => |id| if (assets.findObject(id) == null) {
                return error.InvalidReference;
            },
            .change_interact => |change| if (assets.findObject(change.tag_id) == null) {
                return error.InvalidReference;
            },
            .switch_section => |change| if (assets.findSection(change.section_id) == null) {
                return error.InvalidReference;
            },
            .open_ui => {},
        };
    }
}

fn unique(comptime T: type, items: []const T, comptime key: []const u8) !void {
    for (items, 0..) |item, i| {
        if (@field(item, key) == 0) return error.InvalidTemplateId;
        for (items[0..i]) |previous| if (@field(previous, key) == @field(item, key)) {
            return error.DuplicateTemplateId;
        };
    }
}

pub fn maxPlayerLevel(assets: *const Assets) u32 {
    var max: u32 = 0;
    for (assets.levels) |entry| max = @max(max, entry.level);
    return max;
}
pub fn findObject(assets: *const Assets, id: u32) ?*const Scene.Object {
    const index = assets.object_index.get(id) orelse return null;
    return &assets.objects[index];
}
pub fn findAvatar(assets: *const Assets, id: u32) ?*const Avatar {
    for (assets.avatars) |*item| if (item.id == id) {
        return item;
    };
    return null;
}
pub fn findWeapon(assets: *const Assets, id: u32) ?*const Weapon {
    for (assets.weapons) |*item| if (item.item_id == id) {
        return item;
    };
    return null;
}
pub fn findSection(assets: *const Assets, id: u32) ?*const Section {
    for (assets.sections) |*item| if (item.section_id == id) {
        return item;
    };
    return null;
}
pub fn findSkin(assets: *const Assets, id: u32) ?*const Skin {
    for (assets.skins) |*item| if (item.id == id) {
        return item;
    };
    return null;
}
pub fn findAwakening(assets: *const Assets, id: u32) ?*const Awakening {
    for (assets.awakenings) |*item| if (item.id == id) {
        return item;
    };
    return null;
}
pub fn findForm(assets: *const Assets, id: u32) ?*const Form {
    for (assets.forms) |*item| if (item.id == id) {
        return item;
    };
    return null;
}
pub fn findPostGirl(assets: *const Assets, id: u32) ?*const Id {
    for (assets.post_girls) |*item| if (item.id == id) {
        return item;
    };
    return null;
}
pub fn findZoneInfo(assets: *const Assets, zone_id: u32, layer_index: u32, sub_layer_index: u32) ?*const Layer {
    for (assets.zone_layers) |*item| {
        if (item.zone_id == zone_id and item.layer_index == layer_index and item.sub_layer_index == sub_layer_index) return item;
    }
    return null;
}
pub fn findBattleEvent(assets: *const Assets, id: u32) ?*const BattleEvent {
    for (assets.battle_events) |*item| if (item.id == id) {
        return item;
    };
    return null;
}
pub fn findPlayTypeByLocal(assets: *const Assets, local_play_type: u32) ?*const PlayType {
    for (assets.play_types) |*item| if (item.local_play_type == local_play_type) {
        return item;
    };
    return null;
}
pub fn findLayerInfo(assets: *const Assets, layer_id: u32) ?*const LayerInfo {
    for (assets.layer_infos) |*item| if (item.layer_id == layer_id) {
        return item;
    };
    return null;
}
