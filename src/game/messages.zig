// SPDX-License-Identifier: AGPL-3.0-only

//! Single-player game message router, state staging, and outbound packet serialization.
// Message handlers adapted from Remielle 7491865 gamesv/src/messaging/handlers/ and 3.5.0 protocol flows.
// Copyright (c) 2026 ReversedRooms. Modified 2026-11 by Antiony043 (Pyrois). See ../../vendor/remielle/LICENSE.

const std = @import("std");
const Assets = @import("assets.zig");
const Player = @import("player.zig");
const Session = @import("session.zig");
const World = @import("world.zig");
const battle = @import("battle.zig");
const hadal = @import("hadal.zig");
const ext = @import("ext_proto.zig");
const AvatarChange = @import("avatar_change.zig");
const codec = @import("protocol").pb;
const pb = codec.main;
const Allocator = std.mem.Allocator;

const UiPageTarget = struct { interact_id: i32, store_id: u32, ui: []const u8 };
const SectionSwitchTarget = struct { interact_id: i32, section_id: u32, transform: []const u8 };

const ui_targets = [_]UiPageTarget{
    .{ .interact_id = 15001405, .store_id = 1141, .ui = "UIMusicPlayerPageController" },
    .{ .interact_id = 10000009, .store_id = 1161, .ui = "UIYorozuyaPage" },
    .{ .interact_id = 10000010, .store_id = 1191, .ui = "UIMainStoryPage" },
    .{ .interact_id = 10000013, .store_id = 1011, .ui = "UIRamenStorePageController" },
    .{ .interact_id = 10000024, .store_id = 1021, .ui = "UICafePageController" },
    .{ .interact_id = 15000602, .store_id = 1022, .ui = "UICafePageController" },
    .{ .interact_id = 10000028, .store_id = 1031, .ui = "UIBangbooModGaragePageController" },
    .{ .interact_id = 15000301, .store_id = 1061, .ui = "UINewsStandPageController" },
    .{ .interact_id = 15000302, .store_id = 1062, .ui = "UINewsStandPageController" },
    .{ .interact_id = 15000401, .store_id = 1071, .ui = "UITrendyStorePageController" },
    .{ .interact_id = 15001103, .store_id = 2002, .ui = "UIBattlePortal_HadalZonePageController" },
    .{ .interact_id = 15001111, .store_id = 2016, .ui = "UIBattlePortal_HadalZoneV2PageController" },
    .{ .interact_id = 15001106, .store_id = 2010, .ui = "UIMainCityTelescopePageController" },
};

const section_switch_targets = [_]SectionSwitchTarget{
    .{ .interact_id = 10000001, .section_id = 2, .transform = "Workshop_PlayerPos_FromStreet" },
    .{ .interact_id = 10000002, .section_id = 3, .transform = "Garage_PlayerPos_FromStreet" },
    .{ .interact_id = 10000003, .section_id = 1, .transform = "Street_PlayerPos_FromWorkshop" },
    .{ .interact_id = 10000004, .section_id = 3, .transform = "Garage_PlayerPos_FromWorkshop" },
    .{ .interact_id = 10000005, .section_id = 1, .transform = "Street_PlayerPos_FromGarage" },
    .{ .interact_id = 10000006, .section_id = 2, .transform = "Workshop_PlayerPos_FromGarage" },
    .{ .interact_id = 10000016, .section_id = 3, .transform = "Garage_PlayerPos_FromStreet2" },
    .{ .interact_id = 10000017, .section_id = 1, .transform = "Street_PlayerPos_FromGarage2" },
    .{ .interact_id = 15001702, .section_id = 103, .transform = "FortuneHIA_PlayerPos_Default" },
    .{ .interact_id = 15001303, .section_id = 101, .transform = "FortuneSquare_PlayerPos_ToHIA01" },
};

const teleport_ui_interact_id: i32 = 10000021;
const fallback_tip_id: u32 = 999200027;

/// Resolves a client request command ID to its protocol name when known.
pub fn requestName(command: u16) ?[]const u8 {
    if (ext.requestName(command)) |name| return name;
    @setEvalBranchQuota(150000);
    inline for (@typeInfo(codec.main_desc).@"struct".decl_names) |name| {
        if (comptime std.mem.endsWith(u8, name, "CsReq")) {
            const descriptor = @field(codec.main_desc, name);
            if (@hasDecl(descriptor, "cmd_id") and descriptor.cmd_id == command) return name;
        }
    }
    return null;
}

/// Human-readable timeline marker for handled client actions.
pub fn activity(command: u16) ?[]const u8 {
    return switch (command) {
        cmd(pb.PlayerLoginCsReq) => "player login",
        cmd(pb.EnterWorldCsReq) => "world entry",
        cmd(pb.EnterSectionCsReq) => "section entry",
        cmd(pb.InteractWithUnitCsReq) => "NPC interaction",
        cmd(pb.ModMainCityTimeCsReq) => "city time change",
        cmd(pb.QuickTeamEditCsReq) => "team edit",
        cmd(pb.QuickTeamModNameCsReq) => "team rename",
        cmd(ext.ModPostGirlCsReq) => "post girl change",
        cmd(pb.StartTrainingQuestCsReq) => "training entry",
        cmd(pb.StartHadalZoneBattleCsReq) => "challenge entry",
        cmd(pb.RestartHadalZoneBattleCsReq) => "challenge retry",
        cmd(ext.HadalStatEndRoomCsReq) => "room summary",
        cmd(ext.EndBattleCsReq) => "battle settlement",
        cmd(pb.LeaveCurSceneCsReq) => "scene exit",
        cmd(ext.GetBigSceneDataCsReq),
        cmd(ext.BigSceneTeamReplaceCsReq),
        cmd(ext.EnterFloorCsReq),
        cmd(ext.EnterFloorDoneCsReq),
        cmd(ext.ActiveRollbackPointCsReq),
        => "big scene",
        else => blk: {
            inline for (AvatarChange.requests) |Request| {
                if (command == cmd(Request)) break :blk if (@hasDecl(Request, "pb_desc_name"))
                    Request.pb_desc_name
                else
                    "AvatarSetFormCsReq";
            }
            break :blk null;
        },
    };
}

pub const Outgoing = struct { command: u16, body: []const u8, reply_to: u32 = 0 };
pub const Result = struct {
    outgoing: std.ArrayList(Outgoing) = .empty,

    pub fn emit(result: *Result, arena: Allocator, reply_to: u32, message: anytype) !void {
        try result.outgoing.append(arena, .{
            .command = cmd(@TypeOf(message)),
            .body = try codec.encodeAlloc(.main, arena, message),
            .reply_to = reply_to,
        });
    }

    pub fn success(result: *Result, arena: Allocator, reply_to: u32) !void {
        try result.outgoing.append(arena, .{
            .command = ext.DummyScRsp.cmd_id,
            .body = "",
            .reply_to = reply_to,
        });
    }

    pub fn fail(result: *Result, arena: Allocator, reply_to: u32, retcode: ext.Retcode) !void {
        try result.emit(arena, reply_to, ext.DummyScRsp{ .retcode = retcode.int() });
    }
};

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
) !Result {
    const player = edit.player;
    var result: Result = .{};
    switch (command) {
        cmd(pb.PlayerLoginCsReq) => {
            _ = try decode(pb.PlayerLoginCsReq, arena, body);
            try result.emit(arena, request_packet_id, pb.PlayerLoginScRsp{});
        },
        cmd(pb.KeepAliveNotify) => {
            _ = try decode(pb.KeepAliveNotify, arena, body);
        },
        cmd(pb.GetSelfBasicInfoCsReq) => {
            _ = try decode(pb.GetSelfBasicInfoCsReq, arena, body);
            try result.emit(arena, request_packet_id, ext.GetSelfBasicInfoScRsp{
                .self_basic_info = packBasic(player),
            });
        },
        cmd(pb.GetAvatarDataCsReq) => {
            _ = try decode(pb.GetAvatarDataCsReq, arena, body);
            var response: pb.GetAvatarDataScRsp = .{};
            for (player.avatars.items) |*avatar| {
                try response.avatar_list.append(arena, try packAvatar(arena, avatar));
            }
            try result.emit(arena, request_packet_id, response);
        },
        cmd(pb.GetBuddyDataCsReq) => {
            _ = try decode(pb.GetBuddyDataCsReq, arena, body);
            var response: pb.GetBuddyDataScRsp = .{};
            for (player.buddies.items) |buddy| {
                var info: pb.BuddyInfo = .{
                    .id = @backingInt(buddy.id),
                    .level = buddy.level,
                    .exp = buddy.exp,
                    .rank = buddy.rank,
                    .star = buddy.star,
                    .is_favorite = buddy.favorite,
                };
                for (buddy.skills.values(), 2..) |level, kind| {
                    try info.skill_type_level.append(arena, .{ .skill_type = @intCast(kind), .level = level });
                }
                try response.buddy_list.append(arena, info);
            }
            try result.emit(arena, request_packet_id, response);
        },
        cmd(pb.GetWeaponDataCsReq) => {
            _ = try decode(pb.GetWeaponDataCsReq, arena, body);
            var response: pb.GetWeaponDataScRsp = .{};
            for (player.weapons.items) |weapon| {
                try response.weapon_list.append(arena, packWeapon(weapon));
            }
            try result.emit(arena, request_packet_id, response);
        },
        cmd(pb.GetEquipDataCsReq) => {
            _ = try decode(pb.GetEquipDataCsReq, arena, body);
            var response: pb.GetEquipDataScRsp = .{};
            for (player.equipment.items) |equipment| {
                try response.equip_list.append(arena, try packDisc(arena, equipment));
            }
            try result.emit(arena, request_packet_id, response);
        },
        cmd(pb.GetItemDataCsReq) => {
            _ = try decode(pb.GetItemDataCsReq, arena, body);
            var response: pb.GetItemDataScRsp = .{};
            for (assets.skins) |skin| try response.material_list.append(arena, .{ .id = skin.id, .count = 1 });
            for (player.avatars.items) |avatar| if (avatar.awakening_materials) |count| {
                try response.material_list.append(arena, .{ .id = 20000 + @backingInt(avatar.id) / 10, .count = @intCast(count) });
            };
            try result.emit(arena, request_packet_id, response);
        },
        cmd(pb.GetWishlistDataCsReq) => {
            _ = try decode(pb.GetWishlistDataCsReq, arena, body);
            try result.emit(arena, request_packet_id, pb.GetWishlistDataScRsp{});
        },
        cmd(pb.VideoGetInfoCsReq) => {
            _ = try decode(pb.VideoGetInfoCsReq, arena, body);
            var response: pb.VideoGetInfoScRsp = .{};
            for ([_]struct { key: u32, value: []const u8 }{
                .{ .key = 2813, .value = &.{ 201, 170, 242, 20, 83, 24, 7, 86, 108, 23, 255, 89, 241, 56, 175, 169 } },
                .{ .key = 2954, .value = &.{ 172, 23, 181, 21, 102, 113, 168, 159, 176, 140, 103, 241, 242, 168, 63, 180 } },
                .{ .key = 2955, .value = &.{ 25, 80, 228, 247, 164, 215, 130, 125, 210, 184, 3, 123, 85, 142, 18, 238 } },
                .{ .key = 2967, .value = &.{ 185, 156, 246, 75, 171, 179, 97, 55, 40, 201, 90, 251, 55, 234, 90, 15 } },
                .{ .key = 2968, .value = &.{ 177, 82, 80, 127, 112, 214, 72, 28, 174, 8, 117, 142, 175, 78, 109, 51 } },
                .{ .key = 2978, .value = &.{ 77, 66, 58, 236, 101, 80, 93, 101, 138, 129, 74, 81, 239, 103, 197, 240 } },
                .{ .key = 2982, .value = &.{ 44, 122, 188, 114, 217, 38, 13, 100, 106, 160, 154, 200, 198, 160, 59, 153 } },
            }) |entry| {
                try response.video_key_v2_map.append(arena, .{ .key = entry.key, .value = entry.value });
            }
            try result.emit(arena, request_packet_id, response);
        },
        cmd(pb.GetHadalZoneDataCsReq) => {
            _ = try decode(pb.GetHadalZoneDataCsReq, arena, body);
            try result.emit(arena, request_packet_id, try calendar.schedule(arena, assets, unix_ms));
        },
        cmd(pb.GetServerTimestampCsReq) => {
            _ = try decode(pb.GetServerTimestampCsReq, arena, body);
            if (unix_ms < 0) {
                try result.emit(arena, request_packet_id, pb.GetServerTimestampScRsp{ .timestamp = 0, .utc_offset = 8 });
            } else {
                try result.emit(arena, request_packet_id, pb.GetServerTimestampScRsp{ .timestamp = @intCast(unix_ms), .utc_offset = 8 });
            }
        },
        cmd(pb.GetQuestDataCsReq) => {
            const request = try decode(pb.GetQuestDataCsReq, arena, body);
            try result.emit(arena, request_packet_id, pb.GetQuestDataScRsp{ .quest_type = request.quest_type, .quest_data = .{} });
        },
        cmd(pb.GetHollowDataCsReq) => {
            _ = try decode(pb.GetHollowDataCsReq, arena, body);
            try result.emit(arena, request_packet_id, pb.GetHollowDataScRsp{ .hollow_data = .{} });
        },
        cmd(pb.GetArchiveDataCsReq) => {
            _ = try decode(pb.GetArchiveDataCsReq, arena, body);
            try result.emit(arena, request_packet_id, pb.GetArchiveDataScRsp{ .archive_data = .{} });
        },
        cmd(pb.GetMiscDataCsReq) => {
            _ = try decode(pb.GetMiscDataCsReq, arena, body);
            try result.emit(arena, request_packet_id, pb.GetMiscDataScRsp{ .data = try packMisc(arena, assets, player) });
        },
        cmd(pb.GetAreaMapDataCsReq) => return handleAreaMap(arena, assets, body, request_packet_id),
        cmd(pb.GetNewAreaPortalListCsReq) => {
            _ = try decode(pb.GetNewAreaPortalListCsReq, arena, body);
            try result.emit(arena, request_packet_id, pb.GetNewAreaPortalListScRsp{});
        },
        cmd(ext.GetFloorBlockedGroupListCsReq) => {
            _ = try decode(ext.GetFloorBlockedGroupListCsReq, arena, body);
            try result.emit(arena, request_packet_id, ext.GetFloorBlockedGroupListScRsp{});
        },
        cmd(ext.GetFloorActiveGroupListCsReq) => return handleFloorActiveGroups(arena, assets, body, request_packet_id),
        cmd(ext.GetFloorGroupMemberListCsReq) => return handleFloorGroupMembers(arena, assets, body, request_packet_id),
        cmd(ext.GetBigSceneDataCsReq) => return handleGetBigSceneData(arena, assets, player, body, request_packet_id),
        cmd(ext.BigSceneTeamReplaceCsReq) => return handleBigSceneTeamReplace(arena, assets, edit, body, request_packet_id),
        cmd(ext.EnterFloorCsReq) => return handleEnterFloor(arena, assets, edit, session, body, request_packet_id),
        cmd(ext.EnterFloorDoneCsReq) => return handleEnterFloorDone(arena, assets, player, session, body, request_packet_id),
        cmd(ext.ActiveRollbackPointCsReq) => return handleActiveRollbackPoint(arena, edit, body, request_packet_id),
        cmd(ext.SceneEntityMoveCsReq) => return handleSceneEntityMove(arena, assets, session, body, request_packet_id),
        cmd(pb.StartTrainingQuestCsReq) => return handleTraining(arena, assets, player, body, request_packet_id),
        cmd(pb.StartHadalZoneBattleCsReq) => return handleHadalStart(arena, assets, player, session, body, request_packet_id),
        cmd(pb.RestartHadalZoneBattleCsReq) => return handleHadalRetry(arena, assets, player, session, body, request_packet_id),
        cmd(ext.HadalStatEndRoomCsReq) => return handleHadalStatEndRoom(arena, session, body, request_packet_id),
        cmd(ext.EndBattleCsReq) => return handleEndBattle(arena, assets, session, body, request_packet_id),
        cmd(pb.EnterWorldCsReq) => return handleEnterWorld(arena, assets, player, session, body, request_packet_id, false),
        cmd(pb.LeaveCurSceneCsReq) => return handleEnterWorld(arena, assets, player, session, body, request_packet_id, true),
        cmd(pb.EnterSectionCsReq) => return handleEnterSection(arena, assets, edit, session, body, request_packet_id),
        cmd(pb.EnterSectionCompleteCsReq) => {
            _ = try decode(pb.EnterSectionCompleteCsReq, arena, body);
            try result.emit(arena, request_packet_id, pb.EnterSectionCompleteScRsp{});
        },
        cmd(pb.SectionRefreshCsReq) => {
            _ = try decode(pb.SectionRefreshCsReq, arena, body);
            try result.emit(arena, request_packet_id, pb.SectionRefreshScRsp{});
        },
        cmd(pb.SavePosInMainCityCsReq) => return handleSavePos(arena, assets, edit, body, request_packet_id),
        cmd(pb.ModMainCityTimeCsReq) => return handleModCityTime(arena, assets, edit, session, body, request_packet_id),
        cmd(pb.InteractWithUnitCsReq) => return handleInteract(arena, assets, player, body, request_packet_id),
        cmd(pb.QuickTeamEditCsReq) => return handleTeam(arena, edit, try decode(pb.QuickTeamEditCsReq, arena, body), request_packet_id),
        cmd(pb.QuickTeamModNameCsReq) => return handleTeam(arena, edit, try decode(pb.QuickTeamModNameCsReq, arena, body), request_packet_id),
        cmd(ext.ModPostGirlCsReq) => return handleModPostGirl(arena, assets, edit, body, request_packet_id),
        else => {
            inline for (AvatarChange.requests) |Request| {
                if (command == cmd(Request)) {
                    const request = try decode(Request, arena, body);
                    const change = AvatarChange.prepare(player, assets, request) catch |err| {
                        std.log.warn("Player change rejected: cmd={d}, reason={t}", .{ command, err });
                        try result.emit(arena, request_packet_id, ext.DummyScRsp{ .retcode = AvatarChange.errorRetcode(err) });
                        return result;
                    };
                    return finishChange(arena, edit, &change, request_packet_id);
                }
            }
            return error.UnsupportedCommand;
        },
    }
    return result;
}

fn handleAreaMap(arena: Allocator, assets: *const Assets, body: []const u8, packet_id: u32) !Result {
    _ = try decode(pb.GetAreaMapDataCsReq, arena, body);
    var result: Result = .{};
    var groups: std.ArrayList(pb.AreaGroupInfo) = .empty;
    var streets: std.ArrayList(pb.AreaStreetInfo) = .empty;
    for (assets.area_groups) |group| if (group.is_map_visible) {
        try groups.append(arena, .{ .group_id = group.area_group_id, .area_progress = 99, .is_unlocked = true });
    };
    for (assets.areas) |area| {
        try streets.append(arena, unlockedStreet(area.area_id));
    }
    for (assets.big_scene_portals) |portal| {
        try groups.append(arena, .{ .group_id = portal.area_id, .area_progress = 99, .is_unlocked = true });
        try streets.append(arena, unlockedStreet(portal.area_id));
    }
    try result.emit(arena, packet_id, pb.GetAreaMapDataScRsp{ .data = .{ .group = groups, .street = streets } });
    return result;
}

fn unlockedStreet(area_id: u32) pb.AreaStreetInfo {
    return .{
        .area_id = area_id,
        .area_progress = 99,
        .is_unlocked = true,
        .is_area_pop_show = true,
        .is_urban_area_show = true,
        .is_3d_area_show = true,
    };
}

fn handleFloorActiveGroups(arena: Allocator, assets: *const Assets, body: []const u8, packet_id: u32) !Result {
    const request = try decode(ext.GetFloorActiveGroupListCsReq, arena, body);
    var result: Result = .{};
    var response: ext.GetFloorActiveGroupListScRsp = .{};
    if (assets.world.findFloor(request.floor_id)) |floor| {
        try response.group_id_list.appendSlice(arena, floor.group_ids);
    }
    try result.emit(arena, packet_id, response);
    return result;
}

fn handleFloorGroupMembers(arena: Allocator, assets: *const Assets, body: []const u8, packet_id: u32) !Result {
    const request = try decode(ext.GetFloorGroupMemberListCsReq, arena, body);
    var result: Result = .{};
    var response: ext.GetFloorGroupMemberListScRsp = .{};
    if (assets.world.findFloor(request.floor_id)) |floor| {
        for (floor.group_ids) |gid| {
            const group = assets.world.findGroup(gid) orelse continue;
            for (group.gadget_types, group.gadget_config_ids) |gtype, cid| {
                if (gtype == .portal) {
                    try response.active_group_member_list.append(arena, .{ .group_id = gid, .config_id = cid });
                }
            }
        }
    }
    try result.emit(arena, packet_id, response);
    return result;
}

fn handleGetBigSceneData(arena: Allocator, assets: *const Assets, player: *const Player, body: []const u8, packet_id: u32) !Result {
    _ = try decode(ext.GetBigSceneDataCsReq, arena, body);
    var result: Result = .{};
    var team: ext.BigSceneTeamData = .{};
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
        try team.cur_scene_avatar_list.append(arena, .{
            .avatar_id = id,
            .source = 1,
            .cur_state = 1,
            .cur_hp = 100,
            .operation = 0,
            .unit = try battle.packUnit(arena, assets, player, avatar),
        });
    }
    try result.emit(arena, packet_id, ext.GetBigSceneDataScRsp{ .big_scene_team = team });
    return result;
}

fn handleBigSceneTeamReplace(arena: Allocator, assets: *const Assets, edit: Player.Edit, body: []const u8, packet_id: u32) !Result {
    const request = try decode(ext.BigSceneTeamReplaceCsReq, arena, body);
    const player = edit.player;
    var result: Result = .{};
    const requested = request.new_team_avatar_id_list.items;
    if (requested.len > 3) {
        try result.fail(arena, packet_id, .avatar_param_error);
        return result;
    }
    var new_ids: [3]?u32 = .{ null, null, null };
    for (requested, 0..) |id, i| {
        if (player.avatar(@fromBackingInt(id)) == null) {
            try result.fail(arena, packet_id, .avatar_param_error);
            return result;
        }
        for (requested[0..i]) |prev| if (prev == id) {
            try result.fail(arena, packet_id, .avatar_param_error);
            return result;
        };
        new_ids[i] = id;
    }

    const prev_ids = player.bigSceneLineup();
    var sync: ext.BigSceneSync = .{ .is_team_replaced = true };
    for (prev_ids) |id_opt| {
        const id = id_opt orelse continue;
        try sync.scene_avatar_list.append(arena, .{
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
            try sync.scene_avatar_list.append(arena, .{
                .avatar_id = id,
                .source = 1,
                .cur_state = 1,
                .cur_hp = 100,
                .operation = 3,
            });
        }
        const avatar = player.avatar(@fromBackingInt(id)).?;
        try sync.cur_scene_avatar_list.append(arena, .{
            .avatar_id = id,
            .source = 1,
            .cur_state = 1,
            .cur_hp = 100,
            .operation = 0,
            .unit = try battle.packUnit(arena, assets, player, avatar),
        });
    }

    try result.emit(arena, 0, ext.PlayerSyncScNotify{
        .misc = .{ .player_accessory = .{
            .control_guise_avatar_id = player.effectiveGuiseId(),
            .control_guise_avatar_skin_id = @backingInt(player.basic.guise_skin_id),
        } },
        .big_scene = sync,
    });
    try result.success(arena, packet_id);

    const next_bs: Player.BigScene = .{
        .cur_floor_id = player.big_scene.cur_floor_id,
        .position = player.big_scene.position,
        .rotation = player.big_scene.rotation,
        .lineup_1 = if (new_ids[0]) |id| @fromBackingInt(id) else .none,
        .lineup_2 = if (new_ids[1]) |id| @fromBackingInt(id) else .none,
        .lineup_3 = if (new_ids[2]) |id| @fromBackingInt(id) else .none,
    };
    if (!std.meta.eql(player.big_scene, next_bs)) {
        player.big_scene = next_bs;
        edit.needs_save.* = true;
    }
    return result;
}

fn handleEnterFloor(arena: Allocator, assets: *const Assets, edit: Player.Edit, session: *Session, body: []const u8, packet_id: u32) !Result {
    const request = try decode(ext.EnterFloorCsReq, arena, body);
    const player = edit.player;
    var result: Result = .{};
    const floor = assets.world.findFloor(request.floor_id) orelse {
        try result.fail(arena, packet_id, .scene_not_found);
        return result;
    };
    const rbp = request.rollback_point orelse {
        try result.fail(arena, packet_id, .invalid_request_data);
        return result;
    };
    const pos = rbp.position orelse {
        try result.fail(arena, packet_id, .invalid_request_data);
        return result;
    };
    const rot = rbp.rotation orelse {
        try result.fail(arena, packet_id, .invalid_request_data);
        return result;
    };

    var draft = player.*;
    draft.big_scene.cur_floor_id = request.floor_id;
    draft.big_scene.position = .{ .x = pos.x, .y = pos.y, .z = pos.z };
    draft.big_scene.rotation = .{ .x = rot.x, .y = rot.y, .z = rot.z };

    try result.emit(arena, 0, packEnterFloor(&draft, floor));
    try result.success(arena, packet_id);

    if (!std.meta.eql(player.big_scene, draft.big_scene)) edit.needs_save.* = true;
    player.big_scene = draft.big_scene;
    session.view_objects = null;
    return result;
}

fn handleEnterFloorDone(arena: Allocator, assets: *const Assets, player: *const Player, session: *Session, body: []const u8, packet_id: u32) !Result {
    _ = try decode(ext.EnterFloorDoneCsReq, arena, body);
    var result: Result = .{};
    if (session.view_objects != null or player.big_scene.cur_floor_id == 0) {
        try result.fail(arena, packet_id, .scene_not_right);
        return result;
    }
    const floor = assets.world.findFloor(player.big_scene.cur_floor_id) orelse {
        try result.fail(arena, packet_id, .scene_not_right);
        return result;
    };
    var vo: Session.ViewObjects = .{};
    vo.init(floor.group_ids);
    const p = player.big_scene.position;
    vo.activateNear(&assets.world, .{ p.x, p.y, p.z });

    var master_appear: ext.SceneEntityAppearScNotify = .{ .appear_type = 1, .param = 0 };
    try master_appear.entity_list.append(arena, .{
        .entity_id = vo.master_entity_id,
        .position = .{ .x = p.x, .y = p.y, .z = p.z },
        .rotation = .{},
        .entity = .{ .Avatar = .{ .avatar_id = @intCast(player.controlBigSceneAvatarId()) } },
    });
    try result.emit(arena, 0, master_appear);
    try emitActivatedGroups(arena, &assets.world, &vo, &result);
    try result.success(arena, packet_id);

    session.view_objects = vo;
    return result;
}

fn handleActiveRollbackPoint(arena: Allocator, edit: Player.Edit, body: []const u8, packet_id: u32) !Result {
    const request = try decode(ext.ActiveRollbackPointCsReq, arena, body);
    const player = edit.player;
    var result: Result = .{};
    const rbp = request.rollback_point orelse {
        try result.fail(arena, packet_id, .invalid_request_data);
        return result;
    };
    const pos = rbp.position orelse {
        try result.fail(arena, packet_id, .invalid_request_data);
        return result;
    };
    const rot = rbp.rotation orelse {
        try result.fail(arena, packet_id, .invalid_request_data);
        return result;
    };
    const next_pos: Player.IntVec3 = .{ .x = pos.x, .y = pos.y, .z = pos.z };
    const next_rot: Player.IntVec3 = .{ .x = rot.x, .y = rot.y, .z = rot.z };
    try result.success(arena, packet_id);

    if (!std.meta.eql(player.big_scene.position, next_pos) or !std.meta.eql(player.big_scene.rotation, next_rot)) {
        player.big_scene.position = next_pos;
        player.big_scene.rotation = next_rot;
        edit.needs_save.* = true;
    }
    return result;
}

fn handleSceneEntityMove(arena: Allocator, assets: *const Assets, session: *Session, body: []const u8, packet_id: u32) !Result {
    const request = try decode(ext.SceneEntityMoveCsReq, arena, body);
    var result: Result = .{};
    const vo = if (session.view_objects) |*ptr| ptr else {
        try result.fail(arena, packet_id, .scene_not_right);
        return result;
    };
    var draft_vo = vo.*;
    if (request.entity_motion) |motion| {
        const pos = motion.position orelse {
            try result.fail(arena, packet_id, .invalid_request_data);
            return result;
        };
        if (motion.entity_id == draft_vo.master_entity_id) {
            draft_vo.activateNear(&assets.world, .{ pos.x, pos.y, pos.z });
        }
    }
    for (request.motion_list.items) |motion| {
        const pos = motion.position orelse {
            try result.fail(arena, packet_id, .invalid_request_data);
            return result;
        };
        if (motion.entity_id == draft_vo.master_entity_id) {
            draft_vo.activateNear(&assets.world, .{ pos.x, pos.y, pos.z });
        }
    }
    try emitActivatedGroups(arena, &assets.world, &draft_vo, &result);
    try result.success(arena, packet_id);
    vo.* = draft_vo;
    return result;
}

fn emitActivatedGroups(arena: Allocator, world: *const World, vo: *Session.ViewObjects, result: *Result) !void {
    const activated = vo.flushPendingGroups();
    if (activated.len == 0) return;

    var creates: ext.GroupMemberCreateScNotify = .{};
    for (activated) |gid| {
        const group = world.findGroup(gid) orelse continue;
        for (group.gadget_config_ids) |cid| {
            try creates.group_member_list.append(arena, .{ .group_id = gid, .config_id = cid });
        }
        for (group.monster_config_ids) |cid| {
            try creates.group_member_list.append(arena, .{ .group_id = gid, .config_id = cid });
        }
    }
    try result.emit(arena, 0, creates);

    for (activated) |gid| {
        const group = world.findGroup(gid) orelse continue;
        var member_cids: std.ArrayList(u32) = .empty;
        try member_cids.appendSlice(arena, group.gadget_config_ids);
        try member_cids.appendSlice(arena, group.monster_config_ids);
        try result.emit(arena, 0, ext.GroupOrderReadyScNotify{ .group_info = .{
            .group_id = gid,
            .member_config_id_list = member_cids,
            .reason = .{ .group_order_reason = 1 },
        } });
    }

    var batch: ext.SceneEntityAppearScNotify = .{ .appear_type = 1, .param = 0 };
    const batch_limit = 128;
    for (activated) |gid| {
        const group = world.findGroup(gid) orelse continue;
        for (group.gadget_config_ids, group.gadget_ids, group.gadget_positions) |cid, gadget_id, pos| {
            var vars: std.ArrayList(ext.StringIntEntry) = .empty;
            try vars.append(arena, .{ .key = "OpenType", .value = 0 });
            try batch.entity_list.append(arena, .{
                .entity_id = vo.nextEntityId(.gadget),
                .group_id = gid,
                .config_id = cid,
                .position = .{ .x = pos.x, .y = pos.y, .z = pos.z },
                .rotation = .{ .y = pos.euler_y },
                .member_variables = vars,
                .entity = .{ .Gadget = .{ .gadget_id = gadget_id } },
            });
            if (batch.entity_list.items.len >= batch_limit) {
                try result.emit(arena, 0, batch);
                batch.entity_list.clearRetainingCapacity();
            }
        }
        for (group.monster_config_ids, group.monster_ids, group.monster_positions) |cid, monster_id, pos| {
            try batch.entity_list.append(arena, .{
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

fn handleTraining(arena: Allocator, assets: *const Assets, player: *const Player, body: []const u8, packet_id: u32) !Result {
    const request = try decode(pb.StartTrainingQuestCsReq, arena, body);
    var result: Result = .{};
    const scene = trainingScene(arena, assets.free_training, player, request) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => {
            std.log.warn("Training entry rejected: quest={d}, reason={t}", .{ request.quest_id, err });
            try result.fail(arena, packet_id, if (err == error.UnsupportedTraining) .quest_not_found else .avatar_param_error);
            return result;
        },
    };
    try result.emit(arena, 0, scene);
    try result.success(arena, packet_id);
    return result;
}

fn handleHadalStart(arena: Allocator, assets: *const Assets, player: *const Player, session: *Session, body: []const u8, packet_id: u32) !Result {
    const request = try decode(pb.StartHadalZoneBattleCsReq, arena, body);
    var result: Result = .{};
    const st = hadal.stage(assets, request.zone_id, request.layer_index, request.room_index) catch |err| {
        std.log.warn("Battle entry rejected: zone={d}, layer={d}, reason={t}", .{ request.zone_id, request.layer_index, err });
        try result.emit(arena, packet_id, pb.StartHadalZoneBattleScRsp{ .retcode = 1 });
        return result;
    };
    if (request.first_room_avatar_id_list.items.len == 0 and request.second_room_avatar_id_list.items.len == 0) {
        try result.emit(arena, packet_id, pb.StartHadalZoneBattleScRsp{ .retcode = 1 });
        return result;
    }
    if (request.first_room_avatar_id_list.items.len > 3 or request.second_room_avatar_id_list.items.len > 3) {
        try result.emit(arena, packet_id, pb.StartHadalZoneBattleScRsp{ .retcode = 1 });
        return result;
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
            try result.emit(arena, packet_id, pb.StartHadalZoneBattleScRsp{ .retcode = 1 });
            return result;
        },
    };
    try result.emit(arena, 0, notify);
    try result.emit(arena, packet_id, pb.StartHadalZoneBattleScRsp{});
    session.cur_battle = .init(options);
    return result;
}

fn handleHadalRetry(arena: Allocator, assets: *const Assets, player: *const Player, session: *Session, body: []const u8, packet_id: u32) !Result {
    _ = try decode(pb.RestartHadalZoneBattleCsReq, arena, body);
    var result: Result = .{};
    const current = session.cur_battle orelse {
        try result.emit(arena, packet_id, pb.RestartHadalZoneBattleScRsp{ .retcode = ext.Retcode.dungeon_no_retry.int() });
        return result;
    };
    const notify = buildHadalEnterNotify(arena, assets, player, &current.options) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => {
            try result.emit(arena, packet_id, pb.RestartHadalZoneBattleScRsp{ .retcode = ext.Retcode.avatar_param_error.int() });
            return result;
        },
    };
    try result.emit(arena, 0, notify);
    try result.emit(arena, packet_id, pb.RestartHadalZoneBattleScRsp{});
    session.cur_battle = .init(current.options);
    return result;
}

fn handleHadalStatEndRoom(arena: Allocator, session: *Session, body: []const u8, packet_id: u32) !Result {
    const request = try decode(ext.HadalStatEndRoomCsReq, arena, body);
    var result: Result = .{};
    const fight_result = request.result orelse {
        try result.fail(arena, packet_id, .invalid_request_data);
        return result;
    };
    const record = fight_result.battle_data_record orelse {
        try result.fail(arena, packet_id, .invalid_request_data);
        return result;
    };
    const current = if (session.cur_battle) |*ptr| ptr else {
        try result.fail(arena, packet_id, .dungeon_not_found);
        return result;
    };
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
        summary.appendAvatar(.{
            .id = member.avatar_id,
            .damage = member.damage,
            .stun = member.stun,
            .anomaly = member.element_abnormal_accumulation,
            .recover = member.recover,
            .shield = member.shield,
        }) catch {
            try result.fail(arena, packet_id, .avatar_param_error);
            return result;
        };
    }
    current.appendRoom(summary) catch {
        try result.fail(arena, packet_id, .scene_not_right);
        return result;
    };
    try result.success(arena, packet_id);
    return result;
}

fn handleEndBattle(arena: Allocator, assets: *const Assets, session: *Session, body: []const u8, packet_id: u32) !Result {
    const request = try decode(ext.EndBattleCsReq, arena, body);
    var result: Result = .{};
    if (request.fight_result) |fight_result| if (session.cur_battle) |current| {
        const layer_info = assets.findLayerInfo(current.options.layer_id) orelse {
            try result.fail(arena, packet_id, .scene_not_right);
            return result;
        };
        var record_map: std.ArrayList(ext.BattleDataRecordMapEntry) = .empty;
        for (current.roomSlice(), 0..) |room, room_idx| {
            if (room_idx >= layer_info.layer_room_ids.len) {
                try result.fail(arena, packet_id, .scene_not_right);
                return result;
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
        try result.emit(arena, 0, ext.DungeonQuestFinishedScNotify{
            .quest_id = current.options.quest_id,
            .rank = if (fight_result.result > 0) 4 else 0,
            .result = @bitCast(fight_result.result),
            .avatar_contribution_list = contribs,
            .dungeon_summary = .{ .hadal_summary = .{ .battle_data_record_map = record_map } },
        });
    };
    try result.emit(arena, packet_id, pb.EndBattleScRsp{ .fight_settle = .{} });
    return result;
}

fn handleEnterWorld(arena: Allocator, assets: *const Assets, player: *const Player, session: *Session, body: []const u8, packet_id: u32, use_dummy_ack: bool) !Result {
    if (use_dummy_ack) {
        _ = try decode(pb.LeaveCurSceneCsReq, arena, body);
    } else {
        _ = try decode(pb.EnterWorldCsReq, arena, body);
    }
    var result: Result = .{};
    if (player.big_scene.cur_floor_id != 0) if (assets.world.findFloor(player.big_scene.cur_floor_id)) |floor| {
        try result.emit(arena, 0, packEnterFloor(player, floor));
        session.view_objects = null;
        if (use_dummy_ack) {
            try result.success(arena, packet_id);
        } else {
            try result.emit(arena, packet_id, pb.EnterWorldScRsp{});
        }
        return result;
    };
    try result.emit(arena, 0, try packScene(arena, assets, player, &player.hall));
    if (use_dummy_ack) {
        try result.success(arena, packet_id);
    } else {
        try result.emit(arena, packet_id, pb.EnterWorldScRsp{});
    }
    return result;
}

fn handleEnterSection(arena: Allocator, assets: *const Assets, edit: Player.Edit, session: *Session, body: []const u8, packet_id: u32) !Result {
    const request = try decode(pb.EnterSectionCsReq, arena, body);
    const player = edit.player;
    var result: Result = .{};
    if (assets.findSection(request.section_id) == null or request.transform_id.len > 127 or !std.unicode.utf8ValidateSlice(request.transform_id)) {
        try result.fail(arena, packet_id, .scene_not_found);
        return result;
    }
    const next: Player.Hall = .{
        .section_id = @fromBackingInt(@intCast(request.section_id)),
        .transform_id = try edit.allocator.dupe(u8, request.transform_id),
    };
    errdefer edit.allocator.free(next.transform_id);
    try result.emit(arena, 0, try packScene(arena, assets, player, &next));
    try result.success(arena, packet_id);
    if (player.hall.section_id != next.section_id or player.hall.transform != null or !std.mem.eql(u8, player.hall.transform_id, next.transform_id) or player.big_scene.cur_floor_id != 0) {
        edit.needs_save.* = true;
    }
    edit.allocator.free(player.hall.transform_id);
    player.hall = next;
    player.big_scene.cur_floor_id = 0;
    session.view_objects = null;
    return result;
}

fn handleSavePos(arena: Allocator, assets: *const Assets, edit: Player.Edit, body: []const u8, packet_id: u32) !Result {
    const request = try decode(pb.SavePosInMainCityCsReq, arena, body);
    const player = edit.player;
    var result: Result = .{};
    var next: ?Player.Transform = null;
    if (request.real_save) {
        if (assets.findSection(request.section_id) == null) {
            try result.fail(arena, packet_id, .scene_not_found);
            return result;
        }
        if (request.section_id == @backingInt(player.hall.section_id)) if (request.position) |transform| {
            if (transform.position.items.len != 3 or transform.rotation.items.len != 3) {
                try result.fail(arena, packet_id, .invalid_request_data);
                return result;
            }
            for (transform.position.items) |value| if (!std.math.isFinite(value)) {
                try result.fail(arena, packet_id, .invalid_request_data);
                return result;
            };
            for (transform.rotation.items) |value| if (!std.math.isFinite(value)) {
                try result.fail(arena, packet_id, .invalid_request_data);
                return result;
            };
            next = .{
                .position = .{ .x = transform.position.items[0], .y = transform.position.items[1], .z = transform.position.items[2] },
                .rotation = .{ .x = transform.rotation.items[0], .y = transform.rotation.items[1], .z = transform.rotation.items[2] },
            };
        };
    }
    try result.success(arena, packet_id);
    if (next) |transform| {
        if (player.hall.transform == null or !std.meta.eql(player.hall.transform.?, transform)) edit.needs_save.* = true;
        edit.allocator.free(player.hall.transform_id);
        player.hall.transform_id = "";
        player.hall.transform = transform;
    }
    return result;
}

fn handleModCityTime(arena: Allocator, assets: *const Assets, edit: Player.Edit, session: *Session, body: []const u8, packet_id: u32) !Result {
    const request = try decode(pb.ModMainCityTimeCsReq, arena, body);
    const player = edit.player;
    var result: Result = .{};
    if (request.time_period < 1 or request.time_period > 4) {
        try result.fail(arena, packet_id, .invalid_request_data);
        return result;
    }
    const previous_period = timePeriodFromMinutes(player.city_time.minutes);
    if (request.time_period == previous_period) {
        try result.fail(arena, packet_id, .forbid_mod_time);
        return result;
    }
    const next: Player.CityTime = .{
        .minutes = request.time_period * 360,
        .day = if (request.time_period < previous_period) (player.city_time.day + 1) % 7 else player.city_time.day,
    };
    var draft = player.*;
    draft.city_time = next;

    if (player.big_scene.cur_floor_id != 0) if (assets.world.findFloor(player.big_scene.cur_floor_id)) |floor| {
        try result.emit(arena, 0, packEnterFloor(&draft, floor));
        session.view_objects = null;
        try result.success(arena, packet_id);
        player.city_time = next;
        edit.needs_save.* = true;
        return result;
    };

    try result.emit(arena, 0, pb.HallRefreshScNotify{
        .force_refresh = true,
        .section_id = @backingInt(player.hall.section_id),
        .scene_time_in_minutes = next.minutes,
        .day_of_week = next.day,
        .control_avatar_id = @backingInt(player.basic.control_avatar_id),
        .control_guise_avatar_id = player.effectiveGuiseId(),
        .npc_list = try packHallNpcs(arena, assets, @backingInt(player.hall.section_id)),
    });
    try result.success(arena, packet_id);
    player.city_time = next;
    edit.needs_save.* = true;
    return result;
}

fn timePeriodFromMinutes(minutes: u32) u32 {
    if (minutes == 0 or minutes >= 1440) return 4;
    return minutes / 360;
}

fn wireMinutes(minutes: u32) u32 {
    return if (minutes == 0) 1440 else minutes;
}

fn handleInteract(arena: Allocator, assets: *const Assets, player: *const Player, body: []const u8, packet_id: u32) !Result {
    const request = try decode(pb.InteractWithUnitCsReq, arena, body);
    var result: Result = .{};
    var notification: pb.SectionEventScNotify = .{ .section_id = @backingInt(player.hall.section_id) };

    if (assets.interacts.find(@bitCast(request.interact_id))) |event| {
        for (event.actions) |action| switch (action) {
            .switch_section => |change| try notification.action_list.append(arena, .{
                .action_type = .ActionType_SWITCH_SECTION,
                .body = try codec.encodeAlloc(.stable, arena, codec.stable.ActionSwitchSection{
                    .section_id = change.section_id,
                    .transform_id = change.transform_id,
                    .camera_x = change.camera_x,
                    .camera_y = change.camera_y,
                }),
            }),
            .open_ui => |change| try notification.action_list.append(arena, .{
                .action_type = .ActionType_OPEN_UI,
                .body = try codec.encodeAlloc(.stable, arena, codec.stable.ActionOpenUi{
                    .ui = change.ui,
                    .store_template_id = change.store_template_id,
                }),
            }),
            .create_npc, .change_interact => return error.UnsupportedInteraction,
        };
        try result.emit(arena, 0, notification);
        try result.success(arena, packet_id);
        return result;
    }

    for (ui_targets) |entry| if (entry.interact_id == request.interact_id) {
        try notification.action_list.append(arena, .{
            .action_type = .ActionType_OPEN_UI,
            .body = try codec.encodeAlloc(.stable, arena, codec.stable.ActionOpenUi{
                .ui = entry.ui,
                .store_template_id = entry.store_id,
            }),
        });
        try result.emit(arena, 0, notification);
        try result.success(arena, packet_id);
        return result;
    };

    for (section_switch_targets) |entry| if (entry.interact_id == request.interact_id) {
        try notification.action_list.append(arena, .{
            .action_type = .ActionType_SWITCH_SECTION,
            .body = try codec.encodeAlloc(.stable, arena, codec.stable.ActionSwitchSection{
                .section_id = entry.section_id,
                .transform_id = entry.transform,
            }),
        });
        try result.emit(arena, 0, notification);
        try result.success(arena, packet_id);
        return result;
    };

    if (request.interact_id == teleport_ui_interact_id) {
        try notification.action_list.append(arena, .{
            .action_type = @fromBackingInt(81),
            .body = try codec.encodeAlloc(.main, arena, ext.ActionShowTeleportUi{}),
        });
        try result.emit(arena, 0, notification);
        try result.success(arena, packet_id);
        return result;
    }

    try notification.action_list.append(arena, .{
        .action_type = @fromBackingInt(8),
        .body = try codec.encodeAlloc(.main, arena, ext.ConfigShowTip{ .tip_id = fallback_tip_id }),
    });
    try result.emit(arena, 0, notification);
    try result.success(arena, packet_id);
    return result;
}

fn cmd(comptime T: type) u16 {
    if (@hasDecl(T, "cmd_id")) return T.cmd_id;
    return codec.cmdId(T).?;
}

fn decode(comptime T: type, arena: Allocator, body: []const u8) !T {
    var reader: std.Io.Reader = .fixed(body);
    return codec.decode(.main, T, arena, &reader);
}

pub fn packWeapon(weapon: Player.Weapon) pb.WeaponInfo {
    return .{
        .uid = @backingInt(weapon.uid),
        .id = @backingInt(weapon.id),
        .level = weapon.level,
        .star = weapon.star,
        .refine_level = weapon.refine,
    };
}

pub fn packDisc(arena: Allocator, equipment: Player.Equipment) !pb.EquipInfo {
    var info: pb.EquipInfo = .{
        .uid = @backingInt(equipment.uid),
        .id = @backingInt(equipment.id),
        .level = equipment.level,
        .star = equipment.star,
    };
    const main: Player.Equipment.Property = if (equipment.properties.items.len == 0) .{} else equipment.properties.items[0];
    try info.propertys.append(arena, .{ .key = main.key, .base_value = main.base_value, .add_value = main.add_value });
    if (equipment.properties.items.len > 1) for (equipment.properties.items[1..]) |property| {
        if (property.key != 0) try info.sub_propertys.append(arena, .{
            .key = property.key,
            .base_value = property.base_value,
            .add_value = property.add_value,
        });
    };
    return info;
}

fn packAvatar(arena: Allocator, avatar: *const Player.Avatar) !pb.AvatarInfo {
    var result: pb.AvatarInfo = .{
        .id = @backingInt(avatar.id),
        .level = avatar.level,
        .exp = avatar.exp,
        .rank = avatar.rank,
        .unlocked_talent_num = avatar.talents,
        .passive_skill_level = avatar.skills.core - 1,
        .cur_weapon_uid = @backingInt(avatar.weapon_uid),
        .is_favorite = avatar.favorite,
        .avatar_skin_id = @backingInt(avatar.skin_id),
        .awake_id = @backingInt(avatar.awakening_id),
        .cur_form_id = @backingInt(avatar.form_id),
        .is_awake_available = avatar.awake_available,
        .is_awake_enabled = avatar.awake_enabled,
        .show_weapon_type = switch (avatar.show_weapon) {
            0 => .LOCKED,
            1 => .HIDE,
            3 => .SHOW,
            else => unreachable,
        },
    };
    for (avatar.skills.values(), 0..) |level, kind| {
        try result.skill_type_level.append(arena, .{ .skill_type = @intCast(kind), .level = level });
    }
    for (0..6) |index| {
        try result.mindscape_tab_state.append(arena, avatar.mindscape_tabs & (@as(u32, 1) << @intCast(index)) != 0);
    }
    for (avatar.equipment.values(), 1..) |uid, slot| if (uid != .none) {
        try result.dressed_equip_list.append(arena, .{ .index = @intCast(slot), .equip_uid = @backingInt(uid) });
    };
    return result;
}

fn packBasic(player: *const Player) ext.SelfBasicInfo {
    return .{
        .level = player.basic.level,
        .nick_name = player.nickname,
        .name_change_times = 1,
        .world_level = 5,
        .avatar_id = @backingInt(player.basic.avatar_id),
        .control_avatar_id = @backingInt(player.basic.control_avatar_id),
        .control_guise_avatar_id = player.effectiveGuiseId(),
    };
}

pub fn finishChange(arena: Allocator, edit: Player.Edit, change: *const AvatarChange, packet_id: ?u32) !Result {
    const player = edit.player;
    const basic = change.basic;
    var result: Result = .{};
    const basic_changed = !std.meta.eql(player.basic, basic);
    const avatars = change.avatars[0..change.count];

    var draft = player.*;
    draft.basic = basic;
    if (avatars.len != 0 or basic_changed or change.accessory != null) {
        var form_changed = false;
        for (avatars) |item| {
            if (item.owner.id == basic.guise_id and item.owner.form_id != item.next.form_id) {
                form_changed = true;
            }
        }
        const effective_guise = blk: {
            const gid = @backingInt(basic.guise_id);
            if (gid != 0) for (avatars) |item| {
                if (@backingInt(item.next.id) == gid and item.next.form_id != .none) {
                    break :blk @backingInt(item.next.form_id);
                }
            };
            break :blk draft.effectiveGuiseId();
        };
        var accessory: pb.PlayerAccessorySync = .{
            .control_guise_avatar_id = effective_guise,
            .control_guise_avatar_skin_id = @backingInt(basic.guise_skin_id),
        };
        if (change.accessory) |item| try accessory.player_accessory_list.append(arena, item);
        var sync: ext.PlayerSyncScNotify = .{ .misc = .{ .player_accessory = accessory } };
        if (basic.control_avatar_id != player.basic.control_avatar_id or
            basic.guise_id != player.basic.guise_id or
            basic.guise_skin_id != player.basic.guise_skin_id or
            form_changed)
        {
            var info = packBasic(&draft);
            info.control_guise_avatar_id = effective_guise;
            sync.self_basic_info = info;
        }
        if (avatars.len != 0) {
            sync.avatar = .{};
            sync.item = .{};
            for (avatars) |a_draft| {
                try appendSyncedAvatar(arena, &sync, &a_draft.next);
            }
        }
        try result.emit(arena, 0, sync);
    }
    if (packet_id) |id| try result.success(arena, id);
    for (avatars) |a_draft| {
        if (!std.meta.eql(a_draft.owner.*, a_draft.next)) edit.needs_save.* = true;
        a_draft.owner.* = a_draft.next;
    }
    if (basic_changed) edit.needs_save.* = true;
    player.basic = basic;
    return result;
}

fn appendSyncedAvatar(arena: Allocator, sync: *ext.PlayerSyncScNotify, avatar: *const Player.Avatar) !void {
    try sync.avatar.?.avatar_list.append(arena, try packAvatar(arena, avatar));
    try sync.item.?.material_list.append(arena, .{
        .id = 20000 + @backingInt(avatar.id) / 10,
        .count = @intCast(avatar.awakening_materials orelse 255),
    });
}

fn appendPartyMember(a: Allocator, package: *pb.DungeonPackageInfo, player: *const Player, id: u32) !*const Player.Avatar {
    const avatar = player.avatar(@fromBackingInt(id)) orelse return error.AvatarNotOwned;
    try package.avatar_list.append(a, try packAvatar(a, avatar));
    if (avatar.weapon_uid.get()) |uid| try package.weapon_list.append(a, packWeapon(player.weapon(uid).?.*));
    for (avatar.equipment.values()) |ref| if (ref.get()) |uid| {
        const disc = player.equip(uid).?;
        try package.equip_list.append(a, try packDisc(a, disc.*));
    };
    return avatar;
}

fn trainingScene(a: Allocator, training: Assets.Training, player: *const Player, request: pb.StartTrainingQuestCsReq) !pb.EnterSceneScNotify {
    if (request.quest_id != training.id) return error.UnsupportedTraining;
    const party = request.avatar_id_list.items;
    if (party.len < 1 or party.len > 3) return error.InvalidPartySize;
    var package: pb.DungeonPackageInfo = .{};
    for (party) |id| _ = try appendPartyMember(a, &package, player, id);
    return .{
        .scene = .{
            .scene_type = 3,
            .play_type = 290,
            .enemy_property_scale = 19,
            .scene_id = training.battle_event_id,
            .fight_scene_data = .{ .scene_reward = .{}, .scene_perform = .{} },
        },
        .dungeon = .{ .quest_id = training.id, .dungeon_package_info = package },
    };
}

fn buildHadalEnterNotify(a: Allocator, assets: *const Assets, player: *const Player, options: *const Session.HadalOptions) !pb.EnterSceneScNotify {
    var package: pb.DungeonPackageInfo = .{};
    var dungeon: pb.DungeonInfo = .{ .quest_id = options.quest_id, .quest_type = 13 };
    try dungeon.buddy_list.append(a, .{ .buddy_id = assets.buddies[0].id, .type = .ASSISTING });

    for ([_][]const u32{ options.first_room_avatars.slice(), options.second_room_avatars.slice() }, [_]u32{ options.first_room_buddy_id, options.second_room_buddy_id }) |room, buddy_id| {
        for (room) |id| {
            const avatar = try appendPartyMember(a, &package, player, id);
            try dungeon.avatar_list.append(a, try battle.packUnit(a, assets, player, avatar));
        }
        if (buddy_id != 0) {
            for (player.buddies.items) |buddy| {
                if (@backingInt(buddy.id) == buddy_id) break;
            } else return error.BuddyNotOwned;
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

fn packTeam(a: Allocator, index: usize, team: Player.QuickTeam) !pb.QuickTeam {
    var packed_team: pb.QuickTeam = .{ .slot = @intCast(index + 1), .name = team.name };
    for ([_]Player.AvatarId{ team.first, team.second, team.third }) |id| {
        try packed_team.avatar_list.append(a, .{ .avatar_id = @backingInt(id) });
    }
    if (team.buddy != .none) try packed_team.buddy_list.append(a, .{ .buddy_id = @backingInt(team.buddy) });
    return packed_team;
}

fn handleTeam(arena: Allocator, edit: Player.Edit, request: anytype, request_packet_id: u32) !Result {
    return editTeams(arena, edit, request, request_packet_id) catch |err| switch (err) {
        error.InvalidTeam => {
            var result: Result = .{};
            std.log.warn("Quick team rejected: cmd={d}, invalid slot, name or member count", .{cmd(@TypeOf(request))});
            try result.fail(arena, request_packet_id, .invalid_request_data);
            return result;
        },
        else => return err,
    };
}

fn editTeams(a: Allocator, edit: Player.Edit, request: anytype, packet_id: u32) !Result {
    const player = edit.player;
    const owner = edit.allocator;
    var drafts: [Player.QuickTeam.slots]?Player.QuickTeam = @splat(null);
    var sync: pb.QuickTeamSync = .{};
    const slots = if (@TypeOf(request) == pb.QuickTeamEditCsReq)
        (request.quick_team orelse return error.InvalidTeam).quick_team_list.items
    else
        &[_]pb.QuickTeam{.{ .slot = request.slot, .name = request.name }};
    for (slots) |entry| {
        if (entry.slot < 1 or entry.slot > drafts.len or !Player.QuickTeam.validName(entry.name)) return error.InvalidTeam;
        const index = entry.slot - 1;
        var next = player.teamAt(index);
        if (@TypeOf(request) == pb.QuickTeamEditCsReq) {
            if (entry.avatar_list.items.len > 3 or entry.buddy_list.items.len > 1) return error.InvalidTeam;
            var ids: [3]Player.AvatarId = @splat(.none);
            for (entry.avatar_list.items, 0..) |avatar, i| ids[i] = @fromBackingInt(avatar.avatar_id);
            next = .{
                .first = ids[0],
                .second = ids[1],
                .third = ids[2],
                .buddy = if (entry.buddy_list.items.len == 1) @fromBackingInt(entry.buddy_list.items[0].buddy_id) else .none,
            };
        }
        next.name = entry.name;
        drafts[index] = next;
        try sync.quick_team_list.append(a, try packTeam(a, index, next));
    }
    var result: Result = .{};
    if (slots.len != 0) try result.emit(a, 0, ext.PlayerSyncScNotify{ .misc = .{
        .quick_team = sync,
        .player_accessory = .{
            .control_guise_avatar_id = player.effectiveGuiseId(),
            .control_guise_avatar_skin_id = @backingInt(player.basic.guise_skin_id),
        },
    } });
    try result.success(a, packet_id);
    var names: [Player.QuickTeam.slots]?[]const u8 = @splat(null);
    errdefer for (names) |name| if (name) |bytes| owner.free(bytes);
    var length = player.quick_teams.items.len;
    for (&drafts, 0..) |*draft, i| if (draft.*) |*team| {
        const old = player.teamAt(i);
        if (std.mem.eql(u8, old.name, team.name)) {
            team.name = old.name;
            if (std.meta.eql(old, team.*)) {
                draft.* = null;
                continue;
            }
        } else {
            names[i] = try owner.dupe(u8, team.name);
            team.name = names[i].?;
        }
        length = @max(length, i + 1);
    };
    try player.quick_teams.ensureTotalCapacity(owner, length);
    while (player.quick_teams.items.len < length) player.quick_teams.appendAssumeCapacity(.{});
    for (drafts, 0..) |draft, i| if (draft) |team| {
        if (names[i] != null) owner.free(player.quick_teams.items[i].name);
        player.quick_teams.items[i] = team;
        edit.needs_save.* = true;
    };
    return result;
}

fn handleModPostGirl(
    arena: Allocator,
    assets: *const Assets,
    edit: Player.Edit,
    body: []const u8,
    packet_id: u32,
) !Result {
    const request = try decode(ext.ModPostGirlCsReq, arena, body);
    const ids = request.show_post_girl_id_list.items;
    var result: Result = .{};
    if (ids.len == 0 or ids.len > assets.post_girls.len) {
        std.log.warn("Post girl change rejected: count={d}", .{ids.len});
        try result.fail(arena, packet_id, .invalid_request_data);
        return result;
    }
    for (ids, 0..) |id, idx| {
        if (assets.findPostGirl(id) == null) {
            std.log.warn("Post girl change rejected: unknown id={d}", .{id});
            try result.fail(arena, packet_id, .invalid_request_data);
            return result;
        }
        for (ids[0..idx]) |prev| if (prev == id) {
            std.log.warn("Post girl change rejected: duplicate id={d}", .{id});
            try result.fail(arena, packet_id, .invalid_request_data);
            return result;
        };
    }

    var synced_ids: std.ArrayList(u32) = .empty;
    try synced_ids.appendSlice(arena, ids);
    try result.emit(arena, 0, ext.PlayerSyncScNotify{ .misc = .{
        .post_girl = .{
            .show_post_girl_id_list = synced_ids,
            .post_girl_random_toggle = request.post_girl_random_toggle,
        },
    } });
    try result.success(arena, packet_id);

    const player = edit.player;
    const changed = !std.mem.eql(u32, player.post_girl.show_ids.items, ids) or
        player.post_girl.random_toggle != request.post_girl_random_toggle;
    if (changed) {
        try player.post_girl.show_ids.ensureTotalCapacity(edit.allocator, ids.len);
        player.post_girl.show_ids.clearRetainingCapacity();
        player.post_girl.show_ids.appendSliceAssumeCapacity(ids);
        player.post_girl.random_toggle = request.post_girl_random_toggle;
        edit.needs_save.* = true;
    }
    return result;
}

fn packMisc(arena: Allocator, assets: *const Assets, player: *const Player) !pb.MiscData {
    var unlocks: std.ArrayList(i32) = .empty;
    for (assets.unlocks) |entry| try unlocks.append(arena, std.math.cast(i32, entry.id) orelse return error.InvalidTemplate);
    var teleports: std.ArrayList(i32) = .empty;
    for (assets.teleports) |entry| try teleports.append(arena, std.math.cast(i32, entry.teleport_id) orelse return error.InvalidTemplate);
    var post_girls: std.ArrayList(pb.PostGirlItem) = .empty;
    for (assets.post_girls) |entry| try post_girls.append(arena, .{ .id = entry.id });
    var show_post_girls: std.ArrayList(u32) = .empty;
    if (player.post_girl.show_ids.items.len != 0) {
        try show_post_girls.appendSlice(arena, player.post_girl.show_ids.items);
    } else if (assets.findPostGirl(Player.default_post_girl_id) != null) {
        try show_post_girls.append(arena, Player.default_post_girl_id);
    } else if (assets.post_girls.len != 0) {
        try show_post_girls.append(arena, assets.post_girls[0].id);
    }
    var accessories: std.ArrayList(pb.PlayerAccessoryInfo) = .empty;
    try accessories.append(arena, .{ .avatar_id = 2011, .avatar_skin_id = @backingInt(player.basic.wise_skin_id) });
    try accessories.append(arena, .{ .avatar_id = 2021, .avatar_skin_id = @backingInt(player.basic.belle_skin_id) });
    var teams: std.ArrayList(pb.QuickTeam) = .empty;
    for (0..Player.QuickTeam.slots) |i| try teams.append(arena, try packTeam(arena, i, player.teamAt(i)));
    return .{
        .unlock = .{ .unlocked_list = unlocks },
        .teleport = .{ .unlocked_list = teleports },
        .post_girl = .{
            .post_girl_random_toggle = player.post_girl.random_toggle,
            .post_girl_item_list = post_girls,
            .show_post_girl_id_list = show_post_girls,
        },
        .business_card = .{},
        .quick_team = .{ .quick_team_list = teams },
        .player_accessory = .{
            .control_guise_avatar_id = player.effectiveGuiseId(),
            .control_guise_avatar_skin_id = @backingInt(player.basic.guise_skin_id),
            .player_accessory_list = accessories,
        },
    };
}

fn packEnterFloor(player: *const Player, floor: *const World.Floor) ext.EnterFloorScNotify {
    const pos: ext.Vector3 = .{ .x = player.big_scene.position.x, .y = player.big_scene.position.y, .z = player.big_scene.position.z };
    const rot: ext.Vector3 = .{ .x = player.big_scene.rotation.x, .y = player.big_scene.rotation.y, .z = player.big_scene.rotation.z };
    return .{
        .pos = pos,
        .floor_position = .{ .player_position = pos, .player_rotation = rot },
        .rollback_point = .{ .position = pos, .rotation = rot },
        .scene_id = floor.scene_config_id,
        .floor_id = floor.id,
        .day_of_week = player.city_time.day,
        .time_in_minutes = wireMinutes(player.city_time.minutes),
        .control_entity = .{
            .position = pos,
            .rotation = .{},
            .entity = .{ .Avatar = .{ .avatar_id = @intCast(player.controlBigSceneAvatarId()) } },
        },
    };
}

fn packScene(arena: Allocator, assets: *const Assets, player: *const Player, hall: *const Player.Hall) !pb.EnterSceneScNotify {
    var position: ?pb.Transform = null;
    if (hall.transform) |transform| position = .{
        .position = .fromOwnedSlice(try arena.dupe(f64, &transform.position.values())),
        .rotation = .fromOwnedSlice(try arena.dupe(f64, &transform.rotation.values())),
    };
    return .{ .scene = .{
        .scene_type = 1,
        .hall_scene_data = .{
            .section_id = @backingInt(hall.section_id),
            .position = position,
            .transform_id = hall.transform_id,
            .scene_time_in_minutes = wireMinutes(player.city_time.minutes),
            .day_of_week = player.city_time.day,
            .control_avatar_id = @backingInt(player.basic.control_avatar_id),
            .control_guise_avatar_id = player.effectiveGuiseId(),
            .npc_list = try packHallNpcs(arena, assets, @backingInt(hall.section_id)),
        },
    } };
}

fn packHallNpcs(arena: Allocator, assets: *const Assets, section_id: u32) !std.ArrayList(pb.NpcInfo) {
    var npcs: std.ArrayList(pb.NpcInfo) = .empty;
    if (assets.main_city.find(section_id)) |event| {
        for (event.actions) |action| switch (action) {
            .create_npc => |id| {
                const object = assets.findObject(id).?;
                var npc: pb.NpcInfo = .{ .npc_id = id, .is_active = true };
                if (object.default_interact_id != 0) {
                    try npc.interacts_info.append(arena, .{ .key = object.default_interact_id, .value = try packInteract(arena, object.tag_id, object.name) });
                }
                try npcs.append(arena, npc);
            },
            .change_interact => |change| {
                for (npcs.items) |*npc| if (npc.npc_id == change.tag_id) {
                    npc.interacts_info.clearRetainingCapacity();
                    const obj = assets.findObject(change.tag_id).?;
                    try npc.interacts_info.append(arena, .{ .key = change.interact_id, .value = try packInteract(arena, obj.tag_id, obj.name) });
                    break;
                };
            },
            .switch_section, .open_ui => unreachable,
        };
    }
    for (assets.default_npcs) |entry| {
        if (entry.section_id != section_id) continue;
        const already_present = for (npcs.items) |npc| {
            if (npc.npc_id == entry.tag_id) break true;
        } else false;
        if (already_present) continue;
        var npc: pb.NpcInfo = .{ .npc_id = entry.tag_id, .is_active = true };
        if (entry.interact_id != 0) {
            const name = if (assets.findObject(entry.tag_id)) |obj| obj.name else "";
            try npc.interacts_info.append(arena, .{ .key = entry.interact_id, .value = try packInteract(arena, entry.tag_id, name) });
        }
        try npcs.append(arena, npc);
    }
    return npcs;
}

fn packInteract(arena: Allocator, tag_id: u32, name: []const u8) !pb.InteractInfo {
    var targets: std.ArrayList(pb.InteractTarget) = .empty;
    try targets.append(arena, .InteractTarget_NPC);
    return .{
        .tag_id = std.math.cast(i32, tag_id) orelse return error.InvalidTemplate,
        .name = name,
        .interact_target_list = targets,
        .scale_x = 1,
        .scale_y = 1,
        .scale_z = 1,
        .scale_w = 1,
        .scale_r = 1,
    };
}
