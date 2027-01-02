const std = @import("std");
const Assets = @import("assets.zig");
const Player = @import("player.zig");
const Session = @import("session.zig");
const Messages = @import("messages.zig");
const Admin = @import("admin.zig");
const Hadal = @import("hadal.zig");
const Training = @import("training.zig");
const default_training: Training.TrainingOverride = .none;
const default_practice: Hadal.PracticeOverride = .none;
const codec = @import("protocol").pb;
const pb = codec.main;
const allocator = std.testing.allocator;

fn cmdIdOf(comptime T: type) u16 {
    return if (@hasDecl(T, "cmd_id")) T.cmd_id else codec.cmdId(T).?;
}

const Fixture = struct {
    dirty: bool = false,
    assets: Assets,
    player: Player,
    session: Session = .{},
    training_override: Training.TrainingOverride = .none,
    practice_override: Hadal.PracticeOverride = .none,
    fn init() !Fixture {
        var dir = try std.Io.Dir.cwd().openDir(std.testing.io, "assets/phlegon", .{});
        defer dir.close(std.testing.io);
        var assets = try Assets.load(allocator, std.testing.io, dir);
        errdefer assets.deinit();
        return .{ .assets = assets, .player = try Player.initNew(allocator, &assets, @fromBackingInt(@intCast(666))) };
    }
    fn edit(f: *Fixture) Player.Edit {
        return .{ .player = &f.player, .allocator = allocator, .needs_save = &f.dirty };
    }
    fn deinit(f: *Fixture) void {
        f.player.deinit(allocator);
        f.assets.deinit();
    }
    fn request(f: *Fixture, arena: std.mem.Allocator, request_message: anytype) !Observed {
        return handleWithOverrides(arena, allocator, &f.assets, &f.player, &f.session, cmdIdOf(@TypeOf(request_message)), try codec.encodeAlloc(.main, arena, request_message), 77, 123456789, &f.training_override, &f.practice_override);
    }
    fn notify(f: *Fixture, arena: std.mem.Allocator, notify_message: anytype) !Observed {
        return handleWithOverrides(arena, allocator, &f.assets, &f.player, &f.session, cmdIdOf(@TypeOf(notify_message)), try codec.encodeAlloc(.main, arena, notify_message), 0, 123456789, &f.training_override, &f.practice_override);
    }
};
// Observe the real business write marker independently for each request.
const Observed = struct {
    outgoing: std.ArrayList(Messages.Outgoing),
    changed: bool,
    logout_requested: bool = false,
    battle_summary: ?Session.BattleSummary = null,
    battle_loadout: ?@import("loadout.zig").BattleLoadoutSnapshot = null,
};
fn handle(a: std.mem.Allocator, owner: std.mem.Allocator, assets: *const Assets, player: *Player, session: *Session, id: u16, body: []const u8, packet_id: u32, time: i64) !Observed {
    return handleWithOverrides(a, owner, assets, player, session, id, body, packet_id, time, &default_training, &default_practice);
}
fn handleWithOverrides(a: std.mem.Allocator, owner: std.mem.Allocator, assets: *const Assets, player: *Player, session: *Session, id: u16, body: []const u8, packet_id: u32, time: i64, training_override: *const Training.TrainingOverride, practice_override: *const Hadal.PracticeOverride) !Observed {
    var dirty = false;
    const result = try Messages.handle(a, assets, .{ .player = player, .allocator = owner, .needs_save = &dirty }, session, id, body, packet_id, time, &.{}, training_override, practice_override);
    return .{
        .outgoing = result.outgoing,
        .changed = dirty,
        .logout_requested = result.logout_requested,
        .battle_summary = result.battle_summary,
        .battle_loadout = result.battle_loadout,
    };
}
fn decoded(comptime T: type, arena: std.mem.Allocator, message: Messages.Outgoing) !T {
    try std.testing.expectEqual(cmdIdOf(T), message.command);
    var reader: std.Io.Reader = .fixed(message.body);
    return codec.decode(.main, T, arena, &reader);
}
fn expectDummyFail(arena: std.mem.Allocator, message: Messages.Outgoing) !pb.Retcode {
    try std.testing.expectEqual(cmdIdOf(pb.DummyScRsp), message.command);
    try std.testing.expectEqual(77, message.reply_to);
    var reader: std.Io.Reader = .fixed(message.body);
    const dummy = try codec.decode(.main, pb.DummyScRsp, arena, &reader);
    try std.testing.expect(dummy.retcode != 0);
    return @fromBackingInt(@intCast(dummy.retcode));
}

test "admin edits preserve equipment and distinguish unlocked mindscapes from selected artwork" {
    var f = try Fixture.init();
    defer f.deinit();
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const Field = @FieldType(@FieldType(Admin.Operation, "avatar"), "field");
    const owner = &f.player.avatars.items[0];
    f.player.basic.guise_id = owner.id;
    owner.weapon_uid = .fromUid(f.player.weapons.items[0].uid);
    for ([_]Field{ .{ .level = 48 }, .{ .exp = 123 }, .{ .rank = 3 }, .{ .mindscape_tabs = 56 }, .{ .talents = 4 }, .{ .skill = .{ .kind = .common, .level = 7 } }, .{ .skin = 3110110 }, .{ .favorite = true }, .{ .show_weapon = 1 } }) |field| {
        const result = try Admin.apply(a, &f.assets, f.edit(), .{ .uid = 666, .operation = .{ .avatar = .{ .id = 1011, .field = field } } });
        try std.testing.expectEqual(1, result.outgoing.items.len);
        try std.testing.expectEqual(0, result.outgoing.items[0].reply_to);
        const sync = try decoded(pb.PlayerSyncScNotify, a, result.outgoing.items[0]);
        try std.testing.expectEqual(owner.level, sync.avatar.?.avatar_list.items[0].level);
    }
    try std.testing.expectEqual(48, owner.level);
    try std.testing.expectEqual(123, owner.exp);
    try std.testing.expectEqual(3, owner.rank);
    try std.testing.expectEqual(4, owner.talents);
    try std.testing.expectEqual(8, owner.mindscape_tabs);
    try std.testing.expectEqual(7, owner.skills.common);
    try std.testing.expectEqual(3110110, @backingInt(f.player.basic.guise_skin_id));
    try std.testing.expect(owner.favorite and owner.show_weapon == 1);
    try std.testing.expectEqual(f.player.weapons.items[0].uid, owner.weapon_uid.get().?);
    const before = owner.*;
    for ([_]Field{ .{ .level = 0 }, .{ .skill = .{ .kind = .core, .level = 8 } }, .{ .mindscape_tabs = 9 }, .{ .show_weapon = 2 } }) |field| {
        try std.testing.expectError(error.InvalidAvatar, Admin.apply(a, &f.assets, f.edit(), .{ .uid = 666, .operation = .{ .avatar = .{ .id = 1011, .field = field } } }));
    }
    try std.testing.expectError(error.InvalidMindscape, Admin.apply(a, &f.assets, f.edit(), .{ .uid = 666, .operation = .{ .avatar = .{ .id = 1011, .field = .{ .mindscape_tabs = 32 } } } }));
    try std.testing.expectError(error.InvalidReference, Admin.apply(a, &f.assets, f.edit(), .{ .uid = 666, .operation = .{ .avatar = .{ .id = 1011, .field = .{ .awakening = 102100 } } } }));
    try std.testing.expectEqualDeep(before, owner.*);
    _ = try Admin.apply(a, &f.assets, f.edit(), .{ .uid = 666, .operation = .{ .avatar = .{ .id = 1021, .field = .{ .awakening = 102100 } } } });
    try std.testing.expectEqual(102100, @backingInt(f.player.avatars.items[1].awakening_id));
    try f.player.validate(&f.assets);
}

fn createTwoDiscs(gpa: std.mem.Allocator, assets: *const Assets) !void {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    var player: Player = .{ .uid = @fromBackingInt(@as(u32, 7)) };
    defer player.equipment.deinit(gpa);
    try player.equipment.append(gpa, .{ .uid = @fromBackingInt(@as(u32, 0x20001)) });
    const specs: Admin.DiscSpec = .{ .id = 31041, .level = 1, .star = 5, .properties = &.{Player.Equipment.Property{ .key = 11103, .base_value = 550, .add_value = 1 }} };
    var dirty = false;
    _ = Admin.apply(arena.allocator(), assets, .{ .player = &player, .allocator = gpa, .needs_save = &dirty }, .{ .uid = 7, .operation = .{ .discs = &.{ specs, specs } } }) catch |err| {
        try std.testing.expect(!dirty);
        try std.testing.expectEqual(1, player.equipment.items.len);
        return err;
    };
    try std.testing.expect(dirty);
    try std.testing.expectEqual(0x20000, @backingInt(player.equipment.items[1].uid));
    try std.testing.expectEqual(0x20002, @backingInt(player.equipment.items[2].uid));
}

fn createTwoWeaponsWithHoles(gpa: std.mem.Allocator, assets: *const Assets) !void {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const weapon_id = assets.weapons[0].item_id;
    var player: Player = .{ .uid = @fromBackingInt(@as(u32, 8)) };
    defer player.weapons.deinit(gpa);
    try player.weapons.appendSlice(gpa, &.{
        .{ .uid = @fromBackingInt(@as(u32, 0x10001)), .id = @fromBackingInt(weapon_id), .level = 60, .star = 5, .refine = 5 },
        .{ .uid = @fromBackingInt(@as(u32, 0x1ffff)), .id = @fromBackingInt(weapon_id), .level = 50, .star = 4, .refine = 2 },
    });
    const WeaponSpec = std.meta.Child(@FieldType(Admin.Operation, "weapons"));
    const spec: WeaponSpec = .{ .id = weapon_id, .level = 60, .star = 5, .refine = 1 };
    var dirty = false;
    _ = Admin.apply(arena.allocator(), assets, .{ .player = &player, .allocator = gpa, .needs_save = &dirty }, .{ .uid = 8, .operation = .{ .weapons = &.{ spec, spec } } }) catch |err| {
        try std.testing.expect(!dirty);
        try std.testing.expectEqual(@as(usize, 2), player.weapons.items.len);
        return err;
    };
    try std.testing.expect(dirty);
    try std.testing.expectEqual(@as(usize, 4), player.weapons.items.len);
    // Existing entries stay untouched; holes inside capacity prefix are filled without colliding with 0x10001 or 0x1ffff.
    try std.testing.expectEqual(@as(u32, 0x10001), @backingInt(player.weapons.items[0].uid));
    try std.testing.expectEqual(@as(u32, 5), player.weapons.items[0].refine);
    try std.testing.expectEqual(@as(u32, 0x1ffff), @backingInt(player.weapons.items[1].uid));
    try std.testing.expectEqual(@as(u32, 2), player.weapons.items[1].refine);
    try std.testing.expectEqual(@as(u32, 0x10000), @backingInt(player.weapons.items[2].uid));
    try std.testing.expectEqual(@as(u32, 0x10002), @backingInt(player.weapons.items[3].uid));
}

test "disc batch owns properties, fills sparse ids and is atomic on allocation failure" {
    var f = try Fixture.init();
    defer f.deinit();
    try std.testing.checkAllAllocationFailures(allocator, createTwoDiscs, .{&f.assets});
    try std.testing.checkAllAllocationFailures(allocator, createTwoWeaponsWithHoles, .{&f.assets});
}

test "owned avatar buddy weapon and material reads" {
    var fixture = try Fixture.init();
    defer fixture.deinit();
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const avatars = try fixture.request(a, pb.GetAvatarDataCsReq{});
    const avatar_rsp = try decoded(pb.GetAvatarDataScRsp, a, avatars.outgoing.items[0]);
    try std.testing.expectEqual(67, avatar_rsp.avatar_list.items.len);
    try std.testing.expectEqual(1011, avatar_rsp.avatar_list.items[0].id);
    try std.testing.expectEqual(6, avatar_rsp.avatar_list.items[0].passive_skill_level);
    try std.testing.expectEqual(6, avatar_rsp.avatar_list.items[0].mindscape_tab_state.items.len);
    for (avatar_rsp.avatar_list.items[0].mindscape_tab_state.items) |enabled| try std.testing.expect(!enabled);
    try std.testing.expectEqual(77, avatars.outgoing.items[0].reply_to);
    const buddies = try fixture.request(a, pb.GetBuddyDataCsReq{});
    const buddy_rsp = try decoded(pb.GetBuddyDataScRsp, a, buddies.outgoing.items[0]);
    try std.testing.expectEqual(45, buddy_rsp.buddy_list.items.len);
    try std.testing.expectEqual(5, buddy_rsp.buddy_list.items[0].star);
    const weapons = try fixture.request(a, pb.GetWeaponDataCsReq{});
    const weapon_rsp = try decoded(pb.GetWeaponDataScRsp, a, weapons.outgoing.items[0]);
    try std.testing.expectEqual(109, weapon_rsp.weapon_list.items.len);
    try std.testing.expectEqual(0x10000, weapon_rsp.weapon_list.items[0].uid);
    const items = try fixture.request(a, pb.GetItemDataCsReq{});
    const item_rsp = try decoded(pb.GetItemDataScRsp, a, items.outgoing.items[0]);
    try std.testing.expectEqual(fixture.assets.skins.len + 13 + 1, item_rsp.material_list.items.len);
    for (fixture.assets.skins, item_rsp.material_list.items[0..fixture.assets.skins.len]) |skin, material| {
        try std.testing.expectEqual(skin.id, material.id);
        try std.testing.expectEqual(1, material.count);
    }
    const wishlist = try fixture.request(a, pb.GetWishlistDataCsReq{});
    try std.testing.expectEqualDeep(pb.GetWishlistDataScRsp.init, try decoded(pb.GetWishlistDataScRsp, a, wishlist.outgoing.items[0]));
}

test "world entry sends populated scene before reply and NPC changes preserve template identity" {
    var fixture = try Fixture.init();
    defer fixture.deinit();
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const result = try fixture.request(a, pb.EnterWorldCsReq{});
    try std.testing.expectEqual(2, result.outgoing.items.len);
    const scene = try decoded(pb.EnterSceneScNotify, a, result.outgoing.items[0]);
    _ = try decoded(pb.EnterWorldScRsp, a, result.outgoing.items[1]);
    try std.testing.expectEqual(0, result.outgoing.items[0].reply_to);
    const hall = scene.scene.?.hall_scene_data.?;
    try std.testing.expectEqual(1, hall.section_id);
    try std.testing.expectEqual(360, hall.scene_time_in_minutes);
    // Fixed main_city.zon section 1 create_npc sequence followed by default city NPCs.
    const expected_npcs = [_]u32{ 1, 2, 7, 1003, 2016, 2017, 2018, 1011 };
    try std.testing.expectEqual(41, hall.npc_list.items.len);
    for (expected_npcs, 0..) |id, i| {
        try std.testing.expectEqual(id, hall.npc_list.items[i].npc_id);
        try std.testing.expect(fixture.assets.findObject(id) != null);
    }
    for (hall.npc_list.items) |npc| {
        try std.testing.expect(npc.is_active);
        for (npc.interacts_info.items) |interaction| try std.testing.expectEqual(@as(i32, @intCast(npc.npc_id)), interaction.value.?.tag_id);
    }
    // Street NPC 1003 advertises an interaction absent from the action graph, falling back to ConfigShowTip.
    const street_npc = hall.npc_list.items[3];
    const interact_id = street_npc.interacts_info.items[0].key;
    try std.testing.expectEqual(10000007, interact_id);
    const unimplemented = try fixture.request(a, pb.InteractWithUnitCsReq{ .interact_id = @bitCast(interact_id) });
    try std.testing.expect(!unimplemented.changed);
    const receipt = unimplemented.outgoing.items;
    try std.testing.expectEqual(2, receipt.len);
    const tip_event = try decoded(pb.SectionEventScNotify, a, receipt[0]);
    try std.testing.expectEqual(1, tip_event.action_list.items.len);
    try std.testing.expectEqual(@as(pb.ActionType, @fromBackingInt(8)), tip_event.action_list.items[0].action_type.?);
    var tip_reader: std.Io.Reader = .fixed(tip_event.action_list.items[0].body);
    const tip = try codec.decode(.main, pb.ConfigShowTip, a, &tip_reader);
    try std.testing.expectEqual(999200027, tip.tip_id);
    try std.testing.expectEqual(cmdIdOf(pb.DummyScRsp), receipt[1].command);
    try std.testing.expectEqual(77, receipt[1].reply_to);
    try std.testing.expectEqual(0, receipt[1].body.len);
    const next = try fixture.request(a, pb.InteractWithUnitCsReq{ .interact_id = 10000001 });
    const event = try decoded(pb.SectionEventScNotify, a, next.outgoing.items[0]);
    try std.testing.expectEqual(pb.ActionType.switch_section, event.action_list.items[0].action_type.?);
}

test "time changes notify before transport ACK and roll day only at period wrap" {
    var fixture = try Fixture.init();
    defer fixture.deinit();
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const result = try fixture.request(a, pb.ModMainCityTimeCsReq{ .time_period = 4 });
    try std.testing.expect(result.changed);
    const refresh = try decoded(pb.HallRefreshScNotify, a, result.outgoing.items[0]);
    try std.testing.expect(refresh.force_refresh);
    try std.testing.expectEqual(1440, fixture.player.city_time.minutes);
    try std.testing.expectEqual(1440, refresh.scene_time_in_minutes);
    try std.testing.expectEqual(1, fixture.player.city_time.day);
    try std.testing.expectEqual(cmdIdOf(pb.DummyScRsp), result.outgoing.items[1].command);
    try std.testing.expectEqual(0, result.outgoing.items[1].body.len);
    const repeat = try fixture.request(a, pb.ModMainCityTimeCsReq{ .time_period = 4 });
    try std.testing.expect(!repeat.changed);
    try std.testing.expectEqual(pb.Retcode.forbid_mod_time, try expectDummyFail(a, repeat.outgoing.items[0]));
    _ = try fixture.request(a, pb.ModMainCityTimeCsReq{ .time_period = 1 });
    try std.testing.expectEqual(2, fixture.player.city_time.day);
    const bad = try fixture.request(a, pb.ModMainCityTimeCsReq{ .time_period = 5 });
    try std.testing.expect(!bad.changed);
    try std.testing.expectEqual(pb.Retcode.invalid_request_data, try expectDummyFail(a, bad.outgoing.items[0]));
    try std.testing.expectEqual(360, fixture.player.city_time.minutes);
}

test "save position persists actual vectors and rejects malformed input without mutation" {
    var fixture = try Fixture.init();
    defer fixture.deinit();
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var positions = [_]f64{ 1.5, 2.5, 3.5 };
    var rotations = [_]f64{ 0, 90, 0 };
    const result = try fixture.request(a, pb.SavePosInMainCityCsReq{
        .section_id = 1,
        .real_save = true,
        .position = .{ .position = .fromOwnedSlice(&positions), .rotation = .fromOwnedSlice(&rotations) },
    });
    try std.testing.expect(result.changed);
    try std.testing.expectEqual(2.5, fixture.player.hall.transform.?.position.y);
    const before = fixture.player.hall.transform;
    const rejected_pos = try fixture.request(a, pb.SavePosInMainCityCsReq{
        .section_id = 1,
        .real_save = true,
        .position = .{ .position = .fromOwnedSlice(positions[0..2]), .rotation = .fromOwnedSlice(&rotations) },
    });
    try std.testing.expect(!rejected_pos.changed);
    try std.testing.expectEqual(pb.Retcode.invalid_request_data, try expectDummyFail(a, rejected_pos.outgoing.items[0]));
    try std.testing.expectEqualDeep(before, fixture.player.hall.transform);
    const stale = try fixture.request(a, pb.SavePosInMainCityCsReq{ .section_id = 2, .real_save = true });
    try std.testing.expect(!stale.changed);
}

test "misc and quick-team defaults" {
    var fixture = try Fixture.init();
    defer fixture.deinit();
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const result = try fixture.request(a, pb.GetMiscDataCsReq{});
    const misc = (try decoded(pb.GetMiscDataScRsp, a, result.outgoing.items[0])).data.?;
    try std.testing.expectEqual(fixture.assets.unlocks.len, misc.unlock.?.unlocked_list.items.len);
    try std.testing.expectEqual(fixture.assets.teleports.len, misc.teleport.?.unlocked_list.items.len);
    try std.testing.expectEqualSlices(u32, &.{Player.default_post_girl_id}, misc.post_girl.?.show_post_girl_id_list.items);
    try std.testing.expect(!misc.post_girl.?.post_girl_random_toggle);
    try std.testing.expectEqual(Player.default_guise_id, misc.player_accessory.?.control_guise_avatar_id);
    try std.testing.expectEqual(20, misc.quick_team.?.quick_team_list.items.len);
    const quests = try fixture.request(a, pb.GetQuestDataCsReq{ .quest_type = 3 });
    const quest = try decoded(pb.GetQuestDataScRsp, a, quests.outgoing.items[0]);
    try std.testing.expectEqual(3, quest.quest_type);
    try std.testing.expect(quest.quest_data != null);
    const hollow = try fixture.request(a, pb.GetHollowDataCsReq{});
    try std.testing.expect((try decoded(pb.GetHollowDataScRsp, a, hollow.outgoing.items[0])).hollow_data != null);
    const archive = try fixture.request(a, pb.GetArchiveDataCsReq{});
    try std.testing.expect((try decoded(pb.GetArchiveDataScRsp, a, archive.outgoing.items[0])).archive_data != null);
}

test "unsupported writes and malformed body never return success" {
    var fixture = try Fixture.init();
    defer fixture.deinit();
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    try std.testing.expectError(error.UnsupportedCommand, handle(arena.allocator(), allocator, &fixture.assets, &fixture.player, &fixture.session, 65535, "", 77, 0));
    try std.testing.expectError(error.EndOfStream, handle(arena.allocator(), allocator, &fixture.assets, &fixture.player, &fixture.session, codec.cmdId(pb.ModMainCityTimeCsReq).?, &.{0x80}, 1, 0));
}

test "weapon dress swap and undress send both owners before receipt and preserve item identities" {
    var fixture = try Fixture.init();
    defer fixture.deinit();
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const first = &fixture.player.avatars.items[0];
    const second = &fixture.player.avatars.items[1];
    const first_id = @backingInt(first.id);
    const second_id = @backingInt(second.id);
    const free_uid: u32 = 0x10000;
    const dress = try fixture.request(a, pb.WeaponDressCsReq{ .avatar_id = first_id, .weapon_uid = free_uid });
    try std.testing.expect(dress.changed);
    try std.testing.expectEqual(free_uid, @backingInt(first.weapon_uid));
    const signature = for (fixture.player.weapons.items) |weapon| {
        if (fixture.assets.findWeapon(@backingInt(weapon.id)).?.avatar_id == first_id) break @backingInt(weapon.uid);
    } else return error.MissingSignatureWeapon;
    _ = try fixture.request(a, pb.WeaponDressCsReq{ .avatar_id = second_id, .weapon_uid = signature });
    const swap = try fixture.request(a, pb.WeaponDressCsReq{ .avatar_id = first_id, .weapon_uid = signature });
    try std.testing.expect(swap.changed);
    try std.testing.expectEqual(2, swap.outgoing.items.len);
    const sync = try decoded(pb.PlayerSyncScNotify, a, swap.outgoing.items[0]);
    try std.testing.expectEqual(0, swap.outgoing.items[0].reply_to);
    try std.testing.expectEqual(2, sync.avatar.?.avatar_list.items.len);
    for (sync.avatar.?.avatar_list.items, [_]u32{ first_id, second_id }, [_]u32{ signature, free_uid }) |avatar, id, uid| {
        try std.testing.expectEqual(id, avatar.id);
        try std.testing.expectEqual(uid, avatar.cur_weapon_uid);
    }
    try std.testing.expectEqual(.show, sync.avatar.?.avatar_list.items[0].show_weapon_type.?);
    try std.testing.expectEqual(2, sync.item.?.material_list.items.len);
    try std.testing.expectEqual(20000 + first_id / 10, sync.item.?.material_list.items[0].id);
    try std.testing.expectEqual(@as(i32, @intCast(first.awakening_materials orelse 255)), sync.item.?.material_list.items[0].count);
    try std.testing.expectEqual(@backingInt(fixture.player.basic.guise_id), sync.misc.?.player_accessory.?.control_guise_avatar_id);
    try expectReceipt(swap.outgoing.items[1]);
    const same = try fixture.request(a, pb.WeaponDressCsReq{ .avatar_id = first_id, .weapon_uid = signature });
    try std.testing.expect(!same.changed);
    try std.testing.expectEqual(1, (try decoded(pb.PlayerSyncScNotify, a, same.outgoing.items[0])).avatar.?.avatar_list.items.len);
    const undress = try fixture.request(a, pb.WeaponUnDressCsReq{ .avatar_id = first_id });
    try std.testing.expect(undress.changed);
    const removed = (try decoded(pb.PlayerSyncScNotify, a, undress.outgoing.items[0])).avatar.?.avatar_list.items[0];
    try std.testing.expectEqual(0, removed.cur_weapon_uid);
    try std.testing.expectEqual(.show, removed.show_weapon_type.?);
    try expectReceipt(undress.outgoing.items[1]);
    try std.testing.expect(!(try fixture.request(a, pb.WeaponUnDressCsReq{ .avatar_id = first_id })).changed);
    // Empty-handed first owner takes the second owner's weapon.
    _ = try fixture.request(a, pb.WeaponDressCsReq{ .avatar_id = first_id, .weapon_uid = free_uid });
    const readback = try fixture.request(a, pb.GetAvatarDataCsReq{});
    const avatars = (try decoded(pb.GetAvatarDataScRsp, a, readback.outgoing.items[0])).avatar_list.items;
    try std.testing.expectEqual(free_uid, avatars[0].cur_weapon_uid);
    try std.testing.expectEqual(0, avatars[1].cur_weapon_uid);
    const inventory = try fixture.request(a, pb.GetWeaponDataCsReq{});
    try std.testing.expectEqual(109, (try decoded(pb.GetWeaponDataScRsp, a, inventory.outgoing.items[0])).weapon_list.items.len);
    try fixture.player.validate(&fixture.assets);
}

fn expectReceipt(message: Messages.Outgoing) !void {
    try std.testing.expectEqual(cmdIdOf(pb.DummyScRsp), message.command);
    try std.testing.expectEqual(77, message.reply_to);
    try std.testing.expectEqual(0, message.body.len);
}

test "favorite and awakening sync the owned avatar and consume the matching material" {
    var fixture = try Fixture.init();
    defer fixture.deinit();
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    // Fixed template: the first special awakening for avatar 1021 is 102100.
    const fav = try fixture.request(a, pb.AvatarFavoriteCsReq{ .avatar_id = 1021, .is_favorite = true });
    try std.testing.expect(fav.changed);
    try std.testing.expect((try decoded(pb.PlayerSyncScNotify, a, fav.outgoing.items[0])).avatar.?.avatar_list.items[0].is_favorite);
    try expectReceipt(fav.outgoing.items[1]);
    const avatar = for (fixture.player.avatars.items) |*entry| {
        if (@backingInt(entry.id) == 1021) break entry;
    } else return error.MissingAvatar;
    const count = avatar.awakening_materials.?;
    const awake = try fixture.request(a, pb.AvatarUnlockAwakeCsReq{ .avatar_id = 1021 });
    const sync = try decoded(pb.PlayerSyncScNotify, a, awake.outgoing.items[0]);
    try std.testing.expectEqual(@as(i32, @intCast(count - 1)), sync.item.?.material_list.items[0].count);
    try std.testing.expectEqual(20102, sync.item.?.material_list.items[0].id);
    try std.testing.expectEqual(102100, sync.avatar.?.avatar_list.items[0].awake_id);
    try std.testing.expect(avatar.awake_enabled and avatar.awake_available);
    _ = try fixture.request(a, pb.AvatarSetAwakeCsReq{ .avatar_id = 1021, .is_awake_enabled = false });
    try std.testing.expect(!avatar.awake_enabled);
    // A further unlock advances exactly one stage and preserves the toggle.
    _ = try fixture.request(a, pb.AvatarUnlockAwakeCsReq{ .avatar_id = 1021 });
    try std.testing.expectEqual(102101, @backingInt(avatar.awakening_id));
    try std.testing.expect(!avatar.awake_enabled);
    const materials = try fixture.request(a, pb.GetItemDataCsReq{});
    for ((try decoded(pb.GetItemDataScRsp, a, materials.outgoing.items[0])).material_list.items) |m| {
        if (m.id == 20102) {
            try std.testing.expectEqual(@as(i32, @intCast(count - 2)), m.count);
            break;
        }
    } else return error.MissingMaterial;
    for (2..count) |_| _ = try fixture.request(a, pb.AvatarUnlockAwakeCsReq{ .avatar_id = 1021 });
    try std.testing.expectEqual(0, avatar.awakening_materials.?);
    try std.testing.expect(!(try fixture.request(a, pb.AvatarUnlockAwakeCsReq{ .avatar_id = 1021 })).changed);
    try fixture.player.validate(&fixture.assets);
}

test "hall appearance and skin edits update the selected guise and preserve the protagonist's outfit" {
    var fixture = try Fixture.init();
    defer fixture.deinit();
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const modded = try fixture.request(a, pb.ModAvatarCsReq{ .control_avatar_id = 2021, .control_guise_avatar_id = 1011 });
    const selected = try decoded(pb.PlayerSyncScNotify, a, modded.outgoing.items[0]);
    try std.testing.expectEqual(2021, selected.self_basic_info.?.control_avatar_id);
    try std.testing.expectEqual(1011, selected.misc.?.player_accessory.?.control_guise_avatar_id);
    try expectReceipt(modded.outgoing.items[1]);
    const dressed = try fixture.request(a, pb.AvatarSkinDressCsReq{ .avatar_id = 1011, .avatar_skin_id = 3110110 });
    const skin = try decoded(pb.PlayerSyncScNotify, a, dressed.outgoing.items[0]);
    try std.testing.expectEqual(3110110, skin.misc.?.player_accessory.?.control_guise_avatar_skin_id);
    try std.testing.expectEqual(3110110, skin.avatar.?.avatar_list.items[0].avatar_skin_id);
    try std.testing.expect(!(try fixture.request(a, pb.AvatarSkinDressCsReq{ .avatar_id = 1011, .avatar_skin_id = 3110210 })).changed);
    _ = try fixture.request(a, pb.AvatarSkinUnDressCsReq{ .avatar_id = 1011 });
    try std.testing.expectEqual(.none, fixture.player.basic.guise_skin_id);
    const accessory = try fixture.request(a, pb.SavePlayerAccessoryCsReq{ .player_accessory = .{ .avatar_id = 2011, .avatar_skin_id = 4120111 } });
    const outfit = (try decoded(pb.PlayerSyncScNotify, a, accessory.outgoing.items[0])).misc.?.player_accessory.?;
    try std.testing.expectEqual(4120111, outfit.player_accessory_list.items[0].avatar_skin_id);
    try std.testing.expectEqual(0, outfit.control_guise_avatar_skin_id);
    _ = try fixture.request(a, pb.ModAvatarCsReq{ .control_avatar_id = 2011, .control_guise_avatar_id = 2011 });
    try std.testing.expectEqual(4120111, @backingInt(fixture.player.basic.guise_skin_id));
    _ = try fixture.request(a, pb.SavePlayerAccessoryCsReq{ .player_accessory = .{ .avatar_id = 2011, .avatar_skin_id = 4120112 } });
    const basic = fixture.player.basic;
    try std.testing.expectEqual(4120112, @backingInt(basic.guise_skin_id));
    try std.testing.expect(!(try fixture.request(a, pb.ModAvatarCsReq{ .control_avatar_id = 2021, .control_guise_avatar_id = 999999 })).changed);
    try std.testing.expectEqualDeep(basic, fixture.player.basic);
    try fixture.player.validate(&fixture.assets);
}

test "weapon display requires an unlock and mindscape toggles respect owned talents and exclusions" {
    var fixture = try Fixture.init();
    defer fixture.deinit();
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const avatar = &fixture.player.avatars.items[0];
    const id = @backingInt(avatar.id);
    const toggle: pb.AvatarShowWeaponToggleCsReq = .{ .avatar_id = id, .show_weapon_type = .hide };
    try std.testing.expect(!(try fixture.request(a, toggle)).changed);
    avatar.show_weapon = 3;
    const hidden = try fixture.request(a, toggle);
    try std.testing.expectEqual(.hide, (try decoded(pb.PlayerSyncScNotify, a, hidden.outgoing.items[0])).avatar.?.avatar_list.items[0].show_weapon_type.?);
    const unchanged = try fixture.request(a, toggle);
    try std.testing.expect(!unchanged.changed);
    try std.testing.expectEqual(1, unchanged.outgoing.items.len);
    avatar.talents = 4;
    var bits = [_]bool{ false, true, false, true, false, false };
    const tabs: pb.MindscapeChangeTabStateCsReq = .{ .avatar_id = id, .mindscape_tab_state = .fromOwnedSlice(&bits) };
    const applied = try fixture.request(a, tabs);
    const snapshot = (try decoded(pb.PlayerSyncScNotify, a, applied.outgoing.items[0])).avatar.?.avatar_list.items[0];
    try std.testing.expectEqualSlices(bool, &bits, snapshot.mindscape_tab_state.items);
    bits[0] = true; // mutually exclusive with bit 3
    try std.testing.expect(!(try fixture.request(a, tabs)).changed);
    bits[0] = false;
    bits[5] = true; // exceeds four owned talents
    try std.testing.expect(!(try fixture.request(a, tabs)).changed);
    try std.testing.expectEqual(10, avatar.mindscape_tabs);
}

test "drive discs exchange between owners and reject a partially invalid batch" {
    var fixture = try Fixture.init();
    defer fixture.deinit();
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const first = &fixture.player.avatars.items[0];
    const second = &fixture.player.avatars.items[1];
    for ([_]u32{ 31021, 31031, 31022 }, 0..) |id, i| try fixture.player.equipment.append(allocator, .{
        .uid = @fromBackingInt(@as(u32, 0x20000) + @as(u32, @intCast(i))),
        .id = @fromBackingInt(id),
    });
    var params = [_]pb.EquipmentDressParam{ .{ .dress_index = 1, .equip_uid = 0x20000 }, .{ .dress_index = 2, .equip_uid = 0x20002 } };
    const batch = try fixture.request(a, pb.EquipmentSuitDressCsReq{ .avatar_id = @backingInt(first.id), .param_list = .fromOwnedSlice(&params) });
    try std.testing.expect(batch.changed);
    _ = try fixture.request(a, pb.EquipmentDressCsReq{ .avatar_id = @backingInt(second.id), .dress_index = 1, .equip_uid = 0x20001 });
    const swap = try fixture.request(a, pb.EquipmentDressCsReq{ .avatar_id = @backingInt(first.id), .dress_index = 1, .equip_uid = 0x20001 });
    const sync = try decoded(pb.PlayerSyncScNotify, a, swap.outgoing.items[0]);
    try std.testing.expectEqual(2, sync.avatar.?.avatar_list.items.len);
    try std.testing.expectEqual(0x20001, @backingInt(first.equipment.one));
    try std.testing.expectEqual(0x20000, @backingInt(second.equipment.one));
    var slots = [_]u32{ 1, 7 };
    const rejected = try fixture.request(a, pb.EquipmentUnDressCsReq{ .avatar_id = @backingInt(first.id), .undress_index_list = .fromOwnedSlice(&slots) });
    try std.testing.expect(!rejected.changed);
    try std.testing.expectEqual(1, rejected.outgoing.items.len);
    _ = try expectDummyFail(a, rejected.outgoing.items[0]);
    try std.testing.expectEqual(0x20001, @backingInt(first.equipment.one));
    slots[1] = 2;
    _ = try fixture.request(a, pb.EquipmentUnDressCsReq{ .avatar_id = @backingInt(first.id), .undress_index_list = .fromOwnedSlice(&slots) });
    try std.testing.expectEqual(.none, first.equipment.one);
    try std.testing.expectEqual(.none, first.equipment.two);
    params[0] = .{ .dress_index = 1, .equip_uid = 0x20001 };
    params[1] = .{ .dress_index = 1, .equip_uid = 0x20000 }; // occupied by the other avatar
    try std.testing.expect(!(try fixture.request(a, pb.EquipmentSuitDressCsReq{ .avatar_id = @backingInt(first.id), .param_list = .fromOwnedSlice(&params) })).changed);
    try std.testing.expectEqual(.none, first.equipment.one);
    _ = try fixture.request(a, pb.EquipmentDressCsReq{ .avatar_id = @backingInt(first.id), .dress_index = 1, .equip_uid = 0x20001 });
    params[1] = .{ .dress_index = 2, .equip_uid = 0x20002 }; // retains own slot 1 while equipping slot 2
    try std.testing.expect((try fixture.request(a, pb.EquipmentSuitDressCsReq{ .avatar_id = @backingInt(first.id), .param_list = .fromOwnedSlice(&params) })).changed);
    try std.testing.expectEqual(0x20001, @backingInt(first.equipment.one));
    try std.testing.expectEqual(0x20002, @backingInt(first.equipment.two));
    try std.testing.expect(!(try fixture.request(a, pb.EquipmentDressCsReq{ .avatar_id = @backingInt(first.id), .dress_index = 2, .equip_uid = 0x20001 })).changed);
    try std.testing.expectEqual(3, fixture.player.equipment.items.len);
    try fixture.player.validate(&fixture.assets);
}

test "weapon swap allocation failure preserves both original owners" {
    var fixture = try Fixture.init();
    defer fixture.deinit();
    const first = &fixture.player.avatars.items[0];
    const second = &fixture.player.avatars.items[1];
    first.weapon_uid = .fromUid(fixture.player.weapons.items[0].uid);
    second.weapon_uid = .fromUid(fixture.player.weapons.items[1].uid);
    const request = try codec.encodeAlloc(.main, allocator, pb.WeaponDressCsReq{ .avatar_id = @backingInt(first.id), .weapon_uid = @backingInt(second.weapon_uid) });
    defer allocator.free(request);
    // Arena growth can resize in place depending on the backing heap layout.
    // Force new blocks so every failure index hits a real allocation each run.
    var no_resize: std.testing.FailingAllocator = .init(allocator, .{ .resize_fail_index = 0 });
    try std.testing.checkAllAllocationFailures(no_resize.allocator(), trySwap, .{ &fixture, request });
}

fn trySwap(failing: std.mem.Allocator, fixture: *Fixture, request: []const u8) !void {
    const first = &fixture.player.avatars.items[0];
    const second = &fixture.player.avatars.items[1];
    const before_first = first.*;
    const before_second = second.*;
    // checkAllAllocationFailures calls this repeatedly with the same fixture.
    defer first.* = before_first;
    defer second.* = before_second;
    var arena: std.heap.ArenaAllocator = .init(failing);
    defer arena.deinit();
    const result = handle(arena.allocator(), allocator, &fixture.assets, &fixture.player, &fixture.session, codec.cmdId(pb.WeaponDressCsReq).?, request, 77, 0) catch |err| {
        try std.testing.expectEqualDeep(before_first, first.*);
        try std.testing.expectEqualDeep(before_second, second.*);
        return err;
    };
    try std.testing.expect(result.changed);
    try std.testing.expectEqual(before_second.weapon_uid, first.weapon_uid);
    try std.testing.expectEqual(before_first.weapon_uid, second.weapon_uid);
}

test "invalid weapon ownership and avatar receive only a receipt without altering state" {
    var fixture = try Fixture.init();
    defer fixture.deinit();
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const avatar = &fixture.player.avatars.items[0];
    avatar.weapon_uid = .fromUid(fixture.player.weapons.items[0].uid);
    const before = avatar.*;
    for ([_]Observed{
        try fixture.request(a, pb.WeaponDressCsReq{ .avatar_id = @backingInt(avatar.id), .weapon_uid = 0 }),
        try fixture.request(a, pb.WeaponDressCsReq{ .avatar_id = @backingInt(avatar.id), .weapon_uid = 0x1ffff }),
        try fixture.request(a, pb.WeaponDressCsReq{ .avatar_id = 0, .weapon_uid = @backingInt(avatar.weapon_uid) }),
        try fixture.request(a, pb.WeaponUnDressCsReq{ .avatar_id = 0 }),
    }) |result| {
        try std.testing.expect(!result.changed);
        try std.testing.expectEqual(1, result.outgoing.items.len);
        _ = try expectDummyFail(a, result.outgoing.items[0]);
    }
    try std.testing.expectEqualDeep(before, avatar.*);
}

test "fixed queries return typed collections and unknown requests stay unsupported" {
    var f = try Fixture.init();
    defer f.deinit();
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const video = try f.request(a, pb.VideoGetInfoCsReq{});
    try std.testing.expectEqual(1, video.outgoing.items.len);
    const rsp = video.outgoing.items[0];
    try std.testing.expectEqual(cmdIdOf(pb.VideoGetInfoScRsp), rsp.command);
    try std.testing.expectEqual(77, rsp.reply_to);
    const decoded_video = try decoded(pb.VideoGetInfoScRsp, a, rsp);
    try std.testing.expectEqual(0, decoded_video.retcode);
    try std.testing.expectEqual(0, decoded_video.video_key_map.items.len);
    try std.testing.expectEqual(7, decoded_video.video_key_v2_map.items.len);
    try std.testing.expect(!video.changed);
    const floor_req = try codec.encodeAlloc(.main, a, pb.GetFloorActiveGroupListCsReq{ .floor_id = 1001 });
    const floor_req_cmd = cmdIdOf(pb.GetFloorActiveGroupListCsReq);
    const floor_rsp_cmd = cmdIdOf(pb.GetFloorActiveGroupListScRsp);
    const floor = try handle(a, allocator, &f.assets, &f.player, &f.session, floor_req_cmd, floor_req, 78, 0);
    try std.testing.expectEqual(1, floor.outgoing.items.len);
    try std.testing.expectEqual(floor_rsp_cmd, floor.outgoing.items[0].command);
    try std.testing.expectEqual(78, floor.outgoing.items[0].reply_to);
    const decoded_floor = try decoded(pb.GetFloorActiveGroupListScRsp, a, floor.outgoing.items[0]);
    try std.testing.expectEqual(@as(i32, 0), decoded_floor.retcode);
    try std.testing.expectEqual(@as(usize, 0), decoded_floor.group_id_list.items.len);
    try std.testing.expect(!floor.changed);
    const bad_floor_tag: u8 = @intCast((@import("protocol").aethon_desc.GetFloorActiveGroupListCsReq.floor_id_field_desc.number << 3) | 2);
    try std.testing.expectError(error.Malformed, handle(a, allocator, &f.assets, &f.player, &f.session, floor_req_cmd, &.{ bad_floor_tag, 0 }, 78, 0));
    const abyss_cmd = cmdIdOf(pb.AbyssGetDataCsReq);
    try std.testing.expectEqualStrings("AbyssGetDataCsReq", Messages.requestName(abyss_cmd).?);
    try std.testing.expect(Messages.requestName(158) == null);
    try std.testing.expectError(error.UnsupportedCommand, handle(a, allocator, &f.assets, &f.player, &f.session, abyss_cmd, "", 79, 0));
}

test "remaining baseline reads and acknowledgements carry the described data" {
    var fixture = try Fixture.init();
    defer fixture.deinit();
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    inline for (.{
        .{ pb.PlayerLoginCsReq, pb.PlayerLoginScRsp },
        .{ pb.GetEquipDataCsReq, pb.GetEquipDataScRsp },
        .{ pb.GetWishlistDataCsReq, pb.GetWishlistDataScRsp },
        .{ pb.GetNewAreaPortalListCsReq, pb.GetNewAreaPortalListScRsp },
        .{ pb.EnterSectionCompleteCsReq, pb.EnterSectionCompleteScRsp },
        .{ pb.SectionRefreshCsReq, pb.SectionRefreshScRsp },
    }) |pair| {
        const reply = try fixture.request(a, pair[0]{});
        try std.testing.expectEqual(1, reply.outgoing.items.len);
        _ = try decoded(pair[1], a, reply.outgoing.items[0]);
        try std.testing.expect(!reply.changed);
    }
    const basic = try fixture.request(a, pb.GetSelfBasicInfoCsReq{});
    const info = (try decoded(pb.GetSelfBasicInfoScRsp, a, basic.outgoing.items[0])).self_basic_info.?;
    try std.testing.expectEqualStrings("Proxy", info.nick_name);
    try std.testing.expectEqual(60, info.level);
    try std.testing.expectEqual(5, info.world_level);
    const map = try fixture.request(a, pb.GetAreaMapDataCsReq{});
    const areas = (try decoded(pb.GetAreaMapDataScRsp, a, map.outgoing.items[0])).data.?;
    try std.testing.expectEqual(fixture.assets.areas.len + fixture.assets.big_scene_portals.len, areas.street.items.len);
    for (areas.group.items) |group| {
        try std.testing.expect(group.is_unlocked);
        try std.testing.expectEqual(99, group.area_progress);
    }
    const timestamp = try fixture.request(a, pb.GetServerTimestampCsReq{});
    const clock = try decoded(pb.GetServerTimestampScRsp, a, timestamp.outgoing.items[0]);
    try std.testing.expectEqual(123456789, clock.timestamp);
    try std.testing.expectEqual(8, clock.utc_offset);
    const keepalive = try fixture.request(a, pb.KeepAliveNotify{});
    try std.testing.expectEqual(0, keepalive.outgoing.items.len);
    const leave = try fixture.request(a, pb.LeaveCurSceneCsReq{});
    _ = try decoded(pb.EnterSceneScNotify, a, leave.outgoing.items[0]);
    try std.testing.expectEqual(cmdIdOf(pb.DummyScRsp), leave.outgoing.items[1].command);
}

test "scene switches own position IDs after request arena release and interactions match fixed graph" {
    var fixture = try Fixture.init();
    defer fixture.deinit();
    {
        var arena: std.heap.ArenaAllocator = .init(allocator);
        defer arena.deinit();
        const a = arena.allocator();
        const result = try fixture.request(a, pb.EnterSectionCsReq{ .section_id = 2, .transform_id = "Workshop_PlayerPos_FromStreet" });
        try std.testing.expect(result.changed);
        const scene = try decoded(pb.EnterSceneScNotify, a, result.outgoing.items[0]);
        try std.testing.expectEqual(2, scene.scene.?.hall_scene_data.?.section_id);
        try std.testing.expect(scene.scene.?.hall_scene_data.?.npc_list.items.len >= 7);
        // Section 2 change_interact overrides NPC 1005's default entry.
        for (scene.scene.?.hall_scene_data.?.npc_list.items) |npc| if (npc.npc_id == 1005) {
            try std.testing.expectEqual(1, npc.interacts_info.items.len);
            try std.testing.expectEqual(10000014, npc.interacts_info.items[0].key);
            break;
        } else {} else return error.MissingNpc;
        try std.testing.expectEqual(cmdIdOf(pb.DummyScRsp), result.outgoing.items[1].command);
    }
    try std.testing.expectEqualStrings("Workshop_PlayerPos_FromStreet", fixture.player.hall.transform_id);
    try fixture.player.validate(&fixture.assets);
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const result = try fixture.request(a, pb.InteractWithUnitCsReq{ .interact_id = 10000001 });
    const notification = try decoded(pb.SectionEventScNotify, a, result.outgoing.items[0]);
    try std.testing.expectEqual(pb.ActionType.switch_section, notification.action_list.items[0].action_type.?);
    var reader: std.Io.Reader = .fixed(notification.action_list.items[0].body);
    const section = try codec.decode(.stable, codec.stable.ActionSwitchSection, a, &reader);
    // Independent fixed graph sample: event 10000001 -> section 2, this spawn.
    try std.testing.expectEqual(2, section.section_id);
    try std.testing.expectEqualStrings("Workshop_PlayerPos_FromStreet", section.transform_id);
    try std.testing.expectEqual(6000, section.camera_x);
    const ui_result = try fixture.request(a, pb.InteractWithUnitCsReq{ .interact_id = 10000014 });
    const ui_notification = try decoded(pb.SectionEventScNotify, a, ui_result.outgoing.items[0]);
    reader = .fixed(ui_notification.action_list.items[0].body);
    const ui = try codec.decode(.stable, codec.stable.ActionOpenUi, a, &reader);
    try std.testing.expectEqualStrings("UIWorkbenchPage", ui.ui);
    try std.testing.expectEqual(1171, ui.store_template_id);
}

test "allocation failure before section output leaves persistent state unchanged" {
    var fixture = try Fixture.init();
    defer fixture.deinit();
    const request = try codec.encodeAlloc(.main, allocator, pb.EnterSectionCsReq{
        .section_id = 2,
        .transform_id = "Workshop_PlayerPos_FromStreet",
    });
    defer allocator.free(request);
    var no_resize: std.testing.FailingAllocator = .init(allocator, .{ .resize_fail_index = 0 });
    try std.testing.checkAllAllocationFailures(no_resize.allocator(), failSectionOwner, .{ &fixture.assets, request });

    var player = try Player.initNew(allocator, &fixture.assets, @fromBackingInt(@intCast(1)));
    defer player.deinit(allocator);
    const needed = blk: {
        var req_arena: std.heap.ArenaAllocator = .init(allocator);
        defer req_arena.deinit();
        var counter = std.testing.FailingAllocator.init(req_arena.allocator(), .{ .resize_fail_index = 0 });
        var session: Session = .{};
        var dirty = false;
        _ = try Messages.handle(counter.allocator(), &fixture.assets, .{
            .player = &player,
            .allocator = allocator,
            .needs_save = &dirty,
        }, &session, codec.cmdId(pb.EnterSectionCsReq).?, request, 1, 0, &.{}, &default_training, &default_practice);
        break :blk counter.alloc_index;
    };
    for (0..needed) |fail_index| {
        var reset_player = try Player.initNew(allocator, &fixture.assets, @fromBackingInt(@intCast(1)));
        defer reset_player.deinit(allocator);
        var req_arena: std.heap.ArenaAllocator = .init(allocator);
        defer req_arena.deinit();
        var failing = std.testing.FailingAllocator.init(req_arena.allocator(), .{ .fail_index = fail_index, .resize_fail_index = 0 });
        var session: Session = .{};
        var dirty = false;
        try std.testing.expectError(error.OutOfMemory, Messages.handle(failing.allocator(), &fixture.assets, .{
            .player = &reset_player,
            .allocator = allocator,
            .needs_save = &dirty,
        }, &session, codec.cmdId(pb.EnterSectionCsReq).?, request, 1, 0, &.{}, &default_training, &default_practice));
        try std.testing.expect(failing.has_induced_failure);
        try std.testing.expectEqual(1, @backingInt(reset_player.hall.section_id));
        try std.testing.expectEqualStrings("", reset_player.hall.transform_id);
        try std.testing.expect(!dirty);
    }
}
fn failSectionOwner(failing: std.mem.Allocator, assets: *const Assets, request: []const u8) !void {
    var player = try Player.initNew(failing, assets, @fromBackingInt(@intCast(1)));
    defer player.deinit(failing);
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    var session: Session = .{};
    const result = handle(arena.allocator(), failing, assets, &player, &session, codec.cmdId(pb.EnterSectionCsReq).?, request, 1, 0) catch |err| {
        try std.testing.expectEqual(1, @backingInt(player.hall.section_id));
        try std.testing.expectEqualStrings("", player.hall.transform_id);
        return err;
    };
    try std.testing.expect(result.changed);
    try std.testing.expectEqual(2, @backingInt(player.hall.section_id));
}

test "quick teams reject an invalid batch atomically and enforce owned unique members" {
    var f = try Fixture.init();
    defer f.deinit();
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const rename = try f.request(a, pb.QuickTeamModNameCsReq{ .slot = 20, .name = "T20" });
    try std.testing.expect(rename.changed);
    try std.testing.expectEqual(cmdIdOf(pb.PlayerSyncScNotify), rename.outgoing.items[0].command);
    try std.testing.expectEqual(cmdIdOf(pb.DummyScRsp), rename.outgoing.items[1].command);
    try std.testing.expectEqualStrings("T20", f.player.teamAt(19).name);

    const owned_avatar = @backingInt(f.player.avatars.items[0].id);
    const owned_buddy = @backingInt(f.player.buddies.items[0].id);

    // Unowned avatar in QuickTeamEditCsReq is rejected atomically.
    {
        var bad_team: pb.QuickTeam = .{ .slot = 20, .name = "BadAv" };
        try bad_team.avatar_list.append(a, .{ .avatar_id = 999999 });
        var bad_data: pb.QuickTeamData = .{};
        try bad_data.quick_team_list.append(a, bad_team);
        const res = try f.request(a, pb.QuickTeamEditCsReq{ .quick_team = bad_data });
        try std.testing.expect(!res.changed and res.outgoing.items.len == 1);
        try std.testing.expectEqualStrings("T20", f.player.teamAt(19).name);
    }

    // Unowned buddy in QuickTeamEditCsReq is rejected atomically.
    {
        var bad_team: pb.QuickTeam = .{ .slot = 20, .name = "BadBd" };
        try bad_team.avatar_list.append(a, .{ .avatar_id = owned_avatar });
        try bad_team.buddy_list.append(a, .{ .buddy_id = 9999 });
        var bad_data: pb.QuickTeamData = .{};
        try bad_data.quick_team_list.append(a, bad_team);
        const res = try f.request(a, pb.QuickTeamEditCsReq{ .quick_team = bad_data });
        try std.testing.expect(!res.changed and res.outgoing.items.len == 1);
    }

    // Duplicate avatar within the same team is rejected atomically.
    {
        var bad_team: pb.QuickTeam = .{ .slot = 20, .name = "DupAv" };
        try bad_team.avatar_list.append(a, .{ .avatar_id = owned_avatar });
        try bad_team.avatar_list.append(a, .{ .avatar_id = owned_avatar });
        var bad_data: pb.QuickTeamData = .{};
        try bad_data.quick_team_list.append(a, bad_team);
        const res = try f.request(a, pb.QuickTeamEditCsReq{ .quick_team = bad_data });
        try std.testing.expect(!res.changed and res.outgoing.items.len == 1);
    }

    // Valid owned team paired with an out-of-range slot 21 fails atomically; removing slot 21 succeeds.
    var team: pb.QuickTeam = .{ .slot = 20, .name = "配队A" };
    try team.avatar_list.append(a, .{ .avatar_id = owned_avatar });
    try team.buddy_list.append(a, .{ .buddy_id = owned_buddy });
    var data: pb.QuickTeamData = .{};
    try data.quick_team_list.append(a, team);
    try data.quick_team_list.append(a, .{ .slot = 21 });
    const bad = try f.request(a, pb.QuickTeamEditCsReq{ .quick_team = data });
    try std.testing.expect(!bad.changed and bad.outgoing.items.len == 1);
    try std.testing.expectEqualStrings("T20", f.player.teamAt(19).name);
    _ = data.quick_team_list.pop();
    const edit = try f.request(a, pb.QuickTeamEditCsReq{ .quick_team = data });
    const notify = try decoded(pb.PlayerSyncScNotify, a, edit.outgoing.items[0]);
    const updated = notify.misc.?.quick_team.?.quick_team_list.items[0];
    try std.testing.expectEqual(3, updated.avatar_list.items.len);
    try std.testing.expectEqual(owned_avatar, updated.avatar_list.items[0].avatar_id);
    try std.testing.expectEqual(0, updated.avatar_list.items[2].avatar_id);
    try std.testing.expectEqual(owned_buddy, updated.buddy_list.items[0].buddy_id);
    try f.player.validate(&f.assets);

    // Player.validate also rejects unowned avatar, duplicate avatar, and unowned buddy in persisted quick_teams.
    const saved_team = f.player.quick_teams.items[19];
    f.player.quick_teams.items[19].first = @fromBackingInt(999999);
    try std.testing.expectError(error.InvalidReference, f.player.validate(&f.assets));
    f.player.quick_teams.items[19] = saved_team;
    f.player.quick_teams.items[19].second = saved_team.first;
    try std.testing.expectError(error.DuplicateIdentity, f.player.validate(&f.assets));
    f.player.quick_teams.items[19] = saved_team;
    f.player.quick_teams.items[19].buddy = @fromBackingInt(9999);
    try std.testing.expectError(error.InvalidReference, f.player.validate(&f.assets));
    f.player.quick_teams.items[19] = saved_team;
    try f.player.validate(&f.assets);

    const too_long = try f.request(a, pb.QuickTeamModNameCsReq{ .slot = 20, .name = "十五字节名" });
    try std.testing.expect(!too_long.changed);
    try std.testing.expectEqualStrings("配队A", f.player.teamAt(19).name);
    var start: pb.StartHadalZoneBattleCsReq = .{ .zone_id = 61001, .layer_index = 1 };
    try start.first_room_avatar_id_list.append(a, 999999);
    const failed = try f.request(a, start);
    try std.testing.expectEqual(pb.Retcode.avatar_param_error.int(), (try decoded(pb.StartHadalZoneBattleScRsp, a, failed.outgoing.items[0])).retcode);
}

test "stable battle payload matches independently calculated Anby example including two piece suit" {
    var f = try Fixture.init();
    defer f.deinit();
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const avatar = &f.player.avatars.items[0];
    avatar.level = 48;
    for (f.player.weapons.items) |*weapon| if (@backingInt(weapon.id) == 14001) {
        weapon.level = 7;
        weapon.star = 1;
        weapon.refine = 1;
        avatar.weapon_uid = .fromUid(weapon.uid);
        break;
    };
    const discs = [_]Admin.DiscSpec{
        .{ .id = 31041, .level = 7, .star = 5, .properties = &.{ .{ .key = 11103, .base_value = 550, .add_value = 1 }, .{ .key = 12103, .base_value = 19, .add_value = 2 } } },
        .{ .id = 31042, .level = 0, .star = 5, .properties = &.{.{ .key = 12103, .base_value = 79, .add_value = 1 }} },
    };
    _ = try Admin.apply(a, &f.assets, f.edit(), .{ .uid = 666, .operation = .{ .discs = &discs } });
    avatar.equipment.one = .fromUid(f.player.equipment.items[0].uid);
    avatar.equipment.two = .fromUid(f.player.equipment.items[1].uid);
    var start: pb.StartHadalZoneBattleCsReq = .{ .zone_id = 61001, .layer_index = 1, .first_room_buddy_id = @backingInt(f.player.buddies.items[1].id) };
    try start.first_room_avatar_id_list.append(a, 1011);
    try start.second_room_avatar_id_list.append(a, 1021);
    const result = try f.request(a, start);
    const scene = try decoded(pb.EnterSceneScNotify, a, result.outgoing.items[0]);
    try std.testing.expectEqual(6100101, scene.scene.?.scene_id);
    try std.testing.expectEqual(1227000001, scene.dungeon.?.quest_id);
    try std.testing.expectEqual(13, scene.dungeon.?.quest_type);
    const units = scene.dungeon.?.avatar_list.items;
    try std.testing.expectEqual(2, units.len);
    try std.testing.expectEqual(1021, units[1].avatar_id);
    const inventory = scene.dungeon.?.dungeon_package_info.?;
    try std.testing.expectEqual(1, inventory.weapon_list.items.len);
    try std.testing.expectEqual(2, inventory.equip_list.items.len);
    try std.testing.expectEqual(2, scene.dungeon.?.buddy_list.items.len);
    for ([_][2]i32{ .{ 1, 7838 }, .{ 1111, 7838 }, .{ 1121, 828 }, .{ 1131, 532 }, .{ 1201, 2340 }, .{ 1122, 136 } }) |expected| {
        for (units[0].properties.items) |pair| {
            if (pair.key == expected[0]) {
                try std.testing.expectEqual(expected[1], pair.value);
                break;
            }
        } else return error.MissingBattleProperty;
    }
    try std.testing.expectEqual(0, (try decoded(pb.StartHadalZoneBattleScRsp, a, result.outgoing.items[1])).retcode);
    // Valid 16-bit custom inputs can exceed the signed 32-bit game wire field.
    f.player.equipment.items[0].properties.slice()[1] = .{ .key = 12103, .base_value = 65535, .add_value = 65535 };
    const overflow = try f.request(a, start);
    try std.testing.expectEqual(1, overflow.outgoing.items.len);
    try std.testing.expectEqual(pb.Retcode.avatar_param_error.int(), (try decoded(pb.StartHadalZoneBattleScRsp, a, overflow.outgoing.items[0])).retcode);
}

test "battle entry preserves nonzero RP and EP limits from fixed character templates" {
    var f = try Fixture.init();
    defer f.deinit();
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var start: pb.StartHadalZoneBattleCsReq = .{ .zone_id = 61001, .layer_index = 1 };
    try start.first_room_avatar_id_list.appendSlice(a, &.{ 1051, 1601 });
    const result = try f.request(a, start);
    const scene = try decoded(pb.EnterSceneScNotify, a, result.outgoing.items[0]);
    const units = scene.dungeon.?.avatar_list.items;
    try std.testing.expectEqual(2, units.len);
    // Independent values from the pinned AvatarBattleTemplateTb: 1051 has
    // rp_max=120; 1601 has ep_max=150. These are final wire properties 119/120.
    for (units, [_]u32{ 1051, 1601 }, [_]u32{ 119, 120 }, [_]i32{ 120, 150 }) |unit, id, key, expected| {
        try std.testing.expectEqual(id, unit.avatar_id);
        for (unit.properties.items) |property| {
            if (property.key != key) continue;
            try std.testing.expectEqual(expected, property.value);
            break;
        } else return error.MissingBattleProperty;
    }
}

test "free training takes owned agents with equipment and acknowledges unsupported drills without a scene" {
    var f = try Fixture.init();
    defer f.deinit();
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    f.player.avatars.items[0].weapon_uid = .fromUid(f.player.weapons.items[0].uid);
    var start_req: pb.StartTrainingQuestCsReq = .{ .quest_id = 12254000 };
    try start_req.avatar_id_list.append(a, 1011);
    const result = try f.request(a, start_req);
    const enter = try decoded(pb.EnterSceneScNotify, a, result.outgoing.items[0]);
    try std.testing.expectEqual(3, enter.scene.?.scene_type);
    try std.testing.expectEqual(290, enter.scene.?.play_type);
    try std.testing.expectEqual(19, enter.scene.?.enemy_property_scale);
    try std.testing.expectEqual(19800014, enter.scene.?.scene_id);
    try std.testing.expect(enter.scene.?.fight_scene_data.?.scene_reward != null and enter.scene.?.fight_scene_data.?.scene_perform != null);
    const package = enter.dungeon.?.dungeon_package_info.?;
    try std.testing.expectEqual(1011, package.avatar_list.items[0].id);
    try std.testing.expectEqual(@backingInt(f.player.weapons.items[0].uid), package.weapon_list.items[0].uid);
    try std.testing.expectEqual(@as(usize, 1), enter.dungeon.?.avatar_list.items.len);
    try std.testing.expect(enter.dungeon.?.avatar_list.items[0].properties.items.len > 0);
    try std.testing.expectEqual(@as(usize, 0), enter.dungeon.?.buddy_list.items.len);
    try std.testing.expectEqual(cmdIdOf(pb.DummyScRsp), result.outgoing.items[1].command);
    var req: pb.StartTrainingQuestCsReq = .{ .quest_id = 12254000 };
    for ([_][]const u32{ &.{}, &.{1011}, &.{ 1011, 1021 }, &.{ 1011, 1021, 1031 }, &.{ 1011, 1021, 1031, 1011 }, &.{ 1011, 999999 } }, [_]bool{ false, true, true, true, false, false }) |party, ok| {
        req.avatar_id_list.clearRetainingCapacity();
        try req.avatar_id_list.appendSlice(a, party);
        const answer = try f.request(a, req);
        try std.testing.expectEqual(@as(usize, if (ok) 2 else 1), answer.outgoing.items.len);
        const ack = answer.outgoing.items[answer.outgoing.items.len - 1];
        try std.testing.expect(ack.command == cmdIdOf(pb.DummyScRsp) and ack.reply_to == 77 and !answer.changed);
        if (ok) {
            try std.testing.expectEqual(party.len, (try decoded(pb.EnterSceneScNotify, a, answer.outgoing.items[0])).dungeon.?.dungeon_package_info.?.avatar_list.items.len);
            try std.testing.expectEqual(0, ack.body.len);
        } else {
            _ = try expectDummyFail(a, ack);
        }
    }
}

test "shared calendar rejects a partial batch, survives replacement and refuses damaged saves" {
    var f = try Fixture.init();
    defer f.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = std.testing.io;
    const initial = try Hadal.Calendar.load(io, tmp.dir, allocator, &f.assets);
    try std.testing.expectEqual(Hadal.Calendar{}, initial);
    try initial.save(io, tmp.dir);
    const first: Hadal.Change = .{ .entrance_id = 9, .zone_id = 690431 };
    var current = initial;
    for ([_]u32{ 0, 2, 3, 4, 10, 11, 12, 13, 14, 15, 17, 18, 19, 900, 901 }) |fixed| {
        try std.testing.expectError(error.NotEditableEntrance, current.updated(&f.assets, &.{ first, .{ .entrance_id = fixed, .zone_id = 690431 } }));
    }
    for ([_]u32{ 0, 61001, 700001, 890011, 62001, 620661, 690512 }) |zone| {
        try std.testing.expectError(error.ZoneEntranceMismatch, current.updated(&f.assets, &.{ first, .{ .entrance_id = 9, .zone_id = zone } }));
    }
    for ([_]u32{ 0, 61001, 61002, 61003, 700001, 700078, 890011, 690431, 6905411, 690502 }) |zone| {
        try std.testing.expectError(error.ZoneEntranceMismatch, current.updated(&f.assets, &.{ first, .{ .entrance_id = 1, .zone_id = zone } }));
    }
    try std.testing.expectEqual(initial, current);
    current = try current.updated(&f.assets, &.{
        first,
        .{ .entrance_id = 16, .zone_id = 690432 },
        .{ .entrance_id = 1, .zone_id = 62001 },
    });
    try std.testing.expectEqual([2]u32{ 690431, 690432 }, current.zones);
    try std.testing.expectEqual([1]u32{62001}, current.shiyu_zones);
    try current.save(io, tmp.dir);
    try std.testing.expectEqual(current, try Hadal.Calendar.load(io, tmp.dir, allocator, &f.assets));
    const bytes = try tmp.dir.readFileAlloc(io, Hadal.Calendar.filename, allocator, .unlimited);
    defer allocator.free(bytes);
    try std.testing.expectEqual(20, bytes.len);
    try std.testing.expectEqualStrings("PYROISC4", bytes[0..8]);
    try tmp.dir.writeFile(io, .{ .sub_path = Hadal.Calendar.filename, .data = bytes[0 .. bytes.len - 1] });
    try std.testing.expectError(error.InvalidCalendarFile, Hadal.Calendar.load(io, tmp.dir, allocator, &f.assets));
    const extended = try std.mem.concat(allocator, u8, &.{ bytes, "x" });
    defer allocator.free(extended);
    try tmp.dir.writeFile(io, .{ .sub_path = Hadal.Calendar.filename, .data = extended });
    try std.testing.expectError(error.InvalidCalendarFile, Hadal.Calendar.load(io, tmp.dir, allocator, &f.assets));
    // Corrupt Deadly Assault slot in PYROISC4.
    var bad_da = try allocator.dupe(u8, bytes);
    defer allocator.free(bad_da);
    std.mem.writeInt(u32, bad_da[8..12], 62001, .little);
    try tmp.dir.writeFile(io, .{ .sub_path = Hadal.Calendar.filename, .data = bad_da });
    try std.testing.expectError(error.ZoneEntranceMismatch, Hadal.Calendar.load(io, tmp.dir, allocator, &f.assets));
    // Corrupt Shiyu slot in PYROISC4 (with Deadly Assault ID or non-Shiyu 700001).
    for ([_]u32{ 690431, 61001, 700001, 0 }) |corrupt_shiyu| {
        var bad_shiyu = try allocator.dupe(u8, bytes);
        defer allocator.free(bad_shiyu);
        std.mem.writeInt(u32, bad_shiyu[16..20], corrupt_shiyu, .little);
        try tmp.dir.writeFile(io, .{ .sub_path = Hadal.Calendar.filename, .data = bad_shiyu });
        try std.testing.expectError(error.ZoneEntranceMismatch, Hadal.Calendar.load(io, tmp.dir, allocator, &f.assets));
    }
}

test "legacy PYROISC1, PYROISC2 and PYROISC3 calendars load read-only with strict corruption checks" {
    var f = try Fixture.init();
    defer f.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = std.testing.io;

    // PYROISC1 (64 B): preserves editable Assault (9, 16) and Shiyu (1), restores fixed entrances (13, 14).
    const old_zones = [_]u32{ 890011, 62001, 61001, 61002, 61003, 690431, 6905511, 6905611, 62002, 6905411, 690502, 6905421, 6905521, 6905621 };
    var c1_bytes: [64]u8 = undefined;
    @memcpy(c1_bytes[0..8], "PYROISC1");
    for (old_zones, 0..) |zone, i| std.mem.writeInt(u32, c1_bytes[8 + i * 4 ..][0..4], zone, .little);
    try tmp.dir.writeFile(io, .{ .sub_path = Hadal.Calendar.filename, .data = &c1_bytes });
    const restored_c1 = try Hadal.Calendar.load(io, tmp.dir, allocator, &f.assets);
    try std.testing.expectEqual([2]u32{ 690431, 690502 }, restored_c1.zones);
    try std.testing.expectEqual([1]u32{62001}, restored_c1.shiyu_zones);
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const schedule = try restored_c1.schedule(arena.allocator(), &f.assets, 0);
    try std.testing.expectEqual(@as(u32, 62001), schedule.hadal_entrance_list.items[1].cur_zone_record.?.zone_id);
    try std.testing.expectEqual(@as(u32, 620671), schedule.hadal_entrance_list.items[8].cur_zone_record.?.zone_id);
    try std.testing.expectEqual(@as(u32, 620681), schedule.hadal_entrance_list.items[9].cur_zone_record.?.zone_id);
    const original_c1 = try tmp.dir.readFileAlloc(io, Hadal.Calendar.filename, allocator, .unlimited);
    defer allocator.free(original_c1);
    try std.testing.expectEqualSlices(u8, &c1_bytes, original_c1);
    // Even an ignored ordinary slot must be a valid old zone.
    std.mem.writeInt(u32, c1_bytes[8..12], 0, .little);
    try tmp.dir.writeFile(io, .{ .sub_path = Hadal.Calendar.filename, .data = &c1_bytes });
    try std.testing.expectError(error.UnknownZone, Hadal.Calendar.load(io, tmp.dir, allocator, &f.assets));

    // PYROISC3 (36 B): preserves editable Deadly Assault (9, 16), fills Shiyu (1) with asset default 620661, never rewrites.
    const c3_zones = [_]u32{ 690431, 6905511, 6905611, 690432, 6905421, 6905521, 6905621 };
    var c3_bytes: [36]u8 = undefined;
    @memcpy(c3_bytes[0..8], "PYROISC3");
    for (c3_zones, 0..) |zone, i| std.mem.writeInt(u32, c3_bytes[8 + i * 4 ..][0..4], zone, .little);
    try tmp.dir.writeFile(io, .{ .sub_path = Hadal.Calendar.filename, .data = &c3_bytes });
    const restored_c3 = try Hadal.Calendar.load(io, tmp.dir, allocator, &f.assets);
    try std.testing.expectEqual([2]u32{ 690431, 690432 }, restored_c3.zones);
    try std.testing.expectEqual([1]u32{620661}, restored_c3.shiyu_zones);
    const original_c3 = try tmp.dir.readFileAlloc(io, Hadal.Calendar.filename, allocator, .unlimited);
    defer allocator.free(original_c3);
    try std.testing.expectEqualSlices(u8, &c3_bytes, original_c3);
    // Corrupt slot in PYROISC3 is strictly rejected.
    std.mem.writeInt(u32, c3_bytes[12..16], 890011, .little);
    try tmp.dir.writeFile(io, .{ .sub_path = Hadal.Calendar.filename, .data = &c3_bytes });
    try std.testing.expectError(error.ZoneEntranceMismatch, Hadal.Calendar.load(io, tmp.dir, allocator, &f.assets));
    // Truncated PYROISC3 is rejected.
    try tmp.dir.writeFile(io, .{ .sub_path = Hadal.Calendar.filename, .data = c3_bytes[0 .. c3_bytes.len - 1] });
    try std.testing.expectError(error.InvalidCalendarFile, Hadal.Calendar.load(io, tmp.dir, allocator, &f.assets));
}

test "shared calendar queries from two players match the full online schedule notification" {
    var f = try Fixture.init();
    defer f.deinit();
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    var second = try Player.initNew(a, &f.assets, @fromBackingInt(@as(u32, 667)));
    const initial: Hadal.Calendar = .{};
    const calendar = try initial.updated(&f.assets, &.{
        .{ .entrance_id = 1, .zone_id = 62001 },
        .{ .entrance_id = 9, .zone_id = 690431 },
        .{ .entrance_id = 16, .zone_id = 690432 },
    });
    const unix_ms = 123456789;
    var notify: Messages.Result = .{};
    try notify.emit(a, 0, try calendar.notify(a, &f.assets, unix_ms));
    const synced = (try decoded(pb.PlayerSyncScNotify, a, notify.outgoing.items[0])).hadal_zone.?.sync_entrance_list.items;
    try std.testing.expectEqual(Hadal.defaults.len, synced.len);
    for ([_]*Player{ &f.player, &second }) |player| {
        var dirty = false;
        var sess: Session = .{};
        const reply = try Messages.handle(a, &f.assets, .{ .player = player, .allocator = allocator, .needs_save = &dirty }, &sess, codec.cmdId(pb.GetHadalZoneDataCsReq).?, "", 77, unix_ms, &calendar, &default_training, &default_practice);
        const entries = (try decoded(pb.GetHadalZoneDataScRsp, a, reply.outgoing.items[0])).hadal_entrance_list.items;
        try std.testing.expectEqual(Hadal.defaults.len, entries.len);
        try std.testing.expectEqual(@as(usize, 7), entries[1].cur_zone_record.?.layer_record_list.items.len);
        try std.testing.expectEqual(@as(usize, 3), entries[5].cur_zone_record.?.layer_record_list.items.len);
        for (entries, synced, Hadal.defaults) |entry, sync, default| {
            try std.testing.expectEqual(entry.entrance_id, sync.entrance_id);
            try std.testing.expectEqual(default.id, entry.entrance_id);
            try std.testing.expectEqual(entry.state, sync.state);
            const zone = entry.cur_zone_record.?;
            try std.testing.expectEqual(switch (default.id) {
                1 => @as(u32, 62001),
                9 => 690431,
                16 => 690432,
                else => default.zone,
            }, zone.zone_id);
            const record = sync.cur_zone_record_sync.?;
            try std.testing.expectEqual(zone.zone_id, record.zone_id);
            try std.testing.expectEqual(zone.begin_timestamp, record.begin_timestamp);
            try std.testing.expectEqual(zone.end_timestamp, record.end_timestamp);
            try std.testing.expectEqualDeep(zone.layer_record_list.items, record.layer_record_list.items);
        }
    }

    // Switching entrance 1 to a 5-layer group 301 rotation (620671) packs all 8 layer records consistently.
    const cal5 = try calendar.updated(&f.assets, &.{.{ .entrance_id = 1, .zone_id = 620671 }});
    const rsp5 = try cal5.schedule(a, &f.assets, unix_ms);
    const ntf5 = try cal5.notify(a, &f.assets, unix_ms);
    const shiyu_rsp = rsp5.hadal_entrance_list.items[1].cur_zone_record.?;
    const shiyu_ntf = ntf5.hadal_zone.?.sync_entrance_list.items[1].cur_zone_record_sync.?;
    try std.testing.expectEqual(@as(u32, 620671), shiyu_rsp.zone_id);
    try std.testing.expectEqual(@as(usize, 8), shiyu_rsp.layer_record_list.items.len);
    try std.testing.expectEqual(shiyu_rsp.zone_id, shiyu_ntf.zone_id);
    try std.testing.expectEqualDeep(shiyu_rsp.layer_record_list.items, shiyu_ntf.layer_record_list.items);
}

test "retired Shiyu C2 settings load as default Assault without rewriting" {
    var f = try Fixture.init();
    defer f.deinit();
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const io = std.testing.io;
    // Legacy C2 calendar payload carrying two Shiyu node IDs (62001, 62002).
    var bytes = [_]u8{ 'P', 'Y', 'R', 'O', 'I', 'S', 'C', '2', 0x31, 0xf2, 0, 0, 0x32, 0xf2, 0, 0 };
    try tmp.dir.writeFile(io, .{ .sub_path = Hadal.Calendar.filename, .data = &bytes });
    const restored = try Hadal.Calendar.load(io, tmp.dir, allocator, &f.assets);
    try std.testing.expectEqual(Hadal.Calendar{}, restored);
    const original = try tmp.dir.readFileAlloc(io, Hadal.Calendar.filename, allocator, .unlimited);
    defer allocator.free(original);
    try std.testing.expectEqualSlices(u8, &bytes, original);
    bytes[8] = 0;
    try tmp.dir.writeFile(io, .{ .sub_path = Hadal.Calendar.filename, .data = &bytes });
    try std.testing.expectError(error.InvalidCalendarFile, Hadal.Calendar.load(io, tmp.dir, allocator, &f.assets));
}

test "fixed calendar and hadal battle rooms follow reference quest IDs and reject absent quests" {
    var f = try Fixture.init();
    defer f.deinit();
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const response = try f.request(a, pb.GetHadalZoneDataCsReq{});
    const entries = (try decoded(pb.GetHadalZoneDataScRsp, a, response.outgoing.items[0])).hadal_entrance_list.items;
    try std.testing.expectEqual(14, entries.len);
    const expected_ids = [_]u32{ 901, 1, 2, 3, 4, 9, 10, 11, 13, 14, 16, 17, 18, 19 };
    for (entries, expected_ids) |entry, expected| {
        try std.testing.expectEqual(expected, entry.entrance_id);
        const zone = entry.cur_zone_record.?;
        const constant = expected == 2 or expected == 3;
        try std.testing.expectEqual(@as(pb.EntranceType, if (constant) .constant else .scheduled), entry.entrance_type);
        try std.testing.expectEqual(@as(i64, if (constant) 0 else 37056), zone.begin_timestamp);
        try std.testing.expectEqual(@as(i64, if (constant) 0 else 1333056), zone.end_timestamp);
        try std.testing.expect(zone.layer_record_list.items.len > 0);
    }
    // Independent values from the pinned Changes.Layer and HadalZoneQuest tables.
    const Case = struct { zone: u32, layer: u32, room: u32, scene: u32, quest: u32, play: u32, scale: u32 };
    const cases = [_]Case{
        .{ .zone = 61002, .layer = 1, .room = 0, .scene = 6100201, .quest = 1227000011, .play = 209, .scale = 17 },
        .{ .zone = 61003, .layer = 1, .room = 0, .scene = 6100201, .quest = 1227000011, .play = 209, .scale = 17 },
        .{ .zone = 62001, .layer = 7, .room = 0, .scene = 6200107, .quest = 1227010007, .play = 209, .scale = 17 },
        .{ .zone = 620661, .layer = 1, .room = 0, .scene = 6200101, .quest = 1227010001, .play = 209, .scale = 17 },
        .{ .zone = 620661, .layer = 5, .room = 1, .scene = 6201051, .quest = 1227010151, .play = 303, .scale = 61 },
        .{ .zone = 6905411, .layer = 1, .room = 0, .scene = 6900101, .quest = 1227090001, .play = 224, .scale = 33 },
        .{ .zone = 890011, .layer = 1, .room = 0, .scene = 6900404, .quest = 1227010176, .play = 224, .scale = 33 },
    };
    for (cases) |case| {
        var start: pb.StartHadalZoneBattleCsReq = .{ .zone_id = case.zone, .layer_index = case.layer, .room_index = case.room, .first_room_buddy_id = 50002, .layer_item_id = 42 };
        try start.first_room_avatar_id_list.append(a, 1011);
        try start.second_room_avatar_id_list.append(a, 1021);
        const result = try f.request(a, start);
        const enter = try decoded(pb.EnterSceneScNotify, a, result.outgoing.items[0]);
        const scene = enter.scene.?;
        try std.testing.expectEqual(case.scene, scene.scene_id);
        try std.testing.expectEqual(case.play, scene.play_type);
        try std.testing.expectEqual(case.scale, scene.enemy_property_scale);
        try std.testing.expectEqual(case.quest, enter.dungeon.?.quest_id);
        try std.testing.expectEqual(case.zone, scene.hadal_zone_scene_data.?.zone_id);
        try std.testing.expectEqual(case.room, scene.hadal_zone_scene_data.?.room_index);
        try std.testing.expectEqual(42, scene.hadal_zone_scene_data.?.layer_item_id);
        try std.testing.expectEqual(50002, enter.dungeon.?.buddy_list.items[1].buddy_id);
        try std.testing.expect(enter.dungeon.?.avatar_list.items[1].properties.items.len > 0);
    }
    for ([_]struct { req: pb.StartHadalZoneBattleCsReq, expected: i32 }{
        .{ .req = .{ .zone_id = 620661, .layer_index = 1, .room_index = 1 }, .expected = pb.Retcode.quest_not_found.int() },
        .{ .req = .{ .zone_id = 620661, .layer_index = 0xffffffff, .room_index = 1 }, .expected = pb.Retcode.quest_not_found.int() },
        .{ .req = .{ .zone_id = 100, .layer_index = 1 }, .expected = pb.Retcode.quest_not_found.int() },
        .{ .req = .{ .zone_id = 61002, .layer_index = 1, .second_room_buddy_id = 999999 }, .expected = pb.Retcode.avatar_param_error.int() },
    }) |bad| {
        const result = try f.request(a, bad.req);
        try std.testing.expectEqual(1, result.outgoing.items.len);
        try std.testing.expectEqual(bad.expected, (try decoded(pb.StartHadalZoneBattleScRsp, a, result.outgoing.items[0])).retcode);
    }
}

test "big scene floor flow, portal queries, form switch, hadal retry and settlement work end to end" {
    var f = try Fixture.init();
    defer f.deinit();
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // Floor blocked / active / member list queries.
    const floor = f.assets.world.floors[0];
    const blocked = try f.request(a, pb.GetFloorBlockedGroupListCsReq{ .floor_id = floor.id });
    try std.testing.expectEqual(0, (try decoded(pb.GetFloorBlockedGroupListScRsp, a, blocked.outgoing.items[0])).retcode);
    const active = try f.request(a, pb.GetFloorActiveGroupListCsReq{ .floor_id = floor.id });
    try std.testing.expectEqual(floor.group_ids.len, (try decoded(pb.GetFloorActiveGroupListScRsp, a, active.outgoing.items[0])).group_id_list.items.len);
    const members = try f.request(a, pb.GetFloorGroupMemberListCsReq{ .floor_id = floor.id });
    _ = try decoded(pb.GetFloorGroupMemberListScRsp, a, members.outgoing.items[0]);

    // Team replace + EnterFloor + EnterFloorDone + Move + Rollback + EnterSection.
    var replace: pb.BigSceneTeamReplaceCsReq = .{};
    try replace.new_team_avatar_id_list.appendSlice(a, &.{ 1011, 1021 });
    const replaced = try f.request(a, replace);
    try std.testing.expect(replaced.changed);
    const bs_sync = try decoded(pb.PlayerSyncScNotify, a, replaced.outgoing.items[0]);
    try std.testing.expect(bs_sync.big_scene.?.is_team_replaced);
    try std.testing.expectEqual(2, bs_sync.big_scene.?.cur_scene_avatar_list.items.len);

    const enter = try f.request(a, pb.EnterFloorCsReq{
        .floor_id = floor.id,
        .rollback_point = .{ .position = .{ .x = 10, .y = 0, .z = 20 }, .rotation = .{ .y = 90 } },
    });
    try std.testing.expect(enter.changed);
    const enter_notify = try decoded(pb.EnterFloorScNotify, a, enter.outgoing.items[0]);
    try std.testing.expectEqual(floor.id, enter_notify.floor_id);

    const done = try f.request(a, pb.EnterFloorDoneCsReq{ .floor_md5 = floor.md5, .floor_version = 1 });
    try std.testing.expect(done.outgoing.items.len >= 2);
    const master_notify = try decoded(pb.SceneEntityAppearScNotify, a, done.outgoing.items[0]);
    try std.testing.expectEqual(1011, master_notify.entity_list.items[0].entity.?.Avatar.avatar_id);

    const rbp = try f.request(a, pb.ActiveRollbackPointCsReq{
        .rollback_point = .{ .position = .{ .x = 30, .y = 5, .z = 40 }, .rotation = .{ .y = 180 } },
    });
    try std.testing.expect(rbp.changed);

    const move = try f.request(a, pb.SceneEntityMoveCsReq{
        .floor_id = floor.id,
        .entity_motion = .{ .entity_id = f.session.view_objects.?.master_entity_id, .position = .{ .x = 30, .y = 5, .z = 40 } },
    });
    try std.testing.expect(move.outgoing.items.len >= 1);

    // Time change while in big scene emits EnterFloorScNotify and clears active view objects.
    const night_bs = try f.request(a, pb.ModMainCityTimeCsReq{ .time_period = 4 });
    try std.testing.expectEqual(@as(u16, codec.cmdId(pb.EnterFloorScNotify).?), night_bs.outgoing.items[0].command);
    try std.testing.expect(f.session.view_objects == null);

    // Returning to a city section clears cur_floor_id and populates default section NPCs (e.g. 101).
    const sec101 = try f.request(a, pb.EnterSectionCsReq{ .section_id = 101 });
    try std.testing.expectEqual(0, f.player.big_scene.cur_floor_id);
    const sec_scene = try decoded(pb.EnterSceneScNotify, a, sec101.outgoing.items[0]);
    try std.testing.expect(sec_scene.scene.?.hall_scene_data.?.npc_list.items.len > 0);

    // Teleport UI and tip fallback interactions.
    const tp = try f.request(a, pb.InteractWithUnitCsReq{ .interact_id = 10000021 });
    const tp_ev = try decoded(pb.SectionEventScNotify, a, tp.outgoing.items[0]);
    try std.testing.expectEqual(81, @backingInt(tp_ev.action_list.items[0].action_type.?));

    const tip = try f.request(a, pb.InteractWithUnitCsReq{ .interact_id = 99999999 });
    const tip_ev = try decoded(pb.SectionEventScNotify, a, tip.outgoing.items[0]);
    try std.testing.expectEqual(8, @backingInt(tip_ev.action_list.items[0].action_type.?));

    // AvatarSetForm + ModAvatar form resolution.
    const set_form = try f.request(a, pb.AvatarSetFormCsReq{ .avatar_id = 1501, .form_id = 1502 });
    try std.testing.expect(set_form.changed);
    _ = try f.request(a, pb.ModAvatarCsReq{ .control_avatar_id = 2011, .control_guise_avatar_id = 1502 });
    try std.testing.expectEqual(1502, f.player.effectiveGuiseId());

    // Hadal retry + room stat + EndBattle settlement notify.
    const retry_fail = try f.request(a, pb.RestartHadalZoneBattleCsReq{});
    try std.testing.expectEqual(@as(usize, 1), retry_fail.outgoing.items.len);
    try std.testing.expectEqual(@as(u32, 77), retry_fail.outgoing.items[0].reply_to);
    const retry_fail_rsp = try decoded(pb.RestartHadalZoneBattleScRsp, a, retry_fail.outgoing.items[0]);
    try std.testing.expectEqual(pb.Retcode.dungeon_no_retry.int(), retry_fail_rsp.retcode);

    var start: pb.StartHadalZoneBattleCsReq = .{ .zone_id = 61001, .layer_index = 1 };
    try start.first_room_avatar_id_list.append(a, 1011);
    _ = try f.request(a, start);
    const retried = try f.request(a, pb.RestartHadalZoneBattleCsReq{});
    try std.testing.expectEqual(@as(usize, 2), retried.outgoing.items.len);
    try std.testing.expectEqual(@as(u32, 0), retried.outgoing.items[0].reply_to);
    try std.testing.expectEqual(cmdIdOf(pb.EnterSceneScNotify), retried.outgoing.items[0].command);
    try std.testing.expectEqual(@as(u32, 77), retried.outgoing.items[1].reply_to);
    const retried_rsp = try decoded(pb.RestartHadalZoneBattleScRsp, a, retried.outgoing.items[1]);
    try std.testing.expectEqual(@as(i32, 0), retried_rsp.retcode);

    var av_rec: pb.BattleDataRecord = .{};
    try av_rec.avatar_member_list.append(a, .{ .avatar_id = 1011, .damage = 5000 });
    _ = try f.request(a, pb.HadalStatEndRoomCsReq{ .result = .{ .result = 1, .battle_data_record = av_rec } });
    const ended = try f.request(a, pb.EndBattleCsReq{ .fight_result = .{ .result = 1 } });
    const dq = try decoded(pb.DungeonQuestFinishedScNotify, a, ended.outgoing.items[0]);
    try std.testing.expectEqual(4, dq.rank);
    try std.testing.expectEqual(1, dq.dungeon_summary.?.hadal_summary.?.battle_data_record_map.items.len);
}

test "post girl changes sync, persist and reject invalid selections" {
    var fixture = try Fixture.init();
    defer fixture.deinit();
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // Legacy schema 1 saves without post_girl fall back to the default dynamic wallpaper.
    fixture.player.post_girl.show_ids.clearRetainingCapacity();
    const legacy_misc = (try decoded(pb.GetMiscDataScRsp, a, (try fixture.request(a, pb.GetMiscDataCsReq{})).outgoing.items[0])).data.?;
    try std.testing.expectEqualSlices(u32, &.{Player.default_post_girl_id}, legacy_misc.post_girl.?.show_post_girl_id_list.items);

    var single_req: pb.ModPostGirlCsReq = .{};
    try single_req.show_post_girl_id_list.append(a, 3510000);
    const single = try fixture.request(a, single_req);
    try std.testing.expect(single.changed);
    try std.testing.expectEqual(0, single.outgoing.items[0].reply_to);
    const single_sync = try decoded(pb.PlayerSyncScNotify, a, single.outgoing.items[0]);
    try std.testing.expectEqualSlices(u32, &.{3510000}, single_sync.misc.?.post_girl.?.show_post_girl_id_list.items);
    try std.testing.expect(!single_sync.misc.?.post_girl.?.post_girl_random_toggle);
    try expectReceipt(single.outgoing.items[1]);

    var multi_req: pb.ModPostGirlCsReq = .{ .post_girl_random_toggle = true };
    try multi_req.show_post_girl_id_list.appendSlice(a, &.{ 3510000, Player.default_post_girl_id });
    const multi = try fixture.request(a, multi_req);
    try std.testing.expect(multi.changed);
    const multi_sync = try decoded(pb.PlayerSyncScNotify, a, multi.outgoing.items[0]);
    try std.testing.expectEqualSlices(u32, &.{ 3510000, Player.default_post_girl_id }, multi_sync.misc.?.post_girl.?.show_post_girl_id_list.items);
    try std.testing.expect(multi_sync.misc.?.post_girl.?.post_girl_random_toggle);
    try expectReceipt(multi.outgoing.items[1]);

    const readback = (try decoded(pb.GetMiscDataScRsp, a, (try fixture.request(a, pb.GetMiscDataCsReq{})).outgoing.items[0])).data.?;
    try std.testing.expectEqualSlices(u32, &.{ 3510000, Player.default_post_girl_id }, readback.post_girl.?.show_post_girl_id_list.items);
    try std.testing.expect(readback.post_girl.?.post_girl_random_toggle);

    const same = try fixture.request(a, multi_req);
    try std.testing.expect(!same.changed);
    try expectReceipt(same.outgoing.items[1]);

    const empty = try fixture.request(a, pb.ModPostGirlCsReq{});
    try std.testing.expect(!empty.changed);
    try std.testing.expectEqual(pb.Retcode.invalid_request_data, try expectDummyFail(a, empty.outgoing.items[0]));

    var bad_req: pb.ModPostGirlCsReq = .{};
    try bad_req.show_post_girl_id_list.append(a, 9999999);
    const bad = try fixture.request(a, bad_req);
    try std.testing.expect(!bad.changed);
    try std.testing.expectEqual(pb.Retcode.invalid_request_data, try expectDummyFail(a, bad.outgoing.items[0]));

    var dup_req: pb.ModPostGirlCsReq = .{};
    try dup_req.show_post_girl_id_list.appendSlice(a, &.{ Player.default_post_girl_id, Player.default_post_girl_id });
    const dup = try fixture.request(a, dup_req);
    try std.testing.expect(!dup.changed);
    try std.testing.expectEqual(pb.Retcode.invalid_request_data, try expectDummyFail(a, dup.outgoing.items[0]));

    try std.testing.expectEqualSlices(u32, &.{ 3510000, Player.default_post_girl_id }, fixture.player.post_girl.show_ids.items);
    try std.testing.expect(fixture.player.post_girl.random_toggle);
    try fixture.player.validate(&fixture.assets);
}

test "RestartHadalZoneBattle uses active protocol IDs, decodes flag fields, and encodes XOR retcodes" {
    const req_cmd = cmdIdOf(pb.RestartHadalZoneBattleCsReq);
    const rsp_cmd = cmdIdOf(pb.RestartHadalZoneBattleScRsp);
    try std.testing.expectEqual(@as(u16, 6876), req_cmd);
    try std.testing.expectEqual(@as(u16, 5586), rsp_cmd);
    try std.testing.expectEqualStrings("RestartHadalZoneBattleCsReq", Messages.requestName(req_cmd).?);
    try std.testing.expect(Messages.requestName(3263) == null);
    try std.testing.expectEqualStrings("challenge retry", Messages.activity(req_cmd).?);

    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // RestartHadalZoneBattleCsReq fields 8 and 11 (bool = true) must decode cleanly.
    const raw_req = [_]u8{ 0x40, 0x01, 0x58, 0x01 };
    var req_reader: std.Io.Reader = .fixed(&raw_req);
    _ = try codec.decode(.main, pb.RestartHadalZoneBattleCsReq, a, &req_reader);

    for ([_]i32{ 0, pb.Retcode.dungeon_no_retry.int(), -1 }) |retcode| {
        const encoded = try codec.encodeAlloc(.main, a, pb.RestartHadalZoneBattleScRsp{ .retcode = retcode });
        var rsp_reader: std.Io.Reader = .fixed(encoded);
        const roundtrip = try codec.decode(.main, pb.RestartHadalZoneBattleScRsp, a, &rsp_reader);
        try std.testing.expectEqual(retcode, roundtrip.retcode);
    }

    var f = try Fixture.init();
    defer f.deinit();
    try std.testing.expectError(error.UnsupportedCommand, handle(a, allocator, &f.assets, &f.player, &f.session, 3263, "", 77, 123456789));

    var start: pb.StartHadalZoneBattleCsReq = .{ .zone_id = 61001, .layer_index = 1 };
    try start.first_room_avatar_id_list.append(a, 1011);
    _ = try f.request(a, start);

    const obf_retried = try handle(a, allocator, &f.assets, &f.player, &f.session, req_cmd, &raw_req, 77, 123456789);
    try std.testing.expectEqual(@as(usize, 2), obf_retried.outgoing.items.len);
    try std.testing.expectEqual(cmdIdOf(pb.EnterSceneScNotify), obf_retried.outgoing.items[0].command);
    const obf_rsp = try decoded(pb.RestartHadalZoneBattleScRsp, a, obf_retried.outgoing.items[1]);
    try std.testing.expectEqual(@as(i32, 0), obf_rsp.retcode);

    // Trigger buildHadalEnterNotify failure on retry after removing the deployed avatar.
    f.player.avatars.clearRetainingCapacity();
    const avatar_err = try f.request(a, pb.RestartHadalZoneBattleCsReq{});
    try std.testing.expectEqual(@as(usize, 1), avatar_err.outgoing.items.len);
    const avatar_rsp = try decoded(pb.RestartHadalZoneBattleScRsp, a, avatar_err.outgoing.items[0]);
    try std.testing.expectEqual(pb.Retcode.avatar_param_error.int(), avatar_rsp.retcode);
}

test "photo master mode and system keybind settings validate, sync and persist" {
    var f = try Fixture.init();
    defer f.deinit();
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // Master mode toggle (3750) updates player state and emits PlayerSyncScNotify.
    const toggle = try f.request(a, pb.CameraMasterModeToggleCsReq{ .master_mode = true });
    try std.testing.expect(toggle.changed);
    const sync = try decoded(pb.PlayerSyncScNotify, a, toggle.outgoing.items[0]);
    try std.testing.expect(sync.misc.?.photo_camera.?.master_mode);
    try expectReceipt(toggle.outgoing.items[1]);
    const misc_rsp = try decoded(pb.GetMiscDataScRsp, a, (try f.request(a, pb.GetMiscDataCsReq{})).outgoing.items[0]);
    try std.testing.expect(misc_rsp.data.?.photo_camera.?.master_mode);
    try std.testing.expectEqual(f.assets.photo_filters.len, misc_rsp.data.?.photo_camera.?.photo_filter.items.len);

    // ModSystemSettingsCsReq (9689): skip -1 values, reject duplicate keys, persist and return via 683/8356.
    var mod_kb: pb.ModSystemSettingsCsReq = .{ .type = 4, .input_settings = .{} };
    try mod_kb.input_settings.?.input_key_map.appendSlice(a, &.{
        .{ .key = 1, .value = 17 },
        .{ .key = 2, .value = -1 },
    });
    const kb_res = try f.request(a, mod_kb);
    try std.testing.expect(kb_res.changed);
    try expectReceipt(kb_res.outgoing.items[0]);

    var dup_kb: pb.ModSystemSettingsCsReq = .{ .type = 4, .input_settings = .{} };
    try dup_kb.input_settings.?.input_key_map.appendSlice(a, &.{
        .{ .key = 1, .value = 17 },
        .{ .key = 2, .value = 17 },
    });
    const dup_res = try f.request(a, dup_kb);
    try std.testing.expect(!dup_res.changed);
    try std.testing.expectEqual(pb.Retcode.invalid_request_data, try expectDummyFail(a, dup_res.outgoing.items[0]));

    const read_rsp = try decoded(pb.GetSystemSettingsScRsp, a, (try f.request(a, pb.GetSystemSettingsCsReq{ .type = 4 })).outgoing.items[0]);
    try std.testing.expectEqual(@as(i32, 0), read_rsp.retcode);
    try std.testing.expectEqual(@as(usize, 2), read_rsp.system_settings.?.input_settings_map.items.len);
    const saved_map = read_rsp.system_settings.?.input_settings_map.items[0].value.?.input_key_map.items;
    try std.testing.expectEqual(@as(usize, 1), saved_map.len);
    try std.testing.expectEqual(@as(i32, 17), saved_map[0].value);
}

test "drive disc lock, discard and decompose mutate inventory, emit del IDs and reject equipped or locked" {
    var f = try Fixture.init();
    defer f.deinit();
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const main_prop = [_]Player.Equipment.Property{.{ .key = 11103, .base_value = 550, .add_value = 1 }};
    _ = try Admin.apply(a, &f.assets, f.edit(), .{ .uid = 666, .operation = .{ .discs = &.{
        .{ .id = 31041, .level = 15, .star = 5, .properties = &main_prop },
        .{ .id = 31041, .level = 15, .star = 5, .properties = &main_prop },
        .{ .id = 31041, .level = 15, .star = 5, .properties = &main_prop },
    } } });
    const d1 = @backingInt(f.player.equipment.items[0].uid);
    const d2 = @backingInt(f.player.equipment.items[1].uid);
    const d3 = @backingInt(f.player.equipment.items[2].uid);

    // Equip d1 on 1011 slot 1.
    _ = try f.request(a, pb.EquipmentDressCsReq{ .avatar_id = 1011, .dress_index = 1, .equip_uid = d1 });

    // Lock d2 (clears trashed) and discard d3.
    const lock_res = try f.request(a, pb.EquipLockCsReq{ .equip_uid = d2, .locked = true });
    try std.testing.expect(lock_res.changed);
    try expectReceipt(lock_res.outgoing.items[1]);
    try std.testing.expect(f.player.equipment.items[1].locked);

    const trash_res = try f.request(a, pb.EquipDiscardCsReq{ .equip_uid = d3, .trashed = true });
    try std.testing.expect(trash_res.changed);
    try expectReceipt(trash_res.outgoing.items[1]);
    try std.testing.expect(f.player.equipment.items[2].trashed);

    // Reject decomposing equipped (d1) or locked (d2).
    var bad_eq: pb.EquipDecomposeCsReq = .{};
    try bad_eq.equip_uid_list.append(a, d1);
    try std.testing.expectEqual(pb.Retcode.invalid_request_data, try expectDummyFail(a, (try f.request(a, bad_eq)).outgoing.items[0]));

    var bad_lock: pb.EquipDecomposeCsReq = .{};
    try bad_lock.equip_uid_list.append(a, d2);
    try std.testing.expectEqual(pb.Retcode.invalid_request_data, try expectDummyFail(a, (try f.request(a, bad_lock)).outgoing.items[0]));

    // Decompose trashed/unlocked d3 and verify del_ids in ExtItemSync.
    var decomp: pb.EquipDecomposeCsReq = .{};
    try decomp.equip_uid_list.append(a, d3);
    const dec_res = try f.request(a, decomp);
    try std.testing.expect(dec_res.changed);
    const dec_sync = try decoded(pb.PlayerSyncScNotify, a, dec_res.outgoing.items[0]);
    try std.testing.expectEqualSlices(u32, &.{d3}, dec_sync.item.?.del_ids_1.items);
    try std.testing.expectEqualSlices(u32, &.{d3}, dec_sync.item.?.del_ids_5.items);
    try std.testing.expectEqualSlices(u32, &.{d3}, dec_sync.item.?.del_ids_7.items);
    try std.testing.expectEqualSlices(u32, &.{d3}, dec_sync.item.?.del_ids_14.items);
    try std.testing.expectEqualSlices(u32, &.{d3}, dec_sync.item.?.del_ids_15.items);
    try expectReceipt(dec_res.outgoing.items[1]);
    try std.testing.expectEqual(@as(usize, 2), f.player.equipment.items.len);
}

test "decomposing a middle disc leaves a hole that Admin.apply refills without overwriting existing discs" {
    var f = try Fixture.init();
    defer f.deinit();
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const base_spec: Admin.DiscSpec = .{
        .id = 31041,
        .level = 15,
        .star = 5,
        .properties = &.{.{ .key = 11103, .base_value = 550, .add_value = 1 }},
    };
    _ = try Admin.apply(a, &f.assets, f.edit(), .{ .uid = 666, .operation = .{ .discs = &.{ base_spec, base_spec, base_spec, base_spec } } });
    try std.testing.expectEqual(@as(usize, 4), f.player.equipment.items.len);
    const d0 = @backingInt(f.player.equipment.items[0].uid);
    const d1 = @backingInt(f.player.equipment.items[1].uid);
    const d2 = @backingInt(f.player.equipment.items[2].uid);
    const d3 = @backingInt(f.player.equipment.items[3].uid);
    try std.testing.expectEqual(@as(u32, 0x20000), d0);
    try std.testing.expectEqual(@as(u32, 0x20001), d1);
    try std.testing.expectEqual(@as(u32, 0x20002), d2);
    try std.testing.expectEqual(@as(u32, 0x20003), d3);

    // Equip d0 on 1011 slot 1, lock d1, keep d3 unlocked, and decompose middle disc d2.
    _ = try f.request(a, pb.EquipmentDressCsReq{ .avatar_id = 1011, .dress_index = 1, .equip_uid = d0 });
    _ = try f.request(a, pb.EquipLockCsReq{ .equip_uid = d1, .locked = true });

    var decomp: pb.EquipDecomposeCsReq = .{};
    try decomp.equip_uid_list.append(a, d2);
    const dec_res = try f.request(a, decomp);
    try std.testing.expect(dec_res.changed);
    try std.testing.expectEqual(@as(usize, 3), f.player.equipment.items.len);
    try std.testing.expect(f.player.equip(@fromBackingInt(d2)) == null);

    // Creating 3 new discs must refill the d2 hole (0x20002) and allocate 0x20004, 0x20005
    // while preserving d0 (equipped), d1 (locked), and d3 untouched.
    const new_spec: Admin.DiscSpec = .{
        .id = 31042,
        .level = 12,
        .star = 5,
        .properties = &.{.{ .key = 12103, .base_value = 316, .add_value = 1 }},
    };
    _ = try Admin.apply(a, &f.assets, f.edit(), .{ .uid = 666, .operation = .{ .discs = &.{ new_spec, new_spec, new_spec } } });
    try std.testing.expectEqual(@as(usize, 6), f.player.equipment.items.len);

    // Existing discs remain intact with original template, level, lock, and equipped state.
    const kept0 = f.player.equip(@fromBackingInt(d0)).?;
    const kept1 = f.player.equip(@fromBackingInt(d1)).?;
    const kept3 = f.player.equip(@fromBackingInt(d3)).?;
    try std.testing.expectEqual(@as(u32, 31041), @backingInt(kept0.id));
    try std.testing.expectEqual(@as(u32, 15), kept0.level);
    try std.testing.expect(kept1.locked);
    try std.testing.expectEqual(@as(u32, 31041), @backingInt(kept3.id));
    try std.testing.expectEqual(@as(u32, d0), @backingInt(f.player.avatar(@fromBackingInt(1011)).?.equipment.one));

    // Newly created discs received the refilled hole 0x20002 and fresh 0x20004..0x20005.
    try std.testing.expectEqual(@as(u32, 0x20002), @backingInt(f.player.equipment.items[3].uid));
    try std.testing.expectEqual(@as(u32, 0x20004), @backingInt(f.player.equipment.items[4].uid));
    try std.testing.expectEqual(@as(u32, 0x20005), @backingInt(f.player.equipment.items[5].uid));
    for (f.player.equipment.items[3..]) |added| {
        try std.testing.expectEqual(@as(u32, 31042), @backingInt(added.id));
        try std.testing.expectEqual(@as(u32, 12), added.level);
    }
    try f.player.validate(&f.assets);
}

test "minimalResponseType enforces descriptor cmd_id and SyncBuilder deduplicates updates" {
    try std.testing.expectEqual(pb.RestartHadalZoneBattleScRsp, Messages.minimalResponseType(pb.RestartHadalZoneBattleCsReq).?);
    try std.testing.expectEqual(pb.EnterSectionCompleteScRsp, Messages.minimalResponseType(pb.EnterSectionCompleteCsReq).?);
    // StartTrainingQuestCsReq has no dedicated ScRsp descriptor -> DummyScRsp fallback.
    try std.testing.expectEqual(@as(?type, null), Messages.minimalResponseType(pb.StartTrainingQuestCsReq));

    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var sync: Messages.SyncBuilder = .{};
    try sync.addAvatar(a, .{ .id = 1011, .level = 10 });
    try sync.addAvatar(a, .{ .id = 1011, .level = 60 });
    try sync.addEquip(a, .{ .uid = 0x20001, .lock = false });
    try sync.addEquip(a, .{ .uid = 0x20001, .lock = true });
    try std.testing.expectEqual(@as(usize, 1), sync.sync.avatar.?.avatar_list.items.len);
    try std.testing.expectEqual(@as(u32, 60), sync.sync.avatar.?.avatar_list.items[0].level);
    try std.testing.expectEqual(@as(usize, 1), sync.sync.item.?.equip_list.items.len);
    try std.testing.expect(sync.sync.item.?.equip_list.items[0].lock);
}

test "ModSystemSettings replaces over-provisioned key list cleanly and QuickTeamEdit deduplicates sync" {
    var f = try Fixture.init();
    defer f.deinit();
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // Ensure capacity > items.len before replacement to exercise ArrayList.deinit(owner).
    try f.player.system_settings.keyboard.ensureTotalCapacity(allocator, 32);
    f.player.system_settings.keyboard.appendAssumeCapacity(.{ .input = 1, .key = 10 });
    var mod_kb: pb.ModSystemSettingsCsReq = .{ .type = 4, .input_settings = .{} };
    try mod_kb.input_settings.?.input_key_map.append(a, .{ .key = 1, .value = 22 });
    const kb_res = try f.request(a, mod_kb);
    try std.testing.expect(kb_res.changed);
    try std.testing.expectEqual(@as(usize, 1), f.player.system_settings.keyboard.items.len);
    try std.testing.expectEqual(@as(i32, 22), f.player.system_settings.keyboard.items[0].key);

    // Duplicate slot entries in one QuickTeamEditCsReq must emit one deduplicated sync entry.
    var qt: pb.QuickTeamData = .{};
    var first_slot: pb.QuickTeam = .{ .slot = 1, .name = "一队" };
    try first_slot.avatar_list.append(a, .{ .avatar_id = 1011 });
    var second_slot: pb.QuickTeam = .{ .slot = 1, .name = "二队" };
    try second_slot.avatar_list.append(a, .{ .avatar_id = 1021 });
    try qt.quick_team_list.appendSlice(a, &.{ first_slot, second_slot });
    const edit = try f.request(a, pb.QuickTeamEditCsReq{ .quick_team = qt });
    const notify = try decoded(pb.PlayerSyncScNotify, a, edit.outgoing.items[0]);
    const synced = notify.misc.?.quick_team.?.quick_team_list.items;
    try std.testing.expectEqual(@as(usize, 1), synced.len);
    try std.testing.expectEqualStrings("二队", synced[0].name);
    try std.testing.expectEqual(@as(u32, 1021), synced[0].avatar_list.items[0].avatar_id);
}

test "Routine Cleanup (DoubleElite) and Notorious Hunt (BossBattle) hub interacts, queries, and battle entry" {
    var f = try Fixture.init();
    defer f.deinit();
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // 1. GetItemData includes energy material (id=501, count=1000).
    const item_res = try f.request(a, pb.GetItemDataCsReq{});
    const items = try decoded(pb.GetItemDataScRsp, a, item_res.outgoing.items[0]);
    const has_energy = for (items.material_list.items) |m| {
        if (m.id == 501 and m.count == 1_000) break true;
    } else false;
    try std.testing.expect(has_energy);

    // 2. GetQuestData returns collections 15 (DoubleElite) and 16 (BossBattle).
    const q_res = try f.request(a, pb.GetQuestDataCsReq{ .quest_type = 15 });
    const q_rsp = try decoded(pb.GetQuestDataScRsp, a, q_res.outgoing.items[0]);
    const cols = q_rsp.quest_data.?.quest_collection_list.items;
    try std.testing.expectEqual(@as(usize, 2), cols.len);
    try std.testing.expectEqual(@as(u32, 15), cols[0].quest_type);
    try std.testing.expectEqual(@as(usize, 16), cols[0].quest_list.items.len);
    try std.testing.expectEqual(@as(u32, 16), cols[1].quest_type);
    try std.testing.expectEqual(@as(usize, 94), cols[1].quest_list.items.len);

    // 3. Entering Scott Outpost (section 151) assigns RC (15001108) and NH (15001109) interacts.
    const sec_res = try f.request(a, pb.EnterSectionCsReq{ .section_id = 151, .transform_id = "Default" });
    const sec_enter = try decoded(pb.EnterSceneScNotify, a, sec_res.outgoing.items[0]);
    var found_rc = false;
    var found_nh = false;
    for (sec_enter.scene.?.hall_scene_data.?.npc_list.items) |npc| {
        if (npc.npc_id == 102302 and npc.interacts_info.items.len == 1 and npc.interacts_info.items[0].key == 15001108) found_rc = true;
        if (npc.npc_id == 102102 and npc.interacts_info.items.len == 1 and npc.interacts_info.items[0].key == 15001109) found_nh = true;
    }
    try std.testing.expect(found_rc and found_nh);

    // 4. Interacting with 15001108 / 15001109 emits ActionOpenUi for RC / NH pages.
    for ([_]struct { interact: i32, store: u32, ui: []const u8 }{
        .{ .interact = 15001108, .store = 2014, .ui = "UIDoubleElitePageController" },
        .{ .interact = 15001109, .store = 2012, .ui = "UIVRBossBattlePageController" },
    }) |case| {
        const res = try f.request(a, pb.InteractWithUnitCsReq{ .interact_id = case.interact });
        const notify = try decoded(pb.SectionEventScNotify, a, res.outgoing.items[0]);
        try std.testing.expectEqual(@as(usize, 1), notify.action_list.items.len);
        try std.testing.expectEqual(pb.ActionType.open_ui, notify.action_list.items[0].action_type.?);
        var r: std.Io.Reader = .fixed(notify.action_list.items[0].body);
        const ui = try codec.decode(.stable, codec.stable.ActionOpenUi, a, &r);
        try std.testing.expectEqual(case.store, ui.store_template_id);
        try std.testing.expectEqualStrings(case.ui, ui.ui);
    }

    // 5. GetBattleInfoCsReq returns unlocked difficulties and initialized progress list.
    const info_res = try f.request(a, pb.GetBattleInfoCsReq{});
    const info_rsp = try decoded(pb.GetBattleInfoScRsp, a, info_res.outgoing.items[0]);
    try std.testing.expectEqual(@as(i32, 0), info_rsp.retcode);
    const bi = info_rsp.battle_info.?.battle_info.?;
    try std.testing.expectEqual(@as(u32, 3004), bi.double_elite.?.selected_difficulty);
    try std.testing.expectEqualSlices(u32, &.{ 3001, 3002, 3003, 3004 }, bi.double_elite.?.unlocked_difficulty_list.items);
    try std.testing.expectEqual(@as(usize, 16), bi.double_elite.?.progress_list.items.len);
    try std.testing.expect(bi.double_elite.?.progress_list.items[0].is_init);
    try std.testing.expectEqual(@as(u32, 1005), bi.boss.?.last_difficulty);
    try std.testing.expectEqualSlices(u32, &.{ 1001, 1002, 1003, 1004, 1005 }, bi.boss.?.unlocked_difficulty_list.items);

    // 6. BeginBossBattle enters DoubleElite (quest_type=15) and Notorious Hunt (quest_type=16) and clears stale cur_battle.
    f.session.cur_battle = .{ .hadal = .init(.{
        .zone_id = 61001,
        .layer_id = 6100101,
        .layer_index = 1,
        .sub_layer_index = 0,
        .layer_item_id = 0,
        .first_room_avatars = .fromSlice(&.{1011}),
        .second_room_avatars = .fromSlice(&.{}),
        .first_room_buddy_id = 0,
        .second_room_buddy_id = 0,
        .scene_id = 6100101,
        .quest_id = 1227000001,
        .play_type_id = 1,
        .local_play_type = 1,
        .enemy_scale = 1,
    }) };
    var rc_req: pb.BeginBossBattleCsReq = .{ .quest_id = 12251001, .level = 3004 };
    try rc_req.avatar_id_list.appendSlice(a, &.{ 1011, 1021 });
    // Regression guard: client wire format sends selected avatars on field #11 (not optional list #2).
    if (std.mem.eql(u8, codec.main_desc.client_version, "CNBetaWin3.5.3")) {
        try std.testing.expectEqual(@as(u32, 11), codec.main_desc.BeginBossBattleCsReq.avatar_id_list_field_desc.number);
    }
    const rc_res = try f.request(a, rc_req);
    try std.testing.expectEqual(@as(usize, 2), rc_res.outgoing.items.len);
    try std.testing.expect(f.session.cur_battle != null);
    try std.testing.expectEqual(@as(u32, 12251001), f.session.cur_battle.?.boss.quest_id);
    const rc_enter = try decoded(pb.EnterSceneScNotify, a, rc_res.outgoing.items[0]);
    try std.testing.expectEqual(@as(u32, 3), rc_enter.scene.?.scene_type);
    try std.testing.expectEqual(@as(u32, 19800101), rc_enter.scene.?.scene_id);
    try std.testing.expectEqual(@as(u32, 15), rc_enter.dungeon.?.quest_type);
    try std.testing.expectEqual(@as(u32, 3004), rc_enter.dungeon.?.double_elite_dungeon.?.difficulty);
    try std.testing.expect(rc_enter.dungeon.?.boss_battle_dungeon == null);
    try std.testing.expectEqual(@as(usize, 2), rc_enter.dungeon.?.avatar_list.items.len);
    try std.testing.expectEqual(cmdIdOf(pb.DummyScRsp), rc_res.outgoing.items[1].command);

    var nh_req: pb.BeginBossBattleCsReq = .{ .quest_id = 12252001, .level = 1005 };
    try nh_req.avatar_id_list.append(a, 1011);
    const nh_res = try f.request(a, nh_req);
    try std.testing.expectEqual(@as(usize, 2), nh_res.outgoing.items.len);
    const nh_enter = try decoded(pb.EnterSceneScNotify, a, nh_res.outgoing.items[0]);
    try std.testing.expectEqual(@as(u32, 5010121), nh_enter.scene.?.scene_id);
    try std.testing.expectEqual(@as(u32, 16), nh_enter.dungeon.?.quest_type);
    try std.testing.expectEqual(@as(u32, 1005), nh_enter.dungeon.?.boss_battle_dungeon.?.difficulty);
    try std.testing.expect(nh_enter.dungeon.?.double_elite_dungeon == null);

    // EndBattle after RC/NH victory emits DungeonQuestFinishedScNotify (without Hadal summary) + EndBattleScRsp and clears boss state.
    const end_res = try f.request(a, pb.EndBattleCsReq{ .fight_result = .{ .result = 1 } });
    try std.testing.expectEqual(@as(usize, 2), end_res.outgoing.items.len);
    const end_finish = try decoded(pb.DungeonQuestFinishedScNotify, a, end_res.outgoing.items[0]);
    try std.testing.expectEqual(@as(u32, 12252001), end_finish.quest_id);
    try std.testing.expectEqual(@as(u32, 4), end_finish.rank);
    try std.testing.expectEqual(@as(u32, 1), end_finish.result);
    try std.testing.expect(end_finish.dungeon_summary == null);
    try std.testing.expectEqual(@as(usize, 1), end_finish.avatar_contribution_list.items.len);
    const end_win = try decoded(pb.EndBattleScRsp, a, end_res.outgoing.items[1]);
    try std.testing.expect(end_win.fight_settle != null);
    try std.testing.expect(f.session.cur_battle == null);

    // EndBattle midway abort (result = 3) on Routine Cleanup emits DungeonQuestFinishedScNotify with rank=0, result=3 + EndBattleScRsp.
    var rc_abort_enter_req: pb.BeginBossBattleCsReq = .{ .quest_id = 12251001, .level = 3004 };
    try rc_abort_enter_req.avatar_id_list.appendSlice(a, &.{ 1011, 1021 });
    _ = try f.request(a, rc_abort_enter_req);
    const abort_res = try f.request(a, pb.EndBattleCsReq{ .fight_result = .{ .result = 3 } });
    try std.testing.expectEqual(@as(usize, 2), abort_res.outgoing.items.len);
    const abort_finish = try decoded(pb.DungeonQuestFinishedScNotify, a, abort_res.outgoing.items[0]);
    try std.testing.expectEqual(@as(u32, 12251001), abort_finish.quest_id);
    try std.testing.expectEqual(@as(u32, 0), abort_finish.rank);
    try std.testing.expectEqual(@as(u32, 3), abort_finish.result);
    try std.testing.expect(abort_finish.dungeon_summary == null);
    try std.testing.expectEqual(@as(usize, 2), abort_finish.avatar_contribution_list.items.len);
    const abort_rsp = try decoded(pb.EndBattleScRsp, a, abort_res.outgoing.items[1]);
    try std.testing.expect(abort_rsp.fight_settle != null);
    try std.testing.expect(f.session.cur_battle == null);

    // 7. Negative entry checks reject cleanly without emitting EnterSceneScNotify.
    const bad_cases = [_]struct { quest: u32, level: u32, party: []const u32, expected: pb.Retcode }{
        .{ .quest = 12251001, .level = 3004, .party = &.{}, .expected = .avatar_param_error },
        .{ .quest = 12251001, .level = 3004, .party = &.{ 1011, 1021, 1031, 1041 }, .expected = .avatar_param_error },
        .{ .quest = 12251001, .level = 3004, .party = &.{ 1011, 1011 }, .expected = .avatar_param_error },
        .{ .quest = 12251001, .level = 3004, .party = &.{999999}, .expected = .avatar_param_error },
        .{ .quest = 99999999, .level = 3004, .party = &.{1011}, .expected = .invalid_request_data },
        .{ .quest = 12251001, .level = 1005, .party = &.{1011}, .expected = .invalid_request_data },
        .{ .quest = 12252013, .level = 1005, .party = &.{1011}, .expected = .scene_not_found },
    };
    for (bad_cases) |case| {
        var bad_req: pb.BeginBossBattleCsReq = .{ .quest_id = case.quest, .level = case.level };
        try bad_req.avatar_id_list.appendSlice(a, case.party);
        const bad_res = try f.request(a, bad_req);
        try std.testing.expectEqual(@as(usize, 1), bad_res.outgoing.items.len);
        try std.testing.expectEqual(case.expected, try expectDummyFail(a, bad_res.outgoing.items[0]));
    }
}

test "big scene data and team replace return avatar_param_error when battle stat calculation overflows" {
    var f = try Fixture.init();
    defer f.deinit();
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // Equip an overflowing custom disc onto avatar 1011.
    var bad_disc: Player.Equipment = .{ .uid = @fromBackingInt(99001), .id = @fromBackingInt(31041), .level = 15 };
    try bad_disc.properties.append(.{ .key = @backingInt(@import("battle.zig").Property.AtkDelta), .base_value = 2_000_000_000, .add_value = 1 });
    try bad_disc.properties.append(.{ .key = @backingInt(@import("battle.zig").Property.AtkDelta), .base_value = 2_000_000_000, .add_value = 1 });
    try f.player.equipment.append(std.testing.allocator, bad_disc);
    for (f.player.avatars.items) |*av| {
        if (@backingInt(av.id) == 1011) {
            av.equipment.at(.one).* = .fromUid(bad_disc.uid);
            break;
        }
    }

    // BigSceneTeamReplaceCsReq catches BattlePropertyOutOfRange and fails with avatar_param_error.
    var replace_req: pb.BigSceneTeamReplaceCsReq = .{};
    try replace_req.new_team_avatar_id_list.append(a, 1011);
    const replace_res = try f.request(a, replace_req);
    try std.testing.expectEqual(@as(usize, 1), replace_res.outgoing.items.len);
    try std.testing.expectEqual(pb.Retcode.avatar_param_error, try expectDummyFail(a, replace_res.outgoing.items[0]));

    // GetBigSceneDataCsReq with overflowing avatar already in lineup also fails cleanly.
    f.player.big_scene.lineup_1 = @fromBackingInt(1011);
    const data_res = try f.request(a, pb.GetBigSceneDataCsReq{});
    try std.testing.expectEqual(@as(usize, 1), data_res.outgoing.items.len);
    try std.testing.expectEqual(pb.Retcode.avatar_param_error, try expectDummyFail(a, data_res.outgoing.items[0]));
}

test "scene transitions clear view_objects and cur_battle to prevent stale cross-scene replay" {
    var f = try Fixture.init();
    defer f.deinit();
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // Seed a synthetic big-scene view_objects state, then enter battle: view_objects must be cleared.
    f.session.view_objects = .{};
    var boss_req: pb.BeginBossBattleCsReq = .{ .quest_id = 12251001, .level = 3004 };
    try boss_req.avatar_id_list.append(a, 1011);
    _ = try f.request(a, boss_req);
    try std.testing.expect(f.session.view_objects == null);

    // Start Hadal battle and end it: cur_battle remains .hadal for post-battle retry.
    var start: pb.StartHadalZoneBattleCsReq = .{ .zone_id = 61001, .layer_index = 1 };
    try start.first_room_avatar_id_list.append(a, 1011);
    _ = try f.request(a, start);
    try std.testing.expect(f.session.cur_battle != null);
    _ = try f.request(a, pb.EndBattleCsReq{});
    try std.testing.expect(f.session.cur_battle != null);

    // Returning to hall via EnterWorldCsReq clears cur_battle so Hadal retry & room-stat replays fail.
    _ = try f.request(a, pb.EnterWorldCsReq{});
    try std.testing.expect(f.session.cur_battle == null);
    const retry_res = try f.request(a, pb.RestartHadalZoneBattleCsReq{});
    try std.testing.expectEqual(pb.Retcode.dungeon_no_retry.int(), (try decoded(pb.RestartHadalZoneBattleScRsp, a, retry_res.outgoing.items[0])).retcode);
    const stat_req: pb.HadalStatEndRoomCsReq = .{ .result = .{ .battle_data_record = .{} } };
    const stat_res = try f.request(a, stat_req);
    try std.testing.expectEqual(pb.Retcode.dungeon_not_found, try expectDummyFail(a, stat_res.outgoing.items[0]));

    // Entering a hall section via EnterSectionCsReq also clears cur_battle.
    _ = try f.request(a, start);
    try std.testing.expect(f.session.cur_battle != null);
    _ = try f.request(a, pb.EnterSectionCsReq{ .section_id = 1 });
    try std.testing.expect(f.session.cur_battle == null);
}

test "disc batch cap enforces 300 UIDs with single_uid intersection and hadal room cap uses layer_room_ids" {
    var f = try Fixture.init();
    defer f.deinit();
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // Prepare 301 owned discs.
    const base_uid: u32 = 0x20000;
    for (0..301) |i| {
        try f.player.equipment.append(allocator, .{
            .uid = @fromBackingInt(base_uid + @as(u32, @intCast(i))),
            .id = @fromBackingInt(31041),
            .level = 1,
        });
    }

    // 301 UIDs in EquipLockCsReq list is rejected upfront.
    var over_lock: pb.EquipLockCsReq = .{ .locked = true };
    for (0..301) |i| try over_lock.equip_uid_list.append(a, base_uid + @as(u32, @intCast(i)));
    const over_lock_res = try f.request(a, over_lock);
    try std.testing.expectEqual(pb.Retcode.invalid_request_data, try expectDummyFail(a, over_lock_res.outgoing.items[0]));

    // 301 UIDs in EquipDecomposeCsReq list is rejected upfront.
    var over_dec: pb.EquipDecomposeCsReq = .{};
    for (0..301) |i| try over_dec.equip_uid_list.append(a, base_uid + @as(u32, @intCast(i)));
    const over_dec_res = try f.request(a, over_dec);
    try std.testing.expectEqual(pb.Retcode.invalid_request_data, try expectDummyFail(a, over_dec_res.outgoing.items[0]));

    // single_uid intersecting a 300-item list stays at 300 unique UIDs and succeeds.
    var exact_lock: pb.EquipLockCsReq = .{ .locked = true, .equip_uid = base_uid };
    for (0..300) |i| try exact_lock.equip_uid_list.append(a, base_uid + @as(u32, @intCast(i)));
    const exact_res = try f.request(a, exact_lock);
    try std.testing.expect(exact_res.changed);
    try std.testing.expect(f.player.equipment.items[0].locked);

    // 1-room Hadal layer accepts the first HadalStatEndRoomCsReq and rejects the second with scene_not_right.
    var one_room_zone: u32 = 0;
    var one_room_layer: u32 = 0;
    for (f.assets.zone_layers) |layer| {
        if (f.assets.findLayerInfo(layer.layer_id)) |info| {
            if (info.layer_room_ids.len == 1) {
                one_room_zone = layer.zone_id;
                one_room_layer = layer.layer_index;
                break;
            }
        }
    }
    try std.testing.expect(one_room_zone != 0);
    var start_one: pb.StartHadalZoneBattleCsReq = .{ .zone_id = one_room_zone, .layer_index = one_room_layer };
    try start_one.first_room_avatar_id_list.append(a, 1011);
    const start_res = try f.request(a, start_one);
    try std.testing.expectEqual(@as(usize, 2), start_res.outgoing.items.len);
    try std.testing.expectEqual(@as(i32, 0), (try decoded(pb.StartHadalZoneBattleScRsp, a, start_res.outgoing.items[1])).retcode);
    const room_req: pb.HadalStatEndRoomCsReq = .{ .result = .{ .battle_data_record = .{} } };
    const room1 = try f.request(a, room_req);
    try std.testing.expectEqual(@as(usize, 1), room1.outgoing.items.len);
    const room1_rsp = try decoded(pb.DummyScRsp, a, room1.outgoing.items[0]);
    try std.testing.expectEqual(@as(i32, 0), room1_rsp.retcode);
    const room2 = try f.request(a, room_req);
    try std.testing.expectEqual(pb.Retcode.scene_not_right, try expectDummyFail(a, room2.outgoing.items[0]));
}

test "big scene buddy equip, switch, unequip, validation, and BeginBossBattle buddy support" {
    var f = try Fixture.init();
    defer f.deinit();
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const buddy_a = @backingInt(f.player.buddies.items[0].id);
    const buddy_b = @backingInt(f.player.buddies.items[1].id);

    // 1. Initial GetBigSceneData has cur_buddy == null.
    const init_data = try decoded(pb.GetBigSceneDataScRsp, a, (try f.request(a, pb.GetBigSceneDataCsReq{})).outgoing.items[0]);
    try std.testing.expect(init_data.big_scene_team.?.cur_buddy == null);

    // 2. Equip buddy A in open-world team replace -> changed == true, sync carries FIGHTING unit, GetBigSceneData reflects it.
    var equip_a: pb.BigSceneTeamReplaceCsReq = .{ .buddy_id = buddy_a };
    try equip_a.new_team_avatar_id_list.appendSlice(a, &.{ 1011, 1021 });
    const res_a = try f.request(a, equip_a);
    try std.testing.expect(res_a.changed);
    const sync_a = (try decoded(pb.PlayerSyncScNotify, a, res_a.outgoing.items[0])).big_scene.?;
    try std.testing.expect(sync_a.is_team_replaced);
    try std.testing.expectEqual(buddy_a, sync_a.cur_buddy.?.buddy_id);
    try std.testing.expectEqual(@as(i32, 1), sync_a.cur_buddy.?.source);
    try std.testing.expectEqual(buddy_a, sync_a.cur_buddy.?.unit.?.buddy_id);
    try std.testing.expectEqual(pb.BuddyUnitType.fighting, sync_a.cur_buddy.?.unit.?.type);
    try std.testing.expectEqual(@as(u32, buddy_a), @backingInt(f.player.big_scene.buddy));

    const data_a = try decoded(pb.GetBigSceneDataScRsp, a, (try f.request(a, pb.GetBigSceneDataCsReq{})).outgoing.items[0]);
    try std.testing.expectEqual(buddy_a, data_a.big_scene_team.?.cur_buddy.?.buddy_id);
    try std.testing.expectEqual(pb.BuddyUnitType.fighting, data_a.big_scene_team.?.cur_buddy.?.unit.?.type);

    // 3. Re-submitting identical lineup and buddy A does not dirty save state.
    const res_same = try f.request(a, equip_a);
    try std.testing.expect(!res_same.changed);

    // 4. Switch to buddy B -> changed == true.
    var equip_b: pb.BigSceneTeamReplaceCsReq = .{ .buddy_id = buddy_b };
    try equip_b.new_team_avatar_id_list.appendSlice(a, &.{ 1011, 1021 });
    const res_b = try f.request(a, equip_b);
    try std.testing.expect(res_b.changed);
    try std.testing.expectEqual(@as(u32, buddy_b), @backingInt(f.player.big_scene.buddy));

    // 5. Reject unowned buddy without mutating player.big_scene or marking dirty.
    var bad_buddy: pb.BigSceneTeamReplaceCsReq = .{ .buddy_id = 999999 };
    try bad_buddy.new_team_avatar_id_list.append(a, 1011);
    const res_bad = try f.request(a, bad_buddy);
    try std.testing.expect(!res_bad.changed);
    try std.testing.expectEqual(@as(usize, 1), res_bad.outgoing.items.len);
    try std.testing.expectEqual(pb.Retcode.avatar_param_error, try expectDummyFail(a, res_bad.outgoing.items[0]));
    try std.testing.expectEqual(@as(u32, buddy_b), @backingInt(f.player.big_scene.buddy));

    // 6. Unequip (buddy_id == 0) emits non-null cur_buddy{ .buddy_id = 0, .unit = null } and clears player.big_scene.buddy.
    var unequip: pb.BigSceneTeamReplaceCsReq = .{ .buddy_id = 0 };
    try unequip.new_team_avatar_id_list.appendSlice(a, &.{ 1011, 1021 });
    const res_clear = try f.request(a, unequip);
    try std.testing.expect(res_clear.changed);
    const sync_clear = (try decoded(pb.PlayerSyncScNotify, a, res_clear.outgoing.items[0])).big_scene.?;
    try std.testing.expect(sync_clear.cur_buddy != null);
    try std.testing.expectEqual(@as(u32, 0), sync_clear.cur_buddy.?.buddy_id);
    try std.testing.expect(sync_clear.cur_buddy.?.unit == null);
    try std.testing.expectEqual(Player.TemplateId.none, f.player.big_scene.buddy);

    const data_clear = try decoded(pb.GetBigSceneDataScRsp, a, (try f.request(a, pb.GetBigSceneDataCsReq{})).outgoing.items[0]);
    try std.testing.expect(data_clear.big_scene_team.?.cur_buddy == null);

    // 7. BeginBossBattleCsReq (5362) with owned buddy populates dungeon.buddy_list and package.buddy_list for RC (15) & NH (16).
    for ([_]struct { quest: u32, level: u32, qtype: u32 }{
        .{ .quest = 12251001, .level = 3004, .qtype = 15 },
        .{ .quest = 12252001, .level = 1005, .qtype = 16 },
    }) |tc| {
        var req: pb.BeginBossBattleCsReq = .{ .quest_id = tc.quest, .level = tc.level };
        try req.avatar_id_list.append(a, 1011);
        try req.buddy_id_list.append(a, buddy_a);
        const res = try f.request(a, req);
        try std.testing.expectEqual(@as(usize, 2), res.outgoing.items.len);
        const enter = try decoded(pb.EnterSceneScNotify, a, res.outgoing.items[0]);
        try std.testing.expectEqual(tc.qtype, enter.dungeon.?.quest_type);
        try std.testing.expectEqual(@as(usize, 1), enter.dungeon.?.buddy_list.items.len);
        try std.testing.expectEqual(buddy_a, enter.dungeon.?.buddy_list.items[0].buddy_id);
        try std.testing.expectEqual(pb.BuddyUnitType.fighting, enter.dungeon.?.buddy_list.items[0].type);
        try std.testing.expectEqual(@as(usize, 1), enter.dungeon.?.dungeon_package_info.?.buddy_list.items.len);
        try std.testing.expectEqual(buddy_a, enter.dungeon.?.dungeon_package_info.?.buddy_list.items[0].id);
    }

    // BeginBossBattleCsReq with [0] succeeds with empty buddy_list.
    {
        var zero_req: pb.BeginBossBattleCsReq = .{ .quest_id = 12251001, .level = 3004 };
        try zero_req.avatar_id_list.append(a, 1011);
        try zero_req.buddy_id_list.append(a, 0);
        const res = try f.request(a, zero_req);
        try std.testing.expectEqual(@as(usize, 2), res.outgoing.items.len);
        const enter = try decoded(pb.EnterSceneScNotify, a, res.outgoing.items[0]);
        try std.testing.expectEqual(@as(usize, 0), enter.dungeon.?.buddy_list.items.len);
    }

    // BeginBossBattleCsReq rejects unowned buddy or >1 buddies with avatar_param_error.
    for ([_][]const u32{ &.{999999}, &.{ buddy_a, buddy_b } }) |bad_buddies| {
        var req: pb.BeginBossBattleCsReq = .{ .quest_id = 12251001, .level = 3004 };
        try req.avatar_id_list.append(a, 1011);
        try req.buddy_id_list.appendSlice(a, bad_buddies);
        const res = try f.request(a, req);
        try std.testing.expectEqual(@as(usize, 1), res.outgoing.items.len);
        try std.testing.expectEqual(pb.Retcode.avatar_param_error, try expectDummyFail(a, res.outgoing.items[0]));
    }
}

test "PlayerLogoutNotify sets logout_requested with no reply on packet_id 0 and minimal reply when requested" {
    var f = try Fixture.init();
    defer f.deinit();
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const one_way = try f.notify(a, pb.PlayerLogoutCsNotify{});
    try std.testing.expect(one_way.logout_requested);
    try std.testing.expect(!one_way.changed);
    try std.testing.expectEqual(@as(usize, 0), one_way.outgoing.items.len);

    const with_ack = try f.request(a, pb.PlayerLogoutCsNotify{});
    try std.testing.expect(with_ack.logout_requested);
    try std.testing.expect(!with_ack.changed);
    try std.testing.expectEqual(@as(usize, 1), with_ack.outgoing.items.len);
    try std.testing.expectEqual(@as(u16, codec.cmdId(pb.DummyScRsp).?), with_ack.outgoing.items[0].command);
    try std.testing.expectEqual(@as(u32, 77), with_ack.outgoing.items[0].reply_to);
}

test "RestartHadalZoneBattle restarts active training battles with current override and clears on leaving to hall" {
    var f = try Fixture.init();
    defer f.deinit();
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const buddy_id = f.assets.buddies[0].id;
    var start_req: pb.StartTrainingQuestCsReq = .{ .quest_id = 12254000, .buddy_id = buddy_id };
    try start_req.avatar_id_list.appendSlice(a, &.{ 1011, 1021 });
    const started = try f.request(a, start_req);
    try std.testing.expectEqual(@as(usize, 2), started.outgoing.items.len);

    // Mid-battle training restart re-emits EnterSceneScNotify with same party/buddy and retcode 0.
    const retried = try f.request(a, pb.RestartHadalZoneBattleCsReq{});
    try std.testing.expectEqual(@as(usize, 2), retried.outgoing.items.len);
    const enter = try decoded(pb.EnterSceneScNotify, a, retried.outgoing.items[0]);
    try std.testing.expectEqual(@as(u32, 3), enter.scene.?.scene_type);
    try std.testing.expectEqual(@as(u32, 19800014), enter.scene.?.scene_id);
    try std.testing.expectEqual(@as(usize, 2), enter.dungeon.?.avatar_list.items.len);
    try std.testing.expectEqual(@as(usize, 1), enter.dungeon.?.buddy_list.items.len);
    try std.testing.expectEqual(buddy_id, enter.dungeon.?.buddy_list.items[0].buddy_id);
    const rsp = try decoded(pb.RestartHadalZoneBattleScRsp, a, retried.outgoing.items[1]);
    try std.testing.expectEqual(@as(i32, 0), rsp.retcode);

    // Switching live training_override takes effect on retry, and post-EndBattle retry still works until leaving to hall.
    f.training_override = .{ .combat_pause = .{ .revision = .v3_1, .stage_index = 1 } };
    _ = try f.request(a, pb.EndBattleCsReq{ .fight_result = .{ .result = 1 } });
    const switched = try f.request(a, pb.RestartHadalZoneBattleCsReq{});
    try std.testing.expectEqual(@as(usize, 2), switched.outgoing.items.len);
    const switched_enter = try decoded(pb.EnterSceneScNotify, a, switched.outgoing.items[0]);
    try std.testing.expectEqual(@as(u32, 12810001), switched_enter.dungeon.?.quest_id);
    try std.testing.expectEqual(@as(u32, 20), switched_enter.dungeon.?.quest_type);

    // Returning to hall clears cur_battle so subsequent restart returns dungeon_no_retry.
    _ = try f.request(a, pb.EnterWorldCsReq{});
    const after_leave = try f.request(a, pb.RestartHadalZoneBattleCsReq{});
    try std.testing.expectEqual(@as(usize, 1), after_leave.outgoing.items.len);
    try std.testing.expectEqual(pb.Retcode.dungeon_no_retry.int(), (try decoded(pb.RestartHadalZoneBattleScRsp, a, after_leave.outgoing.items[0])).retcode);

    // Routine Cleanup / Notorious Hunt (.boss) restart still returns dungeon_no_retry.
    var boss_req: pb.BeginBossBattleCsReq = .{ .quest_id = 12251001, .level = 3004 };
    try boss_req.avatar_id_list.append(a, 1011);
    _ = try f.request(a, boss_req);
    const boss_retry = try f.request(a, pb.RestartHadalZoneBattleCsReq{});
    try std.testing.expectEqual(@as(usize, 1), boss_retry.outgoing.items.len);
    try std.testing.expectEqual(pb.Retcode.dungeon_no_retry.int(), (try decoded(pb.RestartHadalZoneBattleScRsp, a, boss_retry.outgoing.items[0])).retcode);
}

test "training and hadal battle start reject zero and duplicate avatar IDs" {
    var f = try Fixture.init();
    defer f.deinit();
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // Training duplicate and zero avatar IDs.
    for ([_][]const u32{ &.{ 1011, 1011 }, &.{ 1011, 0 } }) |bad_party| {
        var req: pb.StartTrainingQuestCsReq = .{ .quest_id = 12254000 };
        try req.avatar_id_list.appendSlice(a, bad_party);
        const res = try f.request(a, req);
        try std.testing.expectEqual(@as(usize, 1), res.outgoing.items.len);
        try std.testing.expectEqual(pb.Retcode.avatar_param_error, try expectDummyFail(a, res.outgoing.items[0]));
    }

    // Hadal room-1 duplicate, cross-room duplicate, and zero avatar IDs.
    const hadal_cases = [_]struct { r1: []const u32, r2: []const u32 }{
        .{ .r1 = &.{ 1011, 1011 }, .r2 = &.{} },
        .{ .r1 = &.{1011}, .r2 = &.{1011} },
        .{ .r1 = &.{0}, .r2 = &.{} },
    };
    for (hadal_cases) |tc| {
        var req: pb.StartHadalZoneBattleCsReq = .{ .zone_id = 61001, .layer_index = 1 };
        try req.first_room_avatar_id_list.appendSlice(a, tc.r1);
        try req.second_room_avatar_id_list.appendSlice(a, tc.r2);
        const res = try f.request(a, req);
        try std.testing.expectEqual(@as(usize, 1), res.outgoing.items.len);
        try std.testing.expectEqual(pb.Retcode.avatar_param_error.int(), (try decoded(pb.StartHadalZoneBattleScRsp, a, res.outgoing.items[0])).retcode);
    }
}

test "wood dummy Boss practice override enforces single-room DA gates, settles cleanly, and hot-switches on retry" {
    var f = try Fixture.init();
    defer f.deinit();
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // 1. Default (.none) wood dummy 890011 preserves client layer_item_id and marks from_wood_dummy.
    {
        var req: pb.StartHadalZoneBattleCsReq = .{
            .zone_id = Hadal.wood_dummy_zone_id,
            .layer_index = 1,
            .layer_item_id = 1009917,
        };
        try req.first_room_avatar_id_list.appendSlice(a, &.{ 1011, 1021 });
        const res = try f.request(a, req);
        try std.testing.expectEqual(@as(usize, 2), res.outgoing.items.len);
        const enter = try decoded(pb.EnterSceneScNotify, a, res.outgoing.items[0]);
        try std.testing.expectEqual(@as(u32, Hadal.wood_dummy_zone_id), enter.scene.?.hadal_zone_scene_data.?.zone_id);
        try std.testing.expectEqual(@as(u32, 1009917), enter.scene.?.hadal_zone_scene_data.?.layer_item_id);
        try std.testing.expect(f.session.cur_battle.? == .hadal);
        try std.testing.expect(f.session.cur_battle.?.hadal.options.from_wood_dummy);
        try std.testing.expectEqual(@as(u32, 1009917), f.session.cur_battle.?.hadal.options.wood_dummy_item_id);
        try std.testing.expectEqual(@as(i32, 0), (try decoded(pb.StartHadalZoneBattleScRsp, a, res.outgoing.items[1])).retcode);
    }

    // 2. Reject invalid override targets without clobbering active cur_battle.
    const saved_options = f.session.cur_battle.?.hadal.options;
    for ([_]Hadal.PracticeOverride{
        .{ .target = .{ .zone_id = 61001, .layer_index = 1, .layer_item_id = 0 } }, // non-DA zone
        .{ .target = .{ .zone_id = 6905411, .layer_index = 1, .layer_item_id = 999999 } }, // bad buff
    }) |bad_override| {
        f.practice_override = bad_override;
        var req: pb.StartHadalZoneBattleCsReq = .{ .zone_id = Hadal.wood_dummy_zone_id, .layer_index = 1 };
        try req.first_room_avatar_id_list.append(a, 1011);
        const res = try f.request(a, req);
        try std.testing.expectEqual(@as(usize, 1), res.outgoing.items.len);
        const rsp = try decoded(pb.StartHadalZoneBattleScRsp, a, res.outgoing.items[0]);
        try std.testing.expect(rsp.retcode != 0);
        try std.testing.expectEqualDeep(saved_options, f.session.cur_battle.?.hadal.options);
        try std.testing.expectEqual(@as(usize, 0), f.session.cur_battle.?.hadal.room_count);
    }

    // 3. Valid override 890011 -> 6905411 L1 buff 69015401 rejects non-empty room 2 or second_room_buddy_id.
    f.practice_override = .{ .target = .{ .zone_id = 6905411, .layer_index = 1, .layer_item_id = 69015401 } };
    {
        var bad_r2: pb.StartHadalZoneBattleCsReq = .{ .zone_id = Hadal.wood_dummy_zone_id, .layer_index = 1 };
        try bad_r2.first_room_avatar_id_list.append(a, 1011);
        try bad_r2.second_room_avatar_id_list.append(a, 1021);
        const res_r2 = try f.request(a, bad_r2);
        try std.testing.expectEqual(pb.Retcode.avatar_param_error.int(), (try decoded(pb.StartHadalZoneBattleScRsp, a, res_r2.outgoing.items[0])).retcode);
        try std.testing.expectEqualDeep(saved_options, f.session.cur_battle.?.hadal.options);
        try std.testing.expectEqual(@as(usize, 0), f.session.cur_battle.?.hadal.room_count);

        var bad_buddy: pb.StartHadalZoneBattleCsReq = .{ .zone_id = Hadal.wood_dummy_zone_id, .layer_index = 1, .second_room_buddy_id = 50002 };
        try bad_buddy.first_room_avatar_id_list.append(a, 1011);
        const res_buddy = try f.request(a, bad_buddy);
        try std.testing.expectEqual(pb.Retcode.avatar_param_error.int(), (try decoded(pb.StartHadalZoneBattleScRsp, a, res_buddy.outgoing.items[0])).retcode);
        try std.testing.expectEqualDeep(saved_options, f.session.cur_battle.?.hadal.options);
        try std.testing.expectEqual(@as(usize, 0), f.session.cur_battle.?.hadal.room_count);
    }

    // 4. Enter overridden 890011 -> 6905411 L1 buff 69015401: scene_type=9, empty room 2, StatEndRoom + EndBattle settle cleanly.
    const buddy_id = f.assets.buddies[0].id;
    {
        var req: pb.StartHadalZoneBattleCsReq = .{
            .zone_id = Hadal.wood_dummy_zone_id,
            .layer_index = 1,
            .layer_item_id = 1009917,
            .first_room_buddy_id = buddy_id,
        };
        try req.first_room_avatar_id_list.appendSlice(a, &.{ 1011, 1021 });
        const res = try f.request(a, req);
        try std.testing.expectEqual(@as(usize, 2), res.outgoing.items.len);
        const enter = try decoded(pb.EnterSceneScNotify, a, res.outgoing.items[0]);
        try std.testing.expectEqual(@as(u32, 9), enter.scene.?.scene_type);
        try std.testing.expectEqual(@as(u32, 6905411), enter.scene.?.hadal_zone_scene_data.?.zone_id);
        try std.testing.expectEqual(@as(u32, 69015401), enter.scene.?.hadal_zone_scene_data.?.layer_item_id);
        try std.testing.expectEqual(@as(usize, 0), enter.scene.?.hadal_zone_scene_data.?.second_room_avatar_id_list.items.len);
        try std.testing.expectEqual(@as(u32, 0), enter.scene.?.hadal_zone_scene_data.?.second_room_buddy_id);
        try std.testing.expectEqual(@as(usize, 2), enter.dungeon.?.avatar_list.items.len);
        try std.testing.expectEqual(@as(usize, 2), enter.dungeon.?.buddy_list.items.len);
        try std.testing.expectEqual(pb.BuddyUnitType.assisting, enter.dungeon.?.buddy_list.items[0].type);
        try std.testing.expectEqual(pb.BuddyUnitType.fighting, enter.dungeon.?.buddy_list.items[1].type);
        try std.testing.expectEqual(buddy_id, enter.dungeon.?.buddy_list.items[1].buddy_id);
        try std.testing.expectEqual(@as(usize, 1), enter.dungeon.?.dungeon_package_info.?.buddy_list.items.len);
        try std.testing.expectEqual(@as(i32, 0), (try decoded(pb.StartHadalZoneBattleScRsp, a, res.outgoing.items[1])).retcode);

        // StatEndRoom + EndBattle record key matches target room_id 690541011 and keep .hadal alive.
        const stat_res = try f.request(a, pb.HadalStatEndRoomCsReq{ .result = .{ .battle_data_record = .{} } });
        try std.testing.expectEqual(@as(usize, 1), stat_res.outgoing.items.len);
        const end_res = try f.request(a, pb.EndBattleCsReq{ .fight_result = .{ .result = 1 } });
        const finished = try decoded(pb.DungeonQuestFinishedScNotify, a, end_res.outgoing.items[0]);
        var found_key = false;
        for (finished.dungeon_summary.?.hadal_summary.?.battle_data_record_map.items) |entry| {
            if (entry.key == 690541011) found_key = true;
        }
        try std.testing.expect(found_key);
        const end_rsp = try decoded(pb.EndBattleScRsp, a, end_res.outgoing.items[end_res.outgoing.items.len - 1]);
        try std.testing.expectEqual(@as(i32, 0), end_rsp.retcode);
        try std.testing.expect(f.session.cur_battle.? == .hadal);
    }

    // 5. Hot-switch override to 6905421 L1 buff 0 (default buff) -> RestartHadalZoneBattle uses new target.
    f.practice_override = .{ .target = .{ .zone_id = 6905421, .layer_index = 1, .layer_item_id = 0 } };
    {
        const retry = try f.request(a, pb.RestartHadalZoneBattleCsReq{});
        try std.testing.expectEqual(@as(usize, 2), retry.outgoing.items.len);
        const enter = try decoded(pb.EnterSceneScNotify, a, retry.outgoing.items[0]);
        try std.testing.expectEqual(@as(u32, 6905421), enter.scene.?.hadal_zone_scene_data.?.zone_id);
        try std.testing.expectEqual(@as(u32, 0), enter.scene.?.hadal_zone_scene_data.?.layer_item_id);
        try std.testing.expectEqual(@as(usize, 2), enter.dungeon.?.avatar_list.items.len);
        try std.testing.expectEqual(@as(i32, 0), (try decoded(pb.RestartHadalZoneBattleScRsp, a, retry.outgoing.items[1])).retcode);
    }

    // 6. Hot-switch back to .none -> RestartHadalZoneBattle returns to 890011 L1 with saved wood_dummy_item_id 1009917.
    f.practice_override = .none;
    {
        const retry = try f.request(a, pb.RestartHadalZoneBattleCsReq{});
        try std.testing.expectEqual(@as(usize, 2), retry.outgoing.items.len);
        const enter = try decoded(pb.EnterSceneScNotify, a, retry.outgoing.items[0]);
        try std.testing.expectEqual(@as(u32, Hadal.wood_dummy_zone_id), enter.scene.?.hadal_zone_scene_data.?.zone_id);
        try std.testing.expectEqual(@as(u32, 1009917), enter.scene.?.hadal_zone_scene_data.?.layer_item_id);
        try std.testing.expectEqual(@as(i32, 0), (try decoded(pb.RestartHadalZoneBattleScRsp, a, retry.outgoing.items[1])).retcode);
    }

    // 7. Normal DA/Shiyu entries are unaffected by an active practice override.
    f.practice_override = .{ .target = .{ .zone_id = 6905411, .layer_index = 1, .layer_item_id = 69015401 } };
    {
        var shiyu: pb.StartHadalZoneBattleCsReq = .{ .zone_id = 61001, .layer_index = 1 };
        try shiyu.first_room_avatar_id_list.append(a, 1011);
        const res = try f.request(a, shiyu);
        const enter = try decoded(pb.EnterSceneScNotify, a, res.outgoing.items[0]);
        try std.testing.expectEqual(@as(u32, 61001), enter.scene.?.hadal_zone_scene_data.?.zone_id);
        try std.testing.expect(!f.session.cur_battle.?.hadal.options.from_wood_dummy);
    }
}

test "EndBattle collects real 3277B stats with anomaly split, top skills, all 5 modes, and safe degradation" {
    var f = try Fixture.init();
    defer f.deinit();
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // 1. Free training with real 3277B fixture -> exact damage, anomaly split, DPS, Top skills, and .training stays retryable.
    {
        var start_tr: pb.StartTrainingQuestCsReq = .{ .quest_id = 12254000 };
        try start_tr.avatar_id_list.append(a, 1011);
        _ = try f.request(a, start_tr);

        const protocol = @import("protocol");
        const end_obs = try handleWithOverrides(a, allocator, &f.assets, &f.player, &f.session, cmdIdOf(pb.EndBattleCsReq), &protocol.test_end_battle_sample, 77, 987654, &f.training_override, &f.practice_override);
        try std.testing.expectEqual(@as(i32, 0), (try decoded(pb.EndBattleScRsp, a, end_obs.outgoing.items[end_obs.outgoing.items.len - 1])).retcode);
        try std.testing.expect(f.session.cur_battle.? == .training);
        const summary = end_obs.battle_summary.?;
        try std.testing.expectEqual(Session.BattleMode.training, summary.mode);
        try std.testing.expectEqual(Session.BattleDataSource.battle_stats, summary.source);
        try std.testing.expectEqual(@as(u64, 39_710), summary.duration_ms);
        try std.testing.expectEqual(@as(u64, 3_769_909), summary.total_damage);
        try std.testing.expectEqual(@as(u64, 94_936), summary.total_dps);
        try std.testing.expect(!summary.degraded);
        try std.testing.expect(!summary.truncated);
        const m0 = summary.memberSlice()[0];
        try std.testing.expectEqual(@as(u32, 1651), m0.id);
        try std.testing.expectEqual(@as(u64, 3_367_434), m0.damage);
        try std.testing.expectEqual(@as(u64, 84_801), m0.dps);
        try std.testing.expectEqual(@as(u64, 2_678_960), m0.anomaly_damage);
        try std.testing.expectEqual(@as(u64, 688_474), m0.skillDamage());
        try std.testing.expectEqual(@as(usize, Session.BattleSummary.max_top_skills), m0.topSkills().len);
        // Sorted descending by damage.
        for (1..m0.topSkills().len) |i| {
            try std.testing.expect(m0.topSkills()[i - 1].damage >= m0.topSkills()[i].damage);
        }
        try std.testing.expectEqual(@as(u32, 1661), summary.memberSlice()[1].id);
        try std.testing.expectEqual(@as(u32, 1691), summary.memberSlice()[2].id);

        // Retry increments retry_count and keeps training active.
        _ = try f.request(a, pb.RestartHadalZoneBattleCsReq{});
        const retry_end = try f.request(a, pb.EndBattleCsReq{ .fight_result = .{ .result = 1, .total_time = 12_345 } });
        try std.testing.expectEqual(@as(u32, 1), retry_end.battle_summary.?.retry_count);
        try std.testing.expectEqual(@as(u64, 12_345), retry_end.battle_summary.?.duration_ms);
    }

    // 2. Malformed battle_stats_raw degrades gracefully without failing EndBattleScRsp or clearing .hadal.
    {
        f.practice_override = .{ .target = .{ .zone_id = 6905411, .layer_index = 1, .layer_item_id = 69015401 } };
        var start_p: pb.StartHadalZoneBattleCsReq = .{ .zone_id = Hadal.wood_dummy_zone_id, .layer_index = 1 };
        try start_p.first_room_avatar_id_list.append(a, 1011);
        _ = try f.request(a, start_p);
        var stat_req: pb.HadalStatEndRoomCsReq = .{ .result = .{ .battle_data_record = .{} } };
        try stat_req.result.?.battle_data_record.?.avatar_member_list.append(a, .{
            .avatar_id = 1011,
            .damage = 500_000,
            .stun = 111,
            .element_abnormal_accumulation = 222,
            .recover = 33,
            .shield = 44,
        });
        _ = try f.request(a, stat_req);
        const end_obs = try f.request(a, pb.EndBattleCsReq{ .fight_result = .{ .result = 1, .battle_stats_raw = "\xff\xff\xff", .total_time = 10_000 } });
        try std.testing.expectEqual(@as(i32, 0), (try decoded(pb.EndBattleScRsp, a, end_obs.outgoing.items[end_obs.outgoing.items.len - 1])).retcode);
        try std.testing.expect(f.session.cur_battle.? == .hadal);
        const s = end_obs.battle_summary.?;
        try std.testing.expect(s.degraded);
        try std.testing.expect(s.from_wood_dummy);
        try std.testing.expectEqual(@as(u32, 6905411), s.zone_id);
        try std.testing.expectEqual(@as(u32, 1), s.layer_index);
        try std.testing.expectEqual(Session.BattleMode.hadal, s.mode);
        try std.testing.expectEqual(Session.BattleDataSource.hadal_rooms, s.source);
        try std.testing.expectEqual(@as(u64, 500_000), s.total_damage);
        try std.testing.expectEqual(@as(u64, 50_000), s.total_dps);
        try std.testing.expectEqual(@as(u32, 111), s.memberSlice()[0].stun);
    }

    // 3. Double Elite & Boss Battle both record mode and clear cur_battle after EndBattle.
    for ([_]struct { quest: u32, level: u32, mode: Session.BattleMode }{
        .{ .quest = 12251001, .level = 3004, .mode = .double_elite },
        .{ .quest = 12252001, .level = 1005, .mode = .boss_battle },
    }) |tc| {
        var req: pb.BeginBossBattleCsReq = .{ .quest_id = tc.quest, .level = tc.level };
        try req.avatar_id_list.append(a, 1011);
        _ = try f.request(a, req);
        var bstats: pb.BattleStatistics = .{ .duration_ms = 20_000, .result = 1, .star = 3 };
        try bstats.avatar_list.append(a, .{ .avatar_id = 1011, .damage = -50 }); // negative clamped to 0
        try bstats.buddy_list.append(a, .{ .buddy_id = 53001, .damage = 40_000 });
        const raw = try codec.encodeAlloc(.main, a, bstats);
        const end_obs = try f.request(a, pb.EndBattleCsReq{ .fight_result = .{ .result = 1, .battle_stats_raw = raw } });
        try std.testing.expect(f.session.cur_battle == null);
        const s = end_obs.battle_summary.?;
        try std.testing.expectEqual(tc.mode, s.mode);
        try std.testing.expectEqual(Session.BattleDataSource.battle_stats, s.source);
        try std.testing.expectEqual(@as(u64, 40_000), s.total_damage);
        try std.testing.expectEqual(@as(u64, 2_000), s.total_dps);
        try std.testing.expectEqual(@as(u64, 0), s.memberSlice()[0].damage);
        try std.testing.expect(s.memberSlice()[1].is_buddy);
    }

    // 4. BattleDataRecord fallback when no hadal rooms were reported.
    {
        var req: pb.BeginBossBattleCsReq = .{ .quest_id = 12252001, .level = 1005 };
        try req.avatar_id_list.append(a, 1011);
        _ = try f.request(a, req);
        var fr: pb.FightResult = .{ .result = 3, .total_time = 5_000, .battle_data_record = .{} };
        try fr.battle_data_record.?.avatar_member_list.append(a, .{ .avatar_id = 1011, .damage = 25_000, .stun = 10 });
        const end_obs = try f.request(a, pb.EndBattleCsReq{ .fight_result = fr });
        const s = end_obs.battle_summary.?;
        try std.testing.expectEqual(Session.BattleDataSource.battle_data_record, s.source);
        try std.testing.expectEqual(@as(i32, 3), s.result);
        try std.testing.expectEqual(@as(u64, 5_000), s.total_dps);
    }

    // 5. When both hadal_rooms (basis-point shares summing to ~10,000) and BattleStatistics (raw HP damage)
    //    are present, BattleStatistics wins for damage/DPS/direct-vs-anomaly while preserving room auxiliary metrics.
    {
        f.practice_override = .none;
        var start_w: pb.StartHadalZoneBattleCsReq = .{ .zone_id = Hadal.wood_dummy_zone_id, .layer_index = 1 };
        try start_w.first_room_avatar_id_list.appendSlice(a, &.{ 1011, 1021 });
        _ = try f.request(a, start_w);

        var stat_req: pb.HadalStatEndRoomCsReq = .{ .result = .{ .battle_data_record = .{} } };
        try stat_req.result.?.battle_data_record.?.avatar_member_list.append(a, .{
            .avatar_id = 1011,
            .damage = 9_376,
            .stun = 4_789,
            .element_abnormal_accumulation = 5_976,
        });
        try stat_req.result.?.battle_data_record.?.avatar_member_list.append(a, .{
            .avatar_id = 1021,
            .damage = 624,
            .stun = 5_211,
            .element_abnormal_accumulation = 4_024,
        });
        _ = try f.request(a, stat_req);

        var bstats: pb.BattleStatistics = .{ .duration_ms = 50_000, .result = 3 };
        var av1: pb.BattleAvatarStats = .{ .avatar_id = 1011, .damage = 93_760_000 };
        try av1.anomaly_list.append(a, .{ .anomaly_type = 31, .count = 5, .damage = 20_000_000 });
        try av1.skill_list.append(a, .{ .skill_id = 0, .damage = 43_000_000 });
        try bstats.avatar_list.append(a, av1);
        try bstats.avatar_list.append(a, .{ .avatar_id = 1021, .damage = 6_240_000 });
        const raw = try codec.encodeAlloc(.main, a, bstats);

        const end_obs = try f.request(a, pb.EndBattleCsReq{ .fight_result = .{ .result = 3, .battle_stats_raw = raw } });
        const s = end_obs.battle_summary.?;
        try std.testing.expectEqual(Session.BattleDataSource.battle_stats, s.source);
        try std.testing.expectEqual(@as(u8, 1), s.room_count);
        try std.testing.expectEqual(@as(u64, 100_000_000), s.total_damage);
        try std.testing.expectEqual(@as(u64, 2_000_000), s.total_dps);
        try std.testing.expectEqual(@as(u64, 93_760_000), s.memberSlice()[0].damage);
        try std.testing.expectEqual(@as(u64, 20_000_000), s.memberSlice()[0].anomaly_damage);
        try std.testing.expectEqual(@as(u64, 73_760_000), s.memberSlice()[0].skillDamage());
        try std.testing.expectEqual(@as(u32, 4_789), s.memberSlice()[0].stun);
        try std.testing.expectEqual(@as(u32, 5_976), s.memberSlice()[0].anomaly);
        try std.testing.expectEqual(@as(u32, 0), s.memberSlice()[0].topSkills()[0].skill_id);
    }
}

test "wood dummy practice switches .none -> .target -> .none across retries preserving wood_dummy_item_id" {
    var f = try Fixture.init();
    defer f.deinit();
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // 1. Start in .none mode on wood dummy 890011 with original layer_item_id 1009917.
    f.practice_override = .none;
    var start_req: pb.StartHadalZoneBattleCsReq = .{
        .zone_id = Hadal.wood_dummy_zone_id,
        .layer_index = 1,
        .layer_item_id = 1009917,
    };
    try start_req.first_room_avatar_id_list.appendSlice(a, &.{ 1011, 1021 });
    const start_res = try f.request(a, start_req);
    try std.testing.expectEqual(@as(usize, 2), start_res.outgoing.items.len);
    const enter0 = try decoded(pb.EnterSceneScNotify, a, start_res.outgoing.items[0]);
    try std.testing.expectEqual(@as(u32, Hadal.wood_dummy_zone_id), enter0.scene.?.hadal_zone_scene_data.?.zone_id);
    try std.testing.expectEqual(@as(u32, 1009917), enter0.scene.?.hadal_zone_scene_data.?.layer_item_id);

    _ = try f.request(a, pb.HadalStatEndRoomCsReq{ .result = .{ .battle_data_record = .{} } });
    _ = try f.request(a, pb.EndBattleCsReq{ .fight_result = .{ .result = 1 } });
    try std.testing.expect(f.session.cur_battle.? == .hadal);
    try std.testing.expectEqual(@as(usize, 1), f.session.cur_battle.?.hadal.room_count);

    // 2. Hot-switch to .target and retry via RestartHadalZoneBattleCsReq.
    f.practice_override = .{ .target = .{ .zone_id = 6905411, .layer_index = 1, .layer_item_id = 69015401 } };
    const retry1 = try f.request(a, pb.RestartHadalZoneBattleCsReq{});
    try std.testing.expectEqual(@as(usize, 2), retry1.outgoing.items.len);
    const enter1 = try decoded(pb.EnterSceneScNotify, a, retry1.outgoing.items[0]);
    try std.testing.expectEqual(@as(u32, 6905411), enter1.scene.?.hadal_zone_scene_data.?.zone_id);
    try std.testing.expectEqual(@as(u32, 69015401), enter1.scene.?.hadal_zone_scene_data.?.layer_item_id);
    try std.testing.expectEqual(@as(usize, 0), f.session.cur_battle.?.hadal.room_count);
    try std.testing.expectEqual(@as(u32, 1), f.session.cur_battle.?.hadal.retry_count);

    _ = try f.request(a, pb.HadalStatEndRoomCsReq{ .result = .{ .battle_data_record = .{} } });
    _ = try f.request(a, pb.EndBattleCsReq{ .fight_result = .{ .result = 1 } });

    // 3. Hot-switch back to .none and retry -> restores 890011 + saved 1009917.
    f.practice_override = .none;
    const retry2 = try f.request(a, pb.RestartHadalZoneBattleCsReq{});
    try std.testing.expectEqual(@as(usize, 2), retry2.outgoing.items.len);
    const enter2 = try decoded(pb.EnterSceneScNotify, a, retry2.outgoing.items[0]);
    try std.testing.expectEqual(@as(u32, Hadal.wood_dummy_zone_id), enter2.scene.?.hadal_zone_scene_data.?.zone_id);
    try std.testing.expectEqual(@as(u32, 1009917), enter2.scene.?.hadal_zone_scene_data.?.layer_item_id);
    try std.testing.expectEqual(@as(usize, 0), f.session.cur_battle.?.hadal.room_count);
    try std.testing.expectEqual(@as(u32, 2), f.session.cur_battle.?.hadal.retry_count);
}

test "EndBattle degrades under constrained arena OOM without blocking EndBattleScRsp or boss cleanup" {
    var f = try Fixture.init();
    defer f.deinit();
    var prep_arena = std.heap.ArenaAllocator.init(allocator);
    defer prep_arena.deinit();
    const pa = prep_arena.allocator();

    // Build a valid but large BattleStatistics payload (~800 avatars) that will exhaust a tight FixedBufferAllocator.
    var big_stats: pb.BattleStatistics = .{ .duration_ms = 30_000, .result = 1, .star = 3 };
    for (0..800) |i| {
        try big_stats.avatar_list.append(pa, .{
            .avatar_id = @intCast(1000 + i),
            .damage = 1000,
        });
    }
    const big_stats_raw = try codec.encodeAlloc(.main, pa, big_stats);
    const end_req_wire = try codec.encodeAlloc(.main, pa, pb.EndBattleCsReq{
        .fight_result = .{ .result = 1, .total_time = 15_000, .battle_stats_raw = big_stats_raw },
    });

    // Mode 1: training -> EndBattleScRsp emitted, degraded == true, .training preserved.
    {
        var start_tr: pb.StartTrainingQuestCsReq = .{ .quest_id = 12254000 };
        try start_tr.avatar_id_list.append(pa, 1011);
        _ = try f.request(pa, start_tr);

        var tight_buf: [8 * 1024]u8 = undefined;
        var fba = std.heap.FixedBufferAllocator.init(&tight_buf);
        const res = try handleWithOverrides(fba.allocator(), allocator, &f.assets, &f.player, &f.session, cmdIdOf(pb.EndBattleCsReq), end_req_wire, 77, 123456, &f.training_override, &f.practice_override);
        try std.testing.expectEqual(@as(usize, 1), res.outgoing.items.len);
        const rsp = try decoded(pb.EndBattleScRsp, pa, res.outgoing.items[0]);
        try std.testing.expectEqual(@as(i32, 0), rsp.retcode);
        try std.testing.expect(res.battle_summary.?.degraded);
        try std.testing.expect(f.session.cur_battle.? == .training);
    }

    // Mode 2: hadal -> DungeonQuestFinishedScNotify + EndBattleScRsp emitted, degraded == true, .hadal preserved.
    {
        var start_h: pb.StartHadalZoneBattleCsReq = .{ .zone_id = 61001, .layer_index = 1 };
        try start_h.first_room_avatar_id_list.append(pa, 1011);
        _ = try f.request(pa, start_h);

        var tight_buf: [8 * 1024]u8 = undefined;
        var fba = std.heap.FixedBufferAllocator.init(&tight_buf);
        const res = try handleWithOverrides(fba.allocator(), allocator, &f.assets, &f.player, &f.session, cmdIdOf(pb.EndBattleCsReq), end_req_wire, 77, 123456, &f.training_override, &f.practice_override);
        try std.testing.expectEqual(@as(usize, 2), res.outgoing.items.len);
        const rsp = try decoded(pb.EndBattleScRsp, pa, res.outgoing.items[1]);
        try std.testing.expectEqual(@as(i32, 0), rsp.retcode);
        try std.testing.expect(res.battle_summary.?.degraded);
        try std.testing.expect(f.session.cur_battle.? == .hadal);
    }

    // Mode 3: boss -> DungeonQuestFinishedScNotify + EndBattleScRsp emitted, degraded == true, .boss cleared.
    {
        var start_b: pb.BeginBossBattleCsReq = .{ .quest_id = 12252001, .level = 1005 };
        try start_b.avatar_id_list.append(pa, 1011);
        _ = try f.request(pa, start_b);

        var tight_buf: [8 * 1024]u8 = undefined;
        var fba = std.heap.FixedBufferAllocator.init(&tight_buf);
        const res = try handleWithOverrides(fba.allocator(), allocator, &f.assets, &f.player, &f.session, cmdIdOf(pb.EndBattleCsReq), end_req_wire, 77, 123456, &f.training_override, &f.practice_override);
        try std.testing.expectEqual(@as(usize, 2), res.outgoing.items.len);
        const rsp = try decoded(pb.EndBattleScRsp, pa, res.outgoing.items[1]);
        try std.testing.expectEqual(@as(i32, 0), rsp.retcode);
        try std.testing.expect(res.battle_summary.?.degraded);
        try std.testing.expect(f.session.cur_battle == null);
    }
}

test "EndBattle handles malformed varints, truncated anomaly stats, i64 extremes, truncation and duplicate member merging" {
    var f = try Fixture.init();
    defer f.deinit();
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // 1. Over-10-byte varint in battle_stats_raw degrades cleanly.
    {
        const bad_varint = [_]u8{ 0x08, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x01 };
        const res = try f.request(a, pb.EndBattleCsReq{ .fight_result = .{ .result = 1, .battle_stats_raw = &bad_varint } });
        try std.testing.expectEqual(@as(i32, 0), (try decoded(pb.EndBattleScRsp, a, res.outgoing.items[0])).retcode);
        try std.testing.expect(res.battle_summary.?.degraded);
    }

    // 2. Truncated nested BattleAnomalyStats (#29 inside BattleAvatarStats #7) degrades cleanly.
    {
        // Outer field #7 (tag 0x3a), len 6; inner field #29 (tag 0xea 0x01), len 10, only 3 bytes follow.
        const trunc_anomaly = [_]u8{ 0x3a, 0x06, 0xea, 0x01, 0x0a, 0x08, 0x01, 0x02 };
        const res = try f.request(a, pb.EndBattleCsReq{ .fight_result = .{ .result = 1, .battle_stats_raw = &trunc_anomaly } });
        try std.testing.expectEqual(@as(i32, 0), (try decoded(pb.EndBattleScRsp, a, res.outgoing.items[0])).retcode);
        try std.testing.expect(res.battle_summary.?.degraded);
    }

    // 3. minInt(i64) / maxInt(i64) damage, saturated duration_sec * 1000, anomaly > damage clamping, missing damage -> skillDamage == 0.
    {
        var stats: pb.BattleStatistics = .{
            .duration_sec = std.math.maxInt(i64),
            .duration_ms = 0,
            .result = 1,
        };
        var av1: pb.BattleAvatarStats = .{ .avatar_id = 1011, .damage = std.math.minInt(i64) };
        try av1.anomaly_list.append(a, .{ .damage = 500 });
        try stats.avatar_list.append(a, av1);

        var av2: pb.BattleAvatarStats = .{ .avatar_id = 1021, .damage = 1000 };
        try av2.anomaly_list.append(a, .{ .damage = 2500 }); // exceeds damage -> clamped to 1000
        try stats.avatar_list.append(a, av2);

        const av3: pb.BattleAvatarStats = .{ .avatar_id = 1031, .damage = std.math.maxInt(i64) };
        try stats.avatar_list.append(a, av3);

        var av4: pb.BattleAvatarStats = .{ .avatar_id = 1041, .damage = 0 }; // missing #7 damage
        try av4.anomaly_list.append(a, .{ .damage = 999 });
        try stats.avatar_list.append(a, av4);

        const raw = try codec.encodeAlloc(.main, a, stats);
        const res = try f.request(a, pb.EndBattleCsReq{ .fight_result = .{ .result = 1, .battle_stats_raw = raw } });
        const s = res.battle_summary.?;
        try std.testing.expect(!s.degraded);
        try std.testing.expectEqual(std.math.maxInt(u64), s.duration_ms);
        try std.testing.expectEqual(@as(u64, 0), s.memberSlice()[0].damage);
        try std.testing.expectEqual(@as(u64, 0), s.memberSlice()[0].anomaly_damage);
        try std.testing.expectEqual(@as(u64, 0), s.memberSlice()[0].skillDamage());
        try std.testing.expectEqual(@as(u64, 1000), s.memberSlice()[1].anomaly_damage);
        try std.testing.expectEqual(@as(u64, 0), s.memberSlice()[1].skillDamage());
        try std.testing.expectEqual(@as(u64, @intCast(std.math.maxInt(i64))), s.memberSlice()[2].damage);
        try std.testing.expectEqual(@as(u64, 0), s.memberSlice()[3].anomaly_damage);
        try std.testing.expectEqual(@as(u64, 0), s.memberSlice()[3].skillDamage());
    }

    // 4. >8 unique members truncate cleanly while counting all damage, and duplicate avatar_id on an existing
    //    slot merges damage, duplicate skill_id, and anomaly even when all 8 slots are full.
    {
        var stats: pb.BattleStatistics = .{ .duration_ms = 10_000, .result = 1 };
        for (0..8) |i| {
            var av: pb.BattleAvatarStats = .{ .avatar_id = @intCast(1011 + i), .damage = 1000 };
            if (i == 0) {
                try av.skill_list.append(a, .{ .skill_id = 1011001, .skill_type = 0, .damage = 300 });
                try av.anomaly_list.append(a, .{ .damage = 200 });
            }
            try stats.avatar_list.append(a, av);
        }
        // Entry 9: duplicate of recorded member 1011 -> must merge damage, skill_id (and fill skill_type), and anomaly.
        var dup_av: pb.BattleAvatarStats = .{ .avatar_id = 1011, .damage = 500 };
        try dup_av.skill_list.append(a, .{ .skill_id = 1011001, .skill_type = 4, .damage = 250 });
        try dup_av.skill_list.append(a, .{ .skill_id = 1011002, .skill_type = 1, .damage = 100 });
        try dup_av.anomaly_list.append(a, .{ .damage = 150 });
        try stats.avatar_list.append(a, dup_av);

        // Entries 10 & 11: new overflow members -> truncated, damage counted in total_damage, skipped from skill aggregation.
        for ([_]u32{ 2001, 2002 }) |overflow_id| {
            var extra: pb.BattleAvatarStats = .{ .avatar_id = overflow_id, .damage = 700 };
            try extra.skill_list.append(a, .{ .skill_id = overflow_id * 10, .skill_type = 1, .damage = 700 });
            try stats.avatar_list.append(a, extra);
        }

        const raw = try codec.encodeAlloc(.main, a, stats);
        const res = try f.request(a, pb.EndBattleCsReq{ .fight_result = .{ .result = 1, .battle_stats_raw = raw } });
        const s = res.battle_summary.?;
        try std.testing.expect(!s.degraded);
        try std.testing.expect(s.truncated);
        try std.testing.expectEqual(@as(u8, Session.BattleSummary.max_members), s.member_count);
        // Total = 8*1000 + 500 + 700 + 700 = 9900
        try std.testing.expectEqual(@as(u64, 9900), s.total_damage);
        const first = s.memberSlice()[0];
        try std.testing.expectEqual(@as(u32, 1011), first.id);
        try std.testing.expectEqual(@as(u64, 1500), first.damage);
        try std.testing.expectEqual(@as(u64, 350), first.anomaly_damage);
        try std.testing.expectEqual(@as(usize, 2), first.topSkills().len);
        try std.testing.expectEqual(@as(u32, 1011001), first.topSkills()[0].skill_id);
        try std.testing.expectEqual(@as(u32, 4), first.topSkills()[0].skill_type);
        try std.testing.expectEqual(@as(u64, 550), first.topSkills()[0].damage);
        try std.testing.expectEqual(@as(u32, 1011002), first.topSkills()[1].skill_id);
        try std.testing.expectEqual(@as(u64, 100), first.topSkills()[1].damage);
    }
}

test "BigScene Deadly Assault (6905511 L1) handles direct entry, floor streaming, settlement, retry, and Boss Practice override" {
    var f = try Fixture.init();
    defer f.deinit();
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const buff_id = f.assets.findHadalRoomBuff(690551011).?.buff_ids[0];
    try std.testing.expect(buff_id != 0);
    const saved_bs_pos = f.player.big_scene.position;
    try std.testing.expectEqual(@as(u32, 0), f.player.big_scene.cur_floor_id);

    // 1. Direct Deadly Assault 6905511 L1 -> BigSceneDungeonEnterScNotify (976) + EnterFloorScNotify (9044) + StartHadalZoneBattleScRsp.
    var start: pb.StartHadalZoneBattleCsReq = .{
        .zone_id = 6905511,
        .layer_index = 1,
        .layer_item_id = buff_id,
        .first_room_buddy_id = 50002,
    };
    try start.first_room_avatar_id_list.appendSlice(a, &.{ 1011, 1021 });
    const started = try f.request(a, start);
    try std.testing.expectEqual(@as(usize, 3), started.outgoing.items.len);
    try std.testing.expectEqual(@as(u16, 976), started.outgoing.items[0].command);
    try std.testing.expectEqual(@as(u16, 9044), started.outgoing.items[1].command);
    const enter_dg = try decoded(pb.BigSceneDungeonEnterScNotify, a, started.outgoing.items[0]);
    const dg_info = enter_dg.dungeon_info.?;
    try std.testing.expectEqual(@as(u32, 105002), dg_info.big_scene_id);
    try std.testing.expectEqual(@as(u32, 1), dg_info.dungeon_uid);
    try std.testing.expectEqual(@as(usize, 1), dg_info.floor_list.items.len);
    try std.testing.expectEqual(@as(u32, 173703), dg_info.floor_list.items[0].floor_id);
    try std.testing.expectEqual(@as(u32, 6905511), dg_info.hadal_info.?.zone_id);
    try std.testing.expectEqual(@as(u32, 1), dg_info.hadal_info.?.layer_index);
    try std.testing.expectEqual(@as(u32, 0), dg_info.hadal_info.?.sub_layer_index);
    try std.testing.expectEqual(@as(u32, 1), dg_info.hadal_info.?.room_index);
    try std.testing.expectEqual(buff_id, dg_info.hadal_info.?.layer_item_id);
    try std.testing.expectEqual(@as(u32, 1), dg_info.seed_info.?.seed);
    try std.testing.expectEqual(@as(u32, 1227090001), dg_info.seed_info.?.quest_id);

    const enter_fl = try decoded(pb.EnterFloorScNotify, a, started.outgoing.items[1]);
    try std.testing.expectEqual(@as(u32, 173703), enter_fl.floor_id);
    try std.testing.expectEqual(@as(u32, 1737), enter_fl.scene_id);
    try std.testing.expectEqual(@as(i32, 4), enter_fl.pos.?.x);
    try std.testing.expectEqual(@as(i32, 1232), enter_fl.pos.?.y);
    try std.testing.expectEqual(@as(i32, -856), enter_fl.pos.?.z);
    try std.testing.expectEqual(@as(i32, 1011), enter_fl.control_entity.?.entity.?.Avatar.avatar_id);
    const team = enter_fl.big_scene_team.?;
    try std.testing.expectEqual(@as(usize, 2), team.scene_avatar_list.items.len);
    try std.testing.expectEqual(@as(usize, 2), team.cur_scene_avatar_list.items.len);
    try std.testing.expect(team.cur_scene_avatar_list.items[0].unit.?.properties.items.len > 0);
    try std.testing.expectEqual(@as(u32, 50002), team.cur_buddy.?.buddy_id);
    try std.testing.expectEqual(@as(i32, 0), (try decoded(pb.StartHadalZoneBattleScRsp, a, started.outgoing.items[2])).retcode);
    try std.testing.expectEqual(@as(u32, 0), f.player.big_scene.cur_floor_id);
    try std.testing.expect(f.session.activeBigSceneHadal() != null);

    // 2. EnterFloorDone spawns lead party avatar and activates only Group 173700010 (19 gadgets; never duplicates 173700009).
    const floor173703 = f.assets.world.findFloor(173703).?;
    const done = try f.request(a, pb.EnterFloorDoneCsReq{ .floor_md5 = floor173703.md5, .floor_version = 1 });
    try std.testing.expectEqual(@as(usize, 5), done.outgoing.items.len);
    const master_appear = try decoded(pb.SceneEntityAppearScNotify, a, done.outgoing.items[0]);
    try std.testing.expectEqual(@as(i32, 1011), master_appear.entity_list.items[0].entity.?.Avatar.avatar_id);
    try std.testing.expectEqual(@as(i32, 4), master_appear.entity_list.items[0].position.?.x);
    const group_create = try decoded(pb.GroupMemberCreateScNotify, a, done.outgoing.items[1]);
    try std.testing.expectEqual(@as(usize, 19), group_create.group_member_list.items.len);
    for (group_create.group_member_list.items) |member| {
        try std.testing.expectEqual(@as(u32, 173700010), member.group_id);
    }
    const group_ready = try decoded(pb.GroupOrderReadyScNotify, a, done.outgoing.items[2]);
    try std.testing.expectEqual(@as(u32, 173700010), group_ready.group_info.?.group_id);
    const gadget_appear = try decoded(pb.SceneEntityAppearScNotify, a, done.outgoing.items[3]);
    try std.testing.expectEqual(@as(usize, 19), gadget_appear.entity_list.items.len);
    try expectReceipt(done.outgoing.items[4]);
    try std.testing.expectEqual(@as(u32, 0), f.player.big_scene.cur_floor_id);

    // 3. ActiveRollbackPoint during BigScene-Hadal succeeds without mutating saved exploration coordinates.
    const rbp = try f.request(a, pb.ActiveRollbackPointCsReq{
        .rollback_point = .{ .position = .{ .x = 999, .y = 888, .z = 777 }, .rotation = .{ .y = 45 } },
    });
    try std.testing.expect(!rbp.changed);
    try std.testing.expectEqual(saved_bs_pos, f.player.big_scene.position);

    // 4. HadalStatEndRoom + EndBigSceneDungeonCsReq (8521) -> BigSceneDungeonEndScNotify (8191) + EndBigSceneDungeonScRsp (9860) + battle_summary.
    var room_rec: pb.BattleDataRecord = .{};
    try room_rec.avatar_member_list.append(a, .{ .avatar_id = 1011, .damage = 8_000, .stun = 450 });
    try room_rec.avatar_member_list.append(a, .{ .avatar_id = 1021, .damage = 2_000, .stun = 150 });
    _ = try f.request(a, pb.HadalStatEndRoomCsReq{ .result = .{ .result = 1, .battle_data_record = room_rec } });

    var bstats: pb.BattleStatistics = .{ .duration_ms = 30_000, .result = 1 };
    try bstats.avatar_list.append(a, .{ .avatar_id = 1011, .damage = 10_000_000 });
    try bstats.avatar_list.append(a, .{ .avatar_id = 1021, .damage = 2_345_678 });
    const bstats_raw = try codec.encodeAlloc(.main, a, bstats);

    const end_res = try f.request(a, pb.EndBigSceneDungeonCsReq{
        .end_info = .{
            .score = 20_000,
            .end_type = 1,
            .hadal_end = .{ .fight_result = .{ .result = 1, .battle_stats_raw = bstats_raw } },
        },
    });
    try std.testing.expectEqual(@as(usize, 2), end_res.outgoing.items.len);
    try std.testing.expectEqual(@as(u16, 8191), end_res.outgoing.items[0].command);
    const end_ntf = try decoded(pb.BigSceneDungeonEndScNotify, a, end_res.outgoing.items[0]);
    try std.testing.expectEqual(@as(u32, 1), end_ntf.result);
    const qr = end_ntf.summary.?.quest_result.?;
    try std.testing.expectEqual(f.session.cur_battle.?.hadal.options.quest_id, qr.quest_id);
    try std.testing.expectEqual(@as(u32, 4), qr.rank);
    try std.testing.expectEqual(@as(usize, 2), qr.avatar_contribution_list.items.len);
    const hmap = end_ntf.summary.?.hadal_summary.?.hadal_summary.?.battle_data_record_map.items;
    try std.testing.expectEqual(@as(usize, 1), hmap.len);
    try std.testing.expectEqual(@as(u32, 690551011), hmap[0].key);
    try std.testing.expectEqual(@as(u16, 9860), end_res.outgoing.items[1].command);
    try std.testing.expectEqual(@as(i32, 0), (try decoded(pb.EndBigSceneDungeonScRsp, a, end_res.outgoing.items[1])).retcode);
    try std.testing.expect(f.session.cur_battle.? == .hadal);
    const bs_summary = end_res.battle_summary.?;
    try std.testing.expectEqual(Session.BattleMode.hadal, bs_summary.mode);
    try std.testing.expectEqual(@as(u32, 6905511), bs_summary.zone_id);
    try std.testing.expectEqual(@as(u32, 1), bs_summary.layer_index);
    try std.testing.expectEqual(@as(u64, 12_345_678), bs_summary.total_damage);
    try std.testing.expectEqual(@as(u64, 30_000), bs_summary.duration_ms);
    try std.testing.expect(end_res.battle_loadout != null);

    // 5. BigScene RestartBigSceneDungeonCsReq (3240) increments dungeon_uid & resets view_objects so EnterFloorDone succeeds again.
    const retried = try f.request(a, pb.RestartBigSceneDungeonCsReq{});
    try std.testing.expectEqual(@as(usize, 3), retried.outgoing.items.len);
    try std.testing.expectEqual(@as(u16, 976), retried.outgoing.items[0].command);
    try std.testing.expectEqual(@as(u16, 9044), retried.outgoing.items[1].command);
    const retry_dg = try decoded(pb.BigSceneDungeonEnterScNotify, a, retried.outgoing.items[0]);
    try std.testing.expectEqual(@as(u32, 2), retry_dg.dungeon_info.?.dungeon_uid);
    try std.testing.expectEqual(@as(u32, 2), retry_dg.dungeon_info.?.seed_info.?.seed);
    try std.testing.expectEqual(@as(u32, 1227090001), retry_dg.dungeon_info.?.seed_info.?.quest_id);
    try expectReceipt(retried.outgoing.items[2]);
    try std.testing.expect(f.session.view_objects == null);
    const done2 = try f.request(a, pb.EnterFloorDoneCsReq{ .floor_md5 = floor173703.md5, .floor_version = 1 });
    try expectReceipt(done2.outgoing.items[done2.outgoing.items.len - 1]);

    // 5b. Manual ESC quit (end_type=2, fight_result.result=2) echoes result=2 with EndBigSceneDungeonScRsp (9860).
    var quit_rec: pb.BattleDataRecord = .{};
    try quit_rec.avatar_member_list.append(a, .{ .avatar_id = 1011, .damage = 500_000 });
    _ = try f.request(a, pb.HadalStatEndRoomCsReq{ .result = .{ .result = 2, .battle_data_record = quit_rec } });
    const manual_quit = try f.request(a, pb.EndBigSceneDungeonCsReq{
        .end_info = .{
            .end_type = 2,
            .hadal_end = .{ .fight_result = .{ .result = 2, .total_time = 27_000, .battle_data_record = quit_rec } },
        },
    });
    try std.testing.expectEqual(@as(usize, 2), manual_quit.outgoing.items.len);
    const quit_ntf = try decoded(pb.BigSceneDungeonEndScNotify, a, manual_quit.outgoing.items[0]);
    try std.testing.expectEqual(@as(u32, 2), quit_ntf.result);
    try std.testing.expectEqual(@as(u32, 1227090001), quit_ntf.summary.?.quest_result.?.quest_id);
    try std.testing.expectEqual(@as(u32, 0), quit_ntf.summary.?.quest_result.?.rank);
    try std.testing.expectEqual(@as(u16, 9860), manual_quit.outgoing.items[1].command);
    try std.testing.expectEqual(@as(i32, 0), (try decoded(pb.EndBigSceneDungeonScRsp, a, manual_quit.outgoing.items[1])).retcode);

    // 6. LeaveBigSceneDungeonCsReq (3809) clears battle & view_objects and returns to Hall.
    const left = try f.request(a, pb.LeaveBigSceneDungeonCsReq{});
    try std.testing.expectEqual(@as(usize, 2), left.outgoing.items.len);
    const hall_enter = try decoded(pb.EnterSceneScNotify, a, left.outgoing.items[0]);
    try std.testing.expectEqual(@as(u32, 1), hall_enter.scene.?.scene_type);
    try expectReceipt(left.outgoing.items[1]);
    try std.testing.expect(f.session.cur_battle == null);
    try std.testing.expect(f.session.view_objects == null);
    try std.testing.expectEqual(@as(u32, 0), f.player.big_scene.cur_floor_id);

    // 6b. RestartBigSceneDungeonCsReq (3240) outside a BigScene dungeon fails cleanly with dungeon_no_retry.
    const stale_restart = try f.request(a, pb.RestartBigSceneDungeonCsReq{});
    try std.testing.expectEqual(@as(usize, 1), stale_restart.outgoing.items.len);
    try std.testing.expectEqual(pb.Retcode.dungeon_no_retry, try expectDummyFail(a, stale_restart.outgoing.items[0]));

    // 7. Boss Practice override (890011 -> 6905511 L1) uses BigScene-Hadal, falls back to fight_result record/end_type, and hot-switches back to .none via 3240.
    f.practice_override = .{ .target = .{ .zone_id = 6905511, .layer_index = 1, .layer_item_id = buff_id } };
    var p_start: pb.StartHadalZoneBattleCsReq = .{
        .zone_id = Hadal.wood_dummy_zone_id,
        .layer_index = 1,
        .layer_item_id = 1009917,
    };
    try p_start.first_room_avatar_id_list.append(a, 1011);
    const p_started = try f.request(a, p_start);
    try std.testing.expectEqual(@as(usize, 3), p_started.outgoing.items.len);
    const p_dg = try decoded(pb.BigSceneDungeonEnterScNotify, a, p_started.outgoing.items[0]);
    try std.testing.expectEqual(@as(u32, 6905511), p_dg.dungeon_info.?.hadal_info.?.zone_id);
    try std.testing.expectEqual(@as(u32, 3), p_dg.dungeon_info.?.dungeon_uid);
    try std.testing.expectEqual(@as(u32, 1227090001), p_dg.dungeon_info.?.seed_info.?.quest_id);
    try std.testing.expect(f.session.cur_battle.?.hadal.options.from_wood_dummy);

    var fb_rec: pb.BattleDataRecord = .{};
    try fb_rec.avatar_member_list.append(a, .{ .avatar_id = 1011, .damage = 55_000 });
    const p_end = try f.request(a, pb.EndBigSceneDungeonCsReq{
        .end_info = .{
            .end_type = 2,
            .hadal_end = .{ .fight_result = .{ .result = 0, .total_time = 5_000, .battle_data_record = fb_rec } },
        },
    });
    const p_end_ntf = try decoded(pb.BigSceneDungeonEndScNotify, a, p_end.outgoing.items[0]);
    try std.testing.expectEqual(@as(u32, 2), p_end_ntf.result);
    try std.testing.expectEqual(@as(u32, 0), p_end_ntf.summary.?.quest_result.?.rank);
    try std.testing.expectEqual(@as(u32, 690551011), p_end_ntf.summary.?.hadal_summary.?.hadal_summary.?.battle_data_record_map.items[0].key);
    try std.testing.expectEqual(@as(u16, 9860), p_end.outgoing.items[1].command);
    try std.testing.expectEqual(@as(i32, 0), (try decoded(pb.EndBigSceneDungeonScRsp, a, p_end.outgoing.items[1])).retcode);
    try std.testing.expect(p_end.battle_summary.?.from_wood_dummy);
    try std.testing.expectEqual(@as(u32, 6905511), p_end.battle_summary.?.zone_id);

    f.practice_override = .none;
    const p_back = try f.request(a, pb.RestartBigSceneDungeonCsReq{});
    try std.testing.expectEqual(@as(usize, 2), p_back.outgoing.items.len);
    const back_enter = try decoded(pb.EnterSceneScNotify, a, p_back.outgoing.items[0]);
    try std.testing.expectEqual(@as(u32, Hadal.wood_dummy_zone_id), back_enter.scene.?.hadal_zone_scene_data.?.zone_id);
    try std.testing.expectEqual(@as(u32, 1009917), back_enter.scene.?.hadal_zone_scene_data.?.layer_item_id);
    try expectReceipt(p_back.outgoing.items[1]);
    try std.testing.expect(f.session.activeBigSceneHadal() == null);
}
