// SPDX-License-Identifier: AGPL-3.0-only

//! 3.4.5 protobuf extensions and additional message descriptors consumed alongside `protocol.pb.main`.
// Descriptors derived from CNBetaWin3.4.5 protobuf definitions. Modified 2026-11 by Antiony043 (Pyrois).

const std = @import("std");
const codec = @import("protocol").pb;
const pb = codec.main;
const FieldDesc = codec.FieldDesc;

pub const Retcode = enum(i32) {
    succ = 0,
    invalid_request_data = 22,
    quest_not_found = 1400,
    avatar_param_error = 1408,
    avatar_invalid_dress_index = 1459,
    avatar_dress_index_not_equipped = 1460,
    avatar_no_weapon = 1462,
    item_not_found = 1505,
    scene_not_found = 1800,
    scene_not_right = 1801,
    dungeon_not_found = 1802,
    dungeon_no_retry = 1803,
    forbid_mod_time = 1822,

    pub fn int(self: Retcode) i32 {
        return @backingInt(self);
    }
};

pub const DummyScRsp = struct {
    pub const cmd_id: u16 = 3461;
    retcode: i32 = 0,
    pub const retcode_field_desc: FieldDesc = .{ .number = 6, .xor = 12184 };
};

pub const SelfBasicInfo = struct {
    avatar_id: u32 = 0,
    role_create_time: i64 = 0,
    name_change_times: u32 = 0,
    level: u32 = 0,
    exp: u32 = 0,
    control_avatar_id: u32 = 0,
    world_level: u32 = 0,
    nick_name: []const u8 = "",
    control_guise_avatar_id: u32 = 0,

    pub const avatar_id_field_desc: FieldDesc = .{ .number = 2, .xor = 8811 };
    pub const role_create_time_field_desc: FieldDesc = .{ .number = 3, .xor = 11961 };
    pub const name_change_times_field_desc: FieldDesc = .{ .number = 5, .xor = 4178 };
    pub const level_field_desc: FieldDesc = .{ .number = 6, .xor = 6674 };
    pub const exp_field_desc: FieldDesc = .{ .number = 9, .xor = 2488 };
    pub const control_avatar_id_field_desc: FieldDesc = .{ .number = 11, .xor = 13893 };
    pub const world_level_field_desc: FieldDesc = .{ .number = 13, .xor = 12204 };
    pub const nick_name_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
    pub const control_guise_avatar_id_field_desc: FieldDesc = .{ .number = 98, .xor = 14022 };
};

pub const GetSelfBasicInfoScRsp = struct {
    pub const cmd_id: u16 = 1106;
    retcode: i32 = 0,
    self_basic_info: ?SelfBasicInfo = null,

    pub const retcode_field_desc: FieldDesc = .{ .number = 1, .xor = 11018 };
    pub const self_basic_info_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
};

pub const GroupMemberId = struct {
    group_id: u32 = 0,
    config_id: u32 = 0,

    pub const group_id_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const config_id_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
};

pub const GetFloorBlockedGroupListCsReq = struct {
    pub const cmd_id: u16 = 1100;
    floor_id: u32 = 0,
    pub const floor_id_field_desc: FieldDesc = .{ .number = 9, .xor = 9452 };
};

pub const GetFloorBlockedGroupListScRsp = struct {
    pub const cmd_id: u16 = 1251;
    blocked_group_id_list: std.ArrayList(u32) = .empty,
    retcode: i32 = 0,

    pub const blocked_group_id_list_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const retcode_field_desc: FieldDesc = .{ .number = 6, .xor = 14443 };
};

pub const GetFloorActiveGroupListCsReq = struct {
    pub const cmd_id: u16 = 6202;
    floor_id: u32 = 0,
    pub const floor_id_field_desc: FieldDesc = .{ .number = 5, .xor = 16157 };
};

pub const GetFloorActiveGroupListScRsp = struct {
    pub const cmd_id: u16 = 8826;
    group_id_list: std.ArrayList(u32) = .empty,
    retcode: i32 = 0,

    pub const group_id_list_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const retcode_field_desc: FieldDesc = .{ .number = 6, .xor = 5149 };
};

pub const GetFloorGroupMemberListCsReq = struct {
    pub const cmd_id: u16 = 5558;
    floor_id: u32 = 0,
    pub const floor_id_field_desc: FieldDesc = .{ .number = 13, .xor = 7249 };
};

pub const GetFloorGroupMemberListScRsp = struct {
    pub const cmd_id: u16 = 6301;
    retcode: i32 = 0,
    active_group_member_list: std.ArrayList(GroupMemberId) = .empty,

    pub const retcode_field_desc: FieldDesc = .{ .number = 3, .xor = 3188 };
    pub const active_group_member_list_field_desc: FieldDesc = .{ .number = 13, .xor = 0 };
};

pub const BigSceneAvatarInfo = struct {
    avatar_id: u32 = 0,
    source: i32 = 0,
    cur_state: i32 = 0,
    cur_hp: u32 = 0,
    operation: i32 = 0,
    unit: ?pb.AvatarUnitInfo = null,

    pub const avatar_id_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const source_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const cur_state_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const cur_hp_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const operation_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const unit_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
};

pub const BigSceneTeamData = struct {
    cur_scene_avatar_list: std.ArrayList(BigSceneAvatarInfo) = .empty,
    scene_avatar_list: std.ArrayList(BigSceneAvatarInfo) = .empty,

    pub const cur_scene_avatar_list_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
    pub const scene_avatar_list_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
};

pub const BigSceneSync = struct {
    scene_avatar_list: std.ArrayList(BigSceneAvatarInfo) = .empty,
    cur_scene_avatar_list: std.ArrayList(BigSceneAvatarInfo) = .empty,
    is_team_replaced: bool = false,

    pub const scene_avatar_list_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const cur_scene_avatar_list_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const is_team_replaced_field_desc: FieldDesc = .{ .number = 1105, .xor = 0 };
};

pub const PlayerSyncScNotify = struct {
    pub const cmd_id: u16 = 8214;
    self_basic_info: ?SelfBasicInfo = null,
    misc: ?pb.MiscSync = null,
    item: ?pb.ItemSync = null,
    avatar: ?pb.AvatarSync = null,
    big_scene: ?BigSceneSync = null,
    hadal_zone: ?pb.HadalZoneSync = null,

    pub const self_basic_info_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const misc_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const item_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const avatar_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const big_scene_field_desc: FieldDesc = .{ .number = 1479, .xor = 0 };
    pub const hadal_zone_field_desc: FieldDesc = .{ .number = 1978, .xor = 0 };
};

pub const GetBigSceneDataCsReq = struct {
    pub const cmd_id: u16 = 2217;
};

pub const GetBigSceneDataScRsp = struct {
    pub const cmd_id: u16 = 2137;
    retcode: i32 = 0,
    big_scene_team: ?BigSceneTeamData = null,

    pub const retcode_field_desc: FieldDesc = .{ .number = 2, .xor = 15152 };
    pub const big_scene_team_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
};

pub const BigSceneTeamReplaceCsReq = struct {
    pub const cmd_id: u16 = 31;
    new_team_avatar_id_list: std.ArrayList(u32) = .empty,

    pub const new_team_avatar_id_list_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
};

pub const Vector3 = struct {
    x: i32 = 0,
    y: i32 = 0,
    z: i32 = 0,

    pub const x_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const y_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const z_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
};

pub const RollbackPointInfo = struct {
    name: []const u8 = "",
    position: ?Vector3 = null,
    rotation: ?Vector3 = null,
    group_id: u32 = 0,

    pub const name_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const position_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const rotation_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const group_id_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
};

pub const FloorPositionInfo = struct {
    player_position: ?Vector3 = null,
    player_rotation: ?Vector3 = null,

    pub const player_position_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const player_rotation_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
};

pub const StringIntEntry = struct {
    key: []const u8 = "",
    value: i32 = 0,

    pub const key_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const value_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
};

pub const SceneAvatarInfo = struct {
    avatar_id: i32 = 0,
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
};

pub const SceneMonsterInfo = struct {
    monster_id: i32 = 0,
    pub const monster_id_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
};

pub const SceneGadgetInfo = struct {
    gadget_id: i32 = 0,
    pub const gadget_id_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
};

pub const SceneEntityInfo = struct {
    entity_id: u32 = 0,
    group_id: u32 = 0,
    config_id: u32 = 0,
    position: ?Vector3 = null,
    rotation: ?Vector3 = null,
    member_variables: std.ArrayList(StringIntEntry) = .empty,
    entity: ?union(enum) {
        Avatar: SceneAvatarInfo,
        Monster: SceneMonsterInfo,
        Gadget: SceneGadgetInfo,
    } = null,

    pub const entity_id_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const group_id_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const config_id_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const position_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const rotation_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const member_variables_field_desc: FieldDesc = .{ .number = 7, .xor = 0 };
    pub const Avatar_field_desc: FieldDesc = .{ .number = 101, .xor = 0 };
    pub const Monster_field_desc: FieldDesc = .{ .number = 102, .xor = 0 };
    pub const Gadget_field_desc: FieldDesc = .{ .number = 103, .xor = 0 };
};

pub const EnterFloorCsReq = struct {
    pub const cmd_id: u16 = 994;
    rollback_point: ?RollbackPointInfo = null,
    floor_md5: []const u8 = "",
    floor_id: u32 = 0,

    pub const rollback_point_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const floor_md5_field_desc: FieldDesc = .{ .number = 12, .xor = 0 };
    pub const floor_id_field_desc: FieldDesc = .{ .number = 13, .xor = 9665 };
};

pub const EnterFloorScNotify = struct {
    pub const cmd_id: u16 = 543;
    rollback_point: ?RollbackPointInfo = null,
    control_entity: ?SceneEntityInfo = null,
    scene_id: u32 = 0,
    day_of_week: u32 = 0,
    floor_id: u32 = 0,
    pos: ?Vector3 = null,
    floor_position: ?FloorPositionInfo = null,
    time_in_minutes: u32 = 0,

    pub const rollback_point_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const control_entity_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const scene_id_field_desc: FieldDesc = .{ .number = 7, .xor = 1600 };
    pub const day_of_week_field_desc: FieldDesc = .{ .number = 10, .xor = 9515 };
    pub const floor_id_field_desc: FieldDesc = .{ .number = 11, .xor = 5248 };
    pub const pos_field_desc: FieldDesc = .{ .number = 12, .xor = 0 };
    pub const floor_position_field_desc: FieldDesc = .{ .number = 13, .xor = 0 };
    pub const time_in_minutes_field_desc: FieldDesc = .{ .number = 15, .xor = 9024 };
};

pub const EnterFloorDoneCsReq = struct {
    pub const cmd_id: u16 = 2842;
    floor_md5: []const u8 = "",
    floor_version: u32 = 0,

    pub const floor_md5_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
    pub const floor_version_field_desc: FieldDesc = .{ .number = 9, .xor = 12823 };
};

pub const ActiveRollbackPointCsReq = struct {
    pub const cmd_id: u16 = 7174;
    group_id: u32 = 0,
    point_name: []const u8 = "",
    rollback_point: ?RollbackPointInfo = null,

    pub const group_id_field_desc: FieldDesc = .{ .number = 10, .xor = 14467 };
    pub const point_name_field_desc: FieldDesc = .{ .number = 13, .xor = 0 };
    pub const rollback_point_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
};

pub const EntityMotionInfo = struct {
    entity_id: u32 = 0,
    rotation: ?Vector3 = null,
    position: ?Vector3 = null,

    pub const entity_id_field_desc: FieldDesc = .{ .number = 4, .xor = 13218 };
    pub const rotation_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const position_field_desc: FieldDesc = .{ .number = 12, .xor = 0 };
};

pub const SceneEntityMoveCsReq = struct {
    pub const cmd_id: u16 = 907;
    entity_motion: ?EntityMotionInfo = null,
    floor_id: u32 = 0,
    motion_list: std.ArrayList(EntityMotionInfo) = .empty,

    pub const entity_motion_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const floor_id_field_desc: FieldDesc = .{ .number = 10, .xor = 16338 };
    pub const motion_list_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
};

pub const SceneEntityAppearScNotify = struct {
    pub const cmd_id: u16 = 6825;
    appear_type: i32 = 0,
    param: u32 = 0,
    entity_list: std.ArrayList(SceneEntityInfo) = .empty,

    pub const appear_type_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const param_field_desc: FieldDesc = .{ .number = 14, .xor = 11111 };
    pub const entity_list_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
};

pub const GroupMemberCreateScNotify = struct {
    pub const cmd_id: u16 = 2439;
    group_member_list: std.ArrayList(GroupMemberId) = .empty,
    pub const group_member_list_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
};

pub const GroupOrderReasonInfo = struct {
    group_order_reason: i32 = 0,
    pub const group_order_reason_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
};

pub const SceneGroupInfo = struct {
    group_id: u32 = 0,
    member_config_id_list: std.ArrayList(u32) = .empty,
    reason: ?GroupOrderReasonInfo = null,

    pub const group_id_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const member_config_id_list_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const reason_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
};

pub const GroupOrderReadyScNotify = struct {
    pub const cmd_id: u16 = 4615;
    group_info: ?SceneGroupInfo = null,
    pub const group_info_field_desc: FieldDesc = .{ .number = 12, .xor = 0 };
};

pub const AvatarSetFormCsReq = struct {
    pub const cmd_id: u16 = 4960;
    form_id: u32 = 0,
    avatar_id: u32 = 0,

    pub const form_id_field_desc: FieldDesc = .{ .number = 1, .xor = 7937 };
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 9, .xor = 3233 };
};

pub const ModPostGirlCsReq = struct {
    pub const cmd_id: u16 = 6260;
    show_post_girl_id_list: std.ArrayList(u32) = .empty,
    post_girl_random_toggle: bool = false,

    pub const show_post_girl_id_list_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
    pub const post_girl_random_toggle_field_desc: FieldDesc = .{ .number = 13, .xor = 0 };
};

pub const RebeginHadalBattleCsReq = struct {
    pub const cmd_id: u16 = 5504;
};

pub const BattleRecordMemberData = struct {
    avatar_id: u32 = 0,
    buddy_id: u32 = 0,
    damage: u32 = 0,
    stun: u32 = 0,
    element_abnormal_accumulation: u32 = 0,
    recover: u32 = 0,
    shield: u32 = 0,

    pub const avatar_id_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const buddy_id_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const damage_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const stun_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const element_abnormal_accumulation_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const recover_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
    pub const shield_field_desc: FieldDesc = .{ .number = 7, .xor = 0 };
};

pub const BattleDataRecord = struct {
    avatar_member_list: std.ArrayList(BattleRecordMemberData) = .empty,
    buddy_member_data: ?BattleRecordMemberData = null,

    pub const avatar_member_list_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const buddy_member_data_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
};

pub const FightResult = struct {
    result: i32 = 0,
    star: i32 = 0,
    total_time: u32 = 0,
    battle_data_record: ?BattleDataRecord = null,

    pub const result_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const star_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const total_time_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
    pub const battle_data_record_field_desc: FieldDesc = .{ .number = 40, .xor = 0 };
};

pub const HadalStatEndRoomCsReq = struct {
    pub const cmd_id: u16 = 6279;
    result: ?FightResult = null,
    pub const result_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
};

pub const EndBattleCsReq = struct {
    pub const cmd_id: u16 = 5627;
    fight_result: ?FightResult = null,
    pub const fight_result_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
};

pub const AvatarContributionInfo = struct {
    avatar_id: u32 = 0,
    contribution: u32 = 0,

    pub const avatar_id_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const contribution_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
};

pub const BattleDataRecordMapEntry = struct {
    key: u32 = 0,
    value: ?BattleDataRecord = null,

    pub const key_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const value_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
};

pub const HadalDungeonSummary = struct {
    battle_data_record_map: std.ArrayList(BattleDataRecordMapEntry) = .empty,
    pub const battle_data_record_map_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
};

pub const DungeonSummary = struct {
    hadal_summary: ?HadalDungeonSummary = null,
    pub const hadal_summary_field_desc: FieldDesc = .{ .number = 7, .xor = 0 };
};

pub const DungeonQuestFinishedScNotify = struct {
    pub const cmd_id: u16 = 9416;
    result: u32 = 0,
    rank: u32 = 0,
    avatar_contribution_list: std.ArrayList(AvatarContributionInfo) = .empty,
    quest_id: u32 = 0,
    dungeon_summary: ?DungeonSummary = null,

    pub const result_field_desc: FieldDesc = .{ .number = 1, .xor = 4940 };
    pub const rank_field_desc: FieldDesc = .{ .number = 2, .xor = 1668 };
    pub const avatar_contribution_list_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
    pub const quest_id_field_desc: FieldDesc = .{ .number = 15, .xor = 13966 };
    pub const dungeon_summary_field_desc: FieldDesc = .{ .number = 1979, .xor = 0 };
};

pub const ConfigShowTip = struct {
    tip_id: u32 = 0,
    pub const tip_id_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
};

pub const ActionShowTeleportUi = struct {
    black_mask: bool = false,
    pub const black_mask_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
};

pub const cs_req_types = .{
    GetFloorBlockedGroupListCsReq,
    GetFloorActiveGroupListCsReq,
    GetFloorGroupMemberListCsReq,
    GetBigSceneDataCsReq,
    BigSceneTeamReplaceCsReq,
    EnterFloorCsReq,
    EnterFloorDoneCsReq,
    ActiveRollbackPointCsReq,
    SceneEntityMoveCsReq,
    AvatarSetFormCsReq,
    ModPostGirlCsReq,
    RebeginHadalBattleCsReq,
    HadalStatEndRoomCsReq,
    EndBattleCsReq,
};

pub fn requestName(command: u16) ?[]const u8 {
    inline for (cs_req_types, .{
        "GetFloorBlockedGroupListCsReq",
        "GetFloorActiveGroupListCsReq",
        "GetFloorGroupMemberListCsReq",
        "GetBigSceneDataCsReq",
        "BigSceneTeamReplaceCsReq",
        "EnterFloorCsReq",
        "EnterFloorDoneCsReq",
        "ActiveRollbackPointCsReq",
        "SceneEntityMoveCsReq",
        "AvatarSetFormCsReq",
        "ModPostGirlCsReq",
        "RebeginHadalBattleCsReq",
        "HadalStatEndRoomCsReq",
        "EndBattleCsReq",
    }) |T, name| {
        if (command == T.cmd_id) return name;
    }
    return null;
}

test "extended descriptors round-trip signed XOR and nested oneof entities" {
    const a = std.testing.allocator;
    const dummy = DummyScRsp{ .retcode = Retcode.forbid_mod_time.int() };
    const raw_dummy = try codec.encodeAlloc(.main, a, dummy);
    defer a.free(raw_dummy);
    var r_dummy = std.Io.Reader.fixed(raw_dummy);
    const dec_dummy = try codec.decode(.main, DummyScRsp, a, &r_dummy);
    try std.testing.expectEqual(1822, dec_dummy.retcode);

    var notify = SceneEntityAppearScNotify{
        .appear_type = 1,
        .entity_list = blk: {
            var list: std.ArrayList(SceneEntityInfo) = .empty;
            try list.append(a, .{
                .entity_id = 0x07000002,
                .group_id = 10,
                .config_id = 20,
                .position = .{ .x = -150, .y = 0, .z = 320 },
                .entity = .{ .Gadget = .{ .gadget_id = 3001 } },
            });
            break :blk list;
        },
    };
    defer notify.entity_list.deinit(a);
    const raw_notify = try codec.encodeAlloc(.main, a, notify);
    defer a.free(raw_notify);
    var arena_state = std.heap.ArenaAllocator.init(a);
    defer arena_state.deinit();
    var r_notify = std.Io.Reader.fixed(raw_notify);
    const dec_notify = try codec.decode(.main, SceneEntityAppearScNotify, arena_state.allocator(), &r_notify);
    try std.testing.expectEqual(1, dec_notify.appear_type);
    try std.testing.expectEqual(3001, dec_notify.entity_list.items[0].entity.?.Gadget.gadget_id);
}
