// SPDX-License-Identifier: AGPL-3.0-only

//! Zero-draw pure Zig state controller for Boss practice overrides.
//! Decoupled from native.zig; consumes read-only external template catalog data
//! and produces validated `game.Hadal.PracticeOverride` payloads.

const std = @import("std");
const game = @import("game");
const i18n = @import("i18n.zig");

const State = @This();
const Assets = game.Assets;
const GuiCatalog = Assets.TemplateBin.GuiCatalog;
const Hadal = game.Hadal;

pub const max_recent: usize = 5;

pub const GroupFilter = enum {
    all,
    trial,
    extreme,
};

pub const StageEntry = struct {
    zone_id: u32,
    display_zone_id: u32,
    layer_id: u32,
    layer_index: u32,
    group_id: u32,
    room_id: u32,
    name_key: []const u8,
    buff_ids: []const u32,

    pub fn isTrial(self: StageEntry) bool {
        return self.group_id == 1001;
    }

    pub fn isExtreme(self: StageEntry) bool {
        return self.group_id == 1002;
    }

    /// Resolves the localized Boss stage label with deterministic fallback:
    /// exact TextMap key -> OfficialName_/BriefName_ normalized key -> raw key -> zone/layer fallback.
    pub fn resolveName(self: StageEntry, catalog: *const GuiCatalog, locale: Assets.Locale, buf: []u8) [:0]const u8 {
        if (resolveTextKey(catalog, self.name_key, locale)) |resolved| {
            return i18n.bufPrintTruncateZ(buf, "{s}", .{resolved});
        }
        if (self.name_key.len != 0) {
            return i18n.bufPrintTruncateZ(buf, "{s}", .{self.name_key});
        }
        return switch (locale) {
            .zh_cn => i18n.bufPrintTruncateZ(buf, "期号 {d} · 第 {d} 层", .{ self.display_zone_id, self.layer_index }),
            .en => i18n.bufPrintTruncateZ(buf, "Zone {d} · Stage {d}", .{ self.display_zone_id, self.layer_index }),
        };
    }

    pub fn allowsBuff(self: StageEntry, buff_id: u32) bool {
        if (buff_id == 0) return true;
        return std.mem.findScalar(u32, self.buff_ids, buff_id) != null;
    }
};

pub const RecentEntry = struct {
    zone_id: u32,
    layer_index: u32,
    layer_item_id: u32 = 0,

    pub fn eql(a: RecentEntry, b: RecentEntry) bool {
        return a.zone_id == b.zone_id and a.layer_index == b.layer_index and a.layer_item_id == b.layer_item_id;
    }
};

pub const RecentList = struct {
    items: [max_recent]RecentEntry = undefined,
    len: usize = 0,

    pub fn slice(self: *const RecentList) []const RecentEntry {
        return self.items[0..self.len];
    }

    /// Inserts or promotes `entry` to the front without duplicating existing tuples.
    pub fn record(self: *RecentList, entry: RecentEntry) void {
        if (entry.zone_id == 0 or entry.layer_index == 0) return;
        for (self.items[0..self.len], 0..) |existing, i| {
            if (existing.eql(entry)) {
                var pos = i;
                while (pos > 0) : (pos -= 1) {
                    self.items[pos] = self.items[pos - 1];
                }
                self.items[0] = entry;
                return;
            }
        }
        const next_len = @min(self.len + 1, max_recent);
        var pos = next_len - 1;
        while (pos > 0) : (pos -= 1) {
            self.items[pos] = self.items[pos - 1];
        }
        self.items[0] = entry;
        self.len = next_len;
    }

    pub fn remove(self: *RecentList, index: usize) bool {
        if (index >= self.len) return false;
        var pos = index;
        while (pos + 1 < self.len) : (pos += 1) {
            self.items[pos] = self.items[pos + 1];
        }
        self.len -= 1;
        return true;
    }

    pub fn clear(self: *RecentList) void {
        self.len = 0;
    }
};

stages: []StageEntry = &.{},
filtered: []usize = &.{},
filtered_len: usize = 0,
group_filter: GroupFilter = .all,
search: [96:0]u8 = @splat(0),
selected_stage: ?usize = null,
selected_buff_id: u32 = 0,
recent: RecentList = .{},

pub fn deinit(self: *State, allocator: std.mem.Allocator) void {
    allocator.free(self.stages);
    allocator.free(self.filtered);
    self.stages = &.{};
    self.filtered = &.{};
    self.filtered_len = 0;
    self.selected_stage = null;
    self.selected_buff_id = 0;
}

pub fn loadCatalog(self: *State, allocator: std.mem.Allocator, catalog: *const GuiCatalog) !void {
    const prev_key: ?struct { zone_id: u32, layer_index: u32 } = if (self.selectedStage()) |st|
        .{ .zone_id = st.zone_id, .layer_index = st.layer_index }
    else
        null;
    const prev_buff = self.selected_buff_id;

    var built: std.ArrayList(StageEntry) = .empty;
    errdefer built.deinit(allocator);

    for (catalog.zone_layers) |layer| {
        if ((layer.group_id != 1001 and layer.group_id != 1002) or layer.sub_layer_index != 0) continue;
        const info = findLayerInfo(catalog.layer_infos, layer.layer_id) orelse continue;
        if (info.layer_room_ids.len == 0) continue;
        const room_id = info.layer_room_ids[0];
        const buff_ids: []const u32 = if (catalog.findHadalRoomBuff(room_id)) |rb| rb.buff_ids else &.{};
        try built.append(allocator, .{
            .zone_id = layer.zone_id,
            .display_zone_id = Hadal.displayZoneId(layer.zone_id),
            .layer_id = layer.layer_id,
            .layer_index = layer.layer_index,
            .group_id = layer.group_id,
            .room_id = room_id,
            .name_key = layer.name,
            .buff_ids = buff_ids,
        });
    }

    std.mem.sort(StageEntry, built.items, {}, struct {
        fn lessThan(_: void, a: StageEntry, b: StageEntry) bool {
            if (a.zone_id != b.zone_id) return a.zone_id > b.zone_id;
            return a.layer_index < b.layer_index;
        }
    }.lessThan);

    const new_filtered = try allocator.alloc(usize, built.items.len);
    errdefer allocator.free(new_filtered);
    const new_stages = try built.toOwnedSlice(allocator);

    allocator.free(self.stages);
    allocator.free(self.filtered);
    self.stages = new_stages;
    self.filtered = new_filtered;
    self.filtered_len = 0;
    self.selected_stage = null;
    self.selected_buff_id = 0;

    if (prev_key) |key| {
        if (self.findStageIndex(key.zone_id, key.layer_index)) |idx| {
            self.selected_stage = idx;
            self.selected_buff_id = if (self.stages[idx].allowsBuff(prev_buff)) prev_buff else 0;
        }
    }
    self.refreshFilter(catalog);
}

pub fn setGroupFilter(self: *State, catalog: *const GuiCatalog, filter: GroupFilter) void {
    self.group_filter = filter;
    self.refreshFilter(catalog);
}

pub fn setSearch(self: *State, catalog: *const GuiCatalog, query: []const u8) void {
    _ = i18n.bufPrintTruncateZ(&self.search, "{s}", .{query});
    self.refreshFilter(catalog);
}

pub fn searchSlice(self: *const State) []const u8 {
    return std.mem.sliceTo(&self.search, 0);
}

pub fn refreshFilter(self: *State, catalog: *const GuiCatalog) void {
    const query = std.mem.trim(u8, self.searchSlice(), " \t\r\n");
    var count: usize = 0;
    for (self.stages, 0..) |stage, idx| {
        switch (self.group_filter) {
            .all => {},
            .trial => if (!stage.isTrial()) continue,
            .extreme => if (!stage.isExtreme()) continue,
        }
        if (query.len != 0 and !matchesSearch(stage, catalog, query)) continue;
        self.filtered[count] = idx;
        count += 1;
    }
    self.filtered_len = count;
}

pub fn filteredIndices(self: *const State) []const usize {
    return self.filtered[0..self.filtered_len];
}

pub fn findStageIndex(self: *const State, zone_id: u32, layer_index: u32) ?usize {
    for (self.stages, 0..) |st, i| {
        if (st.zone_id == zone_id and st.layer_index == layer_index) return i;
    }
    return null;
}

pub fn selectedStage(self: *const State) ?StageEntry {
    const idx = self.selected_stage orelse return null;
    if (idx >= self.stages.len) return null;
    return self.stages[idx];
}

pub fn availableBuffs(self: *const State) []const u32 {
    const st = self.selectedStage() orelse return &.{};
    return st.buff_ids;
}

pub fn isBuffAllowedForSelected(self: *const State, buff_id: u32) bool {
    const st = self.selectedStage() orelse return false;
    return st.allowsBuff(buff_id);
}

pub fn selectStageIndex(self: *State, stage_index: usize) error{InvalidStageIndex}!void {
    if (stage_index >= self.stages.len) return error.InvalidStageIndex;
    self.selected_stage = stage_index;
    if (!self.stages[stage_index].allowsBuff(self.selected_buff_id)) {
        self.selected_buff_id = 0;
    }
}

pub fn selectStageByKey(self: *State, zone_id: u32, layer_index: u32) error{StageNotFound}!void {
    const idx = self.findStageIndex(zone_id, layer_index) orelse return error.StageNotFound;
    self.selected_stage = idx;
    if (!self.stages[idx].allowsBuff(self.selected_buff_id)) {
        self.selected_buff_id = 0;
    }
}

pub fn selectBuff(self: *State, buff_id: u32) error{ NoStageSelected, InvalidPracticeBuff }!void {
    const st = self.selectedStage() orelse return error.NoStageSelected;
    if (!st.allowsBuff(buff_id)) return error.InvalidPracticeBuff;
    self.selected_buff_id = buff_id;
}

pub fn clearSelection(self: *State) void {
    self.selected_stage = null;
    self.selected_buff_id = 0;
}

pub fn syncFromServerOverride(self: *State, override: Hadal.PracticeOverride) void {
    switch (override) {
        .none => self.clearSelection(),
        .target => |target| {
            if (self.findStageIndex(target.zone_id, target.layer_index)) |idx| {
                self.selected_stage = idx;
                self.selected_buff_id = if (self.stages[idx].allowsBuff(target.layer_item_id)) target.layer_item_id else 0;
            } else {
                self.clearSelection();
            }
        },
    }
}

pub fn applyRecent(self: *State, index: usize) error{ InvalidRecentIndex, StageNotFound }!void {
    if (index >= self.recent.len) return error.InvalidRecentIndex;
    const entry = self.recent.items[index];
    const idx = self.findStageIndex(entry.zone_id, entry.layer_index) orelse return error.StageNotFound;
    self.selected_stage = idx;
    self.selected_buff_id = if (self.stages[idx].allowsBuff(entry.layer_item_id)) entry.layer_item_id else 0;
}

pub fn buildDisablePayload() Hadal.PracticeOverride {
    return .none;
}

pub fn buildApplyPayload(self: *const State) error{ NoStageSelected, InvalidPracticeBuff }!Hadal.PracticeOverride {
    const st = self.selectedStage() orelse return error.NoStageSelected;
    if (!st.allowsBuff(self.selected_buff_id)) return error.InvalidPracticeBuff;
    return .{ .target = .{
        .zone_id = st.zone_id,
        .layer_index = st.layer_index,
        .layer_item_id = self.selected_buff_id,
    } };
}

/// Records a server-confirmed practice target into the recent LRU cache.
pub fn commitApplied(self: *State, confirmed: Hadal.PracticeOverride) void {
    switch (confirmed) {
        .none => {},
        .target => |target| self.recent.record(.{
            .zone_id = target.zone_id,
            .layer_index = target.layer_index,
            .layer_item_id = target.layer_item_id,
        }),
    }
}

pub fn isDirtyAgainst(self: *const State, active: Hadal.PracticeOverride) bool {
    const st = self.selectedStage() orelse return active != .none;
    return switch (active) {
        .none => true,
        .target => |t| t.zone_id != st.zone_id or t.layer_index != st.layer_index or t.layer_item_id != self.selected_buff_id,
    };
}

pub fn resolveBuffTitle(catalog: *const GuiCatalog, buff_id: u32, locale: Assets.Locale, buf: []u8) [:0]const u8 {
    if (buff_id == 0) {
        return switch (locale) {
            .zh_cn => i18n.bufPrintTruncateZ(buf, "无额外词条", .{}),
            .en => i18n.bufPrintTruncateZ(buf, "No extra buff", .{}),
        };
    }
    if (catalog.findHadalBuff(buff_id)) |meta| {
        if (catalog.resolveText(meta.title_key, locale)) |title| {
            return i18n.bufPrintTruncateZ(buf, "{s}", .{title});
        }
    }
    return i18n.bufPrintTruncateZ(buf, "Buff #{d}", .{buff_id});
}

fn findLayerInfo(rows: []const Assets.LayerInfo, layer_id: u32) ?*const Assets.LayerInfo {
    const idx = std.sort.binarySearch(Assets.LayerInfo, rows, layer_id, struct {
        fn cmp(target: u32, item: Assets.LayerInfo) std.math.Order {
            return std.math.order(target, item.layer_id);
        }
    }.cmp) orelse return null;
    return &rows[idx];
}

pub fn resolveTextKey(catalog: *const GuiCatalog, key: []const u8, locale: Assets.Locale) ?[:0]const u8 {
    if (key.len == 0) return null;
    if (catalog.resolveText(key, locale)) |exact| return exact;
    var alt_buf: [192]u8 = undefined;
    if (std.mem.startsWith(u8, key, "OfficialName_")) {
        const rest = key["OfficialName_".len..];
        const alt = std.fmt.bufPrint(&alt_buf, "BriefName_{s}", .{rest}) catch return null;
        return catalog.resolveText(alt, locale);
    }
    if (std.mem.startsWith(u8, key, "BriefName_")) {
        const rest = key["BriefName_".len..];
        const alt = std.fmt.bufPrint(&alt_buf, "OfficialName_{s}", .{rest}) catch return null;
        return catalog.resolveText(alt, locale);
    }
    return null;
}

fn matchesSearch(stage: StageEntry, catalog: *const GuiCatalog, query: []const u8) bool {
    if (stage.name_key.len != 0 and std.ascii.findIgnoreCase(stage.name_key, query) != null) return true;
    if (resolveTextKey(catalog, stage.name_key, .zh_cn)) |zh| {
        if (std.ascii.findIgnoreCase(zh, query) != null) return true;
    }
    if (resolveTextKey(catalog, stage.name_key, .en)) |en| {
        if (std.ascii.findIgnoreCase(en, query) != null) return true;
    }
    var id_buf: [64]u8 = undefined;
    const meta = std.fmt.bufPrint(&id_buf, "{d} {d} L{d} 第{d}层", .{
        stage.zone_id,
        stage.display_zone_id,
        stage.layer_index,
        stage.layer_index,
    }) catch return false;
    return std.ascii.findIgnoreCase(meta, query) != null;
}

test "boss practice filters by trial/extreme, searches by name or period, and validates against live assets" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var dir = try std.Io.Dir.cwd().openDir(io, "assets/phlegon", .{});
    defer dir.close(io);
    var catalog = try Assets.TemplateBin.loadGuiCatalog(a, io, dir);
    defer catalog.deinit();
    var assets = try Assets.load(a, io, dir);
    defer assets.deinit();

    var state: State = .{};
    defer state.deinit(a);
    try state.loadCatalog(a, &catalog);

    // Every Deadly Assault layer across groups 1001 and 1002 is indexed and passes backend validation.
    try std.testing.expectEqual(@as(usize, 202), state.stages.len);
    try std.testing.expectEqual(state.stages.len, state.filteredIndices().len);
    for (state.stages) |st| {
        try Hadal.validatePracticeOverride(.{ .target = .{
            .zone_id = st.zone_id,
            .layer_index = st.layer_index,
            .layer_item_id = 0,
        } }, &assets);
        if (st.buff_ids.len > 0) {
            try Hadal.validatePracticeOverride(.{ .target = .{
                .zone_id = st.zone_id,
                .layer_index = st.layer_index,
                .layer_item_id = st.buff_ids[0],
            } }, &assets);
        }
    }

    // Group filtering partitions all stages into Trial (1001) and Extreme (1002).
    state.setGroupFilter(&catalog, .trial);
    const trial_count = state.filteredIndices().len;
    try std.testing.expect(trial_count > 0);
    for (state.filteredIndices()) |idx| try std.testing.expect(state.stages[idx].isTrial());

    state.setGroupFilter(&catalog, .extreme);
    const extreme_count = state.filteredIndices().len;
    try std.testing.expect(extreme_count > 0);
    for (state.filteredIndices()) |idx| try std.testing.expect(state.stages[idx].isExtreme());
    try std.testing.expectEqual(state.stages.len, trial_count + extreme_count);

    // Search by Chinese name, English name (case-insensitive), 7-digit zone_id, and 6-digit display zone_id.
    state.setGroupFilter(&catalog, .all);
    state.setSearch(&catalog, "亵渎者");
    try std.testing.expect(state.filteredIndices().len > 0);
    var found_defiler_6905411 = false;
    for (state.filteredIndices()) |idx| {
        if (state.stages[idx].zone_id == 6905411 and state.stages[idx].layer_index == 1) found_defiler_6905411 = true;
    }
    try std.testing.expect(found_defiler_6905411);

    state.setSearch(&catalog, "defiler");
    try std.testing.expect(state.filteredIndices().len > 0);

    state.setSearch(&catalog, "690541");
    try std.testing.expect(state.filteredIndices().len >= 3);

    state.setSearch(&catalog, "6905411");
    try std.testing.expect(state.filteredIndices().len >= 3);
    for (state.filteredIndices()) |idx| try std.testing.expectEqual(@as(u32, 6905411), state.stages[idx].zone_id);

    // Fallback boss name and buff title formatting are valid UTF-8 and NUL-terminated.
    var name_buf: [96]u8 = undefined;
    try state.selectStageByKey(6905411, 1);
    const st = state.selectedStage().?;
    try std.testing.expect(std.mem.indexOf(u8, st.resolveName(&catalog, .zh_cn, &name_buf), "亵渎者") != null);
    try std.testing.expectEqualStrings("The Defiler", st.resolveName(&catalog, .en, &name_buf));
    try std.testing.expectEqualStrings("风颂", resolveBuffTitle(&catalog, 69015401, .zh_cn, &name_buf));
    try std.testing.expectEqualStrings("No extra buff", resolveBuffTitle(&catalog, 0, .en, &name_buf));
    try std.testing.expectEqualStrings("Buff #99999999", resolveBuffTitle(&catalog, 99999999, .en, &name_buf));

    const empty_name_stage: StageEntry = .{
        .zone_id = 6905411,
        .display_zone_id = 690541,
        .layer_id = 1,
        .layer_index = 2,
        .group_id = 1001,
        .room_id = 1,
        .name_key = "",
        .buff_ids = &.{},
    };
    try std.testing.expectEqualStrings("期号 690541 · 第 2 层", empty_name_stage.resolveName(&catalog, .zh_cn, &name_buf));
    try std.testing.expectEqualStrings("Zone 690541 · Stage 2", empty_name_stage.resolveName(&catalog, .en, &name_buf));
}

test "boss practice enforces room buff whitelist coupling, LRU recent 5, and hot-switch payload guards" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var dir = try std.Io.Dir.cwd().openDir(io, "assets/phlegon", .{});
    defer dir.close(io);
    var catalog = try Assets.TemplateBin.loadGuiCatalog(a, io, dir);
    defer catalog.deinit();

    var state: State = .{};
    defer state.deinit(a);
    try state.loadCatalog(a, &catalog);

    // No stage selected -> cannot select buff or build apply payload.
    try std.testing.expectError(error.NoStageSelected, state.selectBuff(69015401));
    try std.testing.expectError(error.NoStageSelected, state.buildApplyPayload());
    try std.testing.expectEqual(Hadal.PracticeOverride.none, buildDisablePayload());
    try std.testing.expect(!state.isDirtyAgainst(.none));

    // Select 6905411 L1 and pick a whitelisted buff; reject a foreign buff without mutating state.
    try state.selectStageByKey(6905411, 1);
    try std.testing.expect(state.availableBuffs().len > 0);
    const buff_541 = state.availableBuffs()[0];
    try state.selectBuff(buff_541);
    try std.testing.expectEqual(buff_541, state.selected_buff_id);
    try std.testing.expectError(error.InvalidPracticeBuff, state.selectBuff(99999999));
    try std.testing.expectEqual(buff_541, state.selected_buff_id);

    // Switching to another layer in the same period that shares the same buff preserves it.
    try state.selectStageByKey(6905411, 2);
    if (state.selectedStage().?.allowsBuff(buff_541)) {
        try std.testing.expectEqual(buff_541, state.selected_buff_id);
    }

    // Switching to a different period whose room whitelist does NOT include buff_541 resets buff to 0.
    try state.selectStageByKey(69001, 1);
    try std.testing.expect(!state.selectedStage().?.allowsBuff(buff_541));
    try std.testing.expectEqual(@as(u32, 0), state.selected_buff_id);

    // Build payload and commitApplied populates deduplicated 5-slot LRU recent list.
    try state.selectStageByKey(6905411, 1);
    try state.selectBuff(buff_541);
    const payload = try state.buildApplyPayload();
    try std.testing.expect(state.isDirtyAgainst(.none));
    try std.testing.expect(!state.isDirtyAgainst(payload));
    // Unconfirmed build must not mutate recent list yet.
    try std.testing.expectEqual(@as(usize, 0), state.recent.slice().len);

    state.commitApplied(payload);
    try std.testing.expectEqual(@as(usize, 1), state.recent.slice().len);
    try std.testing.expectEqual(@as(u32, 6905411), state.recent.slice()[0].zone_id);
    try std.testing.expectEqual(buff_541, state.recent.slice()[0].layer_item_id);

    // Fill 5 more unique entries -> oldest evicted, length capped at 5.
    const extras = [_]RecentEntry{
        .{ .zone_id = 69001, .layer_index = 1, .layer_item_id = 0 },
        .{ .zone_id = 69001, .layer_index = 2, .layer_item_id = 0 },
        .{ .zone_id = 69002, .layer_index = 1, .layer_item_id = 0 },
        .{ .zone_id = 69002, .layer_index = 2, .layer_item_id = 0 },
        .{ .zone_id = 69003, .layer_index = 1, .layer_item_id = 0 },
    };
    for (extras) |entry| state.recent.record(entry);
    try std.testing.expectEqual(max_recent, state.recent.slice().len);
    try std.testing.expectEqual(@as(u32, 69003), state.recent.slice()[0].zone_id);
    try std.testing.expectEqual(@as(u32, 69001), state.recent.slice()[4].zone_id);
    try std.testing.expectEqual(@as(u32, 1), state.recent.slice()[4].layer_index);

    // Re-recording an existing entry promotes it to index 0 without duplicating.
    state.recent.record(.{ .zone_id = 69001, .layer_index = 2, .layer_item_id = 0 });
    try std.testing.expectEqual(max_recent, state.recent.slice().len);
    try std.testing.expectEqual(@as(u32, 69001), state.recent.slice()[0].zone_id);
    try std.testing.expectEqual(@as(u32, 2), state.recent.slice()[0].layer_index);

    // Applying a recent entry with an invalid/stale buff safely clamps buff to 0.
    state.recent.record(.{ .zone_id = 6905411, .layer_index = 1, .layer_item_id = 12345678 });
    try state.applyRecent(0);
    try std.testing.expectEqual(@as(u32, 6905411), state.selectedStage().?.zone_id);
    try std.testing.expectEqual(@as(u32, 0), state.selected_buff_id);

    // Server override synchronization mirrors `.none` and `.target`.
    state.syncFromServerOverride(.{ .target = .{ .zone_id = 6905411, .layer_index = 1, .layer_item_id = buff_541 } });
    try std.testing.expectEqual(buff_541, state.selected_buff_id);
    state.syncFromServerOverride(.none);
    try std.testing.expect(state.selectedStage() == null);
    try std.testing.expectEqual(@as(u32, 0), state.selected_buff_id);
}

fn loadCatalogWithFailures(allocator: std.mem.Allocator, catalog: *const GuiCatalog) !void {
    var state: State = .{};
    defer state.deinit(allocator);
    try state.loadCatalog(allocator, catalog);
    try std.testing.expect(state.stages.len > 0);
}

test "boss practice loadCatalog leaks zero memory across allocation failures" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var dir = try std.Io.Dir.cwd().openDir(io, "assets/phlegon", .{});
    defer dir.close(io);
    var catalog = try Assets.TemplateBin.loadGuiCatalog(a, io, dir);
    defer catalog.deinit();

    try std.testing.checkAllAllocationFailures(a, loadCatalogWithFailures, .{&catalog});
}
