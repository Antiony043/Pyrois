const std = @import("std");
const win = std.os.windows;
const stub = @import("hidden_window.zig");

pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    const args = try init.minimal.args.toSlice(a);
    const exe = try stub.executableDirAndSetCwd(a);
    const dir = std.fs.path.dirname(exe).?;

    if (args.len == 1) {
        const tramp = try std.fs.path.join(a, &.{ dir, "tramp", "helper.exe" });
        var child = try std.process.spawn(init.io, .{
            .argv = &.{ tramp, "trampoline" },
            .stdin = .ignore,
            .stdout = .ignore,
            .stderr = .ignore,
            .create_no_window = true,
        });
        for (0..200) |_| {
            if (stub.fileExists(init.io, "bridge.pid")) break;
            stub.Sleep(15);
        }
        const raw = try std.Io.Dir.cwd().readFileAlloc(init.io, "bridge.pid", a, .limited(64));
        const trimmed = std.mem.trim(u8, raw, " \t\r\n");
        const msg = try std.fmt.allocPrint(a, "PYROIS_BRIDGE_PID={s}\n", .{trimmed});
        if (stub.GetStdHandle(@bitCast(@as(i32, -11)))) |stdout| {
            if (stdout != win.INVALID_HANDLE_VALUE) {
                var written: u32 = 0;
                _ = stub.WriteFile(stdout, msg.ptr, @intCast(msg.len), &written, null);
            }
        }
        _ = try child.wait(init.io);
        return;
    }

    if (std.mem.eql(u8, args[1], "trampoline")) {
        const parent_dir = std.fs.path.dirname(dir) orelse return error.MissingParentDir;
        const eous = try std.fs.path.join(a, &.{ parent_dir, "Eous.exe" });
        var child = try std.process.spawn(init.io, .{
            .argv = &.{ eous, "bridge" },
            .stdin = .ignore,
            .stdout = .ignore,
            .stderr = .ignore,
            .create_no_window = true,
        });
        const pid = stub.GetProcessId(child.id.?);
        const tmp_path = try std.fs.path.join(a, &.{ parent_dir, "bridge.pid.tmp" });
        const pid_path = try std.fs.path.join(a, &.{ parent_dir, "bridge.pid" });
        const pid_str = try std.fmt.allocPrint(a, "{d}", .{pid});
        try std.Io.Dir.cwd().writeFile(init.io, .{ .sub_path = tmp_path, .data = pid_str });
        try std.Io.Dir.cwd().rename(tmp_path, std.Io.Dir.cwd(), pid_path, init.io);
        _ = try child.wait(init.io);
        return;
    }

    if (std.mem.eql(u8, args[1], "bridge")) {
        const game = try std.fs.path.join(a, &.{ dir, "ZenlessZoneZeroBeta.exe" });
        try stub.spawnDetached(init.io, &.{ game, "owned" });
        stub.Sleep(1500);
        return;
    }

    try stub.runWindow(init.io, args[1], false, false);
}
