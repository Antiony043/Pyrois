// SPDX-License-Identifier: AGPL-3.0-only
const std = @import("std");
const Assets = @import("assets.zig");
const Player = @import("player.zig");
const Allocator = std.mem.Allocator;

pub const SubStat = struct {
    key: u32,
    base: u32,
    add: u32,
};

pub const DiscSpec = struct {
    id: u32,
    main_key: u32,
    main_base: u32,
    subs: [4]SubStat,
};

pub const Entry = struct {
    avatar_id: u32,
    talents: u32,
    weapon_id: u32,
    weapon_refine: u32,
    discs: []const DiscSpec,
};

pub const Loaded = struct {
    arena: std.heap.ArenaAllocator,
    entries: []const Entry,

    pub fn deinit(self: *Loaded) void {
        self.arena.deinit();
        self.* = undefined;
    }
};

pub fn loadFromFile(allocator: Allocator, io: std.Io, path: []const u8) !Loaded {
    var arena = std.heap.ArenaAllocator.init(allocator);
    errdefer arena.deinit();
    const source = try std.Io.Dir.cwd().readFileAllocOptions(io, path, arena.allocator(), .limited(8 * 1024 * 1024), .of(u8), 0);
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    const entries = try std.zon.parse.fromSlice([]const Entry, .{
        .gpa = allocator,
        .arena = arena.allocator(),
        .source = source,
        .diagnostics = &diagnostics,
    });
    return .{ .arena = arena, .entries = entries };
}

pub fn loadBesideAssets(allocator: Allocator, io: std.Io, assets_dir: []const u8) !Loaded {
    if (std.fs.path.dirname(assets_dir)) |parent| {
        const candidate = try std.fs.path.join(allocator, &.{ parent, "presets", "graduation.zon" });
        defer allocator.free(candidate);
        return loadFromFile(allocator, io, candidate) catch |err| switch (err) {
            error.FileNotFound => return loadFromFile(allocator, io, "assets/presets/graduation.zon"),
            else => return err,
        };
    }
    return loadFromFile(allocator, io, "assets/presets/graduation.zon");
}

fn isWeaponEquipped(avatars: []const Player.Avatar, uid: Player.WeaponUid) bool {
    for (avatars) |av| {
        if (av.weapon_uid.get() == uid) return true;
    }
    return false;
}

pub fn applyGraduation(allocator: Allocator, player: *Player, assets: *const Assets, entries: []const Entry) !void {
    var next_weapon_offset: u32 = 0;
    for (player.weapons.items) |w| {
        const idx = @backingInt(w.uid) - 0x10000;
        if (idx >= next_weapon_offset) next_weapon_offset = idx + 1;
    }
    var next_disc_offset: u32 = 0;
    for (player.equipment.items) |d| {
        const idx = @backingInt(d.uid) - 0x20000;
        if (idx >= next_disc_offset) next_disc_offset = idx + 1;
    }

    for (entries) |entry| {
        const av: *Player.Avatar = for (player.avatars.items) |*item| {
            if (@backingInt(item.id) == entry.avatar_id) break item;
        } else continue;

        if (entry.talents > 6 or entry.weapon_refine == 0 or entry.weapon_refine > 5) return error.InvalidPreset;
        av.talents = entry.talents;
        av.mindscape_tabs = 0;

        const chosen_weapon: Player.WeaponUid = for (player.weapons.items) |*w| {
            if (@backingInt(w.id) == entry.weapon_id and !isWeaponEquipped(player.avatars.items, w.uid)) {
                w.level = 60;
                w.star = 5;
                w.refine = entry.weapon_refine;
                break w.uid;
            }
        } else blk: {
            if (next_weapon_offset > std.math.maxInt(u16) or player.weapons.items.len >= 2000) return error.TooManyWeapons;
            const uid: Player.WeaponUid = @fromBackingInt(@as(u32, 0x10000 + next_weapon_offset));
            next_weapon_offset += 1;
            try player.weapons.append(allocator, .{
                .uid = uid,
                .id = @fromBackingInt(entry.weapon_id),
                .level = 60,
                .star = 5,
                .refine = entry.weapon_refine,
            });
            break :blk uid;
        };
        av.weapon_uid = .fromUid(chosen_weapon);
        if (av.show_weapon == 0) {
            if (assets.findWeapon(entry.weapon_id)) |w_tmpl| {
                if (w_tmpl.avatar_id == entry.avatar_id) av.show_weapon = 3;
            }
        }

        if (entry.discs.len != 0) {
            if (entry.discs.len != 6) return error.InvalidPreset;
            try player.equipment.ensureUnusedCapacity(allocator, 6);
            for (entry.discs, 1..) |disc_spec, slot| {
                if (next_disc_offset > std.math.maxInt(u16) or player.equipment.items.len >= 3000) return error.InventoryFull;
                const disc_uid: Player.DiscUid = @fromBackingInt(@as(u32, 0x20000 + next_disc_offset));
                next_disc_offset += 1;

                var props: [5]Player.Equipment.Property = undefined;
                props[0] = .{ .key = disc_spec.main_key, .base_value = disc_spec.main_base, .add_value = 1 };
                for (disc_spec.subs, 1..) |sub, idx| {
                    props[idx] = .{ .key = sub.key, .base_value = sub.base, .add_value = sub.add };
                }
                player.equipment.appendAssumeCapacity(.{
                    .uid = disc_uid,
                    .id = @fromBackingInt(disc_spec.id),
                    .level = 15,
                    .star = 5,
                    .properties = try Player.Equipment.Properties.fromSlice(&props),
                    .locked = true,
                });
                av.equipment.at(@fromBackingInt(@intCast(@as(u32, @intCast(slot))))).* = .fromUid(disc_uid);
            }
        }
    }
    try player.validate(assets);
}

test "graduation preset applies cleanly and passes Player.validate" {
    const io = std.testing.io;
    const a = std.testing.allocator;
    var dir = try std.Io.Dir.cwd().openDir(io, "assets/cnbeta350", .{});
    defer dir.close(io);
    var assets = try Assets.load(a, io, dir);
    defer assets.deinit();

    var loaded = try loadFromFile(a, io, "assets/presets/graduation.zon");
    defer loaded.deinit();
    try std.testing.expectEqual(66, loaded.entries.len);

    var player = try Player.initNew(a, &assets, @fromBackingInt(1));
    defer player.deinit(a);
    try applyGraduation(a, &player, &assets, loaded.entries);
    try std.testing.expectEqual(396, player.equipment.items.len);
    for (player.equipment.items) |disc| {
        try std.testing.expect(disc.locked);
        try std.testing.expect(!disc.trashed);
    }
    for ([_]u32{ 1651, 1671 }) |agent_id| {
        const av = player.avatar(@fromBackingInt(agent_id)).?;
        for (av.equipment.values()) |slot_ref| {
            try std.testing.expect(slot_ref != .none);
        }
    }
    const anby = player.avatar(@fromBackingInt(1011)).?;
    try std.testing.expectEqual(6, anby.talents);
    try std.testing.expectEqual(5, player.weapon(anby.weapon_uid.get().?).?.refine);
}
