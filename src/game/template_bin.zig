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
pub const format_version: u32 = 2;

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
    audio_off: u32,
    audio_len: u32,

    comptime {
        std.debug.assert(std.meta.hasUniqueRepresentation(RawAvatar));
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
    primary_condition: u32,
    stats_start: u32,
    stats_len: u32,

    comptime {
        std.debug.assert(std.meta.hasUniqueRepresentation(RawSuit));
    }
};

const RawLayerInfo = extern struct {
    layer_id: u32,
    rooms_start: u32,
    rooms_len: u32,

    comptime {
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

/// Encodes all 37 sorted template tables from `assets` into an aligned, CRC-32 checked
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
        const s = try strings.intern(allocator, item.audio_event_replace_param);
        dst.* = .{ .id = item.id, .camp = item.camp, .audio_off = s.off, .audio_len = s.len };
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
        const start: u32 = @intCast(stats.items.len);
        try stats.appendSlice(allocator, item.primary_suit_propertys);
        dst.* = .{ .id = item.id, .primary_condition = item.primary_condition, .stats_start = start, .stats_len = @intCast(item.primary_suit_propertys.len) };
    }

    const raw_layers = try allocator.alloc(RawLayerInfo, assets.layer_infos.len);
    defer allocator.free(raw_layers);
    for (assets.layer_infos, raw_layers) |item, *dst| {
        const start: u32 = @intCast(u32s.items.len);
        try u32s.appendSlice(allocator, item.layer_room_ids);
        dst.* = .{ .layer_id = item.layer_id, .rooms_start = start, .rooms_len = @intCast(item.layer_room_ids.len) };
    }

    const raw_area_groups = try allocator.alloc(RawAreaGroup, assets.area_groups.len);
    defer allocator.free(raw_area_groups);
    for (assets.area_groups, raw_area_groups) |item, *dst| {
        dst.* = .{ .area_group_id = item.area_group_id, .is_map_visible = @intFromBool(item.is_map_visible) };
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

    // Emit all 37 table sections (4-byte aligned).
    header.tables[@backingInt(TableId.avatars)] = try appendSection(RawAvatar, allocator, &out, raw_avatars);
    header.tables[@backingInt(TableId.buddies)] = try appendSection(Assets.Id, allocator, &out, assets.buddies);
    header.tables[@backingInt(TableId.weapons)] = try appendSection(Assets.Weapon, allocator, &out, assets.weapons);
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
    header.tables[@backingInt(TableId.zone_layers)] = try appendSection(Assets.Layer, allocator, &out, assets.zone_layers);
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

/// Validates `templates.bin` and populates all 37 template tables (zero-copy for all 31 POD tables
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
            .primary_condition = raw.primary_condition,
            .primary_suit_propertys = try subSlice(Assets.Stat, v.stats, raw.stats_start, raw.stats_len),
        };
    }
    assets.suits = suits;

    assets.zone_layers = try tableSlice(Assets.Layer, bytes, v.header, .zone_layers);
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
        };
    }
    assets.layer_infos = layer_infos;

    assets.default_npcs = try tableSlice(Assets.DefaultNpc, bytes, v.header, .default_npcs);
}

fn decodeSaveSubset(arena: Allocator, bytes: []align(4) const u8, v: Validated, assets: *Assets) !void {
    assets.metadata = v.metadata;
    const raw_avatars = try tableSlice(RawAvatar, bytes, v.header, .avatars);
    const avatars = try arena.alloc(Assets.Avatar, raw_avatars.len);
    for (raw_avatars, avatars) |raw, *dst| {
        dst.* = .{
            .id = raw.id,
            .camp = raw.camp,
            .audio_event_replace_param = try stringAt(v.strings, raw.audio_off, raw.audio_len),
        };
    }
    assets.avatars = avatars;

    assets.buddies = try tableSlice(Assets.Id, bytes, v.header, .buddies);
    assets.weapons = try tableSlice(Assets.Weapon, bytes, v.header, .weapons);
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
    return pool[off..@intCast(end)];
}
