// SPDX-License-Identifier: AGPL-3.0-only

//! W-Engine, material, and Drive Disc inventory/lock/discard/decompose handlers.

const std = @import("std");
const Player = @import("../player.zig");
const ext = @import("../ext_proto.zig");
const pack = @import("pack.zig");
const ctx_mod = @import("context.zig");
const Context = ctx_mod.Context;
const pb = @import("protocol").pb.main;
const Allocator = std.mem.Allocator;

pub fn handleGetWeaponData(ctx: *Context(pb.GetWeaponDataCsReq), _: pb.GetWeaponDataCsReq) !void {
    const player = ctx.player();
    var response: pb.GetWeaponDataScRsp = .{};
    try response.weapon_list.ensureTotalCapacity(ctx.arena(), player.weapons.items.len);
    for (player.weapons.items) |weapon| {
        response.weapon_list.appendAssumeCapacity(pack.packWeapon(weapon));
    }
    try ctx.respond(response);
}

pub fn handleGetEquipData(ctx: *Context(pb.GetEquipDataCsReq), _: pb.GetEquipDataCsReq) !void {
    const player = ctx.player();
    const arena = ctx.arena();
    var response: ext.ExtGetEquipDataScRsp = .{};
    try response.equip_list.ensureTotalCapacity(arena, player.equipment.items.len);
    for (player.equipment.items) |equipment| {
        response.equip_list.appendAssumeCapacity(try pack.packExtDisc(arena, equipment));
    }
    try ctx.respond(response);
}

pub fn handleGetItemData(ctx: *Context(pb.GetItemDataCsReq), _: pb.GetItemDataCsReq) !void {
    const arena = ctx.arena();
    const assets = ctx.assets();
    const player = ctx.player();
    var response: pb.GetItemDataScRsp = .{};
    for (assets.skins) |skin| try response.material_list.append(arena, .{ .id = skin.id, .count = 1 });
    for (player.avatars.items) |avatar| if (avatar.awakening_materials) |count| {
        try response.material_list.append(arena, .{ .id = 20000 + @backingInt(avatar.id) / 10, .count = @intCast(count) });
    };
    try ctx.respond(response);
}

fn collectDiscUids(arena: Allocator, single_uid: u32, list: []const u32, max_count: usize) ![]const u32 {
    var uids: std.ArrayList(u32) = .empty;
    if (single_uid != 0) try uids.append(arena, single_uid);
    for (list) |uid| {
        if (uid == 0) return error.InvalidRequestData;
        const dup = for (uids.items) |prev| {
            if (prev == uid) break true;
        } else false;
        if (!dup) try uids.append(arena, uid);
    }
    if (uids.items.len == 0 or uids.items.len > max_count) return error.InvalidRequestData;
    return uids.items;
}

fn isDiscEquipped(player: *const Player, uid: Player.DiscUid) bool {
    for (player.avatars.items) |avatar| {
        for (avatar.equipment.values()) |slot_ref| {
            if (slot_ref.get() == uid) return true;
        }
    }
    return false;
}



