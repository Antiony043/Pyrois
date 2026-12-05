// SPDX-License-Identifier: AGPL-3.0-only
// Public CNBetaWin3.5.1 profile from CovenantOfDayat/zinni defaults/cecilia.zon at
// 8d5790ec7f6b4da6d1774ec730e882529ac59de9 (beta-3.5.1).
// License: ../../vendor/remielle/LICENSE. No private key or client secret here.
// Copyright (c) 2026 ReversedRooms. Modified 2026-12 by Antiony043 (Pyrois).
pub const version = "CNBetaWin3.5.1";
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
        .base_url = "https://autopatchcn.juequling.com/design_data/beta_live/output_21067791_7f23522d7c/client/",
        .data_revision = "21067791",
        .md5_files = "[{\"fileName\":\"data_version\",\"fileSize\":6672,\"fileMD5\":\"14017520719389796223\"}]",
    },
    .game_res = .{
        .audio_revision = "21038323",
        .base_url = "https://autopatchcn.juequling.com/game_res/beta_live/output_21067791_7f23522d7c/client/",
        .branch = "beta_live",
        .md5_files = "[{\"fileName\":\"res_version\",\"fileSize\":3275084,\"fileMD5\":\"5616887468535674473\"},{\"fileName\":\"audio_version\",\"fileSize\":75213,\"fileMD5\":\"8111092046660047255\"},{\"fileName\":\"base_revision\",\"fileSize\":19,\"fileMD5\":\"11618904765240407973\"}]",
        .res_revision = "21067791",
    },
    .silence_data = .{
        .base_url = "https://autopatchcn.juequling.com/design_data/beta_live/output_21067791_7f23522d7c/client_silence/",
        .md5_files = "[{\"fileName\":\"silence_version\",\"fileSize\":648,\"fileMD5\":\"18330350323553683173\"}]",
        .silence_revision = "21067791",
    },
};

pub const audio_overlay_cdn: CdnConfig = .{
    .design_data = cdn.design_data,
    .game_res = .{
        .audio_revision = cdn.game_res.audio_revision,
        .base_url = "http://127.0.0.1:12401/game_res/beta_live/output_21067791_7f23522d7c/client/",
        .branch = cdn.game_res.branch,
        .md5_files = "[{\"fileName\":\"res_version\",\"fileSize\":3275084,\"fileMD5\":\"5616887468535674473\"},{\"fileName\":\"audio_version\",\"fileSize\":110279,\"fileMD5\":\"6833618617740022306\"},{\"fileName\":\"base_revision\",\"fileSize\":19,\"fileMD5\":\"11618904765240407973\"}]",
        .res_revision = cdn.game_res.res_revision,
    },
    .silence_data = cdn.silence_data,
};

pub const audio_overlay_version_url =
    "https://autopatchos.zenlesszonezero.com/game_res/3.4_live/output_21075048_00ca3a58cf/client/StandaloneWindows64/oversea/audio_version";
pub const audio_overlay_base_url = "https://autopatchos.zenlesszonezero.com/game_res/3.4_live/";
pub const cn_cdn_host = "https://autopatchcn.juequling.com";
pub const audio_overlay_revisions = .{
    .{ "output_21038323_0046feaab4", "output_20542020_ad7e38a145" },
    .{ "output_21067791_7f23522d7c", "output_21075048_00ca3a58cf" },
};
