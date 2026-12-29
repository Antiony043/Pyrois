const std = @import("std");
const files = @import("client_files");
const processes = @import("client_process");
const Io = std.Io;
pub const helper_arg = "--pyrois-zift-apply";
pub const Preview = struct {
    source: [128]u8 = undefined,
    source_len: usize = 0,
    target: [128]u8 = undefined,
    target_len: usize = 0,
    package_size: u64,
    header_hash: [32]u8,
    resuming: bool = false,
    pub fn from(self: *const Preview) []const u8 {
        return self.source[0..self.source_len];
    }
    pub fn to(self: *const Preview) []const u8 {
        return self.target[0..self.target_len];
    }
};

/// Schema-0 layout is documented by the fixed Zift source (vendor/zift/SOURCE.md).
/// This previews bounded identity metadata; Zift validates directory, recipes,
/// source hashes and disk space before mutation and finished hashes with -v.
pub fn inspect(a: std.mem.Allocator, io: Io, path: []const u8, directory: []const u8) !Preview {
    const file = try Io.Dir.cwd().openFile(io, path, .{});
    defer file.close(io);
    const size = (try file.stat(io)).size;
    var preamble: [16]u8 = undefined;
    if (try file.readPositionalAll(io, &preamble, 0) != 16 or size < 80) return error.InvalidZiff;
    if (!std.mem.eql(u8, preamble[0..4], "ZIFF") or std.mem.readInt(u16, preamble[4..6], .little) != 0 or std.mem.readInt(u16, preamble[6..8], .little) != 1) return error.UnsupportedZiff;
    const length = std.mem.readInt(u64, preamble[8..16], .little);
    if (length < 106 or length > 362 or length > size - 80) return error.InvalidZiffIdentity;
    var bytes: [362]u8 = undefined;
    const header = bytes[0..@intCast(length)];
    if (try file.readPositionalAll(io, header, 16) != length) return error.InvalidZiff;
    if (std.mem.readInt(u64, header[0..8], .little) & ~@as(u64, 5) != 0 or std.mem.readInt(u16, header[16..18], .little) != 1) return error.NotSupportedZzzPackage;
    const source_len: usize = std.mem.readInt(u16, header[18..20], .little);
    if (source_len == 0 or source_len > 128 or 22 + source_len > header.len) return error.InvalidZiffIdentity;
    const target_len: usize = std.mem.readInt(u16, header[20 + source_len ..][0..2], .little);
    if (target_len == 0 or target_len > 128 or header.len != 106 + source_len + target_len) return error.InvalidZiffIdentity;
    const source = header[20..][0..source_len];
    const target = header[22 + source_len ..][0..target_len];
    try files.validVersion(source);
    try files.validVersion(target);
    var footer: [64]u8 = undefined;
    if (try file.readPositionalAll(io, &footer, size - 64) != 64 or !std.mem.eql(u8, footer[60..64], "ZIFX")) return error.InvalidZiff;
    if (std.mem.readInt(u32, footer[56..60], .little) != 0) return error.UnsupportedZiff;
    const directory_offset = std.mem.readInt(u64, footer[0..8], .little);
    const stored = std.mem.readInt(u64, footer[8..16], .little);
    if (directory_offset < 16 + length or directory_offset > size - 64 or stored != size - 64 - directory_offset) return error.InvalidZiff;
    var dir = try Io.Dir.cwd().openDir(io, directory, .{});
    defer dir.close(io);
    const resuming = try matchingJournal(io, dir, header, &footer);
    if (!resuming) {
        const current = try files.version(a, io, dir);
        defer a.free(current);
        if (!std.mem.eql(u8, source, current) and !std.mem.eql(u8, target, current)) return error.SourceVersionMismatch;
    }
    var result: Preview = .{ .source_len = source_len, .target_len = target_len, .package_size = size, .header_hash = undefined, .resuming = resuming };
    @memcpy(result.source[0..source_len], source);
    @memcpy(result.target[0..target_len], target);
    var digest = std.crypto.hash.sha2.Sha256.init(.{});
    digest.update(header);
    digest.update(&footer);
    digest.final(&result.header_hash);
    return result;
}

/// Zift's fixed ZIFTIP00 state binds BLAKE3(header || footer) and its own
/// checksum. A matching journal permits preview even if a partially rewritten
/// resources.assets cannot expose a version. Zift still validates all recovery
/// artifacts and counters before touching the installation.
fn matchingJournal(io: Io, dir: Io.Dir, header: []const u8, footer: []const u8) !bool {
    const file = dir.openFile(io, ".zift-work/state", .{}) catch |err| {
        if (err == error.FileNotFound) return false;
        return err;
    };
    defer file.close(io);
    var bytes: [104]u8 = undefined;
    if ((try file.stat(io)).size != bytes.len or try file.readPositionalAll(io, &bytes, 0) != bytes.len or !std.mem.eql(u8, bytes[0..8], "ZIFTIP00")) return error.InvalidZiftRecoveryState;
    var checksum: [32]u8 = undefined;
    std.crypto.hash.Blake3.hash(bytes[0..72], &checksum, .{});
    if (!std.mem.eql(u8, &checksum, bytes[72..104])) return error.InvalidZiftRecoveryState;
    const flags = std.mem.readInt(u64, bytes[64..72], .little);
    if (flags > 1) return error.InvalidZiftRecoveryState;
    var binding = std.crypto.hash.Blake3.init(.{});
    binding.update(header);
    binding.update(footer);
    binding.final(&checksum);
    if (!std.mem.eql(u8, &checksum, bytes[8..40])) {
        if (flags == 0) return error.DifferentInterruptedPackage;
        return false;
    }
    const units = std.mem.readInt(u64, bytes[40..48], .little);
    const next = std.mem.readInt(u64, bytes[56..64], .little);
    if (units != std.mem.readInt(u32, header[header.len - 4 ..][0..4], .little) or next > units or (flags == 1 and next != units)) return error.InvalidZiftRecoveryState;
    return true;
}

pub const Evidence = struct {
    complete: bool = false,
    reconstructed: bool = false,
    checked: bool = false,
    pub fn line(self: *Evidence, value: []const u8) void {
        const text = std.mem.trim(u8, value, " \r\n\t");
        if (std.mem.eql(u8, text, "Complete!")) self.complete = true;
        if (std.mem.startsWith(u8, text, "Files reconstructed:")) self.reconstructed = true;
        if (std.mem.startsWith(u8, text, "Finished files checked:")) self.checked = true;
    }
    pub fn verify(self: Evidence, term: std.process.Child.Term) !void {
        if (term != .exited or term.exited != 0) return error.ZiftFailed;
        if (!self.complete or !self.reconstructed or !self.checked) return error.ZiftCompletionNotConfirmed;
    }
};

fn formatLogPath(a: std.mem.Allocator, exe_dir: []const u8, now_ms: i64, nonce: [4]u8) ![]u8 {
    var name_buf: [64]u8 = undefined;
    const name = std.fmt.bufPrint(&name_buf, "zift-{d}-{x}.log", .{ now_ms, nonce }) catch unreachable;
    return std.fs.path.join(a, &.{ exe_dir, "logs", name });
}

fn prepareLogPath(a: std.mem.Allocator, io: Io, exe_dir: []const u8, now_ms: i64, nonce: [4]u8) ![]u8 {
    const logs_dir = try std.fs.path.join(a, &.{ exe_dir, "logs" });
    defer a.free(logs_dir);
    try Io.Dir.cwd().createDirPath(io, logs_dir);
    return formatLogPath(a, exe_dir, now_ms, nonce);
}

pub const LineFn = *const fn (*anyopaque, []const u8) void;
pub fn run(a: std.mem.Allocator, io: Io, helper_exe: []const u8, package: []const u8, directory: []const u8, preview: Preview, callback: LineFn, ctx: *anyopaque) !void {
    const now = try inspect(a, io, package, directory);
    if (now.package_size != preview.package_size or !std.mem.eql(u8, &now.header_hash, &preview.header_hash)) return error.PackageChangedReviewAgain;
    try processes.requireStopped(a, directory);
    const exe_dir = std.fs.path.dirname(helper_exe) orelse return error.InvalidExecutablePath;
    var nonce: [4]u8 = undefined;
    io.random(&nonce);
    const now_ms = @max(0, Io.Clock.real.now(io).toMilliseconds());
    const log_path = try prepareLogPath(a, io, exe_dir, now_ms, nonce);
    defer a.free(log_path);
    callback(ctx, log_path);
    try runTool(a, io, &.{ helper_exe, helper_arg, package, directory }, directory, log_path, callback, ctx);
    var dir = try Io.Dir.cwd().openDir(io, directory, .{});
    defer dir.close(io);
    const current = try files.version(a, io, dir);
    defer a.free(current);
    if (!std.mem.eql(u8, current, preview.to())) return error.TargetVersionNotConfirmed;
}

extern "kernel32" fn WaitForSingleObject(std.os.windows.HANDLE, u32) callconv(.winapi) u32;

fn runTool(a: std.mem.Allocator, io: Io, argv: []const []const u8, directory: []const u8, log_path: []const u8, callback: LineFn, ctx: *anyopaque) !void {
    const stderr_path = try a.print("{s}.stderr", .{log_path});
    defer a.free(stderr_path);
    const stdout_file = try Io.Dir.cwd().createFile(io, log_path, .{ .exclusive = true });
    defer stdout_file.close(io);
    const stderr_file = try Io.Dir.cwd().createFile(io, stderr_path, .{ .exclusive = true });
    defer stderr_file.close(io);
    // Separate file objects for each output and each reader: Windows process
    // inheritance may reopen handles with independent synchronous cursors.
    const stdout_reader = try Io.Dir.cwd().openFile(io, log_path, .{});
    defer stdout_reader.close(io);
    const stderr_reader = try Io.Dir.cwd().openFile(io, stderr_path, .{});
    defer stderr_reader.close(io);
    var child = try std.process.spawn(io, .{ .argv = argv, .cwd = .{ .path = directory }, .stdin = .ignore, .stdout = .{ .file = stdout_file }, .stderr = .{ .file = stderr_file }, .create_no_window = true });
    const Stream = struct {
        line: [8192]u8 = undefined,
        length: usize = 0,
        offset: u64 = 0,
        evidence: Evidence = .{},
        failed: bool = false,
        fn read(self: *@This(), file: Io.File, stream_io: Io, cb: LineFn, context: *anyopaque) void {
            var buffer: [4096]u8 = undefined;
            while (true) {
                const count = file.readPositionalAll(stream_io, &buffer, self.offset) catch {
                    self.failed = true;
                    return;
                };
                self.offset += count;
                for (buffer[0..count]) |byte| {
                    if (byte == '\r' or byte == '\n' or self.length == self.line.len) {
                        self.flush(cb, context);
                        if (byte == '\r' or byte == '\n') continue;
                    }
                    self.line[self.length] = byte;
                    self.length += 1;
                }
                if (count < buffer.len) break;
            }
        }
        fn flush(self: *@This(), cb: LineFn, context: *anyopaque) void {
            if (self.length != 0) {
                self.evidence.line(self.line[0..self.length]);
                cb(context, self.line[0..self.length]);
                self.length = 0;
            }
        }
    };
    var stdout: Stream = .{};
    var stderr: Stream = .{};
    var wait_failed = false;
    while (true) {
        const status = WaitForSingleObject(child.id.?, 200);
        if (status != 0 and status != 258) {
            wait_failed = true;
            break;
        }
        stdout.read(stdout_reader, io, callback, ctx);
        stderr.read(stderr_reader, io, callback, ctx);
        if (status == 0) break;
    }
    // A read failure cannot cause a running updater to be detached or killed.
    const term = try child.wait(io);
    stdout.flush(callback, ctx);
    stderr.flush(callback, ctx);
    var result_buffer: [128]u8 = undefined;
    const result = std.fmt.bufPrint(&result_buffer, "Zift: {f}", .{term}) catch "Zift process result unavailable";
    callback(ctx, result);
    if (stdout.failed or stderr.failed or wait_failed) return error.ZiftOutputUnavailable;
    try stdout.evidence.verify(term);
}
test "zero exit alone, help output, and partial completion are not update success" {
    var evidence: Evidence = .{};
    try std.testing.expectError(error.ZiftCompletionNotConfirmed, evidence.verify(.{ .exited = 0 }));
    evidence.line("Complete!");
    try std.testing.expectError(error.ZiftCompletionNotConfirmed, evidence.verify(.{ .exited = 0 }));
    evidence.line("Files reconstructed: 3");
    evidence.line("Finished files checked: 5");
    try evidence.verify(.{ .exited = 0 });
    try std.testing.expectError(error.ZiftFailed, evidence.verify(.{ .exited = 1 }));
}

test "hidden stub updater drains output and reports failure" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);
    try std.Io.Dir.cwd().copyFile(@import("client_test_fixtures").updater_stub, tmp.dir, "ZenlessZoneZeroBeta.exe", io, .{});
    const tool = try std.fs.path.join(a, &.{ root, "ZenlessZoneZeroBeta.exe" });
    defer a.free(tool);
    const Capture = struct {
        lines: usize = 0,
        fn line(ctx: *anyopaque, _: []const u8) void {
            const self: *@This() = @ptrCast(@alignCast(ctx));
            self.lines += 1;
        }
    };
    for ([_][]const u8{ "good", "empty", "fail" }) |mode| {
        const log = try a.print("{s}/{s}.log", .{ root, mode });
        defer a.free(log);
        var capture: Capture = .{};
        const result = runTool(a, io, &.{ tool, mode, "中文 包.ziff", "-y", "-v" }, root, log, Capture.line, &capture);
        if (std.mem.eql(u8, mode, "good")) {
            try result;
        } else if (std.mem.eql(u8, mode, "empty")) {
            try std.testing.expectError(error.ZiftCompletionNotConfirmed, result);
        } else {
            try std.testing.expectError(error.ZiftFailed, result);
        }
        try std.testing.expect(capture.lines >= 6000);
    }
    var process = try std.process.spawn(io, .{ .argv = &.{ tool, "sleep" }, .stdout = .ignore, .stderr = .ignore, .create_no_window = true });
    defer _ = process.wait(io) catch {};
    try std.testing.expectEqual(processes.State.running, try processes.inspect(a, tool));
    const other = try std.fs.path.join(a, &.{ root, "other", "ZenlessZoneZeroBeta.exe" });
    defer a.free(other);
    try std.testing.expectEqual(processes.State.stopped, try processes.inspect(a, other));
    try std.testing.expectError(error.ClientRunning, processes.requireStopped(a, root));
}

test "ZIFF preview validates envelope and compares installed source version" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "ZenlessZoneZeroBeta_Data");
    try tmp.dir.writeFile(io, .{ .sub_path = "ZenlessZoneZeroBeta_Data/resources.assets", .data = "app_version {\"DispatchVersion\":\"CNBetaWin3.4.4\"}" });
    const source = "CNBetaWin3.4.4";
    const target = "CNBetaWin3.5.0";
    const header_len = 106 + source.len + target.len;
    var bytes: [16 + header_len + 64]u8 = @splat(0);
    @memcpy(bytes[0..4], "ZIFF");
    std.mem.writeInt(u16, bytes[6..8], 1, .little);
    std.mem.writeInt(u64, bytes[8..16], header_len, .little);
    const header = bytes[16..][0..header_len];
    std.mem.writeInt(u16, header[16..18], 1, .little);
    std.mem.writeInt(u16, header[18..20], source.len, .little);
    @memcpy(header[20..][0..source.len], source);
    std.mem.writeInt(u16, header[20 + source.len ..][0..2], target.len, .little);
    @memcpy(header[22 + source.len ..][0..target.len], target);
    const footer = bytes[16 + header_len ..];
    std.mem.writeInt(u64, footer[0..8], 16 + header_len, .little);
    @memcpy(footer[60..64], "ZIFX");
    try tmp.dir.writeFile(io, .{ .sub_path = "test.ziff", .data = &bytes });
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);
    const path = try std.fs.path.join(a, &.{ root, "test.ziff" });
    defer a.free(path);
    const preview = try inspect(a, io, path, root);
    try std.testing.expectEqualStrings(target, preview.to());
    footer[16] ^= 1;
    try tmp.dir.writeFile(io, .{ .sub_path = "test.ziff", .data = &bytes });
    const footer_changed = try inspect(a, io, path, root);
    try std.testing.expect(!std.mem.eql(u8, &preview.header_hash, &footer_changed.header_hash));
    footer[16] ^= 1;
    try tmp.dir.writeFile(io, .{ .sub_path = "test.ziff", .data = &bytes });
    try tmp.dir.writeFile(io, .{ .sub_path = "ZenlessZoneZeroBeta_Data/resources.assets", .data = "app_version {\"DispatchVersion\":\"CNBetaWin2.0.0\"}" });
    try std.testing.expectError(error.SourceVersionMismatch, inspect(a, io, path, root));
    try tmp.dir.createDirPath(io, ".zift-work");
    var journal: [104]u8 = @splat(0);
    @memcpy(journal[0..8], "ZIFTIP00");
    var binding = std.crypto.hash.Blake3.init(.{});
    binding.update(header);
    binding.update(footer);
    binding.final(journal[8..40]);
    std.crypto.hash.Blake3.hash(journal[0..72], journal[72..104], .{});
    try tmp.dir.writeFile(io, .{ .sub_path = ".zift-work/state", .data = &journal });
    try tmp.dir.writeFile(io, .{ .sub_path = "ZenlessZoneZeroBeta_Data/resources.assets", .data = "partially rewritten resources" });
    try std.testing.expect((try inspect(a, io, path, root)).resuming);
    journal[8] ^= 1;
    std.crypto.hash.Blake3.hash(journal[0..72], journal[72..104], .{});
    try tmp.dir.writeFile(io, .{ .sub_path = ".zift-work/state", .data = &journal });
    try std.testing.expectError(error.DifferentInterruptedPackage, inspect(a, io, path, root));
    journal[72] ^= 1;
    try tmp.dir.writeFile(io, .{ .sub_path = ".zift-work/state", .data = &journal });
    try std.testing.expectError(error.InvalidZiftRecoveryState, inspect(a, io, path, root));
    bytes[6] = 0;
    try tmp.dir.writeFile(io, .{ .sub_path = "test.ziff", .data = &bytes });
    try std.testing.expectError(error.UnsupportedZiff, inspect(a, io, path, root));
}

fn inspectOomCase(allocator: std.mem.Allocator, ziff_path: []const u8, game_root: []const u8) !void {
    const preview = try inspect(allocator, std.testing.io, ziff_path, game_root);
    try std.testing.expectEqualStrings("CNBetaWin3.5.0", preview.to());
}

test "ZIFF inspect rejects truncated, malformed, overflowed headers/footers/journals and leaks nothing on OOM" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    try tmp.dir.createDirPath(io, "ZenlessZoneZeroBeta_Data");
    try tmp.dir.writeFile(io, .{ .sub_path = "ZenlessZoneZeroBeta_Data/resources.assets", .data = "app_version {\"DispatchVersion\":\"CNBetaWin3.4.4\"}" });

    const source = "CNBetaWin3.4.4";
    const target = "CNBetaWin3.5.0";
    const header_len = 106 + source.len + target.len;
    var valid: [16 + header_len + 64]u8 = @splat(0);
    @memcpy(valid[0..4], "ZIFF");
    std.mem.writeInt(u16, valid[6..8], 1, .little);
    std.mem.writeInt(u64, valid[8..16], header_len, .little);
    const valid_hdr = valid[16..][0..header_len];
    std.mem.writeInt(u16, valid_hdr[16..18], 1, .little);
    std.mem.writeInt(u16, valid_hdr[18..20], source.len, .little);
    @memcpy(valid_hdr[20..][0..source.len], source);
    std.mem.writeInt(u16, valid_hdr[20 + source.len ..][0..2], target.len, .little);
    @memcpy(valid_hdr[22 + source.len ..][0..target.len], target);
    const valid_ftr = valid[16 + header_len ..];
    std.mem.writeInt(u64, valid_ftr[0..8], 16 + header_len, .little);
    @memcpy(valid_ftr[60..64], "ZIFX");

    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);
    const path = try std.fs.path.join(a, &.{ root, "bad.ziff" });
    defer a.free(path);

    // 1. Truncated envelopes (0, 1, 4, 15, 16, 79 bytes).
    for ([_]usize{ 0, 1, 4, 15, 16, 79 }) |cut| {
        try tmp.dir.writeFile(io, .{ .sub_path = "bad.ziff", .data = valid[0..cut] });
        try std.testing.expectError(error.InvalidZiff, inspect(a, io, path, root));
    }

    // 2. Preamble magic / schema / finalized violations.
    var mutated = valid;
    @memcpy(mutated[0..4], "NOPE");
    try tmp.dir.writeFile(io, .{ .sub_path = "bad.ziff", .data = &mutated });
    try std.testing.expectError(error.UnsupportedZiff, inspect(a, io, path, root));

    mutated = valid;
    std.mem.writeInt(u16, mutated[4..6], 1, .little);
    try tmp.dir.writeFile(io, .{ .sub_path = "bad.ziff", .data = &mutated });
    try std.testing.expectError(error.UnsupportedZiff, inspect(a, io, path, root));

    mutated = valid;
    std.mem.writeInt(u16, mutated[6..8], 2, .little);
    try tmp.dir.writeFile(io, .{ .sub_path = "bad.ziff", .data = &mutated });
    try std.testing.expectError(error.UnsupportedZiff, inspect(a, io, path, root));

    // 3. Header length bounds (0, 105, 363, maxInt(u64), and truncated body shorter than declared length).
    for ([_]u64{ 0, 105, 363, std.math.maxInt(u64) }) |bad_len| {
        mutated = valid;
        std.mem.writeInt(u64, mutated[8..16], bad_len, .little);
        try tmp.dir.writeFile(io, .{ .sub_path = "bad.ziff", .data = &mutated });
        try std.testing.expectError(error.InvalidZiffIdentity, inspect(a, io, path, root));
    }
    try tmp.dir.writeFile(io, .{ .sub_path = "bad.ziff", .data = valid[0 .. valid.len - 1] });
    try std.testing.expectError(error.InvalidZiffIdentity, inspect(a, io, path, root));

    // 4. Unsupported feature flags and unsupported software ID.
    mutated = valid;
    std.mem.writeInt(u64, mutated[16..24], 2, .little);
    try tmp.dir.writeFile(io, .{ .sub_path = "bad.ziff", .data = &mutated });
    try std.testing.expectError(error.NotSupportedZzzPackage, inspect(a, io, path, root));

    mutated = valid;
    std.mem.writeInt(u16, mutated[16 + 16 ..][0..2], 2, .little);
    try tmp.dir.writeFile(io, .{ .sub_path = "bad.ziff", .data = &mutated });
    try std.testing.expectError(error.NotSupportedZzzPackage, inspect(a, io, path, root));

    // 5. Malformed source_len / target_len (0, 129, exceeding header.len, and sum mismatch).
    for ([_]u16{ 0, 129, @intCast(header_len) }) |bad_src_len| {
        mutated = valid;
        std.mem.writeInt(u16, mutated[16 + 18 ..][0..2], bad_src_len, .little);
        try tmp.dir.writeFile(io, .{ .sub_path = "bad.ziff", .data = &mutated });
        try std.testing.expectError(error.InvalidZiffIdentity, inspect(a, io, path, root));
    }
    for ([_]u16{ 0, 129, @intCast(target.len - 1) }) |bad_tgt_len| {
        mutated = valid;
        std.mem.writeInt(u16, mutated[16 + 20 + source.len ..][0..2], bad_tgt_len, .little);
        try tmp.dir.writeFile(io, .{ .sub_path = "bad.ziff", .data = &mutated });
        try std.testing.expectError(error.InvalidZiffIdentity, inspect(a, io, path, root));
    }

    // 6. Malformed version string inside valid header lengths.
    mutated = valid;
    mutated[16 + 20] = 0; // embedded NUL in source version
    try tmp.dir.writeFile(io, .{ .sub_path = "bad.ziff", .data = &mutated });
    if (inspect(a, io, path, root)) |_| return error.TestExpectedError else |_| {}

    // 7. Malformed footer: bad magic, bad version, OOB/overflow directory_offset & stored length.
    mutated = valid;
    @memcpy(mutated[16 + header_len + 60 ..][0..4], "NOPE");
    try tmp.dir.writeFile(io, .{ .sub_path = "bad.ziff", .data = &mutated });
    try std.testing.expectError(error.InvalidZiff, inspect(a, io, path, root));

    mutated = valid;
    std.mem.writeInt(u32, mutated[16 + header_len + 56 ..][0..4], 1, .little);
    try tmp.dir.writeFile(io, .{ .sub_path = "bad.ziff", .data = &mutated });
    try std.testing.expectError(error.UnsupportedZiff, inspect(a, io, path, root));

    for ([_]struct { off: u64, stored: u64 }{
        .{ .off = 16 + header_len - 1, .stored = 1 },
        .{ .off = valid.len, .stored = 0 },
        .{ .off = std.math.maxInt(u64), .stored = 0 },
        .{ .off = 16 + header_len, .stored = 1 },
        .{ .off = 16 + header_len, .stored = std.math.maxInt(u64) },
    }) |tc| {
        mutated = valid;
        std.mem.writeInt(u64, mutated[16 + header_len ..][0..8], tc.off, .little);
        std.mem.writeInt(u64, mutated[16 + header_len + 8 ..][0..8], tc.stored, .little);
        try tmp.dir.writeFile(io, .{ .sub_path = "bad.ziff", .data = &mutated });
        try std.testing.expectError(error.InvalidZiff, inspect(a, io, path, root));
    }

    // 8. Malformed recovery journals (truncated, oversized, bad flags, mismatched units / next > units).
    try tmp.dir.writeFile(io, .{ .sub_path = "bad.ziff", .data = &valid });
    try tmp.dir.createDirPath(io, ".zift-work");
    for ([_][]const u8{ "", "ZIFTIP00", &(@as([103]u8, @splat(0))), &(@as([105]u8, @splat(0))) }) |bad_state| {
        try tmp.dir.writeFile(io, .{ .sub_path = ".zift-work/state", .data = bad_state });
        try std.testing.expectError(error.InvalidZiftRecoveryState, inspect(a, io, path, root));
    }
    {
        var j: [104]u8 = @splat(0);
        @memcpy(j[0..8], "ZIFTIP00");
        var b = std.crypto.hash.Blake3.init(.{});
        b.update(valid_hdr);
        b.update(valid_ftr);
        b.final(j[8..40]);
        // Bad flags = 2
        std.mem.writeInt(u64, j[64..72], 2, .little);
        std.crypto.hash.Blake3.hash(j[0..72], j[72..104], .{});
        try tmp.dir.writeFile(io, .{ .sub_path = ".zift-work/state", .data = &j });
        try std.testing.expectError(error.InvalidZiftRecoveryState, inspect(a, io, path, root));
        // Mismatched units (header has 0 units, journal claims 1)
        std.mem.writeInt(u64, j[64..72], 0, .little);
        std.mem.writeInt(u64, j[40..48], 1, .little);
        std.crypto.hash.Blake3.hash(j[0..72], j[72..104], .{});
        try tmp.dir.writeFile(io, .{ .sub_path = ".zift-work/state", .data = &j });
        try std.testing.expectError(error.InvalidZiftRecoveryState, inspect(a, io, path, root));
        // next > units
        std.mem.writeInt(u64, j[40..48], 0, .little);
        std.mem.writeInt(u64, j[56..64], 1, .little);
        std.crypto.hash.Blake3.hash(j[0..72], j[72..104], .{});
        try tmp.dir.writeFile(io, .{ .sub_path = ".zift-work/state", .data = &j });
        try std.testing.expectError(error.InvalidZiftRecoveryState, inspect(a, io, path, root));
    }
    try tmp.dir.deleteFile(io, ".zift-work/state");

    // 9. OOM injection across inspect() leaks zero memory.
    try std.testing.checkAllAllocationFailures(a, inspectOomCase, .{ path, root });
}

test "prepareLogPath joins drive roots cleanly and creates missing logs directory" {
    const a = std.testing.allocator;
    const io = std.testing.io;

    const root_joined = try formatLogPath(a, "C:\\", 1234, .{ 0xde, 0xad, 0xbe, 0xef });
    defer a.free(root_joined);
    try std.testing.expectEqualStrings("C:\\logs\\zift-1234-deadbeef.log", root_joined);
    try std.testing.expect(std.mem.indexOf(u8, root_joined, "\\/") == null);
    try std.testing.expect(std.mem.indexOf(u8, root_joined, "\\\\") == null);

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const base = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(base);
    const created = try prepareLogPath(a, io, base, 5678, .{ 0x01, 0x02, 0x03, 0x04 });
    defer a.free(created);
    try std.testing.expect(std.mem.endsWith(u8, created, "\\logs\\zift-5678-01020304.log"));
    var logs_dir = try tmp.dir.openDir(io, "logs", .{});
    logs_dir.close(io);
}
