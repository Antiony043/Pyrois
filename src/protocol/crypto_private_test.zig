// Explicit local integration test: test_keys is an ignored input module.
const std = @import("std");
const crypto = @import("crypto.zig");
const handshake = @import("handshake.zig");
const Xorpad = @import("xorpad.zig");

test "handshake client random is exactly eight little endian bytes" {
    const keys = try crypto.Keys.fromBytes(@embedFile("test_keys"));
    const actual = try handshake.derivePad(&keys, @embedFile("fixtures/crypto/client-random.b64"), 0xfedcba9876543210);
    const expected = Xorpad.fromSeed(0xffffffffffffffff);
    try std.testing.expectEqualSlices(u8, &expected.bytes, &actual.bytes);
    try std.testing.expectError(error.InvalidClientRandom, handshake.derivePad(&keys, "invalid", 0));
    var encoded: [172]u8 = undefined;
    _ = std.base64.standard.Encoder.encode(&encoded, @embedFile("fixtures/crypto/incoming.bin"));
    try std.testing.expectError(error.InvalidClientRandom, handshake.derivePad(&keys, &encoded, 0));
}

test "private signing and decryption match independent vectors" {
    const keys = try crypto.Keys.fromBytes(@embedFile("test_keys"));
    var signature: [crypto.block_size]u8 = undefined;
    try keys.server.sign("Phaethon protocol vector", &signature);
    try std.testing.expectEqualSlices(u8, @embedFile("fixtures/crypto/signed.bin"), &signature);
    var plaintext: [crypto.block_size]u8 = undefined;
    const decoded = try keys.server.decrypt(@embedFile("fixtures/crypto/incoming.bin"), &plaintext);
    try std.testing.expectEqualStrings("Phaethon protocol vector", decoded);
    try std.testing.expectError(error.InvalidCiphertext, keys.server.decrypt(@embedFile("fixtures/crypto/invalid-padding.bin"), &plaintext));
    const out_of_range: [128]u8 = @splat(0xff);
    try std.testing.expectError(error.InvalidCiphertext, keys.server.decrypt(&out_of_range, &plaintext));
}
