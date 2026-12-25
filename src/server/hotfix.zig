const builtin = @import("builtin");
const std = @import("std");
const Store = @import("store");
const profile = @import("profile.zig");
const release = @import("release");
const Allocator = std.mem.Allocator;

pub const max_source_bytes: usize = 512 * 1024;
pub const max_saved_bytes: usize = 64 * 1024;

pub const Source = enum {
    builtin,
    external,
    fallback_version_mismatch,
};

pub const SourceFormat = enum {
    pyrois_zon,
    upstream_zon,
    gateway_json,
    hotfix_json,
};

pub const AssetRevisionStatus = enum {
    aligned,
    client_version_mismatch,
    data_revision_mismatch,
};

pub fn checkAssetRevision(
    asset_client_version: []const u8,
    asset_data_revision: []const u8,
    expected_client_version: []const u8,
    active_data_revision: []const u8,
) AssetRevisionStatus {
    if (!std.mem.eql(u8, asset_client_version, expected_client_version)) {
        return .client_version_mismatch;
    }
    if (!std.mem.eql(u8, asset_data_revision, active_data_revision)) {
        return .data_revision_mismatch;
    }
    return .aligned;
}

pub const Data = struct {
    client_version: []const u8,
    design_data: profile.DesignData,
    game_res: profile.GameRes,
    silence_data: profile.SilenceData,
    audio_overlay: ?profile.AudioOverlayProfile = null,

    pub fn cdn(self: Data) profile.CdnConfig {
        return .{
            .design_data = self.design_data,
            .game_res = self.game_res,
            .silence_data = self.silence_data,
        };
    }

    pub fn versionMatches(self: Data) bool {
        return std.mem.eql(u8, self.client_version, profile.version);
    }
};

pub const Document = struct {
    arena: std.heap.ArenaAllocator,
    data: Data,
    format: SourceFormat,
    version_inferred: bool = false,

    pub fn deinit(self: *Document) void {
        self.arena.deinit();
        self.* = undefined;
    }
};

pub const Effective = struct {
    document: ?Document = null,
    source: Source = .builtin,
    cdn: profile.CdnConfig = profile.cdn,
    custom_overlay: ?profile.AudioOverlayProfile = null,
    external_version: ?[]const u8 = null,

    pub fn deinit(self: *Effective) void {
        if (self.document) |*doc| doc.deinit();
        self.* = undefined;
    }

    pub fn resolvedOverlay(
        self: *const Effective,
        mode: profile.AudioOverlayMode,
        legacy_3_3_fallback: bool,
    ) ?profile.AudioOverlayProfile {
        const fallback: ?profile.AudioOverlayProfile = if (mode == .keep_current and legacy_3_3_fallback)
            profile.audio_overlay_legacy_3_3
        else
            null;
        return profile.resolveAudioOverlay(mode, self.custom_overlay orelse fallback);
    }

    pub fn toSummary(self: *const Effective, mode: profile.AudioOverlayMode) Summary {
        return self.toSummaryWithFallback(mode, false);
    }

    pub fn toSummaryWithFallback(self: *const Effective, mode: profile.AudioOverlayMode, legacy_3_3_fallback: bool) Summary {
        var summary: Summary = .{
            .source = self.source,
            .overlay_mode = mode,
            .has_custom_overlay = self.custom_overlay != null,
        };
        copyText(&summary.data_revision, self.cdn.design_data.data_revision);
        copyText(&summary.res_revision, self.cdn.game_res.res_revision);
        copyText(&summary.audio_revision, self.cdn.game_res.audio_revision);
        copyText(&summary.silence_revision, self.cdn.silence_data.silence_revision);
        if (self.external_version) |ver| copyText(&summary.external_version, ver);
        if (self.custom_overlay) |ov| copyText(&summary.custom_overlay_label, profile.extractOverlayLabel(ov.upstream_url_overlay));
        if (self.resolvedOverlay(mode, legacy_3_3_fallback)) |ov| {
            copyText(&summary.overlay_label, profile.extractOverlayLabel(ov.upstream_url_overlay));
            summary.overlay_audio_version_size = ov.audio_version_size;
        } else {
            copyText(&summary.overlay_label, "off");
            summary.overlay_audio_version_size = 0;
        }
        return summary;
    }
};

pub const Summary = struct {
    source: Source = .builtin,
    data_revision: [32:0]u8 = initText(32, profile.cdn.design_data.data_revision),
    res_revision: [32:0]u8 = initText(32, profile.cdn.game_res.res_revision),
    audio_revision: [32:0]u8 = initText(32, profile.cdn.game_res.audio_revision),
    silence_revision: [32:0]u8 = initText(32, profile.cdn.silence_data.silence_revision),
    overlay_mode: profile.AudioOverlayMode = .off,
    overlay_label: [48:0]u8 = initText(48, "off"),
    overlay_audio_version_size: u64 = 0,
    has_custom_overlay: bool = false,
    custom_overlay_label: [48:0]u8 = @splat(0),
    external_version: [48:0]u8 = @splat(0),
};

pub const FetchDiagnostics = struct {
    http_status: ?u16 = null,
};

pub const default_check_budget_ms: i64 = 25_000;

pub const HttpTimeouts = struct {
    resolve_ms: i32 = 4000,
    connect_ms: i32 = 6000,
    send_ms: i32 = 6000,
    receive_ms: i32 = 10000,
    /// Total wall-clock budget for a full `checkUrlList` / `httpGetBytes` run (0 disables).
    total_budget_ms: i64 = default_check_budget_ms,
};

pub const mirror_timeouts: HttpTimeouts = .{
    .resolve_ms = 2500,
    .connect_ms = 3000,
    .send_ms = 4000,
    .receive_ms = 5000,
    .total_budget_ms = default_check_budget_ms,
};

/// Thread-safe cancellation controller for in-flight WinHTTP hotfix fetches.
/// Owns the active `h_request` slot under `mutex` so exactly one of `cancel()`
/// or the worker's `defer` closes `h_request`, preventing double-close and
/// recycled-handle hazards.
pub const CancelControl = struct {
    mutex: std.Io.Mutex = .init,
    cancelled: bool = false,
    active_request: ?winhttp.HINTERNET = null,

    pub fn reset(self: *CancelControl, io: std.Io) void {
        self.mutex.lockUncancelable(io);
        defer self.mutex.unlock(io);
        self.cancelled = false;
        self.active_request = null;
    }

    pub fn isCancelled(self: *CancelControl, io: std.Io) bool {
        self.mutex.lockUncancelable(io);
        defer self.mutex.unlock(io);
        return self.cancelled;
    }

    /// Marks the request cancelled and, if a WinHTTP request handle is currently
    /// registered, takes exclusive ownership of it and closes it outside the lock
    /// to unblock WinHttpSendRequest / WinHttpReceiveResponse / WinHttpReadData.
    pub fn cancel(self: *CancelControl, io: std.Io) void {
        const handle: ?winhttp.HINTERNET = blk: {
            self.mutex.lockUncancelable(io);
            defer self.mutex.unlock(io);
            self.cancelled = true;
            const h = self.active_request;
            self.active_request = null;
            break :blk h;
        };
        if (builtin.target.os.tag == .windows) {
            if (handle) |h| _ = winhttp.WinHttpCloseHandle(h);
        }
    }

    fn registerRequest(self: *CancelControl, io: std.Io, handle: winhttp.HINTERNET) error{Cancelled}!void {
        self.mutex.lockUncancelable(io);
        if (self.cancelled) {
            self.mutex.unlock(io);
            if (builtin.target.os.tag == .windows) _ = winhttp.WinHttpCloseHandle(handle);
            return error.Cancelled;
        }
        std.debug.assert(self.active_request == null);
        self.active_request = handle;
        self.mutex.unlock(io);
    }

    fn releaseRequest(self: *CancelControl, io: std.Io) void {
        const handle: ?winhttp.HINTERNET = blk: {
            self.mutex.lockUncancelable(io);
            defer self.mutex.unlock(io);
            const h = self.active_request;
            self.active_request = null;
            break :blk h;
        };
        if (builtin.target.os.tag == .windows) {
            if (handle) |h| _ = winhttp.WinHttpCloseHandle(h);
        }
    }
};

pub const UpdateCheckResult = struct {
    manifest: ?Document = null,
    manifest_err: ?anyerror = null,
    manifest_http_status: ?u16 = null,
    source_url: ?[]const u8 = null,

    pub fn deinit(self: *UpdateCheckResult) void {
        if (self.manifest) |*doc| doc.deinit();
        self.* = undefined;
    }
};

pub fn dataChangesCdn(candidate: Data, current_cdn: profile.CdnConfig) bool {
    return !std.mem.eql(u8, candidate.design_data.data_revision, current_cdn.design_data.data_revision) or
        !std.mem.eql(u8, candidate.design_data.base_url, current_cdn.design_data.base_url) or
        !std.mem.eql(u8, candidate.design_data.md5_files, current_cdn.design_data.md5_files) or
        !std.mem.eql(u8, candidate.game_res.res_revision, current_cdn.game_res.res_revision) or
        !std.mem.eql(u8, candidate.game_res.audio_revision, current_cdn.game_res.audio_revision) or
        !std.mem.eql(u8, candidate.game_res.branch, current_cdn.game_res.branch) or
        !std.mem.eql(u8, candidate.game_res.base_url, current_cdn.game_res.base_url) or
        !std.mem.eql(u8, candidate.game_res.md5_files, current_cdn.game_res.md5_files) or
        !std.mem.eql(u8, candidate.silence_data.silence_revision, current_cdn.silence_data.silence_revision) or
        !std.mem.eql(u8, candidate.silence_data.base_url, current_cdn.silence_data.base_url) or
        !std.mem.eql(u8, candidate.silence_data.md5_files, current_cdn.silence_data.md5_files);
}

pub fn parseRevisionNumber(text: []const u8) ?u64 {
    if (text.len == 0) return null;
    var value: u64 = 0;
    for (text) |c| {
        if (c < '0' or c > '9') return null;
        value = std.math.mul(u64, value, 10) catch return null;
        value = std.math.add(u64, value, c - '0') catch return null;
    }
    return value;
}

/// Extracts the decimal revision number from an `output_<digits>_<hash>` segment.
pub fn parseOutputRevisionNumber(segment: []const u8) ?u64 {
    const rest = std.mem.cutPrefix(u8, segment, "output_") orelse return null;
    const end = std.mem.findScalar(u8, rest, '_') orelse rest.len;
    return parseRevisionNumber(rest[0..end]);
}

pub fn parseUrlOutputNumber(url: []const u8) ?u64 {
    @setEvalBranchQuota(4000);
    const seg = profile.extractOutputRevision(url) orelse return null;
    return parseOutputRevisionNumber(seg);
}

fn maxOpt(a: ?u64, b: ?u64) ?u64 {
    if (a == null) return b;
    if (b == null) return a;
    return @max(a.?, b.?);
}

pub const RevisionBaseline = struct {
    res_revision: u64 = parseRevisionNumber(profile.cdn.game_res.res_revision) orelse 0,
    data_revision: u64 = parseRevisionNumber(profile.cdn.design_data.data_revision) orelse 0,
    silence_revision: u64 = parseRevisionNumber(profile.cdn.silence_data.silence_revision) orelse 0,
    audio_revision: u64 = parseRevisionNumber(profile.cdn.game_res.audio_revision) orelse 0,
    res_url_revision: ?u64 = parseUrlOutputNumber(profile.cdn.game_res.base_url),
    data_url_revision: ?u64 = parseUrlOutputNumber(profile.cdn.design_data.base_url),
    silence_url_revision: ?u64 = parseUrlOutputNumber(profile.cdn.silence_data.base_url),
    overlay_base_revision: ?u64 = parseOutputRevisionNumber(profile.audio_overlay_default.base_revision_overlayed),
    overlay_last_revision: ?u64 = parseOutputRevisionNumber(profile.audio_overlay_default.last_revision_overlayed),

    pub const builtin: RevisionBaseline = .{};

    pub fn fromCdn(cdn: profile.CdnConfig, overlay: ?profile.AudioOverlayProfile) RevisionBaseline {
        return .{
            .res_revision = parseRevisionNumber(cdn.game_res.res_revision) orelse 0,
            .data_revision = parseRevisionNumber(cdn.design_data.data_revision) orelse 0,
            .silence_revision = parseRevisionNumber(cdn.silence_data.silence_revision) orelse 0,
            .audio_revision = parseRevisionNumber(cdn.game_res.audio_revision) orelse 0,
            .res_url_revision = parseUrlOutputNumber(cdn.game_res.base_url),
            .data_url_revision = parseUrlOutputNumber(cdn.design_data.base_url),
            .silence_url_revision = parseUrlOutputNumber(cdn.silence_data.base_url),
            .overlay_base_revision = if (overlay) |ov| parseOutputRevisionNumber(ov.base_revision_overlayed) else null,
            .overlay_last_revision = if (overlay) |ov| parseOutputRevisionNumber(ov.last_revision_overlayed) else null,
        };
    }

    pub fn mergedMax(a: RevisionBaseline, b: RevisionBaseline) RevisionBaseline {
        return .{
            .res_revision = @max(a.res_revision, b.res_revision),
            .data_revision = @max(a.data_revision, b.data_revision),
            .silence_revision = @max(a.silence_revision, b.silence_revision),
            .audio_revision = @max(a.audio_revision, b.audio_revision),
            .res_url_revision = maxOpt(a.res_url_revision, b.res_url_revision),
            .data_url_revision = maxOpt(a.data_url_revision, b.data_url_revision),
            .silence_url_revision = maxOpt(a.silence_url_revision, b.silence_url_revision),
            .overlay_base_revision = maxOpt(a.overlay_base_revision, b.overlay_base_revision),
            .overlay_last_revision = maxOpt(a.overlay_last_revision, b.overlay_last_revision),
        };
    }
};

pub const DowngradeField = enum {
    res_revision,
    data_revision,
    silence_revision,
    audio_revision,
    audio_overlay,

    pub fn chinese(self: DowngradeField) []const u8 {
        return switch (self) {
            .res_revision => "资源版本",
            .data_revision => "数据版本",
            .silence_revision => "静默数据版本",
            .audio_revision => "音频版本",
            .audio_overlay => "语音包版本",
        };
    }

    pub fn english(self: DowngradeField) []const u8 {
        return switch (self) {
            .res_revision => "resource revision",
            .data_revision => "data revision",
            .silence_revision => "silence revision",
            .audio_revision => "audio revision",
            .audio_overlay => "voice pack revision",
        };
    }
};

pub const DowngradeDetail = struct {
    field: DowngradeField,
    candidate: []const u8,
    baseline: u64,
};

fn checkNumericField(field: DowngradeField, candidate_rev: []const u8, baseline_rev: u64, strict_numeric: bool) ?DowngradeDetail {
    const cand = parseRevisionNumber(candidate_rev) orelse {
        return if (strict_numeric) .{ .field = field, .candidate = candidate_rev, .baseline = baseline_rev } else null;
    };
    return if (cand < baseline_rev) .{ .field = field, .candidate = candidate_rev, .baseline = baseline_rev } else null;
}

fn checkOutputField(candidate_seg: []const u8, baseline_rev: ?u64, strict_numeric: bool) ?DowngradeDetail {
    const base = baseline_rev orelse return null;
    const cand = parseOutputRevisionNumber(candidate_seg) orelse {
        return if (strict_numeric) .{ .field = .audio_overlay, .candidate = candidate_seg, .baseline = base } else null;
    };
    return if (cand < base) .{ .field = .audio_overlay, .candidate = candidate_seg, .baseline = base } else null;
}

fn checkChannelUrlBound(
    field: DowngradeField,
    candidate_rev: []const u8,
    base_url: []const u8,
    baseline_rev: u64,
    baseline_url_rev: ?u64,
) ?DowngradeDetail {
    const parsed_rev = parseRevisionNumber(candidate_rev) orelse return .{ .field = field, .candidate = candidate_rev, .baseline = baseline_rev };
    const url_digits = parseUrlOutputNumber(base_url) orelse return .{ .field = field, .candidate = base_url, .baseline = baseline_rev };
    // Text revision must never exceed the URL's output_<digits>_ segment (prevents inflating text
    // revisions above a stale URL), while allowing channels like silence_revision / audio_revision
    // to stay below a shared higher output_<digits>_ directory as in real packaging/hotfix.zon.
    if (parsed_rev > url_digits) return .{ .field = field, .candidate = candidate_rev, .baseline = url_digits };
    const url_floor = @max(baseline_rev, baseline_url_rev orelse 0);
    if (url_digits < url_floor) return .{ .field = field, .candidate = base_url, .baseline = url_floor };
    return null;
}

/// Checks whether any CDN or audio-overlay revision in `candidate` is older than `baseline`.
/// When `strict_numeric` is true (used for built-in public mirrors), non-numeric revisions and
/// URL `output_<digits>_` upper/lower bound violations are also rejected.
pub fn detectDowngrade(candidate: Data, baseline: RevisionBaseline, strict_numeric: bool) ?DowngradeDetail {
    if (checkNumericField(.res_revision, candidate.game_res.res_revision, baseline.res_revision, strict_numeric)) |d| return d;
    if (checkNumericField(.data_revision, candidate.design_data.data_revision, baseline.data_revision, strict_numeric)) |d| return d;
    if (checkNumericField(.silence_revision, candidate.silence_data.silence_revision, baseline.silence_revision, strict_numeric)) |d| return d;
    if (checkNumericField(.audio_revision, candidate.game_res.audio_revision, baseline.audio_revision, strict_numeric)) |d| return d;
    if (strict_numeric) {
        if (checkChannelUrlBound(.res_revision, candidate.game_res.res_revision, candidate.game_res.base_url, baseline.res_revision, baseline.res_url_revision)) |d| return d;
        if (checkChannelUrlBound(.data_revision, candidate.design_data.data_revision, candidate.design_data.base_url, baseline.data_revision, baseline.data_url_revision)) |d| return d;
        if (checkChannelUrlBound(.silence_revision, candidate.silence_data.silence_revision, candidate.silence_data.base_url, baseline.silence_revision, baseline.silence_url_revision)) |d| return d;
        if (parseRevisionNumber(candidate.game_res.audio_revision)) |audio_rev| {
            if (parseUrlOutputNumber(candidate.game_res.base_url)) |game_res_url_digits| {
                if (audio_rev > game_res_url_digits) {
                    return .{ .field = .audio_revision, .candidate = candidate.game_res.audio_revision, .baseline = game_res_url_digits };
                }
            }
        }
    }
    if (candidate.audio_overlay) |ov| {
        if (checkOutputField(ov.last_revision_overlayed, baseline.overlay_last_revision, strict_numeric)) |d| return d;
        if (checkOutputField(ov.base_revision_overlayed, baseline.overlay_base_revision, strict_numeric)) |d| return d;
    }
    return null;
}

/// Returns true when any numeric CDN revision in `candidate` is strictly older than `baseline`.
pub fn isDowngradeRelativeTo(candidate: Data, baseline: profile.CdnConfig) bool {
    return detectDowngrade(candidate, RevisionBaseline.fromCdn(baseline, null), false) != null;
}

fn optStrEql(a: ?[]const u8, b: ?[]const u8) bool {
    if (a == null and b == null) return true;
    if (a == null or b == null) return false;
    return std.mem.eql(u8, a.?, b.?);
}

pub fn overlayChanges(candidate: ?profile.AudioOverlayProfile, current: ?profile.AudioOverlayProfile) bool {
    const a = candidate orelse return false;
    const b = current orelse return true;
    return !std.mem.eql(u8, a.upstream_url_prefix_original, b.upstream_url_prefix_original) or
        !std.mem.eql(u8, a.upstream_url_overlay, b.upstream_url_overlay) or
        !std.mem.eql(u8, a.directory_overlayed, b.directory_overlayed) or
        !std.mem.eql(u8, a.base_revision_original, b.base_revision_original) or
        !std.mem.eql(u8, a.base_revision_overlayed, b.base_revision_overlayed) or
        !optStrEql(a.last_revision_original, b.last_revision_original) or
        !std.mem.eql(u8, a.last_revision_overlayed, b.last_revision_overlayed) or
        a.audio_version_size != b.audio_version_size or
        !std.mem.eql(u8, a.audio_version_md5, b.audio_version_md5);
}

fn initText(comptime n: usize, text: []const u8) [n:0]u8 {
    var out: [n:0]u8 = @splat(0);
    const len = @min(n, text.len);
    @memcpy(out[0..len], text[0..len]);
    return out;
}

fn copyText(dest: anytype, text: []const u8) void {
    const cap = dest.len;
    const len = @min(cap, text.len);
    @memcpy(dest[0..len], text[0..len]);
    dest[len] = 0;
}

pub fn validateData(gpa: Allocator, data: Data) error{ InvalidHotfixMetadata, OutOfMemory }!void {
    if (data.client_version.len == 0 or data.client_version.len > 64 or profile.hasUnsafeChars(data.client_version)) {
        return error.InvalidHotfixMetadata;
    }
    try profile.validateCdnConfig(gpa, data.cdn());
    if (data.audio_overlay) |ov| try profile.validateAudioOverlay(ov);
}

const UpstreamZon = struct {
    version: struct {
        tag: []const u8,
        hotfix: profile.CdnConfig,
        audio_overlay: ?profile.AudioOverlayProfile = null,
    },
};

const GatewayJson = struct {
    client_version: ?[]const u8 = null,
    version: ?[]const u8 = null,
    cdn_conf_ext: profile.CdnConfig,
    audio_overlay: ?profile.AudioOverlayProfile = null,
};

const FlatJson = struct {
    client_version: ?[]const u8 = null,
    version: ?[]const u8 = null,
    design_data: profile.DesignData,
    game_res: profile.GameRes,
    silence_data: profile.SilenceData,
    audio_overlay: ?profile.AudioOverlayProfile = null,
};

/// Parses Pyrois `hotfix.zon`, upstream `zigie.zon`/`cecilia.zon`, or plaintext JSON
/// (`cdn_conf_ext` gateway JSON or flat JSON) and validates every field once at entry.
pub fn parseSource(gpa: Allocator, raw_bytes: []const u8) error{ InvalidHotfixFormat, InvalidHotfixMetadata, OutOfMemory }!Document {
    if (raw_bytes.len == 0 or raw_bytes.len > max_source_bytes) return error.InvalidHotfixFormat;
    var trimmed = raw_bytes;
    if (std.mem.startsWith(u8, trimmed, "\xef\xbb\xbf")) trimmed = trimmed[3..];
    trimmed = std.mem.trim(u8, trimmed, " \t\r\n");
    if (trimmed.len == 0) return error.InvalidHotfixFormat;

    var arena = std.heap.ArenaAllocator.init(gpa);
    errdefer arena.deinit();
    const a = arena.allocator();

    if (trimmed[0] == '{') {
        if (std.json.parseFromSliceLeaky(GatewayJson, a, trimmed, .{ .ignore_unknown_fields = true, .allocate = .alloc_always })) |gw| {
            const explicit_ver = gw.client_version orelse gw.version;
            const data: Data = .{
                .client_version = explicit_ver orelse profile.version,
                .design_data = gw.cdn_conf_ext.design_data,
                .game_res = gw.cdn_conf_ext.game_res,
                .silence_data = gw.cdn_conf_ext.silence_data,
                .audio_overlay = gw.audio_overlay,
            };
            try validateData(gpa, data);
            return .{
                .arena = arena,
                .data = data,
                .format = .gateway_json,
                .version_inferred = explicit_ver == null,
            };
        } else |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => {},
        }
        if (std.json.parseFromSliceLeaky(FlatJson, a, trimmed, .{ .ignore_unknown_fields = true, .allocate = .alloc_always })) |flat| {
            const explicit_ver = flat.client_version orelse flat.version;
            const data: Data = .{
                .client_version = explicit_ver orelse profile.version,
                .design_data = flat.design_data,
                .game_res = flat.game_res,
                .silence_data = flat.silence_data,
                .audio_overlay = flat.audio_overlay,
            };
            try validateData(gpa, data);
            return .{
                .arena = arena,
                .data = data,
                .format = .hotfix_json,
                .version_inferred = explicit_ver == null,
            };
        } else |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return error.InvalidHotfixFormat,
        }
    }

    const zsource = try a.dupeSentinel(u8, trimmed, 0);
    var diag: std.zon.parse.Diagnostics = undefined;
    if (std.zon.parse.fromSlice(Data, .{
        .gpa = gpa,
        .arena = a,
        .source = zsource,
        .diagnostics = &diag,
        .ignore_unknown_fields = false,
    })) |native| {
        try validateData(gpa, native);
        return .{ .arena = arena, .data = native, .format = .pyrois_zon };
    } else |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.ParseZon => {},
    }

    if (std.zon.parse.fromSlice(UpstreamZon, .{
        .gpa = gpa,
        .arena = a,
        .source = zsource,
        .diagnostics = &diag,
        .ignore_unknown_fields = true,
    })) |up| {
        const data: Data = .{
            .client_version = up.version.tag,
            .design_data = up.version.hotfix.design_data,
            .game_res = up.version.hotfix.game_res,
            .silence_data = up.version.hotfix.silence_data,
            .audio_overlay = up.version.audio_overlay,
        };
        try validateData(gpa, data);
        return .{ .arena = arena, .data = data, .format = .upstream_zon };
    } else |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.ParseZon => return error.InvalidHotfixFormat,
    }
}

pub fn loadFile(gpa: Allocator, io: std.Io, path: []const u8) !Document {
    if (path.len == 0) return error.InvalidHotfixPath;
    const raw = if (std.fs.path.isAbsolute(path)) blk: {
        const parent = std.fs.path.dirname(path) orelse return error.InvalidHotfixPath;
        const base = std.fs.path.basename(path);
        var dir = try std.Io.Dir.openDirAbsolute(io, parent, .{});
        defer dir.close(io);
        break :blk try dir.readFileAlloc(io, base, gpa, .limited(max_source_bytes));
    } else try std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(max_source_bytes));
    defer gpa.free(raw);
    return try parseSource(gpa, raw);
}

pub fn saveFile(gpa: Allocator, io: std.Io, path: []const u8, data: Data) !void {
    if (path.len == 0) return error.InvalidHotfixPath;
    try validateData(gpa, data);
    var out = std.Io.Writer.Allocating.init(gpa);
    defer out.deinit();
    try std.zon.stringify.serialize(data, .{}, &out.writer);
    try out.writer.writeByte('\n');
    if (out.written().len > max_saved_bytes) return error.HotfixTooLarge;

    const cwd = try std.process.currentPathAlloc(io, gpa);
    defer gpa.free(cwd);
    const absolute = try std.fs.path.resolve(gpa, &.{ cwd, path });
    defer gpa.free(absolute);
    var atomic = try std.Io.Dir.cwd().createFileAtomic(io, absolute, .{ .replace = true });
    defer atomic.deinit(io);
    try atomic.file.writePositionalAll(io, out.written(), 0);
    try Store.commitAtomic(io, &atomic, .{ .replace = true, .sync = true });
}

pub fn removeFile(io: std.Io, path: []const u8) !bool {
    if (path.len == 0) return false;
    std.Io.Dir.cwd().deleteFile(io, path) catch |err| switch (err) {
        error.FileNotFound => return false,
        else => return err,
    };
    return true;
}

/// Builds a merged `Data` for saving. When `apply_audio_overlay` is false, any existing
/// custom `audio_overlay` is preserved untouched so users can update game hotfixes while
/// keeping their older audio overlay source.
pub fn mergeForApply(
    incoming: Data,
    existing: ?Data,
    apply_game_hotfix: bool,
    apply_audio_overlay: bool,
) Data {
    const base_cdn = if (apply_game_hotfix)
        incoming.cdn()
    else if (existing) |ex|
        ex.cdn()
    else
        profile.cdn;
    const base_overlay: ?profile.AudioOverlayProfile = if (apply_audio_overlay)
        incoming.audio_overlay
    else if (existing) |ex|
        ex.audio_overlay
    else
        null;
    // Normalize last_revision_original to null when saving merged custom overlays unless
    // explicitly distinct, so Dispatch automatically tracks the active game_res output segment.
    var normalized_overlay = base_overlay;
    if (apply_audio_overlay) {
        if (normalized_overlay) |*ov| ov.last_revision_original = null;
    }
    return .{
        .client_version = profile.version,
        .design_data = base_cdn.design_data,
        .game_res = base_cdn.game_res,
        .silence_data = base_cdn.silence_data,
        .audio_overlay = normalized_overlay,
    };
}

/// Loads and resolves the effective hotfix configuration for server startup or inspection.
/// Missing auto-detected `hotfix.zon` silently uses built-in defaults; an explicit `hotfix_path`
/// that does not exist returns `error.FileNotFound`; a mismatched `client_version` safely falls
/// back to built-in defaults while recording `.fallback_version_mismatch`.
pub fn resolveEffective(gpa: Allocator, io: std.Io, hotfix_path: []const u8, explicit: bool) !Effective {
    var doc = loadFile(gpa, io, hotfix_path) catch |err| switch (err) {
        error.FileNotFound => {
            if (explicit) return error.FileNotFound;
            return .{};
        },
        else => return err,
    };
    if (!doc.data.versionMatches()) {
        const mismatched = doc.data.client_version;
        return .{
            .document = doc,
            .source = .fallback_version_mismatch,
            .cdn = profile.cdn,
            .custom_overlay = null,
            .external_version = mismatched,
        };
    }
    return .{
        .document = doc,
        .source = .external,
        .cdn = doc.data.cdn(),
        .custom_overlay = doc.data.audio_overlay,
        .external_version = doc.data.client_version,
    };
}

pub fn isLoopbackUrl(url: []const u8) bool {
    const uri = std.Uri.parse(url) catch return false;
    const host_comp = uri.host orelse return false;
    const raw = switch (host_comp) {
        .raw => |s| s,
        .percent_encoded => |s| s,
    };
    return isLoopbackHost(raw);
}

/// Normalizes an `HTTP_PROXY` / `HTTPS_PROXY` environment variable value into a
/// WinHTTP `host:port` named-proxy string. Ignores unsupported schemes (such as `socks5://`).
pub fn normalizeEnvProxyForWinHttp(gpa: Allocator, raw: []const u8) ?[]u8 {
    const trimmed = std.mem.trim(u8, raw, " \t\r\n");
    if (trimmed.len == 0) return null;
    var prefixed_buf: [256]u8 = undefined;
    const candidate = if (std.mem.find(u8, trimmed, "://") != null)
        trimmed
    else
        std.fmt.bufPrint(&prefixed_buf, "http://{s}", .{trimmed}) catch return null;
    const uri = std.Uri.parse(candidate) catch return null;
    const is_https = if (std.ascii.eqlIgnoreCase(uri.scheme, "https"))
        true
    else if (std.ascii.eqlIgnoreCase(uri.scheme, "http"))
        false
    else
        return null;
    const host_comp = uri.host orelse return null;
    const host = switch (host_comp) {
        .raw => |s| s,
        .percent_encoded => |s| s,
    };
    if (host.len == 0 or profile.hasUnsafeChars(host)) return null;
    const port: u16 = uri.port orelse if (is_https) 443 else 80;
    if (std.mem.findScalar(u8, host, ':') != null and host[0] != '[') {
        return gpa.print("[{s}]:{d}", .{ host, port }) catch null;
    }
    return gpa.print("{s}:{d}", .{ host, port }) catch null;
}

const winhttp = struct {
    const HINTERNET = *anyopaque;
    const ACCESS_TYPE_DEFAULT_PROXY: u32 = 0;
    const ACCESS_TYPE_NO_PROXY: u32 = 1;
    const ACCESS_TYPE_NAMED_PROXY: u32 = 3;
    const ACCESS_TYPE_AUTOMATIC_PROXY: u32 = 4;
    const FLAG_SECURE: u32 = 0x00800000;
    const QUERY_STATUS_CODE: u32 = 19;
    const QUERY_FLAG_NUMBER: u32 = 0x20000000;
    const OPTION_REDIRECT_POLICY: u32 = 88;
    const OPTION_REDIRECT_POLICY_DISALLOW_HTTPS_TO_HTTP: u32 = 1;
    const OPTION_DECOMPRESSION: u32 = 118;
    const DECOMPRESSION_FLAG_GZIP: u32 = 0x00000001;
    const DECOMPRESSION_FLAG_DEFLATE: u32 = 0x00000002;

    extern "winhttp" fn WinHttpOpen(
        pszAgentW: ?[*:0]const u16,
        dwAccessType: u32,
        pszProxyW: ?[*:0]const u16,
        pszProxyBypassW: ?[*:0]const u16,
        dwFlags: u32,
    ) callconv(.winapi) ?HINTERNET;

    extern "winhttp" fn WinHttpSetTimeouts(
        hInternet: HINTERNET,
        nResolveTimeout: i32,
        nConnectTimeout: i32,
        nSendTimeout: i32,
        nReceiveTimeout: i32,
    ) callconv(.winapi) i32;

    extern "winhttp" fn WinHttpConnect(
        hSession: HINTERNET,
        pswzServerName: [*:0]const u16,
        nServerPort: u16,
        dwReserved: u32,
    ) callconv(.winapi) ?HINTERNET;

    extern "winhttp" fn WinHttpOpenRequest(
        hConnect: HINTERNET,
        pwszVerb: ?[*:0]const u16,
        pwszObjectName: ?[*:0]const u16,
        pwszVersion: ?[*:0]const u16,
        pwszReferrer: ?[*:0]const u16,
        ppwszAcceptTypes: ?[*]?[*:0]const u16,
        dwFlags: u32,
    ) callconv(.winapi) ?HINTERNET;

    extern "winhttp" fn WinHttpSetOption(
        hInternet: ?HINTERNET,
        dwOption: u32,
        lpBuffer: ?*const anyopaque,
        dwBufferLength: u32,
    ) callconv(.winapi) i32;

    extern "winhttp" fn WinHttpSendRequest(
        hRequest: HINTERNET,
        lpszHeaders: ?[*:0]const u16,
        dwHeadersLength: u32,
        lpOptional: ?*const anyopaque,
        dwOptionalLength: u32,
        dwTotalLength: u32,
        dwContext: usize,
    ) callconv(.winapi) i32;

    extern "winhttp" fn WinHttpReceiveResponse(
        hRequest: HINTERNET,
        lpReserved: ?*anyopaque,
    ) callconv(.winapi) i32;

    extern "winhttp" fn WinHttpQueryHeaders(
        hRequest: HINTERNET,
        dwInfoLevel: u32,
        pwszName: ?[*:0]const u16,
        lpBuffer: ?*anyopaque,
        lpdwBufferLength: *u32,
        lpdwIndex: ?*u32,
    ) callconv(.winapi) i32;

    extern "winhttp" fn WinHttpReadData(
        hRequest: HINTERNET,
        lpBuffer: *anyopaque,
        dwNumberOfBytesToRead: u32,
        lpdwNumberOfBytesRead: *u32,
    ) callconv(.winapi) i32;

    extern "winhttp" fn WinHttpCloseHandle(hInternet: HINTERNET) callconv(.winapi) i32;
};

extern "kernel32" fn GetEnvironmentVariableW(
    lpName: [*:0]const u16,
    lpBuffer: ?[*]u16,
    nSize: u32,
) callconv(.winapi) u32;

fn mapWinHttpError() anyerror {
    return switch (@backingInt(std.os.windows.GetLastError())) {
        12002 => error.HttpTimeout,
        12007 => error.UnknownHostName,
        12029 => error.ConnectionRefused,
        12030, 12031 => error.ConnectionResetByPeer,
        12037, 12038, 12044, 12045, 12157, 12175 => error.TlsFailure,
        12152 => error.InvalidHttpResponse,
        else => error.HttpRequestFailed,
    };
}

fn resolveEnvProxyForWinHttp(gpa: Allocator, is_https: bool) ?[]u8 {
    if (builtin.target.os.tag != .windows) return null;
    const keys: []const [*:0]const u16 = if (is_https)
        &.{
            std.unicode.utf8ToUtf16LeStringLiteral("HTTPS_PROXY"),
            std.unicode.utf8ToUtf16LeStringLiteral("ALL_PROXY"),
        }
    else
        &.{
            std.unicode.utf8ToUtf16LeStringLiteral("HTTP_PROXY"),
            std.unicode.utf8ToUtf16LeStringLiteral("ALL_PROXY"),
        };
    var wide_buf: [512]u16 = undefined;
    var utf8_buf: [1024]u8 = undefined;
    for (keys) |key| {
        const len = GetEnvironmentVariableW(key, &wide_buf, wide_buf.len);
        if (len == 0 or len >= wide_buf.len) continue;
        const utf8_len = std.unicode.utf16LeToUtf8(&utf8_buf, wide_buf[0..len]) catch continue;
        if (normalizeEnvProxyForWinHttp(gpa, utf8_buf[0..utf8_len])) |normalized| return normalized;
    }
    return null;
}

fn isLoopbackHost(host_slice: []const u8) bool {
    return std.ascii.eqlIgnoreCase(host_slice, "localhost") or
        std.mem.eql(u8, host_slice, "127.0.0.1") or
        std.mem.eql(u8, host_slice, "::1") or
        std.mem.eql(u8, host_slice, "[::1]");
}

fn mapWinHttpOrCancelled(io: std.Io, cancel: ?*CancelControl) anyerror {
    if (cancel) |c| if (c.isCancelled(io)) return error.Cancelled;
    return mapWinHttpError();
}

fn remainingBudgetMs(io: std.Io, deadline_ms: ?i64) ?i64 {
    const dl = deadline_ms orelse return null;
    return dl - std.Io.Clock.awake.now(io).toMilliseconds();
}

fn clampTimeout(orig: i32, remaining: ?i64) i32 {
    const rem = remaining orelse return orig;
    if (rem <= 0) return 1;
    const capped: i32 = @intCast(@min(rem, std.math.maxInt(i32)));
    return @max(@as(i32, 1), @min(orig, capped));
}

fn httpGetBytes(
    gpa: Allocator,
    io: std.Io,
    url: []const u8,
    max_bytes: usize,
    timeouts: HttpTimeouts,
    diag: ?*FetchDiagnostics,
    deadline_ms: ?i64,
    cancel: ?*CancelControl,
) ![]u8 {
    if (diag) |d| d.* = .{};
    if (cancel) |c| if (c.isCancelled(io)) return error.Cancelled;
    if (remainingBudgetMs(io, deadline_ms)) |rem| if (rem <= 0) return error.HttpTimeout;
    const trimmed_url = std.mem.trim(u8, url, " \t\r\n");
    if (!profile.isValidHttpUrl(trimmed_url)) return error.InvalidHotfixUrl;

    if (builtin.target.os.tag != .windows) return error.UnsupportedPlatform;

    const uri = std.Uri.parse(trimmed_url) catch return error.InvalidHotfixUrl;
    const is_https = std.ascii.eqlIgnoreCase(uri.scheme, "https");
    const host_comp = uri.host orelse return error.InvalidHotfixUrl;
    const host_slice = switch (host_comp) {
        .raw => |s| s,
        .percent_encoded => |s| s,
    };
    if (host_slice.len == 0) return error.InvalidHotfixUrl;
    const port: u16 = uri.port orelse if (is_https) 443 else 80;

    const path_slice = switch (uri.path) {
        .raw => |s| s,
        .percent_encoded => |s| s,
    };
    const query_slice: ?[]const u8 = if (uri.query) |q| switch (q) {
        .raw => |s| s,
        .percent_encoded => |s| s,
    } else null;

    const object_utf8 = if (query_slice) |q|
        try gpa.print("{s}?{s}", .{ if (path_slice.len == 0) "/" else path_slice, q })
    else
        try gpa.dupe(u8, if (path_slice.len == 0) "/" else path_slice);
    defer gpa.free(object_utf8);

    const agent_w = comptime std.unicode.utf8ToUtf16LeStringLiteral("Pyrois/" ++ release.version);
    const bypass_w = comptime std.unicode.utf8ToUtf16LeStringLiteral("<local>");
    const get_w = comptime std.unicode.utf8ToUtf16LeStringLiteral("GET");
    const headers_w = comptime std.unicode.utf8ToUtf16LeStringLiteral("Accept: text/plain, application/json, */*\r\n");

    const host_w = try std.unicode.utf8ToUtf16LeAllocZ(gpa, host_slice);
    defer gpa.free(host_w);
    const object_w = try std.unicode.utf8ToUtf16LeAllocZ(gpa, object_utf8);
    defer gpa.free(object_w);

    const loopback = isLoopbackHost(host_slice);
    const env_proxy = if (loopback) null else resolveEnvProxyForWinHttp(gpa, is_https);
    defer if (env_proxy) |p| gpa.free(p);
    const proxy_w: ?[:0]u16 = if (env_proxy) |p| try std.unicode.utf8ToUtf16LeAllocZ(gpa, p) else null;
    defer if (proxy_w) |pw| gpa.free(pw);

    if (cancel) |c| if (c.isCancelled(io)) return error.Cancelled;
    const rem_before_open = remainingBudgetMs(io, deadline_ms);
    if (rem_before_open) |rem| if (rem <= 0) return error.HttpTimeout;

    const session = if (loopback)
        winhttp.WinHttpOpen(agent_w, winhttp.ACCESS_TYPE_NO_PROXY, null, null, 0)
    else if (proxy_w) |pw|
        winhttp.WinHttpOpen(agent_w, winhttp.ACCESS_TYPE_NAMED_PROXY, pw.ptr, bypass_w, 0)
    else
        winhttp.WinHttpOpen(agent_w, winhttp.ACCESS_TYPE_AUTOMATIC_PROXY, null, null, 0) orelse
            winhttp.WinHttpOpen(agent_w, winhttp.ACCESS_TYPE_DEFAULT_PROXY, null, null, 0);
    const h_session = session orelse return mapWinHttpOrCancelled(io, cancel);
    defer _ = winhttp.WinHttpCloseHandle(h_session);

    _ = winhttp.WinHttpSetTimeouts(
        h_session,
        clampTimeout(timeouts.resolve_ms, rem_before_open),
        clampTimeout(timeouts.connect_ms, rem_before_open),
        clampTimeout(timeouts.send_ms, rem_before_open),
        clampTimeout(timeouts.receive_ms, rem_before_open),
    );

    const h_connect = winhttp.WinHttpConnect(h_session, host_w.ptr, port, 0) orelse return mapWinHttpOrCancelled(io, cancel);
    defer _ = winhttp.WinHttpCloseHandle(h_connect);

    const flags: u32 = if (is_https) winhttp.FLAG_SECURE else 0;
    const h_request = winhttp.WinHttpOpenRequest(h_connect, get_w, object_w.ptr, null, null, null, flags) orelse return mapWinHttpOrCancelled(io, cancel);
    if (cancel) |c| {
        try c.registerRequest(io, h_request);
    }
    defer if (cancel) |c| c.releaseRequest(io) else {
        _ = winhttp.WinHttpCloseHandle(h_request);
    };

    var decomp: u32 = winhttp.DECOMPRESSION_FLAG_GZIP | winhttp.DECOMPRESSION_FLAG_DEFLATE;
    _ = winhttp.WinHttpSetOption(h_request, winhttp.OPTION_DECOMPRESSION, &decomp, @sizeOf(u32));
    var redirect_policy: u32 = winhttp.OPTION_REDIRECT_POLICY_DISALLOW_HTTPS_TO_HTTP;
    if (winhttp.WinHttpSetOption(h_request, winhttp.OPTION_REDIRECT_POLICY, &redirect_policy, @sizeOf(u32)) == 0) {
        return mapWinHttpOrCancelled(io, cancel);
    }

    if (winhttp.WinHttpSendRequest(h_request, headers_w, @intCast(headers_w.len), null, 0, 0, 0) == 0) {
        return mapWinHttpOrCancelled(io, cancel);
    }
    if (winhttp.WinHttpReceiveResponse(h_request, null) == 0) {
        return mapWinHttpOrCancelled(io, cancel);
    }

    var status_code: u32 = 0;
    var status_size: u32 = @sizeOf(u32);
    if (winhttp.WinHttpQueryHeaders(
        h_request,
        winhttp.QUERY_STATUS_CODE | winhttp.QUERY_FLAG_NUMBER,
        null,
        &status_code,
        &status_size,
        null,
    ) == 0) {
        return mapWinHttpOrCancelled(io, cancel);
    }
    if (diag) |d| d.http_status = @intCast(@min(status_code, std.math.maxInt(u16)));
    if (status_code != 200) return error.HttpStatusNotOk;

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    var chunk: [8192]u8 = undefined;
    while (true) {
        if (cancel) |c| if (c.isCancelled(io)) return error.Cancelled;
        if (remainingBudgetMs(io, deadline_ms)) |rem| if (rem <= 0) return error.HttpTimeout;
        var read_now: u32 = 0;
        if (winhttp.WinHttpReadData(h_request, &chunk, @intCast(chunk.len), &read_now) == 0) {
            return mapWinHttpOrCancelled(io, cancel);
        }
        if (read_now == 0) break;
        const slice = chunk[0..read_now];
        if (out.items.len + slice.len > max_bytes) return error.ResponseTooLarge;
        try out.appendSlice(gpa, slice);
    }
    return try out.toOwnedSlice(gpa);
}

fn fetchRemoteWithTimeouts(
    gpa: Allocator,
    io: std.Io,
    url: []const u8,
    timeouts: HttpTimeouts,
    diag: ?*FetchDiagnostics,
    deadline_ms: ?i64,
    cancel: ?*CancelControl,
) !Document {
    const body = try httpGetBytes(gpa, io, url, max_source_bytes, timeouts, diag, deadline_ms, cancel);
    defer gpa.free(body);
    return try parseSource(gpa, body);
}

/// Manual, user-initiated read-only HTTP(S) fetch of a hotfix configuration URL.
/// Never writes to disk; caller applies explicitly via `saveFile`.
pub fn fetchRemote(gpa: Allocator, io: std.Io, url: []const u8, diag: ?*FetchDiagnostics) !Document {
    const timeouts: HttpTimeouts = .{};
    const deadline_ms: ?i64 = if (timeouts.total_budget_ms > 0)
        std.Io.Clock.awake.now(io).toMilliseconds() + timeouts.total_budget_ms
    else
        null;
    return try fetchRemoteWithTimeouts(gpa, io, url, timeouts, diag, deadline_ms, null);
}

/// Tries each URL in order and returns the first valid hotfix manifest.
/// When `require_official_hosts` is true (used for built-in public mirrors), any manifest whose
/// CDN URLs point outside official HoYoverse CDN hosts, lacks an explicit client version, or whose
/// revisions/URL segments are stale/inconsistent relative to `max(RevisionBaseline.builtin, baseline)`
/// is rejected and skipped.
pub fn checkUrlList(
    gpa: Allocator,
    io: std.Io,
    urls: []const []const u8,
    require_official_hosts: bool,
    timeouts: HttpTimeouts,
    baseline: ?RevisionBaseline,
) UpdateCheckResult {
    return checkUrlListWithCancel(gpa, io, urls, require_official_hosts, timeouts, baseline, null);
}

pub fn checkUrlListWithCancel(
    gpa: Allocator,
    io: std.Io,
    urls: []const []const u8,
    require_official_hosts: bool,
    timeouts: HttpTimeouts,
    baseline: ?RevisionBaseline,
    cancel: ?*CancelControl,
) UpdateCheckResult {
    var result: UpdateCheckResult = .{};
    var stashed_mismatch: ?Document = null;
    var stashed_mismatch_url: ?[]const u8 = null;
    defer if (stashed_mismatch) |*doc| doc.deinit();

    const floor = if (baseline) |b| RevisionBaseline.builtin.mergedMax(b) else RevisionBaseline.builtin;
    const deadline_ms: ?i64 = if (timeouts.total_budget_ms > 0)
        std.Io.Clock.awake.now(io).toMilliseconds() + timeouts.total_budget_ms
    else
        null;

    for (urls) |url| {
        if (cancel) |c| if (c.isCancelled(io)) {
            result.manifest_err = error.Cancelled;
            result.manifest_http_status = null;
            return result;
        };
        if (remainingBudgetMs(io, deadline_ms)) |rem| if (rem <= 0) {
            if (stashed_mismatch == null) {
                result.manifest_err = error.HttpTimeout;
                result.manifest_http_status = null;
            }
            break;
        };
        var diag: FetchDiagnostics = .{};
        if (fetchRemoteWithTimeouts(gpa, io, url, timeouts, &diag, deadline_ms, cancel)) |doc| {
            var owned = doc;
            if (require_official_hosts) {
                if (owned.version_inferred) {
                    owned.deinit();
                    result.manifest_err = error.MissingClientVersion;
                    result.manifest_http_status = null;
                    continue;
                }
                profile.validateOfficialCdnHosts(owned.data.cdn(), owned.data.audio_overlay) catch |err| {
                    owned.deinit();
                    result.manifest_err = err;
                    result.manifest_http_status = null;
                    continue;
                };
            }
            if (!owned.data.versionMatches()) {
                if (stashed_mismatch == null) {
                    stashed_mismatch = owned;
                    stashed_mismatch_url = url;
                } else {
                    owned.deinit();
                }
                continue;
            }
            if (require_official_hosts and detectDowngrade(owned.data, floor, true) != null) {
                owned.deinit();
                result.manifest_err = error.StaleHotfixRevision;
                result.manifest_http_status = null;
                continue;
            }
            result.manifest = owned;
            result.manifest_err = null;
            result.manifest_http_status = 200;
            result.source_url = url;
            return result;
        } else |err| {
            if (err == error.Cancelled) {
                result.manifest_err = error.Cancelled;
                result.manifest_http_status = null;
                return result;
            }
            result.manifest_err = err;
            result.manifest_http_status = diag.http_status;
        }
    }
    if (stashed_mismatch) |doc| {
        stashed_mismatch = null;
        result.manifest = doc;
        result.manifest_err = null;
        result.manifest_http_status = 200;
        result.source_url = stashed_mismatch_url;
    }
    return result;
}

/// Performs a manual read-only check against either a custom URL (if provided) or the
/// built-in Pyrois repository hotfix mirrors (`profile.default_hotfix_urls`).
pub fn checkUpdates(
    gpa: Allocator,
    io: std.Io,
    custom_url_opt: ?[]const u8,
    baseline: ?RevisionBaseline,
) UpdateCheckResult {
    return checkUpdatesWithCancel(gpa, io, custom_url_opt, baseline, null);
}

pub fn checkUpdatesWithCancel(
    gpa: Allocator,
    io: std.Io,
    custom_url_opt: ?[]const u8,
    baseline: ?RevisionBaseline,
    cancel: ?*CancelControl,
) UpdateCheckResult {
    if (custom_url_opt) |u| {
        const trimmed = std.mem.trim(u8, u, " \t\r\n");
        if (trimmed.len != 0) {
            return checkUrlListWithCancel(gpa, io, &.{trimmed}, false, .{}, null, cancel);
        }
    }
    return checkUrlListWithCancel(gpa, io, &profile.default_hotfix_urls, true, mirror_timeouts, baseline, cancel);
}
