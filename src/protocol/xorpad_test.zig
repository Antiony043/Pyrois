const std = @import("std");
const Xorpad = @import("xorpad.zig");

test "initial pad matches input hash" {
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(&Xorpad.initial.bytes, &digest, .{});
    var expected: [32]u8 = undefined;
    _ = try std.fmt.hexToBytes(&expected, "8831e8c701aa2c0001a653452ad3e77edc166f95ae8ef9d2a83be7778820605d");
    try std.testing.expectEqualSlices(u8, &expected, &digest);
}

test "MT19937-64 reference seed emits big endian pad bytes" {
    const pad = Xorpad.fromSeed(5489);
    // Standard MT19937-64 seed 5489 reference outputs, not this module's encoder.
    try std.testing.expectEqual(14514284786278117030, std.mem.readInt(u64, pad.bytes[0..8], .big));
    try std.testing.expectEqual(4620546740167642908, std.mem.readInt(u64, pad.bytes[8..16], .big));
}

test "body xor continues across pad boundary and input chunks" {
    var pad: Xorpad = .{ .bytes = @splat(0) };
    pad.bytes[4095] = 0xa5;
    pad.bytes[0] = 0x5a;
    pad.bytes[1] = 0xff;
    var body = [_]u8{ 0x11, 0x22, 0x33 };
    pad.apply(4095, body[0..1]);
    pad.apply(4096, body[1..]);
    try std.testing.expectEqualSlices(u8, &.{ 0xb4, 0x78, 0xcc }, &body);
}
