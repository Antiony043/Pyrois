const std = @import("std");
const core = @import("phaethon");
const game = @import("game");
const State = @This();

pub const AvatarField = @FieldType(@FieldType(game.Admin.Operation, "avatar"), "field");

uid: u32 = 0,
view: ?core.PlayerView = null,
avatar_choices: []*const game.Player.Avatar = &.{},
selected_avatar_id: u32 = 0,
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

pub fn selectAvatar(state: *State, avatar_id: u32) void {
    state.selected_avatar_id = avatar_id;
}

pub fn failRead(state: *State, allocator: std.mem.Allocator) void {
    state.clearView(allocator);
    state.read_failed = true;
}

pub fn avatar(state: *const State) ?game.Player.Avatar {
    const view = state.view orelse return null;
    for (view.avatars) |item| if (@backingInt(item.id) == state.selected_avatar_id) return item;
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
    if (state.avatar() == null) {
        state.selected_avatar_id = if (view.avatars.len != 0) @backingInt(view.avatars[0].id) else 0;
    }
}

test "selection and failed query discard old data while refresh keeps selected avatar" {
    const allocator = std.testing.allocator;
    var state: State = .{};
    defer state.clearView(allocator);
    var player: game.Player = .{ .uid = @fromBackingInt(1) };
    defer player.avatars.deinit(allocator);
    try player.avatars.append(allocator, .{ .id = @fromBackingInt(1011), .level = 17 });
    try player.avatars.append(allocator, .{ .id = @fromBackingInt(1021), .level = 40 });
    state.selectUid(allocator, 1);
    try state.accept(allocator, try core.PlayerView.init(allocator, &player));
    try std.testing.expectEqual(@as(u32, 1011), state.selected_avatar_id);
    state.selectAvatar(1021);
    player.avatars.items[1].level = 45;
    try state.accept(allocator, try core.PlayerView.init(allocator, &player));
    try std.testing.expectEqual(@as(u32, 1021), state.selected_avatar_id);
    try std.testing.expectEqual(@as(u32, 45), state.avatar().?.level);
    state.failRead(allocator);
    try std.testing.expect(state.view == null and state.read_failed);
    state.selectUid(allocator, 2);
    try state.accept(allocator, try core.PlayerView.init(allocator, &player));
    try std.testing.expect(state.view == null);
    try std.testing.expectEqual(@as(u32, 0), state.selected_avatar_id);
    player.uid = @fromBackingInt(2);
    try state.accept(allocator, try core.PlayerView.init(allocator, &player));
    try std.testing.expectEqual(@as(u32, 1011), state.selected_avatar_id);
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
    try std.testing.expectEqual(original[0], state.selected_avatar_id);
    for ([_]u32{ 1661, 1021, 1011 }, state.avatar_choices) |expected, choice|
        try std.testing.expectEqual(expected, @backingInt(choice.id));
    for (original, player.avatars.items, state.view.?.avatars) |expected, saved, snapshot| {
        try std.testing.expectEqual(expected, @backingInt(saved.id));
        try std.testing.expectEqual(expected, @backingInt(snapshot.id));
    }
    state.selectUid(a, 31);
    try std.testing.expectEqual(0, state.avatar_choices.len);
}
