const std = @import("std");
const logging = @import("logging.zig");
const a = std.testing.allocator;
const io = std.testing.io;

test "current view is bounded, filtered and cleared without deleting history" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var journal = try logging.Journal.initIn(a, io, tmp.dir, .{ .max_entries = 3 });
    defer journal.deinit();
    journal.record(.info, "first");
    journal.record(.err, "second");
    journal.record(.warn, "third");
    journal.record(.info, "fourth");
    const entries = try journal.snapshot(a, .all, 0);
    defer a.free(entries);
    try std.testing.expectEqual(3, entries.len);
    try std.testing.expectEqualStrings("second", entries[0].text());
    const errors = try journal.snapshot(a, .errors, 0);
    defer a.free(errors);
    try std.testing.expectEqual(1, errors.len);
    const cleared = try journal.snapshot(a, .all, journal.latestSequence());
    defer a.free(cleared);
    try std.testing.expectEqual(0, cleared.len);
    try journal.start();
    journal.stop();
    const segments = try journal.listSegments(a);
    defer a.free(segments);
    try std.testing.expectEqual(1, segments.len);
    const contents = try journal.readSegment(a, segments[0].name());
    defer a.free(contents);
    try std.testing.expect(std.mem.indexOf(u8, contents, "second") != null);
    try std.testing.expectEqual(1, journal.status().dropped);
}

test "real segments rotate and survive subsequent sessions" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    for (0..2) |_| {
        var journal = try logging.Journal.initIn(a, io, tmp.dir, .{ .max_segment_bytes = 100, .max_segments = 4 });
        defer journal.deinit();
        for (0..3) |_| journal.record(.info, "a line long enough to force the next segment");
        try journal.start();
        journal.stop();
    }
    var reader = try logging.Journal.initIn(a, io, tmp.dir, .{});
    defer reader.deinit();
    const segments = try reader.listSegments(a);
    defer a.free(segments);
    try std.testing.expectEqual(6, segments.len);
    try std.testing.expectError(error.InvalidSegmentName, reader.readSegment(a, "../other.log"));
}

test "session storage limit is visible and keeps the live view" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var journal = try logging.Journal.initIn(a, io, tmp.dir, .{ .max_segment_bytes = 100, .max_segments = 1 });
    defer journal.deinit();
    for (0..3) |_| journal.record(.warn, "a line long enough to force the next segment");
    try journal.start();
    journal.stop();
    try std.testing.expectEqual(error.SessionLogLimitReached, journal.status().failure.?);
    const entries = try journal.snapshot(a, .all, 0);
    defer a.free(entries);
    try std.testing.expectEqual(3, entries.len);
}

test "diagnostics contain safe state and scrubbed logs; export failure does not alter output" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var journal = try logging.Journal.initIn(a, io, tmp.dir, .{});
    defer journal.deinit();
    journal.record(.info, "cmd=123 body_bytes=5");
    journal.record(.warn, "token=test-secret");
    journal.record(.err, "failed at C:\\Users\\Private\\config.zon");
    journal.record(.err, "exported \\\\fileserver\\share\\dump.zon");
    const report = try journal.diagnostics(a, .{ .version = "test-v1", .service_state = "stopped" });
    defer a.free(report);
    try std.testing.expect(std.mem.indexOf(u8, report, "test-v1") != null);
    try std.testing.expect(std.mem.indexOf(u8, report, "cmd=123") != null);
    try std.testing.expect(std.mem.indexOf(u8, report, "test-secret") == null);
    try std.testing.expect(std.mem.indexOf(u8, report, "Private") == null);
    try std.testing.expect(std.mem.indexOf(u8, report, "fileserver") == null);
    try journal.exportDiagnostics(tmp.dir, "diagnostics.txt", .{ .version = "test-v1", .service_state = "stopped" });
    try std.testing.expectError(error.FileNotFound, journal.exportDiagnostics(tmp.dir, "missing/diagnostics.txt", .{ .version = "v", .service_state = "stopped" }));
    const contents = try tmp.dir.readFileAlloc(io, "diagnostics.txt", a, .limited(64 * 1024));
    defer a.free(contents);
    try std.testing.expectEqualStrings(report, contents);
}

test "concurrent producers keep unique sequence order and complete disk output" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var journal = try logging.Journal.initIn(a, io, tmp.dir, .{ .max_entries = 512 });
    defer journal.deinit();
    try journal.start();
    const Producer = struct {
        fn run(target: *logging.Journal) void {
            for (0..100) |_| target.record(.info, "concurrent test event");
        }
    };
    var first = try io.concurrent(Producer.run, .{&journal});
    var second = try io.concurrent(Producer.run, .{&journal});
    first.await(io);
    second.await(io);
    journal.stop();
    const entries = try journal.snapshot(a, .all, 0);
    defer a.free(entries);
    try std.testing.expectEqual(200, entries.len);
    for (entries, 1..) |entry, index| try std.testing.expectEqual(index, entry.sequence);
    const segments = try journal.listSegments(a);
    defer a.free(segments);
    const disk = try journal.readSegment(a, segments[0].name());
    defer a.free(disk);
    try std.testing.expectEqual(200, std.mem.count(u8, disk, "concurrent test event"));
    try std.testing.expectEqual(0, journal.status().dropped);
}

test "CLI log append preserves previous contents and shares redaction" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "server.log", .data = "previous session\n" });
    var path_buffer: [4096]u8 = undefined;
    const path_length = try tmp.dir.realPathFile(io, "server.log", &path_buffer);
    try logging.openAppendFile(io, path_buffer[0..path_length]);
    logging.logFn(.info, .default, "append {d}", .{@as(u32, 42)});
    logging.logFn(.warn, .default, "password={s}", .{"test-secret"});
    logging.closeAppendFile();
    const disk = try tmp.dir.readFileAlloc(io, "server.log", a, .limited(4096));
    defer a.free(disk);
    try std.testing.expect(std.mem.startsWith(u8, disk, "previous session\n"));
    try std.testing.expect(std.mem.indexOf(u8, disk, "append 42") != null);
    try std.testing.expect(std.mem.indexOf(u8, disk, "test-secret") == null);
}

test "oversized history is rejected and real persistence failures remain visible" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const filename = "session-1-a-0000.log";
    const file = try tmp.dir.createFile(io, filename, .{});
    try file.setLength(io, 16 * 1024 * 1024 + 1);
    file.close(io);
    var journal = try logging.Journal.initIn(a, io, tmp.dir, .{});
    defer journal.deinit();
    try std.testing.expectError(error.StreamTooLong, journal.readSegment(a, filename));
    var name_buffer: [80]u8 = undefined;
    const blocked = try std.fmt.bufPrint(&name_buffer, "session-{s}-0000.log", .{journal.session[0..journal.session_len]});
    try tmp.dir.createDir(io, blocked, .default_dir);
    journal.record(.info, "remains visible");
    try journal.start();
    journal.stop();
    try std.testing.expect(journal.status().failure != null);
    const entries = try journal.snapshot(a, .all, 0);
    defer a.free(entries);
    try std.testing.expectEqualStrings("remains visible", entries[0].text());
}

test "failed atomic diagnostics replacement preserves existing report and can retry" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    try tmp.dir.writeFile(io, .{ .sub_path = "report.txt", .data = "previous report" });
    var journal = try logging.Journal.initIn(a, io, tmp.dir, .{});
    defer journal.deinit();
    var failing = io.vtable.*;
    failing.dirRename = struct {
        fn rename(_: ?*anyopaque, _: std.Io.Dir, _: []const u8, _: std.Io.Dir, _: []const u8) std.Io.Dir.RenameError!void {
            return error.AccessDenied;
        }
    }.rename;
    journal.io = .{ .userdata = io.userdata, .vtable = &failing };
    try std.testing.expectError(error.AccessDenied, journal.exportDiagnostics(tmp.dir, "report.txt", .{ .version = "v2", .service_state = "stopped" }));
    journal.io = io;
    const old = try tmp.dir.readFileAlloc(io, "report.txt", a, .limited(1024));
    defer a.free(old);
    try std.testing.expectEqualStrings("previous report", old);
    try journal.exportDiagnostics(tmp.dir, "report.txt", .{ .version = "v2", .service_state = "stopped" });
    const current = try tmp.dir.readFileAlloc(io, "report.txt", a, .limited(1024));
    defer a.free(current);
    try std.testing.expect(std.mem.indexOf(u8, current, "Version: v2") != null);

    // Transient Windows sharing/access errors retry and succeed after flushing sync().
    const Flaky = struct {
        var calls: usize = 0;
        var orig_rename: @TypeOf(io.vtable.dirRename) = undefined;
        fn rename(userdata: ?*anyopaque, old_dir: std.Io.Dir, old_sub: []const u8, new_dir: std.Io.Dir, new_sub: []const u8) std.Io.Dir.RenameError!void {
            calls += 1;
            if (calls <= 2) return error.AccessDenied;
            return orig_rename(userdata, old_dir, old_sub, new_dir, new_sub);
        }
    };
    Flaky.calls = 0;
    Flaky.orig_rename = io.vtable.dirRename;
    var retrying = io.vtable.*;
    retrying.dirRename = Flaky.rename;
    journal.io = .{ .userdata = io.userdata, .vtable = &retrying };
    try journal.exportDiagnostics(tmp.dir, "report.txt", .{ .version = "v3", .service_state = "stopped" });
    journal.io = io;
    try std.testing.expectEqual(@as(usize, 3), Flaky.calls);
    const retried = try tmp.dir.readFileAlloc(io, "report.txt", a, .limited(1024));
    defer a.free(retried);
    try std.testing.expect(std.mem.indexOf(u8, retried, "Version: v3") != null);
}

test "long generic log formatting is bounded and remains valid UTF8" {
    var journal = try logging.Journal.initMemory(a, io, .{});
    defer journal.deinit();
    logging.attach(&journal);
    defer logging.detach();
    var content: [3000]u8 = undefined;
    for (0..1000) |index| @memcpy(content[index * 3 ..][0..3], "中");
    for ([_][]const u8{ "", "a", "ab" }) |pad| {
        logging.logFn(.debug, .test_scope, "{s}{s}", .{ pad, &content });
    }
    const entries = try journal.snapshot(a, .all, 0);
    defer a.free(entries);
    try std.testing.expectEqual(3, entries.len);
    for (entries) |entry| {
        try std.testing.expect(std.unicode.utf8ValidateSlice(entry.text()));
        try std.testing.expect(std.mem.endsWith(u8, entry.text(), " [truncated]"));
    }
}

test "timestamps expose readable UTC milliseconds" {
    var buffer: [40]u8 = undefined;
    try std.testing.expectEqualStrings("2021-06-05 20:28:26.123 UTC", logging.formatTime(&buffer, 1622924906123));
}

test "timezone offset timestamp helpers format positive, negative, fractional and midnight rollover accurately" {
    var full: [40]u8 = undefined;
    // 2021-06-05 20:28:26.123 UTC => 2021-06-06 04:28:26.123 +08:00 (crosses midnight)
    try std.testing.expectEqualStrings("2021-06-06 04:28:26.123 +08:00", logging.formatTimeWithOffset(&full, 1622924906123, 480));
    try std.testing.expectEqualStrings("2021-06-05 15:28:26.123 -05:00", logging.formatTimeWithOffset(&full, 1622924906123, -300));
    try std.testing.expectEqualStrings("2021-06-06 01:58:26.123 +05:30", logging.formatTimeWithOffset(&full, 1622924906123, 330));
    try std.testing.expectEqualStrings("2021-06-05 20:28:26.123 UTC", logging.formatTimeWithOffset(&full, 1622924906123, 0));
    try std.testing.expectEqualStrings("epoch-ms=-5", logging.formatTimeWithOffset(&full, -5, 480));

    var clock: [16]u8 = undefined;
    try std.testing.expectEqualStrings("04:28:26", logging.formatClockWithOffset(&clock, 1622924906123, 480));
    try std.testing.expectEqualStrings("15:28:26", logging.formatClockWithOffset(&clock, 1622924906123, -300));
    // Epoch 0 at UTC-5 wraps cleanly without underflow to 19:00:00.
    try std.testing.expectEqualStrings("19:00:00", logging.formatClockWithOffset(&clock, 0, -300));

    var dt: [32]u8 = undefined;
    try std.testing.expectEqualStrings("2021-06-06 04:28:26", logging.formatDateTimeWithOffset(&dt, 1622924906123, 480));
    try std.testing.expectEqualStrings("2021-06-05 15:28:26", logging.formatDateTimeWithOffset(&dt, 1622924906123, -300));
}

test "production directory initializer creates nested session storage and owns its handle" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    var root_buffer: [4096]u8 = undefined;
    const length = try tmp.dir.realPath(io, &root_buffer);
    const path = try std.fs.path.join(a, &.{ root_buffer[0..length], "new", "logs" });
    defer a.free(path);
    var journal = try logging.Journal.init(a, io, path, .{});
    defer journal.deinit();
    journal.record(.info, "production init");
    try journal.start();
    journal.stop();
    const segments = try journal.listSegments(a);
    defer a.free(segments);
    try std.testing.expectEqual(1, segments.len);
    const contents = try journal.readSegment(a, segments[0].name());
    defer a.free(contents);
    try std.testing.expect(std.mem.indexOf(u8, contents, "production init") != null);
}

test "typed error metadata survives logFn, session files, CLI append and diagnostics" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var journal = try logging.Journal.initIn(a, io, tmp.dir, .{});
    defer journal.deinit();
    logging.attach(&journal);
    defer logging.detach();
    try tmp.dir.writeFile(io, .{ .sub_path = "cli.log", .data = "" });
    var path_buffer: [4096]u8 = undefined;
    const length = try tmp.dir.realPathFile(io, "cli.log", &path_buffer);
    {
        try logging.openAppendFile(io, path_buffer[0..length]);
        defer logging.closeAppendFile();
        logging.logFn(.err, .default, "Phaethon failed: {t}", .{error.MissingClientSecret});
        logging.logFn(.err, .default, "Phaethon errors: {t}; {t}", .{ @as(anyerror, error.InvalidToken), error.MissingClientSecret });
        logging.logFn(.err, .default, "Phaethon failed: {s}", .{"password=test-credential"});
        logging.logFn(.err, .default, "Phaethon failed: {s}", .{"C:\\Users\\TestUser\\private-config.zon"});
    }
    const entries = try journal.snapshot(a, .all, 0);
    defer a.free(entries);
    try std.testing.expectEqual(4, entries.len);
    try std.testing.expectEqualStrings("Phaethon failed: MissingClientSecret", entries[0].text());
    try std.testing.expectEqualStrings("Phaethon errors: InvalidToken; MissingClientSecret", entries[1].text());
    for (entries[2..]) |entry| try std.testing.expectEqualStrings("[sensitive details omitted]", entry.text());
    try journal.start();
    journal.stop();
    const segments = try journal.listSegments(a);
    defer a.free(segments);
    try std.testing.expectEqual(1, segments.len);
    const session = try journal.readSegment(a, segments[0].name());
    defer a.free(session);
    const cli = try tmp.dir.readFileAlloc(io, "cli.log", a, .limited(4096));
    defer a.free(cli);
    try journal.exportDiagnostics(tmp.dir, "diagnostics.txt", .{ .version = "test", .service_state = "failed" });
    const diagnostics = try tmp.dir.readFileAlloc(io, "diagnostics.txt", a, .limited(4096));
    defer a.free(diagnostics);
    for ([_][]const u8{ session, cli, diagnostics }) |contents| {
        try std.testing.expect(std.mem.indexOf(u8, contents, "Phaethon failed: MissingClientSecret") != null);
        try std.testing.expect(std.mem.indexOf(u8, contents, "Phaethon errors: InvalidToken; MissingClientSecret") != null);
        try std.testing.expect(std.mem.indexOf(u8, contents, "test-credential") == null);
        try std.testing.expect(std.mem.indexOf(u8, contents, "private-config.zon") == null);
        try std.testing.expectEqual(2, std.mem.count(u8, contents, "[sensitive details omitted]"));
    }
}

test "redaction covers strings, mixed args, and direct records" {
    var journal = try logging.Journal.initMemory(a, io, .{});
    defer journal.deinit();
    logging.attach(&journal);
    defer logging.detach();
    logging.logFn(.err, .default, "Phaethon failed: {s}", .{"MissingClientSecret"});
    logging.logFn(.err, .default, "Phaethon failed: {s}", .{"token=redacted-arg"});
    logging.logFn(.err, .default, "Phaethon failed: {t}; {s}", .{ error.InvalidToken, "secret=redacted-arg" });
    logging.logFn(.err, .default, "Phaethon failed: token=redacted-literal", .{});
    journal.record(.err, "Phaethon failed: MissingClientSecret");
    const entries = try journal.snapshot(a, .all, 0);
    defer a.free(entries);
    try std.testing.expectEqual(5, entries.len);
    for (entries) |entry| try std.testing.expectEqualStrings("[sensitive details omitted]", entry.text());
    const report = try journal.diagnostics(a, .{ .version = "test", .service_state = "failed" });
    defer a.free(report);
    try std.testing.expect(std.mem.indexOf(u8, report, "redacted-") == null);
    try std.testing.expect(std.mem.indexOf(u8, report, "MissingClientSecret") == null);
    try std.testing.expect(std.mem.indexOf(u8, report, "InvalidToken") == null);
}

test "truncated multi-byte log lines preserve valid UTF-8 without reading past written length" {
    var journal = try logging.Journal.initMemory(a, io, .{});
    defer journal.deinit();
    logging.attach(&journal);
    defer logging.detach();
    var long_cjk: [6 * 300]u8 = undefined;
    for (0..300) |i| @memcpy(long_cjk[i * 6 ..][0..6], "中文");
    logging.logFn(.info, .default, "{s}", .{&long_cjk});
    const entries = try journal.snapshot(a, .all, 0);
    defer a.free(entries);
    try std.testing.expectEqual(1, entries.len);
    const text = entries[0].text();
    try std.testing.expect(std.mem.endsWith(u8, text, " [truncated]"));
    try std.testing.expect(std.unicode.utf8ValidateSlice(text));
}

test "exportDiagnostics writes cleanly to an absolute file path" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir_abs = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(dir_abs);
    const out_abs = try std.fs.path.join(a, &.{ dir_abs, "abs-diagnostics.txt" });
    defer a.free(out_abs);
    var journal = try logging.Journal.initMemory(a, io, .{});
    defer journal.deinit();
    journal.record(.info, "abs export probe");
    try journal.exportDiagnostics(std.Io.Dir.cwd(), out_abs, .{ .version = "v0.2.0", .service_state = "stopped" });
    const content = try tmp.dir.readFileAlloc(io, "abs-diagnostics.txt", a, .limited(4096));
    defer a.free(content);
    try std.testing.expect(std.mem.indexOf(u8, content, "abs export probe") != null);
}

test "sanitized preserves URLs while still redacting Windows drive paths" {
    try std.testing.expectEqualStrings(
        "http://127.0.0.1:12401/query_dispatch",
        logging.sanitized("http://127.0.0.1:12401/query_dispatch"),
    );
    try std.testing.expectEqualStrings(
        "https://example.com/status",
        logging.sanitized("https://example.com/status"),
    );
    for ([_][]const u8{
        "C:\\Users\\TestUser\\private-config.zon",
        "D:/local/path",
        "path=D:/local/path",
        "file:///C:/secret.txt",
        "\\\\fileserver\\share\\file",
        "/home/user/save",
        "/HOME/admin/x",
        "Bearer abc",
        "密码无效",
        "凭据过期",
        "密钥文件错误",
    }) |path_msg| {
        try std.testing.expectEqualStrings("[sensitive details omitted]", logging.sanitized(path_msg));
    }
}

test "near-limit ASCII logs stay untruncated and scoped truncated CJK logs avoid double suffix" {
    var journal = try logging.Journal.initMemory(a, io, .{});
    defer journal.deinit();
    logging.attach(&journal);
    defer logging.detach();

    const long_ascii: [1530]u8 = @splat('a');
    journal.record(.info, &long_ascii);

    var long_cjk: [6 * 300]u8 = undefined;
    for (0..300) |i| @memcpy(long_cjk[i * 6 ..][0..6], "中文");
    logging.logFn(.info, .game, "{s}", .{&long_cjk});

    const entries = try journal.snapshot(a, .all, 0);
    defer a.free(entries);
    try std.testing.expectEqual(2, entries.len);

    try std.testing.expectEqualStrings(&long_ascii, entries[0].text());
    try std.testing.expect(!std.mem.endsWith(u8, entries[0].text(), " [truncated]"));

    const cjk_text = entries[1].text();
    try std.testing.expect(std.mem.endsWith(u8, cjk_text, " [truncated]"));
    try std.testing.expect(std.mem.indexOf(u8, cjk_text, " [ [truncated]") == null);
    try std.testing.expectEqual(1, std.mem.count(u8, cjk_text, " [truncated]"));
    try std.testing.expect(std.unicode.utf8ValidateSlice(cjk_text));
}
