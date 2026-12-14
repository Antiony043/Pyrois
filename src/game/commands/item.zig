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

const DiscFlagAction = union(enum) {
    lock: bool,
    discard: bool,
};

fn handleDiscFlagChange(ctx: anytype, single_uid: u32, list: []const u32, action: DiscFlagAction) !void {
    const player = ctx.player();
    const arena = ctx.arena();
    const uids = collectDiscUids(arena, single_uid, list, 300) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => {
            try ctx.fail(.invalid_request_data);
            return;
        },
    };

    const targets = try arena.alloc(*Player.Equipment, uids.len);
    var sync: ctx_mod.SyncBuilder = .{};
    for (uids, targets) |uid_raw, *target_slot| {
        const disc = findEquipMut(player, uid_raw) orelse {
            try ctx.fail(.item_not_found);
            return;
        };
        var draft = disc.*;
        switch (action) {
            .lock => |locked| {
                draft.locked = locked;
                if (locked) draft.trashed = false;
            },
            .discard => |trashed| {
                if (trashed and disc.locked) {
                    try ctx.fail(.invalid_request_data);
                    return;
                }
                draft.trashed = trashed;
            },
        }
        target_slot.* = disc;
        try sync.addEquip(arena, try pack.packExtDisc(arena, draft));
    }
    try sync.emit(arena, &ctx.result);
    try ctx.respondMinimal();

    for (targets) |disc| {
        switch (action) {
            .lock => |locked| {
                const next_trashed = if (locked) false else disc.trashed;
                if (disc.locked != locked or disc.trashed != next_trashed) {
                    disc.locked = locked;
                    disc.trashed = next_trashed;
                    ctx.edit().needs_save.* = true;
                }
            },
            .discard => |trashed| {
                if (disc.trashed != trashed) {
                    disc.trashed = trashed;
                    ctx.edit().needs_save.* = true;
                }
            },
        }
    }
}

pub fn handleEquipLock(ctx: *Context, request: ext.EquipLockCsReq) !void {
    return handleDiscFlagChange(ctx, request.equip_uid, request.equip_uid_list.items, .{ .lock = request.locked });
}

pub fn handleEquipDiscard(ctx: *Context, request: ext.EquipDiscardCsReq) !void {
    return handleDiscFlagChange(ctx, request.equip_uid, request.equip_uid_list.items, .{ .discard = request.trashed });
}

pub fn handleEquipDecompose(ctx: *Context, request: ext.EquipDecomposeCsReq) !void {
    const player = ctx.player();
    const arena = ctx.arena();
    const uids = collectDiscUids(arena, 0, request.equip_uid_list.items, 300) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => {
            try ctx.fail(.invalid_request_data);
            return;
        },
    };

    for (uids) |uid_raw| {
        const uid: Player.DiscUid = @fromBackingInt(uid_raw);
        const disc = player.equip(uid) orelse {
            try ctx.fail(.item_not_found);
            return;
        };
        const equipped = isDiscEquipped(player, uid);
        if (disc.locked or equipped) {
            std.log.warn("Disc decompose rejected: uid={d}, locked={}, equipped={}", .{ uid_raw, disc.locked, equipped });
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

pub fn handleGetWeaponData(ctx: *Context, _: pb.GetWeaponDataCsReq) !void {
    const player = ctx.player();
    var response: pb.GetWeaponDataScRsp = .{};
    try response.weapon_list.ensureTotalCapacity(ctx.arena(), player.weapons.items.len);
    for (player.weapons.items) |weapon| {
        response.weapon_list.appendAssumeCapacity(pack.packWeapon(weapon));
    }
    try ctx.respond(response);
}

pub fn handleGetEquipData(ctx: *Context, _: pb.GetEquipDataCsReq) !void {
    const player = ctx.player();
    const arena = ctx.arena();
    var response: ext.ExtGetEquipDataScRsp = .{};
    try response.equip_list.ensureTotalCapacity(arena, player.equipment.items.len);
    for (player.equipment.items) |equipment| {
        response.equip_list.appendAssumeCapacity(try pack.packExtDisc(arena, equipment));
    }
    try ctx.respond(response);
}

const energy_item_id: u32 = 501;

pub fn handleGetItemData(ctx: *Context, _: pb.GetItemDataCsReq) !void {
    const arena = ctx.arena();
    const assets = ctx.assets();
    const player = ctx.player();
    var response: pb.GetItemDataScRsp = .{};
    for (assets.skins) |skin| try response.material_list.append(arena, .{ .id = skin.id, .count = 1 });
    for (player.avatars.items) |avatar| if (avatar.awakening_materials) |count| {
        try response.material_list.append(arena, .{ .id = 20000 + @backingInt(avatar.id) / 10, .count = @intCast(count) });
    };
    try response.material_list.append(arena, .{ .id = energy_item_id, .count = 1_000 });
    try ctx.respond(response);
}

fn collectDiscUids(arena: Allocator, single_uid: u32, list: []const u32, max_count: usize) ![]const u32 {
    if (list.len > max_count) return error.InvalidRequestData;
    var uids: std.ArrayList(u32) = .empty;
    if (single_uid != 0) try uids.append(arena, single_uid);
    for (list) |uid| {
        if (uid == 0) return error.InvalidRequestData;
        const dup = for (uids.items) |prev| {
            if (prev == uid) break true;
        } else false;
        if (!dup) {
            if (uids.items.len >= max_count) return error.InvalidRequestData;
            try uids.append(arena, uid);
        }
    }
    if (uids.items.len == 0) return error.InvalidRequestData;
    return uids.items;
}

fn findEquipMut(player: *Player, uid_raw: u32) ?*Player.Equipment {
    for (player.equipment.items) |*disc| {
        if (@backingInt(disc.uid) == uid_raw) return disc;
    }
    return null;
}

fn isDiscEquipped(player: *const Player, uid: Player.DiscUid) bool {
    for (player.avatars.items) |avatar| {
        for (avatar.equipment.values()) |slot_ref| {
            if (slot_ref.get() == uid) return true;
        }
    }
    return false;
}
