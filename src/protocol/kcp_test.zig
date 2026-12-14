// SPDX-License-Identifier: AGPL-3.0-only
// Test vectors derived from Remielle gamesv/src/kcp/, commit 749186529dacfdc543cec6af3485802cf9229852.
// Copyright (c) 2026 ReversedRooms. Modified 2026-11 by Antiony043 (Pyrois).

const std = @import("std");
const kcp = @import("kcp.zig");
const testing = std.testing;
const allocator = testing.allocator;

// Vectors produced from the original Header.encode/Control.encode
// from Remielle 749186529dacfdc543cec6af3485802cf9229852, gamesv/src/kcp/.
// Only the kcp type imports were replaced with equivalent standalone enums.
// Self-contained test values, not a live client capture or Pyrois encoder round trip.
test "fixed Remielle token header and three control frames" {
    var header_buffer: [28]u8 = undefined;
    const header_bytes = try std.fmt.hexToBytes(&header_buffer, "44332211887766555102000204030201070000000300000005000000");
    const header = try kcp.Header.decode(header_bytes);
    try testing.expectEqual(0x11223344, header.conv);
    try testing.expectEqual(0x55667788, header.token);
    try testing.expectEqual(kcp.Header.Command.push, header.command);
    try testing.expectEqual(2, header.fragment);
    try testing.expectEqual(512, header.window);
    try testing.expectEqual(0x01020304, header.timestamp);
    try testing.expectEqual(7, header.sequence);
    try testing.expectEqual(3, header.unacknowledged);
    try testing.expectEqual(5, header.length);
    try testing.expectEqualSlices(u8, header_bytes, &header.encode());
    inline for (.{
        .{ kcp.Control.Kind.connect, "000000ff112233445566778899aabbccffffffff" },
        .{ kcp.Control.Kind.send_back_conv, "00000145112233445566778899aabbcc14514545" },
        .{ kcp.Control.Kind.disconnect, "00000194112233445566778899aabbcc19419494" },
    }) |sample| {
        var control_buffer: [20]u8 = undefined;
        const bytes = try std.fmt.hexToBytes(&control_buffer, sample[1]);
        const control = try kcp.Control.decode(bytes);
        try testing.expectEqual(sample[0], control.kind);
        try testing.expectEqual(0x11223344, control.conv);
        try testing.expectEqual(0x55667788, control.token);
        try testing.expectEqual(0x99aabbcc, control.userdata);
        try testing.expectEqualSlices(u8, bytes, &control.encode());
    }
}

test "fragment reassembly survives loss reorder and duplication exactly once" {
    var a = kcp.Session.init(allocator, 11, 22);
    defer a.deinit();
    var b = kcp.Session.init(allocator, 11, 22);
    defer b.deinit();
    var output = kcp.Output.init(allocator);
    defer output.deinit();
    var message: [kcp.mss * 2 + 19]u8 = undefined;
    for (&message, 0..) |*byte, i| byte.* = @truncate(i);
    try a.send(&message);
    try a.update(0, &output);
    try testing.expectEqual(3, output.datagrams.items.len);
    try b.input(output.datagrams.items[2], 10);
    try b.input(output.datagrams.items[2], 10);
    try b.input(output.datagrams.items[0], 10);
    try testing.expectEqual(null, try b.receive());
    output.clear();
    try b.flush(10, &output);
    for (output.datagrams.items) |packet| try a.input(packet, 20);
    output.clear();
    try a.update(250, &output);
    try testing.expectEqual(1, output.datagrams.items.len);
    try b.input(output.datagrams.items[0], 260);
    try b.input(output.datagrams.items[0], 260);
    const received = (try b.receive()).?;
    defer allocator.free(received);
    try testing.expectEqualSlices(u8, &message, received);
    try testing.expectEqual(null, try b.receive());
    output.clear();
    try b.flush(260, &output);
    for (output.datagrams.items) |packet| try a.input(packet, 270);
    try testing.expectEqual(0, a.pendingSegments());
}

test "lost ACK causes duplicate PUSH to be ACKed after delivery" {
    var a = kcp.Session.init(allocator, 1, 2);
    defer a.deinit();
    var b = kcp.Session.init(allocator, 1, 2);
    defer b.deinit();
    var output = kcp.Output.init(allocator);
    defer output.deinit();
    try a.send("one");
    try a.flush(0, &output);
    try b.input(output.datagrams.items[0], 10);
    const received = (try b.receive()).?;
    defer allocator.free(received);
    output.clear();
    try b.flush(10, &output);
    output.clear(); // Drop every ACK.
    try a.update(250, &output);
    try testing.expectEqual(1, output.datagrams.items.len);
    try b.input(output.datagrams.items[0], 260);
    try testing.expectEqual(null, try b.receive());
    output.clear();
    try b.flush(260, &output);
    for (output.datagrams.items) |packet| try a.input(packet, 270);
    try testing.expectEqual(0, a.pendingSegments());
}

fn splitSegments(alloc: std.mem.Allocator, datagrams: []const []const u8) !std.ArrayList([]const u8) {
    var segments: std.ArrayList([]const u8) = .empty;
    errdefer segments.deinit(alloc);
    for (datagrams) |dgram| {
        var remaining = dgram;
        while (remaining.len != 0) {
            const header = try kcp.Header.decode(remaining[0..kcp.Header.size]);
            const total = kcp.Header.size + header.length;
            try segments.append(alloc, remaining[0..total]);
            remaining = remaining[total..];
        }
    }
    return segments;
}

test "receive window closes and zero window probe recovers lost notification" {
    var a = kcp.Session.init(allocator, 1, 2);
    defer a.deinit();
    var b = kcp.Session.init(allocator, 1, 2);
    defer b.deinit();
    var output = kcp.Output.init(allocator);
    defer output.deinit();
    // Fixed Remielle MultiConversation: client rcvwnd=256, sndwnd=512.
    for (0..513) |_| try a.send("x");
    for (0..2) |round| {
        const now: u32 = @intCast(round * 20);
        try a.flush(now, &output);
        try testing.expect(output.datagrams.items.len > 0 and output.datagrams.items.len < 256);
        var segs = try splitSegments(allocator, output.datagrams.items);
        defer segs.deinit(allocator);
        try testing.expectEqual(256, segs.items.len);
        for (output.datagrams.items) |packet| try b.input(packet, now + 1);
        output.clear();
        try b.flush(now + 1, &output);
        for (output.datagrams.items) |packet| try a.input(packet, now + 2);
        output.clear();
    }
    try a.flush(50, &output);
    try testing.expectEqual(0, output.datagrams.items.len);
    const received = (try b.receive()).?;
    allocator.free(received);
    try b.flush(60, &output);
    try testing.expect(output.datagrams.items.len > 0);
    output.clear(); // Lose WINS; sender must eventually ask again.
    try a.update(7051, &output);
    try testing.expect(output.datagrams.items.len > 0);
    const probe = try kcp.Header.decode(output.datagrams.items[0][0..28]);
    try testing.expectEqual(kcp.Header.Command.wask, probe.command);
    for (output.datagrams.items) |packet| try b.input(packet, 7052);
    output.clear();
    try b.flush(7052, &output);
    for (output.datagrams.items) |packet| try a.input(packet, 7053);
    output.clear();
    try a.flush(7053, &output);
    try testing.expectEqual(1, output.datagrams.items.len);
}

test "reject truncated invalid commands wrong identity and impossible lengths" {
    var session = kcp.Session.init(allocator, 1, 2);
    defer session.deinit();
    try testing.expectError(error.InvalidLength, session.input("", 0));
    try testing.expectError(error.InvalidLength, kcp.Control.decode("short"));
    var control = (kcp.Control{ .kind = .connect, .conv = 1, .token = 2, .userdata = 0 }).encode();
    control[0] = 9;
    try testing.expectError(error.InvalidControl, kcp.Control.decode(&control));
    var header: kcp.Header = .{ .conv = 1, .token = 2, .command = .push, .fragment = 0, .window = 512, .timestamp = 0, .sequence = 0, .unacknowledged = 0, .length = 1 };
    try testing.expectError(error.InvalidLength, session.input(&header.encode(), 0));
    header.length = 0;
    var bytes = header.encode();
    bytes[8] = 80;
    try testing.expectError(error.InvalidCommand, session.input(&bytes, 0));
    header.token = 3;
    try testing.expectError(error.WrongSession, session.input(&header.encode(), 0));
    header.token = 2;
    header.conv = 3;
    try testing.expectError(error.WrongSession, session.input(&header.encode(), 0));
    header.conv = 1;
    var trailing: [29]u8 = undefined;
    trailing[0..28].* = header.encode();
    trailing[28] = 0;
    try testing.expectError(error.InvalidLength, session.input(&trailing, 0));
    header.length = kcp.mss + 1;
    try testing.expectError(error.InvalidLength, session.input(&header.encode(), 0));
    header.command = .ack;
    header.length = 1;
    trailing[0..28].* = header.encode();
    try testing.expectError(error.InvalidLength, session.input(&trailing, 0));
    try testing.expectError(error.MessageTooLarge, session.send(&@as([kcp.mss * 256 + 1]u8, undefined)));
}

test "retransmission and sequence ordering survive u32 wrap" {
    var a = kcp.Session.init(allocator, 1, 2);
    defer a.deinit();
    var b = kcp.Session.init(allocator, 1, 2);
    defer b.deinit();
    var output = kcp.Output.init(allocator);
    defer output.deinit();
    a.send_next = std.math.maxInt(u32);
    b.receive_next = std.math.maxInt(u32);
    try a.send("before");
    try a.send("after");
    try a.flush(std.math.maxInt(u32) - 100, &output);
    try testing.expectEqual(1, output.datagrams.items.len);
    output.clear(); // Drop both before clock wrap.
    try a.flush(50, &output);
    try testing.expectEqual(0, output.datagrams.items.len);
    try a.flush(150, &output);
    var segs = try splitSegments(allocator, output.datagrams.items);
    defer segs.deinit(allocator);
    try testing.expectEqual(2, segs.items.len);
    try b.input(segs.items[1], 160);
    try b.input(segs.items[0], 160);
    for ([_][]const u8{ "before", "after" }) |expected| {
        const message = (try b.receive()).?;
        defer allocator.free(message);
        try testing.expectEqualStrings(expected, message);
    }
    output.clear();
    try b.flush(160, &output);
    for (output.datagrams.items) |packet| try a.input(packet, 170);
    try testing.expectEqual(0, a.pendingSegments());
}

test "two newer ACKs fast retransmit a gap before timeout" {
    var a = kcp.Session.init(allocator, 1, 2);
    defer a.deinit();
    var b = kcp.Session.init(allocator, 1, 2);
    defer b.deinit();
    var sent = kcp.Output.init(allocator);
    defer sent.deinit();
    var acks = kcp.Output.init(allocator);
    defer acks.deinit();
    for ([_][]const u8{ "first", "second", "third" }) |text| try a.send(text);
    try a.flush(0, &sent);
    var sent_segs = try splitSegments(allocator, sent.datagrams.items);
    defer sent_segs.deinit(allocator);
    try testing.expectEqual(3, sent_segs.items.len);
    for (1..3) |index| {
        const now: u32 = @intCast(index * 10);
        try b.input(sent_segs.items[index], now);
        try b.flush(now, &acks);
        for (acks.datagrams.items) |packet| try a.input(packet, now + 1);
        acks.clear();
    }
    sent.clear();
    try a.flush(22, &sent);
    try testing.expectEqual(1, sent.datagrams.items.len);
    const header = try kcp.Header.decode(sent.datagrams.items[0][0..28]);
    try testing.expectEqual(0, header.sequence);
    try b.input(sent.datagrams.items[0], 23);
    for ([_][]const u8{ "first", "second", "third" }) |expected| {
        const message = (try b.receive()).?;
        defer allocator.free(message);
        try testing.expectEqualStrings(expected, message);
    }
}

test "multiple segments in one UDP datagram keep message boundaries including empty" {
    var a = kcp.Session.init(allocator, 1, 2);
    defer a.deinit();
    var b = kcp.Session.init(allocator, 1, 2);
    defer b.deinit();
    var output = kcp.Output.init(allocator);
    defer output.deinit();
    try a.send("alpha");
    try a.send("");
    try a.send("omega");
    try a.flush(0, &output);
    var combined: std.ArrayList(u8) = .empty;
    defer combined.deinit(allocator);
    for (output.datagrams.items) |packet| try combined.appendSlice(allocator, packet);
    try b.input(combined.items, 1);
    for ([_][]const u8{ "alpha", "", "omega" }) |expected| {
        const message = (try b.receive()).?;
        defer allocator.free(message);
        try testing.expectEqualStrings(expected, message);
    }
    try testing.expectEqual(null, try b.receive());
}

test "outside receive window is not acknowledged and invalid fragment chain is rejected" {
    var receiver = kcp.Session.init(allocator, 1, 2);
    defer receiver.deinit();
    var output = kcp.Output.init(allocator);
    defer output.deinit();
    var header: kcp.Header = .{ .conv = 1, .token = 2, .command = .push, .fragment = 0, .window = 256, .timestamp = 0, .sequence = 512, .unacknowledged = 0, .length = 0 };
    try receiver.input(&header.encode(), 0);
    try receiver.flush(0, &output);
    try testing.expectEqual(0, output.datagrams.items.len);
    header.sequence = 0;
    header.fragment = 1;
    try receiver.input(&header.encode(), 1);
    header.sequence = 1;
    header.fragment = 1; // Must be 0 for the second fragment.
    try receiver.input(&header.encode(), 1);
    try testing.expectError(error.InvalidFragment, receiver.receive());
    // Dropping the malformed prefix allows subsequent valid messages to be delivered.
    header.sequence = 2;
    header.fragment = 0;
    try receiver.input(&header.encode(), 2);
    const recovered = (try receiver.receive()).?;
    defer allocator.free(recovered);
    try testing.expectEqualStrings("", recovered);
    try testing.expectEqual(null, try receiver.receive());
}

test "send queue cap, unmatched ACK guard and stale PUSH rejection" {
    var sender = kcp.Session.init(allocator, 1, 2);
    defer sender.deinit();
    var output = kcp.Output.init(allocator);
    defer output.deinit();
    for (0..kcp.max_pending_segments) |_| try sender.send("x");
    try testing.expectError(error.SendQueueFull, sender.send("x"));

    const initial_rto = sender.rto;
    const bogon_ack: kcp.Header = .{ .conv = 1, .token = 2, .command = .ack, .fragment = 0, .window = 256, .timestamp = 0, .sequence = 9999, .unacknowledged = 0, .length = 0 };
    try sender.input(&bogon_ack.encode(), 5000);
    try testing.expectEqual(0, sender.smoothed_rtt);
    try testing.expectEqual(initial_rto, sender.rto);

    var receiver = kcp.Session.init(allocator, 1, 2);
    defer receiver.deinit();
    const stale_push: kcp.Header = .{ .conv = 1, .token = 2, .command = .push, .fragment = 0, .window = 256, .timestamp = 10, .sequence = 0 -% (kcp.receive_window + 5), .unacknowledged = 0, .length = 0 };
    try receiver.input(&stale_push.encode(), 10);
    try receiver.flush(10, &output);
    try testing.expectEqual(0, output.datagrams.items.len);
}

test "allocation failures release pending fragments received messages and datagrams" {
    try testing.checkAllAllocationFailures(allocator, allocationScenario, .{});
}

fn allocationScenario(failing: std.mem.Allocator) !void {
    var a = kcp.Session.init(failing, 1, 2);
    defer a.deinit();
    var b = kcp.Session.init(failing, 1, 2);
    defer b.deinit();
    var output = kcp.Output.init(failing);
    defer output.deinit();
    const input: [kcp.mss + 3]u8 = @splat(42);
    try a.send(&input);
    try a.send("single");
    try a.flush(0, &output);
    for (output.datagrams.items) |packet| try b.input(packet, 1);
    const message = (try b.receive()).?;
    defer failing.free(message);
    try testing.expectEqualSlices(u8, &input, message);
    var recv_buf: std.ArrayList(u8) = .empty;
    defer recv_buf.deinit(failing);
    try testing.expect(try b.receiveInto(&recv_buf, failing));
    try testing.expectEqualStrings("single", recv_buf.items);
    output.clear();
    try b.flush(1, &output);
    for (output.datagrams.items) |packet| try a.input(packet, 2);
    try testing.expectEqual(0, a.pendingSegments());
}

test "deque middle insert and middle ACK removal preserve sequence ordering across wrap" {
    var a = kcp.Session.init(allocator, 1, 2);
    defer a.deinit();
    var b = kcp.Session.init(allocator, 1, 2);
    defer b.deinit();
    var out_a = kcp.Output.init(allocator);
    defer out_a.deinit();
    var out_b = kcp.Output.init(allocator);
    defer out_b.deinit();

    // Advance front head before inserting/removing middle indices so wrap paths run too.
    for (0..6) |i| {
        var msg: [16]u8 = undefined;
        const s = try std.fmt.bufPrint(&msg, "warm-{d}", .{i});
        try a.send(s);
    }
    try a.flush(0, &out_a);
    for (out_a.datagrams.items) |pkt| try b.input(pkt, 1);
    out_a.clear();
    for (0..6) |_| {
        const got = (try b.receive()).?;
        allocator.free(got);
    }
    try b.flush(2, &out_b);
    for (out_b.datagrams.items) |pkt| try a.input(pkt, 3);
    out_b.clear();
    try testing.expectEqual(0, a.pendingSegments());

    for (0..8) |i| {
        var msg: [16]u8 = undefined;
        const s = try std.fmt.bufPrint(&msg, "msg-{d}", .{i});
        try a.send(s);
    }
    try a.flush(10, &out_a);
    var push_segs = try splitSegments(allocator, out_a.datagrams.items);
    defer push_segs.deinit(allocator);
    try testing.expectEqual(8, push_segs.items.len);

    // Out-of-order PUSH delivery exercising both front-half and back-half shifts.
    for ([_]usize{ 0, 7, 2, 5, 1, 6, 3, 4 }) |idx| {
        try b.input(push_segs.items[idx], 11);
    }
    for (0..8) |i| {
        var msg: [16]u8 = undefined;
        const expected = try std.fmt.bufPrint(&msg, "msg-{d}", .{i});
        const got = (try b.receive()).?;
        defer allocator.free(got);
        try testing.expectEqualStrings(expected, got);
    }

    // Generate individual ACKs, skip UNA advancement by dropping earliest ACK first,
    // then feed middle ACKs in mixed order to exercise both halves of dequeRemoveAt.
    try b.flush(12, &out_b);
    var ack_segs = try splitSegments(allocator, out_b.datagrams.items);
    defer ack_segs.deinit(allocator);
    try testing.expectEqual(8, ack_segs.items.len);
    for ([_]usize{ 2, 5, 1, 6, 3, 4, 7, 0 }) |idx| {
        try a.input(ack_segs.items[idx], 13);
    }
    try testing.expectEqual(0, a.pendingSegments());
}

const CountingAllocator = struct {
    backing: std.mem.Allocator,
    alloc_calls: usize = 0,
    free_calls: usize = 0,

    fn allocFn(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, ret_addr: usize) ?[*]u8 {
        const self: *CountingAllocator = @ptrCast(@alignCast(ctx));
        self.alloc_calls += 1;
        return self.backing.rawAlloc(len, alignment, ret_addr);
    }

    fn resizeFn(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) bool {
        const self: *CountingAllocator = @ptrCast(@alignCast(ctx));
        return self.backing.rawResize(memory, alignment, new_len, ret_addr);
    }

    fn remapFn(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) ?[*]u8 {
        const self: *CountingAllocator = @ptrCast(@alignCast(ctx));
        return self.backing.rawRemap(memory, alignment, new_len, ret_addr);
    }

    fn freeFn(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ret_addr: usize) void {
        const self: *CountingAllocator = @ptrCast(@alignCast(ctx));
        self.free_calls += 1;
        self.backing.rawFree(memory, alignment, ret_addr);
    }

    fn interface(self: *CountingAllocator) std.mem.Allocator {
        return .{
            .ptr = self,
            .vtable = &.{
                .alloc = allocFn,
                .resize = resizeFn,
                .remap = remapFn,
                .free = freeFn,
            },
        };
    }
};

test "Output slab reuse performs zero steady-state allocations and single-fragment receive transfers ownership" {
    var counter: CountingAllocator = .{ .backing = allocator };
    var output = kcp.Output.init(counter.interface());
    defer output.deinit();

    var a = kcp.Session.init(allocator, 1, 2);
    defer a.deinit();
    var b = kcp.Session.init(allocator, 1, 2);
    defer b.deinit();

    // Warm up Output slab capacity with 4 non-coalesceable segments (> MTU/2 each).
    const chunk: [700]u8 = @splat('W');
    for (0..4) |_| try a.send(&chunk);
    try a.flush(0, &output);
    try testing.expectEqual(4, output.datagrams.items.len);
    for (output.datagrams.items) |pkt| try b.input(pkt, 1);
    output.clear();
    for (0..4) |_| allocator.free((try b.receive()).?);

    const allocs_after_warmup = counter.alloc_calls;
    const frees_after_warmup = counter.free_calls;

    // Steady-state flush within warmed slab count allocates and frees zero times.
    const steady: [700]u8 = @splat('S');
    for (0..4) |_| try a.send(&steady);
    try a.flush(10, &output);
    try testing.expectEqual(4, output.datagrams.items.len);
    for (output.datagrams.items) |pkt| try b.input(pkt, 11);
    output.clear();
    try testing.expectEqual(allocs_after_warmup, counter.alloc_calls);
    try testing.expectEqual(frees_after_warmup, counter.free_calls);
    for (0..4) |_| {
        const single = (try b.receive()).?;
        defer allocator.free(single);
        try testing.expectEqualSlices(u8, &steady, single);
    }
}

test "flush coalesces small PUSHes and ACKs into MTU-bounded datagrams" {
    var a = kcp.Session.init(allocator, 9, 10);
    defer a.deinit();
    var b = kcp.Session.init(allocator, 9, 10);
    defer b.deinit();
    var out_a = kcp.Output.init(allocator);
    defer out_a.deinit();
    var out_b = kcp.Output.init(allocator);
    defer out_b.deinit();

    for (0..16) |i| {
        var msg: [64]u8 = @splat(@truncate('a' + (i % 26)));
        try a.send(&msg);
    }
    try a.flush(0, &out_a);
    // Each segment is 28 + 64 = 92 B; 13 fit per 1200 B datagram, so 16 fit in 2 datagrams.
    try testing.expectEqual(2, out_a.datagrams.items.len);
    for (out_a.datagrams.items) |dgram| {
        try testing.expect(dgram.len <= kcp.mtu);
        try b.input(dgram, 5);
    }
    var recv_buf: std.ArrayList(u8) = .empty;
    defer recv_buf.deinit(allocator);
    for (0..16) |i| {
        try testing.expect(try b.receiveInto(&recv_buf, allocator));
        try testing.expectEqual(64, recv_buf.items.len);
        try testing.expectEqual(@as(u8, @truncate('a' + (i % 26))), recv_buf.items[0]);
    }
    try testing.expect(!(try b.receiveInto(&recv_buf, allocator)));

    // 16 ACKs (16 * 28 = 448 B) coalesce into a single UDP datagram.
    try b.flush(5, &out_b);
    try testing.expectEqual(1, out_b.datagrams.items.len);
    try testing.expectEqual(16 * kcp.Header.size, out_b.datagrams.items[0].len);
    try a.input(out_b.datagrams.items[0], 10);
    try testing.expectEqual(0, a.pendingSegments());
}

test "dead_link marks session dead after repeated unacknowledged retransmits" {
    var a = kcp.Session.init(allocator, 7, 8);
    defer a.deinit();
    a.dead_link = 4;
    var output = kcp.Output.init(allocator);
    defer output.deinit();

    try a.send("lost");
    var now: u32 = 0;
    for (0..3) |_| {
        output.clear();
        try a.flush(now, &output);
        try testing.expect(!a.isDead());
        now +%= 60_000;
    }
    output.clear();
    try a.flush(now, &output);
    try testing.expect(a.isDead());
}

test "Session slab pool and receiveInto perform zero steady-state allocations" {
    var counter: CountingAllocator = .{ .backing = allocator };
    const ca = counter.interface();

    var tx = kcp.Session.init(ca, 3, 4);
    defer tx.deinit();
    var rx = kcp.Session.init(ca, 3, 4);
    defer rx.deinit();
    var out_tx = kcp.Output.init(ca);
    defer out_tx.deinit();
    var out_rx = kcp.Output.init(ca);
    defer out_rx.deinit();
    var recv_buf: std.ArrayList(u8) = .empty;
    defer recv_buf.deinit(ca);

    const payload = "steady-state-slab-pool-payload-0123456789";
    for (0..2) |round| {
        const t: u32 = @intCast(round * 20);
        for (0..8) |_| try tx.send(payload);
        try tx.flush(t, &out_tx);
        for (out_tx.datagrams.items) |d| try rx.input(d, t + 1);
        out_tx.clear();
        while (try rx.receiveInto(&recv_buf, ca)) {
            try testing.expectEqualStrings(payload, recv_buf.items);
        }
        try rx.flush(t + 1, &out_rx);
        for (out_rx.datagrams.items) |d| try tx.input(d, t + 2);
        out_rx.clear();
    }

    const warm_allocs = counter.alloc_calls;
    const warm_frees = counter.free_calls;

    for (2..12) |round| {
        const t: u32 = @intCast(round * 20);
        for (0..8) |_| try tx.send(payload);
        try tx.flush(t, &out_tx);
        for (out_tx.datagrams.items) |d| try rx.input(d, t + 1);
        out_tx.clear();
        var count: usize = 0;
        while (try rx.receiveInto(&recv_buf, ca)) {
            try testing.expectEqualStrings(payload, recv_buf.items);
            count += 1;
        }
        try testing.expectEqual(8, count);
        try rx.flush(t + 1, &out_rx);
        for (out_rx.datagrams.items) |d| try tx.input(d, t + 2);
        out_rx.clear();
    }

    try testing.expectEqual(warm_allocs, counter.alloc_calls);
    try testing.expectEqual(warm_frees, counter.free_calls);
    try testing.expectEqual(0, tx.pendingSegments());
}

test "in-order ACK updates RTT before UNA pop and 0ms first sample initializes smoothing" {
    var sender = kcp.Session.init(allocator, 1, 2);
    defer sender.deinit();
    var receiver = kcp.Session.init(allocator, 1, 2);
    defer receiver.deinit();
    var out_tx = kcp.Output.init(allocator);
    defer out_tx.deinit();
    var out_rx = kcp.Output.init(allocator);
    defer out_rx.deinit();

    // First sample: 10 ms in-order ACK must update RTT and drop RTO below initial 200 ms.
    try sender.send("ping-1");
    try sender.flush(100, &out_tx);
    for (out_tx.datagrams.items) |d| try receiver.input(d, 105);
    out_tx.clear();
    try receiver.flush(105, &out_rx);
    for (out_rx.datagrams.items) |d| try sender.input(d, 110);
    out_rx.clear();
    try testing.expect(sender.has_rtt);
    try testing.expectEqual(@as(u32, 10), sender.smoothed_rtt);
    try testing.expect(sender.rto < 200);

    // Separate session with 0 ms first sample: has_rtt becomes true so second 40 ms sample smooths.
    var s0 = kcp.Session.init(allocator, 3, 4);
    defer s0.deinit();
    var r0 = kcp.Session.init(allocator, 3, 4);
    defer r0.deinit();

    try s0.send("zero-rtt");
    try s0.flush(50, &out_tx);
    for (out_tx.datagrams.items) |d| try r0.input(d, 50);
    out_tx.clear();
    try r0.flush(50, &out_rx);
    for (out_rx.datagrams.items) |d| try s0.input(d, 50);
    out_rx.clear();
    try testing.expect(s0.has_rtt);
    try testing.expectEqual(@as(u32, 0), s0.smoothed_rtt);

    try s0.send("second-rtt");
    try s0.flush(100, &out_tx);
    for (out_tx.datagrams.items) |d| try r0.input(d, 120);
    out_tx.clear();
    try r0.flush(120, &out_rx);
    for (out_rx.datagrams.items) |d| try s0.input(d, 140);
    out_rx.clear();
    try testing.expectEqual(@as(u32, 5), s0.smoothed_rtt);
}
