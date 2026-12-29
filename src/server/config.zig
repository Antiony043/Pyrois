const std = @import("std");
const game = @import("game");
const Store = @import("store");
const profile = @import("profile.zig");
const Config = @This();

arena: std.heap.ArenaAllocator,
data_dir: []const u8,
assets_dir: []const u8,
keys_path: ?[]const u8 = null,
client_secret_path: ?[]const u8 = null,
hotfix_path: []const u8,
hotfix_path_explicit: bool = false,
audio_overlay_mode: profile.AudioOverlayMode = .off,
audio_overlay_explicit: bool = false,
legacy_audio_3_3_fallback: bool = false,
training_override: game.Training.TrainingOverride = .none,
practice_override: game.Hadal.PracticeOverride = .none,

pub const Paths = struct {
    data_dir: []const u8 = "data",
    assets_dir: []const u8 = profile.default_assets_dir,
    keys_path: ?[]const u8 = null,
    client_secret_path: ?[]const u8 = null,
    hotfix_path: ?[]const u8 = null,
    audio_overlay_mode: profile.AudioOverlayMode = .off,
    training_override: game.Training.TrainingOverride = .none,
    practice_override: game.Hadal.PracticeOverride = .none,

    fn validate(paths: Paths, base: []const u8) !void {
        try validatePath(base, paths.data_dir);
        try validatePath(base, paths.assets_dir);
        if (paths.keys_path) |path| try validatePath(base, path);
        if (paths.client_secret_path) |path| try validatePath(base, path);
        if (paths.hotfix_path) |path| try validatePath(base, path);
        switch (paths.training_override) {
            .none => {},
            .combat_pause => |cp| _ = try cp.questId(),
        }
        switch (paths.practice_override) {
            .none => {},
            .target => |target| {
                if (target.zone_id == 0 or target.layer_index == 0) return error.InvalidPracticeOverride;
            },
        }
    }
};

const DiskTrainingOverride = union(enum) {
    none,
    combat_pause: game.Training.CombatPause,
    boss_duel: struct { quest_id: u32 = 0 },
};

const DiskAudioOverlayMode = enum {
    keep_current,
    latest,
    off,
    // Backwards-compatible aliases from earlier config revisions.
    default,
    legacy_3_3,
    custom,

    fn toMode(self: DiskAudioOverlayMode) profile.AudioOverlayMode {
        return switch (self) {
            .keep_current, .legacy_3_3 => .keep_current,
            .latest, .default, .custom => .latest,
            .off => .off,
        };
    }

    fn fromMode(mode: profile.AudioOverlayMode) DiskAudioOverlayMode {
        return switch (mode) {
            .keep_current => .keep_current,
            .latest => .latest,
            .off => .off,
        };
    }
};

const DiskPaths = struct {
    data_dir: []const u8 = "data",
    assets_dir: []const u8 = profile.default_assets_dir,
    keys_path: ?[]const u8 = null,
    client_secret_path: ?[]const u8 = null,
    hotfix_path: ?[]const u8 = null,
    audio_overlay: bool = false,
    audio_overlay_mode: ?DiskAudioOverlayMode = null,
    training_override: DiskTrainingOverride = .none,
    practice_override: game.Hadal.PracticeOverride = .none,
};

const SavedPaths = struct {
    data_dir: []const u8 = "data",
    assets_dir: []const u8 = profile.default_assets_dir,
    keys_path: ?[]const u8 = null,
    client_secret_path: ?[]const u8 = null,
    hotfix_path: ?[]const u8 = null,
    audio_overlay: bool = false,
    audio_overlay_mode: ?DiskAudioOverlayMode = null,
    training_override: game.Training.TrainingOverride = .none,
    practice_override: game.Hadal.PracticeOverride = .none,
};

fn validatePath(base: []const u8, path: []const u8) !void {
    if (path.len == 0) return error.EmptyConfigurationPath;
    if (std.mem.indexOfScalar(u8, path, 0) != null) return error.InvalidConfigurationPath;
    // D:folder depends on a drive-specific working directory. Only the base
    // drive is known when resolving paths without consulting process state.
    const parsed = std.fs.path.parsePathWindows(u8, path);
    if (parsed.kind == .drive_relative and !std.ascii.startsWithIgnoreCase(base, parsed.root))
        return error.UnresolvedDriveRelativePath;
}

pub const Document = struct {
    arena: std.heap.ArenaAllocator,
    paths: Paths,
    audio_overlay_explicit: bool = false,
    legacy_audio_3_3_fallback: bool = false,

    pub fn deinit(document: *Document) void {
        document.arena.deinit();
        document.* = undefined;
    }
};

/// Read only path strings. Unknown fields are rejected so editing cannot lose them.
pub fn readDocument(gpa: std.mem.Allocator, io: std.Io, path: []const u8) !Document {
    if (path.len == 0) return error.EmptyConfigurationPath;
    var arena = std.heap.ArenaAllocator.init(gpa);
    errdefer arena.deinit();
    const source = try std.Io.Dir.cwd().readFileAllocOptions(io, path, arena.allocator(), .limited(16 * 1024 + 1), .of(u8), 0);
    if (source.len > 16 * 1024) return error.StreamTooLong;
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    const disk = try std.zon.parse.fromSlice(DiskPaths, .{ .gpa = gpa, .arena = arena.allocator(), .source = source, .diagnostics = &diagnostics });
    const audio_overlay_explicit = disk.audio_overlay_mode != null or disk.audio_overlay;
    const legacy_audio_3_3_fallback = disk.audio_overlay_mode != null and disk.audio_overlay_mode.? == .legacy_3_3;
    const overlay_mode: profile.AudioOverlayMode = if (disk.audio_overlay_mode) |m|
        m.toMode()
    else if (disk.audio_overlay)
        .latest
    else
        .off;
    var paths: Paths = .{
        .data_dir = disk.data_dir,
        .assets_dir = disk.assets_dir,
        .keys_path = disk.keys_path,
        .client_secret_path = disk.client_secret_path,
        .hotfix_path = disk.hotfix_path,
        .audio_overlay_mode = overlay_mode,
        .training_override = switch (disk.training_override) {
            .none, .boss_duel => .none,
            .combat_pause => |cp| .{ .combat_pause = cp },
        },
        .practice_override = disk.practice_override,
    };
    // Migrate legacy 3.4.2 / 3.4.3 / 3.4.5 / 3.5.0 default asset paths to profile.default_assets_dir.
    if (profile.isLegacyAssetsDir(paths.assets_dir)) {
        paths.assets_dir = profile.default_assets_dir;
    }
    return .{
        .arena = arena,
        .paths = paths,
        .audio_overlay_explicit = audio_overlay_explicit,
        .legacy_audio_3_3_fallback = legacy_audio_3_3_fallback,
    };
}

pub const SaveOptions = struct {
    /// When true, `paths.audio_overlay_mode` was explicitly set by the caller:
    /// writes an explicit `audio_overlay_mode` and exits any legacy `.legacy_3_3` alias.
    /// When false, preserves an existing `.legacy_3_3` alias (if mode stays `.keep_current`)
    /// and preserves an unset `audio_overlay_explicit == false` state (if mode stays `.off`).
    explicit_audio_overlay: bool = false,
};

/// Explicit path-only save. A malformed/unknown existing file is never replaced.
pub fn savePaths(gpa: std.mem.Allocator, io: std.Io, path: []const u8, paths: Paths) !void {
    return savePathsWithOptions(gpa, io, path, paths, .{});
}

pub fn savePathsWithOptions(gpa: std.mem.Allocator, io: std.Io, path: []const u8, paths: Paths, options: SaveOptions) !void {
    const cwd = try std.process.currentPathAlloc(io, gpa);
    defer gpa.free(cwd);
    try validatePath(cwd, path);
    const absolute = try std.fs.path.resolve(gpa, &.{ cwd, path });
    defer gpa.free(absolute);
    try paths.validate(absolute);
    var existing: ?Document = readDocument(gpa, io, absolute) catch |err| switch (err) {
        error.FileNotFound => null,
        else => return err,
    };
    defer if (existing) |*document| document.deinit();
    const disk_audio_mode: ?DiskAudioOverlayMode = if (options.explicit_audio_overlay or existing == null)
        DiskAudioOverlayMode.fromMode(paths.audio_overlay_mode)
    else if (existing.?.legacy_audio_3_3_fallback and paths.audio_overlay_mode == .keep_current)
        .legacy_3_3
    else if (!existing.?.audio_overlay_explicit and paths.audio_overlay_mode == .off)
        null
    else
        DiskAudioOverlayMode.fromMode(paths.audio_overlay_mode);
    const saved: SavedPaths = .{
        .data_dir = paths.data_dir,
        .assets_dir = paths.assets_dir,
        .keys_path = paths.keys_path,
        .client_secret_path = paths.client_secret_path,
        .hotfix_path = paths.hotfix_path,
        .audio_overlay = paths.audio_overlay_mode != .off,
        .audio_overlay_mode = disk_audio_mode,
        .training_override = paths.training_override,
        .practice_override = paths.practice_override,
    };
    var bytes = std.Io.Writer.Allocating.init(gpa);
    defer bytes.deinit();
    try std.zon.stringify.serialize(saved, .{}, &bytes.writer);
    try bytes.writer.writeByte('\n');
    if (bytes.written().len > 16 * 1024) return error.ConfigurationTooLarge;
    var atomic = try std.Io.Dir.cwd().createFileAtomic(io, absolute, .{ .replace = existing != null });
    defer atomic.deinit(io);
    try atomic.file.writePositionalAll(io, bytes.written(), 0);
    try Store.commitAtomic(io, &atomic, .{ .replace = existing != null, .sync = true });
}

/// Resolves the target hotfix.zon path anchored to `config_path` (explicit `hotfix_path` if configured,
/// otherwise `<config_parent>/hotfix.zon`).
pub fn resolveHotfixPath(gpa: std.mem.Allocator, io: std.Io, config_path: []const u8, configured_hotfix_path: ?[]const u8) ![]u8 {
    const cwd = try std.process.currentPathAlloc(io, gpa);
    defer gpa.free(cwd);
    try validatePath(cwd, config_path);
    const absolute = try std.fs.path.resolve(gpa, &.{ cwd, config_path });
    defer gpa.free(absolute);
    const parent = std.fs.path.dirname(absolute) orelse cwd;
    if (configured_hotfix_path) |hp| {
        try validatePath(parent, hp);
        return try std.fs.path.resolve(gpa, &.{ parent, hp });
    }
    return try std.fs.path.join(gpa, &.{ parent, "hotfix.zon" });
}

/// Relative paths are anchored to the configuration file, never an implicit cwd.
pub fn load(gpa: std.mem.Allocator, io: std.Io, path: []const u8, data_override: ?[]const u8) !Config {
    const cwd = try std.process.currentPathAlloc(io, gpa);
    defer gpa.free(cwd);
    try validatePath(cwd, path);
    if (data_override) |override| try validatePath(cwd, override);
    const absolute = try std.fs.path.resolve(gpa, &.{ cwd, path });
    defer gpa.free(absolute);
    var document = try readDocument(gpa, io, absolute);
    errdefer document.deinit();
    const a = document.arena.allocator();
    const parent = std.fs.path.dirname(absolute).?;
    const value = document.paths;
    try value.validate(parent);
    const data_dir = if (data_override) |override|
        try std.fs.path.resolve(a, &.{ cwd, override })
    else
        try std.fs.path.resolve(a, &.{ parent, value.data_dir });
    const assets_dir = try std.fs.path.resolve(a, &.{ parent, value.assets_dir });
    const keys_path: ?[]const u8 = if (value.keys_path) |kp| try std.fs.path.resolve(a, &.{ parent, kp }) else null;
    const client_secret_path: ?[]const u8 = if (value.client_secret_path) |csp| try std.fs.path.resolve(a, &.{ parent, csp }) else null;
    const hotfix_path = if (value.hotfix_path) |hp|
        try std.fs.path.resolve(a, &.{ parent, hp })
    else
        try std.fs.path.join(a, &.{ parent, "hotfix.zon" });
    return .{
        .arena = document.arena,
        .data_dir = data_dir,
        .assets_dir = assets_dir,
        .keys_path = keys_path,
        .client_secret_path = client_secret_path,
        .hotfix_path = hotfix_path,
        .hotfix_path_explicit = value.hotfix_path != null,
        .audio_overlay_mode = value.audio_overlay_mode,
        .audio_overlay_explicit = document.audio_overlay_explicit,
        .legacy_audio_3_3_fallback = document.legacy_audio_3_3_fallback,
        .training_override = value.training_override,
        .practice_override = value.practice_override,
    };
}

pub fn defaultPath(gpa: std.mem.Allocator, io: std.Io) ![]const u8 {
    const directory = try std.process.executableDirPathAlloc(io, gpa);
    defer gpa.free(directory);
    return std.fs.path.join(gpa, &.{ directory, "phaethon.zon" });
}

pub fn deinit(config: *Config) void {
    config.arena.deinit();
    config.* = undefined;
}
