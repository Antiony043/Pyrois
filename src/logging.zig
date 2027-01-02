const std = @import("std");
const builtin = @import("builtin");
const Io = std.Io;
const Allocator = std.mem.Allocator;

pub const Options = struct {
    max_entries: usize = 1024,
    max_segment_bytes: usize = 1024 * 1024,
    max_segments: u32 = 64,
};
pub const Filter = enum {
    all,
    errors,
    warnings,
    info,
    pub fn includes(self: Filter, level: std.log.Level) bool {
        return switch (self) {
            .all => true,
            .errors => level == .err,
            .warnings => level == .err or level == .warn,
            .info => level != .debug,
        };
    }
};
pub const Entry = struct {
    sequence: u64,
    milliseconds: i64,
    level: std.log.Level,
    buffer: [1536]u8,
    len: u16,
    pub fn text(self: *const Entry) []const u8 {
        return self.buffer[0..self.len];
    }
};
pub const Segment = struct {
    buffer: [80:0]u8 = @splat(0),
    len: usize,
    pub fn name(self: *const Segment) [:0]const u8 {
        return self.buffer[0..self.len :0];
    }
};
pub const Diagnostics = struct {
    version: []const u8,
    service_state: []const u8,
    client_running: bool = false,
    unsaved: bool = false,
};
pub const Status = struct { failure: ?anyerror, dropped: u64 };

fn isSchemePrefixChar(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '+' or c == '-' or c == '.';
}

fn startsWithIgnoreCase(haystack: []const u8, needle: []const u8) bool {
    return haystack.len >= needle.len and std.ascii.eqlIgnoreCase(haystack[0..needle.len], needle);
}

/// Redact lines that appear to carry credentials, payloads, or local paths.
/// Single-pass first-byte dispatch replaces 16 separate full-string scans while keeping exact matching semantics.
pub fn sanitized(message: []const u8) []const u8 {
    for (message, 0..) |ch, i| {
        const rest = message[i..];
        const hit = switch (std.ascii.toLower(ch)) {
            'p' => startsWithIgnoreCase(rest, "password") or
                startsWithIgnoreCase(rest, "private key") or
                startsWithIgnoreCase(rest, "privatekey") or
                startsWithIgnoreCase(rest, "payload="),
            't' => startsWithIgnoreCase(rest, "token"),
            's' => startsWithIgnoreCase(rest, "secret"),
            'b' => startsWithIgnoreCase(rest, "bearer ") or
                startsWithIgnoreCase(rest, "body=") or
                startsWithIgnoreCase(rest, "body:"),
            'a' => startsWithIgnoreCase(rest, "authorization"),
            '\\' => rest.len >= 2 and rest[1] == '\\',
            '/' => startsWithIgnoreCase(rest, "/home/"),
            ':' => i >= 1 and rest.len >= 2 and (rest[1] == '\\' or rest[1] == '/') and
                std.ascii.isAlphabetic(message[i - 1]) and (i == 1 or !isSchemePrefixChar(message[i - 2])),
            // UTF-8 lead bytes for "密码" (0xE5), "密钥" (0xE5), "凭据" (0xE5).
            0xe5 => std.mem.startsWith(u8, rest, "密码") or
                std.mem.startsWith(u8, rest, "密钥") or
                std.mem.startsWith(u8, rest, "凭据"),
            else => false,
        };
        if (hit) return "[sensitive details omitted]";
    }
    return message;
}

pub const Journal = struct {
    allocator: Allocator,
    io: Io,
    options: Options,
    entries: []Entry,
    dir: ?Io.Dir = null,
    owns_dir: bool = false,
    session: [40]u8 = undefined,
    session_len: usize = 0,
    mutex: Io.Mutex = .init,
    changed: Io.Event = .unset,
    future: ?Io.Future(void) = null,
    stopping: bool = false,
    next: u64 = 1,
    persisted: u64 = 0,
    failure: ?anyerror = null,
    dropped: u64 = 0,
    file: ?Io.File = null,
    segment: u32 = 0,
    bytes: usize = 0,
    on_update: ?*const fn () void = null,

    pub fn initMemory(allocator: Allocator, io: Io, options: Options) !Journal {
        if (options.max_entries == 0 or options.max_entries > 16384 or options.max_segment_bytes < 64 or options.max_segment_bytes > 16 * 1024 * 1024 or options.max_segments == 0) return error.InvalidLogLimits;
        var self: Journal = .{ .allocator = allocator, .io = io, .options = options, .entries = try allocator.alloc(Entry, options.max_entries) };
        var random: [8]u8 = undefined;
        io.random(&random);
        // Max 37 bytes: signed i64 ms (<=20) + '-' + u64 hex (<=16).
        comptime std.debug.assert(@sizeOf(@TypeOf(self.session)) >= 37);
        const name = std.fmt.bufPrint(&self.session, "{d}-{x}", .{ Io.Clock.real.now(io).toMilliseconds(), std.mem.readInt(u64, &random, .little) }) catch unreachable;
        self.session_len = name.len;
        return self;
    }
    pub fn initIn(allocator: Allocator, io: Io, dir: Io.Dir, options: Options) !Journal {
        var self = try initMemory(allocator, io, options);
        self.dir = dir;
        return self;
    }
    pub fn init(allocator: Allocator, io: Io, path: []const u8, options: Options) !Journal {
        var self = try initMemory(allocator, io, options);
        errdefer allocator.free(self.entries);
        self.dir = try Io.Dir.cwd().createDirPathOpen(io, path, .{ .open_options = .{ .iterate = true } });
        self.owns_dir = true;
        return self;
    }
    pub fn start(self: *Journal) !void {
        if (self.future != null or self.stopping) return error.LogWorkerAlreadyStarted;
        if (self.dir == null) return;
        self.future = try self.io.concurrent(worker, .{self});
    }
    pub fn stop(self: *Journal) void {
        self.mutex.lockUncancelable(self.io);
        self.stopping = true;
        self.changed.set(self.io);
        self.mutex.unlock(self.io);
        if (self.future) |*future| future.await(self.io);
        self.future = null;
    }
    pub fn deinit(self: *Journal) void {
        self.stop();
        if (self.file) |file| file.close(self.io);
        if (self.owns_dir) self.dir.?.close(self.io);
        self.allocator.free(self.entries);
    }
    pub fn record(self: *Journal, level: std.log.Level, message: []const u8) void {
        self.recordProcessed(level, sanitized(message));
    }
    fn recordProcessed(self: *Journal, level: std.log.Level, safe: []const u8) void {
        const protection = self.io.swapCancelProtection(.blocked);
        defer _ = self.io.swapCancelProtection(protection);
        // Prepare timestamp, UTF-8-safe truncation, and control-char scrubbing outside the lock.
        const milliseconds = Io.Clock.real.now(self.io).toMilliseconds();
        var prepared: [1536]u8 = undefined;
        const suffix = " [truncated]";
        var length = if (safe.len <= prepared.len) safe.len else prepared.len - suffix.len;
        while (length < safe.len and length > 0 and safe[length] & 0xc0 == 0x80) length -= 1;
        @memcpy(prepared[0..length], safe[0..length]);
        for (prepared[0..length]) |*char| if (char.* == '\n' or char.* == '\r' or char.* == 0) {
            char.* = ' ';
        };
        if (length < safe.len) {
            @memcpy(prepared[length..][0..suffix.len], suffix);
            length += suffix.len;
        }
        self.mutex.lockUncancelable(self.io);
        const index = (self.next - 1) % self.entries.len;
        var entry = &self.entries[index];
        @memcpy(entry.buffer[0..length], prepared[0..length]);
        entry.len = @intCast(length);
        entry.sequence = self.next;
        entry.milliseconds = milliseconds;
        entry.level = level;
        self.next += 1;
        self.changed.set(self.io);
        self.mutex.unlock(self.io);
        if (self.on_update) |notify| notify();
    }
    pub fn latestSequence(self: *Journal) u64 {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return self.next - 1;
    }
    pub fn status(self: *Journal) Status {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        return .{ .failure = self.failure, .dropped = self.dropped };
    }
    pub fn snapshot(self: *Journal, allocator: Allocator, filter: Filter, after: u64) ![]Entry {
        self.mutex.lockUncancelable(self.io);
        defer self.mutex.unlock(self.io);
        var sequence = @max(self.next -| self.entries.len, after +| 1);
        sequence = @max(sequence, 1);
        if (sequence >= self.next) return try allocator.alloc(Entry, 0);
        const total: usize = @intCast(self.next - sequence);
        if (filter == .all) {
            const out = try allocator.alloc(Entry, total);
            const start_idx: usize = @intCast((sequence - 1) % self.entries.len);
            const first_len = @min(total, self.entries.len - start_idx);
            @memcpy(out[0..first_len], self.entries[start_idx..][0..first_len]);
            if (first_len < total) {
                @memcpy(out[first_len..], self.entries[0 .. total - first_len]);
            }
            return out;
        }
        var count: usize = 0;
        var scan = sequence;
        while (scan < self.next) : (scan += 1) {
            if (filter.includes(self.entries[(scan - 1) % self.entries.len].level)) count += 1;
        }
        const out = try allocator.alloc(Entry, count);
        var idx: usize = 0;
        while (sequence < self.next) : (sequence += 1) {
            const entry = self.entries[(sequence - 1) % self.entries.len];
            if (filter.includes(entry.level)) {
                out[idx] = entry;
                idx += 1;
            }
        }
        return out;
    }
    fn worker(self: *Journal) void {
        while (true) {
            self.mutex.lockUncancelable(self.io);
            const oldest = @max(self.next -| self.entries.len, 1);
            if (self.persisted + 1 < oldest) {
                self.dropped += oldest - self.persisted - 1;
                self.persisted = oldest - 1;
            }
            const failed = self.failure != null;
            const has_pending = self.persisted + 1 < self.next;
            var entry: ?Entry = null;
            if (has_pending) {
                if (failed) {
                    // Persistence already stopped; advance cursor without copying 1.5 KiB entries.
                    self.persisted = self.next - 1;
                } else {
                    entry = self.entries[self.persisted % self.entries.len];
                    self.persisted += 1;
                }
            }
            const done = entry == null and self.stopping;
            if (entry == null) self.changed.reset();
            self.mutex.unlock(self.io);
            if (done) return;
            if (entry) |line| {
                self.writeEntry(&line) catch |err| {
                    self.mutex.lockUncancelable(self.io);
                    self.failure = err;
                    self.mutex.unlock(self.io);
                    std.log.defaultLog(.err, .default, "Could not persist logs ({t}). The session log remains available.", .{err});
                    if (self.on_update) |notify| notify();
                };
            } else self.changed.waitUncancelable(self.io);
        }
    }
    fn writeEntry(self: *Journal, entry: *const Entry) !void {
        var buffer: [1700]u8 = undefined;
        var time_buffer: [40]u8 = undefined;
        const line = try std.fmt.bufPrint(&buffer, "[{s}] {s}: {s}\n", .{ formatTimeLocal(&time_buffer, entry.milliseconds), levelText(entry.level), entry.text() });
        if (line.len > self.options.max_segment_bytes) return error.LogEntryExceedsSegmentLimit;
        if (self.file == null or self.bytes + line.len > self.options.max_segment_bytes) {
            if (self.segment >= self.options.max_segments) return error.SessionLogLimitReached;
            if (self.file) |file| file.close(self.io);
            self.file = null;
            var name: [80]u8 = undefined;
            const filename = try std.fmt.bufPrint(&name, "session-{s}-{d:0>4}.log", .{ self.session[0..self.session_len], self.segment });
            self.file = try self.dir.?.createFile(self.io, filename, .{ .exclusive = true });
            self.segment += 1;
            self.bytes = 0;
        }
        try self.file.?.writePositionalAll(self.io, line, self.bytes);
        self.bytes += line.len;
    }
    pub fn listSegments(self: *Journal, allocator: Allocator) ![]Segment {
        const dir = self.dir orelse return error.LogDirectoryUnavailable;
        var result: std.ArrayList(Segment) = .empty;
        errdefer result.deinit(allocator);
        var iterator = dir.iterate();
        while (try iterator.next(self.io)) |entry| {
            if (entry.kind != .file or !validSegment(entry.name)) continue;
            if (result.items.len == 4096) return error.TooManyLogSegments;
            var segment: Segment = .{ .len = entry.name.len };
            @memcpy(segment.buffer[0..entry.name.len], entry.name);
            try result.append(allocator, segment);
        }
        std.mem.sort(Segment, result.items, {}, struct {
            fn less(_: void, lhs: Segment, rhs: Segment) bool {
                return std.mem.order(u8, lhs.name(), rhs.name()) == .gt;
            }
        }.less);
        return result.toOwnedSlice(allocator);
    }
    pub fn readSegment(self: *Journal, allocator: Allocator, name: []const u8) ![]u8 {
        if (!validSegment(name)) return error.InvalidSegmentName;
        return (self.dir orelse return error.LogDirectoryUnavailable).readFileAlloc(self.io, name, allocator, .limited(16 * 1024 * 1024));
    }
    pub fn diagnostics(self: *Journal, allocator: Allocator, state: Diagnostics) ![]u8 {
        const entries = try self.snapshot(allocator, .all, 0);
        defer allocator.free(entries);
        var output: Io.Writer.Allocating = .init(allocator);
        errdefer output.deinit();
        const health = self.status();
        try output.writer.print("Pyrois diagnostics\nVersion: {s}\nService: {s}\nClient running: {}\nUnsaved changes: {}\nLog persistence: {s}\nDropped before persistence: {d}\nNote: current session log, sensitive lines omitted\n\n", .{ sanitized(state.version), sanitized(state.service_state), state.client_running, state.unsaved, if (health.failure) |err| @errorName(err) else "ok", health.dropped });
        for (entries) |entry| {
            var time_buffer: [40]u8 = undefined;
            try output.writer.print("[{s}] {s}: {s}\n", .{ formatTimeLocal(&time_buffer, entry.milliseconds), levelText(entry.level), entry.text() });
        }
        return output.toOwnedSlice();
    }
    pub fn exportDiagnostics(self: *Journal, dir: Io.Dir, path: []const u8, state: Diagnostics) !void {
        const contents = try self.diagnostics(self.allocator, state);
        defer self.allocator.free(contents);
        var abs_dir: ?Io.Dir = null;
        defer if (abs_dir) |*d| d.close(self.io);
        var target_dir = dir;
        var target_name = path;
        if (std.fs.path.isAbsolute(path)) {
            const parent = std.fs.path.dirname(path) orelse return error.InvalidPath;
            const base = std.fs.path.basename(path);
            if (base.len == 0) return error.InvalidPath;
            abs_dir = try Io.Dir.openDirAbsolute(self.io, parent, .{});
            target_dir = abs_dir.?;
            target_name = base;
        }
        var output = try target_dir.createFileAtomic(self.io, target_name, .{ .replace = true });
        defer output.deinit(self.io);
        try output.file.writeStreamingAll(self.io, contents);
        try commitReplaceSynced(self.io, &output);
    }
};

const transient_commit_delays_ms = [_]u32{ 10, 20, 40, 80 };

fn commitReplaceSynced(io: Io, atomic: *Io.File.Atomic) !void {
    try atomic.file.sync(io);
    var attempt: usize = 0;
    while (true) {
        atomic.replace(io) catch |err| {
            const transient = err == error.AccessDenied or err == error.Unexpected or err == error.FileBusy;
            if (!transient or attempt >= transient_commit_delays_ms.len) return err;
            io.sleep(Io.Duration.fromMilliseconds(transient_commit_delays_ms[attempt]), .awake) catch {};
            attempt += 1;
            continue;
        };
        return;
    }
}

fn validSegment(name: []const u8) bool {
    if (name.len >= 80 or !std.mem.startsWith(u8, name, "session-") or !std.mem.endsWith(u8, name, ".log")) return false;
    for (name[8 .. name.len - 4]) |char| if (!std.ascii.isHex(char) and char != '-') return false;
    return name.len > 12;
}

pub fn levelText(level: std.log.Level) []const u8 {
    return switch (level) {
        inline else => |known| known.asText(),
    };
}

const WinSystemTime = extern struct {
    year: u16 = 0,
    month: u16 = 0,
    day_of_week: u16 = 0,
    day: u16 = 0,
    hour: u16 = 0,
    minute: u16 = 0,
    second: u16 = 0,
    milliseconds: u16 = 0,
};

const WinTimeZoneInfo = extern struct {
    bias: i32 = 0,
    standard_name: [32]u16 = @splat(0),
    standard_date: WinSystemTime = .{},
    standard_bias: i32 = 0,
    daylight_name: [32]u16 = @splat(0),
    daylight_date: WinSystemTime = .{},
    daylight_bias: i32 = 0,
};

const win_tz_fn = if (builtin.os.tag == .windows) struct {
    extern "kernel32" fn GetTimeZoneInformation(lpTimeZoneInformation: *WinTimeZoneInfo) callconv(.winapi) u32;
}.GetTimeZoneInformation else null;

/// Returns the host's current UTC offset in minutes (e.g. `+480` for UTC+8) without heap allocation.
pub fn localTimezoneOffsetMinutes() i32 {
    if (builtin.os.tag == .windows) {
        var info: WinTimeZoneInfo = .{};
        const kind = win_tz_fn(&info);
        if (kind == 0xFFFF_FFFF) return 0;
        const total_bias = info.bias + switch (kind) {
            2 => info.daylight_bias,
            1 => info.standard_bias,
            else => 0,
        };
        return -total_bias;
    }
    return 0;
}

pub fn formatTime(buffer: *[40]u8, milliseconds: i64) []const u8 {
    return formatTimeWithOffset(buffer, milliseconds, 0);
}

pub fn formatTimeLocal(buffer: *[40]u8, milliseconds: i64) []const u8 {
    return formatTimeWithOffset(buffer, milliseconds, localTimezoneOffsetMinutes());
}

pub fn formatTimeWithOffset(buffer: *[40]u8, milliseconds: i64, offset_minutes: i32) []const u8 {
    // Max 30 bytes for YYYY-MM-DD HH:MM:SS.mmm +HH:MM or negative epoch-ms.
    if (milliseconds < 0) return std.fmt.bufPrint(buffer, "epoch-ms={d}", .{milliseconds}) catch unreachable;
    const adjusted: i128 = @as(i128, milliseconds) + @as(i128, offset_minutes) * 60_000;
    if (adjusted < 0 or adjusted > 253_402_300_799_999) {
        const epoch: std.time.epoch.EpochSeconds = .{ .secs = @intCast(@divFloor(milliseconds, 1000)) };
        const year_day = epoch.getEpochDay().calculateYearDay();
        const date = year_day.calculateMonthDay();
        const time = epoch.getDaySeconds();
        return std.fmt.bufPrint(buffer, "{d:0>4}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}:{d:0>2}.{d:0>3} UTC", .{ year_day.year, @backingInt(date.month), @as(u8, date.day_index) + 1, time.getHoursIntoDay(), time.getMinutesIntoHour(), time.getSecondsIntoMinute(), @as(u16, @intCast(@mod(milliseconds, 1000))) }) catch unreachable;
    }
    const adj_i64: i64 = @intCast(adjusted);
    const epoch: std.time.epoch.EpochSeconds = .{ .secs = @intCast(@divFloor(adj_i64, 1000)) };
    const year_day = epoch.getEpochDay().calculateYearDay();
    const date = year_day.calculateMonthDay();
    const time = epoch.getDaySeconds();
    const ms_part: u16 = @intCast(@mod(adj_i64, 1000));
    if (offset_minutes == 0) {
        return std.fmt.bufPrint(buffer, "{d:0>4}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}:{d:0>2}.{d:0>3} UTC", .{ year_day.year, @backingInt(date.month), @as(u8, date.day_index) + 1, time.getHoursIntoDay(), time.getMinutesIntoHour(), time.getSecondsIntoMinute(), ms_part }) catch unreachable;
    }
    const sign: u8 = if (offset_minutes >= 0) '+' else '-';
    const abs_mins: u32 = @abs(offset_minutes);
    return std.fmt.bufPrint(buffer, "{d:0>4}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}:{d:0>2}.{d:0>3} {c}{d:0>2}:{d:0>2}", .{
        year_day.year,
        @backingInt(date.month),
        @as(u8, date.day_index) + 1,
        time.getHoursIntoDay(),
        time.getMinutesIntoHour(),
        time.getSecondsIntoMinute(),
        ms_part,
        sign,
        abs_mins / 60,
        abs_mins % 60,
    }) catch unreachable;
}

pub fn formatClockLocal(buffer: *[16]u8, milliseconds: i64) []const u8 {
    return formatClockWithOffset(buffer, milliseconds, localTimezoneOffsetMinutes());
}

pub fn formatClockWithOffset(buffer: *[16]u8, milliseconds: i64, offset_minutes: i32) []const u8 {
    const base_ms: i128 = @max(@as(i128, 0), @as(i128, milliseconds));
    const adjusted_secs: i128 = @divFloor(base_ms + @as(i128, offset_minutes) * 60_000, 1000);
    const day_secs: u17 = @intCast(@mod(adjusted_secs, 86_400));
    const time: std.time.epoch.DaySeconds = .{ .secs = day_secs };
    return std.fmt.bufPrint(buffer, "{d:0>2}:{d:0>2}:{d:0>2}", .{
        time.getHoursIntoDay(),
        time.getMinutesIntoHour(),
        time.getSecondsIntoMinute(),
    }) catch unreachable;
}

pub fn formatDateTimeLocal(buffer: *[32]u8, milliseconds: i64) [:0]const u8 {
    return formatDateTimeWithOffset(buffer, milliseconds, localTimezoneOffsetMinutes());
}

pub fn formatDateTimeWithOffset(buffer: *[32]u8, milliseconds: i64, offset_minutes: i32) [:0]const u8 {
    if (milliseconds < 0) {
        return std.fmt.bufPrintSentinel(buffer, "epoch-ms={d}", .{milliseconds}, 0) catch unreachable;
    }
    const adjusted: i128 = @as(i128, milliseconds) + @as(i128, offset_minutes) * 60_000;
    const clamped: i64 = if (adjusted < 0 or adjusted > 253_402_300_799_999) milliseconds else @intCast(adjusted);
    const epoch: std.time.epoch.EpochSeconds = .{ .secs = @intCast(@divFloor(clamped, 1000)) };
    const year_day = epoch.getEpochDay().calculateYearDay();
    const date = year_day.calculateMonthDay();
    const time = epoch.getDaySeconds();
    return std.fmt.bufPrintSentinel(buffer, "{d:0>4}-{d:0>2}-{d:0>2} {d:0>2}:{d:0>2}:{d:0>2}", .{
        year_day.year,
        @backingInt(date.month),
        @as(u8, date.day_index) + 1,
        time.getHoursIntoDay(),
        time.getMinutesIntoHour(),
        time.getSecondsIntoMinute(),
    }, 0) catch unreachable;
}

// Install before producers start; detach only after all producers have joined.
var active: ?*Journal = null;
pub fn attach(journal: *Journal) void {
    active = journal;
}
pub fn detach() void {
    active = null;
}
var append_sink: ?struct { io: Io, file: Io.File, position: u64, mutex: Io.Mutex = .init } = null;
pub fn openAppendFile(io: Io, path: []const u8) !void {
    const file = try Io.Dir.cwd().createFile(io, path, .{ .truncate = false });
    errdefer file.close(io);
    const pos = try file.length(io);
    if (append_sink) |old| old.file.close(old.io);
    append_sink = .{ .io = io, .file = file, .position = pos };
}
pub fn closeAppendFile() void {
    if (append_sink) |sink| sink.file.close(sink.io);
    append_sink = null;
}
pub fn logFn(comptime level: std.log.Level, comptime scope: @EnumLiteral(), comptime format: []const u8, args: anytype) void {
    var buffer: [1536]u8 = undefined;
    const prefix = comptime if (scope == .default) "" else "(" ++ @tagName(scope) ++ ") ";
    var writer: Io.Writer = .fixed(&buffer);
    writer.print(prefix ++ format, args) catch {
        const suffix = " [truncated]";
        const limit = @min(writer.end, buffer.len - suffix.len);
        var end = limit;
        while (end > 0 and (buffer[end - 1] & 0xc0) == 0x80) end -= 1;
        if (end > 0) {
            const start = end - 1;
            const expected = std.unicode.utf8ByteSequenceLength(buffer[start]) catch 0;
            end = if (expected != 0 and limit - start >= expected) limit else start;
        }
        @memcpy(buffer[end..][0..suffix.len], suffix);
        writer.end = end + suffix.len;
    };
    const only_errors = comptime blk: {
        const types = @typeInfo(@TypeOf(args)).@"struct".field_types;
        if (types.len == 0) break :blk false;
        for (types) |Type| if (@typeInfo(Type) != .error_set) break :blk false;
        break :blk true;
    };
    const message = if (only_errors) writer.buffered() else sanitized(writer.buffered());
    std.log.defaultLog(level, .default, "{s}", .{message});
    if (active) |journal| journal.recordProcessed(level, message);
    if (append_sink) |*sink| {
        const protection = sink.io.swapCancelProtection(.blocked);
        defer _ = sink.io.swapCancelProtection(protection);
        sink.mutex.lockUncancelable(sink.io);
        defer sink.mutex.unlock(sink.io);
        var line_buffer: [1700]u8 = undefined;
        comptime std.debug.assert(line_buffer.len >= buffer.len + 16);
        var line_writer: Io.Writer = .fixed(&line_buffer);
        line_writer.print("{s}: {s}\n", .{ level.asText(), message }) catch {
            if (line_writer.end < line_buffer.len) {
                line_buffer[line_writer.end] = '\n';
                line_writer.end += 1;
            } else {
                line_buffer[line_buffer.len - 1] = '\n';
            }
        };
        const line = line_writer.buffered();
        sink.file.writePositionalAll(sink.io, line, sink.position) catch |err| {
            std.log.defaultLog(.err, .default, "Could not write the service log ({t}). Console output continues.", .{err});
            return;
        };
        sink.position += line.len;
    }
}
