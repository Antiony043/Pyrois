const std = @import("std");
const Assets = @import("assets.zig");
const Scene = @import("scene.zig");
const a = std.testing.allocator;

// Sample Phlegon scene objects & ZON graphs for unit tests.
const sample_objects = [_]Scene.Object{
    .{ .tag_id = 42, .default_interact_id = 7, .name = "npc" },
};
const sample_main_city_zon: [:0]const u8 = ".{ .{ .id = 1, .actions = .{ .{ .create_npc = 42 } } } }";
const sample_interacts_zon: [:0]const u8 = ".{ .{ .id = 10000001, .actions = .{ .{ .switch_section = .{ .section_id = 2, .transform_id = \"Workshop\", .camera_x = 6000, .camera_y = 0 } } } } }";

test "fixed inputs load consumed tables and main city graphs" {
    var directory = try std.Io.Dir.cwd().openDir(std.testing.io, "assets/phlegon", .{});
    defer directory.close(std.testing.io);
    var assets = try Assets.load(a, std.testing.io, directory);
    defer assets.deinit();
    try std.testing.expect(assets.metadata.isValid());
    try std.testing.expectEqualStrings("CNBetaWin3.5.3", assets.metadata.client_version);
    try std.testing.expectEqualStrings("21437789", assets.metadata.data_revision);
    try std.testing.expectEqual(137, assets.avatars.len);
    try std.testing.expectEqual(109, assets.weapons.len);
    try std.testing.expectEqual(24064, assets.objects.len);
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
    try std.testing.expectEqual(@as(usize, 42), assets.shiyu_rotations.len);
    var shiyu_counts: [2]usize = @splat(0);
    for (assets.shiyu_rotations) |rotation| {
        try std.testing.expect(Assets.isShiyuZoneId(rotation.zone_id));
        const index: usize = switch (rotation.group_id) {
            201 => 0,
            301 => 1,
            else => return error.UnexpectedRotation,
        };
        switch (rotation.entrance_id) {
            1 => {},
            13, 14 => try std.testing.expectEqual(@as(u32, 301), rotation.group_id),
            else => return error.UnexpectedRotation,
        }
        shiyu_counts[index] += 1;
        try std.testing.expectEqual(@as(u32, if (index == 0) 7 else 5), rotation.last_layer);
    }
    try std.testing.expectEqual([2]usize{ 39, 3 }, shiyu_counts);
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
    var directory = try std.Io.Dir.cwd().openDir(std.testing.io, "assets/phlegon", .{});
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

    const actual_battle = assets.battle_avatars;
    assets.battle_avatars = &.{ actual_battle[0], actual_battle[0] };
    try std.testing.expectError(error.DuplicateTemplateId, assets.validate());
    assets.battle_avatars = actual_battle;

    const actual_adv = assets.advances;
    assets.advances = &.{ actual_adv[0], actual_adv[0] };
    try std.testing.expectError(error.DuplicateTemplateId, assets.validate());
    assets.advances = actual_adv;

    const actual_layers = assets.zone_layers;
    assets.zone_layers = &.{ actual_layers[0], actual_layers[0] };
    try std.testing.expectError(error.DuplicateTemplateId, assets.validate());
    assets.zone_layers = actual_layers;

    const actual_zq = assets.zone_quests;
    assets.zone_quests = &.{ actual_zq[0], actual_zq[0] };
    try std.testing.expectError(error.DuplicateTemplateId, assets.validate());
    assets.zone_quests = actual_zq;
}

test "PHLEGON1 scene object encoding/decoding and ZON scene graphs preserve identity" {
    const encoded = try Scene.encodeObjects(a, &sample_objects);
    defer a.free(encoded);
    try std.testing.expectEqualSlices(u8, &Scene.magic, encoded[0..8]);
    const decoded = try Scene.decodeObjects(a, encoded);
    defer a.free(decoded);
    try std.testing.expectEqual(@as(usize, 1), decoded.len);
    try std.testing.expectEqual(@as(u32, 42), decoded[0].tag_id);
    try std.testing.expectEqual(@as(u32, 7), decoded[0].default_interact_id);
    try std.testing.expectEqualStrings("npc", decoded[0].name);

    var arena: std.heap.ArenaAllocator = .init(a);
    defer arena.deinit();
    const parsed = try Scene.parseGraphZon(a, arena.allocator(), sample_main_city_zon, .main_city, null);
    try std.testing.expectEqual(@as(u32, 42), parsed.find(1).?.actions[0].create_npc);
    const interacts = try Scene.parseGraphZon(a, arena.allocator(), sample_interacts_zon, .interacts, null);
    try std.testing.expectEqual(@as(u32, 2), interacts.find(10000001).?.actions[0].switch_section.section_id);
}

test "PHLEGON1 rejects bad magic, version, CRC32, truncation, misaligned offsets, and bad ZON graphs" {
    const valid = try Scene.encodeObjects(a, &sample_objects);
    defer a.free(valid);

    try std.testing.expectError(error.InvalidSceneData, Scene.decodeObjects(a, valid[0..35]));

    const copy = try a.dupe(u8, valid);
    defer a.free(copy);

    // Bad magic
    copy[0] ^= 0xff;
    try std.testing.expectError(error.InvalidSceneData, Scene.decodeObjects(a, copy));

    // Bad version
    @memcpy(copy, valid);
    copy[8] = 99;
    try std.testing.expectError(error.InvalidSceneData, Scene.decodeObjects(a, copy));

    // Bad CRC32
    @memcpy(copy, valid);
    copy[copy.len - 1] ^= 0x01;
    try std.testing.expectError(error.InvalidSceneData, Scene.decodeObjects(a, copy));

    // Corrupt string offset with recomputed CRC32
    @memcpy(copy, valid);
    std.mem.writeInt(u32, copy[44..48], 99, .little);
    std.mem.writeInt(u32, copy[12..16], std.hash.Crc32.hash(copy[16..]), .little);
    try std.testing.expectError(error.InvalidSceneData, Scene.decodeObjects(a, copy));

    // Missing NUL terminator with recomputed CRC32
    @memcpy(copy, valid);
    copy[copy.len - 1] = 'x';
    std.mem.writeInt(u32, copy[12..16], std.hash.Crc32.hash(copy[16..]), .little);
    try std.testing.expectError(error.InvalidSceneData, Scene.decodeObjects(a, copy));

    // Misaligned column offset with recomputed CRC32
    @memcpy(copy, valid);
    std.mem.writeInt(u32, copy[20..24], 37, .little);
    std.mem.writeInt(u32, copy[12..16], std.hash.Crc32.hash(copy[16..]), .little);
    try std.testing.expectError(error.InvalidSceneData, Scene.decodeObjects(a, copy));

    // ZON graph invariants: switch_section/open_ui forbidden in main_city, zero id forbidden, duplicate id rejected
    var arena: std.heap.ArenaAllocator = .init(a);
    defer arena.deinit();
    try std.testing.expectError(error.InvalidSceneData, Scene.parseGraphZon(a, arena.allocator(), sample_interacts_zon, .main_city, null));
    try std.testing.expectError(error.InvalidSceneData, Scene.parseGraphZon(a, arena.allocator(), ".{ .{ .id = 0, .actions = .{} } }", .main_city, null));
    try std.testing.expectError(error.DuplicateSceneId, Scene.parseGraphZon(a, arena.allocator(), ".{ .{ .id = 1, .actions = .{} }, .{ .id = 1, .actions = .{} } }", .main_city, null));
    try std.testing.expectError(error.ParseZon, Scene.parseGraphZon(a, arena.allocator(), ".{ bad", .main_city, null));
}

test "scene and ZON parse allocation failures release their owned allocations" {
    try std.testing.checkAllAllocationFailures(a, parseWithFailures, .{});
}
fn parseWithFailures(allocator: std.mem.Allocator) !void {
    const encoded = try Scene.encodeObjects(allocator, &sample_objects);
    defer allocator.free(encoded);
    const decoded = try Scene.decodeObjects(allocator, encoded);
    defer allocator.free(decoded);
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const parsed = try Scene.parseGraphZon(allocator, arena.allocator(), sample_main_city_zon, .main_city, null);
    try std.testing.expectEqual(@as(usize, 1), parsed.events.len);
    const entries = try Assets.parseTable(Assets.Id, allocator, arena.allocator(), ".{.{.id=1},.{.id=2}}");
    try std.testing.expectEqual(2, entries.len);
}

test "loadForSaveValidation loads lightweight tables and floors without ConfigGroup or scenes" {
    var directory = try std.Io.Dir.cwd().openDir(std.testing.io, "assets/phlegon", .{});
    defer directory.close(std.testing.io);
    var assets = try Assets.loadForSaveValidation(a, std.testing.io, directory);
    defer assets.deinit();
    try std.testing.expectEqual(@as(usize, 137), assets.avatars.len);
    try std.testing.expectEqual(@as(usize, 256), assets.world.floors.len);
    try std.testing.expectEqual(@as(usize, 0), assets.world.groupCount());
    try std.testing.expectEqual(@as(usize, 0), assets.objects.len);
    try std.testing.expect(assets.findAvatar(2021) != null);
    try std.testing.expect(assets.findEquipment(31041) != null);
    try std.testing.expect(assets.findBuddy(54001) != null);
}

test "templates.bin v3 round-trips all 43 tables identically without reading ZON files" {
    const io = std.testing.io;
    var src_dir = try std.Io.Dir.cwd().openDir(io, "assets/phlegon", .{});
    defer src_dir.close(io);

    var zon_assets = try Assets.load(a, io, src_dir);
    defer zon_assets.deinit();

    const encoded = try Assets.TemplateBin.encode(a, &zon_assets);
    defer a.free(encoded);
    try std.testing.expect(encoded.len > @sizeOf(Assets.TemplateBin.Header));

    // Create an isolated directory with templates.bin + Phlegon scene/graphs + world/*.bin and NO filecfg/*.zon.
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = Assets.TemplateBin.filename, .data = encoded });
    for ([_][]const u8{
        Scene.objects_filename,
        Scene.main_city_filename,
        Scene.interacts_filename,
        "world/ConfigFloor.bin",
        "world/ConfigGroup.bin",
    }) |rel| {
        if (std.fs.path.dirname(rel)) |sub| try tmp.dir.createDirPath(io, sub);
        const data = try src_dir.readFileAlloc(io, rel, a, .limited(64 * 1024 * 1024));
        defer a.free(data);
        try tmp.dir.writeFile(io, .{ .sub_path = rel, .data = data });
    }

    var bin_assets = try Assets.load(a, io, tmp.dir);
    defer bin_assets.deinit();

    try std.testing.expectEqualStrings(zon_assets.metadata.client_version, bin_assets.metadata.client_version);
    try std.testing.expectEqualStrings(zon_assets.metadata.data_revision, bin_assets.metadata.data_revision);
    try std.testing.expectEqualDeep(zon_assets.avatars, bin_assets.avatars);
    try std.testing.expectEqualSlices(Assets.Id, zon_assets.buddies, bin_assets.buddies);
    try std.testing.expectEqualDeep(zon_assets.weapons, bin_assets.weapons);
    try std.testing.expectEqualSlices(Assets.Equipment, zon_assets.equipment, bin_assets.equipment);
    try std.testing.expectEqualSlices(Assets.Awakening, zon_assets.awakenings, bin_assets.awakenings);
    try std.testing.expectEqualSlices(Assets.Skin, zon_assets.skins, bin_assets.skins);
    try std.testing.expectEqualDeep(zon_assets.sections, bin_assets.sections);
    try std.testing.expectEqualSlices(Assets.Level, zon_assets.levels, bin_assets.levels);
    try std.testing.expectEqualSlices(Assets.Id, zon_assets.post_girls, bin_assets.post_girls);
    try std.testing.expectEqualSlices(Assets.Form, zon_assets.forms, bin_assets.forms);
    try std.testing.expectEqualSlices(Assets.BattleAvatar, zon_assets.battle_avatars, bin_assets.battle_avatars);
    try std.testing.expectEqualSlices(Assets.Advance, zon_assets.advances, bin_assets.advances);
    try std.testing.expectEqualDeep(zon_assets.passives, bin_assets.passives);
    try std.testing.expectEqualSlices(Assets.WeaponLevel, zon_assets.weapon_levels, bin_assets.weapon_levels);
    try std.testing.expectEqualSlices(Assets.WeaponStar, zon_assets.weapon_stars, bin_assets.weapon_stars);
    try std.testing.expectEqualSlices(Assets.DiscLevel, zon_assets.disc_levels, bin_assets.disc_levels);
    try std.testing.expectEqualDeep(zon_assets.suits, bin_assets.suits);
    try std.testing.expectEqualDeep(zon_assets.zone_layers, bin_assets.zone_layers);
    try std.testing.expectEqualSlices(Assets.Rotation, zon_assets.rotations, bin_assets.rotations);
    try std.testing.expectEqualSlices(Assets.Rotation, zon_assets.shiyu_rotations, bin_assets.shiyu_rotations);
    try std.testing.expectEqualSlices(Assets.ZoneQuest, zon_assets.zone_quests, bin_assets.zone_quests);
    try std.testing.expectEqual(zon_assets.free_training, bin_assets.free_training);
    try std.testing.expectEqualSlices(Assets.Training, zon_assets.trainings, bin_assets.trainings);
    try std.testing.expectEqualSlices(Assets.Training, zon_assets.activity_battles, bin_assets.activity_battles);
    try std.testing.expectEqualSlices(Assets.Training, zon_assets.double_elite_quests, bin_assets.double_elite_quests);
    try std.testing.expectEqualSlices(Assets.Training, zon_assets.boss_battle_quests, bin_assets.boss_battle_quests);
    try std.testing.expectEqualSlices(Assets.BossBattleDifficulty, zon_assets.boss_battle_difficulties, bin_assets.boss_battle_difficulties);
    try std.testing.expectEqualSlices(Assets.Teleport, zon_assets.teleports, bin_assets.teleports);
    try std.testing.expectEqualSlices(Assets.Id, zon_assets.unlocks, bin_assets.unlocks);
    try std.testing.expectEqualSlices(Assets.Id, zon_assets.camera_stickers, bin_assets.camera_stickers);
    try std.testing.expectEqualSlices(Assets.Id, zon_assets.photo_frames, bin_assets.photo_frames);
    try std.testing.expectEqualSlices(Assets.Id, zon_assets.photo_gestures, bin_assets.photo_gestures);
    try std.testing.expectEqualSlices(Assets.Id, zon_assets.photo_filters, bin_assets.photo_filters);
    try std.testing.expectEqualSlices(Assets.Area, zon_assets.areas, bin_assets.areas);
    try std.testing.expectEqualSlices(Assets.AreaGroup, zon_assets.area_groups, bin_assets.area_groups);
    try std.testing.expectEqualSlices(Assets.BigScenePortal, zon_assets.big_scene_portals, bin_assets.big_scene_portals);
    try std.testing.expectEqualSlices(Assets.BattleEvent, zon_assets.battle_events, bin_assets.battle_events);
    try std.testing.expectEqualSlices(Assets.PlayType, zon_assets.play_types, bin_assets.play_types);
    try std.testing.expectEqualSlices(Assets.PlayType, zon_assets.play_types_by_local, bin_assets.play_types_by_local);
    try std.testing.expectEqualDeep(zon_assets.layer_infos, bin_assets.layer_infos);
    try std.testing.expectEqualSlices(Assets.DefaultNpc, zon_assets.default_npcs, bin_assets.default_npcs);
    try std.testing.expectEqualDeep(zon_assets.hadal_room_buffs, bin_assets.hadal_room_buffs);
    try std.testing.expectEqualDeep(zon_assets.hadal_buffs, bin_assets.hadal_buffs);
    try std.testing.expectEqualSlices(Assets.EquipmentPropertyPool, zon_assets.equipment_property_pools, bin_assets.equipment_property_pools);
    try std.testing.expectEqualSlices(Assets.EquipmentSlotRule, zon_assets.equipment_slot_rules, bin_assets.equipment_slot_rules);
    try std.testing.expectEqualDeep(zon_assets.avatar_skill_names, bin_assets.avatar_skill_names);
    try std.testing.expectEqualDeep(zon_assets.text_map, bin_assets.text_map);
    try std.testing.expectEqual(@as(usize, 267), bin_assets.hadal_room_buffs.len);
    try std.testing.expectEqual(@as(usize, 109), bin_assets.hadal_buffs.len);
    try std.testing.expectEqual(@as(usize, 105), bin_assets.equipment_property_pools.len);
    try std.testing.expectEqual(@as(usize, 18), bin_assets.equipment_slot_rules.len);
    try std.testing.expectEqual(@as(usize, 1808), bin_assets.avatar_skill_names.len);
    try std.testing.expectEqual(@as(usize, 1294), bin_assets.text_map.len);

    // Lightweight save-validation path skips the 6 catalog/localization tables.
    var save_assets = try Assets.loadForSaveValidation(a, io, tmp.dir);
    defer save_assets.deinit();
    try std.testing.expectEqualStrings(zon_assets.metadata.client_version, save_assets.metadata.client_version);
    try std.testing.expectEqualStrings(zon_assets.metadata.data_revision, save_assets.metadata.data_revision);
    try std.testing.expectEqualDeep(zon_assets.avatars, save_assets.avatars);
    try std.testing.expectEqualDeep(zon_assets.sections, save_assets.sections);
    try std.testing.expectEqual(@as(usize, 0), save_assets.battle_avatars.len);
    try std.testing.expectEqual(@as(usize, 0), save_assets.hadal_room_buffs.len);
    try std.testing.expectEqual(@as(usize, 0), save_assets.hadal_buffs.len);
    try std.testing.expectEqual(@as(usize, 0), save_assets.equipment_property_pools.len);
    try std.testing.expectEqual(@as(usize, 0), save_assets.equipment_slot_rules.len);
    try std.testing.expectEqual(@as(usize, 0), save_assets.avatar_skill_names.len);
    try std.testing.expectEqual(@as(usize, 0), save_assets.text_map.len);

    // GUI catalog loads identically from templates.bin-only dir and ZON dir.
    var bin_cat = try Assets.TemplateBin.loadGuiCatalog(a, io, tmp.dir);
    defer bin_cat.deinit();
    var zon_cat = try Assets.TemplateBin.loadGuiCatalog(a, io, src_dir);
    defer zon_cat.deinit();
    try std.testing.expectEqualDeep(zon_cat.avatars, bin_cat.avatars);
    try std.testing.expectEqualDeep(zon_cat.weapons, bin_cat.weapons);
    try std.testing.expectEqualDeep(zon_cat.discs, bin_cat.discs);
    try std.testing.expectEqualDeep(zon_cat.buddies, bin_cat.buddies);
    try std.testing.expectEqualDeep(zon_cat.weapon_specs, bin_cat.weapon_specs);
    try std.testing.expectEqualSlices(Assets.WeaponLevel, zon_cat.weapon_levels, bin_cat.weapon_levels);
    try std.testing.expectEqualSlices(Assets.WeaponStar, zon_cat.weapon_stars, bin_cat.weapon_stars);
    try std.testing.expectEqualSlices(Assets.DiscLevel, zon_cat.disc_levels, bin_cat.disc_levels);
    try std.testing.expectEqualDeep(zon_cat.suits, bin_cat.suits);
    try std.testing.expectEqual(@as(usize, 109), bin_cat.weapons.len);
    try std.testing.expectEqual(@as(usize, 32), bin_cat.discs.len);
    try std.testing.expectEqual(@as(usize, 45), bin_cat.buddies.len);
    try std.testing.expect(bin_cat.findWeapon(14001) != null);
    try std.testing.expect(bin_cat.findWeaponLevel(4, 60) != null);
    try std.testing.expect(bin_cat.findWeaponStar(4, 5) != null);
    try std.testing.expectEqual(@as(i32, 30000), bin_cat.findDiscLevel(4, 15).?.property_rate);
    try std.testing.expect(bin_cat.findSuit(31000) != null);

    // Verify NUL sentinel on stringAtZ-backed TextMap slices.
    for (bin_cat.text_map) |entry| {
        try std.testing.expectEqual(@as(u8, 0), entry.chs.ptr[entry.chs.len]);
        try std.testing.expectEqual(@as(u8, 0), entry.en.ptr[entry.en.len]);
    }
    try std.testing.expectEqual(@as(usize, 0), std.mem.span(bin_cat.resolveText("Item_Weapon_A_Common_01_Name", .en).?.ptr).len - "Street Superstar".len);
    try std.testing.expectEqualStrings("Street Superstar", bin_cat.resolveText("Item_Weapon_A_Common_01_Name", .en).?);
    // 14169 is missing EN -> falls back cleanly to CHS.
    try std.testing.expect(bin_cat.resolveText("Item_Weapon_S_1691_Name", .en) != null);
    try std.testing.expectEqualStrings(
        bin_cat.resolveText("Item_Weapon_S_1691_Name", .zh_cn).?,
        bin_cat.resolveText("Item_Weapon_S_1691_Name", .en).?,
    );

    // Deadly Assault 202/202 room buff coverage + Boss name hits (32/32 CHS; missing beta EN falls back to CHS).
    var da_total: usize = 0;
    var boss_total: usize = 0;
    var boss_hit_chs: usize = 0;
    var seen_boss = std.StringHashMap(void).init(a);
    defer seen_boss.deinit();
    for (bin_assets.zone_layers) |layer| {
        if (layer.group_id != 1001 and layer.group_id != 1002) continue;
        da_total += 1;
        const info = bin_assets.findLayerInfo(layer.layer_id).?;
        try std.testing.expect(info.layer_room_ids.len != 0);
        for (info.layer_room_ids) |rid| {
            const rb = bin_assets.findHadalRoomBuff(rid).?;
            try std.testing.expect(rb.buff_ids.len != 0);
            try std.testing.expect(bin_assets.isValidHadalRoomBuff(rid, rb.buff_ids[0]));
        }
        if (layer.name.len != 0) {
            const gop = try seen_boss.getOrPut(layer.name);
            if (!gop.found_existing) {
                boss_total += 1;
                if (Assets.findTextIn(bin_assets.text_map, layer.name)) |tm| {
                    if (tm.chs.len != 0) boss_hit_chs += 1;
                }
            }
        }
    }
    try std.testing.expectEqual(@as(usize, 202), da_total);
    try std.testing.expectEqual(@as(usize, 32), boss_total);
    try std.testing.expectEqual(@as(usize, 32), boss_hit_chs);
    try std.testing.expectEqualStrings("「真理号」", bin_assets.resolveText("OfficialName_Monster_VeritasPress", .zh_cn).?);
    try std.testing.expectEqualStrings("「真理号」", bin_assets.resolveText("OfficialName_Monster_VeritasPress", .en).?);
    try std.testing.expectEqualStrings("「真理号」", bin_cat.resolveText("OfficialName_Monster_VeritasPress", .en).?);
    try std.testing.expectEqualStrings("异构·以太异体·特里薇亚", bin_assets.resolveText("OfficialName_Monster_HollowHeretics", .zh_cn).?);
    try std.testing.expectEqualStrings("异构·以太异体·特里薇亚", bin_assets.resolveText("OfficialName_Monster_HollowHeretics", .en).?);
    try std.testing.expectEqualStrings("异构·以太异体·特里薇亚", bin_cat.resolveText("OfficialName_Monster_HollowHeretics", .en).?);
    try std.testing.expect(bin_assets.isValidHadalRoomBuff(89001011, 1009917));
    try std.testing.expect(!bin_assets.isValidHadalRoomBuff(89001011, 9999999));

    // Disc slot rule upgrade caps 3/4/5 & wind DMG 32303.
    try std.testing.expectEqual(@as(u32, 3), bin_assets.findEquipmentSlotRule(2, 1).?.maxSubUpgrades());
    try std.testing.expectEqual(@as(u32, 4), bin_assets.findEquipmentSlotRule(3, 1).?.maxSubUpgrades());
    try std.testing.expectEqual(@as(u32, 5), bin_assets.findEquipmentSlotRule(4, 1).?.maxSubUpgrades());
    try std.testing.expect(bin_assets.findEquipmentProperty(405, 32303) != null);

    // Avatar skills: 1,480 mapped active skill IDs across all 74 agents, with unmapped internal IDs returning null safely.
    var skill_named: usize = 0;
    for (bin_assets.avatar_skill_names) |sk| {
        if (sk.title_key.len != 0) skill_named += 1;
    }
    try std.testing.expectEqual(@as(usize, 1480), skill_named);
    try std.testing.expectEqualStrings("普通攻击：执旌·聚锋", bin_assets.resolveSkillLabel(1601015, .zh_cn).?);
    try std.testing.expectEqualStrings("Basic Attack: Flagbearer - Gathering Blades", bin_assets.resolveSkillLabel(1601015, .en).?);
    try std.testing.expectEqualStrings("强化特殊技：焚夜·长暗终焉", bin_assets.resolveSkillLabel(1601107, .zh_cn).?);
    try std.testing.expectEqualStrings("终结技：「此愿，重塑万象」", bin_assets.resolveSkillLabel(1601011, .zh_cn).?);
    try std.testing.expectEqualStrings("终结技：「此行，共赴前路」", bin_assets.resolveSkillLabel(1601111, .zh_cn).?);
    try std.testing.expectEqualStrings("特殊技：打靶练习", bin_assets.resolveSkillLabel(1571013, .zh_cn).?);
    try std.testing.expectEqualStrings("强化特殊技：震律齐鸣", bin_assets.resolveSkillLabel(1661006, .zh_cn).?);
    try std.testing.expect(bin_assets.resolveSkillLabel(1651001, .zh_cn) != null);
    try std.testing.expect(bin_assets.resolveSkillLabel(1651019, .zh_cn) != null);
    try std.testing.expectEqualStrings("普通攻击：唇枪舌剑", bin_assets.resolveSkillLabel(1691001, .zh_cn).?);
    try std.testing.expect(bin_assets.findAvatarSkillName(1601206) != null);
    try std.testing.expect(bin_assets.resolveSkillLabel(1601206, .zh_cn) == null);

    // BigScene-Hadal layer metadata (69055101 -> big_scene 105002, floor 173703, spawn (4, 1232, -856)).
    const veritas_layer = bin_assets.findLayerInfo(69055101).?;
    try std.testing.expectEqual(@as(u32, 105002), veritas_layer.big_scene_id);
    try std.testing.expectEqual(@as(u32, 173703), veritas_layer.floor_id);
    try std.testing.expectEqual([3]i32{ 4, 1232, -856 }, veritas_layer.spawn_pos);
}

test "templates.bin rejects corrupt magic, version, CRC32, truncation, misaligned offset and bad bool" {
    const io = std.testing.io;
    var src_dir = try std.Io.Dir.cwd().openDir(io, "assets/phlegon", .{});
    defer src_dir.close(io);
    var zon_assets = try Assets.load(a, io, src_dir);
    defer zon_assets.deinit();
    const valid = try Assets.TemplateBin.encode(a, &zon_assets);
    defer a.free(valid);

    const buf = try a.alignedAlloc(u8, .@"4", valid.len);
    defer a.free(buf);

    var out: Assets = .{ .arena = .init(a) };
    defer out.deinit();

    // Truncated header
    try std.testing.expectError(error.InvalidTemplateBinary, Assets.TemplateBin.decodeAllTables(out.arena.allocator(), buf[0..16], &out));

    // Bad magic
    @memcpy(buf, valid);
    buf[0] ^= 0xff;
    try std.testing.expectError(error.InvalidTemplateBinary, Assets.TemplateBin.decodeAllTables(out.arena.allocator(), buf, &out));

    // Bad version (including legacy v1/v2/v3)
    @memcpy(buf, valid);
    buf[8] = 1;
    try std.testing.expectError(error.InvalidTemplateBinary, Assets.TemplateBin.decodeAllTables(out.arena.allocator(), buf, &out));
    buf[8] = 2;
    try std.testing.expectError(error.InvalidTemplateBinary, Assets.TemplateBin.decodeAllTables(out.arena.allocator(), buf, &out));
    buf[8] = 3;
    try std.testing.expectError(error.InvalidTemplateBinary, Assets.TemplateBin.decodeAllTables(out.arena.allocator(), buf, &out));
    buf[8] = 99;
    try std.testing.expectError(error.InvalidTemplateBinary, Assets.TemplateBin.decodeAllTables(out.arena.allocator(), buf, &out));

    // stringAtZ rejects missing NUL sentinel and out-of-bounds slices.
    try std.testing.expectError(error.InvalidTemplateBinary, Assets.TemplateBin.stringAtZ("abc", 0, 3));
    try std.testing.expectError(error.InvalidTemplateBinary, Assets.TemplateBin.stringAtZ("ab\x00", 0, 3));
    try std.testing.expectEqualStrings("ab", try Assets.TemplateBin.stringAtZ("ab\x00", 0, 2));

    // Invalid metadata rejected on encode and on corrupted header strings
    var bad_meta_assets = zon_assets;
    bad_meta_assets.metadata = .{ .client_version = "CNBetaWin3.5.3", .data_revision = "abc" };
    try std.testing.expectError(error.InvalidAssetMetadata, Assets.TemplateBin.encode(a, &bad_meta_assets));

    @memcpy(buf, valid);
    const meta_hdr: *Assets.TemplateBin.Header = @ptrCast(buf.ptr);
    meta_hdr.data_revision_len = 0;
    meta_hdr.crc32 = std.hash.Crc32.hash(buf[20..]);
    try std.testing.expectError(error.InvalidTemplateBinary, Assets.TemplateBin.decodeAllTables(out.arena.allocator(), buf, &out));

    // Bad CRC32 (flip a payload byte without updating CRC)
    @memcpy(buf, valid);
    buf[buf.len - 1] ^= 0x01;
    try std.testing.expectError(error.InvalidTemplateBinary, Assets.TemplateBin.decodeAllTables(out.arena.allocator(), buf, &out));

    // Misaligned section offset with recomputed CRC32
    @memcpy(buf, valid);
    const hdr: *Assets.TemplateBin.Header = @ptrCast(buf.ptr);
    hdr.tables[@backingInt(Assets.TemplateBin.TableId.buddies)].off += 1;
    hdr.crc32 = std.hash.Crc32.hash(buf[20..]);
    try std.testing.expectError(error.InvalidTemplateBinary, Assets.TemplateBin.decodeAllTables(out.arena.allocator(), buf, &out));

    // Corrupt templates.bin on disk must fail explicitly (never silently fall back to ZON)
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = Assets.TemplateBin.filename, .data = "BADMAGIC" });
    var diag: Assets.LoadDiagnostics = .{};
    try std.testing.expectError(error.InvalidTemplateBinary, Assets.loadWithDiagnostics(a, io, tmp.dir, &diag));
    var summary_buf: [256]u8 = undefined;
    try std.testing.expect(std.mem.find(u8, diag.formatSummary(&summary_buf), Assets.TemplateBin.filename) != null);

    // Invalid metadata.zon fails explicitly with filename diagnostic.
    var bad_meta_dir = std.testing.tmpDir(.{});
    defer bad_meta_dir.cleanup();
    try bad_meta_dir.dir.writeFile(io, .{
        .sub_path = Assets.metadata_filename,
        .data = ".{ .client_version = \"CNBetaWin3.5.3\", .data_revision = \"not-digits\" }\n",
    });
    diag.reset();
    try std.testing.expectError(error.InvalidAssetMetadata, Assets.loadForSaveValidationWithDiagnostics(a, io, bad_meta_dir.dir, &diag));
    try std.testing.expect(std.mem.find(u8, diag.formatSummary(&summary_buf), Assets.metadata_filename) != null);
}

test "unsorted template tables and invalid default_npcs are rejected" {
    var directory = try std.Io.Dir.cwd().openDir(std.testing.io, "assets/phlegon", .{});
    defer directory.close(std.testing.io);
    var assets = try Assets.load(a, std.testing.io, directory);
    defer assets.deinit();

    // Unsorted single-key table (buddies)
    const actual_buddies = assets.buddies;
    assets.buddies = &.{ actual_buddies[1], actual_buddies[0] };
    try std.testing.expectError(error.UnsortedTemplateTable, assets.validate());
    assets.buddies = actual_buddies;

    // Unsorted 2-key table (advances)
    const actual_adv = assets.advances;
    assets.advances = &.{ actual_adv[1], actual_adv[0] };
    try std.testing.expectError(error.UnsortedTemplateTable, assets.validate());
    assets.advances = actual_adv;

    // Unsorted 3-key table (zone_layers)
    const actual_layers = assets.zone_layers;
    assets.zone_layers = &.{ actual_layers[1], actual_layers[0] };
    try std.testing.expectError(error.UnsortedTemplateTable, assets.validate());
    assets.zone_layers = actual_layers;

    // default_npcs: unsorted, duplicate, and unknown section_id
    const actual_npcs = assets.default_npcs;
    try std.testing.expect(actual_npcs.len >= 2);
    assets.default_npcs = &.{ actual_npcs[1], actual_npcs[0] };
    try std.testing.expectError(error.UnsortedTemplateTable, assets.validate());
    assets.default_npcs = &.{ actual_npcs[0], actual_npcs[0] };
    try std.testing.expectError(error.DuplicateTemplateId, assets.validate());
    assets.default_npcs = &.{.{ .section_id = 999999, .tag_id = actual_npcs[0].tag_id, .interact_id = 0 }};
    try std.testing.expectError(error.InvalidReference, assets.validate());
    assets.default_npcs = actual_npcs;
    try assets.validate();

    // Unsorted / dangling catalog tables are rejected.
    const actual_rb = assets.hadal_room_buffs;
    assets.hadal_room_buffs = &.{.{ .room_id = 1, .buff_ids = &.{99999999} }};
    try std.testing.expectError(error.InvalidReference, assets.validate());
    assets.hadal_room_buffs = actual_rb;

    const actual_tm = assets.text_map;
    assets.text_map = &.{ actual_tm[1], actual_tm[0] };
    try std.testing.expectError(error.UnsortedTemplateTable, assets.validate());
    assets.text_map = &.{ actual_tm[0], actual_tm[0] };
    try std.testing.expectError(error.DuplicateTemplateId, assets.validate());
    assets.text_map = &.{.{ .key = "", .chs = "x", .en = "x" }};
    try std.testing.expectError(error.InvalidTemplateString, assets.validate());
    assets.text_map = actual_tm;

    const actual_sr = assets.equipment_slot_rules;
    assets.equipment_slot_rules = &.{.{ .id = 1, .rarity = 4, .slot = 1, .main_pool_id = 401, .sub_pool_id = 4000, .upgrade_step = 0, .max_level = 15 }};
    try std.testing.expectError(error.InvalidTemplate, assets.validate());
    assets.equipment_slot_rules = actual_sr;

    const actual_li = assets.layer_infos;
    assets.layer_infos = &.{.{ .layer_id = 69055101, .layer_room_ids = &.{690551011}, .big_scene_id = 105002, .floor_id = 0 }};
    try std.testing.expectError(error.InvalidTemplate, assets.validate());
    assets.layer_infos = &.{.{ .layer_id = 69055101, .layer_room_ids = &.{690551011}, .big_scene_id = 105002, .floor_id = 999999 }};
    try std.testing.expectError(error.InvalidReference, assets.validate());
    assets.layer_infos = actual_li;

    try assets.validate();
}

test "templates.bin rejects empty, truncated, out-of-bounds pool slices, bad area_group bool, and embedded NUL" {
    const io = std.testing.io;
    var src_dir = try std.Io.Dir.cwd().openDir(io, "assets/phlegon", .{});
    defer src_dir.close(io);
    var zon_assets = try Assets.load(a, io, src_dir);
    defer zon_assets.deinit();
    const valid = try Assets.TemplateBin.encode(a, &zon_assets);
    defer a.free(valid);

    const buf = try a.alignedAlloc(u8, .@"4", valid.len);
    defer a.free(buf);

    var out: Assets = .{ .arena = .init(a) };
    defer out.deinit();

    // Empty (0 B) and half-truncated buffers are rejected.
    try std.testing.expectError(error.InvalidTemplateBinary, Assets.TemplateBin.decodeAllTables(out.arena.allocator(), buf[0..0], &out));
    @memcpy(buf, valid);
    try std.testing.expectError(error.InvalidTemplateBinary, Assets.TemplateBin.decodeAllTables(out.arena.allocator(), buf[0 .. valid.len - 4], &out));

    // Empty templates.bin on disk fails with filename diagnostic.
    {
        var tmp = std.testing.tmpDir(.{});
        defer tmp.cleanup();
        try tmp.dir.writeFile(io, .{ .sub_path = Assets.TemplateBin.filename, .data = "" });
        var diag: Assets.LoadDiagnostics = .{};
        try std.testing.expectError(error.InvalidTemplateBinary, Assets.loadWithDiagnostics(a, io, tmp.dir, &diag));
        var summary_buf: [256]u8 = undefined;
        try std.testing.expect(std.mem.find(u8, diag.formatSummary(&summary_buf), Assets.TemplateBin.filename) != null);
    }

    // stringAtZ rejects embedded NUL inside slice even when trailing sentinel is NUL.
    try std.testing.expectError(error.InvalidTemplateBinary, Assets.TemplateBin.stringAtZ("a\x00b\x00", 0, 3));

    // string_pool_off < @sizeOf(Header) with recomputed CRC32.
    @memcpy(buf, valid);
    {
        const hdr: *Assets.TemplateBin.Header = @ptrCast(buf.ptr);
        hdr.string_pool_off = 16;
        hdr.crc32 = std.hash.Crc32.hash(buf[20..]);
        try std.testing.expectError(error.InvalidTemplateBinary, Assets.TemplateBin.decodeAllTables(out.arena.allocator(), buf, &out));
    }

    // Non-NUL final byte in string pool with recomputed CRC32.
    @memcpy(buf, valid);
    {
        const hdr: *Assets.TemplateBin.Header = @ptrCast(buf.ptr);
        buf[hdr.string_pool_off + hdr.string_pool_len - 1] = 'X';
        hdr.crc32 = std.hash.Crc32.hash(buf[20..]);
        try std.testing.expectError(error.InvalidTemplateBinary, Assets.TemplateBin.decodeAllTables(out.arena.allocator(), buf, &out));
    }

    // RawLayerInfo.rooms_start + rooms_len exceeding u32_pool with recomputed CRC32.
    @memcpy(buf, valid);
    {
        const hdr: *Assets.TemplateBin.Header = @ptrCast(buf.ptr);
        const layer_sec = hdr.tables[@backingInt(Assets.TemplateBin.TableId.layer_infos)];
        try std.testing.expect(layer_sec.count > 0);
        // RawLayerInfo layout: layer_id (0), rooms_start (4), rooms_len (8).
        std.mem.writeInt(u32, buf[layer_sec.off + 4 ..][0..4], hdr.u32_pool_count, .little);
        std.mem.writeInt(u32, buf[layer_sec.off + 8 ..][0..4], 1, .little);
        hdr.crc32 = std.hash.Crc32.hash(buf[20..]);
        try std.testing.expectError(error.InvalidTemplateBinary, Assets.TemplateBin.decodeAllTables(out.arena.allocator(), buf, &out));
    }

    // RawAreaGroup.is_map_visible = 2 with recomputed CRC32.
    @memcpy(buf, valid);
    {
        const hdr: *Assets.TemplateBin.Header = @ptrCast(buf.ptr);
        const ag_sec = hdr.tables[@backingInt(Assets.TemplateBin.TableId.area_groups)];
        try std.testing.expect(ag_sec.count > 0);
        // RawAreaGroup layout: area_group_id (0), is_map_visible (4).
        std.mem.writeInt(u32, buf[ag_sec.off + 4 ..][0..4], 2, .little);
        hdr.crc32 = std.hash.Crc32.hash(buf[20..]);
        try std.testing.expectError(error.InvalidTemplateBinary, Assets.TemplateBin.decodeAllTables(out.arena.allocator(), buf, &out));
    }

    // Embedded NUL inside a text_map string with recomputed CRC32.
    @memcpy(buf, valid);
    {
        const hdr: *Assets.TemplateBin.Header = @ptrCast(buf.ptr);
        const tm_sec = hdr.tables[@backingInt(Assets.TemplateBin.TableId.text_map)];
        try std.testing.expect(tm_sec.count > 0);
        // RawTextMapEntry layout: key_off(0), key_len(4), chs_off(8), chs_len(12), en_off(16), en_len(20).
        const key_off = std.mem.readInt(u32, buf[tm_sec.off..][0..4], .little);
        const key_len = std.mem.readInt(u32, buf[tm_sec.off + 4 ..][0..4], .little);
        try std.testing.expect(key_len >= 2);
        buf[hdr.string_pool_off + key_off + 1] = 0;
        hdr.crc32 = std.hash.Crc32.hash(buf[20..]);
        try std.testing.expectError(error.InvalidTemplateBinary, Assets.TemplateBin.decodeAllTables(out.arena.allocator(), buf, &out));
    }
}

fn loadGuiCatalogWithFailures(allocator: std.mem.Allocator, dir: std.Io.Dir) !void {
    var cat = try Assets.TemplateBin.loadGuiCatalog(allocator, std.testing.io, dir);
    defer cat.deinit();
    try std.testing.expect(cat.text_map.len > 0);
    try std.testing.expect(cat.avatars.len > 0);
}

test "loadGuiCatalog rejects corrupt, unsorted, duplicate, or NUL-embedded templates.bin without ZON fallback and leaks nothing on OOM" {
    const io = std.testing.io;
    var src_dir = try std.Io.Dir.cwd().openDir(io, "assets/phlegon", .{});
    defer src_dir.close(io);
    var zon_assets = try Assets.load(a, io, src_dir);
    defer zon_assets.deinit();
    const valid = try Assets.TemplateBin.encode(a, &zon_assets);
    defer a.free(valid);

    // Populate a temp dir with valid metadata.zon + filecfg/*.zon so any silent fallback to ZON would succeed.
    var fallback_dir = std.testing.tmpDir(.{});
    defer fallback_dir.cleanup();
    {
        const meta = try src_dir.readFileAlloc(io, Assets.metadata_filename, a, .limited(64 * 1024));
        defer a.free(meta);
        try fallback_dir.dir.writeFile(io, .{ .sub_path = Assets.metadata_filename, .data = meta });
        try fallback_dir.dir.createDirPath(io, "filecfg");
        var src_cfg = try src_dir.openDir(io, "filecfg", .{ .iterate = true });
        defer src_cfg.close(io);
        var it = src_cfg.iterate();
        while (try it.next(io)) |entry| {
            if (entry.kind != .file) continue;
            const data = try src_cfg.readFileAlloc(io, entry.name, a, .limited(16 * 1024 * 1024));
            defer a.free(data);
            const rel = try a.print("filecfg/{s}", .{entry.name});
            defer a.free(rel);
            try fallback_dir.dir.writeFile(io, .{ .sub_path = rel, .data = data });
        }
    }

    const buf = try a.alignedAlloc(u8, .@"4", valid.len);
    defer a.free(buf);

    // 1. Corrupt header / bad version / bad CRC fail strictly without falling back to ZON.
    try fallback_dir.dir.writeFile(io, .{ .sub_path = Assets.TemplateBin.filename, .data = "CORRUPT" });
    try std.testing.expectError(error.InvalidTemplateBinary, Assets.TemplateBin.loadGuiCatalog(a, io, fallback_dir.dir));

    @memcpy(buf, valid);
    buf[8] = 2;
    try fallback_dir.dir.writeFile(io, .{ .sub_path = Assets.TemplateBin.filename, .data = buf });
    try std.testing.expectError(error.InvalidTemplateBinary, Assets.TemplateBin.loadGuiCatalog(a, io, fallback_dir.dir));

    @memcpy(buf, valid);
    buf[buf.len - 1] ^= 0x55;
    try fallback_dir.dir.writeFile(io, .{ .sub_path = Assets.TemplateBin.filename, .data = buf });
    try std.testing.expectError(error.InvalidTemplateBinary, Assets.TemplateBin.loadGuiCatalog(a, io, fallback_dir.dir));

    // 2. Unsorted text_map (swap first two 24-byte RawTextMapEntry rows, recompute CRC).
    @memcpy(buf, valid);
    {
        const hdr: *Assets.TemplateBin.Header = @ptrCast(buf.ptr);
        const tm_sec = hdr.tables[@backingInt(Assets.TemplateBin.TableId.text_map)];
        try std.testing.expect(tm_sec.count >= 2);
        var tmp_row: [24]u8 = undefined;
        @memcpy(&tmp_row, buf[tm_sec.off..][0..24]);
        @memcpy(buf[tm_sec.off..][0..24], buf[tm_sec.off + 24 ..][0..24]);
        @memcpy(buf[tm_sec.off + 24 ..][0..24], &tmp_row);
        hdr.crc32 = std.hash.Crc32.hash(buf[20..]);
        try fallback_dir.dir.writeFile(io, .{ .sub_path = Assets.TemplateBin.filename, .data = buf });
        try std.testing.expectError(error.InvalidTemplateBinary, Assets.TemplateBin.loadGuiCatalog(a, io, fallback_dir.dir));
    }

    // 3. Duplicate text_map key and empty text_map key.
    @memcpy(buf, valid);
    {
        const hdr: *Assets.TemplateBin.Header = @ptrCast(buf.ptr);
        const tm_sec = hdr.tables[@backingInt(Assets.TemplateBin.TableId.text_map)];
        @memcpy(buf[tm_sec.off + 24 ..][0..24], buf[tm_sec.off..][0..24]);
        hdr.crc32 = std.hash.Crc32.hash(buf[20..]);
        try fallback_dir.dir.writeFile(io, .{ .sub_path = Assets.TemplateBin.filename, .data = buf });
        try std.testing.expectError(error.InvalidTemplateBinary, Assets.TemplateBin.loadGuiCatalog(a, io, fallback_dir.dir));
    }
    @memcpy(buf, valid);
    {
        const hdr: *Assets.TemplateBin.Header = @ptrCast(buf.ptr);
        const tm_sec = hdr.tables[@backingInt(Assets.TemplateBin.TableId.text_map)];
        // Point key_off at the pool's trailing NUL with key_len = 0.
        std.mem.writeInt(u32, buf[tm_sec.off..][0..4], hdr.string_pool_len - 1, .little);
        std.mem.writeInt(u32, buf[tm_sec.off + 4 ..][0..4], 0, .little);
        hdr.crc32 = std.hash.Crc32.hash(buf[20..]);
        try fallback_dir.dir.writeFile(io, .{ .sub_path = Assets.TemplateBin.filename, .data = buf });
        try std.testing.expectError(error.InvalidTemplateBinary, Assets.TemplateBin.loadGuiCatalog(a, io, fallback_dir.dir));
    }

    // 4. Unsorted avatars table (swap first two 24-byte RawAvatar rows, recompute CRC).
    @memcpy(buf, valid);
    {
        const hdr: *Assets.TemplateBin.Header = @ptrCast(buf.ptr);
        const av_sec = hdr.tables[@backingInt(Assets.TemplateBin.TableId.avatars)];
        try std.testing.expect(av_sec.count >= 2);
        var tmp_row: [24]u8 = undefined;
        @memcpy(&tmp_row, buf[av_sec.off..][0..24]);
        @memcpy(buf[av_sec.off..][0..24], buf[av_sec.off + 24 ..][0..24]);
        @memcpy(buf[av_sec.off + 24 ..][0..24], &tmp_row);
        hdr.crc32 = std.hash.Crc32.hash(buf[20..]);
        try fallback_dir.dir.writeFile(io, .{ .sub_path = Assets.TemplateBin.filename, .data = buf });
        try std.testing.expectError(error.InvalidTemplateBinary, Assets.TemplateBin.loadGuiCatalog(a, io, fallback_dir.dir));
    }

    // 5. Embedded NUL in text_map value rejected by loadGuiCatalog binary path.
    @memcpy(buf, valid);
    {
        const hdr: *Assets.TemplateBin.Header = @ptrCast(buf.ptr);
        const tm_sec = hdr.tables[@backingInt(Assets.TemplateBin.TableId.text_map)];
        const chs_off = std.mem.readInt(u32, buf[tm_sec.off + 8 ..][0..4], .little);
        const chs_len = std.mem.readInt(u32, buf[tm_sec.off + 12 ..][0..4], .little);
        try std.testing.expect(chs_len >= 2);
        buf[hdr.string_pool_off + chs_off] = 0;
        hdr.crc32 = std.hash.Crc32.hash(buf[20..]);
        try fallback_dir.dir.writeFile(io, .{ .sub_path = Assets.TemplateBin.filename, .data = buf });
        try std.testing.expectError(error.InvalidTemplateBinary, Assets.TemplateBin.loadGuiCatalog(a, io, fallback_dir.dir));
    }

    // 6. Allocation failure coverage on valid binary-only directory leaks zero memory.
    var bin_only = std.testing.tmpDir(.{});
    defer bin_only.cleanup();
    try bin_only.dir.writeFile(io, .{ .sub_path = Assets.TemplateBin.filename, .data = valid });
    try std.testing.checkAllAllocationFailures(a, loadGuiCatalogWithFailures, .{bin_only.dir});
}

fn templateBinRoundtripOomCase(allocator: std.mem.Allocator, compact: *const Assets) !void {
    const raw = try Assets.TemplateBin.encode(allocator, compact);
    defer allocator.free(raw);

    const aligned = try allocator.alignedAlloc(u8, .@"4", raw.len);
    defer allocator.free(aligned);
    @memcpy(aligned, raw);

    var save_out: Assets = .{ .arena = .init(allocator) };
    defer save_out.deinit();
    try Assets.TemplateBin.decodeSaveTables(save_out.arena.allocator(), aligned, &save_out);
    try std.testing.expectEqual(compact.avatars.len, save_out.avatars.len);

    var full_out: Assets = .{ .arena = .init(allocator) };
    defer full_out.deinit();
    try Assets.TemplateBin.decodeAllTables(full_out.arena.allocator(), aligned, &full_out);
    try std.testing.expectEqual(compact.text_map.len, full_out.text_map.len);
}

test "templates.bin v3 and loadGuiCatalog reject truncated buffers, OOB/overflow table/pool offsets, missing NUL, and OOM" {
    const io = std.testing.io;
    var src_dir = try std.Io.Dir.cwd().openDir(io, "assets/phlegon", .{});
    defer src_dir.close(io);
    var zon_assets = try Assets.load(a, io, src_dir);
    defer zon_assets.deinit();

    // Build a compact valid Assets subset (borrowing from zon_assets) so mutation & OOM sweeps stay fast.
    var compact: Assets = .{ .arena = .init(a) };
    defer compact.deinit();
    compact.metadata = zon_assets.metadata;
    compact.avatars = zon_assets.avatars[0..@min(4, zon_assets.avatars.len)];
    compact.buddies = zon_assets.buddies[0..@min(4, zon_assets.buddies.len)];
    compact.weapons = zon_assets.weapons[0..@min(4, zon_assets.weapons.len)];
    compact.equipment = zon_assets.equipment[0..@min(4, zon_assets.equipment.len)];
    compact.awakenings = zon_assets.awakenings[0..@min(2, zon_assets.awakenings.len)];
    compact.skins = zon_assets.skins[0..@min(2, zon_assets.skins.len)];
    compact.sections = zon_assets.sections[0..@min(2, zon_assets.sections.len)];
    compact.levels = zon_assets.levels[0..@min(2, zon_assets.levels.len)];
    compact.post_girls = zon_assets.post_girls[0..@min(2, zon_assets.post_girls.len)];
    compact.forms = zon_assets.forms[0..@min(2, zon_assets.forms.len)];
    compact.battle_avatars = zon_assets.battle_avatars[0..@min(2, zon_assets.battle_avatars.len)];
    compact.advances = zon_assets.advances[0..@min(2, zon_assets.advances.len)];
    compact.passives = zon_assets.passives[0..@min(2, zon_assets.passives.len)];
    compact.weapon_levels = zon_assets.weapon_levels[0..@min(2, zon_assets.weapon_levels.len)];
    compact.weapon_stars = zon_assets.weapon_stars[0..@min(2, zon_assets.weapon_stars.len)];
    compact.disc_levels = zon_assets.disc_levels[0..@min(2, zon_assets.disc_levels.len)];
    compact.suits = zon_assets.suits[0..@min(2, zon_assets.suits.len)];
    compact.zone_layers = zon_assets.zone_layers[0..@min(4, zon_assets.zone_layers.len)];
    compact.zone_quests = zon_assets.zone_quests[0..@min(2, zon_assets.zone_quests.len)];
    compact.trainings = zon_assets.trainings[0..@min(2, zon_assets.trainings.len)];
    compact.activity_battles = zon_assets.activity_battles[0..@min(2, zon_assets.activity_battles.len)];
    compact.double_elite_quests = zon_assets.double_elite_quests[0..@min(2, zon_assets.double_elite_quests.len)];
    compact.boss_battle_quests = zon_assets.boss_battle_quests[0..@min(2, zon_assets.boss_battle_quests.len)];
    compact.boss_battle_difficulties = zon_assets.boss_battle_difficulties[0..@min(2, zon_assets.boss_battle_difficulties.len)];
    compact.teleports = zon_assets.teleports[0..@min(2, zon_assets.teleports.len)];
    compact.unlocks = zon_assets.unlocks[0..@min(2, zon_assets.unlocks.len)];
    compact.camera_stickers = zon_assets.camera_stickers[0..@min(2, zon_assets.camera_stickers.len)];
    compact.photo_frames = zon_assets.photo_frames[0..@min(2, zon_assets.photo_frames.len)];
    compact.photo_gestures = zon_assets.photo_gestures[0..@min(2, zon_assets.photo_gestures.len)];
    compact.photo_filters = zon_assets.photo_filters[0..@min(2, zon_assets.photo_filters.len)];
    compact.areas = zon_assets.areas[0..@min(2, zon_assets.areas.len)];
    compact.area_groups = zon_assets.area_groups[0..@min(2, zon_assets.area_groups.len)];
    compact.big_scene_portals = zon_assets.big_scene_portals[0..@min(2, zon_assets.big_scene_portals.len)];
    compact.battle_events = zon_assets.battle_events[0..@min(2, zon_assets.battle_events.len)];
    compact.play_types = zon_assets.play_types[0..@min(2, zon_assets.play_types.len)];
    compact.layer_infos = zon_assets.layer_infos[0..@min(2, zon_assets.layer_infos.len)];
    compact.default_npcs = zon_assets.default_npcs[0..@min(2, zon_assets.default_npcs.len)];
    compact.hadal_room_buffs = zon_assets.hadal_room_buffs[0..@min(2, zon_assets.hadal_room_buffs.len)];
    compact.hadal_buffs = zon_assets.hadal_buffs[0..@min(2, zon_assets.hadal_buffs.len)];
    compact.equipment_property_pools = zon_assets.equipment_property_pools[0..@min(2, zon_assets.equipment_property_pools.len)];
    compact.equipment_slot_rules = zon_assets.equipment_slot_rules[0..@min(2, zon_assets.equipment_slot_rules.len)];
    compact.avatar_skill_names = zon_assets.avatar_skill_names[0..@min(2, zon_assets.avatar_skill_names.len)];
    compact.text_map = zon_assets.text_map[0..@min(4, zon_assets.text_map.len)];

    // 1. Deterministic FailingAllocator across encode, decodeSaveTables, and decodeAllTables.
    try std.testing.checkAllAllocationFailures(a, templateBinRoundtripOomCase, .{&compact});

    const valid = try Assets.TemplateBin.encode(a, &compact);
    defer a.free(valid);
    const buf = try a.alignedAlloc(u8, .@"4", valid.len);
    defer a.free(buf);

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const expectAllInvalid = struct {
        fn check(alloc: std.mem.Allocator, io_ctx: std.Io, dir: std.Io.Dir, bytes: []align(4) const u8, check_save: bool, check_gui: bool) !void {
            var out: Assets = .{ .arena = .init(alloc) };
            defer out.deinit();
            try std.testing.expectError(error.InvalidTemplateBinary, Assets.TemplateBin.decodeAllTables(out.arena.allocator(), bytes, &out));
            if (check_save) {
                var save_out: Assets = .{ .arena = .init(alloc) };
                defer save_out.deinit();
                try std.testing.expectError(error.InvalidTemplateBinary, Assets.TemplateBin.decodeSaveTables(save_out.arena.allocator(), bytes, &save_out));
            }
            if (check_gui) {
                try dir.writeFile(io_ctx, .{ .sub_path = Assets.TemplateBin.filename, .data = bytes });
                try std.testing.expectError(error.InvalidTemplateBinary, Assets.TemplateBin.loadGuiCatalog(alloc, io_ctx, dir));
            }
        }
    }.check;

    // 2. Truncated buffers across header & body boundaries (0..@sizeOf(Header) and truncated body).
    @memcpy(buf, valid);
    for ([_]usize{ 0, 1, 7, 8, 19, 20, @sizeOf(Assets.TemplateBin.Header) - 1, @sizeOf(Assets.TemplateBin.Header), valid.len - 1 }) |cut| {
        try expectAllInvalid(a, io, tmp.dir, buf[0..cut], true, true);
    }

    // 3. Mismatched total_bytes and unsupported versions (0, 4, 0xffffffff) with recomputed CRC-32.
    @memcpy(buf, valid);
    {
        const hdr: *Assets.TemplateBin.Header = @ptrCast(buf.ptr);
        hdr.total_bytes = @intCast(valid.len - 4);
        hdr.crc32 = std.hash.Crc32.hash(buf[20..]);
        try expectAllInvalid(a, io, tmp.dir, buf, true, true);
    }
    for ([_]u32{ 0, 3, 5, 0xffffffff }) |bad_ver| {
        @memcpy(buf, valid);
        const hdr: *Assets.TemplateBin.Header = @ptrCast(buf.ptr);
        hdr.version = bad_ver;
        hdr.crc32 = std.hash.Crc32.hash(buf[20..]);
        try expectAllInvalid(a, io, tmp.dir, buf, true, true);
    }

    // 4. Pool OOB, zero-length string pool, u32 wraparound, and multiplication overflow.
    @memcpy(buf, valid);
    {
        const hdr: *Assets.TemplateBin.Header = @ptrCast(buf.ptr);
        hdr.string_pool_len = 0;
        hdr.crc32 = std.hash.Crc32.hash(buf[20..]);
        try expectAllInvalid(a, io, tmp.dir, buf, true, true);
    }
    @memcpy(buf, valid);
    {
        const hdr: *Assets.TemplateBin.Header = @ptrCast(buf.ptr);
        hdr.string_pool_off = 0xfffffff0;
        hdr.string_pool_len = 0x20;
        hdr.crc32 = std.hash.Crc32.hash(buf[20..]);
        try expectAllInvalid(a, io, tmp.dir, buf, true, true);
    }
    @memcpy(buf, valid);
    {
        const hdr: *Assets.TemplateBin.Header = @ptrCast(buf.ptr);
        hdr.stat_pool_count = 0xffffffff;
        hdr.crc32 = std.hash.Crc32.hash(buf[20..]);
        try expectAllInvalid(a, io, tmp.dir, buf, true, true);
    }
    @memcpy(buf, valid);
    {
        const hdr: *Assets.TemplateBin.Header = @ptrCast(buf.ptr);
        hdr.u32_pool_count = 0xffffffff;
        hdr.crc32 = std.hash.Crc32.hash(buf[20..]);
        try expectAllInvalid(a, io, tmp.dir, buf, true, true);
    }

    // 5. OOB table offsets, misaligned offsets, and count*stride u64 overflow across save & GUI tables.
    for ([_]struct { id: Assets.TemplateBin.TableId, in_save: bool, in_gui: bool }{
        .{ .id = .avatars, .in_save = true, .in_gui = true },
        .{ .id = .weapons, .in_save = true, .in_gui = true },
        .{ .id = .suits, .in_save = false, .in_gui = true },
        .{ .id = .zone_layers, .in_save = false, .in_gui = true },
        .{ .id = .layer_infos, .in_save = false, .in_gui = true },
        .{ .id = .hadal_room_buffs, .in_save = false, .in_gui = true },
        .{ .id = .text_map, .in_save = false, .in_gui = true },
    }) |tc| {
        // Offset inside Header (< @sizeOf(Header)).
        @memcpy(buf, valid);
        {
            const hdr: *Assets.TemplateBin.Header = @ptrCast(buf.ptr);
            hdr.tables[@backingInt(tc.id)].off = 20;
            hdr.crc32 = std.hash.Crc32.hash(buf[20..]);
            try expectAllInvalid(a, io, tmp.dir, buf, tc.in_save, tc.in_gui);
        }
        // Offset past EOF.
        @memcpy(buf, valid);
        {
            const hdr: *Assets.TemplateBin.Header = @ptrCast(buf.ptr);
            hdr.tables[@backingInt(tc.id)].off = @intCast(valid.len + 4);
            hdr.crc32 = std.hash.Crc32.hash(buf[20..]);
            try expectAllInvalid(a, io, tmp.dir, buf, tc.in_save, tc.in_gui);
        }
        // Count multiplication overflow.
        @memcpy(buf, valid);
        {
            const hdr: *Assets.TemplateBin.Header = @ptrCast(buf.ptr);
            hdr.tables[@backingInt(tc.id)].count = 0xffffffff;
            hdr.crc32 = std.hash.Crc32.hash(buf[20..]);
            try expectAllInvalid(a, io, tmp.dir, buf, tc.in_save, tc.in_gui);
        }
    }

    // 6. Missing NUL terminator & OOB string offset in RawAvatar (name_off / name_len at offsets 8, 12).
    @memcpy(buf, valid);
    {
        const hdr: *Assets.TemplateBin.Header = @ptrCast(buf.ptr);
        const av_sec = hdr.tables[@backingInt(Assets.TemplateBin.TableId.avatars)];
        const name_len = std.mem.readInt(u32, buf[av_sec.off + 12 ..][0..4], .little);
        try std.testing.expect(name_len >= 2);
        // Shorten name_len by 1 so pool[name_off + name_len] points to a non-NUL character.
        std.mem.writeInt(u32, buf[av_sec.off + 12 ..][0..4], name_len - 1, .little);
        hdr.crc32 = std.hash.Crc32.hash(buf[20..]);
        try expectAllInvalid(a, io, tmp.dir, buf, true, true);
    }
    @memcpy(buf, valid);
    {
        const hdr: *Assets.TemplateBin.Header = @ptrCast(buf.ptr);
        const av_sec = hdr.tables[@backingInt(Assets.TemplateBin.TableId.avatars)];
        std.mem.writeInt(u32, buf[av_sec.off + 8 ..][0..4], 0xffffffff, .little);
        std.mem.writeInt(u32, buf[av_sec.off + 12 ..][0..4], 1, .little);
        hdr.crc32 = std.hash.Crc32.hash(buf[20..]);
        try expectAllInvalid(a, io, tmp.dir, buf, true, true);
    }

    // 7. OOB sub-slices in RawPassive (stat_pool) and RawHadalRoomBuff (u32_pool).
    @memcpy(buf, valid);
    {
        const hdr: *Assets.TemplateBin.Header = @ptrCast(buf.ptr);
        const p_sec = hdr.tables[@backingInt(Assets.TemplateBin.TableId.passives)];
        try std.testing.expect(p_sec.count > 0);
        // RawPassive: skill_id(0), stats_start(4), stats_len(8).
        std.mem.writeInt(u32, buf[p_sec.off + 4 ..][0..4], 0xffffffff, .little);
        std.mem.writeInt(u32, buf[p_sec.off + 8 ..][0..4], 1, .little);
        hdr.crc32 = std.hash.Crc32.hash(buf[20..]);
        try expectAllInvalid(a, io, tmp.dir, buf, false, false);
    }
    @memcpy(buf, valid);
    {
        const hdr: *Assets.TemplateBin.Header = @ptrCast(buf.ptr);
        const rb_sec = hdr.tables[@backingInt(Assets.TemplateBin.TableId.hadal_room_buffs)];
        try std.testing.expect(rb_sec.count > 0);
        // RawHadalRoomBuff: room_id(0), buffs_start(4), buffs_len(8).
        std.mem.writeInt(u32, buf[rb_sec.off + 4 ..][0..4], 0xffffffff, .little);
        std.mem.writeInt(u32, buf[rb_sec.off + 8 ..][0..4], 1, .little);
        hdr.crc32 = std.hash.Crc32.hash(buf[20..]);
        try expectAllInvalid(a, io, tmp.dir, buf, false, true);
    }
}
