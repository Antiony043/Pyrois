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

pub fn handleEquipLock(ctx: *Context(ext.EquipLockCsReq), request: ext.EquipLockCsReq) !void {
    const player = ctx.player();
    const arena = ctx.arena();
    const uids = collectDiscUids(arena, request.equip_uid, request.equip_uid_list.items, 300) catch {
        try ctx.fail(.invalid_request_data);
        return;
    };

    var sync: ctx_mod.SyncBuilder = .{};
    for (uids) |uid_raw| {
        const disc = player.equip(@fromBackingInt(uid_raw)) orelse {
            try ctx.fail(.item_not_found);
            return;
        };
        var draft = disc.*;
        draft.locked = request.locked;
        if (request.locked) draft.trashed = false;
        try sync.addEquip(arena, try pack.packExtDisc(arena, draft));
    }
    try sync.emit(arena, &ctx.result);
    try ctx.respondMinimal();

    for (uids) |uid_raw| {
        for (player.equipment.items) |*disc| {
            if (@backingInt(disc.uid) != uid_raw) continue;
            const next_trashed = if (request.locked) false else disc.trashed;
            if (disc.locked != request.locked or disc.trashed != next_trashed) {
                disc.locked = request.locked;
                disc.trashed = next_trashed;
                ctx.edit().needs_save.* = true;
            }
            break;
        }
    }
}

pub fn handleEquipDiscard(ctx: *Context(ext.EquipDiscardCsReq), request: ext.EquipDiscardCsReq) !void {
    const player = ctx.player();
    const arena = ctx.arena();
    const uids = collectDiscUids(arena, request.equip_uid, request.equip_uid_list.items, 300) catch {
        try ctx.fail(.invalid_request_data);
        return;
    };

    var sync: ctx_mod.SyncBuilder = .{};
    for (uids) |uid_raw| {
        const disc = player.equip(@fromBackingInt(uid_raw)) orelse {
            try ctx.fail(.item_not_found);
            return;
        };
        if (request.trashed and disc.locked) {
            try ctx.fail(.invalid_request_data);
            return;
        }
        var draft = disc.*;
        draft.trashed = request.trashed;
        try sync.addEquip(arena, try pack.packExtDisc(arena, draft));
    }
    try sync.emit(arena, &ctx.result);
    try ctx.respondMinimal();

    for (uids) |uid_raw| {
        for (player.equipment.items) |*disc| {
            if (@backingInt(disc.uid) != uid_raw) continue;
            if (disc.trashed != request.trashed) {
                disc.trashed = request.trashed;
                ctx.edit().needs_save.* = true;
            }
            break;
        }
    }
}

pub fn handleEquipDecompose(ctx: *Context(ext.EquipDecomposeCsReq), request: ext.EquipDecomposeCsReq) !void {
    const player = ctx.player();
    const arena = ctx.arena();
    const uids = collectDiscUids(arena, 0, request.equip_uid_list.items, 300) catch {
        try ctx.fail(.invalid_request_data);
        return;
    };

    for (uids) |uid_raw| {
        const uid: Player.DiscUid = @fromBackingInt(uid_raw);
        const disc = player.equip(uid) orelse {
            try ctx.fail(.item_not_found);
            return;
        };
        if (disc.locked or isDiscEquipped(player, uid)) {
            std.log.warn("Disc decompose rejected: uid={d}, locked={}, equipped={}", .{ uid_raw, disc.locked, isDiscEquipped(player, uid) });
            try ctx.fail(.invalid_request_data);
            return;
        }
    }

    var sync: ctx_mod.SyncBuilder = .{};
    try sync.setDelEquips(arena, uids);
    try sync.emit(arena, &ctx.result);
    try ctx.respondMinimal();

    var write_idx: usize = 0;
    for (player.equipment.items) |*disc| {
        const remove = for (uids) |uid_raw| {
            if (@backingInt(disc.uid) == uid_raw) break true;
        } else false;
        if (!remove) {
            player.equipment.items[write_idx] = disc.*;
            write_idx += 1;
        }
    }
    player.equipment.items.len = write_idx;
    ctx.edit().needs_save.* = true;
}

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



