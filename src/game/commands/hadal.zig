// SPDX-License-Identifier: AGPL-3.0-only

//! Shiyu Defense / Deadly Assault (Hadal Zone) and VR training battle handlers.

const std = @import("std");
const Assets = @import("../assets.zig");
const Player = @import("../player.zig");
const Session = @import("../session.zig");
const battle = @import("../battle.zig");
const hadal = @import("../hadal.zig");
const Training = @import("../training.zig");
const ext = @import("../ext_proto.zig");
const pack = @import("pack.zig");
const Context = @import("context.zig").Context;
const pb = @import("protocol").pb.main;
const Allocator = std.mem.Allocator;

pub fn handleGetHadalZoneData(ctx: *Context(pb.GetHadalZoneDataCsReq), _: pb.GetHadalZoneDataCsReq) !void {
    try ctx.respond(try ctx.calendar().schedule(ctx.arena(), ctx.assets(), ctx.unixMs()));
}

pub fn handleTraining(ctx: *Context(pb.StartTrainingQuestCsReq), request: pb.StartTrainingQuestCsReq) !void {
    const arena = ctx.arena();
    const scene = trainingScene(arena, ctx.assets(), ctx.player(), request, ctx.trainingOverride()) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => {
            std.log.warn("Training entry rejected: quest={d}, reason={t}", .{ request.quest_id, err });
            try ctx.fail(switch (err) {
                error.UnsupportedTraining, error.InvalidTrainingStage => .quest_not_found,
                error.UnknownScene => .scene_not_found,
                error.InvalidSceneType => .scene_not_right,
                else => .avatar_param_error,
            });
            return;
        },
    };
    try ctx.notify(scene);
    try ctx.respondMinimal();
    ctx.session().cur_battle = null;
}

fn hadalStageRetcode(err: anyerror) i32 {
    return switch (err) {
        error.UnsupportedZone, error.UnknownLayer => ext.Retcode.quest_not_found.int(),
        error.UnknownScene => ext.Retcode.scene_not_found.int(),
        error.InvalidSceneType, error.UnknownQuest => ext.Retcode.scene_not_right.int(),
        else => ext.Retcode.avatar_param_error.int(),
    };
}

pub fn handleHadalStart(ctx: *Context(pb.StartHadalZoneBattleCsReq), request: pb.StartHadalZoneBattleCsReq) !void {
    const assets = ctx.assets();
    const arena = ctx.arena();
    const player = ctx.player();
    const st = hadal.stage(assets, request.zone_id, request.layer_index, request.room_index) catch |err| {
        std.log.warn("Battle entry rejected: zone={d}, layer={d}, reason={t}", .{ request.zone_id, request.layer_index, err });
        try ctx.respond(pb.StartHadalZoneBattleScRsp{ .retcode = hadalStageRetcode(err) });
        return;
    };
    if (request.first_room_avatar_id_list.items.len == 0 and request.second_room_avatar_id_list.items.len == 0) {
        try ctx.respond(pb.StartHadalZoneBattleScRsp{ .retcode = ext.Retcode.avatar_param_error.int() });
        return;
    }
    if (request.first_room_avatar_id_list.items.len > 3 or request.second_room_avatar_id_list.items.len > 3) {
        try ctx.respond(pb.StartHadalZoneBattleScRsp{ .retcode = ext.Retcode.avatar_param_error.int() });
        return;
    }
    const options: Session.HadalOptions = .{
        .zone_id = request.zone_id,
        .layer_id = st.layer_id,
        .layer_index = request.layer_index,
        .sub_layer_index = request.room_index,
        .layer_item_id = request.layer_item_id,
        .first_room_avatars = .fromSlice(request.first_room_avatar_id_list.items),
        .second_room_avatars = .fromSlice(request.second_room_avatar_id_list.items),
        .first_room_buddy_id = request.first_room_buddy_id,
        .second_room_buddy_id = request.second_room_buddy_id,
        .scene_id = st.id,
        .quest_id = st.quest_id,
        .play_type_id = st.play_type_id,
        .local_play_type = st.local_play_type,
        .enemy_scale = st.enemy_scale,
    };
    const notify = buildHadalEnterNotify(arena, assets, player, &options) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => {
            std.log.warn("Battle entry rejected: zone={d}, layer={d}, reason={t}", .{ request.zone_id, request.layer_index, err });
            try ctx.respond(pb.StartHadalZoneBattleScRsp{ .retcode = ext.Retcode.avatar_param_error.int() });
            return;
        },
    };
    try ctx.notify(notify);
    try ctx.respondMinimal();
    ctx.session().cur_battle = .init(options);
}

pub fn handleHadalRetry(ctx: *Context(pb.RestartHadalZoneBattleCsReq), _: pb.RestartHadalZoneBattleCsReq) !void {
    const current = ctx.session().cur_battle orelse {
        try ctx.respond(pb.RestartHadalZoneBattleScRsp{ .retcode = ext.Retcode.dungeon_no_retry.int() });
        return;
    };
    const notify = buildHadalEnterNotify(ctx.arena(), ctx.assets(), ctx.player(), &current.options) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => {
            try ctx.respond(pb.RestartHadalZoneBattleScRsp{ .retcode = ext.Retcode.avatar_param_error.int() });
            return;
        },
    };
    try ctx.notify(notify);
    try ctx.respondMinimal();
    ctx.session().cur_battle = .init(current.options);
}

fn summaryFromRecord(record: ext.BattleDataRecord) error{TooManyMembers}!Session.RoomSummary {
    var summary: Session.RoomSummary = .{};
    if (record.buddy_member_data) |buddy| if (buddy.buddy_id != 0) {
        summary.buddy = .{
            .id = buddy.buddy_id,
            .damage = buddy.damage,
            .stun = buddy.stun,
            .anomaly = buddy.element_abnormal_accumulation,
            .recover = buddy.recover,
            .shield = buddy.shield,
        };
    };
    for (record.avatar_member_list.items) |member| {
        try summary.appendAvatar(.{
            .id = member.avatar_id,
            .damage = member.damage,
            .stun = member.stun,
            .anomaly = member.element_abnormal_accumulation,
            .recover = member.recover,
            .shield = member.shield,
        });
    }
    return summary;
}

pub fn handleHadalStatEndRoom(ctx: *Context(ext.HadalStatEndRoomCsReq), request: ext.HadalStatEndRoomCsReq) !void {
    const fight_result = request.result orelse {
        try ctx.fail(.invalid_request_data);
        return;
    };
    const record = fight_result.battle_data_record orelse {
        try ctx.fail(.invalid_request_data);
        return;
    };
    const current = if (ctx.session().cur_battle) |*ptr| ptr else {
        try ctx.fail(.dungeon_not_found);
        return;
    };
    const summary = summaryFromRecord(record) catch {
        try ctx.fail(.avatar_param_error);
        return;
    };
    if (current.room_count >= current.rooms.len) {
        try ctx.fail(.scene_not_right);
        return;
    }
    try ctx.respondMinimal();
    current.appendRoom(summary) catch unreachable;
}

pub fn handleEndBattle(ctx: *Context(ext.EndBattleCsReq), request: ext.EndBattleCsReq) !void {
    const arena = ctx.arena();
    if (request.fight_result) |fight_result| if (ctx.session().cur_battle) |current| {
        const layer_info = ctx.assets().findLayerInfo(current.options.layer_id) orelse {
            try ctx.fail(.scene_not_right);
            return;
        };
        var record_map: std.ArrayList(ext.BattleDataRecordMapEntry) = .empty;
        for (current.roomSlice(), 0..) |room, room_idx| {
            if (room_idx >= layer_info.layer_room_ids.len) {
                try ctx.fail(.scene_not_right);
                return;
            }
            var av_list: std.ArrayList(ext.BattleRecordMemberData) = .empty;
            for (room.avatarSlice()) |av| {
                try av_list.append(arena, .{
                    .avatar_id = av.id,
                    .damage = av.damage,
                    .stun = av.stun,
                    .element_abnormal_accumulation = av.anomaly,
                    .recover = av.recover,
                    .shield = av.shield,
                });
            }
            const buddy_data: ?ext.BattleRecordMemberData = if (room.buddy) |b| .{
                .buddy_id = b.id,
                .damage = b.damage,
                .stun = b.stun,
                .element_abnormal_accumulation = b.anomaly,
                .recover = b.recover,
                .shield = b.shield,
            } else null;
            try record_map.append(arena, .{
                .key = layer_info.layer_room_ids[room_idx],
                .value = .{ .avatar_member_list = av_list, .buddy_member_data = buddy_data },
            });
        }
        var contribs: std.ArrayList(ext.AvatarContributionInfo) = .empty;
        for ([_][]const u32{ current.options.first_room_avatars.slice(), current.options.second_room_avatars.slice() }) |room_ids| {
            for (room_ids) |id| {
                try contribs.append(arena, .{ .avatar_id = id, .contribution = 100 });
            }
        }
        try ctx.notify(ext.DungeonQuestFinishedScNotify{
            .quest_id = current.options.quest_id,
            .rank = if (fight_result.result > 0) 4 else 0,
            .result = @bitCast(fight_result.result),
            .avatar_contribution_list = contribs,
            .dungeon_summary = .{ .hadal_summary = .{ .battle_data_record_map = record_map } },
        });
    };
    try ctx.respond(pb.EndBattleScRsp{ .fight_settle = .{} });
}

fn appendPartyMember(a: Allocator, package: *pb.DungeonPackageInfo, player: *const Player, id: u32) !*const Player.Avatar {
    const avatar = player.avatar(@fromBackingInt(id)) orelse return error.AvatarNotOwned;
    try package.avatar_list.append(a, try pack.packAvatar(a, avatar));
    if (avatar.weapon_uid.get()) |uid| try package.weapon_list.append(a, pack.packWeapon(player.weapon(uid).?.*));
    for (avatar.equipment.values()) |ref| if (ref.get()) |uid| {
        const disc = player.equip(uid).?;
        try package.equip_list.append(a, try pack.packDisc(a, disc.*));
    };
    return avatar;
}

fn appendPackageBuddy(a: Allocator, package: *pb.DungeonPackageInfo, player: *const Player, buddy_id: u32) !bool {
    if (buddy_id == 0) return false;
    const owned = for (player.buddies.items) |b| {
        if (@backingInt(b.id) == buddy_id) break b;
    } else return error.BuddyNotOwned;
    for (package.buddy_list.items) |existing| {
        if (existing.id == buddy_id) return true;
    }
    try package.buddy_list.append(a, try pack.packBuddy(a, owned));
    return true;
}

fn trainingScene(
    a: Allocator,
    assets: *const Assets,
    player: *const Player,
    request: pb.StartTrainingQuestCsReq,
    override: Training.TrainingOverride,
) !pb.EnterSceneScNotify {
    const resolved = try Training.resolveTarget(override, assets, request.quest_id);
    const party = request.avatar_id_list.items;
    if (party.len < 1 or party.len > 3) return error.InvalidPartySize;
    var package: pb.DungeonPackageInfo = .{};
    var dungeon: pb.DungeonInfo = .{
        .quest_id = resolved.quest_id,
        .quest_type = resolved.quest_type,
    };
    for (party) |id| {
        const avatar = try appendPartyMember(a, &package, player, id);
        try dungeon.avatar_list.append(a, try battle.packUnit(a, assets, player, avatar));
    }
    if (try appendPackageBuddy(a, &package, player, request.buddy_id)) {
        try dungeon.buddy_list.append(a, .{ .buddy_id = request.buddy_id, .type = .FIGHTING });
    }
    dungeon.dungeon_package_info = package;
    return .{
        .scene = .{
            .scene_type = 3,
            .play_type = resolved.local_play_type,
            .enemy_property_scale = resolved.play_type_id,
            .scene_id = resolved.battle_event_id,
            .fight_scene_data = .{ .scene_reward = .{}, .scene_perform = .{} },
        },
        .dungeon = dungeon,
    };
}

fn buildHadalEnterNotify(a: Allocator, assets: *const Assets, player: *const Player, options: *const Session.HadalOptions) !pb.EnterSceneScNotify {
    var package: pb.DungeonPackageInfo = .{};
    var dungeon: pb.DungeonInfo = .{ .quest_id = options.quest_id, .quest_type = 13 };
    const assist_buddy = assets.buddies[0].id;
    try dungeon.buddy_list.append(a, .{ .buddy_id = assist_buddy, .type = .ASSISTING });
    _ = appendPackageBuddy(a, &package, player, assist_buddy) catch |err| switch (err) {
        error.BuddyNotOwned => false,
        else => return err,
    };

    for ([_][]const u32{ options.first_room_avatars.slice(), options.second_room_avatars.slice() }, [_]u32{ options.first_room_buddy_id, options.second_room_buddy_id }) |room, buddy_id| {
        for (room) |id| {
            const avatar = try appendPartyMember(a, &package, player, id);
            try dungeon.avatar_list.append(a, try battle.packUnit(a, assets, player, avatar));
        }
        if (try appendPackageBuddy(a, &package, player, buddy_id)) {
            try dungeon.buddy_list.append(a, .{ .buddy_id = buddy_id, .type = .FIGHTING });
        }
    }
    dungeon.dungeon_package_info = package;

    var hadal_data: pb.HadalZoneSceneData = .{
        .zone_id = options.zone_id,
        .layer_index = options.layer_index,
        .room_index = options.sub_layer_index,
        .layer_item_id = options.layer_item_id,
        .first_room_buddy_id = options.first_room_buddy_id,
        .second_room_buddy_id = options.second_room_buddy_id,
    };
    try hadal_data.first_room_avatar_id_list.appendSlice(a, options.first_room_avatars.slice());
    try hadal_data.second_room_avatar_id_list.appendSlice(a, options.second_room_avatars.slice());

    return .{
        .dungeon = dungeon,
        .scene = .{
            .scene_type = 9,
            .play_type = options.local_play_type,
            .enemy_property_scale = options.enemy_scale,
            .scene_id = options.scene_id,
            .hadal_zone_scene_data = hadal_data,
        },
    };
}
