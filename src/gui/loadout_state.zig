// SPDX-License-Identifier: AGPL-3.0-only

//! Zero-draw pure Zig state controller for named `.zon` team loadouts.
//! Integrates `game.LoadoutLibrary` and `game.Loadout.planFromView`, supporting
//! preset search, read-only diff preview, selecting 1-6 account avatars to export
//! a new team preset, and saving a battle loadout snapshot directly into the library.

const std = @import("std");
const core = @import("phaethon");
const game = @import("game");
const i18n = @import("i18n.zig");
const Disc = @import("disc.zig");

const State = @This();
const Assets = game.Assets;
const Battle = game.Battle;
const Loadout = game.Loadout;
const LoadoutLibrary = game.LoadoutLibrary;

pub const SamplePreset = struct {
    name_zh: [:0]const u8,
    name_en: [:0]const u8,
    spec: Loadout.Spec,
};

const miyabi_discs = [_]Loadout.DiscSpec{
    .{ .slot = 1, .id = 32741, .level = 15, .star = 5, .properties = &.{ .{ .key = 11103, .base_value = 550, .add_value = 1 }, .{ .key = 20103, .base_value = 240, .add_value = 4 }, .{ .key = 21103, .base_value = 480, .add_value = 2 }, .{ .key = 12102, .base_value = 300, .add_value = 1 } } },
    .{ .slot = 2, .id = 32742, .level = 15, .star = 5, .properties = &.{ .{ .key = 12103, .base_value = 79, .add_value = 1 }, .{ .key = 20103, .base_value = 240, .add_value = 3 }, .{ .key = 21103, .base_value = 480, .add_value = 3 }, .{ .key = 12102, .base_value = 300, .add_value = 1 } } },
    .{ .slot = 3, .id = 32743, .level = 15, .star = 5, .properties = &.{ .{ .key = 13103, .base_value = 46, .add_value = 1 }, .{ .key = 21103, .base_value = 480, .add_value = 4 }, .{ .key = 20103, .base_value = 240, .add_value = 2 }, .{ .key = 12102, .base_value = 300, .add_value = 1 } } },
    .{ .slot = 4, .id = 32744, .level = 15, .star = 5, .properties = &.{ .{ .key = 21103, .base_value = 1200, .add_value = 1 }, .{ .key = 20103, .base_value = 240, .add_value = 4 }, .{ .key = 12102, .base_value = 300, .add_value = 2 }, .{ .key = 23203, .base_value = 9, .add_value = 1 } } },
    .{ .slot = 5, .id = 31045, .level = 15, .star = 5, .properties = &.{ .{ .key = 31703, .base_value = 750, .add_value = 1 }, .{ .key = 20103, .base_value = 240, .add_value = 3 }, .{ .key = 21103, .base_value = 480, .add_value = 3 }, .{ .key = 12102, .base_value = 300, .add_value = 1 } } },
    .{ .slot = 6, .id = 31046, .level = 15, .star = 5, .properties = &.{ .{ .key = 12102, .base_value = 750, .add_value = 1 }, .{ .key = 20103, .base_value = 240, .add_value = 3 }, .{ .key = 21103, .base_value = 480, .add_value = 3 }, .{ .key = 23203, .base_value = 9, .add_value = 1 } } },
};

const yanagi_discs = [_]Loadout.DiscSpec{
    .{ .slot = 1, .id = 31841, .level = 15, .star = 5, .properties = &.{ .{ .key = 11103, .base_value = 550, .add_value = 1 }, .{ .key = 31203, .base_value = 9, .add_value = 4 }, .{ .key = 12102, .base_value = 300, .add_value = 2 }, .{ .key = 23203, .base_value = 9, .add_value = 1 } } },
    .{ .slot = 2, .id = 31842, .level = 15, .star = 5, .properties = &.{ .{ .key = 12103, .base_value = 79, .add_value = 1 }, .{ .key = 31203, .base_value = 9, .add_value = 4 }, .{ .key = 12102, .base_value = 300, .add_value = 2 }, .{ .key = 23203, .base_value = 9, .add_value = 1 } } },
    .{ .slot = 3, .id = 31843, .level = 15, .star = 5, .properties = &.{ .{ .key = 13103, .base_value = 46, .add_value = 1 }, .{ .key = 31203, .base_value = 9, .add_value = 3 }, .{ .key = 12102, .base_value = 300, .add_value = 3 }, .{ .key = 23203, .base_value = 9, .add_value = 1 } } },
    .{ .slot = 4, .id = 31844, .level = 15, .star = 5, .properties = &.{ .{ .key = 31203, .base_value = 23, .add_value = 1 }, .{ .key = 12102, .base_value = 300, .add_value = 4 }, .{ .key = 23203, .base_value = 9, .add_value = 2 }, .{ .key = 12103, .base_value = 19, .add_value = 1 } } },
    .{ .slot = 5, .id = 31145, .level = 15, .star = 5, .properties = &.{ .{ .key = 31803, .base_value = 750, .add_value = 1 }, .{ .key = 31203, .base_value = 9, .add_value = 4 }, .{ .key = 12102, .base_value = 300, .add_value = 2 }, .{ .key = 23203, .base_value = 9, .add_value = 1 } } },
    .{ .slot = 6, .id = 31146, .level = 15, .star = 5, .properties = &.{ .{ .key = 31402, .base_value = 750, .add_value = 1 }, .{ .key = 31203, .base_value = 9, .add_value = 4 }, .{ .key = 12102, .base_value = 300, .add_value = 2 }, .{ .key = 23203, .base_value = 9, .add_value = 1 } } },
};

const astra_discs = [_]Loadout.DiscSpec{
    .{ .slot = 1, .id = 32841, .level = 15, .star = 5, .properties = &.{ .{ .key = 11103, .base_value = 550, .add_value = 1 }, .{ .key = 12102, .base_value = 300, .add_value = 4 }, .{ .key = 12103, .base_value = 19, .add_value = 2 } } },
    .{ .slot = 2, .id = 32842, .level = 15, .star = 5, .properties = &.{ .{ .key = 12103, .base_value = 79, .add_value = 1 }, .{ .key = 12102, .base_value = 300, .add_value = 4 }, .{ .key = 20103, .base_value = 240, .add_value = 2 } } },
    .{ .slot = 3, .id = 32843, .level = 15, .star = 5, .properties = &.{ .{ .key = 13103, .base_value = 46, .add_value = 1 }, .{ .key = 12102, .base_value = 300, .add_value = 4 }, .{ .key = 12103, .base_value = 19, .add_value = 2 } } },
    .{ .slot = 4, .id = 32844, .level = 15, .star = 5, .properties = &.{ .{ .key = 12102, .base_value = 750, .add_value = 1 }, .{ .key = 12103, .base_value = 19, .add_value = 4 }, .{ .key = 20103, .base_value = 240, .add_value = 2 } } },
    .{ .slot = 5, .id = 32245, .level = 15, .star = 5, .properties = &.{ .{ .key = 12102, .base_value = 750, .add_value = 1 }, .{ .key = 12103, .base_value = 19, .add_value = 4 }, .{ .key = 21103, .base_value = 480, .add_value = 2 } } },
    .{ .slot = 6, .id = 32246, .level = 15, .star = 5, .properties = &.{ .{ .key = 30502, .base_value = 1500, .add_value = 1 }, .{ .key = 12102, .base_value = 300, .add_value = 4 }, .{ .key = 12103, .base_value = 19, .add_value = 2 } } },
};

const burnice_discs = [_]Loadout.DiscSpec{
    .{ .slot = 1, .id = 31841, .level = 15, .star = 5, .properties = &.{ .{ .key = 11103, .base_value = 550, .add_value = 1 }, .{ .key = 31203, .base_value = 9, .add_value = 4 }, .{ .key = 12102, .base_value = 300, .add_value = 2 } } },
    .{ .slot = 2, .id = 31842, .level = 15, .star = 5, .properties = &.{ .{ .key = 12103, .base_value = 79, .add_value = 1 }, .{ .key = 31203, .base_value = 9, .add_value = 4 }, .{ .key = 12102, .base_value = 300, .add_value = 2 } } },
    .{ .slot = 3, .id = 31843, .level = 15, .star = 5, .properties = &.{ .{ .key = 13103, .base_value = 46, .add_value = 1 }, .{ .key = 31203, .base_value = 9, .add_value = 3 }, .{ .key = 12102, .base_value = 300, .add_value = 3 } } },
    .{ .slot = 4, .id = 31844, .level = 15, .star = 5, .properties = &.{ .{ .key = 31203, .base_value = 23, .add_value = 1 }, .{ .key = 12102, .base_value = 300, .add_value = 4 }, .{ .key = 12103, .base_value = 19, .add_value = 2 } } },
    .{ .slot = 5, .id = 31145, .level = 15, .star = 5, .properties = &.{ .{ .key = 31603, .base_value = 750, .add_value = 1 }, .{ .key = 31203, .base_value = 9, .add_value = 4 }, .{ .key = 12102, .base_value = 300, .add_value = 2 } } },
    .{ .slot = 6, .id = 31146, .level = 15, .star = 5, .properties = &.{ .{ .key = 31402, .base_value = 750, .add_value = 1 }, .{ .key = 31203, .base_value = 9, .add_value = 4 }, .{ .key = 12102, .base_value = 300, .add_value = 2 } } },
};

const sample_frost_avatars = [_]Loadout.AvatarSpec{
    .{ .id = 1091, .weapon = .{ .id = 14109, .level = 60, .star = 5, .refine = 1 }, .discs = &miyabi_discs },
    .{ .id = 1221, .weapon = .{ .id = 14122, .level = 60, .star = 5, .refine = 1 }, .discs = &yanagi_discs },
    .{ .id = 1311, .weapon = .{ .id = 14131, .level = 60, .star = 5, .refine = 1 }, .discs = &astra_discs },
};

const sample_disorder_avatars = [_]Loadout.AvatarSpec{
    .{ .id = 1221, .weapon = .{ .id = 14122, .level = 60, .star = 5, .refine = 1 }, .discs = &yanagi_discs },
    .{ .id = 1171, .weapon = .{ .id = 14117, .level = 60, .star = 5, .refine = 1 }, .discs = &burnice_discs },
    .{ .id = 1311, .weapon = .{ .id = 14131, .level = 60, .star = 5, .refine = 1 }, .discs = &astra_discs },
};

const built_in_samples = [_]SamplePreset{
    .{
        .name_zh = "星见雅 · 霜裂异常队",
        .name_en = "Miyabi · Frost Anomaly",
        .spec = .{ .version = 1, .avatars = &sample_frost_avatars },
    },
    .{
        .name_zh = "月城柳 · 灼电紊乱队",
        .name_en = "Yanagi · Shock-Burn Disorder",
        .spec = .{ .version = 1, .avatars = &sample_disorder_avatars },
    },
};

/// Built-in read-only sample presets shown only when the user's `loadouts/` folder is empty.
pub fn samplePresets() []const SamplePreset {
    return &built_in_samples;
}

pub const DiffSummary = struct {
    counts: Loadout.PlanCounts = .{},
    create_weapons: usize = 0,
    create_discs: usize = 0,
    avatar_count: usize = 0,
    weapon_count: usize = 0,
    disc_count: usize = 0,
    ready_to_apply: bool = false,
    no_changes: bool = false,
    plan_error: ?anyerror = null,
};

pub const ApplyPayload = struct {
    uid: u32,
    source: []const u8,
};

pub const CreateDraft = struct {
    name: [LoadoutLibrary.max_name_bytes + 2:0]u8 = @splat(0),
    search: [96:0]u8 = @splat(0),
    selected_avatars: [Loadout.max_avatars]u32 = @splat(0),
    selected_count: usize = 0,

    pub fn reset(self: *CreateDraft) void {
        self.name = @splat(0);
        self.search = @splat(0);
        self.selected_avatars = @splat(0);
        self.selected_count = 0;
    }

    pub fn searchSlice(self: *const CreateDraft) []const u8 {
        return std.mem.sliceTo(&self.search, 0);
    }

    pub fn setName(self: *CreateDraft, input: []const u8) void {
        _ = i18n.bufPrintTruncateZ(&self.name, "{s}", .{input});
    }

    pub fn nameSlice(self: *const CreateDraft) []const u8 {
        return std.mem.sliceTo(&self.name, 0);
    }

    pub fn nameError(self: *const CreateDraft) ?LoadoutLibrary.NameError {
        LoadoutLibrary.validateName(self.nameSlice()) catch |err| return err;
        return null;
    }

    pub fn selectedSlice(self: *const CreateDraft) []const u32 {
        return self.selected_avatars[0..self.selected_count];
    }

    pub fn isSelected(self: *const CreateDraft, avatar_id: u32) bool {
        return std.mem.findScalar(u32, self.selectedSlice(), avatar_id) != null;
    }

    /// Toggles `avatar_id` in the 1-6 avatar creation list. Returns `true` if now selected.
    pub fn toggleAvatar(
        self: *CreateDraft,
        view: *const core.PlayerView,
        avatar_id: u32,
    ) error{ AvatarNotOwned, TooManyAvatars }!bool {
        if (std.mem.findScalar(u32, self.selectedSlice(), avatar_id)) |idx| {
            var pos = idx;
            while (pos + 1 < self.selected_count) : (pos += 1) {
                self.selected_avatars[pos] = self.selected_avatars[pos + 1];
            }
            self.selected_count -= 1;
            self.selected_avatars[self.selected_count] = 0;
            return false;
        }
        if (!viewOwnsAvatar(view, avatar_id)) return error.AvatarNotOwned;
        if (self.selected_count >= Loadout.max_avatars) return error.TooManyAvatars;
        self.selected_avatars[self.selected_count] = avatar_id;
        self.selected_count += 1;
        return true;
    }

    /// Drops any avatar IDs no longer owned after switching or refreshing accounts.
    pub fn pruneAgainstView(self: *CreateDraft, maybe_view: ?*const core.PlayerView) void {
        const view = maybe_view orelse {
            self.selected_count = 0;
            self.selected_avatars = @splat(0);
            return;
        };
        var write_idx: usize = 0;
        for (self.selectedSlice()) |id| {
            if (viewOwnsAvatar(view, id)) {
                self.selected_avatars[write_idx] = id;
                write_idx += 1;
            }
        }
        for (write_idx..Loadout.max_avatars) |i| self.selected_avatars[i] = 0;
        self.selected_count = write_idx;
    }

    pub fn validate(self: *const CreateDraft) (LoadoutLibrary.NameError || error{NoAvatarsSelected})!void {
        try LoadoutLibrary.validateName(self.nameSlice());
        if (self.selected_count == 0) return error.NoAvatarsSelected;
    }

    pub fn canSave(self: *const CreateDraft) bool {
        self.validate() catch return false;
        return true;
    }
};

/// Pure Zig draft for in-place modification of an avatar's currently equipped W-Engine
/// (mutates only model ID and refine level; preserves UID, level, and star).
pub const WeaponEditDraft = struct {
    avatar_id: u32 = 0,
    orig_id: u32 = 0,
    orig_level: u8 = 60,
    orig_star: u8 = 5,
    orig_refine: u8 = 1,
    id: u32 = 0,
    refine: u8 = 1,
    search: [96:0]u8 = @splat(0),
    sync_preset: bool = true,
    can_sync_preset: bool = false,
    live_differs_from_preset: bool = false,

    pub fn initFromWeapon(
        avatar_id: u32,
        w: game.Player.Weapon,
        can_sync_preset: bool,
        live_differs: bool,
    ) WeaponEditDraft {
        const wid: u32 = @backingInt(w.id);
        const ref: u8 = @intCast(std.math.clamp(w.refine, 1, 5));
        return .{
            .avatar_id = avatar_id,
            .orig_id = wid,
            .orig_level = @intCast(std.math.clamp(w.level, 1, 60)),
            .orig_star = @intCast(std.math.clamp(w.star, 1, 5)),
            .orig_refine = ref,
            .id = wid,
            .refine = ref,
            .sync_preset = can_sync_preset,
            .can_sync_preset = can_sync_preset,
            .live_differs_from_preset = live_differs,
        };
    }

    pub fn searchSlice(self: *const WeaponEditDraft) []const u8 {
        return std.mem.sliceTo(&self.search, 0);
    }

    pub fn isDirty(self: *const WeaponEditDraft) bool {
        return self.id != self.orig_id or self.refine != self.orig_refine;
    }

    pub fn toWeaponInput(self: *const WeaponEditDraft) Battle.WeaponInput {
        return .{
            .id = self.id,
            .level = self.orig_level,
            .star = self.orig_star,
        };
    }

    pub fn toWeaponSpec(self: *const WeaponEditDraft) Loadout.WeaponSpec {
        return .{
            .id = self.id,
            .level = self.orig_level,
            .star = self.orig_star,
            .refine = self.refine,
        };
    }

    pub fn buildAdminZon(self: *const WeaponEditDraft, allocator: std.mem.Allocator, uid: u32) ![]u8 {
        if (uid == 0 or self.avatar_id == 0 or self.id == 0) return error.InvalidWeaponEdit;
        if (self.refine < 1 or self.refine > 5) return error.InvalidWeaponEdit;
        return allocator.print(
            ".{{ .uid = {d}, .operation = .{{ .equipped_weapon = .{{ .avatar_id = {d}, .id = {d}, .refine = {d} }} }} }}\n",
            .{ uid, self.avatar_id, self.id, self.refine },
        );
    }
};

/// Pure Zig draft for in-place surgical adjustment of an avatar's currently equipped Drive Disc.
/// Exposes every field (suit, quality, level, star, locked/trashed, main stat, and 0-4 substats
/// including raw base_value & add_value in advanced mode) while preserving UID and slot invariant.
pub const DiscEditDraft = struct {
    avatar_id: u32 = 0,
    slot: u8 = 1,
    orig_id: u32 = 0,
    orig_level: u8 = 15,
    orig_star: u8 = 5,
    orig_locked: bool = false,
    orig_trashed: bool = false,
    orig_sub_count: u8 = 0,
    orig_properties: [5]game.Player.Equipment.Property = @splat(.{}),

    suit: u32 = 31000,
    quality: Disc.Quality = .s,
    level: u8 = 15,
    star: u8 = 5,
    locked: bool = false,
    trashed: bool = false,
    sub_count: u8 = 0,
    properties: [5]game.Player.Equipment.Property = @splat(.{}),
    advanced: bool = false,
    sync_preset: bool = true,
    can_sync_preset: bool = false,
    live_differs_from_preset: bool = false,

    pub fn initFromEquipment(
        avatar_id: u32,
        slot: u8,
        equip: core.PlayerView.Equipment,
        catalog: ?*const Assets.TemplateBin.GuiCatalog,
        can_sync_preset: bool,
        live_differs: bool,
    ) DiscEditDraft {
        const raw_id: u32 = @backingInt(equip.id);
        const suit = (raw_id / 100) * 100;
        const orig_quality: Disc.Quality = switch ((raw_id / 10) % 10) {
            2 => .b,
            3 => .a,
            else => .s,
        };
        const props = equip.properties.constSlice();
        const safe_sub: u8 = if (props.len > 1) @intCast(@min(props.len - 1, 4)) else 0;
        var draft: DiscEditDraft = .{
            .avatar_id = avatar_id,
            .slot = std.math.clamp(slot, 1, 6),
            .orig_id = raw_id,
            .orig_level = @intCast(@min(equip.level, 15)),
            .orig_star = @intCast(@min(equip.star, 5)),
            .orig_locked = equip.locked,
            .orig_trashed = equip.trashed,
            .orig_sub_count = safe_sub,
            .suit = if (suit != 0) suit else 31000,
            // Surgical disc editing always targets maxed S-rank pieces (S / Lv.15 / ★5).
            .quality = .s,
            .level = 15,
            .star = 5,
            .locked = equip.locked,
            .trashed = equip.trashed,
            .sub_count = safe_sub,
            .can_sync_preset = can_sync_preset,
            .live_differs_from_preset = live_differs,
        };
        for (props, 0..) |p, idx| {
            if (idx >= 5) break;
            draft.orig_properties[idx] = p;
            draft.properties[idx] = p;
        }
        if (props.len == 0) {
            draft.properties[0] = .{ .key = 11103, .base_value = 550, .add_value = 1 };
        } else if (orig_quality != .s) {
            // Promote standard B/A base values to S-rank base values when normalizing an older disc to S.
            if (Disc.mainBaseFor(orig_quality, draft.properties[0].key)) |old_b| {
                if (draft.properties[0].base_value == old_b) {
                    if (Disc.mainBaseFor(.s, draft.properties[0].key)) |s_b| draft.properties[0].base_value = s_b;
                }
            }
            for (1..1 + @min(draft.sub_count, 4)) |i| {
                if (Disc.subBaseFor(orig_quality, draft.properties[i].key)) |old_b| {
                    if (draft.properties[i].base_value == old_b) {
                        if (Disc.subBaseFor(.s, draft.properties[i].key)) |s_b| draft.properties[i].base_value = s_b;
                    }
                }
            }
        }
        // Automatically enable advanced controls if the existing piece uses non-standard free-mode values.
        const std_ok = draft.isStandardLoadoutValid(catalog);
        draft.advanced = !std_ok;
        draft.sync_preset = can_sync_preset and std_ok;
        return draft;
    }

    pub fn templateId(self: *const DiscEditDraft) error{ InvalidSuitId, InvalidSlot }!u32 {
        if (self.suit == 0 or self.suit % 100 != 0) return error.InvalidSuitId;
        if (self.slot < 1 or self.slot > 6) return error.InvalidSlot;
        return std.math.add(u32, self.suit, @as(u32, @backingInt(self.quality)) * 10 + self.slot) catch error.InvalidSuitId;
    }

    pub fn activeProperties(self: *const DiscEditDraft) []const game.Player.Equipment.Property {
        return self.properties[0 .. 1 + @min(self.sub_count, 4)];
    }

    pub fn maxLevelForQuality(q: Disc.Quality) u8 {
        return switch (q) {
            .b => 9,
            .a => 12,
            .s => 15,
        };
    }

    pub fn setLocked(self: *DiscEditDraft, val: bool) void {
        self.locked = val;
        if (val) self.trashed = false;
    }

    pub fn setTrashed(self: *DiscEditDraft, val: bool) void {
        self.trashed = val;
        if (val) self.locked = false;
    }

    /// Selects a named stat on row 0 (main) or 1..4 (substat). Passing `null` on a substat row
    /// removes that substat and compacts remaining substats cleanly.
    /// In standard mode, changing the main stat also strips any conflicting substat with the same key.
    pub fn selectStat(self: *DiscEditDraft, row: usize, maybe_stat: ?Disc.Stat) void {
        if (row == 0) {
            const stat = maybe_stat orelse return;
            const base = Disc.mainBaseFor(self.quality, stat.key) orelse stat.referenceBase(true);
            self.properties[0] = .{ .key = stat.key, .base_value = base, .add_value = 1 };
            if (!self.advanced) {
                var i: usize = 1;
                while (i <= @min(self.sub_count, 4)) {
                    if (self.properties[i].key == stat.key) {
                        var j = i;
                        while (j < self.sub_count) : (j += 1) {
                            self.properties[j] = self.properties[j + 1];
                        }
                        self.properties[self.sub_count] = .{};
                        self.sub_count -= 1;
                    } else {
                        i += 1;
                    }
                }
            }
            return;
        }
        if (row > 4) return;
        if (maybe_stat) |stat| {
            const base = Disc.subBaseFor(self.quality, stat.key) orelse stat.referenceBase(false);
            if (row > self.sub_count) {
                const idx = self.sub_count + 1;
                self.properties[idx] = .{ .key = stat.key, .base_value = base, .add_value = 1 };
                self.sub_count += 1;
            } else {
                const prev_add = @max(self.properties[row].add_value, 1);
                self.properties[row] = .{ .key = stat.key, .base_value = base, .add_value = prev_add };
            }
        } else {
            if (row > self.sub_count) return;
            var i = row;
            while (i < self.sub_count) : (i += 1) {
                self.properties[i] = self.properties[i + 1];
            }
            self.properties[self.sub_count] = .{};
            self.sub_count -= 1;
        }
    }

    pub fn totalSubUpgrades(self: *const DiscEditDraft) u32 {
        var total: u32 = 0;
        for (self.properties[1 .. 1 + @min(self.sub_count, 4)]) |p| {
            total += p.add_value -| 1;
        }
        return total;
    }

    pub fn isStandardLoadoutValid(self: *const DiscEditDraft, catalog: ?*const Assets.TemplateBin.GuiCatalog) bool {
        const id = self.templateId() catch return false;
        const props = self.activeProperties();
        if (props.len == 0 or props.len > 5) return false;
        if (self.level > maxLevelForQuality(self.quality) or self.star > 5) return false;
        for (props) |p| {
            if (p.key == 0 or p.key > 65535 or p.base_value > 65535 or p.add_value == 0 or p.add_value > 65535) return false;
        }
        const rarity: u32 = (id / 10) % 10;
        if (catalog) |cat| {
            const rule = cat.findEquipmentSlotRule(rarity, self.slot) orelse return false;
            if (self.level > rule.max_level) return false;
            if (Assets.findEquipmentPropertyIn(cat.equipment_property_pools, rule.main_pool_id, props[0].key) == null) return false;
            var total: u32 = 0;
            const max_up = rule.maxSubUpgrades();
            for (props[1..], 1..) |sub, idx| {
                for (props[0..idx]) |prev| if (prev.key == sub.key) return false;
                if (Assets.findEquipmentPropertyIn(cat.equipment_property_pools, rule.sub_pool_id, sub.key) == null) return false;
                total += sub.add_value - 1;
                if (total > max_up) return false;
            }
            return true;
        }
        // Fallback check when catalog isn't loaded.
        const main_stat = Disc.statByKey(props[0].key) orelse return false;
        if (!main_stat.acceptsMain(self.slot)) return false;
        const max_up = Disc.maxSubUpgrades(self.quality);
        var total: u32 = 0;
        for (props[1..], 1..) |sub, idx| {
            for (props[0..idx]) |prev| if (prev.key == sub.key) return false;
            const st = Disc.statByKey(sub.key) orelse return false;
            if (st.sub_base == 0) return false;
            total += sub.add_value - 1;
            if (total > max_up) return false;
        }
        return true;
    }

    pub fn validateEdit(self: *const DiscEditDraft) !void {
        _ = try self.templateId();
        if (self.level > 15 or self.star > 5 or self.sub_count > 4) return error.InvalidMetadata;
        if (self.locked and self.trashed) return error.InvalidMetadata;
        const props = self.activeProperties();
        if (props.len == 0 or props[0].key == 0) return error.MissingMainProperty;
        for (props) |p| {
            if (p.key > 65535 or p.base_value > 65535 or p.add_value > 65535) return error.InvalidProperty;
        }
    }

    pub fn isDirty(self: *const DiscEditDraft) bool {
        const cur_id = self.templateId() catch return true;
        if (cur_id != self.orig_id or
            self.level != self.orig_level or
            self.star != self.orig_star or
            self.locked != self.orig_locked or
            self.trashed != self.orig_trashed or
            self.sub_count != self.orig_sub_count)
        {
            return true;
        }
        const len = 1 + @min(self.sub_count, 4);
        for (0..len) |i| {
            const a = self.properties[i];
            const b = self.orig_properties[i];
            if (a.key != b.key or a.base_value != b.base_value or a.add_value != b.add_value) return true;
        }
        return false;
    }

    pub fn toDiscInput(self: *const DiscEditDraft) !Battle.DiscInput {
        const id = try self.templateId();
        return .{
            .id = id,
            .level = self.level,
            .properties = self.activeProperties(),
        };
    }

    pub fn toDiscSpec(self: *const DiscEditDraft) !Loadout.DiscSpec {
        const id = try self.templateId();
        return .{
            .slot = self.slot,
            .id = id,
            .level = self.level,
            .star = self.star,
            .properties = self.activeProperties(),
        };
    }

    pub fn buildAdminZon(self: *const DiscEditDraft, allocator: std.mem.Allocator, uid: u32) ![]u8 {
        if (uid == 0 or self.avatar_id == 0) return error.InvalidDiscEdit;
        try self.validateEdit();
        const id = try self.templateId();
        var buf: std.Io.Writer.Allocating = .init(allocator);
        defer buf.deinit();
        const w = &buf.writer;
        w.print(
            ".{{ .uid = {d}, .operation = .{{ .equipped_disc = .{{ .avatar_id = {d}, .slot = {d}, .id = {d}, .level = {d}, .star = {d}, .locked = {s}, .trashed = {s}, .properties = .{{ ",
            .{
                uid,
                self.avatar_id,
                self.slot,
                id,
                self.level,
                self.star,
                if (self.locked) "true" else "false",
                if (self.trashed) "true" else "false",
            },
        ) catch return error.OutOfMemory;
        for (self.activeProperties(), 0..) |p, idx| {
            if (idx > 0) w.writeAll(", ") catch return error.OutOfMemory;
            w.print(".{{ .key = {d}, .base_value = {d}, .add_value = {d} }}", .{ p.key, p.base_value, p.add_value }) catch return error.OutOfMemory;
        }
        w.writeAll(" } } } }\n") catch return error.OutOfMemory;
        return buf.toOwnedSlice();
    }
};

/// Computes full combat stats for an avatar using either live `PlayerView` gear or a preset
/// `Loadout.AvatarSpec`, with optional single-weapon or single-slot disc override for live edit diffs.
pub fn computeAvatarStatsPreview(
    catalog: *const Assets.TemplateBin.GuiCatalog,
    avatar_id: u32,
    live_avatar: ?game.Player.Avatar,
    weapon: ?Battle.WeaponInput,
    discs: []const Battle.DiscInput,
) ?Battle.ComputedStats {
    const level: u32 = if (live_avatar) |av| @max(av.level, 1) else 60;
    const rank: u32 = if (live_avatar) |av| av.rank else 6;
    const core_level: u32 = if (live_avatar) |av| std.math.clamp(av.skills.core, 1, 7) else 7;
    return Battle.computeAvatarStats(catalog, avatar_id, level, rank, core_level, weapon, discs) catch null;
}

/// Checks whether a live avatar's currently equipped weapon and 6 discs match a preset entry.
pub fn liveAvatarMatchesSpec(view: *const core.PlayerView, av_spec: Loadout.AvatarSpec) bool {
    const live_av = findViewAvatar(view, av_spec.id) orelse return false;
    // Compare W-Engine.
    if (av_spec.weapon) |ws| {
        const w_uid = live_av.weapon_uid.get() orelse return false;
        const w = findViewWeapon(view, w_uid) orelse return false;
        if (@backingInt(w.id) != ws.id or w.level != ws.level or w.star != ws.star or w.refine != ws.refine) return false;
    } else if (live_av.weapon_uid.get() != null) {
        return false;
    }
    // Compare 6 Drive Disc slots.
    var by_slot: [6]?Loadout.DiscSpec = @splat(null);
    for (av_spec.discs) |d| {
        if (d.slot >= 1 and d.slot <= 6) by_slot[d.slot - 1] = d;
    }
    const slots = live_av.equipment.values();
    for (0..6) |s| {
        if (by_slot[s]) |ds| {
            const d_uid = slots[s].get() orelse return false;
            const eq = findViewEquip(view, d_uid) orelse return false;
            if (@backingInt(eq.id) != ds.id or eq.level != ds.level or eq.star != ds.star) return false;
            const ep = eq.properties.constSlice();
            if (ep.len != ds.properties.len) return false;
            if (ep.len > 0) {
                if (ep[0].key != ds.properties[0].key or ep[0].base_value != ds.properties[0].base_value or ep[0].add_value != ds.properties[0].add_value) return false;
                var matched: [4]bool = @splat(false);
                for (ep[1..]) |pa| {
                    var ok = false;
                    for (ds.properties[1..], 0..) |pb_item, j| {
                        if (matched[j]) continue;
                        if (pa.key == pb_item.key and pa.base_value == pb_item.base_value and pa.add_value == pb_item.add_value) {
                            matched[j] = true;
                            ok = true;
                            break;
                        }
                    }
                    if (!ok) return false;
                }
            }
        } else if (slots[s].get() != null) {
            return false;
        }
    }
    return true;
}

pub fn findViewAvatar(view: *const core.PlayerView, avatar_id: u32) ?game.Player.Avatar {
    for (view.avatars) |av| {
        if (@backingInt(av.id) == avatar_id) return av;
    }
    return null;
}

pub fn findViewWeapon(view: *const core.PlayerView, uid: game.Player.WeaponUid) ?game.Player.Weapon {
    for (view.weapons) |w| {
        if (w.uid == uid) return w;
    }
    return null;
}

pub fn findViewEquip(view: *const core.PlayerView, uid: game.Player.DiscUid) ?core.PlayerView.Equipment {
    for (view.equipment) |eq| {
        if (eq.uid == uid) return eq;
    }
    return null;
}

library: LoadoutLibrary.List = .{},
filtered: std.ArrayList(usize) = .empty,
search: [96:0]u8 = @splat(0),
selected_name: [LoadoutLibrary.max_name_bytes + 1:0]u8 = @splat(0),
selected_source: ?[]u8 = null,
preview_arena: std.heap.ArenaAllocator,
selected_spec: ?Loadout.Spec = null,
load_error: ?anyerror = null,
diff: DiffSummary = .{},
create_draft: CreateDraft = .{},

pub fn init(allocator: std.mem.Allocator) State {
    return .{
        .preview_arena = .init(allocator),
    };
}

pub fn deinit(self: *State, allocator: std.mem.Allocator) void {
    self.clearSelectedPreview(allocator);
    self.preview_arena.deinit();
    self.filtered.deinit(allocator);
    self.library.deinit(allocator);
    self.selected_name = @splat(0);
    self.search = @splat(0);
    self.create_draft.reset();
}

pub fn refreshLibrary(self: *State, allocator: std.mem.Allocator, io: std.Io, dir_path: []const u8) !void {
    var next = try LoadoutLibrary.list(allocator, io, dir_path);
    errdefer next.deinit(allocator);
    try self.filtered.ensureTotalCapacity(allocator, next.names.len);

    const prev_name = self.selectedName();
    var preserved = false;
    if (prev_name) |wanted| {
        for (next.names) |candidate| {
            if (std.mem.eql(u8, candidate, wanted)) {
                preserved = true;
                break;
            }
        }
    }

    self.library.deinit(allocator);
    self.library = next;
    if (!preserved) {
        self.selected_name[0] = 0;
        self.clearSelectedPreview(allocator);
    }
    self.rebuildFilterAssumeCapacity();
}

pub fn setSearch(self: *State, allocator: std.mem.Allocator, query: []const u8) !void {
    _ = i18n.bufPrintTruncateZ(&self.search, "{s}", .{query});
    try self.rebuildFilter(allocator);
}

pub fn searchSlice(self: *const State) []const u8 {
    return std.mem.sliceTo(&self.search, 0);
}

pub fn filteredIndices(self: *const State) []const usize {
    return self.filtered.items;
}

pub fn nameAt(self: *const State, index: usize) []const u8 {
    return self.library.names[index];
}

pub fn selectedName(self: *const State) ?[]const u8 {
    const s = std.mem.sliceTo(&self.selected_name, 0);
    return if (s.len != 0) s else null;
}

/// Loads `<dir_path>/<name>.zon` into read-only preview state and computes the diff summary
/// against `view` and `assets` when both are available. Invalid ZON files record `load_error`
/// without throwing out of the UI selection path (allocation errors still propagate).
pub fn selectPreset(
    self: *State,
    allocator: std.mem.Allocator,
    io: std.Io,
    dir_path: []const u8,
    name: []const u8,
    view: ?*const core.PlayerView,
    assets: ?*const Assets,
) !void {
    try LoadoutLibrary.validateName(name);
    self.clearSelectedPreview(allocator);
    _ = i18n.bufPrintTruncateZ(&self.selected_name, "{s}", .{name});
    errdefer {
        _ = self.preview_arena.reset(.free_all);
        self.selected_name[0] = 0;
    }

    const source = LoadoutLibrary.readSource(allocator, io, dir_path, name) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {
            self.load_error = err;
            return;
        },
    };
    errdefer allocator.free(source);

    const spec = Loadout.parse(allocator, self.preview_arena.allocator(), source) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {
            allocator.free(source);
            _ = self.preview_arena.reset(.free_all);
            self.load_error = err;
            return;
        },
    };
    const next_diff = try computeDiff(allocator, spec, view, assets);
    // Point of no return: transfer ownership without risking errdefer double-free.
    self.selected_source = source;
    self.selected_spec = spec;
    self.load_error = null;
    self.diff = next_diff;
}

pub fn clearSelection(self: *State, allocator: std.mem.Allocator) void {
    self.selected_name[0] = 0;
    self.clearSelectedPreview(allocator);
}

pub fn recomputeDiff(
    self: *State,
    allocator: std.mem.Allocator,
    maybe_view: ?*const core.PlayerView,
    maybe_assets: ?*const Assets,
) !void {
    const spec = self.selected_spec orelse {
        self.diff = .{};
        return;
    };
    self.diff = try computeDiff(allocator, spec, maybe_view, maybe_assets);
}

fn computeDiff(
    allocator: std.mem.Allocator,
    spec: Loadout.Spec,
    maybe_view: ?*const core.PlayerView,
    maybe_assets: ?*const Assets,
) !DiffSummary {
    var summary: DiffSummary = .{
        .avatar_count = spec.avatars.len,
    };
    for (spec.avatars) |av| {
        if (av.weapon != null) summary.weapon_count += 1;
        summary.disc_count += av.discs.len;
    }

    const view = maybe_view orelse return summary;
    const assets = maybe_assets orelse return summary;

    var plan_arena: std.heap.ArenaAllocator = .init(allocator);
    defer plan_arena.deinit();

    const planned = Loadout.planFromView(plan_arena.allocator(), view, assets, spec) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {
            summary.plan_error = err;
            summary.ready_to_apply = false;
            return summary;
        },
    };
    summary.counts = planned.counts;
    summary.create_weapons = planned.create_weapons;
    summary.create_discs = planned.create_discs;
    summary.no_changes = planned.counts.reused == 0 and planned.counts.created == 0 and planned.counts.unequipped == 0;
    summary.ready_to_apply = true;
    return summary;
}

pub fn selectPresetWithHost(
    self: *State,
    allocator: std.mem.Allocator,
    io: std.Io,
    dir_path: []const u8,
    name: []const u8,
    host: *core.Host,
    maybe_view: ?*const core.PlayerView,
) !void {
    try LoadoutLibrary.validateName(name);
    self.clearSelectedPreview(allocator);
    _ = i18n.bufPrintTruncateZ(&self.selected_name, "{s}", .{name});
    errdefer {
        _ = self.preview_arena.reset(.free_all);
        self.selected_name[0] = 0;
    }

    const source = LoadoutLibrary.readSource(allocator, io, dir_path, name) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {
            self.load_error = err;
            return;
        },
    };
    errdefer allocator.free(source);

    const spec = Loadout.parse(allocator, self.preview_arena.allocator(), source) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {
            allocator.free(source);
            _ = self.preview_arena.reset(.free_all);
            self.load_error = err;
            return;
        },
    };
    const next_diff = try computeDiffWithHost(allocator, spec, host, maybe_view);
    self.selected_source = source;
    self.selected_spec = spec;
    self.load_error = null;
    self.diff = next_diff;
}

pub fn recomputeDiffWithHost(
    self: *State,
    allocator: std.mem.Allocator,
    host: *core.Host,
    maybe_view: ?*const core.PlayerView,
) !void {
    const spec = self.selected_spec orelse {
        self.diff = .{};
        return;
    };
    self.diff = try computeDiffWithHost(allocator, spec, host, maybe_view);
}

fn computeDiffWithHost(
    allocator: std.mem.Allocator,
    spec: Loadout.Spec,
    host: *core.Host,
    maybe_view: ?*const core.PlayerView,
) !DiffSummary {
    var summary: DiffSummary = .{
        .avatar_count = spec.avatars.len,
    };
    for (spec.avatars) |av| {
        if (av.weapon != null) summary.weapon_count += 1;
        summary.disc_count += av.discs.len;
    }

    const view = maybe_view orelse return summary;
    const planned = host.planLoadoutFromView(allocator, view, spec) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {
            summary.plan_error = err;
            summary.ready_to_apply = false;
            return summary;
        },
    } orelse return summary;

    summary.counts = planned.counts;
    summary.create_weapons = planned.create_weapons;
    summary.create_discs = planned.create_discs;
    summary.no_changes = planned.counts.reused == 0 and planned.counts.created == 0 and planned.counts.unequipped == 0;
    summary.ready_to_apply = true;
    return summary;
}

pub fn exportTeamWithHost(
    self: *State,
    allocator: std.mem.Allocator,
    io: std.Io,
    dir_path: []const u8,
    host: *core.Host,
    view: *const core.PlayerView,
) !void {
    try self.create_draft.validate();
    const name = self.create_draft.nameSlice();

    var export_arena: std.heap.ArenaAllocator = .init(allocator);
    defer export_arena.deinit();
    const spec = try Loadout.exportFromView(export_arena.allocator(), view, self.create_draft.selectedSlice());
    try LoadoutLibrary.writeSpec(allocator, io, dir_path, name, spec);

    var saved_name_buf: [LoadoutLibrary.max_name_bytes + 1:0]u8 = @splat(0);
    const saved_name = i18n.bufPrintTruncateZ(&saved_name_buf, "{s}", .{name});
    try self.refreshLibrary(allocator, io, dir_path);
    try self.selectPresetWithHost(allocator, io, dir_path, saved_name, host, view);
}

pub fn saveFromBattleSnapshotWithHost(
    self: *State,
    allocator: std.mem.Allocator,
    io: std.Io,
    dir_path: []const u8,
    name: []const u8,
    snapshot: *const Loadout.BattleLoadoutSnapshot,
    host: *core.Host,
    view: ?*const core.PlayerView,
) !void {
    try LoadoutLibrary.validateName(name);
    if (snapshot.avatar_count == 0) return error.EmptyBattleLoadout;

    const zon_bytes = try formatZon(allocator, snapshot);
    defer allocator.free(zon_bytes);
    try LoadoutLibrary.writeSource(allocator, io, dir_path, name, zon_bytes);

    try self.refreshLibrary(allocator, io, dir_path);
    try self.selectPresetWithHost(allocator, io, dir_path, name, host, view);
}

/// Deletes the currently selected `.zon` preset from `dir_path`, refreshes the library,
/// and selects the first remaining preset when available.
pub fn deleteSelectedPresetWithHost(
    self: *State,
    allocator: std.mem.Allocator,
    io: std.Io,
    dir_path: []const u8,
    host: *core.Host,
    view: ?*const core.PlayerView,
) !void {
    const name_slice = self.selectedName() orelse return error.NoPresetSelected;
    var name_buf: [LoadoutLibrary.max_name_bytes + 1]u8 = undefined;
    const name_copy = i18n.bufPrintTruncate(&name_buf, "{s}", .{name_slice});

    try LoadoutLibrary.delete(allocator, io, dir_path, name_copy);
    self.clearSelection(allocator);
    try self.refreshLibrary(allocator, io, dir_path);
    if (self.library.names.len > 0) {
        try self.selectPresetWithHost(allocator, io, dir_path, self.library.names[0], host, view);
    }
}

/// Updates an avatar's W-Engine (model ID + refine, keeping level/star) inside the named
/// `.zon` preset file on disk, refreshing preview/diff only if that preset is still selected.
pub fn updateAvatarWeaponInNamedPresetWithHost(
    self: *State,
    allocator: std.mem.Allocator,
    io: std.Io,
    dir_path: []const u8,
    host: *core.Host,
    view: ?*const core.PlayerView,
    target_name: []const u8,
    avatar_id: u32,
    new_weapon: Loadout.WeaponSpec,
) !void {
    var name_buf: [LoadoutLibrary.max_name_bytes + 1]u8 = undefined;
    const name_copy = i18n.bufPrintTruncate(&name_buf, "{s}", .{target_name});

    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const source = try LoadoutLibrary.readSource(a, io, dir_path, name_copy);
    const spec = try Loadout.parse(allocator, a, source);

    const next_avatars = try a.alloc(Loadout.AvatarSpec, spec.avatars.len);
    var found = false;
    for (spec.avatars, next_avatars) |av, *dst| {
        dst.* = av;
        if (av.id == avatar_id) {
            dst.weapon = new_weapon;
            found = true;
        }
    }
    if (!found) return error.AvatarNotInPreset;

    const next_spec: Loadout.Spec = .{ .version = spec.version, .avatars = next_avatars };
    try LoadoutLibrary.writeSpec(allocator, io, dir_path, name_copy, next_spec);
    const still_selected = if (self.selectedName()) |sel| std.mem.eql(u8, sel, name_copy) else false;
    try self.refreshLibrary(allocator, io, dir_path);
    if (still_selected) {
        try self.selectPresetWithHost(allocator, io, dir_path, name_copy, host, view);
    }
}

/// Updates an avatar's W-Engine (model ID + refine, keeping level/star) inside the currently
/// selected `.zon` preset file and refreshes its preview and diff summary.
pub fn updateAvatarWeaponInPresetWithHost(
    self: *State,
    allocator: std.mem.Allocator,
    io: std.Io,
    dir_path: []const u8,
    host: *core.Host,
    view: ?*const core.PlayerView,
    avatar_id: u32,
    new_weapon: Loadout.WeaponSpec,
) !void {
    const name_slice = self.selectedName() orelse return error.NoPresetSelected;
    return self.updateAvatarWeaponInNamedPresetWithHost(allocator, io, dir_path, host, view, name_slice, avatar_id, new_weapon);
}

/// Updates or inserts a Drive Disc in `new_disc.slot` for `avatar_id` inside the named
/// `.zon` preset file on disk, refreshing preview/diff only if that preset is still selected.
pub fn updateAvatarDiscInNamedPresetWithHost(
    self: *State,
    allocator: std.mem.Allocator,
    io: std.Io,
    dir_path: []const u8,
    host: *core.Host,
    view: ?*const core.PlayerView,
    target_name: []const u8,
    avatar_id: u32,
    new_disc: Loadout.DiscSpec,
) !void {
    var name_buf: [LoadoutLibrary.max_name_bytes + 1]u8 = undefined;
    const name_copy = i18n.bufPrintTruncate(&name_buf, "{s}", .{target_name});

    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const a = arena.allocator();

    const source = try LoadoutLibrary.readSource(a, io, dir_path, name_copy);
    const spec = try Loadout.parse(allocator, a, source);

    const next_avatars = try a.alloc(Loadout.AvatarSpec, spec.avatars.len);
    var found = false;
    for (spec.avatars, next_avatars) |av, *dst| {
        dst.* = av;
        if (av.id == avatar_id) {
            found = true;
            var discs: std.ArrayList(Loadout.DiscSpec) = .empty;
            var replaced = false;
            for (av.discs) |d| {
                if (d.slot == new_disc.slot) {
                    try discs.append(a, new_disc);
                    replaced = true;
                } else {
                    try discs.append(a, d);
                }
            }
            if (!replaced) try discs.append(a, new_disc);
            std.mem.sort(Loadout.DiscSpec, discs.items, {}, struct {
                fn lessThan(_: void, lhs: Loadout.DiscSpec, rhs: Loadout.DiscSpec) bool {
                    return lhs.slot < rhs.slot;
                }
            }.lessThan);
            dst.discs = discs.items;
        }
    }
    if (!found) return error.AvatarNotInPreset;

    const next_spec: Loadout.Spec = .{ .version = spec.version, .avatars = next_avatars };
    try LoadoutLibrary.writeSpec(allocator, io, dir_path, name_copy, next_spec);
    const still_selected = if (self.selectedName()) |sel| std.mem.eql(u8, sel, name_copy) else false;
    try self.refreshLibrary(allocator, io, dir_path);
    if (still_selected) {
        try self.selectPresetWithHost(allocator, io, dir_path, name_copy, host, view);
    }
}

/// Updates or inserts a Drive Disc in `new_disc.slot` for `avatar_id` inside the currently
/// selected `.zon` preset file and refreshes its preview and diff summary.
pub fn updateAvatarDiscInPresetWithHost(
    self: *State,
    allocator: std.mem.Allocator,
    io: std.Io,
    dir_path: []const u8,
    host: *core.Host,
    view: ?*const core.PlayerView,
    avatar_id: u32,
    new_disc: Loadout.DiscSpec,
) !void {
    const name_slice = self.selectedName() orelse return error.NoPresetSelected;
    return self.updateAvatarDiscInNamedPresetWithHost(allocator, io, dir_path, host, view, name_slice, avatar_id, new_disc);
}

pub fn buildApplyPayload(self: *const State, uid: u32) error{ InvalidUid, NoPresetSelected, PresetNotApplicable }!ApplyPayload {
    if (uid == 0) return error.InvalidUid;
    const source = self.selected_source orelse return error.NoPresetSelected;
    if (!self.diff.ready_to_apply) return error.PresetNotApplicable;
    return .{ .uid = uid, .source = source };
}

/// Validates the 1-6 selected avatars and filename in `create_draft`, exports their
/// current gear from `view` to `<dir_path>/<name>.zon`, refreshes the library, and selects it.
pub fn exportTeam(
    self: *State,
    allocator: std.mem.Allocator,
    io: std.Io,
    dir_path: []const u8,
    view: *const core.PlayerView,
    assets: ?*const Assets,
) !void {
    try self.create_draft.validate();
    const name = self.create_draft.nameSlice();

    var export_arena: std.heap.ArenaAllocator = .init(allocator);
    defer export_arena.deinit();
    const spec = try Loadout.exportFromView(export_arena.allocator(), view, self.create_draft.selectedSlice());
    try LoadoutLibrary.writeSpec(allocator, io, dir_path, name, spec);

    var saved_name_buf: [LoadoutLibrary.max_name_bytes + 1:0]u8 = @splat(0);
    const saved_name = i18n.bufPrintTruncateZ(&saved_name_buf, "{s}", .{name});
    try self.refreshLibrary(allocator, io, dir_path);
    try self.selectPreset(allocator, io, dir_path, saved_name, view, assets);
}

/// Saves a captured battle loadout snapshot directly into `<dir_path>/<name>.zon`,
/// refreshes the library, and selects the newly saved preset.
pub fn saveFromBattleSnapshot(
    self: *State,
    allocator: std.mem.Allocator,
    io: std.Io,
    dir_path: []const u8,
    name: []const u8,
    snapshot: *const Loadout.BattleLoadoutSnapshot,
    view: ?*const core.PlayerView,
    assets: ?*const Assets,
) !void {
    try LoadoutLibrary.validateName(name);
    if (snapshot.avatar_count == 0) return error.EmptyBattleLoadout;

    const zon_bytes = try formatZon(allocator, snapshot);
    defer allocator.free(zon_bytes);
    try LoadoutLibrary.writeSource(allocator, io, dir_path, name, zon_bytes);

    try self.refreshLibrary(allocator, io, dir_path);
    try self.selectPreset(allocator, io, dir_path, name, view, assets);
}

fn formatZon(allocator: std.mem.Allocator, snapshot: *const Loadout.BattleLoadoutSnapshot) ![]u8 {
    var zon_buf: std.Io.Writer.Allocating = .init(allocator);
    defer zon_buf.deinit();
    snapshot.stringifyZon(allocator, &zon_buf.writer) catch |err| switch (err) {
        error.WriteFailed => return error.OutOfMemory,
        else => return err,
    };
    return zon_buf.toOwnedSlice();
}

fn clearSelectedPreview(self: *State, allocator: std.mem.Allocator) void {
    if (self.selected_source) |src| allocator.free(src);
    self.selected_source = null;
    self.selected_spec = null;
    self.load_error = null;
    self.diff = .{};
    _ = self.preview_arena.reset(.free_all);
}

fn rebuildFilter(self: *State, allocator: std.mem.Allocator) !void {
    try self.filtered.ensureTotalCapacity(allocator, self.library.names.len);
    self.rebuildFilterAssumeCapacity();
}

fn rebuildFilterAssumeCapacity(self: *State) void {
    self.filtered.clearRetainingCapacity();
    const query = std.mem.trim(u8, self.searchSlice(), " \t\r\n");
    for (self.library.names, 0..) |name, i| {
        if (query.len == 0 or std.ascii.findIgnoreCase(name, query) != null) {
            self.filtered.appendAssumeCapacity(i);
        }
    }
}

fn viewOwnsAvatar(view: *const core.PlayerView, avatar_id: u32) bool {
    for (view.avatars) |av| {
        if (@backingInt(av.id) == avatar_id) return true;
    }
    return false;
}

test "loadout state integrates library search, read-only diff summary, team preset export, and battle snapshot save" {
    const a = std.testing.allocator;
    const io = std.testing.io;

    var asset_dir = try std.Io.Dir.cwd().openDir(io, "assets/phlegon", .{});
    defer asset_dir.close(io);
    var assets = try Assets.load(a, io, asset_dir);
    defer assets.deinit();

    var player = try game.Player.initNew(a, &assets, @fromBackingInt(@as(u32, 42)));
    defer player.deinit(a);

    // Equip avatar 1011 with weapon 14001 and a valid slot-1 disc so exportTeam captures rich gear.
    var arena_state: std.heap.ArenaAllocator = .init(a);
    defer arena_state.deinit();
    var dirty = false;
    const seed_spec: Loadout.Spec = .{ .avatars = &.{.{
        .id = 1011,
        .weapon = .{ .id = 14001, .level = 60, .star = 5, .refine = 5 },
        .discs = &.{.{
            .slot = 1,
            .id = 31041,
            .level = 15,
            .star = 5,
            .properties = &.{
                .{ .key = 11103, .base_value = 550, .add_value = 1 },
                .{ .key = 20103, .base_value = 240, .add_value = 3 },
            },
        }},
    }} };
    _ = try Loadout.apply(arena_state.allocator(), &assets, .{ .player = &player, .allocator = a, .needs_save = &dirty }, seed_spec);

    var view = try core.PlayerView.init(a, &player);
    defer view.deinit(a);

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);
    const lib_dir = try std.fs.path.join(a, &.{ root, "loadouts" });
    defer a.free(lib_dir);

    var state = State.init(a);
    defer state.deinit(a);

    // 1. Missing directory scans cleanly to empty library.
    try state.refreshLibrary(a, io, lib_dir);
    try std.testing.expectEqual(@as(usize, 0), state.filteredIndices().len);
    try std.testing.expectError(error.NoPresetSelected, state.buildApplyPayload(42));

    // 2. Create-from-team draft validation: empty name, reserved name, 0 avatars, unowned avatar, >6 avatars.
    try std.testing.expect(!state.create_draft.canSave());
    try std.testing.expectError(error.EmptyName, state.create_draft.validate());
    state.create_draft.setName("CON");
    try std.testing.expectEqual(@as(?LoadoutLibrary.NameError, error.ReservedDeviceName), state.create_draft.nameError());
    const over65: [LoadoutLibrary.max_name_bytes + 1]u8 = @splat('a');
    state.create_draft.setName(&over65);
    try std.testing.expectEqual(@as(?LoadoutLibrary.NameError, error.NameTooLong), state.create_draft.nameError());
    const exact64: [LoadoutLibrary.max_name_bytes]u8 = @splat('b');
    state.create_draft.setName(&exact64);
    try std.testing.expectEqual(@as(?LoadoutLibrary.NameError, null), state.create_draft.nameError());
    try std.testing.expectEqualStrings(&exact64, state.create_draft.nameSlice());
    state.create_draft.setName("alpha-team");
    try std.testing.expectError(error.NoAvatarsSelected, state.create_draft.validate());
    try std.testing.expectError(error.AvatarNotOwned, state.create_draft.toggleAvatar(&view, 999999));

    // Toggle up to 6 owned avatars -> 7th fails with TooManyAvatars.
    try std.testing.expect(view.avatars.len >= 7);
    for (view.avatars[0..Loadout.max_avatars]) |av| {
        try std.testing.expect(try state.create_draft.toggleAvatar(&view, @backingInt(av.id)));
    }
    try std.testing.expectError(error.TooManyAvatars, state.create_draft.toggleAvatar(&view, @backingInt(view.avatars[Loadout.max_avatars].id)));

    // Untoggle all and select 1011 + 1021 to export as a team preset.
    state.create_draft.reset();
    state.create_draft.setName("主队配装-1");
    try std.testing.expect(try state.create_draft.toggleAvatar(&view, 1011));
    try std.testing.expect(try state.create_draft.toggleAvatar(&view, 1021));
    try std.testing.expect(state.create_draft.canSave());

    try state.exportTeam(a, io, lib_dir, &view, &assets);
    try std.testing.expectEqualStrings("主队配装-1", state.selectedName().?);
    try std.testing.expect(state.diff.ready_to_apply);
    try std.testing.expect(state.diff.no_changes);
    try std.testing.expectEqual(@as(usize, 2), state.diff.avatar_count);
    try std.testing.expectEqual(@as(usize, 1), state.diff.weapon_count);
    try std.testing.expectEqual(@as(usize, 1), state.diff.disc_count);
    try std.testing.expectEqual(@as(usize, 2), state.diff.counts.kept);
    try std.testing.expectEqual(@as(usize, 0), state.diff.counts.created);
    const payload = try state.buildApplyPayload(42);
    try std.testing.expectEqual(@as(u32, 42), payload.uid);
    try std.testing.expect(payload.source.len > 0);
    try std.testing.expectError(error.InvalidUid, state.buildApplyPayload(0));

    // 3. Save from battle report snapshot into the library.
    const empty_snap: Loadout.BattleLoadoutSnapshot = .{};
    try std.testing.expectError(error.EmptyBattleLoadout, state.saveFromBattleSnapshot(a, io, lib_dir, "empty-run", &empty_snap, &view, &assets));
    const live_snap = Loadout.BattleLoadoutSnapshot.captureFromPlayer(&player, &.{1011});
    try std.testing.expectError(error.PathTraversal, state.saveFromBattleSnapshot(a, io, lib_dir, "..evil", &live_snap, &view, &assets));
    try state.saveFromBattleSnapshot(a, io, lib_dir, "BossRun-A", &live_snap, &view, &assets);
    try std.testing.expectEqualStrings("BossRun-A", state.selectedName().?);
    try std.testing.expect(state.diff.ready_to_apply);
    try std.testing.expect(state.diff.no_changes);

    // 4. Case-insensitive list search filters library cleanly.
    try state.setSearch(a, "bossrun");
    try std.testing.expectEqual(@as(usize, 1), state.filteredIndices().len);
    try std.testing.expectEqualStrings("BossRun-A", state.nameAt(state.filteredIndices()[0]));
    try state.setSearch(a, "");
    try std.testing.expectEqual(@as(usize, 2), state.filteredIndices().len);

    // 5. Diff summary reflects required creations against a fresh account without that gear.
    var fresh = try game.Player.initNew(a, &assets, @fromBackingInt(@as(u32, 99)));
    defer fresh.deinit(a);
    var fresh_view = try core.PlayerView.init(a, &fresh);
    defer fresh_view.deinit(a);
    try state.recomputeDiff(a, &fresh_view, &assets);
    try std.testing.expect(state.diff.ready_to_apply);
    try std.testing.expect(!state.diff.no_changes);
    try std.testing.expectEqual(@as(usize, 1), state.diff.counts.created);
    try std.testing.expectEqual(@as(usize, 1), state.diff.counts.reused);

    // 6. Corrupt preset file records load_error gracefully without crashing or allowing apply.
    try LoadoutLibrary.writeSource(a, io, lib_dir, "broken", "not valid zon\n");
    try state.refreshLibrary(a, io, lib_dir);
    try state.selectPreset(a, io, lib_dir, "broken", &view, &assets);
    try std.testing.expect(state.load_error != null);
    try std.testing.expect(!state.diff.ready_to_apply);
    try std.testing.expectError(error.NoPresetSelected, state.buildApplyPayload(42));

    // 7. Pruning create_draft removes avatars missing from a narrower view.
    var narrow_view: core.PlayerView = .{
        .uid = 100,
        .avatars = view.avatars[0..1],
        .weapons = &.{},
        .equipment = &.{},
    };
    state.create_draft.pruneAgainstView(&narrow_view);
    for (state.create_draft.selectedSlice()) |id| {
        try std.testing.expectEqual(@backingInt(narrow_view.avatars[0].id), id);
    }
    state.create_draft.pruneAgainstView(null);
    try std.testing.expectEqual(@as(usize, 0), state.create_draft.selected_count);
}

fn loadoutRefreshAndSelectWithFailures(
    allocator: std.mem.Allocator,
    lib_dir: []const u8,
    view: *const core.PlayerView,
    assets: *const Assets,
) !void {
    var state = State.init(allocator);
    defer state.deinit(allocator);
    try state.refreshLibrary(allocator, std.testing.io, lib_dir);
    state.selectPreset(allocator, std.testing.io, lib_dir, "oom-team", view, assets) catch |err| {
        try std.testing.expectEqual(error.OutOfMemory, err);
        // On OOM, selection must be fully rolled back (no dangling selected_name or unloaded preview).
        try std.testing.expect(state.selectedName() == null);
        try std.testing.expect(state.selected_source == null);
        try std.testing.expect(state.selected_spec == null);
        try std.testing.expect(state.load_error == null);
        return err;
    };
    try std.testing.expect(state.diff.ready_to_apply);
}

test "loadout state refreshLibrary and selectPreset leak or double-free zero memory across OOM" {
    const a = std.testing.allocator;
    const io = std.testing.io;

    var asset_dir = try std.Io.Dir.cwd().openDir(io, "assets/phlegon", .{});
    defer asset_dir.close(io);
    var assets = try Assets.load(a, io, asset_dir);
    defer assets.deinit();

    var player = try game.Player.initNew(a, &assets, @fromBackingInt(@as(u32, 77)));
    defer player.deinit(a);
    var view = try core.PlayerView.init(a, &player);
    defer view.deinit(a);

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);
    const lib_dir = try std.fs.path.join(a, &.{ root, "loadouts" });
    defer a.free(lib_dir);

    const sample: Loadout.Spec = .{ .avatars = &.{.{
        .id = 1011,
        .weapon = .{ .id = 14001, .level = 60, .star = 5, .refine = 5 },
    }} };
    try LoadoutLibrary.writeSpec(a, io, lib_dir, "oom-team", sample);

    try std.testing.checkAllAllocationFailures(a, loadoutRefreshAndSelectWithFailures, .{ lib_dir, &view, &assets });
}

test "Host.planLoadoutFromView returns null when assets absent and computes counts when loaded" {
    const a = std.testing.allocator;
    const io = std.testing.io;

    var asset_dir = try std.Io.Dir.cwd().openDir(io, "assets/phlegon", .{});
    defer asset_dir.close(io);
    var assets = try Assets.load(a, io, asset_dir);
    defer assets.deinit();

    var player = try game.Player.initNew(a, &assets, @fromBackingInt(@as(u32, 88)));
    defer player.deinit(a);
    var view = try core.PlayerView.init(a, &player);
    defer view.deinit(a);

    const spec: Loadout.Spec = .{ .avatars = &.{.{
        .id = 1011,
        .weapon = .{ .id = 14001, .level = 60, .star = 5, .refine = 5 },
    }} };

    var host: core.Host = .{ .allocator = a, .io = io, .config_path = "unused" };
    try std.testing.expectEqual(@as(?core.Host.LoadoutPlanSummary, null), try host.planLoadoutFromView(a, &view, spec));

    host.assets = &assets;
    var ref_arena: std.heap.ArenaAllocator = .init(a);
    defer ref_arena.deinit();
    const expected = try Loadout.planFromView(ref_arena.allocator(), &view, &assets, spec);
    const planned = (try host.planLoadoutFromView(a, &view, spec)).?;
    try std.testing.expectEqual(expected.create_weapons, planned.create_weapons);
    try std.testing.expectEqual(expected.create_discs, planned.create_discs);
    try std.testing.expectEqualDeep(expected.counts, planned.counts);
    try std.testing.expectEqual(@as(usize, 1), planned.counts.kept + planned.counts.reused + planned.counts.created);
}

test "loadout state built-in sample presets cover 3 agents, 3 weapons, and 18 discs each" {
    const samples = samplePresets();
    try std.testing.expectEqual(@as(usize, 2), samples.len);
    for (samples) |sp| {
        try std.testing.expectEqual(@as(usize, 3), sp.spec.avatars.len);
        var discs: usize = 0;
        for (sp.spec.avatars) |av| {
            try std.testing.expect(av.weapon != null);
            try std.testing.expectEqual(@as(usize, 6), av.discs.len);
            discs += av.discs.len;
        }
        try std.testing.expectEqual(@as(usize, 18), discs);
    }
}

test "loadout state surgical weapon/disc drafts serialize valid Admin ZON and preset delete/sync work cleanly" {
    const a = std.testing.allocator;
    const io = std.testing.io;

    var asset_dir = try std.Io.Dir.cwd().openDir(io, "assets/phlegon", .{});
    defer asset_dir.close(io);
    var assets = try Assets.load(a, io, asset_dir);
    defer assets.deinit();
    var catalog = try Assets.TemplateBin.loadGuiCatalog(a, io, asset_dir);
    defer catalog.deinit();

    var player = try game.Player.initNew(a, &assets, @fromBackingInt(@as(u32, 55)));
    defer player.deinit(a);

    var arena_state: std.heap.ArenaAllocator = .init(a);
    defer arena_state.deinit();
    var dirty = false;
    _ = try Loadout.apply(arena_state.allocator(), &assets, .{ .player = &player, .allocator = a, .needs_save = &dirty }, .{
        .avatars = &.{.{
            .id = 1011,
            .weapon = .{ .id = 14001, .level = 55, .star = 4, .refine = 2 },
            .discs = &.{.{
                .slot = 1,
                .id = 31041,
                .level = 15,
                .star = 5,
                .properties = &.{
                    .{ .key = 11103, .base_value = 550, .add_value = 1 },
                    .{ .key = 20103, .base_value = 240, .add_value = 3 },
                },
            }},
        }},
    });

    var view = try core.PlayerView.init(a, &player);
    defer view.deinit(a);

    // 1. WeaponEditDraft builds valid Admin.Request ZON that mutates only id & refine in-place.
    const av1011 = findViewAvatar(&view, 1011).?;
    const live_w = findViewWeapon(&view, av1011.weapon_uid.get().?).?;
    var wd = WeaponEditDraft.initFromWeapon(1011, live_w, true, false);
    try std.testing.expect(!wd.isDirty());
    wd.id = 14109;
    wd.refine = 5;
    try std.testing.expect(wd.isDirty());
    const w_zon = try wd.buildAdminZon(a, 55);
    defer a.free(w_zon);
    const w_zon_z = try a.dupeSentinel(u8, w_zon, 0);
    defer a.free(w_zon_z);
    var w_diag: std.zon.parse.Diagnostics = undefined;
    const w_req = try std.zon.parse.fromSlice(game.Admin.Request, .{ .gpa = a, .arena = arena_state.allocator(), .source = w_zon_z, .diagnostics = &w_diag });
    _ = try game.Admin.apply(arena_state.allocator(), &assets, .{ .player = &player, .allocator = a, .needs_save = &dirty }, w_req);
    const old_w_uid = av1011.weapon_uid.get().?;
    const new_w_uid = player.avatar(@fromBackingInt(@as(u32, 1011))).?.weapon_uid.get().?;
    try std.testing.expect(new_w_uid != old_w_uid);
    const after_w = player.weapon(new_w_uid).?;
    try std.testing.expectEqual(@as(u32, 14109), @backingInt(after_w.id));
    try std.testing.expectEqual(@as(u32, 55), after_w.level);
    try std.testing.expectEqual(@as(u32, 4), after_w.star);
    try std.testing.expectEqual(@as(u32, 5), after_w.refine);

    // 2. DiscEditDraft edits suit, substats, rolls, lock/trash, and round-trips through Admin.apply.
    //    Lower-rank / under-leveled discs normalize to S / Lv.15 / ★5 automatically.
    const live_d = findViewEquip(&view, av1011.equipment.one.get().?).?;
    var dd = DiscEditDraft.initFromEquipment(1011, 1, live_d, &catalog, true, false);
    try std.testing.expectEqual(Disc.Quality.s, dd.quality);
    try std.testing.expectEqual(@as(u8, 15), dd.level);
    try std.testing.expectEqual(@as(u8, 5), dd.star);
    try std.testing.expect(!dd.isDirty());
    try std.testing.expect(dd.isStandardLoadoutValid(&catalog));
    {
        var low_eq = live_d;
        low_eq.id = @fromBackingInt(@as(u32, 31031)); // A-rank slot 1
        low_eq.level = 9;
        low_eq.star = 3;
        const promoted = DiscEditDraft.initFromEquipment(1011, 1, low_eq, &catalog, true, false);
        try std.testing.expectEqual(Disc.Quality.s, promoted.quality);
        try std.testing.expectEqual(@as(u8, 15), promoted.level);
        try std.testing.expectEqual(@as(u8, 5), promoted.star);
        try std.testing.expectEqual(@as(u32, 31041), try promoted.templateId());
        try std.testing.expect(promoted.isDirty());
    }
    // Selecting a main stat that collides with an existing substat strips the duplicate substat in standard mode.
    {
        var slot4_eq = live_d;
        slot4_eq.id = @fromBackingInt(@as(u32, 31044));
        slot4_eq.properties = try game.Player.Equipment.Properties.fromSlice(&.{
            .{ .key = 21103, .base_value = 960, .add_value = 1 }, // Crit DMG main
            .{ .key = 20103, .base_value = 240, .add_value = 3 }, // Crit Rate sub
            .{ .key = 12102, .base_value = 300, .add_value = 2 }, // ATK% sub
        });
        var s4 = DiscEditDraft.initFromEquipment(1011, 4, slot4_eq, &catalog, true, false);
        s4.selectStat(0, Disc.statByKey(20103).?); // Switch main stat to Crit Rate
        try std.testing.expectEqual(@as(u8, 1), s4.sub_count);
        try std.testing.expectEqual(@as(u32, 12102), s4.properties[1].key);
        try std.testing.expect(s4.isStandardLoadoutValid(&catalog));
    }
    dd.suit = 32700;
    dd.selectStat(2, Disc.statByKey(21103).?);
    dd.properties[2].add_value = 3; // +2 rolls (total = 2+2 = 4 <= 5)
    dd.setLocked(true);
    try std.testing.expect(dd.locked and !dd.trashed);
    dd.setTrashed(true);
    try std.testing.expect(!dd.locked and dd.trashed);
    dd.setLocked(true);
    try std.testing.expect(dd.isDirty());
    try std.testing.expect(dd.isStandardLoadoutValid(&catalog));

    const d_zon = try dd.buildAdminZon(a, 55);
    defer a.free(d_zon);
    const d_zon_z = try a.dupeSentinel(u8, d_zon, 0);
    defer a.free(d_zon_z);
    var d_diag: std.zon.parse.Diagnostics = undefined;
    const d_req = try std.zon.parse.fromSlice(game.Admin.Request, .{ .gpa = a, .arena = arena_state.allocator(), .source = d_zon_z, .diagnostics = &d_diag });
    _ = try game.Admin.apply(arena_state.allocator(), &assets, .{ .player = &player, .allocator = a, .needs_save = &dirty }, d_req);
    const old_d_uid = av1011.equipment.one.get().?;
    const new_d_uid = player.avatar(@fromBackingInt(@as(u32, 1011))).?.equipment.one.get().?;
    try std.testing.expect(new_d_uid != old_d_uid);
    const after_d = player.equip(new_d_uid).?;
    try std.testing.expectEqual(@as(u32, 32741), @backingInt(after_d.id));
    try std.testing.expect(after_d.locked and !after_d.trashed);
    try std.testing.expectEqual(@as(usize, 3), after_d.properties.constSlice().len);

    // 3. Preset sync & delete lifecycle on disk (including updating a non-selected named preset without clobbering active selection).
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);
    const lib_dir = try std.fs.path.join(a, &.{ root, "loadouts" });
    defer a.free(lib_dir);

    var host: core.Host = .{ .allocator = a, .io = io, .config_path = "unused", .assets = &assets };
    var state = State.init(a);
    defer state.deinit(a);

    state.create_draft.setName("team-a");
    _ = try state.create_draft.toggleAvatar(&view, 1011);
    try state.exportTeamWithHost(a, io, lib_dir, &host, &view);

    state.create_draft.reset();
    state.create_draft.setName("team-b");
    _ = try state.create_draft.toggleAvatar(&view, 1011);
    try state.exportTeamWithHost(a, io, lib_dir, &host, &view);
    try std.testing.expectEqualStrings("team-b", state.selectedName().?);

    // Patching `team-a` while `team-b` is selected must keep `team-b` selected and update `team-a` on disk.
    try state.updateAvatarDiscInNamedPresetWithHost(a, io, lib_dir, &host, &view, "team-a", 1011, try dd.toDiscSpec());
    try std.testing.expectEqualStrings("team-b", state.selectedName().?);
    try std.testing.expectEqual(@as(u32, 31041), state.selected_spec.?.avatars[0].discs[0].id);

    try state.updateAvatarWeaponInPresetWithHost(a, io, lib_dir, &host, &view, 1011, wd.toWeaponSpec());
    try std.testing.expectEqual(@as(u32, 14109), state.selected_spec.?.avatars[0].weapon.?.id);
    try std.testing.expectEqual(@as(u8, 5), state.selected_spec.?.avatars[0].weapon.?.refine);

    try state.updateAvatarDiscInPresetWithHost(a, io, lib_dir, &host, &view, 1011, try dd.toDiscSpec());
    try std.testing.expectEqual(@as(u32, 32741), state.selected_spec.?.avatars[0].discs[0].id);

    try state.deleteSelectedPresetWithHost(a, io, lib_dir, &host, &view);
    try std.testing.expectEqual(@as(usize, 1), state.library.names.len);
    try std.testing.expectEqualStrings("team-a", state.selectedName().?);
    try std.testing.expectEqual(@as(u32, 32741), state.selected_spec.?.avatars[0].discs[0].id);
}
