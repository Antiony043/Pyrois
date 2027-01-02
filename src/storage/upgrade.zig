const std = @import("std");
const Store = @import("store.zig");
const Calendar = @import("game").Hadal.Calendar;
const Io = std.Io;

pub const marker = ".phaethon-version";
pub const snapshots_dir = "upgrade-snapshots";

/// Called under the data-directory lease, before parsing either binary save format.
/// Snapshots only binary account/calendar/watermark files migrated in place at startup;
/// self-describing text directories (`battle-reports/` and `loadouts/`) are never
/// auto-mutated on startup and are intentionally left outside upgrade snapshots.
pub fn protect(io: Io, dir: Io.Dir, comptime identity: []const u8) !void {
    // One extra byte lets readFile distinguish an exact marker from a longer file with the same prefix.
    var buffer: [identity.len + 1]u8 = undefined;
    const recorded = dir.readFile(io, marker, &buffer) catch |err| switch (err) {
        error.FileNotFound => "",
        error.Canceled => return err,
        else => unreadable: {
            std.log.warn("Upgrade marker could not be read ({t}); protecting existing data", .{err});
            break :unreadable "";
        },
    };
    if (std.mem.eql(u8, recorded, identity)) return;

    var entries = dir.iterate();
    while (try entries.next(io)) |entry| {
        if (!isSave(entry.name)) continue;
        try snapshot(io, dir);
        break;
    }
    var version_file = try dir.createFileAtomic(io, marker, .{ .replace = true });
    defer version_file.deinit(io);
    try version_file.file.writePositionalAll(io, identity, 0);
    try Store.commitAtomic(io, &version_file, .{ .replace = true, .sync = true });
}

fn isSave(name: []const u8) bool {
    if (std.mem.eql(u8, name, Calendar.filename)) return true;
    return std.mem.eql(u8, name, Store.uid_watermark) or (Store.parseAccountFilename(name) catch null) != null;
}

fn snapshot(io: Io, dir: Io.Dir) !void {
    dir.createDir(io, snapshots_dir, .default_dir) catch |err| if (err != error.PathAlreadyExists) return err;
    const snapshots = try dir.openDir(io, snapshots_dir, .{ .follow_symlinks = false });
    defer snapshots.close(io);
    var random: [8]u8 = undefined;
    try io.randomSecure(&random);
    const ms = @divTrunc(Io.Timestamp.now(io, .real).nanoseconds, std.time.ns_per_ms);
    var name_buf: [80]u8 = undefined;
    const published = try std.fmt.bufPrint(&name_buf, "snapshot-{d}-{s}", .{ ms, std.fmt.bytesToHex(random, .lower) });
    var pending_buf: [96]u8 = undefined;
    const pending = try std.fmt.bufPrint(&pending_buf, ".partial-{s}", .{published});
    try snapshots.createDir(io, pending, .default_dir);
    errdefer snapshots.deleteTree(io, pending) catch |err| std.log.warn("Incomplete upgrade snapshot cleanup failed: {t}", .{err});
    {
        const dst = try snapshots.openDir(io, pending, .{ .follow_symlinks = false });
        defer dst.close(io);
        var entries = dir.iterate();
        while (try entries.next(io)) |entry| {
            if (!isSave(entry.name)) continue;
            if (entry.kind != .file) return error.InvalidUpgradeDataFile;
            try dir.copyFile(entry.name, dst, entry.name, io, .{});
            const copied = try dst.openFile(io, entry.name, .{ .mode = .read_write });
            defer copied.close(io);
            try copied.sync(io);
        }
    }
    const RenameCtx = struct { dir: Io.Dir, io: Io, from: []const u8, to: []const u8 };
    try Store.retryTransientCommit(io, RenameCtx{ .dir = snapshots, .io = io, .from = pending, .to = published }, struct {
        fn run(c: RenameCtx) !void {
            try c.dir.renamePreserve(c.from, c.dir, c.to, c.io);
        }
    }.run);
    std.log.info("Created pre-upgrade data snapshot in " ++ snapshots_dir ++ "/{s}", .{published});
}
