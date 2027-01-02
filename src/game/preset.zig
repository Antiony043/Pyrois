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

pub const ValidationIssue = struct {
    entry_index: usize,
    avatar_id: u32,
    template_id: u32 = 0,
    kind: enum {
        duplicate_avatar,
        invalid_talents,
        invalid_weapon_refine,
        invalid_disc_count,
        unknown_avatar,
        unknown_weapon,
        unknown_disc,
    },
};

pub fn validateEntries(assets: *const Assets, entries: []const Entry, issue: ?*ValidationIssue) !void {
    for (entries, 0..) |entry, idx| {
        if (entry.talents > 6) {
            if (issue) |out| out.* = .{ .entry_index = idx, .avatar_id = entry.avatar_id, .kind = .invalid_talents };
            return error.InvalidPreset;
        }
        if (entry.weapon_refine == 0 or entry.weapon_refine > 5) {
            if (issue) |out| out.* = .{ .entry_index = idx, .avatar_id = entry.avatar_id, .kind = .invalid_weapon_refine };
            return error.InvalidPreset;
        }
        if (entry.discs.len != 0 and entry.discs.len != 6) {
            if (issue) |out| out.* = .{ .entry_index = idx, .avatar_id = entry.avatar_id, .kind = .invalid_disc_count };
            return error.InvalidPreset;
        }
        for (entries[0..idx]) |prev| {
            if (prev.avatar_id == entry.avatar_id) {
                if (issue) |out| out.* = .{ .entry_index = idx, .avatar_id = entry.avatar_id, .kind = .duplicate_avatar };
                return error.DuplicateIdentity;
            }
        }
        if (assets.findAvatar(entry.avatar_id) == null) {
            if (issue) |out| out.* = .{ .entry_index = idx, .avatar_id = entry.avatar_id, .template_id = entry.avatar_id, .kind = .unknown_avatar };
            return error.UnknownTemplate;
        }
        if (assets.findWeapon(entry.weapon_id) == null) {
            if (issue) |out| out.* = .{ .entry_index = idx, .avatar_id = entry.avatar_id, .template_id = entry.weapon_id, .kind = .unknown_weapon };
            return error.UnknownTemplate;
        }
        for (entry.discs) |disc| {
            if (assets.findEquipment(disc.id) == null) {
                if (issue) |out| out.* = .{ .entry_index = idx, .avatar_id = entry.avatar_id, .template_id = disc.id, .kind = .unknown_disc };
                return error.UnknownTemplate;
            }
        }
    }
}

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
        const raw = @backingInt(w.uid);
        if (raw < 0x10000 or raw > 0x1ffff) return error.InvalidPlayerState;
        const idx = raw - 0x10000;
        if (idx >= next_weapon_offset) next_weapon_offset = idx + 1;
    }
    var next_disc_offset: u32 = 0;
    for (player.equipment.items) |d| {
        const raw = @backingInt(d.uid);
        if (raw < 0x20000 or raw > 0x2ffff) return error.InvalidPlayerState;
        const idx = raw - 0x20000;
        if (idx >= next_disc_offset) next_disc_offset = idx + 1;
    }

    for (entries) |entry| {
        const av: *Player.Avatar = for (player.avatars.items) |*item| {
            if (@backingInt(item.id) == entry.avatar_id) break item;
        } else continue;

        if (entry.talents > 6 or entry.weapon_refine == 0 or entry.weapon_refine > 5) return error.InvalidPreset;
        av.talents = entry.talents;
        av.mindscape_tabs = 0;

        if (assets.findWeapon(entry.weapon_id)) |w_tmpl| {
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
            if (av.show_weapon == 0 and w_tmpl.avatar_id == entry.avatar_id) av.show_weapon = 3;
        } else {
            std.log.warn("Graduation preset avatar {d} references unknown weapon template {d}; skipping weapon.", .{ entry.avatar_id, entry.weapon_id });
        }

        if (entry.discs.len != 0) {
            if (entry.discs.len != 6) return error.InvalidPreset;
            var all_discs_known = true;
            for (entry.discs) |disc_spec| {
                if (assets.findEquipment(disc_spec.id) == null) {
                    std.log.warn("Graduation preset avatar {d} references unknown disc template {d}; skipping discs.", .{ entry.avatar_id, disc_spec.id });
                    all_discs_known = false;
                    break;
                }
            }
            if (all_discs_known) {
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
    }
    try player.validate(assets);
}

test "graduation preset applies cleanly and passes Player.validate" {
    const io = std.testing.io;
    const a = std.testing.allocator;
    var dir = try std.Io.Dir.cwd().openDir(io, "assets/phlegon", .{});
    defer dir.close(io);
    var assets = try Assets.load(a, io, dir);
    defer assets.deinit();

    var loaded = try loadFromFile(a, io, "assets/presets/graduation.zon");
    defer loaded.deinit();
    try std.testing.expectEqual(66, loaded.entries.len);
    var issue: ValidationIssue = undefined;
    try validateEntries(&assets, loaded.entries, &issue);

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

test "preset validateEntries diagnoses drift and applyGraduation degrades safely" {
    const io = std.testing.io;
    const a = std.testing.allocator;
    var dir = try std.Io.Dir.cwd().openDir(io, "assets/phlegon", .{});
    defer dir.close(io);
    var assets = try Assets.load(a, io, dir);
    defer assets.deinit();

    const valid_disc_id = assets.equipment[0].item_id;
    const valid_weapon_id = assets.weapons[0].item_id;
    const valid_sub = SubStat{ .key = 11103, .base = 10, .add = 1 };
    const drifted_discs = [_]DiscSpec{
        .{ .id = valid_disc_id, .main_key = 11103, .main_base = 100, .subs = @splat(valid_sub) },
        .{ .id = valid_disc_id, .main_key = 11103, .main_base = 100, .subs = @splat(valid_sub) },
        .{ .id = 999_999, .main_key = 11103, .main_base = 100, .subs = @splat(valid_sub) },
        .{ .id = valid_disc_id, .main_key = 11103, .main_base = 100, .subs = @splat(valid_sub) },
        .{ .id = valid_disc_id, .main_key = 11103, .main_base = 100, .subs = @splat(valid_sub) },
        .{ .id = valid_disc_id, .main_key = 11103, .main_base = 100, .subs = @splat(valid_sub) },
    };

    var issue: ValidationIssue = undefined;
    try std.testing.expectError(error.UnknownTemplate, validateEntries(&assets, &.{.{
        .avatar_id = 999_999,
        .talents = 6,
        .weapon_id = valid_weapon_id,
        .weapon_refine = 5,
        .discs = &.{},
    }}, &issue));
    try std.testing.expectEqual(ValidationIssue{ .entry_index = 0, .avatar_id = 999_999, .template_id = 999_999, .kind = .unknown_avatar }, issue);

    try std.testing.expectError(error.UnknownTemplate, validateEntries(&assets, &.{.{
        .avatar_id = 1011,
        .talents = 6,
        .weapon_id = 888_888,
        .weapon_refine = 5,
        .discs = &.{},
    }}, &issue));
    try std.testing.expectEqual(ValidationIssue{ .entry_index = 0, .avatar_id = 1011, .template_id = 888_888, .kind = .unknown_weapon }, issue);

    try std.testing.expectError(error.UnknownTemplate, validateEntries(&assets, &.{.{
        .avatar_id = 1011,
        .talents = 6,
        .weapon_id = valid_weapon_id,
        .weapon_refine = 5,
        .discs = &drifted_discs,
    }}, &issue));
    try std.testing.expectEqual(ValidationIssue{ .entry_index = 0, .avatar_id = 1011, .template_id = 999_999, .kind = .unknown_disc }, issue);

    try std.testing.expectError(error.DuplicateIdentity, validateEntries(&assets, &.{
        .{ .avatar_id = 1011, .talents = 6, .weapon_id = valid_weapon_id, .weapon_refine = 5, .discs = &.{} },
        .{ .avatar_id = 1011, .talents = 6, .weapon_id = valid_weapon_id, .weapon_refine = 5, .discs = &.{} },
    }, &issue));
    try std.testing.expectEqual(ValidationIssue{ .entry_index = 1, .avatar_id = 1011, .template_id = 0, .kind = .duplicate_avatar }, issue);

    // applyGraduation skips missing weapon/disc templates atomically and stays valid.
    var player = try Player.initNew(a, &assets, @fromBackingInt(2));
    defer player.deinit(a);
    const weapons_before = player.weapons.items.len;
    try applyGraduation(a, &player, &assets, &.{
        .{ .avatar_id = 999_999, .talents = 6, .weapon_id = valid_weapon_id, .weapon_refine = 5, .discs = &.{} },
        .{ .avatar_id = 1011, .talents = 4, .weapon_id = 888_888, .weapon_refine = 5, .discs = &drifted_discs },
    });
    const anby = player.avatar(@fromBackingInt(1011)).?;
    try std.testing.expectEqual(@as(u32, 4), anby.talents);
    try std.testing.expectEqual(Player.WeaponRef.none, anby.weapon_uid);
    try std.testing.expectEqual(weapons_before, player.weapons.items.len);
    try std.testing.expectEqual(@as(usize, 0), player.equipment.items.len);
    for (anby.equipment.values()) |slot_ref| {
        try std.testing.expectEqual(Player.DiscRef.none, slot_ref);
    }

    // applyGraduation rejects out-of-range weapon or disc UIDs without unsigned underflow.
    var bad_weapon_player = try Player.initNew(a, &assets, @fromBackingInt(3));
    defer bad_weapon_player.deinit(a);
    bad_weapon_player.weapons.items[0].uid = @fromBackingInt(@as(u32, 0x0ffff));
    try std.testing.expectError(error.InvalidPlayerState, applyGraduation(a, &bad_weapon_player, &assets, &.{}));

    var bad_disc_player = try Player.initNew(a, &assets, @fromBackingInt(4));
    defer bad_disc_player.deinit(a);
    try bad_disc_player.equipment.append(a, .{
        .uid = @fromBackingInt(@as(u32, 0x1ffff)),
        .id = @fromBackingInt(valid_disc_id),
        .level = 1,
        .star = 5,
    });
    try std.testing.expectError(error.InvalidPlayerState, applyGraduation(a, &bad_disc_player, &assets, &.{}));
}
