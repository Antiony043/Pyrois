// SPDX-License-Identifier: AGPL-3.0-only

//! Big Scene (open exploration floor, group streaming, rollback points, and movement) handlers.

const std = @import("std");
const Player = @import("../player.zig");
const Session = @import("../session.zig");
const World = @import("../world.zig");
const battle = @import("../battle.zig");
const pack = @import("pack.zig");
const ctx_mod = @import("context.zig");
const Context = ctx_mod.Context;
const pb = @import("protocol").pb.main;
const Allocator = std.mem.Allocator;

pub fn handleFloorBlockedGroups(ctx: *Context, _: pb.GetFloorBlockedGroupListCsReq) !void {
    try ctx.respondMinimal();
}

pub fn handleFloorActiveGroups(ctx: *Context, request: pb.GetFloorActiveGroupListCsReq) !void {
    var response: pb.GetFloorActiveGroupListScRsp = .{};
    if (ctx.assets().world.findFloor(request.floor_id)) |floor| {
        try response.group_id_list.appendSlice(ctx.arena(), floor.group_ids);
    }
    try ctx.respond(response);
}

pub fn handleFloorGroupMembers(ctx: *Context, request: pb.GetFloorGroupMemberListCsReq) !void {
    var response: pb.GetFloorGroupMemberListScRsp = .{};
    if (ctx.assets().world.findFloor(request.floor_id)) |floor| {
        for (floor.group_ids) |gid| {
            const group = ctx.assets().world.findGroup(gid) orelse continue;
            for (group.gadget_types, group.gadget_config_ids) |gtype, cid| {
                if (gtype == .portal) {
                    try response.active_group_member_list.append(ctx.arena(), .{ .group_id = gid, .config_id = cid });
                }
            }
        }
    }
    try ctx.respond(response);
}

pub fn handleGetBigSceneData(ctx: *Context, _: pb.GetBigSceneDataCsReq) !void {
    const arena = ctx.arena();
    const assets = ctx.assets();
    const player = ctx.player();
    var team: pb.BigSceneTeamData = .{};
    for (player.avatars.items) |avatar| {
        try team.scene_avatar_list.append(arena, .{
            .avatar_id = @backingInt(avatar.id),
            .source = 1,
            .cur_state = 1,
            .cur_hp = 100,
            .operation = 0,
        });
    }
    for (player.bigSceneLineup()) |id_opt| {
        const id = id_opt orelse continue;
        const avatar = player.avatar(@fromBackingInt(id)) orelse continue;
        const unit = battle.packUnit(arena, assets, player, avatar) catch |err| switch (err) {
            error.OutOfMemory => return err,
            else => {
                try ctx.fail(.avatar_param_error);
                return;
            },
        };
        try team.cur_scene_avatar_list.append(arena, .{
            .avatar_id = id,
            .source = 1,
            .cur_state = 1,
            .cur_hp = 100,
            .operation = 0,
            .unit = unit,
        });
    }
    if (player.big_scene.buddy != .none) {
        if (player.buddy(player.big_scene.buddy)) |owned_buddy| {
            const id = @backingInt(owned_buddy.id);
            team.cur_buddy = .{
                .buddy_id = id,
                .source = 1,
                .operation = 0,
                .unit = .{ .buddy_id = id, .type = .fighting },
            };
        }
    }
    try ctx.respond(pb.GetBigSceneDataScRsp{ .big_scene_team = team });
}

pub fn handleBigSceneTeamReplace(ctx: *Context, request: pb.BigSceneTeamReplaceCsReq) !void {
    const arena = ctx.arena();
    const assets = ctx.assets();
    const player = ctx.player();
    const requested = request.new_team_avatar_id_list.items;
    if (requested.len > 3) {
        try ctx.fail(.avatar_param_error);
        return;
    }
    var new_ids: [3]?u32 = .{ null, null, null };
    for (requested, 0..) |id, i| {
        if (player.avatar(@fromBackingInt(id)) == null) {
            try ctx.fail(.avatar_param_error);
            return;
        }
        for (requested[0..i]) |prev| if (prev == id) {
            try ctx.fail(.avatar_param_error);
            return;
        };
        new_ids[i] = id;
    }
    const next_buddy: Player.TemplateId = if (request.buddy_id == 0) .none else blk: {
        const bid: Player.TemplateId = @fromBackingInt(request.buddy_id);
        if (player.buddy(bid) == null) {
            try ctx.fail(.avatar_param_error);
            return;
        }
        break :blk bid;
    };

    const prev_ids = player.bigSceneLineup();
    var bs_sync: pb.BigSceneSync = .{
        .cur_buddy = if (next_buddy != .none) .{
            .buddy_id = @backingInt(next_buddy),
            .source = 1,
            .operation = 0,
            .unit = .{ .buddy_id = @backingInt(next_buddy), .type = .fighting },
        } else .{
            .buddy_id = 0,
            .source = 0,
            .operation = 0,
            .unit = null,
        },
        .is_team_replaced = true,
    };
    for (prev_ids) |id_opt| {
        const id = id_opt orelse continue;
        try bs_sync.scene_avatar_list.append(arena, .{
            .avatar_id = id,
            .source = 1,
            .cur_state = 1,
            .cur_hp = 100,
            .operation = 3,
        });
    }
    for (new_ids) |id_opt| {
        const id = id_opt orelse continue;
        const already_in_prev = for (prev_ids) |prev| {
            if (prev == id) break true;
        } else false;
        if (!already_in_prev) {
            try bs_sync.scene_avatar_list.append(arena, .{
                .avatar_id = id,
                .source = 1,
                .cur_state = 1,
                .cur_hp = 100,
                .operation = 3,
            });
        }
        const avatar = player.avatar(@fromBackingInt(id)).?;
        const unit = battle.packUnit(arena, assets, player, avatar) catch |err| switch (err) {
            error.OutOfMemory => return err,
            else => {
                try ctx.fail(.avatar_param_error);
                return;
            },
        };
        try bs_sync.cur_scene_avatar_list.append(arena, .{
            .avatar_id = id,
            .source = 1,
            .cur_state = 1,
            .cur_hp = 100,
            .operation = 0,
            .unit = unit,
        });
    }

    var sync: ctx_mod.SyncBuilder = .{};
    sync.setAccessory(.{
        .control_guise_avatar_id = player.effectiveGuiseId(),
        .control_guise_avatar_skin_id = @backingInt(player.basic.guise_skin_id),
    });
    sync.setBigScene(bs_sync);
    try sync.emit(arena, &ctx.result);
    try ctx.respondMinimal();

    const next_bs: Player.BigScene = .{
        .cur_floor_id = player.big_scene.cur_floor_id,
        .position = player.big_scene.position,
        .rotation = player.big_scene.rotation,
        .lineup_1 = if (new_ids[0]) |id| @fromBackingInt(id) else .none,
        .lineup_2 = if (new_ids[1]) |id| @fromBackingInt(id) else .none,
        .lineup_3 = if (new_ids[2]) |id| @fromBackingInt(id) else .none,
        .buddy = next_buddy,
    };
    if (!std.meta.eql(player.big_scene, next_bs)) {
        player.big_scene = next_bs;
        ctx.edit().needs_save.* = true;
    }
}

pub fn handleEnterFloor(ctx: *Context, request: pb.EnterFloorCsReq) !void {
    const player = ctx.player();
    const floor = ctx.assets().world.findFloor(request.floor_id) orelse {
        try ctx.fail(.scene_not_found);
        return;
    };
    const rbp = request.rollback_point orelse {
        try ctx.fail(.invalid_request_data);
        return;
    };
    const pos = rbp.position orelse {
        try ctx.fail(.invalid_request_data);
        return;
    };
    const rot = rbp.rotation orelse {
        try ctx.fail(.invalid_request_data);
        return;
    };

    var draft = player.*;
    draft.big_scene.cur_floor_id = request.floor_id;
    draft.big_scene.position = .{ .x = pos.x, .y = pos.y, .z = pos.z };
    draft.big_scene.rotation = .{ .x = rot.x, .y = rot.y, .z = rot.z };

    try ctx.notify(pack.packEnterFloor(&draft, floor));
    try ctx.respondMinimal();

    if (!std.meta.eql(player.big_scene, draft.big_scene)) ctx.edit().needs_save.* = true;
    player.big_scene = draft.big_scene;
    ctx.session().enterFloor();
}

pub fn handleEnterFloorDone(ctx: *Context, _: pb.EnterFloorDoneCsReq) !void {
    const arena = ctx.arena();
    const assets = ctx.assets();
    const player = ctx.player();
    if (ctx.session().view_objects != null) {
        try ctx.fail(.scene_not_right);
        return;
    }
    const target: struct { floor_id: u32, pos: [3]i32, control_avatar_id: u32 } = blk: {
        if (ctx.session().activeBigSceneHadal()) |hadal_opts| {
            const bs = hadal_opts.big_scene.?;
            const lead = if (hadal_opts.first_room_avatars.count != 0)
                hadal_opts.first_room_avatars.ids[0]
            else
                player.controlBigSceneAvatarId();
            break :blk .{ .floor_id = bs.floor_id, .pos = bs.spawn_pos, .control_avatar_id = lead };
        }
        if (player.big_scene.cur_floor_id == 0) {
            try ctx.fail(.scene_not_right);
            return;
        }
        const p = player.big_scene.position;
        break :blk .{
            .floor_id = player.big_scene.cur_floor_id,
            .pos = .{ p.x, p.y, p.z },
            .control_avatar_id = player.controlBigSceneAvatarId(),
        };
    };
    const floor = assets.world.findFloor(target.floor_id) orelse {
        try ctx.fail(.scene_not_right);
        return;
    };
    var vo: Session.ViewObjects = .{};
    vo.init(floor.group_ids);
    vo.activateNear(&assets.world, target.pos);

    var master_appear: pb.SceneEntityAppearScNotify = .{ .appear_type = 1, .param = 0 };
    try master_appear.entity_list.append(arena, .{
        .entity_id = vo.master_entity_id,
        .position = .{ .x = target.pos[0], .y = target.pos[1], .z = target.pos[2] },
        .rotation = .{},
        .entity = .{ .Avatar = .{ .avatar_id = @intCast(target.control_avatar_id) } },
    });
    try ctx.notify(master_appear);
    try emitActivatedGroups(arena, &assets.world, &vo, &ctx.result);
    try ctx.respondMinimal();

    ctx.session().view_objects = vo;
}

pub fn handleActiveRollbackPoint(ctx: *Context, request: pb.ActiveRollbackPointCsReq) !void {
    const player = ctx.player();
    const rbp = request.rollback_point orelse {
        try ctx.fail(.invalid_request_data);
        return;
    };
    const pos = rbp.position orelse {
        try ctx.fail(.invalid_request_data);
        return;
    };
    const rot = rbp.rotation orelse {
        try ctx.fail(.invalid_request_data);
        return;
    };
    const next_pos: Player.IntVec3 = .{ .x = pos.x, .y = pos.y, .z = pos.z };
    const next_rot: Player.IntVec3 = .{ .x = rot.x, .y = rot.y, .z = rot.z };
    try ctx.respondMinimal();

    // BigScene-Hadal floors are transient battle instances and must not overwrite exploration coordinates.
    if (ctx.session().activeBigSceneHadal() != null) return;

    if (!std.meta.eql(player.big_scene.position, next_pos) or !std.meta.eql(player.big_scene.rotation, next_rot)) {
        player.big_scene.position = next_pos;
        player.big_scene.rotation = next_rot;
        ctx.edit().needs_save.* = true;
    }
}

pub fn handleSceneEntityMove(ctx: *Context, request: pb.SceneEntityMoveCsReq) !void {
    const arena = ctx.arena();
    const assets = ctx.assets();
    const vo = if (ctx.session().view_objects) |*ptr| ptr else {
        try ctx.fail(.scene_not_right);
        return;
    };
    if (request.entity_motion) |motion| {
        if (motion.position == null) {
            try ctx.fail(.invalid_request_data);
            return;
        }
    }
    for (request.motion_list.items) |motion| {
        if (motion.position == null) {
            try ctx.fail(.invalid_request_data);
            return;
        }
    }

    const saved_seq = vo.entity_seq;
    const saved_ready = vo.ready_count;
    const saved_active = vo.active_count;
    const saved_inactive = vo.inactive_count;
    errdefer {
        const added = vo.active_count - saved_active;
        if (added != 0) {
            const dst_start = saved_inactive - added;
            const src_start = vo.buffer.len - vo.active_count;
            std.mem.copyForwards(u32, vo.buffer[dst_start..saved_inactive], vo.buffer[src_start..][0..added]);
        }
        vo.entity_seq = saved_seq;
        vo.ready_count = saved_ready;
        vo.active_count = saved_active;
        vo.inactive_count = saved_inactive;
    }

    if (request.entity_motion) |motion| {
        const pos = motion.position.?;
        if (motion.entity_id == vo.master_entity_id) {
            vo.activateNear(&assets.world, .{ pos.x, pos.y, pos.z });
        }
    }
    for (request.motion_list.items) |motion| {
        const pos = motion.position.?;
        if (motion.entity_id == vo.master_entity_id) {
            vo.activateNear(&assets.world, .{ pos.x, pos.y, pos.z });
        }
    }
    if (vo.active_count > saved_active) {
        try emitActivatedGroups(arena, &assets.world, vo, &ctx.result);
    }
    try ctx.respondMinimal();
}

fn emitActivatedGroups(arena: Allocator, world: *const World, vo: *Session.ViewObjects, result: *ctx_mod.Result) !void {
    const activated = vo.flushPendingGroups();
    if (activated.len == 0) return;

    const Resolved = struct { gid: u32, group: World.Group };
    var resolved: std.ArrayList(Resolved) = .empty;
    try resolved.ensureTotalCapacity(arena, activated.len);
    var total_members: usize = 0;
    var max_members: usize = 0;
    for (activated) |gid| {
        const group = world.findGroup(gid) orelse continue;
        resolved.appendAssumeCapacity(.{ .gid = gid, .group = group });
        const count = group.gadget_config_ids.len + group.monster_config_ids.len;
        total_members += count;
        if (count > max_members) max_members = count;
    }

    var creates: pb.GroupMemberCreateScNotify = .{};
    try creates.group_member_list.ensureTotalCapacity(arena, total_members);
    for (resolved.items) |entry| {
        for (entry.group.gadget_config_ids) |cid| {
            creates.group_member_list.appendAssumeCapacity(.{ .group_id = entry.gid, .config_id = cid });
        }
        for (entry.group.monster_config_ids) |cid| {
            creates.group_member_list.appendAssumeCapacity(.{ .group_id = entry.gid, .config_id = cid });
        }
    }
    try result.emit(arena, 0, creates);

    var member_cids: std.ArrayList(u32) = .empty;
    try member_cids.ensureTotalCapacity(arena, max_members);
    for (resolved.items) |entry| {
        member_cids.clearRetainingCapacity();
        member_cids.appendSliceAssumeCapacity(entry.group.gadget_config_ids);
        member_cids.appendSliceAssumeCapacity(entry.group.monster_config_ids);
        try result.emit(arena, 0, pb.GroupOrderReadyScNotify{ .group_info = .{
            .group_id = entry.gid,
            .member_config_id_list = member_cids,
            .reason = .{ .group_order_reason = 1 },
        } });
    }

    const batch_limit = 128;
    var batch: pb.SceneEntityAppearScNotify = .{ .appear_type = 1, .param = 0 };
    try batch.entity_list.ensureTotalCapacity(arena, @min(total_members, batch_limit));
    var open_type_entry = [1]pb.KeyValue([]const u8, i32){.{ .key = "OpenType", .value = 0 }};
    for (resolved.items) |entry| {
        const gid = entry.gid;
        const group = entry.group;
        for (group.gadget_config_ids, group.gadget_ids, group.gadget_positions) |cid, gadget_id, pos| {
            batch.entity_list.appendAssumeCapacity(.{
                .entity_id = vo.nextEntityId(.gadget),
                .group_id = gid,
                .config_id = cid,
                .position = .{ .x = pos.x, .y = pos.y, .z = pos.z },
                .rotation = .{ .y = pos.euler_y },
                .member_variables = .fromOwnedSlice(&open_type_entry),
                .entity = .{ .Gadget = .{ .gadget_id = gadget_id } },
            });
            if (batch.entity_list.items.len >= batch_limit) {
                try result.emit(arena, 0, batch);
                batch.entity_list.clearRetainingCapacity();
            }
        }
        for (group.monster_config_ids, group.monster_ids, group.monster_positions) |cid, monster_id, pos| {
            batch.entity_list.appendAssumeCapacity(.{
                .entity_id = vo.nextEntityId(.monster),
                .group_id = gid,
                .config_id = cid,
                .position = .{ .x = pos.x, .y = pos.y, .z = pos.z },
                .rotation = .{ .y = pos.euler_y },
                .entity = .{ .Monster = .{ .monster_id = monster_id } },
            });
            if (batch.entity_list.items.len >= batch_limit) {
                try result.emit(arena, 0, batch);
                batch.entity_list.clearRetainingCapacity();
            }
        }
    }
    if (batch.entity_list.items.len != 0) {
        try result.emit(arena, 0, batch);
    }
}
