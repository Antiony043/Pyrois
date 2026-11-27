// SPDX-License-Identifier: AGPL-3.0-only

//! Runtime loader and indexed view over `world/ConfigFloor.bin` and `world/ConfigGroup.bin`.
// World binary schema and lookup adapted from Remielle gamesv/src/Assets/.
// Copyright (c) 2026 ReversedRooms. Modified 2026-11 by Antiony043 (Pyrois).
// See ../../vendor/remielle/LICENSE.

const std = @import("std");
const Allocator = std.mem.Allocator;

pub const max_floor_groups = 2048;

pub const Vec3 = struct { x: i32, y: i32, z: i32 };
pub const Position = struct { x: i32, y: i32, z: i32, euler_y: i32 };
pub const BattleRegionArea = struct { height_y: i32, origin: Vec3 };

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
    group_usage: u32,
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
groups: []const Group = &.{},
floor_index: std.AutoHashMapUnmanaged(u32, usize) = .empty,
group_index: std.AutoHashMapUnmanaged(u32, usize) = .empty,

const max_world_bytes: usize = 64 * 1024 * 1024;

/// Allocates loaded slices and index tables onto `arena`. Validates file spans
/// and floor group counts once at loading; unresolved group IDs in upstream
/// floor data are skipped cleanly by consumers.
pub fn load(arena: Allocator, io: std.Io, directory: std.Io.Dir) !World {
    const floor_bytes = try directory.readFileAlloc(io, "world/ConfigFloor.bin", arena, .limited(max_world_bytes));
    const group_bytes = try directory.readFileAlloc(io, "world/ConfigGroup.bin", arena, .limited(max_world_bytes));

    var world: World = .{};
    world.floors = try parseFloors(arena, floor_bytes, &world.floor_index);
    world.groups = try parseGroups(arena, group_bytes, &world.group_index);

    for (world.floors) |floor| {
        if (floor.group_ids.len > max_floor_groups) return error.InvalidWorldData;
    }
    return world;
}

pub fn findFloor(world: *const World, floor_id: u32) ?*const Floor {
    const index = world.floor_index.get(floor_id) orelse return null;
    return &world.floors[index];
}

pub fn findGroup(world: *const World, group_id: u32) ?*const Group {
    const index = world.group_index.get(group_id) orelse return null;
    return &world.groups[index];
}

fn parseFloors(arena: Allocator, bytes: []const u8, index_map: *std.AutoHashMapUnmanaged(u32, usize)) ![]const Floor {
    if (bytes.len < 20) return error.InvalidWorldData;
    const count = readU32(bytes, 0);
    const ids_off = readU32(bytes, 4);
    const meta_off = readU32(bytes, 8);
    const gids_off = readU32(bytes, 12);
    const str_off = readU32(bytes, 16);

    try checkSpan(bytes.len, ids_off, count, 4);
    try checkSpan(bytes.len, meta_off, count, 20);
    if (gids_off > str_off or str_off > bytes.len) return error.InvalidWorldData;

    const total_gids = (str_off - gids_off) / 4;
    const floors = try arena.alloc(Floor, count);
    try index_map.ensureTotalCapacity(arena, count);

    for (floors, 0..) |*floor, i| {
        const id = readU32(bytes, ids_off + i * 4);
        const m_base = meta_off + i * 20;
        const scene_config_id = readU32(bytes, m_base);
        const gid_start = readU32(bytes, m_base + 4);
        const gid_len = readU32(bytes, m_base + 8);
        const md5_start = readU32(bytes, m_base + 12);
        const md5_len = readU32(bytes, m_base + 16);

        if (@as(u64, gid_start) + gid_len > total_gids) return error.InvalidWorldData;
        const str_slice = bytes[str_off..];
        if (@as(u64, md5_start) + md5_len > str_slice.len) return error.InvalidWorldData;

        const group_ids = try arena.alloc(u32, gid_len);
        for (group_ids, 0..) |*dst, j| {
            dst.* = readU32(bytes, gids_off + (gid_start + j) * 4);
        }

        const slot = index_map.getOrPutAssumeCapacity(id);
        if (slot.found_existing) return error.DuplicateTemplateId;
        slot.value_ptr.* = i;

        floor.* = .{
            .id = id,
            .scene_config_id = scene_config_id,
            .group_ids = group_ids,
            .md5 = str_slice[md5_start..][0..md5_len],
        };
    }
    return floors;
}

fn parseGroups(arena: Allocator, bytes: []const u8, index_map: *std.AutoHashMapUnmanaged(u32, usize)) ![]const Group {
    if (bytes.len < 56) return error.InvalidWorldData;
    const group_count = readU32(bytes, 0);
    const gid_off = readU32(bytes, 4);
    const gmeta_off = readU32(bytes, 8);
    const region_off = readU32(bytes, 12);
    const monster_count = readU32(bytes, 16);
    const m_cid_off = readU32(bytes, 20);
    const m_id_off = readU32(bytes, 24);
    const m_pos_off = readU32(bytes, 28);
    const gadget_count = readU32(bytes, 32);
    const g_id_off = readU32(bytes, 36);
    const g_cid_off = readU32(bytes, 40);
    const g_pos_off = readU32(bytes, 44);
    const g_type_off = readU32(bytes, 48);

    try checkSpan(bytes.len, gid_off, group_count, 4);
    try checkSpan(bytes.len, gmeta_off, group_count, 32);
    try checkSpan(bytes.len, m_cid_off, monster_count, 4);
    try checkSpan(bytes.len, m_id_off, monster_count, 4);
    try checkSpan(bytes.len, m_pos_off, monster_count, 16);
    try checkSpan(bytes.len, g_id_off, gadget_count, 4);
    try checkSpan(bytes.len, g_cid_off, gadget_count, 4);
    try checkSpan(bytes.len, g_pos_off, gadget_count, 16);
    try checkSpan(bytes.len, g_type_off, gadget_count, 1);
    if (region_off > m_cid_off or (m_cid_off - region_off) % 16 != 0) return error.InvalidWorldData;
    const region_count = (m_cid_off - region_off) / 16;

    const groups = try arena.alloc(Group, group_count);
    try index_map.ensureTotalCapacity(arena, group_count);

    for (groups, 0..) |*group, i| {
        const id = readU32(bytes, gid_off + i * 4);
        const m_base = gmeta_off + i * 32;
        const vo_group_type = readU32(bytes, m_base);
        const group_usage = readU32(bytes, m_base + 4);
        const g_start = readU32(bytes, m_base + 8);
        const g_len = readU32(bytes, m_base + 12);
        const m_start = readU32(bytes, m_base + 16);
        const m_len = readU32(bytes, m_base + 20);
        const r_start = readU32(bytes, m_base + 24);
        const r_len = readU32(bytes, m_base + 28);

        if (@as(u64, g_start) + g_len > gadget_count) return error.InvalidWorldData;
        if (@as(u64, m_start) + m_len > monster_count) return error.InvalidWorldData;
        if (@as(u64, r_start) + r_len > region_count) return error.InvalidWorldData;

        const m_cids = try arena.alloc(u32, m_len);
        const m_ids = try arena.alloc(i32, m_len);
        const m_pos = try arena.alloc(Position, m_len);
        for (0..m_len) |j| {
            m_cids[j] = readU32(bytes, m_cid_off + (m_start + j) * 4);
            m_ids[j] = readI32(bytes, m_id_off + (m_start + j) * 4);
            m_pos[j] = readPos(bytes, m_pos_off + (m_start + j) * 16);
        }

        const g_ids = try arena.alloc(i32, g_len);
        const g_cids = try arena.alloc(u32, g_len);
        const g_pos = try arena.alloc(Position, g_len);
        const g_types = try arena.alloc(GadgetType, g_len);
        for (0..g_len) |j| {
            g_ids[j] = readI32(bytes, g_id_off + (g_start + j) * 4);
            g_cids[j] = readU32(bytes, g_cid_off + (g_start + j) * 4);
            g_pos[j] = readPos(bytes, g_pos_off + (g_start + j) * 16);
            g_types[j] = @fromBackingInt(@intCast(bytes[g_type_off + g_start + j]));
        }

        const regions = try arena.alloc(BattleRegionArea, r_len);
        for (regions, 0..) |*reg, j| {
            const off = region_off + (r_start + j) * 16;
            reg.* = .{
                .height_y = readI32(bytes, off),
                .origin = .{
                    .x = readI32(bytes, off + 4),
                    .y = readI32(bytes, off + 8),
                    .z = readI32(bytes, off + 12),
                },
            };
        }

        const slot = index_map.getOrPutAssumeCapacity(id);
        if (slot.found_existing) return error.DuplicateTemplateId;
        slot.value_ptr.* = i;

        group.* = .{
            .id = id,
            .vo_group_type = vo_group_type,
            .group_usage = group_usage,
            .monster_config_ids = m_cids,
            .monster_ids = m_ids,
            .monster_positions = m_pos,
            .gadget_ids = g_ids,
            .gadget_config_ids = g_cids,
            .gadget_positions = g_pos,
            .gadget_types = g_types,
            .battle_regions = regions,
        };
    }
    return groups;
}

fn checkSpan(total: usize, start: u32, count: u32, stride: usize) !void {
    const end = @as(u64, start) + @as(u64, count) * stride;
    if (start > total or end > total) return error.InvalidWorldData;
}

fn readU32(bytes: []const u8, offset: usize) u32 {
    return std.mem.readInt(u32, bytes[offset..][0..4], .little);
}

fn readI32(bytes: []const u8, offset: usize) i32 {
    return std.mem.readInt(i32, bytes[offset..][0..4], .little);
}

fn readPos(bytes: []const u8, offset: usize) Position {
    return .{
        .x = readI32(bytes, offset),
        .y = readI32(bytes, offset + 4),
        .z = readI32(bytes, offset + 8),
        .euler_y = readI32(bytes, offset + 12),
    };
}

test "world loader indexes all floors, groups, and portals in ConfigFloor and ConfigGroup" {
    const io = std.testing.io;
    var dir = try std.Io.Dir.cwd().openDir(io, "assets/cnbeta345", .{});
    defer dir.close(io);
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();

    const world = try World.load(arena.allocator(), io, dir);
    try std.testing.expectEqual(222, world.floors.len);
    try std.testing.expectEqual(6316, world.groups.len);
    const first_floor = world.findFloor(world.floors[0].id).?;
    try std.testing.expect(first_floor.scene_config_id != 0);
    var portal_count: usize = 0;
    for (world.groups) |g| for (g.gadget_types) |gt| if (gt == .portal) {
        portal_count += 1;
    };
    try std.testing.expect(portal_count > 0);
}
