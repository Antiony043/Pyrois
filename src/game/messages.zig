// SPDX-License-Identifier: AGPL-3.0-only

//! Comptime command registry, sorted binary-search router, and public game messaging entry points.
// Message handlers adapted from Remielle 7491865 gamesv/src/messaging/handlers/ and 3.5.1 protocol flows.
// Copyright (c) 2026 ReversedRooms. Modified 2026-11 by Antiony043 (Pyrois). See ../../vendor/remielle/LICENSE.

const std = @import("std");
const Assets = @import("assets.zig");
const Player = @import("player.zig");
const Session = @import("session.zig");
const hadal = @import("hadal.zig");
const Training = @import("training.zig");
const AvatarChange = @import("avatar_change.zig");
const context = @import("commands/context.zig");
const pack = @import("commands/pack.zig");
const player_cmd = @import("commands/player.zig");
const avatar_cmd = @import("commands/avatar.zig");
const item_cmd = @import("commands/item.zig");
const world_cmd = @import("commands/world.zig");
const map_cmd = @import("commands/map.zig");
const hadal_cmd = @import("commands/hadal.zig");
const big_scene_cmd = @import("commands/big_scene.zig");
const misc_cmd = @import("commands/misc.zig");
const protocol = @import("protocol");
const codec = protocol.pb;
const pb = codec.main;
const features = protocol.features;
const Allocator = std.mem.Allocator;

pub const Outgoing = context.Outgoing;
pub const Result = context.Result;
pub const minimalResponseType = context.minimalResponseType;
pub const SyncBuilder = context.SyncBuilder;
pub const packAvatar = pack.packAvatar;
pub const packWeapon = pack.packWeapon;
pub const packDisc = pack.packDisc;
pub const finishChange = pack.finishChange;

const HandlerFn = *const fn (*context.DispatchEnv, []const u8) anyerror!Result;

const Route = struct {
    id: u16,
    handler: ?HandlerFn,
    activity: ?[]const u8,
    request_name: ?[]const u8,
    enabled: bool,
};

fn route(
    comptime Request: type,
    comptime func: fn (*context.Context, Request) anyerror!void,
    comptime act: ?[]const u8,
    comptime enabled: bool,
) Route {
    @setEvalBranchQuota(10_000);
    if (!enabled) {
        return .{
            .id = 0,
            .handler = null,
            .activity = null,
            .request_name = null,
            .enabled = false,
        };
    }
    const req_name = context.shortTypeName(Request);
    const Wrapper = struct {
        fn dispatch(env: *context.DispatchEnv, body: []const u8) anyerror!Result {
            const req = try context.decode(Request, env.arena, body);
            var ctx: context.Context = .{
                .env = env,
                .minimal_rsp = comptime context.minimalResponder(Request),
            };
            try func(&ctx, req);
            return ctx.result;
        }
    };
    return .{
        .id = context.cmd(Request),
        .handler = &Wrapper.dispatch,
        .activity = act,
        .request_name = if (std.mem.endsWith(u8, req_name, "CsReq")) req_name else null,
        .enabled = true,
    };
}

fn changeActivity(comptime Request: type) []const u8 {
    return Request.pb_desc_name;
}

fn changeEnabled(comptime Request: type) bool {
    if (Request == pb.AvatarUnlockAwakeCsReq or Request == pb.AvatarSetAwakeCsReq) return features.avatar_awake;
    if (Request == pb.AvatarSetFormCsReq) return features.avatar_form;
    return true;
}

const direct_routes = [_]Route{
    // Player
    route(pb.PlayerLoginCsReq, player_cmd.handlePlayerLogin, "player login", true),
    route(pb.PlayerLogoutCsNotify, player_cmd.handlePlayerLogout, "player logout", true),
    route(pb.KeepAliveNotify, player_cmd.handleKeepAlive, null, true),
    route(pb.GetSelfBasicInfoCsReq, player_cmd.handleGetSelfBasicInfo, null, true),
    route(pb.GetServerTimestampCsReq, player_cmd.handleGetServerTimestamp, null, true),
    // Avatar & Buddy
    route(pb.GetAvatarDataCsReq, avatar_cmd.handleGetAvatarData, null, true),
    route(pb.GetBuddyDataCsReq, avatar_cmd.handleGetBuddyData, null, true),
    // Item & Drive Disc
    route(pb.GetWeaponDataCsReq, item_cmd.handleGetWeaponData, null, true),
    route(pb.GetEquipDataCsReq, item_cmd.handleGetEquipData, null, true),
    route(pb.GetItemDataCsReq, item_cmd.handleGetItemData, null, true),
    // World & Hub
    route(pb.EnterWorldCsReq, world_cmd.handleEnterWorld(pb.EnterWorldCsReq), "world entry", true),
    route(pb.LeaveCurSceneCsReq, world_cmd.handleEnterWorld(pb.LeaveCurSceneCsReq), "scene exit", true),
    route(pb.EnterSectionCsReq, world_cmd.handleEnterSection, "section entry", true),
    route(pb.EnterSectionCompleteCsReq, world_cmd.handleEnterSectionComplete, null, true),
    route(pb.SectionRefreshCsReq, world_cmd.handleSectionRefresh, null, true),
    route(pb.SavePosInMainCityCsReq, world_cmd.handleSavePos, null, true),
    route(pb.ModMainCityTimeCsReq, world_cmd.handleModCityTime, "city time change", features.hall_refresh),
    route(pb.InteractWithUnitCsReq, world_cmd.handleInteract, "NPC interaction", true),
    // Map
    route(pb.GetAreaMapDataCsReq, map_cmd.handleAreaMap, null, true),
    route(pb.GetNewAreaPortalListCsReq, map_cmd.handleNewAreaPortalList, null, true),
    // Hadal, Training, Routine Cleanup & Notorious Hunt
    route(pb.GetHadalZoneDataCsReq, hadal_cmd.handleGetHadalZoneData, null, true),
    route(pb.GetBattleInfoCsReq, hadal_cmd.handleGetBattleInfo, null, true),
    route(pb.BeginBossBattleCsReq, hadal_cmd.handleBeginBossBattle, "boss battle entry", true),
    route(pb.StartTrainingQuestCsReq, hadal_cmd.handleTraining, "training entry", true),
    route(pb.StartHadalZoneBattleCsReq, hadal_cmd.handleHadalStart, "challenge entry", true),
    route(pb.RestartHadalZoneBattleCsReq, hadal_cmd.handleHadalRetry, "challenge retry", features.hadal_restart_rsp),
    route(pb.HadalStatEndRoomCsReq, hadal_cmd.handleHadalStatEndRoom, "room summary", true),
    route(pb.EndBattleCsReq, hadal_cmd.handleEndBattle, "battle settlement", true),
    route(pb.EndBigSceneDungeonCsReq, hadal_cmd.handleEndBigSceneDungeon, "big scene dungeon settlement", true),
    route(pb.RestartBigSceneDungeonCsReq, hadal_cmd.handleRestartBigSceneDungeon, "big scene dungeon retry", true),
    route(pb.LeaveBigSceneDungeonCsReq, world_cmd.handleEnterWorld(pb.LeaveBigSceneDungeonCsReq), "big scene dungeon exit", true),
    // Big Scene
    route(pb.GetFloorBlockedGroupListCsReq, big_scene_cmd.handleFloorBlockedGroups, null, true),
    route(pb.GetFloorActiveGroupListCsReq, big_scene_cmd.handleFloorActiveGroups, null, true),
    route(pb.GetFloorGroupMemberListCsReq, big_scene_cmd.handleFloorGroupMembers, null, true),
    route(pb.GetBigSceneDataCsReq, big_scene_cmd.handleGetBigSceneData, "big scene", true),
    route(pb.BigSceneTeamReplaceCsReq, big_scene_cmd.handleBigSceneTeamReplace, "big scene", true),
    route(pb.EnterFloorCsReq, big_scene_cmd.handleEnterFloor, "big scene", true),
    route(pb.EnterFloorDoneCsReq, big_scene_cmd.handleEnterFloorDone, "big scene", true),
    route(pb.ActiveRollbackPointCsReq, big_scene_cmd.handleActiveRollbackPoint, "big scene", true),
    route(pb.SceneEntityMoveCsReq, big_scene_cmd.handleSceneEntityMove, null, true),
    // Misc
    route(pb.GetWishlistDataCsReq, misc_cmd.handleGetWishlist, null, true),
    route(pb.VideoGetInfoCsReq, misc_cmd.handleVideoGetInfo, null, true),
    route(pb.GetQuestDataCsReq, misc_cmd.handleGetQuestData, null, true),
    route(pb.GetHollowDataCsReq, misc_cmd.handleGetHollowData, null, true),
    route(pb.GetArchiveDataCsReq, misc_cmd.handleGetArchiveData, null, true),
    route(pb.GetMiscDataCsReq, misc_cmd.handleGetMiscData, null, true),
    route(pb.QuickTeamEditCsReq, misc_cmd.handleTeam(pb.QuickTeamEditCsReq), "team edit", true),
    route(pb.QuickTeamModNameCsReq, misc_cmd.handleTeam(pb.QuickTeamModNameCsReq), "team rename", true),
    route(pb.EquipLockCsReq, item_cmd.handleEquipLock, "disc lock", true),
    route(pb.EquipDiscardCsReq, item_cmd.handleEquipDiscard, "disc discard", true),
    route(pb.EquipDecomposeCsReq, item_cmd.handleEquipDecompose, "disc decompose", true),
    route(pb.ModPostGirlCsReq, misc_cmd.handleModPostGirl, "post girl change", features.post_girl),
    route(pb.CameraMasterModeToggleCsReq, misc_cmd.handleCameraMasterMode, "photo master mode", features.photo_master_mode),
    route(pb.GetSystemSettingsCsReq, misc_cmd.handleGetSystemSettings, "system settings", true),
    route(pb.ModSystemSettingsCsReq, misc_cmd.handleModSystemSettings, "system settings", true),
};

const all_routes: [direct_routes.len + AvatarChange.requests.len]Route = blk: {
    var list: [direct_routes.len + AvatarChange.requests.len]Route = undefined;
    for (direct_routes, 0..) |r, i| list[i] = r;
    for (AvatarChange.requests, 0..) |Request, i| {
        list[direct_routes.len + i] = route(
            Request,
            avatar_cmd.handleAvatarChange(Request),
            changeActivity(Request),
            changeEnabled(Request),
        );
    }
    break :blk list;
};

const DispatchEntry = struct { id: u16, handler: HandlerFn };
const NameEntry = struct { id: u16, name: []const u8 };

const dispatch_entries: []const DispatchEntry = blk: {
    @setEvalBranchQuota(20000);
    var count: usize = 0;
    for (all_routes) |entry| {
        if (entry.enabled) count += 1;
    }
    var list: [count]DispatchEntry = undefined;
    var i: usize = 0;
    for (all_routes) |entry| {
        if (!entry.enabled) continue;
        list[i] = .{ .id = entry.id, .handler = entry.handler.? };
        i += 1;
    }
    std.sort.insertion(DispatchEntry, &list, {}, struct {
        fn lessThan(_: void, a: DispatchEntry, b: DispatchEntry) bool {
            return a.id < b.id;
        }
    }.lessThan);
    for (1..list.len) |idx| {
        if (list[idx - 1].id == list[idx].id) {
            @compileError(std.fmt.comptimePrint("duplicate command ID {d} in command router", .{list[idx].id}));
        }
    }
    const final = list;
    break :blk &final;
};

const activity_entries: []const NameEntry = blk: {
    @setEvalBranchQuota(20000);
    var count: usize = 0;
    for (all_routes) |entry| {
        if (entry.enabled and entry.activity != null) count += 1;
    }
    var list: [count]NameEntry = undefined;
    var i: usize = 0;
    for (all_routes) |entry| {
        if (!entry.enabled) continue;
        if (entry.activity) |act| {
            list[i] = .{ .id = entry.id, .name = act };
            i += 1;
        }
    }
    std.sort.insertion(NameEntry, &list, {}, struct {
        fn lessThan(_: void, a: NameEntry, b: NameEntry) bool {
            return a.id < b.id;
        }
    }.lessThan);
    const final = list;
    break :blk &final;
};

// Known unrouted CsReq names from Aethon descriptors retained for --trace-game diagnostics.
const trace_only_requests = [_][]const u8{
    "PlayerGetTokenCsReq",
    "AbyssGetDataCsReq",
    "AbyssArpeggioGetDataCsReq",
    "GetAuthkeyCsReq",
    "UrbanAreaShowCsReq",
};

const request_name_entries: []const NameEntry = blk: {
    @setEvalBranchQuota(20000);
    const max_entries = all_routes.len + trace_only_requests.len;
    var buf: [max_entries]NameEntry = undefined;
    var len: usize = 0;

    const add = struct {
        fn push(out: *[max_entries]NameEntry, count: *usize, id: u16, name: []const u8) void {
            for (out[0..count.*]) |*existing| {
                if (existing.id == id) {
                    existing.name = name;
                    return;
                }
            }
            out[count.*] = .{ .id = id, .name = name };
            count.* += 1;
        }
    }.push;

    for (trace_only_requests) |name| {
        if (@hasDecl(codec.main_desc, name)) {
            const descriptor = @field(codec.main_desc, name);
            if (@hasDecl(descriptor, "cmd_id")) add(&buf, &len, descriptor.cmd_id, name);
        }
    }
    for (all_routes) |entry| {
        if (entry.enabled) if (entry.request_name) |name| add(&buf, &len, entry.id, name);
    }

    std.sort.insertion(NameEntry, buf[0..len], {}, struct {
        fn lessThan(_: void, a: NameEntry, b: NameEntry) bool {
            return a.id < b.id;
        }
    }.lessThan);
    const final = buf[0..len].*;
    break :blk &final;
};

fn findName(entries: []const NameEntry, command: u16) ?[]const u8 {
    const idx = std.sort.binarySearch(NameEntry, entries, command, struct {
        fn cmp(target: u16, entry: NameEntry) std.math.Order {
            return std.math.order(target, entry.id);
        }
    }.cmp) orelse return null;
    return entries[idx].name;
}

/// Resolves a client request command ID to its protocol name when known.
pub fn requestName(command: u16) ?[]const u8 {
    return findName(request_name_entries, command);
}

/// Human-readable timeline marker for handled client actions.
pub fn activity(command: u16) ?[]const u8 {
    return findName(activity_entries, command);
}

/// Dispatches an authenticated game request. Mutations to `edit.player` happen only
/// after serialization succeeds; request errors emit structured protocol failures.
pub fn handle(
    arena: Allocator,
    assets: *const Assets,
    edit: Player.Edit,
    session: *Session,
    command: u16,
    body: []const u8,
    request_packet_id: u32,
    unix_ms: i64,
    calendar: *const hadal.Calendar,
    training_override: *const Training.TrainingOverride,
    practice_override: *const hadal.PracticeOverride,
) !Result {
    const idx = std.sort.binarySearch(DispatchEntry, dispatch_entries, command, struct {
        fn cmp(target: u16, entry: DispatchEntry) std.math.Order {
            return std.math.order(target, entry.id);
        }
    }.cmp) orelse return error.UnsupportedCommand;
    const handler = dispatch_entries[idx].handler;
    var env: context.DispatchEnv = .{
        .arena = arena,
        .assets = assets,
        .edit = edit,
        .session = session,
        .packet_id = request_packet_id,
        .unix_ms = unix_ms,
        .calendar = calendar,
        .training_override = training_override,
        .practice_override = practice_override,
    };
    return handler(&env, body);
}
