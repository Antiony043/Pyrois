const std = @import("std");
const core = @import("phaethon");
const game = @import("game");
const State = @This();

pub const AvatarField = @FieldType(@FieldType(game.Admin.Operation, "avatar"), "field");
pub const Editor = struct {
    avatar_id: u32 = 0,
    // The desktop editor exposes a subset of the server operation.
    field: enum { level, talents, skill, skin, awakening, favorite } = .level,
    skill: std.meta.FieldEnum(game.Player.AvatarSkills) = .common,
    value: u32 = 0,
    favorite: bool = false,
    dirty: bool = false,

    pub fn current(editor: Editor, item: game.Player.Avatar) u32 {
        return switch (editor.field) {
            .favorite => @intFromBool(item.favorite),
            .skin => @backingInt(item.skin_id),
            .awakening => @backingInt(item.awakening_id),
            .skill => switch (editor.skill) {
                inline else => |tag| @field(item.skills, @tagName(tag)),
            },
            inline else => |tag| @field(item, @tagName(tag)),
        };
    }

    pub fn fill(editor: *Editor, item: game.Player.Avatar) void {
        editor.avatar_id = @backingInt(item.id);
        editor.value = editor.current(item);
        editor.favorite = item.favorite;
        editor.dirty = false;
    }
};

uid: u32 = 0,
view: ?core.PlayerView = null,
avatar_choices: []*const game.Player.Avatar = &.{},
editor: Editor = .{},
read_failed: bool = false,

pub fn clearView(state: *State, allocator: std.mem.Allocator) void {
    allocator.free(state.avatar_choices);
    state.avatar_choices = &.{};
    if (state.view) |*view| view.deinit(allocator);
    state.view = null;
}

pub fn selectUid(state: *State, allocator: std.mem.Allocator, uid: u32) void {
    state.clearView(allocator);
    state.* = .{ .uid = uid };
}

pub fn failRead(state: *State, allocator: std.mem.Allocator) void {
    state.clearView(allocator);
    state.read_failed = true;
}

pub fn avatar(state: *const State) ?game.Player.Avatar {
    const view = state.view orelse return null;
    for (view.avatars) |item| if (@backingInt(item.id) == state.editor.avatar_id) return item;
    return null;
}

/// Consumes the result even when the selection changed before it arrived.
pub fn accept(state: *State, allocator: std.mem.Allocator, incoming: core.PlayerView) !void {
    var view = incoming;
    if (view.uid != state.uid) {
        view.deinit(allocator);
        return;
    }
    errdefer view.deinit(allocator);
    const choices = try allocator.alloc(*const game.Player.Avatar, view.avatars.len);
    for (choices, view.avatars) |*choice, *item| choice.* = item;
    std.mem.sortUnstable(*const game.Player.Avatar, choices, {}, struct {
        fn newer(_: void, a: *const game.Player.Avatar, b: *const game.Player.Avatar) bool {
            return @backingInt(a.id) > @backingInt(b.id);
        }
    }.newer);
    state.clearView(allocator);
    state.view = view;
    state.avatar_choices = choices;
    state.read_failed = false;
    if (state.avatar()) |item| {
        if (!state.editor.dirty) state.editor.fill(item);
    } else if (view.avatars.len != 0) {
        state.editor.fill(view.avatars[0]);
    } else state.editor = .{};
}

test "selection and failed query discard old data; refresh preserves unsent draft" {
    const allocator = std.testing.allocator;
    var state: State = .{};
    defer state.clearView(allocator);
    var player: game.Player = .{ .uid = @fromBackingInt(1) };
    defer player.avatars.deinit(allocator);
    try player.avatars.append(allocator, .{ .id = @fromBackingInt(1011), .level = 17 });
    state.selectUid(allocator, 1);
    try state.accept(allocator, try core.PlayerView.init(allocator, &player));
    try std.testing.expectEqual(17, state.editor.value);
    state.editor.value = 23;
    state.editor.dirty = true;
    player.avatars.items[0].level = 18;
    try state.accept(allocator, try core.PlayerView.init(allocator, &player));
    try std.testing.expectEqual(23, state.editor.value);
    try std.testing.expectEqual(18, state.avatar().?.level);
    state.failRead(allocator);
    try std.testing.expect(state.view == null and state.read_failed);
    state.selectUid(allocator, 2);
    try state.accept(allocator, try core.PlayerView.init(allocator, &player));
    try std.testing.expect(state.view == null);
    try std.testing.expectEqual(0, state.editor.avatar_id);
    try std.testing.expect(!state.editor.dirty);
    player.uid = @fromBackingInt(2);
    player.avatars.items[0].level = 31;
    try state.accept(allocator, try core.PlayerView.init(allocator, &player));
    try std.testing.expectEqual(31, state.editor.value);
}

test "avatar field and skill selection reads the actual values" {
    const avatar_value: game.Player.Avatar = .{
        .id = @fromBackingInt(1011),
        .favorite = true,
        .skin_id = @fromBackingInt(311),
        .awakening_id = @fromBackingInt(421),
        .skills = .{ .common = 3, .special = 7, .core = 5 },
    };
    var editor: Editor = .{ .field = .favorite };
    editor.fill(avatar_value);
    try std.testing.expect(editor.favorite);
    editor.field = .skin;
    editor.fill(avatar_value);
    try std.testing.expectEqual(311, editor.value);
    editor.field = .awakening;
    editor.fill(avatar_value);
    try std.testing.expectEqual(421, editor.value);
    editor.field = .skill;
    editor.skill = .special;
    editor.fill(avatar_value);
    try std.testing.expectEqual(7, editor.value);
    editor.skill = .core;
    editor.fill(avatar_value);
    try std.testing.expectEqual(5, editor.value);
}

test "picker sorts IDs without changing the player, snapshot or current selection" {
    const a = std.testing.allocator;
    var player: game.Player = .{ .uid = @fromBackingInt(17) };
    defer player.avatars.deinit(a);
    const original = [_]u32{ 1021, 1011, 1661 };
    for (original) |id| try player.avatars.append(a, .{ .id = @fromBackingInt(id) });
    var state: State = .{ .uid = 17 };
    defer state.clearView(a);
    try state.accept(a, try core.PlayerView.init(a, &player));
    try std.testing.expectEqual(original[0], state.editor.avatar_id);
    for ([_]u32{ 1661, 1021, 1011 }, state.avatar_choices) |expected, choice|
        try std.testing.expectEqual(expected, @backingInt(choice.id));
    for (original, player.avatars.items, state.view.?.avatars) |expected, saved, snapshot| {
        try std.testing.expectEqual(expected, @backingInt(saved.id));
        try std.testing.expectEqual(expected, @backingInt(snapshot.id));
    }
    state.selectUid(a, 31);
    try std.testing.expectEqual(0, state.avatar_choices.len);
}

test "avatar attribute selector fields" {
    const Field = @FieldType(Editor, "field");
    try std.testing.expectEqualSlices(Field, &.{ .level, .talents, .skill, .skin, .awakening, .favorite }, std.enums.values(Field));
}
