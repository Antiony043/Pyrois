// SPDX-License-Identifier: AGPL-3.0-only
//! Pyrois Phlegon scene object table (`PHLEGON1` CRC-32 columnar binary) and
//! human-readable runtime-parsed ZON scene graphs (`graphs/{main_city,interacts}.zon`).
//!
//! All binary integers are read and written explicitly as little-endian; no
//! native-layout casts are performed on unvalidated input.
const std = @import("std");
const Allocator = std.mem.Allocator;

pub const objects_filename = "bincfg/main_city_objects.phlegon";
pub const main_city_filename = "graphs/main_city.zon";
pub const interacts_filename = "graphs/interacts.zon";

pub const magic: [8]u8 = "PHLEGON1".*;
pub const format_version: u32 = 1;

pub const Object = struct {
    tag_id: u32,
    default_interact_id: u32,
    name: []const u8,
};

pub const Action = union(enum) {
    create_npc: u32,
    change_interact: struct { tag_id: u32, interact_id: u32 },
    switch_section: struct { section_id: u32, transform_id: []const u8, camera_x: u32 = 0, camera_y: u32 = 0 },
    open_ui: struct { ui: []const u8 = "", store_template_id: u32 = 0 },
};

pub const Event = struct {
    id: u32,
    actions: []const Action,
};

pub const GraphKind = enum { main_city, interacts };

pub const Graph = struct {
    events: []const Event = &.{},

    pub fn find(graph: *const Graph, id: u32) ?*const Event {
        const idx = std.sort.binarySearch(Event, graph.events, id, struct {
            fn cmp(target: u32, event: Event) std.math.Order {
                return std.math.order(target, event.id);
            }
        }.cmp) orelse return null;
        return &graph.events[idx];
    }
};

pub const ObjectsHeader = extern struct {
    magic: [8]u8,
    version: u32,
    crc32: u32,
    count: u32,
    tags: u32,
    interacts: u32,
    names: u32,
    strings: u32,

    comptime {
        std.debug.assert(@sizeOf(ObjectsHeader) == 36);
        std.debug.assert(std.meta.hasUniqueRepresentation(ObjectsHeader));
    }
};

/// Encodes `objects` into a self-verifying `PHLEGON1` columnar binary with IEEE CRC-32.
/// Returned buffer belongs to `allocator`.
pub fn encodeObjects(allocator: Allocator, objects: []const Object) ![]u8 {
    if (objects.len > std.math.maxInt(u32)) return error.InvalidSceneData;
    const count: u32 = @intCast(objects.len);

    var string_pool: std.ArrayList(u8) = .empty;
    defer string_pool.deinit(allocator);
    const name_offsets = try allocator.alloc(u32, objects.len);
    defer allocator.free(name_offsets);

    for (objects, 0..) |object, idx| {
        if (object.tag_id == 0) return error.InvalidSceneData;
        if (object.name.len == 0) {
            name_offsets[idx] = std.math.maxInt(u32);
        } else {
            if (std.mem.findScalar(u8, object.name, 0) != null) return error.InvalidSceneData;
            if (string_pool.items.len > std.math.maxInt(u32)) return error.InvalidSceneData;
            name_offsets[idx] = @intCast(string_pool.items.len);
            try string_pool.appendSlice(allocator, object.name);
            try string_pool.append(allocator, 0);
        }
    }

    const header_size: usize = @sizeOf(ObjectsHeader);
    const col_bytes: usize = objects.len * 4;
    const tags_off: usize = header_size;
    const interacts_off: usize = tags_off + col_bytes;
    const names_off: usize = interacts_off + col_bytes;
    const strings_off: usize = names_off + col_bytes;
    const total_len: usize = strings_off + string_pool.items.len;
    if (total_len > std.math.maxInt(u32)) return error.InvalidSceneData;

    const out = try allocator.alloc(u8, total_len);
    errdefer allocator.free(out);

    @memcpy(out[0..8], &magic);
    std.mem.writeInt(u32, out[8..12], format_version, .little);
    std.mem.writeInt(u32, out[12..16], 0, .little);
    std.mem.writeInt(u32, out[16..20], count, .little);
    std.mem.writeInt(u32, out[20..24], @intCast(tags_off), .little);
    std.mem.writeInt(u32, out[24..28], @intCast(interacts_off), .little);
    std.mem.writeInt(u32, out[28..32], @intCast(names_off), .little);
    std.mem.writeInt(u32, out[32..36], @intCast(strings_off), .little);

    for (objects, 0..) |object, idx| {
        std.mem.writeInt(u32, out[tags_off + idx * 4 ..][0..4], object.tag_id, .little);
        std.mem.writeInt(u32, out[interacts_off + idx * 4 ..][0..4], object.default_interact_id, .little);
        std.mem.writeInt(u32, out[names_off + idx * 4 ..][0..4], name_offsets[idx], .little);
    }
    @memcpy(out[strings_off..], string_pool.items);

    const crc = std.hash.Crc32.hash(out[16..]);
    std.mem.writeInt(u32, out[12..16], crc, .little);
    return out;
}

/// Decodes a `PHLEGON1` scene object table with magic, version, CRC-32, and
/// offset bounds validation. The returned slice belongs to `allocator`; object
/// names borrow `bytes`, which must outlive the returned slice.
pub fn decodeObjects(allocator: Allocator, bytes: []const u8) ![]const Object {
    if (bytes.len < @sizeOf(ObjectsHeader) or bytes.len > std.math.maxInt(u32)) return error.InvalidSceneData;
    if (!std.mem.eql(u8, bytes[0..8], &magic)) return error.InvalidSceneData;
    if (try word(bytes, 8) != format_version) return error.InvalidSceneData;
    const expected_crc = try word(bytes, 12);
    if (std.hash.Crc32.hash(bytes[16..]) != expected_crc) return error.InvalidSceneData;

    const count = try word(bytes, 16);
    const tags = try word(bytes, 20);
    const interacts = try word(bytes, 24);
    const names = try word(bytes, 28);
    const strings = try word(bytes, 32);
    if (tags < @sizeOf(ObjectsHeader) or tags > interacts or interacts > names or names > strings or strings > bytes.len) {
        return error.InvalidSceneData;
    }
    if ((tags & 3) != 0 or (interacts & 3) != 0 or (names & 3) != 0) return error.InvalidSceneData;

    const tag_table = try span(bytes, tags, count, 4, interacts);
    const interact_table = try span(bytes, interacts, count, 4, names);
    const name_table = try span(bytes, names, count, 4, strings);
    const objects = try allocator.alloc(Object, count);
    errdefer allocator.free(objects);
    for (objects, 0..) |*object, index| {
        object.* = .{
            .tag_id = try word(tag_table, index * 4),
            .default_interact_id = try word(interact_table, index * 4),
            .name = try string(bytes[strings..], try word(name_table, index * 4)),
        };
        if (object.tag_id == 0) return error.InvalidSceneData;
    }
    return objects;
}

/// Parses a human-readable ZON scene graph (`graphs/main_city.zon` or
/// `graphs/interacts.zon`) directly into `arena`, validates event/action
/// invariants, sorts events by `id`, and rejects duplicate IDs.
pub fn parseGraphZon(
    gpa: Allocator,
    arena: Allocator,
    source: [:0]const u8,
    kind: GraphKind,
    zon_diag: ?*std.zon.parse.Diagnostics,
) !Graph {
    var local_diag: std.zon.parse.Diagnostics = undefined;
    const events = try std.zon.parse.fromSlice([]Event, .{
        .gpa = gpa,
        .arena = arena,
        .source = source,
        .diagnostics = zon_diag orelse &local_diag,
    });
    for (events) |event| {
        if (event.id == 0) return error.InvalidSceneData;
        for (event.actions) |action| switch (action) {
            .create_npc => |npc_id| {
                if (kind == .interacts) return error.InvalidSceneData;
                if (npc_id == 0) return error.InvalidSceneData;
            },
            .change_interact => |chg| {
                if (kind == .interacts) return error.InvalidSceneData;
                if (chg.tag_id == 0) return error.InvalidSceneData;
            },
            .switch_section => |sw| {
                if (kind == .main_city) return error.InvalidSceneData;
                if (sw.section_id == 0) return error.InvalidSceneData;
            },
            .open_ui => {
                if (kind == .main_city) return error.InvalidSceneData;
            },
        };
    }
    std.sort.pdq(Event, events, {}, struct {
        fn lessThan(_: void, a: Event, b: Event) bool {
            return a.id < b.id;
        }
    }.lessThan);
    for (1..events.len) |i| {
        if (events[i - 1].id == events[i].id) return error.DuplicateSceneId;
    }
    return .{ .events = events };
}

fn word(bytes: []const u8, offset: usize) !u32 {
    if (offset > bytes.len or bytes.len - offset < 4) return error.InvalidSceneData;
    return std.mem.readInt(u32, bytes[offset..][0..4], .little);
}

fn span(bytes: []const u8, start: u32, count: u32, stride: usize, end: u32) ![]const u8 {
    const size = @as(u64, count) * stride;
    if (start > end or end > bytes.len or size > end - start) return error.InvalidSceneData;
    return bytes[start..][0..@intCast(size)];
}

fn string(bytes: []const u8, offset: u32) ![]const u8 {
    if (offset == std.math.maxInt(u32)) return "";
    if (offset >= bytes.len) return error.InvalidSceneData;
    const end = std.mem.findScalar(u8, bytes[offset..], 0) orelse return error.InvalidSceneData;
    return bytes[offset..][0..end];
}

test "parseGraphZon rejects main-city-only actions in interacts graphs" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectError(error.InvalidSceneData, parseGraphZon(
        std.testing.allocator,
        arena.allocator(),
        ".{ .{ .id = 1, .actions = .{ .{ .create_npc = 100 } } } }",
        .interacts,
        null,
    ));
    try std.testing.expectError(error.InvalidSceneData, parseGraphZon(
        std.testing.allocator,
        arena.allocator(),
        ".{ .{ .id = 1, .actions = .{ .{ .change_interact = .{ .tag_id = 10, .interact_id = 20 } } } } }",
        .interacts,
        null,
    ));
}
