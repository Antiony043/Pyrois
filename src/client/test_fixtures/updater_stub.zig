const std = @import("std");

pub fn main(init: std.process.Init) !void {
    const arena = init.arena.allocator();
    const args = try init.minimal.args.toSlice(arena);
    if (args.len >= 2 and std.mem.eql(u8, args[1], "sleep")) {
        try init.io.sleep(.fromMilliseconds(2000), .awake);
        return;
    }
    if (args.len != 5 or !std.mem.eql(u8, args[2], "中文 包.ziff") or !std.mem.eql(u8, args[3], "-y") or !std.mem.eql(u8, args[4], "-v")) {
        std.process.exit(9);
    }

    var out_buf: [4096]u8 = undefined;
    var err_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &out_buf);
    var stderr = std.Io.File.stderr().writerStreaming(init.io, &err_buf);
    for (0..3000) |i| {
        try stdout.interface.print("progress {d}\r", .{i});
        try stderr.interface.print("diagnostic {d}\n", .{i});
    }
    if (std.mem.eql(u8, args[1], "good")) {
        try stdout.interface.writeAll("Files reconstructed: 3\nFinished files checked: 4\nComplete!\n");
    }
    try stdout.interface.flush();
    try stderr.interface.flush();
    if (std.mem.eql(u8, args[1], "fail")) std.process.exit(7);
}
