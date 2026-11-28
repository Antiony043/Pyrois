// SPDX-License-Identifier: AGPL-3.0-only
// Public CNBetaWin3.5.0 profile from remielle/remielle-legacy dpsv/config.zon at
// 2c45ce6bbfb63e4c4f5b12b85e1509805dabae0b.
// License: ../../vendor/remielle/LICENSE. No private key or client secret here.
// Copyright (c) 2026 ReversedRooms. Modified 2026-11 by Antiony043 (Pyrois).
pub const version = "CNBetaWin3.5.0";
pub const region = "pyrois";
pub const cdn = .{
    .design_data = .{
        .base_url = "https://autopatchcn.juequling.com/design_data/beta_live/output_20896750_f2b09f710d/client/",
        .data_revision = "20893147",
        .md5_files = "[{\"fileName\":\"data_version\",\"fileSize\":6672,\"fileMD5\":\"5027025871367023818\"}]",
    },
    .game_res = .{
        .audio_revision = "20863416",
        .base_url = "https://autopatchcn.juequling.com/game_res/beta_live/output_20896750_f2b09f710d/client/",
        .branch = "beta_live",
        .md5_files = "[{\"fileName\":\"res_version\",\"fileSize\":3244987,\"fileMD5\":\"1328034819739012490\"},{\"fileName\":\"audio_version\",\"fileSize\":75208,\"fileMD5\":\"10405453099362290339\"},{\"fileName\":\"base_revision\",\"fileSize\":19,\"fileMD5\":\"8502724189784340285\"}]",
        .res_revision = "20896750",
    },
    .silence_data = .{
        .base_url = "https://autopatchcn.juequling.com/design_data/beta_live/output_20896750_f2b09f710d/client_silence/",
        .md5_files = "[{\"fileName\":\"silence_version\",\"fileSize\":648,\"fileMD5\":\"14608327526133916900\"}]",
        .silence_revision = "20893147",
    },
};
