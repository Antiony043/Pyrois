// SPDX-License-Identifier: AGPL-3.0-only
//! Client binary identity and hook RVAs for CNBetaWin3.5.1.
//! Reference client hook offsets adapted from upstream ReversedRooms / storyteller (see ../THIRD_PARTY.md).
pub const version = "CNBetaWin3.5.1";
pub const client_version: u32 = 0x00030501;
pub const client_sha256 = "299f42565a4c5f8d940c7a215c9a49126dba01a4751e5c7a528b07ec22d46f49";
pub const assembly_sha256 = "448b490c94bb84e4fdfb8740233a8bd0855fc7f5a7fa24c91d5f570bc24d1233";
pub const pe_timestamp: u32 = 0x6b11ca99;
pub const image_size: u32 = 0x23f44000;
pub const startup_gate: usize = 0xDA4250;
pub const string_from_ansi: usize = 0x1F0C8A00;
pub const set_login_json: usize = 0x8519550;
pub const load_sdk_file: usize = 0x1ED54590;
pub const sdk_keys = [_]usize{ 0x5827FF8, 0x5828000, 0x5828010 };
pub const crypto_string: usize = 0x5856878;
pub const dither_alpha_strings = [_]usize{ 0x58351A8, 0x58351B0 };
pub const device_fp: usize = 0x1E932270;
// Seven complete position-independent instructions. The 14-byte detour
// falls inside the last instruction, so resume after its full 21 bytes.
pub const device_fp_prefix = [_]u8{
    0x55, 0x56, 0x57, 0x53, 0x48, 0x83, 0xec, 0x48, 0x48, 0x8d, 0x6c,
    0x24, 0x40, 0x48, 0xc7, 0x45, 0xf8, 0xfe, 0xff, 0xff, 0xff,
};
pub const rsa_create: usize = 0x1F01D550;
pub const rsa_from_xml: usize = 0x1F01D840;
pub const statics: usize = 0x542FAF8;
pub const server_rsa_field: usize = 0x36CD8;
