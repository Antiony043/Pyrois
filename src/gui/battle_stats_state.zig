// SPDX-License-Identifier: AGPL-3.0-only

//! Zero-draw pure Zig state controller for the 16-slot Battle Stats browser.
//! Performs lazy ring-buffer synchronization against Host, exact integer/fixed-point
//! direct vs anomaly/disorder percentage splits, Top-skill ranking, and report/loadout
//! export pre-state management.

const std = @import("std");
const core = @import("phaethon");
const game = @import("game");
const i18n = @import("i18n.zig");

const State = @This();
const Assets = game.Assets;
const GuiCatalog = Assets.TemplateBin.GuiCatalog;
pub const BattleSummary = game.Session.BattleSummary;
pub const BattleRecord = core.BattleRecord;
pub const max_slots = core.battle_history_capacity;

/// Built-in read-only sample battle records displayed only when no real battles
/// have been recorded yet, allowing users to preview the full Damage Stats UI.
pub fn sampleRecords() [2]BattleRecord {
    var rec1: BattleRecord = .{};
    rec1.summary = .{
        .seq = 1,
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
export_in_flight: bool = false,
export_name: [game.LoadoutLibrary.max_name_bytes + 2:0]u8 = @splat(0),

pub fn deinit(self: *State, allocator: std.mem.Allocator) void {
    allocator.free(self.records);
    self.records = &.{};
    self.count = 0;
    self.last_synced_seq = 0;
    self.synced = false;
    self.selected_battle_index = null;
    self.selected_member_index = null;
    self.export_in_flight = false;
    self.export_name = @splat(0);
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
    try writer.print("#{d} UID {d} | mode={t}", .{ summary.seq, summary.uid, summary.mode });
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
        try std.testing.expectEqual(@as(usize, 3), rec.summary.memberSlice().len);
        const split = teamDamageSplit(&rec.summary);
        try std.testing.expectEqual(rec.summary.total_damage, split.total_damage);
        try std.testing.expectEqual(@as(u16, 1000), split.direct_pct_x10 + split.anomaly_pct_x10);
        try std.testing.expect(rec.summary.members[0].topSkills().len >= 3);
        try std.testing.expect(rec.summary.members[0].topAnomalies().len >= 2);
    }
}
