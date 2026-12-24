// SPDX-License-Identifier: AGPL-3.0-only
// Aethon protocol descriptor table for CNBetaWin3.5.1.
// Adapted from upstream ReversedRooms open-source protocol definitions (see THIRD_PARTY.md).
const FieldDesc = @import("../protobuf.zig").FieldDesc;

pub const schema_magic = "AETHON01";
pub const client_version = "CNBetaWin3.5.1";
pub const pe_timestamp: u32 = 0x6b11ca99;

// --- 1. 登录、握手与会话 (Login, Handshake & Session) ---

pub const DummyScRsp = struct {
    pub const cmd_id: u16 = 2132;
    pub const retcode_field_desc: FieldDesc = .{ .number = 12, .xor = 15728 };
};

pub const GetAuthkeyCsReq = struct {
    pub const cmd_id: u16 = 4394;
};

pub const GetSelfBasicInfoCsReq = struct {
    pub const cmd_id: u16 = 2751;
};

pub const GetSelfBasicInfoScRsp = struct {
    pub const cmd_id: u16 = 430;
    pub const retcode_field_desc: FieldDesc = .{ .number = 1, .xor = 16382 };
    pub const self_basic_info_field_desc: FieldDesc = .{ .number = 12, .xor = 0 };
};

pub const GetServerTimestampCsReq = struct {
    pub const cmd_id: u16 = 6996;
};

pub const GetServerTimestampScRsp = struct {
    pub const cmd_id: u16 = 6638;
    pub const retcode_field_desc: FieldDesc = .{ .number = 3, .xor = 11772 };
    pub const utc_offset_field_desc: FieldDesc = .{ .number = 7, .xor = 12445 };
    pub const timestamp_field_desc: FieldDesc = .{ .number = 11, .xor = 4532 };
};

pub const KeepAliveNotify = struct {
    pub const cmd_id: u16 = 2974;
    pub const data_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
};

pub const PacketHead = struct {
    pub const packet_id_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const ack_packet_id_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
};

pub const PlayerGetTokenCsReq = struct {
    pub const cmd_id: u16 = 5794;
    pub const client_rand_key_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const account_uid_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const rsa_ver_field_desc: FieldDesc = .{ .number = 9, .xor = 7796 };
    pub const token_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
    pub const uid_field_desc: FieldDesc = .{ .number = 12, .xor = 1873 };
    pub const device_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
};

pub const PlayerGetTokenScRsp = struct {
    pub const cmd_id: u16 = 8116;
    pub const uid_field_desc: FieldDesc = .{ .number = 3, .xor = 11035 };
    pub const blacklist_reason_field_desc: FieldDesc = .{ .number = 6, .xor = 2964 };
    pub const retcode_field_desc: FieldDesc = .{ .number = 7, .xor = 10767 };
    pub const server_rand_key_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
    pub const blacklist_end_timestamp_field_desc: FieldDesc = .{ .number = 14, .xor = 6754 };
    pub const sign_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
};

pub const PlayerKickScNotify = struct {
    pub const cmd_id: u16 = 3296;
    pub const reason_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
};

pub const PlayerLoginCsReq = struct {
    pub const cmd_id: u16 = 3755;
};

pub const PlayerLoginScRsp = struct {
    pub const cmd_id: u16 = 1266;
};

pub const PlayerLogoutCsNotify = struct {
    pub const cmd_id: u16 = 5808;
};

pub const PlayerSyncScNotify = struct {
    pub const cmd_id: u16 = 8431;
    pub const avatar_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const item_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const self_basic_info_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
    pub const buddy_field_desc: FieldDesc = .{ .number = 13, .xor = 0 };
    pub const misc_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
    pub const big_scene_field_desc: FieldDesc = .{ .number = 600, .xor = 0 };
    pub const hadal_zone_field_desc: FieldDesc = .{ .number = 1917, .xor = 0 };
};

pub const SelfBasicInfo = struct {
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 2, .xor = 13121 };
    pub const control_avatar_id_field_desc: FieldDesc = .{ .number = 3, .xor = 7371 };
    pub const level_field_desc: FieldDesc = .{ .number = 7, .xor = 15 };
    pub const name_change_times_field_desc: FieldDesc = .{ .number = 8, .xor = 9795 };
    pub const world_level_field_desc: FieldDesc = .{ .number = 9, .xor = 14004 };
    pub const exp_field_desc: FieldDesc = .{ .number = 12, .xor = 11559 };
    pub const role_create_time_field_desc: FieldDesc = .{ .number = 13, .xor = 11426 };
    pub const nick_name_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
    pub const control_guise_avatar_id_field_desc: FieldDesc = .{ .number = 595, .xor = 11817 };
    pub const combat_avatar_id_field_desc: FieldDesc = .{ .number = 1741, .xor = 4524 };
};

// --- 2. 主城与交互 (Main City & Interaction) ---

pub const ActionInfo = struct {
    pub const action_type_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const body_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
};

pub const ActionOpenUi = struct {
    pub const ui_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const args_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const store_template_id_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const npc_id_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
};

pub const ActionShowTeleportUi = struct {
    pub const black_mask_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
};

pub const ActionSwitchSection = struct {
    pub const transform_id_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const camera_x_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const camera_y_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
};

pub const AreaGroupInfo = struct {
    pub const area_progress_field_desc: FieldDesc = .{ .number = 1, .xor = 11053 };
    pub const is_unlocked_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const group_id_field_desc: FieldDesc = .{ .number = 13, .xor = 10216 };
};

pub const AreaMapData = struct {
    pub const street_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
    pub const group_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
};

pub const AreaStreetInfo = struct {
    pub const is_area_pop_show_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const is_urban_area_show_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const is_unlocked_field_desc: FieldDesc = .{ .number = 7, .xor = 0 };
    pub const area_progress_field_desc: FieldDesc = .{ .number = 9, .xor = 15239 };
    pub const is_3d_area_show_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
    pub const area_id_field_desc: FieldDesc = .{ .number = 11, .xor = 12564 };
};

pub const ConfigShowTip = struct {
    pub const tip_id_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
};

pub const EnterSceneScNotify = struct {
    pub const cmd_id: u16 = 5443;
    pub const scene_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const dungeon_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
};

pub const EnterSectionCompleteCsReq = struct {
    pub const cmd_id: u16 = 2448;
};

pub const EnterSectionCompleteScRsp = struct {
    pub const cmd_id: u16 = 3332;
};

pub const EnterSectionCsReq = struct {
    pub const cmd_id: u16 = 4337;
    pub const section_id_field_desc: FieldDesc = .{ .number = 1, .xor = 15140 };
    pub const transform_id_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const reason_field_desc: FieldDesc = .{ .number = 8, .xor = 12149 };
    pub const position_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
    pub const tag_field_desc: FieldDesc = .{ .number = 14, .xor = 325 };
};

pub const EnterWorldCsReq = struct {
    pub const cmd_id: u16 = 5493;
};

pub const EnterWorldScRsp = struct {
    pub const cmd_id: u16 = 7569;
    pub const retcode_field_desc: FieldDesc = .{ .number = 11, .xor = 14479 };
};

pub const GetAreaMapDataCsReq = struct {
    pub const cmd_id: u16 = 9012;
};

pub const GetAreaMapDataScRsp = struct {
    pub const cmd_id: u16 = 9584;
    pub const retcode_field_desc: FieldDesc = .{ .number = 11, .xor = 2172 };
    pub const data_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
};

pub const GetNewAreaPortalListCsReq = struct {
    pub const cmd_id: u16 = 3044;
};

pub const GetNewAreaPortalListScRsp = struct {
    pub const cmd_id: u16 = 8436;
    pub const retcode_field_desc: FieldDesc = .{ .number = 15, .xor = 942 };
};

pub const HallRefreshScNotify = struct {
    pub const cmd_id: u16 = 9023;
    pub const force_refresh_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const control_avatar_id_field_desc: FieldDesc = .{ .number = 2, .xor = 12664 };
    pub const section_id_field_desc: FieldDesc = .{ .number = 3, .xor = 3643 };
    pub const npc_list_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
    pub const control_guise_avatar_id_field_desc: FieldDesc = .{ .number = 15, .xor = 13245 };
    pub const day_of_week_field_desc: FieldDesc = .{ .number = 434, .xor = 3298 };
    pub const scene_time_in_minutes_field_desc: FieldDesc = .{ .number = 1267, .xor = 860 };
};

pub const HallSceneData = struct {
    pub const section_id_field_desc: FieldDesc = .{ .number = 2, .xor = 6572 };
    pub const npc_list_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const position_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const scene_time_in_minutes_field_desc: FieldDesc = .{ .number = 8, .xor = 6811 };
    pub const control_guise_avatar_id_field_desc: FieldDesc = .{ .number = 394, .xor = 4242 };
    pub const control_avatar_id_field_desc: FieldDesc = .{ .number = 412, .xor = 10716 };
    pub const day_of_week_field_desc: FieldDesc = .{ .number = 510, .xor = 13135 };
    pub const transform_id_field_desc: FieldDesc = .{ .number = 953, .xor = 0 };
};

pub const InteractInfo = struct {
    pub const scale_x_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const interact_target_list_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const scale_y_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const name_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
    pub const scale_z_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
    pub const scale_w_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
    pub const tag_id_field_desc: FieldDesc = .{ .number = 12, .xor = 8372 };
    pub const scale_r_field_desc: FieldDesc = .{ .number = 13, .xor = 0 };
};

pub const InteractWithUnitCsReq = struct {
    pub const cmd_id: u16 = 2144;
    pub const type_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const interact_id_field_desc: FieldDesc = .{ .number = 7, .xor = 16104 };
};

pub const LeaveCurSceneCsReq = struct {
    pub const cmd_id: u16 = 6747;
};

pub const ModMainCityTimeCsReq = struct {
    pub const cmd_id: u16 = 7985;
    pub const time_period_field_desc: FieldDesc = .{ .number = 2, .xor = 13558 };
};

pub const NpcInfo = struct {
    pub const is_active_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const npc_id_field_desc: FieldDesc = .{ .number = 6, .xor = 9278 };
    pub const interacts_info_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
};

pub const SavePosInMainCityCsReq = struct {
    pub const cmd_id: u16 = 3701;
    pub const real_save_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const position_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const section_id_field_desc: FieldDesc = .{ .number = 13, .xor = 5032 };
};

pub const SceneData = struct {
    pub const fight_scene_data_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const hadal_zone_scene_data_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
    pub const play_type_field_desc: FieldDesc = .{ .number = 8, .xor = 15443 };
    pub const enemy_property_scale_field_desc: FieldDesc = .{ .number = 11, .xor = 12789 };
    pub const scene_type_field_desc: FieldDesc = .{ .number = 12, .xor = 661 };
    pub const scene_id_field_desc: FieldDesc = .{ .number = 13, .xor = 11122 };
    pub const hall_scene_data_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
};

pub const ScenePerformInfo = struct {
    pub const time_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
};

pub const SceneRewardInfo = struct {};

pub const SectionEventScNotify = struct {
    pub const cmd_id: u16 = 5272;
    pub const tag_field_desc: FieldDesc = .{ .number = 1, .xor = 3460 };
    pub const section_id_field_desc: FieldDesc = .{ .number = 4, .xor = 14307 };
    pub const action_list_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
};

pub const SectionRefreshCsReq = struct {
    pub const cmd_id: u16 = 4100;
};

pub const SectionRefreshScRsp = struct {
    pub const cmd_id: u16 = 5438;
    pub const retcode_field_desc: FieldDesc = .{ .number = 1, .xor = 12392 };
};

pub const TeleportUnlockInfo = struct {
    pub const unlocked_list_field_desc: FieldDesc = .{ .number = 7, .xor = 0 };
};

pub const Transform = struct {
    pub const position_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const rotation_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
};

pub const UrbanAreaShowCsReq = struct {
    pub const cmd_id: u16 = 5651;
};

pub const UrbanAreaShowInfo = struct {
    pub const is_3d_area_show_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const is_area_pop_show_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
    pub const area_id_field_desc: FieldDesc = .{ .number = 12, .xor = 8195 };
    pub const is_urban_area_show_field_desc: FieldDesc = .{ .number = 13, .xor = 0 };
};

// --- 3. 大世界与楼层 (Big Scene & Floors) ---

pub const ActiveRollbackPointCsReq = struct {
    pub const cmd_id: u16 = 4238;
    pub const group_id_field_desc: FieldDesc = .{ .number = 1, .xor = 2370 };
    pub const point_name_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const rollback_point_field_desc: FieldDesc = .{ .number = 12, .xor = 0 };
};

pub const BigSceneAvatarInfo = struct {
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const source_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const cur_state_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const cur_hp_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const operation_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const unit_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
};

pub const BigSceneBuddyInfo = struct {
    pub const buddy_id_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const source_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const operation_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const unit_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
};

pub const BigSceneSync = struct {
    pub const scene_avatar_list_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const cur_scene_avatar_list_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const cur_buddy_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
    pub const is_team_replaced_field_desc: FieldDesc = .{ .number = 387, .xor = 0 };
};

pub const BigSceneTeamData = struct {
    pub const cur_buddy_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const scene_avatar_list_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
    pub const cur_scene_avatar_list_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
};

pub const BigSceneTeamReplaceCsReq = struct {
    pub const cmd_id: u16 = 2839;
    pub const new_team_avatar_id_list_field_desc: FieldDesc = .{ .number = 7, .xor = 0 };
    pub const buddy_id_field_desc: FieldDesc = .{ .number = 12, .xor = 5633 };
};

pub const EnterFloorCsReq = struct {
    pub const cmd_id: u16 = 6586;
    pub const rollback_point_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const floor_id_field_desc: FieldDesc = .{ .number = 5, .xor = 8705 };
    pub const floor_md5_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
};

pub const EnterFloorDoneCsReq = struct {
    pub const cmd_id: u16 = 4288;
    pub const floor_md5_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
    pub const floor_version_field_desc: FieldDesc = .{ .number = 12, .xor = 8272 };
};

pub const EnterFloorScNotify = struct {
    pub const cmd_id: u16 = 3275;
    pub const floor_id_field_desc: FieldDesc = .{ .number = 1, .xor = 7128 };
    pub const time_in_minutes_field_desc: FieldDesc = .{ .number = 2, .xor = 14640 };
    pub const floor_position_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
    pub const day_of_week_field_desc: FieldDesc = .{ .number = 7, .xor = 11479 };
    pub const rollback_point_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
    pub const control_entity_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
    pub const scene_id_field_desc: FieldDesc = .{ .number = 12, .xor = 3673 };
    pub const pos_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
};

pub const EntityMotionInfo = struct {
    pub const entity_id_field_desc: FieldDesc = .{ .number = 2, .xor = 11780 };
    pub const rotation_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const position_field_desc: FieldDesc = .{ .number = 13, .xor = 0 };
};

pub const FloorPositionInfo = struct {
    pub const player_position_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const player_rotation_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
};

pub const GetBigSceneDataCsReq = struct {
    pub const cmd_id: u16 = 3697;
};

pub const GetBigSceneDataScRsp = struct {
    pub const cmd_id: u16 = 6290;
    pub const big_scene_team_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const retcode_field_desc: FieldDesc = .{ .number = 7, .xor = 4837 };
};

pub const GetFloorActiveGroupListCsReq = struct {
    pub const cmd_id: u16 = 9946;
    pub const floor_id_field_desc: FieldDesc = .{ .number = 1, .xor = 7921 };
};

pub const GetFloorActiveGroupListScRsp = struct {
    pub const cmd_id: u16 = 4408;
    pub const retcode_field_desc: FieldDesc = .{ .number = 5, .xor = 8290 };
    pub const group_id_list_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
};

pub const GetFloorBlockedGroupListCsReq = struct {
    pub const cmd_id: u16 = 6971;
    pub const floor_id_field_desc: FieldDesc = .{ .number = 4, .xor = 1830 };
};

pub const GetFloorBlockedGroupListScRsp = struct {
    pub const cmd_id: u16 = 4167;
    pub const blocked_group_id_list_field_desc: FieldDesc = .{ .number = 12, .xor = 0 };
    pub const retcode_field_desc: FieldDesc = .{ .number = 15, .xor = 15997 };
};

pub const GetFloorGroupMemberListCsReq = struct {
    pub const cmd_id: u16 = 7799;
    pub const floor_id_field_desc: FieldDesc = .{ .number = 11, .xor = 14481 };
};

pub const GetFloorGroupMemberListScRsp = struct {
    pub const cmd_id: u16 = 5632;
    pub const active_group_member_list_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
    pub const retcode_field_desc: FieldDesc = .{ .number = 12, .xor = 6457 };
};

pub const GroupMemberCreateScNotify = struct {
    pub const cmd_id: u16 = 9920;
    pub const group_member_list_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
};

pub const GroupMemberId = struct {
    pub const group_id_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const config_id_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
};

pub const GroupOrderReadyScNotify = struct {
    pub const cmd_id: u16 = 4610;
    pub const group_info_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
};

pub const GroupOrderReasonInfo = struct {
    pub const group_order_reason_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
};

pub const RollbackPointInfo = struct {
    pub const name_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const position_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const rotation_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const group_id_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
};

pub const SceneAvatarInfo = struct {
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
};

pub const SceneEntityAppearScNotify = struct {
    pub const cmd_id: u16 = 1915;
    pub const entity_list_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const param_field_desc: FieldDesc = .{ .number = 7, .xor = 1568 };
    pub const appear_type_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
};

pub const SceneEntityInfo = struct {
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

pub const SceneEntityMoveCsReq = struct {
    pub const cmd_id: u16 = 8467;
    pub const motion_list_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const entity_motion_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
    pub const floor_id_field_desc: FieldDesc = .{ .number = 11, .xor = 5139 };
};

pub const SceneGadgetInfo = struct {
    pub const gadget_id_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
};

pub const SceneGroupInfo = struct {
    pub const group_id_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const member_config_id_list_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const reason_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
};

pub const SceneMonsterInfo = struct {
    pub const monster_id_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
};

pub const StringIntEntry = struct {
    pub const key_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const value_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
};

pub const Vector3 = struct {
    pub const x_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const y_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const z_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
};

// --- 4. 角色、音擎、驱动盘与邦布 (Avatar, Weapon, Drive Disc & Buddy) ---

pub const AvatarActionInfo = struct {
    pub const id_field_desc: FieldDesc = .{ .number = 6, .xor = 3416 };
    pub const is_unlocked_field_desc: FieldDesc = .{ .number = 7, .xor = 0 };
};

pub const AvatarFavoriteCsReq = struct {
    pub const cmd_id: u16 = 8410;
    pub const is_favorite_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 14, .xor = 15669 };
};

pub const AvatarInfo = struct {
    pub const is_favorite_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const dressed_equip_list_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const level_field_desc: FieldDesc = .{ .number = 3, .xor = 11727 };
    pub const rank_field_desc: FieldDesc = .{ .number = 4, .xor = 8110 };
    pub const exp_field_desc: FieldDesc = .{ .number = 5, .xor = 1440 };
    pub const cur_weapon_uid_field_desc: FieldDesc = .{ .number = 6, .xor = 15156 };
    pub const mindscape_tab_state_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
    pub const show_weapon_type_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
    pub const skill_type_level_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
    pub const passive_skill_level_field_desc: FieldDesc = .{ .number = 11, .xor = 16034 };
    pub const id_field_desc: FieldDesc = .{ .number = 13, .xor = 8975 };
    pub const unlocked_talent_num_field_desc: FieldDesc = .{ .number = 15, .xor = 15006 };
    pub const is_awake_enabled_field_desc: FieldDesc = .{ .number = 163, .xor = 0 };
    pub const awake_id_field_desc: FieldDesc = .{ .number = 340, .xor = 4004 };
    pub const avatar_skin_id_field_desc: FieldDesc = .{ .number = 456, .xor = 280 };
    pub const cur_form_id_field_desc: FieldDesc = .{ .number = 690, .xor = 198 };
    pub const is_awake_available_field_desc: FieldDesc = .{ .number = 2021, .xor = 0 };
};

pub const AvatarSetAwakeCsReq = struct {
    pub const cmd_id: u16 = 2726;
    pub const awake_id_field_desc: FieldDesc = .{ .number = 3, .xor = 5157 };
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 12, .xor = 11369 };
    pub const is_awake_enabled_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
};

pub const AvatarSetFormCsReq = struct {
    pub const cmd_id: u16 = 4460;
    pub const form_id_field_desc: FieldDesc = .{ .number = 1, .xor = 1657 };
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 6, .xor = 8425 };
};

pub const AvatarShowWeaponToggleCsReq = struct {
    pub const cmd_id: u16 = 7259;
    pub const show_weapon_type_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 13, .xor = 9819 };
};

pub const AvatarSkillLevel = struct {
    pub const skill_type_field_desc: FieldDesc = .{ .number = 12, .xor = 7838 };
    pub const level_field_desc: FieldDesc = .{ .number = 14, .xor = 7233 };
};

pub const AvatarSkinDressCsReq = struct {
    pub const cmd_id: u16 = 2924;
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 6, .xor = 14854 };
    pub const avatar_skin_id_field_desc: FieldDesc = .{ .number = 11, .xor = 10406 };
};

pub const AvatarSkinUnDressCsReq = struct {
    pub const cmd_id: u16 = 6247;
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 12, .xor = 4351 };
};

pub const AvatarSync = struct {
    pub const avatar_list_field_desc: FieldDesc = .{ .number = 7, .xor = 0 };
};

pub const AvatarUnitInfo = struct {
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const properties_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
};

pub const AvatarUnlockAwakeCsReq = struct {
    pub const cmd_id: u16 = 1443;
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 14, .xor = 10607 };
};

pub const BuddyInfo = struct {
    pub const level_field_desc: FieldDesc = .{ .number = 2, .xor = 14398 };
    pub const star_field_desc: FieldDesc = .{ .number = 5, .xor = 4641 };
    pub const skill_type_level_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
    pub const rank_field_desc: FieldDesc = .{ .number = 10, .xor = 10999 };
    pub const id_field_desc: FieldDesc = .{ .number = 12, .xor = 8110 };
    pub const is_favorite_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
    pub const exp_field_desc: FieldDesc = .{ .number = 15, .xor = 6537 };
};

pub const BuddySkillLevel = struct {
    pub const level_field_desc: FieldDesc = .{ .number = 1, .xor = 4654 };
    pub const skill_type_field_desc: FieldDesc = .{ .number = 9, .xor = 10389 };
};

pub const BuddySync = struct {
    pub const buddy_list_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
};

pub const BuddyUnitInfo = struct {
    pub const buddy_id_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const properties_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const type_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
};

pub const DressedEquip = struct {
    pub const index_field_desc: FieldDesc = .{ .number = 5, .xor = 5242 };
    pub const equip_uid_field_desc: FieldDesc = .{ .number = 12, .xor = 7013 };
};

pub const EquipDecomposeCsReq = struct {
    pub const cmd_id: u16 = 2288;
    pub const equip_uid_list_field_desc: FieldDesc = .{ .number = 13, .xor = 0 };
};

pub const EquipDiscardCsReq = struct {
    pub const cmd_id: u16 = 28;
    pub const trashed_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const equip_uid_list_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const equip_uid_field_desc: FieldDesc = .{ .number = 13, .xor = 4490 };
};

pub const EquipInfo = struct {
    pub const id_field_desc: FieldDesc = .{ .number = 3, .xor = 16013 };
    pub const lock_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const level_field_desc: FieldDesc = .{ .number = 7, .xor = 15909 };
    pub const propertys_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
    pub const is_trashed_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
    pub const sub_propertys_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
    pub const uid_field_desc: FieldDesc = .{ .number = 12, .xor = 12600 };
    pub const star_field_desc: FieldDesc = .{ .number = 13, .xor = 7504 };
    pub const exp_field_desc: FieldDesc = .{ .number = 14, .xor = 204 };
    pub const is_locked_flag_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
};

pub const EquipLockCsReq = struct {
    pub const cmd_id: u16 = 6827;
    pub const equip_uid_list_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const locked_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
    pub const equip_uid_field_desc: FieldDesc = .{ .number = 11, .xor = 9102 };
};

pub const EquipProperty = struct {
    pub const base_value_field_desc: FieldDesc = .{ .number = 2, .xor = 15025 };
    pub const add_value_field_desc: FieldDesc = .{ .number = 5, .xor = 6815 };
    pub const key_field_desc: FieldDesc = .{ .number = 9, .xor = 14530 };
};

pub const EquipmentDressCsReq = struct {
    pub const cmd_id: u16 = 4920;
    pub const equip_uid_field_desc: FieldDesc = .{ .number = 6, .xor = 7070 };
    pub const dress_index_field_desc: FieldDesc = .{ .number = 7, .xor = 8036 };
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 9, .xor = 6211 };
};

pub const EquipmentDressParam = struct {
    pub const dress_index_field_desc: FieldDesc = .{ .number = 1, .xor = 6887 };
    pub const equip_uid_field_desc: FieldDesc = .{ .number = 9, .xor = 2605 };
};

pub const EquipmentSuitDressCsReq = struct {
    pub const cmd_id: u16 = 3038;
    pub const param_list_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 11, .xor = 3166 };
};

pub const EquipmentUnDressCsReq = struct {
    pub const cmd_id: u16 = 6417;
    pub const undress_index_list_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 15, .xor = 16258 };
};

pub const GetAvatarDataCsReq = struct {
    pub const cmd_id: u16 = 3781;
};

pub const GetAvatarDataScRsp = struct {
    pub const cmd_id: u16 = 3097;
    pub const retcode_field_desc: FieldDesc = .{ .number = 2, .xor = 7806 };
    pub const avatar_list_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
};

pub const GetBuddyDataCsReq = struct {
    pub const cmd_id: u16 = 3376;
};

pub const GetBuddyDataScRsp = struct {
    pub const cmd_id: u16 = 8685;
    pub const buddy_list_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
    pub const retcode_field_desc: FieldDesc = .{ .number = 9, .xor = 6268 };
};

pub const GetEquipDataCsReq = struct {
    pub const cmd_id: u16 = 9835;
};

pub const GetEquipDataScRsp = struct {
    pub const cmd_id: u16 = 493;
    pub const retcode_field_desc: FieldDesc = .{ .number = 1, .xor = 944 };
    pub const equip_list_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
};

pub const GetItemDataCsReq = struct {
    pub const cmd_id: u16 = 863;
};

pub const GetItemDataScRsp = struct {
    pub const cmd_id: u16 = 7687;
    pub const material_list_field_desc: FieldDesc = .{ .number = 7, .xor = 0 };
    pub const retcode_field_desc: FieldDesc = .{ .number = 9, .xor = 7177 };
};

pub const GetWeaponDataCsReq = struct {
    pub const cmd_id: u16 = 3688;
};

pub const GetWeaponDataScRsp = struct {
    pub const cmd_id: u16 = 2374;
    pub const retcode_field_desc: FieldDesc = .{ .number = 4, .xor = 5163 };
    pub const weapon_list_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
};

pub const ItemSync = struct {
    pub const del_ids_1_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const equip_list_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const del_ids_5_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const del_ids_6_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
    pub const del_ids_7_field_desc: FieldDesc = .{ .number = 7, .xor = 0 };
    pub const weapon_list_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
    pub const del_ids_10_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
    pub const material_list_field_desc: FieldDesc = .{ .number = 13, .xor = 0 };
    pub const del_ids_14_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
    pub const del_ids_15_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
};

pub const MaterialInfo = struct {
    pub const id_field_desc: FieldDesc = .{ .number = 7, .xor = 16325 };
    pub const count_field_desc: FieldDesc = .{ .number = 11, .xor = 106 };
};

pub const MindscapeChangeTabStateCsReq = struct {
    pub const cmd_id: u16 = 4854;
    pub const mindscape_tab_state_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 7, .xor = 14914 };
};

pub const ModAvatarCsReq = struct {
    pub const cmd_id: u16 = 3114;
    pub const control_avatar_id_field_desc: FieldDesc = .{ .number = 3, .xor = 7305 };
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 7, .xor = 8518 };
    pub const type_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
    pub const control_guise_avatar_id_field_desc: FieldDesc = .{ .number = 12, .xor = 13087 };
};

pub const ModPostGirlCsReq = struct {
    pub const cmd_id: u16 = 8072;
    pub const show_post_girl_id_list_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const post_girl_random_toggle_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
};

pub const PlayerAccessoryData = struct {
    pub const control_guise_avatar_id_field_desc: FieldDesc = .{ .number = 8, .xor = 2779 };
    pub const player_accessory_list_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
    pub const control_guise_avatar_skin_id_field_desc: FieldDesc = .{ .number = 12, .xor = 10125 };
};

pub const PlayerAccessoryInfo = struct {
    pub const avatar_skin_id_field_desc: FieldDesc = .{ .number = 5, .xor = 10901 };
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 11, .xor = 8995 };
};

pub const PlayerAccessorySync = struct {
    pub const player_accessory_list_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const control_guise_avatar_skin_id_field_desc: FieldDesc = .{ .number = 8, .xor = 9303 };
    pub const control_guise_avatar_id_field_desc: FieldDesc = .{ .number = 14, .xor = 14194 };
};

pub const PostGirlInfo = struct {
    pub const post_girl_item_list_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const show_post_girl_id_list_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
    pub const post_girl_random_toggle_field_desc: FieldDesc = .{ .number = 13, .xor = 0 };
};

pub const PostGirlItem = struct {
    pub const id_field_desc: FieldDesc = .{ .number = 7, .xor = 10875 };
};

pub const PostGirlSync = struct {
    pub const show_post_girl_id_list_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const post_girl_random_toggle_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
};

pub const QuickTeam = struct {
    pub const slot_field_desc: FieldDesc = .{ .number = 3, .xor = 15891 };
    pub const buddy_list_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const avatar_list_field_desc: FieldDesc = .{ .number = 13, .xor = 0 };
    pub const name_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
};

pub const QuickTeamAvatar = struct {
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 11, .xor = 11183 };
};

pub const QuickTeamBuddy = struct {
    pub const buddy_id_field_desc: FieldDesc = .{ .number = 9, .xor = 10962 };
};

pub const QuickTeamData = struct {
    pub const quick_team_list_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
};

pub const QuickTeamEditCsReq = struct {
    pub const cmd_id: u16 = 6706;
    pub const quick_team_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
};

pub const QuickTeamModNameCsReq = struct {
    pub const cmd_id: u16 = 1457;
    pub const name_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
    pub const slot_field_desc: FieldDesc = .{ .number = 15, .xor = 15100 };
};

pub const QuickTeamSync = struct {
    pub const quick_team_list_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
};

pub const SavePlayerAccessoryCsReq = struct {
    pub const cmd_id: u16 = 6930;
    pub const player_accessory_field_desc: FieldDesc = .{ .number = 13, .xor = 0 };
};

pub const WeaponDressCsReq = struct {
    pub const cmd_id: u16 = 8527;
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 2, .xor = 6923 };
    pub const weapon_uid_field_desc: FieldDesc = .{ .number = 13, .xor = 6930 };
};

pub const WeaponInfo = struct {
    pub const refine_level_field_desc: FieldDesc = .{ .number = 2, .xor = 6559 };
    pub const uid_field_desc: FieldDesc = .{ .number = 4, .xor = 15824 };
    pub const exp_field_desc: FieldDesc = .{ .number = 5, .xor = 12067 };
    pub const id_field_desc: FieldDesc = .{ .number = 7, .xor = 10838 };
    pub const level_field_desc: FieldDesc = .{ .number = 8, .xor = 12764 };
    pub const lock_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
    pub const star_field_desc: FieldDesc = .{ .number = 12, .xor = 7042 };
};

pub const WeaponUnDressCsReq = struct {
    pub const cmd_id: u16 = 6888;
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 3, .xor = 12625 };
};

// --- 5. 战斗、危局与训练 (Battle, Hadal & Training) ---

pub const AbyssArpeggioGetDataCsReq = struct {
    pub const cmd_id: u16 = 4067;
};

pub const AbyssGetDataCsReq = struct {
    pub const cmd_id: u16 = 829;
};

pub const AvatarContributionInfo = struct {
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const contribution_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
};

pub const BattleAvatarStats = struct {
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const alive_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const max_hp_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const init_hp_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
    pub const damage_field_desc: FieldDesc = .{ .number = 7, .xor = 0 };
    pub const skill_list_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
    pub const cur_hp_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
};

pub const BattleBuddyStats = struct {
    pub const buddy_id_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const damage_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
};

pub const BattleDataRecord = struct {
    pub const avatar_member_list_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const buddy_member_data_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
};

pub const BattleDataRecordMapEntry = struct {
    pub const key_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const value_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
};

pub const BattleInfo = struct {
    pub const battle_info_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
};

pub const BattleRecordMemberData = struct {
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const buddy_id_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const damage_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const stun_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const element_abnormal_accumulation_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const recover_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
    pub const shield_field_desc: FieldDesc = .{ .number = 7, .xor = 0 };
};

pub const BattleSkillStats = struct {
    pub const skill_id_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const damage_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const level_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const skill_type_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
};

pub const BattleStatistics = struct {
    pub const scene_id_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const duration_sec_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const result_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const avatar_list_field_desc: FieldDesc = .{ .number = 7, .xor = 0 };
    pub const star_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
    pub const buddy_list_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
    pub const duration_ms_field_desc: FieldDesc = .{ .number = 21, .xor = 0 };
};

pub const BeginBossBattleCsReq = struct {
    pub const cmd_id: u16 = 5362;
    pub const level_field_desc: FieldDesc = .{ .number = 3, .xor = 9940 };
    pub const quest_id_field_desc: FieldDesc = .{ .number = 11, .xor = 14779 };
    pub const buddy_id_list_field_desc: FieldDesc = .{ .number = 13, .xor = 0 };
    pub const avatar_id_list_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
};

pub const BossBattleDungeonInfo = struct {
    pub const difficulty_field_desc: FieldDesc = .{ .number = 9, .xor = 15378 };
};

pub const BossBattleInfo = struct {
    pub const boss_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const double_elite_field_desc: FieldDesc = .{ .number = 7, .xor = 0 };
};

pub const BossInfo = struct {
    pub const unlocked_difficulty_list_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const last_difficulty_field_desc: FieldDesc = .{ .number = 15, .xor = 11271 };
};

pub const DoubleEliteDungeonInfo = struct {
    pub const difficulty_field_desc: FieldDesc = .{ .number = 4, .xor = 88 };
};

pub const DoubleEliteInfo = struct {
    pub const selected_difficulty_field_desc: FieldDesc = .{ .number = 1, .xor = 8249 };
    pub const unlocked_difficulty_list_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
    pub const progress_list_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
};

pub const DoubleEliteProgress = struct {
    pub const is_init_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
    pub const quest_id_field_desc: FieldDesc = .{ .number = 13, .xor = 10172 };
};

pub const DungeonInfo = struct {
    pub const buddy_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const quest_id_field_desc: FieldDesc = .{ .number = 7, .xor = 13000 };
    pub const avatar_list_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
    pub const dungeon_package_info_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
    pub const double_elite_dungeon_field_desc: FieldDesc = .{ .number = 1245, .xor = 0 };
    pub const buddy_list_field_desc: FieldDesc = .{ .number = 1459, .xor = 0 };
    pub const quest_type_field_desc: FieldDesc = .{ .number = 1611, .xor = 3109 };
    pub const boss_battle_dungeon_field_desc: FieldDesc = .{ .number = 1905, .xor = 0 };
};

pub const DungeonPackageInfo = struct {
    pub const avatar_list_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
    pub const buddy_list_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
    pub const equip_list_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
    pub const weapon_list_field_desc: FieldDesc = .{ .number = 12, .xor = 0 };
};

pub const DungeonQuestFinishedScNotify = struct {
    pub const cmd_id: u16 = 2541;
    pub const avatar_contribution_list_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const quest_id_field_desc: FieldDesc = .{ .number = 5, .xor = 10816 };
    pub const rank_field_desc: FieldDesc = .{ .number = 6, .xor = 2990 };
    pub const result_field_desc: FieldDesc = .{ .number = 7, .xor = 4270 };
    pub const dungeon_summary_field_desc: FieldDesc = .{ .number = 110, .xor = 0 };
};

pub const DungeonSummary = struct {
    pub const hadal_summary_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
};

pub const EndBattleCsReq = struct {
    pub const cmd_id: u16 = 1623;
    pub const fight_result_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
};

pub const EndBattleScRsp = struct {
    pub const cmd_id: u16 = 7217;
    pub const fight_settle_field_desc: FieldDesc = .{ .number = 7, .xor = 0 };
    pub const retcode_field_desc: FieldDesc = .{ .number = 14, .xor = 13781 };
};

pub const FightResult = struct {
    pub const result_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const star_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const battle_stats_raw_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
    pub const total_time_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
    pub const battle_data_record_field_desc: FieldDesc = .{ .number = 40, .xor = 0 };
};

pub const FightSceneData = struct {
    pub const scene_perform_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const scene_reward_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
};

pub const FightSettle = struct {
    pub const rank_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
};

pub const GetBattleInfoCsReq = struct {
    pub const cmd_id: u16 = 6637;
};

pub const GetBattleInfoScRsp = struct {
    pub const cmd_id: u16 = 1546;
    pub const retcode_field_desc: FieldDesc = .{ .number = 1, .xor = 11758 };
    pub const battle_info_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
};

pub const GetHadalZoneDataCsReq = struct {
    pub const cmd_id: u16 = 5105;
};

pub const GetHadalZoneDataScRsp = struct {
    pub const cmd_id: u16 = 9930;
    pub const retcode_field_desc: FieldDesc = .{ .number = 8, .xor = 828 };
    pub const hadal_entrance_list_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
};

pub const HadalDungeonSummary = struct {
    pub const battle_data_record_map_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
};

pub const HadalEntranceInfo = struct {
    pub const entrance_type_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const entrance_id_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const state_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const cur_zone_record_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
};

pub const HadalEntranceSync = struct {
    pub const entrance_id_field_desc: FieldDesc = .{ .number = 5, .xor = 6545 };
    pub const state_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
    pub const cur_zone_record_sync_field_desc: FieldDesc = .{ .number = 13, .xor = 0 };
};

pub const HadalStatEndRoomCsReq = struct {
    pub const cmd_id: u16 = 1505;
    pub const result_field_desc: FieldDesc = .{ .number = 12, .xor = 0 };
};

pub const HadalZoneSceneData = struct {
    pub const second_room_avatar_id_list_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const room_index_field_desc: FieldDesc = .{ .number = 4, .xor = 1449 };
    pub const first_room_buddy_id_field_desc: FieldDesc = .{ .number = 6, .xor = 2485 };
    pub const layer_index_field_desc: FieldDesc = .{ .number = 7, .xor = 4929 };
    pub const zone_id_field_desc: FieldDesc = .{ .number = 8, .xor = 1747 };
    pub const first_room_avatar_id_list_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
    pub const scene_perform_field_desc: FieldDesc = .{ .number = 12, .xor = 0 };
    pub const second_room_buddy_id_field_desc: FieldDesc = .{ .number = 13, .xor = 6329 };
    pub const layer_item_id_field_desc: FieldDesc = .{ .number = 15, .xor = 4663 };
};

pub const HadalZoneSync = struct {
    pub const sync_entrance_list_field_desc: FieldDesc = .{ .number = 12, .xor = 0 };
};

pub const LayerRecord = struct {
    pub const total_time_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const layer_index_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const status_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const avatar_id_list_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
    pub const layer_item_id_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
    pub const room_index_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
    pub const battle_data_record_map_field_desc: FieldDesc = .{ .number = 17, .xor = 0 };
};

pub const RestartHadalZoneBattleCsReq = struct {
    pub const cmd_id: u16 = 8439;
};

pub const RestartHadalZoneBattleScRsp = struct {
    pub const cmd_id: u16 = 8730;
    pub const retcode_field_desc: FieldDesc = .{ .number = 2, .xor = 1891 };
};

pub const StartHadalZoneBattleCsReq = struct {
    pub const cmd_id: u16 = 871;
    pub const first_room_buddy_id_field_desc: FieldDesc = .{ .number = 1, .xor = 5449 };
    pub const room_index_field_desc: FieldDesc = .{ .number = 2, .xor = 5518 };
    pub const second_room_buddy_id_field_desc: FieldDesc = .{ .number = 4, .xor = 7469 };
    pub const first_room_avatar_id_list_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const second_room_avatar_id_list_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
    pub const layer_item_id_field_desc: FieldDesc = .{ .number = 12, .xor = 7660 };
    pub const zone_id_field_desc: FieldDesc = .{ .number = 13, .xor = 6520 };
    pub const layer_index_field_desc: FieldDesc = .{ .number = 14, .xor = 1260 };
};

pub const StartHadalZoneBattleScRsp = struct {
    pub const cmd_id: u16 = 9063;
    pub const retcode_field_desc: FieldDesc = .{ .number = 14, .xor = 842 };
};

pub const StartTrainingQuestCsReq = struct {
    pub const cmd_id: u16 = 1027;
    pub const buddy_id_field_desc: FieldDesc = .{ .number = 6, .xor = 12067 };
    pub const quest_id_field_desc: FieldDesc = .{ .number = 8, .xor = 2221 };
    pub const avatar_id_list_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
};

pub const ZoneRecord = struct {
    pub const zone_id_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const layer_record_list_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const begin_timestamp_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const end_timestamp_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
};

// --- 6. 杂项与系统设置 (Misc & System Settings) ---

pub const ArchiveData = struct {};

pub const BusinessCardData = struct {};

pub const BusinessCardSync = struct {};

pub const CameraMasterModeToggleCsReq = struct {
    pub const cmd_id: u16 = 6496;
    pub const master_mode_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
};

pub const CameraStickersInfo = struct {
    pub const id_field_desc: FieldDesc = .{ .number = 9, .xor = 13435 };
    pub const is_unlocked_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
};

pub const GetArchiveDataCsReq = struct {
    pub const cmd_id: u16 = 5723;
};

pub const GetArchiveDataScRsp = struct {
    pub const cmd_id: u16 = 4475;
    pub const archive_data_field_desc: FieldDesc = .{ .number = 7, .xor = 0 };
    pub const retcode_field_desc: FieldDesc = .{ .number = 10, .xor = 3813 };
};

pub const GetHollowDataCsReq = struct {
    pub const cmd_id: u16 = 9805;
};

pub const GetHollowDataScRsp = struct {
    pub const cmd_id: u16 = 5894;
    pub const retcode_field_desc: FieldDesc = .{ .number = 5, .xor = 4745 };
    pub const hollow_data_field_desc: FieldDesc = .{ .number = 13, .xor = 0 };
};

pub const GetMiscDataCsReq = struct {
    pub const cmd_id: u16 = 2211;
};

pub const GetMiscDataScRsp = struct {
    pub const cmd_id: u16 = 5123;
    pub const data_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const retcode_field_desc: FieldDesc = .{ .number = 6, .xor = 4990 };
};

pub const GetQuestDataCsReq = struct {
    pub const cmd_id: u16 = 2196;
    pub const quest_type_field_desc: FieldDesc = .{ .number = 2, .xor = 2274 };
};

pub const GetQuestDataScRsp = struct {
    pub const cmd_id: u16 = 5536;
    pub const retcode_field_desc: FieldDesc = .{ .number = 8, .xor = 11192 };
    pub const quest_type_field_desc: FieldDesc = .{ .number = 10, .xor = 11690 };
    pub const quest_data_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
};

pub const GetSystemSettingsCsReq = struct {
    pub const cmd_id: u16 = 5095;
    pub const type_field_desc: FieldDesc = .{ .number = 9, .xor = 16212 };
};

pub const GetSystemSettingsScRsp = struct {
    pub const cmd_id: u16 = 1442;
    pub const type_field_desc: FieldDesc = .{ .number = 5, .xor = 4934 };
    pub const system_settings_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
    pub const retcode_field_desc: FieldDesc = .{ .number = 13, .xor = 15960 };
};

pub const GetWishlistDataCsReq = struct {
    pub const cmd_id: u16 = 4083;
};

pub const GetWishlistDataScRsp = struct {
    pub const cmd_id: u16 = 6935;
    pub const retcode_field_desc: FieldDesc = .{ .number = 11, .xor = 10834 };
};

pub const HollowData = struct {};

pub const InputKeyMapEntry = struct {
    pub const key_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const value_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
};

pub const InputSettings = struct {
    pub const input_key_map_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
};

pub const InputSettingsMapEntry = struct {
    pub const key_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const value_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
};

pub const MiscData = struct {
    pub const quick_team_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const unlock_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const post_girl_field_desc: FieldDesc = .{ .number = 12, .xor = 0 };
    pub const teleport_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
    pub const photo_camera_field_desc: FieldDesc = .{ .number = 115, .xor = 0 };
    pub const player_accessory_field_desc: FieldDesc = .{ .number = 1307, .xor = 0 };
    pub const business_card_field_desc: FieldDesc = .{ .number = 1310, .xor = 0 };
};

pub const MiscSync = struct {
    pub const photo_camera_field_desc: FieldDesc = .{ .number = 885, .xor = 0 };
    pub const quick_team_field_desc: FieldDesc = .{ .number = 927, .xor = 0 };
    pub const business_card_field_desc: FieldDesc = .{ .number = 1061, .xor = 0 };
    pub const post_girl_field_desc: FieldDesc = .{ .number = 1193, .xor = 0 };
    pub const player_accessory_field_desc: FieldDesc = .{ .number = 1897, .xor = 0 };
};

pub const ModSystemSettingsCsReq = struct {
    pub const cmd_id: u16 = 2522;
    pub const input_settings_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const type_field_desc: FieldDesc = .{ .number = 5, .xor = 4187 };
};

pub const PhotoCameraData = struct {
    pub const master_mode_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const photo_filter_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const camera_stickers_field_desc: FieldDesc = .{ .number = 7, .xor = 0 };
    pub const avatar_action_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
    pub const photo_frame_field_desc: FieldDesc = .{ .number = 13, .xor = 0 };
};

pub const PhotoCameraSync = struct {
    pub const avatar_action_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const camera_stickers_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const photo_filter_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const photo_frame_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
    pub const master_mode_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
};

pub const PhotoFilterInfo = struct {
    pub const is_unlocked_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const id_field_desc: FieldDesc = .{ .number = 5, .xor = 14807 };
};

pub const PhotoFrameInfo = struct {
    pub const is_unlocked_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const id_field_desc: FieldDesc = .{ .number = 15, .xor = 7107 };
};

pub const QuestCollection = struct {
    pub const quest_type_field_desc: FieldDesc = .{ .number = 4, .xor = 14668 };
    pub const quest_list_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
};

pub const QuestData = struct {
    pub const quest_collection_list_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
};

pub const QuestInfo = struct {
    pub const state_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const begin_timestamp_field_desc: FieldDesc = .{ .number = 10, .xor = 446 };
    pub const id_field_desc: FieldDesc = .{ .number = 13, .xor = 14370 };
};

pub const SystemSettings = struct {
    pub const input_settings_map_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
};

pub const UnlockInfo = struct {
    pub const unlocked_list_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
};

pub const VideoGetInfoCsReq = struct {
    pub const cmd_id: u16 = 6612;
};

pub const VideoGetInfoScRsp = struct {
    pub const cmd_id: u16 = 487;
    pub const retcode_field_desc: FieldDesc = .{ .number = 8, .xor = 1497 };
    pub const video_key_map_field_desc: FieldDesc = .{ .number = 12, .xor = 0 };
    pub const video_key_v2_map_field_desc: FieldDesc = .{ .number = 13, .xor = 0 };
};

// --- Named Protobuf Map Entries ---

pub const AvatarUnitInfoPropertiesEntry = struct {
    pub const key_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const value_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
};

pub const BuddyUnitInfoPropertiesEntry = struct {
    pub const key_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const value_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
};

pub const LayerRecordBattleDataRecordMapEntry = struct {
    pub const key_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const value_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
};

pub const NpcInfoInteractsInfoEntry = struct {
    pub const key_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const value_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
};

pub const VideoGetInfoScRspVideoKeyMapEntry = struct {
    pub const key_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const value_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
};

pub const VideoGetInfoScRspVideoKeyV2MapEntry = struct {
    pub const key_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const value_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
};
