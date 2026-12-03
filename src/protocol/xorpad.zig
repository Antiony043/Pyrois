// SPDX-License-Identifier: AGPL-3.0-only

//! Message-body XOR for CNBetaWin3.5.0. Field-level XOR belongs to protobuf.
//! Seed expansion follows Remielle 7491865 gamesv/src/messaging/Xorpad.zig.
//! Adapted under AGPL-3.0; see vendor/remielle/LICENSE and SOURCE.json.
//! Copyright (c) 2026 ReversedRooms. Modified 2026-11 by Antiony043 (Pyrois).
const std = @import("std");
const MT19937 = @import("prng.zig").MT19937;
const Xorpad = @This();

pub const size = 4096;
bytes: [size]u8,

pub const initial: Xorpad = .{ .bytes = @embedFile("initial_xorpad").* };

pub fn fromSeed(seed: u64) Xorpad {
    var result: Xorpad = undefined;
    var generator = MT19937.init(seed);
    for (0..size / 8) |i| std.mem.writeInt(u64, result.bytes[i * 8 ..][0..8], generator.get(), .big);
    return result;
}

pub fn apply(pad: *const Xorpad, offset: usize, bytes: []u8) void {
    var index = offset & (size - 1);
    var pos: usize = 0;
    while (pos < bytes.len) {
        const until_wrap = size - index;
        const avail = @min(until_wrap, bytes.len - pos);
        const vec_len = 32;
        var chunk_off: usize = 0;
        while (chunk_off + vec_len <= avail) : (chunk_off += vec_len) {
            const src: *const [vec_len]u8 = @ptrCast(pad.bytes[index + chunk_off ..][0..vec_len]);
            const dst: *[vec_len]u8 = @ptrCast(bytes[pos + chunk_off ..][0..vec_len]);
            const v_src: @Vector(vec_len, u8) = src.*;
            const v_dst: @Vector(vec_len, u8) = dst.*;
            dst.* = v_dst ^ v_src;
        }
        while (chunk_off < avail) : (chunk_off += 1) {
            bytes[pos + chunk_off] ^= pad.bytes[index + chunk_off];
        }
        pos += avail;
        index = (index + avail) & (size - 1);
    }
}
