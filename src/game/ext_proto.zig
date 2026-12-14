// SPDX-License-Identifier: AGPL-3.0-only

//! 3.5.1 protobuf extensions and additional message descriptors consumed alongside `protocol.pb.main`.
// Descriptors derived from CNBetaWin3.5.1 protobuf definitions. Modified 2026-12 by Antiony043 (Pyrois).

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
    pub const cmd_id: u16 = 2132;
    retcode: i32 = 0,
    pub const retcode_field_desc: FieldDesc = .{ .number = 12, .xor = 15728 };
};

pub const PlayerLogoutNotify = struct {
    pub const cmd_id: u16 = 5808;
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
    combat_avatar_id: u32 = 0,

    pub const avatar_id_field_desc: FieldDesc = .{ .number = 2, .xor = 13121 };
    pub const role_create_time_field_desc: FieldDesc = .{ .number = 13, .xor = 11426 };
    pub const name_change_times_field_desc: FieldDesc = .{ .number = 8, .xor = 9795 };
    pub const level_field_desc: FieldDesc = .{ .number = 7, .xor = 15 };
    pub const exp_field_desc: FieldDesc = .{ .number = 12, .xor = 11559 };
    pub const control_avatar_id_field_desc: FieldDesc = .{ .number = 3, .xor = 7371 };
    pub const world_level_field_desc: FieldDesc = .{ .number = 9, .xor = 14004 };
    pub const nick_name_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
    pub const control_guise_avatar_id_field_desc: FieldDesc = .{ .number = 595, .xor = 11817 };
    pub const combat_avatar_id_field_desc: FieldDesc = .{ .number = 1741, .xor = 4524 };
};

pub const GetSelfBasicInfoScRsp = struct {
    pub const cmd_id: u16 = 430;
    retcode: i32 = 0,
    self_basic_info: ?SelfBasicInfo = null,

    pub const retcode_field_desc: FieldDesc = .{ .number = 1, .xor = 16382 };
    pub const self_basic_info_field_desc: FieldDesc = .{ .number = 12, .xor = 0 };
};

pub const GroupMemberId = struct {
    group_id: u32 = 0,
    config_id: u32 = 0,

    pub const group_id_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const config_id_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
};

pub const GetFloorBlockedGroupListCsReq = struct {
    pub const cmd_id: u16 = 6971;
    floor_id: u32 = 0,
    pub const floor_id_field_desc: FieldDesc = .{ .number = 4, .xor = 1830 };
};

pub const GetFloorBlockedGroupListScRsp = struct {
    pub const cmd_id: u16 = 4167;
    blocked_group_id_list: std.ArrayList(u32) = .empty,
    retcode: i32 = 0,

    pub const blocked_group_id_list_field_desc: FieldDesc = .{ .number = 12, .xor = 0 };
    pub const retcode_field_desc: FieldDesc = .{ .number = 15, .xor = 15997 };
};

pub const GetFloorActiveGroupListCsReq = struct {
    pub const cmd_id: u16 = 9946;
    floor_id: u32 = 0,
    pub const floor_id_field_desc: FieldDesc = .{ .number = 1, .xor = 7921 };
};

pub const GetFloorActiveGroupListScRsp = struct {
    pub const cmd_id: u16 = 4408;
    group_id_list: std.ArrayList(u32) = .empty,
    retcode: i32 = 0,

    pub const group_id_list_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
    pub const retcode_field_desc: FieldDesc = .{ .number = 5, .xor = 8290 };
};

pub const GetFloorGroupMemberListCsReq = struct {
    pub const cmd_id: u16 = 7799;
    floor_id: u32 = 0,
    pub const floor_id_field_desc: FieldDesc = .{ .number = 11, .xor = 14481 };
};

pub const GetFloorGroupMemberListScRsp = struct {
    pub const cmd_id: u16 = 5632;
    retcode: i32 = 0,
    active_group_member_list: std.ArrayList(GroupMemberId) = .empty,

    pub const retcode_field_desc: FieldDesc = .{ .number = 12, .xor = 6457 };
    pub const active_group_member_list_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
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

pub const BigSceneBuddyInfo = struct {
    buddy_id: u32 = 0,
    source: i32 = 0,
    operation: i32 = 0,
    unit: ?pb.BuddyUnitInfo = null,

    pub const buddy_id_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const source_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const operation_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const unit_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
};

pub const BigSceneTeamData = struct {
    cur_buddy: ?BigSceneBuddyInfo = null,
    cur_scene_avatar_list: std.ArrayList(BigSceneAvatarInfo) = .empty,
    scene_avatar_list: std.ArrayList(BigSceneAvatarInfo) = .empty,

    pub const cur_buddy_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const cur_scene_avatar_list_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
    pub const scene_avatar_list_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
};

pub const BigSceneSync = struct {
    scene_avatar_list: std.ArrayList(BigSceneAvatarInfo) = .empty,
    cur_scene_avatar_list: std.ArrayList(BigSceneAvatarInfo) = .empty,
    cur_buddy: ?BigSceneBuddyInfo = null,
    is_team_replaced: bool = false,

    pub const scene_avatar_list_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const cur_scene_avatar_list_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const cur_buddy_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
    pub const is_team_replaced_field_desc: FieldDesc = .{ .number = 387, .xor = 0 };
};

pub const ExtEquipInfo = struct {
    id: u32 = 0,
    exp: u32 = 0,
    uid: u32 = 0,
    star: u32 = 0,
    level: u32 = 0,
    is_trashed: bool = false,
    is_locked_flag: bool = false,
    lock: bool = false,
    sub_propertys: std.ArrayList(pb.EquipProperty) = .empty,
    propertys: std.ArrayList(pb.EquipProperty) = .empty,

    pub const id_field_desc: FieldDesc = .{ .number = 3, .xor = 16013 };
    pub const exp_field_desc: FieldDesc = .{ .number = 14, .xor = 204 };
    pub const uid_field_desc: FieldDesc = .{ .number = 12, .xor = 12600 };
    pub const star_field_desc: FieldDesc = .{ .number = 13, .xor = 7504 };
    pub const level_field_desc: FieldDesc = .{ .number = 7, .xor = 15909 };
    pub const is_trashed_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
    pub const is_locked_flag_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
    pub const lock_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const sub_propertys_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
    pub const propertys_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
};

pub const ExtGetEquipDataScRsp = struct {
    pub const cmd_id: u16 = 493;
    equip_list: std.ArrayList(ExtEquipInfo) = .empty,
    retcode: i32 = 0,

    pub const equip_list_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const retcode_field_desc: FieldDesc = .{ .number = 1, .xor = 944 };
};

pub const ExtItemSync = struct {
    weapon_list: std.ArrayList(pb.WeaponInfo) = .empty,
    del_ids_1: std.ArrayList(u32) = .empty,
    material_list: std.ArrayList(pb.MaterialInfo) = .empty,
    del_ids_5: std.ArrayList(u32) = .empty,
    del_ids_6: std.ArrayList(u32) = .empty,
    del_ids_7: std.ArrayList(u32) = .empty,
    equip_list: std.ArrayList(ExtEquipInfo) = .empty,
    del_ids_10: std.ArrayList(u32) = .empty,
    del_ids_14: std.ArrayList(u32) = .empty,
    del_ids_15: std.ArrayList(u32) = .empty,

    pub const weapon_list_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
    pub const del_ids_1_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const material_list_field_desc: FieldDesc = .{ .number = 13, .xor = 0 };
    pub const del_ids_5_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const del_ids_6_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
    pub const del_ids_7_field_desc: FieldDesc = .{ .number = 7, .xor = 0 };
    pub const equip_list_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const del_ids_10_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
    pub const del_ids_14_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
    pub const del_ids_15_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
};

pub const InputKeyMapEntry = struct {
    key: u32 = 0,
    value: i32 = 0,

    pub const key_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const value_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
};

pub const InputSettings = struct {
    input_key_map: std.ArrayList(InputKeyMapEntry) = .empty,

    pub const input_key_map_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
};

pub const InputSettingsMapEntry = struct {
    key: u32 = 0,
    value: ?InputSettings = null,

    pub const key_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const value_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
};

pub const SystemSettings = struct {
    input_settings_map: std.ArrayList(InputSettingsMapEntry) = .empty,

    pub const input_settings_map_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
};

pub const GetSystemSettingsCsReq = struct {
    pub const cmd_id: u16 = 5095;
    type: u32 = 0,

    pub const type_field_desc: FieldDesc = .{ .number = 9, .xor = 16212 };
};

pub const GetSystemSettingsScRsp = struct {
    pub const cmd_id: u16 = 1442;
    retcode: i32 = 0,
    type: u32 = 0,
    system_settings: ?SystemSettings = null,

    pub const retcode_field_desc: FieldDesc = .{ .number = 13, .xor = 15960 };
    pub const type_field_desc: FieldDesc = .{ .number = 5, .xor = 4934 };
    pub const system_settings_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
};

pub const ModSystemSettingsCsReq = struct {
    pub const cmd_id: u16 = 2522;
    type: u32 = 0,
    input_settings: ?InputSettings = null,

    pub const type_field_desc: FieldDesc = .{ .number = 5, .xor = 4187 };
    pub const input_settings_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
};

pub const PlayerSyncScNotify = struct {
    pub const cmd_id: u16 = 8431;
    self_basic_info: ?SelfBasicInfo = null,
    misc: ?pb.MiscSync = null,
    item: ?ExtItemSync = null,
    avatar: ?pb.AvatarSync = null,
    big_scene: ?BigSceneSync = null,
    hadal_zone: ?pb.HadalZoneSync = null,

    pub const self_basic_info_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
    pub const misc_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
    pub const item_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const avatar_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const big_scene_field_desc: FieldDesc = .{ .number = 600, .xor = 0 };
    pub const hadal_zone_field_desc: FieldDesc = .{ .number = 1917, .xor = 0 };
};

pub const GetBigSceneDataCsReq = struct {
    pub const cmd_id: u16 = 3697;
};

pub const GetBigSceneDataScRsp = struct {
    pub const cmd_id: u16 = 6290;
    retcode: i32 = 0,
    big_scene_team: ?BigSceneTeamData = null,

    pub const retcode_field_desc: FieldDesc = .{ .number = 7, .xor = 4837 };
    pub const big_scene_team_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
};

pub const BigSceneTeamReplaceCsReq = struct {
    pub const cmd_id: u16 = 2839;
    new_team_avatar_id_list: std.ArrayList(u32) = .empty,
    buddy_id: u32 = 0,

    pub const new_team_avatar_id_list_field_desc: FieldDesc = .{ .number = 7, .xor = 0 };
    pub const buddy_id_field_desc: FieldDesc = .{ .number = 12, .xor = 5633 };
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
    pub const cmd_id: u16 = 6586;
    rollback_point: ?RollbackPointInfo = null,
    floor_md5: []const u8 = "",
    floor_id: u32 = 0,

    pub const rollback_point_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const floor_md5_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
    pub const floor_id_field_desc: FieldDesc = .{ .number = 5, .xor = 8705 };
};

pub const EnterFloorScNotify = struct {
    pub const cmd_id: u16 = 3275;
    rollback_point: ?RollbackPointInfo = null,
    control_entity: ?SceneEntityInfo = null,
    scene_id: u32 = 0,
    day_of_week: u32 = 0,
    floor_id: u32 = 0,
    pos: ?Vector3 = null,
    floor_position: ?FloorPositionInfo = null,
    time_in_minutes: u32 = 0,

    pub const rollback_point_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
    pub const control_entity_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
    pub const scene_id_field_desc: FieldDesc = .{ .number = 12, .xor = 3673 };
    pub const day_of_week_field_desc: FieldDesc = .{ .number = 7, .xor = 11479 };
    pub const floor_id_field_desc: FieldDesc = .{ .number = 1, .xor = 7128 };
    pub const pos_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
    pub const floor_position_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
    pub const time_in_minutes_field_desc: FieldDesc = .{ .number = 2, .xor = 14640 };
};

pub const EnterFloorDoneCsReq = struct {
    pub const cmd_id: u16 = 4288;
    floor_md5: []const u8 = "",
    floor_version: u32 = 0,

    pub const floor_md5_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
    pub const floor_version_field_desc: FieldDesc = .{ .number = 12, .xor = 8272 };
};

pub const ActiveRollbackPointCsReq = struct {
    pub const cmd_id: u16 = 4238;
    group_id: u32 = 0,
    point_name: []const u8 = "",
    rollback_point: ?RollbackPointInfo = null,

    pub const group_id_field_desc: FieldDesc = .{ .number = 1, .xor = 2370 };
    pub const point_name_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const rollback_point_field_desc: FieldDesc = .{ .number = 12, .xor = 0 };
};

pub const EntityMotionInfo = struct {
    entity_id: u32 = 0,
    rotation: ?Vector3 = null,
    position: ?Vector3 = null,

    pub const entity_id_field_desc: FieldDesc = .{ .number = 2, .xor = 11780 };
    pub const rotation_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const position_field_desc: FieldDesc = .{ .number = 13, .xor = 0 };
};

pub const SceneEntityMoveCsReq = struct {
    pub const cmd_id: u16 = 8467;
    entity_motion: ?EntityMotionInfo = null,
    floor_id: u32 = 0,
    motion_list: std.ArrayList(EntityMotionInfo) = .empty,

    pub const entity_motion_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
    pub const floor_id_field_desc: FieldDesc = .{ .number = 11, .xor = 5139 };
    pub const motion_list_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
};

pub const SceneEntityAppearScNotify = struct {
    pub const cmd_id: u16 = 1915;
    appear_type: i32 = 0,
    param: u32 = 0,
    entity_list: std.ArrayList(SceneEntityInfo) = .empty,

    pub const appear_type_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
    pub const param_field_desc: FieldDesc = .{ .number = 7, .xor = 1568 };
    pub const entity_list_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
};

pub const GroupMemberCreateScNotify = struct {
    pub const cmd_id: u16 = 9920;
    group_member_list: std.ArrayList(GroupMemberId) = .empty,
    pub const group_member_list_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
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
    pub const cmd_id: u16 = 4610;
    group_info: ?SceneGroupInfo = null,
    pub const group_info_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
};

pub const AvatarSetFormCsReq = struct {
    pub const cmd_id: u16 = 4460;
    form_id: u32 = 0,
    avatar_id: u32 = 0,

    pub const form_id_field_desc: FieldDesc = .{ .number = 1, .xor = 1657 };
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 6, .xor = 8425 };
};

pub const AvatarUnlockAwakeCsReq = struct {
    pub const cmd_id: u16 = 1443;
    avatar_id: u32 = 0,

    pub const avatar_id_field_desc: FieldDesc = .{ .number = 14, .xor = 10607 };
};

pub const ModPostGirlCsReq = struct {
    pub const cmd_id: u16 = 8072;
    show_post_girl_id_list: std.ArrayList(u32) = .empty,
    post_girl_random_toggle: bool = false,

    pub const show_post_girl_id_list_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const post_girl_random_toggle_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
};

pub const EquipLockCsReq = struct {
    pub const cmd_id: u16 = 6827;
    equip_uid: u32 = 0,
    locked: bool = false,
    equip_uid_list: std.ArrayList(u32) = .empty,

    pub const equip_uid_field_desc: FieldDesc = .{ .number = 11, .xor = 9102 };
    pub const locked_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
    pub const equip_uid_list_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
};

pub const EquipDiscardCsReq = struct {
    pub const cmd_id: u16 = 28;
    equip_uid: u32 = 0,
    trashed: bool = false,
    equip_uid_list: std.ArrayList(u32) = .empty,

    pub const equip_uid_field_desc: FieldDesc = .{ .number = 13, .xor = 4490 };
    pub const trashed_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const equip_uid_list_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
};

pub const EquipDecomposeCsReq = struct {
    pub const cmd_id: u16 = 2288;
    equip_uid_list: std.ArrayList(u32) = .empty,

    pub const equip_uid_list_field_desc: FieldDesc = .{ .number = 13, .xor = 0 };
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
    pub const cmd_id: u16 = 1505;
    result: ?FightResult = null,
    pub const result_field_desc: FieldDesc = .{ .number = 12, .xor = 0 };
};

pub const EndBattleCsReq = struct {
    pub const cmd_id: u16 = 1623;
    fight_result: ?FightResult = null,
    pub const fight_result_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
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
    pub const hadal_summary_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
};

pub const DungeonQuestFinishedScNotify = struct {
    pub const cmd_id: u16 = 2541;
    result: u32 = 0,
    rank: u32 = 0,
    avatar_contribution_list: std.ArrayList(AvatarContributionInfo) = .empty,
    quest_id: u32 = 0,
    dungeon_summary: ?DungeonSummary = null,

    pub const result_field_desc: FieldDesc = .{ .number = 7, .xor = 4270 };
    pub const rank_field_desc: FieldDesc = .{ .number = 6, .xor = 2990 };
    pub const avatar_contribution_list_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const quest_id_field_desc: FieldDesc = .{ .number = 5, .xor = 10816 };
    pub const dungeon_summary_field_desc: FieldDesc = .{ .number = 110, .xor = 0 };
};

pub const DoubleEliteProgress = struct {
    is_init: bool = false,
    quest_id: u32 = 0,

    pub const is_init_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
    pub const quest_id_field_desc: FieldDesc = .{ .number = 13, .xor = 10172 };
};

pub const DoubleEliteInfo = struct {
    selected_difficulty: u32 = 0,
    unlocked_difficulty_list: std.ArrayList(u32) = .empty,
    progress_list: std.ArrayList(DoubleEliteProgress) = .empty,

    pub const selected_difficulty_field_desc: FieldDesc = .{ .number = 1, .xor = 8249 };
    pub const unlocked_difficulty_list_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
    pub const progress_list_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
};

pub const BossInfo = struct {
    unlocked_difficulty_list: std.ArrayList(u32) = .empty,
    last_difficulty: u32 = 0,

    pub const unlocked_difficulty_list_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const last_difficulty_field_desc: FieldDesc = .{ .number = 15, .xor = 11271 };
};

pub const BossBattleInfo = struct {
    boss: ?BossInfo = null,
    double_elite: ?DoubleEliteInfo = null,

    pub const boss_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const double_elite_field_desc: FieldDesc = .{ .number = 7, .xor = 0 };
};

pub const BattleInfo = struct {
    battle_info: ?BossBattleInfo = null,

    pub const battle_info_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
};

pub const GetBattleInfoCsReq = struct {
    pub const cmd_id: u16 = 6637;
};

pub const GetBattleInfoScRsp = struct {
    pub const cmd_id: u16 = 1546;
    retcode: i32 = 0,
    battle_info: ?BattleInfo = null,

    pub const retcode_field_desc: FieldDesc = .{ .number = 1, .xor = 11758 };
    pub const battle_info_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
};

pub const BeginBossBattleCsReq = struct {
    pub const cmd_id: u16 = 5362;
    level: u32 = 0,
    quest_id: u32 = 0,
    buddy_id_list: std.ArrayList(u32) = .empty,
    avatar_id_list: std.ArrayList(u32) = .empty,

    pub const level_field_desc: FieldDesc = .{ .number = 3, .xor = 9940 };
    pub const quest_id_field_desc: FieldDesc = .{ .number = 11, .xor = 14779 };
    pub const buddy_id_list_field_desc: FieldDesc = .{ .number = 13, .xor = 0 };
    pub const avatar_id_list_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
};

pub const DoubleEliteDungeonInfo = struct {
    difficulty: u32 = 0,

    pub const difficulty_field_desc: FieldDesc = .{ .number = 4, .xor = 88 };
};

pub const BossBattleDungeonInfo = struct {
    difficulty: u32 = 0,

    pub const difficulty_field_desc: FieldDesc = .{ .number = 9, .xor = 15378 };
};

pub const ExtDungeonInfo = struct {
    quest_id: u32 = 0,
    avatar_list: std.ArrayList(pb.AvatarUnitInfo) = .empty,
    dungeon_package_info: ?pb.DungeonPackageInfo = null,
    double_elite_dungeon: ?DoubleEliteDungeonInfo = null,
    buddy_list: std.ArrayList(pb.BuddyUnitInfo) = .empty,
    quest_type: u32 = 0,
    boss_battle_dungeon: ?BossBattleDungeonInfo = null,

    pub const quest_id_field_desc: FieldDesc = .{ .number = 7, .xor = 13000 };
    pub const avatar_list_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
    pub const dungeon_package_info_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
    pub const double_elite_dungeon_field_desc: FieldDesc = .{ .number = 1245, .xor = 0 };
    pub const buddy_list_field_desc: FieldDesc = .{ .number = 1459, .xor = 0 };
    pub const quest_type_field_desc: FieldDesc = .{ .number = 1611, .xor = 3109 };
    pub const boss_battle_dungeon_field_desc: FieldDesc = .{ .number = 1905, .xor = 0 };
};

pub const ExtEnterSceneScNotify = struct {
    pub const cmd_id: u16 = 5443;
    scene: ?pb.SceneData = null,
    dungeon: ?ExtDungeonInfo = null,

    pub const scene_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const dungeon_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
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
    AvatarUnlockAwakeCsReq,
    ModPostGirlCsReq,
    HadalStatEndRoomCsReq,
    EndBattleCsReq,
    GetBattleInfoCsReq,
    BeginBossBattleCsReq,
    GetSystemSettingsCsReq,
    ModSystemSettingsCsReq,
    EquipLockCsReq,
    EquipDiscardCsReq,
    EquipDecomposeCsReq,
};

pub fn requestName(command: u16) ?[]const u8 {
    inline for (cs_req_types) |T| {
        if (command == T.cmd_id) {
            const full = comptime @typeName(T);
            const dot = comptime std.mem.lastIndexOfScalar(u8, full, '.') orelse 0;
            return comptime if (dot == 0) full else full[dot + 1 ..];
        }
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

test "ext_proto cmd_ids and field descriptors stay consistent with pb.main_desc" {
    const ext = @This();
    comptime {
        @setEvalBranchQuota(2_000_000);
        const main_desc = codec.main_desc;
        var desc_by_cmd: [10_000]?[]const u8 = @splat(null);
        for (@typeInfo(main_desc).@"struct".decl_names) |decl_name| {
            const val = @field(main_desc, decl_name);
            if (@TypeOf(val) != type) continue;
            if (@typeInfo(val) != .@"struct") continue;
            if (@hasDecl(val, "cmd_id")) {
                if (val.cmd_id >= desc_by_cmd.len) @compileError("pb.main_desc cmd_id exceeds table");
                desc_by_cmd[val.cmd_id] = decl_name;
            }
        }

        const isObfuscatedName = struct {
            fn check(name: []const u8) bool {
                if (name.len != 11) return false;
                for (name) |c| if (c < 'A' or c > 'Z') return false;
                return true;
            }
        }.check;

        const verifyStructFields = struct {
            fn check(comptime ExtType: type, comptime DescType: type, comptime type_name: []const u8) void {
                const desc_decl_names = @typeInfo(DescType).@"struct".decl_names;
                var seen_numbers: [64]u29 = @splat(0);
                var seen_count: usize = 0;
                for (@typeInfo(ExtType).@"struct".decl_names) |decl_name| {
                    if (!std.mem.endsWith(u8, decl_name, "_field_desc")) continue;
                    const fd: FieldDesc = @field(ExtType, decl_name);
                    if (fd.number == 0) @compileError(type_name ++ "." ++ decl_name ++ " has field number 0");
                    for (seen_numbers[0..seen_count]) |prev| {
                        if (prev == fd.number) @compileError(type_name ++ "." ++ decl_name ++ " duplicates field number");
                    }
                    seen_numbers[seen_count] = fd.number;
                    seen_count += 1;

                    if (@hasDecl(DescType, decl_name)) {
                        const expected = @field(DescType, decl_name);
                        if (expected.number != fd.number or expected.xor != fd.xor) {
                            @compileError(type_name ++ "." ++ decl_name ++ " mismatches pb.main_desc by name");
                        }
                        continue;
                    }
                    var matched_num = false;
                    for (desc_decl_names) |ddecl_name| {
                        if (!std.mem.endsWith(u8, ddecl_name, "_field_desc")) continue;
                        const dfd = @field(DescType, ddecl_name);
                        if (dfd.number == fd.number) {
                            if (dfd.xor != fd.xor) {
                                @compileError(type_name ++ "." ++ decl_name ++ " XOR mismatches pb.main_desc");
                            }
                            matched_num = true;
                            break;
                        }
                    }
                    if (!matched_num) {
                        @compileError(type_name ++ "." ++ decl_name ++ " field number missing from pb.main_desc");
                    }
                }
            }
        }.check;

        var seen_ext_cmds: [10_000]bool = @splat(false);
        for (@typeInfo(ext).@"struct".decl_names) |decl_name| {
            const val = @field(ext, decl_name);
            if (@TypeOf(val) != type or @typeInfo(val) != .@"struct") continue;

            if (std.mem.endsWith(u8, decl_name, "CsReq")) {
                if (!@hasDecl(val, "cmd_id")) @compileError(decl_name ++ " missing cmd_id");
                const reg_name = requestName(val.cmd_id) orelse @compileError(decl_name ++ " missing from cs_req_types");
                if (!std.mem.eql(u8, reg_name, decl_name)) {
                    @compileError(decl_name ++ " mismatched requestName entry");
                }
            }

            if (@hasDecl(val, "cmd_id")) {
                if (val.cmd_id >= seen_ext_cmds.len) @compileError(decl_name ++ " cmd_id exceeds 9999");
                if (seen_ext_cmds[val.cmd_id]) @compileError(decl_name ++ " duplicates cmd_id in ext_proto");
                seen_ext_cmds[val.cmd_id] = true;

                const desc_name = desc_by_cmd[val.cmd_id] orelse @compileError(decl_name ++ " cmd_id missing from pb.main_desc");
                const alias_ok = std.mem.eql(u8, desc_name, decl_name) or
                    isObfuscatedName(desc_name) or
                    (std.mem.eql(u8, decl_name, "ExtGetEquipDataScRsp") and std.mem.eql(u8, desc_name, "GetEquipDataScRsp")) or
                    (std.mem.eql(u8, decl_name, "ExtEnterSceneScNotify") and std.mem.eql(u8, desc_name, "EnterSceneScNotify")) or
                    (std.mem.eql(u8, decl_name, "HadalStatEndRoomCsReq") and std.mem.eql(u8, desc_name, "EndHadalZoneRoomCsReq"));
                if (!alias_ok) @compileError(decl_name ++ " points to unexpected pb.main_desc struct: " ++ desc_name);

                verifyStructFields(val, @field(main_desc, desc_name), decl_name);
            } else if (@hasDecl(main_desc, decl_name)) {
                verifyStructFields(val, @field(main_desc, decl_name), decl_name);
            }
        }

        verifyStructFields(BigSceneBuddyInfo, main_desc.GILJBGAIAEH, "BigSceneBuddyInfo");
        verifyStructFields(ExtEquipInfo, main_desc.EquipInfo, "ExtEquipInfo");
        verifyStructFields(ExtItemSync, main_desc.ItemSync, "ExtItemSync");
        verifyStructFields(HadalDungeonSummary, main_desc.HadalSummary, "HadalDungeonSummary");
        verifyStructFields(BattleInfo, main_desc.AGGPNFPFHJI, "BattleInfo");
        verifyStructFields(BossBattleInfo, main_desc.IKHFBOELGAI, "BossBattleInfo");
        verifyStructFields(DoubleEliteInfo, main_desc.LNGMCKBIOOO, "DoubleEliteInfo");
        verifyStructFields(DoubleEliteProgress, main_desc.NGOOGCBCCBM, "DoubleEliteProgress");
        verifyStructFields(BossInfo, main_desc.PNJEFKLOMAO, "BossInfo");
        verifyStructFields(DoubleEliteDungeonInfo, main_desc.LAHANENGJCO, "DoubleEliteDungeonInfo");
        verifyStructFields(BossBattleDungeonInfo, main_desc.DCNIBFEOPMF, "BossBattleDungeonInfo");
        verifyStructFields(ExtDungeonInfo, main_desc.DungeonInfo, "ExtDungeonInfo");
    }
}
