const std = @import("std");
const Lease = @import("lease.zig");
const io = std.testing.io;

test "data directory lease" {
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const content = "test marker retained without truncation";
    try tmp.dir.writeFile(io, .{ .sub_path = Lease.filename, .data = content });
    try tmp.dir.writeFile(io, .{ .sub_path = "account-1.pyrois", .data = "test account bytes" });
    const independent = try tmp.dir.openDir(io, ".", .{});
    defer independent.close(io);
    {
        var first = try Lease.acquire(io, tmp.dir);
        defer first.release(io);
        try std.testing.expectError(error.DataDirectoryInUse, Lease.acquire(io, independent));
        // A rejected contender must not release the first handle's lease.
        try std.testing.expectError(error.DataDirectoryInUse, Lease.acquire(io, tmp.dir));
    }
    {
        var next = try Lease.acquire(io, independent);
        defer next.release(io);
        try std.testing.expectError(error.DataDirectoryInUse, Lease.acquire(io, tmp.dir));
    }
    const marker = try tmp.dir.readFileAlloc(io, Lease.filename, std.testing.allocator, .unlimited);
    defer std.testing.allocator.free(marker);
    try std.testing.expectEqualStrings(content, marker);
    const account = try tmp.dir.readFileAlloc(io, "account-1.pyrois", std.testing.allocator, .unlimited);
    defer std.testing.allocator.free(account);
    try std.testing.expectEqualStrings("test account bytes", account);
}

test "leases for different data directories do not block each other" {
    var first_dir = std.testing.tmpDir(.{});
    defer first_dir.cleanup();
    var second_dir = std.testing.tmpDir(.{});
    defer second_dir.cleanup();
    var first = try Lease.acquire(io, first_dir.dir);
    defer first.release(io);
    var second = try Lease.acquire(io, second_dir.dir);
    defer second.release(io);
}
