// SPDX-License-Identifier: AGPL-3.0-only
// Connection offsets updated against CovenantOfDayat/storyteller (ec3cc9af, beta-3.5.1);
// see ../THIRD_PARTY.md.
// Copyright (c) 2026 ReversedRooms. Modified 2026-12 by Antiony043 (Pyrois).
const std = @import("std");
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
pub const login_json: [:0]const u8 =
    \\{"$Type":"Foundation.LoginSetting","login_type":1,"resource_type":2,"dispatch_urls":["http://127.0.0.1:12401/query_dispatch"]}
;

pub const VerifyError = error{ InvalidGameAssembly, GameAssemblyVersionMismatch };

const pe_offset_pos: usize = 0x3c;
const min_nt_header_bytes: usize = 84;
const machine_x64: u16 = 0x8664;
const pe32_plus_magic: u16 = 0x20b;

pub fn verifyImage(header: []const u8) VerifyError!void {
    if (header.len < min_nt_header_bytes or !std.mem.eql(u8, header[0..2], "MZ")) return error.InvalidGameAssembly;
    const pe = std.mem.readInt(u32, header[pe_offset_pos..][0..4], .little);
    if (pe > header.len - min_nt_header_bytes) return error.InvalidGameAssembly;
    const nt = header[pe..];
    if (!std.mem.eql(u8, nt[0..4], "PE\x00\x00") or
        std.mem.readInt(u16, nt[4..6], .little) != machine_x64 or
        std.mem.readInt(u32, nt[8..12], .little) != pe_timestamp or
        std.mem.readInt(u16, nt[24..26], .little) != pe32_plus_magic or
        std.mem.readInt(u32, nt[80..84], .little) != image_size) return error.GameAssemblyVersionMismatch;
}

test "loaded image identity rejects the prior release and truncated PE headers" {
    var header: [512]u8 = @splat(0);
    @memcpy(header[0..2], "MZ");
    std.mem.writeInt(u32, header[0x3c..0x40], 0x80, .little);
    @memcpy(header[0x80..0x84], "PE\x00\x00");
    std.mem.writeInt(u16, header[0x84..0x86], 0x8664, .little);
    std.mem.writeInt(u32, header[0x88..0x8c], 0x6b11ca99, .little);
    std.mem.writeInt(u16, header[0x98..0x9a], 0x20b, .little);
    std.mem.writeInt(u32, header[0xd0..0xd4], 0x23f44000, .little);
    try verifyImage(&header);
    std.mem.writeInt(u32, header[0x88..0x8c], 0x6b088ad3, .little);
    try std.testing.expectError(error.GameAssemblyVersionMismatch, verifyImage(&header));
    std.mem.writeInt(u32, header[0x3c..0x40], 512 - 83, .little);
    try std.testing.expectError(error.InvalidGameAssembly, verifyImage(&header));
    try std.testing.expectError(error.InvalidGameAssembly, verifyImage(header[0..32]));
}

test "all 3.5.1 RVAs are non-zero, distinct, and within image_size" {
    const all_rvas = [_]usize{
        startup_gate,
        string_from_ansi,
        set_login_json,
        load_sdk_file,
        sdk_keys[0],
        sdk_keys[1],
        sdk_keys[2],
        crypto_string,
        dither_alpha_strings[0],
        dither_alpha_strings[1],
        device_fp,
        rsa_create,
        rsa_from_xml,
        statics,
    };
    for (all_rvas, 0..) |rva, i| {
        try std.testing.expect(rva > 0);
        try std.testing.expect(rva < image_size);
        for (all_rvas[0..i]) |prev| {
            try std.testing.expect(prev != rva);
        }
    }
    try std.testing.expect(device_fp + device_fp_prefix.len <= image_size);
    try std.testing.expect(server_rsa_field > 0);
}
