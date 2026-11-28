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
    var index = offset % size;
    for (bytes) |*byte| {
        byte.* ^= pad.bytes[index];
        index = (index + 1) % size;
    }
}
