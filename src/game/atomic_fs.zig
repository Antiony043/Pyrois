// SPDX-License-Identifier: AGPL-3.0-only

//! Shared atomic file commit helper with short Windows transient lock retries.

const std = @import("std");
const Io = std.Io;

const transient_retry_delays_ms = [_]u32{ 10, 20, 40, 80 };

/// Syncs `atomic.file` to disk and replaces the target path, retrying transient
/// Windows sharing/access conflicts with bounded backoff (10/20/40/80 ms, <=150 ms).
pub fn commitReplaceSynced(io: Io, atomic: *Io.File.Atomic) !void {
    try atomic.file.sync(io);
    var attempt: usize = 0;
    while (true) {
        atomic.replace(io) catch |err| {
            const transient = err == error.AccessDenied or err == error.Unexpected or err == error.FileBusy;
            if (!transient or attempt >= transient_retry_delays_ms.len) return err;
            io.sleep(Io.Duration.fromMilliseconds(transient_retry_delays_ms[attempt]), .awake) catch {};
            attempt += 1;
            continue;
        };
        return;
    }
}
