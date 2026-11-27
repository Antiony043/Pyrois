const std = @import("std");
const crypto = @import("crypto.zig");
const defaults = @import("defaults.zig");

test "RSA encryption emits valid PKCS#1 v1.5 randomized blocks and decrypts back" {
    const public = @embedFile("fixtures/crypto/client-public.bin");
    const key = try crypto.PublicKey.init(public[0..128], public[128..256]);
    var first: [crypto.block_size]u8 = undefined;
    var second: [crypto.block_size]u8 = undefined;
    try key.encrypt(std.testing.io, "Phaethon protocol vector", &first);
    try key.encrypt(std.testing.io, "Phaethon protocol vector", &second);
    try std.testing.expect(!std.mem.eql(u8, &first, &second));
    try std.testing.expectError(error.MessageTooLong, key.encrypt(std.testing.io, &(@as([118]u8, @splat(1))), &first));

    // Verify encrypt -> decrypt round-trip using a raw exponent=1 keypair.
    var e: [128]u8 = @splat(0);
    e[127] = 1;
    const raw_pub = try crypto.PublicKey.init(public[0..128], &e);
    const raw_priv = try crypto.PrivateKey.init(public[0..128], &e);
    var block: [crypto.block_size]u8 = undefined;
    var scratched: [crypto.block_size]u8 = undefined;
    try raw_pub.encrypt(std.testing.io, "Phaethon protocol vector", &block);
    const decrypted = try raw_priv.decrypt(&block, &scratched);
    try std.testing.expectEqualStrings("Phaethon protocol vector", decrypted);
}

test "invalid key input is rejected at load boundary" {
    const zeros: [128]u8 = @splat(0);
    try std.testing.expectError(error.InvalidKey, crypto.PublicKey.init(&zeros, &zeros));
    try std.testing.expectError(error.InvalidKeyFile, crypto.Keys.fromBytes(&.{}));
}

test "built-in default keys and client secret pass validation and RSA round-trip" {
    const keys = try crypto.Keys.fromBytes(&defaults.keys_bytes);
    const client_public = @embedFile("fixtures/crypto/client-public.bin");
    try std.testing.expectEqualSlices(u8, client_public, defaults.keys_bytes[0..256]);

    var e: [crypto.block_size]u8 = @splat(0);
    e[125] = 0x01;
    e[127] = 0x01;
    const server_public = try crypto.PublicKey.init(defaults.keys_bytes[256..384], &e);

    var block: [crypto.block_size]u8 = undefined;
    var scratched: [crypto.block_size]u8 = undefined;
    try server_public.encrypt(std.testing.io, "Phaethon default key check", &block);
    const decrypted = try keys.server.decrypt(&block, &scratched);
    try std.testing.expectEqualStrings("Phaethon default key check", decrypted);

    var signature: [crypto.block_size]u8 = undefined;
    try keys.server.sign("Phaethon sign check", &signature);
    const server_mod = try std.crypto.ff.Modulus(1024).fromBytes(defaults.keys_bytes[256..384], .big);
    const sig_fe = try std.crypto.ff.Modulus(1024).Fe.fromBytes(server_mod, &signature, .big);
    const pub_exp = try std.crypto.ff.Modulus(1024).Fe.fromBytes(server_mod, &e, .big);
    const recovered_fe = try server_mod.powPublic(sig_fe, pub_exp);
    var recovered: [crypto.block_size]u8 = undefined;
    try recovered_fe.toBytes(&recovered, .big);
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash("Phaethon sign check", &digest, .{});
    try std.testing.expectEqualSlices(u8, &.{ 0x00, 0x01 }, recovered[0..2]);
    try std.testing.expectEqualSlices(u8, &digest, recovered[crypto.block_size - 32 ..]);

    try std.testing.expectEqual(2768, defaults.client_secret_key.len);
    for (defaults.client_secret_key) |byte| {
        try std.testing.expect(byte >= 0x20 and byte <= 0x7e);
    }
}
