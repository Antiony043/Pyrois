// SPDX-License-Identifier: AGPL-3.0-only

//! Named `.zon` loadout directory scanner and safe filename/file I/O primitives.

const std = @import("std");
const Loadout = @import("loadout.zig");
const atomic_fs = @import("atomic_fs.zig");
const Allocator = std.mem.Allocator;
const Io = std.Io;

pub const extension = ".zon";
pub const max_name_bytes: usize = 64;
pub const max_source_bytes: usize = Loadout.max_source_bytes;

pub const NameError = error{
    EmptyName,
    NameTooLong,
    InvalidNameCharacter,
    PathTraversal,
    TrailingDotOrSpace,
    ReservedDeviceName,
};

pub const List = struct {
    names: [][]u8 = &.{},

    pub fn deinit(self: *List, allocator: Allocator) void {
        for (self.names) |name| allocator.free(name);
        allocator.free(self.names);
        self.* = .{};
    }
};

fn isReservedWindowsDeviceStem(stem: []const u8) bool {
    if (stem.len == 3) {
        return std.ascii.eqlIgnoreCase(stem, "CON") or
            std.ascii.eqlIgnoreCase(stem, "PRN") or
            std.ascii.eqlIgnoreCase(stem, "AUX") or
            std.ascii.eqlIgnoreCase(stem, "NUL");
    }
    if (stem.len == 4) {
        const last = stem[3];
        if (last < '1' or last > '9') return false;
        return std.ascii.eqlIgnoreCase(stem[0..3], "COM") or
            std.ascii.eqlIgnoreCase(stem[0..3], "LPT");
    }
    // Windows NT RtlIsDosDeviceName_U also reserves superscript digits ¹/²/³ (U+00B9, U+00B2, U+00B3).
    if (stem.len == 5 and stem[3] == 0xc2 and (stem[4] == 0xb9 or stem[4] == 0xb2 or stem[4] == 0xb3)) {
        return std.ascii.eqlIgnoreCase(stem[0..3], "COM") or
            std.ascii.eqlIgnoreCase(stem[0..3], "LPT");
    }
    return false;
}

/// Validates a logical loadout preset name (without `.zon` suffix) so it is safe
/// as a single-component Windows/NTFS filename without traversal or device names.
pub fn validateName(name: []const u8) NameError!void {
    if (name.len == 0 or std.mem.trim(u8, name, " \t").len == 0) return error.EmptyName;
    if (name.len > max_name_bytes) return error.NameTooLong;
    if (std.mem.eql(u8, name, ".") or std.mem.indexOf(u8, name, "..") != null) return error.PathTraversal;
    for (name) |c| {
        if (c < 0x20 or c == 0x7f) return error.InvalidNameCharacter;
        switch (c) {
            '/', '\\', '<', '>', ':', '"', '|', '?', '*' => return error.InvalidNameCharacter,
            else => {},
        }
    }
    if (!std.unicode.utf8ValidateSlice(name)) return error.InvalidNameCharacter;
    if (name[0] == ' ' or name[name.len - 1] == '.' or name[name.len - 1] == ' ') {
        return error.TrailingDotOrSpace;
    }
    const base_end = std.mem.indexOfScalar(u8, name, '.') orelse name.len;
    const stem = std.mem.trimEnd(u8, name[0..base_end], " ");
    if (isReservedWindowsDeviceStem(stem)) return error.ReservedDeviceName;
}

pub fn fileName(allocator: Allocator, name: []const u8) ![]u8 {
    try validateName(name);
    return allocator.print("{s}" ++ extension, .{name});
}

fn openSafeDir(io: Io, dir_path: []const u8, iterate: bool) !Io.Dir {
    var dir = try Io.Dir.cwd().openDir(io, dir_path, .{
        .iterate = iterate,
        .follow_symlinks = false,
    });
    errdefer dir.close(io);
    const st = try dir.stat(io);
    if (st.kind != .directory) return error.NotDir;
    return dir;
}

/// Scans `dir_path` for `*.zon` regular files with valid preset names and returns
/// them sorted in deterministic lexicographical order. Returns an empty list if
/// `dir_path` does not exist.
pub fn list(allocator: Allocator, io: Io, dir_path: []const u8) !List {
    var dir = openSafeDir(io, dir_path, true) catch |err| switch (err) {
        error.FileNotFound => return .{},
        else => return err,
    };
    defer dir.close(io);

    var names: std.ArrayList([]u8) = .empty;
    errdefer {
        for (names.items) |item| allocator.free(item);
        names.deinit(allocator);
    }

    var it = dir.iterate();
    while (try it.next(io)) |entry| {
        if (entry.kind != .file) continue;
        if (!std.mem.endsWith(u8, entry.name, extension)) continue;
        const stem = entry.name[0 .. entry.name.len - extension.len];
        validateName(stem) catch continue;
        const owned = try allocator.dupe(u8, stem);
        errdefer allocator.free(owned);
        try names.append(allocator, owned);
    }

    std.mem.sort([]u8, names.items, {}, struct {
        fn lessThan(_: void, lhs: []u8, rhs: []u8) bool {
            return std.mem.order(u8, lhs, rhs) == .lt;
        }
    }.lessThan);

    return .{ .names = try names.toOwnedSlice(allocator) };
}

/// Reads `<dir_path>/<name>.zon` enforcing `validateName`, non-symlink regular file
/// checks (without TOCTOU), and the exact 128 KiB size ceiling (inclusive).
pub fn readSource(allocator: Allocator, io: Io, dir_path: []const u8, name: []const u8) ![]u8 {
    const fname = try fileName(allocator, name);
    defer allocator.free(fname);
    var dir = try openSafeDir(io, dir_path, false);
    defer dir.close(io);
    var file = try dir.openFile(io, fname, .{
        .allow_directory = false,
        .follow_symlinks = false,
    });
    defer file.close(io);
    const st = try file.stat(io);
    if (st.kind != .file) return error.NotRegularFile;
    if (st.size > max_source_bytes) return error.StreamTooLong;
    var file_reader = file.reader(io, &.{});
    return file_reader.interface.allocRemaining(allocator, .limited(max_source_bytes)) catch |err| switch (err) {
        error.ReadFailed => return file_reader.err orelse error.ReadFailed,
        error.OutOfMemory, error.StreamTooLong => |e| return e,
    };
}

/// Atomically writes `<dir_path>/<name>.zon` enforcing strict filename validation,
/// 128 KiB ceiling, valid UTF-8, pure LF line endings, no UTF-8 BOM, and no embedded NUL bytes.
/// Creates `dir_path` if it does not yet exist.
pub fn writeSource(allocator: Allocator, io: Io, dir_path: []const u8, name: []const u8, source: []const u8) !void {
    const fname = try fileName(allocator, name);
    defer allocator.free(fname);
    if (source.len > max_source_bytes) return error.SourceTooLarge;
    if (std.mem.startsWith(u8, source, "\xef\xbb\xbf")) return error.Utf8Bom;
    if (std.mem.indexOfScalar(u8, source, '\r') != null) return error.NonLfLineEnding;
    if (std.mem.indexOfScalar(u8, source, 0) != null) return error.EmbeddedNul;
    if (!std.unicode.utf8ValidateSlice(source)) return error.InvalidUtf8;

    try Io.Dir.cwd().createDirPath(io, dir_path);
    var dir = try openSafeDir(io, dir_path, false);
    defer dir.close(io);

    var atomic = try dir.createFileAtomic(io, fname, .{ .replace = true });
    defer atomic.deinit(io);
    try atomic.file.writeStreamingAll(io, source);
    try atomic_fs.commitReplaceSynced(io, &atomic);
}

/// Serializes `spec` to pure-LF `.zon` and writes it atomically via `writeSource`.
pub fn writeSpec(allocator: Allocator, io: Io, dir_path: []const u8, name: []const u8, spec: Loadout.Spec) !void {
    try validateName(name);
    var buf: Io.Writer.Allocating = .init(allocator);
    defer buf.deinit();
    Loadout.stringify(&buf.writer, spec) catch return error.OutOfMemory;
    try writeSource(allocator, io, dir_path, name, buf.written());
}

/// Safely deletes `<dir_path>/<name>.zon` after validating the single-component name
/// and confirming both the directory and target file are non-symlink regular entries.
pub fn delete(allocator: Allocator, io: Io, dir_path: []const u8, name: []const u8) !void {
    const fname = try fileName(allocator, name);
    defer allocator.free(fname);
    var dir = try openSafeDir(io, dir_path, false);
    defer dir.close(io);
    {
        var file = try dir.openFile(io, fname, .{
            .allow_directory = false,
            .follow_symlinks = false,
        });
        defer file.close(io);
        const st = try file.stat(io);
        if (st.kind != .file) return error.NotRegularFile;
    }
    try dir.deleteFile(io, fname);
}

test "validateName accepts valid UTF-8 names and rejects traversal, illegal chars, reserved devices, and length bounds" {
    // Valid names including CJK, hyphens, underscores, internal spaces/dots, and exact 64B length.
    const exact64: [max_name_bytes]u8 = @splat('a');
    for ([_][]const u8{
        "default",
        "team-1_v2.0",
        "fire team",
        "深渊配装-1",
        "con1",
        "com0",
        "lpt0",
        &exact64,
    }) |ok_name| {
        try validateName(ok_name);
    }

    // Empty / whitespace-only.
    for ([_][]const u8{ "", " ", "   ", "\t" }) |bad| {
        try std.testing.expectError(error.EmptyName, validateName(bad));
    }

    // Length > 64 bytes.
    const over65: [max_name_bytes + 1]u8 = @splat('a');
    try std.testing.expectError(error.NameTooLong, validateName(&over65));

    // Path traversal.
    for ([_][]const u8{ ".", "..", "..a", "a..b", "foo.." }) |bad| {
        try std.testing.expectError(error.PathTraversal, validateName(bad));
    }

    // Path separators, control chars, Windows illegal characters, invalid UTF-8.
    for ([_][]const u8{
        "a/b",
        "a\\b",
        "a\x00b",
        "a\nb",
        "a\rb",
        "a\tb",
        "a\x1fb",
        "a\x7fb",
        "a<b",
        "a>b",
        "a:b",
        "a\"b",
        "a|b",
        "a?b",
        "a*b",
        "\xff\xfe",
    }) |bad| {
        try std.testing.expectError(error.InvalidNameCharacter, validateName(bad));
    }

    // Leading space, trailing dot, trailing space.
    for ([_][]const u8{ " lead", "trail ", "trail." }) |bad| {
        try std.testing.expectError(error.TrailingDotOrSpace, validateName(bad));
    }

    // Windows reserved device names (case-insensitive, dot/space variants, and superscript ¹/²/³).
    for ([_][]const u8{
        "CON",         "con",         "Con",         "PRN",         "prn",             "AUX",              "aux",    "NUL",       "nul",
        "COM1",        "com1",        "COM9",        "LPT1",        "lpt9",            "con.1",            "Nul.v2", "com3 .bak", "LPT5.a.b",
        "COM\xc2\xb9", "com\xc2\xb2", "Com\xc2\xb3", "LPT\xc2\xb9", "lpt\xc2\xb2.zon", "LPT\xc2\xb3 .txt",
    }) |bad| {
        try std.testing.expectError(error.ReservedDeviceName, validateName(bad));
    }
}

test "loadout library scans missing/populated dirs in sorted order, skips unsafe entries, enforces 128 KiB and LF atomic I/O" {
    const a = std.testing.allocator;
    const io = std.testing.io;

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);
    const lib_dir = try std.fs.path.join(a, &.{ root, "loadouts" });
    defer a.free(lib_dir);

    // 1. Missing directory returns an empty list cleanly without error.
    {
        var missing = try list(a, io, lib_dir);
        defer missing.deinit(a);
        try std.testing.expectEqual(@as(usize, 0), missing.names.len);
    }

    // 2. Atomic write creates directory automatically and round-trips a valid spec in pure LF.
    const sample_spec: Loadout.Spec = .{
        .version = Loadout.schema_version,
        .avatars = &.{.{
            .id = 1011,
            .weapon = .{ .id = 14001, .level = 60, .star = 5, .refine = 5 },
        }},
    };
    try writeSpec(a, io, lib_dir, "zeta", sample_spec);
    try writeSpec(a, io, lib_dir, "alpha", sample_spec);
    try writeSpec(a, io, lib_dir, "Beta", sample_spec);

    // Seed noise entries that must be skipped by list(): subdirectory, non-.zon file, unsafe stem.
    try tmp.dir.createDirPath(io, "loadouts/sub.zon");
    try tmp.dir.writeFile(io, .{ .sub_path = "loadouts/notes.txt", .data = "ignore\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "loadouts/bad..name.zon", .data = ".{}\n" });
    try tmp.dir.writeFile(io, .{ .sub_path = "loadouts/ .zon", .data = ".{}\n" });

    // 3. Sorted lexicographical scan skips noise and preserves deterministic order.
    {
        var found = try list(a, io, lib_dir);
        defer found.deinit(a);
        try std.testing.expectEqual(@as(usize, 3), found.names.len);
        try std.testing.expectEqualStrings("Beta", found.names[0]);
        try std.testing.expectEqualStrings("alpha", found.names[1]);
        try std.testing.expectEqualStrings("zeta", found.names[2]);
    }

    // 4. Read back round-trip parses cleanly with no CR or BOM.
    {
        const raw = try readSource(a, io, lib_dir, "alpha");
        defer a.free(raw);
        try std.testing.expect(std.mem.indexOfScalar(u8, raw, '\r') == null);
        try std.testing.expect(!std.mem.startsWith(u8, raw, "\xef\xbb\xbf"));
        var arena: std.heap.ArenaAllocator = .init(a);
        defer arena.deinit();
        const parsed = try Loadout.parse(a, arena.allocator(), raw);
        try std.testing.expectEqual(@as(u32, 1011), parsed.avatars[0].id);
        try std.testing.expectEqual(@as(u32, 14001), parsed.avatars[0].weapon.?.id);
    }

    // 5. Exact 128 KiB (inclusive ceiling) writes and reads back cleanly; invalid UTF-8 and >128 KiB fail.
    {
        const exact = try a.alloc(u8, max_source_bytes);
        defer a.free(exact);
        @memset(exact, ' ');
        exact[0] = '.';
        exact[1] = '{';
        exact[2] = '}';
        exact[max_source_bytes - 1] = '\n';
        try writeSource(a, io, lib_dir, "exact128k", exact);
        const read_back = try readSource(a, io, lib_dir, "exact128k");
        defer a.free(read_back);
        try std.testing.expectEqual(max_source_bytes, read_back.len);
        try std.testing.expectEqualSlices(u8, exact, read_back);
    }

    try std.testing.expectError(error.NonLfLineEnding, writeSource(a, io, lib_dir, "crlf", ".{}\r\n"));
    try std.testing.expectError(error.Utf8Bom, writeSource(a, io, lib_dir, "bom", "\xef\xbb\xbf.{}\n"));
    try std.testing.expectError(error.EmbeddedNul, writeSource(a, io, lib_dir, "nulbyte", ".{\x00}\n"));
    try std.testing.expectError(error.InvalidUtf8, writeSource(a, io, lib_dir, "badutf8", "\xff\xfe\n"));
    const huge = try a.alloc(u8, max_source_bytes + 1);
    defer a.free(huge);
    @memset(huge, ' ');
    try std.testing.expectError(error.SourceTooLarge, writeSource(a, io, lib_dir, "huge", huge));
    try tmp.dir.writeFile(io, .{ .sub_path = "loadouts/oversized.zon", .data = huge });
    try std.testing.expectError(error.StreamTooLong, readSource(a, io, lib_dir, "oversized"));
}

fn listWithFailures(allocator: Allocator, dir_path: []const u8) !void {
    var found = try list(allocator, std.testing.io, dir_path);
    defer found.deinit(allocator);
    try std.testing.expectEqual(@as(usize, 2), found.names.len);
}

test "loadout library list leaks zero memory across all allocation failures" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);
    const lib_dir = try std.fs.path.join(a, &.{ root, "loadouts" });
    defer a.free(lib_dir);

    try writeSource(a, io, lib_dir, "b-team", ".{}\n");
    try writeSource(a, io, lib_dir, "a-team", ".{}\n");
    try std.testing.checkAllAllocationFailures(a, listWithFailures, .{lib_dir});
}

fn readAndWriteSpecOomCase(allocator: Allocator, dir_path: []const u8, spec: Loadout.Spec) !void {
    const io = std.testing.io;
    try writeSpec(allocator, io, dir_path, "oom-preset", spec);
    const bytes = try readSource(allocator, io, dir_path, "oom-preset");
    defer allocator.free(bytes);
    try std.testing.expect(bytes.len > 0);
}

test "loadout library writeSpec and readSource leak zero memory across all allocation failures" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);
    const lib_dir = try std.fs.path.join(a, &.{ root, "loadouts" });
    defer a.free(lib_dir);

    const spec: Loadout.Spec = .{
        .version = Loadout.schema_version,
        .avatars = &.{.{
            .id = 1011,
            .weapon = .{ .id = 14001, .level = 60, .star = 5, .refine = 5 },
        }},
    };
    try std.testing.checkAllAllocationFailures(a, readAndWriteSpecOomCase, .{ lib_dir, spec });
}

test "loadout library delete removes valid preset and rejects traversal or missing files" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);
    const lib_dir = try std.fs.path.join(a, &.{ root, "loadouts" });
    defer a.free(lib_dir);

    try writeSource(a, io, lib_dir, "alpha", ".{}\n");
    try writeSource(a, io, lib_dir, "beta", ".{}\n");

    try delete(a, io, lib_dir, "alpha");
    var remaining = try list(a, io, lib_dir);
    defer remaining.deinit(a);
    try std.testing.expectEqual(@as(usize, 1), remaining.names.len);
    try std.testing.expectEqualStrings("beta", remaining.names[0]);

    try std.testing.expectError(error.FileNotFound, delete(a, io, lib_dir, "alpha"));
    try std.testing.expectError(error.PathTraversal, delete(a, io, lib_dir, "../beta"));
    try std.testing.expectError(error.ReservedDeviceName, delete(a, io, lib_dir, "CON"));
}
