// SPDX-License-Identifier: AGPL-3.0-only
//! Single `protocol` Zig module root exporting Aethon schema, active version
//! descriptor table, stable wire/save definitions, codec, KCP, and framing.
pub const pb = @import("protobuf.zig");
pub const aethon = @import("aethon.zig");
pub const aethon_desc = @import("desc.zig").active;
pub const aethon_stable = @import("aethon_stable.zig");
pub const verify = @import("verify.zig");
pub const features = @import("features.zig");
pub const crypto = @import("crypto.zig");
pub const defaults = @import("defaults.zig");
pub const frame = @import("frame.zig");
pub const kcp = @import("kcp.zig");
pub const Xorpad = @import("xorpad.zig");
pub const handshake = @import("handshake.zig");
pub const test_end_battle_1623_sample = @import("fixtures/end_battle_1623.zig").bytes;
/// Active-version EndBattleCsReq test payload reusing the real 3,143-byte
/// BattleStatistics/FightResult body from `end_battle_1623.zig` with the
/// active descriptor's outer `EndBattleCsReq.fight_result` tag.
pub const test_end_battle_sample: [test_end_battle_1623_sample.len]u8 = blk: {
    const tag_num = aethon_desc.EndBattleCsReq.fight_result_field_desc.number;
    if (tag_num < 1 or tag_num > 15) @compileError("EndBattleCsReq.fight_result tag must fit in 1 byte for fixture reuse");
    if (aethon_desc.FightResult.result_field_desc.number != 1 or aethon_desc.FightResult.result_field_desc.xor != 0 or
        aethon_desc.FightResult.battle_stats_raw_field_desc.number != 6 or aethon_desc.FightResult.battle_stats_raw_field_desc.xor != 0)
    {
        @compileError("FightResult wire layout changed; update the EndBattleCsReq reference fixture");
    }
    var out = test_end_battle_1623_sample;
    out[0] = @intCast((tag_num << 3) | 2);
    break :blk out;
};

test {
    _ = @import("tests.zig");
}
