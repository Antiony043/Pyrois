// SPDX-License-Identifier: AGPL-3.0-only
//! Compile-time Aethon protocol capability flags derived from the active schema
//! and descriptor table inside the single `protocol` module.
const std = @import("std");
const pb = @import("aethon.zig");
const desc = @import("desc.zig").active;

fn hasCmd(comptime name: []const u8) bool {
    return @hasDecl(desc, name) and @hasDecl(@field(desc, name), "cmd_id");
}

pub const hall_npcs: bool =
    @hasDecl(pb, "NpcInfo") and
    @hasDecl(pb, "InteractInfo") and
    @hasField(pb.NpcInfo, "npc_id") and
    @hasField(pb.NpcInfo, "is_active") and
    @hasDecl(pb, "HallSceneData") and
    @hasField(pb.HallSceneData, "npc_list");

pub const hall_time: bool =
    @hasDecl(pb, "HallSceneData") and
    @hasField(pb.HallSceneData, "day_of_week") and
    @hasField(pb.HallSceneData, "scene_time_in_minutes");

pub const hall_refresh: bool =
    @hasDecl(pb, "HallRefreshScNotify") and
    @hasField(pb.HallRefreshScNotify, "force_refresh") and
    hasCmd("HallRefreshScNotify");

pub const avatar_sync: bool =
    @hasDecl(pb, "PlayerSyncScNotify") and
    @hasField(pb.PlayerSyncScNotify, "avatar");

pub const avatar_awake: bool =
    @hasDecl(pb, "AvatarInfo") and
    @hasField(pb.AvatarInfo, "awake_id") and
    @hasField(pb.AvatarInfo, "is_awake_available") and
    @hasField(pb.AvatarInfo, "is_awake_enabled");

pub const avatar_form: bool =
    @hasDecl(pb, "AvatarInfo") and
    @hasField(pb.AvatarInfo, "cur_form_id") and
    @hasDecl(pb, "AvatarSetFormCsReq") and
    hasCmd("AvatarSetFormCsReq");

pub const photo_camera_data: bool =
    @hasDecl(pb, "PhotoCameraData") and
    @hasDecl(pb, "MiscData") and
    @hasField(pb.MiscData, "photo_camera");

pub const photo_camera_sync: bool =
    @hasDecl(pb, "MiscSync") and
    @hasDecl(pb, "PhotoCameraSync") and
    @hasField(pb.MiscSync, "photo_camera");

pub const photo_master_mode: bool =
    photo_camera_data and
    photo_camera_sync and
    @hasField(pb.PhotoCameraData, "master_mode") and
    @hasField(pb.PhotoCameraSync, "master_mode") and
    hasCmd("CameraMasterModeToggleCsReq");

pub const camera_stickers: bool =
    photo_camera_data and
    @hasDecl(pb, "CameraStickersInfo") and
    @hasField(pb.PhotoCameraData, "camera_stickers");

pub const photo_frame: bool =
    photo_camera_data and
    @hasDecl(pb, "PhotoFrameInfo") and
    @hasField(pb.PhotoCameraData, "photo_frame");

pub const avatar_action: bool =
    photo_camera_data and
    @hasDecl(pb, "AvatarActionInfo") and
    @hasField(pb.PhotoCameraData, "avatar_action");

pub const photo_filter: bool =
    photo_camera_data and
    @hasDecl(pb, "PhotoFilterInfo") and
    @hasField(pb.PhotoCameraData, "photo_filter");

pub const post_girl: bool =
    @hasDecl(pb, "PostGirlItem") and
    @hasDecl(pb, "PostGirlSync") and
    @hasDecl(pb, "MiscData") and
    @hasField(pb.MiscData, "post_girl") and
    @hasDecl(pb, "MiscSync") and
    @hasField(pb.MiscSync, "post_girl");

pub const video_key_v2: bool =
    @hasDecl(pb, "VideoGetInfoScRsp") and
    @hasField(pb.VideoGetInfoScRsp, "video_key_v2_map");

pub const hadal_restart_rsp: bool =
    @hasDecl(pb, "RestartHadalZoneBattleScRsp") and
    hasCmd("RestartHadalZoneBattleScRsp");

pub const dummy_rsp_desc: bool = hasCmd("DummyScRsp");

pub const native_big_scene_avatars: bool = @hasDecl(pb, "BigSceneAvatarInfo");
pub const native_big_scene_floor: bool = @hasDecl(pb, "EnterFloorScNotify");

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
