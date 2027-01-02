// SPDX-License-Identifier: AGPL-3.0-only

//! Zero-draw pure Zig state controllers for Drive Disc operations:
//! 1. `CleanupState`: 2-mode idle Drive Disc cleanup with live preview and empty-delete guard.
//! 2. `Slot5Grouping` & `Slot5Selector`: dynamic slot-5 elemental damage grouping backed by
//!    the external `templates.bin` affix pool with bidirectional sub-element mapping.

const std = @import("std");
const core = @import("phaethon");
const game = @import("game");
const Disc = @import("disc.zig");
const i18n = @import("i18n.zig");

const Assets = game.Assets;
const DiscCleanup = game.DiscCleanup;

pub const CleanupState = struct {
    pub const SubmitPayload = struct {
        uid: u32,
        mode: DiscCleanup.Mode,
    };

    mode: DiscCleanup.Mode = .trashed,
    preview: DiscCleanup.Preview = .{},
    has_view: bool = false,
    target_uid: u32 = 0,
    confirm_open: bool = false,
    in_flight: bool = false,

    pub fn syncFromView(self: *CleanupState, maybe_view: ?*const core.PlayerView) void {
        const view = maybe_view orelse {
            self.has_view = false;
            self.target_uid = 0;
            self.preview = .{};
            self.confirm_open = false;
            return;
        };
        self.has_view = true;
        self.target_uid = view.uid;
        self.preview = DiscCleanup.previewView(view, self.mode);
        if (self.preview.delete_count == 0) {
            self.confirm_open = false;
        }
    }

    pub fn syncFromPlayer(self: *CleanupState, maybe_player: ?*const game.Player) void {
        const player = maybe_player orelse {
            self.has_view = false;
            self.target_uid = 0;
            self.preview = .{};
            self.confirm_open = false;
            return;
        };
        self.has_view = true;
        self.target_uid = @backingInt(player.uid);
        self.preview = DiscCleanup.previewPlayer(player, self.mode);
        if (self.preview.delete_count == 0) {
            self.confirm_open = false;
        }
    }

    pub fn setMode(self: *CleanupState, mode: DiscCleanup.Mode, maybe_view: ?*const core.PlayerView) void {
        self.mode = mode;
        self.syncFromView(maybe_view);
    }

    pub fn toggleMode(self: *CleanupState, maybe_view: ?*const core.PlayerView) void {
        const next: DiscCleanup.Mode = switch (self.mode) {
            .trashed => .unequipped_unlocked,
            .unequipped_unlocked => .trashed,
        };
        self.setMode(next, maybe_view);
    }

    pub fn canCleanup(self: *const CleanupState) bool {
        return self.has_view and self.target_uid != 0 and self.preview.delete_count > 0 and !self.in_flight;
    }

    pub fn requestConfirm(self: *CleanupState) error{ NoAccountSelected, NothingToDelete, OperationInFlight }!void {
        if (self.in_flight) return error.OperationInFlight;
        if (!self.has_view or self.target_uid == 0) return error.NoAccountSelected;
        if (self.preview.delete_count == 0) return error.NothingToDelete;
        self.confirm_open = true;
    }

    pub fn cancelConfirm(self: *CleanupState) void {
        self.confirm_open = false;
    }

    pub fn buildSubmitPayload(self: *const CleanupState) error{ NoAccountSelected, NothingToDelete, OperationInFlight }!SubmitPayload {
        if (self.in_flight) return error.OperationInFlight;
        if (!self.has_view or self.target_uid == 0) return error.NoAccountSelected;
        if (self.preview.delete_count == 0) return error.NothingToDelete;
        return .{ .uid = self.target_uid, .mode = self.mode };
    }

    pub fn markSubmitted(self: *CleanupState) void {
        self.confirm_open = false;
        self.in_flight = true;
    }

    pub fn markCompleted(self: *CleanupState, maybe_view: ?*const core.PlayerView) void {
        self.in_flight = false;
        self.confirm_open = false;
        self.syncFromView(maybe_view);
    }
};

/// Consolidates all slot-5 elemental damage bonus main stats from the external
/// `templates.bin` affix pool into one "Elemental DMG" category while preserving
/// exact bidirectional mapping to every concrete property key.
pub const Slot5Grouping = struct {
    pub const max_direct: usize = 8;
    pub const max_elements: usize = 16;

    pub const Category = union(enum) {
        direct: u32,
        elemental_dmg,
    };

    pub const Classification = struct {
        category: Category,
        element_index: ?usize = null,
    };

    pub const DirectEntry = struct {
        key: u32,
        zh: [:0]const u8,
        en: [:0]const u8,
        base_value: u32,

        pub fn label(self: DirectEntry) [:0]const u8 {
            return if (i18n.current == .en) self.en else self.zh;
        }
    };

    pub const ElementEntry = struct {
        key: u32,
        short_zh: [:0]const u8,
        short_en: [:0]const u8,
        full_zh: [:0]const u8,
        full_en: [:0]const u8,
        base_value: u32,

        pub fn shortLabel(self: ElementEntry) [:0]const u8 {
            return if (i18n.current == .en) self.short_en else self.short_zh;
        }

        pub fn fullLabel(self: ElementEntry) [:0]const u8 {
            return if (i18n.current == .en) self.full_en else self.full_zh;
        }

        pub fn formatShortLabel(self: ElementEntry, buf: []u8, english: bool) [:0]const u8 {
            const known = if (english) self.short_en else self.short_zh;
            if (known.len != 0) return i18n.bufPrintTruncateZ(buf, "{s}", .{known});
            return if (english)
                i18n.bufPrintTruncateZ(buf, "Element #{d}", .{self.key})
            else
                i18n.bufPrintTruncateZ(buf, "属性 #{d}", .{self.key});
        }
    };

    const KnownElementMeta = struct {
        key: u32,
        short_zh: [:0]const u8,
        short_en: [:0]const u8,
        full_zh: [:0]const u8,
        full_en: [:0]const u8,
    };

    // Known display metadata for elemental DMG keys; unknown future keys in templates.bin
    // are still dynamically included with fallback labels so no element is ever dropped.
    const known_elements = [_]KnownElementMeta{
        .{ .key = 31503, .short_zh = "物理", .short_en = "Physical", .full_zh = "物理伤害加成", .full_en = "Physical DMG Bonus" },
        .{ .key = 31603, .short_zh = "火", .short_en = "Fire", .full_zh = "火属性伤害加成", .full_en = "Fire DMG Bonus" },
        .{ .key = 31703, .short_zh = "冰", .short_en = "Ice", .full_zh = "冰属性伤害加成", .full_en = "Ice DMG Bonus" },
        .{ .key = 31803, .short_zh = "电", .short_en = "Electric", .full_zh = "电属性伤害加成", .full_en = "Electric DMG Bonus" },
        .{ .key = 31903, .short_zh = "以太", .short_en = "Ether", .full_zh = "以太伤害加成", .full_en = "Ether DMG Bonus" },
        .{ .key = 32303, .short_zh = "风", .short_en = "Wind", .full_zh = "风属性伤害加成", .full_en = "Wind DMG Bonus" },
    };

    const KnownDirectMeta = struct {
        key: u32,
        zh: [:0]const u8,
        en: [:0]const u8,
    };

    const non_elemental_slot5 = [_]KnownDirectMeta{
        .{ .key = 11102, .zh = "生命值百分比", .en = "HP %" },
        .{ .key = 12102, .zh = "攻击力百分比", .en = "ATK %" },
        .{ .key = 13102, .zh = "防御力百分比", .en = "DEF %" },
        .{ .key = 23103, .zh = "穿透率", .en = "PEN Ratio" },
    };

    direct: [max_direct]DirectEntry = undefined,
    direct_len: usize = 0,
    elements: [max_elements]ElementEntry = undefined,
    element_len: usize = 0,

    pub fn elementalCategoryLabel(english: bool) [:0]const u8 {
        return if (english) "Elemental DMG" else "属性伤害";
    }

    pub fn fromCatalog(catalog: *const Assets.TemplateBin.GuiCatalog) !Slot5Grouping {
        return fromTables(catalog.equipment_property_pools, catalog.equipment_slot_rules);
    }

    pub fn fromTables(
        pools: []const Assets.EquipmentPropertyPool,
        slot_rules: []const Assets.EquipmentSlotRule,
    ) !Slot5Grouping {
        const rule = Assets.findEquipmentSlotRuleIn(slot_rules, 4, 5) orelse return error.MissingSlot5Rule;
        const pool = Assets.equipmentPropertyPoolIn(pools, rule.main_pool_id);
        if (pool.len == 0) return error.EmptySlot5Pool;

        var out: Slot5Grouping = .{};

        // Preserve canonical UI ordering for known direct stats present in the external pool.
        for (non_elemental_slot5) |meta| {
            if (findPoolEntry(pool, meta.key)) |row| {
                if (row.base_value < 0) return error.InvalidDiscRule;
                try out.appendDirect(.{
                    .key = row.property_id,
                    .zh = meta.zh,
                    .en = meta.en,
                    .base_value = @intCast(row.base_value),
                });
            }
        }

        // Preserve canonical ordering for known elements present in the external pool.
        for (known_elements) |meta| {
            if (findPoolEntry(pool, meta.key)) |row| {
                if (row.base_value < 0) return error.InvalidDiscRule;
                try out.appendElement(.{
                    .key = row.property_id,
                    .short_zh = meta.short_zh,
                    .short_en = meta.short_en,
                    .full_zh = meta.full_zh,
                    .full_en = meta.full_en,
                    .base_value = @intCast(row.base_value),
                });
            }
        }

        // Dynamically include any additional slot-5 stats from templates.bin so future
        // elemental or non-elemental additions are never silently dropped.
        for (pool) |row| {
            if (row.base_value < 0) return error.InvalidDiscRule;
            if (out.classify(row.property_id) != null) continue;
            if (isLikelyElementalKey(row.property_id)) {
                try out.appendElement(.{
                    .key = row.property_id,
                    .short_zh = "",
                    .short_en = "",
                    .full_zh = "属性伤害加成",
                    .full_en = "Elemental DMG Bonus",
                    .base_value = @intCast(row.base_value),
                });
            } else {
                const stat = Disc.statByKey(row.property_id);
                try out.appendDirect(.{
                    .key = row.property_id,
                    .zh = if (stat) |s| s.name else "未知属性",
                    .en = if (stat) |s| s.english_name else "Unknown Stat",
                    .base_value = @intCast(row.base_value),
                });
            }
        }
        return out;
    }

    /// Fallback constructor backed by `Disc.activeStats()` when `GuiCatalog` is not yet loaded.
    pub fn fromActiveDiscRules() Slot5Grouping {
        var out: Slot5Grouping = .{};
        for (Disc.activeStats()) |stat| {
            if (!stat.acceptsMain(5)) continue;
            if (findDirectMeta(stat.key)) |meta| {
                out.appendDirect(.{
                    .key = stat.key,
                    .zh = meta.zh,
                    .en = meta.en,
                    .base_value = stat.main_base,
                }) catch break;
            } else if (findKnownElementMeta(stat.key)) |meta| {
                out.appendElement(.{
                    .key = stat.key,
                    .short_zh = meta.short_zh,
                    .short_en = meta.short_en,
                    .full_zh = meta.full_zh,
                    .full_en = meta.full_en,
                    .base_value = stat.main_base,
                }) catch break;
            } else if (isLikelyElementalKey(stat.key)) {
                out.appendElement(.{
                    .key = stat.key,
                    .short_zh = "",
                    .short_en = "",
                    .full_zh = stat.name,
                    .full_en = stat.english_name,
                    .base_value = stat.main_base,
                }) catch break;
            } else {
                out.appendDirect(.{
                    .key = stat.key,
                    .zh = stat.name,
                    .en = stat.english_name,
                    .base_value = stat.main_base,
                }) catch break;
            }
        }
        return out;
    }

    pub fn directEntries(self: *const Slot5Grouping) []const DirectEntry {
        return self.direct[0..self.direct_len];
    }

    pub fn elementEntries(self: *const Slot5Grouping) []const ElementEntry {
        return self.elements[0..self.element_len];
    }

    pub fn hasElementalGroup(self: *const Slot5Grouping) bool {
        return self.element_len > 0;
    }

    /// Reverse mapping: concrete slot-5 `property_id` -> primary category + optional sub-element index.
    pub fn classify(self: *const Slot5Grouping, property_key: u32) ?Classification {
        for (self.directEntries()) |entry| {
            if (entry.key == property_key) return .{ .category = .{ .direct = property_key }, .element_index = null };
        }
        for (self.elementEntries(), 0..) |entry, idx| {
            if (entry.key == property_key) return .{ .category = .elemental_dmg, .element_index = idx };
        }
        return null;
    }

    /// Forward mapping: primary category + sub-element index -> concrete slot-5 `property_id`.
    pub fn resolveKey(self: *const Slot5Grouping, category: Category, element_index: usize) ?u32 {
        return switch (category) {
            .direct => |key| blk: {
                for (self.directEntries()) |entry| {
                    if (entry.key == key) break :blk key;
                }
                break :blk null;
            },
            .elemental_dmg => if (element_index < self.element_len) self.elements[element_index].key else null,
        };
    }

    pub fn isElementKey(self: *const Slot5Grouping, property_key: u32) bool {
        return self.elementIndexByKey(property_key) != null;
    }

    pub fn elementIndexByKey(self: *const Slot5Grouping, property_key: u32) ?usize {
        for (self.elementEntries(), 0..) |entry, i| {
            if (entry.key == property_key) return i;
        }
        return null;
    }

    fn appendDirect(self: *Slot5Grouping, entry: DirectEntry) error{TooManySlot5Stats}!void {
        if (self.direct_len >= max_direct) return error.TooManySlot5Stats;
        self.direct[self.direct_len] = entry;
        self.direct_len += 1;
    }

    fn appendElement(self: *Slot5Grouping, entry: ElementEntry) error{TooManySlot5Stats}!void {
        if (self.element_len >= max_elements) return error.TooManySlot5Stats;
        self.elements[self.element_len] = entry;
        self.element_len += 1;
    }

    fn findPoolEntry(pool: []const Assets.EquipmentPropertyPool, key: u32) ?Assets.EquipmentPropertyPool {
        for (pool) |row| {
            if (row.property_id == key) return row;
        }
        return null;
    }

    fn findDirectMeta(key: u32) ?KnownDirectMeta {
        for (non_elemental_slot5) |meta| {
            if (meta.key == key) return meta;
        }
        return null;
    }

    fn findKnownElementMeta(key: u32) ?KnownElementMeta {
        for (known_elements) |meta| {
            if (meta.key == key) return meta;
        }
        return null;
    }

    fn isLikelyElementalKey(key: u32) bool {
        return key >= 31500 and key < 40000;
    }
};

/// Stateful UI selector paired with `Slot5Grouping` that remembers the user's last
/// chosen sub-element when switching between Elemental DMG and direct slot-5 stats.
pub const Slot5Selector = struct {
    category: Slot5Grouping.Category = .{ .direct = 12102 },
    selected_element_key: u32 = 0,
    expanded: bool = false,

    pub fn init(grouping: *const Slot5Grouping, initial_main_key: u32) Slot5Selector {
        var self: Slot5Selector = .{};
        if (grouping.hasElementalGroup()) {
            self.selected_element_key = grouping.elements[0].key;
        }
        if (!self.syncFromMainKey(grouping, initial_main_key)) {
            if (grouping.direct_len > 0) {
                self.category = .{ .direct = grouping.direct[0].key };
            } else if (grouping.element_len > 0) {
                self.category = .elemental_dmg;
                self.expanded = true;
            }
        }
        return self;
    }

    pub fn syncFromMainKey(self: *Slot5Selector, grouping: *const Slot5Grouping, property_key: u32) bool {
        const hit = grouping.classify(property_key) orelse return false;
        self.category = hit.category;
        switch (hit.category) {
            .direct => self.expanded = false,
            .elemental_dmg => {
                self.selected_element_key = property_key;
                self.expanded = true;
            },
        }
        return true;
    }

    pub fn selectCategory(self: *Slot5Selector, grouping: *const Slot5Grouping, category: Slot5Grouping.Category) error{InvalidCategory}!u32 {
        switch (category) {
            .direct => |key| {
                const resolved = grouping.resolveKey(.{ .direct = key }, 0) orelse return error.InvalidCategory;
                self.category = .{ .direct = resolved };
                self.expanded = false;
                return resolved;
            },
            .elemental_dmg => {
                if (!grouping.hasElementalGroup()) return error.InvalidCategory;
                if (!grouping.isElementKey(self.selected_element_key)) {
                    self.selected_element_key = grouping.elements[0].key;
                }
                self.category = .elemental_dmg;
                self.expanded = true;
                return self.selected_element_key;
            },
        }
    }

    pub fn selectElement(self: *Slot5Selector, grouping: *const Slot5Grouping, element_key: u32) error{UnknownElementKey}!u32 {
        if (!grouping.isElementKey(element_key)) return error.UnknownElementKey;
        self.category = .elemental_dmg;
        self.selected_element_key = element_key;
        self.expanded = true;
        return element_key;
    }

    pub fn activeMainKey(self: *const Slot5Selector, grouping: *const Slot5Grouping) ?u32 {
        return switch (self.category) {
            .direct => |key| grouping.resolveKey(.{ .direct = key }, 0),
            .elemental_dmg => if (grouping.isElementKey(self.selected_element_key))
                self.selected_element_key
            else if (grouping.hasElementalGroup())
                grouping.elements[0].key
            else
                null,
        };
    }
};

test "cleanup state enforces 2-mode toggle, live preview counts, and empty-delete guard" {
    const a = std.testing.allocator;
    var dir = try std.Io.Dir.cwd().openDir(std.testing.io, "assets/phlegon", .{});
    defer dir.close(std.testing.io);
    var assets = try Assets.load(a, std.testing.io, dir);
    defer assets.deinit();

    var player = try game.Player.initNew(a, &assets, @fromBackingInt(@as(u32, 7)));
    defer player.deinit(a);

    var state: CleanupState = .{};
    try std.testing.expect(!state.canCleanup());
    try std.testing.expectError(error.NoAccountSelected, state.requestConfirm());
    try std.testing.expectError(error.NoAccountSelected, state.buildSubmitPayload());

    // Empty inventory -> preview = 0, empty-delete guard blocks confirm and submit.
    var empty_view = try core.PlayerView.init(a, &player);
    defer empty_view.deinit(a);
    state.syncFromView(&empty_view);
    try std.testing.expect(state.has_view and !state.canCleanup());
    try std.testing.expectEqual(@as(usize, 0), state.preview.delete_count);
    try std.testing.expectError(error.NothingToDelete, state.requestConfirm());
    try std.testing.expectError(error.NothingToDelete, state.buildSubmitPayload());

    // Seed 4 discs: 1 equipped, 1 locked, 1 trashed idle, 1 untrashed unlocked idle.
    var arena_state: std.heap.ArenaAllocator = .init(a);
    defer arena_state.deinit();
    const spec: game.Admin.DiscSpec = .{
        .id = 31041,
        .level = 15,
        .star = 5,
        .properties = &.{.{ .key = 11103, .base_value = 550, .add_value = 1 }},
    };
    var dirty = false;
    _ = try game.Admin.apply(arena_state.allocator(), &assets, .{ .player = &player, .allocator = a, .needs_save = &dirty }, .{
        .uid = 7,
        .operation = .{ .discs = &.{ spec, spec, spec, spec } },
    });
    player.avatars.items[0].equipment.at(.one).* = .fromUid(player.equipment.items[0].uid);
    player.equipment.items[1].locked = true;
    player.equipment.items[2].trashed = true;

    var populated_view = try core.PlayerView.init(a, &player);
    defer populated_view.deinit(a);

    // Mode 1: trashed -> deletes only 1 disc.
    state.syncFromView(&populated_view);
    try std.testing.expectEqual(DiscCleanup.Mode.trashed, state.mode);
    try std.testing.expectEqual(@as(usize, 4), state.preview.total);
    try std.testing.expectEqual(@as(usize, 1), state.preview.delete_count);
    try std.testing.expectEqual(@as(usize, 1), state.preview.equipped_kept);
    try std.testing.expectEqual(@as(usize, 1), state.preview.locked_kept);
    try std.testing.expectEqual(@as(usize, 1), state.preview.other_kept);
    try std.testing.expect(state.canCleanup());
    try state.requestConfirm();
    try std.testing.expect(state.confirm_open);

    // Toggle to Mode 2: unequipped_unlocked -> deletes 2 discs live.
    state.toggleMode(&populated_view);
    try std.testing.expectEqual(DiscCleanup.Mode.unequipped_unlocked, state.mode);
    try std.testing.expectEqual(@as(usize, 2), state.preview.delete_count);
    try std.testing.expectEqual(@as(usize, 0), state.preview.other_kept);

    const payload = try state.buildSubmitPayload();
    try std.testing.expectEqual(@as(u32, 7), payload.uid);
    try std.testing.expectEqual(DiscCleanup.Mode.unequipped_unlocked, payload.mode);

    // In-flight guard blocks duplicate confirm/submit until completed.
    state.markSubmitted();
    try std.testing.expect(!state.confirm_open and state.in_flight and !state.canCleanup());
    try std.testing.expectError(error.OperationInFlight, state.requestConfirm());
    try std.testing.expectError(error.OperationInFlight, state.buildSubmitPayload());

    // After cleanup completes against empty view, confirm stays closed and delete_count == 0.
    state.markCompleted(&empty_view);
    try std.testing.expect(!state.in_flight and !state.canCleanup());
    try std.testing.expectEqual(@as(usize, 0), state.preview.delete_count);
}

test "slot-5 elemental grouping maps every external templates.bin slot-5 main stat bidirectionally" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var dir = try std.Io.Dir.cwd().openDir(io, "assets/phlegon", .{});
    defer dir.close(io);
    var catalog = try Assets.TemplateBin.loadGuiCatalog(a, io, dir);
    defer catalog.deinit();

    const grouping = try Slot5Grouping.fromCatalog(&catalog);
    const rule = catalog.findEquipmentSlotRule(4, 5).?;
    const pool = catalog.equipmentPropertyPool(rule.main_pool_id);

    // Every single property in the external slot-5 main pool is represented with zero omissions.
    try std.testing.expectEqual(pool.len, grouping.directEntries().len + grouping.elementEntries().len);
    try std.testing.expectEqual(@as(usize, 4), grouping.directEntries().len);
    try std.testing.expectEqual(@as(usize, 6), grouping.elementEntries().len);

    // Bidirectional round-trip across every pool entry (including Wind DMG 32303) and Disc.Normal.build.
    var props: [5]game.Player.Equipment.Property = undefined;
    for (pool) |row| {
        const hit = grouping.classify(row.property_id) orelse return error.MissingSlot5Key;
        const resolved = grouping.resolveKey(hit.category, hit.element_index orelse 0) orelse return error.ReverseMappingFailed;
        try std.testing.expectEqual(row.property_id, resolved);

        const draft: Disc.Normal = .{ .suit = 31000, .slot = 5, .main = resolved };
        const built = try draft.build(&props);
        try std.testing.expectEqual(row.property_id, built.properties[0].key);
    }

    // Wind DMG 32303 is grouped under .elemental_dmg; non-slot-5 stats return null.
    const wind = grouping.classify(32303).?;
    try std.testing.expectEqual(Slot5Grouping.Category.elemental_dmg, wind.category);
    try std.testing.expect(wind.element_index != null);
    try std.testing.expect(grouping.classify(11103) == null);
    try std.testing.expect(grouping.classify(20103) == null);

    // Selector remembers last sub-element across direct/elemental switches.
    var selector = Slot5Selector.init(&grouping, 31703); // Ice DMG
    try std.testing.expect(selector.expanded);
    try std.testing.expectEqual(@as(?u32, 31703), selector.activeMainKey(&grouping));

    try std.testing.expectEqual(@as(u32, 23103), try selector.selectCategory(&grouping, .{ .direct = 23103 }));
    try std.testing.expect(!selector.expanded);
    try std.testing.expectEqual(@as(?u32, 23103), selector.activeMainKey(&grouping));

    try std.testing.expectEqual(@as(u32, 31703), try selector.selectCategory(&grouping, .elemental_dmg));
    try std.testing.expect(selector.expanded);

    try std.testing.expectEqual(@as(u32, 32303), try selector.selectElement(&grouping, 32303));
    try std.testing.expectEqual(@as(?u32, 32303), selector.activeMainKey(&grouping));
    try std.testing.expectError(error.UnknownElementKey, selector.selectElement(&grouping, 11102));

    // Dynamic extensibility: a synthetic future templates.bin element (32403) is auto-grouped without code changes.
    const synth_rules = [_]Assets.EquipmentSlotRule{
        .{ .id = 405, .rarity = 4, .slot = 5, .main_pool_id = 405, .sub_pool_id = 4000, .upgrade_step = 3, .max_level = 15 },
    };
    const synth_pools = [_]Assets.EquipmentPropertyPool{
        .{ .id = 1, .pool_id = 405, .weight = 1, .property_id = 12102, .base_value = 750 },
        .{ .id = 2, .pool_id = 405, .weight = 2, .property_id = 31503, .base_value = 750 },
        .{ .id = 3, .pool_id = 405, .weight = 3, .property_id = 32403, .base_value = 750 },
    };
    const synth_grouping = try Slot5Grouping.fromTables(&synth_pools, &synth_rules);
    try std.testing.expectEqual(@as(usize, 1), synth_grouping.directEntries().len);
    try std.testing.expectEqual(@as(usize, 2), synth_grouping.elementEntries().len);
    const future_hit = synth_grouping.classify(32403).?;
    try std.testing.expectEqual(Slot5Grouping.Category.elemental_dmg, future_hit.category);
    var label_buf: [32]u8 = undefined;
    try std.testing.expectEqualStrings("属性 #32403", synth_grouping.elementEntries()[future_hit.element_index.?].formatShortLabel(&label_buf, false));
    try std.testing.expectEqualStrings("Element #32403", synth_grouping.elementEntries()[future_hit.element_index.?].formatShortLabel(&label_buf, true));
}
