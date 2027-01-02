const std = @import("std");
const core = @import("phaethon");
const Store = @import("store");
const game = @import("game");
const management = @import("management_console.zig");
const windows = std.os.windows;
const release = @import("release");

const SignalHostGuard = struct {
    const unattached: u32 = 1 << 31;

    ptr: ?*core.Host = null,
    state: std.atomic.Value(u32) = .init(unattached),

    fn attach(self: *SignalHostGuard, host: *core.Host) void {
        self.ptr = host;
        self.state.store(0, .release);
    }

    fn acquire(self: *SignalHostGuard) ?*core.Host {
        var cur = self.state.load(.acquire);
        while ((cur & unattached) == 0) {
            if (self.state.cmpxchgWeak(cur, cur + 1, .acquire, .acquire)) |actual| {
                cur = actual;
            } else {
                return self.ptr;
            }
        }
        return null;
    }

    fn release(self: *SignalHostGuard) void {
        _ = self.state.fetchSub(1, .release);
    }

    fn detach(self: *SignalHostGuard) void {
        _ = self.state.fetchOr(unattached, .acq_rel);
        while ((self.state.load(.acquire) & ~unattached) != 0) Sleep(1);
        self.ptr = null;
    }
};

var signal_host: SignalHostGuard = .{};
var management_io: ?std.Io = null;

const logging = @import("logging");
pub const english_server_console = true;
pub const std_options: std.Options = .{ .logFn = logging.logFn };

extern "kernel32" fn SetConsoleCtrlHandler(?*const fn (u32) callconv(.winapi) windows.BOOL, windows.BOOL) callconv(.winapi) windows.BOOL;
extern "kernel32" fn SetConsoleOutputCP(wCodePageID: u32) callconv(.winapi) windows.BOOL;
extern "kernel32" fn Sleep(dwMilliseconds: u32) callconv(.winapi) void;

fn onConsoleSignal(signal: u32) callconv(.winapi) windows.BOOL {
    switch (signal) {
        0, 1, 2, 5, 6 => {
            if (signal_host.acquire()) |host| {
                defer signal_host.release();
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

const Flag = enum {
    @"--help",
    @"--version",
    @"--manage",
    @"--trace-game",
    @"--backup-on-stop",
    @"--config",
    @"--data-dir",
    @"--log-file",
    @"--export",
    @"--output",
    @"--import-zon",
    @"--target-uid",
    @"--hotfix-status",
    @"--import-hotfix",
    @"--fetch-hotfix",
    @"--reset-hotfix",
    @"--apply",
    @"--keep-audio-overlay",
};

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
    hotfix_status: bool = false,
    import_hotfix_path: ?[]const u8 = null,
    fetch_hotfix: bool = false,
    fetch_hotfix_url: ?[]const u8 = null,
    reset_hotfix: bool = false,
    apply_hotfix: bool = false,
    keep_audio_overlay: bool = false,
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
            .@"--hotfix-status" => options.hotfix_status = true,
            .@"--import-hotfix" => options.import_hotfix_path = try takeValue(&args),
            .@"--fetch-hotfix" => {
                options.fetch_hotfix = true;
                if (args.len != 0 and !std.mem.startsWith(u8, args[0], "--")) {
                    options.fetch_hotfix_url = try takeValue(&args);
                }
            },
            .@"--reset-hotfix" => options.reset_hotfix = true,
            .@"--apply" => options.apply_hotfix = true,
            .@"--keep-audio-overlay" => options.keep_audio_overlay = true,
        }
    }
    const hotfix_ops: u8 = @as(u8, @intFromBool(options.hotfix_status)) +
        @as(u8, @intFromBool(options.import_hotfix_path != null)) +
        @as(u8, @intFromBool(options.fetch_hotfix)) +
        @as(u8, @intFromBool(options.reset_hotfix));
    if (hotfix_ops > 1) return error.ConflictingHotfixArguments;
    if (hotfix_ops != 0) {
        if (options.mode == .manage) return error.ManagementConflictsWithHotfix;
        if (options.export_id != null or options.import_zon_path != null) return error.HotfixConflictsWithSaveTools;
    }
    if (options.apply_hotfix and !options.fetch_hotfix) return error.ApplyRequiresFetchHotfix;
    if (options.keep_audio_overlay and options.import_hotfix_path == null and !options.fetch_hotfix) {
        return error.KeepAudioOverlayRequiresHotfixWrite;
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

fn logLoadDiag(prefix: []const u8, err: anyerror, load_diag: *const game.LoadDiagnostics) void {
    var diag_buf: [320]u8 = undefined;
    const summary = load_diag.formatSummary(&diag_buf);
    if (summary.len != 0) std.log.err("{s} ({t}): {s}", .{ prefix, err, summary });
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
        logLoadDiag("Import asset check failed", err, &load_diag);
        return err;
    };
    defer assets.deinit();
    load_diag.reset();
    var store = Store.openWithDiagnostics(arena, io, data, &assets, &load_diag) catch |err| {
        logLoadDiag("Import save store check failed", err, &load_diag);
        return err;
    };
    defer store.deinit();
    const source = try readNullTerminatedFile(arena, io, import_path);
    load_diag.reset();
    load_diag.setFile(std.fs.path.basename(import_path));
    return store.importZonWithDiagnostics(source, target_uid, &load_diag) catch |err| {
        logLoadDiag("Import ZON save failed", err, &load_diag);
        return err;
    };
}

pub fn main(init: std.process.Init) !void {
    _ = SetConsoleOutputCP(65001);
    const io = init.io;
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    const usage = "Phaethon " ++ release.version ++ " [--version] [--config <phaethon.zon>] [--data-dir <directory>] [--log-file <file.log>] [--trace-game] [--backup-on-stop] [--manage | --export <account-id> --output <file.zon> | --import-zon <file.zon> [--target-uid <account-id>] | --hotfix-status | --import-hotfix <file> [--keep-audio-overlay] | --fetch-hotfix [url] [--apply] [--keep-audio-overlay] | --reset-hotfix]";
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
            logLoadDiag("Export asset check failed", err, &load_diag);
            return err;
        };
        defer assets.deinit();
        var contents = std.Io.Writer.Allocating.init(arena);
        load_diag.reset();
        Store.exportSavedWithDiagnostics(io, data, id, &assets, arena, &contents.writer, &load_diag) catch |err| {
            logLoadDiag("Export save failed", err, &load_diag);
            return err;
        };
        const target = options.output_path.?;
        var output = try std.Io.Dir.cwd().createFileAtomic(io, target, .{});
        defer output.deinit(io);
        try output.file.writeStreamingAll(io, contents.written());
        try Store.commitAtomic(io, &output, .{ .replace = false, .sync = true });
        std.log.info("Saved read-only ZON export ({s})", .{std.fs.path.basename(target)});
        return;
    }
    if (options.import_zon_path) |import_path| {
        var config = try core.Config.load(arena, io, path, options.data_override);
        defer config.deinit();
        const imported_uid = try runImportZon(io, arena, config.data_dir, config.assets_dir, import_path, options.target_uid);
        std.log.info("Imported validated ZON save into account {d} (pre-import backup created)", .{imported_uid});
        return;
    }
    if (options.hotfix_status or options.import_hotfix_path != null or options.fetch_hotfix or options.reset_hotfix) {
        try runHotfixCli(arena, io, path, options);
        return;
    }
    const host_allocator = std.heap.smp_allocator;
    const host = try host_allocator.create(core.Host);
    defer host_allocator.destroy(host);
    host.* = .{ .io = io, .allocator = host_allocator, .config_path = path, .data_override = options.data_override };
    if (options.trace_game) host.on_game_trace = core.GameTrace.log;
    host.auto_backup.store(options.auto_backup, .release);
    const manage = options.mode == .manage;
    if (manage) {
        management_io = io;
        host.on_update = onManagementUpdate;
    }
    defer management_io = null;
    try host.start();
    signal_host.attach(host);
    defer signal_host.detach();
    const handler_ok = SetConsoleCtrlHandler(onConsoleSignal, .TRUE).toBool();
    defer if (handler_ok) {
        _ = SetConsoleCtrlHandler(onConsoleSignal, .FALSE);
    };
    if (!handler_ok) {
        host.requestStop();
        host.join();
        return error.ConsoleHandlerFailed;
    }
    defer {
        host.requestStop();
        host.join();
    }
    // A redirected script can supply the first command before startup finishes.
    if (manage) while (true) {
        startup_update.reset();
        if (host.snapshot().state != .starting) break;
        startup_update.waitUncancelable(io);
    };
    var input = if (manage and host.snapshot().state == .running) try io.concurrent(management.run, .{host}) else null;
    host.join();
    // Also wakes a blocked pipe/console read after Ctrl+C or worker failure.
    if (input) |*future| future.cancel(io) catch |err| if (err != error.Canceled) return err;
    if (host.snapshot().state == .failed) return error.ServerFailed;
}

fn runHotfixCli(arena: std.mem.Allocator, io: std.Io, config_path: []const u8, options: Options) !void {
    var doc: ?core.Config.Document = core.Config.readDocument(arena, io, config_path) catch |err| switch (err) {
        error.FileNotFound => null,
        else => return err,
    };
    defer if (doc) |*d| d.deinit();
    const configured_hotfix_path = if (doc) |d| d.paths.hotfix_path else null;
    const overlay_mode: core.Profile.AudioOverlayMode = if (doc) |d| d.paths.audio_overlay_mode else .off;
    const legacy_3_3_fallback = if (doc) |d| d.legacy_audio_3_3_fallback else false;
    const hotfix_path = try core.Config.resolveHotfixPath(arena, io, config_path, configured_hotfix_path);

    var stdout_buf: [4096]u8 = undefined;
    var stdout_writer = std.Io.File.stdout().writerStreaming(io, &stdout_buf);
    const out = &stdout_writer.interface;

    if (options.hotfix_status) {
        var eff = try core.Hotfix.resolveEffective(arena, io, hotfix_path, configured_hotfix_path != null);
        defer eff.deinit();
        const s = eff.toSummaryWithFallback(overlay_mode, legacy_3_3_fallback);
        try out.print(
            "Client version: {s}\nHotfix path: {s}\nSource: {t}\nRevisions: data={s} res={s} audio={s} silence={s}\nAudio overlay mode: {t} ({s})\n",
            .{
                core.client_version,
                hotfix_path,
                s.source,
                std.mem.sliceTo(&s.data_revision, 0),
                std.mem.sliceTo(&s.res_revision, 0),
                std.mem.sliceTo(&s.audio_revision, 0),
                std.mem.sliceTo(&s.silence_revision, 0),
                s.overlay_mode,
                std.mem.sliceTo(&s.overlay_label, 0),
            },
        );
        if (s.has_custom_overlay) {
            try out.print("Custom audio overlay in hotfix.zon: {s}\n", .{std.mem.sliceTo(&s.custom_overlay_label, 0)});
        }
        if (s.source == .fallback_version_mismatch) {
            try out.print("Warning: external hotfix targets {s}; using built-in defaults.\n", .{std.mem.sliceTo(&s.external_version, 0)});
        }
        try out.flush();
        return;
    }

    if (options.reset_hotfix) {
        const removed = try core.Hotfix.removeFile(io, hotfix_path);
        if (removed) {
            try out.print("Removed external hotfix {s}; restored built-in {s} defaults.\n", .{ hotfix_path, core.client_version });
        } else {
            try out.print("No external hotfix found at {s}; already using built-in defaults.\n", .{hotfix_path});
        }
        try out.flush();
        return;
    }

    var incoming: core.Hotfix.Document = if (options.import_hotfix_path) |src_path|
        try core.Hotfix.loadFile(arena, io, src_path)
    else blk: {
        var current_eff: core.Hotfix.Effective = core.Hotfix.resolveEffective(arena, io, hotfix_path, false) catch .{};
        defer current_eff.deinit();
        const baseline = core.Hotfix.RevisionBaseline.fromCdn(current_eff.cdn, current_eff.custom_overlay);
        var check = core.Hotfix.checkUpdates(arena, io, options.fetch_hotfix_url, baseline);
        if (check.manifest) |manifest_doc| {
            check.manifest = null;
            if (check.source_url) |src_url| {
                try out.print("Source URL: {s}\n", .{src_url});
            }
            break :blk manifest_doc;
        }
        if (check.manifest_http_status) |code| {
            std.log.err("Remote hotfix query returned HTTP {d} ({?t})", .{ code, check.manifest_err });
        } else {
            std.log.err("Remote hotfix query failed ({?t})", .{check.manifest_err});
        }
        try out.flush();
        return check.manifest_err orelse error.HttpStatusNotOk;
    };
    defer incoming.deinit();

    const should_apply = options.import_hotfix_path != null or options.apply_hotfix;
    try out.print(
        "Parsed hotfix ({t}): client={s} (matches={}) data={s} res={s} audio={s} silence={s}\n",
        .{
            incoming.format,
            incoming.data.client_version,
            incoming.data.versionMatches(),
            incoming.data.design_data.data_revision,
            incoming.data.game_res.res_revision,
            incoming.data.game_res.audio_revision,
            incoming.data.silence_data.silence_revision,
        },
    );
    if (incoming.data.audio_overlay) |ov| {
        try out.print(
            "Audio overlay included: {s} (audio_version={d} bytes)\n",
            .{ core.Profile.extractOverlayLabel(ov.upstream_url_overlay), ov.audio_version_size },
        );
    } else {
        try out.writeAll("Audio overlay included: none\n");
    }
    if (!should_apply) {
        try out.writeAll("Read-only preview complete. Re-run with --apply to write hotfix.zon.\n");
        try out.flush();
        return;
    }
    if (!incoming.data.versionMatches()) {
        std.log.err("Hotfix client version {s} does not match supported {s}", .{ incoming.data.client_version, core.client_version });
        return error.HotfixVersionMismatch;
    }
    var existing_doc: ?core.Hotfix.Document = core.Hotfix.loadFile(arena, io, hotfix_path) catch |err| switch (err) {
        error.FileNotFound, error.InvalidHotfixFormat, error.InvalidHotfixMetadata => null,
        else => return err,
    };
    defer if (existing_doc) |*d| d.deinit();
    const existing_data: ?core.Hotfix.Data = if (existing_doc) |d| (if (d.data.versionMatches()) d.data else null) else null;
    const keep_audio = options.keep_audio_overlay or overlay_mode == .keep_current;
    const apply_audio = !keep_audio and incoming.data.audio_overlay != null;
    const merged = core.Hotfix.mergeForApply(incoming.data, existing_data, true, apply_audio);
    try core.Hotfix.saveFile(arena, io, hotfix_path, merged);
    try out.print("Saved validated hotfix to {s} (audio_overlay updated={}). Restart Phaethon to apply.\n", .{ hotfix_path, apply_audio });
    try out.flush();
}

var startup_update: std.Io.Event = .unset;

test {
    _ = management;
}

fn onManagementUpdate() void {
    if (management_io) |io| startup_update.set(io);
}

test "SignalHostGuard blocks detach until in-flight callbacks release and rejects post-detach acquires" {
    const io = std.testing.io;
    var dummy: core.Host = .{
        .io = io,
        .allocator = std.testing.allocator,
        .config_path = "",
    };
    var guard: SignalHostGuard = .{};
    try std.testing.expect(guard.acquire() == null);

    guard.attach(&dummy);
    const held = guard.acquire() orelse return error.TestExpectedNonNull;
    try std.testing.expect(held == &dummy);

    var released = std.atomic.Value(bool).init(false);
    var releaser = try io.concurrent(struct {
        fn run(g: *SignalHostGuard, flag: *std.atomic.Value(bool), t_io: std.Io) void {
            t_io.sleep(.fromMilliseconds(15), .awake) catch {};
            flag.store(true, .release);
            g.release();
        }
    }.run, .{ &guard, &released, io });
    defer releaser.await(io);

    guard.detach();
    try std.testing.expect(released.load(.acquire));
    try std.testing.expect(guard.acquire() == null);
    try std.testing.expect(guard.ptr == null);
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

    try expectError(error.ConflictingHotfixArguments, parseArgs(&.{ "--hotfix-status", "--reset-hotfix" }));
    try expectError(error.ManagementConflictsWithHotfix, parseArgs(&.{ "--manage", "--hotfix-status" }));
    try expectError(error.HotfixConflictsWithSaveTools, parseArgs(&.{ "--export", "1", "--output", "out.zon", "--hotfix-status" }));
    try expectError(error.ApplyRequiresFetchHotfix, parseArgs(&.{"--apply"}));
    try expectError(error.KeepAudioOverlayRequiresHotfixWrite, parseArgs(&.{"--keep-audio-overlay"}));
    const fetch_opts = try parseArgs(&.{ "--fetch-hotfix", "https://example.com/hotfix.zon", "--apply", "--keep-audio-overlay" });
    try std.testing.expect(fetch_opts.fetch_hotfix);
    try std.testing.expectEqualStrings("https://example.com/hotfix.zon", fetch_opts.fetch_hotfix_url.?);
    try std.testing.expect(fetch_opts.apply_hotfix);
    try std.testing.expect(fetch_opts.keep_audio_overlay);

    const default_fetch = try parseArgs(&.{ "--fetch-hotfix", "--apply" });
    try std.testing.expect(default_fetch.fetch_hotfix);
    try std.testing.expect(default_fetch.fetch_hotfix_url == null);
    try std.testing.expect(default_fetch.apply_hotfix);
}

test "runImportZon opens absolute data_dir with iterate permission and imports edited ZON" {
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();

    var test_arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer test_arena.deinit();
    const a = test_arena.allocator();

    const data_dir = try tmp.dir.realPathFileAlloc(io, ".", a);
    const assets_dir = try std.Io.Dir.cwd().realPathFileAlloc(io, "assets/phlegon", a);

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
