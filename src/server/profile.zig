// SPDX-License-Identifier: AGPL-3.0-only
// Public CNBetaWin3.4.5 profile from remielle/remielle-legacy dpsv/config.zon at
// 6394493c9d85ac79136919e32d991967e47a269b, cross-checked against
// CovenantOfDayat/remielle defaults/remielle.zon at
// d89f54a99f78707713b8e843f8a3778de543d1c8.
// License: ../../vendor/remielle/LICENSE. No private key or client secret here.
// Copyright (c) 2026 ReversedRooms. Modified 2026-11 by Antiony043 (Pyrois).
pub const version = "CNBetaWin3.4.5";
pub const region = "pyrois";
pub const cdn = .{
    .design_data = .{
        .base_url = "https://autopatchcn.juequling.com/design_data/beta_live/output_20713015_f3cc1cf122/client/",
        .data_revision = "20713015",
        .md5_files = "[{\"fileName\":\"data_version\",\"fileSize\":6652,\"fileMD5\":\"12711609889185440346\"}]",
    },
    .game_res = .{
        .audio_revision = "20668795",
        .base_url = "https://autopatchcn.juequling.com/game_res/beta_live/output_20713015_f3cc1cf122/client/",
        .branch = "beta_live",
        .md5_files = "[{\"fileName\":\"res_version\",\"fileSize\":3219449,\"fileMD5\":\"12584395819160647062\"},{\"fileName\":\"audio_version\",\"fileSize\":75183,\"fileMD5\":\"16166950923840755892\"},{\"fileName\":\"base_revision\",\"fileSize\":19,\"fileMD5\":\"5523772551585749443\"}]",
        .res_revision = "20713015",
    },
    .silence_data = .{
        .base_url = "https://autopatchcn.juequling.com/design_data/beta_live/output_20713015_f3cc1cf122/client_silence/",
        .md5_files = "[{\"fileName\":\"silence_version\",\"fileSize\":343,\"fileMD5\":\"15658971239283350900\"}]",
        .silence_revision = "20685729",
    },
};
