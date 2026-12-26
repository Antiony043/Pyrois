// SPDX-License-Identifier: AGPL-3.0-only
// Fixed Remielle 749186529dacfdc543cec6af3485802cf9229852:
// gamesv/src/logic/{Calendar,Changes}.zig, control/calendar.zig,
// messaging/packers.zig and messaging/notifiers/player_sync.zig.
// Copyright (c) 2026 ReversedRooms. See ../../vendor/remielle/LICENSE.
// Modified 2026-11 by Antiony043 (Pyrois).
const std = @import("std");
const Assets = @import("assets.zig");
const pb = @import("protocol").pb.main;

const Entrance = struct { id: u32, zone: u32, kind: pb.EntranceType = .scheduled };
const AssaultNode = struct { entrance: Entrance, name: [:0]const u8 };
pub const assault_nodes = [_]AssaultNode{
    .{ .entrance = .{ .id = 9, .zone = 6905411 }, .name = "危局试炼 1" },
    .{ .entrance = .{ .id = 16, .zone = 690502 }, .name = "危局绝境 1" },
};

// Fixed on-disk slot order for PYROISC3 compatibility (7 Deadly Assault entrances).
const c3_entrances = [_]Entrance{
    assault_nodes[0].entrance,
    .{ .id = 10, .zone = 6905511 },
    .{ .id = 11, .zone = 6905611 },
    assault_nodes[1].entrance,
    .{ .id = 17, .zone = 6905421 },
    .{ .id = 18, .zone = 6905521 },
    .{ .id = 19, .zone = 6905621 },
};

fn assaultNodeIndex(entrance_id: u32) ?usize {
    for (assault_nodes, 0..) |node, i| if (node.entrance.id == entrance_id) return i;
    return null;
}

pub fn assaultNodeName(entrance_id: u32) ?[:0]const u8 {
    return if (assaultNodeIndex(entrance_id)) |index| assault_nodes[index].name else null;
}

pub const wood_dummy_entrance_id: u32 = 901;
pub const wood_dummy_zone_id: u32 = 890011;

pub const PracticeTarget = struct {
    zone_id: u32,
    layer_index: u32,
    layer_item_id: u32 = 0,
};

pub const PracticeOverride = union(enum) {
    none,
    target: PracticeTarget,
};

pub const ResolvedPractice = struct {
    zone_id: u32,
    layer_index: u32,
    layer_item_id: u32,
    stage: Stage,
    room_id: u32,
};

pub const defaults = [_]Entrance{
    .{ .id = wood_dummy_entrance_id, .zone = wood_dummy_zone_id }, // Training via the Hadal menu
    .{ .id = 1, .zone = 620661 },
    .{ .id = 2, .zone = 61001, .kind = .constant },
    .{ .id = 3, .zone = 61002, .kind = .constant },
    .{ .id = 4, .zone = 61003 },
    c3_entrances[0],
    c3_entrances[1],
    c3_entrances[2],
    .{ .id = 13, .zone = 620671 },
    .{ .id = 14, .zone = 620681 },
    c3_entrances[3],
    c3_entrances[4],
    c3_entrances[5],
    c3_entrances[6],
};

pub const Change = struct { entrance_id: u32, zone_id: u32 };
pub const ZoneMatch = enum { valid, wrong_group, unknown_zone };
pub const RotationResolution = union(enum) {
    exact: u32,
    completed_seven_digit: u32,
    mapped_extreme: u32,
    wrong_group,
    no_extreme_for_period,
    unknown_zone,
};
pub const UpdateIssue = struct {
    entrance_id: u32,
    zone_id: u32,
    kind: enum { not_assault_entrance, wrong_group, unknown_zone },
};

pub const Calendar = struct {
    zones: [assault_nodes.len]u32 = blk: {
        var defaults_zones: [assault_nodes.len]u32 = undefined;
        for (assault_nodes, 0..) |node, i| defaults_zones[i] = node.entrance.zone;
        break :blk defaults_zones;
    },

    const CalendarHeader = extern struct {
        magic: [8]u8,
        zones: [c3_entrances.len]u32,

        comptime {
            std.debug.assert(@sizeOf(@This()) == 8 + c3_entrances.len * @sizeOf(u32));
            std.debug.assert(std.meta.hasUniqueRepresentation(@This()));
        }
    };

    pub const header = "PYROISC3";
    const file_size = @sizeOf(CalendarHeader);
    const legacy_size = header.len + defaults.len * @sizeOf(u32);
    pub const filename = "calendar.pyrois";

    pub fn updated(self: Calendar, assets: *const Assets, changes: []const Change) !Calendar {
        return self.updatedWithIssue(assets, changes, null);
    }

    pub fn updatedWithIssue(self: Calendar, assets: *const Assets, changes: []const Change, issue: ?*UpdateIssue) !Calendar {
        var next = self;
        for (changes) |change| {
            const index = assaultNodeIndex(change.entrance_id) orelse {
                if (issue) |out| out.* = .{ .entrance_id = change.entrance_id, .zone_id = change.zone_id, .kind = .not_assault_entrance };
                return error.NotAssaultEntrance;
            };
            switch (checkRotation(assets.rotations, change.entrance_id, change.zone_id)) {
                .valid => next.zones[index] = change.zone_id,
                .wrong_group => {
                    if (issue) |out| out.* = .{ .entrance_id = change.entrance_id, .zone_id = change.zone_id, .kind = .wrong_group };
                    return error.ZoneEntranceMismatch;
                },
                .unknown_zone => {
                    if (issue) |out| out.* = .{ .entrance_id = change.entrance_id, .zone_id = change.zone_id, .kind = .unknown_zone };
                    return error.ZoneEntranceMismatch;
                },
            }
        }
        return next;
    }

    pub fn defaultsForAssets(assets: *const Assets) Calendar {
        var calendar: Calendar = .{};
        for (assault_nodes, 0..) |node, i| {
            calendar.zones[i] = resolveDefaultZone(assets, node.entrance);
        }
        return calendar;
    }

    pub fn load(io: std.Io, dir: std.Io.Dir, allocator: std.mem.Allocator, assets: *const Assets) !Calendar {
        const bytes = dir.readFileAlloc(io, filename, allocator, .limited(legacy_size + 1)) catch |err| switch (err) {
            error.FileNotFound => return defaultsForAssets(assets),
            error.StreamTooLong => return error.InvalidCalendarFile,
            else => return err,
        };
        defer allocator.free(bytes);
        var calendar: Calendar = defaultsForAssets(assets);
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
        // Validate all 7 PYROISC3 slots for corruption, but apply only the editable
        // entrances (9 and 16); the other 5 entrances stay on their fixed defaults.
        for (c3_entrances, 0..) |entry, i| {
            const zone = std.mem.readInt(u32, bytes[header.len + i * 4 ..][0..4], .little);
            if (!isRotation(assets, entry.id, zone)) return error.ZoneEntranceMismatch;
            if (assaultNodeIndex(entry.id)) |slot| calendar.zones[slot] = zone;
        }
        return calendar;
    }

    pub fn save(self: *const Calendar, io: std.Io, dir: std.Io.Dir) !void {
        var bytes: [file_size]u8 = undefined;
        @memcpy(bytes[0..header.len], header);
        for (c3_entrances, 0..) |entry, i| {
            std.mem.writeInt(u32, bytes[header.len + i * 4 ..][0..4], self.zoneFor(entry), .little);
        }
        var atomic = try dir.createFileAtomic(io, filename, .{ .replace = true });
        defer atomic.deinit(io);
        try atomic.file.writePositionalAll(io, &bytes, 0);
        try atomic.file.sync(io);
        const delays_ms = [_]u32{ 10, 20, 40, 80 };
        var attempt: usize = 0;
        while (true) {
            atomic.replace(io) catch |err| {
                const transient = err == error.AccessDenied or err == error.Unexpected or err == error.FileBusy;
                if (!transient or attempt >= delays_ms.len) return err;
                io.sleep(std.Io.Duration.fromMilliseconds(delays_ms[attempt]), .awake) catch {};
                attempt += 1;
                continue;
            };
            break;
        }
    }

    pub fn schedule(self: *const Calendar, a: std.mem.Allocator, assets: *const Assets, unix_ms: i64) !pb.GetHadalZoneDataScRsp {
        var response: pb.GetHadalZoneDataScRsp = .{};
        for (defaults) |entrance| {
            try response.hadal_entrance_list.append(a, .{
                .entrance_id = entrance.id,
                .entrance_type = entrance.kind,
                .state = @fromBackingInt(@as(i32, 3)),
                .cur_zone_record = try zoneRecord(a, assets, unix_ms, entrance.kind, self.effectiveZone(assets, entrance)),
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
                .cur_zone_record_sync = try zoneRecord(a, assets, unix_ms, entrance.kind, self.effectiveZone(assets, entrance)),
            });
        }
        return .{ .hadal_zone = sync };
    }

    fn zoneFor(self: *const Calendar, entrance: Entrance) u32 {
        return if (assaultNodeIndex(entrance.id)) |slot| self.zones[slot] else entrance.zone;
    }

    fn effectiveZone(self: *const Calendar, assets: *const Assets, entrance: Entrance) u32 {
        if (assaultNodeIndex(entrance.id)) |slot| {
            const selected = self.zones[slot];
            if (isRotation(assets, entrance.id, selected) and assets.zoneLayersForZone(selected).len != 0) {
                return selected;
            }
        }
        return resolveDefaultZone(assets, entrance);
    }
};

fn resolveDefaultZone(assets: *const Assets, entrance: Entrance) u32 {
    if (entranceGroup(entrance.id)) |group_id| {
        if (isRotation(assets, entrance.id, entrance.zone) and assets.zoneLayersForZone(entrance.zone).len != 0) {
            return entrance.zone;
        }
        var best: ?u32 = null;
        for (assets.rotations) |rotation| {
            if (rotation.group_id != group_id) continue;
            if (assets.zoneLayersForZone(rotation.zone_id).len == 0) continue;
            if (best == null or rotation.zone_id > best.?) best = rotation.zone_id;
        }
        if (best) |fallback| {
            std.log.warn("Hadal default zone {d} for entrance {d} missing in assets; falling back to {d}.", .{ entrance.zone, entrance.id, fallback });
            return fallback;
        }
        return entrance.zone;
    }
    if (assets.zoneLayersForZone(entrance.zone).len != 0) return entrance.zone;
    var best: ?u32 = null;
    for (assets.zone_layers) |layer| {
        if (layer.entrance_id != entrance.id) continue;
        if (best == null or layer.zone_id > best.?) best = layer.zone_id;
    }
    if (best) |fallback| {
        std.log.warn("Hadal default zone {d} for entrance {d} missing in assets; falling back to {d}.", .{ entrance.zone, entrance.id, fallback });
        return fallback;
    }
    return entrance.zone;
}

pub fn entranceGroup(entrance_id: u32) ?u32 {
    return switch (entrance_id) {
        9, 10, 11 => 1001,
        16, 17, 18, 19 => 1002,
        else => null,
    };
}

fn hasZoneInGroup(rotations: []const Assets.Rotation, group_id: u32, zone_id: u32) bool {
    for (rotations) |rotation| {
        if (rotation.group_id == group_id and rotation.zone_id == zone_id) return true;
    }
    return false;
}

pub fn checkRotation(rotations: []const Assets.Rotation, entrance_id: u32, zone_id: u32) ZoneMatch {
    const group_id = entranceGroup(entrance_id) orelse return .unknown_zone;
    var other_group = false;
    for (rotations) |rotation| {
        if (rotation.zone_id != zone_id) continue;
        if (rotation.group_id == group_id) return .valid;
        other_group = true;
    }
    return if (other_group) .wrong_group else .unknown_zone;
}

/// Resolves user-entered Deadly Assault IDs against loaded templates:
/// 1. Exact match in the target entrance's group always wins first.
/// 2. 6-digit shorthand auto-completes to 7-digit `id * 10 + 1` (e.g. 690541 -> 6905411, 690542 -> 6905421).
/// 3. Extreme entrances (group 1002) also accept 6-digit Trial-style wiki period IDs ending in `1`
///    and map them to the same period's Extreme rotation (`id + 1` or `(id + 1) * 10 + 1`).
pub fn resolveRotation(rotations: []const Assets.Rotation, entrance_id: u32, input_id: u32) RotationResolution {
    const group_id = entranceGroup(entrance_id) orelse return .unknown_zone;
    if (hasZoneInGroup(rotations, group_id, input_id)) return .{ .exact = input_id };
    const is_six_digit = input_id >= 100_000 and input_id <= 999_999;
    if (is_six_digit) {
        const seven_digit = input_id * 10 + 1;
        if (hasZoneInGroup(rotations, group_id, seven_digit)) return .{ .completed_seven_digit = seven_digit };
    }
    if (group_id == 1002) {
        if (is_six_digit and input_id % 10 == 1) {
            const extreme_6 = input_id + 1;
            if (hasZoneInGroup(rotations, 1002, extreme_6)) return .{ .mapped_extreme = extreme_6 };
            const extreme_7 = extreme_6 * 10 + 1;
            if (hasZoneInGroup(rotations, 1002, extreme_7)) return .{ .mapped_extreme = extreme_7 };
        }
        const exists_in_trial = hasZoneInGroup(rotations, 1001, input_id) or (is_six_digit and hasZoneInGroup(rotations, 1001, input_id * 10 + 1));
        if (exists_in_trial) return if (input_id >= 1_000_000) .wrong_group else .no_extreme_for_period;
        return .unknown_zone;
    }
    const exists_in_extreme = hasZoneInGroup(rotations, 1002, input_id) or (is_six_digit and hasZoneInGroup(rotations, 1002, input_id * 10 + 1));
    return if (exists_in_extreme) .wrong_group else .unknown_zone;
}

/// Converts internal 7-digit Deadly Assault IDs (e.g. 6905411 -> 690541, 6905421 -> 690542)
/// to the standard 6-digit display form familiar to players; 5/6-digit IDs remain unchanged.
pub fn displayZoneId(zone_id: u32) u32 {
    return if (zone_id >= 1_000_000 and zone_id % 10 == 1) zone_id / 10 else zone_id;
}

fn isRotation(assets: *const Assets, entrance_id: u32, zone_id: u32) bool {
    return checkRotation(assets.rotations, entrance_id, zone_id) == .valid;
}

fn validateZone(assets: *const Assets, zone_id: u32) !void {
    if (assets.zoneLayersForZone(zone_id).len == 0) return error.UnknownZone;
}

fn zoneRecord(a: std.mem.Allocator, assets: *const Assets, unix_ms: i64, kind: pb.EntranceType, zone_id: u32) !pb.ZoneRecord {
    var zone: pb.ZoneRecord = .{ .zone_id = zone_id };
    if (kind == .scheduled) {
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

pub fn resolvePracticeTarget(target: PracticeTarget, assets: *const Assets) !ResolvedPractice {
    const zone_info = assets.findZoneInfo(target.zone_id, target.layer_index, 0) orelse return error.UnknownLayer;
    if (zone_info.group_id != 1001 and zone_info.group_id != 1002) return error.UnsupportedZone;
    const st = try stage(assets, target.zone_id, target.layer_index, 0);
    const layer_info = assets.findLayerInfo(st.layer_id) orelse return error.UnknownLayer;
    if (layer_info.layer_room_ids.len == 0) return error.UnknownLayer;
    const room_id = layer_info.layer_room_ids[0];
    if (target.layer_item_id != 0 and !assets.isValidHadalRoomBuff(room_id, target.layer_item_id)) {
        return error.InvalidPracticeBuff;
    }
    return .{
        .zone_id = target.zone_id,
        .layer_index = target.layer_index,
        .layer_item_id = target.layer_item_id,
        .stage = st,
        .room_id = room_id,
    };
}

pub fn validatePracticeOverride(override: PracticeOverride, assets: *const Assets) !void {
    switch (override) {
        .none => {},
        .target => |target| _ = try resolvePracticeTarget(target, assets),
    }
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

test "only Trial 1 (9) and Extreme 1 (16) are editable while fixed entrances stay rejected" {
    var directory = try std.Io.Dir.cwd().openDir(std.testing.io, "assets/phlegon", .{});
    defer directory.close(std.testing.io);
    var assets = try Assets.load(std.testing.allocator, std.testing.io, directory);
    defer assets.deinit();
    const calendar: Calendar = .{};

    // 危局绝境 1 (16) accepts any extreme rotation.
    for ([_]u32{ 690432, 6905421, 6905521, 6905621 }) |zone_id| {
        const next = try calendar.updated(&assets, &.{.{ .entrance_id = 16, .zone_id = zone_id }});
        try std.testing.expectEqual(zone_id, next.zones[assaultNodeIndex(16).?]);
    }
    // 危局试炼 1 (9) accepts any trial rotation, including entrance 21 (6905711).
    for ([_]u32{ 690431, 6905411, 6905711 }) |zone_id| {
        const next = try calendar.updated(&assets, &.{.{ .entrance_id = 9, .zone_id = zone_id }});
        try std.testing.expectEqual(zone_id, next.zones[assaultNodeIndex(9).?]);
    }
    // Non-editable secondary entrances (10, 11, 17, 18, 19) stay on fixed defaults.
    var issue: UpdateIssue = undefined;
    for ([_]u32{ 1, 10, 11, 17, 18, 19 }) |fixed_id| {
        try std.testing.expectError(error.NotAssaultEntrance, calendar.updatedWithIssue(&assets, &.{.{ .entrance_id = fixed_id, .zone_id = 690431 }}, &issue));
        try std.testing.expectEqual(UpdateIssue{ .entrance_id = fixed_id, .zone_id = 690431, .kind = .not_assault_entrance }, issue);
    }
    // Cross-group submissions and nonexistent IDs report distinct diagnostics.
    try std.testing.expectError(error.ZoneEntranceMismatch, calendar.updatedWithIssue(&assets, &.{.{ .entrance_id = 16, .zone_id = 690431 }}, &issue));
    try std.testing.expectEqual(UpdateIssue{ .entrance_id = 16, .zone_id = 690431, .kind = .wrong_group }, issue);
    try std.testing.expectError(error.ZoneEntranceMismatch, calendar.updatedWithIssue(&assets, &.{.{ .entrance_id = 9, .zone_id = 6905421 }}, &issue));
    try std.testing.expectEqual(UpdateIssue{ .entrance_id = 9, .zone_id = 6905421, .kind = .wrong_group }, issue);
    try std.testing.expectError(error.ZoneEntranceMismatch, calendar.updatedWithIssue(&assets, &.{.{ .entrance_id = 9, .zone_id = 690571 }}, &issue));
    try std.testing.expectEqual(UpdateIssue{ .entrance_id = 9, .zone_id = 690571, .kind = .unknown_zone }, issue);
    try std.testing.expectError(error.ZoneEntranceMismatch, calendar.updatedWithIssue(&assets, &.{.{ .entrance_id = 16, .zone_id = 690541 }}, &issue));
    try std.testing.expectEqual(UpdateIssue{ .entrance_id = 16, .zone_id = 690541, .kind = .unknown_zone }, issue);
}

test "resolveRotation supports exact IDs, 6-digit shorthand and wiki Extreme mapping without ambiguity" {
    var directory = try std.Io.Dir.cwd().openDir(std.testing.io, "assets/phlegon", .{});
    defer directory.close(std.testing.io);
    var assets = try Assets.load(std.testing.allocator, std.testing.io, directory);
    defer assets.deinit();

    // Trial 1: exact matches win first (no 69003 -> 690031 collision), 6-digit shorthand completes to 7-digit.
    try std.testing.expectEqual(RotationResolution{ .exact = 69003 }, resolveRotation(assets.rotations, 9, 69003));
    try std.testing.expectEqual(RotationResolution{ .exact = 690531 }, resolveRotation(assets.rotations, 9, 690531));
    try std.testing.expectEqual(RotationResolution{ .exact = 6905711 }, resolveRotation(assets.rotations, 9, 6905711));
    try std.testing.expectEqual(RotationResolution{ .completed_seven_digit = 6905411 }, resolveRotation(assets.rotations, 9, 690541));
    try std.testing.expectEqual(RotationResolution{ .completed_seven_digit = 6905711 }, resolveRotation(assets.rotations, 9, 690571));
    try std.testing.expectEqual(RotationResolution.wrong_group, resolveRotation(assets.rotations, 9, 690532));
    try std.testing.expectEqual(RotationResolution.wrong_group, resolveRotation(assets.rotations, 9, 690542));
    try std.testing.expectEqual(RotationResolution.wrong_group, resolveRotation(assets.rotations, 9, 6905421));
    try std.testing.expectEqual(RotationResolution.unknown_zone, resolveRotation(assets.rotations, 9, 999999));

    // Extreme 1: exact IDs, 6-digit Extreme shorthand, and wiki 6-digit Trial IDs map cleanly; Trial-only periods report no_extreme_for_period.
    try std.testing.expectEqual(RotationResolution{ .exact = 690432 }, resolveRotation(assets.rotations, 16, 690432));
    try std.testing.expectEqual(RotationResolution{ .exact = 6905421 }, resolveRotation(assets.rotations, 16, 6905421));
    try std.testing.expectEqual(RotationResolution{ .completed_seven_digit = 6905421 }, resolveRotation(assets.rotations, 16, 690542));
    try std.testing.expectEqual(RotationResolution{ .mapped_extreme = 690532 }, resolveRotation(assets.rotations, 16, 690531));
    try std.testing.expectEqual(RotationResolution{ .mapped_extreme = 6905421 }, resolveRotation(assets.rotations, 16, 690541));
    try std.testing.expectEqual(RotationResolution{ .mapped_extreme = 6905621 }, resolveRotation(assets.rotations, 16, 690561));
    try std.testing.expectEqual(RotationResolution.no_extreme_for_period, resolveRotation(assets.rotations, 16, 690571));
    try std.testing.expectEqual(RotationResolution.no_extreme_for_period, resolveRotation(assets.rotations, 16, 69041));
    try std.testing.expectEqual(RotationResolution.wrong_group, resolveRotation(assets.rotations, 16, 6905411));
    try std.testing.expectEqual(RotationResolution.unknown_zone, resolveRotation(assets.rotations, 16, 999999));

    // Display form drops the trailing 7th-digit `1` while round-tripping cleanly.
    try std.testing.expectEqual(@as(u32, 69003), displayZoneId(69003));
    try std.testing.expectEqual(@as(u32, 690502), displayZoneId(690502));
    try std.testing.expectEqual(@as(u32, 690541), displayZoneId(6905411));
    try std.testing.expectEqual(@as(u32, 690571), displayZoneId(6905711));
    try std.testing.expectEqual(@as(u32, 690542), displayZoneId(6905421));
    try std.testing.expectEqual(RotationResolution{ .completed_seven_digit = 6905411 }, resolveRotation(assets.rotations, 9, displayZoneId(6905411)));
    try std.testing.expectEqual(RotationResolution{ .completed_seven_digit = 6905421 }, resolveRotation(assets.rotations, 16, displayZoneId(6905421)));
}

test "all hardcoded hadal defaults exist in Phlegon assets" {
    var directory = try std.Io.Dir.cwd().openDir(std.testing.io, "assets/phlegon", .{});
    defer directory.close(std.testing.io);
    var assets = try Assets.load(std.testing.allocator, std.testing.io, directory);
    defer assets.deinit();

    for (defaults) |entrance| {
        if (entranceGroup(entrance.id) != null) {
            try std.testing.expect(isRotation(&assets, entrance.id, entrance.zone));
        }
        try std.testing.expect(assets.zoneLayersForZone(entrance.zone).len > 0);
        try std.testing.expectEqual(entrance.zone, resolveDefaultZone(&assets, entrance));
    }
    try std.testing.expectEqual(Calendar{}, Calendar.defaultsForAssets(&assets));
}

test "Calendar defaults and schedule fall back safely when hardcoded zones are missing" {
    const a = std.testing.allocator;
    var directory = try std.Io.Dir.cwd().openDir(std.testing.io, "assets/phlegon", .{});
    defer directory.close(std.testing.io);
    var assets = try Assets.load(a, std.testing.io, directory);
    defer assets.deinit();

    // Synthetic stripped view: remove hardcoded defaults 6905411, 690502, and 620661,
    // leaving only alternate sorted rotations and layers.
    const synth_rotations = [_]Assets.Rotation{
        .{ .entrance_id = 9, .group_id = 1001, .zone_id = 690531, .last_layer = 1 },
        .{ .entrance_id = 9, .group_id = 1001, .zone_id = 6905711, .last_layer = 1 },
        .{ .entrance_id = 16, .group_id = 1002, .zone_id = 690432, .last_layer = 1 },
        .{ .entrance_id = 16, .group_id = 1002, .zone_id = 6905621, .last_layer = 1 },
    };
    // Sorted by (zone_id, layer_index, sub_layer_index) for binary search in zoneLayersForZone.
    const synth_layers = [_]Assets.Layer{
        .{ .entrance_id = 1, .zone_id = 620651, .layer_id = 1, .layer_index = 1 },
        .{ .entrance_id = 16, .zone_id = 690432, .layer_id = 2, .layer_index = 1 },
        .{ .entrance_id = 9, .zone_id = 690531, .layer_id = 3, .layer_index = 1 },
        .{ .entrance_id = 16, .zone_id = 6905621, .layer_id = 4, .layer_index = 1 },
        .{ .entrance_id = 9, .zone_id = 6905711, .layer_id = 5, .layer_index = 1 },
    };
    var synthetic = assets;
    synthetic.rotations = &synth_rotations;
    synthetic.zone_layers = &synth_layers;

    const fallback = Calendar.defaultsForAssets(&synthetic);
    try std.testing.expectEqual(@as(u32, 6905711), fallback.zones[assaultNodeIndex(9).?]);
    try std.testing.expectEqual(@as(u32, 6905621), fallback.zones[assaultNodeIndex(16).?]);

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const loaded = try Calendar.load(std.testing.io, tmp.dir, a, &synthetic);
    try std.testing.expectEqual(fallback, loaded);

    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    const rsp = try loaded.schedule(arena.allocator(), &synthetic, 1_760_000_000_000);
    var saw_e1 = false;
    var saw_e9 = false;
    var saw_e16 = false;
    for (rsp.hadal_entrance_list.items) |item| {
        if (item.entrance_id == 1) {
            saw_e1 = true;
            try std.testing.expectEqual(@as(u32, 620651), item.cur_zone_record.?.zone_id);
            try std.testing.expectEqual(@as(usize, 1), item.cur_zone_record.?.layer_record_list.items.len);
        } else if (item.entrance_id == 9) {
            saw_e9 = true;
            try std.testing.expectEqual(@as(u32, 6905711), item.cur_zone_record.?.zone_id);
        } else if (item.entrance_id == 16) {
            saw_e16 = true;
            try std.testing.expectEqual(@as(u32, 6905621), item.cur_zone_record.?.zone_id);
        }
    }
    try std.testing.expect(saw_e1 and saw_e9 and saw_e16);
}

test "practice override enforces Deadly Assault layer, room, and buff whitelist gates" {
    const a = std.testing.allocator;
    var directory = try std.Io.Dir.cwd().openDir(std.testing.io, "assets/phlegon", .{});
    defer directory.close(std.testing.io);
    var assets = try Assets.load(a, std.testing.io, directory);
    defer assets.deinit();

    try validatePracticeOverride(.none, &assets);

    // Every Deadly Assault layer passes with buff=0 and every whitelisted buff for its room.
    var checked_layers: usize = 0;
    for (assets.zone_layers) |layer| {
        if (layer.group_id != 1001 and layer.group_id != 1002) continue;
        checked_layers += 1;
        const resolved = try resolvePracticeTarget(.{ .zone_id = layer.zone_id, .layer_index = layer.layer_index, .layer_item_id = 0 }, &assets);
        try std.testing.expectEqual(@as(u32, 0), resolved.layer_item_id);
        const room_buffs = assets.findHadalRoomBuff(resolved.room_id).?;
        for (room_buffs.buff_ids) |buff_id| {
            try validatePracticeOverride(.{ .target = .{ .zone_id = layer.zone_id, .layer_index = layer.layer_index, .layer_item_id = buff_id } }, &assets);
        }
    }
    try std.testing.expectEqual(@as(usize, 202), checked_layers);

    // Spot-check key Deadly Assault targets and wood dummy native buff.
    try validatePracticeOverride(.{ .target = .{ .zone_id = wood_dummy_zone_id, .layer_index = 1, .layer_item_id = 1009917 } }, &assets);
    try validatePracticeOverride(.{ .target = .{ .zone_id = 6905411, .layer_index = 1, .layer_item_id = 69015401 } }, &assets);
    try validatePracticeOverride(.{ .target = .{ .zone_id = 6905421, .layer_index = 1, .layer_item_id = 69015401 } }, &assets);
    try validatePracticeOverride(.{ .target = .{ .zone_id = 6905511, .layer_index = 1, .layer_item_id = 69015501 } }, &assets);

    // Reject non-Deadly Assault zones, unknown zone/layer, cross-room buff, and unknown buff.
    try std.testing.expectError(error.UnsupportedZone, resolvePracticeTarget(.{ .zone_id = 61001, .layer_index = 1 }, &assets));
    try std.testing.expectError(error.UnsupportedZone, resolvePracticeTarget(.{ .zone_id = 620661, .layer_index = 1 }, &assets));
    try std.testing.expectError(error.UnknownLayer, resolvePracticeTarget(.{ .zone_id = 999999, .layer_index = 1 }, &assets));
    try std.testing.expectError(error.UnknownLayer, resolvePracticeTarget(.{ .zone_id = 6905411, .layer_index = 9 }, &assets));
    try std.testing.expectError(error.InvalidPracticeBuff, resolvePracticeTarget(.{ .zone_id = 6905411, .layer_index = 1, .layer_item_id = 1009917 }, &assets));
    try std.testing.expectError(error.InvalidPracticeBuff, resolvePracticeTarget(.{ .zone_id = 6905411, .layer_index = 1, .layer_item_id = 99999999 }, &assets));

    // Reject empty LayerInfo.layer_room_ids.
    var stripped = assets;
    const target_stage = try stage(&assets, 6905411, 1, 0);
    const empty_infos = [_]Assets.LayerInfo{.{ .layer_id = target_stage.layer_id, .layer_room_ids = &.{} }};
    stripped.layer_infos = &empty_infos;
    try std.testing.expectError(error.UnknownLayer, resolvePracticeTarget(.{ .zone_id = 6905411, .layer_index = 1 }, &stripped));
}
