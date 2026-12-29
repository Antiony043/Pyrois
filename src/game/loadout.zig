// SPDX-License-Identifier: AGPL-3.0-only

//! Minimal `.zon` team loadout parser, idempotent planner, atomic applier,
//! and fixed-size battle loadout snapshot exporter.

const std = @import("std");
const Assets = @import("assets.zig");
const Player = @import("player.zig");
const Admin = @import("admin.zig");
const Messages = @import("messages.zig");
const Allocator = std.mem.Allocator;

pub const schema_version: u32 = 1;
pub const max_avatars: usize = 6;
pub const max_source_bytes: usize = 128 * 1024;
pub const weapon_capacity = Admin.weapon_capacity;
pub const weapon_uid_base = Admin.weapon_uid_base;
pub const disc_capacity = Admin.disc_capacity;
pub const disc_uid_base = Admin.disc_uid_base;

pub const WeaponSpec = struct {
    id: u32,
    level: u8,
    star: u8,
    refine: u8,
};

pub const DiscSpec = struct {
    slot: u8,
    id: u32,
    level: u8,
    star: u8,
    properties: []const Player.Equipment.Property,
};

pub const AvatarSpec = struct {
    id: u32,
    weapon: ?WeaponSpec = null,
    discs: []const DiscSpec = &.{},
};

pub const Spec = struct {
    version: u32 = schema_version,
    avatars: []const AvatarSpec,
};

pub const PlanCounts = struct {
    kept: usize = 0,
    reused: usize = 0,
    created: usize = 0,
    unequipped: usize = 0,
};

pub const SlotAction = union(enum) {
    keep: u32,
    reuse: u32,
    create,
    clear,
    empty,
};

pub const AvatarPlan = struct {
    id: u32,
    weapon: SlotAction = .empty,
    discs: [6]SlotAction = @splat(.empty),
};

pub const Plan = struct {
    avatars: []const AvatarPlan,
    counts: PlanCounts = .{},
    create_weapons: usize = 0,
    create_discs: usize = 0,
};

pub const ApplyOutcome = struct {
    result: Messages.Result,
    counts: PlanCounts,
};

pub const FixedProp = struct {
    key: u16 = 0,
    base_value: u16 = 0,
    add_value: u16 = 0,
};

pub const FixedDiscSpec = struct {
    slot: u8 = 0,
    id: u32 = 0,
    level: u8 = 0,
    star: u8 = 0,
    prop_count: u8 = 0,
    properties: [Player.Equipment.max_properties]FixedProp = @splat(.{}),

    pub fn fromEquipment(slot: u8, disc: Player.Equipment) FixedDiscSpec {
        var out: FixedDiscSpec = .{
            .slot = slot,
            .id = @backingInt(disc.id),
            .level = @intCast(@min(disc.level, std.math.maxInt(u8))),
            .star = @intCast(@min(disc.star, std.math.maxInt(u8))),
        };
        const slice = disc.properties.constSlice();
        out.prop_count = @intCast(slice.len);
        for (slice, 0..) |p, i| {
            out.properties[i] = .{
                .key = @intCast(@min(p.key, std.math.maxInt(u16))),
                .base_value = @intCast(@min(p.base_value, std.math.maxInt(u16))),
                .add_value = @intCast(@min(p.add_value, std.math.maxInt(u16))),
            };
        }
        return out;
    }

    pub fn toDiscSpec(self: *const FixedDiscSpec, buf: *[Player.Equipment.max_properties]Player.Equipment.Property) DiscSpec {
        for (self.properties[0..self.prop_count], 0..) |p, i| {
            buf[i] = .{ .key = p.key, .base_value = p.base_value, .add_value = p.add_value };
        }
        return .{
            .slot = self.slot,
            .id = self.id,
            .level = self.level,
            .star = self.star,
            .properties = buf[0..self.prop_count],
        };
    }
};

pub const SnapshotAvatar = struct {
    avatar_id: u32 = 0,
    weapon: ?WeaponSpec = null,
    discs: [6]?FixedDiscSpec = @splat(null),
};

/// Compact pointer-free snapshot captured immediately at battle settlement.
pub const BattleLoadoutSnapshot = struct {
    avatar_count: u8 = 0,
    avatars: [max_avatars]SnapshotAvatar = @splat(.{}),

    pub fn captureFromPlayer(player: *const Player, avatar_ids: []const u32) BattleLoadoutSnapshot {
        var snap: BattleLoadoutSnapshot = .{};
        for (avatar_ids) |id| {
            if (snap.avatar_count >= max_avatars) break;
            if (id == 0) continue;
            var dup = false;
            for (snap.avatars[0..snap.avatar_count]) |existing| {
                if (existing.avatar_id == id) {
                    dup = true;
                    break;
                }
            }
            if (dup) continue;
            const avatar = player.avatar(@fromBackingInt(id)) orelse continue;
            var entry: SnapshotAvatar = .{ .avatar_id = id };
            if (avatar.weapon_uid.get()) |wuid| {
                if (player.weapon(wuid)) |w| {
                    entry.weapon = .{
                        .id = @backingInt(w.id),
                        .level = @intCast(@min(w.level, std.math.maxInt(u8))),
                        .star = @intCast(@min(w.star, std.math.maxInt(u8))),
                        .refine = @intCast(@min(w.refine, std.math.maxInt(u8))),
                    };
                }
            }
            for (avatar.equipment.values(), 1..) |dref, slot| {
                if (dref.get()) |duid| {
                    if (player.equip(duid)) |disc| {
                        entry.discs[slot - 1] = FixedDiscSpec.fromEquipment(@intCast(slot), disc.*);
                    }
                }
            }
            snap.avatars[snap.avatar_count] = entry;
            snap.avatar_count += 1;
        }
        return snap;
    }

    pub fn stringifyZon(snap: *const BattleLoadoutSnapshot, allocator: Allocator, writer: *std.Io.Writer) !void {
        var arena_state: std.heap.ArenaAllocator = .init(allocator);
        defer arena_state.deinit();
        const a = arena_state.allocator();
        const avatars = try a.alloc(AvatarSpec, snap.avatar_count);
        for (snap.avatars[0..snap.avatar_count], avatars) |entry, *out| {
            var disc_list: std.ArrayList(DiscSpec) = .empty;
            for (entry.discs) |maybe_disc| {
                if (maybe_disc) |d| {
                    const props = try a.alloc(Player.Equipment.Property, d.prop_count);
                    for (d.properties[0..d.prop_count], props) |fp, *op| {
                        op.* = .{ .key = fp.key, .base_value = fp.base_value, .add_value = fp.add_value };
                    }
                    try disc_list.append(a, .{
                        .slot = d.slot,
                        .id = d.id,
                        .level = d.level,
                        .star = d.star,
                        .properties = props,
                    });
                }
            }
            out.* = .{
                .id = entry.avatar_id,
                .weapon = entry.weapon,
                .discs = disc_list.items,
            };
        }
        try stringify(writer, .{ .version = schema_version, .avatars = avatars });
    }
};

pub fn parse(gpa: Allocator, arena: Allocator, source: []const u8) !Spec {
    if (source.len > max_source_bytes) return error.SourceTooLarge;
    var diag: std.zon.parse.Diagnostics = undefined;
    const zsrc = try arena.dupeSentinel(u8, source, 0);
    const spec = try std.zon.parse.fromSlice(Spec, .{
        .gpa = gpa,
        .arena = arena,
        .source = zsrc,
        .diagnostics = &diag,
    });
    try validateShape(spec);
    return spec;
}

pub fn parseWithDiagnostics(gpa: Allocator, arena: Allocator, source: []const u8, diag: *std.zon.parse.Diagnostics) !Spec {
    if (source.len > max_source_bytes) return error.SourceTooLarge;
    const zsrc = try arena.dupeSentinel(u8, source, 0);
    const spec = try std.zon.parse.fromSlice(Spec, .{
        .gpa = gpa,
        .arena = arena,
        .source = zsrc,
        .diagnostics = diag,
    });
    try validateShape(spec);
    return spec;
}

pub fn stringify(writer: *std.Io.Writer, spec: Spec) !void {
    try std.zon.stringify.serialize(spec, .{ .whitespace = true }, writer);
    try writer.writeByte('\n');
}

pub fn validateShape(spec: Spec) !void {
    if (spec.version != schema_version) return error.UnsupportedLoadoutVersion;
    if (spec.avatars.len == 0 or spec.avatars.len > max_avatars) return error.InvalidLoadout;
    for (spec.avatars, 0..) |av, i| {
        if (av.id == 0) return error.InvalidLoadout;
        for (spec.avatars[0..i]) |prev| if (prev.id == av.id) return error.DuplicateAvatar;
        if (av.discs.len > 6) return error.InvalidLoadout;
        var seen_slots: [6]bool = @splat(false);
        for (av.discs) |d| {
            if (d.slot < 1 or d.slot > 6) return error.InvalidDiscSlot;
            if (seen_slots[d.slot - 1]) return error.DuplicateDiscSlot;
            seen_slots[d.slot - 1] = true;
        }
    }
}

pub fn validateWeaponSpec(assets: *const Assets, spec: WeaponSpec) !void {
    const draft: Player.Weapon = .{
        .id = @fromBackingInt(spec.id),
        .level = spec.level,
        .star = spec.star,
        .refine = spec.refine,
    };
    try draft.validateSpec(assets);
}

pub fn validateDiscSpec(assets: *const Assets, spec: DiscSpec) !void {
    if (spec.slot < 1 or spec.slot > 6) return error.InvalidDiscSlot;
    if (spec.id % 10 != spec.slot) return error.DiscSlotMismatch;
    if (spec.properties.len == 0 or spec.properties.len > Player.Equipment.max_properties) return error.InvalidItem;
    const draft: Player.Equipment = .{
        .id = @fromBackingInt(spec.id),
        .level = spec.level,
        .star = spec.star,
    };
    try draft.validateSpec(assets, spec.properties);

    const rarity = (spec.id / 10) % 10;
    const rule = assets.findEquipmentSlotRule(rarity, spec.slot) orelse return error.InvalidItem;
    if (spec.level > rule.max_level) return error.InvalidItem;
    if (assets.findEquipmentProperty(rule.main_pool_id, spec.properties[0].key) == null) {
        return error.InvalidDiscProperty;
    }
    var total_upgrades: u32 = 0;
    const max_upgrades = rule.maxSubUpgrades();
    for (spec.properties[1..], 1..) |sub, idx| {
        if (sub.key == 0) return error.InvalidDiscProperty;
        for (spec.properties[0..idx]) |prev| {
            if (prev.key == sub.key) return error.DuplicateDiscProperty;
        }
        if (assets.findEquipmentProperty(rule.sub_pool_id, sub.key) == null) {
            return error.InvalidDiscProperty;
        }
        if (sub.add_value < 1) return error.InvalidDiscProperty;
        total_upgrades += sub.add_value - 1;
        if (total_upgrades > max_upgrades) return error.TooManyDiscUpgrades;
    }
}

fn weaponMatches(item: Player.Weapon, spec: WeaponSpec) bool {
    return @backingInt(item.id) == spec.id and
        item.level == spec.level and
        item.star == spec.star and
        item.refine == spec.refine;
}

fn propsEqualUnordered(a: []const Player.Equipment.Property, b: []const Player.Equipment.Property) bool {
    if (a.len != b.len) return false;
    if (a.len == 0) return true;
    // Main property (index 0) must match exactly.
    if (a[0].key != b[0].key or a[0].base_value != b[0].base_value or a[0].add_value != b[0].add_value) {
        return false;
    }
    const sub_a = a[1..];
    const sub_b = b[1..];
    var matched: [4]bool = @splat(false);
    for (sub_a) |pa| {
        var found = false;
        for (sub_b, 0..) |pb_item, j| {
            if (matched[j]) continue;
            if (pa.key == pb_item.key and pa.base_value == pb_item.base_value and pa.add_value == pb_item.add_value) {
                matched[j] = true;
                found = true;
                break;
            }
        }
        if (!found) return false;
    }
    return true;
}

fn discMatches(item: anytype, spec: DiscSpec) bool {
    return @backingInt(item.id) == spec.id and
        item.level == spec.level and
        item.star == spec.star and
        propsEqualUnordered(item.properties.constSlice(), spec.properties);
}

fn findAvatarIndex(avatars: []const Player.Avatar, id: u32) ?usize {
    for (avatars, 0..) |av, i| if (@backingInt(av.id) == id) return i;
    return null;
}

fn findWeaponIndex(weapons: []const Player.Weapon, uid: u32) ?usize {
    for (weapons, 0..) |w, i| if (@backingInt(w.uid) == uid) return i;
    return null;
}

fn findDiscIndex(discs: anytype, uid: u32) ?usize {
    for (discs, 0..) |d, i| if (@backingInt(d.uid) == uid) return i;
    return null;
}

fn exportGeneric(arena: Allocator, avatars: []const Player.Avatar, weapons: []const Player.Weapon, discs: anytype, avatar_ids: []const u32) !Spec {
    if (avatar_ids.len == 0 or avatar_ids.len > max_avatars) return error.InvalidLoadout;
    const out = try arena.alloc(AvatarSpec, avatar_ids.len);
    for (avatar_ids, 0..) |id, idx| {
        for (avatar_ids[0..idx]) |prev| if (prev == id) return error.DuplicateAvatar;
        const ai = findAvatarIndex(avatars, id) orelse return error.AvatarNotOwned;
        const av = avatars[ai];
        var wspec: ?WeaponSpec = null;
        if (av.weapon_uid.get()) |wref| {
            const wi = findWeaponIndex(weapons, @backingInt(wref)) orelse return error.InvalidReference;
            const w = weapons[wi];
            wspec = .{
                .id = @backingInt(w.id),
                .level = @intCast(w.level),
                .star = @intCast(w.star),
                .refine = @intCast(w.refine),
            };
        }
        var dlist: std.ArrayList(DiscSpec) = .empty;
        for (av.equipment.values(), 1..) |dref, slot| {
            if (dref.get()) |duid| {
                const di = findDiscIndex(discs, @backingInt(duid)) orelse return error.InvalidReference;
                const d = discs[di];
                const props = try arena.dupe(Player.Equipment.Property, d.properties.constSlice());
                try dlist.append(arena, .{
                    .slot = @intCast(slot),
                    .id = @backingInt(d.id),
                    .level = @intCast(d.level),
                    .star = @intCast(d.star),
                    .properties = props,
                });
            }
        }
        out[idx] = .{
            .id = id,
            .weapon = wspec,
            .discs = dlist.items,
        };
    }
    return .{ .version = schema_version, .avatars = out };
}

pub fn exportFromPlayer(arena: Allocator, player: *const Player, avatar_ids: []const u32) !Spec {
    return exportGeneric(arena, player.avatars.items, player.weapons.items, player.equipment.items, avatar_ids);
}

pub fn exportFromView(arena: Allocator, view: anytype, avatar_ids: []const u32) !Spec {
    return exportGeneric(arena, view.avatars, view.weapons, view.equipment, avatar_ids);
}

fn planGeneric(
    arena: Allocator,
    avatars: []const Player.Avatar,
    weapons: []const Player.Weapon,
    discs: anytype,
    assets: *const Assets,
    spec: Spec,
) !Plan {
    try validateShape(spec);
    const weapon_used = try arena.alloc(bool, weapons.len);
    @memset(weapon_used, false);
    const disc_used = try arena.alloc(bool, discs.len);
    @memset(disc_used, false);

    // Mark every currently equipped item across the whole account as occupied
    // so idle-reuse never steals from another avatar (or unlisted slot).
    for (avatars) |av| {
        if (av.weapon_uid.get()) |wref| {
            if (findWeaponIndex(weapons, @backingInt(wref))) |wi| weapon_used[wi] = true;
        }
        for (av.equipment.values()) |dref| {
            if (dref.get()) |duid| {
                if (findDiscIndex(discs, @backingInt(duid))) |di| disc_used[di] = true;
            }
        }
    }

    const plans = try arena.alloc(AvatarPlan, spec.avatars.len);
    var out: Plan = .{ .avatars = plans };

    for (spec.avatars, plans) |av_spec, *ap| {
        const ai = findAvatarIndex(avatars, av_spec.id) orelse return error.AvatarNotOwned;
        const avatar = avatars[ai];
        ap.* = .{ .id = av_spec.id };

        // Weapon
        if (av_spec.weapon) |wspec| {
            try validateWeaponSpec(assets, wspec);
            const cur_uid = if (avatar.weapon_uid.get()) |wref| @backingInt(wref) else 0;
            const cur_matches = if (cur_uid != 0) blk: {
                const wi = findWeaponIndex(weapons, cur_uid) orelse break :blk false;
                break :blk weaponMatches(weapons[wi], wspec);
            } else false;

            if (cur_matches) {
                ap.weapon = .{ .keep = cur_uid };
                out.counts.kept += 1;
            } else {
                const reused_idx: ?usize = blk: {
                    for (weapons, 0..) |w, wi| {
                        if (weapon_used[wi]) continue;
                        if (weaponMatches(w, wspec)) break :blk wi;
                    }
                    break :blk null;
                };
                if (reused_idx) |wi| {
                    weapon_used[wi] = true;
                    ap.weapon = .{ .reuse = @backingInt(weapons[wi].uid) };
                    out.counts.reused += 1;
                } else {
                    ap.weapon = .create;
                    out.counts.created += 1;
                    out.create_weapons += 1;
                }
            }
        } else if (avatar.weapon_uid != .none) {
            ap.weapon = .clear;
            out.counts.unequipped += 1;
        }

        // Discs (slots 1..6)
        var requested_by_slot: [6]?DiscSpec = @splat(null);
        for (av_spec.discs) |dspec| {
            try validateDiscSpec(assets, dspec);
            requested_by_slot[dspec.slot - 1] = dspec;
        }

        const equipped_slots = avatar.equipment.values();
        for (0..6) |s| {
            const cur_uid = if (equipped_slots[s].get()) |dref| @backingInt(dref) else 0;
            if (requested_by_slot[s]) |dspec| {
                const cur_matches = if (cur_uid != 0) blk: {
                    const di = findDiscIndex(discs, cur_uid) orelse break :blk false;
                    break :blk discMatches(discs[di], dspec);
                } else false;

                if (cur_matches) {
                    ap.discs[s] = .{ .keep = cur_uid };
                    out.counts.kept += 1;
                } else {
                    const reused_idx: ?usize = blk: {
                        for (discs, 0..) |d, di| {
                            if (disc_used[di] or d.trashed) continue;
                            if (discMatches(d, dspec)) break :blk di;
                        }
                        break :blk null;
                    };
                    if (reused_idx) |di| {
                        disc_used[di] = true;
                        ap.discs[s] = .{ .reuse = @backingInt(discs[di].uid) };
                        out.counts.reused += 1;
                    } else {
                        ap.discs[s] = .create;
                        out.counts.created += 1;
                        out.create_discs += 1;
                    }
                }
            } else if (cur_uid != 0) {
                ap.discs[s] = .clear;
                out.counts.unequipped += 1;
            }
        }
    }
    return out;
}

pub fn plan(arena: Allocator, player: *const Player, assets: *const Assets, spec: Spec) !Plan {
    return planGeneric(arena, player.avatars.items, player.weapons.items, player.equipment.items, assets, spec);
}

pub fn planFromView(arena: Allocator, view: anytype, assets: *const Assets, spec: Spec) !Plan {
    return planGeneric(arena, view.avatars, view.weapons, view.equipment, assets, spec);
}

/// Validates, pre-allocates capacity & UIDs, builds and serializes a single
/// PlayerSyncScNotify, and only then commits changes to `target.player`.
pub fn apply(arena: Allocator, assets: *const Assets, target: Player.Edit, spec: Spec) !ApplyOutcome {
    const player = target.player;
    const owner = target.allocator;
    const planned = try plan(arena, player, assets, spec);

    const any_change = planned.counts.reused != 0 or planned.counts.created != 0 or planned.counts.unequipped != 0;
    if (!any_change) {
        return .{ .result = .{}, .counts = planned.counts };
    }

    var free_weapons = try Admin.allocateFreeIds(weapon_capacity, weapon_uid_base, player.weapons.items, planned.create_weapons);
    var free_discs = try Admin.allocateFreeIds(disc_capacity, disc_uid_base, player.equipment.items, planned.create_discs);

    const new_weapons = try arena.alloc(Player.Weapon, planned.create_weapons);
    const new_discs = try arena.alloc(Player.Equipment, planned.create_discs);
    var next_w: usize = 0;
    var next_d: usize = 0;

    const staged_avatars = try arena.alloc(Player.Avatar, spec.avatars.len);
    const avatar_indices = try arena.alloc(usize, spec.avatars.len);
    const avatar_dirty = try arena.alloc(bool, spec.avatars.len);

    for (spec.avatars, planned.avatars, 0..) |av_spec, ap, idx| {
        const ai = findAvatarIndex(player.avatars.items, av_spec.id).?;
        avatar_indices[idx] = ai;
        var staged = player.avatars.items[ai];
        var changed = false;

        switch (ap.weapon) {
            .keep, .empty => {},
            .clear => {
                staged.weapon_uid = .none;
                changed = true;
            },
            .reuse => |uid| {
                staged.weapon_uid = .fromUid(@fromBackingInt(uid));
                changed = true;
            },
            .create => {
                const ws = av_spec.weapon.?;
                const uid_val: u32 = weapon_uid_base + @as(u32, @intCast(free_weapons.toggleFirstSet().?));
                new_weapons[next_w] = .{
                    .uid = @fromBackingInt(uid_val),
                    .id = @fromBackingInt(ws.id),
                    .level = ws.level,
                    .star = ws.star,
                    .refine = ws.refine,
                };
                next_w += 1;
                staged.weapon_uid = .fromUid(@fromBackingInt(uid_val));
                changed = true;
            },
        }

        var requested_by_slot: [6]?DiscSpec = @splat(null);
        for (av_spec.discs) |dspec| requested_by_slot[dspec.slot - 1] = dspec;

        for (0..6) |s| {
            const slot_enum: Player.EquipmentSlots.Slot = @fromBackingInt(@as(u32, @intCast(s + 1)));
            switch (ap.discs[s]) {
                .keep, .empty => {},
                .clear => {
                    staged.equipment.at(slot_enum).* = .none;
                    changed = true;
                },
                .reuse => |uid| {
                    staged.equipment.at(slot_enum).* = .fromUid(@fromBackingInt(uid));
                    changed = true;
                },
                .create => {
                    const ds = requested_by_slot[s].?;
                    const uid_val: u32 = disc_uid_base + @as(u32, @intCast(free_discs.toggleFirstSet().?));
                    new_discs[next_d] = .{
                        .uid = @fromBackingInt(uid_val),
                        .id = @fromBackingInt(ds.id),
                        .level = ds.level,
                        .star = ds.star,
                        .properties = Player.Equipment.Properties.fromSlice(ds.properties) catch return error.InvalidItem,
                    };
                    next_d += 1;
                    staged.equipment.at(slot_enum).* = .fromUid(@fromBackingInt(uid_val));
                    changed = true;
                },
            }
        }
        staged_avatars[idx] = staged;
        avatar_dirty[idx] = changed;
    }

    // Reserve all long-lived storage and serialize the single PlayerSyncScNotify
    // before committing any mutation to `player`.
    try player.weapons.ensureUnusedCapacity(owner, new_weapons.len);
    try player.equipment.ensureUnusedCapacity(owner, new_discs.len);

    var sync: Messages.SyncBuilder = .{};
    for (new_weapons) |w| {
        try sync.addWeapon(arena, Messages.packWeapon(w));
    }
    for (new_discs) |d| {
        try sync.addEquip(arena, try Messages.packDisc(arena, d));
    }
    for (staged_avatars, avatar_dirty) |*av, dirty| {
        if (dirty) try sync.addAvatar(arena, try Messages.packAvatar(arena, av));
    }
    var result: Messages.Result = .{};
    try sync.emit(arena, &result);

    // Point of no return: commit pre-validated, pre-reserved state.
    player.weapons.appendSliceAssumeCapacity(new_weapons);
    player.equipment.appendSliceAssumeCapacity(new_discs);
    for (avatar_indices, staged_avatars, avatar_dirty) |ai, staged, dirty| {
        if (dirty) player.avatars.items[ai] = staged;
    }
    target.needs_save.* = true;
    try player.validate(assets);
    return .{ .result = result, .counts = planned.counts };
}

test "loadout parse/stringify round-trip, idempotent apply, reuse rules, and OOM atomicity" {
    const a_gpa = std.testing.allocator;
    var dir = try std.Io.Dir.cwd().openDir(std.testing.io, "assets/phlegon", .{});
    defer dir.close(std.testing.io);
    var assets = try Assets.load(a_gpa, std.testing.io, dir);
    defer assets.deinit();

    var player = try Player.initNew(a_gpa, &assets, @fromBackingInt(@as(u32, 1)));
    defer player.deinit(a_gpa);

    var arena_state: std.heap.ArenaAllocator = .init(a_gpa);
    defer arena_state.deinit();
    const a = arena_state.allocator();

    // 1. Parse and stringify round-trip of a minimal `.zon` loadout.
    const source =
        \\.{
        \\    .version = 1,
        \\    .avatars = .{
        \\        .{
        \\            .id = 1011,
        \\            .weapon = .{ .id = 14001, .level = 60, .star = 5, .refine = 5 },
        \\            .discs = .{
        \\                .{
        \\                    .slot = 1,
        \\                    .id = 31041,
        \\                    .level = 15,
        \\                    .star = 5,
        \\                    .properties = .{
        \\                        .{ .key = 11103, .base_value = 550, .add_value = 1 },
        \\                        .{ .key = 12103, .base_value = 19, .add_value = 3 },
        \\                        .{ .key = 20103, .base_value = 240, .add_value = 2 },
        \\                    },
        \\                },
        \\            },
        \\        },
        \\    },
        \\}
    ;
    const spec = try parse(a_gpa, a, source);
    var out_buf: std.Io.Writer.Allocating = .init(a_gpa);
    defer out_buf.deinit();
    try stringify(&out_buf.writer, spec);
    const reparsed = try parse(a_gpa, a, out_buf.written());
    try std.testing.expectEqual(@as(u32, 1011), reparsed.avatars[0].id);

    // 2. First apply reuses the starter idle weapon 14001 and creates 1 disc, preserves avatar metadata, emits 1 PlayerSyncScNotify.
    const orig_level = player.avatar(@fromBackingInt(1011)).?.level;
    const orig_talents = player.avatar(@fromBackingInt(1011)).?.talents;
    const initial_weapons = player.weapons.items.len;
    var dirty = false;
    const o1 = try apply(a, &assets, .{ .player = &player, .allocator = a_gpa, .needs_save = &dirty }, reparsed);
    try std.testing.expect(dirty);
    try std.testing.expectEqual(@as(usize, 1), o1.result.outgoing.items.len);
    try std.testing.expectEqual(@as(usize, 1), o1.counts.created);
    try std.testing.expectEqual(@as(usize, 1), o1.counts.reused);
    try std.testing.expectEqual(initial_weapons, player.weapons.items.len);
    try std.testing.expectEqual(@as(usize, 1), player.equipment.items.len);
    try std.testing.expectEqual(orig_level, player.avatar(@fromBackingInt(1011)).?.level);
    try std.testing.expectEqual(orig_talents, player.avatar(@fromBackingInt(1011)).?.talents);

    // 3. Second identical apply is strictly idempotent (zero creates, zero reuses, dirty untouched).
    dirty = false;
    const o2 = try apply(a, &assets, .{ .player = &player, .allocator = a_gpa, .needs_save = &dirty }, reparsed);
    try std.testing.expect(!dirty);
    try std.testing.expectEqual(@as(usize, 0), o2.result.outgoing.items.len);
    try std.testing.expectEqual(@as(usize, 2), o2.counts.kept);
    try std.testing.expectEqual(@as(usize, 0), o2.counts.created);
    try std.testing.expectEqual(@as(usize, 0), o2.counts.reused);

    // 4. Applying same loadout to avatar 1021 must NOT steal avatar 1011's equipped gear.
    const spec_1021: Spec = .{ .avatars = &.{.{
        .id = 1021,
        .weapon = spec.avatars[0].weapon,
        .discs = spec.avatars[0].discs,
    }} };
    const o3 = try apply(a, &assets, .{ .player = &player, .allocator = a_gpa, .needs_save = &dirty }, spec_1021);
    try std.testing.expectEqual(@as(usize, 2), o3.counts.created);
    try std.testing.expect(player.avatar(@fromBackingInt(1011)).?.weapon_uid != player.avatar(@fromBackingInt(1021)).?.weapon_uid);

    // 5. Unequip 1021, mark its disc trashed, lock 1011's disc after unequipping:
    //    Re-applying to 1021 MUST skip trashed disc and reuse locked idle disc!
    const disc_1011_uid = player.avatar(@fromBackingInt(1011)).?.equipment.one.get().?;
    const disc_1021_uid = player.avatar(@fromBackingInt(1021)).?.equipment.one.get().?;
    for (player.equipment.items) |*item| {
        if (item.uid == disc_1011_uid) item.locked = true;
        if (item.uid == disc_1021_uid) item.trashed = true;
    }
    _ = try apply(a, &assets, .{ .player = &player, .allocator = a_gpa, .needs_save = &dirty }, .{ .avatars = &.{
        .{ .id = 1011 },
        .{ .id = 1021 },
    } });
    // Re-apply with substats in REVERSED order -> must still match & reuse locked idle disc!
    const rev_props = [_]Player.Equipment.Property{
        .{ .key = 11103, .base_value = 550, .add_value = 1 },
        .{ .key = 20103, .base_value = 240, .add_value = 2 },
        .{ .key = 12103, .base_value = 19, .add_value = 3 },
    };
    const o_reuse = try apply(a, &assets, .{ .player = &player, .allocator = a_gpa, .needs_save = &dirty }, .{ .avatars = &.{.{
        .id = 1021,
        .discs = &.{.{ .slot = 1, .id = 31041, .level = 15, .star = 5, .properties = &rev_props }},
    }} });
    try std.testing.expectEqual(@as(usize, 1), o_reuse.counts.reused);
    try std.testing.expectEqual(@as(usize, 0), o_reuse.counts.created);
    try std.testing.expectEqual(disc_1011_uid, player.avatar(@fromBackingInt(1021)).?.equipment.one.get().?);

    // 6. Invalid disc property pool, slot mismatch, duplicate sub, and excess rolls are rejected.
    const bad_main = [_]Player.Equipment.Property{.{ .key = 20103, .base_value = 600, .add_value = 1 }}; // CRIT Rate invalid on slot 1
    try std.testing.expectError(error.InvalidDiscProperty, validateDiscSpec(&assets, .{ .slot = 1, .id = 31041, .level = 15, .star = 5, .properties = &bad_main }));
    try std.testing.expectError(error.DiscSlotMismatch, validateDiscSpec(&assets, .{ .slot = 2, .id = 31041, .level = 15, .star = 5, .properties = &rev_props }));
    const dup_sub = [_]Player.Equipment.Property{
        .{ .key = 11103, .base_value = 550, .add_value = 1 },
        .{ .key = 12103, .base_value = 19, .add_value = 1 },
        .{ .key = 12103, .base_value = 19, .add_value = 1 },
    };
    try std.testing.expectError(error.DuplicateDiscProperty, validateDiscSpec(&assets, .{ .slot = 1, .id = 31041, .level = 15, .star = 5, .properties = &dup_sub }));
    const too_many_rolls = [_]Player.Equipment.Property{
        .{ .key = 11103, .base_value = 550, .add_value = 1 },
        .{ .key = 12103, .base_value = 19, .add_value = 7 },
    };
    try std.testing.expectError(error.TooManyDiscUpgrades, validateDiscSpec(&assets, .{ .slot = 1, .id = 31041, .level = 15, .star = 5, .properties = &too_many_rolls }));

    // 7. BattleLoadoutSnapshot captures current gear and exports re-importable `.zon`.
    const snap = BattleLoadoutSnapshot.captureFromPlayer(&player, &.{1021});
    var snap_buf: std.Io.Writer.Allocating = .init(a_gpa);
    defer snap_buf.deinit();
    try snap.stringifyZon(a_gpa, &snap_buf.writer);
    const snap_spec = try parse(a_gpa, a, snap_buf.written());
    try std.testing.expectEqual(@as(u32, 1021), snap_spec.avatars[0].id);
    try std.testing.expectEqual(@as(usize, 1), snap_spec.avatars[0].discs.len);

    // 8. OOM during owner reservation leaves player state unchanged.
    var fresh = try Player.initNew(a_gpa, &assets, @fromBackingInt(@as(u32, 2)));
    defer fresh.deinit(a_gpa);
    var failing = std.testing.FailingAllocator.init(a_gpa, .{ .fail_index = 0, .resize_fail_index = 0 });
    var oom_dirty = false;
    const before_len = fresh.equipment.items.len;
    try std.testing.expectError(error.OutOfMemory, apply(a, &assets, .{ .player = &fresh, .allocator = failing.allocator(), .needs_save = &oom_dirty }, .{ .avatars = &.{.{
        .id = 1031,
        .discs = &.{.{ .slot = 1, .id = 31041, .level = 15, .star = 5, .properties = &rev_props }},
    }} }));
    try std.testing.expect(!oom_dirty);
    try std.testing.expectEqual(before_len, fresh.equipment.items.len);
}

test "loadout rejects invalid ZON grammar, shapes, disc rarity level caps, weapon bounds and full inventory" {
    const a_gpa = std.testing.allocator;
    var dir = try std.Io.Dir.cwd().openDir(std.testing.io, "assets/phlegon", .{});
    defer dir.close(std.testing.io);
    var assets = try Assets.load(a_gpa, std.testing.io, dir);
    defer assets.deinit();

    var player = try Player.initNew(a_gpa, &assets, @fromBackingInt(@as(u32, 3)));
    defer player.deinit(a_gpa);

    var arena_state: std.heap.ArenaAllocator = .init(a_gpa);
    defer arena_state.deinit();
    const a = arena_state.allocator();

    // Version mismatches.
    try std.testing.expectError(error.UnsupportedLoadoutVersion, parse(a_gpa, a, ".{ .version = 0, .avatars = .{ .{ .id = 1011 } } }"));
    try std.testing.expectError(error.UnsupportedLoadoutVersion, parse(a_gpa, a, ".{ .version = 2, .avatars = .{ .{ .id = 1011 } } }"));

    // Shape violations: empty avatars, >6 avatars, avatar id 0, duplicate avatar, >6 discs, slot 0/7, duplicate slot.
    try std.testing.expectError(error.InvalidLoadout, parse(a_gpa, a, ".{ .version = 1, .avatars = .{} }"));
    try std.testing.expectError(error.InvalidLoadout, parse(a_gpa, a, ".{ .version = 1, .avatars = .{ .{ .id = 1011 }, .{ .id = 1021 }, .{ .id = 1031 }, .{ .id = 1041 }, .{ .id = 1051 }, .{ .id = 1061 }, .{ .id = 1071 } } }"));
    try std.testing.expectError(error.InvalidLoadout, parse(a_gpa, a, ".{ .version = 1, .avatars = .{ .{ .id = 0 } } }"));
    try std.testing.expectError(error.DuplicateAvatar, parse(a_gpa, a, ".{ .version = 1, .avatars = .{ .{ .id = 1011 }, .{ .id = 1011 } } }"));
    try std.testing.expectError(error.InvalidDiscSlot, parse(a_gpa, a, ".{ .version = 1, .avatars = .{ .{ .id = 1011, .discs = .{ .{ .slot = 0, .id = 31041, .level = 0, .star = 0, .properties = .{} } } } } }"));
    try std.testing.expectError(error.InvalidDiscSlot, parse(a_gpa, a, ".{ .version = 1, .avatars = .{ .{ .id = 1011, .discs = .{ .{ .slot = 7, .id = 31041, .level = 0, .star = 0, .properties = .{} } } } } }"));
    try std.testing.expectError(error.DuplicateDiscSlot, parse(a_gpa, a, ".{ .version = 1, .avatars = .{ .{ .id = 1011, .discs = .{ .{ .slot = 1, .id = 31041, .level = 0, .star = 0, .properties = .{} }, .{ .slot = 1, .id = 31041, .level = 0, .star = 0, .properties = .{} } } } } }"));
    try std.testing.expectError(error.InvalidLoadout, parse(a_gpa, a, ".{ .version = 1, .avatars = .{ .{ .id = 1011, .discs = .{ .{ .slot = 1, .id = 31041, .level = 0, .star = 0, .properties = .{} }, .{ .slot = 2, .id = 31042, .level = 0, .star = 0, .properties = .{} }, .{ .slot = 3, .id = 31043, .level = 0, .star = 0, .properties = .{} }, .{ .slot = 4, .id = 31044, .level = 0, .star = 0, .properties = .{} }, .{ .slot = 5, .id = 31045, .level = 0, .star = 0, .properties = .{} }, .{ .slot = 6, .id = 31046, .level = 0, .star = 0, .properties = .{} }, .{ .slot = 1, .id = 31041, .level = 0, .star = 0, .properties = .{} } } } } }"));

    // Grammar, unknown fields, truncated input, embedded NUL, negative and integer overflow.
    for ([_][]const u8{
        ".{ .version = 1, .unknown_field = 1, .avatars = .{ .{ .id = 1011 } } }",
        ".{ .version = 1, .avatars = .{ .{ .id = 1011",
        ".{ .version = 1, \x00 .avatars = .{ .{ .id = 1011 } } }",
        ".{ .version = 1, .avatars = .{ .{ .id = -1 } } }",
        ".{ .version = 1, .avatars = .{ .{ .id = 4294967296 } } }",
        ".{ .version = 1, .avatars = .{ .{ .id = 1011, .weapon = .{ .id = 14001, .level = 256, .star = 5, .refine = 5 } } } }",
    }) |bad_src| {
        try std.testing.expectError(error.ParseZon, parse(a_gpa, a, bad_src));
    }

    // Unowned avatar rejected by plan().
    try std.testing.expectError(error.AvatarNotOwned, plan(a, &player, &assets, .{ .avatars = &.{.{ .id = 999999 }} }));

    // B-rank (rarity 2, max_level=9) and A-rank (rarity 3, max_level=12) disc level caps.
    const slot1_main = [_]Player.Equipment.Property{.{ .key = 11103, .base_value = 550, .add_value = 1 }};
    try validateDiscSpec(&assets, .{ .slot = 1, .id = 31021, .level = 9, .star = 2, .properties = &slot1_main });
    try std.testing.expectError(error.InvalidItem, validateDiscSpec(&assets, .{ .slot = 1, .id = 31021, .level = 10, .star = 2, .properties = &slot1_main }));
    try std.testing.expectError(error.InvalidItem, validateDiscSpec(&assets, .{ .slot = 1, .id = 31021, .level = 15, .star = 2, .properties = &slot1_main }));
    try validateDiscSpec(&assets, .{ .slot = 1, .id = 31031, .level = 12, .star = 3, .properties = &slot1_main });
    try std.testing.expectError(error.InvalidItem, validateDiscSpec(&assets, .{ .slot = 1, .id = 31031, .level = 13, .star = 3, .properties = &slot1_main }));
    try std.testing.expectError(error.InvalidItem, validateDiscSpec(&assets, .{ .slot = 1, .id = 31031, .level = 15, .star = 3, .properties = &slot1_main }));

    // Disc property count (0 and 6), add_value == 0, and sub matching main property key.
    try std.testing.expectError(error.InvalidItem, validateDiscSpec(&assets, .{ .slot = 1, .id = 31041, .level = 15, .star = 5, .properties = &.{} }));
    const six_props = [_]Player.Equipment.Property{
        .{ .key = 11103, .base_value = 550, .add_value = 1 },
        .{ .key = 12103, .base_value = 19, .add_value = 1 },
        .{ .key = 20103, .base_value = 240, .add_value = 1 },
        .{ .key = 21103, .base_value = 480, .add_value = 1 },
        .{ .key = 12102, .base_value = 300, .add_value = 1 },
        .{ .key = 13103, .base_value = 15, .add_value = 1 },
    };
    try std.testing.expectError(error.InvalidItem, validateDiscSpec(&assets, .{ .slot = 1, .id = 31041, .level = 15, .star = 5, .properties = &six_props }));
    const zero_add = [_]Player.Equipment.Property{
        .{ .key = 11103, .base_value = 550, .add_value = 1 },
        .{ .key = 12103, .base_value = 19, .add_value = 0 },
    };
    try std.testing.expectError(error.InvalidDiscProperty, validateDiscSpec(&assets, .{ .slot = 1, .id = 31041, .level = 15, .star = 5, .properties = &zero_add }));
    const sub_dup_main = [_]Player.Equipment.Property{
        .{ .key = 11103, .base_value = 550, .add_value = 1 },
        .{ .key = 11103, .base_value = 112, .add_value = 1 },
    };
    try std.testing.expectError(error.DuplicateDiscProperty, validateDiscSpec(&assets, .{ .slot = 1, .id = 31041, .level = 15, .star = 5, .properties = &sub_dup_main }));

    // Weapon bounds.
    try std.testing.expectError(error.InvalidItem, validateWeaponSpec(&assets, .{ .id = 14001, .level = 61, .star = 5, .refine = 5 }));
    try std.testing.expectError(error.InvalidItem, validateWeaponSpec(&assets, .{ .id = 14001, .level = 60, .star = 6, .refine = 5 }));
    try std.testing.expectError(error.InvalidItem, validateWeaponSpec(&assets, .{ .id = 14001, .level = 60, .star = 5, .refine = 6 }));
    try std.testing.expectError(error.InvalidItem, validateWeaponSpec(&assets, .{ .id = 14001, .level = 60, .star = 5, .refine = 0 }));

    // Full disc inventory rejects creating a new disc without modifying player state.
    try player.equipment.ensureTotalCapacity(a_gpa, disc_capacity);
    for (0..disc_capacity) |i| {
        var d: Player.Equipment = .{
            .uid = @fromBackingInt(disc_uid_base + @as(u32, @intCast(i))),
            .id = @fromBackingInt(31042),
            .level = 15,
            .star = 5,
        };
        try d.properties.append(.{ .key = 12103, .base_value = 316, .add_value = 1 });
        player.equipment.appendAssumeCapacity(d);
    }
    var dirty = false;
    try std.testing.expectError(error.InventoryFull, apply(a, &assets, .{ .player = &player, .allocator = a_gpa, .needs_save = &dirty }, .{ .avatars = &.{.{
        .id = 1011,
        .discs = &.{.{ .slot = 1, .id = 31041, .level = 15, .star = 5, .properties = &slot1_main }},
    }} }));
    try std.testing.expect(!dirty);
    try std.testing.expectEqual(disc_capacity, player.equipment.items.len);
}

fn applyOomCase(failing_alloc: Allocator, assets: *const Assets, inject_owner: bool) !void {
    const backing = std.testing.allocator;
    var player = try Player.initNew(backing, assets, @fromBackingInt(@as(u32, 4)));
    defer player.deinit(backing);

    // Clear idle weapons so apply must allocate both a new weapon and a new disc.
    player.weapons.clearAndFree(backing);
    player.equipment.clearAndFree(backing);

    const slot1_props = [_]Player.Equipment.Property{
        .{ .key = 11103, .base_value = 550, .add_value = 1 },
        .{ .key = 12103, .base_value = 19, .add_value = 2 },
    };
    const spec: Spec = .{ .avatars = &.{.{
        .id = 1011,
        .weapon = .{ .id = 14001, .level = 60, .star = 5, .refine = 5 },
        .discs = &.{.{ .slot = 1, .id = 31041, .level = 15, .star = 5, .properties = &slot1_props }},
    }} };

    var arena_state: std.heap.ArenaAllocator = .init(if (inject_owner) backing else failing_alloc);
    defer arena_state.deinit();
    var dirty = false;
    const owner = if (inject_owner) failing_alloc else backing;
    defer if (inject_owner) {
        player.weapons.deinit(owner);
        player.equipment.deinit(owner);
        player.weapons = .empty;
        player.equipment = .empty;
    };
    const outcome = apply(arena_state.allocator(), assets, .{ .player = &player, .allocator = owner, .needs_save = &dirty }, spec) catch |err| {
        try std.testing.expect(!dirty);
        try std.testing.expectEqual(@as(usize, 0), player.weapons.items.len);
        try std.testing.expectEqual(@as(usize, 0), player.equipment.items.len);
        try std.testing.expectEqual(Player.WeaponRef.none, player.avatar(@fromBackingInt(1011)).?.weapon_uid);
        try std.testing.expectEqual(Player.DiscRef.none, player.avatar(@fromBackingInt(1011)).?.equipment.one);
        return err;
    };
    try std.testing.expect(dirty);
    try std.testing.expectEqual(@as(usize, 2), outcome.counts.created);
    try std.testing.expectEqual(@as(usize, 1), player.weapons.items.len);
    try std.testing.expectEqual(@as(usize, 1), player.equipment.items.len);
}

test "loadout apply rolls back atomically across all arena and owner allocation failures" {
    const a_gpa = std.testing.allocator;
    var dir = try std.Io.Dir.cwd().openDir(std.testing.io, "assets/phlegon", .{});
    defer dir.close(std.testing.io);
    var assets = try Assets.load(a_gpa, std.testing.io, dir);
    defer assets.deinit();

    try std.testing.checkAllAllocationFailures(a_gpa, applyOomCase, .{ &assets, false });
    try std.testing.checkAllAllocationFailures(a_gpa, applyOomCase, .{ &assets, true });
}

test "loadout parse enforces 128 KiB limit and rejects malformed syntax/duplicate slots/affixes without mutating player" {
    const a_gpa = std.testing.allocator;
    var dir = try std.Io.Dir.cwd().openDir(std.testing.io, "assets/phlegon", .{});
    defer dir.close(std.testing.io);
    var assets = try Assets.load(a_gpa, std.testing.io, dir);
    defer assets.deinit();

    var arena_state: std.heap.ArenaAllocator = .init(a_gpa);
    defer arena_state.deinit();
    const a = arena_state.allocator();

    // 1. Exact 128 KiB (padded with spaces) succeeds; 128 KiB + 1 fails with SourceTooLarge before allocating.
    const prefix = ".{ .version = 1, .avatars = .{ .{ .id = 1011 } } }";
    const exact = try a_gpa.alloc(u8, max_source_bytes);
    defer a_gpa.free(exact);
    @memset(exact, ' ');
    @memcpy(exact[0..prefix.len], prefix);
    const ok_spec = try parse(a_gpa, a, exact);
    try std.testing.expectEqual(@as(u32, 1011), ok_spec.avatars[0].id);

    const oversized = try a_gpa.alloc(u8, max_source_bytes + 1);
    defer a_gpa.free(oversized);
    @memset(oversized, ' ');
    @memcpy(oversized[0..prefix.len], prefix);
    var zero_alloc = std.testing.FailingAllocator.init(a_gpa, .{ .fail_index = 0 });
    try std.testing.expectError(error.SourceTooLarge, parse(zero_alloc.allocator(), zero_alloc.allocator(), oversized));
    var diag: std.zon.parse.Diagnostics = undefined;
    try std.testing.expectError(error.SourceTooLarge, parseWithDiagnostics(zero_alloc.allocator(), zero_alloc.allocator(), oversized, &diag));

    // 2. Malformed ZON syntax matrix.
    for ([_][]const u8{
        "",
        "not zon",
        ".{ .version = 1, .avatars = .{ .{ .id = 1011 } } } trailing",
        ".{ .version = \"1\", .avatars = .{ .{ .id = 1011 } } }",
        ".{ .version = 1, .avatars = .{ .{ .id = 1011.5 } } }",
        ".{ .version = 1 }",
        ".{ .version = 1, .avatars = .{ .{ .id = 1011, .weapon = 123 } } }",
        ".{ .version = 1, .avatars = .{ .{ .id = 1011, .discs = .{ .{ .slot = -1, .id = 31041, .level = 15, .star = 5, .properties = .{} } } } } }",
    }) |bad_zon| {
        try std.testing.expectError(error.ParseZon, parse(a_gpa, a, bad_zon));
    }

    // 3. Full parse -> apply with non-adjacent duplicate affixes leaves player completely untouched.
    var player = try Player.initNew(a_gpa, &assets, @fromBackingInt(@as(u32, 5)));
    defer player.deinit(a_gpa);
    const before_weapons = player.weapons.items.len;
    const before_discs = player.equipment.items.len;
    const before_wuid = player.avatar(@fromBackingInt(1011)).?.weapon_uid;

    const dup_affix_zon =
        \\.{
        \\    .version = 1,
        \\    .avatars = .{
        \\        .{
        \\            .id = 1011,
        \\            .weapon = .{ .id = 14001, .level = 60, .star = 5, .refine = 5 },
        \\            .discs = .{
        \\                .{
        \\                    .slot = 1,
        \\                    .id = 31041,
        \\                    .level = 15,
        \\                    .star = 5,
        \\                    .properties = .{
        \\                        .{ .key = 11103, .base_value = 550, .add_value = 1 },
        \\                        .{ .key = 12103, .base_value = 19, .add_value = 1 },
        \\                        .{ .key = 20103, .base_value = 240, .add_value = 1 },
        \\                        .{ .key = 12103, .base_value = 19, .add_value = 2 },
        \\                    },
        \\                },
        \\            },
        \\        },
        \\    },
        \\}
    ;
    const parsed_dup = try parse(a_gpa, a, dup_affix_zon);
    var dirty = false;
    try std.testing.expectError(error.DuplicateDiscProperty, apply(a, &assets, .{ .player = &player, .allocator = a_gpa, .needs_save = &dirty }, parsed_dup));
    try std.testing.expect(!dirty);
    try std.testing.expectEqual(before_weapons, player.weapons.items.len);
    try std.testing.expectEqual(before_discs, player.equipment.items.len);
    try std.testing.expectEqual(before_wuid, player.avatar(@fromBackingInt(1011)).?.weapon_uid);

    // 4. Missing EquipmentSlotRule for a disc's rarity/slot rejects explicitly instead of skipping validation.
    var no_rules_assets = assets;
    no_rules_assets.equipment_slot_rules = &.{};
    const slot1_main = [_]Player.Equipment.Property{.{ .key = 11103, .base_value = 550, .add_value = 1 }};
    try std.testing.expectError(error.InvalidItem, validateDiscSpec(&no_rules_assets, .{
        .slot = 1,
        .id = 31041,
        .level = 15,
        .star = 5,
        .properties = &slot1_main,
    }));
}

fn multiAvatarApplyOomCase(failing_alloc: Allocator, assets: *const Assets, inject_owner: bool) !void {
    const backing = std.testing.allocator;
    var player = try Player.initNew(backing, assets, @fromBackingInt(@as(u32, 6)));
    defer player.deinit(backing);

    const slot1_a = [_]Player.Equipment.Property{
        .{ .key = 11103, .base_value = 550, .add_value = 1 },
        .{ .key = 12103, .base_value = 19, .add_value = 2 },
    };
    const slot2_b = [_]Player.Equipment.Property{
        .{ .key = 12103, .base_value = 316, .add_value = 1 },
        .{ .key = 20103, .base_value = 240, .add_value = 2 },
    };

    // Seed pre-existing gear across 1011, 1021, 1031 (plus idle items) so the next apply
    // exercises keep + reuse + create + unequip simultaneously.
    var setup_arena: std.heap.ArenaAllocator = .init(backing);
    defer setup_arena.deinit();
    var setup_dirty = false;
    _ = try apply(setup_arena.allocator(), assets, .{ .player = &player, .allocator = backing, .needs_save = &setup_dirty }, .{ .avatars = &.{
        .{
            .id = 1011,
            .weapon = .{ .id = 14001, .level = 60, .star = 5, .refine = 5 },
            .discs = &.{.{ .slot = 1, .id = 31041, .level = 15, .star = 5, .properties = &slot1_a }},
        },
        .{
            .id = 1021,
            .discs = &.{.{ .slot = 2, .id = 31042, .level = 15, .star = 5, .properties = &slot2_b }},
        },
    } });
    // Unequip 1021's slot-2 disc so it becomes idle reusable, while 1011 keeps its gear.
    _ = try apply(setup_arena.allocator(), assets, .{ .player = &player, .allocator = backing, .needs_save = &setup_dirty }, .{ .avatars = &.{
        .{ .id = 1021 },
    } });

    // Move weapons/equipment backing arrays to the owner allocator when testing owner OOM so
    // ensureUnusedCapacity routes through failing_alloc cleanly without allocator mismatch.
    const owner = if (inject_owner) failing_alloc else backing;
    var owner_owns_lists = false;
    defer if (owner_owns_lists) {
        player.weapons.deinit(owner);
        player.equipment.deinit(owner);
        player.weapons = .empty;
        player.equipment = .empty;
    };
    if (inject_owner) {
        const w_copy = try backing.dupe(Player.Weapon, player.weapons.items);
        defer backing.free(w_copy);
        const d_copy = try backing.dupe(Player.Equipment, player.equipment.items);
        defer backing.free(d_copy);
        player.weapons.deinit(backing);
        player.equipment.deinit(backing);
        player.weapons = .empty;
        player.equipment = .empty;
        owner_owns_lists = true;
        try player.weapons.ensureTotalCapacityPrecise(owner, w_copy.len);
        player.weapons.appendSliceAssumeCapacity(w_copy);
        try player.equipment.ensureTotalCapacityPrecise(owner, d_copy.len);
        player.equipment.appendSliceAssumeCapacity(d_copy);
    }

    const pre_w_len = player.weapons.items.len;
    const pre_d_len = player.equipment.items.len;
    const pre_1011 = player.avatar(@fromBackingInt(1011)).?.*;
    const pre_1021 = player.avatar(@fromBackingInt(1021)).?.*;
    const pre_1031 = player.avatar(@fromBackingInt(1031)).?.*;

    // Spec: 1011 keeps weapon + unequips slot 1 + reuses idle slot 2;
    // 1021 creates new weapon (level 50 not in starter pool);
    // 1031 creates new slot 1 disc.
    const target_spec: Spec = .{ .avatars = &.{
        .{
            .id = 1011,
            .weapon = .{ .id = 14001, .level = 60, .star = 5, .refine = 5 },
            .discs = &.{.{ .slot = 2, .id = 31042, .level = 15, .star = 5, .properties = &slot2_b }},
        },
        .{
            .id = 1021,
            .weapon = .{ .id = 14001, .level = 50, .star = 5, .refine = 5 },
        },
        .{
            .id = 1031,
            .discs = &.{.{ .slot = 1, .id = 31041, .level = 15, .star = 5, .properties = &slot1_a }},
        },
    } };

    var work_arena: std.heap.ArenaAllocator = .init(if (inject_owner) backing else failing_alloc);
    defer work_arena.deinit();
    var dirty = false;
    const outcome = apply(work_arena.allocator(), assets, .{ .player = &player, .allocator = owner, .needs_save = &dirty }, target_spec) catch |err| {
        try std.testing.expect(!dirty);
        try std.testing.expectEqual(pre_w_len, player.weapons.items.len);
        try std.testing.expectEqual(pre_d_len, player.equipment.items.len);
        try std.testing.expectEqual(pre_1011.weapon_uid, player.avatar(@fromBackingInt(1011)).?.weapon_uid);
        try std.testing.expectEqualDeep(pre_1011.equipment, player.avatar(@fromBackingInt(1011)).?.equipment);
        try std.testing.expectEqual(pre_1021.weapon_uid, player.avatar(@fromBackingInt(1021)).?.weapon_uid);
        try std.testing.expectEqualDeep(pre_1021.equipment, player.avatar(@fromBackingInt(1021)).?.equipment);
        try std.testing.expectEqual(pre_1031.weapon_uid, player.avatar(@fromBackingInt(1031)).?.weapon_uid);
        try std.testing.expectEqualDeep(pre_1031.equipment, player.avatar(@fromBackingInt(1031)).?.equipment);
        return err;
    };
    try std.testing.expect(dirty);
    try std.testing.expectEqual(@as(usize, 1), outcome.counts.kept);
    try std.testing.expectEqual(@as(usize, 1), outcome.counts.reused);
    try std.testing.expectEqual(@as(usize, 2), outcome.counts.created);
    try std.testing.expectEqual(@as(usize, 1), outcome.counts.unequipped);
    try std.testing.expectEqual(pre_w_len + 1, player.weapons.items.len);
    try std.testing.expectEqual(pre_d_len + 1, player.equipment.items.len);
}

fn parsePlanExportOomCase(allocator: Allocator, assets: *const Assets, player: *const Player, source: []const u8) !void {
    var arena_state: std.heap.ArenaAllocator = .init(allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();

    const spec = try parse(allocator, a, source);
    const planned = try plan(a, player, assets, spec);
    try std.testing.expectEqual(@as(usize, 1), planned.avatars.len);

    const exported = try exportFromPlayer(a, player, &.{1011});
    var buf: std.Io.Writer.Allocating = .init(allocator);
    defer buf.deinit();
    stringify(&buf.writer, exported) catch return error.OutOfMemory;

    const snap = BattleLoadoutSnapshot.captureFromPlayer(player, &.{1011});
    var snap_buf: std.Io.Writer.Allocating = .init(allocator);
    defer snap_buf.deinit();
    snap.stringifyZon(allocator, &snap_buf.writer) catch |err| switch (err) {
        error.WriteFailed => return error.OutOfMemory,
        else => return err,
    };
}

test "loadout multi-avatar apply, parse, plan, export, and snapshot stringify leak zero memory across all OOM points" {
    const a_gpa = std.testing.allocator;
    var dir = try std.Io.Dir.cwd().openDir(std.testing.io, "assets/phlegon", .{});
    defer dir.close(std.testing.io);
    var assets = try Assets.load(a_gpa, std.testing.io, dir);
    defer assets.deinit();

    try std.testing.checkAllAllocationFailures(a_gpa, multiAvatarApplyOomCase, .{ &assets, false });
    try std.testing.checkAllAllocationFailures(a_gpa, multiAvatarApplyOomCase, .{ &assets, true });

    var player = try Player.initNew(a_gpa, &assets, @fromBackingInt(@as(u32, 7)));
    defer player.deinit(a_gpa);
    const sample_src =
        \\.{
        \\    .version = 1,
        \\    .avatars = .{
        \\        .{
        \\            .id = 1011,
        \\            .weapon = .{ .id = 14001, .level = 60, .star = 5, .refine = 5 },
        \\            .discs = .{
        \\                .{
        \\                    .slot = 1,
        \\                    .id = 31041,
        \\                    .level = 15,
        \\                    .star = 5,
        \\                    .properties = .{
        \\                        .{ .key = 11103, .base_value = 550, .add_value = 1 },
        \\                    },
        \\                },
        \\            },
        \\        },
        \\    },
        \\}
    ;
    try std.testing.checkAllAllocationFailures(a_gpa, parsePlanExportOomCase, .{ &assets, &player, sample_src });
}
