// SPDX-License-Identifier: AGPL-3.0-only

//! Safe one-click idle Drive Disc cleanup with read-only preview and atomic
//! server-side commit using the same deletion sync wire format as EquipDecomposeCsReq.

const std = @import("std");
const Assets = @import("assets.zig");
const Player = @import("player.zig");
const Admin = @import("admin.zig");
const Messages = @import("messages.zig");
const Allocator = std.mem.Allocator;

pub const max_sync_delete_batch: usize = 256;

pub const Mode = enum {
    trashed,
    unequipped_unlocked,
};

pub const Preview = struct {
    total: usize = 0,
    delete_count: usize = 0,
    equipped_kept: usize = 0,
    locked_kept: usize = 0,
    other_kept: usize = 0,
};

pub const ApplyOutcome = struct {
    result: Messages.Result = .{},
    preview: Preview = .{},
    deleted_count: usize = 0,
};

const EquippedSet = struct {
    buf: [1024]u32 = undefined,
    len: usize = 0,
    overflow: bool = false,
    avatars: []const Player.Avatar,

    fn init(avatars: []const Player.Avatar) EquippedSet {
        var self: EquippedSet = .{ .avatars = avatars };
        for (avatars) |av| {
            for (av.equipment.values()) |ref| {
                if (ref.get()) |uid| {
                    if (self.len < self.buf.len) {
                        self.buf[self.len] = @backingInt(uid);
                        self.len += 1;
                    } else {
                        self.overflow = true;
                        return self;
                    }
                }
            }
        }
        return self;
    }

    fn contains(self: *const EquippedSet, uid: Player.DiscUid) bool {
        const raw = @backingInt(uid);
        if (!self.overflow) {
            return std.mem.indexOfScalar(u32, self.buf[0..self.len], raw) != null;
        }
        for (self.avatars) |av| {
            for (av.equipment.values()) |ref| {
                if (ref.get() == uid) return true;
            }
        }
        return false;
    }
};

const Classification = enum {
    delete,
    equipped_kept,
    locked_kept,
    other_kept,
};

fn classifyDisc(equipped: *const EquippedSet, disc: anytype, mode: Mode) Classification {
    // Hard invariants: never delete equipped or locked discs, even if trashed == true.
    if (equipped.contains(disc.uid)) return .equipped_kept;
    if (disc.locked) return .locked_kept;
    return switch (mode) {
        .trashed => if (disc.trashed) .delete else .other_kept,
        .unequipped_unlocked => .delete,
    };
}

fn previewGeneric(avatars: []const Player.Avatar, discs: anytype, mode: Mode) Preview {
    const equipped = EquippedSet.init(avatars);
    var out: Preview = .{ .total = discs.len };
    for (discs) |disc| {
        switch (classifyDisc(&equipped, disc, mode)) {
            .delete => out.delete_count += 1,
            .equipped_kept => out.equipped_kept += 1,
            .locked_kept => out.locked_kept += 1,
            .other_kept => out.other_kept += 1,
        }
    }
    return out;
}

/// Pure read-only preview over a live Player without allocating.
pub fn previewPlayer(player: *const Player, mode: Mode) Preview {
    return previewGeneric(player.avatars.items, player.equipment.items, mode);
}

/// Pure read-only preview over a PlayerView (or any struct exposing `.avatars` and `.equipment`).
pub fn previewView(view: anytype, mode: Mode) Preview {
    return previewGeneric(view.avatars, view.equipment, mode);
}

/// Recomputes candidate Drive Discs on the live Player, pre-serializes the deletion
/// `PlayerSyncScNotify` matching `EquipDecomposeCsReq` (`del_ids_{1,5,7,14,15}`),
/// and only then removes them atomically. Deleting zero discs is a clean no-op.
pub fn apply(arena: Allocator, assets: *const Assets, target: Player.Edit, mode: Mode) !ApplyOutcome {
    const player = target.player;
    const equipped = EquippedSet.init(player.avatars.items);
    const items = player.equipment.items;

    var prev: Preview = .{ .total = items.len };
    const remove_mask = try arena.alloc(bool, items.len);
    var del_uids: std.ArrayList(u32) = .empty;
    for (items, remove_mask) |disc, *remove_slot| {
        switch (classifyDisc(&equipped, disc, mode)) {
            .delete => {
                prev.delete_count += 1;
                remove_slot.* = true;
                try del_uids.append(arena, @backingInt(disc.uid));
            },
            .equipped_kept => {
                prev.equipped_kept += 1;
                remove_slot.* = false;
            },
            .locked_kept => {
                prev.locked_kept += 1;
                remove_slot.* = false;
            },
            .other_kept => {
                prev.other_kept += 1;
                remove_slot.* = false;
            },
        }
    }

    if (del_uids.items.len == 0) {
        return .{ .result = .{}, .preview = prev, .deleted_count = 0 };
    }

    // Serialize deletion sync packets in bounded batches (<= 256 UIDs each, matching
    // KCP message budget and client decompose batch expectations) before mutating state.
    var result: Messages.Result = .{};
    var offset: usize = 0;
    while (offset < del_uids.items.len) {
        const end = @min(offset + max_sync_delete_batch, del_uids.items.len);
        var sync: Messages.SyncBuilder = .{};
        try sync.setDelEquips(arena, del_uids.items[offset..end]);
        try sync.emit(arena, &result);
        offset = end;
    }

    // Point of no return: compact remaining discs in place.
    var write_idx: usize = 0;
    for (items, remove_mask) |disc, remove| {
        if (!remove) {
            items[write_idx] = disc;
            write_idx += 1;
        }
    }
    player.equipment.items.len = write_idx;
    target.needs_save.* = true;
    try player.validate(assets);
    return .{
        .result = result,
        .preview = prev,
        .deleted_count = del_uids.items.len,
    };
}

test "disc cleanup handles empty inventory, both modes, hard invariants, wire sync, hole reuse, and OOM atomicity" {
    const gpa = std.testing.allocator;
    const codec = @import("protocol").pb;
    const pb = codec.main;

    var dir = try std.Io.Dir.cwd().openDir(std.testing.io, "assets/phlegon", .{});
    defer dir.close(std.testing.io);
    var assets = try Assets.load(gpa, std.testing.io, dir);
    defer assets.deinit();

    var player = try Player.initNew(gpa, &assets, @fromBackingInt(@as(u32, 10)));
    defer player.deinit(gpa);

    var arena_state: std.heap.ArenaAllocator = .init(gpa);
    defer arena_state.deinit();
    const a = arena_state.allocator();

    // 1. Empty inventory is a clean no-op for both modes.
    for ([_]Mode{ .trashed, .unequipped_unlocked }) |mode| {
        const p = previewPlayer(&player, mode);
        try std.testing.expectEqual(@as(usize, 0), p.total);
        try std.testing.expectEqual(@as(usize, 0), p.delete_count);
        var dirty = false;
        const o = try apply(a, &assets, .{ .player = &player, .allocator = gpa, .needs_save = &dirty }, mode);
        try std.testing.expect(!dirty);
        try std.testing.expectEqual(@as(usize, 0), o.deleted_count);
        try std.testing.expectEqual(@as(usize, 0), o.result.outgoing.items.len);
    }

    // Seed 5 discs covering every state:
    // d0 (0x20000): equipped AND trashed (extreme state -> must be protected)
    // d1 (0x20001): locked (also tested with locked+trashed on preview before restoring valid state)
    // d2 (0x20002): unequipped, unlocked, trashed (deleted by both modes)
    // d3 (0x20003): unequipped, unlocked, not trashed (kept in .trashed, deleted in .unequipped_unlocked)
    // d4 (0x20004): unequipped, locked, not trashed (protected by both modes)
    const spec: Admin.DiscSpec = .{
        .id = 31041,
        .level = 15,
        .star = 5,
        .properties = &.{.{ .key = 11103, .base_value = 550, .add_value = 1 }},
    };
    var seed_dirty = false;
    _ = try Admin.apply(a, &assets, .{ .player = &player, .allocator = gpa, .needs_save = &seed_dirty }, .{
        .uid = 10,
        .operation = .{ .discs = &.{ spec, spec, spec, spec, spec } },
    });
    const d0 = player.equipment.items[0].uid;
    const d1 = player.equipment.items[1].uid;
    const d2 = player.equipment.items[2].uid;
    const d3 = player.equipment.items[3].uid;
    const d4 = player.equipment.items[4].uid;

    for (player.avatars.items) |*av| {
        if (@backingInt(av.id) == 1011) {
            av.equipment.at(.one).* = .fromUid(d0);
            break;
        }
    }
    player.equipment.items[0].trashed = true; // equipped + trashed (valid save state, must be protected)
    player.equipment.items[1].locked = true;
    player.equipment.items[1].trashed = true; // synthetic locked + trashed extreme state for preview guard check
    player.equipment.items[2].trashed = true; // unequipped + unlocked + trashed
    player.equipment.items[4].locked = true; // unequipped + locked

    const weapons_before = player.weapons.items.len;

    // 2. Preview protects equipped+trashed AND synthetic locked+trashed identically on Player and PlayerView.
    const MockView = struct {
        avatars: []const Player.Avatar,
        equipment: []const Player.Equipment,
    };
    const mock_view: MockView = .{ .avatars = player.avatars.items, .equipment = player.equipment.items };

    const pt = previewPlayer(&player, .trashed);
    try std.testing.expectEqual(pt, previewView(&mock_view, .trashed));
    try std.testing.expectEqual(@as(usize, 5), pt.total);
    try std.testing.expectEqual(@as(usize, 1), pt.delete_count);
    try std.testing.expectEqual(@as(usize, 1), pt.equipped_kept);
    try std.testing.expectEqual(@as(usize, 2), pt.locked_kept);
    try std.testing.expectEqual(@as(usize, 1), pt.other_kept);

    const pu = previewPlayer(&player, .unequipped_unlocked);
    try std.testing.expectEqual(pu, previewView(&mock_view, .unequipped_unlocked));
    try std.testing.expectEqual(@as(usize, 5), pu.total);
    try std.testing.expectEqual(@as(usize, 2), pu.delete_count);
    try std.testing.expectEqual(@as(usize, 1), pu.equipped_kept);
    try std.testing.expectEqual(@as(usize, 2), pu.locked_kept);
    try std.testing.expectEqual(@as(usize, 0), pu.other_kept);

    // Restore valid Player invariant (Player.validate rejects locked && trashed); keep d0 equipped+trashed.
    player.equipment.items[1].trashed = false;
    try player.validate(&assets);

    // 3. OOM during sync serialization leaves player state and dirty untouched.
    {
        var failing = std.testing.FailingAllocator.init(gpa, .{ .fail_index = 0, .resize_fail_index = 0 });
        var oom_dirty = false;
        try std.testing.expectError(error.OutOfMemory, apply(failing.allocator(), &assets, .{ .player = &player, .allocator = gpa, .needs_save = &oom_dirty }, .trashed));
        try std.testing.expect(!oom_dirty);
        try std.testing.expectEqual(@as(usize, 5), player.equipment.items.len);
    }

    // 4. Apply .trashed: deletes only d2 and emits del_ids_{1,5,7,14,15} matching EquipDecomposeCsReq.
    var dirty1 = false;
    const o1 = try apply(a, &assets, .{ .player = &player, .allocator = gpa, .needs_save = &dirty1 }, .trashed);
    try std.testing.expect(dirty1);
    try std.testing.expectEqual(@as(usize, 1), o1.deleted_count);
    try std.testing.expectEqual(@as(usize, 4), player.equipment.items.len);
    try std.testing.expect(player.equip(d0) != null);
    try std.testing.expect(player.equip(d1) != null);
    try std.testing.expect(player.equip(d2) == null);
    try std.testing.expect(player.equip(d3) != null);
    try std.testing.expect(player.equip(d4) != null);
    try std.testing.expectEqual(weapons_before, player.weapons.items.len);

    try std.testing.expectEqual(@as(usize, 1), o1.result.outgoing.items.len);
    const wire1 = o1.result.outgoing.items[0];
    try std.testing.expectEqual(codec.cmdId(pb.PlayerSyncScNotify).?, wire1.command);
    const sync1 = try codec.decodeBorrowed(.main, pb.PlayerSyncScNotify, a, wire1.body);
    try std.testing.expectEqualSlices(u32, &.{@backingInt(d2)}, sync1.item.?.del_ids_1.items);
    try std.testing.expectEqualSlices(u32, &.{@backingInt(d2)}, sync1.item.?.del_ids_5.items);
    try std.testing.expectEqualSlices(u32, &.{@backingInt(d2)}, sync1.item.?.del_ids_7.items);
    try std.testing.expectEqualSlices(u32, &.{@backingInt(d2)}, sync1.item.?.del_ids_14.items);
    try std.testing.expectEqualSlices(u32, &.{@backingInt(d2)}, sync1.item.?.del_ids_15.items);

    // 5. Re-running .trashed now deletes 0 and does NOT mark dirty or emit packets.
    var dirty2 = false;
    const o2 = try apply(a, &assets, .{ .player = &player, .allocator = gpa, .needs_save = &dirty2 }, .trashed);
    try std.testing.expect(!dirty2);
    try std.testing.expectEqual(@as(usize, 0), o2.deleted_count);
    try std.testing.expectEqual(@as(usize, 0), o2.result.outgoing.items.len);

    // 6. Apply .unequipped_unlocked: deletes d3, preserves equipped d0 and locked d1/d4.
    var dirty3 = false;
    const o3 = try apply(a, &assets, .{ .player = &player, .allocator = gpa, .needs_save = &dirty3 }, .unequipped_unlocked);
    try std.testing.expect(dirty3);
    try std.testing.expectEqual(@as(usize, 1), o3.deleted_count);
    try std.testing.expectEqual(@as(usize, 3), player.equipment.items.len);
    try std.testing.expect(player.equip(d0) != null);
    try std.testing.expect(player.equip(d1) != null);
    try std.testing.expect(player.equip(d3) == null);
    try std.testing.expect(player.equip(d4) != null);

    // 7. Freed UID holes (0x20002, 0x20003) are cleanly reused by Admin.allocateFreeIds.
    var free_ids = try Admin.allocateFreeIds(Admin.disc_capacity, Admin.disc_uid_base, player.equipment.items, 2);
    try std.testing.expectEqual(@as(usize, 2), free_ids.toggleFirstSet().?);
    try std.testing.expectEqual(@as(usize, 3), free_ids.toggleFirstSet().?);
    try player.validate(&assets);

    // 8. Large deletions chunk into <= max_sync_delete_batch PlayerSyncScNotify packets cleanly.
    const bulk_count = max_sync_delete_batch + 4;
    var bulk_specs: [40]Admin.DiscSpec = @splat(spec);
    var seeded: usize = 0;
    while (seeded < bulk_count) {
        const step = @min(@as(usize, 40), bulk_count - seeded);
        var bulk_dirty = false;
        _ = try Admin.apply(a, &assets, .{ .player = &player, .allocator = gpa, .needs_save = &bulk_dirty }, .{
            .uid = 10,
            .operation = .{ .discs = bulk_specs[0..step] },
        });
        seeded += step;
    }
    var chunk_dirty = false;
    const chunk_out = try apply(a, &assets, .{ .player = &player, .allocator = gpa, .needs_save = &chunk_dirty }, .unequipped_unlocked);
    try std.testing.expect(chunk_dirty);
    try std.testing.expectEqual(bulk_count, chunk_out.deleted_count);
    try std.testing.expectEqual(@as(usize, 2), chunk_out.result.outgoing.items.len);
    const chunk0 = try codec.decodeBorrowed(.main, pb.PlayerSyncScNotify, a, chunk_out.result.outgoing.items[0].body);
    const chunk1 = try codec.decodeBorrowed(.main, pb.PlayerSyncScNotify, a, chunk_out.result.outgoing.items[1].body);
    try std.testing.expectEqual(max_sync_delete_batch, chunk0.item.?.del_ids_7.items.len);
    try std.testing.expectEqual(@as(usize, 4), chunk1.item.?.del_ids_7.items.len);
    try std.testing.expectEqual(@as(usize, 3), player.equipment.items.len);
    try player.validate(&assets);
}
