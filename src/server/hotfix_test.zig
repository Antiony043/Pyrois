const std = @import("std");
const game = @import("game");
const Hotfix = @import("hotfix.zig");
const profile = @import("profile.zig");
const allocator = std.testing.allocator;
const io = std.testing.io;

const sample_upstream_zon =
    ".{\n" ++
    "    .version = .{\n" ++
    "        .tag = \"" ++ profile.version ++ "\",\n" ++
    "        .hotfix = .{\n" ++
    "            .design_data = .{\n" ++
    "                .base_url = \"https://autopatchcn.juequling.com/design_data/beta_live/output_21488888_1122334455/client/\",\n" ++
    "                .data_revision = \"21488888\",\n" ++
    "                .md5_files = \"[{\\\"fileName\\\":\\\"data_version\\\",\\\"fileSize\\\":6923,\\\"fileMD5\\\":\\\"11111111111111111111\\\"}]\",\n" ++
    "            },\n" ++
    "            .game_res = .{\n" ++
    "                .audio_revision = \"" ++ profile.cdn.game_res.audio_revision ++ "\",\n" ++
    "                .base_url = \"https://autopatchcn.juequling.com/game_res/beta_live/output_21488888_1122334455/client/\",\n" ++
    "                .branch = \"beta_live\",\n" ++
    "                .md5_files = \"[{\\\"fileName\\\":\\\"res_version\\\",\\\"fileSize\\\":3280000,\\\"fileMD5\\\":\\\"22222222222222222222\\\"},{\\\"fileName\\\":\\\"audio_version\\\",\\\"fileSize\\\":75206,\\\"fileMD5\\\":\\\"11057453658745331427\\\"},{\\\"fileName\\\":\\\"base_revision\\\",\\\"fileSize\\\":19,\\\"fileMD5\\\":\\\"1523243763979491309\\\"}]\",\n" ++
    "                .res_revision = \"21488888\",\n" ++
    "            },\n" ++
    "            .silence_data = .{\n" ++
    "                .base_url = \"https://autopatchcn.juequling.com/design_data/beta_live/output_21488888_1122334455/client_silence/\",\n" ++
    "                .md5_files = \"[{\\\"fileName\\\":\\\"silence_version\\\",\\\"fileSize\\\":660,\\\"fileMD5\\\":\\\"33333333333333333333\\\"}]\",\n" ++
    "                .silence_revision = \"21488888\",\n" ++
    "            },\n" ++
    "        },\n" ++
    "        .audio_overlay = .{\n" ++
    "            .upstream_url_prefix_original = \"https://autopatchcn.juequling.com\",\n" ++
    "            .upstream_url_overlay = \"https://autopatchos.zenlesszonezero.com/game_res/3.5_live\",\n" ++
    "            .directory_overlayed = \"client/StandaloneWindows64/oversea\",\n" ++
    "            .base_revision_original = \"" ++ profile.beta_base_revision_output ++ "\",\n" ++
    "            .base_revision_overlayed = \"output_21100000_aaaaaaaaaa\",\n" ++
    "            .last_revision_original = \"output_21488888_1122334455\",\n" ++
    "            .last_revision_overlayed = \"output_21111111_bbbbbbbbbb\",\n" ++
    "            .audio_version_size = 112000,\n" ++
    "            .audio_version_md5 = \"44444444444444444444\",\n" ++
    "        },\n" ++
    "    },\n" ++
    "    .training_override = .none,\n" ++
    "    .hadal = .{ .zones = .{} },\n" ++
    "}\n";

const sample_gateway_json =
    "{\n" ++
    "  \"retcode\": 0,\n" ++
    "  \"title\": \"Pyrois\",\n" ++
    "  \"cdn_conf_ext\": {\n" ++
    "    \"design_data\": {\n" ++
    "      \"base_url\": \"https://autopatchcn.juequling.com/design_data/beta_live/output_21490000_aabbccddee/client/\",\n" ++
    "      \"data_revision\": \"21490000\",\n" ++
    "      \"md5_files\": \"[{\\\"fileName\\\":\\\"data_version\\\",\\\"fileSize\\\":6923,\\\"fileMD5\\\":\\\"55555\\\"}]\"\n" ++
    "    },\n" ++
    "    \"game_res\": {\n" ++
    "      \"audio_revision\": \"" ++ profile.cdn.game_res.audio_revision ++ "\",\n" ++
    "      \"base_url\": \"https://autopatchcn.juequling.com/game_res/beta_live/output_21490000_aabbccddee/client/\",\n" ++
    "      \"branch\": \"beta_live\",\n" ++
    "      \"md5_files\": \"[{\\\"fileName\\\":\\\"res_version\\\",\\\"fileSize\\\":3280001,\\\"fileMD5\\\":\\\"66666\\\"},{\\\"fileName\\\":\\\"audio_version\\\",\\\"fileSize\\\":75206,\\\"fileMD5\\\":\\\"11057453658745331427\\\"}]\",\n" ++
    "      \"res_revision\": \"21490000\"\n" ++
    "    },\n" ++
    "    \"silence_data\": {\n" ++
    "      \"base_url\": \"https://autopatchcn.juequling.com/design_data/beta_live/output_21490000_aabbccddee/client_silence/\",\n" ++
    "      \"md5_files\": \"[{\\\"fileName\\\":\\\"silence_version\\\",\\\"fileSize\\\":661,\\\"fileMD5\\\":\\\"77777\\\"}]\",\n" ++
    "      \"silence_revision\": \"21490000\"\n" ++
    "    }\n" ++
    "  }\n" ++
    "}\n";

test "parseSource supports upstream zigie ZON, Pyrois ZON, gateway JSON, and rejects malformed inputs" {
    var up = try Hotfix.parseSource(allocator, sample_upstream_zon);
    defer up.deinit();
    try std.testing.expectEqual(Hotfix.SourceFormat.upstream_zon, up.format);
    try std.testing.expect(up.data.versionMatches());
    try std.testing.expectEqualStrings("21488888", up.data.game_res.res_revision);
    try std.testing.expectEqualStrings("3.5_live", profile.extractOverlayLabel(up.data.audio_overlay.?.upstream_url_overlay));

    var gw = try Hotfix.parseSource(allocator, sample_gateway_json);
    defer gw.deinit();
    try std.testing.expectEqual(Hotfix.SourceFormat.gateway_json, gw.format);
    try std.testing.expect(gw.version_inferred);
    try std.testing.expectEqualStrings("21490000", gw.data.design_data.data_revision);
    try std.testing.expect(gw.data.audio_overlay == null);

    // Rejects invalid schemes, malformed md5_files JSON, and garbage.
    try std.testing.expectError(error.InvalidHotfixFormat, Hotfix.parseSource(allocator, ""));
    try std.testing.expectError(error.InvalidHotfixFormat, Hotfix.parseSource(allocator, "not valid zon or json"));
    try std.testing.expectError(error.InvalidHotfixMetadata, Hotfix.parseSource(allocator,
        \\{
        \\  "client_version": "CNBetaWin3.5.1",
        \\  "design_data": {"base_url":"file:///etc/passwd","data_revision":"1","md5_files":"[{\"fileName\":\"a\",\"fileSize\":1,\"fileMD5\":\"1\"}]"},
        \\  "game_res": {"audio_revision":"1","base_url":"https://a/game_res/beta_live/output_1_a/client/","branch":"b","md5_files":"[{\"fileName\":\"a\",\"fileSize\":1,\"fileMD5\":\"1\"}]","res_revision":"1"},
        \\  "silence_data": {"base_url":"https://a/b","md5_files":"[{\"fileName\":\"a\",\"fileSize\":1,\"fileMD5\":\"1\"}]","silence_revision":"1"}
        \\}
    ));
}

test "mergeForApply preserves existing custom audio overlay unless explicitly opted in" {
    var up = try Hotfix.parseSource(allocator, sample_upstream_zon);
    defer up.deinit();
    const existing: Hotfix.Data = .{
        .client_version = profile.version,
        .design_data = profile.cdn.design_data,
        .game_res = profile.cdn.game_res,
        .silence_data = profile.cdn.silence_data,
        .audio_overlay = profile.audio_overlay_legacy_3_3,
    };

    const keep_audio = Hotfix.mergeForApply(up.data, existing, true, false);
    try std.testing.expectEqualStrings("21488888", keep_audio.game_res.res_revision);
    try std.testing.expectEqualStrings("3.3_live", profile.extractOverlayLabel(keep_audio.audio_overlay.?.upstream_url_overlay));

    const update_audio = Hotfix.mergeForApply(up.data, existing, true, true);
    try std.testing.expectEqualStrings("21488888", update_audio.game_res.res_revision);
    try std.testing.expectEqualStrings("3.5_live", profile.extractOverlayLabel(update_audio.audio_overlay.?.upstream_url_overlay));
    try std.testing.expect(update_audio.audio_overlay.?.last_revision_original == null);
}

test "saveFile, resolveEffective version fallback, and removeFile work cleanly" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir_path = try tmp.dir.realPathFileAlloc(io, ".", allocator);
    defer allocator.free(dir_path);
    const hotfix_path = try std.fs.path.join(allocator, &.{ dir_path, "hotfix.zon" });
    defer allocator.free(hotfix_path);

    // Missing implicit file falls back to builtin; explicit missing file errors.
    var implicit = try Hotfix.resolveEffective(allocator, io, hotfix_path, false);
    defer implicit.deinit();
    try std.testing.expectEqual(Hotfix.Source.builtin, implicit.source);
    try std.testing.expectError(error.FileNotFound, Hotfix.resolveEffective(allocator, io, hotfix_path, true));

    // Save valid active-version hotfix and verify external load.
    var up = try Hotfix.parseSource(allocator, sample_upstream_zon);
    defer up.deinit();
    const merged = Hotfix.mergeForApply(up.data, null, true, true);
    try Hotfix.saveFile(allocator, io, hotfix_path, merged);

    var external = try Hotfix.resolveEffective(allocator, io, hotfix_path, false);
    defer external.deinit();
    try std.testing.expectEqual(Hotfix.Source.external, external.source);
    try std.testing.expectEqualStrings("21488888", external.cdn.game_res.res_revision);
    const summary = external.toSummaryWithFallback(.latest, false);
    try std.testing.expectEqualStrings("3.5_live", std.mem.sliceTo(&summary.overlay_label, 0));

    // Save a mismatched client version and verify safe fallback to built-in defaults.
    var old_ver = merged;
    old_ver.client_version = "CNBetaWin3.5.0";
    try Hotfix.saveFile(allocator, io, hotfix_path, old_ver);
    var mismatched = try Hotfix.resolveEffective(allocator, io, hotfix_path, false);
    defer mismatched.deinit();
    try std.testing.expectEqual(Hotfix.Source.fallback_version_mismatch, mismatched.source);
    try std.testing.expectEqualStrings(profile.cdn.game_res.res_revision, mismatched.cdn.game_res.res_revision);
    try std.testing.expectEqualStrings("CNBetaWin3.5.0", mismatched.external_version.?);

    try std.testing.expect(try Hotfix.removeFile(io, hotfix_path));
    try std.testing.expect(!try Hotfix.removeFile(io, hotfix_path));
}

const StubServer = struct {
    server: std.Io.net.Server,
    status_line: []const u8,
    body: []const u8,

    fn serveOne(self: *StubServer) void {
        var stream = self.server.accept(io) catch return;
        defer stream.close(io);
        var recv_buf: [1024]u8 = undefined;
        var reader = stream.reader(io, &recv_buf);
        _ = reader.interface.peekGreedy(1) catch {};
        var send_buf: [1024]u8 = undefined;
        var writer = stream.writer(io, &send_buf);
        writer.interface.print(
            "HTTP/1.1 {s}\r\nContent-Type: text/plain\r\nContent-Length: {d}\r\nConnection: close\r\n\r\n{s}",
            .{ self.status_line, self.body.len, self.body },
        ) catch return;
        writer.interface.flush() catch {};
    }
};

test "fetchRemote reads local loopback HTTP stub and surfaces non-200 status codes" {
    try std.testing.expectError(error.InvalidHotfixUrl, Hotfix.fetchRemote(allocator, io, "ftp://example.com/hotfix.zon", null));

    const addr: std.Io.net.IpAddress = .{ .ip4 = std.Io.net.Ip4Address.loopback(0) };
    {
        var stub: StubServer = .{
            .server = try addr.listen(io, .{ .reuse_address = true }),
            .status_line = "200 OK",
            .body = sample_upstream_zon,
        };
        defer stub.server.deinit(io);
        const port = stub.server.socket.address.getPort();
        var task = try io.concurrent(StubServer.serveOne, .{&stub});
        defer task.await(io);

        var url_buf: [128]u8 = undefined;
        const url = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/defaults/zigie.zon", .{port});
        var diag: Hotfix.FetchDiagnostics = .{};
        var doc = try Hotfix.fetchRemote(allocator, io, url, &diag);
        defer doc.deinit();
        try std.testing.expectEqual(@as(?u16, 200), diag.http_status);
        try std.testing.expectEqualStrings("21488888", doc.data.game_res.res_revision);
    }

    {
        var stub: StubServer = .{
            .server = try addr.listen(io, .{ .reuse_address = true }),
            .status_line = "404 Not Found",
            .body = "missing",
        };
        defer stub.server.deinit(io);
        const port = stub.server.socket.address.getPort();
        var task = try io.concurrent(StubServer.serveOne, .{&stub});
        defer task.await(io);

        var url_buf: [128]u8 = undefined;
        const url = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/missing.zon", .{port});
        var diag: Hotfix.FetchDiagnostics = .{};
        try std.testing.expectError(error.HttpStatusNotOk, Hotfix.fetchRemote(allocator, io, url, &diag));
        try std.testing.expectEqual(@as(?u16, 404), diag.http_status);
    }
}

test "packaging/hotfix.zon parses cleanly and matches default client version" {
    var doc = try Hotfix.loadFile(allocator, io, "packaging/hotfix.zon");
    defer doc.deinit();
    try std.testing.expectEqual(Hotfix.SourceFormat.pyrois_zon, doc.format);
    if (std.mem.eql(u8, profile.version, "CNBetaWin3.5.3")) {
        try std.testing.expect(doc.data.versionMatches());
    }
    try std.testing.expect(doc.data.game_res.res_revision.len != 0);
    try std.testing.expect(doc.data.audio_overlay != null);
    try profile.validateOfficialCdnHosts(doc.data.cdn(), doc.data.audio_overlay);
}

test "isLoopbackUrl and normalizeEnvProxyForWinHttp handle loopback and proxy URL formats" {
    try std.testing.expect(Hotfix.isLoopbackUrl("http://127.0.0.1:8080/hotfix.zon"));
    try std.testing.expect(Hotfix.isLoopbackUrl("http://localhost/hotfix.zon"));
    try std.testing.expect(Hotfix.isLoopbackUrl("http://LOCALHOST:20100/test"));
    try std.testing.expect(Hotfix.isLoopbackUrl("http://[::1]:8080/test"));
    try std.testing.expect(!Hotfix.isLoopbackUrl("https://raw.githubusercontent.com/Antiony043/Pyrois/main/packaging/hotfix.zon"));
    try std.testing.expect(!Hotfix.isLoopbackUrl("https://example.com/hotfix.zon"));

    const p1 = Hotfix.normalizeEnvProxyForWinHttp(allocator, "http://127.0.0.1:8080/").?;
    defer allocator.free(p1);
    try std.testing.expectEqualStrings("127.0.0.1:8080", p1);

    const p2 = Hotfix.normalizeEnvProxyForWinHttp(allocator, "127.0.0.1:8080").?;
    defer allocator.free(p2);
    try std.testing.expectEqualStrings("127.0.0.1:8080", p2);

    const p3 = Hotfix.normalizeEnvProxyForWinHttp(allocator, "https://proxy.example.com").?;
    defer allocator.free(p3);
    try std.testing.expectEqualStrings("proxy.example.com:443", p3);

    try std.testing.expect(Hotfix.normalizeEnvProxyForWinHttp(allocator, "socks5://127.0.0.1:8080") == null);
    try std.testing.expect(Hotfix.normalizeEnvProxyForWinHttp(allocator, "") == null);
}

test "checkUrlList falls back past HTTP errors and untrusted CDN hosts" {
    try std.testing.expect(profile.isTrustedCdnUrl("https://autopatchcn.juequling.com/game_res/beta_live/output_1_a/client/"));
    try std.testing.expect(profile.isTrustedCdnUrl("https://autopatchos.zenlesszonezero.com/game_res/3.4_live"));
    try std.testing.expect(!profile.isTrustedCdnUrl("http://autopatchcn.juequling.com/game_res/beta_live/output_1_a/client/"));
    try std.testing.expect(!profile.isTrustedCdnUrl("https://autopatchcn.juequling.com.evil.com/game_res/"));
    try std.testing.expect(!profile.isTrustedCdnUrl("https://evil.example.com/game_res/"));
    try std.testing.expect(!profile.isTrustedCdnUrl("https://user:pass@autopatchcn.juequling.com/game_res/"));
    try std.testing.expect(!profile.isTrustedCdnUrl("https://autopatchcn.juequling.com:8443/game_res/"));
    try std.testing.expect(profile.isTrustedCdnUrl("https://autopatchcn.juequling.com:443/game_res/"));
    try std.testing.expect(!profile.isValidHttpUrl("https://autopatchcn.juequling.com/中文"));

    var diff_data: Hotfix.Data = .{
        .client_version = profile.version,
        .design_data = profile.cdn.design_data,
        .game_res = profile.cdn.game_res,
        .silence_data = profile.cdn.silence_data,
    };
    try std.testing.expect(!Hotfix.dataChangesCdn(diff_data, profile.cdn));
    diff_data.design_data.base_url = "https://autopatchcn.juequling.com/design_data/other/";
    try std.testing.expect(Hotfix.dataChangesCdn(diff_data, profile.cdn));
    diff_data.design_data.base_url = profile.cdn.design_data.base_url;
    diff_data.silence_data.md5_files = "[]";
    try std.testing.expect(Hotfix.dataChangesCdn(diff_data, profile.cdn));

    const hijacked_json =
        "{\n" ++
        "  \"client_version\": \"" ++ profile.version ++ "\",\n" ++
        "  \"design_data\": {\"base_url\":\"https://evil.example.com/design_data/beta_live/output_21499999_1111111111/client/\",\"data_revision\":\"21499999\",\"md5_files\":\"[{\\\"fileName\\\":\\\"data_version\\\",\\\"fileSize\\\":1,\\\"fileMD5\\\":\\\"1\\\"}]\"},\n" ++
        "  \"game_res\": {\"audio_revision\":\"" ++ profile.cdn.game_res.audio_revision ++ "\",\"base_url\":\"https://evil.example.com/game_res/beta_live/output_21499999_1111111111/client/\",\"branch\":\"beta_live\",\"md5_files\":\"[{\\\"fileName\\\":\\\"res_version\\\",\\\"fileSize\\\":1,\\\"fileMD5\\\":\\\"2\\\"}]\",\"res_revision\":\"21499999\"},\n" ++
        "  \"silence_data\": {\"base_url\":\"https://evil.example.com/design_data/beta_live/output_21499999_1111111111/client_silence/\",\"md5_files\":\"[{\\\"fileName\\\":\\\"silence_version\\\",\\\"fileSize\\\":1,\\\"fileMD5\\\":\\\"3\\\"}]\",\"silence_revision\":\"21499999\"}\n" ++
        "}\n";

    const addr: std.Io.net.IpAddress = .{ .ip4 = std.Io.net.Ip4Address.loopback(0) };
    var stub1: StubServer = .{
        .server = try addr.listen(io, .{ .reuse_address = true }),
        .status_line = "502 Bad Gateway",
        .body = "mirror down",
    };
    defer stub1.server.deinit(io);
    var stub2: StubServer = .{
        .server = try addr.listen(io, .{ .reuse_address = true }),
        .status_line = "200 OK",
        .body = hijacked_json,
    };
    defer stub2.server.deinit(io);
    var stub3: StubServer = .{
        .server = try addr.listen(io, .{ .reuse_address = true }),
        .status_line = "200 OK",
        .body = sample_upstream_zon,
    };
    defer stub3.server.deinit(io);

    var t1 = try io.concurrent(StubServer.serveOne, .{&stub1});
    defer t1.await(io);
    var t2 = try io.concurrent(StubServer.serveOne, .{&stub2});
    defer t2.await(io);
    var t3 = try io.concurrent(StubServer.serveOne, .{&stub3});
    defer t3.await(io);

    var b1: [96]u8 = undefined;
    var b2: [96]u8 = undefined;
    var b3: [96]u8 = undefined;
    const url1 = try std.fmt.bufPrint(&b1, "http://127.0.0.1:{d}/m1", .{stub1.server.socket.address.getPort()});
    const url2 = try std.fmt.bufPrint(&b2, "http://127.0.0.1:{d}/m2", .{stub2.server.socket.address.getPort()});
    const url3 = try std.fmt.bufPrint(&b3, "http://127.0.0.1:{d}/m3", .{stub3.server.socket.address.getPort()});

    var res = Hotfix.checkUrlList(allocator, io, &.{ url1, url2, url3 }, true, Hotfix.mirror_timeouts, null);
    defer res.deinit();
    try std.testing.expect(res.manifest != null);
    try std.testing.expectEqualStrings(url3, res.source_url.?);
    try std.testing.expectEqualStrings("21488888", res.manifest.?.data.game_res.res_revision);
}

test "isDowngradeRelativeTo and checkUrlList reject stale built-in mirror revisions while allowing custom URLs" {
    var candidate: Hotfix.Data = .{
        .client_version = profile.version,
        .design_data = profile.cdn.design_data,
        .game_res = profile.cdn.game_res,
        .silence_data = profile.cdn.silence_data,
    };
    try std.testing.expect(!Hotfix.isDowngradeRelativeTo(candidate, profile.cdn));
    candidate.game_res.res_revision = "21000000";
    try std.testing.expect(Hotfix.isDowngradeRelativeTo(candidate, profile.cdn));
    candidate.game_res.res_revision = "21499999";
    try std.testing.expect(!Hotfix.isDowngradeRelativeTo(candidate, profile.cdn));
    candidate.design_data.data_revision = "21000000";
    try std.testing.expect(Hotfix.isDowngradeRelativeTo(candidate, profile.cdn));
    candidate.design_data.data_revision = "non_numeric_tag";
    try std.testing.expect(!Hotfix.isDowngradeRelativeTo(candidate, profile.cdn));

    const stale_json =
        "{\n" ++
        "  \"client_version\": \"" ++ profile.version ++ "\",\n" ++
        "  \"design_data\": {\"base_url\":\"https://autopatchcn.juequling.com/design_data/beta_live/output_21000000_1111111111/client/\",\"data_revision\":\"21000000\",\"md5_files\":\"[{\\\"fileName\\\":\\\"data_version\\\",\\\"fileSize\\\":1,\\\"fileMD5\\\":\\\"1\\\"}]\"},\n" ++
        "  \"game_res\": {\"audio_revision\":\"" ++ profile.cdn.game_res.audio_revision ++ "\",\"base_url\":\"https://autopatchcn.juequling.com/game_res/beta_live/output_21000000_1111111111/client/\",\"branch\":\"beta_live\",\"md5_files\":\"[{\\\"fileName\\\":\\\"res_version\\\",\\\"fileSize\\\":1,\\\"fileMD5\\\":\\\"2\\\"}]\",\"res_revision\":\"21000000\"},\n" ++
        "  \"silence_data\": {\"base_url\":\"https://autopatchcn.juequling.com/design_data/beta_live/output_21000000_1111111111/client_silence/\",\"md5_files\":\"[{\\\"fileName\\\":\\\"silence_version\\\",\\\"fileSize\\\":1,\\\"fileMD5\\\":\\\"3\\\"}]\",\"silence_revision\":\"21000000\"}\n" ++
        "}\n";

    const addr: std.Io.net.IpAddress = .{ .ip4 = std.Io.net.Ip4Address.loopback(0) };
    // Built-in mirror list (require_official_hosts = true) skips stale revision and falls back to newer mirror.
    {
        var stale_stub: StubServer = .{
            .server = try addr.listen(io, .{ .reuse_address = true }),
            .status_line = "200 OK",
            .body = stale_json,
        };
        defer stale_stub.server.deinit(io);
        var fresh_stub: StubServer = .{
            .server = try addr.listen(io, .{ .reuse_address = true }),
            .status_line = "200 OK",
            .body = sample_upstream_zon,
        };
        defer fresh_stub.server.deinit(io);

        var t1 = try io.concurrent(StubServer.serveOne, .{&stale_stub});
        defer t1.await(io);
        var t2 = try io.concurrent(StubServer.serveOne, .{&fresh_stub});
        defer t2.await(io);

        var b1: [96]u8 = undefined;
        var b2: [96]u8 = undefined;
        const stale_url = try std.fmt.bufPrint(&b1, "http://127.0.0.1:{d}/stale", .{stale_stub.server.socket.address.getPort()});
        const fresh_url = try std.fmt.bufPrint(&b2, "http://127.0.0.1:{d}/fresh", .{fresh_stub.server.socket.address.getPort()});

        var res = Hotfix.checkUrlList(allocator, io, &.{ stale_url, fresh_url }, true, Hotfix.mirror_timeouts, null);
        defer res.deinit();
        try std.testing.expect(res.manifest != null);
        try std.testing.expectEqualStrings(fresh_url, res.source_url.?);
        try std.testing.expectEqualStrings("21488888", res.manifest.?.data.game_res.res_revision);
    }

    // If all built-in mirrors are stale, surfaces error.StaleHotfixRevision.
    {
        var stale_only: StubServer = .{
            .server = try addr.listen(io, .{ .reuse_address = true }),
            .status_line = "200 OK",
            .body = stale_json,
        };
        defer stale_only.server.deinit(io);
        var t = try io.concurrent(StubServer.serveOne, .{&stale_only});
        defer t.await(io);

        var b: [96]u8 = undefined;
        const u = try std.fmt.bufPrint(&b, "http://127.0.0.1:{d}/stale-only", .{stale_only.server.socket.address.getPort()});
        var res = Hotfix.checkUrlList(allocator, io, &.{u}, true, Hotfix.mirror_timeouts, null);
        defer res.deinit();
        try std.testing.expect(res.manifest == null);
        try std.testing.expectEqual(@as(?anyerror, error.StaleHotfixRevision), res.manifest_err);
    }

    // Custom URL (require_official_hosts = false) is still allowed to fetch older revisions for manual inspection.
    {
        var custom_stub: StubServer = .{
            .server = try addr.listen(io, .{ .reuse_address = true }),
            .status_line = "200 OK",
            .body = stale_json,
        };
        defer custom_stub.server.deinit(io);
        var t = try io.concurrent(StubServer.serveOne, .{&custom_stub});
        defer t.await(io);

        var b: [96]u8 = undefined;
        const u = try std.fmt.bufPrint(&b, "http://127.0.0.1:{d}/custom", .{custom_stub.server.socket.address.getPort()});
        var res = Hotfix.checkUrlList(allocator, io, &.{u}, false, Hotfix.mirror_timeouts, null);
        defer res.deinit();
        try std.testing.expect(res.manifest != null);
        try std.testing.expectEqualStrings("21000000", res.manifest.?.data.game_res.res_revision);
    }

    // detectDowngrade covers audio_revision, audio_overlay, and strict_numeric rejection.
    {
        var d: Hotfix.Data = .{
            .client_version = profile.version,
            .design_data = profile.cdn.design_data,
            .game_res = profile.cdn.game_res,
            .silence_data = profile.cdn.silence_data,
            .audio_overlay = profile.audio_overlay_default,
        };
        try std.testing.expect(Hotfix.detectDowngrade(d, .builtin, true) == null);

        d.game_res.audio_revision = "21000000";
        const audio_dg = Hotfix.detectDowngrade(d, .builtin, true).?;
        try std.testing.expectEqual(Hotfix.DowngradeField.audio_revision, audio_dg.field);
        d.game_res.audio_revision = profile.cdn.game_res.audio_revision;

        d.audio_overlay = profile.audio_overlay_legacy_3_3;
        const ov_dg = Hotfix.detectDowngrade(d, .builtin, true).?;
        try std.testing.expectEqual(Hotfix.DowngradeField.audio_overlay, ov_dg.field);
        d.audio_overlay = profile.audio_overlay_default;

        d.design_data.data_revision = "non_numeric_tag";
        try std.testing.expect(Hotfix.detectDowngrade(d, .builtin, false) == null);
        const non_num = Hotfix.detectDowngrade(d, .builtin, true).?;
        try std.testing.expectEqual(Hotfix.DowngradeField.data_revision, non_num.field);
    }

    // Caller baseline (21488888 > built-in) causes lagging mirror (21480000) and non-numeric mirror
    // to be skipped in favor of a fresher mirror (21490000).
    {
        const lagging_json =
            "{\n" ++
            "  \"client_version\": \"" ++ profile.version ++ "\",\n" ++
            "  \"design_data\": {\"base_url\":\"https://autopatchcn.juequling.com/design_data/beta_live/output_21480000_1111111111/client/\",\"data_revision\":\"21480000\",\"md5_files\":\"[{\\\"fileName\\\":\\\"data_version\\\",\\\"fileSize\\\":1,\\\"fileMD5\\\":\\\"1\\\"}]\"},\n" ++
            "  \"game_res\": {\"audio_revision\":\"" ++ profile.cdn.game_res.audio_revision ++ "\",\"base_url\":\"https://autopatchcn.juequling.com/game_res/beta_live/output_21480000_1111111111/client/\",\"branch\":\"beta_live\",\"md5_files\":\"[{\\\"fileName\\\":\\\"res_version\\\",\\\"fileSize\\\":1,\\\"fileMD5\\\":\\\"2\\\"}]\",\"res_revision\":\"21480000\"},\n" ++
            "  \"silence_data\": {\"base_url\":\"https://autopatchcn.juequling.com/design_data/beta_live/output_21480000_1111111111/client_silence/\",\"md5_files\":\"[{\\\"fileName\\\":\\\"silence_version\\\",\\\"fileSize\\\":1,\\\"fileMD5\\\":\\\"3\\\"}]\",\"silence_revision\":\"21480000\"}\n" ++
            "}\n";
        const non_numeric_json =
            "{\n" ++
            "  \"client_version\": \"" ++ profile.version ++ "\",\n" ++
            "  \"design_data\": {\"base_url\":\"https://autopatchcn.juequling.com/design_data/beta_live/output_21490000_1111111111/client/\",\"data_revision\":\"badrev\",\"md5_files\":\"[{\\\"fileName\\\":\\\"data_version\\\",\\\"fileSize\\\":1,\\\"fileMD5\\\":\\\"1\\\"}]\"},\n" ++
            "  \"game_res\": {\"audio_revision\":\"" ++ profile.cdn.game_res.audio_revision ++ "\",\"base_url\":\"https://autopatchcn.juequling.com/game_res/beta_live/output_21490000_1111111111/client/\",\"branch\":\"beta_live\",\"md5_files\":\"[{\\\"fileName\\\":\\\"res_version\\\",\\\"fileSize\\\":1,\\\"fileMD5\\\":\\\"2\\\"}]\",\"res_revision\":\"21490000\"},\n" ++
            "  \"silence_data\": {\"base_url\":\"https://autopatchcn.juequling.com/design_data/beta_live/output_21490000_1111111111/client_silence/\",\"md5_files\":\"[{\\\"fileName\\\":\\\"silence_version\\\",\\\"fileSize\\\":1,\\\"fileMD5\\\":\\\"3\\\"}]\",\"silence_revision\":\"21490000\"}\n" ++
            "}\n";
        var lag_stub: StubServer = .{
            .server = try addr.listen(io, .{ .reuse_address = true }),
            .status_line = "200 OK",
            .body = lagging_json,
        };
        defer lag_stub.server.deinit(io);
        var bad_stub: StubServer = .{
            .server = try addr.listen(io, .{ .reuse_address = true }),
            .status_line = "200 OK",
            .body = non_numeric_json,
        };
        defer bad_stub.server.deinit(io);
        const newest_json =
            "{\n" ++
            "  \"client_version\": \"" ++ profile.version ++ "\",\n" ++
            "  \"cdn_conf_ext\": {\n" ++
            "    \"design_data\": {\"base_url\":\"https://autopatchcn.juequling.com/design_data/beta_live/output_21490000_aabbccddee/client/\",\"data_revision\":\"21490000\",\"md5_files\":\"[{\\\"fileName\\\":\\\"data_version\\\",\\\"fileSize\\\":6923,\\\"fileMD5\\\":\\\"55555\\\"}]\"},\n" ++
            "    \"game_res\": {\"audio_revision\":\"" ++ profile.cdn.game_res.audio_revision ++ "\",\"base_url\":\"https://autopatchcn.juequling.com/game_res/beta_live/output_21490000_aabbccddee/client/\",\"branch\":\"beta_live\",\"md5_files\":\"[{\\\"fileName\\\":\\\"res_version\\\",\\\"fileSize\\\":3280001,\\\"fileMD5\\\":\\\"66666\\\"}]\",\"res_revision\":\"21490000\"},\n" ++
            "    \"silence_data\": {\"base_url\":\"https://autopatchcn.juequling.com/design_data/beta_live/output_21490000_aabbccddee/client_silence/\",\"md5_files\":\"[{\\\"fileName\\\":\\\"silence_version\\\",\\\"fileSize\\\":661,\\\"fileMD5\\\":\\\"77777\\\"}]\",\"silence_revision\":\"21490000\"}\n" ++
            "  }\n" ++
            "}\n";
        var newest_stub: StubServer = .{
            .server = try addr.listen(io, .{ .reuse_address = true }),
            .status_line = "200 OK",
            .body = newest_json,
        };
        defer newest_stub.server.deinit(io);

        var t1 = try io.concurrent(StubServer.serveOne, .{&lag_stub});
        defer t1.await(io);
        var t2 = try io.concurrent(StubServer.serveOne, .{&bad_stub});
        defer t2.await(io);
        var t3 = try io.concurrent(StubServer.serveOne, .{&newest_stub});
        defer t3.await(io);

        var b1: [96]u8 = undefined;
        var b2: [96]u8 = undefined;
        var b3: [96]u8 = undefined;
        const lag_url = try std.fmt.bufPrint(&b1, "http://127.0.0.1:{d}/lag", .{lag_stub.server.socket.address.getPort()});
        const bad_url = try std.fmt.bufPrint(&b2, "http://127.0.0.1:{d}/bad", .{bad_stub.server.socket.address.getPort()});
        const new_url = try std.fmt.bufPrint(&b3, "http://127.0.0.1:{d}/new", .{newest_stub.server.socket.address.getPort()});

        const caller_baseline: Hotfix.RevisionBaseline = .{
            .res_revision = 21488888,
            .data_revision = 21488888,
            .silence_revision = 21488888,
            .audio_revision = std.fmt.parseInt(u64, profile.cdn.game_res.audio_revision, 10) catch unreachable,
            .overlay_base_revision = null,
            .overlay_last_revision = null,
        };
        var res = Hotfix.checkUrlList(allocator, io, &.{ lag_url, bad_url, new_url }, true, Hotfix.mirror_timeouts, caller_baseline);
        defer res.deinit();
        try std.testing.expect(res.manifest != null);
        try std.testing.expectEqualStrings(new_url, res.source_url.?);
        try std.testing.expectEqualStrings("21490000", res.manifest.?.data.game_res.res_revision);
    }
}

test "resolveAudioOverlay never silently downgrades keep_current and cache mismatch guard flags destructive switches" {
    const custom_3_5: profile.AudioOverlayProfile = .{
        .upstream_url_overlay = "https://autopatchos.zenlesszonezero.com/game_res/3.5_live",
        .base_revision_overlayed = "output_21100000_aaaaaaaaaa",
        .last_revision_overlayed = "output_21111111_bbbbbbbbbb",
        .audio_version_size = 115000,
        .audio_version_md5 = "444",
    };
    const native_size = profile.native_audio_version_size;
    var expected_size_buf: [32]u8 = undefined;
    const expected_size_needle = try std.fmt.bufPrint(&expected_size_buf, "\"fileSize\":{d}", .{native_size});
    try std.testing.expect(std.mem.indexOf(u8, profile.cdn.game_res.md5_files, expected_size_needle) != null);

    // keep_current with no hotfix.zon MUST keep built-in 3.4_live, never legacy 3.3_live.
    const keep_default = profile.resolveAudioOverlay(.keep_current, null).?;
    try std.testing.expectEqual(profile.audio_overlay_default.audio_version_size, keep_default.audio_version_size);
    try std.testing.expectEqualStrings("3.4_live", profile.extractOverlayLabel(keep_default.upstream_url_overlay));

    // keep_current honors any pinned overlay (including legacy 3.3_live or future 3.5_live); off returns null.
    try std.testing.expectEqual(@as(u64, 115000), profile.resolveAudioOverlay(.keep_current, custom_3_5).?.audio_version_size);
    try std.testing.expectEqual(profile.audio_overlay_legacy_3_3.audio_version_size, profile.resolveAudioOverlay(.keep_current, profile.audio_overlay_legacy_3_3).?.audio_version_size);
    try std.testing.expect(profile.resolveAudioOverlay(.off, custom_3_5) == null);

    // Destructive cache mismatch detection.
    try std.testing.expectEqual(profile.CachedAudioKind.none, profile.classifyCachedAudioVersionSize(null));
    try std.testing.expectEqual(profile.CachedAudioKind.native_beta, profile.classifyCachedAudioVersionSize(native_size));
    try std.testing.expectEqual(profile.CachedAudioKind.overlay_3_4, profile.classifyCachedAudioVersionSize(110279));
    try std.testing.expectEqual(profile.CachedAudioKind.overlay_3_3, profile.classifyCachedAudioVersionSize(96537));
    try std.testing.expectEqual(profile.CachedAudioKind.other, profile.classifyCachedAudioVersionSize(115000));

    try std.testing.expect(!profile.isAudioCacheDestructiveMismatch(null, 110279));
    try std.testing.expect(!profile.isAudioCacheDestructiveMismatch(native_size, 110279));
    try std.testing.expect(!profile.isAudioCacheDestructiveMismatch(110279, 110279));
    try std.testing.expect(profile.isAudioCacheDestructiveMismatch(110279, 96537));
    try std.testing.expect(profile.isAudioCacheDestructiveMismatch(110279, 0));
    try std.testing.expect(profile.isAudioCacheDestructiveMismatch(110279, 115000));
    try std.testing.expect(!profile.isAudioCacheDestructiveMismatch(96537, 96537));
    try std.testing.expect(profile.isAudioCacheDestructiveMismatch(96537, 110279));
    try std.testing.expect(profile.isAudioCacheDestructiveMismatch(96537, 0));
}

test "cancel controller and wall-clock budget abort hotfix checks promptly" {
    const addr: std.Io.net.IpAddress = .{ .ip4 = std.Io.net.Ip4Address.loopback(0) };

    // 1. Pre-cancelled controller returns error.Cancelled immediately without touching the network.
    {
        var cancel: Hotfix.CancelControl = .{};
        cancel.cancel();
        var res = Hotfix.checkUrlListWithCancel(
            allocator,
            io,
            &.{"http://127.0.0.1:1/unreachable"},
            true,
            Hotfix.mirror_timeouts,
            null,
            &cancel,
        );
        defer res.deinit();
        try std.testing.expect(res.manifest == null);
        try std.testing.expectEqual(@as(?anyerror, error.Cancelled), res.manifest_err);
    }

    // 2. Wall-clock total_budget_ms aborts multi-mirror fallback once budget is exhausted.
    const SlowServer = struct {
        server: std.Io.net.Server,
        hold_ms: u32,
        respond_503: bool = false,
        accepted: std.atomic.Value(bool) = .init(false),

        fn serve(self: *@This()) void {
            var stream = self.server.accept(io) catch return;
            defer stream.close(io);
            self.accepted.store(true, .release);
            io.sleep(.fromMilliseconds(self.hold_ms), .awake) catch {};
            if (self.respond_503) {
                var send_buf: [256]u8 = undefined;
                var writer = stream.writer(io, &send_buf);
                writer.interface.writeAll("HTTP/1.1 503 Service Unavailable\r\nContent-Length: 4\r\nConnection: close\r\n\r\nslow") catch return;
                writer.interface.flush() catch {};
            }
        }
    };

    {
        var slow: SlowServer = .{
            .server = try addr.listen(io, .{ .reuse_address = true }),
            .hold_ms = 150,
            .respond_503 = true,
        };
        defer slow.server.deinit(io);
        var srv_task = try io.concurrent(SlowServer.serve, .{&slow});
        defer srv_task.await(io);

        var url_buf: [96]u8 = undefined;
        const url = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/slow", .{slow.server.socket.address.getPort()});
        const tight: Hotfix.HttpTimeouts = .{
            .resolve_ms = 5000,
            .connect_ms = 5000,
            .send_ms = 5000,
            .receive_ms = 5000,
            .total_budget_ms = 80,
        };
        var res = Hotfix.checkUrlListWithCancel(allocator, io, &.{ url, "http://127.0.0.1:1/never-reached" }, false, tight, null, null);
        defer res.deinit();
        try std.testing.expect(res.manifest == null);
        try std.testing.expectEqual(@as(?anyerror, error.HttpTimeout), res.manifest_err);
    }

    // 3. Concurrent CancelControl.cancel() aborts an in-flight WinHTTP request and maps to error.Cancelled.
    {
        var slow: SlowServer = .{
            .server = try addr.listen(io, .{ .reuse_address = true }),
            .hold_ms = 800,
        };
        defer slow.server.deinit(io);
        var srv_task = try io.concurrent(SlowServer.serve, .{&slow});
        defer srv_task.await(io);

        var cancel: Hotfix.CancelControl = .{};
        const Canceller = struct {
            accepted: *std.atomic.Value(bool),
            ctrl: *Hotfix.CancelControl,
            fn run(self: @This()) void {
                var waited: u32 = 0;
                while (!self.accepted.load(.acquire) and waited < 500) : (waited += 10) {
                    io.sleep(.fromMilliseconds(10), .awake) catch {};
                }
                io.sleep(.fromMilliseconds(20), .awake) catch {};
                self.ctrl.cancel();
            }
        };
        var cancel_task = try io.concurrent(Canceller.run, .{Canceller{ .accepted = &slow.accepted, .ctrl = &cancel }});
        defer cancel_task.await(io);

        var url_buf: [96]u8 = undefined;
        const url = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/cancel", .{slow.server.socket.address.getPort()});
        var res = Hotfix.checkUrlListWithCancel(allocator, io, &.{url}, false, Hotfix.mirror_timeouts, null, &cancel);
        defer res.deinit();
        try std.testing.expect(res.manifest == null);
        try std.testing.expectEqual(@as(?anyerror, error.Cancelled), res.manifest_err);
    }

    // 4. effectivePhaseTimeout bounds cancellable phases and remaining budgets; repeated cancel/reset is race-free.
    try std.testing.expectEqual(@as(i32, 10_000), Hotfix.effectivePhaseTimeout(10_000, null, false));
    try std.testing.expectEqual(Hotfix.cancel_phase_timeout_ms, Hotfix.effectivePhaseTimeout(10_000, null, true));
    try std.testing.expectEqual(@as(i32, 600), Hotfix.effectivePhaseTimeout(10_000, 600, true));
    try std.testing.expectEqual(@as(i32, 1), Hotfix.effectivePhaseTimeout(10_000, 0, true));

    // 5. Hung socket with cancellable bounded receive timeout unblocks without cross-thread handle close.
    {
        const HungServer = struct {
            server: std.Io.net.Server,
            accepted: std.atomic.Value(bool) = .init(false),
            release: std.atomic.Value(bool) = .init(false),

            fn serve(self: *@This()) void {
                var stream = self.server.accept(io) catch return;
                defer stream.close(io);
                self.accepted.store(true, .release);
                var waited: u32 = 0;
                while (!self.release.load(.acquire) and waited < 2000) : (waited += 10) {
                    io.sleep(.fromMilliseconds(10), .awake) catch {};
                }
            }
        };
        var hung: HungServer = .{ .server = try addr.listen(io, .{ .reuse_address = true }) };
        defer hung.server.deinit(io);
        var srv_task = try io.concurrent(HungServer.serve, .{&hung});
        defer {
            hung.release.store(true, .release);
            srv_task.await(io);
        }

        var cancel: Hotfix.CancelControl = .{};
        const Canceller = struct {
            accepted: *std.atomic.Value(bool),
            ctrl: *Hotfix.CancelControl,
            fn run(self: @This()) void {
                var waited: u32 = 0;
                while (!self.accepted.load(.acquire) and waited < 500) : (waited += 10) {
                    io.sleep(.fromMilliseconds(10), .awake) catch {};
                }
                self.ctrl.cancel();
                self.ctrl.cancel(); // repeated cancel stays idempotent
            }
        };
        var cancel_task = try io.concurrent(Canceller.run, .{Canceller{ .accepted = &hung.accepted, .ctrl = &cancel }});
        defer cancel_task.await(io);

        var url_buf: [96]u8 = undefined;
        const url = try std.fmt.bufPrint(&url_buf, "http://127.0.0.1:{d}/hung", .{hung.server.socket.address.getPort()});
        const bounded: Hotfix.HttpTimeouts = .{
            .resolve_ms = 500,
            .connect_ms = 500,
            .send_ms = 500,
            .receive_ms = 120,
            .total_budget_ms = 2000,
        };
        var res = Hotfix.checkUrlListWithCancel(allocator, io, &.{ url, "http://127.0.0.1:1/never-reached" }, false, bounded, null, &cancel);
        defer res.deinit();
        try std.testing.expect(res.manifest == null);
        try std.testing.expectEqual(@as(?anyerror, error.Cancelled), res.manifest_err);
        cancel.reset();
        try std.testing.expect(!cancel.isCancelled());
    }
}

test "mirror fallback handles version mismatch, inferred versions, URL output bounds, and real packaging/hotfix.zon" {
    // 1. Real packaging/hotfix.zon (silence_revision 21429722 < output_21437789, audio_revision 21388662 < output_21437789)
    // MUST pass strict detectDowngrade against both builtin and its own baseline.
    var pkg_doc = try Hotfix.loadFile(allocator, io, "packaging/hotfix.zon");
    defer pkg_doc.deinit();
    try std.testing.expect(Hotfix.detectDowngrade(pkg_doc.data, .builtin, true) == null);
    const pkg_baseline = Hotfix.RevisionBaseline.fromCdn(pkg_doc.data.cdn(), pkg_doc.data.audio_overlay);
    try std.testing.expect(Hotfix.detectDowngrade(pkg_doc.data, pkg_baseline, true) == null);

    // 2. Output segment validation requires digits after output_.
    try std.testing.expect(profile.isValidOutputSegment("output_21437789_1710f3dc29"));
    try std.testing.expect(!profile.isValidOutputSegment("output_abc_1710f3dc29"));
    try std.testing.expect(!profile.isValidOutputSegment("output_123abc"));

    // 3. Inflated text revision above URL output_<digits> or rolled-back URL below baseline is rejected in strict mode.
    {
        var inflated = pkg_doc.data;
        inflated.game_res.res_revision = "21499999";
        try std.testing.expectEqual(Hotfix.DowngradeField.res_revision, Hotfix.detectDowngrade(inflated, .builtin, true).?.field);

        var inflated_audio = pkg_doc.data;
        inflated_audio.game_res.audio_revision = "21499999";
        try std.testing.expectEqual(Hotfix.DowngradeField.audio_revision, Hotfix.detectDowngrade(inflated_audio, .builtin, true).?.field);

        var rolled_back_url = pkg_doc.data;
        rolled_back_url.silence_data.base_url = "https://autopatchcn.juequling.com/design_data/beta_live/output_21079778_5231708784/client_silence/";
        try std.testing.expectEqual(Hotfix.DowngradeField.silence_revision, Hotfix.detectDowngrade(rolled_back_url, pkg_baseline, true).?.field);
    }

    const old_version_json =
        \\{
        \\  "client_version": "CNBetaWin3.5.0",
        \\  "design_data": {"base_url":"https://autopatchcn.juequling.com/design_data/beta_live/output_21490000_1111111111/client/","data_revision":"21490000","md5_files":"[{\"fileName\":\"data_version\",\"fileSize\":1,\"fileMD5\":\"1\"}]"},
        \\  "game_res": {"audio_revision":"21388662","base_url":"https://autopatchcn.juequling.com/game_res/beta_live/output_21490000_1111111111/client/","branch":"beta_live","md5_files":"[{\"fileName\":\"res_version\",\"fileSize\":1,\"fileMD5\":\"2\"}]","res_revision":"21490000"},
        \\  "silence_data": {"base_url":"https://autopatchcn.juequling.com/design_data/beta_live/output_21490000_1111111111/client_silence/","md5_files":"[{\"fileName\":\"silence_version\",\"fileSize\":1,\"fileMD5\":\"3\"}]","silence_revision":"21490000"}
        \\}
    ;

    const addr: std.Io.net.IpAddress = .{ .ip4 = std.Io.net.Ip4Address.loopback(0) };

    // 4. First mirror version mismatch + second mirror version_inferred -> falls back to third matching mirror without leaking stashed doc.
    {
        var mismatch_stub: StubServer = .{
            .server = try addr.listen(io, .{ .reuse_address = true }),
            .status_line = "200 OK",
            .body = old_version_json,
        };
        defer mismatch_stub.server.deinit(io);
        var inferred_stub: StubServer = .{
            .server = try addr.listen(io, .{ .reuse_address = true }),
            .status_line = "200 OK",
            .body = sample_gateway_json,
        };
        defer inferred_stub.server.deinit(io);
        var match_stub: StubServer = .{
            .server = try addr.listen(io, .{ .reuse_address = true }),
            .status_line = "200 OK",
            .body = sample_upstream_zon,
        };
        defer match_stub.server.deinit(io);

        var t1 = try io.concurrent(StubServer.serveOne, .{&mismatch_stub});
        defer t1.await(io);
        var t2 = try io.concurrent(StubServer.serveOne, .{&inferred_stub});
        defer t2.await(io);
        var t3 = try io.concurrent(StubServer.serveOne, .{&match_stub});
        defer t3.await(io);

        var b1: [96]u8 = undefined;
        var b2: [96]u8 = undefined;
        var b3: [96]u8 = undefined;
        const url1 = try std.fmt.bufPrint(&b1, "http://127.0.0.1:{d}/old", .{mismatch_stub.server.socket.address.getPort()});
        const url2 = try std.fmt.bufPrint(&b2, "http://127.0.0.1:{d}/inferred", .{inferred_stub.server.socket.address.getPort()});
        const url3 = try std.fmt.bufPrint(&b3, "http://127.0.0.1:{d}/match", .{match_stub.server.socket.address.getPort()});

        var res = Hotfix.checkUrlList(allocator, io, &.{ url1, url2, url3 }, true, Hotfix.mirror_timeouts, null);
        defer res.deinit();
        try std.testing.expect(res.manifest != null);
        try std.testing.expectEqualStrings(url3, res.source_url.?);
        try std.testing.expectEqualStrings("21488888", res.manifest.?.data.game_res.res_revision);
    }

    // 5. When all mirrors mismatch, returns the first stashed mismatched document AND its source_url.
    {
        var m1: StubServer = .{
            .server = try addr.listen(io, .{ .reuse_address = true }),
            .status_line = "200 OK",
            .body = old_version_json,
        };
        defer m1.server.deinit(io);
        var m2: StubServer = .{
            .server = try addr.listen(io, .{ .reuse_address = true }),
            .status_line = "503 Service Unavailable",
            .body = "down",
        };
        defer m2.server.deinit(io);

        var t1 = try io.concurrent(StubServer.serveOne, .{&m1});
        defer t1.await(io);
        var t2 = try io.concurrent(StubServer.serveOne, .{&m2});
        defer t2.await(io);

        var b1: [96]u8 = undefined;
        var b2: [96]u8 = undefined;
        const url1 = try std.fmt.bufPrint(&b1, "http://127.0.0.1:{d}/old-only", .{m1.server.socket.address.getPort()});
        const url2 = try std.fmt.bufPrint(&b2, "http://127.0.0.1:{d}/down", .{m2.server.socket.address.getPort()});

        var res = Hotfix.checkUrlList(allocator, io, &.{ url1, url2 }, true, Hotfix.mirror_timeouts, null);
        defer res.deinit();
        try std.testing.expect(res.manifest != null);
        try std.testing.expectEqualStrings("CNBetaWin3.5.0", res.manifest.?.data.client_version);
        try std.testing.expectEqualStrings(url1, res.source_url.?);
    }
}

test "assets metadata data_revision aligns with built-in profile and packaging/hotfix.zon" {
    try std.testing.expectEqual(
        Hotfix.AssetRevisionStatus.aligned,
        Hotfix.checkAssetRevision("CNBetaWin3.5.3", "21437789", "CNBetaWin3.5.3", "21437789"),
    );
    try std.testing.expectEqual(
        Hotfix.AssetRevisionStatus.client_version_mismatch,
        Hotfix.checkAssetRevision("CNBetaWin3.5.3", "21437789", "CNBetaWin3.5.1", "21079778"),
    );
    try std.testing.expectEqual(
        Hotfix.AssetRevisionStatus.data_revision_mismatch,
        Hotfix.checkAssetRevision("CNBetaWin3.5.3", "21388662", "CNBetaWin3.5.3", "21437789"),
    );

    var dir = try std.Io.Dir.cwd().openDir(io, "assets/phlegon", .{});
    defer dir.close(io);
    var assets = try game.Assets.loadForSaveValidation(allocator, io, dir);
    defer assets.deinit();
    try std.testing.expect(assets.metadata.isValid());

    var pkg_doc = try Hotfix.loadFile(allocator, io, "packaging/hotfix.zon");
    defer pkg_doc.deinit();
    try std.testing.expectEqual(
        Hotfix.AssetRevisionStatus.aligned,
        Hotfix.checkAssetRevision(
            assets.metadata.client_version,
            assets.metadata.data_revision,
            pkg_doc.data.client_version,
            pkg_doc.data.design_data.data_revision,
        ),
    );

    if (std.mem.eql(u8, profile.version, assets.metadata.client_version)) {
        try std.testing.expectEqual(
            Hotfix.AssetRevisionStatus.aligned,
            Hotfix.checkAssetRevision(
                assets.metadata.client_version,
                assets.metadata.data_revision,
                profile.version,
                profile.cdn.design_data.data_revision,
            ),
        );
    } else {
        try std.testing.expectEqual(
            Hotfix.AssetRevisionStatus.client_version_mismatch,
            Hotfix.checkAssetRevision(
                assets.metadata.client_version,
                assets.metadata.data_revision,
                profile.version,
                profile.cdn.design_data.data_revision,
            ),
        );
    }
}

test "loadFile accepts exact max_source_bytes and rejects max_source_bytes + 1" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", allocator);
    defer allocator.free(root);

    const base = try std.Io.Dir.cwd().readFileAlloc(io, "packaging/hotfix.zon", allocator, .limited(Hotfix.max_source_bytes));
    defer allocator.free(base);

    const exact = try allocator.alloc(u8, Hotfix.max_source_bytes);
    defer allocator.free(exact);
    @memcpy(exact[0..base.len], base);
    @memset(exact[base.len..], ' ');
    try tmp.dir.writeFile(io, .{ .sub_path = "exact.zon", .data = exact });
    const exact_path = try std.fs.path.join(allocator, &.{ root, "exact.zon" });
    defer allocator.free(exact_path);

    var doc = try Hotfix.loadFile(allocator, io, exact_path);
    defer doc.deinit();
    try std.testing.expect(doc.data.versionMatches());

    const over = try allocator.alloc(u8, Hotfix.max_source_bytes + 1);
    defer allocator.free(over);
    @memcpy(over[0..base.len], base);
    @memset(over[base.len..], ' ');
    try tmp.dir.writeFile(io, .{ .sub_path = "over.zon", .data = over });
    const over_path = try std.fs.path.join(allocator, &.{ root, "over.zon" });
    defer allocator.free(over_path);

    try std.testing.expectError(error.StreamTooLong, Hotfix.loadFile(allocator, io, over_path));
}
