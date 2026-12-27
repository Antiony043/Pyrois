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
