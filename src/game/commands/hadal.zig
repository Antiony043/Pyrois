// SPDX-License-Identifier: AGPL-3.0-only

//! Shiyu Defense / Deadly Assault (Hadal Zone) and VR training battle handlers.

const std = @import("std");
const Assets = @import("../assets.zig");
const Player = @import("../player.zig");
const Session = @import("../session.zig");
const battle = @import("../battle.zig");
const hadal = @import("../hadal.zig");
const Loadout = @import("../loadout.zig");
const Training = @import("../training.zig");
const pack = @import("pack.zig");
const Context = @import("context.zig").Context;
const pb = @import("protocol").pb.main;
const codec = @import("protocol").pb;
const Allocator = std.mem.Allocator;

pub fn handleGetHadalZoneData(ctx: *Context, _: pb.GetHadalZoneDataCsReq) !void {
    try ctx.respond(try ctx.calendar().schedule(ctx.arena(), ctx.assets(), ctx.unixMs()));
}

pub fn handleGetBattleInfo(ctx: *Context, _: pb.GetBattleInfoCsReq) !void {
    const arena = ctx.arena();
    const assets = ctx.assets();

    var progress_list: std.ArrayList(pb.DoubleEliteProgress) = .empty;
    try progress_list.ensureTotalCapacity(arena, assets.double_elite_quests.len);
    for (assets.double_elite_quests) |q| {
        progress_list.appendAssumeCapacity(.{ .quest_id = q.id, .is_init = true });
    }

    var double_elite_diffs: std.ArrayList(u32) = .empty;
    var boss_diffs: std.ArrayList(u32) = .empty;
    for (assets.boss_battle_difficulties) |d| {
        switch (d.battle_type) {
            Assets.BossBattleDifficulty.boss_type => try boss_diffs.append(arena, d.id),
            Assets.BossBattleDifficulty.double_elite_type => try double_elite_diffs.append(arena, d.id),
            else => {},
        }
    }

    const selected_de = if (double_elite_diffs.items.len != 0) double_elite_diffs.items[double_elite_diffs.items.len - 1] else 0;
    const last_boss = if (boss_diffs.items.len != 0) boss_diffs.items[boss_diffs.items.len - 1] else 0;

    try ctx.respond(pb.GetBattleInfoScRsp{
        .battle_info = .{ .battle_info = .{
            .double_elite = .{
                .progress_list = progress_list,
                .selected_difficulty = selected_de,
                .unlocked_difficulty_list = double_elite_diffs,
            },
            .boss = .{
                .last_difficulty = last_boss,
                .unlocked_difficulty_list = boss_diffs,
            },
        } },
    });
}

pub fn handleBeginBossBattle(ctx: *Context, request: pb.BeginBossBattleCsReq) !void {
    const assets = ctx.assets();
    const arena = ctx.arena();
    const player = ctx.player();

    const party = request.avatar_id_list.items;
    if (party.len < 1 or party.len > 3) {
        try ctx.fail(.avatar_param_error);
        return;
    }
    for (party, 0..) |id, idx| {
        if (id == 0) {
            try ctx.fail(.avatar_param_error);
            return;
        }
        for (party[0..idx]) |prev| if (prev == id) {
            try ctx.fail(.avatar_param_error);
            return;
        };
    }
    const buddies = request.buddy_id_list.items;
    if (buddies.len > 1) {
        try ctx.fail(.avatar_param_error);
        return;
    }

    var double_elite_dungeon: ?pb.DoubleEliteDungeonInfo = null;
    var boss_battle_dungeon: ?pb.BossBattleDungeonInfo = null;
    var quest_type: u32 = 0;
    var battle_type: u32 = 0;
    const scene_id: u32 = blk: {
        if (assets.findBossBattleQuest(request.quest_id)) |q| {
            boss_battle_dungeon = .{ .difficulty = request.level };
            quest_type = 16;
            battle_type = Assets.BossBattleDifficulty.boss_type;
            break :blk q.battle_event_id;
        } else if (assets.findDoubleEliteQuest(request.quest_id)) |q| {
            double_elite_dungeon = .{ .difficulty = request.level };
            quest_type = 15;
            battle_type = Assets.BossBattleDifficulty.double_elite_type;
            break :blk q.battle_event_id;
        } else {
            try ctx.fail(.invalid_request_data);
            return;
        }
    };

    if (!assets.hasBossBattleDifficulty(battle_type, request.level)) {
        try ctx.fail(.invalid_request_data);
        return;
    }
    if (scene_id == 0) {
        try ctx.fail(.scene_not_found);
        return;
    }
    const battle_event = assets.findBattleEvent(scene_id) orelse {
        try ctx.fail(.scene_not_found);
        return;
    };
    const play_type = assets.findPlayTypeByLocal(battle_event.local_play_type) orelse {
        try ctx.fail(.scene_not_right);
        return;
    };

    var package: pb.DungeonPackageInfo = .{};
    var avatar_units: std.ArrayList(pb.AvatarUnitInfo) = .empty;
    for (party) |id| {
        const avatar = appendPartyMember(arena, &package, player, id) catch |err| switch (err) {
            error.OutOfMemory => return err,
            else => {
                try ctx.fail(.avatar_param_error);
                return;
            },
        };
        const unit = battle.packUnit(arena, assets, player, avatar) catch |err| switch (err) {
            error.OutOfMemory => return err,
            else => {
                try ctx.fail(.avatar_param_error);
                return;
            },
        };
        try avatar_units.append(arena, unit);
    }
    var buddy_units: std.ArrayList(pb.BuddyUnitInfo) = .empty;
    if (buddies.len == 1) {
        const buddy_id = buddies[0];
        const added = appendPackageBuddy(arena, &package, player, buddy_id) catch |err| switch (err) {
            error.OutOfMemory => return err,
            else => {
                try ctx.fail(.avatar_param_error);
                return;
            },
        };
        if (added) {
            try buddy_units.append(arena, .{ .buddy_id = buddy_id, .type = .fighting });
        }
    }

    try ctx.notify(pb.EnterSceneScNotify{
        .scene = .{
            .scene_type = 3,
            .play_type = battle_event.local_play_type,
            .enemy_property_scale = play_type.id,
            .scene_id = scene_id,
            .fight_scene_data = .{ .scene_reward = .{}, .scene_perform = .{} },
        },
        .dungeon = .{
            .quest_id = request.quest_id,
            .quest_type = quest_type,
            .dungeon_package_info = package,
            .avatar_list = avatar_units,
            .buddy_list = buddy_units,
            .double_elite_dungeon = double_elite_dungeon,
            .boss_battle_dungeon = boss_battle_dungeon,
        },
    });
    try ctx.respondMinimal();
    ctx.session().enterBattle(.{ .boss = .{
        .quest_id = request.quest_id,
        .scene_id = scene_id,
        .kind = if (boss_battle_dungeon != null) .boss_battle else .double_elite,
        .avatars = .fromSlice(party),
    } });
}

fn trainingErrorRetcode(err: anyerror) pb.Retcode {
    return switch (err) {
        error.UnsupportedTraining, error.InvalidTrainingStage => .quest_not_found,
        error.UnknownScene => .scene_not_found,
        error.InvalidSceneType => .scene_not_right,
        else => .avatar_param_error,
    };
}

pub fn handleTraining(ctx: *Context, request: pb.StartTrainingQuestCsReq) !void {
    const arena = ctx.arena();
    const resolved = Training.resolveTarget(ctx.trainingOverride(), ctx.assets(), request.quest_id) catch |err| {
        std.log.warn("Training entry rejected: quest={d}, reason={t}", .{ request.quest_id, err });
        try ctx.fail(trainingErrorRetcode(err));
        return;
    };
    const party = request.avatar_id_list.items;
    const scene = buildTrainingEnterNotify(arena, ctx.assets(), ctx.player(), resolved, party, request.buddy_id) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => {
            std.log.warn("Training entry rejected: quest={d}, reason={t}", .{ request.quest_id, err });
            try ctx.fail(trainingErrorRetcode(err));
            return;
        },
    };
    try ctx.notify(scene);
    try ctx.respondMinimal();
    ctx.session().enterBattle(.{ .training = .{
        .quest_id = resolved.quest_id,
        .scene_id = resolved.battle_event_id,
        .requested_quest_id = request.quest_id,
        .avatars = .fromSlice(party),
        .buddy_id = request.buddy_id,
    } });
}

fn hadalStageRetcode(err: anyerror) i32 {
    return switch (err) {
        error.UnsupportedZone, error.UnknownLayer => pb.Retcode.quest_not_found.int(),
        error.UnknownScene => pb.Retcode.scene_not_found.int(),
        error.InvalidSceneType, error.UnknownQuest => pb.Retcode.scene_not_right.int(),
        error.InvalidPracticeBuff => pb.Retcode.invalid_request_data.int(),
        else => pb.Retcode.avatar_param_error.int(),
    };
}

fn hasInvalidOrDuplicateParty(first: []const u32, second: []const u32) bool {
    for (first, 0..) |id, i| {
        if (id == 0) return true;
        for (first[0..i]) |prev| if (prev == id) return true;
    }
    for (second, 0..) |id, i| {
        if (id == 0) return true;
        for (first) |prev| if (prev == id) return true;
        for (second[0..i]) |prev| if (prev == id) return true;
    }
    return false;
}

pub fn handleHadalStart(ctx: *Context, request: pb.StartHadalZoneBattleCsReq) !void {
    const assets = ctx.assets();
    const arena = ctx.arena();
    const player = ctx.player();
    const is_wood_dummy = request.zone_id == hadal.wood_dummy_zone_id;
    const options: Session.HadalOptions = if (is_wood_dummy) switch (ctx.practiceOverride()) {
        .target => |target| blk: {
            const first = request.first_room_avatar_id_list.items;
            if (first.len == 0 or first.len > 3 or
                request.second_room_avatar_id_list.items.len != 0 or
                request.second_room_buddy_id != 0 or
                hasInvalidOrDuplicateParty(first, &.{}))
            {
                try ctx.respond(pb.StartHadalZoneBattleScRsp{ .retcode = pb.Retcode.avatar_param_error.int() });
                return;
            }
            const resolved = hadal.resolvePracticeTarget(target, assets) catch |err| {
                std.log.warn("Practice entry rejected: zone={d}, layer={d}, buff={d}, reason={t}", .{ target.zone_id, target.layer_index, target.layer_item_id, err });
                try ctx.respond(pb.StartHadalZoneBattleScRsp{ .retcode = hadalStageRetcode(err) });
                return;
            };
            break :blk .{
                .zone_id = resolved.zone_id,
                .layer_id = resolved.stage.layer_id,
                .layer_index = resolved.layer_index,
                .sub_layer_index = 0,
                .layer_item_id = resolved.layer_item_id,
                .first_room_avatars = .fromSlice(first),
                .second_room_avatars = .{},
                .first_room_buddy_id = request.first_room_buddy_id,
                .second_room_buddy_id = 0,
                .scene_id = resolved.stage.id,
                .quest_id = resolved.stage.quest_id,
                .play_type_id = resolved.stage.play_type_id,
                .local_play_type = resolved.stage.local_play_type,
                .enemy_scale = resolved.stage.enemy_scale,
                .from_wood_dummy = true,
                .wood_dummy_item_id = request.layer_item_id,
            };
        },
        .none => try buildStandardHadalOptions(ctx, request, true) orelse return,
    } else try buildStandardHadalOptions(ctx, request, false) orelse return;
    const notify = buildHadalEnterNotify(arena, assets, player, &options) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => {
            std.log.warn("Battle entry rejected: zone={d}, layer={d}, reason={t}", .{ options.zone_id, options.layer_index, err });
            try ctx.respond(pb.StartHadalZoneBattleScRsp{ .retcode = pb.Retcode.avatar_param_error.int() });
            return;
        },
    };
    try ctx.notify(notify);
    try ctx.respondMinimal();
    ctx.session().enterBattle(.{ .hadal = .init(options) });
}

fn buildStandardHadalOptions(ctx: *Context, request: pb.StartHadalZoneBattleCsReq, is_wood_dummy: bool) !?Session.HadalOptions {
    const assets = ctx.assets();
    const st = hadal.stage(assets, request.zone_id, request.layer_index, request.room_index) catch |err| {
        std.log.warn("Battle entry rejected: zone={d}, layer={d}, reason={t}", .{ request.zone_id, request.layer_index, err });
        try ctx.respond(pb.StartHadalZoneBattleScRsp{ .retcode = hadalStageRetcode(err) });
        return null;
    };
    if (request.first_room_avatar_id_list.items.len == 0 and request.second_room_avatar_id_list.items.len == 0) {
        try ctx.respond(pb.StartHadalZoneBattleScRsp{ .retcode = pb.Retcode.avatar_param_error.int() });
        return null;
    }
    if (request.first_room_avatar_id_list.items.len > 3 or request.second_room_avatar_id_list.items.len > 3) {
        try ctx.respond(pb.StartHadalZoneBattleScRsp{ .retcode = pb.Retcode.avatar_param_error.int() });
        return null;
    }
    if (hasInvalidOrDuplicateParty(request.first_room_avatar_id_list.items, request.second_room_avatar_id_list.items)) {
        try ctx.respond(pb.StartHadalZoneBattleScRsp{ .retcode = pb.Retcode.avatar_param_error.int() });
        return null;
    }
    return .{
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
        .from_wood_dummy = is_wood_dummy,
        .wood_dummy_item_id = if (is_wood_dummy) request.layer_item_id else 0,
    };
}

pub fn handleHadalRetry(ctx: *Context, _: pb.RestartHadalZoneBattleCsReq) !void {
    const active = ctx.session().cur_battle orelse {
        try ctx.respond(pb.RestartHadalZoneBattleScRsp{ .retcode = pb.Retcode.dungeon_no_retry.int() });
        return;
    };
    switch (active) {
        .hadal => |current| {
            const next_options: Session.HadalOptions = if (current.options.from_wood_dummy) blk: {
                if (current.options.first_room_avatars.count == 0) {
                    try ctx.respond(pb.RestartHadalZoneBattleScRsp{ .retcode = pb.Retcode.avatar_param_error.int() });
                    return;
                }
                break :blk switch (ctx.practiceOverride()) {
                    .target => |target| inner: {
                        const resolved = hadal.resolvePracticeTarget(target, ctx.assets()) catch |err| {
                            try ctx.respond(pb.RestartHadalZoneBattleScRsp{ .retcode = hadalStageRetcode(err) });
                            return;
                        };
                        break :inner .{
                            .zone_id = resolved.zone_id,
                            .layer_id = resolved.stage.layer_id,
                            .layer_index = resolved.layer_index,
                            .sub_layer_index = 0,
                            .layer_item_id = resolved.layer_item_id,
                            .first_room_avatars = current.options.first_room_avatars,
                            .second_room_avatars = .{},
                            .first_room_buddy_id = current.options.first_room_buddy_id,
                            .second_room_buddy_id = 0,
                            .scene_id = resolved.stage.id,
                            .quest_id = resolved.stage.quest_id,
                            .play_type_id = resolved.stage.play_type_id,
                            .local_play_type = resolved.stage.local_play_type,
                            .enemy_scale = resolved.stage.enemy_scale,
                            .from_wood_dummy = true,
                            .wood_dummy_item_id = current.options.wood_dummy_item_id,
                        };
                    },
                    .none => inner: {
                        const st = hadal.stage(ctx.assets(), hadal.wood_dummy_zone_id, 1, 0) catch |err| {
                            try ctx.respond(pb.RestartHadalZoneBattleScRsp{ .retcode = hadalStageRetcode(err) });
                            return;
                        };
                        break :inner .{
                            .zone_id = hadal.wood_dummy_zone_id,
                            .layer_id = st.layer_id,
                            .layer_index = 1,
                            .sub_layer_index = 0,
                            .layer_item_id = current.options.wood_dummy_item_id,
                            .first_room_avatars = current.options.first_room_avatars,
                            .second_room_avatars = .{},
                            .first_room_buddy_id = current.options.first_room_buddy_id,
                            .second_room_buddy_id = 0,
                            .scene_id = st.id,
                            .quest_id = st.quest_id,
                            .play_type_id = st.play_type_id,
                            .local_play_type = st.local_play_type,
                            .enemy_scale = st.enemy_scale,
                            .from_wood_dummy = true,
                            .wood_dummy_item_id = current.options.wood_dummy_item_id,
                        };
                    },
                };
            } else current.options;
            const notify = buildHadalEnterNotify(ctx.arena(), ctx.assets(), ctx.player(), &next_options) catch |err| switch (err) {
                error.OutOfMemory => return err,
                else => {
                    try ctx.respond(pb.RestartHadalZoneBattleScRsp{ .retcode = pb.Retcode.avatar_param_error.int() });
                    return;
                },
            };
            try ctx.notify(notify);
            try ctx.respondMinimal();
            var next_battle = Session.HadalBattle.init(next_options);
            next_battle.retry_count = current.retry_count +| 1;
            ctx.session().enterBattle(.{ .hadal = next_battle });
        },
        .training => |current| {
            // The client restarts free training / VR photo drills via RestartHadalZoneBattleCsReq as well.
            const resolved = Training.resolveTarget(ctx.trainingOverride(), ctx.assets(), current.requested_quest_id) catch |err| {
                try ctx.respond(pb.RestartHadalZoneBattleScRsp{ .retcode = trainingErrorRetcode(err).int() });
                return;
            };
            const notify = buildTrainingEnterNotify(ctx.arena(), ctx.assets(), ctx.player(), resolved, current.avatars.slice(), current.buddy_id) catch |err| switch (err) {
                error.OutOfMemory => return err,
                else => {
                    try ctx.respond(pb.RestartHadalZoneBattleScRsp{ .retcode = trainingErrorRetcode(err).int() });
                    return;
                },
            };
            try ctx.notify(notify);
            try ctx.respondMinimal();
            ctx.session().enterBattle(.{ .training = .{
                .quest_id = resolved.quest_id,
                .scene_id = resolved.battle_event_id,
                .requested_quest_id = current.requested_quest_id,
                .avatars = current.avatars,
                .buddy_id = current.buddy_id,
                .retry_count = current.retry_count +| 1,
            } });
        },
        .boss => {
            try ctx.respond(pb.RestartHadalZoneBattleScRsp{ .retcode = pb.Retcode.dungeon_no_retry.int() });
        },
    }
}

fn summaryFromRecord(record: pb.BattleDataRecord) error{TooManyMembers}!Session.RoomSummary {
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

pub fn handleHadalStatEndRoom(ctx: *Context, request: pb.HadalStatEndRoomCsReq) !void {
    const fight_result = request.result orelse {
        try ctx.fail(.invalid_request_data);
        return;
    };
    const record = fight_result.battle_data_record orelse {
        try ctx.fail(.invalid_request_data);
        return;
    };
    const active_ptr = if (ctx.session().cur_battle) |*ptr| ptr else {
        try ctx.fail(.dungeon_not_found);
        return;
    };
    const current = switch (active_ptr.*) {
        .hadal => |*h| h,
        .boss, .training => {
            try ctx.fail(.scene_not_right);
            return;
        },
    };
    const summary = summaryFromRecord(record) catch {
        try ctx.fail(.avatar_param_error);
        return;
    };
    const layer_info = ctx.assets().findLayerInfo(current.options.layer_id) orelse {
        try ctx.fail(.scene_not_right);
        return;
    };
    const room_limit = @min(current.rooms.len, layer_info.layer_room_ids.len);
    if (current.room_count >= room_limit) {
        try ctx.fail(.scene_not_right);
        return;
    }
    try ctx.respondMinimal();
    current.appendRoom(summary) catch unreachable;
}

fn clampDamage(raw: i64) u64 {
    return if (raw > 0) @intCast(raw) else 0;
}

fn fillAvatarSkillAndAnomaly(arena: Allocator, stats: ?pb.BattleStatistics, member: *Session.BattleSummary.Member) void {
    const s = stats orelse return;
    var anomaly_sum: u64 = 0;
    var aggregated: std.ArrayList(Session.BattleSummary.SkillEntry) = .empty;
    var found_any = false;
    for (s.avatar_list.items) |av| {
        if (av.avatar_id != member.id) continue;
        found_any = true;
        for (av.anomaly_list.items) |entry| {
            anomaly_sum +|= clampDamage(entry.damage);
        }
        for (av.skill_list.items) |sk| {
            const dmg = clampDamage(sk.damage);
            if (dmg == 0) continue;
            var merged = false;
            for (aggregated.items) |*existing| {
                if (existing.skill_id == sk.skill_id) {
                    existing.damage +|= dmg;
                    if (existing.skill_type == 0) existing.skill_type = sk.skill_type;
                    merged = true;
                    break;
                }
            }
            if (!merged) {
                aggregated.append(arena, .{
                    .skill_id = sk.skill_id,
                    .skill_type = sk.skill_type,
                    .damage = dmg,
                }) catch break;
            }
        }
    }
    if (!found_any) return;
    member.anomaly_damage = @min(anomaly_sum, member.damage);
    std.mem.sort(Session.BattleSummary.SkillEntry, aggregated.items, {}, struct {
        fn lessThan(_: void, lhs: Session.BattleSummary.SkillEntry, rhs: Session.BattleSummary.SkillEntry) bool {
            if (lhs.damage != rhs.damage) return lhs.damage > rhs.damage;
            return lhs.skill_id < rhs.skill_id;
        }
    }.lessThan);
    const keep = @min(aggregated.items.len, Session.BattleSummary.max_top_skills);
    member.top_skill_count = @intCast(keep);
    @memcpy(member.top_skills[0..keep], aggregated.items[0..keep]);
}

fn mergeSummaryMember(summary: *Session.BattleSummary, incoming: Session.BattleSummary.Member) void {
    for (summary.members[0..summary.member_count]) |*existing| {
        if (existing.is_buddy == incoming.is_buddy and existing.id == incoming.id) {
            existing.damage +|= incoming.damage;
            existing.dps = Session.BattleSummary.computeDps(existing.damage, summary.duration_ms);
            existing.stun +|= incoming.stun;
            existing.anomaly +|= incoming.anomaly;
            existing.recover +|= incoming.recover;
            existing.shield +|= incoming.shield;
            summary.total_damage +|= incoming.damage;
            return;
        }
    }
    summary.appendMember(incoming);
}

fn collectBattleSummary(
    arena: Allocator,
    active_battle: ?Session.ActiveBattle,
    fight_result: ?pb.FightResult,
    unix_ms: i64,
) Session.BattleSummary {
    var summary: Session.BattleSummary = .{
        .ended_unix_ms = unix_ms,
    };

    if (active_battle) |active| switch (active) {
        .hadal => |current| {
            summary.mode = .hadal;
            summary.quest_id = current.options.quest_id;
            summary.scene_id = current.options.scene_id;
            summary.zone_id = current.options.zone_id;
            summary.layer_index = current.options.layer_index;
            summary.retry_count = current.retry_count;
            summary.from_wood_dummy = current.options.from_wood_dummy;
            summary.room_count = @intCast(current.room_count);
        },
        .boss => |boss| {
            summary.mode = switch (boss.kind) {
                .boss_battle => .boss_battle,
                .double_elite => .double_elite,
            };
            summary.quest_id = boss.quest_id;
            summary.scene_id = boss.scene_id;
        },
        .training => |tr| {
            summary.mode = .training;
            summary.quest_id = tr.quest_id;
            summary.scene_id = tr.scene_id;
            summary.retry_count = tr.retry_count;
        },
    };

    const fr = fight_result orelse return summary;
    summary.result = fr.result;
    summary.star = fr.star;

    // Decode FightResult.#6 lazily so malformed payloads degrade without blocking EndBattleScRsp.
    var decoded_stats: ?pb.BattleStatistics = null;
    if (fr.battle_stats_raw.len != 0) {
        decoded_stats = codec.decodeBorrowed(.main, pb.BattleStatistics, arena, fr.battle_stats_raw) catch |err| blk: {
            std.log.warn("Battle statistics decode degraded: {t}", .{err});
            summary.degraded = true;
            break :blk null;
        };
    }

    if (decoded_stats) |stats| {
        if (summary.scene_id == 0 and stats.scene_id != 0) summary.scene_id = stats.scene_id;
        if (summary.star == 0 and stats.star != 0) summary.star = stats.star;
        if (stats.duration_ms > 0) {
            summary.duration_ms = @intCast(stats.duration_ms);
        } else if (stats.duration_sec > 0) {
            summary.duration_ms = @as(u64, @intCast(stats.duration_sec)) *| 1000;
        }
    }
    if (summary.duration_ms == 0 and fr.total_time > 0) {
        summary.duration_ms = fr.total_time;
    }

    // Priority 1: FightResult.#6 BattleStatistics holds raw HP damage, anomaly breakdown, and skill totals.
    // ReportHadalRoomInfoCsReq / FightResult.#40 BattleDataRecord carry UI contribution weights in basis points
    // (~10,000 total across the squad) rather than raw HP damage, so only attach their auxiliary metrics here.
    if (decoded_stats) |stats| {
        if (stats.avatar_list.items.len > 0 or stats.buddy_list.items.len > 0) {
            summary.source = .battle_stats;
            for (stats.avatar_list.items) |av| {
                const dmg = clampDamage(av.damage);
                mergeSummaryMember(&summary, .{
                    .id = av.avatar_id,
                    .is_buddy = false,
                    .damage = dmg,
                    .dps = Session.BattleSummary.computeDps(dmg, summary.duration_ms),
                });
            }
            for (stats.buddy_list.items) |b| {
                const dmg = clampDamage(b.damage);
                mergeSummaryMember(&summary, .{
                    .id = b.buddy_id,
                    .is_buddy = true,
                    .damage = dmg,
                    .dps = Session.BattleSummary.computeDps(dmg, summary.duration_ms),
                });
            }
            for (summary.members[0..summary.member_count]) |*member| {
                if (!member.is_buddy) fillAvatarSkillAndAnomaly(arena, decoded_stats, member);
            }
            attachContributionShares(&summary, active_battle, fr.battle_data_record);
            summary.total_dps = Session.BattleSummary.computeDps(summary.total_damage, summary.duration_ms);
            return summary;
        }
    }

    // Priority 2 (fallback when BattleStatistics is absent/empty/degraded): accumulated hadal rooms.
    if (active_battle) |active| switch (active) {
        .hadal => |current| if (current.room_count > 0) {
            summary.source = .hadal_rooms;
            const RoomsAgg = struct {
                members: [Session.BattleSummary.max_members]Session.BattleSummary.Member = @splat(.{}),
                count: usize = 0,
                truncated: bool = false,
                extra_damage: u64 = 0,

                fn add(self: *@This(), is_buddy: bool, raw: Session.RoomSummary.Member) void {
                    for (self.members[0..self.count]) |*existing| {
                        if (existing.is_buddy == is_buddy and existing.id == raw.id) {
                            existing.damage +|= raw.damage;
                            existing.stun +|= raw.stun;
                            existing.anomaly +|= raw.anomaly;
                            existing.recover +|= raw.recover;
                            existing.shield +|= raw.shield;
                            return;
                        }
                    }
                    if (self.count < self.members.len) {
                        self.members[self.count] = .{
                            .id = raw.id,
                            .is_buddy = is_buddy,
                            .damage = raw.damage,
                            .stun = raw.stun,
                            .anomaly = raw.anomaly,
                            .recover = raw.recover,
                            .shield = raw.shield,
                        };
                        self.count += 1;
                    } else {
                        self.truncated = true;
                        self.extra_damage +|= raw.damage;
                    }
                }
            };
            var agg: RoomsAgg = .{};
            for (current.roomSlice()) |room| {
                for (room.avatarSlice()) |av| agg.add(false, av);
                if (room.buddy) |buddy| agg.add(true, buddy);
            }
            for (agg.members[0..agg.count]) |m| {
                var member = m;
                member.dps = Session.BattleSummary.computeDps(member.damage, summary.duration_ms);
                summary.appendMember(member);
            }
            summary.total_damage +|= agg.extra_damage;
            if (agg.truncated) summary.truncated = true;
            summary.total_dps = Session.BattleSummary.computeDps(summary.total_damage, summary.duration_ms);
            return summary;
        },
        .boss, .training => {},
    };

    // Priority 3 (fallback): FightResult.#40 battle_data_record.
    if (fr.battle_data_record) |record| {
        const has_avatars = record.avatar_member_list.items.len > 0;
        const has_buddy = if (record.buddy_member_data) |b| b.buddy_id != 0 else false;
        if (has_avatars or has_buddy) {
            summary.source = .battle_data_record;
            for (record.avatar_member_list.items) |m| {
                mergeSummaryMember(&summary, .{
                    .id = m.avatar_id,
                    .is_buddy = false,
                    .damage = m.damage,
                    .dps = Session.BattleSummary.computeDps(m.damage, summary.duration_ms),
                    .stun = m.stun,
                    .anomaly = m.element_abnormal_accumulation,
                    .recover = m.recover,
                    .shield = m.shield,
                });
            }
            if (record.buddy_member_data) |b| if (b.buddy_id != 0) {
                mergeSummaryMember(&summary, .{
                    .id = b.buddy_id,
                    .is_buddy = true,
                    .damage = b.damage,
                    .dps = Session.BattleSummary.computeDps(b.damage, summary.duration_ms),
                    .stun = b.stun,
                    .anomaly = b.element_abnormal_accumulation,
                    .recover = b.recover,
                    .shield = b.shield,
                });
            };
            summary.total_dps = Session.BattleSummary.computeDps(summary.total_damage, summary.duration_ms);
            return summary;
        }
    }

    summary.source = .none;
    return summary;
}

fn attachContributionShares(
    summary: *Session.BattleSummary,
    active_battle: ?Session.ActiveBattle,
    fight_record: ?pb.BattleDataRecord,
) void {
    const addAux = struct {
        fn apply(s: *Session.BattleSummary, is_buddy: bool, id: u32, stun: u32, anomaly: u32, recover: u32, shield: u32) void {
            for (s.members[0..s.member_count]) |*existing| {
                if (existing.is_buddy == is_buddy and existing.id == id) {
                    existing.stun +|= stun;
                    existing.anomaly +|= anomaly;
                    existing.recover +|= recover;
                    existing.shield +|= shield;
                    return;
                }
            }
        }
    }.apply;

    if (active_battle) |active| switch (active) {
        .hadal => |current| if (current.room_count > 0) {
            for (current.roomSlice()) |room| {
                for (room.avatarSlice()) |av| addAux(summary, false, av.id, av.stun, av.anomaly, av.recover, av.shield);
                if (room.buddy) |buddy| addAux(summary, true, buddy.id, buddy.stun, buddy.anomaly, buddy.recover, buddy.shield);
            }
            return;
        },
        .boss, .training => {},
    };
    if (fight_record) |record| {
        for (record.avatar_member_list.items) |m| {
            addAux(summary, false, m.avatar_id, m.stun, m.element_abnormal_accumulation, m.recover, m.shield);
        }
        if (record.buddy_member_data) |b| if (b.buddy_id != 0) {
            addAux(summary, true, b.buddy_id, b.stun, b.element_abnormal_accumulation, b.recover, b.shield);
        };
    }
}

pub fn handleEndBattle(ctx: *Context, request: pb.EndBattleCsReq) !void {
    const arena = ctx.arena();
    const active_battle = ctx.session().cur_battle;
    var clear_ephemeral = false;
    if (request.fight_result) |fight_result| if (active_battle) |active| switch (active) {
        .hadal => |current| {
            const layer_info = ctx.assets().findLayerInfo(current.options.layer_id) orelse {
                try ctx.fail(.scene_not_right);
                return;
            };
            var record_map: std.ArrayList(pb.KeyValue(u32, ?pb.BattleDataRecord)) = .empty;
            for (current.roomSlice(), 0..) |room, room_idx| {
                if (room_idx >= layer_info.layer_room_ids.len) {
                    try ctx.fail(.scene_not_right);
                    return;
                }
                var av_list: std.ArrayList(pb.BattleRecordMemberData) = .empty;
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
                const buddy_data: ?pb.BattleRecordMemberData = if (room.buddy) |b| .{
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
            var contribs: std.ArrayList(pb.AvatarContributionInfo) = .empty;
            for ([_][]const u32{ current.options.first_room_avatars.slice(), current.options.second_room_avatars.slice() }) |room_ids| {
                for (room_ids) |id| {
                    try contribs.append(arena, .{ .avatar_id = id, .contribution = 100 });
                }
            }
            try ctx.notify(pb.DungeonQuestFinishedScNotify{
                .quest_id = current.options.quest_id,
                .rank = if (fight_result.result == 1) 4 else 0,
                .result = @bitCast(fight_result.result),
                .avatar_contribution_list = contribs,
                .dungeon_summary = .{ .hadal_summary = .{ .battle_data_record_map = record_map } },
            });
        },
        .boss => |boss| {
            var contribs: std.ArrayList(pb.AvatarContributionInfo) = .empty;
            for (boss.avatars.slice()) |id| {
                try contribs.append(arena, .{ .avatar_id = id, .contribution = 100 });
            }
            try ctx.notify(pb.DungeonQuestFinishedScNotify{
                .quest_id = boss.quest_id,
                .rank = if (fight_result.result == 1) 4 else 0,
                .result = @bitCast(fight_result.result),
                .avatar_contribution_list = contribs,
            });
            clear_ephemeral = true;
        },
        .training => {},
    };
    try ctx.respond(pb.EndBattleScRsp{ .fight_settle = .{} });
    if (clear_ephemeral) ctx.session().cur_battle = null;
    if (request.fight_result != null or active_battle != null) {
        const summary = collectBattleSummary(arena, active_battle, request.fight_result, ctx.unixMs());
        ctx.result.battle_summary = summary;
        var avatar_ids: [Loadout.max_avatars]u32 = @splat(0);
        var id_count: usize = 0;
        for (summary.memberSlice()) |m| {
            if (!m.is_buddy and m.id != 0 and id_count < avatar_ids.len) {
                avatar_ids[id_count] = m.id;
                id_count += 1;
            }
        }
        if (id_count == 0) {
            if (active_battle) |active| switch (active) {
                .hadal => |h| {
                    for ([_][]const u32{ h.options.first_room_avatars.slice(), h.options.second_room_avatars.slice() }) |slice| {
                        for (slice) |id| if (id != 0 and id_count < avatar_ids.len) {
                            avatar_ids[id_count] = id;
                            id_count += 1;
                        };
                    }
                },
                .boss => |b| {
                    for (b.avatars.slice()) |id| if (id != 0 and id_count < avatar_ids.len) {
                        avatar_ids[id_count] = id;
                        id_count += 1;
                    };
                },
                .training => |tr| {
                    for (tr.avatars.slice()) |id| if (id != 0 and id_count < avatar_ids.len) {
                        avatar_ids[id_count] = id;
                        id_count += 1;
                    };
                },
            };
        }
        ctx.result.battle_loadout = Loadout.BattleLoadoutSnapshot.captureFromPlayer(ctx.player(), avatar_ids[0..id_count]);
    }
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
    const owned = player.buddy(@fromBackingInt(buddy_id)) orelse return error.BuddyNotOwned;
    for (package.buddy_list.items) |existing| {
        if (existing.id == buddy_id) return true;
    }
    try package.buddy_list.append(a, try pack.packBuddy(a, owned.*));
    return true;
}

fn buildTrainingEnterNotify(
    a: Allocator,
    assets: *const Assets,
    player: *const Player,
    resolved: Training.ResolvedTarget,
    party: []const u32,
    buddy_id: u32,
) !pb.EnterSceneScNotify {
    if (party.len < 1 or party.len > 3) return error.InvalidPartySize;
    if (hasInvalidOrDuplicateParty(party, &.{})) return error.DuplicateAvatar;
    var package: pb.DungeonPackageInfo = .{};
    var dungeon: pb.DungeonInfo = .{
        .quest_id = resolved.quest_id,
        .quest_type = resolved.quest_type,
    };
    for (party) |id| {
        const avatar = try appendPartyMember(a, &package, player, id);
        try dungeon.avatar_list.append(a, try battle.packUnit(a, assets, player, avatar));
    }
    if (try appendPackageBuddy(a, &package, player, buddy_id)) {
        try dungeon.buddy_list.append(a, .{ .buddy_id = buddy_id, .type = .fighting });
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
    try dungeon.buddy_list.append(a, .{ .buddy_id = assist_buddy, .type = .assisting });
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
            try dungeon.buddy_list.append(a, .{ .buddy_id = buddy_id, .type = .fighting });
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
