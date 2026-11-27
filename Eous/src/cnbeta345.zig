// SPDX-License-Identifier: AGPL-3.0-only
// Connection offsets cross-checked against remielle/thaumiel (c737d647) and
// CovenantOfDayat/thaumiel (7830b403 / c13f689); see ../THIRD_PARTY.md.
// Copyright (c) 2026 ReversedRooms. Modified 2026-11 by Antiony043 (Pyrois).
const std = @import("std");
pub const version = "CNBetaWin3.4.5";
pub const client_version: u32 = 0x00030405;
pub const client_sha256 = "e5251bb3eca09aefc8e9d049f893995ebe0cb0d0638ebbe9efdddd2ee37d591e";
pub const assembly_sha256 = "928d0b6f70a2a89f5c93e3ec04db6344806b083c0371b2fdc71bf59121a15ebe";
pub const pe_timestamp: u32 = 0x6aff549b;
pub const image_size: u32 = 0x22f92000;
pub const startup_gate = 0xD6A250;
pub const string_from_ansi = 0x1E2BA920;
pub const set_login_json = 0x82B0000;
pub const load_sdk_file = 0x1DF48CE0;
pub const sdk_keys = [_]usize{ 0x5677818, 0x5677820, 0x5677830 };
pub const crypto_string = 0x56AA9C0;
pub const device_fp = 0x1DB34630;
// Seven complete position-independent instructions. The 14-byte detour
// falls inside the last instruction, so resume after its full 21 bytes.
pub const device_fp_prefix = [_]u8{
    0x55, 0x56, 0x57, 0x53, 0x48, 0x83, 0xec, 0x48, 0x48, 0x8d, 0x6c,
    0x24, 0x40, 0x48, 0xc7, 0x45, 0xf8, 0xfe, 0xff, 0xff, 0xff,
};
pub const rsa_create = 0x1E20F610;
pub const rsa_from_xml = 0x1E20F900;
pub const statics = 0x5292CC0;
pub const server_rsa_field = 0x366D8;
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
    std.mem.writeInt(u32, header[0x88..0x8c], 0x6aff549b, .little);
    std.mem.writeInt(u16, header[0x98..0x9a], 0x20b, .little);
    std.mem.writeInt(u32, header[0xd0..0xd4], 0x22f92000, .little);
    try verifyImage(&header);
    std.mem.writeInt(u32, header[0x88..0x8c], 0x6aed722c, .little);
    try std.testing.expectError(error.GameAssemblyVersionMismatch, verifyImage(&header));
    std.mem.writeInt(u32, header[0x3c..0x40], 512 - 83, .little);
    try std.testing.expectError(error.InvalidGameAssembly, verifyImage(&header));
    try std.testing.expectError(error.InvalidGameAssembly, verifyImage(header[0..32]));
}
