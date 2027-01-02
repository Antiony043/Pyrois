const std = @import("std");
const Player = @import("game").Player;
const PlayerView = @This();

/// Owned presentation data. No account identity, credential or Player reference.
uid: u32,
avatars: []const Player.Avatar,
weapons: []const Player.Weapon,
equipment: []const Equipment,

pub const Equipment = struct {
    uid: Player.DiscUid,
    id: Player.TemplateId,
    level: u32,
    star: u32,
    properties: Player.Equipment.Properties,
    locked: bool = false,
    trashed: bool = false,
};

pub fn init(allocator: std.mem.Allocator, player: *const Player) !PlayerView {
    const avatars = try allocator.dupe(Player.Avatar, player.avatars.items);
    errdefer allocator.free(avatars);
    const weapons = try allocator.dupe(Player.Weapon, player.weapons.items);
    errdefer allocator.free(weapons);
    const equipment = try allocator.alloc(Equipment, player.equipment.items.len);
    for (player.equipment.items, equipment) |item, *copy| {
        copy.* = .{
            .uid = item.uid,
            .id = item.id,
            .level = item.level,
            .star = item.star,
            .properties = item.properties,
            .locked = item.locked,
            .trashed = item.trashed,
        };
    }
    return .{ .uid = @backingInt(player.uid), .avatars = avatars, .weapons = weapons, .equipment = equipment };
}

pub fn deinit(view: *PlayerView, allocator: std.mem.Allocator) void {
    allocator.free(view.equipment);
    allocator.free(view.weapons);
    allocator.free(view.avatars);
    view.* = undefined;
}
