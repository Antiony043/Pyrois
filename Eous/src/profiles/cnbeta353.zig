// SPDX-License-Identifier: AGPL-3.0-only
//! Client binary identity and layered hook RVAs for CNBetaWin3.5.3.
//! Reference client hook offsets adapted from upstream ReversedRooms / storyteller (see ../THIRD_PARTY.md).
pub const version = "CNBetaWin3.5.3";
pub const client_version: u32 = 0x00030503;

// Binary identity
pub const client_sha256 = "ae69f85ed0d732baa1e7ca8b7e07ef0de2001896b43b79985dadb4aaad3a4302";
pub const assembly_sha256 = "7f46646e73ff855bfa8d8bdcab79c4f09b77d9648376aff1ca0c73754b48d49b";
pub const pe_timestamp: u32 = 0x6b24443c;
pub const image_size: u32 = 0x242b4000;

// Required connection offsets
pub const startup_gate: usize = 0xDB2250;
pub const string_from_ansi: usize = 0x1F3FE670;
pub const set_login_json: usize = 0x85C6850;
pub const load_sdk_file: usize = 0x1F089BE0;
pub const sdk_keys: []const usize = &.{ 0x589AED0, 0x589AED8, 0x589AEE0, 0x589AEE8, 0x58A2590 };
pub const crypto_string: usize = 0x58C8F68;
pub const device_fp: usize = 0x1EC66950;
// Seven complete position-independent instructions (21 bytes).
pub const device_fp_prefix: []const u8 = &.{
    0x55, 0x56, 0x57, 0x53, 0x48, 0x83, 0xec, 0x48, 0x48, 0x8d, 0x6c,
    0x24, 0x40, 0x48, 0xc7, 0x45, 0xf8, 0xfe, 0xff, 0xff, 0xff,
};
pub const rsa_create: usize = 0x1F3532E0;
pub const rsa_from_xml: usize = 0x1F3535D0;
pub const statics: usize = 0x549D538;
pub const server_rsa_field: usize = 0x31FC8;

// Optional experience offsets (empty slice safely skips the patch with a warning).
pub const dither_alpha_strings: []const usize = &.{ 0x58A80C8, 0x58A80D0 };
