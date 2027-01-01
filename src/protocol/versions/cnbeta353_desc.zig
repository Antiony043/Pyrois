// SPDX-License-Identifier: AGPL-3.0-only
// Aethon protocol descriptor table for CNBetaWin3.5.3.
// Adapted from upstream ReversedRooms / analytics-server AGPL-3.0 protocol definitions (see THIRD_PARTY.md).
const FieldDesc = @import("../protobuf.zig").FieldDesc;

pub const schema_magic = "AETHON01";
pub const client_version = "CNBetaWin3.5.3";
pub const pe_timestamp: u32 = 0x6b24443c;

// --- 1. 登录、握手与会话 (Login, Handshake & Session) ---

pub const DummyScRsp = struct {
    pub const cmd_id: u16 = 5508;
    pub const retcode_field_desc: FieldDesc = .{ .number = 12, .xor = 762 };
};

pub const GetAuthkeyCsReq = struct {
    pub const cmd_id: u16 = 5289;
};

pub const GetSelfBasicInfoCsReq = struct {
    pub const cmd_id: u16 = 7907;
};

pub const GetSelfBasicInfoScRsp = struct {
    pub const cmd_id: u16 = 263;
    pub const retcode_field_desc: FieldDesc = .{ .number = 2, .xor = 15325 };
    pub const self_basic_info_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
};

pub const GetServerTimestampCsReq = struct {
    pub const cmd_id: u16 = 274;
};

pub const GetServerTimestampScRsp = struct {
    pub const cmd_id: u16 = 9379;
    pub const retcode_field_desc: FieldDesc = .{ .number = 9, .xor = 1768 };
    pub const utc_offset_field_desc: FieldDesc = .{ .number = 11, .xor = 927 };
    pub const timestamp_field_desc: FieldDesc = .{ .number = 5, .xor = 5480 };
};

pub const KeepAliveNotify = struct {
    pub const cmd_id: u16 = 8074;
    pub const data_field_desc: FieldDesc = .{ .number = 12, .xor = 0 };
};

pub const PacketHead = struct {
    pub const packet_id_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const ack_packet_id_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
};

pub const PlayerGetTokenCsReq = struct {
    pub const cmd_id: u16 = 6698;
    pub const client_rand_key_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
    pub const account_uid_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
    pub const rsa_ver_field_desc: FieldDesc = .{ .number = 5, .xor = 10692 };
    pub const token_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
    pub const uid_field_desc: FieldDesc = .{ .number = 6, .xor = 15921 };
    pub const device_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
};

pub const PlayerGetTokenScRsp = struct {
    pub const cmd_id: u16 = 8734;
    pub const uid_field_desc: FieldDesc = .{ .number = 4, .xor = 363 };
    pub const blacklist_reason_field_desc: FieldDesc = .{ .number = 5, .xor = 1413 };
    pub const retcode_field_desc: FieldDesc = .{ .number = 6, .xor = 3007 };
    pub const server_rand_key_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
    pub const blacklist_end_timestamp_field_desc: FieldDesc = .{ .number = 12, .xor = 13346 };
    pub const sign_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
};

pub const PlayerKickScNotify = struct {
    pub const cmd_id: u16 = 7312;
    pub const reason_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
};

pub const PlayerLoginCsReq = struct {
    pub const cmd_id: u16 = 8695;
};

pub const PlayerLoginScRsp = struct {
    pub const cmd_id: u16 = 6361;
};

pub const PlayerLogoutCsNotify = struct {
    pub const cmd_id: u16 = 3252;
};

pub const PlayerSyncScNotify = struct {
    pub const cmd_id: u16 = 4210;
    pub const avatar_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const item_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const self_basic_info_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const buddy_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const misc_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
    pub const big_scene_field_desc: FieldDesc = .{ .number = 1049, .xor = 0 };
    pub const hadal_zone_field_desc: FieldDesc = .{ .number = 1729, .xor = 0 };
};

pub const SelfBasicInfo = struct {
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 6, .xor = 4377 };
    pub const control_avatar_id_field_desc: FieldDesc = .{ .number = 7, .xor = 4775 };
    pub const level_field_desc: FieldDesc = .{ .number = 1, .xor = 523 };
    pub const name_change_times_field_desc: FieldDesc = .{ .number = 5, .xor = 13044 };
    pub const world_level_field_desc: FieldDesc = .{ .number = 15, .xor = 16241 };
    pub const exp_field_desc: FieldDesc = .{ .number = 4, .xor = 14334 };
    pub const role_create_time_field_desc: FieldDesc = .{ .number = 3, .xor = 14637 };
    pub const nick_name_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
    pub const control_guise_avatar_id_field_desc: FieldDesc = .{ .number = 464, .xor = 561 };
    pub const combat_avatar_id_field_desc: FieldDesc = .{ .number = 1442, .xor = 3605 };
};

// --- 2. 主城与交互 (Main City & Interaction) ---

pub const ActionInfo = struct {
    pub const action_type_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const body_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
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
    pub const area_progress_field_desc: FieldDesc = .{ .number = 14, .xor = 3655 };
    pub const is_unlocked_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
    pub const group_id_field_desc: FieldDesc = .{ .number = 11, .xor = 2705 };
};

pub const AreaMapData = struct {
    pub const street_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const group_field_desc: FieldDesc = .{ .number = 7, .xor = 0 };
};

pub const AreaStreetInfo = struct {
    pub const is_area_pop_show_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
    pub const is_urban_area_show_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
    pub const is_unlocked_field_desc: FieldDesc = .{ .number = 13, .xor = 0 };
    pub const area_progress_field_desc: FieldDesc = .{ .number = 11, .xor = 6839 };
    pub const is_3d_area_show_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
    pub const area_id_field_desc: FieldDesc = .{ .number = 7, .xor = 1434 };
};

pub const ConfigShowTip = struct {
    pub const tip_id_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
};

pub const EnterSceneScNotify = struct {
    pub const cmd_id: u16 = 9113;
    pub const scene_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
    pub const dungeon_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
};

pub const EnterSectionCompleteCsReq = struct {
    pub const cmd_id: u16 = 9368;
};

pub const EnterSectionCompleteScRsp = struct {
    pub const cmd_id: u16 = 4963;
};

pub const EnterSectionCsReq = struct {
    pub const cmd_id: u16 = 8930;
    pub const section_id_field_desc: FieldDesc = .{ .number = 1, .xor = 10514 };
    pub const transform_id_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
    pub const reason_field_desc: FieldDesc = .{ .number = 5, .xor = 1101 };
    pub const position_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const tag_field_desc: FieldDesc = .{ .number = 14, .xor = 14475 };
};

pub const EnterWorldCsReq = struct {
    pub const cmd_id: u16 = 173;
};

pub const EnterWorldScRsp = struct {
    pub const cmd_id: u16 = 7547;
    pub const retcode_field_desc: FieldDesc = .{ .number = 3, .xor = 4351 };
};

pub const GetAreaMapDataCsReq = struct {
    pub const cmd_id: u16 = 9648;
};

pub const GetAreaMapDataScRsp = struct {
    pub const cmd_id: u16 = 6332;
    pub const retcode_field_desc: FieldDesc = .{ .number = 14, .xor = 7030 };
    pub const data_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
};

pub const GetNewAreaPortalListCsReq = struct {
    pub const cmd_id: u16 = 6701;
};

pub const GetNewAreaPortalListScRsp = struct {
    pub const cmd_id: u16 = 716;
    pub const retcode_field_desc: FieldDesc = .{ .number = 6, .xor = 3551 };
};

pub const HallRefreshScNotify = struct {
    pub const cmd_id: u16 = 3784;
    pub const force_refresh_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
    pub const control_avatar_id_field_desc: FieldDesc = .{ .number = 14, .xor = 10479 };
    pub const section_id_field_desc: FieldDesc = .{ .number = 9, .xor = 26 };
    pub const npc_list_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const control_guise_avatar_id_field_desc: FieldDesc = .{ .number = 13, .xor = 12173 };
    pub const day_of_week_field_desc: FieldDesc = .{ .number = 620, .xor = 5062 };
    pub const scene_time_in_minutes_field_desc: FieldDesc = .{ .number = 1141, .xor = 3991 };
};

pub const HallSceneData = struct {
    pub const section_id_field_desc: FieldDesc = .{ .number = 14, .xor = 6156 };
    pub const npc_list_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const position_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const scene_time_in_minutes_field_desc: FieldDesc = .{ .number = 9, .xor = 7589 };
    pub const control_guise_avatar_id_field_desc: FieldDesc = .{ .number = 4, .xor = 5034 };
    pub const control_avatar_id_field_desc: FieldDesc = .{ .number = 1899, .xor = 6748 };
    pub const day_of_week_field_desc: FieldDesc = .{ .number = 585, .xor = 4225 };
    pub const transform_id_field_desc: FieldDesc = .{ .number = 744, .xor = 0 };
};

pub const InteractInfo = struct {
    pub const scale_x_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
    pub const interact_target_list_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
    pub const scale_y_field_desc: FieldDesc = .{ .number = 12, .xor = 0 };
    pub const name_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
    pub const scale_z_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
    pub const scale_w_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
    pub const tag_id_field_desc: FieldDesc = .{ .number = 1, .xor = 8404 };
    pub const scale_r_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
};

pub const InteractWithUnitCsReq = struct {
    pub const cmd_id: u16 = 5986;
    pub const type_field_desc: FieldDesc = .{ .number = 13, .xor = 0 };
    pub const interact_id_field_desc: FieldDesc = .{ .number = 10, .xor = 7088 };
};

pub const LeaveCurSceneCsReq = struct {
    pub const cmd_id: u16 = 4927;
};

pub const ModMainCityTimeCsReq = struct {
    pub const cmd_id: u16 = 2066;
    pub const time_period_field_desc: FieldDesc = .{ .number = 8, .xor = 4974 };
};

pub const NpcInfo = struct {
    pub const is_active_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
    pub const npc_id_field_desc: FieldDesc = .{ .number = 5, .xor = 9448 };
    pub const interacts_info_field_desc: FieldDesc = .{ .number = 7, .xor = 0 };
};

pub const SavePosInMainCityCsReq = struct {
    pub const cmd_id: u16 = 4336;
    pub const real_save_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
    pub const position_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const section_id_field_desc: FieldDesc = .{ .number = 1, .xor = 171 };
};

pub const SceneData = struct {
    pub const fight_scene_data_field_desc: FieldDesc = .{ .number = 13, .xor = 0 };
    pub const hadal_zone_scene_data_field_desc: FieldDesc = .{ .number = 12, .xor = 0 };
    pub const play_type_field_desc: FieldDesc = .{ .number = 5, .xor = 14466 };
    pub const enemy_property_scale_field_desc: FieldDesc = .{ .number = 4, .xor = 11660 };
    pub const scene_type_field_desc: FieldDesc = .{ .number = 8, .xor = 14577 };
    pub const scene_id_field_desc: FieldDesc = .{ .number = 11, .xor = 7367 };
    pub const hall_scene_data_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
};

pub const ScenePerformInfo = struct {
    pub const time_field_desc: FieldDesc = .{ .number = 7, .xor = 0 };
};

pub const SceneRewardInfo = struct {};

pub const SectionEventScNotify = struct {
    pub const cmd_id: u16 = 7813;
    pub const tag_field_desc: FieldDesc = .{ .number = 13, .xor = 4886 };
    pub const section_id_field_desc: FieldDesc = .{ .number = 3, .xor = 8050 };
    pub const action_list_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
};

pub const SectionRefreshCsReq = struct {
    pub const cmd_id: u16 = 9144;
};

pub const SectionRefreshScRsp = struct {
    pub const cmd_id: u16 = 5475;
    pub const retcode_field_desc: FieldDesc = .{ .number = 2, .xor = 7003 };
};

pub const TeleportUnlockInfo = struct {
    pub const unlocked_list_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
};

pub const Transform = struct {
    pub const position_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const rotation_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
};

pub const UrbanAreaShowCsReq = struct {
    pub const cmd_id: u16 = 1259;
};

pub const UrbanAreaShowInfo = struct {
    pub const is_3d_area_show_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
    pub const is_area_pop_show_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
    pub const area_id_field_desc: FieldDesc = .{ .number = 2, .xor = 1916 };
    pub const is_urban_area_show_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
};

// --- 3. 大世界与楼层 (Big Scene & Floors) ---

pub const ActiveRollbackPointCsReq = struct {
    pub const cmd_id: u16 = 3800;
    pub const group_id_field_desc: FieldDesc = .{ .number = 14, .xor = 291 };
    pub const point_name_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const rollback_point_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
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
    pub const scene_avatar_list_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const cur_scene_avatar_list_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
    pub const cur_buddy_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
    pub const is_team_replaced_field_desc: FieldDesc = .{ .number = 438, .xor = 0 };
};

pub const BigSceneTeamData = struct {
    pub const cur_buddy_field_desc: FieldDesc = .{ .number = 7, .xor = 0 };
    pub const scene_avatar_list_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
    pub const cur_scene_avatar_list_field_desc: FieldDesc = .{ .number = 12, .xor = 0 };
};

pub const BigSceneTeamReplaceCsReq = struct {
    pub const cmd_id: u16 = 4404;
    pub const new_team_avatar_id_list_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
    pub const buddy_id_field_desc: FieldDesc = .{ .number = 7, .xor = 9946 };
};

pub const EnterFloorCsReq = struct {
    pub const cmd_id: u16 = 6760;
    pub const rollback_point_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
    pub const floor_id_field_desc: FieldDesc = .{ .number = 1, .xor = 3139 };
    pub const floor_md5_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
};

pub const EnterFloorDoneCsReq = struct {
    pub const cmd_id: u16 = 7255;
    pub const floor_md5_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
    pub const floor_version_field_desc: FieldDesc = .{ .number = 13, .xor = 3520 };
};

pub const EnterFloorScNotify = struct {
    pub const cmd_id: u16 = 9044;
    pub const floor_id_field_desc: FieldDesc = .{ .number = 7, .xor = 9151 };
    pub const time_in_minutes_field_desc: FieldDesc = .{ .number = 11, .xor = 3557 };
    pub const floor_position_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const day_of_week_field_desc: FieldDesc = .{ .number = 13, .xor = 8299 };
    pub const rollback_point_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const control_entity_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
    pub const scene_id_field_desc: FieldDesc = .{ .number = 14, .xor = 10686 };
    pub const pos_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const big_scene_team_field_desc: FieldDesc = .{ .number = 1685, .xor = 0 };
};

pub const BigSceneDungeonFloorInfo = struct {
    pub const floor_id_field_desc: FieldDesc = .{ .number = 14, .xor = 4788 };
};

pub const BigSceneDungeonHadalInfo = struct {
    pub const layer_index_field_desc: FieldDesc = .{ .number = 5, .xor = 16039 };
    pub const room_index_field_desc: FieldDesc = .{ .number = 6, .xor = 5227 };
    pub const layer_item_id_field_desc: FieldDesc = .{ .number = 8, .xor = 8393 };
    pub const zone_id_field_desc: FieldDesc = .{ .number = 12, .xor = 8679 };
    pub const sub_layer_index_field_desc: FieldDesc = .{ .number = 14, .xor = 2655 };
};

pub const BigSceneDungeonSeedInfo = struct {
    pub const seed_field_desc: FieldDesc = .{ .number = 5, .xor = 10357 };
    pub const quest_id_field_desc: FieldDesc = .{ .number = 8, .xor = 7353 };
};

pub const BigSceneDungeonInfo = struct {
    pub const floor_list_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const big_scene_id_field_desc: FieldDesc = .{ .number = 13, .xor = 337 };
    pub const dungeon_uid_field_desc: FieldDesc = .{ .number = 644, .xor = 1172 };
    pub const hadal_info_field_desc: FieldDesc = .{ .number = 764, .xor = 0 };
    pub const seed_info_field_desc: FieldDesc = .{ .number = 1312, .xor = 0 };
};

pub const BigSceneDungeonEnterScNotify = struct {
    pub const cmd_id: u16 = 976;
    pub const dungeon_info_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
};

pub const BigSceneDungeonHadalEnd = struct {
    pub const fight_result_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
};

pub const BigSceneDungeonEndInfo = struct {
    pub const score_field_desc: FieldDesc = .{ .number = 8, .xor = 958 };
    pub const param_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
    pub const end_type_field_desc: FieldDesc = .{ .number = 12, .xor = 0 };
    pub const hadal_end_field_desc: FieldDesc = .{ .number = 1566, .xor = 0 };
};

pub const EndBigSceneDungeonCsReq = struct {
    pub const cmd_id: u16 = 8521;
    pub const end_info_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
};

pub const EndBigSceneDungeonScRsp = struct {
    pub const cmd_id: u16 = 9860;
    pub const retcode_field_desc: FieldDesc = .{ .number = 6, .xor = 7840 };
};

pub const RestartBigSceneDungeonCsReq = struct {
    pub const cmd_id: u16 = 3240;
};

pub const LeaveBigSceneDungeonCsReq = struct {
    pub const cmd_id: u16 = 3809;
};

pub const BigSceneDungeonQuestResult = struct {
    pub const quest_id_field_desc: FieldDesc = .{ .number = 8, .xor = 5322 };
    pub const rank_field_desc: FieldDesc = .{ .number = 9, .xor = 4670 };
    pub const avatar_contribution_list_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
};

pub const BigSceneDungeonHadalSummary = struct {
    pub const hadal_summary_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
};

pub const BigSceneDungeonEndSummary = struct {
    pub const hadal_summary_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
    pub const quest_result_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
};

pub const BigSceneDungeonEndScNotify = struct {
    pub const cmd_id: u16 = 8191;
    pub const summary_field_desc: FieldDesc = .{ .number = 7, .xor = 0 };
    pub const result_field_desc: FieldDesc = .{ .number = 13, .xor = 3889 };
};

pub const EntityMotionInfo = struct {
    pub const entity_id_field_desc: FieldDesc = .{ .number = 13, .xor = 7408 };
    pub const rotation_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const position_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
};

pub const FloorPositionInfo = struct {
    pub const player_position_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const player_rotation_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
};

pub const GetBigSceneDataCsReq = struct {
    pub const cmd_id: u16 = 9375;
};

pub const GetBigSceneDataScRsp = struct {
    pub const cmd_id: u16 = 999;
    pub const big_scene_team_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
    pub const retcode_field_desc: FieldDesc = .{ .number = 2, .xor = 180 };
};

pub const GetFloorActiveGroupListCsReq = struct {
    pub const cmd_id: u16 = 3789;
    pub const floor_id_field_desc: FieldDesc = .{ .number = 3, .xor = 12282 };
};

pub const GetFloorActiveGroupListScRsp = struct {
    pub const cmd_id: u16 = 122;
    pub const retcode_field_desc: FieldDesc = .{ .number = 2, .xor = 15926 };
    pub const group_id_list_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
};

pub const GetFloorBlockedGroupListCsReq = struct {
    pub const cmd_id: u16 = 1591;
    pub const floor_id_field_desc: FieldDesc = .{ .number = 14, .xor = 12223 };
};

pub const GetFloorBlockedGroupListScRsp = struct {
    pub const cmd_id: u16 = 3241;
    pub const blocked_group_id_list_field_desc: FieldDesc = .{ .number = 13, .xor = 0 };
    pub const retcode_field_desc: FieldDesc = .{ .number = 2, .xor = 2381 };
};

pub const GetFloorGroupMemberListCsReq = struct {
    pub const cmd_id: u16 = 3259;
    pub const floor_id_field_desc: FieldDesc = .{ .number = 13, .xor = 7127 };
};

pub const GetFloorGroupMemberListScRsp = struct {
    pub const cmd_id: u16 = 9082;
    pub const active_group_member_list_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const retcode_field_desc: FieldDesc = .{ .number = 8, .xor = 8893 };
};

pub const GroupMemberCreateScNotify = struct {
    pub const cmd_id: u16 = 4058;
    pub const group_member_list_field_desc: FieldDesc = .{ .number = 12, .xor = 0 };
};

pub const GroupMemberId = struct {
    pub const group_id_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const config_id_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
};

pub const GroupOrderReadyScNotify = struct {
    pub const cmd_id: u16 = 6431;
    pub const group_info_field_desc: FieldDesc = .{ .number = 7, .xor = 0 };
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
    pub const cmd_id: u16 = 189;
    pub const entity_list_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
    pub const param_field_desc: FieldDesc = .{ .number = 10, .xor = 2368 };
    pub const appear_type_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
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
    pub const cmd_id: u16 = 8231;
    pub const motion_list_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
    pub const entity_motion_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const floor_id_field_desc: FieldDesc = .{ .number = 9, .xor = 12924 };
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

pub const Vector3 = struct {
    pub const x_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const y_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const z_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
};

// --- 4. 角色、音擎、驱动盘与邦布 (Avatar, Weapon, Drive Disc & Buddy) ---

pub const AvatarActionInfo = struct {
    pub const id_field_desc: FieldDesc = .{ .number = 14, .xor = 7245 };
    pub const is_unlocked_field_desc: FieldDesc = .{ .number = 13, .xor = 0 };
};

pub const AvatarFavoriteCsReq = struct {
    pub const cmd_id: u16 = 903;
    pub const is_favorite_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 7, .xor = 11942 };
};

pub const AvatarInfo = struct {
    pub const is_favorite_field_desc: FieldDesc = .{ .number = 12, .xor = 0 };
    pub const dressed_equip_list_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
    pub const level_field_desc: FieldDesc = .{ .number = 6, .xor = 15229 };
    pub const rank_field_desc: FieldDesc = .{ .number = 5, .xor = 5955 };
    pub const exp_field_desc: FieldDesc = .{ .number = 8, .xor = 13380 };
    pub const cur_weapon_uid_field_desc: FieldDesc = .{ .number = 7, .xor = 4940 };
    pub const mindscape_tab_state_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const show_weapon_type_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
    pub const skill_type_level_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
    pub const passive_skill_level_field_desc: FieldDesc = .{ .number = 2, .xor = 15045 };
    pub const id_field_desc: FieldDesc = .{ .number = 11, .xor = 5205 };
    pub const unlocked_talent_num_field_desc: FieldDesc = .{ .number = 1, .xor = 11966 };
    pub const is_awake_enabled_field_desc: FieldDesc = .{ .number = 1883, .xor = 0 };
    pub const awake_id_field_desc: FieldDesc = .{ .number = 1131, .xor = 11637 };
    pub const avatar_skin_id_field_desc: FieldDesc = .{ .number = 45, .xor = 5761 };
    pub const cur_form_id_field_desc: FieldDesc = .{ .number = 1149, .xor = 15044 };
    pub const is_awake_available_field_desc: FieldDesc = .{ .number = 198, .xor = 0 };
};

pub const AvatarSetAwakeCsReq = struct {
    pub const cmd_id: u16 = 905;
    pub const awake_id_field_desc: FieldDesc = .{ .number = 9, .xor = 1024 };
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 8, .xor = 11410 };
    pub const is_awake_enabled_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
};

pub const AvatarSetFormCsReq = struct {
    pub const cmd_id: u16 = 7071;
    pub const form_id_field_desc: FieldDesc = .{ .number = 3, .xor = 7067 };
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 4, .xor = 10091 };
};

pub const AvatarShowWeaponToggleCsReq = struct {
    pub const cmd_id: u16 = 9675;
    pub const show_weapon_type_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 6, .xor = 8653 };
};

pub const AvatarSkillLevel = struct {
    pub const skill_type_field_desc: FieldDesc = .{ .number = 14, .xor = 5790 };
    pub const level_field_desc: FieldDesc = .{ .number = 4, .xor = 99 };
};

pub const AvatarSkinDressCsReq = struct {
    pub const cmd_id: u16 = 1463;
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 9, .xor = 1385 };
    pub const avatar_skin_id_field_desc: FieldDesc = .{ .number = 3, .xor = 12335 };
};

pub const AvatarSkinUnDressCsReq = struct {
    pub const cmd_id: u16 = 3468;
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 2, .xor = 12901 };
};

pub const AvatarSync = struct {
    pub const avatar_list_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
};

pub const AvatarUnitInfo = struct {
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const properties_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
};

pub const AvatarUnlockAwakeCsReq = struct {
    pub const cmd_id: u16 = 8259;
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 12, .xor = 7751 };
};

pub const BuddyInfo = struct {
    pub const level_field_desc: FieldDesc = .{ .number = 14, .xor = 16333 };
    pub const star_field_desc: FieldDesc = .{ .number = 8, .xor = 12485 };
    pub const skill_type_level_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
    pub const rank_field_desc: FieldDesc = .{ .number = 5, .xor = 2929 };
    pub const id_field_desc: FieldDesc = .{ .number = 9, .xor = 12976 };
    pub const is_favorite_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const exp_field_desc: FieldDesc = .{ .number = 4, .xor = 15878 };
};

pub const BuddySkillLevel = struct {
    pub const level_field_desc: FieldDesc = .{ .number = 8, .xor = 13378 };
    pub const skill_type_field_desc: FieldDesc = .{ .number = 15, .xor = 11069 };
};

pub const BuddySync = struct {
    pub const buddy_list_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
};

pub const BuddyUnitInfo = struct {
    pub const buddy_id_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const properties_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const type_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
};

pub const DressedEquip = struct {
    pub const index_field_desc: FieldDesc = .{ .number = 3, .xor = 7287 };
    pub const equip_uid_field_desc: FieldDesc = .{ .number = 7, .xor = 2960 };
};

pub const EquipDecomposeCsReq = struct {
    pub const cmd_id: u16 = 9859;
    pub const equip_uid_list_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
};

pub const EquipDiscardCsReq = struct {
    pub const cmd_id: u16 = 8633;
    pub const trashed_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const equip_uid_list_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const equip_uid_field_desc: FieldDesc = .{ .number = 15, .xor = 721 };
};

pub const EquipInfo = struct {
    pub const id_field_desc: FieldDesc = .{ .number = 5, .xor = 7784 };
    pub const lock_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const level_field_desc: FieldDesc = .{ .number = 8, .xor = 15806 };
    pub const propertys_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
    pub const is_trashed_field_desc: FieldDesc = .{ .number = 13, .xor = 0 };
    pub const sub_propertys_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
    pub const uid_field_desc: FieldDesc = .{ .number = 2, .xor = 1595 };
    pub const star_field_desc: FieldDesc = .{ .number = 1, .xor = 5588 };
    pub const exp_field_desc: FieldDesc = .{ .number = 10, .xor = 6086 };
    pub const is_locked_flag_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
};

pub const EquipLockCsReq = struct {
    pub const cmd_id: u16 = 419;
    pub const equip_uid_list_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const locked_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
    pub const equip_uid_field_desc: FieldDesc = .{ .number = 13, .xor = 5465 };
};

pub const EquipProperty = struct {
    pub const base_value_field_desc: FieldDesc = .{ .number = 8, .xor = 6569 };
    pub const add_value_field_desc: FieldDesc = .{ .number = 13, .xor = 15203 };
    pub const key_field_desc: FieldDesc = .{ .number = 15, .xor = 11796 };
};

pub const EquipmentDressCsReq = struct {
    pub const cmd_id: u16 = 8219;
    pub const equip_uid_field_desc: FieldDesc = .{ .number = 7, .xor = 7042 };
    pub const dress_index_field_desc: FieldDesc = .{ .number = 15, .xor = 12442 };
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 8, .xor = 5349 };
};

pub const EquipmentDressParam = struct {
    pub const dress_index_field_desc: FieldDesc = .{ .number = 9, .xor = 9439 };
    pub const equip_uid_field_desc: FieldDesc = .{ .number = 14, .xor = 5707 };
};

pub const EquipmentSuitDressCsReq = struct {
    pub const cmd_id: u16 = 2618;
    pub const param_list_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 8, .xor = 2381 };
};

pub const EquipmentUnDressCsReq = struct {
    pub const cmd_id: u16 = 5931;
    pub const undress_index_list_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 5, .xor = 12799 };
};

pub const GetAvatarDataCsReq = struct {
    pub const cmd_id: u16 = 9180;
};

pub const GetAvatarDataScRsp = struct {
    pub const cmd_id: u16 = 9851;
    pub const retcode_field_desc: FieldDesc = .{ .number = 13, .xor = 7892 };
    pub const avatar_list_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
};

pub const GetBuddyDataCsReq = struct {
    pub const cmd_id: u16 = 3315;
};

pub const GetBuddyDataScRsp = struct {
    pub const cmd_id: u16 = 1283;
    pub const buddy_list_field_desc: FieldDesc = .{ .number = 12, .xor = 0 };
    pub const retcode_field_desc: FieldDesc = .{ .number = 11, .xor = 13378 };
};

pub const GetEquipDataCsReq = struct {
    pub const cmd_id: u16 = 3054;
};

pub const GetEquipDataScRsp = struct {
    pub const cmd_id: u16 = 6770;
    pub const retcode_field_desc: FieldDesc = .{ .number = 10, .xor = 13344 };
    pub const equip_list_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
};

pub const GetItemDataCsReq = struct {
    pub const cmd_id: u16 = 2286;
};

pub const GetItemDataScRsp = struct {
    pub const cmd_id: u16 = 9676;
    pub const material_list_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const retcode_field_desc: FieldDesc = .{ .number = 9, .xor = 10671 };
};

pub const GetWeaponDataCsReq = struct {
    pub const cmd_id: u16 = 8887;
};

pub const GetWeaponDataScRsp = struct {
    pub const cmd_id: u16 = 1490;
    pub const retcode_field_desc: FieldDesc = .{ .number = 13, .xor = 7120 };
    pub const weapon_list_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
};

pub const ItemSync = struct {
    pub const del_ids_1_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const equip_list_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
    pub const del_ids_5_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const del_ids_6_field_desc: FieldDesc = .{ .number = 7, .xor = 0 };
    pub const del_ids_7_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
    pub const weapon_list_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
    pub const del_ids_10_field_desc: FieldDesc = .{ .number = 13, .xor = 0 };
    pub const material_list_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const del_ids_14_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
    pub const del_ids_15_field_desc: FieldDesc = .{ .number = 12, .xor = 0 };
};

pub const MaterialInfo = struct {
    pub const id_field_desc: FieldDesc = .{ .number = 9, .xor = 16234 };
    pub const count_field_desc: FieldDesc = .{ .number = 13, .xor = 16211 };
};

pub const MindscapeChangeTabStateCsReq = struct {
    pub const cmd_id: u16 = 1476;
    pub const mindscape_tab_state_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 8, .xor = 10350 };
};

pub const ModAvatarCsReq = struct {
    pub const cmd_id: u16 = 4206;
    pub const control_avatar_id_field_desc: FieldDesc = .{ .number = 2, .xor = 14815 };
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 5, .xor = 13945 };
    pub const type_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const control_guise_avatar_id_field_desc: FieldDesc = .{ .number = 3, .xor = 8557 };
};

pub const ModPostGirlCsReq = struct {
    pub const cmd_id: u16 = 4179;
    pub const show_post_girl_id_list_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
    pub const post_girl_random_toggle_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
};

pub const PlayerAccessoryData = struct {
    pub const control_guise_avatar_id_field_desc: FieldDesc = .{ .number = 7, .xor = 15820 };
    pub const player_accessory_list_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const control_guise_avatar_skin_id_field_desc: FieldDesc = .{ .number = 12, .xor = 7779 };
};

pub const PlayerAccessoryInfo = struct {
    pub const avatar_skin_id_field_desc: FieldDesc = .{ .number = 11, .xor = 15166 };
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 3, .xor = 2265 };
};

pub const PlayerAccessorySync = struct {
    pub const player_accessory_list_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const control_guise_avatar_skin_id_field_desc: FieldDesc = .{ .number = 3, .xor = 14089 };
    pub const control_guise_avatar_id_field_desc: FieldDesc = .{ .number = 11, .xor = 10324 };
};

pub const PostGirlInfo = struct {
    pub const post_girl_item_list_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
    pub const show_post_girl_id_list_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
    pub const post_girl_random_toggle_field_desc: FieldDesc = .{ .number = 7, .xor = 0 };
};

pub const PostGirlItem = struct {
    pub const id_field_desc: FieldDesc = .{ .number = 11, .xor = 8790 };
};

pub const PostGirlSync = struct {
    pub const show_post_girl_id_list_field_desc: FieldDesc = .{ .number = 7, .xor = 0 };
    pub const post_girl_random_toggle_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
};

pub const QuickTeam = struct {
    pub const slot_field_desc: FieldDesc = .{ .number = 7, .xor = 4126 };
    pub const buddy_list_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
    pub const avatar_list_field_desc: FieldDesc = .{ .number = 13, .xor = 0 };
    pub const name_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
};

pub const QuickTeamAvatar = struct {
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 11, .xor = 4231 };
};

pub const QuickTeamBuddy = struct {
    pub const buddy_id_field_desc: FieldDesc = .{ .number = 9, .xor = 1203 };
};

pub const QuickTeamData = struct {
    pub const quick_team_list_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
};

pub const QuickTeamEditCsReq = struct {
    pub const cmd_id: u16 = 6317;
    pub const quick_team_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
};

pub const QuickTeamModNameCsReq = struct {
    pub const cmd_id: u16 = 5609;
    pub const name_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const slot_field_desc: FieldDesc = .{ .number = 12, .xor = 2370 };
};

pub const QuickTeamSync = struct {
    pub const quick_team_list_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
};

pub const SavePlayerAccessoryCsReq = struct {
    pub const cmd_id: u16 = 2911;
    pub const player_accessory_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
};

pub const WeaponDressCsReq = struct {
    pub const cmd_id: u16 = 1343;
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 8, .xor = 14421 };
    pub const weapon_uid_field_desc: FieldDesc = .{ .number = 14, .xor = 9482 };
};

pub const WeaponInfo = struct {
    pub const refine_level_field_desc: FieldDesc = .{ .number = 7, .xor = 334 };
    pub const uid_field_desc: FieldDesc = .{ .number = 1, .xor = 1370 };
    pub const exp_field_desc: FieldDesc = .{ .number = 10, .xor = 5767 };
    pub const id_field_desc: FieldDesc = .{ .number = 2, .xor = 11788 };
    pub const level_field_desc: FieldDesc = .{ .number = 12, .xor = 11948 };
    pub const lock_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const star_field_desc: FieldDesc = .{ .number = 13, .xor = 7023 };
};

pub const WeaponUnDressCsReq = struct {
    pub const cmd_id: u16 = 3676;
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 11, .xor = 15898 };
};

// --- 5. 战斗、危局与训练 (Battle, Hadal & Training) ---

pub const AbyssArpeggioGetDataCsReq = struct {
    pub const cmd_id: u16 = 8467;
};

pub const AbyssGetDataCsReq = struct {
    pub const cmd_id: u16 = 6427;
};

pub const AvatarContributionInfo = struct {
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const contribution_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
};

pub const BattleAnomalyStats = struct {
    pub const anomaly_type_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const count_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const damage_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
};

pub const BattleAvatarStats = struct {
    pub const avatar_id_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const alive_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const max_hp_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const init_hp_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
    pub const damage_field_desc: FieldDesc = .{ .number = 7, .xor = 0 };
    pub const skill_list_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
    pub const cur_hp_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
    pub const skill_damage_field_desc: FieldDesc = .{ .number = 25, .xor = 0 };
    pub const anomaly_list_field_desc: FieldDesc = .{ .number = 29, .xor = 0 };
};

pub const BattleBuddyStats = struct {
    pub const buddy_id_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const damage_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
};

pub const BattleDataRecord = struct {
    pub const avatar_member_list_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const buddy_member_data_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
};

pub const BattleInfo = struct {
    pub const battle_info_field_desc: FieldDesc = .{ .number = 13, .xor = 0 };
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
    pub const cmd_id: u16 = 9251;
    pub const level_field_desc: FieldDesc = .{ .number = 6, .xor = 11968 };
    pub const quest_id_field_desc: FieldDesc = .{ .number = 9, .xor = 12700 };
    pub const buddy_id_list_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const avatar_id_list_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
};

pub const BossBattleDungeonInfo = struct {
    pub const difficulty_field_desc: FieldDesc = .{ .number = 10, .xor = 5173 };
};

pub const BossBattleInfo = struct {
    pub const boss_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
    pub const double_elite_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
};

pub const BossInfo = struct {
    pub const unlocked_difficulty_list_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
    pub const last_difficulty_field_desc: FieldDesc = .{ .number = 10, .xor = 2971 };
};

pub const DoubleEliteDungeonInfo = struct {
    pub const difficulty_field_desc: FieldDesc = .{ .number = 1, .xor = 16223 };
};

pub const DoubleEliteInfo = struct {
    pub const selected_difficulty_field_desc: FieldDesc = .{ .number = 10, .xor = 14274 };
    pub const unlocked_difficulty_list_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
    pub const progress_list_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
};

pub const DoubleEliteProgress = struct {
    pub const is_init_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const quest_id_field_desc: FieldDesc = .{ .number = 15, .xor = 5990 };
};

pub const DungeonInfo = struct {
    pub const buddy_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
    pub const quest_id_field_desc: FieldDesc = .{ .number = 8, .xor = 15055 };
    pub const avatar_list_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const dungeon_package_info_field_desc: FieldDesc = .{ .number = 3, .xor = 0 };
    pub const double_elite_dungeon_field_desc: FieldDesc = .{ .number = 1009, .xor = 0 };
    pub const buddy_list_field_desc: FieldDesc = .{ .number = 1843, .xor = 0 };
    pub const quest_type_field_desc: FieldDesc = .{ .number = 641, .xor = 44 };
    pub const boss_battle_dungeon_field_desc: FieldDesc = .{ .number = 1161, .xor = 0 };
};

pub const DungeonPackageInfo = struct {
    pub const avatar_list_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const buddy_list_field_desc: FieldDesc = .{ .number = 12, .xor = 0 };
    pub const equip_list_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
    pub const weapon_list_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
};

pub const DungeonQuestFinishedScNotify = struct {
    pub const cmd_id: u16 = 3826;
    pub const avatar_contribution_list_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
    pub const quest_id_field_desc: FieldDesc = .{ .number = 6, .xor = 14201 };
    pub const rank_field_desc: FieldDesc = .{ .number = 3, .xor = 10390 };
    pub const result_field_desc: FieldDesc = .{ .number = 2, .xor = 4311 };
    pub const dungeon_summary_field_desc: FieldDesc = .{ .number = 616, .xor = 0 };
};

pub const DungeonSummary = struct {
    pub const hadal_summary_field_desc: FieldDesc = .{ .number = 12, .xor = 0 };
};

pub const EndBattleCsReq = struct {
    pub const cmd_id: u16 = 3776;
    pub const fight_result_field_desc: FieldDesc = .{ .number = 12, .xor = 0 };
};

pub const EndBattleScRsp = struct {
    pub const cmd_id: u16 = 2524;
    pub const fight_settle_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
    pub const retcode_field_desc: FieldDesc = .{ .number = 5, .xor = 5278 };
};

pub const FightResult = struct {
    pub const result_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const star_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const battle_stats_raw_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
    pub const total_time_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
    pub const battle_data_record_field_desc: FieldDesc = .{ .number = 40, .xor = 0 };
};

pub const FightSceneData = struct {
    pub const scene_perform_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const scene_reward_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
};

pub const FightSettle = struct {
    pub const rank_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
};

pub const GetBattleInfoCsReq = struct {
    pub const cmd_id: u16 = 605;
};

pub const GetBattleInfoScRsp = struct {
    pub const cmd_id: u16 = 7574;
    pub const retcode_field_desc: FieldDesc = .{ .number = 15, .xor = 12745 };
    pub const battle_info_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
};

pub const GetHadalZoneDataCsReq = struct {
    pub const cmd_id: u16 = 8168;
};

pub const GetHadalZoneDataScRsp = struct {
    pub const cmd_id: u16 = 7928;
    pub const retcode_field_desc: FieldDesc = .{ .number = 2, .xor = 14420 };
    pub const hadal_entrance_list_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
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
    pub const entrance_id_field_desc: FieldDesc = .{ .number = 14, .xor = 2754 };
    pub const state_field_desc: FieldDesc = .{ .number = 7, .xor = 0 };
    pub const cur_zone_record_sync_field_desc: FieldDesc = .{ .number = 10, .xor = 0 };
};

pub const HadalStatEndRoomCsReq = struct {
    pub const cmd_id: u16 = 9692;
    pub const result_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
};

pub const HadalZoneSceneData = struct {
    pub const second_room_avatar_id_list_field_desc: FieldDesc = .{ .number = 7, .xor = 0 };
    pub const room_index_field_desc: FieldDesc = .{ .number = 14, .xor = 597 };
    pub const first_room_buddy_id_field_desc: FieldDesc = .{ .number = 15, .xor = 12884 };
    pub const layer_index_field_desc: FieldDesc = .{ .number = 3, .xor = 1506 };
    pub const zone_id_field_desc: FieldDesc = .{ .number = 11, .xor = 16067 };
    pub const first_room_avatar_id_list_field_desc: FieldDesc = .{ .number = 12, .xor = 0 };
    pub const scene_perform_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const second_room_buddy_id_field_desc: FieldDesc = .{ .number = 13, .xor = 3635 };
    pub const layer_item_id_field_desc: FieldDesc = .{ .number = 10, .xor = 13102 };
};

pub const HadalZoneSync = struct {
    pub const sync_entrance_list_field_desc: FieldDesc = .{ .number = 13, .xor = 0 };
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
    pub const cmd_id: u16 = 6876;
};

pub const RestartHadalZoneBattleScRsp = struct {
    pub const cmd_id: u16 = 5586;
    pub const retcode_field_desc: FieldDesc = .{ .number = 2, .xor = 9121 };
};

pub const StartHadalZoneBattleCsReq = struct {
    pub const cmd_id: u16 = 2823;
    pub const first_room_buddy_id_field_desc: FieldDesc = .{ .number = 9, .xor = 2088 };
    pub const room_index_field_desc: FieldDesc = .{ .number = 8, .xor = 15260 };
    pub const second_room_buddy_id_field_desc: FieldDesc = .{ .number = 15, .xor = 2588 };
    pub const first_room_avatar_id_list_field_desc: FieldDesc = .{ .number = 7, .xor = 0 };
    pub const second_room_avatar_id_list_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const layer_item_id_field_desc: FieldDesc = .{ .number = 5, .xor = 12152 };
    pub const zone_id_field_desc: FieldDesc = .{ .number = 12, .xor = 2776 };
    pub const layer_index_field_desc: FieldDesc = .{ .number = 2, .xor = 14032 };
};

pub const StartHadalZoneBattleScRsp = struct {
    pub const cmd_id: u16 = 6954;
    pub const retcode_field_desc: FieldDesc = .{ .number = 4, .xor = 5397 };
};

pub const StartTrainingQuestCsReq = struct {
    pub const cmd_id: u16 = 6235;
    pub const buddy_id_field_desc: FieldDesc = .{ .number = 12, .xor = 12285 };
    pub const quest_id_field_desc: FieldDesc = .{ .number = 15, .xor = 1429 };
    pub const avatar_id_list_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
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
    pub const cmd_id: u16 = 1724;
    pub const master_mode_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
};

pub const CameraStickersInfo = struct {
    pub const id_field_desc: FieldDesc = .{ .number = 1, .xor = 8430 };
    pub const is_unlocked_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
};

pub const GetArchiveDataCsReq = struct {
    pub const cmd_id: u16 = 1930;
};

pub const GetArchiveDataScRsp = struct {
    pub const cmd_id: u16 = 554;
    pub const archive_data_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
    pub const retcode_field_desc: FieldDesc = .{ .number = 1, .xor = 5453 };
};

pub const GetHollowDataCsReq = struct {
    pub const cmd_id: u16 = 9685;
};

pub const GetHollowDataScRsp = struct {
    pub const cmd_id: u16 = 598;
    pub const retcode_field_desc: FieldDesc = .{ .number = 6, .xor = 3682 };
    pub const hollow_data_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
};

pub const GetMiscDataCsReq = struct {
    pub const cmd_id: u16 = 9646;
};

pub const GetMiscDataScRsp = struct {
    pub const cmd_id: u16 = 4700;
    pub const data_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
    pub const retcode_field_desc: FieldDesc = .{ .number = 1, .xor = 15935 };
};

pub const GetQuestDataCsReq = struct {
    pub const cmd_id: u16 = 9223;
    pub const quest_type_field_desc: FieldDesc = .{ .number = 7, .xor = 1120 };
};

pub const GetQuestDataScRsp = struct {
    pub const cmd_id: u16 = 4082;
    pub const retcode_field_desc: FieldDesc = .{ .number = 11, .xor = 11420 };
    pub const quest_type_field_desc: FieldDesc = .{ .number = 4, .xor = 10269 };
    pub const quest_data_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
};

pub const GetSystemSettingsCsReq = struct {
    pub const cmd_id: u16 = 5517;
    pub const type_field_desc: FieldDesc = .{ .number = 2, .xor = 15143 };
};

pub const GetSystemSettingsScRsp = struct {
    pub const cmd_id: u16 = 1334;
    pub const type_field_desc: FieldDesc = .{ .number = 8, .xor = 4828 };
    pub const system_settings_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
    pub const retcode_field_desc: FieldDesc = .{ .number = 2, .xor = 3574 };
};

pub const GetWishlistDataCsReq = struct {
    pub const cmd_id: u16 = 9060;
};

pub const GetWishlistDataScRsp = struct {
    pub const cmd_id: u16 = 414;
    pub const retcode_field_desc: FieldDesc = .{ .number = 8, .xor = 8200 };
};

pub const HollowData = struct {};

pub const InputSettings = struct {
    pub const input_key_map_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
};

pub const MiscData = struct {
    pub const quick_team_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const unlock_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
    pub const post_girl_field_desc: FieldDesc = .{ .number = 12, .xor = 0 };
    pub const teleport_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const photo_camera_field_desc: FieldDesc = .{ .number = 1726, .xor = 0 };
    pub const player_accessory_field_desc: FieldDesc = .{ .number = 1732, .xor = 0 };
    pub const business_card_field_desc: FieldDesc = .{ .number = 2008, .xor = 0 };
};

pub const MiscSync = struct {
    pub const photo_camera_field_desc: FieldDesc = .{ .number = 1253, .xor = 0 };
    pub const quick_team_field_desc: FieldDesc = .{ .number = 1588, .xor = 0 };
    pub const business_card_field_desc: FieldDesc = .{ .number = 708, .xor = 0 };
    pub const post_girl_field_desc: FieldDesc = .{ .number = 1196, .xor = 0 };
    pub const player_accessory_field_desc: FieldDesc = .{ .number = 844, .xor = 0 };
};

pub const ModSystemSettingsCsReq = struct {
    pub const cmd_id: u16 = 6488;
    pub const input_settings_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
    pub const type_field_desc: FieldDesc = .{ .number = 4, .xor = 14650 };
};

pub const PhotoCameraData = struct {
    pub const master_mode_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
    pub const photo_filter_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
    pub const camera_stickers_field_desc: FieldDesc = .{ .number = 4, .xor = 0 };
    pub const avatar_action_field_desc: FieldDesc = .{ .number = 11, .xor = 0 };
    pub const photo_frame_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
};

pub const PhotoCameraSync = struct {
    pub const avatar_action_field_desc: FieldDesc = .{ .number = 6, .xor = 0 };
    pub const camera_stickers_field_desc: FieldDesc = .{ .number = 2, .xor = 0 };
    pub const photo_filter_field_desc: FieldDesc = .{ .number = 15, .xor = 0 };
    pub const photo_frame_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const master_mode_field_desc: FieldDesc = .{ .number = 5, .xor = 0 };
};

pub const PhotoFilterInfo = struct {
    pub const is_unlocked_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
    pub const id_field_desc: FieldDesc = .{ .number = 4, .xor = 8141 };
};

pub const PhotoFrameInfo = struct {
    pub const is_unlocked_field_desc: FieldDesc = .{ .number = 7, .xor = 0 };
    pub const id_field_desc: FieldDesc = .{ .number = 13, .xor = 6823 };
};

pub const QuestCollection = struct {
    pub const quest_type_field_desc: FieldDesc = .{ .number = 8, .xor = 6797 };
    pub const quest_list_field_desc: FieldDesc = .{ .number = 7, .xor = 0 };
};

pub const QuestData = struct {
    pub const quest_collection_list_field_desc: FieldDesc = .{ .number = 13, .xor = 0 };
};

pub const QuestInfo = struct {
    pub const state_field_desc: FieldDesc = .{ .number = 1, .xor = 0 };
    pub const begin_timestamp_field_desc: FieldDesc = .{ .number = 14, .xor = 10585 };
    pub const id_field_desc: FieldDesc = .{ .number = 13, .xor = 7244 };
};

pub const SystemSettings = struct {
    pub const input_settings_map_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
};

pub const UnlockInfo = struct {
    pub const unlocked_list_field_desc: FieldDesc = .{ .number = 8, .xor = 0 };
};

pub const VideoGetInfoCsReq = struct {
    pub const cmd_id: u16 = 2056;
};

pub const VideoGetInfoScRsp = struct {
    pub const cmd_id: u16 = 6101;
    pub const retcode_field_desc: FieldDesc = .{ .number = 11, .xor = 3744 };
    pub const video_key_map_field_desc: FieldDesc = .{ .number = 14, .xor = 0 };
    pub const video_key_v2_map_field_desc: FieldDesc = .{ .number = 9, .xor = 0 };
};
