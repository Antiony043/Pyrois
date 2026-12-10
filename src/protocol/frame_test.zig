const std = @import("std");
const frame = @import("frame.zig");
const Xorpad = @import("xorpad.zig");

test "reference-format initial pad frame crosses chunk and pad boundaries" {
    const expected = @embedFile("fixtures/frame/large-initial.bin");
    var body: [8205]u8 = undefined;
    for (&body, 0..) |*byte, i| byte.* = @intCast(i % 251);
    var output: [expected.len]u8 = undefined;
    var writer = std.Io.Writer.fixed(&output);
    try frame.encode(&writer, 0x1234, &.{ 8, 0x96, 1 }, &body, &Xorpad.initial);
    try std.testing.expectEqualSlices(u8, expected, writer.buffered());
    const parsed = try frame.decode(&output, &Xorpad.initial);
    try std.testing.expectEqualSlices(u8, &body, parsed.body);
    try std.testing.expectEqualSlices(u8, &.{ 8, 0x96, 1 }, parsed.head);
}

test "independent frame bytes preserve head and xor only body" {
    var packet = [_]u8{ 1, 0x23, 0x45, 0x67, 0x12, 0x34, 0, 2, 0, 0, 0, 3, 8, 7, 0xa4, 0xa7, 0xa6, 0x89, 0xab, 0xcd, 0xef };
    const pad: Xorpad = .{ .bytes = @splat(0xa5) };
    const decoded = try frame.decode(&packet, &pad);
    try std.testing.expectEqual(0x1234, decoded.command);
    try std.testing.expectEqualSlices(u8, &.{ 8, 7 }, decoded.head);
    try std.testing.expectEqualSlices(u8, &.{ 1, 2, 3 }, decoded.body);
    try std.testing.expectEqual(packet.len, decoded.consumed);
    var output: [21]u8 = undefined;
    var writer = std.Io.Writer.fixed(&output);
    try frame.encode(&writer, 0x1234, decoded.head, decoded.body, &pad);
    try std.testing.expectEqualSlices(u8, &.{ 1, 0x23, 0x45, 0x67, 0x12, 0x34, 0, 2, 0, 0, 0, 3, 8, 7, 0xa4, 0xa7, 0xa6, 0x89, 0xab, 0xcd, 0xef }, writer.buffered());
}

test "truncated frame and wrong trailer fail before body mutation" {
    var bytes = [_]u8{ 1, 0x23, 0x45, 0x67, 0, 1, 0, 0, 0, 0, 0, 1, 0xff, 0x89, 0xab, 0xcd, 0xee };
    const original = bytes;
    const pad: Xorpad = .{ .bytes = @splat(0xff) };
    try std.testing.expectError(error.Incomplete, frame.decode(bytes[0..16], &pad));
    try std.testing.expectError(error.InvalidTrailer, frame.decode(&bytes, &pad));
    try std.testing.expectEqualSlices(u8, &original, &bytes);
    bytes[0] = 0;
    try std.testing.expectError(error.InvalidMagic, frame.decode(&bytes, &pad));
}

test "untrusted length cannot overflow and following frame is not consumed" {
    var too_large = [_]u8{ 1, 0x23, 0x45, 0x67, 0, 1, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff };
    try std.testing.expectError(error.Incomplete, frame.decode(&too_large, null));
    var bytes = [_]u8{ 1, 0x23, 0x45, 0x67, 0, 1, 0, 0, 0, 0, 0, 0, 0x89, 0xab, 0xcd, 0xef, 0x42 };
    const parsed = try frame.decode(&bytes, null);
    try std.testing.expectEqual(16, parsed.consumed);
    try std.testing.expectEqual(0x42, bytes[16]);
}

test "sealPreframed and encodeDirect produce wire-identical frames to encodeSlice" {
    const pb = @import("protobuf.zig");
    const pad = Xorpad.fromSeed(0x0102030405060708);
    const head: pb.stable.PacketHead = .{ .packet_id = 300, .ack_packet_id = 7 };
    const msg: pb.main.PlayerGetTokenScRsp = .{
        .uid = 10001,
        .sign = "direct-sign",
        .server_rand_key = "direct-rand",
    };

    const head_bytes = try pb.encodeAlloc(.stable, std.testing.allocator, head);
    defer std.testing.allocator.free(head_bytes);
    const body_bytes = try pb.encodeAlloc(.main, std.testing.allocator, msg);
    defer std.testing.allocator.free(body_bytes);

    const expected_buf = try std.testing.allocator.alloc(u8, frame.overhead + head_bytes.len + body_bytes.len);
    defer std.testing.allocator.free(expected_buf);
    const expected = try frame.encodeSlice(expected_buf, 8116, head_bytes, body_bytes, &pad);

    // 1. encodeDirect
    var direct_list: std.ArrayList(u8) = .empty;
    defer direct_list.deinit(std.testing.allocator);
    const direct = try frame.encodeDirect(&direct_list, std.testing.allocator, .main, 8116, head, msg, &pad);
    try std.testing.expectEqualSlices(u8, expected, direct);

    // 2. sealPreframed
    const raw = try std.testing.allocator.alloc(u8, frame.preframe_prefix + body_bytes.len + 4);
    defer std.testing.allocator.free(raw);
    @memcpy(raw[frame.preframe_prefix..][0..body_bytes.len], body_bytes);
    const sealed = try frame.sealPreframed(raw, body_bytes.len, 8116, head, &pad);
    try std.testing.expectEqualSlices(u8, expected, sealed);
}
