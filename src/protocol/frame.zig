// SPDX-License-Identifier: AGPL-3.0-only

//! CNBetaWin3.4.5 application frames (Remielle 7491865 messaging.zig contract).
//! Copyright (c) 2026 ReversedRooms. Modified 2026-11 by Antiony043 (Pyrois).
//! See ../../vendor/remielle/LICENSE.
const std = @import("std");
const Xorpad = @import("xorpad.zig");

pub const header_size = 12;
pub const overhead = header_size + 4;
const magic = [_]u8{ 1, 0x23, 0x45, 0x67 };
const trailer = [_]u8{ 0x89, 0xab, 0xcd, 0xef };

pub const Decoded = struct {
    command: u16,
    // Views into the caller-owned, in-place decrypted input. Never retain after reuse.
    head: []const u8,
    body: []const u8,
    consumed: usize,
};

pub const DecodeError = error{ Incomplete, InvalidMagic, InvalidTrailer };

/// Validates one complete frame before mutating its body. Following bytes are untouched.
/// Authentication starts with the initial pad; later frames use the negotiated session pad.
/// A null pad is only for inspecting or encoding already-plain frame fixtures.
pub fn decode(bytes: []u8, pad: ?*const Xorpad) DecodeError!Decoded {
    if (bytes.len < header_size) return error.Incomplete;
    if (!std.mem.eql(u8, bytes[0..4], &magic)) return error.InvalidMagic;
    const head_length = std.mem.readInt(u16, bytes[6..8], .big);
    const body_length = std.mem.readInt(u32, bytes[8..12], .big);
    // Widen before arithmetic, then compare before converting to an index.
    const total: u64 = overhead + @as(u64, head_length) + body_length;
    if (total > bytes.len) return error.Incomplete;
    const end: usize = @intCast(total);
    if (!std.mem.eql(u8, bytes[end - 4 .. end], &trailer)) return error.InvalidTrailer;
    const body_start = header_size + @as(usize, head_length);
    const body = bytes[body_start .. end - 4];
    if (pad) |p| p.apply(0, body);
    return .{
        .command = std.mem.readInt(u16, bytes[4..6], .big),
        .head = bytes[header_size..body_start],
        .body = body,
        .consumed = end,
    };
}

pub const EncodeError = std.Io.Writer.Error || error{MessageTooLarge};

pub fn encode(writer: *std.Io.Writer, command: u16, head: []const u8, body: []const u8, pad: ?*const Xorpad) EncodeError!void {
    const head_length = std.math.cast(u16, head.len) orelse return error.MessageTooLarge;
    const body_length = std.math.cast(u32, body.len) orelse return error.MessageTooLarge;
    try writer.writeAll(&magic);
    try writer.writeInt(u16, command, .big);
    try writer.writeInt(u16, head_length, .big);
    try writer.writeInt(u32, body_length, .big);
    try writer.writeAll(head);
    if (pad) |p| {
        var buffer: [1024]u8 = undefined;
        var offset: usize = 0;
        while (offset < body.len) {
            const length = @min(buffer.len, body.len - offset);
            @memcpy(buffer[0..length], body[offset..][0..length]);
            p.apply(offset, buffer[0..length]);
            try writer.writeAll(buffer[0..length]);
            offset += length;
        }
    } else try writer.writeAll(body);
    try writer.writeAll(&trailer);
}
