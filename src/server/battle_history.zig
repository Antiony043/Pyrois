// SPDX-License-Identifier: AGPL-3.0-only

//! Bounded in-memory battle settlement ring buffer, localized agent/skill
//! lookup, human-readable report formatting, `.loadout.zon` snapshot formatting,
//! and atomic two-file export.

const std = @import("std");
const game = @import("game");
const Store = @import("store");
const BattleHistory = @This();

pub const BattleSummary = game.Session.BattleSummary;
pub const BattleLoadoutSnapshot = game.Loadout.BattleLoadoutSnapshot;
pub const capacity: usize = 16;
pub const max_title_bytes: usize = 64;
pub const max_filename_bytes: usize = 96;
pub const max_report_bytes: usize = 256 * 1024;
pub const max_stored_reports: usize = 64;

/// Lock-free runtime configuration for battle statistics monitoring.
/// Headless CLI / tests keep `enabled = true, filter_test_stages = false, auto_save_reports = false`;
/// desktop UI toggles `enabled`, `include_vr`, and sets `filter_test_stages = true, auto_save_reports = enabled`.
pub const MonitorConfig = packed struct(u8) {
    enabled: bool = true,
    filter_test_stages: bool = false,
    include_vr: bool = false,
    auto_save_reports: bool = false,
    _pad: u4 = 0,
};

/// Returns true when `summary` falls inside the desktop DPS test monitor scope:
/// Wood Dummy (Boss Practice), Deadly Assault Trial, Deadly Assault Extreme,
/// and optionally VR Training (`include_vr == true`).
pub fn matchesMonitorScope(summary: BattleSummary, assets: ?*const game.Assets, include_vr: bool) bool {
    if (summary.from_wood_dummy) return true;
    if (summary.mode == .training) return include_vr;
    if (summary.mode == .hadal) {
        if (assets) |a| {
            return switch (game.Hadal.zoneOwner(a, summary.zone_id)) {
                .assault_trial, .assault_extreme => true,
                else => false,
            };
        }
        return summary.zone_id >= 690_000;
    }
    return false;
}

/// Returns true when a battle settlement should be recorded under desktop DPS monitoring.
/// Requires non-empty damage telemetry (`source != .none` and `total_damage > 0`) in addition
/// to matching the monitored test-stage scope, preventing instant-restart or zero-damage
/// settlements from polluting persisted reports.
pub fn shouldRecordMonitored(summary: BattleSummary, assets: ?*const game.Assets, include_vr: bool) bool {
    if (summary.source == .none or summary.total_damage == 0) return false;
    return matchesMonitorScope(summary, assets, include_vr);
}

pub const StoredReport = struct {
    filename: [max_filename_bytes + 1:0]u8 = @splat(0),
    title: [max_title_bytes + 1:0]u8 = @splat(0),
    record: BattleRecord = .{},

    pub fn filenameSlice(self: *const StoredReport) []const u8 {
        return std.mem.sliceTo(&self.filename, 0);
    }

    pub fn titleSlice(self: *const StoredReport) []const u8 {
        return std.mem.sliceTo(&self.title, 0);
    }

    pub fn setFilename(self: *StoredReport, name: []const u8) void {
        const len = @min(name.len, max_filename_bytes);
        @memcpy(self.filename[0..len], name[0..len]);
        self.filename[len] = 0;
    }

    pub fn setTitle(self: *StoredReport, raw: []const u8) void {
        const trimmed = copyTruncated(self.title[0..max_title_bytes], raw);
        self.title[trimmed.len] = 0;
    }
};

pub const TitleError = error{
    TitleTooLong,
    InvalidUtf8,
    ControlCharacter,
};

pub fn validateReportTitle(raw: []const u8) TitleError!void {
    if (raw.len > max_title_bytes) return error.TitleTooLong;
    if (!std.unicode.utf8ValidateSlice(raw)) return error.InvalidUtf8;
    for (raw) |b| {
        if (b < 0x20 or b == 0x7f) return error.ControlCharacter;
    }
}

pub fn validateReportFilename(name: []const u8) error{InvalidFilename}!void {
    if (name.len < "battle-0-0.zon".len or name.len > max_filename_bytes) return error.InvalidFilename;
    if (!std.mem.startsWith(u8, name, "battle-") or !std.mem.endsWith(u8, name, ".zon")) return error.InvalidFilename;
    const mid = name["battle-".len .. name.len - ".zon".len];
    const dash = std.mem.indexOfScalar(u8, mid, '-') orelse return error.InvalidFilename;
    if (dash == 0 or dash + 1 >= mid.len) return error.InvalidFilename;
    const left = mid[0..dash];
    const right = mid[dash + 1 ..];
    for (left) |c| if (!std.ascii.isDigit(c)) return error.InvalidFilename;
    for (right) |c| if (!std.ascii.isDigit(c)) return error.InvalidFilename;
}

pub const BattleRecord = struct {
    summary: BattleSummary = .{},
    loadout: BattleLoadoutSnapshot = .{},
};

pub const NameLookup = struct {
    context: *anyopaque,
    avatar_name: *const fn (*anyopaque, u32, []u8) ?[]const u8,
    skill_name: *const fn (*anyopaque, u32, u32, []u8) []const u8,

    pub fn resolveAvatar(self: NameLookup, avatar_id: u32, buf: []u8) ?[]const u8 {
        return self.avatar_name(self.context, avatar_id, buf);
    }

    pub fn resolveSkill(self: NameLookup, skill_id: u32, skill_type: u32, buf: []u8) []const u8 {
        return self.skill_name(self.context, skill_id, skill_type, buf);
    }
};

pub const AssetLookup = struct {
    assets: ?*const game.Assets = null,
    locale: game.Assets.Locale = .en,

    pub fn lookup(self: *AssetLookup) NameLookup {
        return .{
            .context = @ptrCast(self),
            .avatar_name = avatarNameCb,
            .skill_name = skillNameCb,
        };
    }

    fn avatarNameCb(ctx: *anyopaque, avatar_id: u32, buf: []u8) ?[]const u8 {
        const self: *const AssetLookup = @ptrCast(@alignCast(ctx));
        return resolveAvatarName(self.assets, self.locale, avatar_id, buf);
    }

    fn skillNameCb(ctx: *anyopaque, skill_id: u32, skill_type: u32, buf: []u8) []const u8 {
        const self: *const AssetLookup = @ptrCast(@alignCast(ctx));
        return resolveSkillName(self.assets, self.locale, skill_id, skill_type, buf);
    }
};

entries: [capacity]BattleRecord = @splat(.{}),
next_index: usize = 0,
count: usize = 0,
next_seq: u64 = 1,

pub fn append(self: *BattleHistory, summary: BattleSummary, loadout: BattleLoadoutSnapshot) u64 {
    var entry: BattleRecord = .{ .summary = summary, .loadout = loadout };
    const seq = self.next_seq;
    self.next_seq +|= 1;
    entry.summary.seq = seq;
    self.entries[self.next_index] = entry;
    self.next_index = (self.next_index + 1) % capacity;
    if (self.count < capacity) self.count += 1;
    return seq;
}

pub fn latest(self: *const BattleHistory) ?BattleSummary {
    if (self.count == 0) return null;
    const idx = if (self.next_index == 0) capacity - 1 else self.next_index - 1;
    return self.entries[idx].summary;
}

pub fn copyNewestFirst(self: *const BattleHistory, out: []BattleSummary) usize {
    const n = @min(self.count, out.len);
    for (0..n) |i| {
        const back = i + 1;
        const idx = (self.next_index + capacity - back) % capacity;
        out[i] = self.entries[idx].summary;
    }
    return n;
}

pub fn recordAtNewest(self: *const BattleHistory, index_from_latest: usize) ?BattleRecord {
    if (index_from_latest >= self.count) return null;
    const back = index_from_latest + 1;
    const idx = (self.next_index + capacity - back) % capacity;
    return self.entries[idx];
}

pub fn copyTruncated(buf: []u8, text: []const u8) []const u8 {
    var len = @min(buf.len, text.len);
    if (len < text.len) {
        while (len > 0 and (text[len] & 0xC0) == 0x80) len -= 1;
    }
    @memcpy(buf[0..len], text[0..len]);
    return buf[0..len];
}

pub fn resolveAvatarName(assets: ?*const game.Assets, locale: game.Assets.Locale, avatar_id: u32, buf: []u8) ?[]const u8 {
    const assets_ptr = assets orelse return null;
    const avatar = assets_ptr.findAvatar(avatar_id) orelse return null;
    const label = assets_ptr.resolveText(avatar.name, locale) orelse return null;
    if (label.len == 0) return null;
    return copyTruncated(buf, label);
}

/// Maps `AvatarSkillName.skill_type` (`0=Basic, 1=Special, 2=Dodge, 3=Chain/Ult, 6=Assist`)
/// onto `formatSkillFallback`'s wire-safe category index (`0` = unset).
pub fn avatarSkillTypeToFallbackKind(table_skill_type: u32) u32 {
    return switch (table_skill_type) {
        0 => 1, // Basic / Normal
        1 => 4, // Special / EX Special
        2 => 2, // Dodge / Dash
        3 => 5, // Chain / Ultimate
        6 => 3, // Assist
        else => 0,
    };
}

pub fn resolveSkillName(assets: ?*const game.Assets, locale: game.Assets.Locale, skill_id: u32, skill_type: u32, buf: []u8) []const u8 {
    if (assets) |assets_ptr| {
        if (assets_ptr.resolveSkillLabel(skill_id, locale)) |label| {
            if (label.len != 0) return copyTruncated(buf, label);
        }
        const resolved_type: u32 = if (assets_ptr.findAvatarSkillName(skill_id)) |sk| blk: {
            const mapped = avatarSkillTypeToFallbackKind(sk.skill_type);
            break :blk if (mapped != 0) mapped else skill_type;
        } else skill_type;
        return formatSkillFallback(buf, skill_id, resolved_type);
    }
    return formatSkillFallback(buf, skill_id, skill_type);
}

pub fn formatSkillFallback(buf: []u8, skill_id: u32, skill_type: u32) []const u8 {
    if (skill_id == 0) {
        return switch (skill_type) {
            1 => "Normal",
            2 => "Evade",
            3 => "Assist",
            4 => "Special",
            5 => "EX/Ult",
            6 => "Chain",
            7 => "Core",
            else => "Other/Passive",
        };
    }
    const kind: []const u8 = switch (skill_type) {
        1 => "Normal",
        2 => "Evade",
        3 => "Assist",
        4 => "Special",
        5 => "EX/Ult",
        6 => "Chain",
        7 => "Core",
        else => "Skill",
    };
    return std.fmt.bufPrint(buf, "{s} #{d}", .{ kind, skill_id }) catch kind;
}

pub fn formatReport(out: *std.Io.Writer, entry: BattleSummary, lookup: NameLookup) !void {
    var name_buf: [128]u8 = undefined;
    var skill_buf: [128]u8 = undefined;
    var anomaly_buf: [64]u8 = undefined;
    const secs = entry.duration_ms / 1000;
    const ms = entry.duration_ms % 1000;
    try out.print("#{d} UID {d} | mode={t}", .{ entry.seq, entry.uid, entry.mode });
    if (entry.from_wood_dummy) try out.writeAll(" [PRACTICE]");
    if (entry.zone_id != 0) try out.print(" zone={d}/L{d}", .{ entry.zone_id, entry.layer_index });
    if (entry.retry_count != 0) try out.print(" retry={d}", .{entry.retry_count});
    try out.print(" quest={d} scene={d} result={d} star={d} | duration={d}.{d:0>3}s total_dmg={d} total_dps={d} source={t}", .{
        entry.quest_id, entry.scene_id, entry.result, entry.star, secs, ms, entry.total_damage, entry.total_dps, entry.source,
    });
    if (entry.room_count != 0) try out.print(" rooms={d}", .{entry.room_count});
    if (entry.degraded) try out.writeAll(" [DEGRADED]");
    if (entry.truncated) try out.writeAll(" [TRUNCATED]");
    try out.writeByte('\n');

    const members = entry.memberSlice();
    if (members.len == 0) {
        try out.writeAll("  (no per-member damage breakdown)\n");
        return;
    }
    for (members) |*m| {
        const pct_x10 = BattleSummary.sharePercentX10(m.damage, entry.total_damage);
        if (m.is_buddy) {
            try out.print("  Buddy {d}: dmg={d} dps={d} ({d}.{d}%)", .{
                m.id, m.damage, m.dps, pct_x10 / 10, pct_x10 % 10,
            });
        } else if (lookup.resolveAvatar(m.id, &name_buf)) |label| {
            try out.print("  Agent {s} ({d}): dmg={d} dps={d} ({d}.{d}%)", .{
                label, m.id, m.damage, m.dps, pct_x10 / 10, pct_x10 % 10,
            });
        } else {
            try out.print("  Agent {d}: dmg={d} dps={d} ({d}.{d}%)", .{
                m.id, m.damage, m.dps, pct_x10 / 10, pct_x10 % 10,
            });
        }
        if (!m.is_buddy and m.anomaly_damage > 0) {
            try out.print(" | direct={d} anomaly={d}", .{ m.skillDamage(), m.anomaly_damage });
        }
        if (entry.source == .hadal_rooms or entry.source == .battle_data_record) {
            try out.print(" | stun={d} anomaly={d} recover={d} shield={d}", .{
                m.stun, m.anomaly, m.recover, m.shield,
            });
        }
        try out.writeByte('\n');
        const anomalies = m.topAnomalies();
        if (anomalies.len > 0) {
            try out.writeAll("    anomalies:");
            for (anomalies, 0..) |an, idx| {
                if (idx != 0) try out.writeByte(',');
                const alabel = game.BattleSummary.formatAnomalyTypeName(&anomaly_buf, an.anomaly_type, true);
                try out.print(" {s}={d} (x{d})", .{ alabel, an.damage, an.count });
            }
            try out.writeByte('\n');
        }
        const skills = m.topSkills();
        if (skills.len > 0) {
            try out.writeAll("    skills:");
            for (skills, 0..) |sk, idx| {
                if (idx != 0) try out.writeByte(',');
                const slabel = lookup.resolveSkill(sk.skill_id, sk.skill_type, &skill_buf);
                try out.print(" {s}={d}", .{ slabel, sk.damage });
            }
            try out.writeByte('\n');
        }
    }
}

pub fn formatLoadoutZon(allocator: std.mem.Allocator, writer: *std.Io.Writer, loadout: *const BattleLoadoutSnapshot) !void {
    try loadout.stringifyZon(allocator, writer);
}

/// Atomically writes both `<prefix>.txt` and `<prefix>.loadout.zon`. If committing
/// the second file fails, a newly created report file is removed so no orphan `.txt`
/// remains while any pre-existing report file is preserved.
pub fn writeExportPair(
    io: std.Io,
    report_path: []const u8,
    report_data: []const u8,
    loadout_path: []const u8,
    loadout_data: []const u8,
) !void {
    const report_existed = if (std.Io.Dir.cwd().statFile(io, report_path, .{})) |_| true else |_| false;

    var report_atomic = try std.Io.Dir.cwd().createFileAtomic(io, report_path, .{ .replace = true });
    defer report_atomic.deinit(io);
    try report_atomic.file.writeStreamingAll(io, report_data);

    var loadout_atomic = try std.Io.Dir.cwd().createFileAtomic(io, loadout_path, .{ .replace = true });
    defer loadout_atomic.deinit(io);
    try loadout_atomic.file.writeStreamingAll(io, loadout_data);

    try Store.commitAtomic(io, &report_atomic, .{ .replace = true, .sync = true });
    Store.commitAtomic(io, &loadout_atomic, .{ .replace = true, .sync = true }) catch |err| {
        if (!report_existed) std.Io.Dir.cwd().deleteFile(io, report_path) catch {};
        return err;
    };
}

/// Formats and atomically exports a `BattleRecord` to `<prefix>.txt` and `<prefix>.loadout.zon`.
pub fn exportRecord(
    io: std.Io,
    allocator: std.mem.Allocator,
    record: BattleRecord,
    prefix: []const u8,
    lookup: NameLookup,
) !void {
    const report_path = try allocator.print("{s}.txt", .{prefix});
    defer allocator.free(report_path);
    const loadout_path = try allocator.print("{s}.loadout.zon", .{prefix});
    defer allocator.free(loadout_path);

    var report_buf: std.Io.Writer.Allocating = .init(allocator);
    defer report_buf.deinit();
    formatReport(&report_buf.writer, record.summary, lookup) catch return error.OutOfMemory;

    var zon_buf: std.Io.Writer.Allocating = .init(allocator);
    defer zon_buf.deinit();
    formatLoadoutZon(allocator, &zon_buf.writer, &record.loadout) catch |err| switch (err) {
        error.WriteFailed => return error.OutOfMemory,
        else => return err,
    };

    try writeExportPair(io, report_path, report_buf.written(), loadout_path, zon_buf.written());
}

const PersistedMemberZon = struct {
    id: u32 = 0,
    is_buddy: bool = false,
    damage: u64 = 0,
    dps: u64 = 0,
    anomaly_damage: u64 = 0,
    stun: u32 = 0,
    anomaly: u32 = 0,
    recover: u32 = 0,
    shield: u32 = 0,
    top_skills: []const BattleSummary.SkillEntry = &.{},
    top_anomalies: []const BattleSummary.AnomalyEntry = &.{},
};

const PersistedDiscZon = struct {
    slot: u8 = 0,
    id: u32 = 0,
    level: u8 = 0,
    star: u8 = 0,
    properties: []const game.Loadout.FixedProp = &.{},
};

const PersistedAvatarLoadoutZon = struct {
    avatar_id: u32 = 0,
    weapon: ?game.Loadout.WeaponSpec = null,
    discs: []const PersistedDiscZon = &.{},
};

const PersistedReportZon = struct {
    version: u32 = 1,
    title: []const u8 = "",
    seq: u64 = 0,
    started_unix_ms: i64 = 0,
    ended_unix_ms: i64 = 0,
    uid: u32 = 0,
    mode: game.Session.BattleMode = .unknown,
    source: game.Session.BattleDataSource = .none,
    quest_id: u32 = 0,
    scene_id: u32 = 0,
    zone_id: u32 = 0,
    layer_index: u32 = 0,
    retry_count: u32 = 0,
    from_wood_dummy: bool = false,
    result: i32 = 0,
    star: i32 = 0,
    duration_ms: u64 = 0,
    total_damage: u64 = 0,
    total_dps: u64 = 0,
    room_count: u8 = 0,
    degraded: bool = false,
    truncated: bool = false,
    members: []const PersistedMemberZon = &.{},
    loadout_avatars: []const PersistedAvatarLoadoutZon = &.{},
};

fn serializeStoredReportZon(
    allocator: std.mem.Allocator,
    writer: *std.Io.Writer,
    record: *const BattleRecord,
    title: []const u8,
) !void {
    const s = &record.summary;
    var member_zons: [BattleSummary.max_members]PersistedMemberZon = undefined;
    const members = s.memberSlice();
    for (members, 0..) |*m, i| {
        member_zons[i] = .{
            .id = m.id,
            .is_buddy = m.is_buddy,
            .damage = m.damage,
            .dps = m.dps,
            .anomaly_damage = m.anomaly_damage,
            .stun = m.stun,
            .anomaly = m.anomaly,
            .recover = m.recover,
            .shield = m.shield,
            .top_skills = m.topSkills(),
            .top_anomalies = m.topAnomalies(),
        };
    }

    var avatar_zons: [game.Loadout.max_avatars]PersistedAvatarLoadoutZon = undefined;
    var disc_zons: [game.Loadout.max_avatars][6]PersistedDiscZon = undefined;
    const av_count = @min(@as(usize, record.loadout.avatar_count), game.Loadout.max_avatars);
    for (0..av_count) |ai| {
        const av = &record.loadout.avatars[ai];
        var d_len: usize = 0;
        for (&av.discs) |*maybe_d| {
            if (maybe_d.*) |*d| {
                const pcount = @min(@as(usize, d.prop_count), d.properties.len);
                disc_zons[ai][d_len] = .{
                    .slot = d.slot,
                    .id = d.id,
                    .level = d.level,
                    .star = d.star,
                    .properties = d.properties[0..pcount],
                };
                d_len += 1;
            }
        }
        avatar_zons[ai] = .{
            .avatar_id = av.avatar_id,
            .weapon = av.weapon,
            .discs = disc_zons[ai][0..d_len],
        };
    }

    const doc: PersistedReportZon = .{
        .version = 1,
        .title = title,
        .seq = s.seq,
        .started_unix_ms = s.started_unix_ms,
        .ended_unix_ms = s.ended_unix_ms,
        .uid = s.uid,
        .mode = s.mode,
        .source = s.source,
        .quest_id = s.quest_id,
        .scene_id = s.scene_id,
        .zone_id = s.zone_id,
        .layer_index = s.layer_index,
        .retry_count = s.retry_count,
        .from_wood_dummy = s.from_wood_dummy,
        .result = s.result,
        .star = s.star,
        .duration_ms = s.duration_ms,
        .total_damage = s.total_damage,
        .total_dps = s.total_dps,
        .room_count = s.room_count,
        .degraded = s.degraded,
        .truncated = s.truncated,
        .members = member_zons[0..members.len],
        .loadout_avatars = avatar_zons[0..av_count],
    };
    _ = allocator;
    try std.zon.stringify.serialize(doc, .{}, writer);
    try writer.writeByte('\n');
}

fn parseStoredReportZon(
    allocator: std.mem.Allocator,
    source: [:0]const u8,
    filename: []const u8,
) !StoredReport {
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    const parsed = std.zon.parse.fromSlice(PersistedReportZon, .{
        .gpa = allocator,
        .arena = arena.allocator(),
        .source = source,
        .diagnostics = &diagnostics,
    }) catch return error.InvalidBattleReport;
    if (parsed.version != 1) return error.UnsupportedBattleReportVersion;
    try validateReportTitle(parsed.title);

    var out: StoredReport = .{};
    out.setFilename(filename);
    out.setTitle(parsed.title);

    var summary: BattleSummary = .{
        .seq = parsed.seq,
        .started_unix_ms = parsed.started_unix_ms,
        .ended_unix_ms = parsed.ended_unix_ms,
        .uid = parsed.uid,
        .mode = parsed.mode,
        .source = parsed.source,
        .quest_id = parsed.quest_id,
        .scene_id = parsed.scene_id,
        .zone_id = parsed.zone_id,
        .layer_index = parsed.layer_index,
        .retry_count = parsed.retry_count,
        .from_wood_dummy = parsed.from_wood_dummy,
        .result = parsed.result,
        .star = parsed.star,
        .duration_ms = parsed.duration_ms,
        .total_damage = parsed.total_damage,
        .total_dps = parsed.total_dps,
        .room_count = parsed.room_count,
        .degraded = parsed.degraded,
        .truncated = parsed.truncated,
    };
    const m_len = @min(parsed.members.len, BattleSummary.max_members);
    summary.member_count = @intCast(m_len);
    for (parsed.members[0..m_len], 0..) |pm, i| {
        var m: BattleSummary.Member = .{
            .id = pm.id,
            .is_buddy = pm.is_buddy,
            .damage = pm.damage,
            .dps = pm.dps,
            .anomaly_damage = pm.anomaly_damage,
            .stun = pm.stun,
            .anomaly = pm.anomaly,
            .recover = pm.recover,
            .shield = pm.shield,
        };
        const sk_len = @min(pm.top_skills.len, BattleSummary.max_top_skills);
        m.top_skill_count = @intCast(sk_len);
        @memcpy(m.top_skills[0..sk_len], pm.top_skills[0..sk_len]);
        const an_len = @min(pm.top_anomalies.len, BattleSummary.max_top_anomalies);
        m.top_anomaly_count = @intCast(an_len);
        @memcpy(m.top_anomalies[0..an_len], pm.top_anomalies[0..an_len]);
        summary.members[i] = m;
    }

    var loadout: BattleLoadoutSnapshot = .{};
    const av_len = @min(parsed.loadout_avatars.len, game.Loadout.max_avatars);
    loadout.avatar_count = @intCast(av_len);
    for (parsed.loadout_avatars[0..av_len], 0..) |pa, i| {
        var sa: game.Loadout.SnapshotAvatar = .{
            .avatar_id = pa.avatar_id,
            .weapon = pa.weapon,
        };
        for (pa.discs) |pd| {
            if (pd.slot < 1 or pd.slot > 6) continue;
            var fd: game.Loadout.FixedDiscSpec = .{
                .slot = pd.slot,
                .id = pd.id,
                .level = pd.level,
                .star = pd.star,
            };
            const p_len = @min(pd.properties.len, fd.properties.len);
            fd.prop_count = @intCast(p_len);
            @memcpy(fd.properties[0..p_len], pd.properties[0..p_len]);
            sa.discs[pd.slot - 1] = fd;
        }
        loadout.avatars[i] = sa;
    }

    out.record = .{ .summary = summary, .loadout = loadout };
    return out;
}

fn writeStoredReportFile(
    allocator: std.mem.Allocator,
    io: std.Io,
    dir_path: []const u8,
    filename: []const u8,
    record: *const BattleRecord,
    title: []const u8,
) !void {
    try validateReportFilename(filename);
    try validateReportTitle(title);
    try std.Io.Dir.cwd().createDirPath(io, dir_path);
    const full_path = try std.fs.path.join(allocator, &.{ dir_path, filename });
    defer allocator.free(full_path);

    var out: std.Io.Writer.Allocating = .init(allocator);
    defer out.deinit();
    serializeStoredReportZon(allocator, &out.writer, record, title) catch return error.OutOfMemory;

    var atomic = try std.Io.Dir.cwd().createFileAtomic(io, full_path, .{ .replace = true });
    defer atomic.deinit(io);
    try atomic.file.writeStreamingAll(io, out.written());
    try Store.commitAtomic(io, &atomic, .{ .replace = true, .sync = true });
}

/// Atomically persists a single-match `.zon` report into `dir_path` using a
/// timestamp + sequence filename (`battle-<ended_unix_ms>-<seq>.zon`).
pub fn saveStoredReport(
    allocator: std.mem.Allocator,
    io: std.Io,
    dir_path: []const u8,
    record: BattleRecord,
    title: []const u8,
) ![max_filename_bytes + 1:0]u8 {
    var name_buf: [max_filename_bytes + 1:0]u8 = @splat(0);
    const ts: u64 = if (record.summary.ended_unix_ms > 0) @intCast(record.summary.ended_unix_ms) else 0;
    const fname = try std.fmt.bufPrintSentinel(&name_buf, "battle-{d}-{d}.zon", .{ ts, record.summary.seq }, 0);
    try writeStoredReportFile(allocator, io, dir_path, fname, &record, title);
    return name_buf;
}

pub fn loadStoredReport(
    allocator: std.mem.Allocator,
    io: std.Io,
    dir_path: []const u8,
    filename: []const u8,
) !StoredReport {
    try validateReportFilename(filename);
    const full_path = try std.fs.path.join(allocator, &.{ dir_path, filename });
    defer allocator.free(full_path);
    const source = try std.Io.Dir.cwd().readFileAllocOptions(io, full_path, allocator, .limited(max_report_bytes + 1), .of(u8), 0);
    defer allocator.free(source);
    if (source.len > max_report_bytes) return error.StreamTooLong;
    return parseStoredReportZon(allocator, source, filename);
}

/// Scans `dir_path` for `battle-*.zon` reports, skipping malformed files gracefully,
/// and returns up to `max_items` newest-first by `ended_unix_ms` then `seq`.
pub fn listStoredReports(
    allocator: std.mem.Allocator,
    io: std.Io,
    dir_path: []const u8,
    max_items: usize,
) ![]StoredReport {
    var dir = std.Io.Dir.cwd().openDir(io, dir_path, .{ .iterate = true }) catch |err| switch (err) {
        error.FileNotFound => return try allocator.alloc(StoredReport, 0),
        else => return err,
    };
    defer dir.close(io);

    var list: std.ArrayList(StoredReport) = .empty;
    errdefer list.deinit(allocator);

    var it = dir.iterate();
    while (try it.next(io)) |entry| {
        if (entry.kind != .file) continue;
        validateReportFilename(entry.name) catch continue;
        const source = dir.readFileAllocOptions(io, entry.name, allocator, .limited(max_report_bytes + 1), .of(u8), 0) catch |err| {
            std.log.warn("Skipping unreadable battle report {s} ({t})", .{ entry.name, err });
            continue;
        };
        defer allocator.free(source);
        if (source.len > max_report_bytes) {
            std.log.warn("Skipping oversized battle report {s} ({d} bytes)", .{ entry.name, source.len });
            continue;
        }
        const parsed = parseStoredReportZon(allocator, source, entry.name) catch |err| {
            std.log.warn("Skipping malformed battle report {s} ({t})", .{ entry.name, err });
            continue;
        };
        try list.append(allocator, parsed);
    }

    std.mem.sort(StoredReport, list.items, {}, struct {
        fn lessThan(_: void, a: StoredReport, b: StoredReport) bool {
            if (a.record.summary.ended_unix_ms != b.record.summary.ended_unix_ms) {
                return a.record.summary.ended_unix_ms > b.record.summary.ended_unix_ms;
            }
            if (a.record.summary.seq != b.record.summary.seq) {
                return a.record.summary.seq > b.record.summary.seq;
            }
            return std.mem.order(u8, a.filenameSlice(), b.filenameSlice()) == .gt;
        }
    }.lessThan);

    if (list.items.len > max_items) list.shrinkRetainingCapacity(max_items);
    return try list.toOwnedSlice(allocator);
}

pub fn renameStoredReport(
    allocator: std.mem.Allocator,
    io: std.Io,
    dir_path: []const u8,
    filename: []const u8,
    new_title: []const u8,
) !void {
    try validateReportFilename(filename);
    try validateReportTitle(new_title);
    const loaded = try loadStoredReport(allocator, io, dir_path, filename);
    try writeStoredReportFile(allocator, io, dir_path, filename, &loaded.record, new_title);
}

pub fn deleteStoredReport(io: std.Io, dir_path: []const u8, filename: []const u8) !void {
    try validateReportFilename(filename);
    var dir = try std.Io.Dir.cwd().openDir(io, dir_path, .{});
    defer dir.close(io);
    try dir.deleteFile(io, filename);
}

test "ring buffer wraps at capacity, returns newest-first, and handles empty state" {
    var history: BattleHistory = .{};
    try std.testing.expectEqual(@as(?BattleSummary, null), history.latest());
    try std.testing.expectEqual(@as(?BattleRecord, null), history.recordAtNewest(0));

    var empty_out: [4]BattleSummary = undefined;
    try std.testing.expectEqual(@as(usize, 0), history.copyNewestFirst(&empty_out));

    for (1..25) |i| {
        var loadout: BattleLoadoutSnapshot = .{ .avatar_count = 1 };
        loadout.avatars[0] = .{ .avatar_id = @intCast(1000 + i) };
        const seq = history.append(.{
            .uid = 3,
            .total_damage = i * 100,
        }, loadout);
        try std.testing.expectEqual(@as(u64, i), seq);
    }

    try std.testing.expectEqual(capacity, history.count);
    try std.testing.expectEqual(@as(u64, 24), history.latest().?.seq);
    try std.testing.expectEqual(@as(?BattleRecord, null), history.recordAtNewest(capacity));

    const newest = history.recordAtNewest(0).?;
    try std.testing.expectEqual(@as(u64, 24), newest.summary.seq);
    try std.testing.expectEqual(@as(u32, 1024), newest.loadout.avatars[0].avatar_id);

    const oldest = history.recordAtNewest(capacity - 1).?;
    try std.testing.expectEqual(@as(u64, 9), oldest.summary.seq);
    try std.testing.expectEqual(@as(u32, 1009), oldest.loadout.avatars[0].avatar_id);

    var partial: [3]BattleSummary = undefined;
    try std.testing.expectEqual(@as(usize, 3), history.copyNewestFirst(&partial));
    try std.testing.expectEqual(@as(u64, 24), partial[0].seq);
    try std.testing.expectEqual(@as(u64, 23), partial[1].seq);
    try std.testing.expectEqual(@as(u64, 22), partial[2].seq);
}

test "copyTruncated respects UTF-8 codepoint boundaries and formatSkillFallback handles all types" {
    var small: [5]u8 = undefined;
    // "星见雅" is 9 UTF-8 bytes (3 bytes each); truncating to 5 bytes backs up to 3 bytes ("星").
    const truncated = copyTruncated(&small, "星见雅");
    try std.testing.expectEqualStrings("星", truncated);
    try std.testing.expect(std.unicode.utf8ValidateSlice(truncated));

    var tiny: [2]u8 = undefined;
    try std.testing.expectEqualStrings("", copyTruncated(&tiny, "星"));

    var skill_buf: [64]u8 = undefined;
    try std.testing.expectEqualStrings("Normal", formatSkillFallback(&skill_buf, 0, 1));
    try std.testing.expectEqualStrings("Core", formatSkillFallback(&skill_buf, 0, 7));
    try std.testing.expectEqualStrings("Other/Passive", formatSkillFallback(&skill_buf, 0, 99));
    try std.testing.expectEqualStrings("EX/Ult #1011005", formatSkillFallback(&skill_buf, 1011005, 5));
    try std.testing.expectEqualStrings("Skill #999", formatSkillFallback(&skill_buf, 999, 0));

    var tiny_skill: [4]u8 = undefined;
    try std.testing.expectEqualStrings("Special", formatSkillFallback(&tiny_skill, 123456, 4));
    try std.testing.expectEqual(@as(u32, 1), avatarSkillTypeToFallbackKind(0));
    try std.testing.expectEqual(@as(u32, 4), avatarSkillTypeToFallbackKind(1));
    try std.testing.expectEqual(@as(u32, 2), avatarSkillTypeToFallbackKind(2));
    try std.testing.expectEqual(@as(u32, 5), avatarSkillTypeToFallbackKind(3));
    try std.testing.expectEqual(@as(u32, 3), avatarSkillTypeToFallbackKind(6));
    try std.testing.expectEqual(@as(u32, 0), avatarSkillTypeToFallbackKind(255));
}

fn exportRecordOomCase(allocator: std.mem.Allocator, prefix: []const u8, record: BattleRecord) !void {
    var resolver: AssetLookup = .{};
    try exportRecord(std.testing.io, allocator, record, prefix, resolver.lookup());
}

test "exportRecord writes pure-LF report and loadout ZON and leaks nothing across OOM" {
    const a = std.testing.allocator;
    const io = std.testing.io;

    var summary: BattleSummary = .{
        .seq = 1,
        .uid = 7,
        .mode = .training,
        .source = .battle_stats,
        .quest_id = 12254000,
        .scene_id = 19800116,
        .duration_ms = 12_500,
    };
    var member: BattleSummary.Member = .{
        .id = 1011,
        .damage = 250_000,
        .dps = 20_000,
        .anomaly_damage = 50_000,
        .top_skill_count = 1,
        .top_anomaly_count = 2,
    };
    member.top_skills[0] = .{ .skill_id = 1011001, .skill_type = 1, .damage = 200_000 };
    member.top_anomalies[0] = .{ .anomaly_type = 38, .count = 2, .damage = 35_000 };
    member.top_anomalies[1] = .{ .anomaly_type = 31, .count = 3, .damage = 15_000 };
    summary.appendMember(member);
    summary.total_dps = 20_000;

    var loadout: BattleLoadoutSnapshot = .{ .avatar_count = 1 };
    loadout.avatars[0] = .{
        .avatar_id = 1011,
        .weapon = .{ .id = 14001, .level = 60, .star = 5, .refine = 5 },
    };
    const record: BattleRecord = .{ .summary = summary, .loadout = loadout };

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir_path = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(dir_path);
    const prefix = try std.fs.path.join(a, &.{ dir_path, "snap1" });
    defer a.free(prefix);

    try std.testing.checkAllAllocationFailures(a, exportRecordOomCase, .{ prefix, record });

    const txt = try tmp.dir.readFileAlloc(io, "snap1.txt", a, .limited(16 * 1024));
    defer a.free(txt);
    try std.testing.expect(std.mem.indexOf(u8, txt, "total_dmg=250000 total_dps=20000") != null);
    try std.testing.expect(std.mem.indexOf(u8, txt, "direct=200000 anomaly=50000") != null);
    try std.testing.expect(std.mem.indexOf(u8, txt, "anomalies: Disorder=35000 (x2), Shock=15000 (x3)") != null);
    try std.testing.expect(std.mem.indexOfScalar(u8, txt, '\r') == null);

    const zon = try tmp.dir.readFileAlloc(io, "snap1.loadout.zon", a, .limited(16 * 1024));
    defer a.free(zon);
    try std.testing.expect(std.mem.indexOfScalar(u8, zon, '\r') == null);
    var arena: std.heap.ArenaAllocator = .init(a);
    defer arena.deinit();
    const parsed = try game.Loadout.parse(a, arena.allocator(), zon);
    try std.testing.expectEqual(@as(u32, 1011), parsed.avatars[0].id);
    try std.testing.expectEqual(@as(u32, 14001), parsed.avatars[0].weapon.?.id);
}

test "matchesMonitorScope filters wood dummy, Deadly Assault Trial/Extreme, and optional VR" {
    try std.testing.expect(matchesMonitorScope(.{ .mode = .hadal, .from_wood_dummy = true, .zone_id = 890011 }, null, false));
    try std.testing.expect(matchesMonitorScope(.{ .mode = .hadal, .zone_id = 6905411 }, null, false));
    try std.testing.expect(matchesMonitorScope(.{ .mode = .hadal, .zone_id = 6905421 }, null, false));
    try std.testing.expect(!matchesMonitorScope(.{ .mode = .hadal, .zone_id = 620661 }, null, false));
    try std.testing.expect(!matchesMonitorScope(.{ .mode = .boss_battle }, null, true));
    try std.testing.expect(!matchesMonitorScope(.{ .mode = .double_elite }, null, true));
    try std.testing.expect(!matchesMonitorScope(.{ .mode = .training }, null, false));
    try std.testing.expect(matchesMonitorScope(.{ .mode = .training }, null, true));
}

test "shouldRecordMonitored skips empty or zero-damage settlements while keeping real parses" {
    // Instant ESC restart / empty EndBigSceneDungeonCsReq produces source=.none or total_damage=0.
    try std.testing.expect(!shouldRecordMonitored(.{
        .mode = .hadal,
        .zone_id = 6905511,
        .source = .none,
        .total_damage = 0,
    }, null, false));
    try std.testing.expect(!shouldRecordMonitored(.{
        .mode = .hadal,
        .zone_id = 6905511,
        .source = .battle_stats,
        .total_damage = 0,
    }, null, false));
    try std.testing.expect(!shouldRecordMonitored(.{
        .mode = .hadal,
        .from_wood_dummy = true,
        .zone_id = 890011,
        .source = .battle_stats,
        .total_damage = 0,
    }, null, false));

    // Real damage parses (including early ESC exit on infinite-HP wood dummy) are preserved.
    try std.testing.expect(shouldRecordMonitored(.{
        .mode = .hadal,
        .from_wood_dummy = true,
        .zone_id = 890011,
        .source = .battle_stats,
        .result = 3,
        .total_damage = 1_250_000,
    }, null, false));
    try std.testing.expect(shouldRecordMonitored(.{
        .mode = .hadal,
        .zone_id = 6905411,
        .source = .battle_stats,
        .result = 1,
        .total_damage = 18_420_500,
    }, null, false));
    try std.testing.expect(!shouldRecordMonitored(.{
        .mode = .hadal,
        .zone_id = 620661,
        .source = .battle_stats,
        .result = 1,
        .total_damage = 5_000_000,
    }, null, true));
    try std.testing.expect(!shouldRecordMonitored(.{
        .mode = .training,
        .source = .battle_stats,
        .total_damage = 500_000,
    }, null, false));
    try std.testing.expect(shouldRecordMonitored(.{
        .mode = .training,
        .source = .battle_stats,
        .total_damage = 500_000,
    }, null, true));
}

test "stored battle report store saves, lists newest-first, renames, deletes, and rejects invalid names" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir_path = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(dir_path);

    var r1: BattleRecord = .{};
    r1.summary = .{
        .seq = 1,
        .uid = 12,
        .started_unix_ms = 1_760_000_000_000,
        .ended_unix_ms = 1_760_000_090_000,
        .mode = .hadal,
        .from_wood_dummy = true,
        .source = .battle_stats,
        .zone_id = 6905411,
        .layer_index = 1,
        .duration_ms = 90_000,
        .total_dps = 100_000,
    };
    r1.summary.appendMember(.{ .id = 1091, .damage = 9_000_000, .dps = 100_000, .anomaly_damage = 3_000_000 });
    r1.loadout.avatar_count = 1;
    r1.loadout.avatars[0] = .{ .avatar_id = 1091, .weapon = .{ .id = 14109, .level = 60, .star = 5, .refine = 1 } };

    var r2 = r1;
    r2.summary.seq = 2;
    r2.summary.started_unix_ms = 1_760_000_200_000;
    r2.summary.ended_unix_ms = 1_760_000_280_000;
    r2.summary.duration_ms = 80_000;
    r2.summary.total_dps = 125_000;

    const f1_buf = try saveStoredReport(a, io, dir_path, r1, "");
    const f2_buf = try saveStoredReport(a, io, dir_path, r2, "雅柳基线");
    const f1 = std.mem.sliceTo(&f1_buf, 0);
    const f2 = std.mem.sliceTo(&f2_buf, 0);
    try tmp.dir.writeFile(io, .{ .sub_path = "battle-999-9.zon", .data = "not valid zon\n" });

    const listed = try listStoredReports(a, io, dir_path, max_stored_reports);
    defer a.free(listed);
    try std.testing.expectEqual(@as(usize, 2), listed.len);
    try std.testing.expectEqualStrings(f2, listed[0].filenameSlice());
    try std.testing.expectEqualStrings("雅柳基线", listed[0].titleSlice());
    try std.testing.expectEqual(@as(i64, 1_760_000_200_000), listed[0].record.summary.started_unix_ms);
    try std.testing.expectEqual(@as(u32, 14109), listed[0].record.loadout.avatars[0].weapon.?.id);
    try std.testing.expectEqualStrings(f1, listed[1].filenameSlice());

    try renameStoredReport(a, io, dir_path, f1, "满配二测");
    const renamed = try loadStoredReport(a, io, dir_path, f1);
    try std.testing.expectEqualStrings("满配二测", renamed.titleSlice());
    try std.testing.expectEqual(@as(i64, 1_760_000_090_000), renamed.record.summary.ended_unix_ms);

    try std.testing.expectError(error.InvalidFilename, deleteStoredReport(io, dir_path, "../escape.zon"));
    try std.testing.expectError(error.ControlCharacter, renameStoredReport(a, io, dir_path, f1, "bad\nname"));
    try deleteStoredReport(io, dir_path, f2);
    const after_del = try listStoredReports(a, io, dir_path, max_stored_reports);
    defer a.free(after_del);
    try std.testing.expectEqual(@as(usize, 1), after_del.len);
    try std.testing.expectEqualStrings(f1, after_del[0].filenameSlice());
}
