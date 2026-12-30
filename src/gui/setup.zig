const std = @import("std");
const core = @import("phaethon");
const gui = @import("native.zig");
const i18n = @import("i18n.zig");
const tr = i18n.tr;
const Launcher = @import("client_launcher.zig");
const Settings = @import("settings.zig");
const Notifications = @import("notifications.zig");
const patch = @import("client_patch");
const client_files = @import("client_files");
const client_process = @import("client_process");
const Io = std.Io;
const Setup = @This();

const Modulus1024 = std.crypto.ff.Modulus(1024);
const client_public = @embedFile("client_public");
const client_public_sha256: [32]u8 = blk: {
    var out: [32]u8 = undefined;
    _ = std.fmt.hexToBytes(&out, "5ba34ba37f6fae972d6db471dd6970bec00227dfdca6d27e00799ec027aeeff5") catch unreachable;
    break :blk out;
};

comptime {
    if (client_public.len != 256) @compileError("expected 256-byte client public key fixture");
}

const bcrypt_rsa_full_private_magic: u32 = 0x33415352;
const RsaKeyBlob = extern struct {
    magic: u32,
    bit_length: u32,
    cb_public_exp: u32,
    cb_modulus: u32,
    cb_prime1: u32,
    cb_prime2: u32,

    comptime {
        std.debug.assert(@sizeOf(RsaKeyBlob) == 24);
        std.debug.assert(std.meta.hasUniqueRepresentation(RsaKeyBlob));
    }
};

extern "bcrypt" fn BCryptOpenAlgorithmProvider(phAlgorithm: *?*anyopaque, pszAlgId: [*:0]const u16, pszImplementation: ?[*:0]const u16, dwFlags: u32) callconv(.winapi) i32;
extern "bcrypt" fn BCryptCloseAlgorithmProvider(hAlgorithm: *anyopaque, dwFlags: u32) callconv(.winapi) i32;
extern "bcrypt" fn BCryptGenerateKeyPair(hAlgorithm: *anyopaque, phKey: *?*anyopaque, dwLength: u32, dwFlags: u32) callconv(.winapi) i32;
extern "bcrypt" fn BCryptFinalizeKeyPair(hKey: *anyopaque, dwFlags: u32) callconv(.winapi) i32;
extern "bcrypt" fn BCryptExportKey(hKey: *anyopaque, hExportKey: ?*anyopaque, pszBlobType: [*:0]const u16, pbOutput: ?[*]u8, cbOutput: u32, pcbResult: *u32, dwFlags: u32) callconv(.winapi) i32;
extern "bcrypt" fn BCryptDestroyKey(hKey: *anyopaque) callconv(.winapi) i32;

pub const ItemState = enum { unchecked, ready, missing, invalid };

pub const ClientStatus = struct {
    configured: bool = false,
    dir_exists: bool = false,
    game_exe: bool = false,
    game_assembly: bool = false,
    eous_exe: bool = false,
    corona_dll: bool = false,
    patch_mismatch: bool = false,
    patch_outdated: bool = false,
    cached_audio_version_size: ?u64 = null,

    pub fn ready(self: ClientStatus) bool {
        return !self.configured or (self.dir_exists and self.game_exe and self.game_assembly and
            self.eous_exe and self.corona_dll and !self.patch_mismatch and !self.patch_outdated);
    }

    pub fn canInstallPatch(self: ClientStatus) bool {
        return self.configured and self.dir_exists and self.game_exe and self.game_assembly and
            (!self.eous_exe or !self.corona_dll or self.patch_mismatch or self.patch_outdated);
    }

    pub fn formatIssue(self: ClientStatus, buf: []u8, english: bool) [:0]const u8 {
        std.debug.assert(buf.len >= 1);
        var writer: Io.Writer = .fixed(buf[0 .. buf.len - 1]);
        self.writeIssue(&writer, english) catch {};
        return i18n.finishTruncateZ(buf, writer.end);
    }

    fn writeIssue(self: ClientStatus, writer: *Io.Writer, english: bool) Io.Writer.Error!void {
        if (!self.configured) {
            try writer.writeAll(if (english) "Not configured" else "未配置");
        } else if (!self.dir_exists) {
            try writer.writeAll(if (english) "Folder not found" else "目录不存在");
        } else if (self.patch_mismatch) {
            if (english) {
                try writer.print("Eous/Corona does not match server ({s})", .{core.client_version});
            } else {
                try writer.print("Eous / Corona 版本与当前服务器（{s}）不匹配", .{core.client_version});
            }
        } else if (self.patch_outdated) {
            try writer.writeAll(if (english)
                "Bundled Eous / Corona patch has an update; click below to update"
            else
                "检测到新版内置补丁（Eous / Corona），可点击下方更新");
        } else {
            const sep = if (english) ", " else "、";
            var first = true;
            try writer.writeAll(if (english) "Missing " else "缺少 ");
            const fixed_items = .{
                .{ self.game_exe, "ZenlessZoneZeroBeta.exe" },
                .{ self.game_assembly, "GameAssembly.dll" },
                .{ self.eous_exe, "Eous.exe" },
                .{ self.corona_dll, "Corona.dll" },
            };
            inline for (fixed_items) |entry| {
                if (!entry[0]) {
                    try appendItem(writer, &first, sep, entry[1]);
                }
            }
        }
    }
};

fn appendItem(writer: *Io.Writer, first: *bool, sep: []const u8, name: []const u8) Io.Writer.Error!void {
    if (!first.*) try writer.writeAll(sep);
    first.* = false;
    try writer.writeAll(name);
}

checked: bool = false,
config: ItemState = .unchecked,
keys: ItemState = .unchecked,
secret: ItemState = .unchecked,
assets: ItemState = .unchecked,
client: ClientStatus = .{},
audio_overlay_explicit: bool = false,
active_overlay_size: u64 = 0,
active_overlay_label: [48:0]u8 = @splat(0),
keys_path: [1024:0]u8 = @splat(0),
secret_path: [1024:0]u8 = @splat(0),
feedback: [512:0]u8 = @splat(0),
feedback_en: [512:0]u8 = @splat(0),
feedback_ok: bool = false,
feedback_seq: u32 = 0,
flushed_seq: u32 = 0,

pub fn inspectClientDir(allocator: std.mem.Allocator, io: Io, launcher_path: []const u8) ClientStatus {
    const source_dir = findPatchSourceDir(allocator, io) catch null;
    defer if (source_dir) |dir_path| allocator.free(dir_path);
    return inspectClientDirWithSource(allocator, io, launcher_path, source_dir);
}

pub fn inspectClientDirWithSource(allocator: std.mem.Allocator, io: Io, launcher_path: []const u8, source_dir_path: ?[]const u8) ClientStatus {
    if (launcher_path.len == 0) return .{};
    var status: ClientStatus = .{ .configured = true };
    const dir_path = std.fs.path.dirname(launcher_path) orelse return status;
    var dir = Io.Dir.openDirAbsolute(io, dir_path, .{}) catch return status;
    defer dir.close(io);
    status.dir_exists = true;
    status.game_exe = fileExists(dir, io, "ZenlessZoneZeroBeta.exe");
    status.game_assembly = fileExists(dir, io, "GameAssembly.dll");
    status.eous_exe = fileExists(dir, io, "Eous.exe");
    status.corona_dll = fileExists(dir, io, "Corona.dll");
    status.cached_audio_version_size = client_files.cachedAudioVersionSize(io, dir);
    if (status.eous_exe and status.corona_dll) {
        patch.checkLauncherVersion(allocator, io, launcher_path, core.client_version) catch |err| {
            if (err == error.PreviousLauncherVersion) status.patch_mismatch = true;
        };
        if (!status.patch_mismatch) {
            if (source_dir_path) |source_dir| {
                const matched = patch.matchesBundledPatch(allocator, io, dir_path, source_dir) catch true;
                if (!matched) status.patch_outdated = true;
            }
        }
    }
    return status;
}

fn fileExists(dir: Io.Dir, io: Io, sub_path: []const u8) bool {
    dir.access(io, sub_path, .{}) catch return false;
    return true;
}

fn copyBounded(dest: []u8, src: []const u8) void {
    _ = Notifications.copyText(dest, src);
}

pub fn refresh(self: *Setup, host: *const core.Host, launcher_path: ?[]const u8) void {
    self.config = .unchecked;
    self.keys = .unchecked;
    self.secret = .unchecked;
    self.assets = .unchecked;
    self.keys_path[0] = 0;
    self.secret_path[0] = 0;
    self.audio_overlay_explicit = false;
    self.active_overlay_size = 0;
    self.active_overlay_label[0] = 0;
    self.client = inspectClientDir(host.allocator, host.io, launcher_path orelse "");
    defer self.checked = true;

    var config = core.Config.load(host.allocator, host.io, host.config_path, host.data_override) catch |err| {
        self.config = if (err == error.FileNotFound) .missing else .invalid;
        return;
    };
    defer config.deinit();
    self.config = .ready;
    self.audio_overlay_explicit = config.audio_overlay_explicit;

    var eff = core.Hotfix.resolveEffective(host.allocator, host.io, config.hotfix_path, config.hotfix_path_explicit) catch core.Hotfix.Effective{};
    defer eff.deinit();
    const hotfix_summary = eff.toSummaryWithFallback(config.audio_overlay_mode, config.legacy_audio_3_3_fallback);
    self.active_overlay_size = hotfix_summary.overlay_audio_version_size;
    self.active_overlay_label = hotfix_summary.overlay_label;

    if (config.keys_path) |keys_path| {
        copyBounded(&self.keys_path, keys_path);
        if (Io.Dir.cwd().readFileAlloc(host.io, keys_path, host.allocator, .limited(513))) |bytes| {
            defer host.allocator.free(bytes);
            self.keys = if (validKeysBytes(bytes)) .ready else .invalid;
        } else |err| {
            self.keys = if (err == error.FileNotFound) .missing else .invalid;
        }
    } else {
        self.keys = .ready;
    }

    if (config.client_secret_path) |secret_path| {
        copyBounded(&self.secret_path, secret_path);
        if (Io.Dir.cwd().readFileAlloc(host.io, secret_path, host.allocator, .limited(4096))) |bytes| {
            defer host.allocator.free(bytes);
            self.secret = if (std.mem.trim(u8, bytes, " \t\r\n").len == 0) .invalid else .ready;
        } else |err| {
            self.secret = if (err == error.FileNotFound) .missing else .invalid;
        }
    } else {
        self.secret = .ready;
    }

    if (Io.Dir.openDirAbsolute(host.io, config.assets_dir, .{})) |dir| {
        var opened = dir;
        opened.close(host.io);
        self.assets = .ready;
    } else |_| {
        self.assets = .missing;
    }
}

fn validKeysBytes(bytes: []const u8) bool {
    if (bytes.len != 512) return false;
    inline for (.{ .{ 0, 128 }, .{ 256, 384 } }) |pair| {
        _ = Modulus1024.fromBytes(bytes[pair[0]..][0..128], .big) catch return false;
        if (std.mem.allEqual(u8, bytes[pair[1]..][0..128], 0)) return false;
    }
    return true;
}

pub fn serverReady(self: *const Setup) bool {
    return self.config == .ready and self.keys == .ready and self.secret == .ready and self.assets == .ready;
}

pub fn hasAudioCacheMismatch(self: *const Setup) bool {
    return self.config == .ready and self.client.configured and self.client.dir_exists and
        core.Profile.isAudioCacheDestructiveMismatch(self.client.cached_audio_version_size, self.active_overlay_size);
}

pub fn needsAttention(self: *const Setup, has_launcher: bool) bool {
    return self.checked and (!self.serverReady() or (has_launcher and (!self.client.ready() or self.hasAudioCacheMismatch())));
}

pub fn flushNotification(self: *Setup, notifications: *Notifications, now_ms: i64) void {
    if (self.feedback_seq == self.flushed_seq) return;
    self.flushed_seq = self.feedback_seq;
    notifications.publish(.settings, self.feedback_ok, std.mem.sliceTo(&self.feedback, 0), std.mem.sliceTo(&self.feedback_en, 0), now_ms);
}

fn setFeedback(self: *Setup, ok: bool, comptime zh: []const u8, comptime en: []const u8, args: anytype) void {
    self.feedback_ok = ok;
    _ = std.fmt.bufPrintSentinel(&self.feedback, zh, args, 0) catch copyBounded(&self.feedback, "操作完成。");
    _ = std.fmt.bufPrintSentinel(&self.feedback_en, en, args, 0) catch copyBounded(&self.feedback_en, "Operation finished.");
    self.feedback_seq +%= 1;
}

fn pathExists(io: Io, path: []const u8) !bool {
    Io.Dir.cwd().access(io, path, .{}) catch |err| switch (err) {
        error.FileNotFound => return false,
        else => return err,
    };
    return true;
}

fn writeAtomicNew(io: Io, path: []const u8, bytes: []const u8) !void {
    var atomic = try Io.Dir.cwd().createFileAtomic(io, path, .{ .replace = false });
    defer atomic.deinit(io);
    try atomic.file.writePositionalAll(io, bytes, 0);
    try core.Store.commitAtomic(io, &atomic, .{ .replace = false, .sync = true });
}

pub fn generateKeys(self: *Setup, host: *const core.Host, launcher_path: ?[]const u8) !void {
    const a = host.allocator;
    const io = host.io;
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(client_public, &digest, .{});
    if (!std.mem.eql(u8, &digest, &client_public_sha256)) return error.InvalidClientPublicKey;

    var config = try core.Config.load(a, io, host.config_path, host.data_override);
    defer config.deinit();

    const keys_path = config.keys_path orelse return error.BuiltinKeysActive;
    const keys_dir = std.fs.path.dirname(keys_path) orelse return error.InvalidKeysPath;
    const eous_dir = if (std.ascii.eqlIgnoreCase(std.fs.path.basename(keys_dir), "private")) blk: {
        const base = std.fs.path.dirname(keys_dir) orelse keys_dir;
        break :blk try std.fs.path.join(a, &.{ base, "eous" });
    } else try std.fs.path.join(a, &.{ keys_dir, "eous" });
    defer a.free(eous_dir);

    const sdk_xml_path = try std.fs.path.join(a, &.{ eous_dir, "sdk_public_key.xml" });
    defer a.free(sdk_xml_path);
    const server_xml_path = try std.fs.path.join(a, &.{ eous_dir, "server_public_key.xml" });
    defer a.free(server_xml_path);

    if (try pathExists(io, keys_path) or try pathExists(io, sdk_xml_path) or try pathExists(io, server_xml_path)) {
        return error.PathAlreadyExists;
    }

    var keys_blob: [512]u8 = undefined;
    defer std.crypto.secureZero(u8, &keys_blob);
    @memcpy(keys_blob[0..256], client_public);
    try generateRsa1024Pair(a, keys_blob[256..384], keys_blob[384..512]);
    try verifyRsaRoundtrip(keys_blob[256..384], keys_blob[384..512]);

    var mod_b64: [std.base64.standard.Encoder.calcSize(128)]u8 = undefined;
    const encoded = std.base64.standard.Encoder.encode(&mod_b64, keys_blob[256..384]);
    var xml_buf: [512]u8 = undefined;
    comptime std.debug.assert(mod_b64.len + "<RSAKeyValue><Modulus></Modulus><Exponent>AQAB</Exponent></RSAKeyValue>".len <= xml_buf.len);
    const xml = std.fmt.bufPrint(&xml_buf, "<RSAKeyValue><Modulus>{s}</Modulus><Exponent>AQAB</Exponent></RSAKeyValue>", .{encoded}) catch unreachable;

    try Io.Dir.cwd().createDirPath(io, keys_dir);
    try Io.Dir.cwd().createDirPath(io, eous_dir);
    try writeAtomicNew(io, keys_path, &keys_blob);
    errdefer Io.Dir.cwd().deleteFile(io, keys_path) catch {};
    try writeAtomicNew(io, sdk_xml_path, xml);
    errdefer Io.Dir.cwd().deleteFile(io, sdk_xml_path) catch {};
    try writeAtomicNew(io, server_xml_path, xml);

    self.refresh(host, launcher_path);
    self.setFeedback(
        true,
        "已生成服务器密钥，并将配套 XML 写入：{s}（请复制到游戏 eous/ 目录）。",
        "Generated server keys and wrote matching XML files to: {s} (copy into game eous/).",
        .{eous_dir},
    );
}

fn generateRsa1024Pair(allocator: std.mem.Allocator, out_n: *[128]u8, out_d: *[128]u8) !void {
    const alg_name = std.unicode.utf8ToUtf16LeStringLiteral("RSA");
    const blob_type = std.unicode.utf8ToUtf16LeStringLiteral("RSAFULLPRIVATEBLOB");
    var alg: ?*anyopaque = null;
    if (BCryptOpenAlgorithmProvider(&alg, alg_name, null, 0) < 0 or alg == null) return error.KeyGenerationFailed;
    defer _ = BCryptCloseAlgorithmProvider(alg.?, 0);

    var key: ?*anyopaque = null;
    if (BCryptGenerateKeyPair(alg.?, &key, 1024, 0) < 0 or key == null) return error.KeyGenerationFailed;
    defer _ = BCryptDestroyKey(key.?);

    if (BCryptFinalizeKeyPair(key.?, 0) < 0) return error.KeyGenerationFailed;

    var needed: u32 = 0;
    if (BCryptExportKey(key.?, null, blob_type, null, 0, &needed, 0) < 0 or needed < @sizeOf(RsaKeyBlob) or needed > 4096) {
        return error.KeyGenerationFailed;
    }
    const raw = try allocator.alloc(u8, needed);
    defer {
        std.crypto.secureZero(u8, raw);
        allocator.free(raw);
    }
    var written: u32 = 0;
    if (BCryptExportKey(key.?, null, blob_type, raw.ptr, needed, &written, 0) < 0 or written < @sizeOf(RsaKeyBlob)) {
        return error.KeyGenerationFailed;
    }

    const hdr = std.mem.bytesToValue(RsaKeyBlob, raw[0..@sizeOf(RsaKeyBlob)]);
    if (hdr.magic != bcrypt_rsa_full_private_magic or hdr.bit_length != 1024 or
        hdr.cb_public_exp != 3 or hdr.cb_modulus != 128 or hdr.cb_prime1 == 0 or hdr.cb_prime2 == 0)
    {
        return error.UnsupportedRsaParameters;
    }
    const pub_off: usize = @sizeOf(RsaKeyBlob);
    const mod_off = pub_off + hdr.cb_public_exp;
    const priv_off = mod_off + hdr.cb_modulus + @as(usize, 3) * hdr.cb_prime1 + @as(usize, 2) * hdr.cb_prime2;
    if (priv_off + hdr.cb_modulus != written) return error.UnsupportedRsaParameters;
    if (!std.mem.eql(u8, raw[pub_off..mod_off], &[_]u8{ 0x01, 0x00, 0x01 })) return error.UnsupportedRsaParameters;

    @memcpy(out_n, raw[mod_off..][0..128]);
    @memcpy(out_d, raw[priv_off..][0..128]);
}

fn verifyRsaRoundtrip(n_bytes: *const [128]u8, d_bytes: *const [128]u8) !void {
    const mod = Modulus1024.fromBytes(n_bytes, .big) catch return error.InvalidKey;
    var e_bytes: [128]u8 = @splat(0);
    e_bytes[125] = 0x01;
    e_bytes[127] = 0x01;
    const e = try Modulus1024.Fe.fromBytes(mod, &e_bytes, .big);
    const d = try Modulus1024.Fe.fromBytes(mod, d_bytes, .big);
    var probe_bytes: [128]u8 = @splat(0);
    probe_bytes[127] = 2;
    const probe = try Modulus1024.Fe.fromBytes(mod, &probe_bytes, .big);
    const ct = try mod.powPublic(probe, e);
    const pt = try mod.pow(ct, d);
    var roundtrip: [128]u8 = undefined;
    try pt.toBytes(&roundtrip, .big);
    if (!std.mem.eql(u8, &probe_bytes, &roundtrip)) return error.InvalidKey;
}

pub fn findPatchSourceDir(a: std.mem.Allocator, io: Io) ![]u8 {
    const exe_dir = try std.process.executableDirPathAlloc(io, a);
    defer a.free(exe_dir);
    for ([_][]const []const u8{
        &.{ exe_dir, "client-patch" },
        &.{ exe_dir, "..", "client-patch" },
    }) |parts| {
        const candidate = try std.fs.path.resolve(a, parts);
        errdefer a.free(candidate);
        var dir = Io.Dir.openDirAbsolute(io, candidate, .{}) catch {
            a.free(candidate);
            continue;
        };
        defer dir.close(io);
        if (fileExists(dir, io, "Eous.exe") and fileExists(dir, io, "Corona.dll")) {
            return candidate;
        }
        a.free(candidate);
    }
    return error.PatchSourceNotFound;
}

fn copyFileAtomic(io: Io, src_dir: Io.Dir, dst_dir: Io.Dir, name: []const u8) !void {
    const src = try src_dir.openFile(io, name, .{});
    defer src.close(io);
    const exists = fileExists(dst_dir, io, name);
    var atomic = try dst_dir.createFileAtomic(io, name, .{ .replace = exists });
    defer atomic.deinit(io);
    var buffer: [64 * 1024]u8 = undefined;
    var pos: u64 = 0;
    while (true) {
        const count = try src.readPositionalAll(io, &buffer, pos);
        if (count == 0) break;
        try atomic.file.writePositionalAll(io, buffer[0..count], pos);
        pos += count;
    }
    try core.Store.commitAtomic(io, &atomic, .{ .replace = exists, .sync = true });
}

pub fn installPatchFromDir(
    a: std.mem.Allocator,
    io: Io,
    source_dir_path: []const u8,
    launcher_path: []const u8,
    comptime require_stopped: anytype,
) !void {
    const target_dir_path = std.fs.path.dirname(launcher_path) orelse return error.InvalidGameDirectory;
    var target_dir = Io.Dir.openDirAbsolute(io, target_dir_path, .{}) catch |err| switch (err) {
        error.FileNotFound => return error.InvalidGameDirectory,
        else => return err,
    };
    defer target_dir.close(io);
    if (!fileExists(target_dir, io, "ZenlessZoneZeroBeta.exe") or !fileExists(target_dir, io, "GameAssembly.dll")) {
        return error.MissingGameFiles;
    }
    var source_dir = Io.Dir.openDirAbsolute(io, source_dir_path, .{}) catch |err| switch (err) {
        error.FileNotFound => return error.PatchSourceNotFound,
        else => return err,
    };
    defer source_dir.close(io);
    if (!fileExists(source_dir, io, "Eous.exe") or !fileExists(source_dir, io, "Corona.dll")) {
        return error.PatchSourceNotFound;
    }

    const source_real = try source_dir.realPathFileAlloc(io, ".", a);
    defer a.free(source_real);
    const target_real = try target_dir.realPathFileAlloc(io, ".", a);
    defer a.free(target_real);
    if (std.ascii.eqlIgnoreCase(source_real, target_real)) {
        return error.PatchSourceMatchesTarget;
    }

    try require_stopped(a, target_dir_path);
    try patch.verifyCoronaVersion(a, source_dir_path);

    for ([_][]const u8{ "Eous.exe", "Corona.dll" }) |name| {
        try copyFileAtomic(io, source_dir, target_dir, name);
    }
    try patch.verifyCoronaVersion(a, target_dir_path);
}

pub fn installPatchToPath(a: std.mem.Allocator, io: Io, launcher_path: []const u8) !void {
    const source_dir = try findPatchSourceDir(a, io);
    defer a.free(source_dir);
    try installPatchFromDir(a, io, source_dir, launcher_path, client_process.requireStopped);
}

pub fn patchInstallErrorText(err: anyerror) ?struct { zh: []const u8, en: []const u8 } {
    return switch (err) {
        error.PatchSourceNotFound => .{
            .zh = "未找到内置补丁源文件 client-patch/{Eous.exe,Corona.dll}。",
            .en = "Patch source files client-patch/{Eous.exe,Corona.dll} were not found.",
        },
        error.ClientRunning, error.ClientStateUnknown => .{
            .zh = "请先关闭游戏与启动器，再安装补丁。",
            .en = "Exit the game and launcher before installing the patch.",
        },
        error.CoronaVersionMismatch => .{
            .zh = "补丁源文件版本校验未通过，请重新解压或构建。",
            .en = "Patch source version check failed. Re-extract or rebuild.",
        },
        error.MissingGameFiles => .{
            .zh = "所选目录缺少 ZenlessZoneZeroBeta.exe 或 GameAssembly.dll。",
            .en = "Selected folder is missing ZenlessZoneZeroBeta.exe or GameAssembly.dll.",
        },
        error.PatchSourceMatchesTarget => .{
            .zh = "游戏目录不能与补丁源目录相同。",
            .en = "Game folder cannot be the same as client-patch source folder.",
        },
        else => null,
    };
}

pub fn installPatch(self: *Setup, host: *const core.Host, settings: *Settings, launcher_path: []const u8) !void {
    try installPatchToPath(host.allocator, host.io, launcher_path);
    self.refresh(host, launcher_path);
    settings.refreshClientCheck(host.allocator, host.io, launcher_path);
    self.setFeedback(
        true,
        "已将 Eous.exe 和 Corona.dll 安装到游戏目录。",
        "Installed Eous.exe and Corona.dll to the game folder.",
        .{},
    );
}

pub fn configStatusText(state: ItemState, english: bool) ?[:0]const u8 {
    return switch (state) {
        .missing => if (english)
            "Missing server config: phaethon.zon"
        else
            "缺少服务器配置文件：phaethon.zon",
        .invalid => if (english)
            "Invalid server config: phaethon.zon"
        else
            "服务器配置文件无效：phaethon.zon",
        .ready, .unchecked => null,
    };
}

pub fn missingConfigGuidance(english: bool) [:0]const u8 {
    return if (english)
        "Extract the full release archive and run inside the original folder without moving Pyrois.exe alone (create a shortcut for desktop access)."
    else
        "请完整解压发行包并在原目录运行，勿单独移动 Pyrois.exe（如需桌面入口请创建快捷方式）。";
}

/// Returns bilingual recovery guidance when a pre-start check or service runtime
/// error indicates `phaethon.zon` is missing.
pub fn runtimeFailureHint(self: *const Setup, detail: []const u8, english: bool) ?[:0]const u8 {
    if (self.config == .missing) return missingConfigGuidance(english);
    const mentions_not_found = std.mem.indexOf(u8, detail, "FileNotFound") != null;
    const mentions_config = std.ascii.findIgnoreCase(detail, "phaethon.zon") != null;
    if (mentions_not_found and mentions_config) return missingConfigGuidance(english);
    return null;
}

pub fn draw(self: *Setup, host: *core.Host, settings: *Settings, launcher: *Launcher, files_busy: bool) void {
    const title = if (settings.wizard) tr("首次配置", "Initial setup") else tr("启动前检查", "Pre-start check");
    const is_err = self.hasAudioCacheMismatch() or self.config == .missing or self.config == .invalid or (self.config == .ready and self.assets != .ready);
    const visible = gui.pyrois_gui_v9_begin_alert_well("run-setup", if (is_err) .err else .warn);
    defer gui.pyrois_gui_v9_end_alert_well();
    if (!visible) return;

    gui.pyrois_gui_v9_section_label(title);
    gui.pyrois_gui_v9_vgap(2);

    var buf: [1152]u8 = undefined;
    const english = i18n.current == .en;
    switch (self.config) {
        .missing => {
            drawStatus(configStatusText(.missing, english).?, .failure);
            drawStatus(missingConfigGuidance(english), .pending);
        },
        .invalid => drawStatus(configStatusText(.invalid, english).?, .failure),
        .ready => {
            switch (self.keys) {
                .missing => drawStatus(tr("缺少服务器密钥：private/keys.bin（可下方本地生成）", "Missing server keys: private/keys.bin (generate locally below)"), .pending),
                .invalid => {
                    const line = i18n.bufPrintTruncate(&buf, "{s}{s}", .{
                        tr("服务器密钥无效（需 512 字节）：", "Invalid server keys (512 bytes required): "),
                        std.mem.sliceTo(&self.keys_path, 0),
                    });
                    gui.pyrois_gui_status_text(line.ptr, line.len, .failure);
                },
                .ready, .unchecked => {},
            }
            if (self.secret != .ready) {
                const line = i18n.bufPrintTruncate(&buf, "{s}{s}", .{
                    tr("缺少客户端密钥参数：", "Missing client secret: "),
                    std.mem.sliceTo(&self.secret_path, 0),
                });
                gui.pyrois_gui_status_text(line.ptr, line.len, .pending);
            }
            if (self.assets != .ready) {
                const default_assets_dir = comptime (core.Config.Paths{}).assets_dir;
                drawStatus(tr("缺少数据资源目录：" ++ default_assets_dir, "Missing data directory: " ++ default_assets_dir), .failure);
            }
        },
        .unchecked => {},
    }

    if (launcher.path == null) {
        if (settings.wizard) drawStatus(tr("游戏目录未设置（选择 ZenlessZoneZeroBeta.exe）", "Game folder not set (choose ZenlessZoneZeroBeta.exe)"), .neutral);
    } else if (!self.client.ready()) {
        var issue_buf: [256]u8 = undefined;
        const issue = self.client.formatIssue(&issue_buf, english);
        const line = i18n.bufPrintTruncate(&buf, "{s}{s}", .{ tr("游戏目录：", "Game folder: "), issue });
        gui.pyrois_gui_status_text(line.ptr, line.len, .pending);
    }
    if (self.hasAudioCacheMismatch()) {
        const cached_kind = core.Profile.classifyCachedAudioVersionSize(self.client.cached_audio_version_size);
        const active_name: []const u8 = if (self.active_overlay_size == 0)
            tr("不启用语音包覆盖", "Disabled (native audio)")
        else
            std.mem.sliceTo(&self.active_overlay_label, 0);
        const cached_name: []const u8 = switch (cached_kind) {
            .overlay_3_4 => "3.4_live",
            .overlay_3_3 => "3.3_live",
            else => tr("另一版本语音包", "another voice pack"),
        };
        const warn = i18n.format(
            &buf,
            "语音包缓存风险：当前配置为「{s}」，但游戏目录已缓存 {s}；直接启动将清除现有缓存并重新下载约 7 GB。",
            "Voice pack mismatch: configured {s}, but the game folder already caches {s}; launching will wipe it and redownload ~7 GB.",
            .{ active_name, cached_name },
        ) catch tr("语音包配置与游戏本地缓存不一致，直接启动将触发约 7 GB 重新下载。", "Voice pack config mismatches local game cache (~7 GB redownload).");
        gui.pyrois_gui_status_text(warn.ptr, warn.len, .failure);
    }

    gui.pyrois_gui_v9_vgap(8);
    const busy_reason: ?[*:0]const u8 = if (files_busy) tr("后台文件操作进行中，请稍候", "File operation in progress") else null;

    var has_btn = false;
    var used_primary = false;
    if (self.config == .ready and self.keys == .missing) {
        if (gui.pyrois_gui_v9_button("setup_gen_keys", tr("生成本地密钥", "Generate local keys"), if (files_busy) .disabled else .primary, 118, 30, busy_reason)) {
            self.generateKeys(host, launcher.path) catch |err| self.setFeedback(
                false,
                "生成密钥失败（{t}）。请检查输出目录是否已存在文件或可写。",
                "Key generation failed ({t}). Check write permissions and existing files.",
                .{err},
            );
        }
        has_btn = true;
        used_primary = true;
    }
    if (launcher.path) |lp| if (self.client.canInstallPatch()) {
        const install_blocked = files_busy or launcher.modificationBlocked();
        const install_reason: ?[*:0]const u8 = if (files_busy) busy_reason else if (launcher.modificationBlocked()) tr("请先退出游戏与启动器再安装补丁", "Exit the game and launcher first") else null;
        const patch_btn_label = if (self.client.patch_outdated and self.client.eous_exe and self.client.corona_dll and !self.client.patch_mismatch)
            tr("更新补丁到游戏目录", "Update patch in game folder")
        else
            tr("安装补丁到游戏目录", "Install patch to game folder");
        if (has_btn) gui.pyrois_gui_v9_same_line_gap(8);
        const kind: gui.V9ButtonKind = if (install_blocked) .disabled else if (!used_primary) .primary else .secondary;
        if (gui.pyrois_gui_v9_button("setup_install_patch", patch_btn_label, kind, 154, 30, install_reason)) {
            self.installPatch(host, settings, lp) catch |err| {
                if (patchInstallErrorText(err)) |pair| {
                    self.feedback_ok = false;
                    copyBounded(&self.feedback, pair.zh);
                    copyBounded(&self.feedback_en, pair.en);
                    self.feedback_seq +%= 1;
                } else {
                    self.setFeedback(
                        false,
                        "安装补丁失败（{t}）。请检查游戏目录写入权限。",
                        "Failed to install patch ({t}). Check write permissions in the game folder.",
                        .{err},
                    );
                }
            };
        }
        has_btn = true;
        if (!install_blocked and !used_primary) used_primary = true;
    };
    if (settings.wizard or launcher.path == null) {
        if (has_btn) gui.pyrois_gui_v9_same_line_gap(8);
        const kind: gui.V9ButtonKind = if (files_busy) .disabled else if (!used_primary) .primary else .secondary;
        if (gui.pyrois_gui_v9_button("setup_choose_game", tr("选择游戏程序…", "Choose game..."), kind, 116, 30, busy_reason)) {
            settings.finishFirstRun(host, launcher, true) catch |err|
                settings.setMessage(.{ "未能设置游戏路径（{t}）。", "Could not set the game path ({t})." }, .{err});
            self.refresh(host, launcher.path);
        }
        has_btn = true;
        if (!files_busy and !used_primary) used_primary = true;
    }
    if (settings.wizard) {
        if (has_btn) gui.pyrois_gui_v9_same_line_gap(8);
        if (gui.pyrois_gui_v9_button("setup_later", tr("稍后设置", "Set up later"), if (files_busy) .disabled else .secondary, 88, 30, busy_reason)) {
            settings.finishFirstRun(host, launcher, false) catch |err|
                settings.setMessage(.{ "无法保存设置（{t}）。", "Could not save preferences ({t})." }, .{err});
            self.refresh(host, launcher.path);
        }
        has_btn = true;
    }
    if (self.hasAudioCacheMismatch()) {
        const cached_kind = core.Profile.classifyCachedAudioVersionSize(self.client.cached_audio_version_size);
        if (cached_kind == .overlay_3_4 or cached_kind == .overlay_3_3) {
            const align_blocked = files_busy or !host.done.load(.acquire) or settings.busy();
            const align_reason: ?[*:0]const u8 = if (files_busy) busy_reason else if (!host.done.load(.acquire)) tr("请先停止服务器再对齐语音包", "Stop the server first") else if (settings.busy()) tr("设置任务进行中", "Settings operation pending") else null;
            const align_label = if (cached_kind == .overlay_3_4)
                tr("一键对齐为本地 3.4_live###setup-align-audio", "Align to local 3.4_live###setup-align-audio")
            else
                tr("一键对齐为本地 3.3_live###setup-align-audio", "Align to local 3.3_live###setup-align-audio");
            if (has_btn) gui.pyrois_gui_v9_same_line_gap(8);
            const kind: gui.V9ButtonKind = if (align_blocked) .disabled else if (!used_primary) .primary else .secondary;
            if (gui.pyrois_gui_v9_button("setup_align_audio", align_label, kind, 168, 30, align_reason)) {
                settings.alignAudioOverlayToCached(host, cached_kind);
                self.refresh(host, launcher.path);
            }
            has_btn = true;
        }
    }
    if (!self.serverReady() or (launcher.path != null and (!self.client.ready() or self.hasAudioCacheMismatch()))) {
        if (has_btn) gui.pyrois_gui_v9_same_line_gap(8);
        if (gui.pyrois_gui_v9_button("setup_recheck", tr("重新检查", "Recheck"), if (files_busy) .disabled else .secondary, 84, 30, busy_reason)) {
            self.refresh(host, launcher.path);
        }
    }

    if (self.feedback[0] != 0) {
        gui.pyrois_gui_v9_vgap(4);
        const msg = std.mem.sliceTo(if (english) &self.feedback_en else &self.feedback, 0);
        gui.pyrois_gui_status_text(msg.ptr, msg.len, if (self.feedback_ok) .active else .failure);
    }
}

fn drawStatus(text: []const u8, tone: gui.StatusTone) void {
    gui.pyrois_gui_status_text(text.ptr, text.len, tone);
}

test "inspectClientDir reports missing files and accepts a complete directory" {
    const a = std.testing.allocator;
    const io = std.testing.io;

    const empty = inspectClientDir(a, io, "");
    try std.testing.expect(!empty.configured and empty.ready());

    const missing = inspectClientDir(a, io, "C:\\nonexistent-pyrois-test-dir\\Eous.exe");
    try std.testing.expect(missing.configured and !missing.dir_exists and !missing.ready());

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(dir);
    const launcher = try std.fs.path.join(a, &.{ dir, "Eous.exe" });
    defer a.free(launcher);

    try tmp.dir.writeFile(io, .{ .sub_path = "ZenlessZoneZeroBeta.exe", .data = "stub" });
    const missing_ga = inspectClientDir(a, io, launcher);
    try std.testing.expect(missing_ga.configured and missing_ga.dir_exists and missing_ga.game_exe and !missing_ga.ready() and !missing_ga.canInstallPatch());

    try tmp.dir.writeFile(io, .{ .sub_path = "GameAssembly.dll", .data = "stub" });
    const partial = inspectClientDir(a, io, launcher);
    try std.testing.expect(partial.configured and partial.dir_exists and partial.game_exe and partial.game_assembly);
    try std.testing.expect(!partial.ready() and partial.canInstallPatch());
    var issue_buf: [256]u8 = undefined;
    const issue = partial.formatIssue(&issue_buf, true);
    try std.testing.expect(std.mem.indexOf(u8, issue, "Eous.exe") != null);
    try std.testing.expect(std.mem.indexOf(u8, issue, "Corona.dll") != null);
    try std.testing.expect(std.mem.indexOf(u8, issue, "eous/") == null);

    // Corrupted/non-PE Corona.dll is flagged as mismatched so the user can reinstall the patch.
    for ([_][]const u8{ "Eous.exe", "Corona.dll" }) |rel| {
        try tmp.dir.writeFile(io, .{ .sub_path = rel, .data = "stub" });
    }
    const corrupt = inspectClientDirWithSource(a, io, launcher, null);
    try std.testing.expect(corrupt.configured and corrupt.patch_mismatch and !corrupt.ready() and corrupt.canInstallPatch());

    // Runtime parameters are built into Corona.dll, so no eous/ directory is required.
    const test_paths = @import("patch_test_paths");
    try Io.Dir.cwd().copyFile(test_paths.current_corona, tmp.dir, "Corona.dll", io, .{ .replace = true });
    const complete = inspectClientDirWithSource(a, io, launcher, null);
    try std.testing.expect(complete.configured and complete.ready() and !complete.canInstallPatch());
    try std.testing.expect(complete.cached_audio_version_size == null);

    // Detect persisted audio_version_persist size and surface destructive mismatch in Setup.
    try tmp.dir.createDirPath(io, "ZenlessZoneZeroBeta_Data/Persistent");
    const fake_34 = try a.alloc(u8, @intCast(core.Profile.audio_overlay_default.audio_version_size));
    defer a.free(fake_34);
    @memset(fake_34, 'x');
    try tmp.dir.writeFile(io, .{ .sub_path = "ZenlessZoneZeroBeta_Data/Persistent/audio_version_persist", .data = fake_34 });
    const with_audio = inspectClientDirWithSource(a, io, launcher, null);
    try std.testing.expectEqual(@as(?u64, core.Profile.audio_overlay_default.audio_version_size), with_audio.cached_audio_version_size);

    try tmp.dir.createDirPath(io, "assets");
    const cfg_path = try std.fs.path.join(a, &.{ dir, "phaethon.zon" });
    defer a.free(cfg_path);
    try core.Config.savePaths(a, io, cfg_path, .{ .assets_dir = "assets", .audio_overlay_mode = .off });
    var host: core.Host = .{ .allocator = a, .io = io, .config_path = cfg_path };
    var setup: Setup = .{};
    setup.refresh(&host, launcher);
    try std.testing.expect(setup.hasAudioCacheMismatch());
    try std.testing.expect(setup.needsAttention(true));

    try core.Config.savePaths(a, io, cfg_path, .{ .assets_dir = "assets", .audio_overlay_mode = .keep_current });
    setup.refresh(&host, launcher);
    try std.testing.expect(!setup.hasAudioCacheMismatch());
}

test "inspectClientDirWithSource detects same-version bundled patch SHA-256 differences" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    const test_paths = @import("patch_test_paths");

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);
    try tmp.dir.createDirPath(io, "client-patch");
    try tmp.dir.createDirPath(io, "game");
    const src_dir = try std.fs.path.join(a, &.{ root, "client-patch" });
    defer a.free(src_dir);
    const launcher = try std.fs.path.join(a, &.{ root, "game", "Eous.exe" });
    defer a.free(launcher);

    try tmp.dir.writeFile(io, .{ .sub_path = "game/ZenlessZoneZeroBeta.exe", .data = "game" });
    try tmp.dir.writeFile(io, .{ .sub_path = "game/GameAssembly.dll", .data = "assembly" });
    try tmp.dir.writeFile(io, .{ .sub_path = "client-patch/Eous.exe", .data = "new eous" });
    try Io.Dir.cwd().copyFile(test_paths.current_corona, tmp.dir, "client-patch/Corona.dll", io, .{});

    try tmp.dir.writeFile(io, .{ .sub_path = "game/Eous.exe", .data = "old eous" });
    try Io.Dir.cwd().copyFile(test_paths.current_corona, tmp.dir, "game/Corona.dll", io, .{});

    const outdated = inspectClientDirWithSource(a, io, launcher, src_dir);
    try std.testing.expect(!outdated.patch_mismatch);
    try std.testing.expect(outdated.patch_outdated);
    try std.testing.expect(!outdated.ready() and outdated.canInstallPatch());

    try installPatchFromDir(a, io, src_dir, launcher, TestPatchProcesses.requireStopped);
    const updated = inspectClientDirWithSource(a, io, launcher, src_dir);
    try std.testing.expect(!updated.patch_mismatch);
    try std.testing.expect(!updated.patch_outdated);
    try std.testing.expect(updated.ready() and !updated.canInstallPatch());
}

test "refresh treats omitted keys_path and client_secret_path as ready" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "assets");
    try tmp.dir.writeFile(io, .{
        .sub_path = "phaethon.zon",
        .data =
        \\.{
        \\    .data_dir = "data",
        \\    .assets_dir = "assets",
        \\}
        ,
    });
    const config_path = try tmp.dir.realPathFileAlloc(io, "phaethon.zon", a);
    defer a.free(config_path);
    var host: core.Host = .{ .allocator = a, .io = io, .config_path = config_path };

    var setup: Setup = .{};
    setup.refresh(&host, null);
    try std.testing.expectEqual(ItemState.ready, setup.config);
    try std.testing.expectEqual(ItemState.ready, setup.keys);
    try std.testing.expectEqual(ItemState.ready, setup.secret);
    try std.testing.expectEqual(ItemState.ready, setup.assets);
    try std.testing.expect(setup.serverReady());
    try std.testing.expect(!setup.needsAttention(false));
    try std.testing.expectError(error.BuiltinKeysActive, setup.generateKeys(&host, null));
}

const TestPatchProcesses = struct {
    var err_result: ?anyerror = null;
    fn requireStopped(_: std.mem.Allocator, _: []const u8) !void {
        if (err_result) |err| return err;
    }
};

test "installPatchFromDir copies Eous and verified Corona, replaces outdated patch, and refuses unsafe states" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    const test_paths = @import("patch_test_paths");
    TestPatchProcesses.err_result = null;
    defer TestPatchProcesses.err_result = null;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);

    try tmp.dir.createDirPath(io, "client-patch");
    try tmp.dir.createDirPath(io, "game");
    const src_dir = try std.fs.path.join(a, &.{ root, "client-patch" });
    defer a.free(src_dir);
    const launcher = try std.fs.path.join(a, &.{ root, "game", "Eous.exe" });
    defer a.free(launcher);

    // Missing game executables -> refused before checking processes or touching disk.
    try std.testing.expectError(error.MissingGameFiles, installPatchFromDir(a, io, src_dir, launcher, TestPatchProcesses.requireStopped));

    try tmp.dir.writeFile(io, .{ .sub_path = "game/ZenlessZoneZeroBeta.exe", .data = "game stub" });
    try tmp.dir.writeFile(io, .{ .sub_path = "game/GameAssembly.dll", .data = "assembly stub" });
    try tmp.dir.writeFile(io, .{ .sub_path = "client-patch/Eous.exe", .data = "eous stub bytes" });

    // Missing source Corona.dll -> refused cleanly without writing Eous.exe.
    try std.testing.expectError(error.PatchSourceNotFound, installPatchFromDir(a, io, src_dir, launcher, TestPatchProcesses.requireStopped));
    try std.testing.expect(!fileExists(tmp.dir, io, "game/Eous.exe"));

    // Invalid/previous Corona.dll in source -> refused without overwriting target.
    try Io.Dir.cwd().copyFile(test_paths.previous_corona, tmp.dir, "client-patch/Corona.dll", io, .{});
    try std.testing.expectError(error.CoronaVersionMismatch, installPatchFromDir(a, io, src_dir, launcher, TestPatchProcesses.requireStopped));
    try std.testing.expect(!fileExists(tmp.dir, io, "game/Corona.dll"));

    // Running client -> refused cleanly without touching existing files.
    try Io.Dir.cwd().copyFile(test_paths.current_corona, tmp.dir, "client-patch/Corona.dll", io, .{ .replace = true });
    TestPatchProcesses.err_result = error.ClientRunning;
    try std.testing.expectError(error.ClientRunning, installPatchFromDir(a, io, src_dir, launcher, TestPatchProcesses.requireStopped));
    try std.testing.expect(!fileExists(tmp.dir, io, "game/Eous.exe"));
    TestPatchProcesses.err_result = null;

    // Seed outdated patch in target and confirm explicit install replaces both cleanly.
    try tmp.dir.writeFile(io, .{ .sub_path = "game/Eous.exe", .data = "old eous" });
    try Io.Dir.cwd().copyFile(test_paths.previous_corona, tmp.dir, "game/Corona.dll", io, .{});
    const before = inspectClientDir(a, io, launcher);
    try std.testing.expect(before.patch_mismatch and !before.ready() and before.canInstallPatch());

    try installPatchFromDir(a, io, src_dir, launcher, TestPatchProcesses.requireStopped);
    const installed_eous = try tmp.dir.readFileAlloc(io, "game/Eous.exe", a, .limited(1024));
    defer a.free(installed_eous);
    try std.testing.expectEqualStrings("eous stub bytes", installed_eous);
    try patch.verifyCoronaVersion(a, std.fs.path.dirname(launcher).?);
    const after = inspectClientDir(a, io, launcher);
    try std.testing.expect(!after.patch_mismatch and after.ready() and !after.canInstallPatch());
}

test "generateKeys writes valid 512-byte keys.bin and matching XML without overwriting" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{
        .sub_path = "phaethon.zon",
        .data =
        \\.{
        \\    .data_dir = "data",
        \\    .assets_dir = "assets",
        \\    .keys_path = "private/keys.bin",
        \\    .client_secret_path = "private/client-secret.txt",
        \\}
        ,
    });
    const config_path = try tmp.dir.realPathFileAlloc(io, "phaethon.zon", a);
    defer a.free(config_path);
    var host: core.Host = .{ .allocator = a, .io = io, .config_path = config_path };

    var setup: Setup = .{};
    setup.refresh(&host, null);
    try std.testing.expectEqual(ItemState.ready, setup.config);
    try std.testing.expectEqual(ItemState.missing, setup.keys);
    try std.testing.expectEqual(ItemState.missing, setup.secret);
    try std.testing.expectEqual(ItemState.missing, setup.assets);

    try setup.generateKeys(&host, null);
    try std.testing.expectEqual(ItemState.ready, setup.keys);
    try std.testing.expect(setup.feedback_ok);

    const key_bytes = try tmp.dir.readFileAlloc(io, "private/keys.bin", a, .limited(1024));
    defer a.free(key_bytes);
    try std.testing.expectEqual(512, key_bytes.len);
    try std.testing.expectEqualSlices(u8, client_public, key_bytes[0..256]);
    try std.testing.expect(validKeysBytes(key_bytes));
    try verifyRsaRoundtrip(key_bytes[256..384], key_bytes[384..512]);

    const sdk_xml = try tmp.dir.readFileAlloc(io, "eous/sdk_public_key.xml", a, .limited(1024));
    defer a.free(sdk_xml);
    const server_xml = try tmp.dir.readFileAlloc(io, "eous/server_public_key.xml", a, .limited(1024));
    defer a.free(server_xml);
    try std.testing.expectEqualStrings(sdk_xml, server_xml);

    const prefix = "<RSAKeyValue><Modulus>";
    const suffix = "</Modulus><Exponent>AQAB</Exponent></RSAKeyValue>";
    try std.testing.expect(std.mem.startsWith(u8, sdk_xml, prefix));
    try std.testing.expect(std.mem.endsWith(u8, sdk_xml, suffix));
    const mod_b64 = sdk_xml[prefix.len .. sdk_xml.len - suffix.len];
    var decoded_n: [128]u8 = undefined;
    try std.base64.standard.Decoder.decode(&decoded_n, mod_b64);
    try std.testing.expectEqualSlices(u8, key_bytes[256..384], &decoded_n);

    try std.testing.expectError(error.PathAlreadyExists, setup.generateKeys(&host, null));
    const unchanged = try tmp.dir.readFileAlloc(io, "private/keys.bin", a, .limited(1024));
    defer a.free(unchanged);
    try std.testing.expectEqualSlices(u8, key_bytes, unchanged);
}

test "ClientStatus.formatIssue truncates cleanly on UTF-8 boundaries across all small capacities" {
    const cases = [_]ClientStatus{
        .{ .configured = false },
        .{ .configured = true, .dir_exists = false },
        .{ .configured = true, .dir_exists = true, .patch_mismatch = true },
        .{ .configured = true, .dir_exists = true, .patch_outdated = true },
        .{ .configured = true, .dir_exists = true },
    };
    var buf: [64]u8 = undefined;
    for (cases) |status| {
        for ([_]bool{ false, true }) |english| {
            for (1..buf.len + 1) |cap| {
                const out = status.formatIssue(buf[0..cap], english);
                try std.testing.expect(out.len < cap);
                try std.testing.expectEqual(@as(u8, 0), buf[out.len]);
                try std.testing.expect(std.unicode.utf8ValidateSlice(out));
            }
        }
    }
}

test "missing phaethon.zon sets missing state and provides bilingual archive extraction guidance" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);
    const missing_cfg = try std.fs.path.join(a, &.{ root, "phaethon.zon" });
    defer a.free(missing_cfg);

    var host: core.Host = .{ .allocator = a, .io = io, .config_path = missing_cfg };
    var setup: Setup = .{};
    setup.refresh(&host, null);
    try std.testing.expectEqual(ItemState.missing, setup.config);
    try std.testing.expect(!setup.serverReady());
    try std.testing.expect(setup.needsAttention(false));

    const zh_status = configStatusText(.missing, false).?;
    const en_status = configStatusText(.missing, true).?;
    try std.testing.expect(std.mem.indexOf(u8, zh_status, "phaethon.zon") != null);
    try std.testing.expect(std.mem.indexOf(u8, en_status, "phaethon.zon") != null);
    try std.testing.expect(configStatusText(.ready, false) == null);
    try std.testing.expect(configStatusText(.unchecked, true) == null);

    const zh_hint = setup.runtimeFailureHint("", false).?;
    const en_hint = setup.runtimeFailureHint("", true).?;
    try std.testing.expect(std.unicode.utf8ValidateSlice(zh_hint));
    try std.testing.expect(std.unicode.utf8ValidateSlice(en_hint));
    try std.testing.expect(std.mem.indexOf(u8, zh_hint, "完整解压") != null);
    try std.testing.expect(std.mem.indexOf(u8, zh_hint, "Pyrois.exe") != null);
    try std.testing.expect(std.mem.indexOf(u8, zh_hint, "快捷方式") != null);
    try std.testing.expect(std.mem.indexOf(u8, en_hint, "full release archive") != null);
    try std.testing.expect(std.mem.indexOf(u8, en_hint, "Pyrois.exe") != null);
    try std.testing.expect(std.mem.indexOf(u8, en_hint, "shortcut") != null);

    // Runtime detail matching also detects FileNotFound + phaethon.zon even before refresh,
    // while unrelated errors (or corrupt config) never show the archive-extraction hint.
    const fresh: Setup = .{ .config = .unchecked };
    try std.testing.expect(fresh.runtimeFailureHint("Phaethon 运行失败：FileNotFound；配置：X:\\Pyrois\\PHAETHON.ZON", false) != null);
    try std.testing.expect(fresh.runtimeFailureHint("Phaethon failed (FileNotFound) using configuration X:\\Pyrois\\phaethon.zon", true) != null);
    try std.testing.expect(fresh.runtimeFailureHint("Phaethon failed (AccessDenied) using configuration X:\\Pyrois\\phaethon.zon", true) == null);
    const invalid_setup: Setup = .{ .config = .invalid };
    try std.testing.expect(invalid_setup.runtimeFailureHint("InvalidCharacter", false) == null);
}
