// SPDX-License-Identifier: AGPL-3.0-only
// Default rules adapted from Remielle 749186529dacfdc543cec6af3485802cf9229852,
// gamesv/src/logic/Properties.zig and Properties/{Avatar,Buddy,Weapon,Hall}.zig;
// nickname from messaging/packers.zig. Copyright (c) 2026 ReversedRooms.
// Modified 2026-11 by Antiony043 (Pyrois).
// Pyrois owns this model/schema; no game command ids, field XOR or save fallback.
// See ../../vendor/remielle/LICENSE (repository root).
const std = @import("std");
const pb = @import("protocol").pb;
const Assets = @import("assets.zig");
const input_keys = @import("input_keys.zig");
const LoadDiagnostics = @import("load_diagnostics.zig");
const Player = @This();
const Field = struct { number: u29, xor: u32 = 0 };

pub const default_protagonist_id: u32 = 2021;
pub const default_guise_id: u32 = 1641;
pub const default_post_girl_id: u32 = 3510060;

/// Borrowed together from the account owning this writable Player.
pub const Edit = struct {
    player: *Player,
    allocator: std.mem.Allocator,
    needs_save: *bool,
};

pub const PlayerUid = enum(u32) { none = 0, _ };
pub const TemplateId = enum(u32) { none = 0, _ };
pub const AvatarId = enum(u32) { none = 0, _ };
pub const WeaponUid = enum(u32) { invalid = 0, _ };
pub const DiscUid = enum(u32) { invalid = 0, _ };

/// Schema 1 and the client store zero for an empty slot. Keep that encoding
/// at the boundary while requiring an explicit conversion to an instance UID.
fn EquippedRef(comptime Uid: type) type {
    return enum(u32) {
        none = 0,
        _,

        pub fn fromUid(uid: Uid) @This() {
            return @fromBackingInt(@backingInt(uid));
        }

        pub fn get(ref: @This()) ?Uid {
            return if (ref == .none) null else @fromBackingInt(@backingInt(ref));
        }
    };
}
pub const WeaponRef = EquippedRef(WeaponUid);
pub const DiscRef = EquippedRef(DiscUid);
pub const SectionId = enum(u32) { none = 0, _ };

uid: PlayerUid = .none,
nickname: []const u8 = "",
basic: BasicInfo = .{},
avatars: std.ArrayList(Avatar) = .empty,
buddies: std.ArrayList(Buddy) = .empty,
weapons: std.ArrayList(Weapon) = .empty,
equipment: std.ArrayList(Equipment) = .empty,
hall: Hall = .{},
city_time: CityTime = .{},
quick_teams: std.ArrayList(QuickTeam) = .empty,
big_scene: BigScene = .{},
post_girl: PostGirl = .{},
camera_master_mode: bool = false,
system_settings: SystemSettings = .{},
pub const quick_teams_field_desc: Field = .{ .number = 10 };
pub const big_scene_field_desc: Field = .{ .number = 11 };
pub const post_girl_field_desc: Field = .{ .number = 12 };
pub const camera_master_mode_field_desc: Field = .{ .number = 13 };
pub const system_settings_field_desc: Field = .{ .number = 14 };

pub const KeyBinding = struct {
    input: u32 = 0,
    key: i32 = 0,
    pub const input_field_desc: Field = .{ .number = 1 };
    pub const key_field_desc: Field = .{ .number = 2 };
};

pub const SystemSettings = struct {
    keyboard: std.ArrayList(KeyBinding) = .empty,
    mouse: std.ArrayList(KeyBinding) = .empty,
    pub const keyboard_field_desc: Field = .{ .number = 1 };
    pub const mouse_field_desc: Field = .{ .number = 2 };

    pub fn list(self: *const SystemSettings, kind: input_keys.SettingsType) []const KeyBinding {
        return switch (kind) {
            .keyboard => self.keyboard.items,
            .mouse => self.mouse.items,
        };
    }

    pub fn listMut(self: *SystemSettings, kind: input_keys.SettingsType) *std.ArrayList(KeyBinding) {
        return switch (kind) {
            .keyboard => &self.keyboard,
            .mouse => &self.mouse,
        };
    }

    pub fn deinit(self: *SystemSettings, allocator: std.mem.Allocator) void {
        self.keyboard.deinit(allocator);
        self.mouse.deinit(allocator);
    }

    pub fn validateList(kind: input_keys.SettingsType, bindings: []const KeyBinding) !void {
        const limit = switch (kind) {
            .keyboard => input_keys.keyboard_count_max,
            .mouse => input_keys.mouse_count_max,
        };
        if (bindings.len > limit) return error.InvalidKeyBindings;
        for (bindings, 0..) |binding, idx| {
            if (!input_keys.isValidInputType(binding.input)) return error.InvalidKeyBindings;
            if (!input_keys.isValidKeyForType(kind, binding.key)) return error.InvalidKeyBindings;
            for (bindings[0..idx]) |prev| {
                if (prev.input == binding.input or prev.key == binding.key) return error.DuplicateIdentity;
            }
        }
    }
};

pub const PostGirl = struct {
    show_ids: std.ArrayList(u32) = .empty,
    random_toggle: bool = false,
    pub const show_ids_field_desc: Field = .{ .number = 1 };
    pub const random_toggle_field_desc: Field = .{ .number = 2 };
};

pub const IntVec3 = struct {
    x: i32 = 0,
    y: i32 = 0,
    z: i32 = 0,
    pub const x_field_desc: Field = .{ .number = 1 };
    pub const y_field_desc: Field = .{ .number = 2 };
    pub const z_field_desc: Field = .{ .number = 3 };
};

pub const BigScene = struct {
    cur_floor_id: u32 = 0,
    position: IntVec3 = .{},
    rotation: IntVec3 = .{},
    lineup_1: AvatarId = .none,
    lineup_2: AvatarId = .none,
    lineup_3: AvatarId = .none,
    buddy: TemplateId = .none,

    pub const cur_floor_id_field_desc: Field = .{ .number = 1 };
    pub const position_field_desc: Field = .{ .number = 2 };
    pub const rotation_field_desc: Field = .{ .number = 3 };
    pub const lineup_1_field_desc: Field = .{ .number = 4 };
    pub const lineup_2_field_desc: Field = .{ .number = 5 };
    pub const lineup_3_field_desc: Field = .{ .number = 6 };
    pub const buddy_field_desc: Field = .{ .number = 7 };

    pub fn lineupValues(bs: BigScene) [3]AvatarId {
        return .{ bs.lineup_1, bs.lineup_2, bs.lineup_3 };
    }
};

pub const QuickTeam = struct {
    pub const slots = 20;
    name: []const u8 = "",
    first: AvatarId = .none,
    second: AvatarId = .none,
    third: AvatarId = .none,
    buddy: TemplateId = .none,
    pub const name_field_desc: Field = .{ .number = 1 };
    pub const first_field_desc: Field = .{ .number = 2 };
    pub const second_field_desc: Field = .{ .number = 3 };
    pub const third_field_desc: Field = .{ .number = 4 };
    pub const buddy_field_desc: Field = .{ .number = 5 };
    pub fn validName(name: []const u8) bool {
        return name.len <= 14 and std.mem.findScalar(u8, name, 0) == null and std.unicode.utf8ValidateSlice(name);
    }
    pub fn members(team: QuickTeam) [3]AvatarId {
        return .{ team.first, team.second, team.third };
    }
};
pub fn teamAt(player: *const Player, index: usize) QuickTeam {
    return if (index < player.quick_teams.items.len) player.quick_teams.items[index] else .{};
}
pub const uid_field_desc: Field = .{ .number = 1 };
pub const nickname_field_desc: Field = .{ .number = 2 };
pub const basic_field_desc: Field = .{ .number = 3 };
pub const avatars_field_desc: Field = .{ .number = 4 };
pub const buddies_field_desc: Field = .{ .number = 5 };
pub const weapons_field_desc: Field = .{ .number = 6 };
pub const equipment_field_desc: Field = .{ .number = 7 };
pub const hall_field_desc: Field = .{ .number = 8 };
pub const city_time_field_desc: Field = .{ .number = 9 };

pub const BasicInfo = struct {
    level: u32 = 0,
    avatar_id: AvatarId = .none,
    control_avatar_id: AvatarId = .none,
    guise_id: AvatarId = .none,
    guise_skin_id: TemplateId = .none,
    wise_skin_id: TemplateId = .none,
    belle_skin_id: TemplateId = .none,
    pub const level_field_desc: Field = .{ .number = 1 };
    pub const avatar_id_field_desc: Field = .{ .number = 2 };
    pub const control_avatar_id_field_desc: Field = .{ .number = 3 };
    pub const guise_id_field_desc: Field = .{ .number = 4 };
    pub const guise_skin_id_field_desc: Field = .{ .number = 5 };
    pub const wise_skin_id_field_desc: Field = .{ .number = 6 };
    pub const belle_skin_id_field_desc: Field = .{ .number = 7 };
};

pub const AvatarSkills = struct {
    common: u32 = 0,
    special: u32 = 0,
    evade: u32 = 0,
    cooperate: u32 = 0,
    unique: u32 = 0,
    core: u32 = 0,
    assist: u32 = 0,
    pub const common_field_desc: Field = .{ .number = 1 };
    pub const special_field_desc: Field = .{ .number = 2 };
    pub const evade_field_desc: Field = .{ .number = 3 };
    pub const cooperate_field_desc: Field = .{ .number = 4 };
    pub const unique_field_desc: Field = .{ .number = 5 };
    pub const core_field_desc: Field = .{ .number = 6 };
    pub const assist_field_desc: Field = .{ .number = 7 };
    pub fn values(s: AvatarSkills) [7]u32 {
        return .{ s.common, s.special, s.evade, s.cooperate, s.unique, s.core, s.assist };
    }
};

pub const EquipmentSlots = struct {
    one: DiscRef = .none,
    two: DiscRef = .none,
    three: DiscRef = .none,
    four: DiscRef = .none,
    five: DiscRef = .none,
    six: DiscRef = .none,
    pub const one_field_desc: Field = .{ .number = 1 };
    pub const two_field_desc: Field = .{ .number = 2 };
    pub const three_field_desc: Field = .{ .number = 3 };
    pub const four_field_desc: Field = .{ .number = 4 };
    pub const five_field_desc: Field = .{ .number = 5 };
    pub const six_field_desc: Field = .{ .number = 6 };
    pub fn values(s: EquipmentSlots) [6]DiscRef {
        return .{ s.one, s.two, s.three, s.four, s.five, s.six };
    }
    pub const Slot = enum(u32) { one = 1, two, three, four, five, six };

    pub fn at(s: *EquipmentSlots, slot: Slot) *DiscRef {
        return switch (slot) {
            inline else => |key| &@field(s, @tagName(key)),
        };
    }
};

pub const Avatar = struct {
    id: AvatarId = .none,
    level: u32 = 0,
    exp: u32 = 0,
    rank: u32 = 0,
    talents: u32 = 0,
    mindscape_tabs: u32 = 0,
    favorite: bool = false,
    skills: AvatarSkills = .{},
    skin_id: TemplateId = .none,
    awake_available: bool = false,
    awake_enabled: bool = false,
    awakening_id: TemplateId = .none,
    // null means this avatar has no special-awakening material entry (wire 255).
    awakening_materials: ?u32 = null,
    show_weapon: u32 = 0,
    weapon_uid: WeaponRef = .none,
    equipment: EquipmentSlots = .{},
    form_id: TemplateId = .none,
    pub fn validateMeta(item: Avatar, assets: *const Assets) !void {
        if (item.level == 0 or item.level > 60 or item.rank == 0 or item.rank > 6 or item.talents > 6) return error.InvalidAvatar;
        if (item.mindscape_tabs > 63 or (item.mindscape_tabs & 7) & ((item.mindscape_tabs >> 3) & 7) != 0) return error.InvalidAvatar;
        if (item.show_weapon != 0 and item.show_weapon != 1 and item.show_weapon != 3) return error.InvalidAvatar;
        for (item.skills.values(), 0..) |level, skill| if (level == 0 or level > @as(u32, if (skill == 5) 7 else 12)) {
            return error.InvalidAvatar;
        };
        try validateSkin(assets, item.skin_id, item.id);
        if (item.awakening_id != .none) {
            const awakening = assets.findAwakening(@backingInt(item.awakening_id)) orelse return error.UnknownTemplate;
            if (awakening.avatar_id != @backingInt(item.id)) return error.InvalidReference;
        }
        if (item.form_id != .none) {
            const form = assets.findForm(@backingInt(item.form_id)) orelse return error.UnknownTemplate;
            if (form.avatar_id != @backingInt(item.id)) return error.InvalidReference;
        }
    }
    pub const id_field_desc: Field = .{ .number = 1 };
    pub const level_field_desc: Field = .{ .number = 2 };
    pub const exp_field_desc: Field = .{ .number = 3 };
    pub const rank_field_desc: Field = .{ .number = 4 };
    pub const talents_field_desc: Field = .{ .number = 5 };
    pub const mindscape_tabs_field_desc: Field = .{ .number = 6 };
    pub const favorite_field_desc: Field = .{ .number = 7 };
    pub const skills_field_desc: Field = .{ .number = 8 };
    pub const skin_id_field_desc: Field = .{ .number = 9 };
    pub const awake_available_field_desc: Field = .{ .number = 10 };
    pub const awake_enabled_field_desc: Field = .{ .number = 11 };
    pub const awakening_id_field_desc: Field = .{ .number = 12 };
    pub const awakening_materials_field_desc: Field = .{ .number = 13 };
    pub const show_weapon_field_desc: Field = .{ .number = 14 };
    pub const weapon_uid_field_desc: Field = .{ .number = 15 };
    pub const equipment_field_desc: Field = .{ .number = 16 };
    pub const form_id_field_desc: Field = .{ .number = 17 };
};

pub const BuddySkills = struct {
    manual: u32 = 0,
    passive: u32 = 0,
    qte: u32 = 0,
    aid: u32 = 0,
    pub const manual_field_desc: Field = .{ .number = 1 };
    pub const passive_field_desc: Field = .{ .number = 2 };
    pub const qte_field_desc: Field = .{ .number = 3 };
    pub const aid_field_desc: Field = .{ .number = 4 };
    pub fn values(s: BuddySkills) [4]u32 {
        return .{ s.manual, s.passive, s.qte, s.aid };
    }
};
pub const Buddy = struct {
    id: TemplateId = .none,
    level: u32 = 0,
    exp: u32 = 0,
    rank: u32 = 0,
    star: u32 = 0,
    favorite: bool = false,
    skills: BuddySkills = .{},
    pub const id_field_desc: Field = .{ .number = 1 };
    pub const level_field_desc: Field = .{ .number = 2 };
    pub const exp_field_desc: Field = .{ .number = 3 };
    pub const rank_field_desc: Field = .{ .number = 4 };
    pub const star_field_desc: Field = .{ .number = 5 };
    pub const favorite_field_desc: Field = .{ .number = 6 };
    pub const skills_field_desc: Field = .{ .number = 7 };
};
pub const Weapon = struct {
    uid: WeaponUid = .invalid,
    id: TemplateId = .none,
    level: u32 = 0,
    star: u32 = 0,
    refine: u32 = 0,
    pub fn validateSpec(item: Weapon, assets: *const Assets) !void {
        if (assets.findWeapon(@backingInt(item.id)) == null) return error.UnknownTemplate;
        if (item.level == 0 or item.level > 60 or item.star == 0 or item.star > 5 or item.refine == 0 or item.refine > 5) return error.InvalidItem;
    }
    pub const uid_field_desc: Field = .{ .number = 1 };
    pub const id_field_desc: Field = .{ .number = 2 };
    pub const level_field_desc: Field = .{ .number = 3 };
    pub const star_field_desc: Field = .{ .number = 4 };
    pub const refine_field_desc: Field = .{ .number = 5 };
};
pub const Equipment = struct {
    pub const max_properties: usize = 5;
    pub const Properties = pb.BoundedList(Property, max_properties);

    uid: DiscUid = .invalid,
    id: TemplateId = .none,
    level: u32 = 0,
    star: u32 = 0,
    properties: Properties = .empty,
    locked: bool = false,
    trashed: bool = false,
    pub fn validateSpec(item: Equipment, assets: *const Assets, properties: []const Property) !void {
        if (assets.findEquipment(@backingInt(item.id)) == null) return error.UnknownTemplate;
        if (item.level > 15 or item.star > 5 or properties.len > max_properties) return error.InvalidItem;
        if (item.locked and item.trashed) return error.InvalidItem;
        for (properties) |property| {
            if (property.key > 65535 or property.base_value > 65535 or property.add_value > 65535) return error.InvalidItem;
        }
    }
    pub const uid_field_desc: Field = .{ .number = 1 };
    pub const id_field_desc: Field = .{ .number = 2 };
    pub const level_field_desc: Field = .{ .number = 3 };
    pub const star_field_desc: Field = .{ .number = 4 };
    pub const properties_field_desc: Field = .{ .number = 5 };
    pub const locked_field_desc: Field = .{ .number = 6 };
    pub const trashed_field_desc: Field = .{ .number = 7 };
    pub const Property = struct {
        key: u32 = 0,
        base_value: u32 = 0,
        add_value: u32 = 0,
        pub const key_field_desc: Field = .{ .number = 1 };
        pub const base_value_field_desc: Field = .{ .number = 2 };
        pub const add_value_field_desc: Field = .{ .number = 3 };
    };
};
pub const Vec3 = struct {
    x: f64 = 0,
    y: f64 = 0,
    z: f64 = 0,
    pub const x_field_desc: Field = .{ .number = 1 };
    pub const y_field_desc: Field = .{ .number = 2 };
    pub const z_field_desc: Field = .{ .number = 3 };
    pub fn values(v: Vec3) [3]f64 {
        return .{ v.x, v.y, v.z };
    }
};
pub const Transform = struct {
    position: Vec3 = .{},
    rotation: Vec3 = .{},
    pub const position_field_desc: Field = .{ .number = 1 };
    pub const rotation_field_desc: Field = .{ .number = 2 };
};
pub const Hall = struct {
    section_id: SectionId = .none,
    // Empty ID with no transform requests the section's default spawn.
    transform_id: []const u8 = "",
    transform: ?Transform = null,
    pub const section_id_field_desc: Field = .{ .number = 1 };
    pub const transform_id_field_desc: Field = .{ .number = 2 };
    pub const transform_field_desc: Field = .{ .number = 3 };
};
pub const CityTime = struct {
    minutes: u32 = 0,
    day: u32 = 0,
    pub const minutes_field_desc: Field = .{ .number = 1 };
    pub const day_field_desc: Field = .{ .number = 2 };
};

/// Only for a newly created account. Never called as a recovery path for an
/// existing save. All allocated strings/lists belong to the returned player.
pub fn initNew(allocator: std.mem.Allocator, assets: *const Assets, uid: PlayerUid) !Player {
    if (uid == .none) return error.InvalidPlayer;
    var player: Player = .{ .uid = uid };
    errdefer player.deinit(allocator);
    player.nickname = try allocator.dupe(u8, "Proxy");
    player.basic = .{
        .level = assets.maxPlayerLevel(),
        .avatar_id = @fromBackingInt(default_protagonist_id),
        .control_avatar_id = @fromBackingInt(default_protagonist_id),
        .guise_id = @fromBackingInt(default_protagonist_id),
    };
    _ = try player.addMissingDefaultAvatars(allocator, assets);
    if (player.avatar(@fromBackingInt(default_guise_id)) != null) {
        player.basic.guise_id = @fromBackingInt(default_guise_id);
    }
    if (assets.findPostGirl(default_post_girl_id) != null) {
        try player.post_girl.show_ids.append(allocator, default_post_girl_id);
    }
    for (assets.buddies) |template| {
        if (template.id >= 55000) continue;
        try player.buddies.append(allocator, .{
            .id = @fromBackingInt(@intCast(template.id)),
            .level = 60,
            .rank = 6,
            .star = 5,
            .skills = .{ .manual = 8, .passive = 5, .qte = 8, .aid = 8 },
        });
    }
    // Full protocol instance IDs, unlike the reference's internal zero-based
    // indices; persisted references use exactly the same IDs as game packets.
    for (assets.weapons, 0..) |template, index| {
        if (index > std.math.maxInt(u16)) return error.TooManyWeapons;
        try player.weapons.append(allocator, .{
            .uid = @fromBackingInt(@intCast(0x10000 + @as(u32, @intCast(index)))),
            .id = @fromBackingInt(@intCast(template.item_id)),
            .level = 60,
            .star = 5,
            .refine = 5,
        });
    }
    player.hall.section_id = @fromBackingInt(@intCast(1));
    player.city_time = .{ .minutes = 360, .day = 1 };
    return player;
}

/// Read-only check used to protect an existing save before content changes.
pub fn missingDefaultAvatarCount(player: *const Player, assets: *const Assets) usize {
    var missing: usize = 0;
    for (assets.avatars) |template| {
        if (isDefaultAvatar(template) and player.avatar(@fromBackingInt(template.id)) == null) missing += 1;
    }
    return missing;
}

/// Explicit content upgrade for an already validated player, also used for the
/// new-account roster. Existing entries and all other player state stay intact.
/// Capacity is reserved before mutation, so allocation failure adds nothing.
pub fn addMissingDefaultAvatars(player: *Player, allocator: std.mem.Allocator, assets: *const Assets) !bool {
    const missing = player.missingDefaultAvatarCount(assets);
    if (missing == 0) return false;
    try player.avatars.ensureUnusedCapacity(allocator, missing);
    for (assets.avatars) |template| {
        if (!isDefaultAvatar(template) or player.avatar(@fromBackingInt(template.id)) != null) continue;
        var entry: Avatar = .{
            .id = @fromBackingInt(template.id),
            .level = 60,
            .rank = 6,
            .talents = 6,
            .skills = .{ .common = 12, .special = 12, .evade = 12, .cooperate = 12, .unique = 12, .core = 7, .assist = 12 },
        };
        for (assets.awakenings) |awakening| {
            if (awakening.avatar_id == template.id)
                entry.awakening_materials = (entry.awakening_materials orelse 0) + 1;
        }
        player.avatars.appendAssumeCapacity(entry);
    }
    return true;
}

fn isDefaultAvatar(template: Assets.Avatar) bool {
    return template.camp != 0 and template.id < 2000 and template.id % 10 == 1;
}

pub fn deinit(player: *Player, allocator: std.mem.Allocator) void {
    for (player.quick_teams.items) |team| allocator.free(team.name);
    player.quick_teams.deinit(allocator);
    allocator.free(player.nickname);
    allocator.free(player.hall.transform_id);
    player.avatars.deinit(allocator);
    player.buddies.deinit(allocator);
    player.weapons.deinit(allocator);
    player.equipment.deinit(allocator);
    player.post_girl.show_ids.deinit(allocator);
    player.system_settings.deinit(allocator);
    player.* = undefined;
}

/// The save/input boundary validates the actual saved state. Missing owned
/// characters/items remain missing; this function never fills defaults.
pub fn validate(player: *const Player, assets: *const Assets) !void {
    return validateWithDiagnostics(player, assets, null);
}

pub fn validateWithDiagnostics(player: *const Player, assets: *const Assets, diag: ?*LoadDiagnostics) !void {
    const uid_val: u32 = @backingInt(player.uid);
    if (player.quick_teams.items.len > QuickTeam.slots) {
        LoadDiagnostics.record(diag, .player_validate, uid_val, null, null, "quick_teams count={d}", .{player.quick_teams.items.len});
        return error.InvalidTeam;
    }
    for (player.quick_teams.items, 0..) |team, idx| {
        if (!QuickTeam.validName(team.name)) {
            LoadDiagnostics.record(diag, .player_validate, uid_val, @intCast(idx + 1), null, "quick_teams invalid slot name", .{});
            return error.InvalidTeam;
        }
        const members = team.members();
        for (members, 0..) |id, m_idx| {
            if (id == .none) continue;
            if (player.avatar(id) == null) {
                LoadDiagnostics.record(diag, .player_validate, uid_val, @backingInt(id), null, "quick_teams unowned avatar", .{});
                return error.InvalidReference;
            }
            for (members[0..m_idx]) |prev| if (prev == id) {
                LoadDiagnostics.record(diag, .player_validate, uid_val, @backingInt(id), null, "quick_teams duplicate avatar", .{});
                return error.DuplicateIdentity;
            };
        }
        if (team.buddy != .none and !player.hasBuddy(team.buddy)) {
            LoadDiagnostics.record(diag, .player_validate, uid_val, @backingInt(team.buddy), null, "quick_teams unowned buddy", .{});
            return error.InvalidReference;
        }
    }
    if (player.uid == .none or player.nickname.len == 0 or !std.unicode.utf8ValidateSlice(player.nickname)) {
        LoadDiagnostics.record(diag, .player_validate, uid_val, null, null, "player uid or nickname invalid", .{});
        return error.InvalidPlayer;
    }
    if (player.basic.level == 0 or player.basic.level > assets.maxPlayerLevel()) {
        LoadDiagnostics.record(diag, .player_validate, uid_val, player.basic.level, null, "basic.level out of range", .{});
        return error.InvalidPlayer;
    }
    if (!isProtagonist(player.basic.avatar_id) or !isProtagonist(player.basic.control_avatar_id)) {
        LoadDiagnostics.record(diag, .player_validate, uid_val, @backingInt(player.basic.control_avatar_id), null, "basic protagonist id invalid", .{});
        return error.InvalidPlayer;
    }
    if (player.basic.guise_id != .none and !isProtagonist(player.basic.guise_id) and player.avatar(player.basic.guise_id) == null) {
        LoadDiagnostics.record(diag, .player_validate, uid_val, @backingInt(player.basic.guise_id), null, "basic.guise_id unowned", .{});
        return error.InvalidReference;
    }
    validateSkin(assets, player.basic.wise_skin_id, @fromBackingInt(@intCast(2011))) catch |err| {
        LoadDiagnostics.record(diag, .player_validate, uid_val, @backingInt(player.basic.wise_skin_id), null, "basic.wise_skin_id invalid", .{});
        return err;
    };
    validateSkin(assets, player.basic.belle_skin_id, @fromBackingInt(@intCast(2021))) catch |err| {
        LoadDiagnostics.record(diag, .player_validate, uid_val, @backingInt(player.basic.belle_skin_id), null, "basic.belle_skin_id invalid", .{});
        return err;
    };
    validateSkin(assets, player.basic.guise_skin_id, player.basic.guise_id) catch |err| {
        LoadDiagnostics.record(diag, .player_validate, uid_val, @backingInt(player.basic.guise_skin_id), null, "basic.guise_skin_id invalid", .{});
        return err;
    };
    const hall_section = assets.findSection(@backingInt(player.hall.section_id)) orelse {
        LoadDiagnostics.record(diag, .player_validate, uid_val, @backingInt(player.hall.section_id), null, "hall.section_id unknown", .{});
        return error.UnknownTemplate;
    };
    if (hall_section.name.len == 0) {
        LoadDiagnostics.record(diag, .player_validate, uid_val, @backingInt(player.hall.section_id), null, "hall.section_id unnamed", .{});
        return error.UnknownTemplate;
    }
    SystemSettings.validateList(.keyboard, player.system_settings.keyboard.items) catch |err| {
        LoadDiagnostics.record(diag, .player_validate, uid_val, null, null, "system_settings.keyboard invalid: {t}", .{err});
        return err;
    };
    SystemSettings.validateList(.mouse, player.system_settings.mouse.items) catch |err| {
        LoadDiagnostics.record(diag, .player_validate, uid_val, null, null, "system_settings.mouse invalid: {t}", .{err});
        return err;
    };
    if (player.hall.transform_id.len > 127 or !std.unicode.utf8ValidateSlice(player.hall.transform_id)) {
        LoadDiagnostics.record(diag, .player_validate, uid_val, null, null, "hall.transform_id invalid", .{});
        return error.InvalidPosition;
    }
    if (player.hall.transform) |transform| {
        if (player.hall.transform_id.len != 0) {
            LoadDiagnostics.record(diag, .player_validate, uid_val, null, null, "hall.transform conflicts with transform_id", .{});
            return error.InvalidPosition;
        }
        for (transform.position.values()) |value| if (!std.math.isFinite(value)) {
            LoadDiagnostics.record(diag, .player_validate, uid_val, null, null, "hall.transform non-finite position", .{});
            return error.InvalidPosition;
        };
        for (transform.rotation.values()) |value| if (!std.math.isFinite(value)) {
            LoadDiagnostics.record(diag, .player_validate, uid_val, null, null, "hall.transform non-finite rotation", .{});
            return error.InvalidPosition;
        };
    }
    if (player.city_time.minutes > 1440 or player.city_time.day >= 7) {
        LoadDiagnostics.record(diag, .player_validate, uid_val, null, null, "city_time out of range", .{});
        return error.InvalidCityTime;
    }
    if (player.big_scene.cur_floor_id != 0 and assets.world.findFloor(player.big_scene.cur_floor_id) == null) {
        LoadDiagnostics.record(diag, .player_validate, uid_val, player.big_scene.cur_floor_id, null, "big_scene.cur_floor_id unknown", .{});
        return error.UnknownTemplate;
    }
    const bs_lineup = player.big_scene.lineupValues();
    for (bs_lineup, 0..) |id, idx| {
        if (id == .none) continue;
        if (player.avatar(id) == null) {
            LoadDiagnostics.record(diag, .player_validate, uid_val, @backingInt(id), null, "big_scene.lineup unowned avatar", .{});
            return error.InvalidReference;
        }
        for (bs_lineup[0..idx]) |prev| if (prev == id) {
            LoadDiagnostics.record(diag, .player_validate, uid_val, @backingInt(id), null, "big_scene.lineup duplicate avatar", .{});
            return error.DuplicateIdentity;
        };
    }
    if (player.big_scene.buddy != .none and !player.hasBuddy(player.big_scene.buddy)) {
        LoadDiagnostics.record(diag, .player_validate, uid_val, @backingInt(player.big_scene.buddy), null, "big_scene.buddy unowned buddy", .{});
        return error.InvalidReference;
    }
    for (player.post_girl.show_ids.items, 0..) |id, idx| {
        if (assets.findPostGirl(id) == null) {
            LoadDiagnostics.record(diag, .player_validate, uid_val, id, null, "post_girl unknown template", .{});
            return error.UnknownTemplate;
        }
        for (player.post_girl.show_ids.items[0..idx]) |prev| if (prev == id) {
            LoadDiagnostics.record(diag, .player_validate, uid_val, id, null, "post_girl duplicate template", .{});
            return error.DuplicateIdentity;
        };
    }

    var weapon_seen: std.bit_set.Static(65536) = .empty;
    var weapon_equipped: std.bit_set.Static(65536) = .empty;
    for (player.weapons.items) |item| {
        const uid = @backingInt(item.uid);
        if (uid < 0x10000 or uid > 0x1ffff) {
            LoadDiagnostics.record(diag, .player_validate, uid_val, @backingInt(item.id), uid, "weapon uid out of range", .{});
            return error.InvalidItem;
        }
        item.validateSpec(assets) catch |err| {
            LoadDiagnostics.record(diag, .player_validate, uid_val, @backingInt(item.id), uid, "weapon spec invalid: {t}", .{err});
            return err;
        };
        const offset = uid - 0x10000;
        if (weapon_seen.isSet(offset)) {
            LoadDiagnostics.record(diag, .player_validate, uid_val, @backingInt(item.id), uid, "duplicate weapon uid", .{});
            return error.DuplicateIdentity;
        }
        weapon_seen.set(offset);
    }

    // 0 = absent, 1..6 = present with id % 10, 7 = present with invalid slot digit, 8 = equipped.
    // 4-bit packed table halves stack footprint from 64 KiB to 32 KiB.
    const DiscStateTable = struct {
        bytes: [32768]u8 = undefined,
        cleared: bool = false,

        fn ensureCleared(self: *@This()) void {
            if (!self.cleared) {
                @memset(&self.bytes, 0);
                self.cleared = true;
            }
        }

        fn get(self: *const @This(), offset: u32) u4 {
            if (!self.cleared) return 0;
            const byte = self.bytes[offset >> 1];
            return if ((offset & 1) == 0) @truncate(byte & 0x0f) else @truncate(byte >> 4);
        }

        fn set(self: *@This(), offset: u32, value: u4) void {
            self.ensureCleared();
            const slot_byte = &self.bytes[offset >> 1];
            if ((offset & 1) == 0) {
                slot_byte.* = (slot_byte.* & 0xf0) | value;
            } else {
                slot_byte.* = (slot_byte.* & 0x0f) | (@as(u8, value) << 4);
            }
        }
    };
    var disc_state: DiscStateTable = .{};
    for (player.equipment.items) |item| {
        const uid = @backingInt(item.uid);
        if (uid < 0x20000 or uid > 0x2ffff) {
            LoadDiagnostics.record(diag, .player_validate, uid_val, @backingInt(item.id), uid, "equipment uid out of range", .{});
            return error.InvalidItem;
        }
        item.validateSpec(assets, item.properties.constSlice()) catch |err| {
            LoadDiagnostics.record(diag, .player_validate, uid_val, @backingInt(item.id), uid, "equipment spec invalid: {t}", .{err});
            return err;
        };
        const offset = uid - 0x20000;
        if (disc_state.get(offset) != 0) {
            LoadDiagnostics.record(diag, .player_validate, uid_val, @backingInt(item.id), uid, "duplicate equipment uid", .{});
            return error.DuplicateIdentity;
        }
        const digit = @backingInt(item.id) % 10;
        disc_state.set(offset, if (digit >= 1 and digit <= 6) @intCast(digit) else 7);
    }

    for (player.avatars.items, 0..) |item, index| {
        if (assets.findAvatar(@backingInt(item.id)) == null) {
            LoadDiagnostics.record(diag, .player_validate, uid_val, @backingInt(item.id), null, "unknown avatar template", .{});
            return error.UnknownTemplate;
        }
        item.validateMeta(assets) catch |err| {
            LoadDiagnostics.record(diag, .player_validate, uid_val, @backingInt(item.id), null, "avatar meta invalid: {t}", .{err});
            return err;
        };
        if (item.awakening_materials) |count| if (count > 254) {
            LoadDiagnostics.record(diag, .player_validate, uid_val, @backingInt(item.id), null, "avatar awakening_materials > 254", .{});
            return error.InvalidAvatar;
        };
        if (item.weapon_uid.get()) |uid| {
            const raw = @backingInt(uid);
            if (raw < 0x10000 or raw > 0x1ffff or !weapon_seen.isSet(raw - 0x10000)) {
                LoadDiagnostics.record(diag, .player_validate, uid_val, @backingInt(item.id), raw, "avatar weapon_uid unowned", .{});
                return error.InvalidReference;
            }
        }
        for (item.equipment.values(), 0..) |ref, slot| {
            const uid = ref.get() orelse continue;
            const raw = @backingInt(uid);
            if (raw < 0x20000 or raw > 0x2ffff) {
                LoadDiagnostics.record(diag, .player_validate, uid_val, @backingInt(item.id), raw, "avatar equipped disc uid invalid", .{});
                return error.InvalidReference;
            }
            const state = disc_state.get(raw - 0x20000);
            if (state == 0 or (state != 8 and state != slot + 1)) {
                LoadDiagnostics.record(diag, .player_validate, uid_val, @backingInt(item.id), raw, "avatar equipped disc missing or wrong slot", .{});
                return error.InvalidReference;
            }
        }
        for (player.avatars.items[0..index]) |previous| {
            if (previous.id == item.id) {
                LoadDiagnostics.record(diag, .player_validate, uid_val, @backingInt(item.id), null, "duplicate avatar template", .{});
                return error.DuplicateIdentity;
            }
        }
        if (item.weapon_uid.get()) |uid| {
            const offset = @backingInt(uid) - 0x10000;
            if (weapon_equipped.isSet(offset)) {
                LoadDiagnostics.record(diag, .player_validate, uid_val, @backingInt(item.id), @backingInt(uid), "weapon equipped on multiple avatars", .{});
                return error.InvalidReference;
            }
            weapon_equipped.set(offset);
        }
        for (item.equipment.values(), 0..) |ref, slot| {
            const uid = ref.get() orelse continue;
            const offset = @backingInt(uid) - 0x20000;
            const cur_state = disc_state.get(offset);
            if (cur_state == 8 or cur_state != slot + 1) {
                LoadDiagnostics.record(diag, .player_validate, uid_val, @backingInt(item.id), @backingInt(uid), "disc double-equipped or slot mismatch", .{});
                return error.InvalidReference;
            }
            disc_state.set(offset, 8);
        }
    }
    for (player.buddies.items, 0..) |item, index| {
        if (assets.findBuddy(@backingInt(item.id)) == null) {
            LoadDiagnostics.record(diag, .player_validate, uid_val, @backingInt(item.id), null, "unknown buddy template", .{});
            return error.UnknownTemplate;
        }
        if (item.level == 0 or item.level > 60 or item.rank == 0 or item.rank > 6 or item.star == 0 or item.star > 5) {
            LoadDiagnostics.record(diag, .player_validate, uid_val, @backingInt(item.id), null, "buddy level/rank/star out of range", .{});
            return error.InvalidBuddy;
        }
        for (item.skills.values(), 0..) |level, skill| if (level == 0 or level > @as(u32, if (skill == 1) 5 else 8)) {
            LoadDiagnostics.record(diag, .player_validate, uid_val, @backingInt(item.id), null, "buddy skill level out of range", .{});
            return error.InvalidBuddy;
        };
        for (player.buddies.items[0..index]) |previous| if (previous.id == item.id) {
            LoadDiagnostics.record(diag, .player_validate, uid_val, @backingInt(item.id), null, "duplicate buddy template", .{});
            return error.DuplicateIdentity;
        };
    }
}

fn isProtagonist(id: AvatarId) bool {
    return @backingInt(id) == 2011 or @backingInt(id) == 2021;
}
fn validateSkin(assets: *const Assets, skin_id: TemplateId, avatar_id: AvatarId) !void {
    if (skin_id == .none) return;
    const skin = assets.findSkin(@backingInt(skin_id)) orelse return error.UnknownTemplate;
    if (skin.avatar_id != @backingInt(avatar_id)) return error.InvalidReference;
}
pub fn weapon(player: *const Player, uid: WeaponUid) ?*const Weapon {
    for (player.weapons.items) |*item| if (item.uid == uid) {
        return item;
    };
    return null;
}
pub fn equip(player: *const Player, uid: DiscUid) ?*const Equipment {
    for (player.equipment.items) |*item| if (item.uid == uid) {
        return item;
    };
    return null;
}
pub fn avatar(player: *const Player, id: AvatarId) ?*const Avatar {
    for (player.avatars.items) |*item| if (item.id == id) {
        return item;
    };
    return null;
}
pub fn buddy(player: *const Player, id: TemplateId) ?*const Buddy {
    for (player.buddies.items) |*item| if (item.id == id) {
        return item;
    };
    return null;
}
pub fn hasBuddy(player: *const Player, id: TemplateId) bool {
    return player.buddy(id) != null;
}
pub fn effectiveGuiseId(player: *const Player) u32 {
    const id = @backingInt(player.basic.guise_id);
    if (id != 0) if (player.avatar(player.basic.guise_id)) |owned| {
        if (owned.form_id != .none) return @backingInt(owned.form_id);
    };
    return id;
}
pub fn controlBigSceneAvatarId(player: *const Player) u32 {
    if (player.big_scene.lineup_1 != .none) return @backingInt(player.big_scene.lineup_1);
    if (player.avatars.items.len != 0) return @backingInt(player.avatars.items[0].id);
    return 1011;
}
pub fn bigSceneLineup(player: *const Player) [3]?u32 {
    return .{
        if (player.big_scene.lineup_1 == .none) null else @backingInt(player.big_scene.lineup_1),
        if (player.big_scene.lineup_2 == .none) null else @backingInt(player.big_scene.lineup_2),
        if (player.big_scene.lineup_3 == .none) null else @backingInt(player.big_scene.lineup_3),
    };
}
