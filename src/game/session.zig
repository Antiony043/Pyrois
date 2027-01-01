// SPDX-License-Identifier: AGPL-3.0-only

//! Connection-scoped transient gameplay state reset on disconnect/login.
// ViewObjects entity layout and activation adapted from CovenantOfDayat/remielle
// commit d89f54a99f78707713b8e843f8a3778de543d1c8 (src/Player/Temporaries.zig, src/Player.zig).
// Copyright (c) 2026 ReversedRooms. Modified 2026-11 by Antiony043 (Pyrois).
// See ../../vendor/remielle/LICENSE.

const std = @import("std");
const World = @import("world.zig");

cur_battle: ?ActiveBattle = null,
view_objects: ?ViewObjects = null,
next_big_scene_dungeon_uid: u32 = 1,
trace_enabled: bool = false,

pub fn peekBigSceneDungeonUid(session: *const @This()) u32 {
    return if (session.next_big_scene_dungeon_uid == 0) 1 else session.next_big_scene_dungeon_uid;
}

pub fn commitBigSceneDungeonUid(session: *@This(), used: u32) void {
    session.next_big_scene_dungeon_uid = if (used == std.math.maxInt(u32)) 1 else used + 1;
}

pub fn activeBigSceneHadal(session: *const @This()) ?HadalOptions {
    const active = session.cur_battle orelse return null;
    return switch (active) {
        .hadal => |h| if (h.options.big_scene != null) h.options else null,
        .boss, .training => null,
    };
}

pub fn enterHall(session: *@This()) void {
    session.view_objects = null;
    session.cur_battle = null;
}

pub fn enterFloor(session: *@This()) void {
    session.view_objects = null;
    session.cur_battle = null;
}

pub fn enterBattle(session: *@This(), battle: ?ActiveBattle) void {
    session.view_objects = null;
    session.cur_battle = battle;
}

pub const ActiveBattle = union(enum) {
    hadal: HadalBattle,
    boss: BossBattle,
    training: TrainingBattle,
};

pub const BossBattle = struct {
    pub const Kind = enum(u8) {
        boss_battle,
        double_elite,
    };

    quest_id: u32,
    scene_id: u32 = 0,
    kind: Kind = .boss_battle,
    avatars: RoomAvatars,
};

pub const TrainingBattle = struct {
    quest_id: u32 = 0,
    scene_id: u32 = 0,
    requested_quest_id: u32 = 0,
    avatars: RoomAvatars = .{},
    buddy_id: u32 = 0,
    retry_count: u32 = 0,
};

pub const BattleMode = enum(u8) {
    unknown,
    hadal,
    boss_battle,
    double_elite,
    training,
};

pub const BattleDataSource = enum(u8) {
    none,
    hadal_rooms,
    battle_data_record,
    battle_stats,
};

/// Pure-value settlement snapshot stored inside Host's bounded ring buffer.
pub const BattleSummary = struct {
    pub const max_members: usize = 8;
    pub const max_top_skills: usize = 5;
    pub const max_top_anomalies: usize = 4;

    pub const SkillEntry = struct {
        skill_id: u32 = 0,
        skill_type: u32 = 0,
        damage: u64 = 0,
    };

    pub const AnomalyEntry = struct {
        anomaly_type: u32 = 0,
        count: u32 = 0,
        damage: u64 = 0,
    };

    pub const Member = struct {
        id: u32 = 0,
        is_buddy: bool = false,
        damage: u64 = 0,
        dps: u64 = 0,
        anomaly_damage: u64 = 0,
        stun: u32 = 0,
        anomaly: u32 = 0,
        recover: u32 = 0,
        shield: u32 = 0,
        top_skill_count: u8 = 0,
        top_skills: [max_top_skills]SkillEntry = @splat(.{}),
        top_anomaly_count: u8 = 0,
        top_anomalies: [max_top_anomalies]AnomalyEntry = @splat(.{}),

        pub fn skillDamage(m: Member) u64 {
            return m.damage -| m.anomaly_damage;
        }

        pub fn topSkills(m: *const Member) []const SkillEntry {
            return m.top_skills[0..m.top_skill_count];
        }

        pub fn topAnomalies(m: *const Member) []const AnomalyEntry {
            return m.top_anomalies[0..m.top_anomaly_count];
        }
    };

    seq: u64 = 0,
    started_unix_ms: i64 = 0,
    ended_unix_ms: i64 = 0,
    uid: u32 = 0,
    mode: BattleMode = .unknown,
    source: BattleDataSource = .none,
    quest_id: u32 = 0,
    scene_id: u32 = 0,
    zone_id: u32 = 0,
    layer_index: u32 = 0,
    retry_count: u32 = 0,
    from_wood_dummy: bool = false,
    result: i32 = 0,
    star: i32 = 0,
    duration_ms: u64 = 0,
    total_damage: u64 = 0,
    total_dps: u64 = 0,
    room_count: u8 = 0,
    member_count: u8 = 0,
    degraded: bool = false,
    truncated: bool = false,
    members: [max_members]Member = @splat(.{}),

    comptime {
        std.debug.assert(@sizeOf(BattleSummary) <= 2048);
    }

    pub fn computeDps(damage: u64, duration_ms: u64) u64 {
        if (duration_ms == 0) return 0;
        const num: u128 = @as(u128, damage) * 1000 + @as(u128, duration_ms) / 2;
        return @intCast(@min(num / @as(u128, duration_ms), std.math.maxInt(u64)));
    }

    pub fn sharePercentX10(damage: u64, total_damage: u64) u64 {
        if (total_damage == 0) return 0;
        const num: u128 = @as(u128, damage) * 1000 + @as(u128, total_damage) / 2;
        return @intCast(@min(num / @as(u128, total_damage), 1000));
    }

    pub fn appendMember(summary: *BattleSummary, member: Member) void {
        summary.total_damage +|= member.damage;
        if (summary.member_count < max_members) {
            summary.members[summary.member_count] = member;
            summary.member_count += 1;
        } else {
            summary.truncated = true;
        }
    }

    pub fn memberSlice(summary: *const BattleSummary) []const Member {
        return summary.members[0..summary.member_count];
    }
};

pub const RoomSummary = struct {
    avatar_count: usize = 0,
    avatars: [3]Member = undefined,
    buddy: ?Member = null,

    pub const Member = struct {
        id: u32 = 0,
        damage: u32 = 0,
        stun: u32 = 0,
        anomaly: u32 = 0,
        recover: u32 = 0,
        shield: u32 = 0,
    };

    pub fn appendAvatar(summary: *RoomSummary, member: Member) error{TooManyMembers}!void {
        if (summary.avatar_count >= summary.avatars.len) return error.TooManyMembers;
        summary.avatars[summary.avatar_count] = member;
        summary.avatar_count += 1;
    }

    pub fn avatarSlice(summary: *const RoomSummary) []const Member {
        return summary.avatars[0..summary.avatar_count];
    }
};

pub const RoomAvatars = struct {
    ids: [3]u32 = .{ 0, 0, 0 },
    count: usize = 0,

    pub fn fromSlice(list: []const u32) RoomAvatars {
        var out: RoomAvatars = .{};
        out.count = @min(list.len, out.ids.len);
        @memcpy(out.ids[0..out.count], list[0..out.count]);
        return out;
    }

    pub fn slice(self: *const RoomAvatars) []const u32 {
        return self.ids[0..self.count];
    }
};

pub const BigSceneHadal = struct {
    big_scene_id: u32,
    floor_id: u32,
    spawn_pos: [3]i32,
    dungeon_uid: u32,
};

pub const HadalOptions = struct {
    zone_id: u32,
    layer_id: u32,
    layer_index: u32,
    sub_layer_index: u32,
    layer_item_id: u32,
    first_room_avatars: RoomAvatars,
    second_room_avatars: RoomAvatars,
    first_room_buddy_id: u32,
    second_room_buddy_id: u32,
    scene_id: u32,
    quest_id: u32,
    play_type_id: u32,
    local_play_type: u32,
    enemy_scale: u32,
    from_wood_dummy: bool = false,
    wood_dummy_item_id: u32 = 0,
    big_scene: ?BigSceneHadal = null,
};

pub const HadalBattle = struct {
    options: HadalOptions,
    room_count: usize = 0,
    rooms: [2]RoomSummary = undefined,
    retry_count: u32 = 0,

    pub fn init(options: HadalOptions) HadalBattle {
        return .{ .options = options };
    }

    pub fn appendRoom(battle: *HadalBattle, summary: RoomSummary) error{TooManyRooms}!void {
        if (battle.room_count >= battle.rooms.len) return error.TooManyRooms;
        battle.rooms[battle.room_count] = summary;
        battle.room_count += 1;
    }

    pub fn roomSlice(battle: *const HadalBattle) []const RoomSummary {
        return battle.rooms[0..battle.room_count];
    }
};

pub const ViewObjects = struct {
    pub const EntityKind = enum(u8) {
        avatar = 1,
        monster = 2,
        gadget = 7,
    };

    master_entity_id: u32 = makeEntityId(.avatar, 1),
    entity_seq: u24 = 2,
    buffer: [World.max_floor_groups]u32 = undefined,
    inactive_count: usize = 0,
    active_count: usize = 0,
    ready_count: usize = 0,

    pub fn makeEntityId(kind: EntityKind, seq: u24) u32 {
        return (@as(u32, @backingInt(kind)) << 24) | seq;
    }

    pub fn nextEntityId(vo: *ViewObjects, kind: EntityKind) u32 {
        const seq = vo.entity_seq;
        vo.entity_seq +%= 1;
        return makeEntityId(kind, seq);
    }

    pub fn init(vo: *ViewObjects, group_ids: []const u32) void {
        vo.* = .{};
        @memcpy(vo.buffer[0..group_ids.len], group_ids);
        vo.inactive_count = group_ids.len;
    }

    pub fn activateNear(vo: *ViewObjects, world: *const World, pos: [3]i32) void {
        var i: usize = 0;
        while (i < vo.inactive_count) {
            const gid = vo.buffer[i];
            const group = world.findGroup(gid) orelse {
                i += 1;
                continue;
            };
            if (shouldActivate(&group, pos)) {
                vo.inactive_count -= 1;
                vo.buffer[i] = vo.buffer[vo.inactive_count];
                vo.active_count += 1;
                vo.buffer[vo.buffer.len - vo.active_count] = gid;
            } else {
                i += 1;
            }
        }
    }

    pub fn flushPendingGroups(vo: *ViewObjects) []const u32 {
        const count = vo.active_count - vo.ready_count;
        const start = vo.buffer.len - vo.active_count;
        vo.ready_count = vo.active_count;
        return vo.buffer[start..][0..count];
    }

    fn shouldActivate(group: *const World.Group, pos: [3]i32) bool {
        if (group.vo_group_type != 1 and group.vo_group_type != 2) return false;
        if (group.battle_regions.len == 0) return true;
        for (group.battle_regions) |region| {
            if (@as(i64, pos[1]) - region.origin.y <= region.height_y and
                @abs(@as(i64, region.origin.z) - pos[2]) <= 4_000 and
                @abs(@as(i64, region.origin.x) - pos[0]) <= 4_000)
            {
                return true;
            }
        }
        return false;
    }
};

test "BattleSummary.sharePercentX10 and computeDps handle edge cases without overflow" {
    try std.testing.expectEqual(@as(u64, 0), BattleSummary.sharePercentX10(0, 0));
    try std.testing.expectEqual(@as(u64, 0), BattleSummary.sharePercentX10(500, 0));
    try std.testing.expectEqual(@as(u64, 0), BattleSummary.sharePercentX10(0, 1_000));
    try std.testing.expectEqual(@as(u64, 1), BattleSummary.sharePercentX10(1, 2_000));
    try std.testing.expectEqual(@as(u64, 0), BattleSummary.sharePercentX10(1, 2_001));
    try std.testing.expectEqual(@as(u64, 333), BattleSummary.sharePercentX10(1, 3));
    try std.testing.expectEqual(@as(u64, 667), BattleSummary.sharePercentX10(2, 3));
    try std.testing.expectEqual(@as(u64, 500), BattleSummary.sharePercentX10(1, 2));
    try std.testing.expectEqual(@as(u64, 893), BattleSummary.sharePercentX10(3_367_434, 3_769_909));
    try std.testing.expectEqual(@as(u64, 42), BattleSummary.sharePercentX10(157_878, 3_769_909));
    try std.testing.expectEqual(@as(u64, 65), BattleSummary.sharePercentX10(244_597, 3_769_909));
    try std.testing.expectEqual(@as(u64, 1000), BattleSummary.sharePercentX10(500, 500));
    try std.testing.expectEqual(@as(u64, 1000), BattleSummary.sharePercentX10(999, 500));
    const max_u64 = std.math.maxInt(u64);
    try std.testing.expectEqual(@as(u64, 1000), BattleSummary.sharePercentX10(max_u64, max_u64));
    try std.testing.expectEqual(@as(u64, 500), BattleSummary.sharePercentX10(max_u64 / 2, max_u64));

    try std.testing.expectEqual(@as(u64, 0), BattleSummary.computeDps(1000, 0));
    try std.testing.expectEqual(@as(u64, 84_801), BattleSummary.computeDps(3_367_434, 39_710));
    try std.testing.expectEqual(@as(u64, 3_976), BattleSummary.computeDps(157_878, 39_710));
    try std.testing.expectEqual(@as(u64, 6_160), BattleSummary.computeDps(244_597, 39_710));
    try std.testing.expectEqual(@as(u64, 94_936), BattleSummary.computeDps(3_769_909, 39_710));
}
