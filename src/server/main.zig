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

const Flag = enum { @"--help", @"--version", @"--manage", @"--trace-game", @"--backup-on-stop", @"--config", @"--data-dir", @"--log-file", @"--export", @"--output", @"--import-zon", @"--target-uid" };

const Options = struct {
    mode: enum { serve, manage, help, version } = .serve,
    auto_backup: bool = false,
    trace_game: bool = false,
    config_path: ?[]const u8 = null,
    data_override: ?[]const u8 = null,
    log_path: ?[]const u8 = null,
    export_id: ?u32 = null,
    output_path: ?[]const u8 = null,
    import_zon_path: ?[]const u8 = null,
    target_uid: ?u32 = null,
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
            .@"--import-zon" => options.import_zon_path = try takeValue(&args),
            .@"--target-uid" => options.target_uid = try std.fmt.parseInt(u32, try takeValue(&args), 10),
        }
    }
    if (options.export_id) |id| {
        if (options.mode == .manage) return error.ManagementConflictsWithExport;
        if (options.import_zon_path != null) return error.ExportConflictsWithImport;
        if (id == 0) return error.InvalidAccountIdentity;
        if (options.output_path == null) return error.MissingOutputPath;
    } else if (options.output_path != null) return error.OutputRequiresExport;
    if (options.import_zon_path != null) {
        if (options.mode == .manage) return error.ManagementConflictsWithImport;
        if (options.target_uid) |uid| if (uid == 0) return error.InvalidAccountIdentity;
    } else if (options.target_uid != null) return error.TargetUidRequiresImport;
    return options;
}

fn readNullTerminatedFile(arena: std.mem.Allocator, io: std.Io, path: []const u8) ![:0]u8 {
    if (std.fs.path.isAbsolute(path)) {
        const parent = std.fs.path.dirname(path) orelse return error.InvalidImportPath;
        const base = std.fs.path.basename(path);
        var dir = try std.Io.Dir.openDirAbsolute(io, parent, .{});
        defer dir.close(io);
        return try dir.readFileAllocOptions(io, base, arena, .limited(Store.max_file_bytes), .of(u8), 0);
    }
    return try std.Io.Dir.cwd().readFileAllocOptions(io, path, arena, .limited(Store.max_file_bytes), .of(u8), 0);
}

fn runImportZon(
    io: std.Io,
    arena: std.mem.Allocator,
    data_dir: []const u8,
    assets_dir_path: []const u8,
    import_path: []const u8,
    target_uid: ?u32,
) !u32 {
    const data = try std.Io.Dir.openDirAbsolute(io, data_dir, .{ .iterate = true });
    defer data.close(io);
    var lease = try Store.Lease.acquire(io, data);
    defer lease.release(io);
    const assets_dir = try std.Io.Dir.openDirAbsolute(io, assets_dir_path, .{});
    defer assets_dir.close(io);
    var load_diag: game.LoadDiagnostics = .{};
    var assets = game.Assets.loadForSaveValidationWithDiagnostics(arena, io, assets_dir, &load_diag) catch |err| {
        var diag_buf: [320]u8 = undefined;
        const summary = load_diag.formatSummary(&diag_buf);
        if (summary.len != 0) std.log.err("Import asset check failed ({t}): {s}", .{ err, summary });
        return err;
    };
    defer assets.deinit();
    load_diag.reset();
    var store = Store.openWithDiagnostics(arena, io, data, &assets, &load_diag) catch |err| {
        var diag_buf: [320]u8 = undefined;
        const summary = load_diag.formatSummary(&diag_buf);
        if (summary.len != 0) std.log.err("Import save store check failed ({t}): {s}", .{ err, summary });
        return err;
    };
    defer store.deinit();
    const source = try readNullTerminatedFile(arena, io, import_path);
    load_diag.reset();
    load_diag.setFile(import_path);
    return store.importZonWithDiagnostics(source, target_uid, &load_diag) catch |err| {
        var diag_buf: [320]u8 = undefined;
        const summary = load_diag.formatSummary(&diag_buf);
        if (summary.len != 0) std.log.err("Import ZON save failed ({t}): {s}", .{ err, summary });
        return err;
    };
}

pub fn main(init: std.process.Init) !void {
    const io = init.io;
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    const usage = "Phaethon " ++ release.version ++ " [--version] [--config <phaethon.zon>] [--data-dir <directory>] [--log-file <file.log>] [--trace-game] [--backup-on-stop] [--manage | --export <account-id> --output <file.zon> | --import-zon <file.zon> [--target-uid <account-id>]]";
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
        var load_diag: game.LoadDiagnostics = .{};
        var assets = game.Assets.loadForSaveValidationWithDiagnostics(arena, io, assets_dir, &load_diag) catch |err| {
            var diag_buf: [320]u8 = undefined;
            const summary = load_diag.formatSummary(&diag_buf);
            if (summary.len != 0) std.log.err("Export asset check failed ({t}): {s}", .{ err, summary });
            return err;
        };
        defer assets.deinit();
        var contents = std.Io.Writer.Allocating.init(arena);
        load_diag.reset();
        Store.exportSavedWithDiagnostics(io, data, id, &assets, arena, &contents.writer, &load_diag) catch |err| {
            var diag_buf: [320]u8 = undefined;
            const summary = load_diag.formatSummary(&diag_buf);
            if (summary.len != 0) std.log.err("Export save failed ({t}): {s}", .{ err, summary });
            return err;
        };
        const target = options.output_path.?;
        var output = try std.Io.Dir.cwd().createFileAtomic(io, target, .{});
        defer output.deinit(io);
        try output.file.writeStreamingAll(io, contents.written());
        try output.link(io);
        std.log.info("Saved read-only ZON export to {s}", .{target});
        return;
    }
    if (options.import_zon_path) |import_path| {
        var config = try core.Config.load(arena, io, path, options.data_override);
        defer config.deinit();
        const imported_uid = try runImportZon(io, arena, config.data_dir, config.assets_dir, import_path, options.target_uid);
        std.log.info("Imported validated ZON save into account {d} (pre-import backup created)", .{imported_uid});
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

    try expectError(error.TargetUidRequiresImport, parseArgs(&.{ "--target-uid", "2" }));
    try expectError(error.ManagementConflictsWithImport, parseArgs(&.{ "--import-zon", "in.zon", "--manage" }));
    try expectError(error.ExportConflictsWithImport, parseArgs(&.{ "--export", "1", "--output", "out.zon", "--import-zon", "in.zon" }));
    try expectError(error.InvalidAccountIdentity, parseArgs(&.{ "--import-zon", "in.zon", "--target-uid", "0" }));
    try expectError(error.MissingArgumentValue, parseArgs(&.{ "--import-zon", "" }));
    const import_opts = try parseArgs(&.{ "--import-zon", "edited.zon", "--target-uid", "2", "--data-dir", "saved data" });
    try std.testing.expectEqualStrings("edited.zon", import_opts.import_zon_path.?);
    try std.testing.expectEqual(2, import_opts.target_uid.?);
    try std.testing.expectEqualStrings("saved data", import_opts.data_override.?);
}

test "runImportZon opens absolute data_dir with iterate permission and imports edited ZON" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();

    var test_arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer test_arena.deinit();
    const a = test_arena.allocator();

    const data_dir = try tmp.dir.realPathFileAlloc(io, ".", a);
    const assets_dir = try std.Io.Dir.cwd().realPathFileAlloc(io, "assets/cnbeta350", a);

    {
        var adir = try std.Io.Dir.openDirAbsolute(io, assets_dir, .{});
        defer adir.close(io);
        var assets = try game.Assets.loadForSaveValidation(std.testing.allocator, io, adir);
        defer assets.deinit();
        var store = try Store.open(std.testing.allocator, io, tmp.dir, &assets);
        defer store.deinit();
        const rec = try store.createOrLogin("cliuser", "cli-pass");
        _ = try store.ensurePlayer(rec);

        var exported = std.Io.Writer.Allocating.init(std.testing.allocator);
        defer exported.deinit();
        try Store.exportSaved(io, tmp.dir, 1, &assets, std.testing.allocator, &exported.writer);
        const edited = try std.mem.replaceOwned(u8, std.testing.allocator, exported.written(), "\"Proxy\"", "\"CliImported\"");
        defer std.testing.allocator.free(edited);
        try tmp.dir.writeFile(io, .{ .sub_path = "edited.zon", .data = edited });
    }

    const import_path = try tmp.dir.realPathFileAlloc(io, "edited.zon", a);
    try std.testing.expectEqual(@as(u32, 1), try runImportZon(io, a, data_dir, assets_dir, import_path, null));

    {
        var adir = try std.Io.Dir.openDirAbsolute(io, assets_dir, .{});
        defer adir.close(io);
        var assets = try game.Assets.loadForSaveValidation(std.testing.allocator, io, adir);
        defer assets.deinit();
        var reopened = try Store.open(std.testing.allocator, io, tmp.dir, &assets);
        defer reopened.deinit();
        try std.testing.expectEqualStrings("CliImported", reopened.getById(1).?.data.player.?.nickname);
    }
}
