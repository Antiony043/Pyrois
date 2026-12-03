// SPDX-License-Identifier: AGPL-3.0-only
// Public CNBetaWin3.5.0 profile from remielle/remielle-legacy dpsv/config.zon at
// 2c45ce6bbfb63e4c4f5b12b85e1509805dabae0b.
// License: ../../vendor/remielle/LICENSE. No private key or client secret here.
// Copyright (c) 2026 ReversedRooms. Modified 2026-11 by Antiony043 (Pyrois).
pub const version = "CNBetaWin3.5.0";
pub const region = "pyrois";
pub const unsupported_version_msg = "Your game version is not supported.\nSupported version: " ++ version;

pub const CdnConfig = struct {
    design_data: struct {
        base_url: []const u8,
        data_revision: []const u8,
        md5_files: []const u8,
    },
    game_res: struct {
        audio_revision: []const u8,
        base_url: []const u8,
        branch: []const u8,
        md5_files: []const u8,
        res_revision: []const u8,
    },
    silence_data: struct {
        base_url: []const u8,
        md5_files: []const u8,
        silence_revision: []const u8,
    },
};

pub const cdn: CdnConfig = .{
    .design_data = .{
        .base_url = "https://autopatchcn.juequling.com/design_data/beta_live/output_20911196_4297396931/client/",
        .data_revision = "20904810",
        .md5_files = "[{\"fileName\":\"data_version\",\"fileSize\":6668,\"fileMD5\":\"14100536520629080028\"}]",
    },
    .game_res = .{
        .audio_revision = "20863416",
        .base_url = "https://autopatchcn.juequling.com/game_res/beta_live/output_20911196_4297396931/client/",
        .branch = "beta_live",
        .md5_files = "[{\"fileName\":\"res_version\",\"fileSize\":3244990,\"fileMD5\":\"9234785359024025806\"},{\"fileName\":\"audio_version\",\"fileSize\":75208,\"fileMD5\":\"10405453099362290339\"},{\"fileName\":\"base_revision\",\"fileSize\":19,\"fileMD5\":\"8502724189784340285\"}]",
        .res_revision = "20911196",
    },
    .silence_data = .{
        .base_url = "https://autopatchcn.juequling.com/design_data/beta_live/output_20911196_4297396931/client_silence/",
        .md5_files = "[{\"fileName\":\"silence_version\",\"fileSize\":648,\"fileMD5\":\"14608327526133916900\"}]",
        .silence_revision = "20893147",
    },
};

pub const audio_overlay_cdn: CdnConfig = .{
    .design_data = cdn.design_data,
    .game_res = .{
        .audio_revision = cdn.game_res.audio_revision,
        .base_url = "http://127.0.0.1:12401/game_res/beta_live/output_20911196_4297396931/client/",
        .branch = cdn.game_res.branch,
        .md5_files = "[{\"fileName\":\"res_version\",\"fileSize\":3244990,\"fileMD5\":\"9234785359024025806\"},{\"fileName\":\"audio_version\",\"fileSize\":96537,\"fileMD5\":\"13653176947588411745\"},{\"fileName\":\"base_revision\",\"fileSize\":19,\"fileMD5\":\"8502724189784340285\"}]",
        .res_revision = cdn.game_res.res_revision,
    },
    .silence_data = cdn.silence_data,
};

pub const audio_overlay_version_url =
    "https://autopatchos.zenlesszonezero.com/game_res/3.3_live/output_19815450_204c0cf87e/client/StandaloneWindows64/oversea/audio_version";
pub const audio_overlay_base_url = "https://autopatchos.zenlesszonezero.com/game_res/3.3_live/";
pub const cn_cdn_host = "https://autopatchcn.juequling.com";
pub const audio_overlay_revisions = .{
    .{ "output_20863416_c0ed4475cf", "output_19316624_6fdf21fa4c" },
    .{ "output_20911196_4297396931", "output_19815450_204c0cf87e" },
};
