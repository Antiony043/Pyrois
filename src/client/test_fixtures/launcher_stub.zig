const std = @import("std");
const stub = @import("hidden_window.zig");

pub fn main(init: std.process.Init) !void {
    const a = init.arena.allocator();
    const args = try init.minimal.args.toSlice(a);
    const exe = try stub.executableDirAndSetCwd(a);
    const dir = std.fs.path.dirname(exe).?;
    const base = std.fs.path.basename(exe);

    if (std.ascii.eqlIgnoreCase(base, "Eous.exe")) {
        stub.Sleep(350);
        if (args.len == 1 and stub.fileExists(init.io, "bridge")) {
            try stub.spawnAndWait(init.io, &.{ exe, "bridge" });
            return;
        }
        if (!stub.fileExists(init.io, "no-child")) {
            const game = try std.fs.path.join(a, &.{ dir, "ZenlessZoneZeroBeta.exe" });
            try stub.spawnDetached(init.io, &.{ game, "owned" });
        }
        stub.Sleep(350);
        return;
    }

    if (args.len < 2) return error.MissingRole;
    try stub.runWindow(init.io, args[1], true, true);
}
