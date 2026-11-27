// SPDX-License-Identifier: AGPL-3.0-only

//! CNBetaWin3.4.5 authentication, from Remielle 7491865 messaging/Xorpad.zig
//! and Server.onAuthSucceeded (AGPL-3.0; vendor/remielle/LICENSE).
//! Copyright (c) 2026 ReversedRooms. Modified 2026-11 by Antiony043 (Pyrois).
const std = @import("std");
const pb = @import("protobuf.zig");
const frame = @import("frame.zig");
const crypto = @import("crypto.zig");
const Xorpad = @import("xorpad.zig");
const b64 = std.base64.standard;

/// Decoded strings belong to allocator (normally the request arena).
pub fn parseFirst(allocator: std.mem.Allocator, packet: []u8) !pb.main.PlayerGetTokenCsReq {
    const decoded = try frame.decode(packet, &Xorpad.initial);
    if (decoded.consumed != packet.len or decoded.command != pb.cmdId(pb.main.PlayerGetTokenCsReq).?)
        return error.UnexpectedFirstPacket;
    var reader = std.Io.Reader.fixed(decoded.body);
    return pb.decode(.main, pb.main.PlayerGetTokenCsReq, allocator, &reader);
}

pub fn derivePad(keys: *const crypto.Keys, client_key: []const u8, server_random: u64) !Xorpad {
    if (client_key.len != b64.Encoder.calcSize(crypto.block_size)) return error.InvalidClientRandom;
    var encrypted: [crypto.block_size]u8 = undefined;
    b64.Decoder.decode(&encrypted, client_key) catch return error.InvalidClientRandom;
    var block: [crypto.block_size]u8 = undefined;
    const plain = keys.server.decrypt(&encrypted, &block) catch return error.InvalidClientRandom;
    if (plain.len != 8) return error.InvalidClientRandom;
    const client_random = std.mem.readInt(u64, plain[0..8], .little);
    return Xorpad.fromSeed(client_random ^ server_random);
}

pub const Reply = struct {
    ciphertext: [b64.Encoder.calcSize(crypto.block_size)]u8,
    signature: [b64.Encoder.calcSize(crypto.block_size)]u8,

    pub fn init(keys: *const crypto.Keys, io: std.Io, server_random: u64) !Reply {
        var plain: [8]u8 = undefined;
        std.mem.writeInt(u64, &plain, server_random, .little);
        var ciphertext: [crypto.block_size]u8 = undefined;
        var signature: [crypto.block_size]u8 = undefined;
        try keys.client.encrypt(io, &plain, &ciphertext);
        try keys.server.sign(&plain, &signature);
        var result: Reply = undefined;
        _ = b64.Encoder.encode(&result.ciphertext, &ciphertext);
        _ = b64.Encoder.encode(&result.signature, &signature);
        return result;
    }

    /// message borrows this reply; encode it before releasing or moving the reply.
    pub fn message(reply: *const Reply, uid: u32) pb.main.PlayerGetTokenScRsp {
        return .{ .uid = uid, .server_rand_key = &reply.ciphertext, .sign = &reply.signature };
    }
};
