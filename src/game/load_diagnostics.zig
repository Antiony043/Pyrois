// SPDX-License-Identifier: AGPL-3.0-only

//! Zero-allocation structured failure context for asset loading, save decoding,
//! and player state validation.

const std = @import("std");

const LoadDiagnostics = @This();

pub const Stage = enum {
    none,
    asset_table,
    asset_scene,
    asset_world,
    asset_validate,
    save_dir,
    save_file,
    save_header,
    save_payload,
    player_validate,
    backup_package,

    pub fn label(self: Stage) []const u8 {
        return switch (self) {
            .none => "unknown",
            .asset_table => "asset table",
            .asset_scene => "asset scene",
            .asset_world => "asset world",
            .asset_validate => "asset check",
            .save_dir => "save dir",
            .save_file => "save file",
            .save_header => "save header",
            .save_payload => "save decode",
            .player_validate => "player check",
            .backup_package => "backup package",
        };
    }
};

stage: Stage = .none,
uid: ?u32 = null,
template_id: ?u32 = null,
entity_uid: ?u32 = null,
line: u32 = 0,
column: u32 = 0,
file_buf: [64]u8 = @splat(0),
file_len: u8 = 0,
detail_buf: [256]u8 = @splat(0),
detail_len: u16 = 0,

pub fn reset(self: *LoadDiagnostics) void {
    self.* = .{};
}

pub fn hasInfo(self: *const LoadDiagnostics) bool {
    return self.stage != .none or self.file_len != 0 or self.detail_len != 0;
}

pub fn file(self: *const LoadDiagnostics) []const u8 {
    return self.file_buf[0..self.file_len];
}

pub fn detail(self: *const LoadDiagnostics) []const u8 {
    return self.detail_buf[0..self.detail_len];
}

pub fn setFile(self: *LoadDiagnostics, name: []const u8) void {
    const base = baseName(name);
    const copied = copyUtf8Bounded(&self.file_buf, base);
    self.file_len = @intCast(copied);
}

pub fn setDetail(self: *LoadDiagnostics, comptime fmt: []const u8, args: anytype) void {
    var scratch: [512]u8 = undefined;
    const text = std.fmt.bufPrint(&scratch, fmt, args) catch |err| switch (err) {
        error.NoSpaceLeft => &scratch,
    };
    const copied = copyUtf8Bounded(&self.detail_buf, text);
    self.detail_len = @intCast(copied);
}

pub fn record(
    diag: ?*LoadDiagnostics,
    stage: Stage,
    uid: ?u32,
    template_id: ?u32,
    entity_uid: ?u32,
    comptime fmt: []const u8,
    args: anytype,
) void {
    const out = diag orelse return;
    out.stage = stage;
    if (uid) |val| out.uid = val;
    if (template_id) |val| out.template_id = val;
    if (entity_uid) |val| out.entity_uid = val;
    out.setDetail(fmt, args);
}

pub fn recordFile(
    diag: ?*LoadDiagnostics,
    stage: Stage,
    name: []const u8,
    line: u32,
    column: u32,
    comptime fmt: []const u8,
    args: anytype,
) void {
    const out = diag orelse return;
    out.stage = stage;
    out.setFile(name);
    out.line = line;
    out.column = column;
    out.setDetail(fmt, args);
}

pub fn formatSummary(self: *const LoadDiagnostics, buffer: []u8) []const u8 {
    if (!self.hasInfo()) return "";
    var writer: std.Io.Writer = .fixed(buffer);
    writer.writeAll(self.stage.label()) catch return buffer[0..writer.end];
    if (self.file_len != 0) writer.print(" file={s}", .{self.file()}) catch return buffer[0..writer.end];
    if (self.line != 0) {
        if (self.column != 0) {
            writer.print(" loc={d}:{d}", .{ self.line, self.column }) catch return buffer[0..writer.end];
        } else {
            writer.print(" line={d}", .{self.line}) catch return buffer[0..writer.end];
        }
    }
    if (self.uid) |val| writer.print(" uid={d}", .{val}) catch return buffer[0..writer.end];
    if (self.template_id) |val| writer.print(" tpl={d}", .{val}) catch return buffer[0..writer.end];
    if (self.entity_uid) |val| writer.print(" item={d}", .{val}) catch return buffer[0..writer.end];
    if (self.detail_len != 0) writer.print(" ({s})", .{self.detail()}) catch return buffer[0..writer.end];
    return writer.buffered();
}

fn baseName(path: []const u8) []const u8 {
    const sep = std.mem.lastIndexOfAny(u8, path, "/\\") orelse return path;
    return path[sep + 1 ..];
}

fn copyUtf8Bounded(dst: []u8, src: []const u8) usize {
    const limit = @min(dst.len, src.len);
    var safe = limit;
    while (safe > 0 and safe < src.len and (src[safe] & 0xC0) == 0x80) : (safe -= 1) {}
    @memcpy(dst[0..safe], src[0..safe]);
    return safe;
}

test "LoadDiagnostics strips directory paths and formats zero-alloc summary" {
    var diag: LoadDiagnostics = .{};
    diag.setFile("C:\\Users\\demo\\data\\account-7.pyrois");
    LoadDiagnostics.record(&diag, .player_validate, 7, 31021, 0x20001, "invalid equipment level", .{});
    var buf: [256]u8 = undefined;
    const summary = diag.formatSummary(&buf);
    try std.testing.expectEqualStrings(
        "player check file=account-7.pyrois uid=7 tpl=31021 item=131073 (invalid equipment level)",
        summary,
    );
    try std.testing.expect(std.mem.find(u8, summary, ":\\") == null);
}
