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
    try std.testing.expectEqual(@as(usize, 1287), bin_assets.text_map.len);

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
    try std.testing.expectEqual(@as(usize, 109), bin_cat.weapons.len);
    try std.testing.expectEqual(@as(usize, 32), bin_cat.discs.len);
    try std.testing.expectEqual(@as(usize, 45), bin_cat.buddies.len);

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

    // Deadly Assault 202/202 room buff coverage + Boss name hits (31/32, VeritasPress safe null in CHS).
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
                if (bin_assets.findText(layer.name)) |tm| {
                    if (tm.chs.len != 0) boss_hit_chs += 1;
                }
            }
        }
    }
    try std.testing.expectEqual(@as(usize, 202), da_total);
    try std.testing.expectEqual(@as(usize, 32), boss_total);
    try std.testing.expectEqual(@as(usize, 31), boss_hit_chs);
    try std.testing.expect(bin_assets.resolveText("OfficialName_Monster_VeritasPress", .zh_cn) == null);
    try std.testing.expect(bin_assets.isValidHadalRoomBuff(89001011, 1009917));
    try std.testing.expect(!bin_assets.isValidHadalRoomBuff(89001011, 9999999));

    // Disc slot rule upgrade caps 3/4/5 & wind DMG 32303.
    try std.testing.expectEqual(@as(u32, 3), bin_assets.findEquipmentSlotRule(2, 1).?.maxSubUpgrades());
    try std.testing.expectEqual(@as(u32, 4), bin_assets.findEquipmentSlotRule(3, 1).?.maxSubUpgrades());
    try std.testing.expectEqual(@as(u32, 5), bin_assets.findEquipmentSlotRule(4, 1).?.maxSubUpgrades());
    try std.testing.expect(bin_assets.findEquipmentProperty(405, 32303) != null);

    // Avatar skills: 922 non-empty title_key rows, plus WIP 1691 & internal subskills return null safely.
    var skill_named: usize = 0;
    for (bin_assets.avatar_skill_names) |sk| {
        if (sk.title_key.len != 0) skill_named += 1;
    }
    try std.testing.expectEqual(@as(usize, 922), skill_named);
    try std.testing.expect(bin_assets.resolveSkillLabel(1651001, .zh_cn) != null);
    try std.testing.expect(bin_assets.resolveSkillLabel(1651019, .zh_cn) == null);
    try std.testing.expect(bin_assets.resolveSkillLabel(1651020, .zh_cn) == null);
    try std.testing.expect(bin_assets.findAvatarSkillName(1691001) != null);
    try std.testing.expect(bin_assets.resolveSkillLabel(1691001, .zh_cn) == null);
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

    // Bad version (including legacy v1/v2)
    @memcpy(buf, valid);
    buf[8] = 1;
    try std.testing.expectError(error.InvalidTemplateBinary, Assets.TemplateBin.decodeAllTables(out.arena.allocator(), buf, &out));
    buf[8] = 2;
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
