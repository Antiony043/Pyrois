// SPDX-License-Identifier: AGPL-3.0-only

//! Runtime loader and indexed view over `world/ConfigFloor.bin` and `world/ConfigGroup.bin`.
// World binary schema and lookup adapted from Remielle gamesv/src/Assets/.
// Copyright (c) 2026 ReversedRooms. Modified 2026-11 by Antiony043 (Pyrois).
// See ../../vendor/remielle/LICENSE.

const builtin = @import("builtin");
const std = @import("std");
const Allocator = std.mem.Allocator;

comptime {
    std.debug.assert(builtin.target.cpu.arch.endian() == .little);
}

pub const max_floor_groups = 2048;

pub const Vec3 = extern struct {
    x: i32,
    y: i32,
    z: i32,

    comptime {
        std.debug.assert(@sizeOf(Vec3) == 12);
        std.debug.assert(std.meta.hasUniqueRepresentation(Vec3));
    }
};

pub const Position = extern struct {
    x: i32,
    y: i32,
    z: i32,
    euler_y: i32,

    comptime {
        std.debug.assert(@sizeOf(Position) == 16);
        std.debug.assert(std.meta.hasUniqueRepresentation(Position));
    }
};

pub const BattleRegionArea = extern struct {
    height_y: i32,
    origin: Vec3,

    comptime {
        std.debug.assert(@sizeOf(BattleRegionArea) == 16);
        std.debug.assert(std.meta.hasUniqueRepresentation(BattleRegionArea));
    }
};

const FloorHeader = extern struct {
    count: u32,
    ids_off: u32,
    meta_off: u32,
    gids_off: u32,
    str_off: u32,

    comptime {
        std.debug.assert(@sizeOf(FloorHeader) == 20);
        std.debug.assert(std.meta.hasUniqueRepresentation(FloorHeader));
    }
};

const FloorMeta = extern struct {
    scene_config_id: u32,
    gid_start: u32,
    gid_len: u32,
    md5_start: u32,
    md5_len: u32,

    comptime {
        std.debug.assert(@sizeOf(FloorMeta) == 20);
        std.debug.assert(std.meta.hasUniqueRepresentation(FloorMeta));
    }
};

const GroupHeader = extern struct {
    group_count: u32,
    gid_off: u32,
    gmeta_off: u32,
    region_off: u32,
    monster_count: u32,
    m_cid_off: u32,
    m_id_off: u32,
    m_pos_off: u32,
    gadget_count: u32,
    g_id_off: u32,
    g_cid_off: u32,
    g_pos_off: u32,
    g_type_off: u32,
    reserved: u32,

    comptime {
        std.debug.assert(@sizeOf(GroupHeader) == 56);
        std.debug.assert(std.meta.hasUniqueRepresentation(GroupHeader));
    }
};

const GroupMeta = extern struct {
    vo_group_type: u32,
    reserved: u32,
    g_start: u32,
    g_len: u32,
    m_start: u32,
    m_len: u32,
    r_start: u32,
    r_len: u32,

    comptime {
        std.debug.assert(@sizeOf(GroupMeta) == 32);
        std.debug.assert(std.meta.hasUniqueRepresentation(GroupMeta));
        std.debug.assert(@offsetOf(GroupMeta, "vo_group_type") == 0);
        std.debug.assert(@offsetOf(GroupMeta, "reserved") == 4);
        std.debug.assert(@offsetOf(GroupMeta, "g_start") == 8);
        std.debug.assert(@offsetOf(GroupMeta, "g_len") == 12);
        std.debug.assert(@offsetOf(GroupMeta, "m_start") == 16);
        std.debug.assert(@offsetOf(GroupMeta, "m_len") == 20);
        std.debug.assert(@offsetOf(GroupMeta, "r_start") == 24);
        std.debug.assert(@offsetOf(GroupMeta, "r_len") == 28);
    }
};

pub const GadgetType = enum(u8) {
    default = 0,
    portal = 1,
    view_point = 2,
    treasure = 3,
    collection = 4,
    _,
};

pub const Floor = struct {
    id: u32,
    scene_config_id: u32,
    group_ids: []const u32,
    md5: []const u8,
};

pub const Group = struct {
    id: u32,
    vo_group_type: u32,
    monster_config_ids: []const u32,
    monster_ids: []const i32,
    monster_positions: []const Position,
    gadget_ids: []const i32,
    gadget_config_ids: []const u32,
    gadget_positions: []const Position,
    gadget_types: []const GadgetType,
    battle_regions: []const BattleRegionArea,
};

const World = @This();

floors: []const Floor = &.{},
floor_index: std.AutoHashMapUnmanaged(u32, u32) = .empty,
group_ids: []const u32 = &.{},
group_metas: []const GroupMeta = &.{},
regions: []const BattleRegionArea = &.{},
m_cids: []const u32 = &.{},
m_ids: []const i32 = &.{},
m_pos: []const Position = &.{},
g_ids: []const i32 = &.{},
g_cids: []const u32 = &.{},
g_pos: []const Position = &.{},
g_types: []const GadgetType = &.{},
group_index: std.AutoHashMapUnmanaged(u32, u32) = .empty,

const max_world_bytes: usize = 64 * 1024 * 1024;

fn readAlignedExact(arena: Allocator, io: std.Io, directory: std.Io.Dir, sub_path: []const u8) ![]align(4) u8 {
    const file = try directory.openFile(io, sub_path, .{});
    defer file.close(io);
    const stat = try file.stat(io);
    if (stat.size > max_world_bytes) return error.StreamTooLong;
    const len: usize = @intCast(stat.size);
    const buf = try arena.alignedAlloc(u8, .@"4", len);
    var rbuf: [4096]u8 = undefined;
    var reader = file.reader(io, &rbuf);
    reader.interface.readSliceAll(buf) catch |err| switch (err) {
        error.EndOfStream => return error.InvalidWorldData,
        error.ReadFailed => return reader.err orelse error.ReadFailed,
    };
    return buf;
}

/// Loads `ConfigFloor.bin` and `ConfigGroup.bin` directly into exact-sized aligned
/// arena buffers and exposes zero-copy column views without AoS group materialization.
/// Validates alignment, spans, unique IDs, and floor group limits once at load.
pub fn load(gpa: Allocator, arena: Allocator, io: std.Io, directory: std.Io.Dir) !World {
    _ = gpa;
    const floor_bytes = try readAlignedExact(arena, io, directory, "world/ConfigFloor.bin");
    const group_bytes = try readAlignedExact(arena, io, directory, "world/ConfigGroup.bin");

    var world: World = .{};
    world.floors = try parseFloors(arena, floor_bytes, &world.floor_index);
    try parseGroups(arena, group_bytes, &world);

    for (world.floors) |floor| {
        if (floor.group_ids.len > max_floor_groups) return error.InvalidWorldData;
    }
    return world;
}

pub fn loadFloorsOnly(gpa: Allocator, arena: Allocator, io: std.Io, directory: std.Io.Dir) !World {
    _ = gpa;
    const floor_bytes = try readAlignedExact(arena, io, directory, "world/ConfigFloor.bin");

    var world: World = .{};
    world.floors = try parseFloors(arena, floor_bytes, &world.floor_index);
    for (world.floors) |floor| {
        if (floor.group_ids.len > max_floor_groups) return error.InvalidWorldData;
    }
    return world;
}

pub fn findFloor(world: *const World, floor_id: u32) ?*const Floor {
    const index = world.floor_index.get(floor_id) orelse return null;
    return &world.floors[index];
}

pub fn groupCount(world: *const World) usize {
    return world.group_ids.len;
}

pub fn groupAt(world: *const World, index: usize) Group {
    const meta = world.group_metas[index];
    return .{
        .id = world.group_ids[index],
        .vo_group_type = meta.vo_group_type,
        .monster_config_ids = world.m_cids[meta.m_start..][0..meta.m_len],
        .monster_ids = world.m_ids[meta.m_start..][0..meta.m_len],
        .monster_positions = world.m_pos[meta.m_start..][0..meta.m_len],
        .gadget_ids = world.g_ids[meta.g_start..][0..meta.g_len],
        .gadget_config_ids = world.g_cids[meta.g_start..][0..meta.g_len],
        .gadget_positions = world.g_pos[meta.g_start..][0..meta.g_len],
        .gadget_types = world.g_types[meta.g_start..][0..meta.g_len],
        .battle_regions = world.regions[meta.r_start..][0..meta.r_len],
    };
}

pub fn findGroup(world: *const World, group_id: u32) ?Group {
    const index = world.group_index.get(group_id) orelse return null;
    return world.groupAt(index);
}

fn sliceAs(comptime T: type, bytes: []align(4) const u8, offset: u32, count: usize) []const T {
    comptime std.debug.assert(@alignOf(T) <= 4);
    const ptr: [*]align(4) const u8 = @alignCast(bytes.ptr + offset);
    return @as([*]const T, @ptrCast(ptr))[0..count];
}

fn parseFloors(arena: Allocator, bytes: []align(4) const u8, index_map: *std.AutoHashMapUnmanaged(u32, u32)) ![]const Floor {
    if (bytes.len < @sizeOf(FloorHeader)) return error.InvalidWorldData;
    const hdr: *const FloorHeader = @ptrCast(bytes.ptr);
    const count = hdr.count;
    const ids_off = hdr.ids_off;
    const meta_off = hdr.meta_off;
    const gids_off = hdr.gids_off;
    const str_off = hdr.str_off;

    if (ids_off < @sizeOf(FloorHeader) or meta_off < @sizeOf(FloorHeader) or gids_off < @sizeOf(FloorHeader) or str_off < @sizeOf(FloorHeader))
        return error.InvalidWorldData;
    if ((ids_off | meta_off | gids_off) % 4 != 0) return error.InvalidWorldData;
    try checkSpan(bytes.len, ids_off, count, 4);
    try checkSpan(bytes.len, meta_off, count, @sizeOf(FloorMeta));
    if (gids_off > str_off or str_off > bytes.len or (str_off - gids_off) % 4 != 0) return error.InvalidWorldData;

    const total_gids: usize = (str_off - gids_off) / 4;
    const ids = sliceAs(u32, bytes, ids_off, count);
    const metas = sliceAs(FloorMeta, bytes, meta_off, count);
    const all_gids = sliceAs(u32, bytes, gids_off, total_gids);
    const str_slice = bytes[str_off..];

    const floors = try arena.alloc(Floor, count);
    try index_map.ensureTotalCapacity(arena, count);

    for (floors, ids, metas, 0..) |*floor, id, meta, i| {
        if (@as(u64, meta.gid_start) + meta.gid_len > total_gids) return error.InvalidWorldData;
        if (@as(u64, meta.md5_start) + meta.md5_len > str_slice.len) return error.InvalidWorldData;

        const slot = index_map.getOrPutAssumeCapacity(id);
        if (slot.found_existing) return error.DuplicateTemplateId;
        slot.value_ptr.* = @intCast(i);

        floor.* = .{
            .id = id,
            .scene_config_id = meta.scene_config_id,
            .group_ids = all_gids[meta.gid_start..][0..meta.gid_len],
            .md5 = str_slice[meta.md5_start..][0..meta.md5_len],
        };
    }
    return floors;
}

fn parseGroups(arena: Allocator, bytes: []align(4) const u8, world: *World) !void {
    if (bytes.len < @sizeOf(GroupHeader)) return error.InvalidWorldData;
    const hdr: *const GroupHeader = @ptrCast(bytes.ptr);
    const group_count = hdr.group_count;
    const monster_count = hdr.monster_count;
    const gadget_count = hdr.gadget_count;

    for ([_]u32{ hdr.gid_off, hdr.gmeta_off, hdr.region_off, hdr.m_cid_off, hdr.m_id_off, hdr.m_pos_off, hdr.g_id_off, hdr.g_cid_off, hdr.g_pos_off }) |off| {
        if (off < @sizeOf(GroupHeader) or off % 4 != 0) return error.InvalidWorldData;
    }
    if (hdr.g_type_off < @sizeOf(GroupHeader)) return error.InvalidWorldData;

    try checkSpan(bytes.len, hdr.gid_off, group_count, 4);
    try checkSpan(bytes.len, hdr.gmeta_off, group_count, @sizeOf(GroupMeta));
    try checkSpan(bytes.len, hdr.m_cid_off, monster_count, 4);
    try checkSpan(bytes.len, hdr.m_id_off, monster_count, 4);
    try checkSpan(bytes.len, hdr.m_pos_off, monster_count, @sizeOf(Position));
    try checkSpan(bytes.len, hdr.g_id_off, gadget_count, 4);
    try checkSpan(bytes.len, hdr.g_cid_off, gadget_count, 4);
    try checkSpan(bytes.len, hdr.g_pos_off, gadget_count, @sizeOf(Position));
    try checkSpan(bytes.len, hdr.g_type_off, gadget_count, 1);
    if (hdr.region_off > hdr.m_cid_off or (hdr.m_cid_off - hdr.region_off) % @sizeOf(BattleRegionArea) != 0)
        return error.InvalidWorldData;
    const region_count: usize = (hdr.m_cid_off - hdr.region_off) / @sizeOf(BattleRegionArea);

    const group_ids = sliceAs(u32, bytes, hdr.gid_off, group_count);
    const group_metas = sliceAs(GroupMeta, bytes, hdr.gmeta_off, group_count);
    try world.group_index.ensureTotalCapacity(arena, group_count);

    for (group_ids, group_metas, 0..) |id, meta, i| {
        if (@as(u64, meta.g_start) + meta.g_len > gadget_count) return error.InvalidWorldData;
        if (@as(u64, meta.m_start) + meta.m_len > monster_count) return error.InvalidWorldData;
        if (@as(u64, meta.r_start) + meta.r_len > region_count) return error.InvalidWorldData;

        const slot = world.group_index.getOrPutAssumeCapacity(id);
        if (slot.found_existing) return error.DuplicateTemplateId;
        slot.value_ptr.* = @intCast(i);
    }

    world.group_ids = group_ids;
    world.group_metas = group_metas;
    world.regions = sliceAs(BattleRegionArea, bytes, hdr.region_off, region_count);
    world.m_cids = sliceAs(u32, bytes, hdr.m_cid_off, monster_count);
    world.m_ids = sliceAs(i32, bytes, hdr.m_id_off, monster_count);
    world.m_pos = sliceAs(Position, bytes, hdr.m_pos_off, monster_count);
    world.g_ids = sliceAs(i32, bytes, hdr.g_id_off, gadget_count);
    world.g_cids = sliceAs(u32, bytes, hdr.g_cid_off, gadget_count);
    world.g_pos = sliceAs(Position, bytes, hdr.g_pos_off, gadget_count);
    world.g_types = @ptrCast(bytes[hdr.g_type_off..][0..gadget_count]);
}

fn checkSpan(total: usize, start: u32, count: u32, stride: usize) !void {
    const end = @as(u64, start) + @as(u64, count) * stride;
    if (start > total or end > total) return error.InvalidWorldData;
}

test "world loader indexes all floors, groups, and portals in ConfigFloor and ConfigGroup" {
    const io = std.testing.io;
    var dir = try std.Io.Dir.cwd().openDir(io, "assets/cnbeta350", .{});
    defer dir.close(io);
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const world = try World.load(std.testing.allocator, arena.allocator(), io, dir);
    try std.testing.expectEqual(251, world.floors.len);
    try std.testing.expectEqual(6583, world.groupCount());
    const first_floor = world.findFloor(world.floors[0].id).?;
    try std.testing.expect(first_floor.scene_config_id != 0);
    var portal_count: usize = 0;
    for (0..world.groupCount()) |idx| {
        const g = world.groupAt(idx);
        for (g.gadget_types) |gt| if (gt == .portal) {
            portal_count += 1;
        };
    }
    try std.testing.expect(portal_count > 0);

    const floors_only = try World.loadFloorsOnly(std.testing.allocator, arena.allocator(), io, dir);
    try std.testing.expectEqual(251, floors_only.floors.len);
    try std.testing.expectEqual(@as(usize, 0), floors_only.groupCount());
}

test "parseFloors and parseGroups reject offsets inside headers and non-4-byte group ID spans" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var floor_index: std.AutoHashMapUnmanaged(u32, u32) = .empty;

    // Non-multiple-of-4 gids span (str_off - gids_off = 3).
    var bad_span: [28]u8 align(4) = @splat(0);
    std.mem.writeInt(u32, bad_span[0..4], 0, .little);
    std.mem.writeInt(u32, bad_span[4..8], 20, .little);
    std.mem.writeInt(u32, bad_span[8..12], 20, .little);
    std.mem.writeInt(u32, bad_span[12..16], 20, .little);
    std.mem.writeInt(u32, bad_span[16..20], 23, .little);
    try std.testing.expectError(error.InvalidWorldData, parseFloors(arena.allocator(), &bad_span, &floor_index));

    // Offset overlapping FloorHeader (< 20).
    var bad_off: [24]u8 align(4) = @splat(0);
    std.mem.writeInt(u32, bad_off[4..8], 16, .little);
    std.mem.writeInt(u32, bad_off[8..12], 20, .little);
    std.mem.writeInt(u32, bad_off[12..16], 20, .little);
    std.mem.writeInt(u32, bad_off[16..20], 20, .little);
    try std.testing.expectError(error.InvalidWorldData, parseFloors(arena.allocator(), &bad_off, &floor_index));

    // GroupHeader with offset overlapping header (< 56).
    var bad_world: World = .{};
    var bad_group: [56]u8 align(4) = @splat(0);
    std.mem.writeInt(u32, bad_group[4..8], 52, .little);
    try std.testing.expectError(error.InvalidWorldData, parseGroups(arena.allocator(), &bad_group, &bad_world));
}
