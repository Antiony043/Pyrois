// SPDX-License-Identifier: AGPL-3.0-only
//! Recursive Zig 0.17.1 compile-time Aethon schema verification.
//! Enforces AETHON01 magic, semantic identifier hygiene, full nested field
//! descriptor coverage, encoding validity, KeyValue invariants, per-message
//! field number uniqueness, and global cmd_id uniqueness across the active
//! version table.
const std = @import("std");
const FieldDesc = @import("protobuf.zig").FieldDesc;

pub const optional_structs = [_][]const u8{
    "AvatarUnlockAwakeCsReq",
    "AvatarSetAwakeCsReq",
    "AvatarSetFormCsReq",
    "CameraMasterModeToggleCsReq",
    "ModPostGirlCsReq",
    "PostGirlInfo",
    "PostGirlItem",
    "PostGirlSync",
    "PhotoCameraData",
    "PhotoCameraSync",
    "CameraStickersInfo",
    "PhotoFrameInfo",
    "AvatarActionInfo",
    "PhotoFilterInfo",
    "HallRefreshScNotify",
    "ModMainCityTimeCsReq",
    "RestartHadalZoneBattleCsReq",
    "RestartHadalZoneBattleScRsp",
};

const OptionalField = struct {
    struct_name: []const u8,
    field_name: []const u8,
};

pub const optional_fields = [_]OptionalField{
    .{ .struct_name = "AvatarInfo", .field_name = "awake_id" },
    .{ .struct_name = "AvatarInfo", .field_name = "is_awake_available" },
    .{ .struct_name = "AvatarInfo", .field_name = "is_awake_enabled" },
    .{ .struct_name = "AvatarInfo", .field_name = "cur_form_id" },
    .{ .struct_name = "MiscData", .field_name = "post_girl" },
    .{ .struct_name = "MiscData", .field_name = "photo_camera" },
    .{ .struct_name = "MiscSync", .field_name = "post_girl" },
    .{ .struct_name = "MiscSync", .field_name = "photo_camera" },
    .{ .struct_name = "PhotoCameraData", .field_name = "master_mode" },
    .{ .struct_name = "PhotoCameraData", .field_name = "photo_filter" },
    .{ .struct_name = "PhotoCameraData", .field_name = "camera_stickers" },
    .{ .struct_name = "PhotoCameraData", .field_name = "avatar_action" },
    .{ .struct_name = "PhotoCameraData", .field_name = "photo_frame" },
    .{ .struct_name = "PhotoCameraSync", .field_name = "master_mode" },
    .{ .struct_name = "PhotoCameraSync", .field_name = "photo_filter" },
    .{ .struct_name = "PhotoCameraSync", .field_name = "camera_stickers" },
    .{ .struct_name = "PhotoCameraSync", .field_name = "avatar_action" },
    .{ .struct_name = "PhotoCameraSync", .field_name = "photo_frame" },
    .{ .struct_name = "VideoGetInfoScRsp", .field_name = "video_key_v2_map" },
};

fn isOptionalStruct(comptime name: []const u8) bool {
    for (optional_structs) |opt| {
        if (std.mem.eql(u8, name, opt)) return true;
    }
    return false;
}

fn isOptionalField(comptime struct_name: []const u8, comptime field_name: []const u8) bool {
    for (optional_fields) |opt| {
        if (std.mem.eql(u8, struct_name, opt.struct_name) and
            std.mem.eql(u8, field_name, opt.field_name))
        {
            return true;
        }
    }
    return false;
}

pub fn isPlaceholderUpper11(name: []const u8) bool {
    if (name.len != 11) return false;
    for (name) |c| {
        if (c < 'A' or c > 'Z') return false;
    }
    return true;
}

pub fn verifyAethonSchema(comptime aethon_ns: type, comptime desc_ns: type) void {
    comptime {
        @setEvalBranchQuota(2_000_000);

        // 1. Validate descriptor file header metadata
        if (!@hasDecl(desc_ns, "schema_magic")) @compileError("Aethon desc missing schema_magic");
        if (!std.mem.eql(u8, desc_ns.schema_magic, "AETHON01")) @compileError("Aethon desc schema_magic must be AETHON01");
        if (!@hasDecl(desc_ns, "client_version") or desc_ns.client_version.len == 0) @compileError("Aethon desc missing client_version");
        if (!@hasDecl(desc_ns, "pe_timestamp") or desc_ns.pe_timestamp == 0) @compileError("Aethon desc missing pe_timestamp");

        // 2. Collect top-level descriptor structs and validate global cmd_id uniqueness and hygiene
        const desc_decls = @typeInfo(desc_ns).@"struct".decl_names;
        var desc_names: [desc_decls.len][]const u8 = undefined;
        var desc_count: usize = 0;
        var seen_cmds: [16_384]bool = @splat(false);
        for (desc_decls) |decl_name| {
            if (isPlaceholderUpper11(decl_name)) @compileError("Unmapped uppercase identifier in Aethon desc: " ++ decl_name);
            const val = @field(desc_ns, decl_name);
            if (@TypeOf(val) != type) continue;
            if (@typeInfo(val) != .@"struct") continue;
            desc_names[desc_count] = decl_name;
            desc_count += 1;
            if (@hasDecl(val, "cmd_id")) {
                const cid: u16 = val.cmd_id;
                if (cid == 0) @compileError("Aethon desc cmd_id must be non-zero: " ++ decl_name);
                if (cid >= seen_cmds.len) @compileError("Aethon desc cmd_id exceeds check range: " ++ decl_name);
                if (seen_cmds[cid]) @compileError("Duplicate cmd_id in Aethon desc: " ++ decl_name);
                seen_cmds[cid] = true;
            }
            for (@typeInfo(val).@"struct".decl_names) |ddecl| {
                if (std.mem.endsWith(u8, ddecl, "_field_desc")) {
                    const base = ddecl[0 .. ddecl.len - "_field_desc".len];
                    if (isPlaceholderUpper11(base)) @compileError("Unmapped uppercase field in Aethon desc: " ++ decl_name ++ "." ++ base);
                }
            }
        }
        var verified_types: [desc_decls.len]?type = @splat(null);

        // 3. Validate every semantic struct in aethon_ns recursively
        for (@typeInfo(aethon_ns).@"struct".decl_names) |decl_name| {
            if (isPlaceholderUpper11(decl_name)) @compileError("Unmapped uppercase identifier in Aethon schema: " ++ decl_name);
            const val = @field(aethon_ns, decl_name);
            if (@TypeOf(val) != type) continue;
            switch (@typeInfo(val)) {
                .@"struct" => verifyStructRecursive(val, desc_ns, decl_name, 0, desc_names[0..desc_count], verified_types[0..desc_count]),
                .@"enum" => |e| {
                    if (e.mode != .nonexhaustive) @compileError("Aethon wire enum must be non-exhaustive: " ++ decl_name);
                    for (e.field_names) |ename| {
                        if (isPlaceholderUpper11(ename)) @compileError("Unmapped uppercase enum member in Aethon: " ++ decl_name ++ "." ++ ename);
                    }
                },
                else => {},
            }
        }

        // 4. Reject unreferenced orphan structs in desc_ns
        for (desc_names[0..desc_count], verified_types[0..desc_count]) |decl_name, verified| {
            if (verified == null) @compileError("Orphan struct in Aethon desc: " ++ decl_name);
        }
    }
}

fn findDescIndex(comptime desc_names: []const []const u8, comptime target: []const u8) ?usize {
    for (desc_names, 0..) |name, idx| {
        if (std.mem.eql(u8, name, target)) return idx;
    }
    return null;
}

fn verifyStructRecursive(
    comptime T: type,
    comptime desc_ns: type,
    comptime path: []const u8,
    comptime depth: usize,
    comptime desc_names: []const []const u8,
    comptime verified_types: []?type,
) void {
    if (depth > 16) @compileError("Aethon schema recursion depth exceeded at " ++ path);
    if (!@hasDecl(T, "pb_desc_name")) @compileError("Aethon struct missing pub const pb_desc_name: " ++ path);
    const desc_name = T.pb_desc_name;
    if (!@hasDecl(desc_ns, desc_name)) {
        // Only allow whitelisted optional structs to be absent at top-level scan;
        // an active field referencing a missing child descriptor is a half-pruned error.
        if (depth == 0 and isOptionalStruct(desc_name)) return;
        @compileError("Aethon desc missing struct: " ++ desc_name ++ " (referenced from " ++ path ++ ")");
    }
    const desc_idx = findDescIndex(desc_names, desc_name);
    if (desc_idx) |idx| {
        if (verified_types[idx] == T) return;
    }
    const Desc = @field(desc_ns, desc_name);

    const info = @typeInfo(T).@"struct";
    var seen_numbers: [128]u29 = @splat(0);
    var seen_count: usize = 0;

    for (info.field_names, info.field_types) |fname, FT| {
        if (isPlaceholderUpper11(fname)) @compileError("Unmapped uppercase field in Aethon struct: " ++ path ++ "." ++ fname);
        if (oneofUnion(FT)) |Oneof| {
            const uinfo = @typeInfo(Oneof).@"union";
            for (uinfo.field_names, uinfo.field_types) |vname, VT| {
                if (isPlaceholderUpper11(vname)) @compileError("Unmapped uppercase oneof variant in Aethon: " ++ path ++ "." ++ vname);
                if (!@hasDecl(Desc, vname ++ "_field_desc") and isOptionalField(desc_name, vname)) continue;
                verifyFieldDesc(Desc, VT, vname, path ++ "." ++ vname, &seen_numbers, &seen_count);
                verifyChildType(VT, desc_ns, path ++ "." ++ vname, depth + 1, desc_names, verified_types);
            }
        } else {
            if (!@hasDecl(Desc, fname ++ "_field_desc") and isOptionalField(desc_name, fname)) continue;
            verifyFieldDesc(Desc, FT, fname, path ++ "." ++ fname, &seen_numbers, &seen_count);
            verifyChildType(FT, desc_ns, path ++ "." ++ fname, depth + 1, desc_names, verified_types);
        }
    }
    if (desc_idx) |idx| {
        verified_types[idx] = T;
    }
}

fn unwrapFieldType(comptime FT: type) type {
    return switch (@typeInfo(FT)) {
        .optional => |opt| unwrapFieldType(opt.child),
        .@"struct" => blk: {
            if (@hasDecl(FT, "is_bounded_list") and FT.is_bounded_list) {
                break :blk unwrapFieldType(FT.Child);
            }
            if (@hasField(FT, "items")) {
                switch (@typeInfo(@FieldType(FT, "items"))) {
                    .pointer => |ptr| if (FT == std.ArrayList(ptr.child)) break :blk unwrapFieldType(ptr.child),
                    else => {},
                }
            }
            break :blk FT;
        },
        else => FT,
    };
}

fn verifyFieldEncoding(comptime FT: type, comptime fd: FieldDesc, comptime path: []const u8) void {
    const Inner = unwrapFieldType(FT);
    if (fd.encoding == .zig_zag) {
        if (Inner != i32 and Inner != i64) {
            @compileError("Aethon zig_zag encoding is only valid for i32/i64 fields at " ++ path ++ ": " ++ @typeName(Inner));
        }
    }
    if (fd.xor != 0) {
        if (Inner != u32 and Inner != i32 and Inner != u64 and Inner != i64) {
            @compileError("Aethon xor mask is only valid for u32/i32/u64/i64 fields at " ++ path ++ ": " ++ @typeName(Inner));
        }
    }
}

fn verifyFieldDesc(
    comptime Desc: type,
    comptime FT: type,
    comptime name: []const u8,
    comptime path: []const u8,
    comptime seen_numbers: *[128]u29,
    comptime seen_count: *usize,
) void {
    const desc_decl = name ++ "_field_desc";
    if (!@hasDecl(Desc, desc_decl)) @compileError("Aethon desc missing " ++ desc_decl ++ " for " ++ path);
    const fd: FieldDesc = @field(Desc, desc_decl);
    if (fd.number == 0) @compileError("Aethon desc has zero field number for " ++ path);
    verifyFieldEncoding(FT, fd, path);
    for (seen_numbers[0..seen_count.*]) |prev| {
        if (prev == fd.number) @compileError("Duplicate field number in Aethon desc for " ++ path);
    }
    seen_numbers[seen_count.*] = fd.number;
    seen_count.* += 1;
}

fn verifyChildType(
    comptime FT: type,
    comptime desc_ns: type,
    comptime path: []const u8,
    comptime depth: usize,
    comptime desc_names: []const []const u8,
    comptime verified_types: []?type,
) void {
    switch (FT) {
        bool, u32, i32, u64, i64, f32, f64, []const u8 => return,
        else => {},
    }
    switch (@typeInfo(FT)) {
        .optional => |opt| verifyChildType(opt.child, desc_ns, path, depth, desc_names, verified_types),
        .@"enum" => {},
        .@"struct" => {
            if (@hasDecl(FT, "is_key_value") and FT.is_key_value) {
                if (!@hasDecl(FT, "key_field_desc") or !@hasDecl(FT, "value_field_desc")) {
                    @compileError("KeyValue missing key/value field_desc at " ++ path);
                }
                const kfd: FieldDesc = FT.key_field_desc;
                const vfd: FieldDesc = FT.value_field_desc;
                if (kfd.number != 1) @compileError("KeyValue key_field_desc.number must be 1 at " ++ path);
                if (vfd.number != 2) @compileError("KeyValue value_field_desc.number must be 2 at " ++ path);
                verifyFieldEncoding(FT.Key, kfd, path ++ ".key");
                verifyFieldEncoding(FT.Value, vfd, path ++ ".value");
                verifyChildType(FT.Key, desc_ns, path ++ ".key", depth + 1, desc_names, verified_types);
                verifyChildType(FT.Value, desc_ns, path ++ ".value", depth + 1, desc_names, verified_types);
                return;
            }
            if (@hasDecl(FT, "is_bounded_list") and FT.is_bounded_list) {
                verifyChildType(FT.Child, desc_ns, path, depth, desc_names, verified_types);
                return;
            }
            if (@hasField(FT, "items")) {
                switch (@typeInfo(@FieldType(FT, "items"))) {
                    .pointer => |ptr| if (FT == std.ArrayList(ptr.child)) {
                        verifyChildType(ptr.child, desc_ns, path, depth, desc_names, verified_types);
                        return;
                    },
                    else => {},
                }
            }
            verifyStructRecursive(FT, desc_ns, path, depth, desc_names, verified_types);
        },
        else => @compileError("Unsupported Aethon field type at " ++ path ++ ": " ++ @typeName(FT)),
    }
}

fn oneofUnion(comptime T: type) ?type {
    return switch (@typeInfo(T)) {
        .optional => |opt| if (@typeInfo(opt.child) == .@"union") opt.child else null,
        else => null,
    };
}
