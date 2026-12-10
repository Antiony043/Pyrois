// SPDX-License-Identifier: AGPL-3.0-only
// Single-session adaptation of Remielle gamesv/src/kcp/{Header,Control,
// MultiConversation}.zig, commit 749186529dacfdc543cec6af3485802cf9229852.
// Copyright (c) 2026 ReversedRooms
// Licensed under GNU Affero General Public License version 3.
// This program is distributed WITHOUT ANY WARRANTY; see vendor/remielle/LICENSE.
// Local changes: owned single-session queues, explicit clock, no rmio/rmmem,
// checked wire boundaries, receive window/probes and wrap-aware sequence numbers.
// Modified 2026-11 by Antiony043 (Pyrois).

const std = @import("std");
const Allocator = std.mem.Allocator;

pub const mtu: usize = 1200;
pub const mss: usize = mtu - Header.size;
pub const max_message_size = mss * 256; // The fragment index is a u8.
// Fixed reference MultiConversation.SendRing/RecvRing: client's rcvwnd=256,
// sndwnd=512. These are protocol baseline values, not multi-session capacities.
pub const send_window: u16 = 256;
pub const receive_window: u16 = 512;
pub const max_pending_segments: usize = 4096;
pub const default_dead_link: u32 = 20;
const max_pooled_slabs: usize = 256;

pub const Control = struct {
    pub const size = 20;
    pub const Kind = enum(u64) {
        connect = 0xFFFFFFFFFF,
        send_back_conv = 0x14514514545,
        disconnect = 0x19419419494,
    };
    kind: Kind,
    conv: u32,
    token: u32,
    userdata: u32,

    pub fn decode(bytes: []const u8) !Control {
        if (bytes.len != size) return error.InvalidLength;
        const magic = (@as(u64, std.mem.readInt(u32, bytes[0..4], .big)) << 32) |
            std.mem.readInt(u32, bytes[16..20], .big);
        return .{
            .kind = std.enums.fromInt(Kind, magic) orelse return error.InvalidControl,
            .conv = std.mem.readInt(u32, bytes[4..8], .big),
            .token = std.mem.readInt(u32, bytes[8..12], .big),
            .userdata = std.mem.readInt(u32, bytes[12..16], .big),
        };
    }

    pub fn encode(control: Control) [size]u8 {
        var bytes: [size]u8 = undefined;
        std.mem.writeInt(u32, bytes[0..4], @truncate(@backingInt(control.kind) >> 32), .big);
        std.mem.writeInt(u32, bytes[4..8], control.conv, .big);
        std.mem.writeInt(u32, bytes[8..12], control.token, .big);
        std.mem.writeInt(u32, bytes[12..16], control.userdata, .big);
        std.mem.writeInt(u32, bytes[16..20], @truncate(@backingInt(control.kind)), .big);
        return bytes;
    }
};

pub const Header = extern struct {
    pub const size = 28;
    pub const Command = enum(u8) { push = 81, ack = 82, wask = 83, wins = 84 };
    conv: u32,
    token: u32,
    command: Command,
    fragment: u8,
    window: u16,
    timestamp: u32,
    sequence: u32,
    unacknowledged: u32,
    length: u32,

    comptime {
        std.debug.assert(@sizeOf(Header) == size);
        std.debug.assert(std.meta.hasUniqueRepresentation(Header));
    }

    pub fn decode(bytes: []const u8) !Header {
        if (bytes.len != size) return error.InvalidLength;
        return .{
            .conv = std.mem.readInt(u32, bytes[0..4], .little),
            .token = std.mem.readInt(u32, bytes[4..8], .little),
            .command = std.enums.fromInt(Command, bytes[8]) orelse return error.InvalidCommand,
            .fragment = bytes[9],
            .window = std.mem.readInt(u16, bytes[10..12], .little),
            .timestamp = std.mem.readInt(u32, bytes[12..16], .little),
            .sequence = std.mem.readInt(u32, bytes[16..20], .little),
            .unacknowledged = std.mem.readInt(u32, bytes[20..24], .little),
            .length = std.mem.readInt(u32, bytes[24..28], .little),
        };
    }

    pub fn encode(header: Header) [size]u8 {
        var bytes: [size]u8 = undefined;
        std.mem.writeInt(u32, bytes[0..4], header.conv, .little);
        std.mem.writeInt(u32, bytes[4..8], header.token, .little);
        bytes[8] = @backingInt(header.command);
        bytes[9] = header.fragment;
        std.mem.writeInt(u16, bytes[10..12], header.window, .little);
        std.mem.writeInt(u32, bytes[12..16], header.timestamp, .little);
        std.mem.writeInt(u32, bytes[16..20], header.sequence, .little);
        std.mem.writeInt(u32, bytes[20..24], header.unacknowledged, .little);
        std.mem.writeInt(u32, bytes[24..28], header.length, .little);
        return bytes;
    }
};

/// Owns every UDP datagram until clear/deinit. The socket layer borrows each
/// datagram for sending, then clears the output; Session retains retransmit data.
/// A failed flush may have appended packets; deliver or clear those as usual.
pub const Output = struct {
    allocator: Allocator,
    datagrams: std.ArrayList([]u8) = .empty,
    buffers: std.ArrayList(*[mtu]u8) = .empty,

    pub fn init(allocator: Allocator) Output {
        return .{ .allocator = allocator };
    }

    pub fn clear(output: *Output) void {
        while (output.buffers.items.len > send_window) {
            output.allocator.destroy(output.buffers.pop().?);
        }
        output.datagrams.clearRetainingCapacity();
    }

    pub fn deinit(output: *Output) void {
        for (output.buffers.items) |block| output.allocator.destroy(block);
        output.buffers.deinit(output.allocator);
        output.datagrams.deinit(output.allocator);
        output.* = undefined;
    }

    fn append(output: *Output, header: Header, data: []const u8) !void {
        const seg_len = Header.size + data.len;
        std.debug.assert(seg_len <= mtu);
        // Coalesce multiple segments (ACKs / small PUSHes) into the tail datagram when within MTU.
        if (output.datagrams.items.len != 0) {
            const last_idx = output.datagrams.items.len - 1;
            const last_len = output.datagrams.items[last_idx].len;
            if (last_len + seg_len <= mtu) {
                const block = output.buffers.items[last_idx];
                block[last_len..][0..Header.size].* = header.encode();
                @memcpy(block[last_len + Header.size ..][0..data.len], data);
                output.datagrams.items[last_idx] = block[0 .. last_len + seg_len];
                return;
            }
        }
        const index = output.datagrams.items.len;
        try output.datagrams.ensureUnusedCapacity(output.allocator, 1);
        const block = if (index < output.buffers.items.len)
            output.buffers.items[index]
        else blk: {
            try output.buffers.ensureUnusedCapacity(output.allocator, 1);
            const fresh = try output.allocator.create([mtu]u8);
            output.buffers.appendAssumeCapacity(fresh);
            break :blk fresh;
        };
        block[0..Header.size].* = header.encode();
        @memcpy(block[Header.size..seg_len], data);
        output.datagrams.appendAssumeCapacity(block[0..seg_len]);
    }
};

const Slab = union {
    data: [mss]u8,
    next: ?*Slab,
};

const Segment = struct {
    slab: *Slab,
    len: u16,
    fragment: u8,
    sequence: u32 = 0,
    timestamp: u32 = 0,
    resend_at: u32 = 0,
    rto: u32 = 200,
    fast_acks: u32 = 0,
    xmit: u32 = 0,

    fn slice(segment: *const Segment) []const u8 {
        return segment.slab.data[0..segment.len];
    }
};
const Ack = struct { sequence: u32, timestamp: u32 };

/// Single owner; no IO, threads or implicit clock. The owner calls input for
/// UDP data, drains receive, and calls update periodically (e.g. every 10 ms).
/// u32 milliseconds and sequences follow KCP modular ordering; clock must be
/// monotonic modulo u32, with elapsed intervals below half the u32 range.
pub const Session = struct {
    allocator: Allocator,
    conv: u32,
    token: u32,
    send_queue: std.Deque(Segment) = .empty,
    send_buffer: std.Deque(Segment) = .empty,
    receive_buffer: std.Deque(Segment) = .empty,
    receive_queue: std.Deque(Segment) = .empty,
    acknowledgements: std.ArrayList(Ack) = .empty,
    free_slabs: ?*Slab = null,
    free_slab_count: usize = 0,
    send_next: u32 = 0,
    receive_next: u32 = 0,
    remote_window: u16 = send_window,
    smoothed_rtt: u32 = 0,
    rtt_variance: u32 = 0,
    rto: u32 = 200,
    dead_link: u32 = default_dead_link,
    dead: bool = false,
    tell_window: bool = false,
    probe_at: u32 = 0,
    probe_wait: u32 = 0,

    pub fn init(allocator: Allocator, conv: u32, token: u32) Session {
        return .{ .allocator = allocator, .conv = conv, .token = token };
    }

    pub fn isDead(session: *const Session) bool {
        return session.dead;
    }

    fn acquireSlab(session: *Session, data: []const u8) Allocator.Error!*Slab {
        std.debug.assert(data.len <= mss);
        const slab = if (session.free_slabs) |head| blk: {
            session.free_slabs = head.next;
            session.free_slab_count -= 1;
            break :blk head;
        } else try session.allocator.create(Slab);
        slab.* = .{ .data = undefined };
        @memcpy(slab.data[0..data.len], data);
        return slab;
    }

    fn releaseSlab(session: *Session, slab: *Slab) void {
        if (session.free_slab_count < max_pooled_slabs) {
            slab.* = .{ .next = session.free_slabs };
            session.free_slabs = slab;
            session.free_slab_count += 1;
        } else {
            session.allocator.destroy(slab);
        }
    }

    pub fn deinit(session: *Session) void {
        inline for (.{ "send_queue", "send_buffer", "receive_buffer", "receive_queue" }) |name| {
            const queue = &@field(session, name);
            while (queue.popFront()) |segment| session.allocator.destroy(segment.slab);
            queue.deinit(session.allocator);
        }
        while (session.free_slabs) |slab| {
            session.free_slabs = slab.next;
            session.allocator.destroy(slab);
        }
        session.free_slab_count = 0;
        session.acknowledgements.deinit(session.allocator);
        session.* = undefined;
    }

    /// Copies one complete application message; caller retains its input.
    /// Failure leaves the send queue unchanged.
    pub fn send(session: *Session, message: []const u8) !void {
        if (message.len > max_message_size) return error.MessageTooLarge;
        const count = @max(1, (message.len + mss - 1) / mss);
        if (session.pendingSegments() + count > max_pending_segments) return error.SendQueueFull;
        try session.send_queue.ensureUnusedCapacity(session.allocator, count);
        const previous = session.send_queue.len;
        errdefer while (session.send_queue.len > previous) {
            session.releaseSlab(session.send_queue.popBack().?.slab);
        };
        for (0..count) |index| {
            const start = index * mss;
            const chunk = message[start..@min(start + mss, message.len)];
            const slab = try session.acquireSlab(chunk);
            session.send_queue.pushBackAssumeCapacity(.{
                .slab = slab,
                .len = @intCast(chunk.len),
                .fragment = @intCast(count - index - 1),
            });
        }
    }

    pub fn pendingSegments(session: *const Session) usize {
        return session.send_queue.len + session.send_buffer.len;
    }

    pub fn input(session: *Session, datagram: []const u8, now_ms: u32) !void {
        if (datagram.len < Header.size) return error.InvalidLength;
        var remaining = datagram;
        var latest_ack: ?Ack = null;
        while (remaining.len != 0) {
            if (remaining.len < Header.size) return error.InvalidLength;
            const header = try Header.decode(remaining[0..Header.size]);
            remaining = remaining[Header.size..];
            if (header.conv != session.conv or header.token != session.token) return error.WrongSession;
            if (header.length > remaining.len or header.length > mss) return error.InvalidLength;
            if (header.command != .push and header.length != 0) return error.InvalidLength;
            const data = remaining[0..header.length];
            remaining = remaining[header.length..];
            session.remote_window = header.window;
            // UNA is cumulative, but cannot acknowledge data never assigned a SN.
            if (difference(header.unacknowledged, session.send_next) <= 0) {
                while (session.send_buffer.front()) |front| {
                    if (difference(header.unacknowledged, front.sequence) <= 0) break;
                    session.releaseSlab(session.send_buffer.popFront().?.slab);
                }
            }
            switch (header.command) {
                .ack => {
                    var matched = false;
                    for (0..session.send_buffer.len) |index| {
                        const cmp = difference(session.send_buffer.at(index).sequence, header.sequence);
                        if (cmp == 0) {
                            session.releaseSlab(dequeRemoveAt(&session.send_buffer, index).slab);
                            matched = true;
                            break;
                        }
                        if (cmp > 0) break;
                    }
                    if (matched) {
                        const elapsed = difference(now_ms, header.timestamp);
                        if (elapsed >= 0) session.updateRtt(@intCast(@min(elapsed, 60000)));
                        if (latest_ack == null or difference(header.sequence, latest_ack.?.sequence) > 0)
                            latest_ack = .{ .sequence = header.sequence, .timestamp = header.timestamp };
                    }
                },
                .push => {
                    // Reject segments ahead of the receive window or far behind receive_next.
                    if (difference(header.sequence, session.receive_next +% receive_window) >= 0) continue;
                    if (difference(session.receive_next, header.sequence) > receive_window) continue;
                    if (difference(header.sequence, session.receive_next) >= 0) {
                        var index = session.receive_buffer.len;
                        while (index > 0) : (index -= 1) {
                            if (difference(session.receive_buffer.at(index - 1).sequence, header.sequence) <= 0) break;
                        }
                        const duplicate = index > 0 and session.receive_buffer.at(index - 1).sequence == header.sequence;
                        if (!duplicate) {
                            try session.receive_buffer.ensureUnusedCapacity(session.allocator, 1);
                            const slab = try session.acquireSlab(data);
                            dequeInsertAtAssumeCapacity(&session.receive_buffer, index, .{
                                .slab = slab,
                                .len = @intCast(data.len),
                                .fragment = header.fragment,
                                .sequence = header.sequence,
                            });
                        }
                    }
                    // Avoid accumulating another ACK entry for repeated input
                    // before the owner gets to flush.
                    for (session.acknowledgements.items) |*ack| {
                        if (ack.sequence == header.sequence) {
                            ack.timestamp = header.timestamp;
                            break;
                        }
                    } else if (session.acknowledgements.items.len < receive_window * 2) {
                        try session.acknowledgements.append(session.allocator, .{
                            .sequence = header.sequence,
                            .timestamp = header.timestamp,
                        });
                    }
                },
                .wask => session.tell_window = true,
                .wins => {},
            }
        }
        if (latest_ack) |ack| {
            var it = session.send_buffer.iterator();
            while (it.nextPtr()) |segment| {
                if (difference(ack.sequence, segment.sequence) <= 0) break;
                if (difference(ack.timestamp, segment.timestamp) >= 0)
                    segment.fast_acks +|= 1;
            }
        }
        try session.promoteReceived();
    }

    /// Reassembles one complete message into caller-owned `out` (reusing its capacity)
    /// and returns every segment slab back to the session pool. Returns false when not ready.
    pub fn receiveInto(session: *Session, out: *std.ArrayList(u8), out_allocator: Allocator) !bool {
        try session.promoteReceived();
        const first = session.receive_queue.front() orelse return false;
        const count = @as(usize, first.fragment) + 1;
        if (session.receive_queue.len < count) return false;
        var size: usize = 0;
        for (0..count) |index| {
            const segment = session.receive_queue.at(index);
            if (segment.fragment != count - index - 1) {
                const was_full = session.receive_queue.len == receive_window;
                const drop_count = @max(1, index);
                for (0..drop_count) |_| session.releaseSlab(session.receive_queue.popFront().?.slab);
                if (was_full) session.tell_window = true;
                return error.InvalidFragment;
            }
            size += segment.len;
        }
        try out.ensureTotalCapacity(out_allocator, size);
        out.items.len = size;
        const was_full = session.receive_queue.len == receive_window;
        var offset: usize = 0;
        for (0..count) |_| {
            const segment = session.receive_queue.popFront().?;
            @memcpy(out.items[offset..][0..segment.len], segment.slice());
            offset += segment.len;
            session.releaseSlab(segment.slab);
        }
        if (was_full) session.tell_window = true;
        return true;
    }

    /// Returns one reassembled message owned by the caller, allocated with
    /// session.allocator. null means the next complete message is not yet ready.
    pub fn receive(session: *Session) !?[]u8 {
        try session.promoteReceived();
        const first = session.receive_queue.front() orelse return null;
        const count = @as(usize, first.fragment) + 1;
        if (session.receive_queue.len < count) return null;
        var size: usize = 0;
        for (0..count) |index| {
            const segment = session.receive_queue.at(index);
            if (segment.fragment != count - index - 1) {
                const was_full = session.receive_queue.len == receive_window;
                const drop_count = @max(1, index);
                for (0..drop_count) |_| session.releaseSlab(session.receive_queue.popFront().?.slab);
                if (was_full) session.tell_window = true;
                return error.InvalidFragment;
            }
            size += segment.len;
        }
        const message = try session.allocator.alloc(u8, size);
        const was_full = session.receive_queue.len == receive_window;
        var offset: usize = 0;
        for (0..count) |_| {
            const segment = session.receive_queue.popFront().?;
            @memcpy(message[offset..][0..segment.len], segment.slice());
            offset += segment.len;
            session.releaseSlab(segment.slab);
        }
        // The newly available queue space may consume buffered segments on the
        // next input/receive. Announce space even when no further PUSH arrives.
        if (was_full) session.tell_window = true;
        return message;
    }

    pub fn update(session: *Session, now_ms: u32, output: *Output) !void {
        try session.flush(now_ms, output);
    }

    pub fn flush(session: *Session, now_ms: u32, output: *Output) !void {
        var header = session.makeHeader(.ack, now_ms);
        for (session.acknowledgements.items, 0..) |ack, index| {
            header.sequence = ack.sequence;
            header.timestamp = ack.timestamp;
            output.append(header, "") catch |err| {
                if (index > 0) session.acknowledgements.replaceRangeAssumeCapacity(0, index, &.{});
                return err;
            };
        }
        session.acknowledgements.clearRetainingCapacity();
        if (session.remote_window == 0) {
            if (session.probe_wait == 0) {
                session.probe_wait = 7000;
                session.probe_at = now_ms +% session.probe_wait;
            } else if (difference(now_ms, session.probe_at) >= 0) {
                try output.append(session.makeHeader(.wask, now_ms), "");
                session.probe_wait = @min(120000, session.probe_wait + session.probe_wait / 2);
                session.probe_at = now_ms +% session.probe_wait;
            }
        } else session.probe_wait = 0;
        if (session.tell_window) {
            try output.append(session.makeHeader(.wins, now_ms), "");
            session.tell_window = false;
        }
        const window = @min(send_window, session.remote_window);
        const send_una = if (session.send_buffer.front()) |front| front.sequence else session.send_next;
        while (session.send_queue.len != 0 and difference(session.send_next, send_una +% window) < 0) {
            try session.send_buffer.ensureUnusedCapacity(session.allocator, 1);
            var segment = session.send_queue.popFront().?;
            segment.sequence = session.send_next;
            session.send_next +%= 1;
            session.send_buffer.pushBackAssumeCapacity(segment);
        }
        var it = session.send_buffer.iterator();
        while (it.nextPtr()) |segment| {
            const transmitted = segment.xmit != 0;
            const timeout = transmitted and difference(now_ms, segment.resend_at) >= 0;
            if (transmitted and !timeout and segment.fast_acks < 2) continue;
            header = session.makeHeader(.push, now_ms);
            header.fragment = segment.fragment;
            header.sequence = segment.sequence;
            header.length = segment.len;
            try output.append(header, segment.slice());
            if (!transmitted) {
                segment.rto = session.rto;
            } else if (timeout) {
                segment.rto = @min(60000, segment.rto + @max(1, segment.rto / 2));
            }
            segment.xmit +|= 1;
            if (session.dead_link != 0 and segment.xmit >= session.dead_link) session.dead = true;
            segment.timestamp = now_ms;
            segment.resend_at = now_ms +% segment.rto;
            segment.fast_acks = 0;
        }
    }

    fn makeHeader(session: *const Session, command: Header.Command, now_ms: u32) Header {
        return .{
            .conv = session.conv,
            .token = session.token,
            .command = command,
            .fragment = 0,
            .window = receive_window - @as(u16, @intCast(session.receive_queue.len)),
            .timestamp = now_ms,
            .sequence = 0,
            .unacknowledged = session.receive_next,
            .length = 0,
        };
    }

    fn promoteReceived(session: *Session) !void {
        while (session.receive_buffer.front()) |front| {
            if (session.receive_queue.len >= receive_window or front.sequence != session.receive_next) break;
            try session.receive_queue.ensureUnusedCapacity(session.allocator, 1);
            session.receive_queue.pushBackAssumeCapacity(session.receive_buffer.popFront().?);
            session.receive_next +%= 1;
        }
    }

    fn updateRtt(session: *Session, measured: u32) void {
        if (session.smoothed_rtt == 0) {
            session.smoothed_rtt = measured;
            session.rtt_variance = measured / 2;
        } else {
            const delta = if (measured > session.smoothed_rtt) measured - session.smoothed_rtt else session.smoothed_rtt - measured;
            session.rtt_variance = (3 * session.rtt_variance + delta) / 4;
            session.smoothed_rtt = @max(1, (7 * session.smoothed_rtt + measured) / 8);
        }
        session.rto = std.math.clamp(session.smoothed_rtt + @max(100, 4 * session.rtt_variance), 100, 60000);
    }
};

fn dequeRemoveAt(deque: *std.Deque(Segment), index: usize) Segment {
    if (index == 0) return deque.popFront().?;
    if (index == deque.len - 1) return deque.popBack().?;
    const removed = deque.at(index);
    if (index < deque.len - 1 - index) {
        var i = index;
        while (i > 0) : (i -= 1) deque.atPtr(i).* = deque.at(i - 1);
        _ = deque.popFront();
    } else {
        var i = index;
        while (i + 1 < deque.len) : (i += 1) deque.atPtr(i).* = deque.at(i + 1);
        _ = deque.popBack();
    }
    return removed;
}

fn dequeInsertAtAssumeCapacity(deque: *std.Deque(Segment), index: usize, item: Segment) void {
    if (index == deque.len) {
        deque.pushBackAssumeCapacity(item);
        return;
    }
    if (index == 0) {
        deque.pushFrontAssumeCapacity(item);
        return;
    }
    if (index < deque.len - index) {
        deque.pushFrontAssumeCapacity(deque.front().?);
        var i: usize = 1;
        while (i < index) : (i += 1) deque.atPtr(i).* = deque.at(i + 1);
        deque.atPtr(index).* = item;
    } else {
        deque.pushBackAssumeCapacity(deque.back().?);
        var i = deque.len - 2;
        while (i > index) : (i -= 1) deque.atPtr(i).* = deque.at(i - 1);
        deque.atPtr(index).* = item;
    }
}

fn difference(a: u32, b: u32) i32 {
    return @bitCast(a -% b);
}
