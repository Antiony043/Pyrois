pub const Assets = @import("assets.zig");
pub const Player = @import("player.zig");
pub const Admin = @import("admin.zig");
pub const Messages = @import("messages.zig");
pub const Hadal = @import("hadal.zig");
pub const World = @import("world.zig");
pub const Session = @import("session.zig");
pub const Training = @import("training.zig");
pub const Preset = @import("preset.zig");
pub const LoadDiagnostics = @import("load_diagnostics.zig");
pub const input_keys = @import("input_keys.zig");
pub const ext_proto = @import("ext_proto.zig");

test {
    _ = ext_proto;
    _ = Training;
    _ = Preset;
    _ = LoadDiagnostics;
}
