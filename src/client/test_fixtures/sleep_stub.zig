const std = @import("std");

pub fn main(init: std.process.Init) !void {
    try init.io.sleep(.fromMilliseconds(4000), .awake);
}
