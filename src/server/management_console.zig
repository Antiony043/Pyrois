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
    \\schedule <file.zon>          Change a Deadly Assault rotation. See status for valid zones.
    \\                             Example .{ .{ .entrance_id = 9, .zone_id = 690431 } }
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
    if (interactive) try out.writeAll(help);
    var first = true;
    var failed = false;
    while (true) {
        if (interactive) {
            try out.writeAll("Phaethon> ");
            try out.flush();
        }
        const bytes = (reader.interface.takeDelimiter('\n') catch |err| switch (err) {
            error.ReadFailed => return reader.err orelse err,
            error.StreamTooLong => {
                try out.print("Skipped a line over {d} bytes. Pass file paths to edit and schedule.\n", .{input_buffer.len - 1});
                try out.flush();
                failed = true;
                _ = reader.interface.discardDelimiterInclusive('\n') catch |read_err| switch (read_err) {
                    error.EndOfStream => break,
                    error.ReadFailed => return reader.err orelse read_err,
                };
                continue;
            },
        }) orelse break;
        const line = if (first and std.mem.startsWith(u8, bytes, "\xef\xbb\xbf")) bytes[3..] else bytes;
        first = false;
        const result = command(host, out, std.mem.trim(u8, line, " \t\r")) catch |err| switch (err) {
            error.Canceled => return error.Canceled,
            error.WriteFailed => return writer.err orelse err,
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

const Result = enum { done, stop, failed };
const Verb = enum { help, list, status, inspect, edit, save, backup, kick, battles, loadout, schedule, practice, stop };
const default_battle_limit: usize = 5;

fn stripQuotes(s: []const u8) []const u8 {
    if (s.len >= 2 and s[0] == '"' and s[s.len - 1] == '"') return s[1 .. s.len - 1];
    return s;
}

const ParsedPath = struct { path: []const u8, rest: []const u8 };

fn takePathToken(input: []const u8) ParsedPath {
    const trimmed = std.mem.trimStart(u8, input, " \t");
    if (trimmed.len == 0) return .{ .path = "", .rest = "" };
    if (trimmed[0] == '"') {
        if (std.mem.indexOfScalarPos(u8, trimmed, 1, '"')) |end_q| {
            return .{ .path = trimmed[1..end_q], .rest = std.mem.trimStart(u8, trimmed[end_q + 1 ..], " \t") };
        }
        return .{ .path = trimmed[1..], .rest = "" };
    }
    const end = std.mem.indexOfAny(u8, trimmed, " \t") orelse trimmed.len;
    return .{ .path = trimmed[0..end], .rest = std.mem.trimStart(u8, trimmed[end..], " \t") };
}

fn command(host: *core.Host, out: *std.Io.Writer, line: []const u8) !Result {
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
            const ptok = std.mem.trim(u8, tokens.rest(), " \t");
            export_prefix = stripQuotes(ptok);
            if (export_prefix.len == 0) return error.MissingFilePath;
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
            const parsed_path = takePathToken(raw_rest);
            if (parsed_path.path.len == 0) return error.MissingFilePath;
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
            const parsed_path = takePathToken(raw_rest);
            if (parsed_path.path.len == 0) return error.MissingFilePath;
            if (parsed_path.rest.len != 0) return error.UnexpectedArgument;
            loadout_apply_path = parsed_path.path;
        } else {
            return error.InvalidLoadoutArguments;
        }
    }
    var path = tokens.rest();
    if (verb == .edit or verb == .schedule) {
        path = stripQuotes(path);
        if (path.len == 0) return error.MissingFilePath;
    } else if (verb != .practice and verb != .loadout and export_battle_idx == 0 and path.len != 0) return error.UnexpectedArgument;
    switch (verb) {
        .help => {
            try out.writeAll(help);
            return .done;
        },
        .stop => return .stop,
        .battles => {
            if (export_battle_idx != 0) {
                try exportBattle(host, out, export_battle_idx, export_prefix);
            } else {
                try printBattles(host, out, battle_limit);
            }
            return .done;
        },
        .loadout => {
            if (loadout_is_export) {
                try host.submit(.{ .inspect = loadout_uid });
            } else {
                const source = std.Io.Dir.cwd().readFileAlloc(host.io, loadout_apply_path, host.allocator, .limited(128 * 1024)) catch |err| {
                    if (err == error.Canceled) return error.Canceled;
                    try out.print("loadout apply could not read the ZON file ({t}). Check the path and 128 KiB size limit.\n", .{err});
                    return .failed;
                };
                defer host.allocator.free(source);
                try host.submit(.{ .apply_loadout = .{ .uid = loadout_uid, .source = source } });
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
        .edit, .schedule => {
            const source = std.Io.Dir.cwd().readFileAlloc(host.io, path, host.allocator, .limited(128 * 1024)) catch |err| {
                if (err == error.Canceled) return error.Canceled;
                try out.print("{t} could not read the ZON file ({t}). Check the path and 128 KiB size limit.\n", .{ verb, err });
                return .failed;
            };
            defer host.allocator.free(source);
            try host.submit(if (verb == .edit) .{ .edit = .{ .uid = uid, .source = source } } else .{ .schedule = source });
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
        try std.Io.Dir.cwd().writeFile(host.io, .{ .sub_path = loadout_export_path, .data = zon_buf.written() });
        try out.print("Exported loadout for {d} agent(s) to {s}\n", .{ loadout_export_count, loadout_export_path });
    }
    return if (view.admin_ok) .done else .failed;
}

fn formatBattleEntry(host: *core.Host, out: *std.Io.Writer, entry: core.BattleSummary) !void {
    var name_buf: [128]u8 = undefined;
    var skill_buf: [128]u8 = undefined;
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
        const pct_x10 = game.Session.BattleSummary.sharePercentX10(m.damage, entry.total_damage);
        if (m.is_buddy) {
            try out.print("  Buddy {d}: dmg={d} dps={d} ({d}.{d}%)", .{
                m.id, m.damage, m.dps, pct_x10 / 10, pct_x10 % 10,
            });
        } else if (host.resolveAvatarName(m.id, &name_buf)) |label| {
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
        const skills = m.topSkills();
        if (skills.len > 0) {
            try out.writeAll("    skills:");
            for (skills, 0..) |sk, idx| {
                if (idx != 0) try out.writeByte(',');
                const slabel = host.resolveSkillName(sk.skill_id, sk.skill_type, &skill_buf);
                try out.print(" {s}={d}", .{ slabel, sk.damage });
            }
            try out.writeByte('\n');
        }
    }
}

fn exportBattle(host: *core.Host, out: *std.Io.Writer, index_1based: usize, prefix: []const u8) !void {
    const record = host.copyBattleRecord(index_1based - 1) orelse return error.BattleNotFound;
    const report_path = try std.fmt.allocPrint(host.allocator, "{s}.txt", .{prefix});
    defer host.allocator.free(report_path);
    const loadout_path = try std.fmt.allocPrint(host.allocator, "{s}.loadout.zon", .{prefix});
    defer host.allocator.free(loadout_path);

    var report_buf: std.Io.Writer.Allocating = .init(host.allocator);
    defer report_buf.deinit();
    try formatBattleEntry(host, &report_buf.writer, record.summary);

    var zon_buf: std.Io.Writer.Allocating = .init(host.allocator);
    defer zon_buf.deinit();
    try record.loadout.stringifyZon(host.allocator, &zon_buf.writer);

    try std.Io.Dir.cwd().writeFile(host.io, .{ .sub_path = report_path, .data = report_buf.written() });
    try std.Io.Dir.cwd().writeFile(host.io, .{ .sub_path = loadout_path, .data = zon_buf.written() });
    try out.print("Exported battle #{d} to {s} and {s}\n", .{ record.summary.seq, report_path, loadout_path });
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
    const cmd_line = try std.fmt.allocPrint(std.testing.allocator, "battles export 1 \"{s}\"", .{prefix});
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
