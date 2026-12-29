const std = @import("std");
const core = @import("phaethon");
const game = @import("game");
const windows = std.os.windows;

extern "kernel32" fn GetConsoleCP() callconv(.winapi) u32;
extern "kernel32" fn SetConsoleCP(u32) callconv(.winapi) windows.BOOL;
extern "kernel32" fn GetConsoleOutputCP() callconv(.winapi) u32;
extern "kernel32" fn SetConsoleOutputCP(u32) callconv(.winapi) windows.BOOL;

const help =
    \\list                         List initialized player UIDs
    \\status                       Show service, player and schedule status
    \\inspect UID                  Inspect an online or offline player's roster and inventory
    \\edit UID <file.zon>          Apply the operation file to the matching UID
    \\save UID                     Save this player
    \\backup UID|all               Save and back up one player or all accounts
    \\kick UID                     Disconnect this online player
    \\battles [1..16]              Show recent battle damage/DPS summaries (default 5)
    \\battles export <1..16> <prefix>
    \\                             Export <prefix>.txt summary and <prefix>.loadout.zon snapshot
    \\loadout export <UID> <file.zon> <avatar1> [avatar2 ...]
    \\                             Export equipped weapons/discs for 1..6 agents to .zon
    \\loadout apply <UID> <file.zon>
    \\                             Apply a .zon loadout idempotently to the matching UID
    \\cleanup-discs preview|apply <UID> <trashed|unequipped>
    \\                             Preview or safely remove idle unlocked Drive Discs (never equipped/locked)
    \\schedule <file.zon>          Apply Deadly Assault / Shiyu schedule changes from a ZON file.
    \\                             Example .{ .{ .entrance_id = 1, .zone_id = 62001 }, .{ .entrance_id = 9, .zone_id = 690431 } }
    \\schedule set <entrance> <zone> [<entrance> <zone> ...]
    \\                             Set Shiyu (1|shiyu) and/or Deadly Assault (9|trial, 16|extreme) rotations directly
    \\practice off | <zone> <layer> [buff]
    \\                             Configure Boss practice override on wood dummy (890011)
    \\stop                         Save and stop. End of input also stops the server.
    \\help                         Show commands
    \\ZON files are limited to 128 KiB. Use an absolute path or a path relative to the working directory.
    \\
;

pub fn run(host: *core.Host) !void {
    defer host.requestStop();
    const io = host.io;
    const stdin = std.Io.File.stdin();
    const interactive = try stdin.isTty(io);
    // Console input uses the inherited Windows code page. Files and pipes use UTF-8.
    const input_cp = if (interactive) GetConsoleCP() else 0;
    if (input_cp != 0 and !SetConsoleCP(65001).toBool()) return error.ConsoleCodePageFailed;
    defer if (input_cp != 0) {
        _ = SetConsoleCP(input_cp);
    };
    const output_cp = if (try std.Io.File.stdout().isTty(io)) GetConsoleOutputCP() else 0;
    if (output_cp != 0 and !SetConsoleOutputCP(65001).toBool()) return error.ConsoleCodePageFailed;
    defer if (output_cp != 0) {
        _ = SetConsoleOutputCP(output_cp);
    };

    var input_buffer: [4096]u8 = undefined;
    var reader = stdin.readerStreaming(io, &input_buffer);
    var output_buffer: [1024]u8 = undefined;
    var writer = std.Io.File.stdout().writerStreaming(io, &output_buffer);
    const out = &writer.interface;
    runWithStreams(host, &reader.interface, out, interactive, input_buffer.len - 1) catch |err| switch (err) {
        error.ReadFailed => return reader.err orelse err,
        error.WriteFailed => return writer.err orelse err,
        else => return err,
    };
}

fn runWithStreams(host: *core.Host, reader: *std.Io.Reader, out: *std.Io.Writer, interactive: bool, max_line_bytes: usize) !void {
    if (interactive) try out.writeAll(help);
    var first = true;
    var failed = false;
    while (true) {
        if (interactive) {
            try out.writeAll("Phaethon> ");
            try out.flush();
        }
        const bytes = (reader.takeDelimiter('\n') catch |err| switch (err) {
            error.ReadFailed => return error.ReadFailed,
            error.StreamTooLong => {
                try out.print("Skipped a line over {d} bytes. Pass file paths to edit and schedule.\n", .{max_line_bytes});
                try out.flush();
                failed = true;
                _ = reader.discardDelimiterInclusive('\n') catch |read_err| switch (read_err) {
                    error.EndOfStream => break,
                    error.ReadFailed => return error.ReadFailed,
                };
                continue;
            },
        }) orelse break;
        const line = if (first and std.mem.startsWith(u8, bytes, "\xef\xbb\xbf")) bytes[3..] else bytes;
        first = false;
        const result = command(host, out, std.mem.trim(u8, line, " \t\r")) catch |err| switch (err) {
            error.Canceled => return error.Canceled,
            error.WriteFailed => return error.WriteFailed,
            else => blk: {
                try out.print("Command failed ({t}). Type help for usage.\n", .{err});
                break :blk .failed;
            },
        };
        try out.flush();
        switch (result) {
            .done => {},
            .failed => failed = true,
            .stop => break,
        }
    }
    if (failed and !interactive) return error.ManagementCommandsFailed;
}

pub const Result = enum { done, stop, failed };
const Verb = enum { help, list, status, inspect, edit, save, backup, kick, battles, loadout, @"cleanup-discs", schedule, practice, stop };
const default_battle_limit: usize = 5;
const max_schedule_set_changes: usize = 8;

fn parseScheduleEntrance(token: []const u8) !u32 {
    if (std.mem.eql(u8, token, "shiyu")) return game.Hadal.shiyu_nodes[0].entrance.id;
    if (std.mem.eql(u8, token, "trial")) return game.Hadal.assault_nodes[0].entrance.id;
    if (std.mem.eql(u8, token, "extreme")) return game.Hadal.assault_nodes[1].entrance.id;
    const id = std.fmt.parseInt(u32, token, 10) catch return error.InvalidScheduleArguments;
    if (id == 0) return error.InvalidScheduleArguments;
    return id;
}

fn scheduleSetRemainder(raw_rest: []const u8) ?[]const u8 {
    const trimmed = std.mem.trimStart(u8, raw_rest, " \t");
    if (!std.mem.startsWith(u8, trimmed, "set")) return null;
    const after = trimmed[3..];
    if (after.len == 0) return after;
    if (after[0] == ' ' or after[0] == '\t') return std.mem.trimStart(u8, after, " \t");
    return null;
}

const ParsedPath = struct { path: []const u8, rest: []const u8 };

fn takePathToken(input: []const u8) !ParsedPath {
    const trimmed = std.mem.trimStart(u8, input, " \t");
    if (trimmed.len == 0) return error.MissingFilePath;
    if (trimmed[0] == '"') {
        const end_q = std.mem.indexOfScalarPos(u8, trimmed, 1, '"') orelse return error.UnterminatedQuote;
        const after = trimmed[end_q + 1 ..];
        if (after.len != 0 and after[0] != ' ' and after[0] != '\t') return error.UnexpectedArgument;
        const path = trimmed[1..end_q];
        if (std.mem.trim(u8, path, " \t").len == 0) return error.MissingFilePath;
        return .{ .path = path, .rest = std.mem.trimStart(u8, after, " \t") };
    }
    const end = std.mem.indexOfAny(u8, trimmed, " \t") orelse trimmed.len;
    const path = trimmed[0..end];
    if (std.mem.indexOfScalar(u8, path, '"') != null) return error.UnexpectedArgument;
    return .{ .path = path, .rest = std.mem.trimStart(u8, trimmed[end..], " \t") };
}

fn takeTrailingPath(input: []const u8) ![]const u8 {
    const trimmed = std.mem.trim(u8, input, " \t");
    if (trimmed.len == 0) return error.MissingFilePath;
    if (trimmed[0] == '"') {
        const parsed = try takePathToken(trimmed);
        if (parsed.rest.len != 0) return error.UnexpectedArgument;
        return parsed.path;
    }
    if (std.mem.indexOfScalar(u8, trimmed, '"') != null) return error.UnexpectedArgument;
    return trimmed;
}

fn writeFileAtomic(io: std.Io, path: []const u8, data: []const u8) !void {
    var atomic = try std.Io.Dir.cwd().createFileAtomic(io, path, .{ .replace = true });
    defer atomic.deinit(io);
    try atomic.file.writeStreamingAll(io, data);
    try core.Store.commitAtomic(io, &atomic, .{ .replace = true, .sync = true });
}

pub fn command(host: *core.Host, out: *std.Io.Writer, line: []const u8) !Result {
    var tokens = std.mem.tokenizeAny(u8, line, " \t");
    const verb = std.meta.stringToEnum(Verb, tokens.next() orelse return .done) orelse return error.UnknownCommand;
    const uid: u32 = switch (verb) {
        .inspect, .edit, .save, .kick, .backup => blk: {
            const target = tokens.next() orelse return error.MissingUid;
            if (verb == .backup and std.mem.eql(u8, target, "all")) break :blk 0;
            const id = try std.fmt.parseInt(u32, target, 10);
            if (id == 0) return error.InvalidUid;
            break :blk id;
        },
        else => 0,
    };
    var export_battle_idx: usize = 0;
    var export_prefix: []const u8 = "";
    const battle_limit: usize = if (verb == .battles) blk: {
        const arg = tokens.next() orelse break :blk default_battle_limit;
        if (std.mem.eql(u8, arg, "export")) {
            const idx_tok = tokens.next() orelse return error.InvalidBattleCount;
            const n = std.fmt.parseInt(usize, idx_tok, 10) catch return error.InvalidBattleCount;
            if (n == 0 or n > core.battle_history_capacity) return error.InvalidBattleCount;
            export_battle_idx = n;
            const parsed_prefix = try takePathToken(tokens.rest());
            if (parsed_prefix.rest.len != 0) return error.UnexpectedArgument;
            export_prefix = parsed_prefix.path;
            break :blk n;
        }
        const n = try std.fmt.parseInt(usize, arg, 10);
        if (n == 0 or n > core.battle_history_capacity) return error.InvalidBattleCount;
        break :blk n;
    } else 0;
    var loadout_uid: u32 = 0;
    var loadout_export_path: []const u8 = "";
    var loadout_export_avatars: [game.Loadout.max_avatars]u32 = @splat(0);
    var loadout_export_count: usize = 0;
    var loadout_is_export = false;
    var loadout_apply_path: []const u8 = "";
    if (verb == .loadout) {
        const sub = tokens.next() orelse return error.InvalidLoadoutArguments;
        const uid_tok = tokens.next() orelse return error.MissingUid;
        loadout_uid = std.fmt.parseInt(u32, uid_tok, 10) catch return error.InvalidUid;
        if (loadout_uid == 0) return error.InvalidUid;
        const raw_rest = tokens.rest();
        if (std.mem.eql(u8, sub, "export")) {
            const parsed_path = try takePathToken(raw_rest);
            loadout_is_export = true;
            loadout_export_path = parsed_path.path;
            var av_tokens = std.mem.tokenizeAny(u8, parsed_path.rest, " \t");
            while (av_tokens.next()) |av_tok| {
                if (loadout_export_count >= game.Loadout.max_avatars) return error.InvalidLoadoutArguments;
                const aid = std.fmt.parseInt(u32, av_tok, 10) catch return error.InvalidLoadoutArguments;
                if (aid == 0) return error.InvalidLoadoutArguments;
                for (loadout_export_avatars[0..loadout_export_count]) |prev| {
                    if (prev == aid) return error.DuplicateAvatar;
                }
                loadout_export_avatars[loadout_export_count] = aid;
                loadout_export_count += 1;
            }
            if (loadout_export_count == 0) return error.InvalidLoadoutArguments;
        } else if (std.mem.eql(u8, sub, "apply")) {
            const parsed_path = try takePathToken(raw_rest);
            if (parsed_path.rest.len != 0) return error.UnexpectedArgument;
            loadout_apply_path = parsed_path.path;
        } else {
            return error.InvalidLoadoutArguments;
        }
    }
    var cleanup_uid: u32 = 0;
    var cleanup_is_preview = false;
    var cleanup_mode: game.DiscCleanup.Mode = .trashed;
    if (verb == .@"cleanup-discs") {
        const sub = tokens.next() orelse return error.InvalidCleanupArguments;
        if (std.mem.eql(u8, sub, "preview")) {
            cleanup_is_preview = true;
        } else if (!std.mem.eql(u8, sub, "apply")) {
            return error.InvalidCleanupArguments;
        }
        const uid_tok = tokens.next() orelse return error.MissingUid;
        cleanup_uid = std.fmt.parseInt(u32, uid_tok, 10) catch return error.InvalidUid;
        if (cleanup_uid == 0) return error.InvalidUid;
        const mode_tok = tokens.next() orelse return error.InvalidCleanupArguments;
        if (std.mem.eql(u8, mode_tok, "trashed")) {
            cleanup_mode = .trashed;
        } else if (std.mem.eql(u8, mode_tok, "unequipped") or std.mem.eql(u8, mode_tok, "unequipped_unlocked")) {
            cleanup_mode = .unequipped_unlocked;
        } else {
            return error.InvalidCleanupArguments;
        }
        if (tokens.next() != null) return error.UnexpectedArgument;
    }
    var schedule_set_changes: [max_schedule_set_changes]game.Hadal.Change = undefined;
    var schedule_set_count: usize = 0;
    var path = tokens.rest();
    if (verb == .edit) {
        path = try takeTrailingPath(path);
    } else if (verb == .schedule) {
        if (scheduleSetRemainder(path)) |set_rest| {
            var set_tokens = std.mem.tokenizeAny(u8, set_rest, " \t");
            while (set_tokens.next()) |ent_tok| {
                if (schedule_set_count >= max_schedule_set_changes) return error.InvalidScheduleArguments;
                const entrance_id = try parseScheduleEntrance(ent_tok);
                const zone_tok = set_tokens.next() orelse return error.InvalidScheduleArguments;
                const zone_id = std.fmt.parseInt(u32, zone_tok, 10) catch return error.InvalidScheduleArguments;
                if (zone_id == 0) return error.InvalidScheduleArguments;
                for (schedule_set_changes[0..schedule_set_count]) |prev| {
                    if (prev.entrance_id == entrance_id) return error.DuplicateScheduleEntrance;
                }
                schedule_set_changes[schedule_set_count] = .{ .entrance_id = entrance_id, .zone_id = zone_id };
                schedule_set_count += 1;
            }
            if (schedule_set_count == 0) return error.InvalidScheduleArguments;
        } else {
            path = try takeTrailingPath(path);
        }
    } else if (verb != .practice and verb != .loadout and verb != .@"cleanup-discs" and export_battle_idx == 0 and path.len != 0) return error.UnexpectedArgument;
    switch (verb) {
        .help => {
            try out.writeAll(help);
            return .done;
        },
        .stop => return .stop,
        .battles => {
            if (export_battle_idx != 0) {
                return try exportBattle(host, out, export_battle_idx, export_prefix);
            }
            try printBattles(host, out, battle_limit);
            return .done;
        },
        .loadout => {
            if (loadout_is_export) {
                try host.submit(.{ .inspect = loadout_uid });
            } else {
                const source = std.Io.Dir.cwd().readFileAlloc(host.io, loadout_apply_path, host.allocator, .limited(game.Loadout.max_source_bytes + 1)) catch |err| {
                    if (err == error.Canceled) return error.Canceled;
                    try out.print("loadout apply could not read the ZON file ({t}). Check the path and 128 KiB size limit.\n", .{err});
                    return .failed;
                };
                defer host.allocator.free(source);
                try host.submit(.{ .apply_loadout = .{ .uid = loadout_uid, .source = source } });
            }
        },
        .@"cleanup-discs" => {
            if (cleanup_is_preview) {
                try host.submit(.{ .inspect = cleanup_uid });
            } else {
                _ = try host.submitCleanupDiscs(cleanup_uid, cleanup_mode);
            }
        },
        .list => {
            const ids = try host.accountIds(host.allocator);
            defer host.allocator.free(ids);
            try out.print("Initialized players ({d})\n", .{ids.len});
            for (ids) |id| try out.print("UID {d}\n", .{id});
            return .done;
        },
        .status => {
            const view = host.snapshot();
            try out.print("Service {t}, loaded UID {d}, online {}, unsaved {}.\n{s}\nGlobal schedule\n", .{
                view.state, view.player_uid, view.online, view.dirty, std.mem.sliceTo(&view.detail, 0),
            });
            for (core.schedule_nodes, view.schedule_zones) |node, zone|
                try out.print("Entrance {d}: current zone {d}, default {d}\n", .{ node.entrance.id, zone, node.entrance.zone });
            for (core.shiyu_schedule_nodes, view.shiyu_zones) |node, zone|
                try out.print("Entrance {d} (Shiyu Critical Node): current zone {d}, default {d}\n", .{ node.entrance.id, zone, node.entrance.zone });
            const rotations = try host.rotationOptions(host.allocator);
            defer host.allocator.free(rotations);
            for (core.schedule_nodes) |node| {
                const group_id = game.Hadal.entranceGroup(node.entrance.id) orelse continue;
                try out.print("Entrance {d} available zones:", .{node.entrance.id});
                for (rotations) |rotation| {
                    if (rotation.group_id == group_id) try out.print(" {d}", .{rotation.zone_id});
                }
                try out.writeByte('\n');
            }
            const shiyu_rotations = try host.shiyuRotationOptions(host.allocator);
            defer host.allocator.free(shiyu_rotations);
            for (core.shiyu_schedule_nodes) |node| {
                try out.print("Entrance {d} available zones (Shiyu):", .{node.entrance.id});
                for (shiyu_rotations) |rotation| {
                    try out.print(" {d}", .{rotation.zone_id});
                }
                try out.writeByte('\n');
            }
            switch (view.practice_override) {
                .none => try out.writeAll("Practice override: off (wood dummy 890011)\n"),
                .target => |t| try out.print("Practice override: zone {d}, layer {d}, buff {d}\n", .{ t.zone_id, t.layer_index, t.layer_item_id }),
            }
            return .done;
        },
        .save => try host.submit(.{ .save = uid }),
        .backup => try host.submit(.{ .backup = .{ .uid = if (uid == 0) null else uid } }),
        .inspect => try host.submit(.{ .inspect = uid }),
        .kick => try host.submit(.{ .kick = uid }),
        .practice => {
            const first = tokens.next() orelse return error.InvalidPracticeArguments;
            if (std.mem.eql(u8, first, "off")) {
                if (tokens.next() != null) return error.UnexpectedArgument;
                try host.submit(.{ .practice_override = .none });
            } else {
                const zone_id = std.fmt.parseInt(u32, first, 10) catch return error.InvalidPracticeArguments;
                const layer_tok = tokens.next() orelse return error.InvalidPracticeArguments;
                const layer_index = std.fmt.parseInt(u32, layer_tok, 10) catch return error.InvalidPracticeArguments;
                const buff_id: u32 = if (tokens.next()) |buff_tok|
                    std.fmt.parseInt(u32, buff_tok, 10) catch return error.InvalidPracticeArguments
                else
                    0;
                if (tokens.next() != null) return error.UnexpectedArgument;
                if (zone_id == 0 or layer_index == 0) return error.InvalidPracticeArguments;
                try host.submit(.{ .practice_override = .{ .target = .{
                    .zone_id = zone_id,
                    .layer_index = layer_index,
                    .layer_item_id = buff_id,
                } } });
            }
        },
        .edit => {
            const source = std.Io.Dir.cwd().readFileAlloc(host.io, path, host.allocator, .limited(128 * 1024 + 1)) catch |err| {
                if (err == error.Canceled) return error.Canceled;
                try out.print("edit could not read the ZON file ({t}). Check the path and 128 KiB size limit.\n", .{err});
                return .failed;
            };
            defer host.allocator.free(source);
            try host.submit(.{ .edit = .{ .uid = uid, .source = source } });
        },
        .schedule => {
            if (schedule_set_count != 0) {
                if (host.snapshot().state != .running) return error.ServiceNotRunning;
                const rotations = try host.rotationOptions(host.allocator);
                defer host.allocator.free(rotations);
                const shiyu_rotations = try host.shiyuRotationOptions(host.allocator);
                defer host.allocator.free(shiyu_rotations);
                for (schedule_set_changes[0..schedule_set_count]) |*change| {
                    if (game.Hadal.isShiyuEntrance(change.entrance_id)) {
                        switch (game.Hadal.resolveShiyuRotation(shiyu_rotations, rotations, change.entrance_id, change.zone_id)) {
                            .exact, .completed_shorthand => |resolved| change.zone_id = resolved,
                            .wrong_group, .unknown_zone => {},
                        }
                    } else if (game.Hadal.entranceGroup(change.entrance_id) != null) {
                        switch (game.Hadal.resolveRotation(rotations, change.entrance_id, change.zone_id)) {
                            .exact, .completed_seven_digit, .mapped_extreme => |resolved| change.zone_id = resolved,
                            .no_extreme_for_period => {
                                try out.print("Schedule unchanged: rotation {d} has only a Deadly Assault Trial stage and no matching Extreme stage.\n", .{change.zone_id});
                                return .failed;
                            },
                            .wrong_group, .unknown_zone => {},
                        }
                    }
                }
                _ = try host.submitSchedule(schedule_set_changes[0..schedule_set_count]);
            } else {
                const source = std.Io.Dir.cwd().readFileAlloc(host.io, path, host.allocator, .limited(128 * 1024 + 1)) catch |err| {
                    if (err == error.Canceled) return error.Canceled;
                    try out.print("schedule could not read the ZON file ({t}). Check the path and 128 KiB size limit.\n", .{err});
                    return .failed;
                };
                defer host.allocator.free(source);
                if (source.len > 128 * 1024) {
                    try out.writeAll("schedule could not read the ZON file (StreamTooLong). Check the path and 128 KiB size limit.\n");
                    return .failed;
                }
                try host.submit(.{ .schedule = source });
            }
        },
    }
    host.waitManagement();
    const view = host.snapshot();
    try out.print("{s}\n", .{std.mem.sliceTo(&view.admin_result, 0)});
    if (verb == .inspect and view.admin_ok) {
        var player = host.takePlayerView() orelse return error.MissingPlayerView;
        defer player.deinit(host.allocator);
        for (player.avatars) |avatar| {
            const slots = avatar.equipment.values();
            try out.print("Agent {d}: level {d}, rank {d}, mindscape {d}, W-Engine UID {d}, Drive Disc UIDs [{d}, {d}, {d}, {d}, {d}, {d}]\n", .{
                @backingInt(avatar.id), avatar.level,          avatar.rank,           avatar.talents,        @backingInt(avatar.weapon_uid),
                @backingInt(slots[0]),  @backingInt(slots[1]), @backingInt(slots[2]), @backingInt(slots[3]), @backingInt(slots[4]),
                @backingInt(slots[5]),
            });
        }
        for (player.weapons) |weapon| try out.print("W-Engine UID {d}: template {d}, level {d}, stars {d}, refinement {d}\n", .{
            @backingInt(weapon.uid), @backingInt(weapon.id), weapon.level, weapon.star, weapon.refine,
        });
        for (player.equipment) |disc| {
            try out.print("Drive Disc UID {d}: template {d}, level {d}, stars {d}, stats", .{ @backingInt(disc.uid), @backingInt(disc.id), disc.level, disc.star });
            for (disc.properties.constSlice()) |property| try out.print(" [{d}: base {d}, multiplier {d}]", .{ property.key, property.base_value, property.add_value });
            try out.writeByte('\n');
        }
    }
    if (verb == .loadout and loadout_is_export and view.admin_ok) {
        var player = host.takePlayerView() orelse return error.MissingPlayerView;
        defer player.deinit(host.allocator);
        var arena_state: std.heap.ArenaAllocator = .init(host.allocator);
        defer arena_state.deinit();
        const spec = try game.Loadout.exportFromView(arena_state.allocator(), &player, loadout_export_avatars[0..loadout_export_count]);
        var zon_buf: std.Io.Writer.Allocating = .init(host.allocator);
        defer zon_buf.deinit();
        try game.Loadout.stringify(&zon_buf.writer, spec);
        writeFileAtomic(host.io, loadout_export_path, zon_buf.written()) catch |err| {
            if (err == error.Canceled) return error.Canceled;
            try out.print("loadout export could not write the ZON file ({t}). Check the path and directory permissions.\n", .{err});
            return .failed;
        };
        try out.print("Exported loadout for {d} agent(s) to {s}\n", .{ loadout_export_count, loadout_export_path });
    }
    if (verb == .@"cleanup-discs" and cleanup_is_preview and view.admin_ok) {
        var player = host.takePlayerView() orelse return error.MissingPlayerView;
        defer player.deinit(host.allocator);
        const prev = game.DiscCleanup.previewView(&player, cleanup_mode);
        const mode_label: []const u8 = switch (cleanup_mode) {
            .trashed => "trashed",
            .unequipped_unlocked => "unequipped_unlocked",
        };
        try out.print("UID {d} cleanup preview ({s}): would remove {d} of {d} Drive Disc(s) (keep equipped={d}, locked={d}, other={d})\n", .{
            cleanup_uid, mode_label, prev.delete_count, prev.total, prev.equipped_kept, prev.locked_kept, prev.other_kept,
        });
    }
    return if (view.admin_ok) .done else .failed;
}

fn formatBattleEntry(host: *core.Host, out: *std.Io.Writer, entry: core.BattleSummary) !void {
    try core.BattleHistory.formatReport(out, entry, host.battleNameLookup());
}

fn exportBattle(host: *core.Host, out: *std.Io.Writer, index_1based: usize, prefix: []const u8) !Result {
    const record = host.copyBattleRecord(index_1based - 1) orelse return error.BattleNotFound;
    const report_path = try host.allocator.print("{s}.txt", .{prefix});
    defer host.allocator.free(report_path);
    const loadout_path = try host.allocator.print("{s}.loadout.zon", .{prefix});
    defer host.allocator.free(loadout_path);

    var report_buf: std.Io.Writer.Allocating = .init(host.allocator);
    defer report_buf.deinit();
    formatBattleEntry(host, &report_buf.writer, record.summary) catch return error.OutOfMemory;

    var zon_buf: std.Io.Writer.Allocating = .init(host.allocator);
    defer zon_buf.deinit();
    core.BattleHistory.formatLoadoutZon(host.allocator, &zon_buf.writer, &record.loadout) catch |err| switch (err) {
        error.WriteFailed => return error.OutOfMemory,
        else => return err,
    };

    core.BattleHistory.writeExportPair(host.io, report_path, report_buf.written(), loadout_path, zon_buf.written()) catch |err| {
        if (err == error.Canceled) return error.Canceled;
        try out.print("battles export could not write output files ({t}). Check the prefix path and directory permissions.\n", .{err});
        return .failed;
    };
    try out.print("Exported battle #{d} to {s} and {s}\n", .{ record.summary.seq, report_path, loadout_path });
    return .done;
}

fn printBattles(host: *core.Host, out: *std.Io.Writer, limit: usize) !void {
    const entries = try host.allocator.alloc(core.BattleSummary, core.battle_history_capacity);
    defer host.allocator.free(entries);
    const count = host.copyBattleSummaries(entries);
    if (count == 0) {
        try out.writeAll("No battle summaries recorded yet.\n");
        return;
    }
    const shown = @min(count, limit);
    try out.print("Battle summaries (showing {d} of {d})\n", .{ shown, count });
    for (entries[0..shown]) |entry| {
        try formatBattleEntry(host, out, entry);
    }
}

test "only backup all accepts a group target; explicit zero fails before looking up a file or player" {
    var host: core.Host = .{ .io = std.testing.io, .allocator = std.testing.allocator, .config_path = "" };
    var buf: [256]u8 = undefined;
    var out = std.Io.Writer.fixed(&buf);
    for ([_][]const u8{ "inspect 0", "edit 0", "edit 0 missing.zon", "save 0", "kick 0", "backup 0" }) |line| {
        try std.testing.expectError(error.InvalidUid, command(&host, &out, line));
    }
    try std.testing.expectError(error.InvalidCharacter, command(&host, &out, "kick all"));
    try std.testing.expectError(error.ServiceNotRunning, command(&host, &out, "backup all"));
    try std.testing.expectError(error.ServiceNotRunning, command(&host, &out, "inspect 1"));
    try std.testing.expectEqual(0, out.end);
}

test "practice CLI validates arguments strictly before submitting override" {
    var host: core.Host = .{ .io = std.testing.io, .allocator = std.testing.allocator, .config_path = "" };
    var buf: [256]u8 = undefined;
    var out = std.Io.Writer.fixed(&buf);

    for ([_][]const u8{ "practice off", "practice 6905411 1", "practice 6905411 1 69015401" }) |line| {
        try std.testing.expectError(error.ServiceNotRunning, command(&host, &out, line));
    }
    for ([_][]const u8{ "practice", "practice 6905411", "practice 0 1", "practice 6905411 0", "practice abc 1", "practice 6905411 1 abc" }) |line| {
        try std.testing.expectError(error.InvalidPracticeArguments, command(&host, &out, line));
    }
    for ([_][]const u8{ "practice off extra", "practice 6905411 1 0 extra" }) |line| {
        try std.testing.expectError(error.UnexpectedArgument, command(&host, &out, line));
    }
    try std.testing.expectEqual(0, out.end);
}

test "loadout CLI validates arguments and battles export writes readable report and ZON snapshot" {
    var host: core.Host = .{ .io = std.testing.io, .allocator = std.testing.allocator, .config_path = "" };
    var buf: [512]u8 = undefined;
    var out = std.Io.Writer.fixed(&buf);

    try std.testing.expectError(error.InvalidLoadoutArguments, command(&host, &out, "loadout"));
    try std.testing.expectError(error.MissingUid, command(&host, &out, "loadout export"));
    try std.testing.expectError(error.InvalidUid, command(&host, &out, "loadout export 0 out.zon 1011"));
    try std.testing.expectError(error.InvalidLoadoutArguments, command(&host, &out, "loadout export 1 out.zon"));
    try std.testing.expectError(error.DuplicateAvatar, command(&host, &out, "loadout export 1 out.zon 1011 1011"));
    try std.testing.expectError(error.ServiceNotRunning, command(&host, &out, "loadout export 1 out.zon 1011 1021"));
    try std.testing.expectError(error.ServiceNotRunning, command(&host, &out, "loadout export 1 \"my dir/out.zon\" 1011 1021"));
    try std.testing.expectError(error.UnexpectedArgument, command(&host, &out, "loadout apply 1 out.zon extra"));
    try std.testing.expectError(error.UnexpectedArgument, command(&host, &out, "loadout apply 1 \"my dir/out.zon\" extra"));
    try std.testing.expectEqual(Result.failed, try command(&host, &out, "loadout apply 1 \"my dir/missing.zon\""));
    try std.testing.expectError(error.InvalidBattleCount, command(&host, &out, "battles export 0 prefix"));
    try std.testing.expectError(error.InvalidBattleCount, command(&host, &out, "battles export 17 prefix"));
    try std.testing.expectError(error.MissingFilePath, command(&host, &out, "battles export 1"));
    try std.testing.expectError(error.BattleNotFound, command(&host, &out, "battles export 1 prefix"));

    var summary: core.BattleSummary = .{
        .uid = 1,
        .mode = .training,
        .source = .battle_stats,
        .quest_id = 12254000,
        .scene_id = 19800116,
        .duration_ms = 10_000,
    };
    summary.appendMember(.{ .id = 1011, .damage = 100_000, .dps = 10_000 });
    summary.total_dps = 10_000;
    var snap: core.BattleLoadoutSnapshot = .{ .avatar_count = 1 };
    snap.avatars[0] = .{
        .avatar_id = 1011,
        .weapon = .{ .id = 14001, .level = 60, .star = 5, .refine = 5 },
    };
    _ = host.recordBattleRecord(summary, snap);

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir_path = try tmp.dir.realPathFileAlloc(std.testing.io, ".", std.testing.allocator);
    defer std.testing.allocator.free(dir_path);
    const prefix = try std.fs.path.join(std.testing.allocator, &.{ dir_path, "run1" });
    defer std.testing.allocator.free(prefix);
    const cmd_line = try std.testing.allocator.print("battles export 1 \"{s}\"", .{prefix});
    defer std.testing.allocator.free(cmd_line);

    var out2 = std.Io.Writer.fixed(&buf);
    try std.testing.expectEqual(Result.done, try command(&host, &out2, cmd_line));

    const txt = try tmp.dir.readFileAlloc(std.testing.io, "run1.txt", std.testing.allocator, .limited(16 * 1024));
    defer std.testing.allocator.free(txt);
    try std.testing.expect(std.mem.indexOf(u8, txt, "total_dmg=100000 total_dps=10000") != null);
    try std.testing.expect(std.mem.indexOfScalar(u8, txt, '\r') == null);

    const zon = try tmp.dir.readFileAlloc(std.testing.io, "run1.loadout.zon", std.testing.allocator, .limited(16 * 1024));
    defer std.testing.allocator.free(zon);
    try std.testing.expect(std.mem.indexOfScalar(u8, zon, '\r') == null);
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const parsed = try game.Loadout.parse(std.testing.allocator, arena_state.allocator(), zon);
    try std.testing.expectEqual(@as(u32, 1011), parsed.avatars[0].id);
    try std.testing.expectEqual(@as(u32, 14001), parsed.avatars[0].weapon.?.id);
}

test "battles command rejects invalid counts and reports empty state" {
    var host: core.Host = .{ .io = std.testing.io, .allocator = std.testing.allocator, .config_path = "" };
    var buf: [512]u8 = undefined;
    var out = std.Io.Writer.fixed(&buf);

    try std.testing.expectError(error.InvalidBattleCount, command(&host, &out, "battles 0"));
    try std.testing.expectError(error.InvalidBattleCount, command(&host, &out, "battles 17"));
    try std.testing.expectError(error.InvalidCharacter, command(&host, &out, "battles abc"));
    try std.testing.expectError(error.UnexpectedArgument, command(&host, &out, "battles 3 extra"));
    try std.testing.expectEqual(0, out.end);

    try std.testing.expectEqual(Result.done, try command(&host, &out, "battles"));
    try std.testing.expectEqualStrings("No battle summaries recorded yet.\n", out.buffered());
}

test "battles formats sample breakdown, anomaly split, skills, hadal extras, and limits" {
    var host: core.Host = .{ .io = std.testing.io, .allocator = std.testing.allocator, .config_path = "" };
    var sample: core.BattleSummary = .{
        .uid = 1,
        .mode = .training,
        .source = .battle_stats,
        .quest_id = 12254000,
        .scene_id = 19800116,
        .result = 1,
        .star = 1,
        .duration_ms = 39_710,
    };
    var m1651: core.BattleSummary.Member = .{
        .id = 1651,
        .damage = 3_367_434,
        .dps = 84_801,
        .anomaly_damage = 2_678_960,
        .top_skill_count = 2,
    };
    m1651.top_skills[0] = .{ .skill_id = 1651001, .skill_type = 4, .damage = 200_000 };
    m1651.top_skills[1] = .{ .skill_id = 1651002, .skill_type = 1, .damage = 100_000 };
    sample.appendMember(m1651);
    sample.appendMember(.{ .id = 1661, .damage = 157_878, .dps = 3_976 });
    sample.appendMember(.{ .id = 1691, .damage = 244_597, .dps = 6_160 });
    sample.total_dps = game.Session.BattleSummary.computeDps(sample.total_damage, sample.duration_ms);
    _ = host.recordBattleSummary(sample);

    var buf: [4096]u8 = undefined;
    var out = std.Io.Writer.fixed(&buf);
    try std.testing.expectEqual(Result.done, try command(&host, &out, "battles"));
    const text = out.buffered();
    try std.testing.expect(std.mem.indexOf(u8, text, "showing 1 of 1") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "duration=39.710s total_dmg=3769909 total_dps=94936") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "Agent 1651: dmg=3367434 dps=84801 (89.3%) | direct=688474 anomaly=2678960") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "skills: Special #1651001=200000, Normal #1651002=100000") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "Agent 1661: dmg=157878 dps=3976 (4.2%)") != null);
    try std.testing.expect(std.mem.indexOf(u8, text, "Agent 1691: dmg=244597 dps=6160 (6.5%)") != null);

    // Practice/hadal extras, buddy, degraded, truncated, and limit enforcement.
    var special: core.BattleSummary = .{
        .uid = 3,
        .mode = .hadal,
        .source = .hadal_rooms,
        .quest_id = 1227090001,
        .scene_id = 6900101,
        .zone_id = 6905411,
        .layer_index = 1,
        .retry_count = 2,
        .from_wood_dummy = true,
        .result = 1,
        .star = 3,
        .duration_ms = 42_005,
        .room_count = 1,
        .degraded = true,
    };
    for (0..8) |i| {
        special.appendMember(.{
            .id = @intCast(1011 + i * 10),
            .damage = 1000,
            .dps = 24,
            .stun = 120,
            .anomaly = 340,
            .recover = 50,
            .shield = 200,
        });
    }
    special.appendMember(.{ .id = 53001, .is_buddy = true, .damage = 2000, .dps = 48 });
    _ = host.recordBattleSummary(special);

    var out2 = std.Io.Writer.fixed(&buf);
    try std.testing.expectEqual(Result.done, try command(&host, &out2, "battles 1"));
    const t2 = out2.buffered();
    try std.testing.expect(std.mem.indexOf(u8, t2, "showing 1 of 2") != null);
    try std.testing.expect(std.mem.indexOf(u8, t2, "[PRACTICE] zone=6905411/L1 retry=2") != null);
    try std.testing.expect(std.mem.indexOf(u8, t2, "[DEGRADED]") != null);
    try std.testing.expect(std.mem.indexOf(u8, t2, "[TRUNCATED]") != null);
    try std.testing.expect(std.mem.indexOf(u8, t2, "stun=120 anomaly=340 recover=50 shield=200") != null);
}

test "CLI rejects malformed quoted paths, whitespace-only paths, and invalid numeric bounds while keeping unquoted spaces for edit/schedule" {
    var host: core.Host = .{ .io = std.testing.io, .allocator = std.testing.allocator, .config_path = "" };
    var buf: [512]u8 = undefined;
    var out = std.Io.Writer.fixed(&buf);

    // Unterminated quotes.
    for ([_][]const u8{
        "loadout apply 1 \"unclosed.zon",
        "loadout export 1 \"a b.zon 1011",
        "battles export 1 \"run1",
        "edit 1 \"op.zon",
        "schedule \"cal.zon",
    }) |line| {
        try std.testing.expectError(error.UnterminatedQuote, command(&host, &out, line));
    }

    // Glued arguments after closing quote, multi-quote concatenation, embedded quotes, and trailing args.
    for ([_][]const u8{
        "loadout export 1 \"out.zon\"1011",
        "loadout apply 1 \"out.zon\"extra",
        "loadout apply 1 a\"b.zon",
        "battles export 1 \"a\" \"b\"",
        "battles export 1 prefix extra",
        "edit 1 \"a.zon\" \"b.zon\"",
        "edit 1 a\"b.zon",
        "schedule \"a.zon\" \"b.zon\"",
    }) |line| {
        try std.testing.expectError(error.UnexpectedArgument, command(&host, &out, line));
    }

    // Empty and whitespace-only quoted paths rejected before I/O or host.submit.
    for ([_][]const u8{
        "battles export 1 \"\"",
        "battles export 1 \"   \"",
        "loadout export 1 \"\" 1011",
        "loadout export 1 \"   \" 1011",
        "loadout apply 1 \"\"",
        "loadout apply 1 \"   \"",
        "edit 1 \"\"",
        "edit 1 \"   \"",
        "schedule \"\"",
        "schedule \"   \"",
    }) |line| {
        try std.testing.expectError(error.MissingFilePath, command(&host, &out, line));
    }

    // Numeric overflow and >6 avatars on loadout export / battles.
    try std.testing.expectError(error.InvalidLoadoutArguments, command(&host, &out, "loadout export 1 out.zon 1011 1021 1031 1041 1051 1061 1071"));
    try std.testing.expectError(error.InvalidUid, command(&host, &out, "loadout export 4294967296 out.zon 1011"));
    try std.testing.expectError(error.InvalidLoadoutArguments, command(&host, &out, "loadout export 1 out.zon 4294967296"));
    try std.testing.expectError(error.Overflow, command(&host, &out, "battles 99999999999999999999999"));
    try std.testing.expectEqual(0, out.end);

    // Unquoted paths containing spaces remain supported for edit and schedule (reaches file read -> .failed).
    try std.testing.expectEqual(Result.failed, try command(&host, &out, "edit 1 missing dir/op file.zon"));
    try std.testing.expectEqual(Result.failed, try command(&host, &out, "schedule missing dir/cal file.zon"));
}

test "runWithStreams handles 4095B/4096B/4097B line limits, EOF without newline, recovery, and UTF-8 BOM" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var host: core.Host = .{ .io = io, .allocator = a, .config_path = "" };
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();

    const runPayload = struct {
        fn exec(h: *core.Host, dir: std.Io.Dir, name: []const u8, payload: []const u8, out_buf: *std.Io.Writer.Allocating) !void {
            try dir.writeFile(io, .{ .sub_path = name, .data = payload });
            var file = try dir.openFile(io, name, .{});
            defer file.close(io);
            var in_buf: [4096]u8 = undefined;
            var reader = file.readerStreaming(io, &in_buf);
            try runWithStreams(h, &reader.interface, &out_buf.writer, false, in_buf.len - 1);
        }
    }.exec;

    // 1. UTF-8 BOM on first line + help\n succeeds cleanly.
    {
        var out_buf: std.Io.Writer.Allocating = .init(a);
        defer out_buf.deinit();
        try runPayload(&host, tmp.dir, "bom.txt", "\xef\xbb\xbfhelp\n", &out_buf);
        try std.testing.expect(std.mem.indexOf(u8, out_buf.written(), "Show commands") != null);
    }

    // 2. Exact 4095B line + '\n' is delivered (not skipped as StreamTooLong) and executes normally.
    {
        var payload = try a.alloc(u8, 4096);
        defer a.free(payload);
        @memset(payload[0..4091], ' ');
        @memcpy(payload[4091..4095], "help");
        payload[4095] = '\n';
        var out_buf: std.Io.Writer.Allocating = .init(a);
        defer out_buf.deinit();
        try runPayload(&host, tmp.dir, "exact4095.txt", payload, &out_buf);
        try std.testing.expect(std.mem.indexOf(u8, out_buf.written(), "Show commands") != null);
        try std.testing.expect(std.mem.indexOf(u8, out_buf.written(), "Skipped a line") == null);
    }

    // 3. 4096B + '\n' + "help\n" triggers StreamTooLong skip, recovers to execute help, and returns ManagementCommandsFailed.
    {
        var payload = try a.alloc(u8, 4096 + 1 + 5);
        defer a.free(payload);
        @memset(payload[0..4096], 'x');
        payload[4096] = '\n';
        @memcpy(payload[4097..4102], "help\n");
        var out_buf: std.Io.Writer.Allocating = .init(a);
        defer out_buf.deinit();
        try std.testing.expectError(error.ManagementCommandsFailed, runPayload(&host, tmp.dir, "over4096.txt", payload, &out_buf));
        try std.testing.expect(std.mem.indexOf(u8, out_buf.written(), "Skipped a line over 4095 bytes") != null);
        try std.testing.expect(std.mem.indexOf(u8, out_buf.written(), "Show commands") != null);
    }

    // 4. 4096B + EOF and 4097B + EOF terminate cleanly without looping.
    for ([_]struct { name: []const u8, len: usize }{
        .{ .name = "eof4096.txt", .len = 4096 },
        .{ .name = "eof4097.txt", .len = 4097 },
    }) |tc| {
        const payload = try a.alloc(u8, tc.len);
        defer a.free(payload);
        @memset(payload, 'a');
        var out_buf: std.Io.Writer.Allocating = .init(a);
        defer out_buf.deinit();
        try std.testing.expectError(error.ManagementCommandsFailed, runPayload(&host, tmp.dir, tc.name, payload, &out_buf));
        try std.testing.expect(std.mem.indexOf(u8, out_buf.written(), "Skipped a line over 4095 bytes") != null);
    }
}

test "battles export leaves no orphan .txt on second-file failure and atomic export preserves existing target on failure" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var host: core.Host = .{ .io = io, .allocator = a, .config_path = "" };

    var summary: core.BattleSummary = .{
        .uid = 1,
        .mode = .training,
        .source = .battle_stats,
        .duration_ms = 10_000,
    };
    summary.appendMember(.{ .id = 1011, .damage = 50_000, .dps = 5_000 });
    summary.total_dps = 5_000;
    var snap: core.BattleLoadoutSnapshot = .{ .avatar_count = 1 };
    snap.avatars[0] = .{ .avatar_id = 1011 };
    _ = host.recordBattleRecord(summary, snap);

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir_path = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(dir_path);

    // 1. Pre-create <prefix>.loadout.zon as a directory so committing the second file fails;
    //    battles export must return .failed and remove a newly created .txt (no orphan .txt).
    try tmp.dir.createDirPath(io, "blocked.loadout.zon");
    const blocked_prefix = try std.fs.path.join(a, &.{ dir_path, "blocked" });
    defer a.free(blocked_prefix);
    const blocked_cmd = try a.print("battles export 1 \"{s}\"", .{blocked_prefix});
    defer a.free(blocked_cmd);

    var out_buf: [512]u8 = undefined;
    var out = std.Io.Writer.fixed(&out_buf);
    try std.testing.expectEqual(Result.failed, try command(&host, &out, blocked_cmd));
    try std.testing.expect(std.mem.indexOf(u8, out.buffered(), "battles export could not write output files") != null);
    try std.testing.expectError(error.FileNotFound, tmp.dir.openFile(io, "blocked.txt", .{}));

    // 1b. If <prefix>.txt already existed prior to export, second-file failure must not delete it.
    try tmp.dir.writeFile(io, .{ .sub_path = "existing.txt", .data = "prior-report\n" });
    try tmp.dir.createDirPath(io, "existing.loadout.zon");
    const existing_prefix = try std.fs.path.join(a, &.{ dir_path, "existing" });
    defer a.free(existing_prefix);
    const existing_cmd = try a.print("battles export 1 \"{s}\"", .{existing_prefix});
    defer a.free(existing_cmd);
    var out_existing = std.Io.Writer.fixed(&out_buf);
    try std.testing.expectEqual(Result.failed, try command(&host, &out_existing, existing_cmd));
    const existing_stat = try tmp.dir.statFile(io, "existing.txt", .{});
    try std.testing.expect(existing_stat.size > 0);

    // 1c. Exact 128 KiB file is accepted by loadout apply / edit readers (reaches ServiceNotRunning, not StreamTooLong).
    {
        const exact = try a.alloc(u8, 128 * 1024);
        defer a.free(exact);
        @memset(exact, ' ');
        try tmp.dir.writeFile(io, .{ .sub_path = "exact128k.zon", .data = exact });
        const exact_path = try std.fs.path.join(a, &.{ dir_path, "exact128k.zon" });
        defer a.free(exact_path);
        const cmd_loadout = try a.print("loadout apply 1 \"{s}\"", .{exact_path});
        defer a.free(cmd_loadout);
        var out_exact = std.Io.Writer.fixed(&out_buf);
        try std.testing.expectError(error.ServiceNotRunning, command(&host, &out_exact, cmd_loadout));
        const cmd_edit = try a.print("edit 1 \"{s}\"", .{exact_path});
        defer a.free(cmd_edit);
        try std.testing.expectError(error.ServiceNotRunning, command(&host, &out_exact, cmd_edit));
    }

    // 2. Non-existent parent directory fails cleanly with clear message.
    const missing_prefix = try std.fs.path.join(a, &.{ dir_path, "no_such_dir", "run1" });
    defer a.free(missing_prefix);
    const missing_cmd = try a.print("battles export 1 \"{s}\"", .{missing_prefix});
    defer a.free(missing_cmd);
    var out2 = std.Io.Writer.fixed(&out_buf);
    try std.testing.expectEqual(Result.failed, try command(&host, &out2, missing_cmd));
    try std.testing.expect(std.mem.indexOf(u8, out2.buffered(), "battles export could not write output files") != null);

    // 3. writeFileAtomic preserves an existing locked target when commit fails.
    try tmp.dir.writeFile(io, .{ .sub_path = "locked.zon", .data = "original-content\n" });
    const locked_path = try std.fs.path.join(a, &.{ dir_path, "locked.zon" });
    defer a.free(locked_path);
    const locked_w = try std.unicode.utf8ToUtf16LeAllocZ(a, locked_path);
    defer a.free(locked_w);
    const WinLock = struct {
        extern "kernel32" fn CreateFileW(
            [*:0]const u16,
            u32,
            u32,
            ?*anyopaque,
            u32,
            u32,
            ?*anyopaque,
        ) callconv(.winapi) windows.HANDLE;
        extern "kernel32" fn CloseHandle(windows.HANDLE) callconv(.winapi) windows.BOOL;
    };
    const GENERIC_READ: u32 = 0x80000000;
    const OPEN_EXISTING: u32 = 3;
    const FILE_ATTRIBUTE_NORMAL: u32 = 0x00000080;
    const handle = WinLock.CreateFileW(locked_w, GENERIC_READ, 0, null, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, null);
    try std.testing.expect(handle != windows.INVALID_HANDLE_VALUE);
    {
        defer _ = WinLock.CloseHandle(handle);
        if (writeFileAtomic(io, locked_path, "new-content\n")) |_| {
            return error.TestExpectedError;
        } else |err| {
            try std.testing.expect(err == error.Unexpected or err == error.AccessDenied or err == error.FileBusy);
        }
    }
    const preserved = try tmp.dir.readFileAlloc(io, "locked.zon", a, .limited(1024));
    defer a.free(preserved);
    try std.testing.expectEqualStrings("original-content\n", preserved);
}

test "cleanup-discs CLI validates subcommands, UID, modes, and extra arguments strictly" {
    var host: core.Host = .{ .io = std.testing.io, .allocator = std.testing.allocator, .config_path = "" };
    var buf: [512]u8 = undefined;
    var out = std.Io.Writer.fixed(&buf);

    for ([_][]const u8{
        "cleanup-discs",
        "cleanup-discs unknown 1 trashed",
        "cleanup-discs preview 1",
        "cleanup-discs apply 1 all",
        "cleanup-discs apply 1 locked",
    }) |line| {
        try std.testing.expectError(error.InvalidCleanupArguments, command(&host, &out, line));
    }
    try std.testing.expectError(error.MissingUid, command(&host, &out, "cleanup-discs preview"));
    try std.testing.expectError(error.InvalidUid, command(&host, &out, "cleanup-discs preview 0 trashed"));
    try std.testing.expectError(error.InvalidUid, command(&host, &out, "cleanup-discs apply abc unequipped"));
    try std.testing.expectError(error.UnexpectedArgument, command(&host, &out, "cleanup-discs preview 1 trashed extra"));
    try std.testing.expectError(error.UnexpectedArgument, command(&host, &out, "cleanup-discs apply 1 unequipped extra"));

    for ([_][]const u8{
        "cleanup-discs preview 1 trashed",
        "cleanup-discs preview 1 unequipped",
        "cleanup-discs preview 1 unequipped_unlocked",
        "cleanup-discs apply 1 trashed",
        "cleanup-discs apply 1 unequipped",
        "cleanup-discs apply 1 unequipped_unlocked",
    }) |line| {
        try std.testing.expectError(error.ServiceNotRunning, command(&host, &out, line));
    }
    try std.testing.expectEqual(@as(usize, 0), out.end);
}

test "schedule set CLI validates entrance aliases, duplicate entrances, numeric bounds and status output" {
    var host: core.Host = .{ .io = std.testing.io, .allocator = std.testing.allocator, .config_path = "" };
    var buf: [2048]u8 = undefined;
    var out = std.Io.Writer.fixed(&buf);

    for ([_][]const u8{
        "schedule set",
        "schedule set shiyu",
        "schedule set shiyu 0",
        "schedule set 0 62001",
        "schedule set unknown 62001",
        "schedule set shiyu abc",
        "schedule set shiyu 62001 trial",
        "schedule set 1 62001 9 690431 16 690432 2 61001 3 61002 4 61003 10 6905511 11 6905611 13 620671",
    }) |line| {
        try std.testing.expectError(error.InvalidScheduleArguments, command(&host, &out, line));
    }
    for ([_][]const u8{
        "schedule set shiyu 62001 shiyu 62002",
        "schedule set shiyu 62001 1 62002",
        "schedule set trial 690431 9 6905411",
    }) |line| {
        try std.testing.expectError(error.DuplicateScheduleEntrance, command(&host, &out, line));
    }
    for ([_][]const u8{
        "schedule set shiyu 62001",
        "schedule set 1 620661",
        "schedule set trial 690431 extreme 690432 shiyu 62001",
    }) |line| {
        try std.testing.expectError(error.ServiceNotRunning, command(&host, &out, line));
    }
    // Filenames starting with "set" or quoted "set" stay on the ZON file path.
    try std.testing.expectEqual(Result.failed, try command(&host, &out, "schedule set.zon"));
    try std.testing.expectEqual(Result.failed, try command(&host, &out, "schedule \"set\""));

    var status_out = std.Io.Writer.fixed(&buf);
    try std.testing.expectEqual(Result.done, try command(&host, &status_out, "status"));
    const status_text = status_out.buffered();
    try std.testing.expect(std.mem.indexOf(u8, status_text, "Entrance 9: current zone 6905411, default 6905411") != null);
    try std.testing.expect(std.mem.indexOf(u8, status_text, "Entrance 16: current zone 690502, default 690502") != null);
    try std.testing.expect(std.mem.indexOf(u8, status_text, "Entrance 1 (Shiyu Critical Node): current zone 620661, default 620661") != null);
    try std.testing.expect(std.mem.indexOf(u8, status_text, "Entrance 1 available zones (Shiyu):") != null);
}
