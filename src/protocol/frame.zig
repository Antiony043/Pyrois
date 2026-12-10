// SPDX-License-Identifier: AGPL-3.0-only

//! CNBetaWin3.5.1 application frames (Remielle 7491865 messaging.zig contract).
//! Copyright (c) 2026 ReversedRooms. Modified 2026-11 by Antiony043 (Pyrois).
//! See ../../vendor/remielle/LICENSE.
const std = @import("std");
const Xorpad = @import("xorpad.zig");
const pb = @import("protobuf.zig");
const kcp = @import("kcp.zig");

const WireHeader = extern struct {
    magic: [4]u8,
    command: u16,
    head_length: u16,
    body_length: u32,

    comptime {
        std.debug.assert(@sizeOf(WireHeader) == 12);
        std.debug.assert(std.meta.hasUniqueRepresentation(WireHeader));
    }
};

pub const header_size = @sizeOf(WireHeader);
pub const overhead = header_size + 4;
/// Maximum wire size of `pb.stable.PacketHead` (two u32 varint fields: 2 * (1 + 5)).
pub const max_head_len: usize = 12;
/// Reserved bytes ahead of an encoded body so `sealPreframed` can write the
/// wire header + PacketHead and XOR the body in-place without copying.
pub const preframe_prefix: usize = header_size + max_head_len;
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

/// Encodes one complete frame directly into `out` and XORs its body in place.
/// Caller must ensure `out.len >= overhead + head.len + body.len`.
pub fn encodeSlice(out: []u8, command: u16, head: []const u8, body: []const u8, pad: ?*const Xorpad) error{MessageTooLarge}![]u8 {
    const head_length = std.math.cast(u16, head.len) orelse return error.MessageTooLarge;
    const body_length = std.math.cast(u32, body.len) orelse return error.MessageTooLarge;
    const total = overhead + head.len + body.len;
    std.debug.assert(out.len >= total);

    @memcpy(out[0..4], &magic);
    std.mem.writeInt(u16, out[4..6], command, .big);
    std.mem.writeInt(u16, out[6..8], head_length, .big);
    std.mem.writeInt(u32, out[8..12], body_length, .big);
    @memcpy(out[header_size..][0..head.len], head);
    const body_dst = out[header_size + head.len ..][0..body.len];
    @memcpy(body_dst, body);
    if (pad) |p| p.apply(0, body_dst);
    @memcpy(out[header_size + head.len + body.len ..][0..4], &trailer);
    return out[0..total];
}

/// Seals a preframed buffer where `raw.len == preframe_prefix + body_len + 4`
/// and the plaintext protobuf body already resides at `raw[preframe_prefix..][0..body_len]`.
/// Writes wire header + PacketHead directly in front of the body, XORs the body
/// in place, and writes the trailer with zero intermediate allocations or body copies.
pub fn sealPreframed(
    raw: []u8,
    body_len: usize,
    command: u16,
    head: pb.stable.PacketHead,
    pad: ?*const Xorpad,
) error{MessageTooLarge}![]u8 {
    std.debug.assert(raw.len == preframe_prefix + body_len + 4);
    const head_len_u64 = pb.encodingLength(.stable, head);
    std.debug.assert(head_len_u64 <= max_head_len);
    const head_len: usize = @intCast(head_len_u64);
    if (body_len > kcp.max_message_size - overhead - head_len) return error.MessageTooLarge;
    const body_length = std.math.cast(u32, body_len) orelse return error.MessageTooLarge;
    const head_length: u16 = @intCast(head_len);

    const start = preframe_prefix - header_size - head_len;
    const end = preframe_prefix + body_len + 4;
    const out = raw[start..end];
    {
        errdefer comptime unreachable;
        @memcpy(out[0..4], &magic);
        std.mem.writeInt(u16, out[4..6], command, .big);
        std.mem.writeInt(u16, out[6..8], head_length, .big);
        std.mem.writeInt(u32, out[8..12], body_length, .big);
        var hw: std.Io.Writer = .fixed(out[header_size..][0..head_len]);
        pb.encode(.stable, &hw, head) catch unreachable;
        std.debug.assert(hw.end == head_len);
        const body_dst = raw[preframe_prefix..][0..body_len];
        if (pad) |p| p.apply(0, body_dst);
        @memcpy(raw[preframe_prefix + body_len ..][0..4], &trailer);
    }
    return out;
}

/// Encodes `head` and `message` directly into `out`, then XORs the body in place.
/// Eliminates intermediate `encodeAlloc` allocations and body `memcpy`.
pub fn encodeDirect(
    out: *std.ArrayList(u8),
    allocator: std.mem.Allocator,
    comptime desc_set: pb.Descriptors,
    command: u16,
    head: pb.stable.PacketHead,
    message: anytype,
    pad: ?*const Xorpad,
) (std.mem.Allocator.Error || error{MessageTooLarge})![]u8 {
    const head_len_u64 = pb.encodingLength(.stable, head);
    const body_len_u64 = pb.encodingLength(desc_set, message);
    const head_length = std.math.cast(u16, head_len_u64) orelse return error.MessageTooLarge;
    const body_length = std.math.cast(u32, body_len_u64) orelse return error.MessageTooLarge;
    const head_len: usize = head_length;
    const body_len: usize = body_length;
    if (body_len > kcp.max_message_size - overhead - head_len) return error.MessageTooLarge;
    const total = overhead + head_len + body_len;
    try out.ensureTotalCapacity(allocator, total);
    out.items.len = total;
    const buf = out.items[0..total];
    {
        errdefer comptime unreachable;
        @memcpy(buf[0..4], &magic);
        std.mem.writeInt(u16, buf[4..6], command, .big);
        std.mem.writeInt(u16, buf[6..8], head_length, .big);
        std.mem.writeInt(u32, buf[8..12], body_length, .big);
        var hw: std.Io.Writer = .fixed(buf[header_size..][0..head_len]);
        pb.encode(.stable, &hw, head) catch unreachable;
        std.debug.assert(hw.end == head_len);
        const body_dst = buf[header_size + head_len ..][0..body_len];
        var bw: std.Io.Writer = .fixed(body_dst);
        pb.encode(desc_set, &bw, message) catch unreachable;
        std.debug.assert(bw.end == body_len);
        if (pad) |p| p.apply(0, body_dst);
        @memcpy(buf[total - 4 .. total], &trailer);
    }
    return buf;
}
