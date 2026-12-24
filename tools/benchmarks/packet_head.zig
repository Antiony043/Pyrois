//! Benchmark stable PacketHead protobuf wire encoding and decoding (Windows x64).
const std = @import("std");
const pb = @import("protocol").pb;
const Head = pb.stable.PacketHead;
const rounds = 1_000_000;

extern "kernel32" fn QueryPerformanceCounter(*i64) callconv(.winapi) i32;
extern "kernel32" fn QueryPerformanceFrequency(*i64) callconv(.winapi) i32;

noinline fn encode(buffer: *[12]u8, id: u32, ack: u32) ![]const u8 {
    const head: Head = .{ .packet_id = id, .ack_packet_id = ack };
    var writer: std.Io.Writer = .fixed(buffer);
    try pb.encode(.stable, &writer, head);
    return writer.buffered();
}

noinline fn roundTrip(id: u32, ack: u32) !u64 {
    var buffer: [12]u8 = undefined;
    const data = try encode(&buffer, id, ack);
    var reader = std.Io.Reader.fixed(data);
    const result = try pb.decode(.stable, Head, std.heap.page_allocator, &reader);
    if (id != result.packet_id or ack != result.ack_packet_id) return error.RoundTripMismatch;
    return @as(u64, result.packet_id) + result.ack_packet_id + data.len;
}

pub fn main() !void {
    var buffer: [12]u8 = undefined;
    if (!std.mem.eql(u8, try encode(&buffer, 300, 7), "\x08\xac\x02\x58\x07")) return error.WireMismatch;
    var frequency: i64 = undefined;
    if (QueryPerformanceFrequency(&frequency) == 0 or frequency <= 0) return error.NoPerformanceCounter;
    for (0..10_000) |n| std.mem.doNotOptimizeAway(try roundTrip(@intCast(n + 1), 7));
    var start: i64 = undefined;
    if (QueryPerformanceCounter(&start) == 0) return error.NoPerformanceCounter;
    var checksum: u64 = 0;
    for (1..rounds + 1) |n| {
        const id: u32 = @intCast(n);
        checksum += try roundTrip(id, 1 + id / 3);
    }
    var end: i64 = undefined;
    if (QueryPerformanceCounter(&end) == 0) return error.NoPerformanceCounter;
    const ns_per_op = @as(f64, @floatFromInt(end - start)) * 1e9 / @as(f64, @floatFromInt(frequency)) / rounds;
    std.debug.print("{d:.2} ns/roundtrip, checksum {d}\n", .{ ns_per_op, checksum });
}
