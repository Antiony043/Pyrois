// SPDX-License-Identifier: AGPL-3.0-only
// Build-time protocol subset pruner (M1): parses vendor/remielle/rmpb/src/pb.main.{zig,desc.zig}
// via std.zig.Ast and emits minimal transitive-closure modules referenced by src/.
const std = @import("std");
const Allocator = std.mem.Allocator;
const Io = std.Io;

const DeclInfo = struct {
    name: []const u8,
    desc_name: ?[]const u8 = null,
    cmd_id: ?u16 = null,
    first_tok: u32,
    end_tok: u32,
    start_byte: usize,
    end_byte: usize,
    always_keep: bool = false,
};

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const arena = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(arena);
    if (args.len < 7) {
        std.log.err("usage: prune-proto <in_main> <in_desc> <out_main> <out_desc> <depfile> <scan_path>...", .{});
        return error.InvalidArguments;
    }

    const in_main_path = args[1];
    const in_desc_path = args[2];
    const out_main_path = args[3];
    const out_desc_path = args[4];
    const depfile_path = args[5];
    const scan_paths = args[6..];

    var used_idents: std.StringHashMapUnmanaged(void) = .empty;
    var used_cmd_ids: std.AutoHashMapUnmanaged(u16, void) = .empty;
    var scanned_files: std.ArrayList([]const u8) = .empty;

    for (scan_paths) |scan_path| {
        try collectZigFiles(arena, io, scan_path, &scanned_files);
    }
    std.sort.pdq([]const u8, scanned_files.items, {}, struct {
        fn lessThan(_: void, a: []const u8, b: []const u8) bool {
            return std.mem.order(u8, a, b) == .lt;
        }
    }.lessThan);

    for (scanned_files.items) |file_path| {
        const src = try readFileSentinel(arena, io, file_path);
        try scanSourceTokens(arena, src, &used_idents, &used_cmd_ids);
    }

    const main_src = try readFileSentinel(arena, io, in_main_path);
    const desc_src = try readFileSentinel(arena, io, in_desc_path);

    var main_tree = try std.zig.Ast.parse(gpa, main_src, .{ .mode = .zig });
    defer main_tree.deinit(gpa);
    if (main_tree.errors.len != 0) return error.InvalidProtoMainAst;

    var desc_tree = try std.zig.Ast.parse(gpa, desc_src, .{ .mode = .zig });
    defer desc_tree.deinit(gpa);
    if (desc_tree.errors.len != 0) return error.InvalidProtoDescAst;

    const main_decls = try collectTopDecls(arena, &main_tree, main_src);
    const desc_decls = try collectTopDecls(arena, &desc_tree, desc_src);

    var main_by_name: std.StringHashMapUnmanaged(usize) = .empty;
    try main_by_name.ensureTotalCapacity(arena, @intCast(main_decls.len));
    for (main_decls, 0..) |decl, i| {
        if (decl.name.len != 0) main_by_name.putAssumeCapacity(decl.name, i);
    }

    const main_keep = try arena.alloc(bool, main_decls.len);
    @memset(main_keep, false);
    var worklist: std.ArrayList(usize) = .empty;

    for (main_decls, 0..) |decl, i| {
        const hit = decl.always_keep or
            (decl.name.len != 0 and used_idents.contains(decl.name)) or
            (decl.desc_name != null and used_idents.contains(decl.desc_name.?));
        if (hit) {
            main_keep[i] = true;
            try worklist.append(arena, i);
        }
    }

    var head: usize = 0;
    while (head < worklist.items.len) : (head += 1) {
        const decl = main_decls[worklist.items[head]];
        var tok = decl.first_tok;
        while (tok <= decl.end_tok) : (tok += 1) {
            if (main_tree.tokenTag(tok) != .identifier) continue;
            const ident = main_tree.tokenSlice(tok);
            if (main_by_name.get(ident)) |dep_idx| {
                if (!main_keep[dep_idx]) {
                    main_keep[dep_idx] = true;
                    try worklist.append(arena, dep_idx);
                }
            }
        }
    }

    var needed_desc_names: std.StringHashMapUnmanaged(void) = .empty;
    for (main_decls, 0..) |decl, i| {
        if (!main_keep[i]) continue;
        if (decl.name.len != 0) try needed_desc_names.put(arena, decl.name, {});
        if (decl.desc_name) |dn| try needed_desc_names.put(arena, dn, {});
    }

    const desc_keep = try arena.alloc(bool, desc_decls.len);
    @memset(desc_keep, false);
    for (desc_decls, 0..) |decl, i| {
        const hit = decl.always_keep or
            (decl.name.len != 0 and (needed_desc_names.contains(decl.name) or used_idents.contains(decl.name))) or
            (decl.cmd_id != null and used_cmd_ids.contains(decl.cmd_id.?));
        desc_keep[i] = hit;
    }

    try writePrunedFile(arena, io, out_main_path, main_src, main_decls, main_keep);
    try writePrunedFile(arena, io, out_desc_path, desc_src, desc_decls, desc_keep);
    try writeDepFile(arena, io, depfile_path, out_main_path, in_main_path, in_desc_path, scanned_files.items);
}

fn openDirPath(io: Io, path: []const u8, options: Io.Dir.OpenOptions) !Io.Dir {
    return if (std.fs.path.isAbsolute(path))
        Io.Dir.openDirAbsolute(io, path, options)
    else
        Io.Dir.cwd().openDir(io, path, options);
}

fn readFileSentinel(arena: Allocator, io: Io, path: []const u8) ![:0]const u8 {
    if (std.fs.path.isAbsolute(path)) {
        const dir_path = std.fs.path.dirname(path) orelse return error.InvalidPath;
        const base = std.fs.path.basename(path);
        var dir = try Io.Dir.openDirAbsolute(io, dir_path, .{});
        defer dir.close(io);
        return dir.readFileAllocOptions(io, base, arena, .limited(64 * 1024 * 1024), .of(u8), 0);
    }
    return Io.Dir.cwd().readFileAllocOptions(io, path, arena, .limited(64 * 1024 * 1024), .of(u8), 0);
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

fn collectZigFiles(arena: Allocator, io: Io, root_path: []const u8, out: *std.ArrayList([]const u8)) !void {
    if (std.mem.endsWith(u8, root_path, ".zig")) {
        try out.append(arena, try arena.dupe(u8, root_path));
        return;
    }
    var dir = openDirPath(io, root_path, .{ .iterate = true }) catch |err| switch (err) {
        error.FileNotFound => return,
        else => return err,
    };
    defer dir.close(io);
    var it = dir.iterate();
    while (try it.next(io)) |entry| {
        if (entry.name.len == 0 or entry.name[0] == '.') continue;
        const child = try std.fmt.allocPrint(arena, "{s}/{s}", .{ root_path, entry.name });
        switch (entry.kind) {
            .directory => try collectZigFiles(arena, io, child, out),
            .file => if (std.mem.endsWith(u8, entry.name, ".zig")) {
                try out.append(arena, child);
            },
            else => {},
        }
    }
}

fn scanSourceTokens(
    arena: Allocator,
    src: [:0]const u8,
    used_idents: *std.StringHashMapUnmanaged(void),
    used_cmd_ids: *std.AutoHashMapUnmanaged(u16, void),
) !void {
    var tokenizer = std.zig.Tokenizer.init(src);
    var prev_cmd_id_stage: u8 = 0; // 1=saw cmd_id, 2=saw colon/type, 3=saw equal
    while (true) {
        const tok = tokenizer.next();
        if (tok.tag == .eof) break;
        switch (tok.tag) {
            .identifier => {
                const slice = src[tok.loc.start..tok.loc.end];
                if (slice.len >= 2) {
                    try used_idents.put(arena, slice, {});
                }
                if (std.mem.eql(u8, slice, "cmd_id")) {
                    prev_cmd_id_stage = 1;
                } else if (prev_cmd_id_stage == 2 and std.mem.eql(u8, slice, "u16")) {
                    // keep waiting for '='
                } else {
                    prev_cmd_id_stage = 0;
                }
            },
            .colon => {
                prev_cmd_id_stage = if (prev_cmd_id_stage == 1) 2 else 0;
            },
            .equal => {
                prev_cmd_id_stage = if (prev_cmd_id_stage == 1 or prev_cmd_id_stage == 2) 3 else 0;
            },
            .number_literal => {
                if (prev_cmd_id_stage == 3) {
                    const slice = src[tok.loc.start..tok.loc.end];
                    if (std.fmt.parseInt(u16, slice, 0)) |cmd_id| {
                        try used_cmd_ids.put(arena, cmd_id, {});
                    } else |_| {}
                }
                prev_cmd_id_stage = 0;
            },
            .string_literal => {
                const raw = src[tok.loc.start..tok.loc.end];
                if (raw.len >= 4 and raw[0] == '"' and raw[raw.len - 1] == '"') {
                    const inner = raw[1 .. raw.len - 1];
                    if (isIdentLike(inner)) {
                        try used_idents.put(arena, inner, {});
                    }
                }
                prev_cmd_id_stage = 0;
            },
            else => {
                prev_cmd_id_stage = 0;
            },
        }
    }
}

fn isIdentLike(s: []const u8) bool {
    if (s.len < 2) return false;
    for (s, 0..) |c, i| {
        const ok = (c >= 'A' and c <= 'Z') or (c >= 'a' and c <= 'z') or c == '_' or (i > 0 and c >= '0' and c <= '9');
        if (!ok) return false;
    }
    return true;
}

fn collectTopDecls(arena: Allocator, tree: *const std.zig.Ast, src: [:0]const u8) ![]DeclInfo {
    const root_decls = tree.rootDecls();
    const result = try arena.alloc(DeclInfo, root_decls.len);
    for (root_decls, 0..) |node, i| {
        const first_tok = tree.firstToken(node);
        var end_tok = tree.lastToken(node);
        if (end_tok + 1 < tree.tokens.len and tree.tokenTag(end_tok + 1) == .semicolon) {
            end_tok += 1;
        }
        const start_byte = tree.tokenStart(first_tok);
        const end_byte = tree.tokenStart(end_tok) + tree.tokenSlice(end_tok).len;
        var info: DeclInfo = .{
            .name = "",
            .first_tok = first_tok,
            .end_tok = end_tok,
            .start_byte = start_byte,
            .end_byte = end_byte,
        };

        switch (tree.nodeTag(node)) {
            .fn_decl => {
                info.always_keep = true;
            },
            .simple_var_decl, .aligned_var_decl, .local_var_decl, .global_var_decl => {
                const var_decl = tree.fullVarDecl(node).?;
                const name_tok = var_decl.ast.mut_token + 1;
                if (tree.tokenTag(name_tok) == .identifier) {
                    info.name = tree.tokenSlice(name_tok);
                }
                if (std.mem.eql(u8, info.name, "std") or std.mem.eql(u8, info.name, "FieldDesc")) {
                    info.always_keep = true;
                }
            },
            else => {
                info.always_keep = true;
            },
        }

        // Extract optional pb_desc_name and cmd_id from declaration tokens.
        var tok = first_tok;
        while (tok <= end_tok) : (tok += 1) {
            if (tree.tokenTag(tok) != .identifier) continue;
            const ident = tree.tokenSlice(tok);
            if (info.desc_name == null and std.mem.eql(u8, ident, "pb_desc_name")) {
                if (tok + 2 <= end_tok and tree.tokenTag(tok + 1) == .equal and tree.tokenTag(tok + 2) == .string_literal) {
                    const lit = tree.tokenSlice(tok + 2);
                    if (lit.len >= 2 and lit[0] == '"' and lit[lit.len - 1] == '"') {
                        info.desc_name = lit[1 .. lit.len - 1];
                    }
                }
            } else if (info.cmd_id == null and std.mem.eql(u8, ident, "cmd_id")) {
                var look = tok + 1;
                while (look <= end_tok and look <= tok + 5) : (look += 1) {
                    if (tree.tokenTag(look) == .equal and look + 1 <= end_tok and tree.tokenTag(look + 1) == .number_literal) {
                        const lit = tree.tokenSlice(look + 1);
                        info.cmd_id = std.fmt.parseInt(u16, lit, 0) catch null;
                        break;
                    }
                }
            }
        }
        _ = src;
        result[i] = info;
    }
    return result;
}

fn writePrunedFile(
    arena: Allocator,
    io: Io,
    out_path: []const u8,
    src: [:0]const u8,
    decls: []const DeclInfo,
    keep: []const bool,
) !void {
    var out: std.ArrayList(u8) = .empty;
    var kept_count: usize = 0;
    for (decls, 0..) |decl, i| {
        if (!keep[i]) continue;
        if (kept_count != 0) try out.appendSlice(arena, "\n\n");
        try out.appendSlice(arena, src[decl.start_byte..decl.end_byte]);
        kept_count += 1;
    }
    try out.append(arena, '\n');
    try writeFilePath(io, out_path, out.items);
}

fn writeDepFile(
    arena: Allocator,
    io: Io,
    depfile_path: []const u8,
    target_path: []const u8,
    in_main_path: []const u8,
    in_desc_path: []const u8,
    scanned_files: []const []const u8,
) !void {
    var out: std.ArrayList(u8) = .empty;
    try appendEscapedDepPath(arena, &out, target_path);
    try out.append(arena, ':');
    for ([_][]const u8{ in_main_path, in_desc_path }) |p| {
        try out.append(arena, ' ');
        try appendEscapedDepPath(arena, &out, p);
    }
    for (scanned_files) |p| {
        try out.append(arena, ' ');
        try appendEscapedDepPath(arena, &out, p);
    }
    try out.append(arena, '\n');
    try writeFilePath(io, depfile_path, out.items);
}

fn appendEscapedDepPath(arena: Allocator, out: *std.ArrayList(u8), path: []const u8) !void {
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
