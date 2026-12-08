const std = @import("std");
const http = @import("http.zig");
const profile = @import("profile.zig");
const crypto = @import("protocol").crypto;

// Protocol shapes below are derived from Remielle 749186529dacfdc543cec6af3485802cf9229852,
// sdksv/src/routes/{account,combo,mdk}.zig and dpsv/{config.zon,src/Data.zig,src/routes.zig}.
// Test fixtures only; derived from protocol wire contracts, not live client captures.
const dispatch_query = "version=CNBetaWin3.5.1&language=2&channel_id=1&sub_channel_id=1&platform=3";
const gateway_query = dispatch_query ++ "&rsa_ver=1&seed=testseed&token=testtoken";

// Exponent 1 deliberately exposes encoded blocks for these HTTP tests (test fixture only).
fn testKeys() !crypto.Keys {
    var n: [128]u8 = @splat(0xff);
    n[127] = 0xfd;
    var e: [128]u8 = @splat(0);
    e[127] = 1;
    return .{ .client = try .init(&n, &e), .server = try .init(&n, &e) };
}

test "SDK encrypted login" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const keys = try testKeys();
    // Independent PKCS#1 type-2 block construction, not crypto.encrypt round trip.
    var account_block: [128]u8 = @splat(0xff);
    account_block[0] = 0;
    account_block[1] = 2;
    account_block[123] = 0;
    @memcpy(account_block[124..], "test");
    var password_block = account_block;
    @memcpy(password_block[124..], "pass");
    var account_b64: [172]u8 = undefined;
    var password_b64: [172]u8 = undefined;
    const body = try std.json.Stringify.valueAlloc(allocator, .{
        .account = std.base64.standard.Encoder.encode(&account_b64, &account_block),
        .password = std.base64.standard.Encoder.encode(&password_b64, &password_block),
        .device = "ignored client field",
    }, .{});
    const request = try http.parseSdk(allocator, "/nap_cn/account/ma-passport/api/appLoginByPassword", body, &keys);
    try std.testing.expectEqualStrings("test", request.login.account);
    try std.testing.expectEqualStrings("pass", request.login.password);
}

test "SDK verify and nested combo requests yield credentials, not success" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const keys = try testKeys();
    const verify = try http.parseSdk(allocator, "/account/ma-passport/token/verifySToken", "{\"mid\":\"7\",\"stoken\":\"test\\u002dtoken\"}", &keys);
    try std.testing.expectEqual(7, verify.verify.account_id);
    try std.testing.expectEqualStrings("test-token", verify.verify.token);
    const combo = try http.parseSdk(allocator, "/nap_global/combo/granter/login/v2/login", "{\"data\":\"{\\\"uid\\\":\\\"7\\\",\\\"token\\\":\\\"wrong-token\\\",\\\"guest\\\":false}\"}", &keys);
    try std.testing.expectEqual(7, combo.combo.account_id);
    try std.testing.expectEqualStrings("wrong-token", combo.combo.token);
}

test "SDK rejects unsupported routes, malformed bodies and invalid encrypted fields" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const keys = try testKeys();
    try std.testing.expectError(error.NotFound, http.parseSdk(allocator, "/unknown", "{}", &keys));
    try std.testing.expectError(error.BadRequest, http.parseSdk(allocator, "/account/ma-passport/token/verifySToken", "{\"mid\":\"7\"}", &keys));
    try std.testing.expectError(error.BadRequest, http.parseSdk(allocator, "/account/ma-passport/token/verifySToken", "{\"mid\":\"4294967296\",\"stoken\":\"x\"}", &keys));
    try std.testing.expectError(error.BadRequest, http.parseSdk(allocator, "/account/ma-passport/token/verifySToken", "{\"mid\":\"0\",\"stoken\":\"x\"}", &keys));
    try std.testing.expectError(error.BadRequest, http.parseSdk(allocator, "/account/ma-passport/token/verifySToken", "{\"mid\":\"7\",\"mid\":\"8\",\"stoken\":\"x\"}", &keys));
    try std.testing.expectError(error.BadRequest, http.parseSdk(allocator, "/combo/granter/login/v2/login", "{\"data\":\"not json\"}", &keys));
    try std.testing.expectError(error.BadRequest, http.parseSdk(allocator, "/account/ma-passport/api/appLoginByPassword", "{\"account\":\"!\",\"password\":\"!\"}", &keys));
    try std.testing.expectError(error.UnsupportedClientPatch, http.parseSdk(allocator, "/account/ma-passport/api/appLoginByPassword", "{\"account\":\"dGVzdA==\",\"password\":\"dGVzdA==\"}", &keys));
}

test "SDK response contract preserves account identity and JSON escaping" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const response = try http.sdkSuccess(allocator, .account, .{ .id = 7, .name = "quoted\"name", .token = "test-tok" });
    const value = try std.json.parseFromSliceLeaky(std.json.Value, allocator, response.body, .{});
    const data = value.object.get("data").?.object;
    try std.testing.expectEqualStrings("7", data.get("user_info").?.object.get("aid").?.string);
    try std.testing.expectEqualStrings("quoted\"name@pyrois.local", data.get("user_info").?.object.get("email").?.string);
    try std.testing.expectEqualStrings("test-tok", data.get("token").?.object.get("token").?.string);
    try std.testing.expectEqual(0, data.get("user_info").?.object.get("links").?.array.items.len);
    const combo = try http.sdkSuccess(allocator, .combo, .{ .id = 7, .name = "test-user", .token = "verified" });
    try std.testing.expectEqualStrings("{\"retcode\":0,\"message\":\"OK\",\"data\":{\"account_type\":1,\"combo_id\":\"7\",\"combo_token\":\"verified\",\"data\":\"{\\\"guest\\\":false}\",\"heartbeat\":false,\"open_id\":\"7\"}}", combo.body);
    try std.testing.expectEqualStrings("{\"retcode\":-101,\"message\":\"Session expired. Please sign in again.\",\"data\":null}", http.sdkFailure(.invalid_token).body);
    try std.testing.expect(std.mem.find(u8, http.sdk_config.body, "\"game_key\":\"nap_cn\"") != null);
}

test "dispatch uses fixed version and reports malformed or unsupported input" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const keys = try testKeys();
    var dispatch = try http.Dispatch.init(std.testing.allocator, std.testing.io, &keys, "test-client-secret", profile.cdn, null);
    defer dispatch.deinit();
    const region = dispatch.handle(allocator, "/query_dispatch?" ++ dispatch_query);
    try std.testing.expectEqual(region.status, dispatch.handle(allocator, "/query_dispatch?&" ++ dispatch_query ++ "&&").status);
    try std.testing.expectEqual(400, dispatch.handle(allocator, "/query_gateway/pyrois").status);
    try std.testing.expectEqual(400, dispatch.handle(allocator, "/query_gateway/pyrois?" ++ gateway_query ++ "&no-value").status);
    try std.testing.expectEqual(200, region.status);
    try std.testing.expect(std.mem.find(u8, region.body, "http://127.0.0.1:12401/query_gateway/pyrois") != null);
    const bad_dispatch = dispatch.handle(allocator, "/query_dispatch?version=bad&language=2&channel_id=1&sub_channel_id=1&platform=3");
    const bad_dispatch_json = try std.json.parseFromSliceLeaky(std.json.Value, allocator, bad_dispatch.body, .{});
    try std.testing.expectEqual(72, bad_dispatch_json.object.get("retcode").?.integer);
    try std.testing.expectEqual(400, dispatch.handle(allocator, "/query_dispatch?version=CNBetaWin3.5.1").status);
    try std.testing.expectEqual(400, dispatch.handle(allocator, "/query_dispatch?" ++ dispatch_query ++ "&language=2").status);
    try std.testing.expectEqual(400, dispatch.handle(allocator, "/query_dispatch?version=CNBetaWin3.5.1&language=bad&channel_id=1&sub_channel_id=1&platform=3").status);
    try std.testing.expectEqual(404, dispatch.handle(allocator, "/unknown").status);
    try std.testing.expectEqual(404, dispatch.handle(allocator, "/query_gateway/unknown?" ++ gateway_query).status);
    const bad_gw = dispatch.handle(allocator, "/query_gateway/pyrois?version=CNBetaWin3.4.3&language=2&channel_id=1&sub_channel_id=1&platform=3&rsa_ver=1&seed=testseed&token=testtoken");
    const bad_gw_json = try std.json.parseFromSliceLeaky(std.json.Value, allocator, bad_gw.body, .{});
    try std.testing.expectEqual(72, bad_gw_json.object.get("retcode").?.integer);
    try std.testing.expectEqual(400, dispatch.handle(allocator, "/query_gateway/pyrois?" ++ dispatch_query).status);
    try std.testing.expectError(error.MissingClientSecret, http.Dispatch.init(std.testing.allocator, std.testing.io, &keys, "", profile.cdn, null));
}

test "gateway RSA blocks contain fixed resource metadata and signature covers plaintext" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const keys = try testKeys();
    var dispatch = try http.Dispatch.init(allocator, std.testing.io, &keys, "test-client-secret", profile.cdn, null);
    defer dispatch.deinit();
    const response = dispatch.handle(allocator, "/query_gateway/pyrois?" ++ gateway_query);
    const envelope = try std.json.parseFromSliceLeaky(struct { content: []const u8, sign: []const u8 }, allocator, response.body, .{});
    const decoder = std.base64.standard.Decoder;
    const ciphertext = try allocator.alloc(u8, try decoder.calcSizeForSlice(envelope.content));
    try decoder.decode(ciphertext, envelope.content);
    try std.testing.expectEqual(0, ciphertext.len % 128);
    var plaintext: std.Io.Writer.Allocating = .init(allocator);
    defer plaintext.deinit();
    var offset: usize = 0;
    while (offset < ciphertext.len) : (offset += 128) {
        const block = ciphertext[offset..][0..128];
        try std.testing.expectEqualSlices(u8, &.{ 0, 2 }, block[0..2]);
        const end = std.mem.findScalarPos(u8, block, 2, 0).?;
        try std.testing.expect(end >= 10);
        try plaintext.writer.writeAll(block[end + 1 ..]);
    }
    const gateway = try std.json.parseFromSliceLeaky(std.json.Value, allocator, plaintext.written(), .{});
    const obj = gateway.object;
    try std.testing.expectEqualStrings("test-client-secret", obj.get("client_secret_key").?.string);
    try std.testing.expectEqual(20501, obj.get("gateway").?.object.get("port").?.integer);
    const cdn = obj.get("cdn_conf_ext").?.object;
    try std.testing.expectEqualStrings("21079778", cdn.get("design_data").?.object.get("data_revision").?.string);
    try std.testing.expectEqualStrings("21079778", cdn.get("game_res").?.object.get("res_revision").?.string);
    try std.testing.expectEqualStrings("21038323", cdn.get("game_res").?.object.get("audio_revision").?.string);
    try std.testing.expectEqualStrings("21079778", cdn.get("silence_data").?.object.get("silence_revision").?.string);
    try std.testing.expectEqualStrings("https://autopatchcn.juequling.com/design_data/beta_live/output_21079778_5231708784/client_silence/", cdn.get("silence_data").?.object.get("base_url").?.string);
    const FileVersion = struct { fileName: []const u8, fileSize: u32, fileMD5: []const u8 };
    const data_files = try std.json.parseFromSliceLeaky([]FileVersion, allocator, cdn.get("design_data").?.object.get("md5_files").?.string, .{});
    const res_files = try std.json.parseFromSliceLeaky([]FileVersion, allocator, cdn.get("game_res").?.object.get("md5_files").?.string, .{});
    try std.testing.expectEqual(1, data_files.len);
    try std.testing.expectEqualStrings("data_version", data_files[0].fileName);
    try std.testing.expectEqual(6679, data_files[0].fileSize);
    try std.testing.expectEqualStrings("11486878576670026450", data_files[0].fileMD5);
    try std.testing.expectEqual(3, res_files.len);
    try std.testing.expectEqualStrings("res_version", res_files[0].fileName);
    try std.testing.expectEqual(3276532, res_files[0].fileSize);
    try std.testing.expectEqualStrings("12726716713070450326", res_files[0].fileMD5);
    var signature: [128]u8 = undefined;
    try decoder.decode(&signature, envelope.sign);
    var hash: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(plaintext.written(), &hash, .{});
    try std.testing.expectEqualSlices(u8, &.{ 0, 1 }, signature[0..2]);
    try std.testing.expect(std.mem.allEqual(u8, signature[2..76], 0xff));
    try std.testing.expectEqualSlices(u8, &.{ 0, 0x30, 0x31, 0x30, 0x0d, 0x06, 0x09, 0x60, 0x86, 0x48, 0x01, 0x65, 0x03, 0x04, 0x02, 0x01, 0x05, 0, 0x04, 0x20 }, signature[76..96]);
    try std.testing.expectEqualSlices(u8, &hash, signature[96..]);
}

test "audio overlay rewrites game_res manifest and redirects /game_res requests with 301" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const keys = try testKeys();
    var dispatch = try http.Dispatch.init(allocator, std.testing.io, &keys, "test-client-secret", profile.cdn, profile.audio_overlay_default);
    defer dispatch.deinit();

    const ver_rsp = dispatch.handle(allocator, "/game_res/beta_live/output_21079778_5231708784/client/StandaloneWindows64/audio_version");
    try std.testing.expectEqual(@as(u16, 301), ver_rsp.status);
    try std.testing.expect(std.mem.endsWith(u8, ver_rsp.location.?, "/oversea/audio_version"));

    const audio_rsp = dispatch.handle(allocator, "/game_res/beta_live/output_21079778_5231708784/client/StandaloneWindows64/Audio/English(US)/voice.pck");
    try std.testing.expectEqual(@as(u16, 301), audio_rsp.status);
    try std.testing.expectEqualStrings(
        "https://autopatchos.zenlesszonezero.com/game_res/3.4_live/output_21075048_00ca3a58cf/client/StandaloneWindows64/oversea/Audio/English(US)/voice.pck",
        audio_rsp.location.?,
    );

    const base_audio_rsp = dispatch.handle(allocator, "/game_res/beta_live/output_21038323_0046feaab4/client/StandaloneWindows64/Audio/Windows/Full/SoundBank_SFX_0.pck");
    try std.testing.expectEqual(@as(u16, 301), base_audio_rsp.status);
    try std.testing.expectEqualStrings(
        "https://autopatchos.zenlesszonezero.com/game_res/3.4_live/output_20542020_ad7e38a145/client/StandaloneWindows64/oversea/Audio/Windows/Full/SoundBank_SFX_0.pck",
        base_audio_rsp.location.?,
    );

    const cn_rsp = dispatch.handle(allocator, "/game_res/beta_live/output_21079778_5231708784/client/StandaloneWindows64/res_version");
    try std.testing.expectEqual(@as(u16, 301), cn_rsp.status);
    try std.testing.expectEqualStrings(
        "https://autopatchcn.juequling.com/game_res/beta_live/output_21079778_5231708784/client/StandaloneWindows64/res_version",
        cn_rsp.location.?,
    );

    try std.testing.expectEqual(@as(u16, 400), dispatch.handle(allocator, "/game_res/bad/Audio/voice.pck").status);
    try std.testing.expectEqual(@as(u16, 400), dispatch.handle(allocator, "/game_res/../secret").status);
    try std.testing.expectEqual(@as(u16, 400), dispatch.handle(allocator, "/game_res/bad path").status);
    try std.testing.expectEqual(@as(u16, 404), dispatch.handle(allocator, "/game_res_other/file").status);
}

test "legacy 3.3_live overlay automatically maps newer external hotfix revisions without drifting" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    const keys = try testKeys();

    var newer_cdn = profile.cdn;
    newer_cdn.game_res.res_revision = "21099999";
    newer_cdn.game_res.base_url = "https://autopatchcn.juequling.com/game_res/beta_live/output_21099999_abcdef1234/client/";
    newer_cdn.game_res.md5_files = "[{\"fileName\":\"res_version\",\"fileSize\":3333333,\"fileMD5\":\"999999\"},{\"fileName\":\"audio_version\",\"fileSize\":75213,\"fileMD5\":\"8111092046660047255\"},{\"fileName\":\"base_revision\",\"fileSize\":19,\"fileMD5\":\"11618904765240407973\"}]";

    var dispatch = try http.Dispatch.init(allocator, std.testing.io, &keys, "test-client-secret", newer_cdn, profile.audio_overlay_legacy_3_3);
    defer dispatch.deinit();

    // Base audio still maps to 3.3_live base output.
    const base_rsp = dispatch.handle(allocator, "/game_res/beta_live/output_21038323_0046feaab4/client/StandaloneWindows64/cn/Audio/Windows/Full/SoundBank_Cn_0.pck");
    try std.testing.expectEqual(@as(u16, 301), base_rsp.status);
    try std.testing.expectEqualStrings(
        "https://autopatchos.zenlesszonezero.com/game_res/3.3_live/output_19316624_6fdf21fa4c/client/StandaloneWindows64/oversea/Audio/Windows/Full/SoundBank_Cn_0.pck",
        base_rsp.location.?,
    );

    // Patch audio on the new hotfix revision automatically maps to 3.3_live patch output.
    const patch_rsp = dispatch.handle(allocator, "/game_res/beta_live/output_21099999_abcdef1234/client/StandaloneWindows64/cn/Audio/Windows/Full/Patch.pck");
    try std.testing.expectEqual(@as(u16, 301), patch_rsp.status);
    try std.testing.expectEqualStrings(
        "https://autopatchos.zenlesszonezero.com/game_res/3.3_live/output_19815450_204c0cf87e/client/StandaloneWindows64/oversea/Audio/Windows/Full/Patch.pck",
        patch_rsp.location.?,
    );

    // Gateway manifest dynamically rewrites only audio_version while keeping the new res_version intact.
    const gw_rsp = dispatch.handle(allocator, "/query_gateway/pyrois?" ++ gateway_query);
    const envelope = try std.json.parseFromSliceLeaky(struct { content: []const u8, sign: []const u8 }, allocator, gw_rsp.body, .{});
    const decoder = std.base64.standard.Decoder;
    const ciphertext = try allocator.alloc(u8, try decoder.calcSizeForSlice(envelope.content));
    try decoder.decode(ciphertext, envelope.content);
    var plaintext: std.Io.Writer.Allocating = .init(allocator);
    defer plaintext.deinit();
    var offset: usize = 0;
    while (offset < ciphertext.len) : (offset += 128) {
        const block = ciphertext[offset..][0..128];
        const end = std.mem.findScalarPos(u8, block, 2, 0).?;
        try plaintext.writer.writeAll(block[end + 1 ..]);
    }
    const gw_json = try std.json.parseFromSliceLeaky(std.json.Value, allocator, plaintext.written(), .{});
    const game_res = gw_json.object.get("cdn_conf_ext").?.object.get("game_res").?.object;
    try std.testing.expectEqualStrings("http://127.0.0.1:12401/game_res/beta_live/output_21099999_abcdef1234/client/", game_res.get("base_url").?.string);
    const FileVersion = struct { fileName: []const u8, fileSize: u64, fileMD5: []const u8 };
    const entries = try std.json.parseFromSliceLeaky([]FileVersion, allocator, game_res.get("md5_files").?.string, .{});
    try std.testing.expectEqual(@as(u64, 3333333), entries[0].fileSize);
    try std.testing.expectEqualStrings("999999", entries[0].fileMD5);
    try std.testing.expectEqual(@as(u64, 96537), entries[1].fileSize);
    try std.testing.expectEqualStrings("13653176947588411745", entries[1].fileMD5);
}
