// SPDX-License-Identifier: AGPL-3.0-only
// Public CNBetaWin3.5.3 CDN profile from analytics.moe/analytics-server dpsv/config.zon
// at 8cc9a92 (PR #2 / 3d719d6), CNBetaWin3.5.1 profile from CovenantOfDayat/zinni
// defaults/cecilia.zon at cfc875dc050c1d53ab90edd3878f00e46c9853a2 (beta-3.5.1), plus
// legacy 3.3_live overlay baseline from remielle/cecilia CNBetaWin3.5.0 for optional audio cache reuse.
// License: ../../vendor/remielle/LICENSE. No private key or client secret here.
// Copyright (c) 2026 ReversedRooms & analytics.moe contributors. Modified 2026-12 by Antiony043 (Pyrois).
const std = @import("std");
const protocol = @import("protocol");
const Allocator = std.mem.Allocator;

const is_351 = std.mem.eql(u8, protocol.aethon_desc.client_version, "CNBetaWin3.5.1");

pub const version = protocol.aethon_desc.client_version;
pub const default_assets_dir = "assets/phlegon";
pub const legacy_assets_dirs = [_][]const u8{
    "assets/cnbeta342",
    "assets\\cnbeta342",
    "assets/cnbeta343",
    "assets\\cnbeta343",
    "assets/cnbeta345",
    "assets\\cnbeta345",
    "assets/cnbeta350",
    "assets\\cnbeta350",
};

pub fn isLegacyAssetsDir(path: []const u8) bool {
    for (legacy_assets_dirs) |legacy| {
        if (std.mem.eql(u8, path, legacy)) return true;
    }
    return false;
}

pub const region = "pyrois";
pub const cn_cdn_host = "https://autopatchcn.juequling.com";
pub const beta_base_revision_output = if (is_351)
    "output_21038323_0046feaab4"
else
    "output_21388662_755f8ad06e";
/// Size of the native CN beta `audio_version` manifest (when no overseas audio overlay is enabled).
pub const native_audio_version_size: u64 = if (is_351) 75213 else 75206;
pub const default_hotfix_url = "https://raw.githubusercontent.com/Antiony043/Pyrois/main/packaging/hotfix.zon";

/// Ordered mirror endpoints for the built-in Pyrois repository hotfix manifest.
/// Starts with zero-cache mainland-friendly GitHub mirrors, then GitHub raw, then jsDelivr CDN nodes.
/// Every response fetched from these endpoints is strictly validated against official HoYoverse CDN hosts.
pub const default_hotfix_urls = [_][]const u8{
    "https://ghfast.top/https://raw.githubusercontent.com/Antiony043/Pyrois/main/packaging/hotfix.zon",
    "https://gh-proxy.com/https://raw.githubusercontent.com/Antiony043/Pyrois/main/packaging/hotfix.zon",
    default_hotfix_url,
    "https://fastly.jsdelivr.net/gh/Antiony043/Pyrois@main/packaging/hotfix.zon",
    "https://testingcf.jsdelivr.net/gh/Antiony043/Pyrois@main/packaging/hotfix.zon",
    "https://gcore.jsdelivr.net/gh/Antiony043/Pyrois@main/packaging/hotfix.zon",
    "https://cdn.jsdelivr.net/gh/Antiony043/Pyrois@main/packaging/hotfix.zon",
};

pub const DesignData = struct {
    base_url: []const u8,
    data_revision: []const u8,
    md5_files: []const u8,
};

pub const GameRes = struct {
    audio_revision: []const u8,
    base_url: []const u8,
    branch: []const u8,
    md5_files: []const u8,
    res_revision: []const u8,
};

pub const SilenceData = struct {
    base_url: []const u8,
    md5_files: []const u8,
    silence_revision: []const u8,
};

pub const CdnConfig = struct {
    design_data: DesignData,
    game_res: GameRes,
    silence_data: SilenceData,
};

pub const AudioOverlayMode = enum {
    /// Keep current voice pack: honor any pinned overlay saved in hotfix.zon;
    /// when none is pinned, keep the built-in release default so game hotfix
    /// updates never trigger a 7-8 GB voice redownload or silently downgrade.
    keep_current,
    /// Always get latest voice pack: follow the newest external/built-in live audio overlay.
    latest,
    /// Disable voice pack overlay: use native beta client audio (0 MB audio download).
    off,
};

pub const AudioOverlayProfile = struct {
    upstream_url_prefix_original: []const u8 = cn_cdn_host,
    upstream_url_overlay: []const u8,
    directory_overlayed: []const u8 = "client/StandaloneWindows64/oversea",
    base_revision_original: []const u8 = beta_base_revision_output,
    base_revision_overlayed: []const u8,
    /// Optional explicit original hotfix output segment. When null, Dispatch derives it
    /// automatically from the active game_res.base_url so minor hotfixes never drift out of sync.
    last_revision_original: ?[]const u8 = null,
    last_revision_overlayed: []const u8,
    audio_version_size: u64,
    audio_version_md5: []const u8,
};

const cdn_351: CdnConfig = .{
    .design_data = .{
        .base_url = "https://autopatchcn.juequling.com/design_data/beta_live/output_21079778_5231708784/client/",
        .data_revision = "21079778",
        .md5_files = "[{\"fileName\":\"data_version\",\"fileSize\":6679,\"fileMD5\":\"11486878576670026450\"}]",
    },
    .game_res = .{
        .audio_revision = "21038323",
        .base_url = "https://autopatchcn.juequling.com/game_res/beta_live/output_21079778_5231708784/client/",
        .branch = "beta_live",
        .md5_files = "[{\"fileName\":\"res_version\",\"fileSize\":3276532,\"fileMD5\":\"12726716713070450326\"},{\"fileName\":\"audio_version\",\"fileSize\":75213,\"fileMD5\":\"8111092046660047255\"},{\"fileName\":\"base_revision\",\"fileSize\":19,\"fileMD5\":\"11618904765240407973\"}]",
        .res_revision = "21079778",
    },
    .silence_data = .{
        .base_url = "https://autopatchcn.juequling.com/design_data/beta_live/output_21079778_5231708784/client_silence/",
        .md5_files = "[{\"fileName\":\"silence_version\",\"fileSize\":650,\"fileMD5\":\"6325591581838145012\"}]",
        .silence_revision = "21079778",
    },
};

const cdn_353: CdnConfig = .{
    .design_data = .{
        .base_url = "https://autopatchcn.juequling.com/design_data/beta_live/output_21437789_1710f3dc29/client/",
        .data_revision = "21437789",
        .md5_files = "[{\"fileName\":\"data_version\",\"fileSize\":6923,\"fileMD5\":\"2323958742250856031\"}]",
    },
    .game_res = .{
        .audio_revision = "21388662",
        .base_url = "https://autopatchcn.juequling.com/game_res/beta_live/output_21437789_1710f3dc29/client/",
        .branch = "beta_live",
        .md5_files = "[{\"fileName\":\"res_version\",\"fileSize\":3244066,\"fileMD5\":\"10131796444106229652\"},{\"fileName\":\"audio_version\",\"fileSize\":75206,\"fileMD5\":\"11057453658745331427\"},{\"fileName\":\"base_revision\",\"fileSize\":19,\"fileMD5\":\"1523243763979491309\"}]",
        .res_revision = "21437789",
    },
    .silence_data = .{
        .base_url = "https://autopatchcn.juequling.com/design_data/beta_live/output_21437789_1710f3dc29/client_silence/",
        .md5_files = "[{\"fileName\":\"silence_version\",\"fileSize\":649,\"fileMD5\":\"18061773257585379244\"}]",
        .silence_revision = "21429722",
    },
};

pub const cdn: CdnConfig = if (is_351) cdn_351 else cdn_353;

pub const audio_overlay_default: AudioOverlayProfile = .{
    .upstream_url_prefix_original = cn_cdn_host,
    .upstream_url_overlay = "https://autopatchos.zenlesszonezero.com/game_res/3.4_live",
    .directory_overlayed = "client/StandaloneWindows64/oversea",
    .base_revision_original = beta_base_revision_output,
    .base_revision_overlayed = "output_20542020_ad7e38a145",
    .last_revision_original = null,
    .last_revision_overlayed = "output_21075048_00ca3a58cf",
    .audio_version_size = 110279,
    .audio_version_md5 = "6833618617740022306",
};

pub const audio_overlay_legacy_3_3: AudioOverlayProfile = .{
    .upstream_url_prefix_original = cn_cdn_host,
    .upstream_url_overlay = "https://autopatchos.zenlesszonezero.com/game_res/3.3_live",
    .directory_overlayed = "client/StandaloneWindows64/oversea",
    .base_revision_original = beta_base_revision_output,
    .base_revision_overlayed = "output_19316624_6fdf21fa4c",
    .last_revision_original = null,
    .last_revision_overlayed = "output_19815450_204c0cf87e",
    .audio_version_size = 96537,
    .audio_version_md5 = "13653176947588411745",
};

pub const CachedAudioKind = enum {
    none,
    native_beta,
    overlay_3_4,
    overlay_3_3,
    other,
};

pub fn resolveAudioOverlay(
    mode: AudioOverlayMode,
    pinned_or_latest_overlay: ?AudioOverlayProfile,
) ?AudioOverlayProfile {
    return switch (mode) {
        .off => null,
        // Keep current: honor any pinned overlay saved in hotfix.zon; otherwise retain the
        // built-in release default, never silently downgrading to an older voice pack.
        .keep_current => pinned_or_latest_overlay orelse audio_overlay_default,
        // Always latest: prefer newer external overlay when present, otherwise current built-in default.
        .latest => pinned_or_latest_overlay orelse audio_overlay_default,
    };
}

pub fn classifyCachedAudioVersionSize(size: ?u64) CachedAudioKind {
    const n = size orelse return .none;
    if (n == audio_overlay_default.audio_version_size) return .overlay_3_4;
    if (n == audio_overlay_legacy_3_3.audio_version_size) return .overlay_3_3;
    if (n == native_audio_version_size) return .native_beta;
    return .other;
}

/// Returns true when the game folder already has an overseas voice pack cache
/// (3.4_live, 3.3_live, or custom) whose `audio_version` manifest size differs from the
/// active server configuration (`active_overlay_size == 0` means overlay disabled / native).
/// Starting the client in this state causes the updater to delete the existing ~7 GB cache.
pub fn isAudioCacheDestructiveMismatch(cached_size: ?u64, active_overlay_size: u64) bool {
    const size = cached_size orelse return false;
    if (size == native_audio_version_size) return false;
    return size != active_overlay_size;
}

pub fn hasUnsafeChars(text: []const u8) bool {
    for (text) |c| {
        if (c < 0x20 or c == 0x7f) return true;
    }
    return false;
}

pub fn isValidHttpUrl(url: []const u8) bool {
    if (url.len == 0 or url.len > 1024) return false;
    if (!std.mem.startsWith(u8, url, "https://") and !std.mem.startsWith(u8, url, "http://")) return false;
    for (url) |c| {
        if (c <= 0x20 or c >= 0x7f) return false;
    }
    const scheme_end = std.mem.indexOf(u8, url, "://").? + 3;
    if (scheme_end >= url.len) return false;
    const host_end = std.mem.indexOfScalarPos(u8, url, scheme_end, '/') orelse url.len;
    return host_end > scheme_end;
}

pub fn isValidOutputSegment(segment: []const u8) bool {
    if (segment.len <= "output_".len or segment.len > 128) return false;
    const rest = std.mem.cutPrefix(u8, segment, "output_") orelse return false;
    var digits: usize = 0;
    while (digits < rest.len and std.ascii.isDigit(rest[digits])) : (digits += 1) {}
    if (digits == 0) return false;
    if (digits < rest.len and rest[digits] != '_') return false;
    for (rest[digits..]) |c| {
        if (!std.ascii.isAlphanumeric(c) and c != '_' and c != '-') return false;
    }
    return true;
}

pub fn isTrustedCdnUrl(url: []const u8) bool {
    const uri = std.Uri.parse(url) catch return false;
    if (!std.ascii.eqlIgnoreCase(uri.scheme, "https")) return false;
    if (uri.user != null or uri.password != null) return false;
    if (uri.port) |p| if (p != 443) return false;
    const host_comp = uri.host orelse return false;
    const host = switch (host_comp) {
        .raw => |s| s,
        .percent_encoded => |s| s,
    };
    return std.ascii.eqlIgnoreCase(host, "autopatchcn.juequling.com") or
        std.ascii.eqlIgnoreCase(host, "autopatchos.zenlesszonezero.com");
}

pub fn validateOfficialCdnHosts(config: CdnConfig, overlay: ?AudioOverlayProfile) error{UntrustedHotfixHost}!void {
    if (!isTrustedCdnUrl(config.design_data.base_url) or
        !isTrustedCdnUrl(config.game_res.base_url) or
        !isTrustedCdnUrl(config.silence_data.base_url))
    {
        return error.UntrustedHotfixHost;
    }
    if (overlay) |ov| {
        if (!isTrustedCdnUrl(ov.upstream_url_prefix_original) or
            !isTrustedCdnUrl(ov.upstream_url_overlay))
        {
            return error.UntrustedHotfixHost;
        }
    }
}

pub fn extractOutputRevision(url: []const u8) ?[]const u8 {
    const start = std.mem.indexOf(u8, url, "output_") orelse return null;
    const tail = url[start..];
    const end = std.mem.findScalar(u8, tail, '/') orelse tail.len;
    const segment = tail[0..end];
    return if (isValidOutputSegment(segment)) segment else null;
}

/// Extracts a concise readable label such as "3.4_live" or "3.3_live" from an overlay base URL.
pub fn extractOverlayLabel(url: []const u8) []const u8 {
    const trimmed = std.mem.trimEnd(u8, url, "/");
    if (trimmed.len == 0) return "custom";
    if (std.mem.lastIndexOfScalar(u8, trimmed, '/')) |idx| {
        if (idx + 1 < trimmed.len) return trimmed[idx + 1 ..];
    }
    return trimmed;
}

const Md5FileEntry = struct {
    fileName: []const u8,
    fileSize: u64,
    fileMD5: []const u8,
};

pub fn validateMd5FilesJson(allocator: Allocator, raw: []const u8) error{ InvalidHotfixMetadata, OutOfMemory }!void {
    if (raw.len == 0 or raw.len > 16 * 1024) return error.InvalidHotfixMetadata;
    const parsed = std.json.parseFromSlice([]Md5FileEntry, allocator, raw, .{ .ignore_unknown_fields = true }) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.InvalidHotfixMetadata,
    };
    defer parsed.deinit();
    if (parsed.value.len == 0) return error.InvalidHotfixMetadata;
    for (parsed.value) |entry| {
        if (entry.fileName.len == 0 or entry.fileMD5.len == 0) return error.InvalidHotfixMetadata;
        if (hasUnsafeChars(entry.fileName) or hasUnsafeChars(entry.fileMD5)) return error.InvalidHotfixMetadata;
    }
}

pub fn validateCdnConfig(allocator: Allocator, cfg: CdnConfig) error{ InvalidHotfixMetadata, OutOfMemory }!void {
    if (!isValidHttpUrl(cfg.design_data.base_url) or !isValidHttpUrl(cfg.game_res.base_url) or !isValidHttpUrl(cfg.silence_data.base_url)) {
        return error.InvalidHotfixMetadata;
    }
    if (cfg.design_data.data_revision.len == 0 or hasUnsafeChars(cfg.design_data.data_revision)) return error.InvalidHotfixMetadata;
    if (cfg.game_res.res_revision.len == 0 or hasUnsafeChars(cfg.game_res.res_revision)) return error.InvalidHotfixMetadata;
    if (cfg.game_res.audio_revision.len == 0 or hasUnsafeChars(cfg.game_res.audio_revision)) return error.InvalidHotfixMetadata;
    if (cfg.game_res.branch.len == 0 or hasUnsafeChars(cfg.game_res.branch)) return error.InvalidHotfixMetadata;
    if (cfg.silence_data.silence_revision.len == 0 or hasUnsafeChars(cfg.silence_data.silence_revision)) return error.InvalidHotfixMetadata;
    if (std.mem.indexOf(u8, cfg.game_res.base_url, "/game_res/") == null) return error.InvalidHotfixMetadata;
    if (extractOutputRevision(cfg.game_res.base_url) == null) return error.InvalidHotfixMetadata;
    try validateMd5FilesJson(allocator, cfg.design_data.md5_files);
    try validateMd5FilesJson(allocator, cfg.game_res.md5_files);
    try validateMd5FilesJson(allocator, cfg.silence_data.md5_files);
}

pub fn validateAudioOverlay(cfg: AudioOverlayProfile) error{InvalidHotfixMetadata}!void {
    if (!isValidHttpUrl(cfg.upstream_url_prefix_original) or !isValidHttpUrl(cfg.upstream_url_overlay)) {
        return error.InvalidHotfixMetadata;
    }
    const dir = std.mem.trim(u8, cfg.directory_overlayed, "/");
    if (dir.len == 0 or dir.len > 256 or hasUnsafeChars(dir) or std.mem.indexOf(u8, dir, "..") != null) {
        return error.InvalidHotfixMetadata;
    }
    if (!isValidOutputSegment(cfg.base_revision_original)) return error.InvalidHotfixMetadata;
    if (!isValidOutputSegment(cfg.base_revision_overlayed)) return error.InvalidHotfixMetadata;
    if (cfg.last_revision_original) |last_orig| {
        if (!isValidOutputSegment(last_orig)) return error.InvalidHotfixMetadata;
    }
    if (!isValidOutputSegment(cfg.last_revision_overlayed)) return error.InvalidHotfixMetadata;
    if (cfg.audio_version_size == 0 or cfg.audio_version_md5.len == 0 or hasUnsafeChars(cfg.audio_version_md5)) {
        return error.InvalidHotfixMetadata;
    }
}

/// Rewrites only the `audio_version` entry in `game_res.md5_files` while preserving
/// `res_version`, `base_revision`, and any other entries verbatim.
pub fn rewriteAudioVersionMd5Files(
    allocator: Allocator,
    original_md5_files: []const u8,
    audio_version_size: u64,
    audio_version_md5: []const u8,
) error{ InvalidHotfixMetadata, OutOfMemory }![]u8 {
    if (audio_version_size == 0 or audio_version_md5.len == 0 or hasUnsafeChars(audio_version_md5)) {
        return error.InvalidHotfixMetadata;
    }
    const parsed = std.json.parseFromSlice([]Md5FileEntry, allocator, original_md5_files, .{ .ignore_unknown_fields = true }) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.InvalidHotfixMetadata,
    };
    defer parsed.deinit();
    var replaced = false;
    for (parsed.value) |*entry| {
        if (std.mem.eql(u8, entry.fileName, "audio_version")) {
            entry.fileSize = audio_version_size;
            entry.fileMD5 = audio_version_md5;
            replaced = true;
        }
    }
    if (!replaced) return error.InvalidHotfixMetadata;
    return try std.json.Stringify.valueAlloc(allocator, parsed.value, .{});
}

/// Rewrites `https://<host>/game_res/...` to `http://127.0.0.1:12401/game_res/...` for local 301 audio overlay proxying.
pub fn buildOverlayGameResBaseUrl(allocator: Allocator, original_base_url: []const u8) error{ InvalidHotfixMetadata, OutOfMemory }![]u8 {
    const idx = std.mem.indexOf(u8, original_base_url, "/game_res/") orelse return error.InvalidHotfixMetadata;
    return try allocator.print("http://127.0.0.1:12401{s}", .{original_base_url[idx..]});
}

pub fn buildOverlayVersionUrl(allocator: Allocator, overlay: AudioOverlayProfile) Allocator.Error![]u8 {
    const base = std.mem.trimEnd(u8, overlay.upstream_url_overlay, "/");
    const dir = std.mem.trim(u8, overlay.directory_overlayed, "/");
    return try allocator.print("{s}/{s}/{s}/audio_version", .{
        base,
        overlay.last_revision_overlayed,
        dir,
    });
}
