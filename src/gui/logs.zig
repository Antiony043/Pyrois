const std = @import("std");
const logging = @import("logging");
const gui = @import("native.zig");
const i18n = @import("i18n.zig");
const tr = i18n.tr;
const Self = @This();

allocator: std.mem.Allocator,
io: std.Io,
journal: *logging.Journal,
on_update: ?*const fn () void = null,
mode: enum { live, history } = .live,
info: bool = true,
warnings: bool = true,
errors: bool = true,
debug_logs: bool = false,
follow: bool = true,
jump: bool = true,
seen: u64 = 0,
entries: std.ArrayList(logging.Entry) = .empty,
filtered: std.ArrayList(usize) = .empty,
widest_filtered: ?usize = null,
widest_cols: usize = 0,
live_has_error: bool = false,
segments: []logging.Segment = &.{},
loaded_name: [80:0]u8 = @splat(0),
history: []u8 = &.{},
pages: []usize = &.{},
page: usize = 0,
previous_y: f32 = 0,
feedback: [512:0]u8 = @splat(0),
feedback_seq: u32 = 0,
task: ?std.Io.Future(void) = null,
done: std.atomic.Value(bool) = .init(false),
request: enum { list, load, export_report } = .list,
request_path: ?[]u8 = null,
request_name: [80:0]u8 = @splat(0),
request_version: [64]u8 = @splat(0),
request_service_state: [64]u8 = @splat(0),
request_state: logging.Diagnostics = .{ .version = "", .service_state = "" },
result_error: ?anyerror = null,
result_segments: []logging.Segment = &.{},
result_history: []u8 = &.{},
result_pages: []usize = &.{},

pub fn deinit(self: *Self) void {
    if (self.task) |*task| task.await(self.io);
    self.entries.deinit(self.allocator);
    self.filtered.deinit(self.allocator);
    self.allocator.free(self.segments);
    self.allocator.free(self.history);
    self.allocator.free(self.pages);
    self.allocator.free(self.result_segments);
    self.allocator.free(self.result_history);
    self.allocator.free(self.result_pages);
    if (self.request_path) |path| self.allocator.free(path);
}

fn fail(self: *Self, err: anyerror) void {
    _ = i18n.bufPrintTruncateZ(&self.feedback, "{s}: {t}", .{ tr("日志操作失败", "Log operation failed"), err });
    self.feedback_seq +%= 1;
}

fn begin(self: *Self) void {
    self.done.store(false, .release);
    self.result_error = null;
    self.feedback[0] = 0;
    self.task = self.io.concurrent(work, .{self}) catch |err| {
        self.fail(err);
        if (self.request_path) |path| self.allocator.free(path);
        self.request_path = null;
        return;
    };
}

fn work(self: *Self) void {
    defer {
        self.done.store(true, .release);
        if (self.on_update) |notify| notify();
    }
    switch (self.request) {
        .list => self.result_segments = self.journal.listSegments(self.allocator) catch |err| {
            self.result_error = err;
            return;
        },
        .load => {
            self.result_history = self.journal.readSegment(self.allocator, std.mem.sliceTo(&self.request_name, 0)) catch |err| {
                self.result_error = err;
                return;
            };
            self.result_pages = pageStarts(self.allocator, self.result_history) catch |err| {
                self.allocator.free(self.result_history);
                self.result_history = &.{};
                self.result_error = err;
                return;
            };
        },
        .export_report => self.journal.exportDiagnostics(std.Io.Dir.cwd(), self.request_path.?, self.request_state) catch |err| {
            self.result_error = err;
            return;
        },
    }
}

pub fn poll(self: *Self) void {
    if (self.task == null or !self.done.load(.acquire)) return;
    self.task.?.await(self.io);
    self.task = null;
    if (self.request_path) |path| self.allocator.free(path);
    self.request_path = null;
    if (self.result_error) |err| {
        self.fail(err);
        return;
    }
    switch (self.request) {
        .list => {
            self.allocator.free(self.segments);
            self.segments = self.result_segments;
            self.result_segments = &.{};
            self.loaded_name[0] = 0;
        },
        .load => {
            self.allocator.free(self.history);
            self.history = self.result_history;
            self.result_history = &.{};
            self.allocator.free(self.pages);
            self.pages = self.result_pages;
            self.result_pages = &.{};
            self.page = 0;
            self.loaded_name = self.request_name;
            self.jump = true;
        },
        .export_report => {
            const message = tr("诊断已导出（仅含当前会话，敏感行已省略）", "Diagnostics exported (current session only; sensitive lines omitted)");
            @memcpy(self.feedback[0..message.len], message);
            self.feedback[message.len] = 0;
            self.feedback_seq +%= 1;
        },
    }
}

pub fn draw(self: *Self, state: logging.Diagnostics) void {
    const panel = gui.pyrois_gui_begin_console_panel();
    defer gui.pyrois_gui_end_console_panel();
    if (!panel) return;
    if (self.mode == .history) {
        self.drawHistory();
        return;
    }
    gui.pyrois_gui_begin_console_toolbar();
    const previous_filters = .{ self.info, self.warnings, self.errors, self.debug_logs };
    gui.pyrois_gui_checkbox(tr("信息", "Info"), &self.info);
    gui.pyrois_gui_same_line();
    gui.pyrois_gui_checkbox(tr("警告", "Warn"), &self.warnings);
    gui.pyrois_gui_same_line();
    gui.pyrois_gui_checkbox(tr("错误", "Errors"), &self.errors);
    gui.pyrois_gui_same_line();
    gui.pyrois_gui_checkbox(tr("调试", "Debug"), &self.debug_logs);
    gui.pyrois_gui_control_inline(12);
    if (gui.pyrois_gui_action_button(tr("清空视图", "Clear view"), .ghost, 0, 26)) {
        self.clearLiveView();
    }
    gui.pyrois_gui_item_hint(tr("隐藏此刻以前的记录。仍可在历史日志中查看已保存的会话。", "Hide entries shown so far. Saved sessions remain available in log history."));
    gui.pyrois_gui_same_line();
    if (gui.pyrois_gui_action_button(tr("复制日志", "Copy logs"), .ghost, 0, 26)) {
        self.copyLiveLogs();
    }
    gui.pyrois_gui_same_line();
    self.drawExport(state, false);
    gui.pyrois_gui_end_console_toolbar();
    const filters_changed = !std.meta.eql(previous_filters, .{ self.info, self.warnings, self.errors, self.debug_logs });
    if (filters_changed) self.rebuildFilteredAssumeCapacity();
    // Keep the visible entries stable while reading, even if the journal wraps.
    const new_entries = self.syncLiveEntries() catch |err| {
        self.fail(err);
        gui.pyrois_gui_text(&self.feedback);
        return;
    };
    if (!self.errors and self.live_has_error) {
        gui.pyrois_gui_muted(tr("错误日志已隐藏，请勾选“错误”查看。", "Error entries are hidden. Enable Error to view them."));
    }
    const health = self.journal.status();
    if (health.failure) |err| {
        var buffer: [256]u8 = undefined;
        gui.pyrois_gui_muted(i18n.bufPrintTruncateZ(&buffer, "{s}: {t}", .{ tr("日志写入已停止，仍可查看当前会话", "Disk logging stopped. Current logs remain available"), err }));
    }
    if (health.dropped != 0) {
        var buffer: [160]u8 = undefined;
        gui.pyrois_gui_muted(i18n.bufPrintTruncateZ(&buffer, "{s}: {d}", .{ tr("写入前被淘汰的记录", "Entries lost before persistence"), health.dropped }));
    }
    if (self.feedback[0] != 0) gui.pyrois_gui_text(&self.feedback);
    gui.pyrois_gui_separator();
    {
        const visible = gui.pyrois_gui_begin_console("live-log", true);
        defer gui.pyrois_gui_end_console();
        if (visible) {
            const bottom = gui.pyrois_gui_at_bottom();
            self.observeScroll(gui.pyrois_gui_console_scroll_y(), bottom);
            if (self.filtered.items.len == 0) {
                gui.pyrois_gui_muted(if (self.entries.items.len == 0) tr("暂无日志。", "No logs yet.") else tr("当前筛选下无日志。", "No logs match current filters."));
            } else {
                gui.pyrois_gui_begin_console_lines();
                defer gui.pyrois_gui_end_console_lines();
                if (self.widest_filtered) |widest_idx| {
                    var width_buf: [1700]u8 = undefined;
                    const widest = formatLiveLine(&width_buf, &self.entries.items[widest_idx]);
                    gui.pyrois_gui_console_reserve_width(widest.ptr, widest.len);
                }
                gui.pyrois_gui_console_clipped_lines(self.filtered.items.len, renderLiveLine, self);
            }
            if (self.follow and (self.jump or new_entries or filters_changed or !bottom)) gui.pyrois_gui_scroll_bottom();
            self.jump = false;
        }
    }
    gui.pyrois_gui_control_gap(2);
    gui.pyrois_gui_begin_disabled(self.task != null);
    if (gui.pyrois_gui_action_button(tr("历史日志", "Log history"), .ghost, 0, 28)) {
        self.mode = .history;
        self.loaded_name[0] = 0;
        self.request = .list;
        self.begin();
    }
    gui.pyrois_gui_end_disabled();
    gui.pyrois_gui_item_hint(tr("查看已保存的会话和分段。", "View saved sessions and log segments."));
    gui.pyrois_gui_same_line();
    gui.pyrois_gui_begin_disabled(self.follow);
    if (gui.pyrois_gui_action_button(tr("回到底部", "Scroll to bottom"), .ghost, 0, 28)) {
        self.follow = true;
        self.jump = true;
    }
    gui.pyrois_gui_end_disabled();
}

fn clearLiveView(self: *Self) void {
    self.seen = self.journal.latestSequence();
    self.entries.clearRetainingCapacity();
    self.filtered.clearRetainingCapacity();
    self.widest_filtered = null;
    self.widest_cols = 0;
    self.live_has_error = false;
    self.follow = true;
    self.jump = true;
}

fn estimatedColumns(text: []const u8) usize {
    var cols: usize = 0;
    for (text) |byte| {
        if (byte < 0x80) {
            cols += 1;
        } else if (byte >= 0xc0) {
            cols += 2;
        }
    }
    return cols;
}

fn rebuildFilteredAssumeCapacity(self: *Self) void {
    self.filtered.clearRetainingCapacity();
    self.widest_filtered = null;
    self.widest_cols = 0;
    self.live_has_error = false;
    for (self.entries.items, 0..) |*entry, idx| {
        if (entry.level == .err) self.live_has_error = true;
        if (!self.includes(entry.level)) continue;
        self.filtered.appendAssumeCapacity(idx);
        const cols = estimatedColumns(entry.text());
        if (self.widest_filtered == null or cols > self.widest_cols) {
            self.widest_cols = cols;
            self.widest_filtered = idx;
        }
    }
}

fn syncLiveEntries(self: *Self) !bool {
    const sequence = self.journal.latestSequence();
    if (!self.follow or sequence == self.seen) return false;
    const delta = try self.journal.snapshot(self.allocator, .all, self.seen);
    defer self.allocator.free(delta);
    return self.applyLiveDelta(delta, sequence);
}

fn applyLiveDelta(self: *Self, delta: []const logging.Entry, fallback_sequence: u64) !bool {
    if (delta.len == 0) {
        self.seen = fallback_sequence;
        return false;
    }
    const cap = self.journal.entries.len;
    const wrapped = self.entries.items.len != 0 and
        delta[0].sequence > self.entries.items[self.entries.items.len - 1].sequence + 1;
    if (wrapped or delta.len >= cap) {
        const keep_delta = delta[delta.len - @min(delta.len, cap) ..];
        try self.entries.ensureTotalCapacity(self.allocator, keep_delta.len);
        try self.filtered.ensureTotalCapacity(self.allocator, keep_delta.len);
        self.entries.clearRetainingCapacity();
        self.entries.appendSliceAssumeCapacity(keep_delta);
        self.rebuildFilteredAssumeCapacity();
    } else if (self.entries.items.len + delta.len > cap) {
        try self.entries.ensureTotalCapacity(self.allocator, cap);
        try self.filtered.ensureTotalCapacity(self.allocator, cap);
        const overflow = self.entries.items.len + delta.len - cap;
        const keep = self.entries.items.len - overflow;
        std.mem.copyForwards(logging.Entry, self.entries.items[0..keep], self.entries.items[overflow..]);
        self.entries.items.len = keep;
        self.entries.appendSliceAssumeCapacity(delta);
        self.rebuildFilteredAssumeCapacity();
    } else {
        const next_len = self.entries.items.len + delta.len;
        try self.entries.ensureTotalCapacity(self.allocator, next_len);
        try self.filtered.ensureTotalCapacity(self.allocator, next_len);
        const base = self.entries.items.len;
        self.entries.appendSliceAssumeCapacity(delta);
        for (self.entries.items[base..], base..) |*entry, idx| {
            if (entry.level == .err) self.live_has_error = true;
            if (!self.includes(entry.level)) continue;
            self.filtered.appendAssumeCapacity(idx);
            const cols = estimatedColumns(entry.text());
            if (self.widest_filtered == null or cols > self.widest_cols) {
                self.widest_cols = cols;
                self.widest_filtered = idx;
            }
        }
    }
    self.seen = delta[delta.len - 1].sequence;
    return true;
}

fn renderLiveLine(ctx: *anyopaque, row: usize) callconv(.c) void {
    const self: *const Self = @ptrCast(@alignCast(ctx));
    const entry = &self.entries.items[self.filtered.items[row]];
    var buffer: [1700]u8 = undefined;
    const line = formatLiveLine(&buffer, entry);
    gui.pyrois_gui_console_line(line.ptr, line.len, logTone(entry.level));
}

fn observeScroll(self: *Self, y: f32, at_bottom: bool) void {
    if (self.jump or at_bottom) {
        self.follow = true;
    } else if (y < self.previous_y) {
        self.follow = false;
    }
    self.previous_y = y;
}

fn formatLiveLine(buffer: *[1700]u8, entry: *const logging.Entry) []const u8 {
    const stamp: std.time.epoch.EpochSeconds = .{ .secs = @intCast(@divFloor(@max(0, entry.milliseconds), 1000)) };
    const time = stamp.getDaySeconds();
    const kind = switch (entry.level) {
        .info => "INFO ",
        .warn => "WARN ",
        .err => "ERR  ",
        .debug => "DEBUG",
    };
    return i18n.bufPrintTruncate(buffer, "{d:0>2}:{d:0>2}:{d:0>2} {s} {s}", .{ time.getHoursIntoDay(), time.getMinutesIntoHour(), time.getSecondsIntoMinute(), kind, entry.text() });
}

fn copySlice(dest: *[64]u8, src: []const u8) []const u8 {
    const len = @min(dest.len, src.len);
    @memcpy(dest[0..len], src[0..len]);
    return dest[0..len];
}

fn finishClipboard(
    self: *Self,
    out: *std.Io.Writer.Allocating,
    count: usize,
    empty_msg: [:0]const u8,
    comptime ok_zh: []const u8,
    comptime ok_en: []const u8,
) void {
    if (count == 0) {
        _ = std.fmt.bufPrintSentinel(&self.feedback, "{s}", .{empty_msg}, 0) catch {};
        return;
    }
    out.writer.writeByte(0) catch |err| return self.fail(err);
    const written = out.written();
    gui.pyrois_gui_set_clipboard_text(@ptrCast(written[0 .. written.len - 1 :0].ptr));
    _ = if (i18n.current == .en)
        std.fmt.bufPrintSentinel(&self.feedback, ok_en, .{count}, 0) catch {}
    else
        std.fmt.bufPrintSentinel(&self.feedback, ok_zh, .{count}, 0) catch {};
}

fn copyLiveLogs(self: *Self) void {
    var out = std.Io.Writer.Allocating.init(self.allocator);
    defer out.deinit();
    var count: usize = 0;
    for (self.filtered.items) |idx| {
        const entry = &self.entries.items[idx];
        var buffer: [1700]u8 = undefined;
        const line = formatLiveLine(&buffer, entry);
        if (count != 0) out.writer.writeByte('\n') catch |err| return self.fail(err);
        out.writer.writeAll(line) catch |err| return self.fail(err);
        count += 1;
    }
    self.finishClipboard(&out, count, tr("当前筛选下没有可复制的日志。", "No visible log entries to copy."), "已复制 {d} 条日志到剪贴板。", "Copied {d} log entries to clipboard.");
}

fn copyHistoryPage(self: *Self) void {
    if (self.pages.len == 0) return;
    var out = std.Io.Writer.Allocating.init(self.allocator);
    defer out.deinit();
    const start = self.pages[self.page];
    const end = if (self.page + 1 < self.pages.len) self.pages[self.page + 1] else self.history.len;
    var lines = std.mem.splitScalar(u8, self.history[start..end], '\n');
    var count: usize = 0;
    while (lines.next()) |line| {
        if (line.len == 0) continue;
        if (!self.includes(historyLevel(line))) continue;
        if (count != 0) out.writer.writeByte('\n') catch |err| return self.fail(err);
        out.writer.writeAll(line) catch |err| return self.fail(err);
        count += 1;
    }
    self.finishClipboard(&out, count, tr("当前页没有可复制的日志。", "No visible log entries on this page."), "已复制本页 {d} 条日志到剪贴板。", "Copied {d} log entries from this page.");
}

fn includes(self: *const Self, level: std.log.Level) bool {
    return switch (level) {
        .info => self.info,
        .debug => self.debug_logs,
        .warn => self.warnings,
        .err => self.errors,
    };
}

fn logTone(level: std.log.Level) gui.StatusTone {
    return switch (level) {
        .info, .debug => .neutral,
        .warn => .pending,
        .err => .failure,
    };
}

fn drawHistory(self: *Self) void {
    gui.pyrois_gui_muted(tr("历史日志", "Log history"));
    if (gui.pyrois_gui_action_button(tr("返回当前日志", "Back to current logs"), .ghost, 0, 28)) {
        self.mode = .live;
        self.jump = self.follow;
        return;
    }
    gui.pyrois_gui_same_line();
    gui.pyrois_gui_begin_disabled(self.task != null);
    if (gui.pyrois_gui_action_button(tr("刷新", "Refresh"), .ghost, 0, 28)) {
        self.request = if (self.loaded_name[0] == 0) .list else .load;
        if (self.request == .load) self.request_name = self.loaded_name;
        self.begin();
    }
    gui.pyrois_gui_end_disabled();
    if (self.loaded_name[0] != 0) {
        gui.pyrois_gui_same_line();
        gui.pyrois_gui_begin_disabled(self.task != null);
        if (gui.pyrois_gui_action_button(tr("选择启动记录", "Choose a session"), .ghost, 0, 28)) {
            self.loaded_name[0] = 0;
            self.jump = true;
        }
        gui.pyrois_gui_end_disabled();
    }
    if (self.feedback[0] != 0) gui.pyrois_gui_muted(&self.feedback);
    if (self.task != null) gui.pyrois_gui_muted(tr("正在读取…", "Loading…"));
    if (self.loaded_name[0] != 0) {
        gui.pyrois_gui_begin_disabled(self.page == 0);
        if (gui.pyrois_gui_action_button(tr("上一段", "Previous section"), .ghost, 0, 28)) {
            self.page -= 1;
            self.jump = true;
        }
        gui.pyrois_gui_end_disabled();
        gui.pyrois_gui_same_line();
        gui.pyrois_gui_begin_disabled(self.page + 1 >= self.pages.len);
        if (gui.pyrois_gui_action_button(tr("下一段", "Next section"), .ghost, 0, 28)) {
            self.page += 1;
            self.jump = true;
        }
        gui.pyrois_gui_end_disabled();
        var buffer: [160]u8 = undefined;
        if (self.pages.len == 0) {
            gui.pyrois_gui_muted(tr("这份日志没有内容。", "This log is empty."));
        } else {
            gui.pyrois_gui_same_line();
            gui.pyrois_gui_muted(i18n.bufPrintTruncateZ(&buffer, "{s} {d} / {d}", .{ tr("页", "Page"), self.page + 1, self.pages.len }));
            gui.pyrois_gui_same_line();
            if (gui.pyrois_gui_action_button(tr("复制本页", "Copy page"), .ghost, 0, 28)) self.copyHistoryPage();
        }
    } else gui.pyrois_gui_muted(tr("按会话分段", "Saved per session"));
    gui.pyrois_gui_separator();
    const visible = gui.pyrois_gui_begin_console("history-log", false);
    defer gui.pyrois_gui_end_console();
    if (!visible) return;
    if (self.jump) {
        gui.pyrois_gui_scroll_top();
        self.jump = false;
    }
    if (self.loaded_name[0] == 0) {
        if (self.segments.len == 0 and self.task == null) gui.pyrois_gui_muted(tr("还没有已保存的启动记录", "No saved sessions yet"));
        gui.pyrois_gui_begin_disabled(self.task != null);
        defer gui.pyrois_gui_end_disabled();
        for (self.segments) |*segment| {
            var label: [192]u8 = undefined;
            if (gui.pyrois_gui_action_button(segmentLabel(&label, segment.name()), .ghost, -1, 36)) {
                self.request = .load;
                self.request_name = segment.buffer;
                self.begin();
                break;
            }
        }
    } else if (self.pages.len != 0) {
        gui.pyrois_gui_begin_console_lines();
        defer gui.pyrois_gui_end_console_lines();
        const start = self.pages[self.page];
        const end = if (self.page + 1 < self.pages.len) self.pages[self.page + 1] else self.history.len;
        var lines = std.mem.splitScalar(u8, self.history[start..end], '\n');
        while (lines.next()) |line| {
            if (line.len == 0) continue;
            const level = historyLevel(line);
            if (self.includes(level)) gui.pyrois_gui_console_line(line.ptr, line.len, logTone(level));
        }
    }
}

// A segment created here is session-<UTC milliseconds>-<random>-<part>.log.
// Keep older accepted filenames selectable even when they have no timestamp.
fn segmentLabel(buffer: *[192]u8, name: [:0]const u8) [:0]const u8 {
    const fields = std.mem.cutPrefix(u8, name, "session-") orelse return name;
    const stem = std.mem.cutSuffix(u8, fields, ".log") orelse return name;
    var parts = std.mem.splitScalar(u8, stem, '-');
    const milliseconds = std.fmt.parseInt(i64, parts.next() orelse return name, 10) catch return name;
    _ = parts.next() orelse return name;
    const part = parts.next() orelse return name;
    if (parts.next() != null or milliseconds < 0 or milliseconds > 253_402_300_799_999) return name;
    var time: [40]u8 = undefined;
    return i18n.bufPrintTruncateZ(buffer, "{s}  ({s})###{s}", .{ logging.formatTime(&time, milliseconds), part, name });
}

pub fn drawExport(self: *Self, state: logging.Diagnostics, updates_page: bool) void {
    gui.pyrois_gui_begin_disabled(self.task != null);
    defer gui.pyrois_gui_end_disabled();
    if (gui.pyrois_gui_action_button(tr("导出诊断", "Export diagnostics"), .ghost, if (updates_page) 84 else 0, if (updates_page) 32 else 26)) {
        const path = self.allocator.alloc(u16, 32768) catch |err| {
            self.fail(err);
            return;
        };
        defer self.allocator.free(path);
        @memset(path, 0);
        const default_name = std.unicode.utf8ToUtf16LeStringLiteral("pyrois-diagnostics.txt");
        @memcpy(path[0..default_name.len], default_name);
        const status = gui.pyrois_gui_choose_diagnostics(path.ptr, @intCast(path.len));
        if (status != 1223) {
            if (status != 0) self.fail(error.FileDialogFailed) else {
                self.request_path = std.unicode.utf16LeToUtf8Alloc(self.allocator, std.mem.sliceTo(path, 0)) catch |err| {
                    self.fail(err);
                    return;
                };
                self.request_state = .{
                    .version = copySlice(&self.request_version, state.version),
                    .service_state = copySlice(&self.request_service_state, state.service_state),
                    .client_running = state.client_running,
                    .unsaved = state.unsaved,
                };
                self.request = .export_report;
                self.begin();
            }
        }
    }
    gui.pyrois_gui_item_hint(tr("报告保存在所选位置。分享前请核对内容。", "The report is saved locally. Review it before sharing."));
}

fn historyLevel(line: []const u8) std.log.Level {
    const split = std.mem.indexOf(u8, line, "] ") orelse return .debug;
    const text = line[split + 2 ..];
    if (std.mem.startsWith(u8, text, "error:")) return .err;
    if (std.mem.startsWith(u8, text, "warning:")) return .warn;
    if (std.mem.startsWith(u8, text, "info:")) return .info;
    return .debug;
}

pub fn pageStarts(allocator: std.mem.Allocator, contents: []const u8) ![]usize {
    var pages: std.ArrayList(usize) = .empty;
    errdefer pages.deinit(allocator);
    if (contents.len != 0) try pages.append(allocator, 0);
    var count: usize = 0;
    for (contents, 0..) |char, index| {
        if (char == '\n') {
            count += 1;
            if (count % 200 == 0 and index + 1 < contents.len) try pages.append(allocator, index + 1);
        }
    }
    return pages.toOwnedSlice(allocator);
}

test "history filtering does not mistake message contents for a severity" {
    try std.testing.expectEqual(std.log.Level.warn, historyLevel("[0] warning: test"));
    try std.testing.expectEqual(std.log.Level.info, historyLevel("[0] info: warning: test"));
    try std.testing.expectEqual(std.log.Level.err, historyLevel("[0] error: test"));
}

test "scrolling up pauses live logs until returning to the bottom" {
    var journal = try logging.Journal.initMemory(std.testing.allocator, std.testing.io, .{});
    defer journal.deinit();
    var panel: Self = .{ .allocator = std.testing.allocator, .io = std.testing.io, .journal = &journal };
    panel.observeScroll(100, true);
    panel.jump = false;
    panel.observeScroll(100, false); // More content, no user scrolling.
    try std.testing.expect(panel.follow);
    panel.observeScroll(75, false);
    panel.observeScroll(75, false);
    panel.observeScroll(90, false);
    try std.testing.expect(!panel.follow);
    panel.observeScroll(120, true);
    try std.testing.expect(panel.follow);
    panel.observeScroll(50, false);
    panel.jump = true;
    panel.observeScroll(50, false);
    try std.testing.expect(panel.follow);
}

test "history pages cover all lines without overlap or an empty trailing page" {
    const a = std.testing.allocator;
    var content: [450 * 6]u8 = undefined;
    for (0..450) |index| @memcpy(content[index * 6 ..][0..6], "entry\n");
    const pages = try pageStarts(a, &content);
    defer a.free(pages);
    try std.testing.expectEqualSlices(usize, &.{ 0, 1200, 2400 }, pages);
    const exact = try pageStarts(a, content[0 .. 400 * 6]);
    defer a.free(exact);
    try std.testing.expectEqualSlices(usize, &.{ 0, 1200 }, exact);
}

test "incremental live sync handles append, filter changes, ring wrap and clear" {
    const a = std.testing.allocator;
    var journal = try logging.Journal.initMemory(a, std.testing.io, .{ .max_entries = 4 });
    defer journal.deinit();
    var panel: Self = .{ .allocator = a, .io = std.testing.io, .journal = &journal };
    defer panel.deinit();

    journal.record(.info, "short");
    journal.record(.err, "a much longer error entry for width tracking");
    try std.testing.expect(try panel.syncLiveEntries());
    try std.testing.expectEqual(@as(usize, 2), panel.entries.items.len);
    try std.testing.expectEqual(@as(usize, 2), panel.filtered.items.len);
    try std.testing.expect(panel.live_has_error);
    try std.testing.expectEqual(@as(?usize, 1), panel.widest_filtered);
    try std.testing.expect(!try panel.syncLiveEntries());

    panel.errors = false;
    panel.rebuildFilteredAssumeCapacity();
    try std.testing.expectEqual(@as(usize, 1), panel.filtered.items.len);
    try std.testing.expectEqual(@as(?usize, 0), panel.widest_filtered);

    // Push past capacity (4) while following to verify wrap-around.
    panel.errors = true;
    panel.rebuildFilteredAssumeCapacity();
    for (0..6) |_| journal.record(.warn, "wrap");
    try std.testing.expect(try panel.syncLiveEntries());
    try std.testing.expectEqual(@as(usize, 4), panel.entries.items.len);
    try std.testing.expectEqual(@as(usize, 4), panel.filtered.items.len);
    try std.testing.expect(!panel.live_has_error);

    panel.clearLiveView();
    try std.testing.expectEqual(@as(usize, 0), panel.entries.items.len);
    try std.testing.expectEqual(@as(usize, 0), panel.filtered.items.len);
    try std.testing.expect(panel.widest_filtered == null);
    journal.record(.info, "after clear");
    try std.testing.expect(try panel.syncLiveEntries());
    try std.testing.expectEqual(@as(usize, 1), panel.entries.items.len);
    try std.testing.expectEqualStrings("after clear", panel.entries.items[0].text());
}

test "applyLiveDelta advances seen to last snapshot entry sequence to avoid duplicate appends" {
    const a = std.testing.allocator;
    var journal = try logging.Journal.initMemory(a, std.testing.io, .{ .max_entries = 8 });
    defer journal.deinit();
    var panel: Self = .{ .allocator = a, .io = std.testing.io, .journal = &journal };
    defer panel.deinit();

    journal.record(.info, "first");
    const stale_sequence = journal.latestSequence();
    journal.record(.info, "second");
    const delta = try journal.snapshot(a, .all, panel.seen);
    defer a.free(delta);
    try std.testing.expectEqual(@as(usize, 2), delta.len);

    // Passing a stale pre-read sequence must still advance `seen` to delta's last sequence.
    try std.testing.expect(try panel.applyLiveDelta(delta, stale_sequence));
    try std.testing.expectEqual(delta[delta.len - 1].sequence, panel.seen);
    try std.testing.expectEqual(@as(usize, 2), panel.entries.items.len);
    try std.testing.expect(!try panel.syncLiveEntries());
    try std.testing.expectEqual(@as(usize, 2), panel.entries.items.len);
}
