const std = @import("std");

/// Standard 64-bit Mersenne Twister (MT19937-64) PRNG matching the reference
/// Matsumoto-Nishimura recurrence parameters.
pub const MT19937 = struct {
    const state_len = 312;
    const mid_offset = 156;
    const matrix_a: u64 = 0xB5026F5AA96619E9;
    const upper_mask: u64 = 0xFFFFFFFF80000000;
    const lower_mask: u64 = 0x000000007FFFFFFF;

    state: [state_len]u64,
    index: usize,

    pub fn init(seed: u64) MT19937 {
        var mt: MT19937 = .{
            .state = undefined,
            .index = state_len,
        };
        mt.state[0] = seed;
        for (1..state_len) |i| {
            const prev = mt.state[i - 1];
            mt.state[i] = 6364136223846793005 *% (prev ^ (prev >> 62)) +% i;
        }
        return mt;
    }

    pub fn get(self: *MT19937) u64 {
        if (self.index >= state_len) {
            self.twist();
        }
        var y = self.state[self.index];
        self.index += 1;

        y ^= (y >> 29) & 0x5555555555555555;
        y ^= (y << 17) & 0x71D67FFFEDA60000;
        y ^= (y << 37) & 0xFFF7EEE000000000;
        y ^= y >> 43;
        return y;
    }

    fn twist(self: *MT19937) void {
        const mag01 = [2]u64{ 0, matrix_a };
        for (0..state_len) |i| {
            const next_idx = (i + 1) % state_len;
            const mix = (self.state[i] & upper_mask) | (self.state[next_idx] & lower_mask);
            const src_idx = (i + mid_offset) % state_len;
            self.state[i] = self.state[src_idx] ^ (mix >> 1) ^ mag01[@intCast(mix & 1)];
        }
        self.index = 0;
    }
};

test "MT19937 matches reference initial outputs for seed 5489" {
    var mt = MT19937.init(5489);
    try std.testing.expectEqual(14514284786278117030, mt.get());
    try std.testing.expectEqual(4620546740167642908, mt.get());
    try std.testing.expectEqual(13109570281517897720, mt.get());
}
