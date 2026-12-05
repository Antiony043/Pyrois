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
    \\schedule <file.zon>          Change a Deadly Assault rotation. See status for valid zones.
    \\                             Example .{ .{ .entrance_id = 9, .zone_id = 690431 } }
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
const Verb = enum { help, list, status, inspect, edit, save, backup, kick, schedule, stop };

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
    var path = tokens.rest();
    if (verb == .edit or verb == .schedule) {
        if (path.len >= 2 and path[0] == '"' and path[path.len - 1] == '"') path = path[1 .. path.len - 1];
        if (path.len == 0) return error.MissingFilePath;
    } else if (path.len != 0) return error.UnexpectedArgument;
    switch (verb) {
        .help => {
            try out.writeAll(help);
            return .done;
        },
        .stop => return .stop,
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
            return .done;
        },
        .save => try host.submit(.{ .save = uid }),
        .backup => try host.submit(.{ .backup = .{ .uid = if (uid == 0) null else uid } }),
        .inspect => try host.submit(.{ .inspect = uid }),
        .kick => try host.submit(.{ .kick = uid }),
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
    return if (view.admin_ok) .done else .failed;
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
