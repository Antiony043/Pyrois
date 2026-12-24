// SPDX-License-Identifier: AGPL-3.0-only

//! Connection-scoped transient gameplay state reset on disconnect/login.
// ViewObjects entity layout and activation adapted from CovenantOfDayat/remielle
// commit d89f54a99f78707713b8e843f8a3778de543d1c8 (src/Player/Temporaries.zig, src/Player.zig).
// Copyright (c) 2026 ReversedRooms. Modified 2026-11 by Antiony043 (Pyrois).
// See ../../vendor/remielle/LICENSE.

const World = @import("world.zig");

cur_battle: ?ActiveBattle = null,
view_objects: ?ViewObjects = null,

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
};

pub const HadalBattle = struct {
    options: HadalOptions,
    room_count: usize = 0,
    rooms: [2]RoomSummary = undefined,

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
