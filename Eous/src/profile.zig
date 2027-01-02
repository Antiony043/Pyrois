// SPDX-License-Identifier: AGPL-3.0-only
//! Single-version Eous/Corona client profile facade with layered required vs. optional offsets.
const std = @import("std");

pub const cnbeta353 = @import("profiles/cnbeta353.zig");
const active = cnbeta353;

pub const version = active.version;
pub const client_version: u32 = active.client_version;
pub const client_sha256 = active.client_sha256;
pub const assembly_sha256 = active.assembly_sha256;
pub const pe_timestamp: u32 = active.pe_timestamp;
pub const image_size: u32 = active.image_size;

// Required connection offsets
pub const startup_gate: usize = active.startup_gate;
pub const string_from_ansi: usize = active.string_from_ansi;
pub const set_login_json: usize = active.set_login_json;
pub const load_sdk_file: usize = active.load_sdk_file;
pub const sdk_keys: []const usize = active.sdk_keys;
pub const crypto_string: usize = active.crypto_string;
pub const device_fp: usize = active.device_fp;
pub const device_fp_prefix: []const u8 = active.device_fp_prefix;
pub const rsa_create: usize = active.rsa_create;
pub const rsa_from_xml: usize = active.rsa_from_xml;
pub const statics: usize = active.statics;
pub const server_rsa_field: usize = active.server_rsa_field;

// Optional experience offsets
pub const dither_alpha_strings: []const usize = active.dither_alpha_strings;

pub const login_json: [:0]const u8 =
    \\{"$Type":"Foundation.LoginSetting","login_type":1,"resource_type":2,"dispatch_urls":["http://127.0.0.1:12401/query_dispatch"]}
;

pub const VerifyError = error{ InvalidGameAssembly, GameAssemblyVersionMismatch };

const pe_offset_pos: usize = 0x3c;
const min_nt_header_bytes: usize = 84;
const machine_x64: u16 = 0x8664;
const pe32_plus_magic: u16 = 0x20b;

pub fn verifyImageFor(comptime P: type, header: []const u8) VerifyError!void {
    if (header.len < min_nt_header_bytes or !std.mem.eql(u8, header[0..2], "MZ")) return error.InvalidGameAssembly;
    const pe = std.mem.readInt(u32, header[pe_offset_pos..][0..4], .little);
    if (pe > header.len - min_nt_header_bytes) return error.InvalidGameAssembly;
    const nt = header[pe..];
    if (!std.mem.eql(u8, nt[0..4], "PE\x00\x00") or
        std.mem.readInt(u16, nt[4..6], .little) != machine_x64 or
        std.mem.readInt(u32, nt[8..12], .little) != P.pe_timestamp or
        std.mem.readInt(u16, nt[24..26], .little) != pe32_plus_magic or
        std.mem.readInt(u32, nt[80..84], .little) != P.image_size) return error.GameAssemblyVersionMismatch;
}

pub fn verifyImage(header: []const u8) VerifyError!void {
    return verifyImageFor(active, header);
}

fn verifyProfileComptime(comptime P: type) void {
    comptime {
        const hook_size: usize = 14;
        const ptr_size: usize = @sizeOf(usize);
        if (P.sdk_keys.len < 1) @compileError("Eous profile must define at least one sdk_keys slot");
        if (P.device_fp_prefix.len < hook_size) @compileError("Eous profile device_fp_prefix must be at least 14 bytes");
        if (P.server_rsa_field == 0) @compileError("Eous profile server_rsa_field must be non-zero");
        if (P.client_sha256.len != 64 or P.assembly_sha256.len != 64) @compileError("Eous profile SHA-256 hex length must be 64");

        const hook_rvas = [_]usize{
            P.startup_gate,
            P.set_login_json,
            P.load_sdk_file,
            P.device_fp,
        };
        const fn_rvas = [_]usize{
            P.string_from_ansi,
            P.rsa_create,
            P.rsa_from_xml,
        };
        const scalar_slot_rvas = [_]usize{
            P.crypto_string,
            P.statics,
        };

        for (hook_rvas) |rva| {
            if (rva == 0 or rva > P.image_size or P.image_size - rva < hook_size) {
                @compileError("Eous profile hook RVA out of image_size bounds");
            }
        }
        if (P.image_size - P.device_fp < P.device_fp_prefix.len) {
            @compileError("Eous profile device_fp_prefix exceeds image_size");
        }
        for (fn_rvas) |rva| {
            if (rva == 0 or rva >= P.image_size) @compileError("Eous profile function RVA out of image_size bounds");
        }
        for ([_][]const usize{ &scalar_slot_rvas, P.sdk_keys, P.dither_alpha_strings }) |group| {
            for (group) |rva| {
                if (rva == 0 or rva > P.image_size or P.image_size - rva < ptr_size) {
                    @compileError("Eous profile pointer slot RVA out of image_size bounds");
                }
            }
        }

        const total = hook_rvas.len + fn_rvas.len + scalar_slot_rvas.len + P.sdk_keys.len + P.dither_alpha_strings.len;
        var seen: [total]usize = undefined;
        var count: usize = 0;
        for ([_][]const usize{ &hook_rvas, &fn_rvas, &scalar_slot_rvas, P.sdk_keys, P.dither_alpha_strings }) |group| {
            for (group) |rva| {
                for (seen[0..count]) |prev| {
                    if (prev == rva) @compileError("Eous profile contains duplicate RVAs");
                }
                seen[count] = rva;
                count += 1;
            }
        }
    }
}

comptime {
    verifyProfileComptime(active);
}

fn verifyProfileInvariants(comptime P: type) !void {
    comptime verifyProfileComptime(P);
    var header: [512]u8 = @splat(0);
    @memcpy(header[0..2], "MZ");
    std.mem.writeInt(u32, header[0x3c..0x40], 0x80, .little);
    @memcpy(header[0x80..0x84], "PE\x00\x00");
    std.mem.writeInt(u16, header[0x84..0x86], 0x8664, .little);
    std.mem.writeInt(u32, header[0x88..0x8c], P.pe_timestamp, .little);
    std.mem.writeInt(u16, header[0x98..0x9a], 0x20b, .little);
    std.mem.writeInt(u32, header[0xd0..0xd4], P.image_size, .little);
    try verifyImageFor(P, &header);

    std.mem.writeInt(u32, header[0x88..0x8c], P.pe_timestamp ^ 1, .little);
    try std.testing.expectError(error.GameAssemblyVersionMismatch, verifyImageFor(P, &header));
    std.mem.writeInt(u32, header[0x88..0x8c], P.pe_timestamp, .little);
    std.mem.writeInt(u32, header[0xd0..0xd4], P.image_size ^ 0x1000, .little);
    try std.testing.expectError(error.GameAssemblyVersionMismatch, verifyImageFor(P, &header));
    std.mem.writeInt(u32, header[0x3c..0x40], 512 - 83, .little);
    try std.testing.expectError(error.InvalidGameAssembly, verifyImageFor(P, &header));
    try std.testing.expectError(error.InvalidGameAssembly, verifyImageFor(P, header[0..32]));

    const scalar_rvas = [_]usize{
        P.startup_gate,
        P.string_from_ansi,
        P.set_login_json,
        P.load_sdk_file,
        P.crypto_string,
        P.device_fp,
        P.rsa_create,
        P.rsa_from_xml,
        P.statics,
    };
    const sdk_slots: []const usize = P.sdk_keys;
    const dither_slots: []const usize = P.dither_alpha_strings;
    const prefix: []const u8 = P.device_fp_prefix;

    try std.testing.expect(sdk_slots.len >= 1);
    try std.testing.expect(prefix.len >= 14);

    var seen: std.ArrayList(usize) = .empty;
    defer seen.deinit(std.testing.allocator);
    for ([_][]const usize{ &scalar_rvas, sdk_slots, dither_slots }) |group| {
        for (group) |rva| {
            try std.testing.expect(rva > 0);
            try std.testing.expect(rva < P.image_size);
            for (seen.items) |prev| {
                try std.testing.expect(prev != rva);
            }
            try seen.append(std.testing.allocator, rva);
        }
    }
    try std.testing.expect(P.device_fp + prefix.len <= P.image_size);
    try std.testing.expect(P.server_rsa_field > 0);
    try std.testing.expectEqual(@as(usize, 64), P.client_sha256.len);
    try std.testing.expectEqual(@as(usize, 64), P.assembly_sha256.len);
}

test "active client profile has valid PE identity and distinct in-bounds layered RVAs" {
    try verifyProfileInvariants(cnbeta353);
    try std.testing.expectEqual(@as(usize, 5), sdk_keys.len);
    try std.testing.expectEqual(@as(usize, 2), dither_alpha_strings.len);
}

test "synthetic profile accepts variable sdk_keys length and empty optional dither offsets" {
    const Synthetic = struct {
        pub const version = "CNBetaWinSynthetic";
        pub const client_version: u32 = 0x00030600;
        pub const client_sha256: [64]u8 = @splat('0');
        pub const assembly_sha256: [64]u8 = @splat('1');
        pub const pe_timestamp: u32 = 0x12345678;
        pub const image_size: u32 = 0x100000;
        pub const startup_gate: usize = 0x1000;
        pub const string_from_ansi: usize = 0x2000;
        pub const set_login_json: usize = 0x3000;
        pub const load_sdk_file: usize = 0x4000;
        pub const sdk_keys: []const usize = &.{ 0x5000, 0x5008, 0x5010 };
        pub const crypto_string: usize = 0x6000;
        pub const dither_alpha_strings: []const usize = &.{};
        pub const device_fp: usize = 0x7000;
        pub const device_fp_prefix: []const u8 = &.{
            0x55, 0x56, 0x57, 0x53, 0x48, 0x83, 0xec, 0x48,
            0x48, 0x8d, 0x6c, 0x24, 0x40, 0x48, 0x89, 0xe5,
        };
        pub const rsa_create: usize = 0x8000;
        pub const rsa_from_xml: usize = 0x9000;
        pub const statics: usize = 0xa000;
        pub const server_rsa_field: usize = 0x100;
    };
    try verifyProfileInvariants(Synthetic);
}
