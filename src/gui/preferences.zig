const std = @import("std");
const i18n = @import("i18n.zig");

pub const Geometry = extern struct {
    x: i32 = 0,
    y: i32 = 0,
    width: i32 = 1280,
    height: i32 = 800,
    maximized: bool = false,
    valid: bool = false,
};
pub const Theme = enum { dark, light };
pub const Values = struct {
    version: u32 = 1,
    launcher_path: []const u8 = "",
    config_path: []const u8 = "",
    theme: Theme = .light,
    language: i18n.Language = .auto,
    auto_backup: bool = true,
    launch_with_service: bool = false,
    wizard_completed: bool = false,
    window: Geometry = .{},

    pub fn validate(value: Values) !void {
        if (value.version != 1) return error.UnsupportedPreferencesVersion;
        for ([_][]const u8{ value.launcher_path, value.config_path }) |path| {
            if (path.len > 32768 or std.mem.indexOfScalar(u8, path, 0) != null or !std.unicode.utf8ValidateSlice(path)) return error.InvalidPreferencePath;
            if (path.len != 0 and (!std.fs.path.isAbsolute(path) or std.fs.path.getWin32PathType(u8, path) == .rooted)) return error.PreferencePathMustBeAbsolute;
        }
        if (value.launcher_path.len != 0 and !std.ascii.eqlIgnoreCase(std.fs.path.basename(value.launcher_path), "Eous.exe")) return error.InvalidLauncherName;
        if (value.window.valid and (value.window.width < 640 or value.window.height < 480 or value.window.width > 32768 or value.window.height > 32768)) return error.InvalidWindowSize;
        if (value.window.valid and (value.window.x > std.math.maxInt(i32) - value.window.width or value.window.y > std.math.maxInt(i32) - value.window.height)) return error.InvalidWindowPosition;
    }
};
pub const Document = struct {
    arena: std.heap.ArenaAllocator,
    value: Values,
    pub fn deinit(self: *Document) void {
        self.arena.deinit();
    }
};

pub fn load(allocator: std.mem.Allocator, io: std.Io, path: []const u8) !Document {
    var arena = std.heap.ArenaAllocator.init(allocator);
    errdefer arena.deinit();
    const source = try std.Io.Dir.cwd().readFileAllocOptions(io, path, arena.allocator(), .limited(128 * 1024), .of(u8), 0);
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    const value = try std.zon.parse.fromSlice(Values, .{ .gpa = allocator, .arena = arena.allocator(), .source = source, .diagnostics = &diagnostics });
    try value.validate();
    return .{ .arena = arena, .value = value };
}

pub fn save(allocator: std.mem.Allocator, io: std.Io, path: []const u8, value: Values) !void {
    try value.validate();
    var existing = load(allocator, io, path) catch |err| switch (err) {
        error.FileNotFound => null,
        else => return err,
    };
    defer if (existing) |*document| document.deinit();
    var bytes = std.Io.Writer.Allocating.init(allocator);
    defer bytes.deinit();
    try std.zon.stringify.serialize(value, .{}, &bytes.writer);
    try bytes.writer.writeByte('\n');
    var atomic = try std.Io.Dir.cwd().createFileAtomic(io, path, .{ .replace = existing != null });
    defer atomic.deinit(io);
    const replace = existing != null;
    try atomic.file.writePositionalAll(io, bytes.written(), 0);
    try atomic.file.sync(io);
    const delays_ms = [_]u32{ 10, 20, 40, 80 };
    var attempt: usize = 0;
    while (true) {
        (if (replace) atomic.replace(io) else atomic.link(io)) catch |err| {
            const transient = err == error.AccessDenied or err == error.Unexpected or err == error.FileBusy;
            if (!transient or attempt >= delays_ms.len) return err;
            io.sleep(std.Io.Duration.fromMilliseconds(delays_ms[attempt]), .awake) catch {};
            attempt += 1;
            continue;
        };
        break;
    }
}

test "UI preferences roundtrip independently from server configuration" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(std.testing.io, ".", std.testing.allocator);
    defer std.testing.allocator.free(root);
    const path = try std.fs.path.join(std.testing.allocator, &.{ root, "pyrois-ui.zon" });
    defer std.testing.allocator.free(path);
    try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "pyrois-ui.zon", .data = ".{}" });
    var initial = try load(std.testing.allocator, std.testing.io, path);
    defer initial.deinit();
    try std.testing.expectEqual(Theme.light, initial.value.theme);
    const value: Values = .{ .launcher_path = "C:\\游戏 目录\\Eous.exe", .config_path = "C:\\配置\\phaethon.zon", .theme = .dark, .language = .en, .auto_backup = false, .launch_with_service = true, .wizard_completed = true, .window = .{ .x = -1200, .width = 1000, .height = 700, .maximized = true, .valid = true } };
    try save(std.testing.allocator, std.testing.io, path, value);
    var document = try load(std.testing.allocator, std.testing.io, path);
    defer document.deinit();
    try std.testing.expectEqualDeep(value, document.value);
}

test "malformed and future preferences remain untouched on explicit save" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(std.testing.io, ".", std.testing.allocator);
    defer std.testing.allocator.free(root);
    const path = try std.fs.path.join(std.testing.allocator, &.{ root, "pyrois-ui.zon" });
    defer std.testing.allocator.free(path);
    for ([_][]const u8{ "broken", ".{ .version = 2 }", ".{ .unknown_field = true }", ".{ .launcher_path = \"relative.exe\" }" }) |original| {
        try tmp.dir.writeFile(std.testing.io, .{ .sub_path = "pyrois-ui.zon", .data = original });
        if (save(std.testing.allocator, std.testing.io, path, .{})) |_| return error.ExpectedPreferencesFailure else |_| {}
        const after = try tmp.dir.readFileAlloc(std.testing.io, "pyrois-ui.zon", std.testing.allocator, .limited(1024));
        defer std.testing.allocator.free(after);
        try std.testing.expectEqualStrings(original, after);
    }
}
