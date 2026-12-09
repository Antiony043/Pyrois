// SPDX-License-Identifier: AGPL-3.0-only

//! Overworld hub, scene entry, time progression, position saving, and NPC interactions.

const std = @import("std");
const Assets = @import("../assets.zig");
const Player = @import("../player.zig");
const ext = @import("../ext_proto.zig");
const pack = @import("pack.zig");
const Context = @import("context.zig").Context;
const codec = @import("protocol").pb;
const pb = codec.main;
const Allocator = std.mem.Allocator;

const UiPageTarget = struct { interact_id: i32, store_id: u32, ui: []const u8 };
const SectionSwitchTarget = struct { interact_id: i32, section_id: u32, transform: []const u8 };

const ui_targets = [_]UiPageTarget{
    .{ .interact_id = 15001405, .store_id = 1141, .ui = "UIMusicPlayerPageController" },
    .{ .interact_id = 10000009, .store_id = 1161, .ui = "UIYorozuyaPage" },
    .{ .interact_id = 10000010, .store_id = 1191, .ui = "UIMainStoryPage" },
    .{ .interact_id = 10000013, .store_id = 1011, .ui = "UIRamenStorePageController" },
    .{ .interact_id = 10000024, .store_id = 1021, .ui = "UICafePageController" },
    .{ .interact_id = 15000602, .store_id = 1022, .ui = "UICafePageController" },
    .{ .interact_id = 10000028, .store_id = 1031, .ui = "UIBangbooModGaragePageController" },
    .{ .interact_id = 15000301, .store_id = 1061, .ui = "UINewsStandPageController" },
    .{ .interact_id = 15000302, .store_id = 1062, .ui = "UINewsStandPageController" },
    .{ .interact_id = 15000401, .store_id = 1071, .ui = "UITrendyStorePageController" },
    .{ .interact_id = 15001103, .store_id = 2002, .ui = "UIBattlePortal_HadalZonePageController" },
    .{ .interact_id = 15001111, .store_id = 2016, .ui = "UIBattlePortal_HadalZoneV2PageController" },
    .{ .interact_id = 15001106, .store_id = 2010, .ui = "UIMainCityTelescopePageController" },
    .{ .interact_id = 15001108, .store_id = 2014, .ui = "UIDoubleElitePageController" },
    .{ .interact_id = 15001109, .store_id = 2012, .ui = "UIVRBossBattlePageController" },
};

const custom_npc_interacts = [_]struct { tag_id: u32, interact_id: u32 }{
    .{ .tag_id = 102302, .interact_id = 15001108 }, // Routine Cleanup (RC)
    .{ .tag_id = 102102, .interact_id = 15001109 }, // Notorious Hunt (NH)
};

const section_switch_targets = [_]SectionSwitchTarget{
    .{ .interact_id = 10000001, .section_id = 2, .transform = "Workshop_PlayerPos_FromStreet" },
    .{ .interact_id = 10000002, .section_id = 3, .transform = "Garage_PlayerPos_FromStreet" },
    .{ .interact_id = 10000003, .section_id = 1, .transform = "Street_PlayerPos_FromWorkshop" },
    .{ .interact_id = 10000004, .section_id = 3, .transform = "Garage_PlayerPos_FromWorkshop" },
    .{ .interact_id = 10000005, .section_id = 1, .transform = "Street_PlayerPos_FromGarage" },
    .{ .interact_id = 10000006, .section_id = 2, .transform = "Workshop_PlayerPos_FromGarage" },
    .{ .interact_id = 10000016, .section_id = 3, .transform = "Garage_PlayerPos_FromStreet2" },
    .{ .interact_id = 10000017, .section_id = 1, .transform = "Street_PlayerPos_FromGarage2" },
    .{ .interact_id = 15001702, .section_id = 103, .transform = "FortuneHIA_PlayerPos_Default" },
    .{ .interact_id = 15001303, .section_id = 101, .transform = "FortuneSquare_PlayerPos_ToHIA01" },
};

const teleport_ui_interact_id: i32 = 10000021;
const fallback_tip_id: u32 = 999200027;

pub fn handleEnterWorld(comptime Request: type) fn (*Context(Request), Request) anyerror!void {
    return struct {
        fn call(ctx: *Context(Request), _: Request) !void {
            const player = ctx.player();
            const assets = ctx.assets();
            const arena = ctx.arena();
            if (player.big_scene.cur_floor_id != 0) if (assets.world.findFloor(player.big_scene.cur_floor_id)) |floor| {
                try ctx.notify(pack.packEnterFloor(player, floor));
                try ctx.respondMinimal();
                ctx.session().view_objects = null;
                return;
            };
            try ctx.notify(try packScene(arena, assets, player, &player.hall));
            try ctx.respondMinimal();
        }
    }.call;
}

pub fn handleEnterSection(ctx: *Context(pb.EnterSectionCsReq), request: pb.EnterSectionCsReq) !void {
    const player = ctx.player();
    const assets = ctx.assets();
    const arena = ctx.arena();
    const owner = ctx.edit().allocator;
    const section = assets.findSection(request.section_id) orelse {
        try ctx.fail(.scene_not_found);
        return;
    };
    if (section.name.len == 0 or request.transform_id.len > 127 or !std.unicode.utf8ValidateSlice(request.transform_id)) {
        try ctx.fail(.scene_not_found);
        return;
    }
    const next: Player.Hall = .{
        .section_id = @fromBackingInt(@intCast(request.section_id)),
        .transform_id = try owner.dupe(u8, request.transform_id),
    };
    errdefer owner.free(next.transform_id);
    try ctx.notify(try packScene(arena, assets, player, &next));
    try ctx.respondMinimal();
    if (player.hall.section_id != next.section_id or player.hall.transform != null or !std.mem.eql(u8, player.hall.transform_id, next.transform_id) or player.big_scene.cur_floor_id != 0) {
        ctx.edit().needs_save.* = true;
    }
    owner.free(player.hall.transform_id);
    player.hall = next;
    player.big_scene.cur_floor_id = 0;
    ctx.session().view_objects = null;
}

pub fn handleEnterSectionComplete(ctx: *Context(pb.EnterSectionCompleteCsReq), _: pb.EnterSectionCompleteCsReq) !void {
    try ctx.respondMinimal();
}

pub fn handleSectionRefresh(ctx: *Context(pb.SectionRefreshCsReq), _: pb.SectionRefreshCsReq) !void {
    try ctx.respondMinimal();
}

pub fn handleSavePos(ctx: *Context(pb.SavePosInMainCityCsReq), request: pb.SavePosInMainCityCsReq) !void {
    const player = ctx.player();
    var next: ?Player.Transform = null;
    if (request.real_save) {
        if (ctx.assets().findSection(request.section_id) == null) {
            try ctx.fail(.scene_not_found);
            return;
        }
        if (request.section_id == @backingInt(player.hall.section_id)) if (request.position) |transform| {
            if (transform.position.items.len != 3 or transform.rotation.items.len != 3) {
                try ctx.fail(.invalid_request_data);
                return;
            }
            for (transform.position.items) |value| if (!std.math.isFinite(value)) {
                try ctx.fail(.invalid_request_data);
                return;
            };
            for (transform.rotation.items) |value| if (!std.math.isFinite(value)) {
                try ctx.fail(.invalid_request_data);
                return;
            };
            next = .{
                .position = .{ .x = transform.position.items[0], .y = transform.position.items[1], .z = transform.position.items[2] },
                .rotation = .{ .x = transform.rotation.items[0], .y = transform.rotation.items[1], .z = transform.rotation.items[2] },
            };
        };
    }
    try ctx.respondMinimal();
    if (next) |transform| {
        if (player.hall.transform == null or !std.meta.eql(player.hall.transform.?, transform)) ctx.edit().needs_save.* = true;
        ctx.edit().allocator.free(player.hall.transform_id);
        player.hall.transform_id = "";
        player.hall.transform = transform;
    }
}

pub fn handleModCityTime(ctx: *Context(pb.ModMainCityTimeCsReq), request: pb.ModMainCityTimeCsReq) !void {
    const player = ctx.player();
    const assets = ctx.assets();
    const arena = ctx.arena();
    if (request.time_period < 1 or request.time_period > 4) {
        try ctx.fail(.invalid_request_data);
        return;
    }
    const previous_period = timePeriodFromMinutes(player.city_time.minutes);
    if (request.time_period == previous_period) {
        try ctx.fail(.forbid_mod_time);
        return;
    }
    const next: Player.CityTime = .{
        .minutes = request.time_period * 360,
        .day = if (request.time_period < previous_period) (player.city_time.day + 1) % 7 else player.city_time.day,
    };
    var draft = player.*;
    draft.city_time = next;

    if (player.big_scene.cur_floor_id != 0) if (assets.world.findFloor(player.big_scene.cur_floor_id)) |floor| {
        try ctx.notify(pack.packEnterFloor(&draft, floor));
        try ctx.respondMinimal();
        ctx.session().view_objects = null;
        player.city_time = next;
        ctx.edit().needs_save.* = true;
        return;
    };

    try ctx.notify(pb.HallRefreshScNotify{
        .force_refresh = true,
        .section_id = @backingInt(player.hall.section_id),
        .scene_time_in_minutes = next.minutes,
        .day_of_week = next.day,
        .control_avatar_id = @backingInt(player.basic.control_avatar_id),
        .control_guise_avatar_id = player.effectiveGuiseId(),
        .npc_list = try packHallNpcs(arena, assets, @backingInt(player.hall.section_id)),
    });
    try ctx.respondMinimal();
    player.city_time = next;
    ctx.edit().needs_save.* = true;
}

pub fn handleInteract(ctx: *Context(pb.InteractWithUnitCsReq), request: pb.InteractWithUnitCsReq) !void {
    const arena = ctx.arena();
    const assets = ctx.assets();
    const player = ctx.player();
    var notification: pb.SectionEventScNotify = .{ .section_id = @backingInt(player.hall.section_id) };

    if (assets.interacts.find(@bitCast(request.interact_id))) |event| {
        for (event.actions) |action| switch (action) {
            .switch_section => |change| try notification.action_list.append(arena, .{
                .action_type = .ActionType_SWITCH_SECTION,
                .body = try codec.encodeAlloc(.stable, arena, codec.stable.ActionSwitchSection{
                    .section_id = change.section_id,
                    .transform_id = change.transform_id,
                    .camera_x = change.camera_x,
                    .camera_y = change.camera_y,
                }),
            }),
            .open_ui => |change| try notification.action_list.append(arena, .{
                .action_type = .ActionType_OPEN_UI,
                .body = try codec.encodeAlloc(.stable, arena, codec.stable.ActionOpenUi{
                    .ui = change.ui,
                    .store_template_id = change.store_template_id,
                }),
            }),
            .create_npc, .change_interact => return error.UnsupportedInteraction,
        };
        try ctx.notify(notification);
        try ctx.respondMinimal();
        return;
    }

    for (ui_targets) |entry| if (entry.interact_id == request.interact_id) {
        try notification.action_list.append(arena, .{
            .action_type = .ActionType_OPEN_UI,
            .body = try codec.encodeAlloc(.stable, arena, codec.stable.ActionOpenUi{
                .ui = entry.ui,
                .store_template_id = entry.store_id,
            }),
        });
        try ctx.notify(notification);
        try ctx.respondMinimal();
        return;
    };

    for (section_switch_targets) |entry| if (entry.interact_id == request.interact_id) {
        try notification.action_list.append(arena, .{
            .action_type = .ActionType_SWITCH_SECTION,
            .body = try codec.encodeAlloc(.stable, arena, codec.stable.ActionSwitchSection{
                .section_id = entry.section_id,
                .transform_id = entry.transform,
            }),
        });
        try ctx.notify(notification);
        try ctx.respondMinimal();
        return;
    };

    if (request.interact_id == teleport_ui_interact_id) {
        try notification.action_list.append(arena, .{
            .action_type = @fromBackingInt(81),
            .body = try codec.encodeAlloc(.main, arena, ext.ActionShowTeleportUi{}),
        });
        try ctx.notify(notification);
        try ctx.respondMinimal();
        return;
    }

    try notification.action_list.append(arena, .{
        .action_type = @fromBackingInt(8),
        .body = try codec.encodeAlloc(.main, arena, ext.ConfigShowTip{ .tip_id = fallback_tip_id }),
    });
    try ctx.notify(notification);
    try ctx.respondMinimal();
}

fn timePeriodFromMinutes(minutes: u32) u32 {
    if (minutes == 0 or minutes >= 1440) return 4;
    return minutes / 360;
}

fn packScene(arena: Allocator, assets: *const Assets, player: *const Player, hall: *const Player.Hall) !pb.EnterSceneScNotify {
    var position: ?pb.Transform = null;
    if (hall.transform) |transform| position = .{
        .position = .fromOwnedSlice(try arena.dupe(f64, &transform.position.values())),
        .rotation = .fromOwnedSlice(try arena.dupe(f64, &transform.rotation.values())),
    };
    return .{ .scene = .{
        .scene_type = 1,
        .hall_scene_data = .{
            .section_id = @backingInt(hall.section_id),
            .position = position,
            .transform_id = hall.transform_id,
            .scene_time_in_minutes = pack.wireMinutes(player.city_time.minutes),
            .day_of_week = player.city_time.day,
            .control_avatar_id = @backingInt(player.basic.control_avatar_id),
            .control_guise_avatar_id = player.effectiveGuiseId(),
            .npc_list = try packHallNpcs(arena, assets, @backingInt(hall.section_id)),
        },
    } };
}

fn packHallNpcs(arena: Allocator, assets: *const Assets, section_id: u32) !std.ArrayList(pb.NpcInfo) {
    var npcs: std.ArrayList(pb.NpcInfo) = .empty;
    if (assets.main_city.find(section_id)) |event| {
        for (event.actions) |action| switch (action) {
            .create_npc => |id| {
                const object = assets.findObject(id).?;
                var npc: pb.NpcInfo = .{ .npc_id = id, .is_active = true };
                if (object.default_interact_id != 0) {
                    try npc.interacts_info.append(arena, .{ .key = object.default_interact_id, .value = try packInteract(arena, object.tag_id, object.name) });
                }
                try npcs.append(arena, npc);
            },
            .change_interact => |change| {
                for (npcs.items) |*npc| if (npc.npc_id == change.tag_id) {
                    npc.interacts_info.clearRetainingCapacity();
                    const obj = assets.findObject(change.tag_id).?;
                    try npc.interacts_info.append(arena, .{ .key = change.interact_id, .value = try packInteract(arena, obj.tag_id, obj.name) });
                    break;
                };
            },
            .switch_section, .open_ui => unreachable,
        };
    }
    for (assets.default_npcs) |entry| {
        if (entry.section_id != section_id) continue;
        const already_present = for (npcs.items) |npc| {
            if (npc.npc_id == entry.tag_id) break true;
        } else false;
        if (already_present) continue;
        var npc: pb.NpcInfo = .{ .npc_id = entry.tag_id, .is_active = true };
        const interact_id = for (custom_npc_interacts) |custom| {
            if (custom.tag_id == entry.tag_id) break custom.interact_id;
        } else entry.interact_id;
        if (interact_id != 0) {
            const name = if (assets.findObject(entry.tag_id)) |obj| obj.name else "";
            try npc.interacts_info.append(arena, .{ .key = interact_id, .value = try packInteract(arena, entry.tag_id, name) });
        }
        try npcs.append(arena, npc);
    }
    return npcs;
}

fn packInteract(arena: Allocator, tag_id: u32, name: []const u8) !pb.InteractInfo {
    var targets: std.ArrayList(pb.InteractTarget) = .empty;
    try targets.append(arena, .InteractTarget_NPC);
    return .{
        .tag_id = std.math.cast(i32, tag_id) orelse return error.InvalidTemplate,
        .name = name,
        .interact_target_list = targets,
        .scale_x = 1,
        .scale_y = 1,
        .scale_z = 1,
        .scale_w = 1,
        .scale_r = 1,
    };
}
