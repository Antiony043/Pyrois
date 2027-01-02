// SPDX-License-Identifier: AGPL-3.0-only
//! External compact read-only binary template bundle (`templates.bin`) for Phlegon assets.
//! Uses fixed `extern struct` headers with `hasUniqueRepresentation`, 4-byte aligned POD
//! sections for zero-copy slicing, columnar pools for variable-length strings/stats/rooms,
//! and IEEE CRC-32 integrity verification. Always loaded from disk at runtime (never `@embedFile`).

const builtin = @import("builtin");
const std = @import("std");
const Assets = @import("assets.zig");
const Allocator = std.mem.Allocator;

comptime {
    std.debug.assert(builtin.target.cpu.arch.endian() == .little);
}

pub const filename = "templates.bin";
pub const magic: [8]u8 = "PYROIST1".*;
pub const format_version: u32 = 4;

pub const Section = extern struct {
    off: u32,
    count: u32,

    comptime {
        std.debug.assert(@sizeOf(Section) == 8);
        std.debug.assert(std.meta.hasUniqueRepresentation(Section));
    }
};

pub const TableId = enum(usize) {
    // Save-validation subset (0..9)
    avatars = 0,
    buddies = 1,
    weapons = 2,
    equipment = 3,
    awakenings = 4,
    skins = 5,
    sections = 6,
    levels = 7,
    post_girls = 8,
    forms = 9,
    // Full-server tables (10..36)
    battle_avatars = 10,
    advances = 11,
    passives = 12,
    weapon_levels = 13,
    weapon_stars = 14,
    disc_levels = 15,
    suits = 16,
    zone_layers = 17,
    zone_quests = 18,
    trainings = 19,
    activity_battles = 20,
    double_elite_quests = 21,
    boss_battle_quests = 22,
    boss_battle_difficulties = 23,
    teleports = 24,
    unlocks = 25,
    camera_stickers = 26,
    photo_frames = 27,
    photo_gestures = 28,
    photo_filters = 29,
    areas = 30,
    area_groups = 31,
    big_scene_portals = 32,
    battle_events = 33,
    play_types = 34,
    layer_infos = 35,
    default_npcs = 36,
    // Catalog & localization tables (37..42)
    hadal_room_buffs = 37,
    hadal_buffs = 38,
    equipment_property_pools = 39,
    equipment_slot_rules = 40,
    avatar_skill_names = 41,
    text_map = 42,
};

pub const table_count = @typeInfo(TableId).@"enum".field_names.len;

pub const Header = extern struct {
    magic: [8]u8,
    version: u32,
    total_bytes: u32,
    crc32: u32,
    string_pool_off: u32,
    string_pool_len: u32,
    stat_pool_off: u32,
    stat_pool_count: u32,
    u32_pool_off: u32,
    u32_pool_count: u32,
    client_version_off: u32,
    client_version_len: u32,
    data_revision_off: u32,
    data_revision_len: u32,
    tables: [table_count]Section,

    comptime {
        std.debug.assert(@offsetOf(Header, "string_pool_off") == 20);
        std.debug.assert(@sizeOf(Header) == 60 + table_count * 8);
        std.debug.assert(std.meta.hasUniqueRepresentation(Header));
    }
};

const RawAvatar = extern struct {
    id: u32,
    camp: u32,
    name_off: u32,
    name_len: u32,
    audio_off: u32,
    audio_len: u32,

    comptime {
        std.debug.assert(std.meta.hasUniqueRepresentation(RawAvatar));
    }
};

const RawWeapon = extern struct {
    base_property: Assets.Stat,
    rand_property: Assets.Stat,
    item_id: u32,
    avatar_id: u32,
    star_limit: u32,
    refine_limit: u32,
    name_off: u32,
    name_len: u32,

    comptime {
        std.debug.assert(std.meta.hasUniqueRepresentation(RawWeapon));
    }
};

const RawSection = extern struct {
    section_id: u32,
    name_off: u32,
    name_len: u32,
    transform_off: u32,
    transform_len: u32,

    comptime {
        std.debug.assert(std.meta.hasUniqueRepresentation(RawSection));
    }
};

const RawPassive = extern struct {
    skill_id: u32,
    stats_start: u32,
    stats_len: u32,

    comptime {
        std.debug.assert(std.meta.hasUniqueRepresentation(RawPassive));
    }
};

const RawSuit = extern struct {
    id: u32,
    name_off: u32,
    name_len: u32,
    primary_condition: u32,
    stats_start: u32,
    stats_len: u32,

    comptime {
        std.debug.assert(std.meta.hasUniqueRepresentation(RawSuit));
    }
};

const RawLayer = extern struct {
    entrance_id: u32,
    zone_id: u32,
    layer_id: u32,
    layer_index: u32,
    group_id: u32,
    sub_layer_index: u32,
    name_off: u32,
    name_len: u32,

    comptime {
        std.debug.assert(std.meta.hasUniqueRepresentation(RawLayer));
    }
};

const RawHadalRoomBuff = extern struct {
    room_id: u32,
    buffs_start: u32,
    buffs_len: u32,

    comptime {
        std.debug.assert(std.meta.hasUniqueRepresentation(RawHadalRoomBuff));
    }
};

const RawHadalBuff = extern struct {
    id: u32,
    title_off: u32,
    title_len: u32,

    comptime {
        std.debug.assert(std.meta.hasUniqueRepresentation(RawHadalBuff));
    }
};

const RawAvatarSkillName = extern struct {
    skill_id: u32,
    avatar_id: u32,
    skill_type: u32,
    title_off: u32,
    title_len: u32,

    comptime {
        std.debug.assert(std.meta.hasUniqueRepresentation(RawAvatarSkillName));
    }
};

const RawTextMapEntry = extern struct {
    key_off: u32,
    key_len: u32,
    chs_off: u32,
    chs_len: u32,
    en_off: u32,
    en_len: u32,

    comptime {
        std.debug.assert(std.meta.hasUniqueRepresentation(RawTextMapEntry));
    }
};

const RawLayerInfo = extern struct {
    layer_id: u32,
    rooms_start: u32,
    rooms_len: u32,
    big_scene_id: u32,
    floor_id: u32,
    spawn_x: i32,
    spawn_y: i32,
    spawn_z: i32,

    comptime {
        std.debug.assert(@sizeOf(RawLayerInfo) == 32);
        std.debug.assert(std.meta.hasUniqueRepresentation(RawLayerInfo));
    }
};

const RawAreaGroup = extern struct {
    area_group_id: u32,
    is_map_visible: u32,

    comptime {
        std.debug.assert(std.meta.hasUniqueRepresentation(RawAreaGroup));
    }
};

const StringPoolBuilder = struct {
    bytes: std.ArrayList(u8) = .empty,
    index: std.StringHashMapUnmanaged(u32) = .empty,

    fn deinit(pool: *StringPoolBuilder, allocator: Allocator) void {
        pool.bytes.deinit(allocator);
        pool.index.deinit(allocator);
    }

    fn intern(pool: *StringPoolBuilder, allocator: Allocator, text: []const u8) !struct { off: u32, len: u32 } {
        if (std.mem.findScalar(u8, text, 0) != null) return error.InvalidTemplateString;
        if (pool.index.get(text)) |off| {
            return .{ .off = off, .len = @intCast(text.len) };
        }
        const off: u32 = @intCast(pool.bytes.items.len);
        try pool.bytes.ensureUnusedCapacity(allocator, text.len + 1);
        pool.bytes.appendSliceAssumeCapacity(text);
        pool.bytes.appendAssumeCapacity(0);
        // Key points into pool.bytes only after reallocation? No: text already lives in Assets.
        try pool.index.put(allocator, text, off);
        return .{ .off = off, .len = @intCast(text.len) };
    }
};

/// Encodes all 43 sorted template tables from `assets` into an aligned, CRC-32 checked
/// `templates.bin` byte buffer owned by `allocator`.
pub fn encode(allocator: Allocator, assets: *const Assets) ![]u8 {
    if (!assets.metadata.isValid()) return error.InvalidAssetMetadata;

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    var strings: StringPoolBuilder = .{};
    defer strings.deinit(allocator);
    var stats: std.ArrayList(Assets.Stat) = .empty;
    defer stats.deinit(allocator);
    var u32s: std.ArrayList(u32) = .empty;
    defer u32s.deinit(allocator);

    // Reserve header at offset 0.
    try out.appendNTimes(allocator, 0, @sizeOf(Header));

    const client_ver_ref = try strings.intern(allocator, assets.metadata.client_version);
    const data_rev_ref = try strings.intern(allocator, assets.metadata.data_revision);

    var header: Header = .{
        .magic = magic,
        .version = format_version,
        .total_bytes = 0,
        .crc32 = 0,
        .string_pool_off = 0,
        .string_pool_len = 0,
        .stat_pool_off = 0,
        .stat_pool_count = 0,
        .u32_pool_off = 0,
        .u32_pool_count = 0,
        .client_version_off = client_ver_ref.off,
        .client_version_len = client_ver_ref.len,
        .data_revision_off = data_rev_ref.off,
        .data_revision_len = data_rev_ref.len,
        .tables = @splat(.{ .off = 0, .count = 0 }),
    };

    // Build variable-length record arrays while interning into pools.
    const raw_avatars = try allocator.alloc(RawAvatar, assets.avatars.len);
    defer allocator.free(raw_avatars);
    for (assets.avatars, raw_avatars) |item, *dst| {
        const n = try strings.intern(allocator, item.name);
        const s = try strings.intern(allocator, item.audio_event_replace_param);
        dst.* = .{ .id = item.id, .camp = item.camp, .name_off = n.off, .name_len = n.len, .audio_off = s.off, .audio_len = s.len };
    }

    const raw_weapons = try allocator.alloc(RawWeapon, assets.weapons.len);
    defer allocator.free(raw_weapons);
    for (assets.weapons, raw_weapons) |item, *dst| {
        const n = try strings.intern(allocator, item.weapon_name);
        dst.* = .{
            .base_property = item.base_property,
            .rand_property = item.rand_property,
            .item_id = item.item_id,
            .avatar_id = item.avatar_id,
            .star_limit = item.star_limit,
            .refine_limit = item.refine_limit,
            .name_off = n.off,
            .name_len = n.len,
        };
    }

    const raw_sections = try allocator.alloc(RawSection, assets.sections.len);
    defer allocator.free(raw_sections);
    for (assets.sections, raw_sections) |item, *dst| {
        const n = try strings.intern(allocator, item.name);
        const t = try strings.intern(allocator, item.default_transform);
        dst.* = .{ .section_id = item.section_id, .name_off = n.off, .name_len = n.len, .transform_off = t.off, .transform_len = t.len };
    }

    const raw_passives = try allocator.alloc(RawPassive, assets.passives.len);
    defer allocator.free(raw_passives);
    for (assets.passives, raw_passives) |item, *dst| {
        const start: u32 = @intCast(stats.items.len);
        try stats.appendSlice(allocator, item.propertys);
        dst.* = .{ .skill_id = item.skill_id, .stats_start = start, .stats_len = @intCast(item.propertys.len) };
    }

    const raw_suits = try allocator.alloc(RawSuit, assets.suits.len);
    defer allocator.free(raw_suits);
    for (assets.suits, raw_suits) |item, *dst| {
        const n = try strings.intern(allocator, item.name);
        const start: u32 = @intCast(stats.items.len);
        try stats.appendSlice(allocator, item.primary_suit_propertys);
        dst.* = .{ .id = item.id, .name_off = n.off, .name_len = n.len, .primary_condition = item.primary_condition, .stats_start = start, .stats_len = @intCast(item.primary_suit_propertys.len) };
    }

    const raw_zone_layers = try allocator.alloc(RawLayer, assets.zone_layers.len);
    defer allocator.free(raw_zone_layers);
    for (assets.zone_layers, raw_zone_layers) |item, *dst| {
        const n = try strings.intern(allocator, item.name);
        dst.* = .{
            .entrance_id = item.entrance_id,
            .zone_id = item.zone_id,
            .layer_id = item.layer_id,
            .layer_index = item.layer_index,
            .group_id = item.group_id,
            .sub_layer_index = item.sub_layer_index,
            .name_off = n.off,
            .name_len = n.len,
        };
    }

    const raw_layers = try allocator.alloc(RawLayerInfo, assets.layer_infos.len);
    defer allocator.free(raw_layers);
    for (assets.layer_infos, raw_layers) |item, *dst| {
        const start: u32 = @intCast(u32s.items.len);
        try u32s.appendSlice(allocator, item.layer_room_ids);
        dst.* = .{
            .layer_id = item.layer_id,
            .rooms_start = start,
            .rooms_len = @intCast(item.layer_room_ids.len),
            .big_scene_id = item.big_scene_id,
            .floor_id = item.floor_id,
            .spawn_x = item.spawn_pos[0],
            .spawn_y = item.spawn_pos[1],
            .spawn_z = item.spawn_pos[2],
        };
    }

    const raw_area_groups = try allocator.alloc(RawAreaGroup, assets.area_groups.len);
    defer allocator.free(raw_area_groups);
    for (assets.area_groups, raw_area_groups) |item, *dst| {
        dst.* = .{ .area_group_id = item.area_group_id, .is_map_visible = @intFromBool(item.is_map_visible) };
    }

    const raw_room_buffs = try allocator.alloc(RawHadalRoomBuff, assets.hadal_room_buffs.len);
    defer allocator.free(raw_room_buffs);
    for (assets.hadal_room_buffs, raw_room_buffs) |item, *dst| {
        const start: u32 = @intCast(u32s.items.len);
        try u32s.appendSlice(allocator, item.buff_ids);
        dst.* = .{ .room_id = item.room_id, .buffs_start = start, .buffs_len = @intCast(item.buff_ids.len) };
    }

    const raw_hadal_buffs = try allocator.alloc(RawHadalBuff, assets.hadal_buffs.len);
    defer allocator.free(raw_hadal_buffs);
    for (assets.hadal_buffs, raw_hadal_buffs) |item, *dst| {
        const t = try strings.intern(allocator, item.title_key);
        dst.* = .{ .id = item.id, .title_off = t.off, .title_len = t.len };
    }

    const raw_skill_names = try allocator.alloc(RawAvatarSkillName, assets.avatar_skill_names.len);
    defer allocator.free(raw_skill_names);
    for (assets.avatar_skill_names, raw_skill_names) |item, *dst| {
        const t = try strings.intern(allocator, item.title_key);
        dst.* = .{ .skill_id = item.skill_id, .avatar_id = item.avatar_id, .skill_type = item.skill_type, .title_off = t.off, .title_len = t.len };
    }

    const raw_text_map = try allocator.alloc(RawTextMapEntry, assets.text_map.len);
    defer allocator.free(raw_text_map);
    for (assets.text_map, raw_text_map) |item, *dst| {
        const k = try strings.intern(allocator, item.key);
        const c = try strings.intern(allocator, item.chs);
        const e = try strings.intern(allocator, item.en);
        dst.* = .{
            .key_off = k.off,
            .key_len = k.len,
            .chs_off = c.off,
            .chs_len = c.len,
            .en_off = e.off,
            .en_len = e.len,
        };
    }

    // Emit pools (4-byte aligned).
    try alignOut(allocator, &out);
    header.stat_pool_off = @intCast(out.items.len);
    header.stat_pool_count = @intCast(stats.items.len);
    try out.appendSlice(allocator, std.mem.sliceAsBytes(stats.items));

    try alignOut(allocator, &out);
    header.u32_pool_off = @intCast(out.items.len);
    header.u32_pool_count = @intCast(u32s.items.len);
    try out.appendSlice(allocator, std.mem.sliceAsBytes(u32s.items));

    // Ensure non-empty NUL-terminated string pool even if no strings were interned.
    if (strings.bytes.items.len == 0) try strings.bytes.append(allocator, 0);
    try alignOut(allocator, &out);
    header.string_pool_off = @intCast(out.items.len);
    header.string_pool_len = @intCast(strings.bytes.items.len);
    try out.appendSlice(allocator, strings.bytes.items);

    // Emit all 43 table sections (4-byte aligned).
    header.tables[@backingInt(TableId.avatars)] = try appendSection(RawAvatar, allocator, &out, raw_avatars);
    header.tables[@backingInt(TableId.buddies)] = try appendSection(Assets.Id, allocator, &out, assets.buddies);
    header.tables[@backingInt(TableId.weapons)] = try appendSection(RawWeapon, allocator, &out, raw_weapons);
    header.tables[@backingInt(TableId.equipment)] = try appendSection(Assets.Equipment, allocator, &out, assets.equipment);
    header.tables[@backingInt(TableId.awakenings)] = try appendSection(Assets.Awakening, allocator, &out, assets.awakenings);
    header.tables[@backingInt(TableId.skins)] = try appendSection(Assets.Skin, allocator, &out, assets.skins);
    header.tables[@backingInt(TableId.sections)] = try appendSection(RawSection, allocator, &out, raw_sections);
    header.tables[@backingInt(TableId.levels)] = try appendSection(Assets.Level, allocator, &out, assets.levels);
    header.tables[@backingInt(TableId.post_girls)] = try appendSection(Assets.Id, allocator, &out, assets.post_girls);
    header.tables[@backingInt(TableId.forms)] = try appendSection(Assets.Form, allocator, &out, assets.forms);

    header.tables[@backingInt(TableId.battle_avatars)] = try appendSection(Assets.BattleAvatar, allocator, &out, assets.battle_avatars);
    header.tables[@backingInt(TableId.advances)] = try appendSection(Assets.Advance, allocator, &out, assets.advances);
    header.tables[@backingInt(TableId.passives)] = try appendSection(RawPassive, allocator, &out, raw_passives);
    header.tables[@backingInt(TableId.weapon_levels)] = try appendSection(Assets.WeaponLevel, allocator, &out, assets.weapon_levels);
    header.tables[@backingInt(TableId.weapon_stars)] = try appendSection(Assets.WeaponStar, allocator, &out, assets.weapon_stars);
    header.tables[@backingInt(TableId.disc_levels)] = try appendSection(Assets.DiscLevel, allocator, &out, assets.disc_levels);
    header.tables[@backingInt(TableId.suits)] = try appendSection(RawSuit, allocator, &out, raw_suits);
    header.tables[@backingInt(TableId.zone_layers)] = try appendSection(RawLayer, allocator, &out, raw_zone_layers);
    header.tables[@backingInt(TableId.zone_quests)] = try appendSection(Assets.ZoneQuest, allocator, &out, assets.zone_quests);
    header.tables[@backingInt(TableId.trainings)] = try appendSection(Assets.Training, allocator, &out, assets.trainings);
    header.tables[@backingInt(TableId.activity_battles)] = try appendSection(Assets.Training, allocator, &out, assets.activity_battles);
    header.tables[@backingInt(TableId.double_elite_quests)] = try appendSection(Assets.Training, allocator, &out, assets.double_elite_quests);
    header.tables[@backingInt(TableId.boss_battle_quests)] = try appendSection(Assets.Training, allocator, &out, assets.boss_battle_quests);
    header.tables[@backingInt(TableId.boss_battle_difficulties)] = try appendSection(Assets.BossBattleDifficulty, allocator, &out, assets.boss_battle_difficulties);
    header.tables[@backingInt(TableId.teleports)] = try appendSection(Assets.Teleport, allocator, &out, assets.teleports);
    header.tables[@backingInt(TableId.unlocks)] = try appendSection(Assets.Id, allocator, &out, assets.unlocks);
    header.tables[@backingInt(TableId.camera_stickers)] = try appendSection(Assets.Id, allocator, &out, assets.camera_stickers);
    header.tables[@backingInt(TableId.photo_frames)] = try appendSection(Assets.Id, allocator, &out, assets.photo_frames);
    header.tables[@backingInt(TableId.photo_gestures)] = try appendSection(Assets.Id, allocator, &out, assets.photo_gestures);
    header.tables[@backingInt(TableId.photo_filters)] = try appendSection(Assets.Id, allocator, &out, assets.photo_filters);
    header.tables[@backingInt(TableId.areas)] = try appendSection(Assets.Area, allocator, &out, assets.areas);
    header.tables[@backingInt(TableId.area_groups)] = try appendSection(RawAreaGroup, allocator, &out, raw_area_groups);
    header.tables[@backingInt(TableId.big_scene_portals)] = try appendSection(Assets.BigScenePortal, allocator, &out, assets.big_scene_portals);
    header.tables[@backingInt(TableId.battle_events)] = try appendSection(Assets.BattleEvent, allocator, &out, assets.battle_events);
    header.tables[@backingInt(TableId.play_types)] = try appendSection(Assets.PlayType, allocator, &out, assets.play_types);
    header.tables[@backingInt(TableId.layer_infos)] = try appendSection(RawLayerInfo, allocator, &out, raw_layers);
    header.tables[@backingInt(TableId.default_npcs)] = try appendSection(Assets.DefaultNpc, allocator, &out, assets.default_npcs);
    header.tables[@backingInt(TableId.hadal_room_buffs)] = try appendSection(RawHadalRoomBuff, allocator, &out, raw_room_buffs);
    header.tables[@backingInt(TableId.hadal_buffs)] = try appendSection(RawHadalBuff, allocator, &out, raw_hadal_buffs);
    header.tables[@backingInt(TableId.equipment_property_pools)] = try appendSection(Assets.EquipmentPropertyPool, allocator, &out, assets.equipment_property_pools);
    header.tables[@backingInt(TableId.equipment_slot_rules)] = try appendSection(Assets.EquipmentSlotRule, allocator, &out, assets.equipment_slot_rules);
    header.tables[@backingInt(TableId.avatar_skill_names)] = try appendSection(RawAvatarSkillName, allocator, &out, raw_skill_names);
    header.tables[@backingInt(TableId.text_map)] = try appendSection(RawTextMapEntry, allocator, &out, raw_text_map);

    try alignOut(allocator, &out);
    header.total_bytes = @intCast(out.items.len);
    @memcpy(out.items[0..@sizeOf(Header)], std.mem.asBytes(&header));
    header.crc32 = std.hash.Crc32.hash(out.items[20..]);
    @memcpy(out.items[0..@sizeOf(Header)], std.mem.asBytes(&header));

    return out.toOwnedSlice(allocator);
}

fn alignOut(allocator: Allocator, out: *std.ArrayList(u8)) !void {
    const rem = out.items.len % 4;
    if (rem != 0) try out.appendNTimes(allocator, 0, 4 - rem);
}

fn appendSection(comptime T: type, allocator: Allocator, out: *std.ArrayList(u8), items: []const T) !Section {
    comptime std.debug.assert(std.meta.hasUniqueRepresentation(T));
    comptime std.debug.assert(@alignOf(T) <= 4);
    try alignOut(allocator, out);
    const off: u32 = @intCast(out.items.len);
    try out.appendSlice(allocator, std.mem.sliceAsBytes(items));
    return .{ .off = off, .count = @intCast(items.len) };
}

const Validated = struct {
    header: *const Header,
    metadata: Assets.Metadata,
    strings: []const u8,
    stats: []const Assets.Stat,
    u32s: []const u32,
};

fn validateHeader(bytes: []align(4) const u8) !Validated {
    if (bytes.len < @sizeOf(Header) or bytes.len > std.math.maxInt(u32)) return error.InvalidTemplateBinary;
    const header: *const Header = @ptrCast(bytes.ptr);
    if (!std.mem.eql(u8, &header.magic, &magic)) return error.InvalidTemplateBinary;
    if (header.version != format_version) return error.InvalidTemplateBinary;
    if (header.total_bytes != bytes.len) return error.InvalidTemplateBinary;
    if (std.hash.Crc32.hash(bytes[20..]) != header.crc32) return error.InvalidTemplateBinary;

    const strings = try checkedBytes(bytes, header.string_pool_off, header.string_pool_len);
    if (strings.len == 0 or strings[strings.len - 1] != 0) return error.InvalidTemplateBinary;
    const metadata: Assets.Metadata = .{
        .client_version = try stringAt(strings, header.client_version_off, header.client_version_len),
        .data_revision = try stringAt(strings, header.data_revision_off, header.data_revision_len),
    };
    if (!metadata.isValid()) return error.InvalidTemplateBinary;
    const stats = try checkedSlice(Assets.Stat, bytes, header.stat_pool_off, header.stat_pool_count);
    const u32s = try checkedSlice(u32, bytes, header.u32_pool_off, header.u32_pool_count);
    return .{ .header = header, .metadata = metadata, .strings = strings, .stats = stats, .u32s = u32s };
}

/// Validates `templates.bin` and populates the 10 save-validation tables (zero-copy for POD tables).
pub fn decodeSaveTables(arena: Allocator, bytes: []align(4) const u8, assets: *Assets) !void {
    const v = try validateHeader(bytes);
    try decodeSaveSubset(arena, bytes, v, assets);
}

/// Validates `templates.bin` and populates all 43 template tables (zero-copy for POD tables
/// and all string/stat/u32 pool slices).
pub fn decodeAllTables(arena: Allocator, bytes: []align(4) const u8, assets: *Assets) !void {
    const v = try validateHeader(bytes);
    try decodeSaveSubset(arena, bytes, v, assets);

    assets.battle_avatars = try tableSlice(Assets.BattleAvatar, bytes, v.header, .battle_avatars);
    assets.advances = try tableSlice(Assets.Advance, bytes, v.header, .advances);

    const raw_passives = try tableSlice(RawPassive, bytes, v.header, .passives);
    const passives = try arena.alloc(Assets.Passive, raw_passives.len);
    for (raw_passives, passives) |raw, *dst| {
        dst.* = .{
            .skill_id = raw.skill_id,
            .propertys = try subSlice(Assets.Stat, v.stats, raw.stats_start, raw.stats_len),
        };
    }
    assets.passives = passives;

    assets.weapon_levels = try tableSlice(Assets.WeaponLevel, bytes, v.header, .weapon_levels);
    assets.weapon_stars = try tableSlice(Assets.WeaponStar, bytes, v.header, .weapon_stars);
    assets.disc_levels = try tableSlice(Assets.DiscLevel, bytes, v.header, .disc_levels);

    const raw_suits = try tableSlice(RawSuit, bytes, v.header, .suits);
    const suits = try arena.alloc(Assets.Suit, raw_suits.len);
    for (raw_suits, suits) |raw, *dst| {
        dst.* = .{
            .id = raw.id,
            .name = try stringAt(v.strings, raw.name_off, raw.name_len),
            .primary_condition = raw.primary_condition,
            .primary_suit_propertys = try subSlice(Assets.Stat, v.stats, raw.stats_start, raw.stats_len),
        };
    }
    assets.suits = suits;

    const raw_zone_layers = try tableSlice(RawLayer, bytes, v.header, .zone_layers);
    const zone_layers = try arena.alloc(Assets.Layer, raw_zone_layers.len);
    for (raw_zone_layers, zone_layers) |raw, *dst| {
        dst.* = .{
            .entrance_id = raw.entrance_id,
            .zone_id = raw.zone_id,
            .layer_id = raw.layer_id,
            .layer_index = raw.layer_index,
            .group_id = raw.group_id,
            .sub_layer_index = raw.sub_layer_index,
            .name = try stringAt(v.strings, raw.name_off, raw.name_len),
        };
    }
    assets.zone_layers = zone_layers;
    assets.zone_quests = try tableSlice(Assets.ZoneQuest, bytes, v.header, .zone_quests);
    assets.trainings = try tableSlice(Assets.Training, bytes, v.header, .trainings);
    assets.activity_battles = try tableSlice(Assets.Training, bytes, v.header, .activity_battles);
    assets.double_elite_quests = try tableSlice(Assets.Training, bytes, v.header, .double_elite_quests);
    assets.boss_battle_quests = try tableSlice(Assets.Training, bytes, v.header, .boss_battle_quests);
    assets.boss_battle_difficulties = try tableSlice(Assets.BossBattleDifficulty, bytes, v.header, .boss_battle_difficulties);
    assets.teleports = try tableSlice(Assets.Teleport, bytes, v.header, .teleports);
    assets.unlocks = try tableSlice(Assets.Id, bytes, v.header, .unlocks);
    assets.camera_stickers = try tableSlice(Assets.Id, bytes, v.header, .camera_stickers);
    assets.photo_frames = try tableSlice(Assets.Id, bytes, v.header, .photo_frames);
    assets.photo_gestures = try tableSlice(Assets.Id, bytes, v.header, .photo_gestures);
    assets.photo_filters = try tableSlice(Assets.Id, bytes, v.header, .photo_filters);
    assets.areas = try tableSlice(Assets.Area, bytes, v.header, .areas);

    const raw_groups = try tableSlice(RawAreaGroup, bytes, v.header, .area_groups);
    const area_groups = try arena.alloc(Assets.AreaGroup, raw_groups.len);
    for (raw_groups, area_groups) |raw, *dst| {
        if (raw.is_map_visible > 1) return error.InvalidTemplateBinary;
        dst.* = .{ .area_group_id = raw.area_group_id, .is_map_visible = raw.is_map_visible != 0 };
    }
    assets.area_groups = area_groups;

    assets.big_scene_portals = try tableSlice(Assets.BigScenePortal, bytes, v.header, .big_scene_portals);
    assets.battle_events = try tableSlice(Assets.BattleEvent, bytes, v.header, .battle_events);
    assets.play_types = try tableSlice(Assets.PlayType, bytes, v.header, .play_types);

    const raw_layers = try tableSlice(RawLayerInfo, bytes, v.header, .layer_infos);
    const layer_infos = try arena.alloc(Assets.LayerInfo, raw_layers.len);
    for (raw_layers, layer_infos) |raw, *dst| {
        dst.* = .{
            .layer_id = raw.layer_id,
            .layer_room_ids = try subSlice(u32, v.u32s, raw.rooms_start, raw.rooms_len),
            .big_scene_id = raw.big_scene_id,
            .floor_id = raw.floor_id,
            .spawn_pos = .{ raw.spawn_x, raw.spawn_y, raw.spawn_z },
        };
    }
    assets.layer_infos = layer_infos;

    assets.default_npcs = try tableSlice(Assets.DefaultNpc, bytes, v.header, .default_npcs);
    assets.hadal_room_buffs = try decodeHadalRoomBuffs(arena, bytes, v);
    assets.hadal_buffs = try decodeHadalBuffs(arena, bytes, v);
    assets.equipment_property_pools = try tableSlice(Assets.EquipmentPropertyPool, bytes, v.header, .equipment_property_pools);
    assets.equipment_slot_rules = try tableSlice(Assets.EquipmentSlotRule, bytes, v.header, .equipment_slot_rules);
    assets.avatar_skill_names = try decodeAvatarSkillNames(arena, bytes, v);
    assets.text_map = try decodeTextMap(arena, bytes, v);
}

fn decodeHadalRoomBuffs(arena: Allocator, bytes: []align(4) const u8, v: Validated) ![]const Assets.HadalRoomBuff {
    const raw = try tableSlice(RawHadalRoomBuff, bytes, v.header, .hadal_room_buffs);
    const out = try arena.alloc(Assets.HadalRoomBuff, raw.len);
    for (raw, out) |item, *dst| {
        dst.* = .{
            .room_id = item.room_id,
            .buff_ids = try subSlice(u32, v.u32s, item.buffs_start, item.buffs_len),
        };
    }
    return out;
}

fn decodeHadalBuffs(arena: Allocator, bytes: []align(4) const u8, v: Validated) ![]const Assets.HadalBuff {
    const raw = try tableSlice(RawHadalBuff, bytes, v.header, .hadal_buffs);
    const out = try arena.alloc(Assets.HadalBuff, raw.len);
    for (raw, out) |item, *dst| {
        dst.* = .{
            .id = item.id,
            .title_key = try stringAt(v.strings, item.title_off, item.title_len),
        };
    }
    return out;
}

fn decodeAvatarSkillNames(arena: Allocator, bytes: []align(4) const u8, v: Validated) ![]const Assets.AvatarSkillName {
    const raw = try tableSlice(RawAvatarSkillName, bytes, v.header, .avatar_skill_names);
    const out = try arena.alloc(Assets.AvatarSkillName, raw.len);
    for (raw, out) |item, *dst| {
        dst.* = .{
            .skill_id = item.skill_id,
            .avatar_id = item.avatar_id,
            .skill_type = item.skill_type,
            .title_key = try stringAt(v.strings, item.title_off, item.title_len),
        };
    }
    return out;
}

fn decodeTextMap(arena: Allocator, bytes: []align(4) const u8, v: Validated) ![]const Assets.TextMapEntry {
    const raw = try tableSlice(RawTextMapEntry, bytes, v.header, .text_map);
    const out = try arena.alloc(Assets.TextMapEntry, raw.len);
    for (raw, out) |item, *dst| {
        dst.* = .{
            .key = try stringAt(v.strings, item.key_off, item.key_len),
            .chs = try stringAtZ(v.strings, item.chs_off, item.chs_len),
            .en = try stringAtZ(v.strings, item.en_off, item.en_len),
        };
    }
    return out;
}

fn decodeSaveSubset(arena: Allocator, bytes: []align(4) const u8, v: Validated, assets: *Assets) !void {
    assets.metadata = v.metadata;
    const raw_avatars = try tableSlice(RawAvatar, bytes, v.header, .avatars);
    const avatars = try arena.alloc(Assets.Avatar, raw_avatars.len);
    for (raw_avatars, avatars) |raw, *dst| {
        dst.* = .{
            .id = raw.id,
            .camp = raw.camp,
            .name = try stringAt(v.strings, raw.name_off, raw.name_len),
            .audio_event_replace_param = try stringAt(v.strings, raw.audio_off, raw.audio_len),
        };
    }
    assets.avatars = avatars;

    assets.buddies = try tableSlice(Assets.Id, bytes, v.header, .buddies);

    const raw_weapons = try tableSlice(RawWeapon, bytes, v.header, .weapons);
    const weapons = try arena.alloc(Assets.Weapon, raw_weapons.len);
    for (raw_weapons, weapons) |raw, *dst| {
        dst.* = .{
            .base_property = raw.base_property,
            .rand_property = raw.rand_property,
            .item_id = raw.item_id,
            .avatar_id = raw.avatar_id,
            .star_limit = raw.star_limit,
            .refine_limit = raw.refine_limit,
            .weapon_name = try stringAt(v.strings, raw.name_off, raw.name_len),
        };
    }
    assets.weapons = weapons;
    assets.equipment = try tableSlice(Assets.Equipment, bytes, v.header, .equipment);
    assets.awakenings = try tableSlice(Assets.Awakening, bytes, v.header, .awakenings);
    assets.skins = try tableSlice(Assets.Skin, bytes, v.header, .skins);

    const raw_sections = try tableSlice(RawSection, bytes, v.header, .sections);
    const sections = try arena.alloc(Assets.Section, raw_sections.len);
    for (raw_sections, sections) |raw, *dst| {
        dst.* = .{
            .section_id = raw.section_id,
            .name = try stringAt(v.strings, raw.name_off, raw.name_len),
            .default_transform = try stringAt(v.strings, raw.transform_off, raw.transform_len),
        };
    }
    assets.sections = sections;

    assets.levels = try tableSlice(Assets.Level, bytes, v.header, .levels);
    assets.post_girls = try tableSlice(Assets.Id, bytes, v.header, .post_girls);
    assets.forms = try tableSlice(Assets.Form, bytes, v.header, .forms);
}

fn tableSlice(comptime T: type, bytes: []align(4) const u8, header: *const Header, comptime id: TableId) ![]const T {
    const sec = header.tables[@backingInt(id)];
    return checkedSlice(T, bytes, sec.off, sec.count);
}

fn checkedBytes(bytes: []align(4) const u8, off: u32, len: u32) ![]const u8 {
    if (off < @sizeOf(Header)) return error.InvalidTemplateBinary;
    const end = @as(u64, off) + len;
    if (end > bytes.len) return error.InvalidTemplateBinary;
    return bytes[off..@intCast(end)];
}

fn checkedSlice(comptime T: type, bytes: []align(4) const u8, off: u32, count: u32) ![]const T {
    comptime std.debug.assert(std.meta.hasUniqueRepresentation(T));
    comptime std.debug.assert(@alignOf(T) <= 4);
    if (off < @sizeOf(Header) or off % 4 != 0) return error.InvalidTemplateBinary;
    const byte_len = std.math.mul(u64, count, @sizeOf(T)) catch return error.InvalidTemplateBinary;
    const end = @as(u64, off) + byte_len;
    if (end > bytes.len) return error.InvalidTemplateBinary;
    const ptr: [*]align(4) const u8 = @alignCast(bytes.ptr + off);
    return @as([*]const T, @ptrCast(ptr))[0..count];
}

fn subSlice(comptime T: type, pool: []const T, start: u32, len: u32) ![]const T {
    const end = @as(u64, start) + len;
    if (end > pool.len) return error.InvalidTemplateBinary;
    return pool[start..@intCast(end)];
}

fn stringAt(pool: []const u8, off: u32, len: u32) ![]const u8 {
    const end = @as(u64, off) + len;
    if (end >= pool.len) return error.InvalidTemplateBinary;
    if (pool[@intCast(end)] != 0) return error.InvalidTemplateBinary;
    const slice = pool[off..@intCast(end)];
    if (std.mem.findScalar(u8, slice, 0) != null) return error.InvalidTemplateBinary;
    return slice;
}

pub fn stringAtZ(pool: []const u8, off: u32, len: u32) ![:0]const u8 {
    const end = @as(u64, off) + len;
    if (end >= pool.len) return error.InvalidTemplateBinary;
    if (pool[@intCast(end)] != 0) return error.InvalidTemplateBinary;
    const slice = pool[off..@intCast(end) :0];
    if (std.mem.findScalar(u8, slice, 0) != null) return error.InvalidTemplateBinary;
    return slice;
}

fn validateStrictlyAscending1(comptime T: type, items: []const T, comptime key: []const u8) !void {
    for (items, 0..) |item, i| {
        const cur = @field(item, key);
        if (cur == 0) return error.InvalidTemplateBinary;
        if (i != 0 and @field(items[i - 1], key) >= cur) return error.InvalidTemplateBinary;
    }
}

fn validateStrictlyAscending2(comptime T: type, items: []const T, comptime k1: []const u8, comptime k2: []const u8) !void {
    for (items, 0..) |item, i| {
        const v1 = @field(item, k1);
        const v2 = @field(item, k2);
        if (v1 == 0) return error.InvalidTemplateBinary;
        if (i == 0) continue;
        const p1 = @field(items[i - 1], k1);
        const p2 = @field(items[i - 1], k2);
        if (p1 > v1 or (p1 == v1 and p2 >= v2)) return error.InvalidTemplateBinary;
    }
}

fn validateStrictlyAscending3(
    comptime T: type,
    items: []const T,
    comptime k1: []const u8,
    comptime k2: []const u8,
    comptime k3: []const u8,
) !void {
    for (items, 0..) |item, i| {
        const v1 = @field(item, k1);
        const v2 = @field(item, k2);
        const v3 = @field(item, k3);
        if (v1 == 0) return error.InvalidTemplateBinary;
        if (i == 0) continue;
        const p1 = @field(items[i - 1], k1);
        const p2 = @field(items[i - 1], k2);
        const p3 = @field(items[i - 1], k3);
        if (p1 > v1 or (p1 == v1 and (p2 > v2 or (p2 == v2 and p3 >= v3)))) {
            return error.InvalidTemplateBinary;
        }
    }
}

fn validateTextMapOrder(entries: []const Assets.TextMapEntry) !void {
    for (entries, 0..) |entry, i| {
        if (entry.key.len == 0) return error.InvalidTemplateBinary;
        if (i != 0 and std.mem.order(u8, entries[i - 1].key, entry.key) != .lt) {
            return error.InvalidTemplateBinary;
        }
    }
}

pub const NameEntry = struct {
    id: u32,
    chs: [:0]const u8,
    en: [:0]const u8,

    pub fn label(self: NameEntry, locale: Assets.Locale) [:0]const u8 {
        return switch (locale) {
            .zh_cn => if (self.chs.len != 0) self.chs else self.en,
            .en => if (self.en.len != 0) self.en else self.chs,
        };
    }
};

/// Lightweight GUI-only read-only catalog loaded from external `templates.bin` (or `filecfg/*.zon`
/// when `templates.bin` does not exist). Never loads scene graphs or world binaries.
pub const GuiCatalog = struct {
    arena: std.heap.ArenaAllocator,
    metadata: Assets.Metadata = .{},
    avatars: []const NameEntry = &.{},
    weapons: []const NameEntry = &.{},
    discs: []const NameEntry = &.{},
    buddies: []const NameEntry = &.{},
    battle_avatars: []const Assets.BattleAvatar = &.{},
    advances: []const Assets.Advance = &.{},
    passives: []const Assets.Passive = &.{},
    weapon_specs: []const Assets.Weapon = &.{},
    weapon_levels: []const Assets.WeaponLevel = &.{},
    weapon_stars: []const Assets.WeaponStar = &.{},
    disc_levels: []const Assets.DiscLevel = &.{},
    suits: []const Assets.Suit = &.{},
    zone_layers: []const Assets.Layer = &.{},
    layer_infos: []const Assets.LayerInfo = &.{},
    hadal_room_buffs: []const Assets.HadalRoomBuff = &.{},
    hadal_buffs: []const Assets.HadalBuff = &.{},
    equipment_property_pools: []const Assets.EquipmentPropertyPool = &.{},
    equipment_slot_rules: []const Assets.EquipmentSlotRule = &.{},
    avatar_skill_names: []const Assets.AvatarSkillName = &.{},
    text_map: []const Assets.TextMapEntry = &.{},

    pub fn deinit(self: *GuiCatalog) void {
        self.arena.deinit();
        self.* = undefined;
    }

    pub fn resolveText(self: *const GuiCatalog, key: []const u8, locale: Assets.Locale) ?[:0]const u8 {
        return Assets.resolveTextIn(self.text_map, key, locale);
    }

    pub fn findAvatarSkillName(self: *const GuiCatalog, skill_id: u32) ?*const Assets.AvatarSkillName {
        return Assets.findAvatarSkillNameIn(self.avatar_skill_names, skill_id);
    }

    pub fn resolveSkillLabel(self: *const GuiCatalog, skill_id: u32, locale: Assets.Locale) ?[:0]const u8 {
        return Assets.resolveSkillLabelIn(self.avatar_skill_names, self.text_map, skill_id, locale);
    }

    pub fn findHadalRoomBuff(self: *const GuiCatalog, room_id: u32) ?*const Assets.HadalRoomBuff {
        return Assets.findHadalRoomBuffIn(self.hadal_room_buffs, room_id);
    }

    pub fn findHadalBuff(self: *const GuiCatalog, id: u32) ?*const Assets.HadalBuff {
        return Assets.findHadalBuffIn(self.hadal_buffs, id);
    }

    pub fn findEquipmentSlotRule(self: *const GuiCatalog, rarity: u32, slot: u32) ?*const Assets.EquipmentSlotRule {
        return Assets.findEquipmentSlotRuleIn(self.equipment_slot_rules, rarity, slot);
    }

    pub fn equipmentPropertyPool(self: *const GuiCatalog, pool_id: u32) []const Assets.EquipmentPropertyPool {
        return Assets.equipmentPropertyPoolIn(self.equipment_property_pools, pool_id);
    }

    pub fn findBattleAvatar(self: *const GuiCatalog, id: u32) ?*const Assets.BattleAvatar {
        return Assets.findBattleAvatarIn(self.battle_avatars, id);
    }

    pub fn findAdvance(self: *const GuiCatalog, avatar_id: u32, rank: u32) ?*const Assets.Advance {
        return Assets.findAdvanceIn(self.advances, avatar_id, rank);
    }

    pub fn findPassive(self: *const GuiCatalog, skill_id: u32) ?*const Assets.Passive {
        return Assets.findPassiveIn(self.passives, skill_id);
    }

    pub fn findWeapon(self: *const GuiCatalog, item_id: u32) ?*const Assets.Weapon {
        return Assets.findWeaponIn(self.weapon_specs, item_id);
    }

    pub fn findWeaponLevel(self: *const GuiCatalog, rarity: u32, level: u32) ?*const Assets.WeaponLevel {
        return Assets.findWeaponLevelIn(self.weapon_levels, rarity, level);
    }

    pub fn findWeaponStar(self: *const GuiCatalog, rarity: u32, star: u32) ?*const Assets.WeaponStar {
        return Assets.findWeaponStarIn(self.weapon_stars, rarity, star);
    }

    pub fn findDiscLevel(self: *const GuiCatalog, rarity: u32, level: u32) ?*const Assets.DiscLevel {
        return Assets.findDiscLevelIn(self.disc_levels, rarity, level);
    }

    pub fn findSuit(self: *const GuiCatalog, id: u32) ?*const Assets.Suit {
        return Assets.findSuitIn(self.suits, id);
    }

    pub fn zoneLayersForZone(self: *const GuiCatalog, zone_id: u32) []const Assets.Layer {
        return Assets.zoneLayersForZoneIn(self.zone_layers, zone_id);
    }

    pub fn findLayerInfo(self: *const GuiCatalog, layer_id: u32) ?*const Assets.LayerInfo {
        return Assets.findLayerInfoIn(self.layer_infos, layer_id);
    }
};

const RawKey = struct { id: u32, name: []const u8 };

fn buildNameEntriesFromRaw(
    arena: Allocator,
    text_map: []const Assets.TextMapEntry,
    raw_avatars: []const RawKey,
    raw_weapons: []const RawKey,
    raw_suits: []const RawKey,
    raw_buddies: []const Assets.Id,
) !struct {
    avatars: []const NameEntry,
    weapons: []const NameEntry,
    discs: []const NameEntry,
    buddies: []const NameEntry,
} {
    var avatars: std.ArrayList(NameEntry) = .empty;
    for (raw_avatars) |item| {
        if (item.name.len == 0) continue;
        const tm = Assets.findTextIn(text_map, item.name) orelse continue;
        if (tm.chs.len == 0 and tm.en.len == 0) continue;
        try avatars.append(arena, .{ .id = item.id, .chs = tm.chs, .en = tm.en });
    }

    var weapons: std.ArrayList(NameEntry) = .empty;
    var key_buf: [192]u8 = undefined;
    for (raw_weapons) |item| {
        if (item.name.len == 0) continue;
        const key = std.fmt.bufPrint(&key_buf, "Item_{s}_Name", .{item.name}) catch continue;
        const tm = Assets.findTextIn(text_map, key) orelse continue;
        if (tm.chs.len == 0 and tm.en.len == 0) continue;
        try weapons.append(arena, .{ .id = item.id, .chs = tm.chs, .en = tm.en });
    }

    var discs: std.ArrayList(NameEntry) = .empty;
    for (raw_suits) |item| {
        if (item.name.len == 0) continue;
        const tm = Assets.findTextIn(text_map, item.name) orelse continue;
        if (tm.chs.len == 0 and tm.en.len == 0) continue;
        try discs.append(arena, .{ .id = item.id, .chs = tm.chs, .en = tm.en });
    }

    var buddies: std.ArrayList(NameEntry) = .empty;
    for (raw_buddies) |item| {
        const key = std.fmt.bufPrint(&key_buf, "Bangboo_Name_{d}", .{item.id}) catch continue;
        const tm = Assets.findTextIn(text_map, key) orelse continue;
        if (tm.chs.len == 0 and tm.en.len == 0) continue;
        try buddies.append(arena, .{ .id = item.id, .chs = tm.chs, .en = tm.en });
    }

    return .{
        .avatars = avatars.items,
        .weapons = weapons.items,
        .discs = discs.items,
        .buddies = buddies.items,
    };
}

fn readAlignedBundleOptional(arena: Allocator, io: std.Io, dir: std.Io.Dir) !?[]align(4) u8 {
    var file = dir.openFile(io, filename, .{}) catch |err| switch (err) {
        error.FileNotFound => return null,
        else => return err,
    };
    defer file.close(io);
    const stat = try file.stat(io);
    if (stat.size > 64 * 1024 * 1024) return error.StreamTooLong;
    const size: usize = @intCast(stat.size);
    const buf = try arena.alignedAlloc(u8, .@"4", size);
    var offset: usize = 0;
    while (offset < size) {
        const n = try file.readPositionalAll(io, buf[offset..], offset);
        if (n == 0) return error.InvalidTemplateBinary;
        offset += n;
    }
    return buf;
}

/// Loads the lightweight GUI catalog directly from `templates.bin` when present (failing strictly
/// on corrupt/incompatible bundles), or falls back to `filecfg/*.zon` only on `FileNotFound`.
pub fn loadGuiCatalog(allocator: Allocator, io: std.Io, assets_dir: std.Io.Dir) !GuiCatalog {
    var catalog: GuiCatalog = .{ .arena = .init(allocator) };
    errdefer catalog.deinit();
    const arena = catalog.arena.allocator();

    if (try readAlignedBundleOptional(arena, io, assets_dir)) |bytes| {
        const v = try validateHeader(bytes);
        catalog.metadata = v.metadata;
        catalog.text_map = try decodeTextMap(arena, bytes, v);
        catalog.hadal_room_buffs = try decodeHadalRoomBuffs(arena, bytes, v);
        catalog.hadal_buffs = try decodeHadalBuffs(arena, bytes, v);
        catalog.equipment_property_pools = try tableSlice(Assets.EquipmentPropertyPool, bytes, v.header, .equipment_property_pools);
        catalog.equipment_slot_rules = try tableSlice(Assets.EquipmentSlotRule, bytes, v.header, .equipment_slot_rules);
        catalog.avatar_skill_names = try decodeAvatarSkillNames(arena, bytes, v);

        const raw_zone_layers = try tableSlice(RawLayer, bytes, v.header, .zone_layers);
        const zone_layers = try arena.alloc(Assets.Layer, raw_zone_layers.len);
        for (raw_zone_layers, zone_layers) |raw, *dst| {
            dst.* = .{
                .entrance_id = raw.entrance_id,
                .zone_id = raw.zone_id,
                .layer_id = raw.layer_id,
                .layer_index = raw.layer_index,
                .group_id = raw.group_id,
                .sub_layer_index = raw.sub_layer_index,
                .name = try stringAt(v.strings, raw.name_off, raw.name_len),
            };
        }
        catalog.zone_layers = zone_layers;

        const raw_layer_infos = try tableSlice(RawLayerInfo, bytes, v.header, .layer_infos);
        const layer_infos = try arena.alloc(Assets.LayerInfo, raw_layer_infos.len);
        for (raw_layer_infos, layer_infos) |raw, *dst| {
            dst.* = .{
                .layer_id = raw.layer_id,
                .layer_room_ids = try subSlice(u32, v.u32s, raw.rooms_start, raw.rooms_len),
                .big_scene_id = raw.big_scene_id,
                .floor_id = raw.floor_id,
                .spawn_pos = .{ raw.spawn_x, raw.spawn_y, raw.spawn_z },
            };
        }
        catalog.layer_infos = layer_infos;

        const raw_avatars_bin = try tableSlice(RawAvatar, bytes, v.header, .avatars);
        const av_keys = try allocator.alloc(RawKey, raw_avatars_bin.len);
        defer allocator.free(av_keys);
        for (raw_avatars_bin, av_keys) |raw, *dst| {
            dst.* = .{ .id = raw.id, .name = try stringAt(v.strings, raw.name_off, raw.name_len) };
        }

        const raw_weapons_bin = try tableSlice(RawWeapon, bytes, v.header, .weapons);
        const wp_keys = try allocator.alloc(RawKey, raw_weapons_bin.len);
        defer allocator.free(wp_keys);
        const weapon_specs = try arena.alloc(Assets.Weapon, raw_weapons_bin.len);
        for (raw_weapons_bin, wp_keys, weapon_specs) |raw, *dst, *spec| {
            const name = try stringAt(v.strings, raw.name_off, raw.name_len);
            dst.* = .{ .id = raw.item_id, .name = name };
            spec.* = .{
                .base_property = raw.base_property,
                .rand_property = raw.rand_property,
                .item_id = raw.item_id,
                .avatar_id = raw.avatar_id,
                .star_limit = raw.star_limit,
                .refine_limit = raw.refine_limit,
                .weapon_name = name,
            };
        }
        catalog.weapon_specs = weapon_specs;
        catalog.battle_avatars = try tableSlice(Assets.BattleAvatar, bytes, v.header, .battle_avatars);
        catalog.advances = try tableSlice(Assets.Advance, bytes, v.header, .advances);
        const raw_passives_bin = try tableSlice(RawPassive, bytes, v.header, .passives);
        const passives = try arena.alloc(Assets.Passive, raw_passives_bin.len);
        for (raw_passives_bin, passives) |raw, *dst| {
            dst.* = .{
                .skill_id = raw.skill_id,
                .propertys = try subSlice(Assets.Stat, v.stats, raw.stats_start, raw.stats_len),
            };
        }
        catalog.passives = passives;
        catalog.weapon_levels = try tableSlice(Assets.WeaponLevel, bytes, v.header, .weapon_levels);
        catalog.weapon_stars = try tableSlice(Assets.WeaponStar, bytes, v.header, .weapon_stars);
        catalog.disc_levels = try tableSlice(Assets.DiscLevel, bytes, v.header, .disc_levels);

        const raw_suits_bin = try tableSlice(RawSuit, bytes, v.header, .suits);
        const suit_keys = try allocator.alloc(RawKey, raw_suits_bin.len);
        defer allocator.free(suit_keys);
        const suits = try arena.alloc(Assets.Suit, raw_suits_bin.len);
        for (raw_suits_bin, suit_keys, suits) |raw, *dst, *suit| {
            const name = try stringAt(v.strings, raw.name_off, raw.name_len);
            dst.* = .{ .id = raw.id, .name = name };
            suit.* = .{
                .id = raw.id,
                .name = name,
                .primary_condition = raw.primary_condition,
                .primary_suit_propertys = try subSlice(Assets.Stat, v.stats, raw.stats_start, raw.stats_len),
            };
        }
        catalog.suits = suits;

        const raw_buddies = try tableSlice(Assets.Id, bytes, v.header, .buddies);

        try validateTextMapOrder(catalog.text_map);
        try validateStrictlyAscending1(Assets.HadalRoomBuff, catalog.hadal_room_buffs, "room_id");
        try validateStrictlyAscending1(Assets.HadalBuff, catalog.hadal_buffs, "id");
        try validateStrictlyAscending2(Assets.EquipmentPropertyPool, catalog.equipment_property_pools, "pool_id", "property_id");
        try validateStrictlyAscending2(Assets.EquipmentSlotRule, catalog.equipment_slot_rules, "rarity", "slot");
        try validateStrictlyAscending1(Assets.BattleAvatar, catalog.battle_avatars, "id");
        try validateStrictlyAscending2(Assets.Advance, catalog.advances, "avatar_id", "id");
        try validateStrictlyAscending1(Assets.Passive, catalog.passives, "skill_id");
        try validateStrictlyAscending2(Assets.WeaponLevel, catalog.weapon_levels, "rarity", "level");
        try validateStrictlyAscending2(Assets.WeaponStar, catalog.weapon_stars, "rarity", "star");
        try validateStrictlyAscending2(Assets.DiscLevel, catalog.disc_levels, "rarity", "level");
        try validateStrictlyAscending1(Assets.AvatarSkillName, catalog.avatar_skill_names, "skill_id");
        try validateStrictlyAscending3(Assets.Layer, catalog.zone_layers, "zone_id", "layer_index", "sub_layer_index");
        try validateStrictlyAscending1(Assets.LayerInfo, catalog.layer_infos, "layer_id");
        try validateStrictlyAscending1(RawKey, av_keys, "id");
        try validateStrictlyAscending1(RawKey, wp_keys, "id");
        try validateStrictlyAscending1(RawKey, suit_keys, "id");
        try validateStrictlyAscending1(Assets.Id, raw_buddies, "id");

        const built = try buildNameEntriesFromRaw(arena, catalog.text_map, av_keys, wp_keys, suit_keys, raw_buddies);
        catalog.avatars = built.avatars;
        catalog.weapons = built.weapons;
        catalog.discs = built.discs;
        catalog.buddies = built.buddies;
        return catalog;
    }

    // Fallback: parse ZON tables directly and clone only GUI catalog data into `catalog.arena`.
    var tmp = try Assets.loadZonTablesOnly(allocator, io, assets_dir);
    defer tmp.deinit();

    catalog.metadata = .{
        .client_version = try arena.dupe(u8, tmp.metadata.client_version),
        .data_revision = try arena.dupe(u8, tmp.metadata.data_revision),
    };
    const text_map = try arena.alloc(Assets.TextMapEntry, tmp.text_map.len);
    for (tmp.text_map, text_map) |item, *dst| {
        dst.* = .{
            .key = try arena.dupe(u8, item.key),
            .chs = try arena.dupeSentinel(u8, item.chs, 0),
            .en = try arena.dupeSentinel(u8, item.en, 0),
        };
    }
    catalog.text_map = text_map;

    const room_buffs = try arena.alloc(Assets.HadalRoomBuff, tmp.hadal_room_buffs.len);
    for (tmp.hadal_room_buffs, room_buffs) |item, *dst| {
        dst.* = .{
            .room_id = item.room_id,
            .buff_ids = try arena.dupe(u32, item.buff_ids),
        };
    }
    catalog.hadal_room_buffs = room_buffs;

    const hadal_buffs = try arena.alloc(Assets.HadalBuff, tmp.hadal_buffs.len);
    for (tmp.hadal_buffs, hadal_buffs) |item, *dst| {
        dst.* = .{
            .id = item.id,
            .title_key = try arena.dupe(u8, item.title_key),
        };
    }
    catalog.hadal_buffs = hadal_buffs;

    catalog.equipment_property_pools = try arena.dupe(Assets.EquipmentPropertyPool, tmp.equipment_property_pools);
    catalog.equipment_slot_rules = try arena.dupe(Assets.EquipmentSlotRule, tmp.equipment_slot_rules);

    const skill_names = try arena.alloc(Assets.AvatarSkillName, tmp.avatar_skill_names.len);
    for (tmp.avatar_skill_names, skill_names) |item, *dst| {
        dst.* = .{
            .skill_id = item.skill_id,
            .avatar_id = item.avatar_id,
            .skill_type = item.skill_type,
            .title_key = try arena.dupe(u8, item.title_key),
        };
    }
    catalog.avatar_skill_names = skill_names;

    const zone_layers = try arena.alloc(Assets.Layer, tmp.zone_layers.len);
    for (tmp.zone_layers, zone_layers) |item, *dst| {
        dst.* = .{
            .entrance_id = item.entrance_id,
            .zone_id = item.zone_id,
            .layer_id = item.layer_id,
            .layer_index = item.layer_index,
            .group_id = item.group_id,
            .sub_layer_index = item.sub_layer_index,
            .name = try arena.dupe(u8, item.name),
        };
    }
    catalog.zone_layers = zone_layers;

    const layer_infos = try arena.alloc(Assets.LayerInfo, tmp.layer_infos.len);
    for (tmp.layer_infos, layer_infos) |item, *dst| {
        dst.* = .{
            .layer_id = item.layer_id,
            .layer_room_ids = try arena.dupe(u32, item.layer_room_ids),
            .big_scene_id = item.big_scene_id,
            .floor_id = item.floor_id,
            .spawn_pos = item.spawn_pos,
        };
    }
    catalog.layer_infos = layer_infos;

    const av_keys = try allocator.alloc(RawKey, tmp.avatars.len);
    defer allocator.free(av_keys);
    for (tmp.avatars, av_keys) |item, *dst| dst.* = .{ .id = item.id, .name = item.name };

    const wp_keys = try allocator.alloc(RawKey, tmp.weapons.len);
    defer allocator.free(wp_keys);
    const weapon_specs = try arena.alloc(Assets.Weapon, tmp.weapons.len);
    for (tmp.weapons, wp_keys, weapon_specs) |item, *dst, *spec| {
        const name = try arena.dupe(u8, item.weapon_name);
        dst.* = .{ .id = item.item_id, .name = name };
        spec.* = .{
            .base_property = item.base_property,
            .rand_property = item.rand_property,
            .item_id = item.item_id,
            .avatar_id = item.avatar_id,
            .star_limit = item.star_limit,
            .refine_limit = item.refine_limit,
            .weapon_name = name,
        };
    }
    catalog.weapon_specs = weapon_specs;
    catalog.battle_avatars = try arena.dupe(Assets.BattleAvatar, tmp.battle_avatars);
    catalog.advances = try arena.dupe(Assets.Advance, tmp.advances);
    const passives = try arena.alloc(Assets.Passive, tmp.passives.len);
    for (tmp.passives, passives) |item, *dst| {
        dst.* = .{
            .skill_id = item.skill_id,
            .propertys = try arena.dupe(Assets.Stat, item.propertys),
        };
    }
    catalog.passives = passives;
    catalog.weapon_levels = try arena.dupe(Assets.WeaponLevel, tmp.weapon_levels);
    catalog.weapon_stars = try arena.dupe(Assets.WeaponStar, tmp.weapon_stars);
    catalog.disc_levels = try arena.dupe(Assets.DiscLevel, tmp.disc_levels);

    const suit_keys = try allocator.alloc(RawKey, tmp.suits.len);
    defer allocator.free(suit_keys);
    const suits = try arena.alloc(Assets.Suit, tmp.suits.len);
    for (tmp.suits, suit_keys, suits) |item, *dst, *suit| {
        const name = try arena.dupe(u8, item.name);
        dst.* = .{ .id = item.id, .name = name };
        suit.* = .{
            .id = item.id,
            .name = name,
            .primary_condition = item.primary_condition,
            .primary_suit_propertys = try arena.dupe(Assets.Stat, item.primary_suit_propertys),
        };
    }
    catalog.suits = suits;

    const built = try buildNameEntriesFromRaw(arena, catalog.text_map, av_keys, wp_keys, suit_keys, tmp.buddies);
    catalog.avatars = built.avatars;
    catalog.weapons = built.weapons;
    catalog.discs = built.discs;
    catalog.buddies = built.buddies;
    return catalog;
}
