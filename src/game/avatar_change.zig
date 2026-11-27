// SPDX-License-Identifier: AGPL-3.0-only
// Based on Remielle 749186529dacfdc543cec6af3485802cf9229852,
// gamesv/src/messaging/handlers/{avatar,player}.zig and logic/Properties/Avatar.zig.
// Copyright (c) 2026 ReversedRooms. See ../../vendor/remielle/LICENSE.
// Modified 2026-11 by Antiony043 (Pyrois).
const std = @import("std");
const Player = @import("player.zig");
const Assets = @import("assets.zig");
const ext = @import("ext_proto.zig");
const pb = @import("protocol").pb.main;
const Change = @This();

pub const requests = .{
    pb.WeaponDressCsReq,        pb.WeaponUnDressCsReq,       pb.EquipmentDressCsReq,
    pb.EquipmentSuitDressCsReq, pb.EquipmentUnDressCsReq,    pb.AvatarFavoriteCsReq,
    pb.AvatarSkinDressCsReq,    pb.AvatarSkinUnDressCsReq,   pb.AvatarShowWeaponToggleCsReq,
    pb.AvatarUnlockAwakeCsReq,  pb.AvatarSetAwakeCsReq,      pb.MindscapeChangeTabStateCsReq,
    pb.ModAvatarCsReq,          pb.SavePlayerAccessoryCsReq, ext.AvatarSetFormCsReq,
};

pub fn errorRetcode(err: anyerror) i32 {
    return switch (err) {
        error.WeaponNotOwned, error.DiscNotOwned, error.UnknownSkin => ext.Retcode.item_not_found.int(),
        error.InvalidSlot, error.InvalidDiscCount => ext.Retcode.avatar_invalid_dress_index.int(),
        error.DiscNotEquipped => ext.Retcode.avatar_dress_index_not_equipped.int(),
        error.AvatarNoWeapon => ext.Retcode.avatar_no_weapon.int(),
        error.MissingAccessory, error.InvalidMindscape => ext.Retcode.invalid_request_data.int(),
        else => ext.Retcode.avatar_param_error.int(),
    };
}

// A swap affects at most two existing avatars. No player-owned storage is
// changed until messages.zig has prepared every outgoing message.
basic: Player.BasicInfo,
avatars: [2]struct { owner: *Player.Avatar, next: Player.Avatar } = undefined,
count: usize = 0,
accessory: ?pb.PlayerAccessoryInfo = null,

pub fn stage(change: *Change, owner: *Player.Avatar) *Player.Avatar {
    const draft = &change.avatars[change.count];
    draft.* = .{ .owner = owner, .next = owner.* };
    change.count += 1;
    return &draft.next;
}

pub fn prepare(player: *Player, assets: *const Assets, request: anytype) !Change {
    const T = @TypeOf(request);
    var change: Change = .{ .basic = player.basic };
    const basic = &change.basic;
    if (T == pb.ModAvatarCsReq) {
        if (request.control_avatar_id != 2011 and request.control_avatar_id != 2021) return error.InvalidProtagonist;
        const resolved_guise = if (assets.findForm(request.control_guise_avatar_id)) |form| form.avatar_id else request.control_guise_avatar_id;
        basic.control_avatar_id = @fromBackingInt(request.control_avatar_id);
        basic.guise_id = @fromBackingInt(resolved_guise);
        basic.guise_skin_id = switch (resolved_guise) {
            0 => .none,
            2011 => basic.wise_skin_id,
            2021 => basic.belle_skin_id,
            else => (player.avatar(basic.guise_id) orelse return error.AvatarNotOwned).skin_id,
        };
        return change;
    }
    if (T == pb.SavePlayerAccessoryCsReq) {
        const accessory = request.player_accessory orelse return error.MissingAccessory;
        const skin = assets.findSkin(accessory.avatar_skin_id) orelse return error.UnknownSkin;
        if (skin.avatar_id != accessory.avatar_id) return error.SkinOwnerMismatch;
        const skin_id: Player.TemplateId = @fromBackingInt(skin.id);
        switch (accessory.avatar_id) {
            2011 => basic.wise_skin_id = skin_id,
            2021 => basic.belle_skin_id = skin_id,
            else => return error.InvalidProtagonist,
        }
        if (accessory.avatar_id == @backingInt(basic.guise_id)) basic.guise_skin_id = skin_id;
        change.accessory = .{ .avatar_id = accessory.avatar_id, .avatar_skin_id = skin.id };
        return change;
    }

    const owner = for (player.avatars.items) |*avatar| {
        if (@backingInt(avatar.id) == request.avatar_id) break avatar;
    } else return error.AvatarNotOwned;
    const next = change.stage(owner);
    if (T == pb.WeaponDressCsReq) {
        const uid: Player.WeaponUid = @fromBackingInt(request.weapon_uid);
        const weapon = player.weapon(uid) orelse return error.WeaponNotOwned;
        if (next.show_weapon == 0 and assets.findWeapon(@backingInt(weapon.id)).?.avatar_id == request.avatar_id) next.show_weapon = 3;
        if (owner.weapon_uid.get() != uid) for (player.avatars.items) |*other| {
            if (other.weapon_uid.get() == uid) {
                change.stage(other).weapon_uid = owner.weapon_uid;
                break;
            }
        };
        next.weapon_uid = .fromUid(uid);
    } else if (T == pb.WeaponUnDressCsReq) {
        next.weapon_uid = .none;
    } else if (T == pb.EquipmentDressCsReq) {
        const uid: Player.DiscUid = @fromBackingInt(request.equip_uid);
        const disc = player.equip(uid) orelse return error.DiscNotOwned;
        const slot = std.enums.fromInt(Player.EquipmentSlots.Slot, request.dress_index) orelse return error.InvalidSlot;
        const dest = next.equipment.at(slot);
        if (@backingInt(disc.id) % 10 != request.dress_index) return error.DiscSlotMismatch;
        if (dest.get() != uid) for (player.avatars.items) |*other| {
            if (other.equipment.at(slot).get() == uid) {
                change.stage(other).equipment.at(slot).* = dest.*;
                break;
            }
        };
        dest.* = .fromUid(uid);
    } else if (T == pb.EquipmentSuitDressCsReq) {
        if (request.param_list.items.len == 0 or request.param_list.items.len > 6) return error.InvalidDiscCount;
        for (request.param_list.items) |param| {
            const uid: Player.DiscUid = @fromBackingInt(param.equip_uid);
            const disc = player.equip(uid) orelse return error.DiscNotOwned;
            const slot = std.enums.fromInt(Player.EquipmentSlots.Slot, param.dress_index) orelse return error.InvalidSlot;
            if (@backingInt(disc.id) % 10 != param.dress_index) return error.DiscSlotMismatch;
            for (player.avatars.items) |*other| {
                if (other.equipment.at(slot).get() == uid) return error.DiscInUse;
            }
            next.equipment.at(slot).* = .fromUid(uid);
        }
    } else if (T == pb.EquipmentUnDressCsReq) {
        for (request.undress_index_list.items) |index| {
            const slot = std.enums.fromInt(Player.EquipmentSlots.Slot, index) orelse return error.InvalidSlot;
            next.equipment.at(slot).* = .none;
        }
    } else {
        if (T == pb.AvatarFavoriteCsReq) {
            next.favorite = request.is_favorite;
        } else if (T == pb.AvatarSkinDressCsReq or T == pb.AvatarSkinUnDressCsReq) {
            if (T == pb.AvatarSkinDressCsReq) {
                const skin = assets.findSkin(request.avatar_skin_id) orelse return error.UnknownSkin;
                if (skin.avatar_id != request.avatar_id) return error.SkinOwnerMismatch;
                next.skin_id = @fromBackingInt(skin.id);
            } else next.skin_id = .none;
            if (owner.id == basic.guise_id) basic.guise_skin_id = next.skin_id;
        } else if (T == pb.AvatarShowWeaponToggleCsReq) {
            if (owner.show_weapon == 0) return error.WeaponDisplayLocked;
            next.show_weapon = switch (request.show_weapon_type orelse .LOCKED) {
                .SHOW => 3,
                .HIDE => 1,
                .LOCKED => return error.InvalidDisplayState,
            };
        } else if (T == pb.MindscapeChangeTabStateCsReq) {
            if (request.mindscape_tab_state.items.len != 6) return error.InvalidMindscape;
            var mask: u32 = 0;
            for (request.mindscape_tab_state.items, 0..) |on, i| {
                if (on) mask |= @as(u32, 1) << @intCast(i);
            }
            if ((mask & (mask >> 3) & 7) != 0 or mask >> @intCast(next.talents) != 0) return error.InvalidMindscape;
            next.mindscape_tabs = mask;
        } else if (T == pb.AvatarUnlockAwakeCsReq) {
            const materials = next.awakening_materials orelse return error.NoAwakeningMaterial;
            if (materials == 0) return error.NoAwakeningMaterial;
            for (assets.awakenings) |entry| {
                if (entry.avatar_id != request.avatar_id or entry.id <= @backingInt(next.awakening_id)) continue;
                if (next.awakening_id == .none) {
                    next.awake_available = true;
                    next.awake_enabled = true;
                }
                next.awakening_id = @fromBackingInt(entry.id);
                next.awakening_materials = materials - 1;
                break;
            } else return error.NoNextAwakening;
        } else if (T == pb.AvatarSetAwakeCsReq) {
            if (next.awakening_id == .none) return error.AwakeningLocked;
            next.awake_enabled = request.is_awake_enabled;
        } else if (T == ext.AvatarSetFormCsReq) {
            const form = assets.findForm(request.form_id) orelse return error.UnknownForm;
            if (form.avatar_id != request.avatar_id) return error.FormOwnerMismatch;
            next.form_id = @fromBackingInt(form.id);
        } else @compileError("missing avatar operation");
        // The baseline emits avatar notifications only for effective metadata edits.
        if (std.meta.eql(owner.*, next.*)) change.count = 0;
    }
    return change;
}
