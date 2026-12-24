const std = @import("std");
const Assets = @import("assets.zig");
const Player = @import("player.zig");

test "schema 1 keeps numeric avatar identity and equipped instance references" {
    const pb = @import("protocol").pb;
    // Schema 1 varints: agent 1011, weapon 0x10000, disc 0x20011 in slot one.
    const slots = [_]u8{ 0x08, 0x91, 0x80, 0x08, 0x10, 0, 0x18, 0, 0x20, 0, 0x28, 0, 0x30, 0 };
    const avatar = [_]u8{ 0x08, 0xf3, 0x07, 0x78, 0x80, 0x80, 0x04, 0x82, 0x01, slots.len } ++ slots;
    var reader = std.Io.Reader.fixed(&avatar);
    const item = try pb.decode(.stable, Player.Avatar, std.testing.allocator, &reader);
    try std.testing.expectEqual(@as(Player.AvatarId, @fromBackingInt(1011)), item.id);
    try std.testing.expectEqual(@as(Player.WeaponUid, @fromBackingInt(0x10000)), item.weapon_uid.get().?);
    try std.testing.expectEqual(@as(Player.DiscUid, @fromBackingInt(0x20011)), item.equipment.one.get().?);
    try std.testing.expect(item.equipment.two.get() == null);
    const rewritten = try pb.encodeAlloc(.stable, std.testing.allocator, item.equipment);
    defer std.testing.allocator.free(rewritten);
    try std.testing.expectEqualSlices(u8, &slots, rewritten);
}

test "initial player defaults and ownership" {
    var dir = try std.Io.Dir.cwd().openDir(std.testing.io, "assets/phlegon", .{});
    defer dir.close(std.testing.io);
    var assets = try Assets.load(std.testing.allocator, std.testing.io, dir);
    defer assets.deinit();
    var first = try Player.initNew(std.testing.allocator, &assets, @fromBackingInt(@intCast(1001)));
    defer first.deinit(std.testing.allocator);
    var second = try Player.initNew(std.testing.allocator, &assets, @fromBackingInt(@intCast(1002)));
    defer second.deinit(std.testing.allocator);
    try std.testing.expectEqual(67, first.avatars.items.len);
    // Expected baseline value from the bundled template table, independent of initNew.
    const expected_avatars = [_]u32{
        1011, 1021, 1031, 1041, 1051, 1061, 1071, 1081, 1091, 1101, 1111, 1121, 1131,
        1141, 1151, 1161, 1171, 1181, 1191, 1201, 1211, 1221, 1241, 1251, 1261, 1271,
        1281, 1291, 1301, 1311, 1321, 1331, 1341, 1351, 1361, 1371, 1381, 1391, 1401,
        1411, 1421, 1431, 1441, 1451, 1461, 1471, 1481, 1491, 1501, 1511, 1521, 1531,
        1541, 1551, 1561, 1571, 1581, 1591, 1601, 1611, 1621, 1631, 1641, 1651, 1661,
        1671, 1691,
    };
    for (first.avatars.items, expected_avatars) |avatar, id| try std.testing.expectEqual(id, @backingInt(avatar.id));
    try std.testing.expectEqual(45, first.buddies.items.len);
    try std.testing.expectEqual(assets.weapons.len, first.weapons.items.len);
    try std.testing.expectEqual(0, first.equipment.items.len);
    try std.testing.expectEqualStrings("Proxy", first.nickname);
    try std.testing.expect(first.avatar(@fromBackingInt(@intCast(1602))) == null);
    const anbi = first.avatar(@fromBackingInt(@intCast(1011))).?;
    try std.testing.expectEqual(60, anbi.level);
    try std.testing.expectEqual(6, anbi.rank);
    try std.testing.expectEqual(6, anbi.talents);
    try std.testing.expectEqual(0, anbi.mindscape_tabs);
    try std.testing.expectEqual(7, anbi.skills.core);
    try std.testing.expectEqual(12, anbi.skills.common);
    try std.testing.expectEqual(null, anbi.awakening_materials);
    try std.testing.expectEqual(6, first.avatar(@fromBackingInt(@intCast(1021))).?.awakening_materials);
    try std.testing.expectEqual(5, first.buddies.items[0].star);
    try std.testing.expectEqual(0x10000, @backingInt(first.weapons.items[0].uid));
    try std.testing.expectEqual(360, first.city_time.minutes);
    try std.testing.expectEqual(1, first.city_time.day);
    try std.testing.expectEqual(@as(u32, Player.default_protagonist_id), @backingInt(first.basic.avatar_id));
    try std.testing.expectEqual(@as(u32, Player.default_protagonist_id), @backingInt(first.basic.control_avatar_id));
    try std.testing.expectEqual(@as(u32, 2021), @backingInt(first.basic.avatar_id));
    try std.testing.expectEqual(@as(u32, 2021), @backingInt(first.basic.control_avatar_id));
    try std.testing.expectEqual(@as(u32, Player.default_guise_id), @backingInt(first.basic.guise_id));
    try std.testing.expectEqualSlices(u32, &.{Player.default_post_girl_id}, first.post_girl.show_ids.items);
    try std.testing.expect(!first.post_girl.random_toggle);
    try first.validate(&assets);
    first.avatars.items[0].level = 1;
    try std.testing.expectEqual(60, second.avatars.items[0].level);
}

test "loaded state rejects unknown references and invalid values without filling defaults" {
    var dir = try std.Io.Dir.cwd().openDir(std.testing.io, "assets/phlegon", .{});
    defer dir.close(std.testing.io);
    var assets = try Assets.load(std.testing.allocator, std.testing.io, dir);
    defer assets.deinit();
    var player = try Player.initNew(std.testing.allocator, &assets, @fromBackingInt(@intCast(1)));
    defer player.deinit(std.testing.allocator);
    player.avatars.items[0].weapon_uid = @fromBackingInt(@intCast(123));
    try std.testing.expectError(error.InvalidReference, player.validate(&assets));
    player.avatars.items[0].weapon_uid = .none;
    player.city_time.minutes = 1441;
    try std.testing.expectError(error.InvalidCityTime, player.validate(&assets));
    player.city_time.minutes = 1440;
    try player.validate(&assets);
    player.city_time.minutes = 0;
    player.hall.transform = .{ .position = .{ .x = std.math.nan(f64) } };
    try std.testing.expectError(error.InvalidPosition, player.validate(&assets));
    player.hall.transform = null;
    player.post_girl.show_ids.clearRetainingCapacity();
    try player.validate(&assets);
    try player.post_girl.show_ids.append(std.testing.allocator, 9999999);
    try std.testing.expectError(error.UnknownTemplate, player.validate(&assets));
    player.post_girl.show_ids.items[0] = Player.default_post_girl_id;
    try player.post_girl.show_ids.append(std.testing.allocator, Player.default_post_girl_id);
    try std.testing.expectError(error.DuplicateIdentity, player.validate(&assets));
    player.post_girl.show_ids.items.len = 1;
    player.avatars.items[0].id = @fromBackingInt(@intCast(999999));
    try std.testing.expectError(error.UnknownTemplate, player.validate(&assets));
    player.avatars.items[0].id = @fromBackingInt(@intCast(1011));
    // Existing saves with Wise (2011) remain completely valid.
    player.basic.avatar_id = @fromBackingInt(@intCast(2011));
    player.basic.control_avatar_id = @fromBackingInt(@intCast(2011));
    player.basic.guise_id = @fromBackingInt(@intCast(2011));
    try player.validate(&assets);
}

test "new player allocation failure is leak free" {
    var directory = try std.Io.Dir.cwd().openDir(std.testing.io, "assets/phlegon", .{});
    defer directory.close(std.testing.io);
    var assets = try Assets.load(std.testing.allocator, std.testing.io, directory);
    defer assets.deinit();
    try std.testing.checkAllAllocationFailures(std.testing.allocator, newPlayerWithFailures, .{&assets});
}
fn newPlayerWithFailures(allocator: std.mem.Allocator, assets: *const Assets) !void {
    var player = try Player.initNew(allocator, assets, @fromBackingInt(@intCast(1)));
    defer player.deinit(allocator);
    try player.validate(assets);
}

test "persisted equipment references stay exact and duplicate identities fail" {
    const allocator = std.testing.allocator;
    var directory = try std.Io.Dir.cwd().openDir(std.testing.io, "assets/phlegon", .{});
    defer directory.close(std.testing.io);
    var assets = try Assets.load(allocator, std.testing.io, directory);
    defer assets.deinit();
    var player = try Player.initNew(allocator, &assets, @fromBackingInt(@intCast(1)));
    defer player.deinit(allocator);
    var disk: Player.Equipment = .{ .uid = @fromBackingInt(@intCast(0x20000)), .id = @fromBackingInt(@intCast(31021)), .level = 15, .star = 5 };
    try disk.properties.append(.{ .key = 12101, .base_value = 316, .add_value = 7 });
    try player.equipment.append(allocator, disk);
    player.avatars.items[0].weapon_uid = .fromUid(player.weapons.items[0].uid);
    player.avatars.items[0].equipment.one = .fromUid(disk.uid);
    try player.validate(&assets);
    player.avatars.items[1].weapon_uid = .fromUid(player.weapons.items[0].uid);
    try std.testing.expectError(error.InvalidReference, player.validate(&assets));
    player.avatars.items[1].weapon_uid = .none;
    player.weapons.items[1].uid = player.weapons.items[0].uid;
    try std.testing.expectError(error.DuplicateIdentity, player.validate(&assets));
}

test "validation alone leaves missing avatars unchanged" {
    const allocator = std.testing.allocator;
    var directory = try std.Io.Dir.cwd().openDir(std.testing.io, "assets/phlegon", .{});
    defer directory.close(std.testing.io);
    var assets = try Assets.load(allocator, std.testing.io, directory);
    defer assets.deinit();
    var player = try Player.initNew(allocator, &assets, @fromBackingInt(@intCast(1)));
    defer player.deinit(allocator);
    player.avatars.items.len = 1;
    player.basic.guise_id = player.avatars.items[0].id;
    try player.validate(&assets);
    try std.testing.expectEqual(1, player.avatars.items.len);
}

test "roster upgrade reserves before mutation and uses current default awakening rules" {
    const allocator = std.testing.allocator;
    var directory = try std.Io.Dir.cwd().openDir(std.testing.io, "assets/phlegon", .{});
    defer directory.close(std.testing.io);
    var assets = try Assets.load(allocator, std.testing.io, directory);
    defer assets.deinit();
    var player = try Player.initNew(allocator, &assets, @fromBackingInt(@as(u32, 1)));
    defer player.deinit(allocator);
    try player.avatars.shrinkAndFreePrecise(allocator, 1);
    player.basic.guise_id = player.avatars.items[0].id;
    player.avatars.items[0].level = 1;
    const original = player.avatars.items[0];
    var failing: std.testing.FailingAllocator = .init(allocator, .{ .fail_index = 0, .resize_fail_index = 0 });
    try std.testing.expectError(error.OutOfMemory, player.addMissingDefaultAvatars(failing.allocator(), &assets));
    try std.testing.expectEqual(1, player.avatars.items.len);
    try std.testing.expectEqualDeep(original, player.avatars.items[0]);
    try std.testing.expect(try player.addMissingDefaultAvatars(allocator, &assets));
    try std.testing.expectEqual(67, player.avatars.items.len);
    try std.testing.expectEqualDeep(original, player.avatars.items[0]);
    const awakened = player.avatar(@fromBackingInt(@as(u32, 1021))).?;
    try std.testing.expectEqual(6, awakened.awakening_materials);
    try std.testing.expectEqual(7, awakened.skills.core);
    try std.testing.expect(player.avatar(@fromBackingInt(@as(u32, 1602))) == null);
    try std.testing.expect(!try player.addMissingDefaultAvatars(failing.allocator(), &assets));
    try player.validate(&assets);
}

test "avatar form_id and big_scene persist across schema 1 encode and decode" {
    const allocator = std.testing.allocator;
    const protocol = @import("protocol").pb;
    var directory = try std.Io.Dir.cwd().openDir(std.testing.io, "assets/phlegon", .{});
    defer directory.close(std.testing.io);
    var assets = try Assets.load(allocator, std.testing.io, directory);
    defer assets.deinit();
    var player = try Player.initNew(allocator, &assets, @fromBackingInt(@as(u32, 7)));
    defer player.deinit(allocator);

    const floor_id = assets.world.floors[0].id;
    player.avatars.items[0].form_id = @fromBackingInt(@as(u32, 1502));
    try std.testing.expectError(error.InvalidReference, player.validate(&assets));
    const idx = for (player.avatars.items, 0..) |av, i| {
        if (@backingInt(av.id) == 1501) break i;
    } else return error.MissingFormAvatar;
    player.avatars.items[0].form_id = .none;
    player.avatars.items[idx].form_id = @fromBackingInt(@as(u32, 1502));
    player.big_scene = .{
        .cur_floor_id = floor_id,
        .position = .{ .x = 120, .y = 10, .z = -45 },
        .rotation = .{ .x = 0, .y = 90, .z = 0 },
        .lineup_1 = @fromBackingInt(@as(u32, 1011)),
        .lineup_2 = @fromBackingInt(@as(u32, 1501)),
    };
    const other_post_girl = for (assets.post_girls) |pg| {
        if (pg.id != Player.default_post_girl_id) break pg.id;
    } else return error.MissingPostGirl;
    try player.post_girl.show_ids.append(allocator, other_post_girl);
    player.post_girl.random_toggle = true;
    try player.validate(&assets);

    const bytes = try protocol.encodeAlloc(.stable, allocator, player);
    defer allocator.free(bytes);
    var reader = std.Io.Reader.fixed(bytes);
    var decoded_player = try protocol.decode(.stable, Player, allocator, &reader);
    defer decoded_player.deinit(allocator);
    try decoded_player.validate(&assets);
    try std.testing.expectEqual(@as(u32, floor_id), decoded_player.big_scene.cur_floor_id);
    try std.testing.expectEqual(-45, decoded_player.big_scene.position.z);
    try std.testing.expectEqual(1502, @backingInt(decoded_player.avatar(@fromBackingInt(@as(u32, 1501))).?.form_id));
    try std.testing.expectEqualSlices(u32, &.{ Player.default_post_girl_id, other_post_girl }, decoded_player.post_girl.show_ids.items);
    try std.testing.expect(decoded_player.post_girl.random_toggle);
}

test "camera master mode, system settings and disc flags keep schema 1 backward compatibility" {
    const allocator = std.testing.allocator;
    const protocol = @import("protocol").pb;
    var directory = try std.Io.Dir.cwd().openDir(std.testing.io, "assets/phlegon", .{});
    defer directory.close(std.testing.io);
    var assets = try Assets.load(allocator, std.testing.io, directory);
    defer assets.deinit();

    var legacy = try Player.initNew(allocator, &assets, @fromBackingInt(@as(u32, 9)));
    defer legacy.deinit(allocator);
    const legacy_bytes = try protocol.encodeAlloc(.stable, allocator, legacy);
    defer allocator.free(legacy_bytes);

    var legacy_reader = std.Io.Reader.fixed(legacy_bytes);
    var decoded_legacy = try protocol.decode(.stable, Player, allocator, &legacy_reader);
    defer decoded_legacy.deinit(allocator);
    try decoded_legacy.validate(&assets);
    try std.testing.expect(!decoded_legacy.camera_master_mode);
    try std.testing.expectEqual(@as(usize, 0), decoded_legacy.system_settings.keyboard.items.len);

    legacy.camera_master_mode = true;
    try legacy.system_settings.keyboard.append(allocator, .{ .input = 1, .key = 17 });
    try legacy.system_settings.mouse.append(allocator, .{ .input = 2, .key = 0 });
    const disc_id: u32 = assets.equipment[0].item_id;
    try legacy.equipment.append(allocator, .{
        .uid = @fromBackingInt(@as(u32, 0x20001)),
        .id = @fromBackingInt(disc_id),
        .level = 15,
        .star = 5,
        .locked = true,
    });
    try legacy.validate(&assets);

    const upgraded_bytes = try protocol.encodeAlloc(.stable, allocator, legacy);
    defer allocator.free(upgraded_bytes);
    var up_reader = std.Io.Reader.fixed(upgraded_bytes);
    var decoded_up = try protocol.decode(.stable, Player, allocator, &up_reader);
    defer decoded_up.deinit(allocator);
    try decoded_up.validate(&assets);
    try std.testing.expect(decoded_up.camera_master_mode);
    try std.testing.expectEqual(@as(usize, 1), decoded_up.system_settings.keyboard.items.len);
    try std.testing.expectEqual(@as(i32, 17), decoded_up.system_settings.keyboard.items[0].key);
    try std.testing.expectEqual(@as(usize, 1), decoded_up.system_settings.mouse.items.len);
    try std.testing.expect(decoded_up.equipment.items[0].locked);
    try std.testing.expect(!decoded_up.equipment.items[0].trashed);

    decoded_up.equipment.items[0].trashed = true;
    try std.testing.expectError(error.InvalidItem, decoded_up.validate(&assets));
}

test "big_scene.buddy validates ownership and keeps schema 1 compatibility" {
    const allocator = std.testing.allocator;
    const protocol = @import("protocol").pb;
    var directory = try std.Io.Dir.cwd().openDir(std.testing.io, "assets/phlegon", .{});
    defer directory.close(std.testing.io);
    var assets = try Assets.load(allocator, std.testing.io, directory);
    defer assets.deinit();

    var player = try Player.initNew(allocator, &assets, @fromBackingInt(@as(u32, 11)));
    defer player.deinit(allocator);
    try std.testing.expectEqual(Player.TemplateId.none, player.big_scene.buddy);

    // Encode legacy-equivalent payload (buddy == .none omits field #7) and decode back as .none.
    const legacy_bytes = try protocol.encodeAlloc(.stable, allocator, player);
    defer allocator.free(legacy_bytes);
    var legacy_reader = std.Io.Reader.fixed(legacy_bytes);
    var decoded_legacy = try protocol.decode(.stable, Player, allocator, &legacy_reader);
    defer decoded_legacy.deinit(allocator);
    try decoded_legacy.validate(&assets);
    try std.testing.expectEqual(Player.TemplateId.none, decoded_legacy.big_scene.buddy);

    // Owned buddy lookup succeeds; unowned returns null and fails validation.
    const owned_id = player.buddies.items[0].id;
    try std.testing.expect(player.buddy(owned_id) != null);
    try std.testing.expect(player.buddy(@fromBackingInt(@as(u32, 999999))) == null);

    player.big_scene.buddy = @fromBackingInt(@as(u32, 999999));
    try std.testing.expectError(error.InvalidReference, player.validate(&assets));

    player.big_scene.buddy = owned_id;
    try player.validate(&assets);

    const bytes = try protocol.encodeAlloc(.stable, allocator, player);
    defer allocator.free(bytes);
    var reader = std.Io.Reader.fixed(bytes);
    var decoded_player = try protocol.decode(.stable, Player, allocator, &reader);
    defer decoded_player.deinit(allocator);
    try decoded_player.validate(&assets);
    try std.testing.expectEqual(owned_id, decoded_player.big_scene.buddy);
}

test "default protagonist, guise, and post_girl exist in assets and fall back safely when absent" {
    const allocator = std.testing.allocator;
    var directory = try std.Io.Dir.cwd().openDir(std.testing.io, "assets/phlegon", .{});
    defer directory.close(std.testing.io);
    var assets = try Assets.load(allocator, std.testing.io, directory);
    defer assets.deinit();

    try std.testing.expect(assets.findAvatar(Player.default_protagonist_id) != null);
    try std.testing.expect(assets.findAvatar(Player.default_guise_id) != null);
    try std.testing.expect(assets.findPostGirl(Player.default_post_girl_id) != null);

    // Synthetic stripped assets without default_guise_id (1641) or default_post_girl_id (3510060).
    const synth_avatars = [_]Assets.Avatar{
        .{ .id = 1011, .camp = 1, .audio_event_replace_param = "" },
        .{ .id = 2011, .camp = 0, .audio_event_replace_param = "" },
        .{ .id = 2021, .camp = 0, .audio_event_replace_param = "" },
    };
    var synthetic = assets;
    synthetic.avatars = &synth_avatars;
    synthetic.post_girls = &.{};

    var player = try Player.initNew(allocator, &synthetic, @fromBackingInt(@as(u32, 12)));
    defer player.deinit(allocator);
    try std.testing.expectEqual(@as(u32, Player.default_protagonist_id), @backingInt(player.basic.guise_id));
    try std.testing.expectEqual(@as(usize, 0), player.post_girl.show_ids.items.len);
    try player.validate(&synthetic);
}
