const std = @import("std");
const Disc = @import("disc.zig");
const game = @import("game");
const Store = @import("store");
const codec = @import("protocol").pb;
const Property = game.Player.Equipment.Property;

test "manual S disc keeps chosen slot, stats and upgrades through sync and saved export" {
    var properties: [5]Property = undefined;
    const draft: Disc.Normal = .{
        .slot = 4,
        .main = 12102,
        .subs = .{ .{ .key = 20103, .rolls = 3 }, .{}, .{ .key = 21103, .rolls = 2 }, .{} },
    };
    const spec = try draft.build(&properties);
    const expected = [_]Property{
        .{ .key = 12102, .base_value = 750, .add_value = 1 },
        .{ .key = 20103, .base_value = 240, .add_value = 4 },
        .{ .key = 21103, .base_value = 480, .add_value = 3 },
    };
    try std.testing.expectEqualSlices(Property, &expected, spec.properties);
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const io = std.testing.io;
    const a = std.testing.allocator;
    var dir = try std.Io.Dir.cwd().openDir(io, "assets/cnbeta350", .{});
    defer dir.close(io);
    var assets = try game.Assets.load(a, io, dir);
    defer assets.deinit();
    var store = try Store.open(a, io, tmp.dir, &assets);
    defer store.deinit();
    const record = try store.createOrLogin("disc-fixture", "test-pass");
    const player = try store.ensurePlayer(record);
    var arena = std.heap.ArenaAllocator.init(a);
    defer arena.deinit();
    const result = try game.Admin.apply(arena.allocator(), &assets, record.editPlayer(), .{
        .uid = record.data.id,
        .operation = .{ .discs = &.{spec} },
    });
    try std.testing.expectEqual(1, result.outgoing.items.len);
    const message = result.outgoing.items[0];
    try std.testing.expectEqual(codec.cmdId(codec.main.PlayerSyncScNotify).?, message.command);
    var reader = std.Io.Reader.fixed(message.body);
    const sync = try codec.decode(.main, codec.main.PlayerSyncScNotify, arena.allocator(), &reader);
    const wire = sync.item.?.equip_list.items[0];
    try std.testing.expectEqual(31044, wire.id);
    try std.testing.expectEqual(12102, wire.propertys.items[0].key);
    try std.testing.expectEqual(2, wire.sub_propertys.items.len);
    try std.testing.expectEqual(3, wire.sub_propertys.items[1].add_value);
    try store.save(record);
    var output = std.Io.Writer.Allocating.init(a);
    defer output.deinit();
    try Store.exportSaved(io, tmp.dir, record.data.id, &assets, a, &output.writer);
    const Export = struct { player: struct { equipment: []const struct { id: u32, uid: u32, level: u32, star: u32, properties: []const Property } } };
    const source = try arena.allocator().dupeSentinel(u8, output.written(), 0);
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    const exported = try std.zon.parse.fromSlice(Export, .{ .gpa = a, .arena = arena.allocator(), .source = source, .ignore_unknown_fields = true, .diagnostics = &diagnostics });
    const item = exported.player.equipment[0];
    try std.testing.expectEqual(31044, item.id);
    try std.testing.expectEqual(wire.uid, item.uid);
    try std.testing.expectEqual(15, item.level);
    try std.testing.expectEqual(5, item.star);
    try std.testing.expectEqualSlices(Property, &expected, item.properties);

    var unknown = draft;
    unknown.suit = 99900;
    const missing = try unknown.build(&properties);
    try std.testing.expectError(error.UnknownTemplate, game.Admin.apply(arena.allocator(), &assets, record.editPlayer(), .{
        .uid = record.data.id,
        .operation = .{ .discs = &.{missing} },
    }));
    try std.testing.expectEqual(1, player.equipment.items.len);

    // Free mode and operation files submit the existing raw DiscSpec. A slot-1
    // percentage attack main is deliberately outside the normal slot pool.
    const free: game.Admin.DiscSpec = .{ .id = 31041, .level = 7, .star = 1, .properties = &.{.{ .key = 12102, .base_value = 755, .add_value = 2 }} };
    _ = try game.Admin.apply(arena.allocator(), &assets, record.editPlayer(), .{
        .uid = record.data.id,
        .operation = .{ .discs = &.{free} },
    });
    const custom = player.equipment.items[1];
    try std.testing.expectEqual(7, custom.level);
    try std.testing.expectEqualSlices(Property, free.properties, custom.properties.constSlice());
}

test "normal manual disc rejects incompatible and duplicate stats and more than five upgrades" {
    var props: [5]Property = undefined;
    var draft: Disc.Normal = .{};
    for ([_]u32{ 11103, 12103, 13103 }, 1..) |key, slot| {
        draft.slot = @intCast(slot);
        draft.main = key;
        try std.testing.expectEqual(key, (try draft.build(&props)).properties[0].key);
    }
    draft.slot = 0;
    try std.testing.expectError(error.InvalidSlot, draft.build(&props));
    draft.slot = 4;
    draft.main = 23203;
    try std.testing.expectError(error.InvalidMain, draft.build(&props));
    draft.main = 12102;
    draft.subs[0] = .{ .key = 12102 };
    try std.testing.expectError(error.DuplicateStat, draft.build(&props));
    draft.subs[0] = .{ .key = 31402 };
    try std.testing.expectError(error.InvalidSubstat, draft.build(&props));
    draft.subs[0] = .{ .rolls = 1 };
    try std.testing.expectError(error.InvalidSubstat, draft.build(&props));
    draft.subs[0] = .{ .key = 20103, .rolls = 3 };
    draft.subs[1] = .{ .key = 20103 };
    try std.testing.expectError(error.DuplicateStat, draft.build(&props));
    draft.subs[1] = .{ .key = 21103, .rolls = 3 };
    try std.testing.expectError(error.TooManyRolls, draft.build(&props));
    draft.subs[1] = .{};
    draft.suit = 31041;
    try std.testing.expectError(error.InvalidSuitId, draft.build(&props));
}

test "random discs support both random slots and fixed slots 1-6 with valid slot-matched stats" {
    var prng = std.Random.DefaultPrng.init(0x5a5a_1234);
    const rng = prng.random();
    var props: [5]Property = undefined;

    var seen_slots: [6]bool = @splat(false);
    for (0..64) |_| {
        const spec = try Disc.random(rng, 31000, null, &props);
        const slot: u8 = @intCast(spec.id - 31040);
        try std.testing.expect(slot >= 1 and slot <= 6);
        seen_slots[slot - 1] = true;
        try std.testing.expectEqual(@as(u8, 15), spec.level);
        try std.testing.expectEqual(@as(u8, 5), spec.star);
        try std.testing.expectEqual(@as(usize, 5), spec.properties.len);
        const main_stat = Disc.statByKey(spec.properties[0].key).?;
        try std.testing.expect(main_stat.acceptsMain(slot));
        var total_rolls: u32 = 0;
        for (spec.properties[1..], 0..) |sub, idx| {
            try std.testing.expect(sub.key != main_stat.key);
            try std.testing.expect(Disc.statByKey(sub.key).?.sub_base != 0);
            try std.testing.expect(sub.add_value >= 1);
            total_rolls += sub.add_value - 1;
            for (spec.properties[1 .. 1 + idx]) |prev| try std.testing.expect(prev.key != sub.key);
        }
        try std.testing.expect(total_rolls == 4 or total_rolls == 5);
    }
    var distinct_count: usize = 0;
    for (seen_slots) |seen| if (seen) {
        distinct_count += 1;
    };
    try std.testing.expect(distinct_count >= 4);

    for (1..7) |s| {
        const fixed: u8 = @intCast(s);
        for (0..20) |_| {
            const spec = try Disc.random(rng, 31000, fixed, &props);
            try std.testing.expectEqual(31040 + @as(u32, fixed), spec.id);
            const main_stat = Disc.statByKey(spec.properties[0].key).?;
            try std.testing.expect(main_stat.acceptsMain(fixed));
            switch (fixed) {
                1 => try std.testing.expectEqual(@as(u32, 11103), spec.properties[0].key),
                2 => try std.testing.expectEqual(@as(u32, 12103), spec.properties[0].key),
                3 => try std.testing.expectEqual(@as(u32, 13103), spec.properties[0].key),
                else => {},
            }
            var total_rolls: u32 = 0;
            for (spec.properties[1..], 0..) |sub, idx| {
                try std.testing.expect(sub.key != main_stat.key);
                try std.testing.expect(Disc.statByKey(sub.key).?.sub_base != 0);
                try std.testing.expect(sub.add_value >= 1);
                total_rolls += sub.add_value - 1;
                for (spec.properties[1 .. 1 + idx]) |prev| try std.testing.expect(prev.key != sub.key);
            }
            try std.testing.expect(total_rolls == 4 or total_rolls == 5);
        }
    }

    try std.testing.expectError(error.InvalidSlot, Disc.random(rng, 31000, 0, &props));
    try std.testing.expectError(error.InvalidSlot, Disc.random(rng, 31000, 7, &props));
    try std.testing.expectError(error.InvalidSuitId, Disc.random(rng, 31041, 1, &props));
}
