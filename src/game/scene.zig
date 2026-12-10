// SPDX-License-Identifier: AGPL-3.0-only
// Binary formats: Remielle 749186529dacfdc543cec6af3485802cf9229852,
// gamesv/src/Assets/{graphs,templates/main_city_object}.zig.
// Copyright (c) 2026 ReversedRooms; see ../../vendor/remielle/LICENSE.
// Modified 2026-11 by Antiony043 (Pyrois).
// All integers are read explicitly as little endian; no native-layout casts.
const std = @import("std");
const Allocator = std.mem.Allocator;

pub const Object = struct { tag_id: u32, default_interact_id: u32, name: []const u8 };
pub const Action = union(enum) {
    create_npc: u32,
    change_interact: struct { tag_id: u32, interact_id: u32 },
    switch_section: struct { section_id: u32, transform_id: []const u8, camera_x: u32, camera_y: u32 },
    open_ui: struct { ui: []const u8, store_template_id: u32 },
};
pub const Event = struct { id: u32, actions: []const Action };
pub const Graph = struct {
    events: []const Event = &.{},
    actions: []const Action = &.{},
    pub fn deinit(graph: *Graph, allocator: Allocator) void {
        allocator.free(graph.events);
        allocator.free(graph.actions);
        graph.* = undefined;
    }
    pub fn find(graph: *const Graph, id: u32) ?*const Event {
        const idx = std.sort.binarySearch(Event, graph.events, id, struct {
            fn cmp(target: u32, event: Event) std.math.Order {
                return std.math.order(target, event.id);
            }
        }.cmp) orelse return null;
        return &graph.events[idx];
    }
};

const ObjectsHeader = extern struct {
    count: u32,
    tags: u32,
    interacts: u32,
    names: u32,
    strings: u32,

    comptime {
        std.debug.assert(@sizeOf(ObjectsHeader) == 20);
        std.debug.assert(std.meta.hasUniqueRepresentation(ObjectsHeader));
    }
};

const MainCityHeader = extern struct {
    count: u32,
    ids: u32,
    events: u32,
    actions: u32,
    changes: u32,

    comptime {
        std.debug.assert(@sizeOf(MainCityHeader) == 20);
        std.debug.assert(std.meta.hasUniqueRepresentation(MainCityHeader));
    }
};

const InteractsHeader = extern struct {
    count: u32,
    ids: u32,
    events: u32,
    actions: u32,
    changes: u32,
    sections: u32,
    uis: u32,
    strings: u32,

    comptime {
        std.debug.assert(@sizeOf(InteractsHeader) == 32);
        std.debug.assert(std.meta.hasUniqueRepresentation(InteractsHeader));
    }
};

/// The returned allocation belongs to allocator; strings borrow bytes. The
/// caller keeps bytes alive until the objects are no longer used.
pub fn decodeObjects(allocator: Allocator, bytes: []const u8) ![]const Object {
    if (bytes.len < @sizeOf(ObjectsHeader)) return error.InvalidSceneData;
    const count = try word(bytes, 0);
    const tags = try word(bytes, 4);
    const interacts = try word(bytes, 8);
    const names = try word(bytes, 12);
    const strings = try word(bytes, 16);
    if (tags < 20 or tags > interacts or interacts > names or names > strings or strings > bytes.len) return error.InvalidSceneData;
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

/// Graph arrays belong to allocator; strings borrow bytes. Error frees arrays
/// created by this operation, so callers may also use a general allocator.
pub fn decodeGraph(allocator: Allocator, bytes: []const u8, kind: enum { main_city, interacts }) !Graph {
    const header_size: usize = if (kind == .main_city) @sizeOf(MainCityHeader) else @sizeOf(InteractsHeader);
    if (bytes.len < header_size or bytes.len > std.math.maxInt(u32)) return error.InvalidSceneData;
    const count = try word(bytes, 0);
    var offsets: [7]u32 = @splat(@intCast(bytes.len));
    const offset_count: usize = if (kind == .main_city) 4 else 7;
    for (offsets[0..offset_count], 0..) |*offset, index| offset.* = try word(bytes, 4 + index * 4);
    var previous: usize = header_size;
    for (offsets) |offset| {
        if (offset < previous or offset > bytes.len) return error.InvalidSceneData;
        previous = offset;
    }
    const ids = try span(bytes, offsets[0], count, 4, offsets[1]);
    const event_bytes = try span(bytes, offsets[1], count, 8, offsets[2]);
    const action_bytes = bytes[offsets[2]..offsets[3]];
    if (action_bytes.len % 8 != 0) return error.InvalidSceneData;
    const change_bytes = bytes[offsets[3]..offsets[4]];
    const section_bytes = bytes[offsets[4]..offsets[5]];
    const ui_bytes = bytes[offsets[5]..offsets[6]];
    const strings = bytes[offsets[6]..];
    if (change_bytes.len % 8 != 0 or section_bytes.len % 16 != 0 or ui_bytes.len % 8 != 0) return error.InvalidSceneData;
    const actions = try allocator.alloc(Action, action_bytes.len / 8);
    errdefer allocator.free(actions);
    for (actions, 0..) |*action, index| {
        const tag = try word(action_bytes, index * 8);
        const data = try word(action_bytes, index * 8 + 4);
        action.* = switch (tag) {
            1 => .{ .create_npc = data },
            2 => change: {
                const extra = try entry(change_bytes, data, 8);
                break :change .{ .change_interact = .{ .tag_id = try word(extra, 0), .interact_id = try word(extra, 4) } };
            },
            3 => section: {
                if (kind == .main_city) return error.InvalidSceneData;
                const extra = try entry(section_bytes, data, 16);
                break :section .{ .switch_section = .{
                    .section_id = try word(extra, 0),
                    .transform_id = try string(strings, try word(extra, 4)),
                    .camera_x = try word(extra, 8),
                    .camera_y = try word(extra, 12),
                } };
            },
            4 => ui: {
                if (kind == .main_city) return error.InvalidSceneData;
                const extra = try entry(ui_bytes, data, 8);
                break :ui .{ .open_ui = .{ .ui = try string(strings, try word(extra, 0)), .store_template_id = try word(extra, 4) } };
            },
            else => return error.InvalidSceneData,
        };
    }
    const events = try allocator.alloc(Event, count);
    errdefer allocator.free(events);
    for (events, 0..) |*event, index| {
        const begin = try word(event_bytes, index * 8);
        const end = try word(event_bytes, index * 8 + 4);
        if (begin > end or end > actions.len) return error.InvalidSceneData;
        const id = try word(ids, index * 4);
        if (id == 0) return error.InvalidSceneData;
        event.* = .{ .id = id, .actions = actions[begin..end] };
    }
    std.sort.pdq(Event, events, {}, struct {
        fn lessThan(_: void, a: Event, b: Event) bool {
            return a.id < b.id;
        }
    }.lessThan);
    for (1..events.len) |i| {
        if (events[i - 1].id == events[i].id) return error.DuplicateSceneId;
    }
    return .{ .events = events, .actions = actions };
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
fn entry(bytes: []const u8, index: u32, stride: usize) ![]const u8 {
    const start = @as(u64, index) * stride;
    if (start > bytes.len or bytes.len - start < stride) return error.InvalidSceneData;
    return bytes[@intCast(start)..][0..stride];
}
fn string(bytes: []const u8, offset: u32) ![]const u8 {
    if (offset == std.math.maxInt(u32)) return "";
    if (offset >= bytes.len) return error.InvalidSceneData;
    const end = std.mem.findScalar(u8, bytes[offset..], 0) orelse return error.InvalidSceneData;
    return bytes[offset..][0..end];
}
