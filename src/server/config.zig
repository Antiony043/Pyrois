const std = @import("std");
const game = @import("game");
const Config = @This();

arena: std.heap.ArenaAllocator,
data_dir: []const u8,
assets_dir: []const u8,
keys_path: ?[]const u8 = null,
client_secret_path: ?[]const u8 = null,
audio_overlay: bool = false,
training_override: game.Training.TrainingOverride = .none,

pub const Paths = struct {
    data_dir: []const u8 = "data",
    assets_dir: []const u8 = "assets/cnbeta350",
    keys_path: ?[]const u8 = null,
    client_secret_path: ?[]const u8 = null,
    audio_overlay: bool = false,
    training_override: game.Training.TrainingOverride = .none,

    fn validate(paths: Paths, base: []const u8) !void {
        try validatePath(base, paths.data_dir);
        try validatePath(base, paths.assets_dir);
        if (paths.keys_path) |path| try validatePath(base, path);
        if (paths.client_secret_path) |path| try validatePath(base, path);
        switch (paths.training_override) {
            .none => {},
            .combat_pause => |cp| _ = try cp.questId(),
        }
    }
};

const DiskTrainingOverride = union(enum) {
    none,
    combat_pause: game.Training.CombatPause,
    boss_duel: struct { quest_id: u32 = 0 },
};

const DiskPaths = struct {
    data_dir: []const u8 = "data",
    assets_dir: []const u8 = "assets/cnbeta350",
    keys_path: ?[]const u8 = null,
    client_secret_path: ?[]const u8 = null,
    audio_overlay: bool = false,
    training_override: DiskTrainingOverride = .none,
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
    const source = try std.Io.Dir.cwd().readFileAllocOptions(io, path, arena.allocator(), .limited(16 * 1024), .of(u8), 0);
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    const disk = try std.zon.parse.fromSlice(DiskPaths, .{ .gpa = gpa, .arena = arena.allocator(), .source = source, .diagnostics = &diagnostics });
    var paths: Paths = .{
        .data_dir = disk.data_dir,
        .assets_dir = disk.assets_dir,
        .keys_path = disk.keys_path,
        .client_secret_path = disk.client_secret_path,
        .audio_overlay = disk.audio_overlay,
        .training_override = switch (disk.training_override) {
            .none, .boss_duel => .none,
            .combat_pause => |cp| .{ .combat_pause = cp },
        },
    };
    // Migrate legacy 3.4.2 / 3.4.3 / 3.4.5 default asset paths to the compatibility assets/cnbeta350 path (CNBetaWin3.5.1).
    if (std.mem.eql(u8, paths.assets_dir, "assets/cnbeta342") or
        std.mem.eql(u8, paths.assets_dir, "assets\\cnbeta342") or
        std.mem.eql(u8, paths.assets_dir, "assets/cnbeta343") or
        std.mem.eql(u8, paths.assets_dir, "assets\\cnbeta343") or
        std.mem.eql(u8, paths.assets_dir, "assets/cnbeta345") or
        std.mem.eql(u8, paths.assets_dir, "assets\\cnbeta345"))
    {
        paths.assets_dir = "assets/cnbeta350";
    }
    return .{ .arena = arena, .paths = paths };
}

/// Explicit path-only save. A malformed/unknown existing file is never replaced.
pub fn savePaths(gpa: std.mem.Allocator, io: std.Io, path: []const u8, paths: Paths) !void {
    const cwd = try std.process.currentPathAlloc(io, gpa);
    defer gpa.free(cwd);
    try validatePath(cwd, path);
    const absolute = try std.fs.path.resolve(gpa, &.{ cwd, path });
    defer gpa.free(absolute);
    try paths.validate(absolute);
    const existing: ?Document = readDocument(gpa, io, absolute) catch |err| switch (err) {
        error.FileNotFound => null,
        else => return err,
    };
    if (existing) |value| {
        var document = value;
        document.deinit();
    }
    var bytes = std.Io.Writer.Allocating.init(gpa);
    defer bytes.deinit();
    try std.zon.stringify.serialize(paths, .{}, &bytes.writer);
    try bytes.writer.writeByte('\n');
    if (bytes.written().len > 16 * 1024) return error.ConfigurationTooLarge;
    var atomic = try std.Io.Dir.cwd().createFileAtomic(io, absolute, .{ .replace = existing != null });
    defer atomic.deinit(io);
    try atomic.file.writePositionalAll(io, bytes.written(), 0);
    if (existing != null) try atomic.replace(io) else try atomic.link(io);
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
    return .{
        .arena = document.arena,
        .data_dir = data_dir,
        .assets_dir = assets_dir,
        .keys_path = keys_path,
        .client_secret_path = client_secret_path,
        .audio_overlay = value.audio_overlay,
        .training_override = value.training_override,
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
