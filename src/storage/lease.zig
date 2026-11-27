const std = @import("std");
const Io = std.Io;
const Lease = @This();

pub const filename = ".phaethon.lock";
file: Io.File,

/// One writer per data directory across Pyrois and Phaethon processes.
/// The marker persists: deleting it could give another writer a different file
/// to lock while this handle is still held. Never truncate or replace it.
pub fn acquire(io: Io, directory: Io.Dir) !Lease {
    const file = try directory.createFile(io, filename, .{ .truncate = false });
    errdefer file.close(io);
    if (!try file.tryLock(io, .exclusive)) return error.DataDirectoryInUse;
    return .{ .file = file };
}

pub fn release(lease: *Lease, io: Io) void {
    lease.file.unlock(io);
    lease.file.close(io);
    lease.* = undefined;
}
