const std = @import("std");
const core = @import("phaethon");
const Store = @import("store");
const game = @import("game");
const management = @import("management_console.zig");
const windows = std.os.windows;
const release = @import("release");
var signal_host: ?*core.Host = null;

const logging = @import("logging");
pub const english_server_console = true;
pub const std_options: std.Options = .{ .logFn = logging.logFn };

extern "kernel32" fn SetConsoleCtrlHandler(?*const fn (u32) callconv(.winapi) windows.BOOL, windows.BOOL) callconv(.winapi) windows.BOOL;

fn onConsoleSignal(signal: u32) callconv(.winapi) windows.BOOL {
    switch (signal) {
        0, 1, 2, 5, 6 => {
            if (signal_host) |host| {
                host.requestStop();
                // Windows terminates the process after a close/logoff handler
                // returns. Wait for normal shutdown, subject to the OS deadline.
                if (signal != 0 and signal != 1) host.finished.waitUncancelable(host.io);
            }
            return .TRUE;
        },
        else => return .FALSE,
    }
}

const Flag = enum { @"--help", @"--version", @"--manage", @"--trace-game", @"--backup-on-stop", @"--config", @"--data-dir", @"--log-file", @"--export", @"--output" };

const Options = struct {
    mode: enum { serve, manage, help, version } = .serve,
    auto_backup: bool = false,
    trace_game: bool = false,
    config_path: ?[]const u8 = null,
    data_override: ?[]const u8 = null,
    log_path: ?[]const u8 = null,
    export_id: ?u32 = null,
    output_path: ?[]const u8 = null,
};

fn takeValue(args: *[]const []const u8) ![]const u8 {
    if (args.len == 0 or args.*[0].len == 0) return error.MissingArgumentValue;
    const value = args.*[0];
    args.* = args.*[1..];
    return value;
}

fn parseArgs(argv: []const []const u8) !Options {
    var args = argv;
    var options: Options = .{};
    while (args.len != 0) {
        const flag = std.meta.stringToEnum(Flag, args[0]) orelse return error.UnknownArgument;
        args = args[1..];
        switch (flag) {
            .@"--help" => return .{ .mode = .help },
            .@"--version" => return .{ .mode = .version },
            .@"--manage" => options.mode = .manage,
            .@"--backup-on-stop" => options.auto_backup = true,
            .@"--trace-game" => options.trace_game = true,
            .@"--config" => options.config_path = try takeValue(&args),
            .@"--data-dir" => options.data_override = try takeValue(&args),
            .@"--log-file" => options.log_path = try takeValue(&args),
            .@"--export" => options.export_id = try std.fmt.parseInt(u32, try takeValue(&args), 10),
            .@"--output" => options.output_path = try takeValue(&args),
        }
    }
    if (options.export_id) |id| {
        if (options.mode == .manage) return error.ManagementConflictsWithExport;
        if (id == 0) return error.InvalidAccountIdentity;
        if (options.output_path == null) return error.MissingOutputPath;
    } else if (options.output_path != null) return error.OutputRequiresExport;
    return options;
}

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    const usage = "Phaethon " ++ release.version ++ " [--version] [--config <phaethon.zon>] [--data-dir <directory>] [--log-file <file.log>] [--trace-game] [--backup-on-stop] [--manage | --export <account-id> --output <file.zon>]";
    const options = parseArgs(args[1..]) catch |err| {
        std.log.err("Invalid arguments ({t}). Usage: " ++ usage, .{err});
        return err;
    };
    switch (options.mode) {
        .version => {
            var buffer: [256]u8 = undefined;
            var output = std.Io.File.stdout().writerStreaming(io, &buffer);
            try output.interface.writeAll("Phaethon " ++ release.version ++ " / " ++ core.client_version ++ "\n");
            try output.interface.flush();
            return;
        },
        .help => {
            std.log.info(usage, .{});
            return;
        },
        .serve, .manage => {},
    }
    if (options.log_path) |name| logging.openAppendFile(io, name) catch |err| {
        std.log.err("Could not open service log ({t}). Check the --log-file directory and write permissions.", .{err});
        return err;
    };
    defer logging.closeAppendFile();
    const path = options.config_path orelse try core.Config.defaultPath(arena, io);
    if (options.export_id) |id| {
        var config = try core.Config.load(arena, io, path, options.data_override);
        defer config.deinit();
        const data = try std.Io.Dir.openDirAbsolute(io, config.data_dir, .{});
        defer data.close(io);
        var lease = try Store.Lease.acquire(io, data);
        defer lease.release(io);
        const assets_dir = try std.Io.Dir.openDirAbsolute(io, config.assets_dir, .{});
        defer assets_dir.close(io);
        var assets = try game.Assets.load(arena, io, assets_dir);
        defer assets.deinit();
        var contents = std.Io.Writer.Allocating.init(arena);
        try Store.exportSaved(io, data, id, &assets, arena, &contents.writer);
        const target = options.output_path.?;
        var output = try std.Io.Dir.cwd().createFileAtomic(io, target, .{});
        defer output.deinit(io);
        try output.file.writeStreamingAll(io, contents.written());
        try output.link(io);
        std.log.info("Saved read-only ZON export to {s}", .{target});
        return;
    }
    var host: core.Host = .{ .io = io, .allocator = std.heap.smp_allocator, .config_path = path, .data_override = options.data_override };
    if (options.trace_game) host.on_game_trace = core.GameTrace.log;
    host.auto_backup.store(options.auto_backup, .release);
    const manage = options.mode == .manage;
    if (manage) host.on_update = onManagementUpdate;
    signal_host = &host;
    defer signal_host = null;
    if (!SetConsoleCtrlHandler(onConsoleSignal, .TRUE).toBool()) return error.ConsoleHandlerFailed;
    defer _ = SetConsoleCtrlHandler(onConsoleSignal, .FALSE);
    try host.start();
    // A redirected script can supply the first command before startup finishes.
    if (manage) while (true) {
        startup_update.reset();
        if (host.snapshot().state != .starting) break;
        startup_update.waitUncancelable(io);
    };
    var input = if (manage and host.snapshot().state == .running) io.concurrent(management.run, .{&host}) catch |err| {
        host.requestStop();
        host.join();
        return err;
    } else null;
    host.join();
    // Also wakes a blocked pipe/console read after Ctrl+C or worker failure.
    if (input) |*future| future.cancel(io) catch |err| if (err != error.Canceled) return err;
    if (host.snapshot().state == .failed) return error.ServerFailed;
}

var startup_update: std.Io.Event = .unset;

test {
    _ = management;
}

fn onManagementUpdate() void {
    startup_update.set(signal_host.?.io);
}

test "export validates its arguments before opening configuration, logs or account data" {
    const expectError = std.testing.expectError;
    try expectError(error.MissingOutputPath, parseArgs(&.{ "--config", "absent.zon", "--export", "1" }));
    try expectError(error.OutputRequiresExport, parseArgs(&.{ "--log-file", "unused.log", "--output", "out.zon" }));
    try expectError(error.ManagementConflictsWithExport, parseArgs(&.{ "--export", "1", "--manage" }));
    try expectError(error.InvalidAccountIdentity, parseArgs(&.{ "--export", "0", "--output", "out.zon" }));
    try expectError(error.MissingArgumentValue, parseArgs(&.{ "--output", "" }));
    const options = try parseArgs(&.{ "--output", "player one.zon", "--export", "1", "--data-dir", "saved data" });
    try std.testing.expectEqual(1, options.export_id.?);
    try std.testing.expectEqualStrings("player one.zon", options.output_path.?);
    try std.testing.expectEqualStrings("saved data", options.data_override.?);
}
