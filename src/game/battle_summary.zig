// SPDX-License-Identifier: AGPL-3.0-only

//! Pure battle settlement statistics aggregation and degradation logic.
//! Prioritizes `FightResult.#6 BattleStatistics` raw HP damage, anomaly totals,
//! and top-5 skill breakdown while safely degrading on malformed payloads or OOM.

const std = @import("std");
const Session = @import("session.zig");
const protocol = @import("protocol");
const codec = protocol.pb;
const pb = codec.main;
const Allocator = std.mem.Allocator;

/// Open enum for `BattleAnomalyStats.#1 (anomaly_type)` elemental anomaly & disorder IDs.
/// Unrecognized IDs are preserved and formatted via `formatAnomalyTypeName`.
pub const AnomalyType = enum(u32) {
    freeze = 3,
    burn = 6,
    electric = 27,
    ignite = 30,
    shock = 31,
    erosion = 33,
    corruption = 34,
    assault = 35,
    shatter = 36,
    frostbite = 37,
    disorder = 38,
    windswept = 39,
    vortex = 40,
    luminize = 41,
    _,

    pub fn label(self: AnomalyType, english: bool) ?[]const u8 {
        return switch (self) {
            .freeze => if (english) "Freeze" else "冻结",
            .burn, .ignite => if (english) "Burn" else "灼烧",
            .electric, .shock => if (english) "Shock" else "感电",
            .erosion, .corruption => if (english) "Corruption" else "侵蚀",
            .assault => if (english) "Assault" else "强击",
            .shatter => if (english) "Shatter" else "碎冰",
            .frostbite => if (english) "Frostbite" else "霜寒",
            .disorder => if (english) "Disorder" else "紊乱",
            .windswept => if (english) "Windswept" else "风化",
            .vortex => if (english) "Vortex" else "乱流",
            .luminize => if (english) "Luminize" else "流明异常",
            _ => null,
        };
    }
};

/// Returns the localized display name for a known `BattleAnomalyStats.#1 (anomaly_type)` ID,
/// or `null` when the ID is unrecognized.
pub fn anomalyTypeName(id: u32, english: bool) ?[]const u8 {
    return @as(AnomalyType, @fromBackingInt(id)).label(english);
}

/// Formats `anomaly_type` into `buf`, using its localized name when known or
/// `异常#<id>` / `Anomaly #<id>` as fallback for unknown/future IDs.
pub fn formatAnomalyTypeName(buf: []u8, id: u32, english: bool) []const u8 {
    if (anomalyTypeName(id, english)) |name| return name;
    return if (english)
        std.fmt.bufPrint(buf, "Anomaly #{d}", .{id}) catch "Anomaly"
    else
        std.fmt.bufPrint(buf, "异常#{d}", .{id}) catch "异常";
}

pub fn summaryFromRecord(record: pb.BattleDataRecord) error{TooManyMembers}!Session.RoomSummary {
    var summary: Session.RoomSummary = .{};
    if (record.buddy_member_data) |buddy| if (buddy.buddy_id != 0) {
        summary.buddy = .{
            .id = buddy.buddy_id,
            .damage = buddy.damage,
            .stun = buddy.stun,
            .anomaly = buddy.element_abnormal_accumulation,
            .recover = buddy.recover,
            .shield = buddy.shield,
        };
    };
    for (record.avatar_member_list.items) |member| {
        try summary.appendAvatar(.{
            .id = member.avatar_id,
            .damage = member.damage,
            .stun = member.stun,
            .anomaly = member.element_abnormal_accumulation,
            .recover = member.recover,
            .shield = member.shield,
        });
    }
    return summary;
}

fn clampDamage(raw: i64) u64 {
    return if (raw > 0) @intCast(raw) else 0;
}

fn fillAvatarSkillAndAnomaly(
    arena: Allocator,
    stats: ?pb.BattleStatistics,
    member: *Session.BattleSummary.Member,
    degraded: *bool,
) void {
    const s = stats orelse return;
    var anomaly_sum: u64 = 0;
    var aggregated_skills: std.ArrayList(Session.BattleSummary.SkillEntry) = .empty;
    var aggregated_anomalies: std.ArrayList(Session.BattleSummary.AnomalyEntry) = .empty;
    var found_any = false;
    for (s.avatar_list.items) |av| {
        if (av.avatar_id != member.id) continue;
        found_any = true;
        for (av.anomaly_list.items) |entry| {
            const dmg = clampDamage(entry.damage);
            anomaly_sum +|= dmg;
            if (dmg == 0 and entry.count == 0) continue;
            var merged = false;
            for (aggregated_anomalies.items) |*existing| {
                if (existing.anomaly_type == entry.anomaly_type) {
                    existing.damage +|= dmg;
                    existing.count +|= entry.count;
                    merged = true;
                    break;
                }
            }
            if (!merged) {
                aggregated_anomalies.append(arena, .{
                    .anomaly_type = entry.anomaly_type,
                    .count = entry.count,
                    .damage = dmg,
                }) catch {
                    degraded.* = true;
                    break;
                };
            }
        }
        for (av.skill_list.items) |sk| {
            const dmg = clampDamage(sk.damage);
            if (dmg == 0) continue;
            var merged = false;
            for (aggregated_skills.items) |*existing| {
                if (existing.skill_id == sk.skill_id) {
                    existing.damage +|= dmg;
                    if (existing.skill_type == 0) existing.skill_type = sk.skill_type;
                    merged = true;
                    break;
                }
            }
            if (!merged) {
                aggregated_skills.append(arena, .{
                    .skill_id = sk.skill_id,
                    .skill_type = sk.skill_type,
                    .damage = dmg,
                }) catch {
                    degraded.* = true;
                    break;
                };
            }
        }
    }
    if (!found_any) return;
    member.anomaly_damage = @min(anomaly_sum, member.damage);
    std.mem.sort(Session.BattleSummary.SkillEntry, aggregated_skills.items, {}, struct {
        fn lessThan(_: void, lhs: Session.BattleSummary.SkillEntry, rhs: Session.BattleSummary.SkillEntry) bool {
            if (lhs.damage != rhs.damage) return lhs.damage > rhs.damage;
            return lhs.skill_id < rhs.skill_id;
        }
    }.lessThan);
    const keep_skills = @min(aggregated_skills.items.len, Session.BattleSummary.max_top_skills);
    member.top_skill_count = @intCast(keep_skills);
    @memcpy(member.top_skills[0..keep_skills], aggregated_skills.items[0..keep_skills]);

    std.mem.sort(Session.BattleSummary.AnomalyEntry, aggregated_anomalies.items, {}, struct {
        fn lessThan(_: void, lhs: Session.BattleSummary.AnomalyEntry, rhs: Session.BattleSummary.AnomalyEntry) bool {
            if (lhs.damage != rhs.damage) return lhs.damage > rhs.damage;
            return lhs.anomaly_type < rhs.anomaly_type;
        }
    }.lessThan);
    const keep_anomalies = @min(aggregated_anomalies.items.len, Session.BattleSummary.max_top_anomalies);
    member.top_anomaly_count = @intCast(keep_anomalies);
    @memcpy(member.top_anomalies[0..keep_anomalies], aggregated_anomalies.items[0..keep_anomalies]);
}

fn mergeSummaryMember(summary: *Session.BattleSummary, incoming: Session.BattleSummary.Member) bool {
    for (summary.members[0..summary.member_count]) |*existing| {
        if (existing.is_buddy == incoming.is_buddy and existing.id == incoming.id) {
            existing.damage +|= incoming.damage;
            existing.dps = Session.BattleSummary.computeDps(existing.damage, summary.duration_ms);
            existing.stun +|= incoming.stun;
            existing.anomaly +|= incoming.anomaly;
            existing.recover +|= incoming.recover;
            existing.shield +|= incoming.shield;
            summary.total_damage +|= incoming.damage;
            return true;
        }
    }
    summary.appendMember(incoming);
    return false;
}

pub fn collect(
    arena: Allocator,
    active_battle: ?Session.ActiveBattle,
    fight_result: ?pb.FightResult,
    unix_ms: i64,
) Session.BattleSummary {
    return collectWithTrace(arena, active_battle, fight_result, unix_ms, false);
}

pub fn collectWithTrace(
    arena: Allocator,
    active_battle: ?Session.ActiveBattle,
    fight_result: ?pb.FightResult,
    unix_ms: i64,
    trace_info: bool,
) Session.BattleSummary {
    var summary: Session.BattleSummary = .{
        .ended_unix_ms = unix_ms,
    };

    if (active_battle) |active| switch (active) {
        .hadal => |current| {
            summary.mode = .hadal;
            summary.quest_id = current.options.quest_id;
            summary.scene_id = current.options.scene_id;
            summary.zone_id = current.options.zone_id;
            summary.layer_index = current.options.layer_index;
            summary.retry_count = current.retry_count;
            summary.from_wood_dummy = current.options.from_wood_dummy;
            summary.room_count = @intCast(current.room_count);
        },
        .boss => |boss| {
            summary.mode = switch (boss.kind) {
                .boss_battle => .boss_battle,
                .double_elite => .double_elite,
            };
            summary.quest_id = boss.quest_id;
            summary.scene_id = boss.scene_id;
        },
        .training => |tr| {
            summary.mode = .training;
            summary.quest_id = tr.quest_id;
            summary.scene_id = tr.scene_id;
            summary.retry_count = tr.retry_count;
        },
    };

    const fr = fight_result orelse return summary;
    summary.result = fr.result;
    summary.star = fr.star;

    // Decode FightResult.#6 lazily so malformed payloads degrade without blocking EndBattleScRsp.
    var decoded_stats: ?pb.BattleStatistics = null;
    if (fr.battle_stats_raw.len != 0) {
        decoded_stats = codec.decodeBorrowed(.main, pb.BattleStatistics, arena, fr.battle_stats_raw) catch |err| blk: {
            std.log.warn("Battle statistics decode degraded: {t}", .{err});
            summary.degraded = true;
            break :blk null;
        };
    }

    if (decoded_stats) |stats| {
        if (summary.scene_id == 0 and stats.scene_id != 0) summary.scene_id = stats.scene_id;
        if (summary.star == 0 and stats.star != 0) summary.star = stats.star;
        if (stats.duration_ms > 0) {
            summary.duration_ms = @intCast(stats.duration_ms);
        } else if (stats.duration_sec > 0) {
            summary.duration_ms = @as(u64, @intCast(stats.duration_sec)) *| 1000;
        }
    }
    if (summary.duration_ms == 0 and fr.total_time > 0) {
        summary.duration_ms = fr.total_time;
    }

    // Priority 1: FightResult.#6 BattleStatistics holds raw HP damage, anomaly breakdown, and skill totals.
    // ReportHadalRoomInfoCsReq / FightResult.#40 BattleDataRecord carry UI contribution weights in basis points
    // (~10,000 total across the squad) rather than raw HP damage, so only attach their auxiliary metrics here.
    if (decoded_stats) |stats| {
        if (stats.avatar_list.items.len > 0 or stats.buddy_list.items.len > 0) {
            summary.source = .battle_stats;
            for (stats.avatar_list.items) |av| {
                const dmg = clampDamage(av.damage);
                const merged = mergeSummaryMember(&summary, .{
                    .id = av.avatar_id,
                    .is_buddy = false,
                    .damage = dmg,
                    .dps = Session.BattleSummary.computeDps(dmg, summary.duration_ms),
                });
                if (merged) {
                    std.log.warn(
                        "Battle statistics contains duplicate avatar_id={d} in single settlement packet (extra_damage={d})",
                        .{ av.avatar_id, dmg },
                    );
                }
            }
            for (stats.buddy_list.items) |b| {
                const dmg = clampDamage(b.damage);
                _ = mergeSummaryMember(&summary, .{
                    .id = b.buddy_id,
                    .is_buddy = true,
                    .damage = dmg,
                    .dps = Session.BattleSummary.computeDps(dmg, summary.duration_ms),
                });
            }
            for (summary.members[0..summary.member_count]) |*member| {
                if (!member.is_buddy) fillAvatarSkillAndAnomaly(arena, decoded_stats, member, &summary.degraded);
            }
            attachContributionShares(&summary, active_battle, fr.battle_data_record);
            summary.total_dps = Session.BattleSummary.computeDps(summary.total_damage, summary.duration_ms);
            logBattleStatsTrace(stats, &summary, trace_info);
            return summary;
        }
    }

    // Priority 2 (fallback when BattleStatistics is absent/empty/degraded): accumulated hadal rooms.
    if (active_battle) |active| switch (active) {
        .hadal => |current| if (current.room_count > 0) {
            summary.source = .hadal_rooms;
            const RoomsAgg = struct {
                members: [Session.BattleSummary.max_members]Session.BattleSummary.Member = @splat(.{}),
                count: usize = 0,
                truncated: bool = false,
                extra_damage: u64 = 0,

                fn add(self: *@This(), is_buddy: bool, raw: Session.RoomSummary.Member) void {
                    for (self.members[0..self.count]) |*existing| {
                        if (existing.is_buddy == is_buddy and existing.id == raw.id) {
                            existing.damage +|= raw.damage;
                            existing.stun +|= raw.stun;
                            existing.anomaly +|= raw.anomaly;
                            existing.recover +|= raw.recover;
                            existing.shield +|= raw.shield;
                            return;
                        }
                    }
                    if (self.count < self.members.len) {
                        self.members[self.count] = .{
                            .id = raw.id,
                            .is_buddy = is_buddy,
                            .damage = raw.damage,
                            .stun = raw.stun,
                            .anomaly = raw.anomaly,
                            .recover = raw.recover,
                            .shield = raw.shield,
                        };
                        self.count += 1;
                    } else {
                        self.truncated = true;
                        self.extra_damage +|= raw.damage;
                    }
                }
            };
            var agg: RoomsAgg = .{};
            for (current.roomSlice()) |room| {
                for (room.avatarSlice()) |av| agg.add(false, av);
                if (room.buddy) |buddy| agg.add(true, buddy);
            }
            for (agg.members[0..agg.count]) |m| {
                var member = m;
                member.dps = Session.BattleSummary.computeDps(member.damage, summary.duration_ms);
                summary.appendMember(member);
            }
            summary.total_damage +|= agg.extra_damage;
            if (agg.truncated) summary.truncated = true;
            summary.total_dps = Session.BattleSummary.computeDps(summary.total_damage, summary.duration_ms);
            return summary;
        },
        .boss, .training => {},
    };

    // Priority 3 (fallback): FightResult.#40 battle_data_record.
    if (fr.battle_data_record) |record| {
        const has_avatars = record.avatar_member_list.items.len > 0;
        const has_buddy = if (record.buddy_member_data) |b| b.buddy_id != 0 else false;
        if (has_avatars or has_buddy) {
            summary.source = .battle_data_record;
            for (record.avatar_member_list.items) |m| {
                _ = mergeSummaryMember(&summary, .{
                    .id = m.avatar_id,
                    .is_buddy = false,
                    .damage = m.damage,
                    .dps = Session.BattleSummary.computeDps(m.damage, summary.duration_ms),
                    .stun = m.stun,
                    .anomaly = m.element_abnormal_accumulation,
                    .recover = m.recover,
                    .shield = m.shield,
                });
            }
            if (record.buddy_member_data) |b| if (b.buddy_id != 0) {
                _ = mergeSummaryMember(&summary, .{
                    .id = b.buddy_id,
                    .is_buddy = true,
                    .damage = b.damage,
                    .dps = Session.BattleSummary.computeDps(b.damage, summary.duration_ms),
                    .stun = b.stun,
                    .anomaly = b.element_abnormal_accumulation,
                    .recover = b.recover,
                    .shield = b.shield,
                });
            };
            summary.total_dps = Session.BattleSummary.computeDps(summary.total_damage, summary.duration_ms);
            return summary;
        }
    }

    summary.source = .none;
    return summary;
}

fn logBattleStatsTrace(stats: pb.BattleStatistics, summary: *const Session.BattleSummary, trace_info: bool) void {
    const header_fmt =
        "Battle settlement trace: zone={d} layer={d} scene={d} duration_ms={d} raw_avatars={d} raw_buddies={d} total_damage={d} total_dps={d}";
    const header_args = .{
        summary.zone_id,
        summary.layer_index,
        summary.scene_id,
        summary.duration_ms,
        stats.avatar_list.items.len,
        stats.buddy_list.items.len,
        summary.total_damage,
        summary.total_dps,
    };
    if (trace_info) std.log.info(header_fmt, header_args) else std.log.debug(header_fmt, header_args);
    for (stats.avatar_list.items) |av| {
        var skill0_dmg: u64 = 0;
        var named_skill_dmg: u64 = 0;
        for (av.skill_list.items) |sk| {
            const d = clampDamage(sk.damage);
            if (sk.skill_id == 0) {
                skill0_dmg +|= d;
            } else {
                named_skill_dmg +|= d;
            }
        }
        var anomaly_sum: u64 = 0;
        for (av.anomaly_list.items) |an| anomaly_sum +|= clampDamage(an.damage);
        const av_fmt =
            "  avatar={d} raw_damage={d} skill_damage={d} named_skills={d} skill0={d} anomaly_sum={d} skill_entries={d}";
        const av_args = .{
            av.avatar_id,
            av.damage,
            av.skill_damage,
            named_skill_dmg,
            skill0_dmg,
            anomaly_sum,
            av.skill_list.items.len,
        };
        if (trace_info) std.log.info(av_fmt, av_args) else std.log.debug(av_fmt, av_args);
    }
}

fn attachContributionShares(
    summary: *Session.BattleSummary,
    active_battle: ?Session.ActiveBattle,
    fight_record: ?pb.BattleDataRecord,
) void {
    const addAux = struct {
        fn apply(s: *Session.BattleSummary, is_buddy: bool, id: u32, stun: u32, anomaly: u32, recover: u32, shield: u32) void {
            for (s.members[0..s.member_count]) |*existing| {
                if (existing.is_buddy == is_buddy and existing.id == id) {
                    existing.stun +|= stun;
                    existing.anomaly +|= anomaly;
                    existing.recover +|= recover;
                    existing.shield +|= shield;
                    return;
                }
            }
        }
    }.apply;

    if (active_battle) |active| switch (active) {
        .hadal => |current| if (current.room_count > 0) {
            for (current.roomSlice()) |room| {
                for (room.avatarSlice()) |av| addAux(summary, false, av.id, av.stun, av.anomaly, av.recover, av.shield);
                if (room.buddy) |buddy| addAux(summary, true, buddy.id, buddy.stun, buddy.anomaly, buddy.recover, buddy.shield);
            }
            return;
        },
        .boss, .training => {},
    };
    if (fight_record) |record| {
        for (record.avatar_member_list.items) |m| {
            addAux(summary, false, m.avatar_id, m.stun, m.element_abnormal_accumulation, m.recover, m.shield);
        }
        if (record.buddy_member_data) |b| if (b.buddy_id != 0) {
            addAux(summary, true, b.buddy_id, b.stun, b.element_abnormal_accumulation, b.recover, b.shield);
        };
    }
}

test "collect handles huge member/skill/anomaly counts and marks degraded on skill-aggregation OOM" {
    const gpa = std.testing.allocator;
    var prep_arena: std.heap.ArenaAllocator = .init(gpa);
    defer prep_arena.deinit();
    const pa = prep_arena.allocator();

    // 1. Huge member & skill/anomaly counts: 320 avatars, 40 buddies, 300 skills (with duplicates) and 64 anomalies.
    var stats: pb.BattleStatistics = .{ .duration_ms = 20_000, .result = 1, .star = 3 };
    var lead: pb.BattleAvatarStats = .{ .avatar_id = 1011, .damage = 10_000_000 };
    for (0..300) |s_idx| {
        try lead.skill_list.append(pa, .{
            .skill_id = @intCast(1011001 + (s_idx % 150)),
            .skill_type = @intCast((s_idx % 7) + 1),
            .damage = @intCast(1000 + s_idx * 10),
        });
    }
    for (0..64) |a_idx| {
        try lead.anomaly_list.append(pa, .{ .anomaly_type = @intCast(a_idx + 1), .count = 1, .damage = 5000 });
    }
    try stats.avatar_list.append(pa, lead);
    for (1..320) |i| {
        try stats.avatar_list.append(pa, .{ .avatar_id = @intCast(2000 + i), .damage = 100 });
    }
    for (0..40) |i| {
        try stats.buddy_list.append(pa, .{ .buddy_id = @intCast(54000 + i), .damage = 50 });
    }
    const raw = try codec.encodeAlloc(.main, pa, stats);

    {
        var work_arena: std.heap.ArenaAllocator = .init(gpa);
        defer work_arena.deinit();
        const s = collect(work_arena.allocator(), null, .{ .result = 1, .battle_stats_raw = raw }, 1234);
        try std.testing.expect(!s.degraded);
        try std.testing.expect(s.truncated);
        try std.testing.expectEqual(@as(u8, Session.BattleSummary.max_members), s.member_count);
        try std.testing.expectEqual(@as(u64, 10_000_000 + 319 * 100 + 40 * 50), s.total_damage);
        try std.testing.expectEqual(@as(u64, 64 * 5000), s.memberSlice()[0].anomaly_damage);
        const top = s.memberSlice()[0].topSkills();
        try std.testing.expectEqual(@as(usize, Session.BattleSummary.max_top_skills), top.len);
        // Skill 1011150 (s_idx=149 & 299) has the highest merged damage: (1000+1490) + (1000+2990) = 6480.
        try std.testing.expectEqual(@as(u32, 1011150), top[0].skill_id);
        try std.testing.expectEqual(@as(u64, 6480), top[0].damage);
        for (1..top.len) |idx| {
            try std.testing.expect(top[idx - 1].damage >= top[idx].damage);
        }
    }

    // 2. Incremental FailingAllocator across every allocation point inside collect() (including skill aggregation):
    //    never panics, never leaks, and always marks degraded whenever any decode or skill-aggregation alloc fails.
    var small_stats: pb.BattleStatistics = .{ .duration_ms = 10_000, .result = 1 };
    var av: pb.BattleAvatarStats = .{ .avatar_id = 1011, .damage = 50_000 };
    for (0..32) |i| {
        try av.skill_list.append(pa, .{ .skill_id = @intCast(1011001 + i), .skill_type = 1, .damage = @intCast(100 + i) });
    }
    try small_stats.avatar_list.append(pa, av);
    const small_raw = try codec.encodeAlloc(.main, pa, small_stats);

    var saw_skill_oom_degraded = false;
    var fail_idx: usize = 0;
    while (fail_idx < 128) : (fail_idx += 1) {
        var arena_state: std.heap.ArenaAllocator = .init(gpa);
        defer arena_state.deinit();
        var failing = std.testing.FailingAllocator.init(arena_state.allocator(), .{ .fail_index = fail_idx, .resize_fail_index = 0 });
        const s = collect(failing.allocator(), null, .{ .result = 1, .battle_stats_raw = small_raw }, 5678);
        if (failing.has_induced_failure) {
            try std.testing.expect(s.degraded);
            if (s.source == .battle_stats) saw_skill_oom_degraded = true;
        } else {
            try std.testing.expect(!s.degraded);
            try std.testing.expectEqual(@as(usize, Session.BattleSummary.max_top_skills), s.memberSlice()[0].topSkills().len);
            break;
        }
    }
    try std.testing.expect(saw_skill_oom_degraded);
}

test "anomalyTypeName maps all 14 verified anomaly_type IDs in ZH and EN with fallback and live fixture cross-check" {
    const cases = [_]struct { id: u32, zh: []const u8, en: []const u8 }{
        .{ .id = 3, .zh = "冻结", .en = "Freeze" },
        .{ .id = 6, .zh = "灼烧", .en = "Burn" },
        .{ .id = 27, .zh = "感电", .en = "Shock" },
        .{ .id = 30, .zh = "灼烧", .en = "Burn" },
        .{ .id = 31, .zh = "感电", .en = "Shock" },
        .{ .id = 33, .zh = "侵蚀", .en = "Corruption" },
        .{ .id = 34, .zh = "侵蚀", .en = "Corruption" },
        .{ .id = 35, .zh = "强击", .en = "Assault" },
        .{ .id = 36, .zh = "碎冰", .en = "Shatter" },
        .{ .id = 37, .zh = "霜寒", .en = "Frostbite" },
        .{ .id = 38, .zh = "紊乱", .en = "Disorder" },
        .{ .id = 39, .zh = "风化", .en = "Windswept" },
        .{ .id = 40, .zh = "乱流", .en = "Vortex" },
        .{ .id = 41, .zh = "流明异常", .en = "Luminize" },
    };
    var buf: [64]u8 = undefined;
    for (cases) |tc| {
        try std.testing.expectEqualStrings(tc.zh, anomalyTypeName(tc.id, false).?);
        try std.testing.expectEqualStrings(tc.en, anomalyTypeName(tc.id, true).?);
        try std.testing.expectEqualStrings(tc.zh, formatAnomalyTypeName(&buf, tc.id, false));
        try std.testing.expectEqualStrings(tc.en, formatAnomalyTypeName(&buf, tc.id, true));
    }

    // Unknown/other IDs return null from anomalyTypeName and format cleanly with fallback.
    for ([_]u32{ 0, 1, 32, 99, 999 }) |unknown_id| {
        try std.testing.expectEqual(@as(?[]const u8, null), anomalyTypeName(unknown_id, false));
        try std.testing.expectEqual(@as(?[]const u8, null), anomalyTypeName(unknown_id, true));
    }
    try std.testing.expectEqualStrings("异常#999", formatAnomalyTypeName(&buf, 999, false));
    try std.testing.expectEqualStrings("Anomaly #999", formatAnomalyTypeName(&buf, 999, true));

    // Tiny fallback buffer must never panic.
    var tiny: [4]u8 = undefined;
    try std.testing.expectEqualStrings("Anomaly", formatAnomalyTypeName(&tiny, 999, true));
    try std.testing.expectEqualStrings("异常", formatAnomalyTypeName(&tiny, 999, false));

    // Cross-check against real captured 3277B EndBattleCsReq fixture (anomaly_type 31 & 38).
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const req = try codec.decodeBorrowed(.main, pb.EndBattleCsReq, a, &protocol.test_end_battle_sample);
    const summary = collect(a, null, req.fight_result, 123456);
    try std.testing.expect(!summary.degraded);
    try std.testing.expectEqual(@as(usize, 3), summary.memberSlice().len);
    const lead = summary.memberSlice()[0];
    try std.testing.expectEqual(@as(u32, 1651), lead.id);
    const anomalies = lead.topAnomalies();
    try std.testing.expectEqual(@as(usize, 2), anomalies.len);
    // Sorted by damage descending: Disorder (38, 2_188_079, x8) then Shock (31, 490_881, x11).
    try std.testing.expectEqual(@as(u32, 38), anomalies[0].anomaly_type);
    try std.testing.expectEqual(@as(u32, 8), anomalies[0].count);
    try std.testing.expectEqual(@as(u64, 2_188_079), anomalies[0].damage);
    try std.testing.expectEqualStrings("紊乱", anomalyTypeName(anomalies[0].anomaly_type, false).?);
    try std.testing.expectEqualStrings("Disorder", anomalyTypeName(anomalies[0].anomaly_type, true).?);

    try std.testing.expectEqual(@as(u32, 31), anomalies[1].anomaly_type);
    try std.testing.expectEqual(@as(u32, 11), anomalies[1].count);
    try std.testing.expectEqual(@as(u64, 490_881), anomalies[1].damage);
    try std.testing.expectEqualStrings("感电", anomalyTypeName(anomalies[1].anomaly_type, false).?);
    try std.testing.expectEqualStrings("Shock", anomalyTypeName(anomalies[1].anomaly_type, true).?);
}

test "collect keeps consecutive settlements for identical stage and squad strictly isolated" {
    const gpa = std.testing.allocator;
    var prep_arena: std.heap.ArenaAllocator = .init(gpa);
    defer prep_arena.deinit();
    const pa = prep_arena.allocator();

    const hadal_battle: Session.ActiveBattle = .{ .hadal = .init(.{
        .zone_id = 6905511,
        .layer_id = 69055113,
        .layer_index = 3,
        .sub_layer_index = 0,
        .layer_item_id = 0,
        .first_room_avatars = .fromSlice(&.{ 1601, 1571, 1661 }),
        .second_room_avatars = .{},
        .first_room_buddy_id = 54024,
        .second_room_buddy_id = 0,
        .scene_id = 6900103,
        .quest_id = 1227090003,
        .play_type_id = 15,
        .local_play_type = 0,
        .enemy_scale = 0,
    }) };

    // Run 1 payload: 70.735s clear.
    var run1: pb.BattleStatistics = .{ .scene_id = 6900103, .duration_ms = 70_735, .result = 1 };
    var av1_r1: pb.BattleAvatarStats = .{ .avatar_id = 1601, .damage = 193_090_567 };
    try av1_r1.skill_list.append(pa, .{ .skill_id = 0, .damage = 67_011_461 });
    try av1_r1.skill_list.append(pa, .{ .skill_id = 1601010, .damage = 29_725_858 });
    try run1.avatar_list.append(pa, av1_r1);
    try run1.avatar_list.append(pa, .{ .avatar_id = 1571, .damage = 15_881_412 });
    try run1.buddy_list.append(pa, .{ .buddy_id = 54024, .damage = 176_011 });
    const raw1 = try codec.encodeAlloc(.main, pa, run1);

    // Run 2 payload: 51.866s clear on the exact same boss & squad, with independent per-member totals.
    var run2: pb.BattleStatistics = .{ .scene_id = 6900103, .duration_ms = 51_866, .result = 1 };
    var av1_r2: pb.BattleAvatarStats = .{ .avatar_id = 1601, .damage = 411_563_291 };
    try av1_r2.skill_list.append(pa, .{ .skill_id = 0, .damage = 301_890_839 });
    try av1_r2.skill_list.append(pa, .{ .skill_id = 1601010, .damage = 15_596_860 });
    try run2.avatar_list.append(pa, av1_r2);
    try run2.avatar_list.append(pa, .{ .avatar_id = 1571, .damage = 7_644_060 });
    try run2.buddy_list.append(pa, .{ .buddy_id = 54024, .damage = 119_703 });
    const raw2 = try codec.encodeAlloc(.main, pa, run2);

    var arena1: std.heap.ArenaAllocator = .init(gpa);
    defer arena1.deinit();
    const s1 = collect(arena1.allocator(), hadal_battle, .{ .result = 1, .battle_stats_raw = raw1 }, 1000);

    var arena2: std.heap.ArenaAllocator = .init(gpa);
    defer arena2.deinit();
    const s2 = collect(arena2.allocator(), hadal_battle, .{ .result = 1, .battle_stats_raw = raw2 }, 2000);

    try std.testing.expectEqual(@as(u64, 193_090_567 + 15_881_412 + 176_011), s1.total_damage);
    try std.testing.expectEqual(@as(u64, 411_563_291 + 7_644_060 + 119_703), s2.total_damage);
    // Run 2 reflects only Run 2's packet (no carryover from Run 1 on any member or skill).
    try std.testing.expectEqual(@as(u64, 7_644_060), s2.memberSlice()[1].damage);
    try std.testing.expectEqual(@as(u64, 119_703), s2.memberSlice()[2].damage);
    try std.testing.expectEqual(@as(u64, 301_890_839), s2.memberSlice()[0].topSkills()[0].damage);
    try std.testing.expectEqual(@as(u64, 15_596_860), s2.memberSlice()[0].topSkills()[1].damage);
    try std.testing.expectEqual(Session.BattleSummary.computeDps(s2.total_damage, 51_866), s2.total_dps);
}
