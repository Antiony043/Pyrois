// SPDX-License-Identifier: AGPL-3.0-only

//! Zero-draw pure Zig state controller for the 16-slot Battle Stats browser.
//! Performs lazy ring-buffer synchronization against Host, exact integer/fixed-point
//! direct vs anomaly/disorder percentage splits, Top-skill ranking, and report/loadout
//! export pre-state management.

const std = @import("std");
const builtin = @import("builtin");
const core = @import("phaethon");
const game = @import("game");
const i18n = @import("i18n.zig");

const State = @This();
const Assets = game.Assets;
const GuiCatalog = Assets.TemplateBin.GuiCatalog;
pub const BattleSummary = game.Session.BattleSummary;
pub const BattleRecord = core.BattleRecord;
pub const StoredReport = core.BattleHistory.StoredReport;
pub const max_slots = core.battle_history_capacity;

pub const ViewMode = enum { single, compare };

/// Built-in read-only sample battle records displayed only when no real battles
/// have been recorded yet, allowing users to preview the full Damage Stats UI.
pub fn sampleRecords() [2]BattleRecord {
    var rec1: BattleRecord = .{};
    rec1.summary = .{
        .seq = 1,
        .started_unix_ms = 1_767_100_671_550,
        .ended_unix_ms = 1_767_100_800_000,
        .uid = 0,
        .mode = .hadal,
        .source = .battle_stats,
        .zone_id = 6905411,
        .layer_index = 1,
        .duration_ms = 128_450,
        .total_damage = 18_420_500,
        .total_dps = 143_406,
        .member_count = 3,
    };
    rec1.summary.members[0] = .{
        .id = 1091,
        .damage = 10_720_000,
        .dps = 83_456,
        .anomaly_damage = 3_420_000,
        .top_skill_count = 5,
        .top_anomaly_count = 2,
    };
    rec1.summary.members[0].top_skills[0] = .{ .skill_id = 0, .skill_type = 5, .damage = 2_850_000 };
    rec1.summary.members[0].top_skills[1] = .{ .skill_id = 0, .skill_type = 4, .damage = 1_920_000 };
    rec1.summary.members[0].top_skills[2] = .{ .skill_id = 0, .skill_type = 1, .damage = 1_450_000 };
    rec1.summary.members[0].top_skills[3] = .{ .skill_id = 0, .skill_type = 6, .damage = 680_000 };
    rec1.summary.members[0].top_skills[4] = .{ .skill_id = 0, .skill_type = 3, .damage = 400_000 };
    rec1.summary.members[0].top_anomalies[0] = .{ .anomaly_type = 37, .count = 4, .damage = 2_120_000 };
    rec1.summary.members[0].top_anomalies[1] = .{ .anomaly_type = 38, .count = 2, .damage = 1_300_000 };

    rec1.summary.members[1] = .{
        .id = 1221,
        .damage = 4_860_500,
        .dps = 37_839,
        .anomaly_damage = 2_640_000,
        .top_skill_count = 3,
        .top_anomaly_count = 2,
    };
    rec1.summary.members[1].top_skills[0] = .{ .skill_id = 0, .skill_type = 5, .damage = 1_180_500 };
    rec1.summary.members[1].top_skills[1] = .{ .skill_id = 0, .skill_type = 1, .damage = 640_000 };
    rec1.summary.members[1].top_skills[2] = .{ .skill_id = 0, .skill_type = 6, .damage = 400_000 };
    rec1.summary.members[1].top_anomalies[0] = .{ .anomaly_type = 31, .count = 3, .damage = 1_420_000 };
    rec1.summary.members[1].top_anomalies[1] = .{ .anomaly_type = 38, .count = 2, .damage = 1_220_000 };

    rec1.summary.members[2] = .{
        .id = 1311,
        .damage = 2_840_000,
        .dps = 22_111,
        .anomaly_damage = 620_000,
        .top_skill_count = 3,
        .top_anomaly_count = 1,
    };
    rec1.summary.members[2].top_skills[0] = .{ .skill_id = 0, .skill_type = 4, .damage = 1_040_000 };
    rec1.summary.members[2].top_skills[1] = .{ .skill_id = 0, .skill_type = 3, .damage = 760_000 };
    rec1.summary.members[2].top_skills[2] = .{ .skill_id = 0, .skill_type = 5, .damage = 420_000 };
    rec1.summary.members[2].top_anomalies[0] = .{ .anomaly_type = 34, .count = 1, .damage = 620_000 };

    var rec2: BattleRecord = .{};
    rec2.summary = .{
        .seq = 2,
        .started_unix_ms = 1_767_101_305_800,
        .ended_unix_ms = 1_767_101_400_000,
        .uid = 0,
        .mode = .hadal,
        .from_wood_dummy = true,
        .source = .battle_stats,
        .zone_id = 6905411,
        .layer_index = 2,
        .duration_ms = 94_200,
        .total_damage = 14_180_000,
        .total_dps = 150_531,
        .member_count = 3,
    };
    rec2.summary.members[0] = .{
        .id = 1221,
        .damage = 7_940_000,
        .dps = 84_289,
        .anomaly_damage = 5_120_000,
        .top_skill_count = 4,
        .top_anomaly_count = 2,
    };
    rec2.summary.members[0].top_skills[0] = .{ .skill_id = 0, .skill_type = 5, .damage = 1_360_000 };
    rec2.summary.members[0].top_skills[1] = .{ .skill_id = 0, .skill_type = 1, .damage = 820_000 };
    rec2.summary.members[0].top_skills[2] = .{ .skill_id = 0, .skill_type = 4, .damage = 410_000 };
    rec2.summary.members[0].top_skills[3] = .{ .skill_id = 0, .skill_type = 6, .damage = 230_000 };
    rec2.summary.members[0].top_anomalies[0] = .{ .anomaly_type = 31, .count = 5, .damage = 2_840_000 };
    rec2.summary.members[0].top_anomalies[1] = .{ .anomaly_type = 38, .count = 3, .damage = 2_280_000 };

    rec2.summary.members[1] = .{
        .id = 1171,
        .damage = 4_360_000,
        .dps = 46_285,
        .anomaly_damage = 3_180_000,
        .top_skill_count = 3,
        .top_anomaly_count = 1,
    };
    rec2.summary.members[1].top_skills[0] = .{ .skill_id = 0, .skill_type = 4, .damage = 640_000 };
    rec2.summary.members[1].top_skills[1] = .{ .skill_id = 0, .skill_type = 5, .damage = 340_000 };
    rec2.summary.members[1].top_skills[2] = .{ .skill_id = 0, .skill_type = 7, .damage = 200_000 };
    rec2.summary.members[1].top_anomalies[0] = .{ .anomaly_type = 6, .count = 4, .damage = 3_180_000 };

    rec2.summary.members[2] = .{
        .id = 1311,
        .damage = 1_880_000,
        .dps = 19_957,
        .anomaly_damage = 320_000,
        .top_skill_count = 2,
    };
    rec2.summary.members[2].top_skills[0] = .{ .skill_id = 0, .skill_type = 4, .damage = 960_000 };
    rec2.summary.members[2].top_skills[1] = .{ .skill_id = 0, .skill_type = 3, .damage = 600_000 };

    return .{ rec1, rec2 };
}

/// Built-in sample stored reports (newest-first) for offline Single & Compare preview.
pub fn sampleStoredReports() [2]StoredReport {
    const recs = sampleRecords();
    var latest: StoredReport = .{ .record = recs[1] };
    latest.setFilename("battle-1767101400000-2.zon");
    latest.setTitle(if (i18n.current == .en) "Yanagi-Burnice Practice" else "柳柏木桩二测");

    var baseline: StoredReport = .{ .record = recs[0] };
    baseline.setFilename("battle-1767100800000-1.zon");
    baseline.setTitle(if (i18n.current == .en) "Miyabi-Yanagi Baseline" else "雅柳危局基线");

    return .{ latest, baseline };
}

pub const DeltaMetric = struct {
    a: u64 = 0,
    b: u64 = 0,
    /// Signed difference (`b - a`), saturated to `i64`.
    delta: i64 = 0,
    /// Signed relative percentage scaled by 10 (`+125` => `+12.5%`), null when `a == 0`.
    pct_x10: ?i32 = null,

    pub fn compute(a: u64, b: u64) DeltaMetric {
        const diff128: i128 = @as(i128, b) - @as(i128, a);
        const clamped_delta: i64 = if (diff128 > std.math.maxInt(i64))
            std.math.maxInt(i64)
        else if (diff128 < std.math.minInt(i64))
            std.math.minInt(i64)
        else
            @intCast(diff128);
        const pct: ?i32 = if (a == 0) null else blk: {
            const a128: i128 = @as(i128, a);
            const scaled = diff128 * 1000;
            const rounded = if (scaled >= 0) @divTrunc(scaled + @divTrunc(a128, 2), a128) else @divTrunc(scaled - @divTrunc(a128, 2), a128);
            const capped = std.math.clamp(rounded, -999_999, 999_999);
            break :blk @intCast(capped);
        };
        return .{ .a = a, .b = b, .delta = clamped_delta, .pct_x10 = pct };
    }
};

pub const CompareMemberRow = struct {
    id: u32 = 0,
    is_buddy: bool = false,
    present_a: bool = false,
    present_b: bool = false,
    damage: DeltaMetric = .{},
    dps: DeltaMetric = .{},
    share_a_x10: u16 = 0,
    share_b_x10: u16 = 0,
};

pub const CompareSummary = struct {
    total_damage: DeltaMetric = .{},
    total_dps: DeltaMetric = .{},
    duration_ms: DeltaMetric = .{},
    split_a: DamageSplit = .{},
    split_b: DamageSplit = .{},
    members: [BattleSummary.max_members * 2]CompareMemberRow = @splat(.{}),
    member_count: usize = 0,

    pub fn memberSlice(self: *const CompareSummary) []const CompareMemberRow {
        return self.members[0..self.member_count];
    }
};

/// Computes exact A-vs-B comparison metrics (`delta = B - A`), aligning members
/// across both battles by `(id, is_buddy)` and sorting by peak damage descending.
pub fn computeComparison(a: *const BattleSummary, b: *const BattleSummary) CompareSummary {
    var out: CompareSummary = .{
        .total_damage = DeltaMetric.compute(a.total_damage, b.total_damage),
        .total_dps = DeltaMetric.compute(a.total_dps, b.total_dps),
        .duration_ms = DeltaMetric.compute(a.duration_ms, b.duration_ms),
        .split_a = teamDamageSplit(a),
        .split_b = teamDamageSplit(b),
    };

    for (a.memberSlice()) |ma| {
        if (out.member_count >= out.members.len) break;
        out.members[out.member_count] = .{
            .id = ma.id,
            .is_buddy = ma.is_buddy,
            .present_a = true,
            .damage = DeltaMetric.compute(ma.damage, 0),
            .dps = DeltaMetric.compute(ma.dps, 0),
            .share_a_x10 = @intCast(BattleSummary.sharePercentX10(ma.damage, a.total_damage)),
        };
        out.member_count += 1;
    }

    for (b.memberSlice()) |mb| {
        const share_b: u16 = @intCast(BattleSummary.sharePercentX10(mb.damage, b.total_damage));
        var merged = false;
        for (out.members[0..out.member_count]) |*row| {
            if (row.id == mb.id and row.is_buddy == mb.is_buddy) {
                row.present_b = true;
                row.damage = DeltaMetric.compute(row.damage.a, mb.damage);
                row.dps = DeltaMetric.compute(row.dps.a, mb.dps);
                row.share_b_x10 = share_b;
                merged = true;
                break;
            }
        }
        if (!merged and out.member_count < out.members.len) {
            out.members[out.member_count] = .{
                .id = mb.id,
                .is_buddy = mb.is_buddy,
                .present_b = true,
                .damage = DeltaMetric.compute(0, mb.damage),
                .dps = DeltaMetric.compute(0, mb.dps),
                .share_b_x10 = share_b,
            };
            out.member_count += 1;
        }
    }

    std.mem.sort(CompareMemberRow, out.members[0..out.member_count], {}, struct {
        fn lessThan(_: void, lhs: CompareMemberRow, rhs: CompareMemberRow) bool {
            const lmax = @max(lhs.damage.a, lhs.damage.b);
            const rmax = @max(rhs.damage.a, rhs.damage.b);
            if (lmax != rmax) return lmax > rmax;
            if (lhs.is_buddy != rhs.is_buddy) return !lhs.is_buddy;
            return lhs.id < rhs.id;
        }
    }.lessThan);

    return out;
}

const WinSystemTime = extern struct {
    year: u16 = 0,
    month: u16 = 0,
    day_of_week: u16 = 0,
    day: u16 = 0,
    hour: u16 = 0,
    minute: u16 = 0,
    second: u16 = 0,
    milliseconds: u16 = 0,
};

const WinTimeZoneInfo = extern struct {
    bias: i32 = 0,
    standard_name: [32]u16 = @splat(0),
    standard_date: WinSystemTime = .{},
    standard_bias: i32 = 0,
    daylight_name: [32]u16 = @splat(0),
    daylight_date: WinSystemTime = .{},
    daylight_bias: i32 = 0,
};

const win_tz_fn = if (builtin.os.tag == .windows) struct {
    extern "kernel32" fn GetTimeZoneInformation(lpTimeZoneInformation: *WinTimeZoneInfo) callconv(.winapi) u32;
}.GetTimeZoneInformation else null;

/// Returns local UTC offset in minutes (e.g. `+480` for UTC+8) without heap allocation.
pub fn localTimezoneOffsetMinutes() i32 {
    if (builtin.os.tag == .windows) {
        var info: WinTimeZoneInfo = .{};
        const kind = win_tz_fn(&info);
        if (kind == 0xFFFF_FFFF) return 0;
        const total_bias = info.bias + switch (kind) {
            2 => info.daylight_bias,
            1 => info.standard_bias,
            else => 0,
        };
        return -total_bias;
    }
    return 0;
}

/// Formats `[started_unix_ms, ended_unix_ms]` using `offset_minutes` from UTC.
/// Same-day battles render as `MM-DD HH:MM:SS–HH:MM:SS`; cross-day renders both dates.
pub fn formatTimeRangeWithOffset(
    buf: []u8,
    started_unix_ms: i64,
    ended_unix_ms: i64,
    offset_minutes: i32,
) [:0]const u8 {
    if (ended_unix_ms <= 0) return i18n.bufPrintTruncateZ(buf, "", .{});
    const start_raw = if (started_unix_ms > 0 and started_unix_ms <= ended_unix_ms) started_unix_ms else ended_unix_ms;
    const offset_ms = @as(i64, offset_minutes) * 60_000;
    const start_adj = start_raw + offset_ms;
    const end_adj = ended_unix_ms + offset_ms;
    if (start_adj < 0 or end_adj < 0) return i18n.bufPrintTruncateZ(buf, "", .{});

    const start_ep: std.time.epoch.EpochSeconds = .{ .secs = @intCast(@divFloor(start_adj, 1000)) };
    const end_ep: std.time.epoch.EpochSeconds = .{ .secs = @intCast(@divFloor(end_adj, 1000)) };
    const s_day = start_ep.getEpochDay();
    const e_day = end_ep.getEpochDay();
    const s_md = s_day.calculateYearDay().calculateMonthDay();
    const e_md = e_day.calculateYearDay().calculateMonthDay();
    const s_t = start_ep.getDaySeconds();
    const e_t = end_ep.getDaySeconds();

    if (s_day.day == e_day.day) {
        return i18n.bufPrintTruncateZ(
            buf,
            "{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}:{d:0>2}-{d:0>2}:{d:0>2}:{d:0>2}",
            .{
                s_md.month.numeric(),
                @as(u8, s_md.day_index) + 1,
                s_t.getHoursIntoDay(),
                s_t.getMinutesIntoHour(),
                s_t.getSecondsIntoMinute(),
                e_t.getHoursIntoDay(),
                e_t.getMinutesIntoHour(),
                e_t.getSecondsIntoMinute(),
            },
        );
    }
    return i18n.bufPrintTruncateZ(
        buf,
        "{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}:{d:0>2}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}:{d:0>2}",
        .{
            s_md.month.numeric(),
            @as(u8, s_md.day_index) + 1,
            s_t.getHoursIntoDay(),
            s_t.getMinutesIntoHour(),
            s_t.getSecondsIntoMinute(),
            e_md.month.numeric(),
            @as(u8, e_md.day_index) + 1,
            e_t.getHoursIntoDay(),
            e_t.getMinutesIntoHour(),
            e_t.getSecondsIntoMinute(),
        },
    );
}

pub fn formatTimeRangeLocal(buf: []u8, started_unix_ms: i64, ended_unix_ms: i64) [:0]const u8 {
    return formatTimeRangeWithOffset(buf, started_unix_ms, ended_unix_ms, localTimezoneOffsetMinutes());
}

/// Formats a report title/timestamp selector label combining optional custom title,
/// start-end timestamp range, stage mode, and compact total damage.
pub fn formatReportDisplayLabel(
    buf: []u8,
    title: []const u8,
    summary: *const BattleSummary,
    mode_label: []const u8,
    offset_minutes: i32,
) [:0]const u8 {
    var time_buf: [48]u8 = undefined;
    var dmg_buf: [40]u8 = undefined;
    const trange = formatTimeRangeWithOffset(&time_buf, summary.started_unix_ms, summary.ended_unix_ms, offset_minutes);
    const dmg = i18n.formatDamageCompact(&dmg_buf, summary.total_damage);
    if (title.len > 0 and trange.len > 0) {
        return i18n.bufPrintTruncateZ(buf, "{s} · {s} · {s}", .{ title, trange, dmg });
    }
    if (title.len > 0) {
        return i18n.bufPrintTruncateZ(buf, "{s} · {s} · {s}", .{ title, mode_label, dmg });
    }
    if (trange.len > 0) {
        return i18n.bufPrintTruncateZ(buf, "{s} · {s} · {s}", .{ trange, mode_label, dmg });
    }
    return i18n.bufPrintTruncateZ(buf, "#{d} · {s} · {s}", .{ summary.seq, mode_label, dmg });
}

pub const DamageSplit = struct {
    total_damage: u64 = 0,
    direct_damage: u64 = 0,
    anomaly_damage: u64 = 0,
    /// Fixed-point percentage scaled by 10 (0..1000 => 0.0%..100.0%).
    /// Whenever `total_damage > 0`, `direct_pct_x10 + anomaly_pct_x10 == 1000`.
    direct_pct_x10: u16 = 0,
    anomaly_pct_x10: u16 = 0,

    pub fn compute(total_damage: u64, anomaly_raw: u64) DamageSplit {
        if (total_damage == 0) return .{};
        const anomaly = @min(anomaly_raw, total_damage);
        const direct = total_damage - anomaly;
        const anomaly_pct: u16 = @intCast(BattleSummary.sharePercentX10(anomaly, total_damage));
        return .{
            .total_damage = total_damage,
            .direct_damage = direct,
            .anomaly_damage = anomaly,
            .direct_pct_x10 = 1000 - anomaly_pct,
            .anomaly_pct_x10 = anomaly_pct,
        };
    }
};

pub const MemberBreakdown = struct {
    index: usize = 0,
    id: u32 = 0,
    is_buddy: bool = false,
    damage: u64 = 0,
    dps: u64 = 0,
    share_pct_x10: u16 = 0,
    split: DamageSplit = .{},
};

pub const RankedSkill = struct {
    skill_id: u32 = 0,
    skill_type: u32 = 0,
    damage: u64 = 0,
    pct_of_member_x10: u16 = 0,
    pct_of_direct_x10: u16 = 0,
};

pub const ExportPreState = struct {
    can_export_report: bool = false,
    can_save_loadout: bool = false,
    battle_seq: u64 = 0,
    uid: u32 = 0,
    loadout_avatar_count: u8 = 0,
    loadout_avatar_ids: [game.Loadout.max_avatars]u32 = @splat(0),
    suggested_name: [game.LoadoutLibrary.max_name_bytes + 1:0]u8 = @splat(0),

    pub fn suggestedNameSlice(self: *const ExportPreState) []const u8 {
        return std.mem.sliceTo(&self.suggested_name, 0);
    }
};

records: []BattleRecord = &.{},
count: usize = 0,
last_synced_seq: u64 = 0,
synced: bool = false,
selected_battle_index: ?usize = null,
selected_member_index: ?usize = null,
stored: []StoredReport = &.{},
stored_loaded: bool = false,
selected_stored_index: ?usize = null,
selected_stored_filename: [core.BattleHistory.max_filename_bytes + 1:0]u8 = @splat(0),
view_mode: ViewMode = .single,
compare_a_index: usize = 1,
compare_b_index: usize = 0,
rename_buf: [core.BattleHistory.max_title_bytes + 2:0]u8 = @splat(0),
export_in_flight: bool = false,
export_name: [game.LoadoutLibrary.max_name_bytes + 2:0]u8 = @splat(0),

pub fn deinit(self: *State, allocator: std.mem.Allocator) void {
    allocator.free(self.records);
    allocator.free(self.stored);
    self.records = &.{};
    self.stored = &.{};
    self.stored_loaded = false;
    self.selected_stored_index = null;
    self.selected_stored_filename = @splat(0);
    self.count = 0;
    self.last_synced_seq = 0;
    self.synced = false;
    self.selected_battle_index = null;
    self.selected_member_index = null;
    self.view_mode = .single;
    self.compare_a_index = 1;
    self.compare_b_index = 0;
    self.rename_buf = @splat(0);
    self.export_in_flight = false;
    self.export_name = @splat(0);
}

pub fn loadStoredReports(self: *State, allocator: std.mem.Allocator, io: std.Io, dir_path: []const u8) !void {
    const prev_file = std.mem.sliceTo(&self.selected_stored_filename, 0);
    var saved_file: [core.BattleHistory.max_filename_bytes + 1]u8 = @splat(0);
    @memcpy(saved_file[0..prev_file.len], prev_file);
    const saved_len = prev_file.len;
    const prev_member = self.selectedMemberIdentity();

    const loaded = try core.BattleHistory.listStoredReports(allocator, io, dir_path, core.BattleHistory.max_stored_reports);
    allocator.free(self.stored);
    self.stored = loaded;
    self.stored_loaded = true;

    if (self.stored.len == 0) {
        self.selected_stored_index = null;
        self.selected_stored_filename[0] = 0;
        self.compare_a_index = 0;
        self.compare_b_index = 0;
        if (self.count == 0) {
            self.selected_member_index = null;
            self.export_name[0] = 0;
        }
        return;
    }

    var chosen: usize = 0;
    if (saved_len > 0) {
        for (self.stored, 0..) |*rep, i| {
            if (std.mem.eql(u8, rep.filenameSlice(), saved_file[0..saved_len])) {
                chosen = i;
                break;
            }
        }
    }
    self.selected_stored_index = chosen;
    const chosen_fn = self.stored[chosen].filenameSlice();
    @memcpy(self.selected_stored_filename[0..chosen_fn.len], chosen_fn);
    self.selected_stored_filename[chosen_fn.len] = 0;

    if (self.stored.len == 1) {
        self.compare_a_index = 0;
        self.compare_b_index = 0;
    } else {
        if (self.compare_a_index >= self.stored.len) self.compare_a_index = 1;
        if (self.compare_b_index >= self.stored.len) self.compare_b_index = 0;
        if (self.compare_a_index == self.compare_b_index) {
            self.compare_b_index = 0;
            self.compare_a_index = 1;
        }
    }

    self.restoreMemberForSummary(&self.stored[chosen].record.summary, prev_member);
    _ = suggestedLoadoutName(&self.stored[chosen].record.summary, &self.export_name);
}

pub fn storedSlice(self: *const State) []const StoredReport {
    return self.stored;
}

pub fn selectedStoredReport(self: *const State) ?*const StoredReport {
    const idx = self.selected_stored_index orelse return null;
    if (idx >= self.stored.len) return null;
    return &self.stored[idx];
}

pub fn selectStoredIndex(self: *State, index: usize) error{InvalidBattleIndex}!void {
    if (index >= self.stored.len) return error.InvalidBattleIndex;
    const prev_member = self.selectedMemberIdentity();
    self.selected_stored_index = index;
    const fname = self.stored[index].filenameSlice();
    @memcpy(self.selected_stored_filename[0..fname.len], fname);
    self.selected_stored_filename[fname.len] = 0;
    self.restoreMemberForSummary(&self.stored[index].record.summary, prev_member);
    _ = suggestedLoadoutName(&self.stored[index].record.summary, &self.export_name);
}

pub fn prepareRenameDraft(self: *State) void {
    self.rename_buf = @splat(0);
    const rep = self.selectedStoredReport() orelse return;
    _ = i18n.bufPrintTruncateZ(&self.rename_buf, "{s}", .{rep.titleSlice()});
}

pub fn renameDraftSlice(self: *const State) []const u8 {
    return std.mem.sliceTo(&self.rename_buf, 0);
}

pub fn renameSelectedStored(
    self: *State,
    allocator: std.mem.Allocator,
    io: std.Io,
    dir_path: []const u8,
    new_title: []const u8,
) !void {
    const idx = self.selected_stored_index orelse return error.NoBattleSelected;
    if (idx >= self.stored.len) return error.NoBattleSelected;
    const trimmed = std.mem.trim(u8, new_title, " \t");
    try core.BattleHistory.validateReportTitle(trimmed);
    try core.BattleHistory.renameStoredReport(allocator, io, dir_path, self.stored[idx].filenameSlice(), trimmed);
    self.stored[idx].setTitle(trimmed);
}

pub fn deleteSelectedStored(
    self: *State,
    allocator: std.mem.Allocator,
    io: std.Io,
    dir_path: []const u8,
) !void {
    const idx = self.selected_stored_index orelse return error.NoBattleSelected;
    if (idx >= self.stored.len) return error.NoBattleSelected;
    try core.BattleHistory.deleteStoredReport(io, dir_path, self.stored[idx].filenameSlice());
    self.selected_stored_filename[0] = 0;
    try self.loadStoredReports(allocator, io, dir_path);
}

pub fn reset(self: *State) void {
    self.count = 0;
    self.last_synced_seq = 0;
    self.synced = false;
    self.selected_battle_index = null;
    self.selected_member_index = null;
    self.export_in_flight = false;
    self.export_name[0] = 0;
}

pub fn needsSync(self: *const State, snapshot: core.Snapshot) bool {
    return !self.synced or
        snapshot.battle_summary_seq != self.last_synced_seq or
        snapshot.battle_summary_count != self.count;
}

/// Lazily copies up to 16 battle records (newest first) from `host` only when
/// `snapshot.battle_summary_seq` or `battle_summary_count` changed.
pub fn syncFromHost(self: *State, allocator: std.mem.Allocator, host: *core.Host, snapshot: core.Snapshot) !bool {
    if (!self.needsSync(snapshot)) return false;

    const prev_seq: ?u64 = if (self.selectedSummary()) |s| s.seq else null;
    const prev_member = self.selectedMemberIdentity();

    const target_count = @min(@as(usize, snapshot.battle_summary_count), max_slots);
    if (target_count > 0 and self.records.len < max_slots) {
        const buf = try allocator.alloc(BattleRecord, max_slots);
        allocator.free(self.records);
        self.records = buf;
    }

    var copied: usize = 0;
    while (copied < target_count) : (copied += 1) {
        self.records[copied] = host.copyBattleRecord(copied) orelse break;
    }
    self.count = copied;
    self.last_synced_seq = snapshot.battle_summary_seq;
    self.synced = true;
    self.restoreSelection(prev_seq, prev_member);
    return true;
}

/// Offline / test entry point synchronizing from a newest-first slice of records.
pub fn syncFromRecords(self: *State, allocator: std.mem.Allocator, incoming: []const BattleRecord, seq: u64) !void {
    const prev_seq: ?u64 = if (self.selectedSummary()) |s| s.seq else null;
    const prev_member = self.selectedMemberIdentity();

    const take = @min(incoming.len, max_slots);
    if (take > 0 and self.records.len < max_slots) {
        const buf = try allocator.alloc(BattleRecord, max_slots);
        allocator.free(self.records);
        self.records = buf;
    }
    if (take > 0) @memcpy(self.records[0..take], incoming[0..take]);
    self.count = take;
    self.last_synced_seq = seq;
    self.synced = true;
    self.restoreSelection(prev_seq, prev_member);
}

pub fn recordSlice(self: *const State) []const BattleRecord {
    return if (self.count == 0) &.{} else self.records[0..self.count];
}

pub fn selectedRecord(self: *const State) ?*const BattleRecord {
    if (self.selectedStoredReport()) |rep| return &rep.record;
    const idx = self.selected_battle_index orelse return null;
    if (idx >= self.count) return null;
    return &self.records[idx];
}

pub fn selectedSummary(self: *const State) ?*const BattleSummary {
    const rec = self.selectedRecord() orelse return null;
    return &rec.summary;
}

pub fn selectedMember(self: *const State) ?*const BattleSummary.Member {
    const summary = self.selectedSummary() orelse return null;
    const idx = self.selected_member_index orelse return null;
    const members = summary.memberSlice();
    if (idx >= members.len) return null;
    return &members[idx];
}

pub fn selectBattleIndex(self: *State, index: usize) error{InvalidBattleIndex}!void {
    if (index >= self.count) return error.InvalidBattleIndex;
    const prev_member = self.selectedMemberIdentity();
    self.selected_battle_index = index;
    self.restoreMemberForSelectedBattle(prev_member);
    self.syncDefaultExportName();
}

pub fn selectBattleBySeq(self: *State, seq: u64) error{BattleNotFound}!void {
    for (self.recordSlice(), 0..) |*rec, i| {
        if (rec.summary.seq == seq) {
            const prev_member = self.selectedMemberIdentity();
            self.selected_battle_index = i;
            self.restoreMemberForSelectedBattle(prev_member);
            self.syncDefaultExportName();
            return;
        }
    }
    return error.BattleNotFound;
}

pub fn selectMemberIndex(self: *State, index: usize) error{ NoBattleSelected, InvalidMemberIndex }!void {
    const summary = self.selectedSummary() orelse return error.NoBattleSelected;
    if (index >= summary.memberSlice().len) return error.InvalidMemberIndex;
    self.selected_member_index = index;
}

pub fn selectMemberById(self: *State, id: u32, is_buddy: bool) error{ NoBattleSelected, MemberNotFound }!void {
    const summary = self.selectedSummary() orelse return error.NoBattleSelected;
    for (summary.memberSlice(), 0..) |m, i| {
        if (m.id == id and m.is_buddy == is_buddy) {
            self.selected_member_index = i;
            return;
        }
    }
    return error.MemberNotFound;
}

pub fn hasRawDamageBreakdown(summary: *const BattleSummary) bool {
    return summary.source == .battle_stats;
}

pub fn teamDamageSplit(summary: *const BattleSummary) DamageSplit {
    var total_direct: u64 = 0;
    var total_anomaly: u64 = 0;
    for (summary.memberSlice()) |m| {
        const anomaly = @min(m.anomaly_damage, m.damage);
        const direct = m.damage - anomaly;
        total_direct +|= direct;
        total_anomaly +|= anomaly;
    }
    const total = total_direct +| total_anomaly;
    return DamageSplit.compute(total, total_anomaly);
}

pub fn memberDamageSplit(member: BattleSummary.Member) DamageSplit {
    return DamageSplit.compute(member.damage, member.anomaly_damage);
}

pub fn memberBreakdowns(summary: *const BattleSummary, out: *[BattleSummary.max_members]MemberBreakdown) []const MemberBreakdown {
    const members = summary.memberSlice();
    for (members, 0..) |m, i| {
        out[i] = .{
            .index = i,
            .id = m.id,
            .is_buddy = m.is_buddy,
            .damage = m.damage,
            .dps = m.dps,
            .share_pct_x10 = @intCast(BattleSummary.sharePercentX10(m.damage, summary.total_damage)),
            .split = memberDamageSplit(m),
        };
    }
    return out[0..members.len];
}

pub fn rankedTopSkills(member: *const BattleSummary.Member, out: *[BattleSummary.max_top_skills]RankedSkill) []const RankedSkill {
    const raw = member.topSkills();
    var sorted: [BattleSummary.max_top_skills]BattleSummary.SkillEntry = undefined;
    @memcpy(sorted[0..raw.len], raw);
    std.mem.sort(BattleSummary.SkillEntry, sorted[0..raw.len], {}, struct {
        fn lessThan(_: void, a: BattleSummary.SkillEntry, b: BattleSummary.SkillEntry) bool {
            if (a.damage != b.damage) return a.damage > b.damage;
            if (a.skill_id != b.skill_id) return a.skill_id < b.skill_id;
            return a.skill_type < b.skill_type;
        }
    }.lessThan);

    const direct_total = member.skillDamage();
    for (sorted[0..raw.len], 0..) |sk, i| {
        out[i] = .{
            .skill_id = sk.skill_id,
            .skill_type = sk.skill_type,
            .damage = sk.damage,
            .pct_of_member_x10 = @intCast(BattleSummary.sharePercentX10(sk.damage, member.damage)),
            .pct_of_direct_x10 = @intCast(BattleSummary.sharePercentX10(sk.damage, direct_total)),
        };
    }
    return out[0..raw.len];
}

pub fn suggestedLoadoutName(summary: *const BattleSummary, buf: []u8) [:0]const u8 {
    if (summary.uid != 0) {
        return i18n.bufPrintTruncateZ(buf, "uid{d}-battle-{d}", .{ summary.uid, summary.seq });
    }
    return i18n.bufPrintTruncateZ(buf, "battle-{d}", .{summary.seq});
}

pub fn exportPreState(self: *const State) ExportPreState {
    const rec = self.selectedRecord() orelse return .{};
    var out: ExportPreState = .{
        .can_export_report = !self.export_in_flight,
        .can_save_loadout = !self.export_in_flight and rec.loadout.avatar_count > 0,
        .battle_seq = rec.summary.seq,
        .uid = rec.summary.uid,
        .loadout_avatar_count = rec.loadout.avatar_count,
    };
    for (rec.loadout.avatars[0..rec.loadout.avatar_count], 0..) |av, i| {
        out.loadout_avatar_ids[i] = av.avatar_id;
    }
    _ = suggestedLoadoutName(&rec.summary, &out.suggested_name);
    return out;
}

pub fn setExportName(self: *State, name: []const u8) void {
    _ = i18n.bufPrintTruncateZ(&self.export_name, "{s}", .{name});
}

pub fn exportNameSlice(self: *const State) []const u8 {
    return std.mem.sliceTo(&self.export_name, 0);
}

pub fn validateLoadoutExportName(self: *const State) game.LoadoutLibrary.NameError![]const u8 {
    const name = self.exportNameSlice();
    try game.LoadoutLibrary.validateName(name);
    return name;
}

pub fn beginExport(self: *State, require_loadout: bool) error{ NoBattleSelected, EmptyBattleLoadout, ExportInFlight }!void {
    if (self.export_in_flight) return error.ExportInFlight;
    const rec = self.selectedRecord() orelse return error.NoBattleSelected;
    if (require_loadout and rec.loadout.avatar_count == 0) return error.EmptyBattleLoadout;
    self.export_in_flight = true;
}

pub fn finishExport(self: *State) void {
    self.export_in_flight = false;
}

/// Formats a pure-LF human-readable battle summary report suitable for export or clipboard copy.
pub fn formatSummaryReport(
    writer: *std.Io.Writer,
    summary: *const BattleSummary,
    catalog: ?*const GuiCatalog,
    locale: Assets.Locale,
) !void {
    const secs = summary.duration_ms / 1000;
    const ms = summary.duration_ms % 1000;
    const split = teamDamageSplit(summary);
    var trange_buf: [48]u8 = undefined;
    const trange = formatTimeRangeLocal(&trange_buf, summary.started_unix_ms, summary.ended_unix_ms);
    try writer.print("#{d} UID {d} | mode={t}", .{ summary.seq, summary.uid, summary.mode });
    if (trange.len > 0) try writer.print(" | time={s}", .{trange});
    if (summary.from_wood_dummy) try writer.writeAll(" [PRACTICE]");
    if (summary.zone_id != 0) try writer.print(" zone={d}/L{d}", .{ summary.zone_id, summary.layer_index });
    try writer.print(" | duration={d}.{d:0>3}s total_dmg={d} total_dps={d} source={t}\n", .{
        secs, ms, summary.total_damage, summary.total_dps, summary.source,
    });
    if (hasRawDamageBreakdown(summary) and split.total_damage > 0) {
        try writer.print("  direct={d} ({d}.{d}%) anomaly={d} ({d}.{d}%)\n", .{
            split.direct_damage,
            split.direct_pct_x10 / 10,
            split.direct_pct_x10 % 10,
            split.anomaly_damage,
            split.anomaly_pct_x10 / 10,
            split.anomaly_pct_x10 % 10,
        });
    }
    var member_buf: [BattleSummary.max_members]MemberBreakdown = undefined;
    const breakdowns = memberBreakdowns(summary, &member_buf);
    for (breakdowns) |mb| {
        const m = &summary.members[mb.index];
        if (mb.is_buddy) {
            try writer.print("  Buddy {d}: dmg={d} dps={d} ({d}.{d}%)\n", .{
                mb.id, mb.damage, mb.dps, mb.share_pct_x10 / 10, mb.share_pct_x10 % 10,
            });
        } else {
            try writer.print("  Agent {d}: dmg={d} dps={d} ({d}.{d}%) | direct={d}.{d}% anomaly={d}.{d}%\n", .{
                mb.id,
                mb.damage,
                mb.dps,
                mb.share_pct_x10 / 10,
                mb.share_pct_x10 % 10,
                mb.split.direct_pct_x10 / 10,
                mb.split.direct_pct_x10 % 10,
                mb.split.anomaly_pct_x10 / 10,
                mb.split.anomaly_pct_x10 % 10,
            });
        }
        var skill_buf: [BattleSummary.max_top_skills]RankedSkill = undefined;
        const ranked = rankedTopSkills(m, &skill_buf);
        if (ranked.len > 0) {
            try writer.writeAll("    skills:");
            for (ranked, 0..) |sk, i| {
                if (i != 0) try writer.writeByte(',');
                if (catalog) |cat| {
                    if (cat.resolveSkillLabel(sk.skill_id, locale)) |label| {
                        try writer.print(" {s}={d} ({d}.{d}%)", .{ label, sk.damage, sk.pct_of_member_x10 / 10, sk.pct_of_member_x10 % 10 });
                        continue;
                    }
                }
                try writer.print(" #{d}={d} ({d}.{d}%)", .{ sk.skill_id, sk.damage, sk.pct_of_member_x10 / 10, sk.pct_of_member_x10 % 10 });
            }
            try writer.writeByte('\n');
        }
    }
}

const MemberIdentity = struct { id: u32, is_buddy: bool };

fn selectedMemberIdentity(self: *const State) ?MemberIdentity {
    const m = self.selectedMember() orelse return null;
    return .{ .id = m.id, .is_buddy = m.is_buddy };
}

fn restoreSelection(self: *State, prev_seq: ?u64, prev_member: ?MemberIdentity) void {
    if (self.count == 0) {
        self.selected_battle_index = null;
        self.selected_member_index = null;
        self.export_name[0] = 0;
        return;
    }
    var chosen: usize = 0;
    if (prev_seq) |seq| {
        for (self.recordSlice(), 0..) |*rec, i| {
            if (rec.summary.seq == seq) {
                chosen = i;
                break;
            }
        }
    }
    self.selected_battle_index = chosen;
    self.restoreMemberForSelectedBattle(prev_member);
    self.syncDefaultExportName();
}

fn restoreMemberForSelectedBattle(self: *State, prev_member: ?MemberIdentity) void {
    const summary = self.selectedSummary() orelse {
        self.selected_member_index = null;
        return;
    };
    self.restoreMemberForSummary(summary, prev_member);
}

fn restoreMemberForSummary(self: *State, summary: *const BattleSummary, prev_member: ?MemberIdentity) void {
    const members = summary.memberSlice();
    if (members.len == 0) {
        self.selected_member_index = null;
        return;
    }
    if (prev_member) |ident| {
        for (members, 0..) |m, i| {
            if (m.id == ident.id and m.is_buddy == ident.is_buddy) {
                self.selected_member_index = i;
                return;
            }
        }
    }
    // Default to the highest-damage member when no prior identity matches.
    var best_idx: usize = 0;
    for (members, 0..) |m, i| {
        if (m.damage > members[best_idx].damage) best_idx = i;
    }
    self.selected_member_index = best_idx;
}

fn syncDefaultExportName(self: *State) void {
    const summary = self.selectedSummary() orelse {
        self.export_name[0] = 0;
        return;
    };
    _ = suggestedLoadoutName(summary, &self.export_name);
}

test "battle stats damage split is zero-division safe, overflow safe, and sums to 100.0%" {
    const zero = DamageSplit.compute(0, 0);
    try std.testing.expectEqual(@as(u16, 0), zero.direct_pct_x10);
    try std.testing.expectEqual(@as(u16, 0), zero.anomaly_pct_x10);

    const zero_with_noise = DamageSplit.compute(0, 500);
    try std.testing.expectEqual(@as(u64, 0), zero_with_noise.total_damage);
    try std.testing.expectEqual(@as(u16, 0), zero_with_noise.anomaly_pct_x10);

    // Real sample proportion: 688,474 skill + 2,678,960 anomaly = 3,367,434 total.
    const real = DamageSplit.compute(3_367_434, 2_678_960);
    try std.testing.expectEqual(@as(u64, 688_474), real.direct_damage);
    try std.testing.expectEqual(@as(u64, 2_678_960), real.anomaly_damage);
    try std.testing.expectEqual(@as(u16, 796), real.anomaly_pct_x10);
    try std.testing.expectEqual(@as(u16, 204), real.direct_pct_x10);
    try std.testing.expectEqual(@as(u16, 1000), real.direct_pct_x10 + real.anomaly_pct_x10);

    // Clamps malformed anomaly_damage > total_damage safely.
    const clamped = DamageSplit.compute(1_000, 5_000);
    try std.testing.expectEqual(@as(u64, 0), clamped.direct_damage);
    try std.testing.expectEqual(@as(u64, 1_000), clamped.anomaly_damage);
    try std.testing.expectEqual(@as(u16, 0), clamped.direct_pct_x10);
    try std.testing.expectEqual(@as(u16, 1000), clamped.anomaly_pct_x10);

    // Maximum u64 values never overflow.
    const max_u64 = std.math.maxInt(u64);
    const huge = DamageSplit.compute(max_u64, max_u64 / 4);
    try std.testing.expectEqual(@as(u16, 250), huge.anomaly_pct_x10);
    try std.testing.expectEqual(@as(u16, 750), huge.direct_pct_x10);
}

test "battle stats sorts top skills with percentages and handles zero denominators" {
    var member: BattleSummary.Member = .{
        .id = 1651,
        .damage = 1_000,
        .anomaly_damage = 200, // direct = 800
        .top_skill_count = 4,
    };
    member.top_skills[0] = .{ .skill_id = 30, .skill_type = 1, .damage = 100 };
    member.top_skills[1] = .{ .skill_id = 10, .skill_type = 5, .damage = 400 };
    member.top_skills[2] = .{ .skill_id = 20, .skill_type = 4, .damage = 200 };
    member.top_skills[3] = .{ .skill_id = 5, .skill_type = 2, .damage = 200 }; // ties 200 -> lower skill_id first

    var ranked_buf: [BattleSummary.max_top_skills]RankedSkill = undefined;
    const ranked = rankedTopSkills(&member, &ranked_buf);
    try std.testing.expectEqual(@as(usize, 4), ranked.len);
    try std.testing.expectEqual(@as(u32, 10), ranked[0].skill_id);
    try std.testing.expectEqual(@as(u16, 400), ranked[0].pct_of_member_x10);
    try std.testing.expectEqual(@as(u16, 500), ranked[0].pct_of_direct_x10);
    try std.testing.expectEqual(@as(u32, 5), ranked[1].skill_id);
    try std.testing.expectEqual(@as(u32, 20), ranked[2].skill_id);
    try std.testing.expectEqual(@as(u32, 30), ranked[3].skill_id);

    // Zero damage member does not divide by zero.
    const empty_member: BattleSummary.Member = .{
        .id = 1011,
        .damage = 0,
        .anomaly_damage = 0,
        .top_skill_count = 1,
        .top_skills = .{BattleSummary.SkillEntry{ .skill_id = 1, .damage = 0 }} ++ @as([4]BattleSummary.SkillEntry, @splat(.{})),
    };
    const zero_ranked = rankedTopSkills(&empty_member, &ranked_buf);
    try std.testing.expectEqual(@as(u16, 0), zero_ranked[0].pct_of_member_x10);
    try std.testing.expectEqual(@as(u16, 0), zero_ranked[0].pct_of_direct_x10);
}

test "battle stats lazily syncs 16-slot host history, preserves seq selection, and validates export pre-state" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var host: core.Host = .{ .allocator = a, .io = io, .config_path = "unused" };

    var state: State = .{};
    defer state.deinit(a);

    // Initial sync against empty Host.
    try std.testing.expect(try state.syncFromHost(a, &host, host.snapshot()));
    try std.testing.expect(!try state.syncFromHost(a, &host, host.snapshot()));
    try std.testing.expectEqual(@as(usize, 0), state.recordSlice().len);
    const empty_pre = state.exportPreState();
    try std.testing.expect(!empty_pre.can_export_report and !empty_pre.can_save_loadout);
    try std.testing.expectError(error.NoBattleSelected, state.beginExport(false));

    // Record 3 battles; battle #2 includes a captured loadout snapshot.
    for (1..4) |n| {
        var summary: BattleSummary = .{
            .uid = 1001,
            .mode = .hadal,
            .source = .battle_stats,
            .zone_id = 6905411,
            .layer_index = 1,
            .duration_ms = 39_710,
            .total_dps = 94_936,
        };
        summary.appendMember(.{ .id = 1011, .damage = 1000 * @as(u64, @intCast(n)), .dps = 100, .anomaly_damage = 250 * @as(u64, @intCast(n)) });
        summary.appendMember(.{ .id = 1651, .damage = 3000 * @as(u64, @intCast(n)), .dps = 300, .anomaly_damage = 1500 * @as(u64, @intCast(n)) });
        var loadout_snap: game.Loadout.BattleLoadoutSnapshot = .{};
        if (n == 2) {
            loadout_snap.avatar_count = 2;
            loadout_snap.avatars[0] = .{ .avatar_id = 1011 };
            loadout_snap.avatars[1] = .{ .avatar_id = 1651 };
        }
        _ = host.recordBattleRecord(summary, loadout_snap);
    }

    const snap1 = host.snapshot();
    try std.testing.expect(try state.syncFromHost(a, &host, snap1));
    try std.testing.expect(!try state.syncFromHost(a, &host, snap1));
    try std.testing.expectEqual(@as(usize, 3), state.recordSlice().len);
    // Newest battle (#3) selected by default, highest-damage member (1651) selected by default.
    try std.testing.expectEqual(@as(u64, 3), state.selectedSummary().?.seq);
    try std.testing.expectEqual(@as(u32, 1651), state.selectedMember().?.id);

    // Select battle #2 (which has a loadout snapshot) and member 1011.
    try state.selectBattleBySeq(2);
    try state.selectMemberById(1011, false);
    const pre2 = state.exportPreState();
    try std.testing.expect(pre2.can_export_report and pre2.can_save_loadout);
    try std.testing.expectEqual(@as(u8, 2), pre2.loadout_avatar_count);
    try std.testing.expectEqualStrings("uid1001-battle-2", pre2.suggestedNameSlice());
    try game.LoadoutLibrary.validateName(pre2.suggestedNameSlice());

    // Recording battle #4 shifts indices, but stable selection keeps battle #2 and member 1011!
    var s4: BattleSummary = .{ .uid = 1001, .mode = .training, .source = .battle_stats, .duration_ms = 5_000 };
    s4.appendMember(.{ .id = 1011, .damage = 500, .dps = 100 });
    _ = host.recordBattleSummary(s4);
    try std.testing.expect(try state.syncFromHost(a, &host, host.snapshot()));
    try std.testing.expectEqual(@as(u64, 2), state.selectedSummary().?.seq);
    try std.testing.expectEqual(@as(u32, 1011), state.selectedMember().?.id);

    // Push 16 more battles so seq #2 is evicted from the 16-slot ring -> selection falls back to newest (#20).
    for (0..max_slots) |_| {
        _ = host.recordBattleSummary(s4);
    }
    try std.testing.expect(try state.syncFromHost(a, &host, host.snapshot()));
    try std.testing.expectEqual(max_slots, state.recordSlice().len);
    try std.testing.expectEqual(@as(u64, 20), state.selectedSummary().?.seq);

    // Battle #20 has no loadout snapshot -> report export allowed, loadout save guarded.
    try std.testing.expectError(error.EmptyBattleLoadout, state.beginExport(true));
    try state.beginExport(false);
    try std.testing.expectError(error.ExportInFlight, state.beginExport(false));
    try std.testing.expect(!state.exportPreState().can_export_report);
    state.finishExport();
    try std.testing.expect(state.exportPreState().can_export_report);

    // Invalid filename rejected by validateLoadoutExportName (including >64-byte overflow).
    state.setExportName("CON");
    try std.testing.expectError(error.ReservedDeviceName, state.validateLoadoutExportName());
    const over65: [game.LoadoutLibrary.max_name_bytes + 1]u8 = @splat('x');
    state.setExportName(&over65);
    try std.testing.expectError(error.NameTooLong, state.validateLoadoutExportName());
    const exact64: [game.LoadoutLibrary.max_name_bytes]u8 = @splat('y');
    state.setExportName(&exact64);
    try std.testing.expectEqualStrings(&exact64, try state.validateLoadoutExportName());
    state.setExportName("boss-run-1");
    try std.testing.expectEqualStrings("boss-run-1", try state.validateLoadoutExportName());

    // Report formatting outputs pure LF text.
    var out: std.Io.Writer.Allocating = .init(a);
    defer out.deinit();
    try formatSummaryReport(&out.writer, state.selectedSummary().?, null, .zh_cn);
    try std.testing.expect(std.mem.indexOfScalar(u8, out.written(), '\r') == null);
    try std.testing.expect(std.mem.indexOf(u8, out.written(), "#20 UID 1001") != null);
}

test "battle stats built-in sample records have coherent totals and anomaly breakdowns" {
    const samples = sampleRecords();
    for (samples) |rec| {
        try std.testing.expect(hasRawDamageBreakdown(&rec.summary));
        try std.testing.expect(rec.summary.started_unix_ms > 0);
        try std.testing.expect(rec.summary.ended_unix_ms > rec.summary.started_unix_ms);
        try std.testing.expectEqual(@as(usize, 3), rec.summary.memberSlice().len);
        const split = teamDamageSplit(&rec.summary);
        try std.testing.expectEqual(rec.summary.total_damage, split.total_damage);
        try std.testing.expectEqual(@as(u16, 1000), split.direct_pct_x10 + split.anomaly_pct_x10);
        try std.testing.expect(rec.summary.members[0].topSkills().len >= 3);
        try std.testing.expect(rec.summary.members[0].topAnomalies().len >= 2);
    }
}

test "battle stats time range formatter handles same-day, cross-day, and zero timestamps" {
    var buf: [64]u8 = undefined;
    try std.testing.expectEqualStrings("", formatTimeRangeWithOffset(&buf, 0, 0, 480));
    // 2025-12-30 13:28:25 UTC => 2025-12-30 21:28:25 UTC+8
    const s1 = formatTimeRangeWithOffset(&buf, 1_767_101_305_800, 1_767_101_400_000, 480);
    try std.testing.expectEqualStrings("12-30 21:28:25-21:30:00", s1);
    // Crosses midnight in UTC+8 (23:59:30 -> 00:01:00 next day).
    const s2 = formatTimeRangeWithOffset(&buf, 1_767_110_370_000, 1_767_110_460_000, 480);
    try std.testing.expectEqualStrings("12-30 23:59:30-12-31 00:01:00", s2);
}

test "battle stats A/B comparison computes exact deltas, zero-baseline safety, and member union" {
    const samples = sampleRecords();
    const cmp = computeComparison(&samples[0].summary, &samples[1].summary);
    // B (14,180,000) - A (18,420,500) = -4,240,500 (-23.0%)
    try std.testing.expectEqual(@as(i64, -4_240_500), cmp.total_damage.delta);
    try std.testing.expectEqual(@as(?i32, -230), cmp.total_damage.pct_x10);
    // DPS: B (150,531) - A (143,406) = +7,125 (+5.0%)
    try std.testing.expectEqual(@as(i64, 7_125), cmp.total_dps.delta);
    try std.testing.expectEqual(@as(?i32, 50), cmp.total_dps.pct_x10);
    // Duration: B (94,200) - A (128,450) = -34,250ms (-26.7%)
    try std.testing.expectEqual(@as(i64, -34_250), cmp.duration_ms.delta);
    try std.testing.expectEqual(@as(?i32, -267), cmp.duration_ms.pct_x10);

    // Union of {1091, 1221, 1311} and {1221, 1171, 1311} = 4 members sorted by max damage.
    const rows = cmp.memberSlice();
    try std.testing.expectEqual(@as(usize, 4), rows.len);
    try std.testing.expectEqual(@as(u32, 1091), rows[0].id);
    try std.testing.expect(rows[0].present_a and !rows[0].present_b);
    try std.testing.expectEqual(@as(u32, 1221), rows[1].id);
    try std.testing.expect(rows[1].present_a and rows[1].present_b);
    try std.testing.expectEqual(@as(i64, 7_940_000 - 4_860_500), rows[1].damage.delta);
    try std.testing.expectEqual(@as(u32, 1171), rows[2].id);
    try std.testing.expect(!rows[2].present_a and rows[2].present_b);
    try std.testing.expectEqual(@as(?i32, null), rows[2].damage.pct_x10);
}

test "battle stats stored report store integrates load, rename, and delete cleanly" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir_path = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(dir_path);

    const samples = sampleRecords();
    _ = try core.BattleHistory.saveStoredReport(a, io, dir_path, samples[0], "");
    _ = try core.BattleHistory.saveStoredReport(a, io, dir_path, samples[1], "二测");

    var state: State = .{};
    defer state.deinit(a);
    try state.loadStoredReports(a, io, dir_path);
    try std.testing.expectEqual(@as(usize, 2), state.storedSlice().len);
    try std.testing.expectEqualStrings("二测", state.selectedStoredReport().?.titleSlice());

    try state.renameSelectedStored(a, io, dir_path, "二测改名");
    try std.testing.expectEqualStrings("二测改名", state.selectedStoredReport().?.titleSlice());

    try state.deleteSelectedStored(a, io, dir_path);
    try std.testing.expectEqual(@as(usize, 1), state.storedSlice().len);
    try std.testing.expectEqual(@as(u64, 1), state.selectedStoredReport().?.record.summary.seq);
}
