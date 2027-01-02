const std = @import("std");
const protocol = @import("protocol");
const game = @import("game");
pub const Store = @import("store");
pub const Backups = Store.Backups;
const transport = @import("transport.zig");
const http = @import("http.zig");
pub const Config = @import("config.zig");
pub const Profile = @import("profile.zig");
pub const Hotfix = @import("hotfix.zig");
pub const client_version = Profile.version;
pub const protocol_pe_timestamp: u32 = protocol.aethon_desc.pe_timestamp;

comptime {
    if (!std.mem.eql(u8, Profile.version, protocol.aethon_desc.client_version)) {
        @compileError("Server profile.version (" ++ Profile.version ++ ") does not match Aethon descriptor client_version (" ++ protocol.aethon_desc.client_version ++ ")");
    }
}
pub const PlayerView = @import("player_view.zig");
const Io = std.Io;
const pb = protocol.pb;
const kcp = protocol.kcp;

fn isEnglishConsole() bool {
    return @hasDecl(@import("root"), "english_server_console") and @import("root").english_server_console;
}

// Standalone console messages use English; desktop status and management text use Chinese.
fn serverText(comptime chinese: []const u8, comptime english: []const u8) []const u8 {
    return if (isEnglishConsole()) english else chinese;
}

pub const State = enum { stopped, starting, running, stopping, save_failed, failed };
pub const default_idle_timeout_ms: u32 = 60_000;
pub const schedule_nodes = game.Hadal.assault_nodes;
pub const shiyu_schedule_nodes = game.Hadal.shiyu_nodes;
pub const BackupRequest = struct { uid: ?u32 = null, label: []const u8 = "" };
pub const ManagementCommand = union(enum) {
    inspect: u32,
    kick: u32,
    save: u32,
    edit: struct { uid: u32, source: []const u8 },
    apply_loadout: struct { uid: u32, source: []const u8 },
    cleanup_discs: struct { uid: u32, mode: game.DiscCleanup.Mode },
    schedule: []const u8,
    backup: BackupRequest,
    delete_account: Backups.Deletion,
    training_override: game.Training.TrainingOverride,
    practice_override: game.Hadal.PracticeOverride,
};
pub const BattleHistory = @import("battle_history.zig");
pub const BattleSummary = BattleHistory.BattleSummary;
pub const BattleLoadoutSnapshot = BattleHistory.BattleLoadoutSnapshot;
pub const BattleRecord = BattleHistory.BattleRecord;
pub const battle_history_capacity: usize = BattleHistory.capacity;

pub const Snapshot = struct {
    state: State = .stopped,
    player_uid: u32 = 0,
    dirty: bool = false,
    save_pending: bool = false,
    online: bool = false,
    admin_pending: bool = false,
    admin_ok: bool = false,
    admin_token: u64 = 0,
    schedule_zones: [schedule_nodes.len]u32 = (game.Hadal.Calendar{}).zones,
    shiyu_zones: [shiyu_schedule_nodes.len]u32 = (game.Hadal.Calendar{}).shiyu_zones,
    training_override: game.Training.TrainingOverride = .none,
    practice_override: game.Hadal.PracticeOverride = .none,
    battle_summary_seq: u64 = 0,
    battle_summary_count: u16 = 0,
    hotfix: Hotfix.Summary = .{},
    admin_result: [256:0]u8 = @splat(0),
    detail: [512:0]u8 = @splat(0),
};

/// Stable-address owner of the worker and GUI mailbox. Config paths are borrowed
/// until join. The view is read-only presentation data, never a writable Player.
pub const Host = struct {
    io: Io,
    allocator: std.mem.Allocator,
    config_path: []const u8,
    on_game_trace: ?GameTrace.Listener = null,
    idle_timeout_ms: u32 = default_idle_timeout_ms,
    data_override: ?[]const u8 = null,
    running_data_dir: ?[]const u8 = null, // borrowed from the worker config under the mailbox mutex
    admin_path: ?[]const u8 = null,
    admin_target: u32 = 0,
    pending_command: ?ManagementCommand = null,
    session_generation: u64 = 0,
    submitted_session: ?u64 = null,
    management_done: Io.Event = .is_set,
    player_ids: std.ArrayList(u32) = .empty,
    player_view: ?PlayerView = null,
    rotations: []const game.Assets.Rotation = &.{}, // borrowed while the worker owns Assets
    shiyu_rotations: []const game.Assets.Rotation = &.{}, // borrowed while the worker owns Assets
    assets: ?*const game.Assets = null, // borrowed while the worker owns Assets
    battle_history: BattleHistory = .{},
    battle_monitor: std.atomic.Value(u8) = .init(@bitCast(BattleHistory.MonitorConfig{})),
    on_update: ?*const fn () void = null,
    mutex: Io.Mutex = .init,
    view: Snapshot = .{},
    commands: std.atomic.Value(u8) = .init(0),
    stop_requested: std.atomic.Value(bool) = .init(false),
    auto_backup: std.atomic.Value(bool) = .init(false),
    stopped_operation: bool = false, // guarded by mutex; excludes start during file work
    wake: Io.Event = .unset,
    done: std.atomic.Value(bool) = .init(true),
    finished: Io.Event = .is_set,
    future: ?Io.Future(void) = null,

    pub fn snapshot(host: *Host) Snapshot {
        host.mutex.lockUncancelable(host.io);
        defer host.mutex.unlock(host.io);
        return host.view;
    }

    pub fn start(host: *Host) !void {
        host.mutex.lockUncancelable(host.io);
        if (!host.done.load(.acquire) or host.stopped_operation) {
            host.mutex.unlock(host.io);
            return error.AlreadyRunning;
        }
        host.done.store(false, .release);
        host.mutex.unlock(host.io);
        host.join();
        host.commands.store(0, .release);
        host.stop_requested.store(false, .release);
        host.wake.reset();
        host.mutex.lockUncancelable(host.io);
        host.resetTransientStateLocked();
        host.mutex.unlock(host.io);
        host.publish(.starting, 0, false, false, serverText("正在加载配置与版本输入", "Loading configuration and version data"), .{});
        host.finished.reset();
        host.future = host.io.concurrent(worker, .{host}) catch |err| {
            host.done.store(true, .release);
            host.finished.set(host.io);
            host.publish(.failed, 0, false, false, serverText("启动后台服务失败：{t}", "Could not start the service worker ({t})"), .{err});
            return err;
        };
    }

    fn resetTransientStateLocked(host: *Host) void {
        host.view.save_pending = false;
        host.view.admin_pending = false;
        host.view.admin_ok = false;
        host.view.admin_token = 0;
        host.view.admin_result[0] = 0;
        host.battle_history = .{};
        host.view.battle_summary_seq = 0;
        host.view.battle_summary_count = 0;
    }

    /// Owns the stopped data directory until endStoppedOperation. No service
    /// start may race an import/restore or stopped manual backup.
    pub fn beginStoppedOperation(host: *Host) !void {
        host.mutex.lockUncancelable(host.io);
        defer host.mutex.unlock(host.io);
        if (!host.done.load(.acquire)) return error.ServiceNotStopped;
        if (host.stopped_operation) return error.FileOperationBusy;
        host.stopped_operation = true;
    }

    pub fn endStoppedOperation(host: *Host) void {
        host.mutex.lockUncancelable(host.io);
        defer host.mutex.unlock(host.io);
        host.stopped_operation = false;
    }

    pub fn requestStop(host: *Host) void {
        host.stop_requested.store(true, .release);
        _ = host.commands.fetchOr(1, .release);
        host.wake.set(host.io);
    }

    pub fn requestSave(host: *Host) void {
        host.mutex.lockUncancelable(host.io);
        host.view.save_pending = true;
        host.mutex.unlock(host.io);
        _ = host.commands.fetchOr(2, .release);
        host.wake.set(host.io);
        if (host.on_update) |notify| notify();
    }

    /// Called after the GUI observes done, or while a CLI waits for normal stop.
    pub fn join(host: *Host) void {
        if (host.future) |*future| {
            future.await(host.io);
            host.future = null;
        }
    }

    fn awaitCommand(host: *Host) Io.Cancelable!u8 {
        while (true) {
            // A producer racing this reset also leaves its bit in commands.
            host.wake.reset();
            const bits = host.commands.swap(0, .acq_rel);
            if (bits != 0) return bits;
            try host.wake.wait(host.io);
        }
    }

    fn signalManagement(host: *Host) void {
        if (host.player_view) |*view| view.deinit(host.allocator);
        host.player_view = null;
        host.view.admin_token += 1;
        host.view.admin_pending = true;
        host.view.admin_ok = false;
        host.management_done.reset();
        _ = host.commands.fetchOr(4, .release);
        host.wake.set(host.io);
    }

    pub fn submit(host: *Host, command: ManagementCommand) !void {
        if (command == .delete_account) return error.DeletionPreviewDirectoryRequired;
        host.mutex.lockUncancelable(host.io);
        defer host.mutex.unlock(host.io);
        try host.submitLocked(command);
    }

    pub fn submitTrainingOverride(host: *Host, override: game.Training.TrainingOverride) !u64 {
        host.mutex.lockUncancelable(host.io);
        defer host.mutex.unlock(host.io);
        try host.submitLocked(.{ .training_override = override });
        return host.view.admin_token;
    }

    pub fn submitPracticeOverride(host: *Host, override: game.Hadal.PracticeOverride) !u64 {
        host.mutex.lockUncancelable(host.io);
        defer host.mutex.unlock(host.io);
        try host.submitLocked(.{ .practice_override = override });
        return host.view.admin_token;
    }

    pub fn submitSchedule(host: *Host, changes: []const game.Hadal.Change) !u64 {
        if (changes.len == 0) return error.EmptyScheduleChange;
        var bytes = std.Io.Writer.Allocating.init(host.allocator);
        defer bytes.deinit();
        std.zon.stringify.serialize(changes, .{ .whitespace = false }, &bytes.writer) catch |err| switch (err) {
            error.WriteFailed => return error.OutOfMemory,
        };
        host.mutex.lockUncancelable(host.io);
        defer host.mutex.unlock(host.io);
        try host.submitLocked(.{ .schedule = bytes.written() });
        return host.view.admin_token;
    }

    pub fn submitCleanupDiscs(host: *Host, uid: u32, mode: game.DiscCleanup.Mode) !u64 {
        if (uid == 0) return error.InvalidUid;
        host.mutex.lockUncancelable(host.io);
        defer host.mutex.unlock(host.io);
        try host.submitLocked(.{ .cleanup_discs = .{ .uid = uid, .mode = mode } });
        return host.view.admin_token;
    }

    pub fn submitApplyLoadout(host: *Host, uid: u32, source: []const u8) !u64 {
        if (uid == 0) return error.InvalidUid;
        host.mutex.lockUncancelable(host.io);
        defer host.mutex.unlock(host.io);
        try host.submitLocked(.{ .apply_loadout = .{ .uid = uid, .source = source } });
        return host.view.admin_token;
    }

    pub fn submitEdit(host: *Host, uid: u32, source: []const u8) !u64 {
        if (uid == 0) return error.InvalidUid;
        host.mutex.lockUncancelable(host.io);
        defer host.mutex.unlock(host.io);
        try host.submitLocked(.{ .edit = .{ .uid = uid, .source = source } });
        return host.view.admin_token;
    }

    pub fn submitInspect(host: *Host, uid: u32) !u64 {
        if (uid == 0) return error.InvalidUid;
        host.mutex.lockUncancelable(host.io);
        defer host.mutex.unlock(host.io);
        try host.submitLocked(.{ .inspect = uid });
        return host.view.admin_token;
    }

    pub const LoadoutPlanSummary = struct {
        counts: game.Loadout.PlanCounts = .{},
        create_weapons: usize = 0,
        create_discs: usize = 0,
    };

    /// Computes a read-only loadout diff preview while holding `host.mutex` so
    /// the worker-owned `Assets` pointer cannot be invalidated mid-plan.
    pub fn planLoadoutFromView(
        host: *Host,
        allocator: std.mem.Allocator,
        view: *const PlayerView,
        spec: game.Loadout.Spec,
    ) !?LoadoutPlanSummary {
        host.mutex.lockUncancelable(host.io);
        defer host.mutex.unlock(host.io);
        const assets_ptr = host.assets orelse return null;
        var arena: std.heap.ArenaAllocator = .init(allocator);
        defer arena.deinit();
        const planned = try game.Loadout.planFromView(arena.allocator(), view, assets_ptr, spec);
        return .{
            .counts = planned.counts,
            .create_weapons = planned.create_weapons,
            .create_discs = planned.create_discs,
        };
    }

    pub fn submitBackupForDirectory(host: *Host, uid: ?u32, label: []const u8, expected_data: []const u8) !void {
        try host.submitForDirectory(.{ .backup = .{ .uid = uid, .label = label } }, expected_data);
    }

    pub fn submitDeletionForDirectory(host: *Host, selection: Backups.Deletion, expected_data: []const u8) !void {
        try host.submitForDirectory(.{ .delete_account = selection }, expected_data);
    }

    fn submitForDirectory(host: *Host, command: ManagementCommand, expected_data: []const u8) !void {
        host.mutex.lockUncancelable(host.io);
        defer host.mutex.unlock(host.io);
        const running_dir = host.running_data_dir orelse return error.ServiceNotRunning;
        if (!std.mem.eql(u8, expected_data, running_dir)) return error.BackupDirectoryChanged;
        try host.submitLocked(command);
    }

    fn setRunningDirectory(host: *Host, directory: ?[]const u8) void {
        host.mutex.lockUncancelable(host.io);
        defer host.mutex.unlock(host.io);
        host.running_data_dir = directory;
    }

    pub fn copyRunningDataDir(host: *Host, allocator: std.mem.Allocator) !?[]u8 {
        host.mutex.lockUncancelable(host.io);
        defer host.mutex.unlock(host.io);
        const dir = host.running_data_dir orelse return null;
        return try allocator.dupe(u8, dir);
    }

    fn submitLocked(host: *Host, command: ManagementCommand) !void {
        if (host.view.state != .running or host.stop_requested.load(.acquire)) return error.ServiceNotRunning;
        if (host.view.admin_pending) return error.ManagementBusy;
        const input: ?[]const u8 = switch (command) {
            .edit => |edit| edit.source,
            .apply_loadout => |req| req.source,
            .schedule => |source| source,
            .backup => |req| blk: {
                if (req.label.len > 128) return error.OperationTooLarge;
                break :blk null;
            },
            .delete_account => |selection| blk: {
                if (host.view.online and host.view.player_uid == selection.account.uid) return error.AccountOnline;
                break :blk null;
            },
            .kick, .save, .inspect, .cleanup_discs, .training_override, .practice_override => null,
        };
        if (input) |source| if (source.len > 128 * 1024) return error.OperationTooLarge;
        host.pending_command = switch (command) {
            .edit => |edit| .{ .edit = .{ .uid = edit.uid, .source = try host.allocator.dupe(u8, edit.source) } },
            .apply_loadout => |req| .{ .apply_loadout = .{ .uid = req.uid, .source = try host.allocator.dupe(u8, req.source) } },
            .schedule => |source| .{ .schedule = try host.allocator.dupe(u8, source) },
            .backup => |req| .{ .backup = .{ .uid = req.uid, .label = if (req.label.len != 0) try host.allocator.dupe(u8, req.label) else "" } },
            else => command,
        };
        host.admin_target = switch (command) {
            .edit => |edit| edit.uid,
            .apply_loadout => |req| req.uid,
            .cleanup_discs => |req| req.uid,
            .save, .kick, .inspect => |uid| uid,
            .schedule, .training_override, .practice_override => 0,
            .backup => |req| req.uid orelse 0,
            .delete_account => |selection| selection.account.uid,
        };
        host.submitted_session = if (host.view.online and host.view.player_uid == host.admin_target) host.session_generation else null;
        host.signalManagement();
    }

    fn verifySubmittedSession(host: *const Host, target_is_online: bool) !void {
        const current: ?u64 = if (target_is_online) host.session_generation else null;
        if (current != host.submitted_session) return error.TargetSessionChanged;
    }

    pub fn waitManagement(host: *Host) void {
        host.management_done.waitUncancelable(host.io);
    }

    /// Transfers a completed inspect result. Release it with host.allocator.
    pub fn takePlayerView(host: *Host) ?PlayerView {
        host.mutex.lockUncancelable(host.io);
        defer host.mutex.unlock(host.io);
        if (host.view.admin_pending or !host.view.admin_ok) return null;
        const view = host.player_view;
        host.player_view = null;
        return view;
    }

    pub fn accountIds(host: *Host, allocator: std.mem.Allocator) ![]u32 {
        host.mutex.lockUncancelable(host.io);
        defer host.mutex.unlock(host.io);
        return allocator.dupe(u32, host.player_ids.items);
    }

    pub fn rotationOptions(host: *Host, allocator: std.mem.Allocator) ![]game.Assets.Rotation {
        host.mutex.lockUncancelable(host.io);
        defer host.mutex.unlock(host.io);
        return allocator.dupe(game.Assets.Rotation, host.rotations);
    }

    fn setRotationOptions(host: *Host, rotations: []const game.Assets.Rotation) void {
        host.mutex.lockUncancelable(host.io);
        defer host.mutex.unlock(host.io);
        host.rotations = rotations;
    }

    pub fn shiyuRotationOptions(host: *Host, allocator: std.mem.Allocator) ![]game.Assets.Rotation {
        host.mutex.lockUncancelable(host.io);
        defer host.mutex.unlock(host.io);
        return allocator.dupe(game.Assets.Rotation, host.shiyu_rotations);
    }

    fn setShiyuRotationOptions(host: *Host, rotations: []const game.Assets.Rotation) void {
        host.mutex.lockUncancelable(host.io);
        defer host.mutex.unlock(host.io);
        host.shiyu_rotations = rotations;
    }

    fn registerPlayer(host: *Host, uid: u32) !void {
        host.mutex.lockUncancelable(host.io);
        defer host.mutex.unlock(host.io);
        for (host.player_ids.items, 0..) |id, i| {
            if (id == uid) return;
            if (id > uid) return host.player_ids.insert(host.allocator, i, uid);
        }
        try host.player_ids.append(host.allocator, uid);
    }

    fn unregisterPlayer(host: *Host, uid: u32) void {
        host.mutex.lockUncancelable(host.io);
        defer host.mutex.unlock(host.io);
        if (std.mem.indexOfScalar(u32, host.player_ids.items, uid)) |i| _ = host.player_ids.orderedRemove(i);
    }

    fn publishCalendar(host: *Host, calendar: *const game.Hadal.Calendar) void {
        host.mutex.lockUncancelable(host.io);
        defer host.mutex.unlock(host.io);
        host.view.schedule_zones = calendar.zones;
        host.view.shiyu_zones = calendar.shiyu_zones;
    }

    fn publishTrainingOverride(host: *Host, override: game.Training.TrainingOverride) void {
        host.mutex.lockUncancelable(host.io);
        host.view.training_override = override;
        host.mutex.unlock(host.io);
        if (host.on_update) |notify| notify();
    }

    fn publishPracticeOverride(host: *Host, override: game.Hadal.PracticeOverride) void {
        host.mutex.lockUncancelable(host.io);
        host.view.practice_override = override;
        host.mutex.unlock(host.io);
        if (host.on_update) |notify| notify();
    }

    fn setAssets(host: *Host, assets_ptr: ?*const game.Assets) void {
        host.mutex.lockUncancelable(host.io);
        defer host.mutex.unlock(host.io);
        host.assets = assets_ptr;
    }

    pub fn resolveAvatarName(host: *Host, avatar_id: u32, buf: []u8) ?[]const u8 {
        host.mutex.lockUncancelable(host.io);
        defer host.mutex.unlock(host.io);
        const locale: game.Assets.Locale = if (isEnglishConsole()) .en else .zh_cn;
        return BattleHistory.resolveAvatarName(host.assets, locale, avatar_id, buf);
    }

    pub fn resolveSkillName(host: *Host, skill_id: u32, skill_type: u32, buf: []u8) []const u8 {
        host.mutex.lockUncancelable(host.io);
        defer host.mutex.unlock(host.io);
        const locale: game.Assets.Locale = if (isEnglishConsole()) .en else .zh_cn;
        return BattleHistory.resolveSkillName(host.assets, locale, skill_id, skill_type, buf);
    }

    pub fn battleNameLookup(host: *Host) BattleHistory.NameLookup {
        const Callbacks = struct {
            fn avatarName(ctx: *anyopaque, avatar_id: u32, buf: []u8) ?[]const u8 {
                const h: *Host = @ptrCast(@alignCast(ctx));
                return h.resolveAvatarName(avatar_id, buf);
            }

            fn skillName(ctx: *anyopaque, skill_id: u32, skill_type: u32, buf: []u8) []const u8 {
                const h: *Host = @ptrCast(@alignCast(ctx));
                return h.resolveSkillName(skill_id, skill_type, buf);
            }
        };
        return .{
            .context = @ptrCast(host),
            .avatar_name = Callbacks.avatarName,
            .skill_name = Callbacks.skillName,
        };
    }

    pub fn setBattleMonitor(host: *Host, cfg: BattleHistory.MonitorConfig) void {
        host.battle_monitor.store(@bitCast(cfg), .release);
    }

    pub fn battleMonitor(host: *const Host) BattleHistory.MonitorConfig {
        return @bitCast(host.battle_monitor.load(.acquire));
    }

    fn peekNextBattleSeq(host: *Host) u64 {
        host.mutex.lockUncancelable(host.io);
        defer host.mutex.unlock(host.io);
        return host.battle_history.next_seq;
    }

    pub fn recordBattleSummary(host: *Host, summary: BattleSummary) u64 {
        return host.recordBattleRecord(summary, .{});
    }

    pub fn recordBattleRecord(host: *Host, summary: BattleSummary, loadout: BattleLoadoutSnapshot) u64 {
        host.mutex.lockUncancelable(host.io);
        const seq = host.battle_history.append(summary, loadout);
        host.view.battle_summary_seq = seq;
        host.view.battle_summary_count = @intCast(host.battle_history.count);
        host.mutex.unlock(host.io);
        if (host.on_update) |notify| notify();
        return seq;
    }

    pub fn latestBattleSummary(host: *Host) ?BattleSummary {
        host.mutex.lockUncancelable(host.io);
        defer host.mutex.unlock(host.io);
        return host.battle_history.latest();
    }

    pub fn copyBattleSummaries(host: *Host, out: []BattleSummary) usize {
        host.mutex.lockUncancelable(host.io);
        defer host.mutex.unlock(host.io);
        return host.battle_history.copyNewestFirst(out);
    }

    pub fn copyBattleRecord(host: *Host, index_from_latest: usize) ?BattleRecord {
        host.mutex.lockUncancelable(host.io);
        defer host.mutex.unlock(host.io);
        return host.battle_history.recordAtNewest(index_from_latest);
    }

    fn publishHotfixSummary(host: *Host, summary: Hotfix.Summary) void {
        host.mutex.lockUncancelable(host.io);
        host.view.hotfix = summary;
        host.mutex.unlock(host.io);
        if (host.on_update) |notify| notify();
    }

    fn zoneOwnerLabel(owner: game.Hadal.ZoneOwner, english: bool) []const u8 {
        return switch (owner) {
            .assault_trial => if (english) "Deadly Assault Trial" else "危局试炼",
            .assault_extreme => if (english) "Deadly Assault Extreme" else "危局绝境",
            .shiyu_critical => if (english) "Shiyu Critical Node" else "式舆剧变节点",
            .fixed_hadal => if (english) "a fixed Shiyu or training entrance" else "常驻式舆或训练入口",
            .unknown => if (english) "another rotation group" else "其他日程分组",
        };
    }

    fn finishScheduleIssue(host: *Host, issue: game.Hadal.UpdateIssue) void {
        switch (issue.kind) {
            .not_editable_entrance => host.finishAdmin(false, serverText(
                "日程未修改：仅支持修改式舆剧变节点（1）、危局试炼 1（9）与危局绝境 1（16）（入口 {d} 使用固定默认期号）。",
                "Schedule unchanged: only entrances 1 (Shiyu), 9 (Trial 1), and 16 (Extreme 1) are editable (entrance {d} is fixed).",
            ), .{issue.entrance_id}),
            .wrong_group => {
                const entrance_name = game.Hadal.scheduleNodeName(issue.entrance_id) orelse "日程入口";
                if (isEnglishConsole()) {
                    const other = zoneOwnerLabel(issue.zone_owner, true);
                    host.finishAdmin(false, "Schedule unchanged: entrance {d} cannot use zone {d} (belongs to {s}). Use status to list available zones.", .{ issue.entrance_id, issue.zone_id, other });
                } else {
                    const other = zoneOwnerLabel(issue.zone_owner, false);
                    host.finishAdmin(false, "日程未修改：{s} 不能使用期号 {d}（属于{s}）。", .{ entrance_name, issue.zone_id, other });
                }
            },
            .unknown_zone => {
                const entrance_name = game.Hadal.scheduleNodeName(issue.entrance_id) orelse "日程入口";
                if (isEnglishConsole()) {
                    host.finishAdmin(false, "Schedule unchanged: entrance {d} zone {d} does not exist in current templates. Use status to list available zones.", .{ issue.entrance_id, issue.zone_id });
                } else {
                    host.finishAdmin(false, "日程未修改：{s} 的期号 {d} 不存在于当前版本模板中。", .{ entrance_name, issue.zone_id });
                }
            },
        }
    }

    fn finishAdmin(host: *Host, ok: bool, comptime fmt: []const u8, args: anytype) void {
        host.mutex.lockUncancelable(host.io);
        host.view.admin_pending = false;
        host.view.admin_ok = ok;
        _ = std.fmt.bufPrintSentinel(&host.view.admin_result, fmt, args, 0) catch {
            const fallback = serverText("操作结果过长，请核对所选账号或日程。", "Result exceeds the display limit. Check the selected account or schedule.");
            @memcpy(host.view.admin_result[0..fallback.len], fallback);
            host.view.admin_result[fallback.len] = 0;
        };
        if (host.pending_command) |command| switch (command) {
            .edit => |edit| host.allocator.free(edit.source),
            .apply_loadout => |req| host.allocator.free(req.source),
            .schedule => |source| host.allocator.free(source),
            .backup => |req| if (req.label.len != 0) host.allocator.free(req.label),
            .kick, .save, .inspect, .cleanup_discs, .delete_account, .training_override, .practice_override => {},
        };
        host.pending_command = null;
        host.management_done.set(host.io);
        host.mutex.unlock(host.io);
        if (host.on_update) |notify| notify();
    }

    fn finishSave(host: *Host) void {
        host.mutex.lockUncancelable(host.io);
        host.view.save_pending = false;
        host.mutex.unlock(host.io);
        if (host.on_update) |notify| notify();
    }

    fn publish(host: *Host, state: State, uid: u32, dirty: bool, online: bool, comptime fmt: []const u8, args: anytype) void {
        var buffer: [512]u8 = undefined;
        const detail = std.fmt.bufPrintSentinel(&buffer, fmt, args, 0) catch serverText("错误详情过长；请检查配置路径与日志", "Details exceed the display limit. Check the configuration path and logs.");
        host.mutex.lockUncancelable(host.io);
        if (host.view.state == state and host.view.player_uid == uid and host.view.dirty == dirty and
            host.view.online == online and std.mem.eql(u8, std.mem.sliceTo(&host.view.detail, 0), detail))
        {
            host.mutex.unlock(host.io);
            return;
        }
        if (online and (!host.view.online or uid != host.view.player_uid)) host.session_generation += 1;
        host.view.state = state;
        host.view.player_uid = uid;
        host.view.dirty = dirty;
        host.view.online = online;
        @memcpy(host.view.detail[0..detail.len], detail);
        host.view.detail[detail.len] = 0;
        host.mutex.unlock(host.io);
        if (host.on_update) |notify| notify();
    }

    fn worker(host: *Host) void {
        defer {
            if (host.snapshot().admin_pending) host.finishAdmin(false, serverText("服务已停止，管理操作未执行。", "The service stopped before the management operation ran."), .{});
            host.mutex.lockUncancelable(host.io);
            host.view.save_pending = false;
            host.player_ids.deinit(host.allocator);
            host.player_ids = .empty;
            if (host.player_view) |*view| view.deinit(host.allocator);
            host.player_view = null;
            host.mutex.unlock(host.io);
            host.done.store(true, .release);
            host.finished.set(host.io);
            if (host.on_update) |notify| notify();
        }
        run(host) catch |err| {
            if (host.snapshot().state != .failed)
                host.publish(.failed, 0, false, false, serverText("Phaethon 运行失败：{t}；配置：{s}", "Phaethon failed ({t}) using configuration {s}"), .{ err, host.config_path });
            // The GUI retains the path-bearing detail. Keep the error code in
            // metadata-only logs so path redaction cannot erase the cause.
            std.log.err("Phaethon failed: {t}", .{err});
        };
    }
};

/// Metadata for correlating local test actions. The listener never receives a
/// payload, player identifier, address or session secret.
pub const GameTrace = struct {
    pub const Listener = *const fn (u64, GameTrace) void;
    kind: enum { begin, auth, rx, queued, end },
    cmd: u16 = 0,
    packet: u32 = 0,
    ack: u32 = 0,

    pub fn log(sequence: u64, event: GameTrace) void {
        switch (event.kind) {
            .begin, .end => std.log.info("Game trace #{d} {t}", .{ sequence, event.kind }),
            .auth => std.log.info("Game trace #{d} auth cmd={d}", .{ sequence, event.cmd }),
            .rx, .queued => std.log.info("Game trace #{d} {t} cmd={d} packet={d} ack={d}", .{ sequence, event.kind, event.cmd, event.packet, event.ack }),
        }
    }
};

const Connection = struct {
    address: Io.net.IpAddress,
    transport: kcp.Session,
    last_rx_ms: u32,
    pad: protocol.Xorpad = protocol.Xorpad.initial,
    account: ?*Store.Record = null,
    session: game.Session = .{},
    next_packet: u32 = 1,
    on_trace: ?GameTrace.Listener = null,
    trace_sequence: u64 = 0,

    fn trace(connection: *Connection, event: GameTrace) void {
        const notify = connection.on_trace orelse return;
        connection.trace_sequence += 1;
        notify(connection.trace_sequence, event);
    }
};

const Runtime = struct {
    host: *Host,
    keys: protocol.crypto.Keys,
    assets: *const game.Assets,
    store: *Store,
    endpoints: *transport.Endpoints,
    dispatch: *const http.Dispatch,
    calendar: game.Hadal.Calendar,
    training_override: game.Training.TrainingOverride = .none,
    practice_override: game.Hadal.PracticeOverride = .none,
    connection: ?Connection = null,
    // Retained across failed saves; accepting another account is forbidden.
    unsaved: ?*Store.Record = null,
    current: ?*Store.Record = null,
    game_save_due: ?u32 = null, // first change opens one coalesced one-second window
    unhandled_ids: std.bit_set.Static(1 << 16) = .empty,
    last_game_action: []const u8 = "authentication",
    recent_unhandled: [16]u16 = undefined,
    recent_count: usize = 0,
    unhandled_count: u64 = 0,
    unhandled_receipts: u64 = 0,
    packet_arena: std.heap.ArenaAllocator,
    recv_buffer: std.ArrayList(u8) = .empty,
    send_buffer: std.ArrayList(u8) = .empty,
    kcp_output: kcp.Output,

    fn deinit(runtime: *Runtime) void {
        if (runtime.connection) |*connection| connection.transport.deinit();
        runtime.kcp_output.deinit();
        runtime.send_buffer.deinit(runtime.host.allocator);
        runtime.recv_buffer.deinit(runtime.host.allocator);
        runtime.packet_arena.deinit();
    }

    fn hasDirtyRecord(runtime: *const Runtime) bool {
        for (runtime.store.records.items) |record| if (record.dirty) return true;
        return false;
    }

    fn report(runtime: *Runtime, state: State, comptime fmt: []const u8, args: anytype) void {
        const record = runtime.current;
        const uid: u32 = if (record) |r| if (r.data.player) |p| @backingInt(p.uid) else 0 else 0;
        const stopped_accepting = state == .running and runtime.host.stop_requested.load(.acquire);
        runtime.host.publish(if (stopped_accepting) .stopping else state, uid, runtime.hasDirtyRecord(), runtime.connection != null and runtime.connection.?.account != null, fmt, args);
    }

    fn saveCurrent(runtime: *Runtime) !void {
        if (runtime.current) |record| {
            runtime.store.save(record) catch |err| {
                runtime.unsaved = record;
                runtime.report(.running, serverText("保存失败：{t}；保留内存状态，请排除写入问题后重试", "Save failed ({t}). Changes remain in memory. Restore write access and retry."), .{err});
                return err;
            };
            if (runtime.unsaved == record) runtime.unsaved = null;
            runtime.report(.running, serverText("当前账号已保存", "Current account saved"), .{});
        }
    }

    fn saveAllDirty(runtime: *Runtime) !void {
        var saved_any = false;
        var first_err: ?anyerror = null;
        for (runtime.store.records.items) |record| {
            if (!record.dirty and record != runtime.current) continue;
            runtime.store.saveSynced(record) catch |err| {
                if (runtime.current == record) runtime.unsaved = record;
                if (first_err == null) first_err = err;
                continue;
            };
            if (runtime.unsaved == record) runtime.unsaved = null;
            saved_any = true;
        }
        if (first_err) |err| {
            runtime.report(.running, serverText("保存失败：{t}；保留内存状态，请排除写入问题后重试", "Save failed ({t}). Changes remain in memory. Restore write access and retry."), .{err});
            return err;
        }
        if (saved_any) {
            runtime.report(.running, serverText("当前账号已保存", "Current account saved"), .{});
        }
    }

    fn disconnect(runtime: *Runtime, reason: u32) !void {
        if (runtime.connection) |*connection| {
            runtime.game_save_due = null;
            runtime.summarizeUnhandled();
            const packet = (kcp.Control{ .kind = .disconnect, .conv = connection.transport.conv, .token = connection.transport.token, .userdata = reason }).encode();
            runtime.endpoints.game.send(runtime.host.io, &connection.address, &packet) catch |err|
                std.log.warn("UDP disconnect notification failed: {t}", .{err});
            const account = connection.account;
            connection.trace(.{ .kind = .end });
            connection.transport.deinit();
            runtime.connection = null;
            if (account) |record| {
                if (record.dirty) runtime.store.saveSynced(record) catch |err| {
                    runtime.unsaved = record;
                    runtime.report(.running, serverText("离线保存失败：{t}；未保存对象已保留，暂不可切换账号", "Disconnect save failed ({t}). The account remains in memory. Retry saving before switching accounts."), .{err});
                    return err;
                };
                runtime.unsaved = null;
                runtime.report(.running, serverText("游戏已离线，状态已保存", "Game disconnected and account saved"), .{});
                std.log.info("Player UID {d} disconnected", .{record.data.id});
            }
        }
    }

    fn flushUnhandledContext(runtime: *Runtime) void {
        if (runtime.recent_count == 0) return;
        if (runtime.host.on_game_trace != null) {
            std.log.info("First seen after {s}: unhandled IDs {any}", .{ runtime.last_game_action, runtime.recent_unhandled[0..runtime.recent_count] });
        }
        runtime.recent_count = 0;
    }

    fn summarizeUnhandled(runtime: *Runtime) void {
        runtime.flushUnhandledContext();
        runtime.last_game_action = "authentication";
        if (runtime.unhandled_count == 0) return;
        if (runtime.host.on_game_trace != null) {
            std.log.info("Unhandled game messages: {d} across {d} command IDs ({d} receipts queued)", .{ runtime.unhandled_count, runtime.unhandled_ids.count(), runtime.unhandled_receipts });
        }
        runtime.unhandled_ids = .empty;
        runtime.unhandled_count = 0;
        runtime.unhandled_receipts = 0;
    }

    fn processSdkHttp(runtime: *Runtime, request: *transport.Request) !void {
        const arena = request.arena.allocator();
        const response = blk: {
            if (request.method != .POST and request.method != .GET) break :blk http.method_not_allowed;
            const action = http.parseSdk(arena, request.target, request.body, &runtime.keys) catch |err| switch (err) {
                error.NotFound => break :blk http.not_found,
                error.BadRequest => break :blk http.bad_request,
                error.UnsupportedClientPatch => break :blk http.sdkFailure(.incompatible_patch),
                else => return err,
            };
            if (action == .config) break :blk http.sdk_config;
            if (request.method != .POST) break :blk http.method_not_allowed;
            const record = switch (action) {
                .login => |credentials| runtime.store.createOrLogin(credentials.account, credentials.password) catch |err| switch (err) {
                    error.WrongPassword => break :blk http.sdkFailure(.wrong_password),
                    error.NameTooLong => break :blk http.sdkFailure(.name_too_long),
                    error.InvalidAccountName, error.InvalidPassword => break :blk http.bad_request,
                    else => return err,
                },
                .verify, .combo => |credentials| runtime.store.verifyToken(credentials.account_id, credentials.token) orelse
                    break :blk http.sdkFailure(.invalid_token),
                .config => unreachable,
            };
            break :blk try http.sdkSuccess(arena, if (action == .combo) .combo else .account, .{ .id = record.data.id, .name = record.data.name, .token = record.data.token });
        };
        try request.respond(runtime.host.io, @fromBackingInt(@intCast(response.status)), response.content_type, response.body, response.location);
    }

    fn processUdp(runtime: *Runtime, incoming: Io.net.IncomingMessage) !void {
        const io = runtime.host.io;
        const now = milliseconds(io);
        if (incoming.data.len == kcp.Control.size) {
            const control = try kcp.Control.decode(incoming.data);
            switch (control.kind) {
                .connect => {
                    if (runtime.unsaved != null) return error.UnsavedAccount;
                    if (runtime.connection) |*existing| {
                        if (existing.account == null and existing.address.eql(&incoming.from)) {
                            existing.last_rx_ms = now;
                            const reply = (kcp.Control{ .kind = .send_back_conv, .conv = existing.transport.conv, .token = existing.transport.token, .userdata = 0 }).encode();
                            try runtime.endpoints.game.send(io, &incoming.from, &reply);
                            return;
                        }
                        // The local client can exit without sending disconnect.
                        // Keep only the new session, but save the old account
                        // first; a failed save must block replacement.
                        try runtime.disconnect(0);
                    }
                    var random: [8]u8 = undefined;
                    try io.randomSecure(&random);
                    const conv = std.mem.readInt(u32, random[0..4], .little) | 1;
                    const token = std.mem.readInt(u32, random[4..8], .little);
                    runtime.connection = .{
                        .address = incoming.from,
                        .transport = .init(runtime.host.allocator, conv, token),
                        .last_rx_ms = now,
                        .session = .{ .trace_enabled = runtime.host.on_game_trace != null },
                        .on_trace = runtime.host.on_game_trace,
                    };
                    runtime.connection.?.trace(.{ .kind = .begin });
                    const reply = (kcp.Control{ .kind = .send_back_conv, .conv = conv, .token = token, .userdata = 0 }).encode();
                    try runtime.endpoints.game.send(io, &incoming.from, &reply);
                },
                .disconnect => if (runtime.connection) |connection| {
                    if (connection.address.eql(&incoming.from) and control.conv == connection.transport.conv and control.token == connection.transport.token)
                        try runtime.disconnect(0);
                },
                .send_back_conv => return error.UnexpectedControl,
            }
            return;
        }
        const connection = if (runtime.connection) |*value| value else return error.NoSession;
        if (!connection.address.eql(&incoming.from)) return error.UnexpectedPeer;
        try connection.transport.input(incoming.data, now);
        connection.last_rx_ms = now;
        // Flush pending ACKs even if a packet handler exits early with an error.
        var flushed = false;
        defer if (!flushed and runtime.connection != null) {
            runtime.flush(now) catch |flush_err|
                std.log.warn("Deferred KCP flush failed: {t}", .{flush_err});
        };
        defer if (runtime.recv_buffer.capacity > 64 * 1024) {
            runtime.recv_buffer.clearAndFree(runtime.host.allocator);
        };
        var handled_game = false;
        while (true) {
            const ready = connection.transport.receiveInto(&runtime.recv_buffer, runtime.host.allocator) catch |err| {
                if (connection.account != null and err == error.InvalidFragment) {
                    runtime.report(.running, serverText("游戏请求处理失败：{t}", "Game request failed ({t})"), .{err});
                    std.log.warn("Game request rejected: {t}", .{err});
                    continue;
                }
                return err;
            };
            if (!ready) break;
            const packet = runtime.recv_buffer.items;
            defer _ = runtime.packet_arena.reset(.{ .retain_with_limit = 256 * 1024 });
            const a = runtime.packet_arena.allocator();
            if (connection.account == null) {
                const request = try protocol.handshake.parseFirst(a, packet);
                connection.trace(.{ .kind = .auth, .cmd = pb.cmdId(pb.main.PlayerGetTokenCsReq).? });
                const id = try std.fmt.parseInt(u32, request.account_uid, 10);
                const account = runtime.store.verifyToken(id, request.token) orelse return error.InvalidToken;
                if (runtime.unsaved != null) return error.UnsavedAccount;
                var random: [8]u8 = undefined;
                try io.randomSecure(&random);
                const server_random = std.mem.readInt(u64, &random, .little);
                const session_pad = try protocol.handshake.derivePad(&runtime.keys, request.client_rand_key, server_random);
                const player = runtime.store.ensurePlayer(account) catch |err| {
                    if (account.data.player != null and account.dirty) {
                        runtime.current = account;
                        runtime.unsaved = account;
                        try runtime.host.registerPlayer(account.data.id);
                    }
                    return err;
                };
                const reply = try protocol.handshake.Reply.init(&runtime.keys, io, server_random);
                try runtime.host.registerPlayer(@backingInt(player.uid));
                // Match the reference's explicit zero packet/ack fields (08 00 58 00).
                try runtime.sendDirect(connection, &protocol.Xorpad.initial, pb.cmdId(pb.main.PlayerGetTokenScRsp).?, .init, reply.message(@backingInt(player.uid)));
                connection.pad = session_pad;
                connection.account = account;
                runtime.current = account;
                runtime.report(.running, serverText("游戏认证完成", "Game authentication completed"), .{});
                std.log.info("Player UID {d} connected", .{@backingInt(player.uid)});
            } else {
                const outcome = runtime.handleAuthenticatedPacket(connection, packet, a, now) catch |err| switch (err) {
                    error.OutOfMemory => return err,
                    else => {
                        runtime.report(.running, serverText("游戏请求处理失败：{t}", "Game request failed ({t})"), .{err});
                        std.log.warn("Game request rejected: {t}", .{err});
                        continue;
                    },
                };
                switch (outcome) {
                    .unhandled => {},
                    .handled => handled_game = true,
                    .logout => {
                        flushed = true;
                        runtime.flush(now) catch |flush_err|
                            std.log.warn("Logout KCP flush failed: {t}", .{flush_err});
                        runtime.disconnect(0) catch |save_err|
                            std.log.warn("Logout disconnect save failed: {t}", .{save_err});
                        return;
                    },
                }
            }
        }
        if (handled_game) {
            if (connection.account) |account| {
                if (runtime.unsaved != account) runtime.report(.running, serverText("游戏服务运行中", "Game service running"), .{});
            }
        }
        flushed = true;
        try runtime.flush(now);
    }

    const PacketOutcome = enum { unhandled, handled, logout };

    fn handleAuthenticatedPacket(runtime: *Runtime, connection: *Connection, packet: []u8, a: std.mem.Allocator, now: u32) !PacketOutcome {
        const io = runtime.host.io;
        const decoded = try protocol.frame.decode(packet, &connection.pad);
        if (decoded.consumed != packet.len) return error.TrailingFrameBytes;
        const head = try pb.decodeBorrowed(.stable, pb.stable.PacketHead, a, decoded.head);
        connection.trace(.{ .kind = .rx, .cmd = decoded.command, .packet = head.packet_id, .ack = head.ack_packet_id });
        const account = connection.account.?;
        const result = game.Messages.handle(a, runtime.assets, account.editPlayer(), &connection.session, decoded.command, decoded.body, head.packet_id, @intCast(@divTrunc(Io.Timestamp.now(io, .real).nanoseconds, std.time.ns_per_ms)), &runtime.calendar, &runtime.training_override, &runtime.practice_override) catch |err| switch (err) {
            error.UnsupportedCommand => {
                if (!runtime.unhandled_ids.isSet(decoded.command)) {
                    if (runtime.host.on_game_trace != null) {
                        const kind: []const u8 = if (head.packet_id == 0) "no reply requested" else "receipt only";
                        if (game.Messages.requestName(decoded.command)) |name| {
                            std.log.warn("Unhandled {s} (cmd {d}, packet {d}, {s})", .{ name, decoded.command, head.packet_id, kind });
                        } else {
                            std.log.debug("Unhandled cmd {d}, packet {d}, {s}", .{ decoded.command, head.packet_id, kind });
                        }
                    }
                    runtime.unhandled_ids.set(decoded.command);
                    runtime.recent_unhandled[runtime.recent_count] = decoded.command;
                    runtime.recent_count += 1;
                    if (runtime.recent_count == runtime.recent_unhandled.len) runtime.flushUnhandledContext();
                }
                runtime.unhandled_count += 1;
                // Acknowledge unhandled requests with an empty receipt; notifications need no reply.
                if (head.packet_id != 0) {
                    try runtime.sendFrame(connection, &connection.pad, pb.cmdId(pb.main.DummyScRsp).?, .{ .packet_id = connection.next_packet, .ack_packet_id = head.packet_id }, "");
                    connection.next_packet +%= 1;
                    runtime.unhandled_receipts += 1;
                }
                return .unhandled;
            },
            else => return err,
        };
        if (game.Messages.activity(decoded.command)) |action| {
            if (!std.mem.eql(u8, action, runtime.last_game_action)) {
                runtime.flushUnhandledContext();
                runtime.last_game_action = action;
            }
        }
        if (account.dirty and runtime.unsaved != account and runtime.game_save_due == null)
            runtime.game_save_due = now +% 1000;
        try runtime.queueMessages(connection, result);
        if (result.battle_summary) |summary| {
            const mon = runtime.host.battleMonitor();
            if (mon.enabled and (!mon.filter_test_stages or BattleHistory.shouldRecordMonitored(summary, runtime.assets, mon.include_vr))) {
                var published = summary;
                published.uid = if (account.data.player) |p| @backingInt(p.uid) else account.data.id;
                const ended_ms = Io.Clock.real.now(runtime.host.io).toMilliseconds();
                published.ended_unix_ms = ended_ms;
                published.started_unix_ms = ended_ms -| @as(i64, @intCast(@min(published.duration_ms, @as(u64, @intCast(std.math.maxInt(i64))))));
                const loadout: BattleHistory.BattleLoadoutSnapshot = result.battle_loadout orelse .{};
                published.seq = runtime.host.peekNextBattleSeq();
                if (mon.auto_save_reports) {
                    if (runtime.host.copyRunningDataDir(runtime.host.allocator) catch null) |data_dir| {
                        defer runtime.host.allocator.free(data_dir);
                        if (std.fs.path.join(runtime.host.allocator, &.{ data_dir, "battle-reports" }) catch null) |reports_dir| {
                            defer runtime.host.allocator.free(reports_dir);
                            _ = BattleHistory.saveStoredReport(runtime.host.allocator, runtime.host.io, reports_dir, .{
                                .summary = published,
                                .loadout = loadout,
                            }, "") catch |err| {
                                std.log.warn("Auto-save battle report failed ({t})", .{err});
                            };
                        }
                    }
                }
                _ = runtime.host.recordBattleRecord(published, loadout);
            }
        }
        return if (result.logout_requested) .logout else .handled;
    }

    fn online(runtime: *Runtime) ?*Connection {
        const connection = if (runtime.connection) |*c| c else return null;
        return if (connection.account != null) connection else null;
    }

    fn manage(runtime: *Runtime) !void {
        const host = runtime.host;
        const target = host.admin_target;
        const active = runtime.online();
        const matches = if (active) |c| c.account.?.data.id == target else false;
        const command = host.pending_command.?;
        if (command == .edit or command == .apply_loadout or command == .cleanup_discs or command == .kick) try host.verifySubmittedSession(matches);
        if (command == .edit) {
            if (matches) return runtime.applyEdit(active);
            return runtime.applyEdit(null);
        }
        if (command == .apply_loadout) {
            if (matches) return runtime.applyLoadout(active);
            return runtime.applyLoadout(null);
        }
        switch (command) {
            .cleanup_discs => |req| return runtime.applyCleanupDiscs(if (matches) active else null, req.mode),
            .delete_account => |selection| {
                if (matches) return error.AccountOnline;
                const record = runtime.store.getById(target) orelse return error.AccountNotFound;
                if (record.dirty or runtime.unsaved == record) return error.AccountUnsaved;
                const was_current = runtime.current == record;
                var safety: [128:0]u8 = @splat(0);
                Backups.deleteAccount(runtime.store, selection, &safety) catch |err| {
                    if (safety[0] == 0) return err;
                    host.finishAdmin(false, serverText("删除 UID {d} 失败（{t}）。已保留安全包 {s}，请刷新账号列表后核对。", "Could not delete UID {d} ({t}). Safety backup {s} was kept. Refresh the account list."), .{ target, err, std.mem.sliceTo(&safety, 0) });
                    return;
                };
                if (was_current) runtime.current = null;
                host.unregisterPlayer(target);
                runtime.report(.running, serverText("已删除离线账号 UID {d}", "Deleted offline account UID {d}"), .{target});
                host.finishAdmin(true, serverText("UID {d} 已删除。可从「备份文件」标签页恢复 {s}。", "Deleted UID {d}. Restore {s} from the Backup files tab if needed."), .{ target, std.mem.sliceTo(&safety, 0) });
            },
            .backup => |req| {
                defer if (runtime.unsaved) |record| if (!record.dirty) {
                    runtime.unsaved = null;
                };
                const count = try Backups.createNamed(runtime.store, req.uid, false, req.label);
                runtime.report(.running, serverText("账号已保存并备份", "Accounts saved and backed up"), .{});
                host.finishAdmin(true, serverText("已保存并备份 {d} 个账号至数据目录的 backups 文件夹。", "Saved and backed up {d} accounts to the backups folder."), .{count});
            },
            .inspect => {
                const record = try runtime.findPlayer(target);
                const view = try PlayerView.init(host.allocator, &record.data.player.?);
                host.mutex.lockUncancelable(host.io);
                host.player_view = view;
                host.mutex.unlock(host.io);
                host.finishAdmin(true, serverText("UID {d}：已读取角色 {d}、音擎 {d}、驱动盘 {d}。", "UID {d}: read {d} agents, {d} W-Engines and {d} Drive Discs."), .{ target, view.avatars.len, view.weapons.len, view.equipment.len });
            },
            .kick => {
                if (!matches) return error.PlayerNotOnline;
                const notification = runtime.sendKickNotice(active.?);
                runtime.disconnect(404) catch |err| {
                    host.finishAdmin(false, serverText("UID {d}：已断开，保存失败（{t}）。请重试保存。", "UID {d} disconnected. Save failed ({t}). Retry saving."), .{ target, err });
                    return;
                };
                notification catch |err| {
                    host.finishAdmin(false, serverText("UID {d}：已断开且已保存，断开原因通知未发出（{t}）。", "UID {d} disconnected and saved. Kick notification failed ({t})."), .{ target, err });
                    return;
                };
                host.finishAdmin(true, serverText("UID {d}：已断开，账号已保存。", "UID {d} disconnected and saved."), .{target});
            },
            .save => {
                const record = try runtime.findPlayer(target);
                runtime.store.saveSynced(record) catch |err| {
                    runtime.report(.running, serverText("所选账号保存失败：{t}，请重试保存", "Selected account save failed ({t}). Retry saving."), .{err});
                    return err;
                };
                if (runtime.unsaved == record) runtime.unsaved = null;
                runtime.report(.running, serverText("所选账号已保存", "Selected account saved"), .{});
                host.finishAdmin(true, serverText("UID {d}：账号已保存。", "UID {d} saved."), .{target});
            },
            .schedule => |source| {
                var arena: std.heap.ArenaAllocator = .init(host.allocator);
                defer arena.deinit();
                const a = arena.allocator();
                var diag: std.zon.parse.Diagnostics = undefined;
                const changes = try std.zon.parse.fromSlice([]const game.Hadal.Change, .{ .gpa = host.allocator, .arena = a, .source = try a.dupeSentinel(u8, source, 0), .diagnostics = &diag });
                if (changes.len == 0) return error.EmptyScheduleChange;
                var issue: game.Hadal.UpdateIssue = undefined;
                const next = runtime.calendar.updatedWithIssue(runtime.assets, changes, &issue) catch {
                    host.finishScheduleIssue(issue);
                    return;
                };
                var result: game.Messages.Result = .{};
                if (active != null) {
                    const unix_ms: i64 = @intCast(@divTrunc(Io.Timestamp.now(host.io, .real).nanoseconds, std.time.ns_per_ms));
                    try result.emit(a, 0, try next.notify(a, runtime.assets, unix_ms));
                }
                try next.save(host.io, runtime.store.dir);
                runtime.calendar = next;
                host.publishCalendar(&next);
                if (active) |c| runtime.queueMessages(c, result) catch |err| {
                    host.finishAdmin(false, serverText("日程期号已保存，通知入队失败（{t}）。请退出账号重登后核对。", "Schedule saved. Notification could not be queued ({t}). Sign out and back in to check."), .{err});
                    return;
                };
                host.finishAdmin(true, serverText("日程期号已保存，提交 {d} 项。请退出账号重登后生效。", "Saved {d} schedule change(s). Sign out and back in to apply them."), .{changes.len});
            },
            .training_override => |override| {
                try game.Training.validateOverride(override, runtime.assets);
                var doc: ?Config.Document = Config.readDocument(host.allocator, host.io, host.config_path) catch |err| switch (err) {
                    error.FileNotFound => null,
                    else => return err,
                };
                defer if (doc) |*d| d.deinit();
                var paths = if (doc) |d| d.paths else Config.Paths{};
                paths.training_override = override;
                try Config.savePaths(host.allocator, host.io, host.config_path, paths);
                runtime.training_override = override;
                host.publishTrainingOverride(override);
                host.finishAdmin(true, serverText("VR 训练覆写已更新，下次进入 VR 训练生效。", "VR training override updated; takes effect on next VR training entry."), .{});
            },
            .practice_override => |override| {
                try game.Hadal.validatePracticeOverride(override, runtime.assets);
                var doc: ?Config.Document = Config.readDocument(host.allocator, host.io, host.config_path) catch |err| switch (err) {
                    error.FileNotFound => null,
                    else => return err,
                };
                defer if (doc) |*d| d.deinit();
                var paths = if (doc) |d| d.paths else Config.Paths{};
                paths.practice_override = override;
                try Config.savePaths(host.allocator, host.io, host.config_path, paths);
                runtime.practice_override = override;
                host.publishPracticeOverride(override);
                switch (override) {
                    .none => host.finishAdmin(true, serverText("木桩本 Boss 练习覆写已关闭。", "Wood dummy Boss practice override disabled."), .{}),
                    .target => |t| host.finishAdmin(true, serverText("木桩本练习目标已更新（zone {d} / layer {d} / buff {d}），下次进本或重开生效。", "Practice target updated (zone {d} / layer {d} / buff {d}); applies on next entry or retry."), .{ t.zone_id, t.layer_index, t.layer_item_id }),
                }
            },
            .edit, .apply_loadout => unreachable,
        }
    }

    fn sendKickNotice(runtime: *Runtime, connection: *Connection) !void {
        const packet_id = connection.next_packet;
        try runtime.sendDirect(
            connection,
            &connection.pad,
            pb.cmdId(pb.main.PlayerKickScNotify).?,
            .{ .packet_id = packet_id, .ack_packet_id = 0 },
            pb.main.PlayerKickScNotify{ .reason = .server_close },
        );
        connection.next_packet +%= 1;
        // Flush the encrypted reason while the session pad and KCP queue still exist.
        try runtime.flush(milliseconds(runtime.host.io));
        if (connection.transport.send_queue.len != 0) return error.SendWindowFull;
    }

    fn findPlayer(runtime: *Runtime, uid: u32) !*Store.Record {
        const record = runtime.store.getById(uid) orelse return error.PlayerNotFound;
        if (record.data.player == null) return error.PlayerNotFound;
        return record;
    }

    fn applyEdit(runtime: *Runtime, connection: ?*Connection) !void {
        const host = runtime.host;
        const account = try runtime.findPlayer(host.admin_target);
        if (connection) |c| {
            if (c.account != account) return error.PlayerNotOnline;
        }
        if (runtime.unsaved == account or (connection == null and account.dirty)) return error.RetrySaveFirst;
        var arena: std.heap.ArenaAllocator = .init(host.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        const source = try a.dupeSentinel(u8, host.pending_command.?.edit.source, 0);
        var diag: std.zon.parse.Diagnostics = undefined;
        const request = std.zon.parse.fromSlice(game.Admin.Request, .{ .gpa = host.allocator, .arena = a, .source = source, .diagnostics = &diag }) catch |err| {
            if (err == error.ParseZon and diag.errors.len != 0) {
                const loc = diag.errors[0].loc;
                host.finishAdmin(false, serverText("UID {d}：操作文件第 {d} 行第 {d} 列格式错误，请检查字段和值。", "UID {d}: invalid operation file at line {d}, column {d}. Check the fields and values."), .{ host.admin_target, loc.line + 1, loc.column + 1 });
                return;
            }
            return err;
        };
        const result = game.Admin.apply(a, runtime.assets, account.editPlayer(), request) catch |err| {
            if (err != error.TargetUidMismatch) return err;
            host.finishAdmin(false, serverText("文件中的 UID {d} 与所选 UID {d} 不符，操作未执行。", "File UID {d} differs from selected UID {d}. Operation skipped."), .{ request.uid, host.admin_target });
            return;
        };
        if (account.dirty) runtime.store.saveSynced(account) catch |err| {
            if (runtime.current == account) runtime.unsaved = account;
            runtime.report(.running, serverText("账号保存失败：{t}，请重试保存", "Account save failed ({t}). Retry saving."), .{err});
            host.finishAdmin(false, serverText("UID {d}：数据已修改但保存失败（{t}），未同步到客户端。请重试保存后重新登录。", "UID {d}: updated in memory but save failed ({t}). Retry saving and sign in again."), .{ request.uid, err });
            return;
        };
        if (connection) |c| {
            runtime.report(.running, serverText("在线账号已保存", "Online account saved"), .{});
            runtime.queueMessages(c, result) catch |err| {
                host.finishAdmin(false, serverText("UID {d}：已保存，但在线同步发送失败（{t}），请重新登录查看。", "UID {d}: saved, but online sync failed to queue ({t}). Sign in again to refresh."), .{ request.uid, err });
                return;
            };
            runtime.flush(milliseconds(host.io)) catch |err| {
                host.finishAdmin(false, serverText("UID {d}：已保存，同步包发送失败（{t}），请重登确认。", "UID {d}: saved, but sync send failed ({t}). Check in game."), .{ request.uid, err });
                return;
            };
        }
        const action: []const u8, const count: usize = switch (request.operation) {
            .avatar => .{ serverText("角色", "agents"), 1 },
            .weapons => |items| .{ serverText("音擎", "W-Engines"), items.len },
            .discs => |items| .{ serverText("驱动盘", "Drive Discs"), items.len },
            .equipped_weapon => .{ serverText("已装音擎", "equipped W-Engine"), 1 },
            .equipped_disc => .{ serverText("已装驱动盘", "equipped Drive Disc"), 1 },
        };
        host.finishAdmin(true, serverText("UID {d}：已处理 {s} x {d}（{s}）", "UID {d}: {s} x {d} ({s})"), .{ request.uid, action, count, if (connection != null) @as([]const u8, serverText("已保存并同步", "saved and synced")) else serverText("离线已保存", "saved offline") });
    }

    fn applyLoadout(runtime: *Runtime, connection: ?*Connection) !void {
        const host = runtime.host;
        const uid = host.admin_target;
        const account = try runtime.findPlayer(uid);
        if (connection) |c| {
            if (c.account != account) return error.PlayerNotOnline;
        }
        if (runtime.unsaved == account or (connection == null and account.dirty)) return error.RetrySaveFirst;
        var arena: std.heap.ArenaAllocator = .init(host.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        const source = host.pending_command.?.apply_loadout.source;
        var diag: std.zon.parse.Diagnostics = undefined;
        const spec = game.Loadout.parseWithDiagnostics(host.allocator, a, source, &diag) catch |err| {
            if (err == error.ParseZon and diag.errors.len != 0) {
                const loc = diag.errors[0].loc;
                host.finishAdmin(false, serverText("UID {d}：配装文件第 {d} 行第 {d} 列格式错误。", "UID {d}: invalid loadout file at line {d}, column {d}."), .{ uid, loc.line + 1, loc.column + 1 });
                return;
            }
            return err;
        };
        const outcome = try game.Loadout.apply(a, runtime.assets, account.editPlayer(), spec);
        if (account.dirty) runtime.store.saveSynced(account) catch |err| {
            if (runtime.current == account) runtime.unsaved = account;
            runtime.report(.running, serverText("账号保存失败：{t}，请重试保存", "Account save failed ({t}). Retry saving."), .{err});
            host.finishAdmin(false, serverText("UID {d}：配装已应用但保存失败（{t}），未同步到客户端。请重试保存后重新登录。", "UID {d}: loadout applied in memory but save failed ({t}). Retry saving and sign in again."), .{ uid, err });
            return;
        };
        if (connection) |c| {
            runtime.report(.running, serverText("在线账号已保存", "Online account saved"), .{});
            runtime.queueMessages(c, outcome.result) catch |err| {
                host.finishAdmin(false, serverText("UID {d}：配装已保存，但在线同步发送失败（{t}），请重新登录查看。", "UID {d}: loadout saved, but online sync failed to queue ({t}). Sign in again to refresh."), .{ uid, err });
                return;
            };
            runtime.flush(milliseconds(host.io)) catch |err| {
                host.finishAdmin(false, serverText("UID {d}：配装已保存，同步包发送失败（{t}），请重登确认。", "UID {d}: loadout saved, but sync send failed ({t}). Check in game."), .{ uid, err });
                return;
            };
        }
        host.finishAdmin(true, serverText("UID {d}：配装完成（保留 {d} / 复用 {d} / 新建 {d} / 卸下 {d}，{s}）", "UID {d}: loadout applied (kept {d}, reused {d}, created {d}, unequipped {d}, {s})"), .{
            uid,
            outcome.counts.kept,
            outcome.counts.reused,
            outcome.counts.created,
            outcome.counts.unequipped,
            if (connection != null) @as([]const u8, serverText("已保存并同步", "saved and synced")) else serverText("离线已保存", "saved offline"),
        });
    }

    fn applyCleanupDiscs(runtime: *Runtime, connection: ?*Connection, mode: game.DiscCleanup.Mode) !void {
        const host = runtime.host;
        const uid = host.admin_target;
        const account = try runtime.findPlayer(uid);
        if (connection) |c| {
            if (c.account != account) return error.PlayerNotOnline;
        }
        if (runtime.unsaved == account or (connection == null and account.dirty)) return error.RetrySaveFirst;
        var arena: std.heap.ArenaAllocator = .init(host.allocator);
        defer arena.deinit();
        const outcome = try game.DiscCleanup.apply(arena.allocator(), runtime.assets, account.editPlayer(), mode);
        if (outcome.deleted_count == 0) {
            host.finishAdmin(true, serverText("UID {d}：没有符合条件的闲置驱动盘，未做改动（保留已装备 {d} / 已锁定 {d} / 其余 {d}）。", "UID {d}: no matching idle Drive Discs to remove (kept equipped {d}, locked {d}, other {d})."), .{
                uid, outcome.preview.equipped_kept, outcome.preview.locked_kept, outcome.preview.other_kept,
            });
            return;
        }
        if (account.dirty) runtime.store.saveSynced(account) catch |err| {
            if (runtime.current == account) runtime.unsaved = account;
            runtime.report(.running, serverText("账号保存失败：{t}，请重试保存", "Account save failed ({t}). Retry saving."), .{err});
            host.finishAdmin(false, serverText("UID {d}：驱动盘已清理但保存失败（{t}），未同步到客户端。请重试保存后重新登录。", "UID {d}: Drive Discs cleaned in memory but save failed ({t}). Retry saving and sign in again."), .{ uid, err });
            return;
        };
        if (connection) |c| {
            runtime.report(.running, serverText("在线账号已保存", "Online account saved"), .{});
            runtime.queueMessages(c, outcome.result) catch |err| {
                host.finishAdmin(false, serverText("UID {d}：驱动盘清理已保存，但在线同步发送失败（{t}），请重新登录查看。", "UID {d}: Drive Disc cleanup saved, but online sync failed to queue ({t}). Sign in again to refresh."), .{ uid, err });
                return;
            };
            runtime.flush(milliseconds(host.io)) catch |err| {
                host.finishAdmin(false, serverText("UID {d}：驱动盘清理已保存，同步包发送失败（{t}），请重登确认。", "UID {d}: Drive Disc cleanup saved, but sync send failed ({t}). Check in game."), .{ uid, err });
                return;
            };
        }
        host.finishAdmin(true, serverText("UID {d}：已清理闲置驱动盘 {d} 件（保留已装备 {d} / 已锁定 {d} / 其余 {d}，{s}）", "UID {d}: removed {d} idle Drive Disc(s) (kept equipped {d}, locked {d}, other {d}, {s})"), .{
            uid,
            outcome.deleted_count,
            outcome.preview.equipped_kept,
            outcome.preview.locked_kept,
            outcome.preview.other_kept,
            if (connection != null) @as([]const u8, serverText("已保存并同步", "saved and synced")) else serverText("离线已保存", "saved offline"),
        });
    }

    fn flush(runtime: *Runtime, now: u32) !void {
        if (runtime.connection) |*connection| {
            defer runtime.kcp_output.clear();
            try connection.transport.update(now, &runtime.kcp_output);
            for (runtime.kcp_output.datagrams.items) |packet| try runtime.endpoints.game.send(runtime.host.io, &connection.address, packet);
        }
    }

    fn queueMessages(runtime: *Runtime, connection: *Connection, result: game.Messages.Result) !void {
        for (result.outgoing.items) |message| {
            const head: pb.stable.PacketHead = .{ .packet_id = connection.next_packet, .ack_packet_id = message.reply_to };
            if (message.preframed) |raw| {
                const encoded = try protocol.frame.sealPreframed(raw, message.body.len, message.command, head, &connection.pad);
                try connection.transport.send(encoded);
                connection.trace(.{ .kind = .queued, .cmd = message.command, .packet = head.packet_id, .ack = head.ack_packet_id });
            } else {
                try runtime.sendFrame(connection, &connection.pad, message.command, head, message.body);
            }
            connection.next_packet +%= 1;
        }
    }

    fn sendDirect(runtime: *Runtime, connection: *Connection, pad: *const protocol.Xorpad, command: u16, head: pb.stable.PacketHead, message: anytype) !void {
        const encoded = try protocol.frame.encodeDirect(&runtime.send_buffer, runtime.host.allocator, .main, command, head, message, pad);
        try connection.transport.send(encoded);
        connection.trace(.{ .kind = .queued, .cmd = command, .packet = head.packet_id, .ack = head.ack_packet_id });
    }

    fn sendFrame(runtime: *Runtime, connection: *Connection, pad: *const protocol.Xorpad, command: u16, head: pb.stable.PacketHead, body: []const u8) !void {
        // Two one-byte tags, each followed by a u32 varint of at most five bytes.
        var header_bytes: [12]u8 = undefined;
        var header: Io.Writer = .fixed(&header_bytes);
        try pb.encode(.stable, &header, head);
        if (body.len > protocol.kcp.max_message_size - protocol.frame.overhead - header.end) return error.MessageTooLarge;
        const needed = protocol.frame.overhead + header.end + body.len;
        try runtime.send_buffer.ensureTotalCapacity(runtime.host.allocator, needed);
        runtime.send_buffer.items.len = needed;
        const encoded = try protocol.frame.encodeSlice(runtime.send_buffer.items, command, header.buffered(), body, pad);
        try connection.transport.send(encoded);
        connection.trace(.{ .kind = .queued, .cmd = command, .packet = head.packet_id, .ack = head.ack_packet_id });
    }
};

const DispatchContext = struct {
    dispatch: *const http.Dispatch,
    trace_enabled: bool,

    fn handle(ctx_ptr: *const anyopaque, arena: std.mem.Allocator, method: std.http.Method, target: []const u8, body: []const u8) transport.HttpReply {
        _ = body;
        const ctx: *const DispatchContext = @ptrCast(@alignCast(ctx_ptr));
        const response = if (method != .GET and method != .HEAD)
            http.method_not_allowed
        else
            ctx.dispatch.handle(arena, target);
        if (ctx.trace_enabled) {
            const path = target[0 .. std.mem.findScalar(u8, target, '?') orelse target.len];
            const body_bytes = if (method == .HEAD) 0 else response.body.len;
            std.log.info("Dispatch {t} {s}: HTTP {d}, {d} body bytes", .{ method, path, response.status, body_bytes });
        }
        return .{
            .status = @fromBackingInt(@intCast(response.status)),
            .content_type = response.content_type,
            .body = response.body,
            .location = response.location,
        };
    }
};

const Event = union(enum) {
    sdk: anyerror!transport.Request,
    udp: anyerror!Io.net.IncomingMessage,
    command: Io.Cancelable!u8,
    tick: Io.Cancelable!void,
};

fn run(host: *Host) !void {
    const io = host.io;
    const gpa = host.allocator;
    const wordmark = [_][]const u8{
        "██████╗  ██╗  ██╗  █████╗  ███████╗ ██████╗ ██╗  ██╗  █████╗  ███╗   ██╗",
        "██╔══██╗ ██║  ██║ ██╔══██╗ ██╔════╝ ╚═██╔═╝ ██║  ██║ ██╔══██╗ ████╗  ██║",
        "██████╔╝ ███████║ ███████║ █████╗     ██║   ███████║ ██║  ██║ ██╔██╗ ██║",
        "██╔═══╝  ██╔══██║ ██╔══██║ ██╔══╝     ██║   ██╔══██║ ██║  ██║ ██║╚██╗██║",
        "██║      ██║  ██║ ██║  ██║ ███████╗   ██║   ██║  ██║ ╚█████╔╝ ██║ ╚████║",
        "╚═╝      ╚═╝  ╚═╝ ╚═╝  ╚═╝ ╚══════╝   ╚═╝   ╚═╝  ╚═╝  ╚════╝  ╚═╝  ╚═══╝",
    };
    for (wordmark) |row| std.log.info("{s}", .{row});
    std.log.info("Phaethon " ++ @import("release").version ++ " / " ++ client_version, .{});
    var config = try Config.load(gpa, io, host.config_path, host.data_override);
    defer config.deinit();
    if (config.keys_path == null or config.client_secret_path == null) {
        std.log.info("Using built-in " ++ client_version ++ " runtime parameters where config paths are omitted", .{});
    }
    const keys = if (config.keys_path) |keys_path| blk: {
        const key_bytes = try Io.Dir.cwd().readFileAlloc(io, keys_path, gpa, .limited(513));
        defer gpa.free(key_bytes);
        break :blk try protocol.crypto.Keys.fromBytes(key_bytes);
    } else try protocol.crypto.Keys.fromBytes(&protocol.defaults.keys_bytes);
    const external_secret = if (config.client_secret_path) |secret_path|
        try Io.Dir.cwd().readFileAlloc(io, secret_path, gpa, .limited(4096))
    else
        null;
    defer if (external_secret) |bytes| gpa.free(bytes);
    const client_secret = if (external_secret) |bytes|
        std.mem.trim(u8, bytes, "\r\n")
    else
        protocol.defaults.client_secret_key;
    var effective_hotfix = Hotfix.resolveEffective(gpa, io, config.hotfix_path, config.hotfix_path_explicit) catch |err| {
        host.publish(.failed, 0, false, false, serverText(
            "加载外置热更配置失败（{t}）：{s}。请在设置中检查或恢复内置默认。",
            "Failed to load external hotfix config ({t}): {s}. Repair or reset to built-in defaults in Settings.",
        ), .{ err, config.hotfix_path });
        std.log.err("Failed to load external hotfix config ({t}): {s}", .{ err, std.fs.path.basename(config.hotfix_path) });
        return err;
    };
    defer effective_hotfix.deinit();
    if (effective_hotfix.source == .fallback_version_mismatch) {
        std.log.warn(
            "External hotfix {s} targets {s} (expected {s}); falling back to built-in " ++ client_version ++ " metadata",
            .{ std.fs.path.basename(config.hotfix_path), effective_hotfix.external_version orelse "unknown", client_version },
        );
    }
    const active_overlay = effective_hotfix.resolvedOverlay(config.audio_overlay_mode, config.legacy_audio_3_3_fallback);
    const hotfix_summary = effective_hotfix.toSummaryWithFallback(config.audio_overlay_mode, config.legacy_audio_3_3_fallback);
    host.publishHotfixSummary(hotfix_summary);
    std.log.info(
        "Hotfix active: source={t} data={s} res={s} audio={s} silence={s} overlay={t} ({s})",
        .{
            hotfix_summary.source,
            std.mem.sliceTo(&hotfix_summary.data_revision, 0),
            std.mem.sliceTo(&hotfix_summary.res_revision, 0),
            std.mem.sliceTo(&hotfix_summary.audio_revision, 0),
            std.mem.sliceTo(&hotfix_summary.silence_revision, 0),
            hotfix_summary.overlay_mode,
            std.mem.sliceTo(&hotfix_summary.overlay_label, 0),
        },
    );
    var dispatch = try http.Dispatch.init(gpa, io, &keys, client_secret, effective_hotfix.cdn, active_overlay);
    defer dispatch.deinit();
    const assets_dir = try Io.Dir.openDirAbsolute(io, config.assets_dir, .{});
    defer assets_dir.close(io);
    var load_diag: game.LoadDiagnostics = .{};
    var assets = game.Assets.loadWithDiagnostics(gpa, io, assets_dir, &load_diag) catch |err| {
        var diag_buf: [320]u8 = undefined;
        const summary = load_diag.formatSummary(&diag_buf);
        if (summary.len != 0) {
            host.publish(.failed, 0, false, false, serverText("加载游戏资产失败（{t}）：{s}", "Failed to load game assets ({t}): {s}"), .{ err, summary });
            std.log.err("Failed to load game assets ({t}): {s}", .{ err, summary });
        }
        return err;
    };
    defer assets.deinit();
    switch (Hotfix.checkAssetRevision(
        assets.metadata.client_version,
        assets.metadata.data_revision,
        client_version,
        effective_hotfix.cdn.design_data.data_revision,
    )) {
        .aligned => std.log.info(
            "Assets loaded: client={s} data_revision={s}",
            .{ assets.metadata.client_version, assets.metadata.data_revision },
        ),
        .client_version_mismatch => std.log.warn(
            "Asset client_version mismatch: assets={s} (data_revision={s}), server={s}",
            .{ assets.metadata.client_version, assets.metadata.data_revision, client_version },
        ),
        .data_revision_mismatch => std.log.warn(
            "Asset data_revision mismatch: assets={s}, active hotfix={s} (template stats may drift from live hotfix)",
            .{ assets.metadata.data_revision, effective_hotfix.cdn.design_data.data_revision },
        ),
    }
    try game.Training.validateOverride(config.training_override, &assets);
    host.publishTrainingOverride(config.training_override);
    try game.Hadal.validatePracticeOverride(config.practice_override, &assets);
    host.publishPracticeOverride(config.practice_override);
    host.setRotationOptions(assets.rotations);
    defer host.setRotationOptions(&.{});
    host.setShiyuRotationOptions(assets.shiyu_rotations);
    defer host.setShiyuRotationOptions(&.{});
    host.setAssets(&assets);
    defer host.setAssets(null);
    var data_dir = try Io.Dir.cwd().createDirPathOpen(io, config.data_dir, .{ .open_options = .{ .iterate = true } });
    defer data_dir.close(io);
    var lease = Store.Lease.acquire(io, data_dir) catch |err| {
        if (err == error.DataDirectoryInUse)
            host.publish(.failed, 0, false, false, serverText("数据目录正在被另一个 Pyrois/Phaethon 实例使用：{s}。请先停止该实例再重试。", "Data directory in use by another Pyrois/Phaethon instance: {s}. Stop that instance and retry."), .{config.data_dir});
        return err;
    };
    defer lease.release(io); // includes shutdown-save retries and automatic backup
    host.setRunningDirectory(config.data_dir);
    defer host.setRunningDirectory(null);
    const save_identity = std.fmt.comptimePrint("Phaethon {s}\ngame {s}\naccount {d}\ncalendar {s}\n", .{
        @import("release").version, @import("profile.zig").version, Store.schema_version, game.Hadal.Calendar.header,
    });
    Store.Upgrade.protect(io, data_dir, save_identity) catch |err| {
        const detail = if (err == error.InvalidUpgradeDataFile)
            serverText("账号或日程路径不是普通文件，请核对所选数据目录。", "Account or calendar path is not a regular file. Check the data directory.")
        else
            serverText("请检查数据目录和快照目录的访问权限及磁盘空间，再启动服务。", "Check data and snapshot directory permissions and disk space before restarting.");
        host.publish(.failed, 0, false, false, serverText("升级前数据保护失败（{t}）：{s}。{s}", "Pre-upgrade protection failed ({t}) in {s}. {s}"), .{ err, config.data_dir, detail });
        std.log.warn("Pre-upgrade snapshot failed ({t}). Check the data directory and available storage.", .{err});
        return err;
    };
    load_diag.reset();
    var store = Store.openWithDiagnostics(gpa, io, data_dir, &assets, &load_diag) catch |err| {
        var diag_buf: [320]u8 = undefined;
        const summary = load_diag.formatSummary(&diag_buf);
        if (summary.len != 0) {
            host.publish(.failed, 0, false, false, serverText("打开账号存档失败（{t}）：{s}", "Failed to open account store ({t}): {s}"), .{ err, summary });
            std.log.err("Failed to open account store ({t}): {s}", .{ err, summary });
        }
        return err;
    };
    defer store.deinit();
    const calendar = try game.Hadal.Calendar.load(io, data_dir, gpa, &assets);
    host.publishCalendar(&calendar);
    for (store.records.items) |record| if (record.data.player != null) try host.registerPlayer(record.data.id);
    var bind_failure: transport.BindFailure = undefined;
    var endpoints = transport.Endpoints.init(io, 20100, 12401, 20501, &bind_failure) catch |err| {
        host.publish(.failed, 0, false, false, serverText("绑定 {t} 端点 {f} 失败：{t}", "Could not bind {t} endpoint {f} ({t})"), .{ bind_failure.endpoint, bind_failure.address, err });
        return err;
    };
    defer endpoints.deinit(io);
    var runtime: Runtime = .{
        .host = host,
        .keys = keys,
        .assets = &assets,
        .store = &store,
        .endpoints = &endpoints,
        .dispatch = &dispatch,
        .calendar = calendar,
        .training_override = config.training_override,
        .practice_override = config.practice_override,
        .packet_arena = .init(gpa),
        .kcp_output = .init(gpa),
    };
    defer runtime.deinit();
    var service_error: ?anyerror = null;
    serve(&runtime) catch |err| {
        host.stop_requested.store(true, .release);
        service_error = err;
        runtime.report(.stopping, serverText("服务循环失败：{t}；正在保存并停止", "Service loop failed ({t}). Saving and stopping."), .{err});
        std.log.err("Phaethon service loop failed: {t}", .{err});
    };
    if (host.snapshot().admin_pending) host.finishAdmin(false, serverText("服务停止，管理操作未执行。", "Service stopped before the management operation ran."), .{});
    if (runtime.connection) |*conn| if (conn.account != null) {
        runtime.sendKickNotice(conn) catch |err|
            std.log.warn("Shutdown kick notification failed ({t}); proceeding with disconnect.", .{err});
    };
    runtime.disconnect(0) catch {};
    while (true) {
        store.saveAll() catch |err| {
            runtime.report(.save_failed, serverText("停止未完成：保存失败（{t}），请恢复写入权限后重试保存", "Shutdown paused: save failed ({t}). Restore write access and retry saving."), .{err});
            std.log.warn("Shutdown paused after save failure ({t}). Restore write access, then retry saving in Pyrois or press Ctrl+C again in Phaethon.", .{err});
            host.finishSave();
            _ = try host.awaitCommand();
            continue;
        };
        break;
    }
    host.finishSave();
    if (service_error) |err| return err;
    if (host.auto_backup.load(.acquire)) {
        _ = Backups.create(&store, null, true) catch |err| {
            runtime.report(.failed, serverText("账号已保存且服务已停止；自动备份失败（{t}）。请检查备份目录后手动备份。", "Account saved and service stopped. Automatic backup failed ({t}). Check the backup directory and back up manually."), .{err});
            std.log.warn("Account save succeeded, automatic backup failed: {t}", .{err});
            return;
        };
    }
    runtime.report(.stopped, serverText("服务已停止，账号状态已保存", "Service stopped and accounts saved"), .{});
    std.log.info("Phaethon stopped; account state saved", .{});
}

fn serve(runtime: *Runtime) !void {
    const host = runtime.host;
    const io = host.io;
    const gpa = host.allocator;
    const endpoints = runtime.endpoints;
    const dispatch_ctx: DispatchContext = .{
        .dispatch = runtime.dispatch,
        .trace_enabled = host.on_game_trace != null,
    };
    const dispatch_pool = try transport.HttpPool.init(
        gpa,
        &endpoints.dispatch,
        transport.default_dispatch_workers,
        transport.default_http_timeout,
        .{ .context = &dispatch_ctx, .handle = DispatchContext.handle },
    );
    defer dispatch_pool.deinit(io);
    try dispatch_pool.start(io);
    var buffer: [65535]u8 = undefined;
    var results: [4]Event = undefined;
    var select = Io.Select(Event).init(io, &results);
    defer while (select.cancel()) |event| releaseEvent(event, io);
    try select.concurrent(.sdk, transport.readHttpWithTimeout, .{ io, gpa, &endpoints.sdk, transport.default_http_timeout });
    try select.concurrent(.udp, Io.net.Socket.receive, .{ &endpoints.game, io, &buffer });
    try select.concurrent(.command, Host.awaitCommand, .{host});
    var tick_pending = false;
    runtime.report(.running, serverText("Phaethon 已就绪：SDK、分发和游戏端点均已绑定", "Phaethon ready. SDK, dispatch and game endpoints bound."), .{});
    std.log.info("SDK listening on 127.0.0.1:20100 (TCP)", .{});
    std.log.info("Dispatch listening on 127.0.0.1:12401 (TCP)", .{});
    std.log.info("Game listening on 127.0.0.1:20501 (UDP/KCP)", .{});
    while (true) {
        const event = try select.await();
        switch (event) {
            .sdk => |result| {
                if (result) |value| {
                    var request = value;
                    defer request.deinit(io);
                    runtime.processSdkHttp(&request) catch |err| {
                        runtime.report(.running, serverText("HTTP 操作失败：{t}", "HTTP operation failed ({t})"), .{err});
                        request.respond(io, .internal_server_error, "application/json", "{\"error\":\"Operation failed\"}", null) catch |write_err|
                            std.log.warn("HTTP error response failed: {t}", .{write_err});
                    };
                } else |err| std.log.warn("HTTP request rejected: {t}", .{err});
                try select.concurrent(.sdk, transport.readHttpWithTimeout, .{ io, gpa, &endpoints.sdk, transport.default_http_timeout });
            },
            .udp => |result| {
                if (result) |message| runtime.processUdp(message) catch |err| {
                    if (err == error.WrongSession or err == error.UnexpectedPeer) {
                        // Drop late packets from previous sessions or unrelated peers without
                        // tearing down an in-flight handshake or polluting the status bar.
                        std.log.debug("Ignoring stale or foreign UDP packet: {t}", .{err});
                    } else {
                        runtime.report(.running, serverText("游戏请求处理失败：{t}", "Game request failed ({t})"), .{err});
                        std.log.warn("Game request rejected: {t}", .{err});
                        if (runtime.connection) |connection| {
                            if (connection.account == null and connection.address.eql(&message.from)) {
                                // Handshake failure must release the pending KCP
                                // state so the next login can establish a new one.
                                runtime.disconnect(404) catch |save_err|
                                    std.log.err("Disconnect save failed: {t}", .{save_err});
                            }
                        }
                    }
                } else |err| std.log.warn("UDP receive failed: {t}", .{err});
                try select.concurrent(.udp, Io.net.Socket.receive, .{ &endpoints.game, io, &buffer });
            },
            .command => |result| {
                const bits = try result;
                if (bits & 1 != 0) break;
                if (bits & 4 != 0) {
                    runtime.manage() catch |err| {
                        if (host.pending_command != null and host.pending_command.? == .schedule) {
                            host.finishAdmin(false, serverText("全局日程未修改（{t}）。", "Global schedule unchanged ({t})."), .{err});
                        } else if (host.pending_command != null and host.pending_command.? == .backup) {
                            host.finishAdmin(false, serverText("备份未全部完成（{t}）。已完成的账号包保留在 backups；请检查写入条件后重试。", "Backup incomplete ({t}). Completed account packages remain in backups. Restore write access and retry."), .{err});
                        } else if (host.pending_command != null and host.pending_command.? == .delete_account) {
                            switch (err) {
                                error.AccountOnline => host.finishAdmin(false, serverText("UID {d} 正在游戏中。请退出该账号并等待保存后再删除。", "UID {d} is online. Sign out and wait for saving before deletion."), .{host.admin_target}),
                                error.AccountUnsaved => host.finishAdmin(false, serverText("UID {d} 还有未保存的进度。请先保存并重新核对账号。", "UID {d} has unsaved changes. Save and review the account again."), .{host.admin_target}),
                                error.AccountChangedPreviewAgain, error.BackupSourceChanged, error.AccountNotFound => host.finishAdmin(false, serverText("UID {d} 的存档已变化，请刷新列表并重新核对。", "UID {d} changed. Refresh the account list and review it again."), .{host.admin_target}),
                                else => host.finishAdmin(false, serverText("删除 UID {d} 失败（{t}）。请核对数据目录的写入权限和账号状态。", "Could not delete UID {d} ({t}). Check the account state and data directory permissions."), .{ host.admin_target, err }),
                            }
                        } else if (host.pending_command != null and host.pending_command.? == .training_override) {
                            host.finishAdmin(false, serverText("VR 训练覆写保存失败（{t}）。", "Could not save VR training override ({t})."), .{err});
                        } else if (host.pending_command != null and host.pending_command.? == .practice_override) {
                            host.finishAdmin(false, serverText("木桩本练习覆写未更新（{t}）。", "Practice override unchanged ({t})."), .{err});
                        } else if (err == error.TargetSessionChanged) {
                            host.finishAdmin(false, serverText("UID {d}：登录状态已变化，操作未执行。请刷新后重试。", "UID {d}: session changed. Refresh and retry."), .{host.admin_target});
                        } else host.finishAdmin(false, serverText("UID {d}：操作失败（{t}）。", "UID {d}: operation failed ({t})."), .{ host.admin_target, err });
                    };
                }
                if (bits & 2 != 0) {
                    runtime.saveAllDirty() catch {};
                    host.finishSave();
                }
                try select.concurrent(.command, Host.awaitCommand, .{host});
            },
            .tick => |result| {
                try result;
                tick_pending = false;
                const now = milliseconds(io);
                if (runtime.game_save_due) |due| {
                    if (@as(i32, @bitCast(now -% due)) >= 0) {
                        runtime.game_save_due = null;
                        if (runtime.current) |record| if (record.dirty and runtime.unsaved != record) {
                            runtime.saveCurrent() catch |err| std.log.warn("Game progress remains in memory after save failure ({t}). Restore write access and retry saving.", .{err});
                        };
                    }
                }
                runtime.flush(now) catch |err| runtime.report(.running, serverText("KCP 发送失败：{t}", "KCP send failed ({t})"), .{err});
                if (runtime.connection) |*conn| {
                    const idle_ms: i32 = @bitCast(now -% conn.last_rx_ms);
                    const idle_limit: i32 = @intCast(@min(host.idle_timeout_ms, std.math.maxInt(i32)));
                    const idle_expired = host.idle_timeout_ms != 0 and idle_ms >= idle_limit;
                    if (conn.transport.isDead() or idle_expired) {
                        const reason_label: []const u8 = if (conn.transport.isDead()) "KCP dead link" else "idle timeout";
                        std.log.info("Closing inactive game session ({s}, idle {d} ms)", .{ reason_label, idle_ms });
                        runtime.disconnect(0) catch |err|
                            std.log.err("Inactive session disconnect save failed: {t}", .{err});
                    }
                }
            },
        }
        if (!tick_pending and runtime.connection != null) {
            try select.concurrent(.tick, Io.sleep, .{ io, Io.Duration.fromMilliseconds(10), .awake });
            tick_pending = true;
        }
    }
    runtime.report(.stopping, serverText("正在停止接收请求并保存", "Stopping request handling and saving"), .{});
    dispatch_pool.stop(io);
    // Drain already completed work; canceled accepts/body reads free their resources.
    while (select.cancel()) |event| switch (event) {
        .sdk => |result| if (result) |value| {
            var request = value;
            defer request.deinit(io);
            runtime.processSdkHttp(&request) catch |err| std.log.warn("Final HTTP request failed: {t}", .{err});
        } else |_| {},
        .udp => |result| if (result) |message| {
            runtime.processUdp(message) catch |err| std.log.warn("Final game request failed: {t}", .{err});
        } else |_| {},
        else => {},
    };
}

fn releaseEvent(event: Event, io: Io) void {
    switch (event) {
        .sdk => |result| if (result) |value| {
            var request = value;
            request.deinit(io);
        } else |_| {},
        else => {},
    }
}

fn milliseconds(io: Io) u32 {
    return @truncate(@as(u64, @intCast(@divTrunc(Io.Timestamp.now(io, .awake).nanoseconds, std.time.ns_per_ms))));
}

test "schedule rejection messages identify entrance, zone ID and mismatch kind" {
    var host: Host = .{ .io = std.testing.io, .allocator = std.testing.allocator, .config_path = "unused" };

    host.finishScheduleIssue(.{ .entrance_id = 16, .zone_id = 690531, .kind = .wrong_group, .zone_owner = .assault_trial });
    const wrong_group = std.mem.sliceTo(&host.view.admin_result, 0);
    try std.testing.expect(!host.view.admin_ok);
    try std.testing.expect(std.mem.find(u8, wrong_group, "危局绝境 1") != null);
    try std.testing.expect(std.mem.find(u8, wrong_group, "690531") != null);
    try std.testing.expect(std.mem.find(u8, wrong_group, "危局试炼") != null);
    try std.testing.expect(std.mem.find(u8, wrong_group, "status") == null);

    host.finishScheduleIssue(.{ .entrance_id = 1, .zone_id = 6905411, .kind = .wrong_group, .zone_owner = .assault_trial });
    const shiyu_da = std.mem.sliceTo(&host.view.admin_result, 0);
    try std.testing.expect(std.mem.find(u8, shiyu_da, "式舆剧变节点") != null);
    try std.testing.expect(std.mem.find(u8, shiyu_da, "6905411") != null);
    try std.testing.expect(std.mem.find(u8, shiyu_da, "危局试炼") != null);

    host.finishScheduleIssue(.{ .entrance_id = 9, .zone_id = 62001, .kind = .wrong_group, .zone_owner = .shiyu_critical });
    const da_shiyu = std.mem.sliceTo(&host.view.admin_result, 0);
    try std.testing.expect(std.mem.find(u8, da_shiyu, "危局试炼 1") != null);
    try std.testing.expect(std.mem.find(u8, da_shiyu, "62001") != null);
    try std.testing.expect(std.mem.find(u8, da_shiyu, "式舆剧变节点") != null);

    host.finishScheduleIssue(.{ .entrance_id = 1, .zone_id = 61001, .kind = .wrong_group, .zone_owner = .fixed_hadal });
    const shiyu_perm = std.mem.sliceTo(&host.view.admin_result, 0);
    try std.testing.expect(std.mem.find(u8, shiyu_perm, "式舆剧变节点") != null);
    try std.testing.expect(std.mem.find(u8, shiyu_perm, "61001") != null);
    try std.testing.expect(std.mem.find(u8, shiyu_perm, "常驻式舆") != null);

    host.finishScheduleIssue(.{ .entrance_id = 9, .zone_id = 690571, .kind = .unknown_zone });
    const unknown_zone = std.mem.sliceTo(&host.view.admin_result, 0);
    try std.testing.expect(std.mem.find(u8, unknown_zone, "危局试炼 1") != null);
    try std.testing.expect(std.mem.find(u8, unknown_zone, "690571") != null);
    try std.testing.expect(std.mem.find(u8, unknown_zone, "不存在") != null);

    host.finishScheduleIssue(.{ .entrance_id = 13, .zone_id = 620671, .kind = .not_editable_entrance });
    try std.testing.expect(std.mem.find(u8, std.mem.sliceTo(&host.view.admin_result, 0), "入口 13") != null);

    try std.testing.expectError(error.EmptyScheduleChange, host.submitSchedule(&.{}));
    try std.testing.expectError(error.ServiceNotRunning, host.submitSchedule(&.{.{ .entrance_id = 1, .zone_id = 62001 }}));
}

test "battle summary ring buffer wraps oldest entries, returns newest-first and notifies observers" {
    const Observer = struct {
        var count: usize = 0;
        fn notify() void {
            count += 1;
        }
    };
    Observer.count = 0;
    var host: Host = .{ .io = std.testing.io, .allocator = std.testing.allocator, .config_path = "unused", .on_update = Observer.notify };
    try std.testing.expectEqual(@as(?BattleSummary, null), host.latestBattleSummary());

    for (1..21) |i| {
        const seq = host.recordBattleSummary(.{
            .uid = 7,
            .scene_id = @intCast(19800100 + i),
            .duration_ms = 10_000,
            .total_damage = i * 1000,
            .total_dps = i * 100,
        });
        try std.testing.expectEqual(@as(u64, i), seq);
    }

    const snap = host.snapshot();
    try std.testing.expectEqual(@as(u64, 20), snap.battle_summary_seq);
    try std.testing.expectEqual(@as(u16, battle_history_capacity), snap.battle_summary_count);
    try std.testing.expectEqual(@as(usize, 20), Observer.count);

    const latest = host.latestBattleSummary().?;
    try std.testing.expectEqual(@as(u64, 20), latest.seq);
    try std.testing.expectEqual(@as(u32, 19800120), latest.scene_id);

    var buf: [battle_history_capacity]BattleSummary = undefined;
    const copied = host.copyBattleSummaries(&buf);
    try std.testing.expectEqual(battle_history_capacity, copied);
    for (0..copied) |i| {
        try std.testing.expectEqual(@as(u64, 20 - i), buf[i].seq);
    }
}

test "battle summary concurrent snapshots remain monotonic and bounded" {
    var host: Host = .{ .io = std.testing.io, .allocator = std.testing.allocator, .config_path = "unused" };
    const Writer = struct {
        fn run(h: *Host) void {
            for (1..201) |i| {
                _ = h.recordBattleSummary(.{
                    .uid = 9,
                    .duration_ms = 1000,
                    .total_damage = i * 10,
                    .total_dps = i * 10,
                });
            }
        }
    };
    const Reader = struct {
        fn run(h: *Host) void {
            var prev_seq: u64 = 0;
            var out: [battle_history_capacity]BattleSummary = undefined;
            for (0..200) |_| {
                const snap = h.snapshot();
                std.debug.assert(snap.battle_summary_seq >= prev_seq);
                std.debug.assert(snap.battle_summary_count <= battle_history_capacity);
                prev_seq = snap.battle_summary_seq;
                const n = h.copyBattleSummaries(&out);
                std.debug.assert(n <= battle_history_capacity);
                if (n > 1) for (1..n) |j| {
                    std.debug.assert(out[j - 1].seq == out[j].seq + 1);
                };
                if (h.latestBattleSummary()) |latest| {
                    std.debug.assert(latest.uid == 9);
                    std.debug.assert(latest.seq >= prev_seq);
                }
            }
        }
    };
    var wf = try std.testing.io.concurrent(Writer.run, .{&host});
    var rf = try std.testing.io.concurrent(Reader.run, .{&host});
    wf.await(std.testing.io);
    rf.await(std.testing.io);
    try std.testing.expectEqual(@as(u64, 200), host.snapshot().battle_summary_seq);
    try std.testing.expectEqual(@as(u16, battle_history_capacity), host.snapshot().battle_summary_count);
}

test "Host startup reset clears stale save_pending and battle history" {
    var host: Host = .{ .io = std.testing.io, .allocator = std.testing.allocator, .config_path = "unused" };
    host.requestSave();
    _ = host.recordBattleSummary(.{
        .uid = 5,
        .duration_ms = 2_000,
        .total_damage = 10_000,
        .total_dps = 5_000,
    });
    try std.testing.expect(host.snapshot().save_pending);
    try std.testing.expect(host.latestBattleSummary() != null);
    try std.testing.expect(host.copyBattleRecord(0) != null);

    host.mutex.lockUncancelable(host.io);
    host.resetTransientStateLocked();
    host.mutex.unlock(host.io);

    const snap = host.snapshot();
    try std.testing.expect(!snap.save_pending);
    try std.testing.expectEqual(@as(u64, 0), snap.battle_summary_seq);
    try std.testing.expectEqual(@as(u16, 0), snap.battle_summary_count);
    try std.testing.expectEqual(@as(?BattleSummary, null), host.latestBattleSummary());
    try std.testing.expectEqual(@as(?BattleRecord, null), host.copyBattleRecord(0));
}

test "repeated packets only wake the desktop on a visible status change" {
    const Observer = struct {
        var count: usize = 0;
        fn notify() void {
            count += 1;
        }
    };
    Observer.count = 0;
    var host: Host = .{ .io = std.testing.io, .allocator = std.testing.allocator, .config_path = "unused", .on_update = Observer.notify };
    for (0..100) |_| host.publish(.running, 7, false, true, "ready", .{});
    try std.testing.expectEqual(1, Observer.count);
    host.publish(.running, 7, true, true, "ready", .{});
    host.publish(.running, 7, true, true, "save failed", .{});
    host.publish(.running, 7, false, false, "offline", .{});
    try std.testing.expectEqual(4, Observer.count);
}

test "queued edits keep their submitted online session or offline target" {
    var host: Host = .{ .io = std.testing.io, .allocator = std.testing.allocator, .config_path = "unused" };
    host.publish(.running, 7, false, true, "online", .{});
    {
        try host.submit(.{ .edit = .{ .uid = 7, .source = "test" } });
        defer host.finishAdmin(false, "test complete", .{});
        try host.verifySubmittedSession(true);
        host.publish(.running, 7, false, false, "disconnected", .{});
        try std.testing.expectError(error.TargetSessionChanged, host.verifySubmittedSession(false));
        host.publish(.running, 7, false, true, "new session, same UID", .{});
        try std.testing.expectError(error.TargetSessionChanged, host.verifySubmittedSession(true));
    }
    host.publish(.running, 7, false, false, "offline", .{});
    try host.submit(.{ .edit = .{ .uid = 7, .source = "test" } });
    defer host.finishAdmin(false, "test complete", .{});
    try host.verifySubmittedSession(false);
    host.publish(.running, 7, false, true, "now online", .{});
    try std.testing.expectError(error.TargetSessionChanged, host.verifySubmittedSession(true));
}
