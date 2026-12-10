const std = @import("std");
const Assets = @import("assets.zig");
const Scene = @import("scene.zig");
const a = std.testing.allocator;

// Binary layouts matching Remielle Header/Action definitions for asset loader tests.
// These are not client captures and are not produced by a Pyrois binary encoder.
const objects = [_]u8{
    1,  0, 0, 0, 20, 0, 0, 0, 24, 0, 0, 0, 28,  0,   0,   0, 32, 0, 0, 0,
    42, 0, 0, 0, 7,  0, 0, 0, 0,  0, 0, 0, 'n', 'p', 'c', 0,
};
const graph = [_]u8{
    1, 0, 0, 0, 20, 0, 0, 0, 24, 0, 0, 0, 32, 0, 0, 0, 40, 0, 0, 0,
    1, 0, 0, 0, 0,  0, 0, 0, 1,  0, 0, 0, 1,  0, 0, 0, 42, 0, 0, 0,
};

test "fixed inputs load consumed tables and main city graphs" {
    var directory = try std.Io.Dir.cwd().openDir(std.testing.io, "assets/cnbeta350", .{});
    defer directory.close(std.testing.io);
    var assets = try Assets.load(a, std.testing.io, directory);
    defer assets.deinit();
    try std.testing.expectEqual(137, assets.avatars.len);
    try std.testing.expectEqual(109, assets.weapons.len);
    try std.testing.expectEqual(23667, assets.objects.len);
    try std.testing.expectEqual(4, assets.main_city.events.len);
    try std.testing.expectEqual(15, assets.interacts.events.len);
    try std.testing.expectEqual(77, assets.rotations.len);
    try std.testing.expectEqual(@as(usize, 16), assets.double_elite_quests.len);
    try std.testing.expectEqual(@as(usize, 94), assets.boss_battle_quests.len);
    try std.testing.expectEqual(@as(usize, 13), assets.boss_battle_difficulties.len);
    try std.testing.expectEqual(@as(u32, 19800101), assets.findDoubleEliteQuest(12251001).?.battle_event_id);
    try std.testing.expectEqual(@as(u32, 5010121), assets.findBossBattleQuest(12252001).?.battle_event_id);
    try std.testing.expect(assets.hasBossBattleDifficulty(Assets.BossBattleDifficulty.boss_type, 1005));
    try std.testing.expect(assets.hasBossBattleDifficulty(Assets.BossBattleDifficulty.double_elite_type, 3004));
    try std.testing.expect(!assets.hasBossBattleDifficulty(Assets.BossBattleDifficulty.boss_type, 3004));
    var counts: [2]usize = @splat(0);
    for (assets.rotations) |rotation| {
        const index: usize = switch (rotation.group_id) {
            1001 => 0,
            1002 => 1,
            else => return error.UnexpectedRotation,
        };
        switch (rotation.entrance_id) {
            9, 10, 11, 12, 21 => try std.testing.expectEqual(@as(u32, 1001), rotation.group_id),
            16, 17, 18, 19 => try std.testing.expectEqual(@as(u32, 1002), rotation.group_id),
            else => return error.UnexpectedRotation,
        }
        counts[index] += 1;
        try std.testing.expectEqual(@as(u32, if (index == 0) 3 else 1), rotation.last_layer);
    }
    try std.testing.expectEqual([2]usize{ 62, 15 }, counts);
    try std.testing.expectEqualStrings("Street_PlayerPos_Default", assets.findSection(1).?.default_transform);
    for (assets.main_city.find(1).?.actions) |action| switch (action) {
        .create_npc => |id| try std.testing.expect(assets.findObject(id) != null),
        .change_interact => |change| try std.testing.expect(assets.findObject(change.tag_id) != null),
        .switch_section, .open_ui => return error.UnexpectedMainCityAction,
    };
}

test "ZON missing fields malformed input and duplicate or dangling IDs are rejected" {
    var arena: std.heap.ArenaAllocator = .init(a);
    defer arena.deinit();
    try std.testing.expectError(error.ParseZon, Assets.parseTable(Assets.Avatar, a, arena.allocator(), ".{.{.id=1}}"));
    try std.testing.expectError(error.ParseZon, Assets.parseTable(Assets.Id, a, arena.allocator(), ".{.{.id=-1}}"));
    var directory = try std.Io.Dir.cwd().openDir(std.testing.io, "assets/cnbeta350", .{});
    defer directory.close(std.testing.io);
    var assets = try Assets.load(a, std.testing.io, directory);
    defer assets.deinit();
    const actual = assets.avatars;
    assets.avatars = &.{ actual[0], actual[0] };
    try std.testing.expectError(error.DuplicateTemplateId, assets.validate());
    assets.avatars = actual;
    assets.awakenings = &.{.{ .id = 1, .avatar_id = 999999 }};
    try std.testing.expectError(error.InvalidReference, assets.validate());
    assets.awakenings = &.{};
    const actual_de = assets.double_elite_quests;
    assets.double_elite_quests = &.{.{ .id = 1, .battle_event_id = 999999999 }};
    try std.testing.expectError(error.InvalidReference, assets.validate());
    assets.double_elite_quests = actual_de;
    const actual_diff = assets.boss_battle_difficulties;
    assets.boss_battle_difficulties = &.{.{ .id = 1001, .battle_type = Assets.BossBattleDifficulty.boss_type }};
    try std.testing.expectError(error.MissingDefaultTemplate, assets.validate());
    assets.boss_battle_difficulties = actual_diff;
}

test "binary scene parsing uses explicit offsets and retains action identity" {
    const decoded = try Scene.decodeObjects(a, &objects);
    defer a.free(decoded);
    try std.testing.expectEqual(42, decoded[0].tag_id);
    try std.testing.expectEqual(7, decoded[0].default_interact_id);
    try std.testing.expectEqualStrings("npc", decoded[0].name);
    var parsed = try Scene.decodeGraph(a, &graph, .main_city);
    defer parsed.deinit(a);
    try std.testing.expectEqual(42, parsed.find(1).?.actions[0].create_npc);
}

test "binary truncation invalid offsets strings event ranges and action tags fail" {
    try std.testing.expectError(error.InvalidSceneData, Scene.decodeObjects(a, objects[0..19]));
    var invalid_objects = objects;
    invalid_objects[28] = 99;
    try std.testing.expectError(error.InvalidSceneData, Scene.decodeObjects(a, &invalid_objects));
    invalid_objects = objects;
    invalid_objects[35] = 1;
    try std.testing.expectError(error.InvalidSceneData, Scene.decodeObjects(a, &invalid_objects));
    invalid_objects = objects;
    @memset(invalid_objects[0..4], 255);
    try std.testing.expectError(error.InvalidSceneData, Scene.decodeObjects(a, &invalid_objects));
    var invalid_graph = graph;
    invalid_graph[28] = 2;
    try std.testing.expectError(error.InvalidSceneData, Scene.decodeGraph(a, &invalid_graph, .main_city));
    invalid_graph = graph;
    invalid_graph[32] = 9;
    try std.testing.expectError(error.InvalidSceneData, Scene.decodeGraph(a, &invalid_graph, .main_city));
    invalid_graph[32] = 2;
    try std.testing.expectError(error.InvalidSceneData, Scene.decodeGraph(a, &invalid_graph, .main_city));
}

test "scene and ZON parse allocation failures release their owned allocations" {
    try std.testing.checkAllAllocationFailures(a, parseWithFailures, .{});
}
fn parseWithFailures(allocator: std.mem.Allocator) !void {
    const decoded = try Scene.decodeObjects(allocator, &objects);
    defer allocator.free(decoded);
    var parsed = try Scene.decodeGraph(allocator, &graph, .main_city);
    defer parsed.deinit(allocator);
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const entries = try Assets.parseTable(Assets.Id, allocator, arena.allocator(), ".{.{.id=1},.{.id=2}}");
    try std.testing.expectEqual(2, entries.len);
}

test "loadForSaveValidation loads lightweight tables and floors without ConfigGroup or scenes" {
    var directory = try std.Io.Dir.cwd().openDir(std.testing.io, "assets/cnbeta350", .{});
    defer directory.close(std.testing.io);
    var assets = try Assets.loadForSaveValidation(a, std.testing.io, directory);
    defer assets.deinit();
    try std.testing.expectEqual(@as(usize, 137), assets.avatars.len);
    try std.testing.expectEqual(@as(usize, 251), assets.world.floors.len);
    try std.testing.expectEqual(@as(usize, 0), assets.world.groups.len);
    try std.testing.expectEqual(@as(usize, 0), assets.objects.len);
    try std.testing.expect(assets.findAvatar(2021) != null);
    try std.testing.expect(assets.findEquipment(31041) != null);
    try std.testing.expect(assets.findBuddy(54001) != null);
}
