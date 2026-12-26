// SPDX-License-Identifier: AGPL-3.0-only
const std = @import("std");
const Assets = @import("assets.zig");

pub const CombatPauseRevision = enum {
    v2_3,
    v3_1,

    pub fn label(self: CombatPauseRevision) [:0]const u8 {
        return switch (self) {
            .v2_3 => "v2.3",
            .v3_1 => "v3.1",
        };
    }

    pub fn baseQuestId(self: CombatPauseRevision) u32 {
        return switch (self) {
            .v2_3 => 12680000,
            .v3_1 => 12810000,
        };
    }
};

pub const CombatPause = struct {
    revision: CombatPauseRevision = .v3_1,
    stage_index: u8 = 1,

    pub fn questId(self: CombatPause) error{InvalidTrainingStage}!u32 {
        if (self.stage_index < 1 or self.stage_index > 6) return error.InvalidTrainingStage;
        return self.revision.baseQuestId() + self.stage_index;
    }
};

pub const CombatPauseStage = struct {
    name_zh: [:0]const u8,
    name_en: [:0]const u8,
};

const combat_pause_v2_3 = [6]CombatPauseStage{
    .{ .name_zh = "死路屠夫", .name_en = "Dead End Butcher" },
    .{ .name_zh = "尼尼微", .name_en = "Nineveh" },
    .{ .name_zh = "多佩冈亚·简", .name_en = "Doppelganger - Jane" },
    .{ .name_zh = "暗渊惩戒者", .name_en = "Thanatos of the Abyss" },
    .{ .name_zh = "汉斯", .name_en = "Hans" },
    .{ .name_zh = "秽蚀·多佩冈亚·「变节者」", .name_en = "Miasma Doppelganger - Rebel" },
};

const combat_pause_v3_1 = [6]CombatPauseStage{
    .{ .name_zh = "异构·基塔布鲁", .name_en = "Hetero Kitabulu" },
    .{ .name_zh = "多佩冈亚·星徽·比利", .name_en = "Doppelganger - Starlight Billy" },
    .{ .name_zh = "秽息司祭", .name_en = "Miasma Priest" },
    .{ .name_zh = "牲鬼·凶魁愚者", .name_en = "Sacrifice - Bringer Fool" },
    .{ .name_zh = "「空域戒戍者」", .name_en = "Airspace Sentinel" },
    .{ .name_zh = "蜕生·蝎骸", .name_en = "Molted Scorchshell" },
};

pub fn combatPauseStage(revision: CombatPauseRevision, stage_index: u8) ?CombatPauseStage {
    if (stage_index < 1 or stage_index > 6) return null;
    return switch (revision) {
        .v2_3 => combat_pause_v2_3[stage_index - 1],
        .v3_1 => combat_pause_v3_1[stage_index - 1],
    };
}

pub const TrainingOverride = union(enum) {
    none,
    combat_pause: CombatPause,
};

pub const ResolvedTarget = struct {
    source: enum { training, combat_pause },
    quest_id: u32,
    battle_event_id: u32,
    local_play_type: u32,
    play_type_id: u32,
    quest_type: u32,
};

pub fn validateOverride(override: TrainingOverride, assets: *const Assets) !void {
    switch (override) {
        .none => {},
        .combat_pause => |cp| {
            _ = try resolveActivity(assets, try cp.questId());
        },
    }
}

pub fn resolveTarget(override: TrainingOverride, assets: *const Assets, requested_quest_id: u32) !ResolvedTarget {
    return switch (override) {
        .none => blk: {
            const training = assets.findTraining(requested_quest_id) orelse return error.UnsupportedTraining;
            if (training.id == assets.free_training.id) {
                break :blk .{
                    .source = .training,
                    .quest_id = training.id,
                    .battle_event_id = training.battle_event_id,
                    .local_play_type = 290,
                    .play_type_id = 19,
                    .quest_type = 0,
                };
            }
            const event = assets.findBattleEvent(training.battle_event_id) orelse return error.UnknownScene;
            const play_type = assets.findPlayTypeByLocal(event.local_play_type) orelse return error.InvalidSceneType;
            break :blk .{
                .source = .training,
                .quest_id = training.id,
                .battle_event_id = training.battle_event_id,
                .local_play_type = event.local_play_type,
                .play_type_id = play_type.id,
                .quest_type = 0,
            };
        },
        .combat_pause => |cp| resolveActivity(assets, try cp.questId()),
    };
}

fn resolveActivity(assets: *const Assets, quest_id: u32) !ResolvedTarget {
    const entry = assets.findActivityBattle(quest_id) orelse return error.UnsupportedTraining;
    const event = assets.findBattleEvent(entry.battle_event_id) orelse return error.UnknownScene;
    const play_type = assets.findPlayTypeByLocal(event.local_play_type) orelse return error.InvalidSceneType;
    return .{
        .source = .combat_pause,
        .quest_id = entry.id,
        .battle_event_id = entry.battle_event_id,
        .local_play_type = event.local_play_type,
        .play_type_id = play_type.id,
        .quest_type = 20,
    };
}

test "combat pause stages and native training quests resolve against active Phlegon assets" {
    const io = std.testing.io;
    var dir = try std.Io.Dir.cwd().openDir(io, "assets/phlegon", .{});
    defer dir.close(io);
    var assets = try Assets.load(std.testing.allocator, io, dir);
    defer assets.deinit();

    for ([_]CombatPauseRevision{ .v2_3, .v3_1 }) |rev| {
        for (1..7) |idx| {
            const stage_idx: u8 = @intCast(idx);
            try std.testing.expect(combatPauseStage(rev, stage_idx) != null);
            try validateOverride(.{ .combat_pause = .{ .revision = rev, .stage_index = stage_idx } }, &assets);
        }
    }
    try std.testing.expect(combatPauseStage(.v2_3, 0) == null);
    try std.testing.expect(combatPauseStage(.v3_1, 7) == null);
    // All 120 training quests resolve.
    for (assets.trainings) |tr| {
        _ = try resolveTarget(.none, &assets, tr.id);
    }
}
