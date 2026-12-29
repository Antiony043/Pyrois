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

pub fn resolveSkillName(assets: ?*const game.Assets, locale: game.Assets.Locale, skill_id: u32, skill_type: u32, buf: []u8) []const u8 {
    if (assets) |assets_ptr| {
        if (assets_ptr.resolveSkillLabel(skill_id, locale)) |label| {
            if (label.len != 0) return copyTruncated(buf, label);
        }
        const resolved_type: u32 = if (assets_ptr.findAvatarSkillName(skill_id)) |sk|
            (if (sk.skill_type != 0) sk.skill_type else skill_type)
        else
            skill_type;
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
