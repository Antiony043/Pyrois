// SPDX-License-Identifier: AGPL-3.0-only

//! Shared outbound wire packers and staged AvatarChange commit logic.

const std = @import("std");
const Player = @import("../player.zig");
const World = @import("../world.zig");
const AvatarChange = @import("../avatar_change.zig");
const ext = @import("../ext_proto.zig");
const ctx_mod = @import("context.zig");
const codec = @import("protocol").pb;
const pb = codec.main;
const Allocator = std.mem.Allocator;

pub fn packWeapon(weapon: Player.Weapon) pb.WeaponInfo {
    return .{
        .uid = @backingInt(weapon.uid),
        .id = @backingInt(weapon.id),
        .level = weapon.level,
        .star = weapon.star,
        .refine_level = weapon.refine,
    };
}

pub fn packBuddy(arena: Allocator, buddy: Player.Buddy) !pb.BuddyInfo {
    var info: pb.BuddyInfo = .{
        .id = @backingInt(buddy.id),
        .level = buddy.level,
        .exp = buddy.exp,
        .rank = buddy.rank,
        .star = buddy.star,
        .is_favorite = buddy.favorite,
    };
    try info.skill_type_level.ensureTotalCapacity(arena, 4);
    for (buddy.skills.values(), 2..) |level, kind| {
        info.skill_type_level.appendAssumeCapacity(.{ .skill_type = @intCast(kind), .level = level });
    }
    return info;
}

pub fn packDisc(arena: Allocator, equipment: Player.Equipment) !pb.EquipInfo {
    var info: pb.EquipInfo = .{
        .uid = @backingInt(equipment.uid),
        .id = @backingInt(equipment.id),
        .level = equipment.level,
        .star = equipment.star,
        .lock = equipment.locked,
    };
    const props = equipment.properties.constSlice();
    const main: Player.Equipment.Property = if (props.len == 0) .{} else props[0];
    try info.propertys.ensureTotalCapacity(arena, 1);
    info.propertys.appendAssumeCapacity(.{ .key = main.key, .base_value = main.base_value, .add_value = main.add_value });
    if (props.len > 1) {
        try info.sub_propertys.ensureTotalCapacity(arena, props.len - 1);
        for (props[1..]) |property| {
            if (property.key != 0) info.sub_propertys.appendAssumeCapacity(.{
                .key = property.key,
                .base_value = property.base_value,
                .add_value = property.add_value,
            });
        }
    }
    return info;
}

pub fn packExtDisc(arena: Allocator, equipment: Player.Equipment) !ext.ExtEquipInfo {
    var info: ext.ExtEquipInfo = .{
        .uid = @backingInt(equipment.uid),
        .id = @backingInt(equipment.id),
        .level = equipment.level,
        .star = equipment.star,
        .is_trashed = equipment.trashed,
        .is_locked_flag = equipment.locked,
        .lock = equipment.locked,
    };
    const props = equipment.properties.constSlice();
    const main: Player.Equipment.Property = if (props.len == 0) .{} else props[0];
    try info.propertys.ensureTotalCapacity(arena, 1);
    info.propertys.appendAssumeCapacity(.{ .key = main.key, .base_value = main.base_value, .add_value = main.add_value });
    if (props.len > 1) {
        try info.sub_propertys.ensureTotalCapacity(arena, props.len - 1);
        for (props[1..]) |property| {
            if (property.key != 0) info.sub_propertys.appendAssumeCapacity(.{
                .key = property.key,
                .base_value = property.base_value,
                .add_value = property.add_value,
            });
        }
    }
    return info;
}

pub fn packAvatar(arena: Allocator, avatar: *const Player.Avatar) !pb.AvatarInfo {
    var result: pb.AvatarInfo = .{
        .id = @backingInt(avatar.id),
        .level = avatar.level,
        .exp = avatar.exp,
        .rank = avatar.rank,
        .unlocked_talent_num = avatar.talents,
        .passive_skill_level = avatar.skills.core - 1,
        .cur_weapon_uid = @backingInt(avatar.weapon_uid),
        .is_favorite = avatar.favorite,
        .avatar_skin_id = @backingInt(avatar.skin_id),
        .awake_id = @backingInt(avatar.awakening_id),
        .cur_form_id = @backingInt(avatar.form_id),
        .is_awake_available = avatar.awake_available,
        .is_awake_enabled = avatar.awake_enabled,
        .show_weapon_type = switch (avatar.show_weapon) {
            0 => .LOCKED,
            1 => .HIDE,
            3 => .SHOW,
            else => unreachable,
        },
    };
    try result.skill_type_level.ensureTotalCapacity(arena, 7);
    for (avatar.skills.values(), 0..) |level, kind| {
        result.skill_type_level.appendAssumeCapacity(.{ .skill_type = @intCast(kind), .level = level });
    }
    try result.mindscape_tab_state.ensureTotalCapacity(arena, 6);
    for (0..6) |index| {
        result.mindscape_tab_state.appendAssumeCapacity(avatar.mindscape_tabs & (@as(u32, 1) << @intCast(index)) != 0);
    }
    try result.dressed_equip_list.ensureTotalCapacity(arena, 6);
    for (avatar.equipment.values(), 1..) |uid, slot| if (uid != .none) {
        result.dressed_equip_list.appendAssumeCapacity(.{ .index = @intCast(slot), .equip_uid = @backingInt(uid) });
    };
    return result;
}

pub fn packBasic(player: *const Player) ext.SelfBasicInfo {
    return .{
        .level = player.basic.level,
        .nick_name = player.nickname,
        .name_change_times = 1,
        .world_level = 5,
        .avatar_id = @backingInt(player.basic.avatar_id),
        .combat_avatar_id = @backingInt(player.basic.avatar_id),
        .control_avatar_id = @backingInt(player.basic.control_avatar_id),
        .control_guise_avatar_id = player.effectiveGuiseId(),
    };
}

pub fn finishChange(arena: Allocator, edit: Player.Edit, change: *const AvatarChange, packet_id: ?u32) !ctx_mod.Result {
    const player = edit.player;
    const basic = change.basic;
    var result: ctx_mod.Result = .{};
    const basic_changed = !std.meta.eql(player.basic, basic);
    const avatars = change.avatars[0..change.count];

    var draft = player.*;
    draft.basic = basic;
    if (avatars.len != 0 or basic_changed or change.accessory != null) {
        var form_changed = false;
        for (avatars) |item| {
            if (item.owner.id == basic.guise_id and item.owner.form_id != item.next.form_id) {
                form_changed = true;
            }
        }
        const effective_guise = blk: {
            const gid = @backingInt(basic.guise_id);
            if (gid != 0) for (avatars) |item| {
                if (@backingInt(item.next.id) == gid and item.next.form_id != .none) {
                    break :blk @backingInt(item.next.form_id);
                }
            };
            break :blk draft.effectiveGuiseId();
        };
        var accessory: pb.PlayerAccessorySync = .{
            .control_guise_avatar_id = effective_guise,
            .control_guise_avatar_skin_id = @backingInt(basic.guise_skin_id),
        };
        if (change.accessory) |item| try accessory.player_accessory_list.append(arena, item);
        var sync_builder: ctx_mod.SyncBuilder = .{};
        sync_builder.setAccessory(accessory);
        if (basic.control_avatar_id != player.basic.control_avatar_id or
            basic.guise_id != player.basic.guise_id or
            basic.guise_skin_id != player.basic.guise_skin_id or
            form_changed)
        {
            var info = packBasic(&draft);
            info.control_guise_avatar_id = effective_guise;
            sync_builder.setSelfBasic(info);
        }
        for (avatars) |a_draft| {
            try sync_builder.addAvatar(arena, try packAvatar(arena, &a_draft.next));
            try sync_builder.addMaterial(arena, .{
                .id = 20000 + @backingInt(a_draft.next.id) / 10,
                .count = @intCast(a_draft.next.awakening_materials orelse 255),
            });
        }
        try sync_builder.emit(arena, &result);
    }
    if (packet_id) |id| try result.success(arena, id);
    for (avatars) |a_draft| {
        if (!std.meta.eql(a_draft.owner.*, a_draft.next)) edit.needs_save.* = true;
        a_draft.owner.* = a_draft.next;
    }
    if (basic_changed) edit.needs_save.* = true;
    player.basic = basic;
    return result;
}

pub fn wireMinutes(minutes: u32) u32 {
    return if (minutes == 0) 1440 else minutes;
}

pub fn packEnterFloor(player: *const Player, floor: *const World.Floor) ext.EnterFloorScNotify {
    const pos: ext.Vector3 = .{ .x = player.big_scene.position.x, .y = player.big_scene.position.y, .z = player.big_scene.position.z };
    const rot: ext.Vector3 = .{ .x = player.big_scene.rotation.x, .y = player.big_scene.rotation.y, .z = player.big_scene.rotation.z };
    return .{
        .pos = pos,
        .floor_position = .{ .player_position = pos, .player_rotation = rot },
        .rollback_point = .{ .position = pos, .rotation = rot },
        .scene_id = floor.scene_config_id,
        .floor_id = floor.id,
        .day_of_week = player.city_time.day,
        .time_in_minutes = wireMinutes(player.city_time.minutes),
        .control_entity = .{
            .position = pos,
            .rotation = .{},
            .entity = .{ .Avatar = .{ .avatar_id = @intCast(player.controlBigSceneAvatarId()) } },
        },
    };
}
