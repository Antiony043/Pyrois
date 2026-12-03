// SPDX-License-Identifier: AGPL-3.0-only

//! World map area unlocking and portal list handlers.

const std = @import("std");
const Context = @import("context.zig").Context;
const pb = @import("protocol").pb.main;

pub fn handleAreaMap(ctx: *Context(pb.GetAreaMapDataCsReq), _: pb.GetAreaMapDataCsReq) !void {
    const arena = ctx.arena();
    const assets = ctx.assets();
    var groups: std.ArrayList(pb.AreaGroupInfo) = .empty;
    var streets: std.ArrayList(pb.AreaStreetInfo) = .empty;
    for (assets.area_groups) |group| {
        try groups.append(arena, .{ .group_id = group.area_group_id, .area_progress = 99, .is_unlocked = true });
    }
    for (assets.areas) |area| {
        try streets.append(arena, unlockedStreet(area.area_id));
    }
    for (assets.big_scene_portals) |portal| {
        try groups.append(arena, .{ .group_id = portal.area_id, .area_progress = 99, .is_unlocked = true });
        try streets.append(arena, unlockedStreet(portal.area_id));
    }
    try ctx.respond(pb.GetAreaMapDataScRsp{ .data = .{ .group = groups, .street = streets } });
}

pub fn handleNewAreaPortalList(ctx: *Context(pb.GetNewAreaPortalListCsReq), _: pb.GetNewAreaPortalListCsReq) !void {
    try ctx.respondMinimal();
}

fn unlockedStreet(area_id: u32) pb.AreaStreetInfo {
    return .{
        .area_id = area_id,
        .area_progress = 99,
        .is_unlocked = true,
        .is_area_pop_show = true,
        .is_urban_area_show = true,
        .is_3d_area_show = true,
    };
}
