// SPDX-License-Identifier: AGPL-3.0-only

//! Shared atomic file commit helper with short Windows transient lock retries.
//! Depends only on `std` so it can be injected as an independent module into
//! `logging`, `game`, and `store`.

const std = @import("std");
const Io = std.Io;

pub const CommitOptions = struct {
    replace: bool = true,
    sync: bool = false,
};

const transient_retry_delays_ms = [_]u32{ 10, 20, 40, 80 };

pub fn isTransientCommitError(err: anyerror) bool {
    return err == error.AccessDenied or err == error.Unexpected or err == error.FileBusy;
}

/// Retries a Windows rename/link closure up to 4 times (10 -> 20 -> 40 -> 80 ms, <= 150 ms total)
/// on transient antivirus/indexer/sharing-violation errors.
pub fn retryTransientCommit(io: Io, ctx: anytype, comptime op: anytype) !void {
    var attempt: usize = 0;
    while (true) {
        op(ctx) catch |err| {
            if (!isTransientCommitError(err) or attempt >= transient_retry_delays_ms.len) return err;
            io.sleep(Io.Duration.fromMilliseconds(transient_retry_delays_ms[attempt]), .awake) catch {};
            attempt += 1;
            continue;
        };
        return;
    }
}

/// Optionally flushes file data to disk before atomically publishing via `replace` or `link`,
/// retrying transient Windows sharing-violation / access-denied errors with short backoff.
pub fn commitAtomic(io: Io, atomic: *Io.File.Atomic, options: CommitOptions) !void {
    if (options.sync) try atomic.file.sync(io);
    const Ctx = struct { io: Io, atomic: *Io.File.Atomic, replace: bool };
    try retryTransientCommit(io, Ctx{ .io = io, .atomic = atomic, .replace = options.replace }, struct {
        fn run(c: Ctx) !void {
            if (c.replace) try c.atomic.replace(c.io) else try c.atomic.link(c.io);
        }
    }.run);
}

/// Syncs `atomic.file` to disk and replaces the target path, retrying transient
/// Windows sharing/access conflicts with bounded backoff (10/20/40/80 ms, <= 150 ms).
pub fn commitReplaceSynced(io: Io, atomic: *Io.File.Atomic) !void {
    try commitAtomic(io, atomic, .{ .replace = true, .sync = true });
}
