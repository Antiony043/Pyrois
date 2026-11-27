pub const Assets = @import("assets.zig");
pub const Player = @import("player.zig");
pub const Admin = @import("admin.zig");
pub const Messages = @import("messages.zig");
pub const Hadal = @import("hadal.zig");
pub const World = @import("world.zig");
pub const Session = @import("session.zig");
pub const ext_proto = @import("ext_proto.zig");

test {
    _ = ext_proto;
}
