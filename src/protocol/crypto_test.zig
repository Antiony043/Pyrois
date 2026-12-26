const std = @import("std");
const crypto = @import("crypto.zig");
const defaults = @import("defaults.zig");
const frame = @import("frame.zig");
const handshake = @import("handshake.zig");
const pb = @import("protobuf.zig");
const Xorpad = @import("xorpad.zig");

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

test "handshake derivePad, Reply, and parseFirst with built-in default keys" {
    const keys = try crypto.Keys.fromBytes(&defaults.keys_bytes);
    const b64 = std.base64.standard;

    var e: [crypto.block_size]u8 = @splat(0);
    e[125] = 0x01;
    e[127] = 0x01;
    const server_public = try crypto.PublicKey.init(defaults.keys_bytes[256..384], &e);

    const client_random: u64 = 0x0123456789abcdef;
    const server_random: u64 = 0xfedcba9876543210;
    var client_plain: [8]u8 = undefined;
    std.mem.writeInt(u64, &client_plain, client_random, .little);
    var client_cipher: [crypto.block_size]u8 = undefined;
    try server_public.encrypt(std.testing.io, &client_plain, &client_cipher);
    var client_b64: [b64.Encoder.calcSize(crypto.block_size)]u8 = undefined;
    _ = b64.Encoder.encode(&client_b64, &client_cipher);

    const actual_pad = try handshake.derivePad(&keys, &client_b64, server_random);
    const expected_pad = Xorpad.fromSeed(client_random ^ server_random);
    try std.testing.expectEqualSlices(u8, &expected_pad.bytes, &actual_pad.bytes);

    try std.testing.expectError(error.InvalidClientRandom, handshake.derivePad(&keys, "invalid", 0));
    var short_b64: [b64.Encoder.calcSize(crypto.block_size)]u8 = @splat('!');
    try std.testing.expectError(error.InvalidClientRandom, handshake.derivePad(&keys, &short_b64, 0));

    var bad_len_cipher: [crypto.block_size]u8 = undefined;
    try server_public.encrypt(std.testing.io, "not8by!", &bad_len_cipher);
    var bad_len_b64: [b64.Encoder.calcSize(crypto.block_size)]u8 = undefined;
    _ = b64.Encoder.encode(&bad_len_b64, &bad_len_cipher);
    try std.testing.expectError(error.InvalidClientRandom, handshake.derivePad(&keys, &bad_len_b64, 0));

    const reply = try handshake.Reply.init(&keys, std.testing.io, server_random);
    const msg = reply.message(42);
    try std.testing.expectEqual(@as(u32, 42), msg.uid);
    var rand_bytes: [crypto.block_size]u8 = undefined;
    try b64.Decoder.decode(&rand_bytes, msg.server_rand_key);
    var sig_bytes: [crypto.block_size]u8 = undefined;
    try b64.Decoder.decode(&sig_bytes, msg.sign);

    var server_plain: [8]u8 = undefined;
    std.mem.writeInt(u64, &server_plain, server_random, .little);
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(&server_plain, &digest, .{});
    const server_mod = try std.crypto.ff.Modulus(1024).fromBytes(defaults.keys_bytes[256..384], .big);
    const sig_fe = try std.crypto.ff.Modulus(1024).Fe.fromBytes(server_mod, &sig_bytes, .big);
    const pub_exp = try std.crypto.ff.Modulus(1024).Fe.fromBytes(server_mod, &e, .big);
    const recovered_fe = try server_mod.powPublic(sig_fe, pub_exp);
    var recovered: [crypto.block_size]u8 = undefined;
    try recovered_fe.toBytes(&recovered, .big);
    try std.testing.expectEqualSlices(u8, &.{ 0x00, 0x01 }, recovered[0..2]);
    try std.testing.expectEqualSlices(u8, &digest, recovered[crypto.block_size - 32 ..]);

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const req: pb.main.PlayerGetTokenCsReq = .{
        .uid = 123,
        .account_uid = "acc-1",
        .token = "tok-1",
        .client_rand_key = &client_b64,
    };
    const body = try pb.encodeAlloc(.main, a, req);
    var framed = std.Io.Writer.Allocating.init(a);
    try frame.encode(&framed.writer, pb.cmdId(pb.main.PlayerGetTokenCsReq).?, &.{}, body, &Xorpad.initial);
    const parsed = try handshake.parseFirst(a, framed.written());
    try std.testing.expectEqual(@as(u32, 123), parsed.uid);
    try std.testing.expectEqualStrings("acc-1", parsed.account_uid);
    try std.testing.expectEqualStrings("tok-1", parsed.token);
    try std.testing.expectEqualStrings(&client_b64, parsed.client_rand_key);

    var wrong_cmd = std.Io.Writer.Allocating.init(a);
    try frame.encode(&wrong_cmd.writer, pb.cmdId(pb.main.PlayerLoginCsReq).?, &.{}, &.{}, &Xorpad.initial);
    try std.testing.expectError(error.UnexpectedFirstPacket, handshake.parseFirst(a, wrong_cmd.written()));
}
