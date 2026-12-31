// SPDX-License-Identifier: AGPL-3.0-only
//! Compile-time Aethon protocol capability flags derived from the active schema
//! and descriptor table inside the single `protocol` module.
const std = @import("std");
const pb = @import("aethon.zig");
const desc = @import("desc.zig").active;

pub fn forDesc(comptime desc_ns: type) type {
    return struct {
        fn hasStruct(comptime name: []const u8) bool {
            return @hasDecl(pb, name) and @hasDecl(desc_ns, name);
        }

        fn hasField(comptime struct_name: []const u8, comptime field_name: []const u8) bool {
            return hasStruct(struct_name) and
                @hasField(@field(pb, struct_name), field_name) and
                @hasDecl(@field(desc_ns, struct_name), field_name ++ "_field_desc");
        }

        fn hasCmd(comptime name: []const u8) bool {
            return hasStruct(name) and @hasDecl(@field(desc_ns, name), "cmd_id");
        }

        pub const hall_npcs: bool =
            hasField("NpcInfo", "npc_id") and
            hasField("NpcInfo", "is_active") and
            hasStruct("InteractInfo") and
            hasField("HallSceneData", "npc_list");

        pub const hall_time: bool =
            hasField("HallSceneData", "day_of_week") and
            hasField("HallSceneData", "scene_time_in_minutes");

        pub const hall_refresh: bool =
            hasField("HallRefreshScNotify", "force_refresh") and
            hasCmd("HallRefreshScNotify") and
            hasCmd("ModMainCityTimeCsReq");

        pub const avatar_sync: bool =
            hasField("PlayerSyncScNotify", "avatar");

        pub const avatar_awake: bool =
            hasField("AvatarInfo", "awake_id") and
            hasField("AvatarInfo", "is_awake_available") and
            hasField("AvatarInfo", "is_awake_enabled") and
            hasCmd("AvatarUnlockAwakeCsReq") and
            hasCmd("AvatarSetAwakeCsReq");

        pub const avatar_form: bool =
            hasField("AvatarInfo", "cur_form_id") and
            hasCmd("AvatarSetFormCsReq");

        pub const photo_camera_data: bool =
            hasStruct("PhotoCameraData") and
            hasField("MiscData", "photo_camera");

        pub const photo_camera_sync: bool =
            hasStruct("PhotoCameraSync") and
            hasField("MiscSync", "photo_camera");

        pub const photo_master_mode: bool =
            @This().photo_camera_data and
            @This().photo_camera_sync and
            hasField("PhotoCameraData", "master_mode") and
            hasField("PhotoCameraSync", "master_mode") and
            hasCmd("CameraMasterModeToggleCsReq");

        pub const camera_stickers: bool =
            @This().photo_camera_data and
            hasStruct("CameraStickersInfo") and
            hasField("PhotoCameraData", "camera_stickers");

        pub const photo_frame: bool =
            @This().photo_camera_data and
            hasStruct("PhotoFrameInfo") and
            hasField("PhotoCameraData", "photo_frame");

        pub const avatar_action: bool =
            @This().photo_camera_data and
            hasStruct("AvatarActionInfo") and
            hasField("PhotoCameraData", "avatar_action");

        pub const photo_filter: bool =
            @This().photo_camera_data and
            hasStruct("PhotoFilterInfo") and
            hasField("PhotoCameraData", "photo_filter");

        pub const post_girl: bool =
            hasStruct("PostGirlInfo") and
            hasStruct("PostGirlItem") and
            hasStruct("PostGirlSync") and
            hasField("MiscData", "post_girl") and
            hasField("MiscSync", "post_girl") and
            hasCmd("ModPostGirlCsReq");

        pub const video_key_v2: bool =
            hasField("VideoGetInfoScRsp", "video_key_v2_map");

        pub const hadal_restart_rsp: bool =
            hasCmd("RestartHadalZoneBattleCsReq") and
            hasCmd("RestartHadalZoneBattleScRsp");

        pub const dummy_rsp_desc: bool = hasCmd("DummyScRsp");

        pub const native_big_scene_avatars: bool = hasStruct("BigSceneAvatarInfo");
        pub const native_big_scene_floor: bool = hasCmd("EnterFloorScNotify");
    };
}

const active = forDesc(desc);

pub const hall_npcs = active.hall_npcs;
pub const hall_time = active.hall_time;
pub const hall_refresh = active.hall_refresh;
pub const avatar_sync = active.avatar_sync;
pub const avatar_awake = active.avatar_awake;
pub const avatar_form = active.avatar_form;
pub const photo_camera_data = active.photo_camera_data;
pub const photo_camera_sync = active.photo_camera_sync;
pub const photo_master_mode = active.photo_master_mode;
pub const camera_stickers = active.camera_stickers;
pub const photo_frame = active.photo_frame;
pub const avatar_action = active.avatar_action;
pub const photo_filter = active.photo_filter;
pub const post_girl = active.post_girl;
pub const video_key_v2 = active.video_key_v2;
pub const hadal_restart_rsp = active.hadal_restart_rsp;
pub const dummy_rsp_desc = active.dummy_rsp_desc;
pub const native_big_scene_avatars = active.native_big_scene_avatars;
pub const native_big_scene_floor = active.native_big_scene_floor;

test "Aethon baseline protocol capabilities match expected descriptors" {
    try std.testing.expect(hall_npcs);
    try std.testing.expect(hall_time);
    try std.testing.expect(hall_refresh);
    try std.testing.expect(avatar_sync);
    try std.testing.expect(avatar_awake);
    try std.testing.expect(avatar_form);
    try std.testing.expect(photo_camera_data);
    try std.testing.expect(photo_camera_sync);
    try std.testing.expect(photo_master_mode);
    try std.testing.expect(camera_stickers);
    try std.testing.expect(photo_frame);
    try std.testing.expect(avatar_action);
    try std.testing.expect(photo_filter);
    try std.testing.expect(post_girl);
    try std.testing.expect(video_key_v2);
    try std.testing.expect(hadal_restart_rsp);
    try std.testing.expect(dummy_rsp_desc);
    try std.testing.expect(native_big_scene_avatars);
    try std.testing.expect(native_big_scene_floor);
}

test "features.forDesc disables pruned optional capabilities while keeping core flags" {
    const verify = @import("verify.zig");

    const MiniAethon = struct {
        pub const AvatarInfo = pb.AvatarInfo;
        pub const DressedEquip = pb.DressedEquip;
        pub const AvatarSkillLevel = pb.AvatarSkillLevel;
        pub const AvatarShowWeaponType = pb.AvatarShowWeaponType;
        pub const AvatarUnlockAwakeCsReq = pb.AvatarUnlockAwakeCsReq;
        pub const AvatarSetAwakeCsReq = pb.AvatarSetAwakeCsReq;
        pub const AvatarSetFormCsReq = pb.AvatarSetFormCsReq;
        pub const MiscData = pb.MiscData;
        pub const MiscSync = pb.MiscSync;
        pub const QuickTeamData = pb.QuickTeamData;
        pub const QuickTeam = pb.QuickTeam;
        pub const QuickTeamAvatar = pb.QuickTeamAvatar;
        pub const QuickTeamBuddy = pb.QuickTeamBuddy;
        pub const QuickTeamSync = pb.QuickTeamSync;
        pub const UnlockInfo = pb.UnlockInfo;
        pub const TeleportUnlockInfo = pb.TeleportUnlockInfo;
        pub const PlayerAccessoryData = pb.PlayerAccessoryData;
        pub const PlayerAccessoryInfo = pb.PlayerAccessoryInfo;
        pub const PlayerAccessorySync = pb.PlayerAccessorySync;
        pub const BusinessCardData = pb.BusinessCardData;
        pub const BusinessCardSync = pb.BusinessCardSync;
        pub const PostGirlInfo = pb.PostGirlInfo;
        pub const PostGirlItem = pb.PostGirlItem;
        pub const PostGirlSync = pb.PostGirlSync;
        pub const PhotoCameraData = pb.PhotoCameraData;
        pub const PhotoCameraSync = pb.PhotoCameraSync;
        pub const CameraStickersInfo = pb.CameraStickersInfo;
        pub const PhotoFrameInfo = pb.PhotoFrameInfo;
        pub const AvatarActionInfo = pb.AvatarActionInfo;
        pub const PhotoFilterInfo = pb.PhotoFilterInfo;
        pub const CameraMasterModeToggleCsReq = pb.CameraMasterModeToggleCsReq;
        pub const ModPostGirlCsReq = pb.ModPostGirlCsReq;
        pub const HallRefreshScNotify = pb.HallRefreshScNotify;
        pub const ModMainCityTimeCsReq = pb.ModMainCityTimeCsReq;
        pub const RestartHadalZoneBattleCsReq = pb.RestartHadalZoneBattleCsReq;
        pub const RestartHadalZoneBattleScRsp = pb.RestartHadalZoneBattleScRsp;
        pub const VideoGetInfoScRsp = pb.VideoGetInfoScRsp;
        pub const NpcInfo = pb.NpcInfo;
        pub const InteractInfo = pb.InteractInfo;
        pub const HallSceneData = pb.HallSceneData;
        pub const PlayerSyncScNotify = pb.PlayerSyncScNotify;
        pub const DummyScRsp = pb.DummyScRsp;
        pub const BigSceneAvatarInfo = pb.BigSceneAvatarInfo;
        pub const EnterFloorScNotify = pb.EnterFloorScNotify;
    };

    const MiniPrunedDesc = struct {
        pub const schema_magic = "AETHON01";
        pub const client_version = "CNBetaWinPruned";
        pub const pe_timestamp: u32 = 1;

        pub const AvatarInfo = struct {
            pub const is_favorite_field_desc = desc.AvatarInfo.is_favorite_field_desc;
            pub const dressed_equip_list_field_desc = desc.AvatarInfo.dressed_equip_list_field_desc;
            pub const level_field_desc = desc.AvatarInfo.level_field_desc;
            pub const rank_field_desc = desc.AvatarInfo.rank_field_desc;
            pub const exp_field_desc = desc.AvatarInfo.exp_field_desc;
            pub const cur_weapon_uid_field_desc = desc.AvatarInfo.cur_weapon_uid_field_desc;
            pub const mindscape_tab_state_field_desc = desc.AvatarInfo.mindscape_tab_state_field_desc;
            pub const show_weapon_type_field_desc = desc.AvatarInfo.show_weapon_type_field_desc;
            pub const skill_type_level_field_desc = desc.AvatarInfo.skill_type_level_field_desc;
            pub const passive_skill_level_field_desc = desc.AvatarInfo.passive_skill_level_field_desc;
            pub const id_field_desc = desc.AvatarInfo.id_field_desc;
            pub const unlocked_talent_num_field_desc = desc.AvatarInfo.unlocked_talent_num_field_desc;
            pub const avatar_skin_id_field_desc = desc.AvatarInfo.avatar_skin_id_field_desc;
        };
        pub const DressedEquip = desc.DressedEquip;
        pub const AvatarSkillLevel = desc.AvatarSkillLevel;
        pub const MiscData = struct {
            pub const quick_team_field_desc = desc.MiscData.quick_team_field_desc;
            pub const unlock_field_desc = desc.MiscData.unlock_field_desc;
            pub const teleport_field_desc = desc.MiscData.teleport_field_desc;
            pub const player_accessory_field_desc = desc.MiscData.player_accessory_field_desc;
            pub const business_card_field_desc = desc.MiscData.business_card_field_desc;
        };
        pub const MiscSync = struct {
            pub const quick_team_field_desc = desc.MiscSync.quick_team_field_desc;
            pub const business_card_field_desc = desc.MiscSync.business_card_field_desc;
            pub const player_accessory_field_desc = desc.MiscSync.player_accessory_field_desc;
        };
        pub const QuickTeamData = desc.QuickTeamData;
        pub const QuickTeam = desc.QuickTeam;
        pub const QuickTeamAvatar = desc.QuickTeamAvatar;
        pub const QuickTeamBuddy = desc.QuickTeamBuddy;
        pub const QuickTeamSync = desc.QuickTeamSync;
        pub const UnlockInfo = desc.UnlockInfo;
        pub const TeleportUnlockInfo = desc.TeleportUnlockInfo;
        pub const PlayerAccessoryData = desc.PlayerAccessoryData;
        pub const PlayerAccessoryInfo = desc.PlayerAccessoryInfo;
        pub const PlayerAccessorySync = desc.PlayerAccessorySync;
        pub const BusinessCardData = desc.BusinessCardData;
        pub const BusinessCardSync = desc.BusinessCardSync;
        pub const VideoGetInfoScRsp = struct {
            pub const cmd_id = desc.VideoGetInfoScRsp.cmd_id;
            pub const retcode_field_desc = desc.VideoGetInfoScRsp.retcode_field_desc;
            pub const video_key_map_field_desc = desc.VideoGetInfoScRsp.video_key_map_field_desc;
        };
        pub const NpcInfo = desc.NpcInfo;
        pub const InteractInfo = desc.InteractInfo;
        pub const HallSceneData = desc.HallSceneData;
        pub const PlayerSyncScNotify = desc.PlayerSyncScNotify;
        pub const AvatarSync = desc.AvatarSync;
        pub const AvatarUnitInfo = desc.AvatarUnitInfo;
        pub const ItemSync = desc.ItemSync;
        pub const SelfBasicInfo = desc.SelfBasicInfo;
        pub const BuddySync = desc.BuddySync;
        pub const BuddyInfo = desc.BuddyInfo;
        pub const BuddySkillLevel = desc.BuddySkillLevel;
        pub const BuddyUnitInfo = desc.BuddyUnitInfo;
        pub const WeaponInfo = desc.WeaponInfo;
        pub const EquipInfo = desc.EquipInfo;
        pub const EquipProperty = desc.EquipProperty;
        pub const MaterialInfo = desc.MaterialInfo;
        pub const BigSceneSync = desc.BigSceneSync;
        pub const BigSceneBuddyInfo = desc.BigSceneBuddyInfo;
        pub const HadalZoneSync = desc.HadalZoneSync;
        pub const HadalEntranceSync = desc.HadalEntranceSync;
        pub const ZoneRecord = desc.ZoneRecord;
        pub const LayerRecord = desc.LayerRecord;
        pub const BattleDataRecord = desc.BattleDataRecord;
        pub const BattleRecordMemberData = desc.BattleRecordMemberData;
        pub const DummyScRsp = desc.DummyScRsp;
        pub const BigSceneAvatarInfo = desc.BigSceneAvatarInfo;
        pub const BigSceneTeamData = desc.BigSceneTeamData;
        pub const EnterFloorScNotify = desc.EnterFloorScNotify;
        pub const FloorPositionInfo = desc.FloorPositionInfo;
        pub const RollbackPointInfo = desc.RollbackPointInfo;
        pub const SceneEntityInfo = desc.SceneEntityInfo;
        pub const SceneAvatarInfo = desc.SceneAvatarInfo;
        pub const SceneMonsterInfo = desc.SceneMonsterInfo;
        pub const SceneGadgetInfo = desc.SceneGadgetInfo;
        pub const Vector3 = desc.Vector3;
        pub const Transform = desc.Transform;
    };

    const MiniPartialPhotoDesc = struct {
        pub const schema_magic = "AETHON01";
        pub const client_version = "CNBetaWinPartialPhoto";
        pub const pe_timestamp: u32 = 2;

        pub const AvatarInfo = MiniPrunedDesc.AvatarInfo;
        pub const DressedEquip = desc.DressedEquip;
        pub const AvatarSkillLevel = desc.AvatarSkillLevel;
        pub const MiscData = struct {
            pub const quick_team_field_desc = desc.MiscData.quick_team_field_desc;
            pub const unlock_field_desc = desc.MiscData.unlock_field_desc;
            pub const teleport_field_desc = desc.MiscData.teleport_field_desc;
            pub const photo_camera_field_desc = desc.MiscData.photo_camera_field_desc;
            pub const player_accessory_field_desc = desc.MiscData.player_accessory_field_desc;
            pub const business_card_field_desc = desc.MiscData.business_card_field_desc;
        };
        pub const MiscSync = struct {
            pub const photo_camera_field_desc = desc.MiscSync.photo_camera_field_desc;
            pub const quick_team_field_desc = desc.MiscSync.quick_team_field_desc;
            pub const business_card_field_desc = desc.MiscSync.business_card_field_desc;
            pub const player_accessory_field_desc = desc.MiscSync.player_accessory_field_desc;
        };
        pub const PhotoCameraData = struct {
            pub const camera_stickers_field_desc = desc.PhotoCameraData.camera_stickers_field_desc;
        };
        pub const PhotoCameraSync = struct {};
        pub const CameraStickersInfo = desc.CameraStickersInfo;
        pub const QuickTeamData = desc.QuickTeamData;
        pub const QuickTeam = desc.QuickTeam;
        pub const QuickTeamAvatar = desc.QuickTeamAvatar;
        pub const QuickTeamBuddy = desc.QuickTeamBuddy;
        pub const QuickTeamSync = desc.QuickTeamSync;
        pub const UnlockInfo = desc.UnlockInfo;
        pub const TeleportUnlockInfo = desc.TeleportUnlockInfo;
        pub const PlayerAccessoryData = desc.PlayerAccessoryData;
        pub const PlayerAccessoryInfo = desc.PlayerAccessoryInfo;
        pub const PlayerAccessorySync = desc.PlayerAccessorySync;
        pub const BusinessCardData = desc.BusinessCardData;
        pub const BusinessCardSync = desc.BusinessCardSync;
        pub const VideoGetInfoScRsp = MiniPrunedDesc.VideoGetInfoScRsp;
        pub const NpcInfo = desc.NpcInfo;
        pub const InteractInfo = desc.InteractInfo;
        pub const HallSceneData = desc.HallSceneData;
        pub const PlayerSyncScNotify = desc.PlayerSyncScNotify;
        pub const AvatarSync = desc.AvatarSync;
        pub const AvatarUnitInfo = desc.AvatarUnitInfo;
        pub const ItemSync = desc.ItemSync;
        pub const SelfBasicInfo = desc.SelfBasicInfo;
        pub const BuddySync = desc.BuddySync;
        pub const BuddyInfo = desc.BuddyInfo;
        pub const BuddySkillLevel = desc.BuddySkillLevel;
        pub const BuddyUnitInfo = desc.BuddyUnitInfo;
        pub const WeaponInfo = desc.WeaponInfo;
        pub const EquipInfo = desc.EquipInfo;
        pub const EquipProperty = desc.EquipProperty;
        pub const MaterialInfo = desc.MaterialInfo;
        pub const BigSceneSync = desc.BigSceneSync;
        pub const BigSceneBuddyInfo = desc.BigSceneBuddyInfo;
        pub const HadalZoneSync = desc.HadalZoneSync;
        pub const HadalEntranceSync = desc.HadalEntranceSync;
        pub const ZoneRecord = desc.ZoneRecord;
        pub const LayerRecord = desc.LayerRecord;
        pub const BattleDataRecord = desc.BattleDataRecord;
        pub const BattleRecordMemberData = desc.BattleRecordMemberData;
        pub const DummyScRsp = desc.DummyScRsp;
        pub const BigSceneAvatarInfo = desc.BigSceneAvatarInfo;
        pub const BigSceneTeamData = desc.BigSceneTeamData;
        pub const EnterFloorScNotify = desc.EnterFloorScNotify;
        pub const FloorPositionInfo = desc.FloorPositionInfo;
        pub const RollbackPointInfo = desc.RollbackPointInfo;
        pub const SceneEntityInfo = desc.SceneEntityInfo;
        pub const SceneAvatarInfo = desc.SceneAvatarInfo;
        pub const SceneMonsterInfo = desc.SceneMonsterInfo;
        pub const SceneGadgetInfo = desc.SceneGadgetInfo;
        pub const Vector3 = desc.Vector3;
        pub const Transform = desc.Transform;
    };

    comptime verify.verifyAethonSchema(MiniAethon, MiniPrunedDesc);
    comptime verify.verifyAethonSchema(MiniAethon, MiniPartialPhotoDesc);

    const pruned = forDesc(MiniPrunedDesc);
    try std.testing.expect(pruned.hall_npcs);
    try std.testing.expect(pruned.hall_time);
    try std.testing.expect(pruned.avatar_sync);
    try std.testing.expect(pruned.dummy_rsp_desc);
    try std.testing.expect(pruned.native_big_scene_avatars);
    try std.testing.expect(pruned.native_big_scene_floor);

    try std.testing.expect(!pruned.hall_refresh);
    try std.testing.expect(!pruned.avatar_awake);
    try std.testing.expect(!pruned.avatar_form);
    try std.testing.expect(!pruned.photo_camera_data);
    try std.testing.expect(!pruned.photo_camera_sync);
    try std.testing.expect(!pruned.photo_master_mode);
    try std.testing.expect(!pruned.camera_stickers);
    try std.testing.expect(!pruned.photo_frame);
    try std.testing.expect(!pruned.avatar_action);
    try std.testing.expect(!pruned.photo_filter);
    try std.testing.expect(!pruned.post_girl);
    try std.testing.expect(!pruned.video_key_v2);
    try std.testing.expect(!pruned.hadal_restart_rsp);

    const partial = forDesc(MiniPartialPhotoDesc);
    try std.testing.expect(partial.photo_camera_data);
    try std.testing.expect(partial.photo_camera_sync);
    try std.testing.expect(partial.camera_stickers);
    try std.testing.expect(!partial.photo_master_mode);
    try std.testing.expect(!partial.photo_frame);
    try std.testing.expect(!partial.avatar_action);
    try std.testing.expect(!partial.photo_filter);
}
