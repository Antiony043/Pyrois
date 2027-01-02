// SPDX-License-Identifier: AGPL-3.0-only
// Wire contracts adapted from Remielle 749186529dacfdc543cec6af3485802cf9229852:
// sdksv/src/routes/{account,combo,mdk}.zig, dpsv/src/{Data,routes}.zig.
// License: ../../vendor/remielle/LICENSE.
// Copyright (c) 2026 ReversedRooms. Modified 2026-11 by Antiony043 (Pyrois).
// Pyrois changes: typed JSON, single-owner account operations, runtime key input,
// verified combo credentials, fixed local profile and explicit unsupported routes.
const std = @import("std");
const crypto = @import("protocol").crypto;
const profile = @import("profile.zig");
const Allocator = std.mem.Allocator;

/// A borrowed view, never freed itself. sdkSuccess uses the request arena;
/// constants have static lifetime; Dispatch.handle borrows from Dispatch.
pub const Response = struct {
    status: u16 = 200,
    content_type: []const u8 = "application/json",
    body: []const u8,
    location: ?[]const u8 = null,
};

pub const bad_request: Response = .{ .status = 400, .body = "{\"error\":\"Bad Request\"}" };
pub const not_found: Response = .{ .status = 404, .body = "{\"error\":\"Not Found\"}" };
pub const method_not_allowed: Response = .{ .status = 405, .body = "{\"error\":\"Method Not Allowed\"}" };
const unsupported_version: Response = .{ .body = "{\"retcode\":72,\"msg\":\"Your game version is not supported.\\nSupported version: " ++ profile.version ++ "\"}" };

pub const Credentials = struct { account_id: u32, token: []const u8 };
pub const SdkRequest = union(enum) {
    login: struct { account: []const u8, password: []const u8 },
    verify: Credentials,
    combo: Credentials,
    config,
};

/// Parsed strings live in the request arena. The service owner must finish the
/// operation before freeing it, or explicitly copy data into its account model.
pub fn parseSdk(arena: Allocator, target: []const u8, body: []const u8, keys: *const crypto.Keys) !SdkRequest {
    var path = target[0 .. std.mem.findScalar(u8, target, '?') orelse target.len];
    for ([_][]const u8{ "/nap_cn/", "/nap_global/" }) |prefix| {
        if (std.mem.startsWith(u8, path, prefix)) {
            path = path[prefix.len - 1 ..];
            break;
        }
    }
    if (std.mem.eql(u8, path, "/mdk/shield/api/loadConfig")) return .config;
    if (std.mem.eql(u8, path, "/account/ma-passport/api/appLoginByPassword")) {
        const param = try parseJson(struct { account: []const u8, password: []const u8 }, arena, body);
        return .{ .login = .{
            .account = try decryptCredential(arena, &keys.server, param.account),
            .password = try decryptCredential(arena, &keys.server, param.password),
        } };
    }
    if (std.mem.eql(u8, path, "/account/ma-passport/token/verifySToken")) {
        const param = try parseJson(struct { mid: []const u8, stoken: []const u8 }, arena, body);
        return .{ .verify = .{ .account_id = try parseId(param.mid), .token = param.stoken } };
    }
    if (std.mem.eql(u8, path, "/combo/granter/login/v2/login")) {
        const outer = try parseJson(struct { data: []const u8 }, arena, body);
        const param = try parseJson(struct { uid: []const u8, token: []const u8 }, arena, outer.data);
        return .{ .combo = .{ .account_id = try parseId(param.uid), .token = param.token } };
    }
    return error.NotFound;
}

fn parseJson(comptime T: type, arena: Allocator, body: []const u8) !T {
    return std.json.parseFromSliceLeaky(T, arena, body, .{ .ignore_unknown_fields = true, .allocate = .alloc_always }) catch |err| switch (err) {
        error.OutOfMemory => error.OutOfMemory,
        else => error.BadRequest,
    };
}

fn parseId(text: []const u8) error{BadRequest}!u32 {
    if (text.len == 0) return error.BadRequest;
    for (text) |c| if (!std.ascii.isDigit(c)) return error.BadRequest;
    const id = std.fmt.parseInt(u32, text, 10) catch return error.BadRequest;
    return if (id == 0) error.BadRequest else id;
}

fn decryptCredential(arena: Allocator, key: *const crypto.PrivateKey, encoded: []const u8) ![]const u8 {
    const decoder = std.base64.standard.Decoder;
    const size = decoder.calcSizeForSlice(encoded) catch return error.BadRequest;
    if (size != crypto.block_size) return error.UnsupportedClientPatch;
    var ciphertext: [crypto.block_size]u8 = undefined;
    decoder.decode(&ciphertext, encoded) catch return error.BadRequest;
    var plaintext: [crypto.block_size]u8 = undefined;
    defer std.crypto.secureZero(u8, &plaintext);
    const decrypted = key.decrypt(&ciphertext, &plaintext) catch return error.UnsupportedClientPatch;
    return arena.dupe(u8, decrypted);
}

pub const AccountView = struct { id: u32, name: []const u8, token: []const u8 };
pub const SuccessKind = enum { account, combo };

/// Call only after the shared account owner has authenticated the credentials.
/// On first login this also requires successful account creation/persistence.
pub fn sdkSuccess(arena: Allocator, kind: SuccessKind, account: AccountView) !Response {
    var id_buffer: [10]u8 = undefined;
    const id = try std.fmt.bufPrint(&id_buffer, "{d}", .{account.id});
    return .{ .body = switch (kind) {
        .combo => try std.json.Stringify.valueAlloc(arena, .{
            .retcode = 0,
            .message = "OK",
            .data = .{
                .account_type = 1,
                .combo_id = id,
                .combo_token = account.token,
                .data = "{\"guest\":false}",
                .heartbeat = false,
                .open_id = id,
            },
        }, .{}),
        .account => try std.json.Stringify.valueAlloc(arena, .{
            .retcode = 0,
            .message = "OK",
            .data = .{
                .token = .{ .token_type = 1, .token = account.token },
                .user_info = .{
                    .aid = id,
                    .mid = id,
                    .account_name = "",
                    .email = try arena.print("{s}@pyrois.local", .{account.name}),
                    .is_email_verify = 0,
                    .area_code = "**",
                    .mobile = "",
                    .safe_area_code = "",
                    .safe_mobile = "",
                    .realname = "",
                    .identity_code = "",
                    .rebind_area_code = "",
                    .rebind_mobile = "",
                    .rebind_mobile_time = "0",
                    .links = @as([]const struct {}, &.{}),
                    .country = "CN",
                    .password_time = "0",
                    .is_adult = 1,
                    .unmasked_email = "",
                    .unmasked_email_type = 0,
                },
                .ext_user_info = .{ .guardian_email = "", .birth = "0" },
                .reactivate_action_ticket = "",
                .bind_email_action_ticket = "",
            },
        }, .{}),
    } };
}

pub const Failure = enum { wrong_password, invalid_token, incompatible_patch, name_too_long };
pub fn sdkFailure(failure: Failure) Response {
    return .{ .body = switch (failure) {
        .wrong_password => "{\"retcode\":-101,\"message\":\"Invalid account or password.\",\"data\":null}",
        .invalid_token => "{\"retcode\":-101,\"message\":\"Session expired. Please sign in again.\",\"data\":null}",
        .incompatible_patch => "{\"retcode\":-101,\"message\":\"Client patch handshake failed.\",\"data\":null}",
        .name_too_long => "{\"retcode\":-101,\"message\":\"Account name is too long.\",\"data\":null}",
    } };
}

pub const sdk_config: Response = .{ .body =
    \\{"retcode":0,"message":"OK","data":{"id":31,"game_key":"nap_cn","client":"PC","identity":"I_IDENTITY","guest":false,"ignore_versions":"","scene":"S_NORMAL","name":"Nap","disable_regist":false,"enable_email_captcha":false,"thirdparty":[],"disable_mmt":false,"server_guest":false,"thirdparty_ignore":{},"enable_ps_bind_account":false,"thirdparty_login_configs":{},"initialize_firebase":false,"bbs_auth_login":false,"bbs_auth_login_ignore":[],"fetch_instance_id":false,"enable_flash_login":false,"enable_logo_18":false,"logo_height":"0","logo_width":"0","enable_cx_bind_account":false,"firebase_blacklist_devices_switch":false,"firebase_blacklist_devices_version":0,"hoyolab_auth_login":false,"hoyolab_auth_login_ignore":[],"hoyoplay_auth_login":true,"enable_douyin_flash_login":false,"enable_age_gate":false,"enable_age_gate_ignore":[]}}
};

/// Owns immutable prebuilt responses and resolved audio-overlay routing, not account or session state.
/// init requires the paired runtime keys and client secret; neither input is retained here.
pub const Dispatch = struct {
    arena: std.heap.ArenaAllocator,
    gateway_body: []const u8,
    overlay: ?ResolvedOverlay = null,

    const ResolvedOverlay = struct {
        upstream_url_prefix_original: []const u8,
        upstream_url_overlay: []const u8,
        directory_overlayed: []const u8,
        version_url: []const u8,
        audio_revision: []const u8,
        base_revision_original: []const u8,
        base_revision_overlayed: []const u8,
        current_res_output: []const u8,
        last_revision_original: ?[]const u8,
        last_revision_overlayed: []const u8,
    };

    pub fn init(
        allocator: Allocator,
        io: std.Io,
        keys: *const crypto.Keys,
        client_secret: []const u8,
        cdn_config: profile.CdnConfig,
        audio_overlay: ?profile.AudioOverlayProfile,
    ) !Dispatch {
        if (client_secret.len == 0) return error.MissingClientSecret;
        try profile.validateCdnConfig(allocator, cdn_config);
        var arena = std.heap.ArenaAllocator.init(allocator);
        errdefer arena.deinit();
        const a = arena.allocator();

        var effective_cdn = cdn_config;
        var resolved_overlay: ?ResolvedOverlay = null;
        var temp_base_url: ?[]u8 = null;
        defer if (temp_base_url) |s| allocator.free(s);
        var temp_md5_files: ?[]u8 = null;
        defer if (temp_md5_files) |s| allocator.free(s);
        if (audio_overlay) |ov| {
            try profile.validateAudioOverlay(ov);
            const current_res_output = profile.extractOutputRevision(cdn_config.game_res.base_url) orelse return error.InvalidHotfixMetadata;
            temp_base_url = try profile.buildOverlayGameResBaseUrl(allocator, cdn_config.game_res.base_url);
            temp_md5_files = try profile.rewriteAudioVersionMd5Files(
                allocator,
                cdn_config.game_res.md5_files,
                ov.audio_version_size,
                ov.audio_version_md5,
            );
            effective_cdn.game_res.base_url = temp_base_url.?;
            effective_cdn.game_res.md5_files = temp_md5_files.?;
            resolved_overlay = .{
                .upstream_url_prefix_original = try a.dupe(u8, std.mem.trimEnd(u8, ov.upstream_url_prefix_original, "/")),
                .upstream_url_overlay = try a.dupe(u8, std.mem.trimEnd(u8, ov.upstream_url_overlay, "/")),
                .directory_overlayed = try a.dupe(u8, std.mem.trim(u8, ov.directory_overlayed, "/")),
                .version_url = try profile.buildOverlayVersionUrl(a, ov),
                .audio_revision = try a.dupe(u8, cdn_config.game_res.audio_revision),
                .base_revision_original = try a.dupe(u8, ov.base_revision_original),
                .base_revision_overlayed = try a.dupe(u8, ov.base_revision_overlayed),
                .current_res_output = try a.dupe(u8, current_res_output),
                .last_revision_original = if (ov.last_revision_original) |last_orig| try a.dupe(u8, last_orig) else null,
                .last_revision_overlayed = try a.dupe(u8, ov.last_revision_overlayed),
            };
        }

        const plaintext = try std.json.Stringify.valueAlloc(allocator, .{
            .retcode = 0,
            .title = "Pyrois",
            .region_name = profile.region,
            .client_secret_key = client_secret,
            .gateway = .{ .ip = "127.0.0.1", .port = 20501 },
            .region_ext = .{ .func_switch = .{ .isKcp = 1 } },
            .cdn_conf_ext = effective_cdn,
        }, .{});
        defer allocator.free(plaintext);
        const block_count = std.math.divCeil(usize, plaintext.len, crypto.max_plaintext) catch unreachable;
        const blocks = try allocator.alloc(u8, block_count * crypto.block_size);
        defer allocator.free(blocks);
        for (0..block_count) |index| {
            const start = index * crypto.max_plaintext;
            try keys.client.encrypt(io, plaintext[start..@min(start + crypto.max_plaintext, plaintext.len)], blocks[index * crypto.block_size ..][0..crypto.block_size]);
        }
        var signature: [crypto.block_size]u8 = undefined;
        try keys.server.sign(plaintext, &signature);
        const encoder = std.base64.standard.Encoder;
        const content = try allocator.alloc(u8, encoder.calcSize(blocks.len));
        defer allocator.free(content);
        var sign: [172]u8 = undefined;
        const gateway_body = try std.json.Stringify.valueAlloc(a, .{
            .content = encoder.encode(content, blocks),
            .sign = encoder.encode(&sign, &signature),
        }, .{});
        return .{
            .arena = arena,
            .gateway_body = gateway_body,
            .overlay = resolved_overlay,
        };
    }

    pub fn deinit(self: *Dispatch) void {
        self.arena.deinit();
        self.* = undefined;
    }

    pub fn handle(self: *const Dispatch, arena: Allocator, target: []const u8) Response {
        const split = std.mem.findScalar(u8, target, '?') orelse target.len;
        const path = target[0..split];
        const query = if (split < target.len) target[split + 1 ..] else "";
        if (std.mem.eql(u8, path, "/query_dispatch")) {
            const params = parseQuery(struct { version: []const u8, language: u32, channel_id: u32, sub_channel_id: u32, platform: u32 }, query) catch return bad_request;
            if (!std.mem.eql(u8, params.version, profile.version)) {
                std.log.warn("Dispatch client version unsupported: {s}", .{params.version});
                return unsupported_version;
            }
            return .{ .body =
            \\{"retcode":0,"region_list":[{"retcode":0,"name":"pyrois","title":"Pyrois","dispatch_url":"http://127.0.0.1:12401/query_gateway/pyrois","ping_url":"","biz":"nap_global","area":2,"env":2,"is_recommend":true}]}
            };
        }
        if (std.mem.eql(u8, path, "/query_gateway/" ++ profile.region)) {
            const params = parseQuery(struct { version: []const u8, rsa_ver: u32, language: u32, platform: u32, seed: []const u8, channel_id: u32, sub_channel_id: u32, token: []const u8 }, query) catch return bad_request;
            if (!std.mem.eql(u8, params.version, profile.version)) return unsupported_version;
            return .{ .body = self.gateway_body };
        }
        if (self.overlay) |ov| if (std.mem.startsWith(u8, path, "/game_res/")) {
            if (path.len > 1024 or std.mem.indexOf(u8, path, "..") != null) return bad_request;
            for (path) |ch| if (ch <= 0x20 or ch == 0x7f) return bad_request;
            if (std.mem.endsWith(u8, path, "/audio_version")) {
                return .{
                    .status = 301,
                    .content_type = "text/plain",
                    .body = "",
                    .location = ov.version_url,
                };
            }
            if (std.mem.indexOf(u8, path, "/Audio/")) |audio_slash| {
                const audio_idx = audio_slash + 1;
                const rev_idx = std.mem.indexOf(u8, path[0..audio_idx], "output_") orelse return bad_request;
                const after_rev = path[rev_idx..audio_idx];
                const rev_end = std.mem.findScalar(u8, after_rev, '/') orelse return bad_request;
                const rev = after_rev[0..rev_end];
                if (rev.len <= "output_".len) return bad_request;
                const mapped_rev = if (std.mem.eql(u8, rev, ov.base_revision_original) or matchesAudioRevisionOutput(rev, ov.audio_revision))
                    ov.base_revision_overlayed
                else if (std.mem.eql(u8, rev, ov.current_res_output) or
                    (ov.last_revision_original != null and std.mem.eql(u8, rev, ov.last_revision_original.?)))
                    ov.last_revision_overlayed
                else
                    rev;
                const loc = arena.print("{s}/{s}/{s}/{s}", .{
                    ov.upstream_url_overlay,
                    mapped_rev,
                    ov.directory_overlayed,
                    path[audio_idx..],
                }) catch return .{ .status = 500, .body = "{\"error\":\"Out of memory\"}" };
                return .{
                    .status = 301,
                    .content_type = "text/plain",
                    .body = "",
                    .location = loc,
                };
            }
            const loc = arena.print("{s}{s}", .{ ov.upstream_url_prefix_original, path }) catch
                return .{ .status = 500, .body = "{\"error\":\"Out of memory\"}" };
            return .{
                .status = 301,
                .content_type = "text/plain",
                .body = "",
                .location = loc,
            };
        };
        return not_found;
    }
};

fn matchesAudioRevisionOutput(rev: []const u8, audio_rev: []const u8) bool {
    if (audio_rev.len == 0) return false;
    const rest = std.mem.cutPrefix(u8, rev, "output_") orelse return false;
    const after_rev = std.mem.cutPrefix(u8, rest, audio_rev) orelse return false;
    return std.mem.startsWith(u8, after_rev, "_");
}

fn parseQuery(comptime T: type, query: []const u8) error{BadRequest}!T {
    const Name = std.meta.FieldEnum(T);
    var seen: std.EnumSet(Name) = .empty;
    var result: T = undefined;
    var pairs = std.mem.tokenizeScalar(u8, query, '&');
    while (pairs.next()) |pair| {
        const separator = std.mem.findScalar(u8, pair, '=') orelse {
            std.log.debug("Dispatch query contains a field without '='", .{});
            return error.BadRequest;
        };
        const name = std.meta.stringToEnum(Name, pair[0..separator]) orelse {
            std.log.debug("Dispatch query contains an unknown field", .{});
            return error.BadRequest;
        };
        if (seen.contains(name)) {
            std.log.debug("Dispatch query field repeated: {t}", .{name});
            return error.BadRequest;
        }
        seen.insert(name);
        const value = pair[separator + 1 ..];
        switch (name) {
            inline else => |field| @field(result, @tagName(field)) = switch (@FieldType(T, @tagName(field))) {
                []const u8 => value,
                u32 => std.fmt.parseInt(u32, value, 10) catch {
                    std.log.debug("Dispatch query field is not u32: {s}", .{@tagName(field)});
                    return error.BadRequest;
                },
                else => @compileError("unsupported dispatch query field type: " ++ @typeName(@FieldType(T, @tagName(field)))),
            },
        }
    }
    if (!seen.eql(.full)) {
        std.log.debug("Dispatch query incomplete: {d}/{d} required fields provided", .{ seen.count(), @typeInfo(Name).@"enum".field_names.len });
        return error.BadRequest;
    }
    return result;
}
