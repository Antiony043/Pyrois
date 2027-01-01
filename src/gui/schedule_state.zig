// SPDX-License-Identifier: AGPL-3.0-only

//! Zero-draw pure Zig state controller for global Deadly Assault and Shiyu
//! Defense schedule editing. Decoupled from native.zig; validates shorthand
//! inputs against loaded rotation metadata and emits Host.submitSchedule deltas.

const std = @import("std");
const core = @import("phaethon");
const game = @import("game");
const i18n = @import("i18n.zig");
const BossPracticeState = @import("boss_practice_state.zig");

const State = @This();
const Hadal = game.Hadal;

pub const assault_count: usize = core.schedule_nodes.len;
pub const shiyu_count: usize = core.shiyu_schedule_nodes.len;
pub const total_rows: usize = assault_count + shiyu_count;
pub const max_shiyu_picker_items: usize = 15;

pub const RowKind = enum {
    assault_trial,
    assault_extreme,
    shiyu_critical,
};

pub const ValidationIssue = enum {
    none,
    empty,
    unknown_zone,
    wrong_group,
    no_extreme_for_period,
    unsupported_shiyu_format,
};

pub const DisabledReason = enum {
    server_offline,
    in_flight,
    no_changes,
    validation_error,

    pub fn message(reason: DisabledReason) [:0]const u8 {
        return switch (reason) {
            .server_offline => i18n.tr("请先启动服务器后再保存日程", "Start the server before saving schedule changes"),
            .in_flight => i18n.tr("日程正在提交，请稍候", "Schedule update is in progress"),
            .no_changes => i18n.tr("当前没有未保存的日程变更", "No unsaved schedule changes"),
            .validation_error => i18n.tr("请先修正无效的期号输入", "Fix invalid rotation IDs before saving"),
        };
    }
};

pub const RowState = struct {
    kind: RowKind,
    entrance_id: u32,
    saved_zone_id: u32,
    draft_input: u32,
    resolved_zone_id: ?u32,
    dirty: bool = false,
    issue: ValidationIssue = .none,
    search: [96:0]u8 = @splat(0),
};

rows: [total_rows]RowState = undefined,

fn rowKindForAssaultIndex(index: usize) RowKind {
    const entrance_id = core.schedule_nodes[index].entrance.id;
    return if (Hadal.entranceGroup(entrance_id) == 1002) .assault_extreme else .assault_trial;
}

fn displayInput(kind: RowKind, zone_id: u32) u32 {
    return switch (kind) {
        .assault_trial, .assault_extreme => Hadal.displayZoneId(zone_id),
        .shiyu_critical => zone_id,
    };
}

pub fn init() State {
    var self: State = undefined;
    inline for (0..assault_count) |i| {
        const node = core.schedule_nodes[i];
        const kind = rowKindForAssaultIndex(i);
        const zone = node.entrance.zone;
        self.rows[i] = .{
            .kind = kind,
            .entrance_id = node.entrance.id,
            .saved_zone_id = zone,
            .draft_input = displayInput(kind, zone),
            .resolved_zone_id = zone,
        };
    }
    inline for (0..shiyu_count) |j| {
        const node = core.shiyu_schedule_nodes[j];
        const zone = node.entrance.zone;
        self.rows[assault_count + j] = .{
            .kind = .shiyu_critical,
            .entrance_id = node.entrance.id,
            .saved_zone_id = zone,
            .draft_input = zone,
            .resolved_zone_id = zone,
        };
    }
    return self;
}

fn evaluateRow(
    row: *RowState,
    rotations: []const game.Assets.Rotation,
    shiyu_rotations: []const game.Assets.Rotation,
) void {
    if (row.draft_input == 0) {
        row.resolved_zone_id = null;
        row.issue = .empty;
        row.dirty = true;
        return;
    }
    switch (row.kind) {
        .assault_trial, .assault_extreme => switch (Hadal.resolveRotation(rotations, row.entrance_id, row.draft_input)) {
            .exact => |z| {
                row.resolved_zone_id = z;
                row.issue = .none;
            },
            .completed_seven_digit => |z| {
                row.resolved_zone_id = z;
                row.issue = .none;
            },
            .mapped_extreme => |z| {
                row.resolved_zone_id = z;
                row.issue = .none;
            },
            .wrong_group => {
                row.resolved_zone_id = null;
                row.issue = .wrong_group;
            },
            .no_extreme_for_period => {
                row.resolved_zone_id = null;
                row.issue = .no_extreme_for_period;
            },
            .unknown_zone => {
                row.resolved_zone_id = null;
                row.issue = .unknown_zone;
            },
        },
        .shiyu_critical => switch (Hadal.resolveShiyuRotation(shiyu_rotations, rotations, row.entrance_id, row.draft_input)) {
            .exact => |z| if (isFiveStageShiyu(shiyu_rotations, z)) {
                row.resolved_zone_id = z;
                row.issue = .none;
            } else {
                row.resolved_zone_id = null;
                row.issue = .unsupported_shiyu_format;
            },
            .completed_shorthand => |z| if (isFiveStageShiyu(shiyu_rotations, z)) {
                row.resolved_zone_id = z;
                row.issue = .none;
            } else {
                row.resolved_zone_id = null;
                row.issue = .unsupported_shiyu_format;
            },
            .wrong_group => {
                row.resolved_zone_id = null;
                row.issue = .wrong_group;
            },
            .unknown_zone => {
                row.resolved_zone_id = null;
                row.issue = .unknown_zone;
            },
        },
    }
    row.dirty = if (row.resolved_zone_id) |resolved| resolved != row.saved_zone_id else true;
}

pub fn isFiveStageShiyu(shiyu_rotations: []const game.Assets.Rotation, zone_id: u32) bool {
    for (shiyu_rotations) |r| {
        if (r.zone_id == zone_id) return r.group_id == 301;
    }
    return false;
}

pub fn syncFromSnapshot(
    self: *State,
    snapshot: core.Snapshot,
    rotations: []const game.Assets.Rotation,
    shiyu_rotations: []const game.Assets.Rotation,
) void {
    inline for (0..assault_count) |i| {
        const saved = snapshot.schedule_zones[i];
        var row = &self.rows[i];
        row.saved_zone_id = saved;
        if (!row.dirty) {
            row.draft_input = displayInput(row.kind, saved);
            row.resolved_zone_id = saved;
            row.issue = .none;
            if (rotations.len != 0) evaluateRow(row, rotations, shiyu_rotations);
        } else {
            evaluateRow(row, rotations, shiyu_rotations);
        }
    }
    inline for (0..shiyu_count) |j| {
        const saved = snapshot.shiyu_zones[j];
        var row = &self.rows[assault_count + j];
        row.saved_zone_id = saved;
        if (!row.dirty) {
            row.draft_input = saved;
            row.resolved_zone_id = saved;
            row.issue = .none;
            if (shiyu_rotations.len != 0 or rotations.len != 0) evaluateRow(row, rotations, shiyu_rotations);
        } else {
            evaluateRow(row, rotations, shiyu_rotations);
        }
    }
}

pub fn setDraft(
    self: *State,
    index: usize,
    input_id: u32,
    rotations: []const game.Assets.Rotation,
    shiyu_rotations: []const game.Assets.Rotation,
) void {
    if (index >= total_rows) return;
    var row = &self.rows[index];
    row.draft_input = input_id;
    evaluateRow(row, rotations, shiyu_rotations);
}

pub fn resetDraft(
    self: *State,
    rotations: []const game.Assets.Rotation,
    shiyu_rotations: []const game.Assets.Rotation,
) void {
    for (&self.rows) |*row| {
        row.draft_input = displayInput(row.kind, row.saved_zone_id);
        row.resolved_zone_id = row.saved_zone_id;
        row.dirty = false;
        row.issue = .none;
        if (rotations.len != 0 or shiyu_rotations.len != 0) {
            evaluateRow(row, rotations, shiyu_rotations);
        }
    }
}

pub fn hasDirty(self: *const State) bool {
    for (self.rows) |row| {
        if (row.dirty) return true;
    }
    return false;
}

pub fn hasInvalid(self: *const State) bool {
    for (self.rows) |row| {
        if (row.issue != .none) return true;
    }
    return false;
}

pub fn disabledReason(self: *const State, running: bool, in_flight: bool) ?DisabledReason {
    if (!running) return .server_offline;
    if (in_flight) return .in_flight;
    if (self.hasInvalid()) return .validation_error;
    if (!self.hasDirty()) return .no_changes;
    return null;
}

pub fn canSubmit(self: *const State, running: bool, in_flight: bool) bool {
    return self.disabledReason(running, in_flight) == null;
}

pub fn buildSubmitChanges(
    self: *const State,
    out: *[total_rows]Hadal.Change,
) error{ NoChanges, InvalidSchedule }![]const Hadal.Change {
    if (self.hasInvalid()) return error.InvalidSchedule;
    var count: usize = 0;
    for (self.rows) |row| {
        if (!row.dirty) continue;
        const resolved = row.resolved_zone_id orelse return error.InvalidSchedule;
        if (resolved == row.saved_zone_id) continue;
        out[count] = .{ .entrance_id = row.entrance_id, .zone_id = resolved };
        count += 1;
    }
    if (count == 0) return error.NoChanges;
    return out[0..count];
}

pub fn formatShiyuLayerTag(rotation: game.Assets.Rotation, locale: game.Assets.Locale) [:0]const u8 {
    return if (rotation.group_id == 301)
        switch (locale) {
            .zh_cn => "5 层（新制）",
            .en => "5-Stage",
        }
    else switch (locale) {
        .zh_cn => "7 层",
        .en => "7-Stage",
    };
}

/// Collects deduplicated Deadly Assault room buff IDs for a rotation zone from `GuiCatalog`.
pub fn collectZoneBuffIds(
    catalog: *const game.Assets.TemplateBin.GuiCatalog,
    zone_id: u32,
    out: *[6]u32,
) []const u32 {
    const layers = catalog.zoneLayersForZone(zone_id);
    if (layers.len == 0) return out[0..0];
    var len: usize = 0;
    for (layers) |layer| {
        if (layer.sub_layer_index != 0) continue;
        const info_idx = std.sort.binarySearch(game.Assets.LayerInfo, catalog.layer_infos, layer.layer_id, struct {
            fn cmp(target: u32, item: game.Assets.LayerInfo) std.math.Order {
                return std.math.order(target, item.layer_id);
            }
        }.cmp) orelse continue;
        const info = catalog.layer_infos[info_idx];
        for (info.layer_room_ids) |room_id| {
            const rb = catalog.findHadalRoomBuff(room_id) orelse continue;
            for (rb.buff_ids) |bid| {
                if (bid == 0) continue;
                const dup = for (out[0..len]) |ex| {
                    if (ex == bid) break true;
                } else false;
                if (dup) continue;
                if (len < out.len) {
                    out[len] = bid;
                    len += 1;
                }
            }
        }
    }
    return out[0..len];
}

/// Returns Stage-5 (3-room Critical Node) Boss-level enemy names for the 5-stage
/// Shiyu Critical Node periods present in the current client templates.
pub fn formatShiyuStage5BossPreview(zone_id: u32, locale: game.Assets.Locale) [:0]const u8 {
    return switch (zone_id) {
        620681 => switch (locale) {
            .zh_cn => "秽蚀·狛野真斗  /  多佩冈亚·卡芙卡  /  「空域戒戍者」",
            .en => "Miasmic - Komano Manato  /  Doppelganger - Kafka  /  Airspace Sentinel",
        },
        620671 => switch (locale) {
            .zh_cn => "赫由托  /  秽蚀·简  /  秽蚀·多佩冈亚·「变节者」",
            .en => "Haytor  /  Miasmic - Jane  /  Miasmic - The Defector",
        },
        620661 => switch (locale) {
            .zh_cn => "「空域戒戍者」  /  格莱特·蓄能型  /  骇鸟",
            .en => "Airspace Sentinel  /  Greta - Energized  /  Terror Raptor",
        },
        else => "",
    };
}

/// Formats localized Boss names for a Deadly Assault zone (e.g. "Pompey · Butcher · Bringer")
/// from the loaded `GuiCatalog`. Returns an empty string when no Boss layers are found.
pub fn formatZoneBossPreview(
    catalog: *const game.Assets.TemplateBin.GuiCatalog,
    zone_id: u32,
    locale: game.Assets.Locale,
    buf: []u8,
) [:0]const u8 {
    std.debug.assert(buf.len >= 1);
    const layers = catalog.zoneLayersForZone(zone_id);
    if (layers.len == 0) {
        buf[0] = 0;
        return buf[0..0 :0];
    }
    var w: std.Io.Writer = .fixed(buf[0 .. buf.len - 1]);
    var count: usize = 0;
    for (layers) |layer| {
        if (layer.sub_layer_index != 0 or layer.name.len == 0) continue;
        const name: []const u8 = BossPracticeState.resolveTextKey(catalog, layer.name, locale) orelse layer.name;
        if (count > 0) w.writeAll("  /  ") catch break;
        w.writeAll(name) catch break;
        count += 1;
        if (count >= 3) break;
    }
    return i18n.finishTruncateZ(buf, w.end);
}

const test_assault_rotations = [_]game.Assets.Rotation{
    .{ .entrance_id = 9, .group_id = 1001, .zone_id = 6905411, .last_layer = 3 },
    .{ .entrance_id = 9, .group_id = 1001, .zone_id = 6905511, .last_layer = 3 },
    .{ .entrance_id = 16, .group_id = 1002, .zone_id = 690502, .last_layer = 3 },
    .{ .entrance_id = 16, .group_id = 1002, .zone_id = 6905421, .last_layer = 3 },
};

const test_shiyu_rotations = [_]game.Assets.Rotation{
    .{ .entrance_id = 1, .group_id = 201, .zone_id = 62001, .last_layer = 7 },
    .{ .entrance_id = 1, .group_id = 201, .zone_id = 620011, .last_layer = 7 },
    .{ .entrance_id = 1, .group_id = 301, .zone_id = 620661, .last_layer = 5 },
    .{ .entrance_id = 13, .group_id = 301, .zone_id = 620671, .last_layer = 5 },
    .{ .entrance_id = 14, .group_id = 301, .zone_id = 620681, .last_layer = 5 },
};

test "snapshot sync preserves dirty drafts while refreshing clean rows" {
    var state = State.init();
    var snap: core.Snapshot = .{};
    snap.schedule_zones = .{ 6905411, 690502 };
    snap.shiyu_zones = .{620661};
    state.syncFromSnapshot(snap, &test_assault_rotations, &test_shiyu_rotations);
    try std.testing.expect(!state.hasDirty());
    try std.testing.expectEqual(@as(u32, 690541), state.rows[0].draft_input);
    try std.testing.expectEqual(@as(u32, 620661), state.rows[2].draft_input);

    // Dirty row 0 while leaving row 1 and row 2 clean.
    state.setDraft(0, 690551, &test_assault_rotations, &test_shiyu_rotations);
    try std.testing.expect(state.rows[0].dirty);
    try std.testing.expectEqual(@as(?u32, 6905511), state.rows[0].resolved_zone_id);

    snap.schedule_zones = .{ 6905411, 6905421 };
    snap.shiyu_zones = .{620671};
    state.syncFromSnapshot(snap, &test_assault_rotations, &test_shiyu_rotations);

    try std.testing.expect(state.rows[0].dirty);
    try std.testing.expectEqual(@as(u32, 690551), state.rows[0].draft_input);
    try std.testing.expect(!state.rows[1].dirty);
    try std.testing.expectEqual(@as(u32, 690542), state.rows[1].draft_input);
    try std.testing.expect(!state.rows[2].dirty);
    try std.testing.expectEqual(@as(u32, 620671), state.rows[2].draft_input);
}

test "deadly assault shorthand and extreme period pairing resolve cleanly" {
    var state = State.init();
    var snap: core.Snapshot = .{};
    snap.schedule_zones = .{ 6905411, 690502 };
    snap.shiyu_zones = .{620661};
    state.syncFromSnapshot(snap, &test_assault_rotations, &test_shiyu_rotations);

    state.setDraft(0, 690541, &test_assault_rotations, &test_shiyu_rotations);
    try std.testing.expectEqual(ValidationIssue.none, state.rows[0].issue);
    try std.testing.expectEqual(@as(?u32, 6905411), state.rows[0].resolved_zone_id);
    try std.testing.expect(!state.rows[0].dirty);

    // 6-digit trial ID entered in Extreme row maps to paired Extreme 6905421.
    state.setDraft(1, 690541, &test_assault_rotations, &test_shiyu_rotations);
    try std.testing.expectEqual(ValidationIssue.none, state.rows[1].issue);
    try std.testing.expectEqual(@as(?u32, 6905421), state.rows[1].resolved_zone_id);
    try std.testing.expect(state.rows[1].dirty);
}

test "shiyu enforces 5-stage format, resolves shorthand, and rejects 7-stage or wrong-group IDs" {
    var state = State.init();
    var snap: core.Snapshot = .{};
    snap.schedule_zones = .{ 6905411, 690502 };
    snap.shiyu_zones = .{620661};
    state.syncFromSnapshot(snap, &test_assault_rotations, &test_shiyu_rotations);

    // Legacy 7-stage IDs (62001 / 620011) are rejected in GUI 5-stage-only mode.
    state.setDraft(2, 62001, &test_assault_rotations, &test_shiyu_rotations);
    try std.testing.expectEqual(ValidationIssue.unsupported_shiyu_format, state.rows[2].issue);
    try std.testing.expectEqual(@as(?u32, null), state.rows[2].resolved_zone_id);
    try std.testing.expect(state.hasInvalid());

    // 5-digit shorthand 62066 completes to 5-stage 620661 (matches saved -> clean).
    state.setDraft(2, 62066, &test_assault_rotations, &test_shiyu_rotations);
    try std.testing.expectEqual(ValidationIssue.none, state.rows[2].issue);
    try std.testing.expectEqual(@as(?u32, 620661), state.rows[2].resolved_zone_id);
    try std.testing.expect(!state.rows[2].dirty);

    // Exact 5-stage 620681 resolves cleanly and marks dirty.
    state.setDraft(2, 620681, &test_assault_rotations, &test_shiyu_rotations);
    try std.testing.expectEqual(ValidationIssue.none, state.rows[2].issue);
    try std.testing.expectEqual(@as(?u32, 620681), state.rows[2].resolved_zone_id);
    try std.testing.expect(state.rows[2].dirty);

    // Deadly Assault ID entered in Shiyu row is rejected as wrong_group.
    state.setDraft(2, 6905411, &test_assault_rotations, &test_shiyu_rotations);
    try std.testing.expectEqual(ValidationIssue.wrong_group, state.rows[2].issue);
    try std.testing.expectEqual(@as(?u32, null), state.rows[2].resolved_zone_id);
    try std.testing.expect(state.hasInvalid());
}

test "disabledReason covers all disabled states and buildSubmitChanges emits dirty rows only" {
    var state = State.init();
    var snap: core.Snapshot = .{};
    snap.schedule_zones = .{ 6905411, 690502 };
    snap.shiyu_zones = .{620661};
    state.syncFromSnapshot(snap, &test_assault_rotations, &test_shiyu_rotations);

    var out: [total_rows]Hadal.Change = undefined;
    try std.testing.expectEqual(@as(?DisabledReason, .server_offline), state.disabledReason(false, false));
    try std.testing.expectEqual(@as(?DisabledReason, .in_flight), state.disabledReason(true, true));
    try std.testing.expectEqual(@as(?DisabledReason, .no_changes), state.disabledReason(true, false));
    try std.testing.expect(!state.canSubmit(true, false));
    try std.testing.expectError(error.NoChanges, state.buildSubmitChanges(&out));

    state.setDraft(2, 999999, &test_assault_rotations, &test_shiyu_rotations);
    try std.testing.expectEqual(@as(?DisabledReason, .validation_error), state.disabledReason(true, false));
    try std.testing.expectError(error.InvalidSchedule, state.buildSubmitChanges(&out));

    state.resetDraft(&test_assault_rotations, &test_shiyu_rotations);
    state.setDraft(0, 690551, &test_assault_rotations, &test_shiyu_rotations);
    state.setDraft(2, 620671, &test_assault_rotations, &test_shiyu_rotations);
    try std.testing.expectEqual(@as(?DisabledReason, null), state.disabledReason(true, false));
    try std.testing.expect(state.canSubmit(true, false));

    const changes = try state.buildSubmitChanges(&out);
    try std.testing.expectEqual(@as(usize, 2), changes.len);
    try std.testing.expectEqual(@as(u32, 9), changes[0].entrance_id);
    try std.testing.expectEqual(@as(u32, 6905511), changes[0].zone_id);
    try std.testing.expectEqual(@as(u32, 1), changes[1].entrance_id);
    try std.testing.expectEqual(@as(u32, 620671), changes[1].zone_id);

    try std.testing.expectEqualStrings("5 层（新制）", formatShiyuLayerTag(test_shiyu_rotations[3], .zh_cn));
    try std.testing.expectEqualStrings("5-Stage", formatShiyuLayerTag(test_shiyu_rotations[3], .en));
    try std.testing.expectEqualStrings("7 层", formatShiyuLayerTag(test_shiyu_rotations[0], .zh_cn));
    try std.testing.expectEqualStrings("7-Stage", formatShiyuLayerTag(test_shiyu_rotations[0], .en));
    try std.testing.expect(std.mem.indexOf(u8, formatShiyuStage5BossPreview(620681, .zh_cn), "狛野真斗") != null);
    try std.testing.expect(std.mem.indexOf(u8, formatShiyuStage5BossPreview(620671, .zh_cn), "赫由托") != null);
    try std.testing.expect(std.mem.indexOf(u8, formatShiyuStage5BossPreview(620661, .zh_cn), "骇鸟") != null);
    try std.testing.expectEqualStrings("", formatShiyuStage5BossPreview(62001, .zh_cn));

    const a = std.testing.allocator;
    const io = std.testing.io;
    var dir = try std.Io.Dir.cwd().openDir(io, "assets/phlegon", .{});
    defer dir.close(io);
    var catalog = try game.Assets.TemplateBin.loadGuiCatalog(a, io, dir);
    defer catalog.deinit();
    var boss_buf: [256]u8 = undefined;
    const preview = formatZoneBossPreview(&catalog, 6905411, .zh_cn, &boss_buf);
    try std.testing.expect(preview.len > 0);

    var buff_ids: [6]u32 = undefined;
    const buffs = collectZoneBuffIds(&catalog, 6905511, &buff_ids);
    try std.testing.expectEqual(@as(usize, 3), buffs.len);
    var btitle: [64]u8 = undefined;
    try std.testing.expectEqualStrings("刃咏", BossPracticeState.resolveBuffTitle(&catalog, buffs[0], .zh_cn, &btitle));

    var extreme_buffs: [6]u32 = undefined;
    const e_buffs = collectZoneBuffIds(&catalog, 6905421, &extreme_buffs);
    try std.testing.expectEqual(@as(usize, 3), e_buffs.len);
}
