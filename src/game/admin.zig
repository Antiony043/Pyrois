// SPDX-License-Identifier: AGPL-3.0-only
// Online operations and inventory limits follow Remielle 7491865,
// gamesv/src/control/player.zig and logic/Properties/{Equipment,Weapon}.zig.
// Copyright (c) 2026 ReversedRooms. See ../../vendor/remielle/LICENSE.
// Modified 2026-11 by Antiony043 (Pyrois).
const std = @import("std");
const Assets = @import("assets.zig");
const Player = @import("player.zig");
const Change = @import("avatar_change.zig");
const Messages = @import("messages.zig");
const pb = @import("protocol").pb.main;
const Allocator = std.mem.Allocator;

pub const Request = struct { uid: u32, operation: Operation };
pub const DiscSpec = struct { id: u32, level: u8, star: u8, properties: []const Player.Equipment.Property };
pub const Operation = union(enum) {
    avatar: struct { id: u32, field: union(enum) {
        level: u32,
        exp: u32,
        rank: u32,
        talents: u32,
        mindscape_tabs: u32,
        skill: struct { kind: std.meta.FieldEnum(Player.AvatarSkills), level: u32 },
        skin: u32,
        awakening: u32,
        favorite: bool,
        show_weapon: u32,
    } },
    weapons: []const struct { id: u32, level: u8, star: u8, refine: u8 },
    discs: []const DiscSpec,
    /// In-place mutation of an avatar's currently equipped W-Engine (changes only model ID & refine; keeps UID, level, star).
    equipped_weapon: struct {
        avatar_id: u32,
        id: u32,
        refine: u8,
    },
    /// In-place surgical mutation of an avatar's currently equipped Drive Disc in `slot` (keeps UID & slot invariant).
    equipped_disc: struct {
        avatar_id: u32,
        slot: u8,
        id: u32,
        level: u8,
        star: u8,
        properties: []const Player.Equipment.Property,
        locked: bool = false,
        trashed: bool = false,
    },
};

// Existing schema-1 saves can have sparse UIDs. Within the capacity-sized
// prefix there are always enough holes if the total inventory fits.
pub fn allocateFreeIds(comptime capacity: usize, base: u32, items: anytype, count: usize) !std.bit_set.Static(capacity) {
    if (count == 0) return .empty;
    if (count > capacity or items.len > capacity - count) return error.InventoryFull;
    var free: std.bit_set.Static(capacity) = .full;
    for (items) |item| {
        const raw = @backingInt(item.uid);
        if (raw >= base and raw - base < capacity) free.unset(raw - base);
    }
    return free;
}

pub const weapon_capacity: usize = 2000;
pub const weapon_uid_base: u32 = 0x10000;
pub const disc_capacity: usize = 3000;
pub const disc_uid_base: u32 = 0x20000;

fn freeIds(comptime capacity: usize, base: u32, items: anytype, count: usize) !std.bit_set.Static(capacity) {
    if (count == 0 or count > 40) return error.InvalidBatchSize;
    return allocateFreeIds(capacity, base, items, count);
}

/// The caller owns the authenticated Player. `target.allocator` is used to grow
/// `player.weapons` / `player.equipment`; disc properties are stored inline.
pub fn apply(arena: Allocator, assets: *const Assets, target: Player.Edit, request: Request) !Messages.Result {
    const player = target.player;
    const owner = target.allocator;
    if (request.uid != @backingInt(player.uid)) return error.TargetUidMismatch;
    var sync: pb.PlayerSyncScNotify = .{ .item = .{} };
    var result: Messages.Result = .{};
    switch (request.operation) {
        .avatar => |edit| {
            var change: Change = .{ .basic = player.basic };
            const next = for (player.avatars.items) |*avatar| {
                if (@backingInt(avatar.id) == edit.id) break change.stage(avatar);
            } else return error.AvatarNotOwned;
            switch (edit.field) {
                inline .level, .exp, .rank, .favorite, .show_weapon => |value, tag| @field(next, @tagName(tag)) = value,
                .talents => |n| {
                    if (n > 6) return error.InvalidAvatar;
                    next.talents = n;
                    next.mindscape_tabs &= (@as(u32, 1) << @intCast(n)) - 1;
                },
                .mindscape_tabs => |mask| {
                    if (mask >> @intCast(next.talents) != 0) return error.InvalidMindscape;
                    next.mindscape_tabs = mask;
                },
                .skill => |skill| switch (skill.kind) {
                    inline else => |key| @field(next.skills, @tagName(key)) = skill.level,
                },
                .skin => |id| {
                    next.skin_id = @fromBackingInt(id);
                    if (next.id == change.basic.guise_id) change.basic.guise_skin_id = next.skin_id;
                },
                .awakening => |id| {
                    next.awakening_id = @fromBackingInt(id);
                    next.awake_available = id != 0;
                    if (id == 0) next.awake_enabled = false;
                },
            }
            try next.validateMeta(assets);
            return Messages.finishChange(arena, target, &change, null);
        },
        .weapons => |specs| {
            var ids = try freeIds(weapon_capacity, weapon_uid_base, player.weapons.items, specs.len);
            const drafts = try arena.alloc(Player.Weapon, specs.len);
            for (drafts, specs) |*draft, spec| {
                draft.* = .{ .id = @fromBackingInt(spec.id), .uid = @fromBackingInt(weapon_uid_base + @as(u32, @intCast(ids.toggleFirstSet().?))), .level = spec.level, .star = spec.star, .refine = spec.refine };
                try draft.validateSpec(assets);
            }
            try player.weapons.ensureUnusedCapacity(owner, drafts.len);
            for (drafts) |draft| {
                try sync.item.?.weapon_list.append(arena, Messages.packWeapon(draft));
            }
            try result.emit(arena, 0, sync);
            player.weapons.appendSliceAssumeCapacity(drafts);
        },
        .discs => |specs| {
            var ids = try freeIds(disc_capacity, disc_uid_base, player.equipment.items, specs.len);
            const drafts = try arena.alloc(Player.Equipment, specs.len);
            for (drafts, specs) |*draft, spec| {
                if (spec.properties.len == 0) return error.MissingMainProperty;
                draft.* = .{
                    .id = @fromBackingInt(spec.id),
                    .uid = @fromBackingInt(disc_uid_base + @as(u32, @intCast(ids.toggleFirstSet().?))),
                    .level = spec.level,
                    .star = spec.star,
                };
                try draft.validateSpec(assets, spec.properties);
                draft.properties = Player.Equipment.Properties.fromSlice(spec.properties) catch return error.InvalidItem;
            }
            try player.equipment.ensureUnusedCapacity(owner, drafts.len);
            for (drafts) |*draft| {
                try sync.item.?.equip_list.append(arena, try Messages.packDisc(arena, draft.*));
            }
            try result.emit(arena, 0, sync);
            player.equipment.appendSliceAssumeCapacity(drafts);
        },
        .equipped_weapon => |edit| {
            const avatar = for (player.avatars.items) |*av| {
                if (@backingInt(av.id) == edit.avatar_id) break av;
            } else return error.AvatarNotOwned;
            const uid = avatar.weapon_uid.get() orelse return error.WeaponNotEquipped;
            const weapon = for (player.weapons.items) |*w| {
                if (w.uid == uid) break w;
            } else return error.WeaponNotOwned;

            var next_w = weapon.*;
            next_w.id = @fromBackingInt(edit.id);
            next_w.refine = edit.refine;
            try next_w.validateSpec(assets);

            var next_av = avatar.*;
            if (next_av.show_weapon == 0 and assets.findWeapon(edit.id).?.avatar_id == edit.avatar_id) {
                next_av.show_weapon = 3;
            }

            var builder: Messages.SyncBuilder = .{};
            try builder.addWeapon(arena, Messages.packWeapon(next_w));
            try builder.addAvatar(arena, try Messages.packAvatar(arena, &next_av));
            try builder.emit(arena, &result);

            weapon.* = next_w;
            avatar.* = next_av;
            target.needs_save.* = true;
            try player.validate(assets);
            return result;
        },
        .equipped_disc => |edit| {
            const avatar = for (player.avatars.items) |*av| {
                if (@backingInt(av.id) == edit.avatar_id) break av;
            } else return error.AvatarNotOwned;
            const slot_enum = std.enums.fromInt(Player.EquipmentSlots.Slot, edit.slot) orelse return error.InvalidSlot;
            const uid = avatar.equipment.at(slot_enum).get() orelse return error.DiscNotEquipped;
            const disc = for (player.equipment.items) |*d| {
                if (d.uid == uid) break d;
            } else return error.DiscNotOwned;

            if (edit.id % 10 != edit.slot) return error.DiscSlotMismatch;
            if (edit.properties.len == 0) return error.MissingMainProperty;
            if (edit.locked and edit.trashed) return error.InvalidItem;

            var next_d: Player.Equipment = .{
                .uid = disc.uid,
                .id = @fromBackingInt(edit.id),
                .level = edit.level,
                .star = edit.star,
                .locked = edit.locked,
                .trashed = edit.trashed,
            };
            try next_d.validateSpec(assets, edit.properties);
            next_d.properties = Player.Equipment.Properties.fromSlice(edit.properties) catch return error.InvalidItem;

            var builder: Messages.SyncBuilder = .{};
            try builder.addEquip(arena, try Messages.packDisc(arena, next_d));
            try builder.addAvatar(arena, try Messages.packAvatar(arena, avatar));
            try builder.emit(arena, &result);

            disc.* = next_d;
            target.needs_save.* = true;
            try player.validate(assets);
            return result;
        },
    }
    target.needs_save.* = true;
    return result;
}

test "allocateFreeIds handles zero count, capacity bounds, sparse high UIDs, overflow, and below-base UIDs" {
    const Item = struct { uid: Player.DiscUid };
    const cap: usize = 8;
    const base: u32 = 0x20000;

    // count == 0 succeeds even if items.len exceeds capacity.
    var over_items: [cap + 2]Item = undefined;
    for (&over_items, 0..) |*it, i| it.* = .{ .uid = @fromBackingInt(base + @as(u32, @intCast(i))) };
    const empty_set = try allocateFreeIds(cap, base, over_items[0..], 0);
    try std.testing.expectEqual(@as(usize, 0), empty_set.count());

    // Exact capacity rejects any non-zero count; huge count does not overflow usize.
    try std.testing.expectError(error.InventoryFull, allocateFreeIds(cap, base, over_items[0..cap], 1));
    try std.testing.expectError(error.InventoryFull, allocateFreeIds(cap, base, over_items[0..1], std.math.maxInt(usize)));
    try std.testing.expectError(error.InventoryFull, allocateFreeIds(cap, base, over_items[0..0], cap + 1));

    // Near-full (cap - 1) with sparse high UIDs, below-base UIDs, and a middle hole finds available IDs safely.
    const mixed = [_]Item{
        .{ .uid = @fromBackingInt(@as(u32, 1)) }, // below base: must not underflow
        .{ .uid = @fromBackingInt(base - 1) }, // below base boundary
        .{ .uid = @fromBackingInt(base + 0) },
        .{ .uid = @fromBackingInt(base + 1) },
        .{ .uid = @fromBackingInt(base + 3) }, // hole at offset 2
        .{ .uid = @fromBackingInt(base + 0x0ffff) }, // sparse high UID
        .{ .uid = @fromBackingInt(base + 0x1ffff) }, // sparse high UID
    };
    var free = try allocateFreeIds(cap, base, mixed[0..], 1);
    try std.testing.expectEqual(@as(usize, 2), free.toggleFirstSet().?);
}

test "Admin.apply edits equipped W-Engine and Drive Disc in-place without duplicating inventory items" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var dir = try std.Io.Dir.cwd().openDir(io, "assets/phlegon", .{});
    defer dir.close(io);
    var assets = try Assets.load(a, io, dir);
    defer assets.deinit();

    var player = try Player.initNew(a, &assets, @fromBackingInt(@as(u32, 19)));
    defer player.deinit(a);

    var arena_state: std.heap.ArenaAllocator = .init(a);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    // Seed avatar 1011 with an equipped W-Engine (level 50, star 4, refine 1) and slot-1 Drive Disc.
    const w_uid: Player.WeaponUid = @fromBackingInt(weapon_uid_base + 500);
    const d_uid: Player.DiscUid = @fromBackingInt(disc_uid_base + 1);
    try player.weapons.append(a, .{ .uid = w_uid, .id = @fromBackingInt(14001), .level = 50, .star = 4, .refine = 1 });
    try player.equipment.append(a, .{
        .uid = d_uid,
        .id = @fromBackingInt(31041),
        .level = 15,
        .star = 5,
        .properties = try Player.Equipment.Properties.fromSlice(&.{
            .{ .key = 11103, .base_value = 550, .add_value = 1 },
            .{ .key = 20103, .base_value = 240, .add_value = 2 },
        }),
    });
    for (player.avatars.items) |*av| {
        if (@backingInt(av.id) == 1011) {
            av.weapon_uid = .fromUid(w_uid);
            av.equipment.one = .fromUid(d_uid);
            break;
        }
    }

    const w_count_before = player.weapons.items.len;
    const d_count_before = player.equipment.items.len;

    // 1. In-place W-Engine edit updates ONLY template id & refine; keeps uid, level=50, star=4, inventory count.
    var dirty = false;
    const w_res = try apply(arena, &assets, .{ .player = &player, .allocator = a, .needs_save = &dirty }, .{
        .uid = 19,
        .operation = .{ .equipped_weapon = .{ .avatar_id = 1011, .id = 14109, .refine = 5 } },
    });
    try std.testing.expect(dirty);
    try std.testing.expectEqual(@as(usize, 1), w_res.outgoing.items.len);
    try std.testing.expectEqual(w_count_before, player.weapons.items.len);
    const mutated_w = player.weapon(w_uid).?;
    try std.testing.expectEqual(@as(u32, 14109), @backingInt(mutated_w.id));
    try std.testing.expectEqual(@as(u32, 50), mutated_w.level);
    try std.testing.expectEqual(@as(u32, 4), mutated_w.star);
    try std.testing.expectEqual(@as(u32, 5), mutated_w.refine);

    // 2. Reject invalid refine or unequipped avatar without mutating state.
    dirty = false;
    try std.testing.expectError(error.InvalidItem, apply(arena, &assets, .{ .player = &player, .allocator = a, .needs_save = &dirty }, .{
        .uid = 19,
        .operation = .{ .equipped_weapon = .{ .avatar_id = 1011, .id = 14109, .refine = 6 } },
    }));
    try std.testing.expectError(error.WeaponNotEquipped, apply(arena, &assets, .{ .player = &player, .allocator = a, .needs_save = &dirty }, .{
        .uid = 19,
        .operation = .{ .equipped_weapon = .{ .avatar_id = 1021, .id = 14109, .refine = 1 } },
    }));
    try std.testing.expect(!dirty);

    // 3. In-place surgical Drive Disc edit mutates suit, level, star, locked, and all properties while keeping uid.
    const edited_props = [_]Player.Equipment.Property{
        .{ .key = 11103, .base_value = 550, .add_value = 1 },
        .{ .key = 20103, .base_value = 240, .add_value = 5 },
        .{ .key = 21103, .base_value = 480, .add_value = 3 },
    };
    const d_res = try apply(arena, &assets, .{ .player = &player, .allocator = a, .needs_save = &dirty }, .{
        .uid = 19,
        .operation = .{ .equipped_disc = .{
            .avatar_id = 1011,
            .slot = 1,
            .id = 32741,
            .level = 12,
            .star = 4,
            .properties = &edited_props,
            .locked = true,
            .trashed = false,
        } },
    });
    try std.testing.expect(dirty);
    try std.testing.expectEqual(@as(usize, 1), d_res.outgoing.items.len);
    try std.testing.expectEqual(d_count_before, player.equipment.items.len);
    const mutated_d = player.equip(d_uid).?;
    try std.testing.expectEqual(@as(u32, 32741), @backingInt(mutated_d.id));
    try std.testing.expectEqual(@as(u32, 12), mutated_d.level);
    try std.testing.expectEqual(@as(u32, 4), mutated_d.star);
    try std.testing.expect(mutated_d.locked and !mutated_d.trashed);
    try std.testing.expectEqualSlices(Player.Equipment.Property, &edited_props, mutated_d.properties.constSlice());

    // 4. Reject slot mismatch, locked+trashed, and unequipped slot without mutating state.
    dirty = false;
    try std.testing.expectError(error.DiscSlotMismatch, apply(arena, &assets, .{ .player = &player, .allocator = a, .needs_save = &dirty }, .{
        .uid = 19,
        .operation = .{ .equipped_disc = .{ .avatar_id = 1011, .slot = 1, .id = 32742, .level = 15, .star = 5, .properties = &edited_props } },
    }));
    try std.testing.expectError(error.InvalidItem, apply(arena, &assets, .{ .player = &player, .allocator = a, .needs_save = &dirty }, .{
        .uid = 19,
        .operation = .{ .equipped_disc = .{ .avatar_id = 1011, .slot = 1, .id = 32741, .level = 15, .star = 5, .properties = &edited_props, .locked = true, .trashed = true } },
    }));
    try std.testing.expectError(error.DiscNotEquipped, apply(arena, &assets, .{ .player = &player, .allocator = a, .needs_save = &dirty }, .{
        .uid = 19,
        .operation = .{ .equipped_disc = .{ .avatar_id = 1011, .slot = 2, .id = 32742, .level = 15, .star = 5, .properties = &edited_props } },
    }));
    try std.testing.expect(!dirty);
}
