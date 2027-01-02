// SPDX-License-Identifier: AGPL-3.0-only
// Build-time template compiler: compiles external Phlegon
// `filecfg/*.zon` tables into a compact 4-byte-aligned CRC-32 checked `templates.bin`
// for fast external runtime loading (never `@embedFile`).
const std = @import("std");
const Assets = @import("assets");
const Io = std.Io;

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
    if (args.len != 4) {
        std.log.err("usage: compile-templates <assets_dir> <out_templates_bin> <depfile>", .{});
        return error.InvalidArguments;
    }

    const assets_dir_path = args[1];
    const out_path = args[2];
    const depfile_path = args[3];

    var assets_dir = try openDirPath(io, assets_dir_path, .{});
    defer assets_dir.close(io);

    var zon_files: std.ArrayList([]const u8) = .empty;
    try zon_files.append(arena, try arena.print("{s}/{s}", .{ assets_dir_path, Assets.metadata_filename }));
    {
        var filecfg_dir = try assets_dir.openDir(io, "filecfg", .{ .iterate = true });
        defer filecfg_dir.close(io);
        var it = filecfg_dir.iterate();
        while (try it.next(io)) |entry| {
            if (entry.kind == .file and std.mem.endsWith(u8, entry.name, ".zon")) {
                try zon_files.append(arena, try arena.print("{s}/filecfg/{s}", .{ assets_dir_path, entry.name }));
            }
        }
    }
    std.sort.pdq([]const u8, zon_files.items, {}, struct {
        fn lessThan(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.order(u8, a, b) == .lt;
        }
    }.lessThan);

    var assets = try Assets.loadZonTablesOnly(gpa, io, assets_dir);
    defer assets.deinit();

    const encoded = try Assets.TemplateBin.encode(gpa, &assets);
    defer gpa.free(encoded);

    try writeFilePath(io, out_path, encoded);
    try writeDepFile(arena, io, depfile_path, out_path, zon_files.items);
}

fn openDirPath(io: Io, path: []const u8, options: Io.Dir.OpenOptions) !Io.Dir {
    return if (std.fs.path.isAbsolute(path))
        Io.Dir.openDirAbsolute(io, path, options)
    else
        Io.Dir.cwd().openDir(io, path, options);
}

fn writeFilePath(io: Io, path: []const u8, data: []const u8) !void {
    if (std.fs.path.isAbsolute(path)) {
        const dir_path = std.fs.path.dirname(path) orelse return error.InvalidPath;
        const base = std.fs.path.basename(path);
        var dir = try Io.Dir.openDirAbsolute(io, dir_path, .{});
        defer dir.close(io);
        return dir.writeFile(io, .{ .sub_path = base, .data = data });
    }
    return Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = data });
}

fn writeDepFile(
    arena: std.mem.Allocator,
    io: Io,
    depfile_path: []const u8,
    target_path: []const u8,
    deps: []const []const u8,
) !void {
    var out: std.ArrayList(u8) = .empty;
    try appendEscapedDepPath(arena, &out, target_path);
    try out.append(arena, ':');
    for (deps) |p| {
        try out.append(arena, ' ');
        try appendEscapedDepPath(arena, &out, p);
    }
    try out.append(arena, '\n');
    try writeFilePath(io, depfile_path, out.items);
}

fn appendEscapedDepPath(arena: std.mem.Allocator, out: *std.ArrayList(u8), path: []const u8) !void {
    for (path) |c| {
        if (c == '\\') {
            try out.append(arena, '/');
        } else if (c == ' ') {
            try out.appendSlice(arena, "\\ ");
        } else {
            try out.append(arena, c);
        }
    }
}
