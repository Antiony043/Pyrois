// SPDX-License-Identifier: AGPL-3.0-only

//! Miscellaneous player data queries, quick teams, post-girl showcase, camera mode, and input settings.

const std = @import("std");
const Assets = @import("../assets.zig");
const Player = @import("../player.zig");
const input_keys = @import("../input_keys.zig");
const ext = @import("../ext_proto.zig");
const ctx_mod = @import("context.zig");
const Context = ctx_mod.Context;
const protocol = @import("protocol");
const pb = protocol.pb.main;
const features = protocol.features;
const Allocator = std.mem.Allocator;

pub fn handleGetWishlist(ctx: *Context, _: pb.GetWishlistDataCsReq) !void {
    try ctx.respondMinimal();
}

pub fn handleVideoGetInfo(ctx: *Context, _: pb.VideoGetInfoCsReq) !void {
    var response: pb.VideoGetInfoScRsp = .{};
    if (comptime features.video_key_v2) {
        for ([_]struct { key: u32, value: []const u8 }{
            .{ .key = 2813, .value = &.{ 201, 170, 242, 20, 83, 24, 7, 86, 108, 23, 255, 89, 241, 56, 175, 169 } },
            .{ .key = 2954, .value = &.{ 172, 23, 181, 21, 102, 113, 168, 159, 176, 140, 103, 241, 242, 168, 63, 180 } },
            .{ .key = 2955, .value = &.{ 25, 80, 228, 247, 164, 215, 130, 125, 210, 184, 3, 123, 85, 142, 18, 238 } },
            .{ .key = 2967, .value = &.{ 185, 156, 246, 75, 171, 179, 97, 55, 40, 201, 90, 251, 55, 234, 90, 15 } },
            .{ .key = 2968, .value = &.{ 177, 82, 80, 127, 112, 214, 72, 28, 174, 8, 117, 142, 175, 78, 109, 51 } },
            .{ .key = 2978, .value = &.{ 77, 66, 58, 236, 101, 80, 93, 101, 138, 129, 74, 81, 239, 103, 197, 240 } },
            .{ .key = 2982, .value = &.{ 44, 122, 188, 114, 217, 38, 13, 100, 106, 160, 154, 200, 198, 160, 59, 153 } },
        }) |entry| {
            try response.video_key_v2_map.append(ctx.arena(), .{ .key = entry.key, .value = entry.value });
        }
    }
    try ctx.respond(response);
}

pub fn handleGetQuestData(ctx: *Context, request: pb.GetQuestDataCsReq) !void {
    const arena = ctx.arena();
    const assets = ctx.assets();
    var double_elite: std.ArrayList(pb.QuestInfo) = .empty;
    try double_elite.ensureTotalCapacity(arena, assets.double_elite_quests.len);
    for (assets.double_elite_quests) |q| double_elite.appendAssumeCapacity(.{ .id = q.id });

    var boss_battle: std.ArrayList(pb.QuestInfo) = .empty;
    try boss_battle.ensureTotalCapacity(arena, assets.boss_battle_quests.len);
    for (assets.boss_battle_quests) |q| boss_battle.appendAssumeCapacity(.{ .id = q.id });

    var collections: std.ArrayList(pb.QuestCollection) = .empty;
    try collections.ensureTotalCapacity(arena, 2);
    collections.appendAssumeCapacity(.{ .quest_type = 15, .quest_list = double_elite });
    collections.appendAssumeCapacity(.{ .quest_type = 16, .quest_list = boss_battle });

    try ctx.respond(pb.GetQuestDataScRsp{
        .quest_type = request.quest_type,
        .quest_data = .{ .quest_collection_list = collections },
    });
}

pub fn handleGetHollowData(ctx: *Context, _: pb.GetHollowDataCsReq) !void {
    try ctx.respond(pb.GetHollowDataScRsp{ .hollow_data = .{} });
}

pub fn handleGetArchiveData(ctx: *Context, _: pb.GetArchiveDataCsReq) !void {
    try ctx.respond(pb.GetArchiveDataScRsp{ .archive_data = .{} });
}

pub fn handleGetMiscData(ctx: *Context, _: pb.GetMiscDataCsReq) !void {
    try ctx.respond(pb.GetMiscDataScRsp{ .data = try packMisc(ctx.arena(), ctx.assets(), ctx.player()) });
}

pub fn handleTeam(comptime Request: type) fn (*Context, Request) anyerror!void {
    return struct {
        fn call(ctx: *Context, request: Request) !void {
            editTeams(ctx, request) catch |err| switch (err) {
                error.InvalidTeam => {
                    std.log.warn("Quick team rejected: cmd={d}, invalid slot, name or member count", .{ctx_mod.cmd(Request)});
                    try ctx.fail(.invalid_request_data);
                    return;
                },
                else => return err,
            };
        }
    }.call;
}

pub fn handleModPostGirl(ctx: *Context, request: ext.ModPostGirlCsReq) !void {
    const assets = ctx.assets();
    const arena = ctx.arena();
    const ids = request.show_post_girl_id_list.items;
    if (ids.len == 0 or ids.len > assets.post_girls.len) {
        std.log.warn("Post girl change rejected: count={d}", .{ids.len});
        try ctx.fail(.invalid_request_data);
        return;
    }
    for (ids, 0..) |id, idx| {
        if (assets.findPostGirl(id) == null) {
            std.log.warn("Post girl change rejected: unknown id={d}", .{id});
            try ctx.fail(.invalid_request_data);
            return;
        }
        for (ids[0..idx]) |prev| if (prev == id) {
            std.log.warn("Post girl change rejected: duplicate id={d}", .{id});
            try ctx.fail(.invalid_request_data);
            return;
        };
    }

    var synced_ids: std.ArrayList(u32) = .empty;
    try synced_ids.appendSlice(arena, ids);
    var sync: ctx_mod.SyncBuilder = .{};
    sync.setPostGirl(.{
        .show_post_girl_id_list = synced_ids,
        .post_girl_random_toggle = request.post_girl_random_toggle,
    });
    try sync.emit(arena, &ctx.result);
    try ctx.respondMinimal();

    const player = ctx.player();
    const owner = ctx.edit().allocator;
    const changed = !std.mem.eql(u32, player.post_girl.show_ids.items, ids) or
        player.post_girl.random_toggle != request.post_girl_random_toggle;
    if (changed) {
        try player.post_girl.show_ids.ensureTotalCapacity(owner, ids.len);
        player.post_girl.show_ids.clearRetainingCapacity();
        player.post_girl.show_ids.appendSliceAssumeCapacity(ids);
        player.post_girl.random_toggle = request.post_girl_random_toggle;
        ctx.edit().needs_save.* = true;
    }
}

pub fn handleCameraMasterMode(ctx: *Context, request: pb.CameraMasterModeToggleCsReq) !void {
    const player = ctx.player();
    const changed = player.camera_master_mode != request.master_mode;
    if (changed) {
        var sync: ctx_mod.SyncBuilder = .{};
        sync.setPhotoCamera(.{ .master_mode = request.master_mode });
        try sync.emit(ctx.arena(), &ctx.result);
    }
    try ctx.respondMinimal();
    if (changed) {
        player.camera_master_mode = request.master_mode;
        ctx.edit().needs_save.* = true;
    }
}

pub fn handleGetSystemSettings(ctx: *Context, request: ext.GetSystemSettingsCsReq) !void {
    const arena = ctx.arena();
    const player = ctx.player();
    var map: std.ArrayList(ext.InputSettingsMapEntry) = .empty;
    for ([_]input_keys.SettingsType{ .keyboard, .mouse }) |kind| {
        var entries: std.ArrayList(ext.InputKeyMapEntry) = .empty;
        for (player.system_settings.list(kind)) |binding| {
            try entries.append(arena, .{ .key = binding.input, .value = binding.key });
        }
        try map.append(arena, .{
            .key = @backingInt(kind),
            .value = .{ .input_key_map = entries },
        });
    }
    try ctx.respond(ext.GetSystemSettingsScRsp{
        .type = request.type,
        .system_settings = .{ .input_settings_map = map },
    });
}

pub fn handleModSystemSettings(ctx: *Context, request: ext.ModSystemSettingsCsReq) !void {
    const arena = ctx.arena();
    const settings = request.input_settings orelse {
        try ctx.respondMinimal();
        return;
    };
    const kind = std.enums.fromInt(input_keys.SettingsType, request.type) orelse {
        std.log.debug("System settings ignored unsupported type={d}", .{request.type});
        try ctx.respondMinimal();
        return;
    };

    var staged: std.ArrayList(Player.KeyBinding) = .empty;
    for (settings.input_key_map.items) |entry| {
        if (entry.value == -1) continue;
        try staged.append(arena, .{ .input = entry.key, .key = entry.value });
    }
    Player.SystemSettings.validateList(kind, staged.items) catch {
        std.log.warn("System settings rejected: type={d}", .{request.type});
        try ctx.fail(.invalid_request_data);
        return;
    };

    const owner = ctx.edit().allocator;
    const target = ctx.player().system_settings.listMut(kind);
    const changed = blk: {
        if (target.items.len != staged.items.len) break :blk true;
        for (target.items, staged.items) |lhs, rhs| {
            if (lhs.input != rhs.input or lhs.key != rhs.key) break :blk true;
        }
        break :blk false;
    };
    const owned = if (changed) try owner.dupe(Player.KeyBinding, staged.items) else null;
    errdefer if (owned) |buf| owner.free(buf);

    try ctx.respondMinimal();
    if (owned) |buf| {
        target.deinit(owner);
        target.* = .fromOwnedSlice(buf);
        ctx.edit().needs_save.* = true;
    }
}

fn packTeam(a: Allocator, index: usize, team: Player.QuickTeam) !pb.QuickTeam {
    var packed_team: pb.QuickTeam = .{ .slot = @intCast(index + 1), .name = team.name };
    for ([_]Player.AvatarId{ team.first, team.second, team.third }) |id| {
        try packed_team.avatar_list.append(a, .{ .avatar_id = @backingInt(id) });
    }
    if (team.buddy != .none) try packed_team.buddy_list.append(a, .{ .buddy_id = @backingInt(team.buddy) });
    return packed_team;
}

fn editTeams(ctx: anytype, request: anytype) !void {
    const a = ctx.arena();
    const player = ctx.player();
    const owner = ctx.edit().allocator;
    var drafts: [Player.QuickTeam.slots]?Player.QuickTeam = @splat(null);
    var qt_sync: pb.QuickTeamSync = .{};
    const slots = if (@TypeOf(request) == pb.QuickTeamEditCsReq)
        (request.quick_team orelse return error.InvalidTeam).quick_team_list.items
    else
        &[_]pb.QuickTeam{.{ .slot = request.slot, .name = request.name }};
    for (slots) |entry| {
        if (entry.slot < 1 or entry.slot > drafts.len or !Player.QuickTeam.validName(entry.name)) return error.InvalidTeam;
        const index = entry.slot - 1;
        var next = player.teamAt(index);
        if (@TypeOf(request) == pb.QuickTeamEditCsReq) {
            if (entry.avatar_list.items.len > 3 or entry.buddy_list.items.len > 1) return error.InvalidTeam;
            var ids: [3]Player.AvatarId = @splat(.none);
            for (entry.avatar_list.items, 0..) |avatar, i| {
                const id: Player.AvatarId = @fromBackingInt(avatar.avatar_id);
                if (id != .none) {
                    if (player.avatar(id) == null) return error.InvalidTeam;
                    for (ids[0..i]) |prev| if (prev == id) return error.InvalidTeam;
                }
                ids[i] = id;
            }
            const buddy: Player.TemplateId = if (entry.buddy_list.items.len == 1) @fromBackingInt(entry.buddy_list.items[0].buddy_id) else .none;
            if (buddy != .none and !player.hasBuddy(buddy)) return error.InvalidTeam;
            next = .{
                .first = ids[0],
                .second = ids[1],
                .third = ids[2],
                .buddy = buddy,
            };
        }
        next.name = entry.name;
        drafts[index] = next;
    }
    if (slots.len != 0) {
        for (drafts, 0..) |maybe_team, i| if (maybe_team) |team| {
            try qt_sync.quick_team_list.append(a, try packTeam(a, i, team));
        };
        var sync: ctx_mod.SyncBuilder = .{};
        sync.setQuickTeam(qt_sync);
        sync.setAccessory(.{
            .control_guise_avatar_id = player.effectiveGuiseId(),
            .control_guise_avatar_skin_id = @backingInt(player.basic.guise_skin_id),
        });
        try sync.emit(a, &ctx.result);
    }
    try ctx.respondMinimal();
    var names: [Player.QuickTeam.slots]?[]const u8 = @splat(null);
    errdefer for (names) |name| if (name) |bytes| owner.free(bytes);
    var length = player.quick_teams.items.len;
    for (&drafts, 0..) |*draft, i| if (draft.*) |*team| {
        const old = player.teamAt(i);
        if (std.mem.eql(u8, old.name, team.name)) {
            team.name = old.name;
            if (std.meta.eql(old, team.*)) {
                draft.* = null;
                continue;
            }
        } else {
            names[i] = try owner.dupe(u8, team.name);
            team.name = names[i].?;
        }
        length = @max(length, i + 1);
    };
    try player.quick_teams.ensureTotalCapacity(owner, length);
    while (player.quick_teams.items.len < length) player.quick_teams.appendAssumeCapacity(.{});
    for (drafts, 0..) |draft, i| if (draft) |team| {
        if (names[i] != null) owner.free(player.quick_teams.items[i].name);
        player.quick_teams.items[i] = team;
        ctx.edit().needs_save.* = true;
    };
}

fn packMisc(arena: Allocator, assets: *const Assets, player: *const Player) !pb.MiscData {
    var unlocks: std.ArrayList(i32) = .empty;
    try unlocks.ensureTotalCapacity(arena, assets.unlocks.len);
    for (assets.unlocks) |entry| unlocks.appendAssumeCapacity(std.math.cast(i32, entry.id) orelse return error.InvalidTemplate);
    var teleports: std.ArrayList(i32) = .empty;
    try teleports.ensureTotalCapacity(arena, assets.teleports.len);
    for (assets.teleports) |entry| teleports.appendAssumeCapacity(std.math.cast(i32, entry.teleport_id) orelse return error.InvalidTemplate);
    var accessories: std.ArrayList(pb.PlayerAccessoryInfo) = .empty;
    try accessories.ensureTotalCapacity(arena, 2);
    accessories.appendAssumeCapacity(.{ .avatar_id = 2011, .avatar_skin_id = @backingInt(player.basic.wise_skin_id) });
    accessories.appendAssumeCapacity(.{ .avatar_id = 2021, .avatar_skin_id = @backingInt(player.basic.belle_skin_id) });
    var teams: std.ArrayList(pb.QuickTeam) = .empty;
    try teams.ensureTotalCapacity(arena, Player.QuickTeam.slots);
    for (0..Player.QuickTeam.slots) |i| teams.appendAssumeCapacity(try packTeam(arena, i, player.teamAt(i)));

    var data: pb.MiscData = .{
        .unlock = .{ .unlocked_list = unlocks },
        .teleport = .{ .unlocked_list = teleports },
        .business_card = .{},
        .quick_team = .{ .quick_team_list = teams },
        .player_accessory = .{
            .control_guise_avatar_id = player.effectiveGuiseId(),
            .control_guise_avatar_skin_id = @backingInt(player.basic.guise_skin_id),
            .player_accessory_list = accessories,
        },
    };
    if (comptime features.post_girl) {
        var post_girls: std.ArrayList(pb.PostGirlItem) = .empty;
        try post_girls.ensureTotalCapacity(arena, assets.post_girls.len);
        for (assets.post_girls) |entry| post_girls.appendAssumeCapacity(.{ .id = entry.id });
        var show_post_girls: std.ArrayList(u32) = .empty;
        if (player.post_girl.show_ids.items.len != 0) {
            try show_post_girls.appendSlice(arena, player.post_girl.show_ids.items);
        } else if (assets.findPostGirl(Player.default_post_girl_id) != null) {
            try show_post_girls.append(arena, Player.default_post_girl_id);
        } else if (assets.post_girls.len != 0) {
            try show_post_girls.append(arena, assets.post_girls[0].id);
        }
        data.post_girl = .{
            .post_girl_random_toggle = player.post_girl.random_toggle,
            .post_girl_item_list = post_girls,
            .show_post_girl_id_list = show_post_girls,
        };
    }
    if (comptime features.photo_camera_data) {
        var photo: pb.PhotoCameraData = .{};
        if (comptime features.camera_stickers) {
            try photo.camera_stickers.ensureTotalCapacity(arena, assets.camera_stickers.len);
            for (assets.camera_stickers) |entry| photo.camera_stickers.appendAssumeCapacity(.{ .id = entry.id, .is_unlocked = true });
        }
        if (comptime features.photo_frame) {
            try photo.photo_frame.ensureTotalCapacity(arena, assets.photo_frames.len);
            for (assets.photo_frames) |entry| photo.photo_frame.appendAssumeCapacity(.{ .id = entry.id, .is_unlocked = true });
        }
        if (comptime features.avatar_action) {
            try photo.avatar_action.ensureTotalCapacity(arena, assets.photo_gestures.len);
            for (assets.photo_gestures) |entry| photo.avatar_action.appendAssumeCapacity(.{ .id = entry.id, .is_unlocked = true });
        }
        if (comptime features.photo_filter) {
            try photo.photo_filter.ensureTotalCapacity(arena, assets.photo_filters.len);
            for (assets.photo_filters) |entry| photo.photo_filter.appendAssumeCapacity(.{ .id = entry.id, .is_unlocked = true });
        }
        if (comptime features.photo_master_mode) {
            photo.master_mode = player.camera_master_mode;
        }
        data.photo_camera = photo;
    }
    return data;
}
