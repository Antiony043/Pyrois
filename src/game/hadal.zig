// SPDX-License-Identifier: AGPL-3.0-only
// Fixed Remielle 749186529dacfdc543cec6af3485802cf9229852:
// gamesv/src/logic/{Calendar,Changes}.zig, control/calendar.zig,
// messaging/packers.zig and messaging/notifiers/player_sync.zig.
// Copyright (c) 2026 ReversedRooms. See ../../vendor/remielle/LICENSE.
// Modified 2026-11 by Antiony043 (Pyrois).
const std = @import("std");
const Assets = @import("assets.zig");
const pb = @import("protocol").pb.main;

const Entrance = struct { id: u32, zone: u32, kind: pb.EntranceType = .SCHEDULED };
const AssaultNode = struct { entrance: Entrance, name: [:0]const u8 };
pub const assault_nodes = [_]AssaultNode{
    .{ .entrance = .{ .id = 9, .zone = 6905411 }, .name = "危局试炼 1" },
    .{ .entrance = .{ .id = 10, .zone = 6905511 }, .name = "危局试炼 2" },
    .{ .entrance = .{ .id = 11, .zone = 6905611 }, .name = "危局试炼 3" },
    .{ .entrance = .{ .id = 16, .zone = 690502 }, .name = "危局绝境 1" },
    .{ .entrance = .{ .id = 17, .zone = 6905421 }, .name = "危局绝境 2" },
    .{ .entrance = .{ .id = 18, .zone = 6905521 }, .name = "危局绝境 3" },
    .{ .entrance = .{ .id = 19, .zone = 6905621 }, .name = "危局绝境 4" },
};

fn assaultNodeIndex(entrance_id: u32) ?usize {
    for (assault_nodes, 0..) |node, i| if (node.entrance.id == entrance_id) return i;
    return null;
}

pub const defaults = [_]Entrance{
    .{ .id = 901, .zone = 890011 }, // Training via the Hadal menu
    .{ .id = 1, .zone = 620661 },
    .{ .id = 2, .zone = 61001, .kind = .CONSTANT },
    .{ .id = 3, .zone = 61002, .kind = .CONSTANT },
    .{ .id = 4, .zone = 61003 },
    assault_nodes[0].entrance,
    assault_nodes[1].entrance,
    assault_nodes[2].entrance,
    .{ .id = 13, .zone = 620671 },
    .{ .id = 14, .zone = 620681 },
    assault_nodes[3].entrance,
    assault_nodes[4].entrance,
    assault_nodes[5].entrance,
    assault_nodes[6].entrance,
};

pub const Change = struct { entrance_id: u32, zone_id: u32 };

pub const Calendar = struct {
    zones: [assault_nodes.len]u32 = blk: {
        var defaults_zones: [assault_nodes.len]u32 = undefined;
        for (assault_nodes, 0..) |node, i| defaults_zones[i] = node.entrance.zone;
        break :blk defaults_zones;
    },

    const CalendarHeader = extern struct {
        magic: [8]u8,
        zones: [assault_nodes.len]u32,

        comptime {
            std.debug.assert(@sizeOf(@This()) == 8 + assault_nodes.len * @sizeOf(u32));
            std.debug.assert(std.meta.hasUniqueRepresentation(@This()));
        }
    };

    pub const header = "PYROISC3";
    const file_size = @sizeOf(CalendarHeader);
    const legacy_size = header.len + defaults.len * @sizeOf(u32);
    pub const filename = "calendar.pyrois";

    pub fn updated(self: Calendar, assets: *const Assets, changes: []const Change) !Calendar {
        var next = self;
        for (changes) |change| {
            const index = assaultNodeIndex(change.entrance_id) orelse return error.NotAssaultEntrance;
            if (!isRotation(assets, change.entrance_id, change.zone_id)) return error.ZoneEntranceMismatch;
            next.zones[index] = change.zone_id;
        }
        return next;
    }

    pub fn load(io: std.Io, dir: std.Io.Dir, allocator: std.mem.Allocator, assets: *const Assets) !Calendar {
        const bytes = dir.readFileAlloc(io, filename, allocator, .limited(legacy_size + 1)) catch |err| switch (err) {
            error.FileNotFound => return .{},
            error.StreamTooLong => return error.InvalidCalendarFile,
            else => return err,
        };
        defer allocator.free(bytes);
        var calendar: Calendar = .{};
        if (bytes.len == legacy_size and std.mem.startsWith(u8, bytes, "PYROISC1")) {
            // C1 allowed cross-entrance values. Preserve only supported matches.
            for (defaults, 0..) |entry, i| {
                const zone = std.mem.readInt(u32, bytes[header.len + i * 4 ..][0..4], .little);
                try validateZone(assets, zone);
                if (assaultNodeIndex(entry.id)) |slot| {
                    if (isRotation(assets, entry.id, zone)) calendar.zones[slot] = zone;
                }
            }
            return calendar;
        }
        if (bytes.len == 16 and std.mem.startsWith(u8, bytes, "PYROISC2")) {
            // C2 stored only the two removed Shiyu overrides. Check its old
            // domain before discarding it; loading never overwrites the file.
            for (0..2) |i| {
                const zone = std.mem.readInt(u32, bytes[8 + i * 4 ..][0..4], .little);
                if (zone / 1000 != 62 and zone / 10000 != 62) return error.InvalidCalendarFile;
                for (assets.zone_layers) |layer| {
                    if (layer.zone_id == zone and (layer.entrance_id == 1 or layer.entrance_id == 13 or layer.entrance_id == 14)) break;
                } else return error.InvalidCalendarFile;
            }
            return calendar;
        }
        if (bytes.len != file_size or !std.mem.startsWith(u8, bytes, header)) return error.InvalidCalendarFile;
        var changes: [assault_nodes.len]Change = undefined;
        for (assault_nodes, &changes, 0..) |node, *change, i| {
            change.* = .{ .entrance_id = node.entrance.id, .zone_id = std.mem.readInt(u32, bytes[header.len + i * 4 ..][0..4], .little) };
        }
        return calendar.updated(assets, &changes);
    }

    pub fn save(self: *const Calendar, io: std.Io, dir: std.Io.Dir) !void {
        var bytes: [file_size]u8 = undefined;
        @memcpy(bytes[0..header.len], header);
        for (self.zones, 0..) |zone, i| std.mem.writeInt(u32, bytes[header.len + i * 4 ..][0..4], zone, .little);
        var atomic = try dir.createFileAtomic(io, filename, .{ .replace = true });
        defer atomic.deinit(io);
        try atomic.file.writePositionalAll(io, &bytes, 0);
        try atomic.replace(io);
    }

    pub fn schedule(self: *const Calendar, a: std.mem.Allocator, assets: *const Assets, unix_ms: i64) !pb.GetHadalZoneDataScRsp {
        var response: pb.GetHadalZoneDataScRsp = .{};
        for (defaults) |entrance| {
            try response.hadal_entrance_list.append(a, .{
                .entrance_id = entrance.id,
                .entrance_type = entrance.kind,
                .state = @fromBackingInt(@as(i32, 3)),
                .cur_zone_record = try zoneRecord(a, assets, unix_ms, entrance.kind, self.zoneFor(entrance)),
            });
        }
        return response;
    }

    pub fn notify(self: *const Calendar, a: std.mem.Allocator, assets: *const Assets, unix_ms: i64) !pb.PlayerSyncScNotify {
        var sync: pb.HadalZoneSync = .{};
        for (defaults) |entrance| {
            try sync.sync_entrance_list.append(a, .{
                .entrance_id = entrance.id,
                .state = @fromBackingInt(@as(i32, 3)),
                .cur_zone_record_sync = try zoneRecord(a, assets, unix_ms, entrance.kind, self.zoneFor(entrance)),
            });
        }
        return .{ .hadal_zone = sync };
    }

    fn zoneFor(self: *const Calendar, entrance: Entrance) u32 {
        return if (assaultNodeIndex(entrance.id)) |slot| self.zones[slot] else entrance.zone;
    }
};

pub fn entranceGroup(entrance_id: u32) ?u32 {
    return switch (entrance_id) {
        9, 10, 11 => 1001,
        16, 17, 18, 19 => 1002,
        else => null,
    };
}

fn isRotation(assets: *const Assets, entrance_id: u32, zone_id: u32) bool {
    const group_id = entranceGroup(entrance_id) orelse return false;
    for (assets.rotations) |rotation| {
        if (rotation.group_id == group_id and rotation.zone_id == zone_id) return true;
    }
    return false;
}

fn validateZone(assets: *const Assets, zone_id: u32) !void {
    if (assets.zoneLayersForZone(zone_id).len == 0) return error.UnknownZone;
}

fn zoneRecord(a: std.mem.Allocator, assets: *const Assets, unix_ms: i64, kind: pb.EntranceType, zone_id: u32) !pb.ZoneRecord {
    var zone: pb.ZoneRecord = .{ .zone_id = zone_id };
    if (kind == .SCHEDULED) {
        const seconds = @divFloor(unix_ms, 1000);
        zone.begin_timestamp = seconds - std.time.s_per_day;
        zone.end_timestamp = seconds + 14 * std.time.s_per_day;
    }
    const layers = assets.zoneLayersForZone(zone_id);
    try zone.layer_record_list.ensureTotalCapacity(a, layers.len);
    for (layers) |layer| {
        zone.layer_record_list.appendAssumeCapacity(.{ .layer_index = layer.layer_index, .status = @fromBackingInt(@as(i32, 4)) });
    }
    return zone;
}

pub const Stage = struct {
    id: u32,
    layer_id: u32,
    quest_id: u32,
    local_play_type: u32,
    play_type_id: u32,
    enemy_scale: u32,
};

pub fn stage(assets: *const Assets, zone: u32, layer: u32, sub_layer: u32) !Stage {
    const zone_info = assets.findZoneInfo(zone, layer, sub_layer) orelse return error.UnknownLayer;
    const scene_id: u64 = if (zone_info.entrance_id == 901)
        6900404
    else if (sub_layer != 0)
        6201050 +| @as(u64, sub_layer)
    else switch (zone_info.group_id) {
        101 => 6100100 +| @as(u64, layer),
        102, 202 => 6100200 +| @as(u64, layer),
        201, 301 => 6200100 +| @as(u64, layer),
        1001, 1002 => 6900100 +| @as(u64, layer),
        else => return error.UnsupportedZone,
    };
    const sid = std.math.cast(u32, scene_id) orelse return error.UnknownLayer;
    const event = assets.findBattleEvent(sid) orelse return error.UnknownScene;
    const mapping = assets.findPlayTypeByLocal(event.local_play_type) orelse return error.InvalidSceneType;
    const quest = assets.findZoneQuest(sid) orelse return error.UnknownQuest;
    return .{
        .id = sid,
        .layer_id = zone_info.layer_id,
        .quest_id = quest.quest_id,
        .local_play_type = event.local_play_type,
        .play_type_id = mapping.id,
        .enemy_scale = switch (event.local_play_type) {
            224 => 33,
            303 => 61,
            else => mapping.id,
        },
    };
}

test "entrance groups map the Deadly Assault trial and desperation entrances" {
    try std.testing.expectEqual(@as(?u32, 1001), entranceGroup(9));
    try std.testing.expectEqual(@as(?u32, 1001), entranceGroup(10));
    try std.testing.expectEqual(@as(?u32, 1001), entranceGroup(11));
    try std.testing.expectEqual(@as(?u32, 1002), entranceGroup(16));
    try std.testing.expectEqual(@as(?u32, 1002), entranceGroup(17));
    try std.testing.expectEqual(@as(?u32, 1002), entranceGroup(18));
    try std.testing.expectEqual(@as(?u32, 1002), entranceGroup(19));
    try std.testing.expectEqual(@as(?u32, null), entranceGroup(1));
    try std.testing.expectEqual(@as(?u32, null), entranceGroup(13));
}

test "same-group entrances share rotations while cross-group zones stay rejected" {
    var directory = try std.Io.Dir.cwd().openDir(std.testing.io, "assets/cnbeta350", .{});
    defer directory.close(std.testing.io);
    var assets = try Assets.load(std.testing.allocator, std.testing.io, directory);
    defer assets.deinit();
    const calendar: Calendar = .{};

    // 危局绝境 1-4 may each take any desperation rotation.
    for ([_]u32{ 16, 17, 18, 19 }) |entrance_id| {
        for ([_]u32{ 690432, 6905421, 6905521, 6905621 }) |zone_id| {
            const next = try calendar.updated(&assets, &.{.{ .entrance_id = entrance_id, .zone_id = zone_id }});
            try std.testing.expectEqual(zone_id, next.zones[assaultNodeIndex(entrance_id).?]);
        }
    }
    // 危局试炼 1-3 may each take any trial rotation.
    for ([_]u32{ 9, 10, 11 }) |entrance_id| {
        for ([_]u32{ 690431, 6905411 }) |zone_id| {
            const next = try calendar.updated(&assets, &.{.{ .entrance_id = entrance_id, .zone_id = zone_id }});
            try std.testing.expectEqual(zone_id, next.zones[assaultNodeIndex(entrance_id).?]);
        }
    }
    // Cross-group submissions stay rejected.
    try std.testing.expectError(error.ZoneEntranceMismatch, calendar.updated(&assets, &.{.{ .entrance_id = 17, .zone_id = 690431 }}));
    try std.testing.expectError(error.ZoneEntranceMismatch, calendar.updated(&assets, &.{.{ .entrance_id = 9, .zone_id = 6905421 }}));
}
