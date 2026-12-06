// SPDX-License-Identifier: AGPL-3.0-only

//! RSA operations adapted from Remielle 7491865 rmcrypt/src/rsa.zig (AGPL-3.0).
//! Default CNBetaWin3.5.1 runtime parameters live in defaults.zig; parameters enter via Keys.fromBytes.
//! Copyright (c) 2026 ReversedRooms. Modified 2026-11 by Antiony043 (Pyrois).
//! See vendor/remielle/LICENSE. Input keys are validated once, before use.
const std = @import("std");
const Modulus = std.crypto.ff.Modulus(1024);
pub const block_size = 128;
pub const max_plaintext = block_size - 11;

pub const PublicKey = struct {
    modulus: Modulus,
    exponent: Modulus.Fe,

    pub fn init(n: *const [block_size]u8, e: *const [block_size]u8) error{InvalidKey}!PublicKey {
        const modulus = Modulus.fromBytes(n, .big) catch return error.InvalidKey;
        if (std.mem.allEqual(u8, e, 0)) return error.InvalidKey;
        return .{ .modulus = modulus, .exponent = Modulus.Fe.fromBytes(modulus, e, .big) catch return error.InvalidKey };
    }

    pub fn encrypt(key: *const PublicKey, io: std.Io, plaintext: []const u8, out: *[block_size]u8) !void {
        if (plaintext.len > max_plaintext) return error.MessageTooLong;
        const end = block_size - plaintext.len - 1;
        out[0] = 0;
        out[1] = 2;
        try io.randomSecure(out[2..end]);
        for (out[2..end]) |*byte| {
            while (byte.* == 0) {
                var draw: [1]u8 = undefined;
                try io.randomSecure(&draw);
                byte.* = draw[0];
            }
        }
        out[end] = 0;
        @memcpy(out[end + 1 ..], plaintext);
        const value = try Modulus.Fe.fromBytes(key.modulus, out, .big);
        const ciphertext = try key.modulus.powPublic(value, key.exponent);
        try ciphertext.toBytes(out, .big);
    }
};

pub const PrivateKey = struct {
    modulus: Modulus,
    exponent: Modulus.Fe,

    pub fn init(n: *const [block_size]u8, d: *const [block_size]u8) error{InvalidKey}!PrivateKey {
        const modulus = Modulus.fromBytes(n, .big) catch return error.InvalidKey;
        if (std.mem.allEqual(u8, d, 0)) return error.InvalidKey;
        return .{ .modulus = modulus, .exponent = Modulus.Fe.fromBytes(modulus, d, .big) catch return error.InvalidKey };
    }

    pub fn sign(key: *const PrivateKey, plaintext: []const u8, out: *[block_size]u8) !void {
        const oid = [_]u8{ 0x30, 0x31, 0x30, 0x0d, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x01, 0x05, 0, 0x04, 0x20 };
        const end = block_size - oid.len - 32 - 1;
        out[0] = 0;
        out[1] = 1;
        @memset(out[2..end], 0xff);
        out[end] = 0;
        @memcpy(out[end + 1 ..][0..oid.len], &oid);
        std.crypto.hash.sha2.Sha256.hash(plaintext, out[block_size - 32 ..], .{});
        const value = try Modulus.Fe.fromBytes(key.modulus, out, .big);
        const signature = try key.modulus.pow(value, key.exponent);
        try signature.toBytes(out, .big);
    }

    /// Returned view borrows out; the ciphertext is not modified.
    pub fn decrypt(key: *const PrivateKey, ciphertext: *const [block_size]u8, out: *[block_size]u8) ![]const u8 {
        const value = Modulus.Fe.fromBytes(key.modulus, ciphertext, .big) catch return error.InvalidCiphertext;
        const plaintext = try key.modulus.pow(value, key.exponent);
        try plaintext.toBytes(out, .big);
        if (out[0] != 0 or out[1] != 2) return error.InvalidCiphertext;
        const end = 2 + (std.mem.findScalar(u8, out[2..], 0) orelse return error.InvalidCiphertext);
        if (end < 10) return error.InvalidCiphertext;
        return out[end + 1 ..];
    }
};

/// Key pair: client public n/e, server n/d; four 128-byte big-endian integers.
/// Built-in default parameters live in defaults.zig; external files may override.
pub const Keys = struct {
    client: PublicKey,
    server: PrivateKey,

    pub fn fromBytes(bytes: []const u8) error{ InvalidKeyFile, InvalidKey }!Keys {
        if (bytes.len != block_size * 4) return error.InvalidKeyFile;
        return .{
            .client = try PublicKey.init(bytes[0..128], bytes[128..256]),
            .server = try PrivateKey.init(bytes[256..384], bytes[384..512]),
        };
    }
};
