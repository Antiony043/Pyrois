// SPDX-License-Identifier: AGPL-3.0-only
//! Offline ReleaseFast microbenchmarks for core Pyrois data hotpaths:
//!   1. TemplateBin.decodeAllTables (in-memory aligned templates.bin v3)
//!   2. TemplateBin.loadGuiCatalog (from an isolated temporary directory)
//!   3. Loadout.plan, Loadout.apply (fresh create), and Loadout.apply (idempotent no-op)
//!   4. DiscCleanup.previewPlayer and DiscCleanup.apply (500-disc mixed inventory)
//!   5. Store account protobuf encode and Store.decodeRecord round-trip

const std = @import("std");
const pb = @import("protocol").pb;
const game = @import("game");
const Store = @import("store");

const Assets = game.Assets;
const TemplateBin = Assets.TemplateBin;
const Player = game.Player;
const Preset = game.Preset;
const Loadout = game.Loadout;
const DiscCleanup = game.DiscCleanup;
const Allocator = std.mem.Allocator;

extern "kernel32" fn QueryPerformanceCounter(*i64) callconv(.winapi) i32;
extern "kernel32" fn QueryPerformanceFrequency(*i64) callconv(.winapi) i32;

const CountingAllocator = struct {
    child: Allocator,
    allocs: u64 = 0,
    bytes: u64 = 0,

    fn allocator(self: *CountingAllocator) Allocator {
        return .{ .ptr = self, .vtable = &vtable };
    }

    fn reset(self: *CountingAllocator) void {
        self.allocs = 0;
        self.bytes = 0;
    }

    const vtable: Allocator.VTable = .{
        .alloc = allocFn,
        .resize = resizeFn,
        .remap = remapFn,
        .free = freeFn,
    };

    fn allocFn(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, ret_addr: usize) ?[*]u8 {
        const self: *CountingAllocator = @ptrCast(@alignCast(ctx));
        const ptr = self.child.rawAlloc(len, alignment, ret_addr) orelse return null;
        self.allocs += 1;
        self.bytes += len;
        return ptr;
    }

    fn resizeFn(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) bool {
        const self: *CountingAllocator = @ptrCast(@alignCast(ctx));
        const ok = self.child.rawResize(memory, alignment, new_len, ret_addr);
        if (ok and new_len > memory.len) {
            self.bytes += new_len - memory.len;
        }
        return ok;
    }

    fn remapFn(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) ?[*]u8 {
        const self: *CountingAllocator = @ptrCast(@alignCast(ctx));
        const ptr = self.child.rawRemap(memory, alignment, new_len, ret_addr) orelse return null;
        if (new_len > memory.len) {
            self.allocs += 1;
            self.bytes += new_len - memory.len;
        }
        return ptr;
    }

    fn freeFn(ctx: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ret_addr: usize) void {
        const self: *CountingAllocator = @ptrCast(@alignCast(ctx));
        self.child.rawFree(memory, alignment, ret_addr);
    }
};

fn qpcNow() !i64 {
    var v: i64 = undefined;
    if (QueryPerformanceCounter(&v) == 0) return error.NoPerformanceCounter;
    return v;
}

fn printRow(
    name: []const u8,
    rounds: usize,
    total_ticks: i64,
    freq: i64,
    allocs: u64,
    bytes: u64,
    checksum: u64,
) void {
    const secs = @as(f64, @floatFromInt(total_ticks)) / @as(f64, @floatFromInt(freq));
    const us_per_op = (secs * 1e6) / @as(f64, @floatFromInt(rounds));
    const ops_per_sec = if (secs > 0.0) @as(f64, @floatFromInt(rounds)) / secs else 0.0;
    const allocs_per_op = @as(f64, @floatFromInt(allocs)) / @as(f64, @floatFromInt(rounds));
    const bytes_per_op = @as(f64, @floatFromInt(bytes)) / @as(f64, @floatFromInt(rounds));
    std.debug.print(
        "{s:<30} | {d:>6} | {d:>10.2} us | {d:>10.1} op/s | {d:>6.1} allocs | {d:>10.1} B | chk={d}\n",
        .{ name, rounds, us_per_op, ops_per_sec, allocs_per_op, bytes_per_op, checksum },
    );
}

noinline fn benchDecodeAllTables(backing: Allocator, aligned_bin: []align(4) const u8) !u64 {
    var decoded: Assets = .{ .arena = .init(backing) };
    defer decoded.deinit();
    try TemplateBin.decodeAllTables(decoded.arena.allocator(), aligned_bin, &decoded);
    return decoded.avatars.len +% decoded.weapons.len +% decoded.equipment.len +% decoded.text_map.len;
}

noinline fn benchLoadGuiCatalog(backing: Allocator, io: std.Io, dir: std.Io.Dir) !u64 {
    var catalog = try TemplateBin.loadGuiCatalog(backing, io, dir);
    defer catalog.deinit();
    return catalog.avatars.len +% catalog.weapons.len +% catalog.discs.len +% catalog.text_map.len;
}

noinline fn benchLoadoutPlan(backing: Allocator, player: *const Player, assets: *const Assets, spec: Loadout.Spec) !u64 {
    var arena_state: std.heap.ArenaAllocator = .init(backing);
    defer arena_state.deinit();
    const planned = try Loadout.plan(arena_state.allocator(), player, assets, spec);
    return planned.counts.kept +% planned.counts.reused +% planned.counts.created +% planned.counts.unequipped;
}

noinline fn benchLoadoutApply(
    backing: Allocator,
    owner_alloc: Allocator,
    assets: *const Assets,
    player: *Player,
    spec: Loadout.Spec,
) !u64 {
    var arena_state: std.heap.ArenaAllocator = .init(backing);
    defer arena_state.deinit();
    var dirty = false;
    const outcome = try Loadout.apply(
        arena_state.allocator(),
        assets,
        .{ .player = player, .allocator = owner_alloc, .needs_save = &dirty },
        spec,
    );
    return outcome.counts.kept +% outcome.counts.reused +% outcome.counts.created +%
        outcome.result.outgoing.items.len +% @intFromBool(dirty);
}

noinline fn benchDiscCleanupPreview(player: *const Player, mode: DiscCleanup.Mode) u64 {
    const p = DiscCleanup.previewPlayer(player, mode);
    return p.total +% p.delete_count +% p.equipped_kept +% p.locked_kept +% p.other_kept;
}

noinline fn benchDiscCleanupApply(
    backing: Allocator,
    owner_alloc: Allocator,
    assets: *const Assets,
    player: *Player,
    mode: DiscCleanup.Mode,
) !u64 {
    var arena_state: std.heap.ArenaAllocator = .init(backing);
    defer arena_state.deinit();
    var dirty = false;
    const outcome = try DiscCleanup.apply(
        arena_state.allocator(),
        assets,
        .{ .player = player, .allocator = owner_alloc, .needs_save = &dirty },
        mode,
    );
    return outcome.deleted_count +% outcome.result.outgoing.items.len +% @intFromBool(dirty);
}

noinline fn benchStoreEncode(backing: Allocator, account: Store.Account) !u64 {
    const payload = try pb.encodeAlloc(.stable, backing, account);
    defer backing.free(payload);
    const length = std.math.cast(u32, payload.len) orelse return error.SaveTooLarge;
    var header: [Store.header_size]u8 = undefined;
    @memcpy(header[0..8], Store.magic);
    std.mem.writeInt(u32, header[8..12], Store.schema_version, .little);
    std.mem.writeInt(u32, header[12..16], length, .little);
    std.mem.doNotOptimizeAway(&header);
    return payload.len +% header[12] +% payload[0];
}

noinline fn benchStoreDecode(backing: Allocator, frame: []const u8, assets: *const Assets) !u64 {
    const rec = try Store.decodeRecord(backing, frame, 1, assets);
    defer Store.destroyRecord(backing, rec);
    const p = rec.data.player.?;
    return rec.data.id +% p.avatars.items.len +% p.weapons.items.len +% p.equipment.items.len;
}

fn clearPlayerGear(gpa: Allocator, player: *Player) void {
    player.weapons.clearAndFree(gpa);
    player.equipment.clearAndFree(gpa);
    for (player.avatars.items) |*av| {
        av.weapon_uid = .none;
        av.equipment = .{};
    }
}

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;

    var freq: i64 = undefined;
    if (QueryPerformanceFrequency(&freq) == 0 or freq <= 0) return error.NoPerformanceCounter;

    // Load Phlegon assets read-only from the repository tree.
    var assets_dir = try std.Io.Dir.cwd().openDir(io, "assets/phlegon", .{});
    defer assets_dir.close(io);
    var assets = try Assets.load(gpa, io, assets_dir);
    defer assets.deinit();

    // Compile templates.bin v3 in memory and copy into an aligned buffer.
    const encoded_bin = try TemplateBin.encode(gpa, &assets);
    defer gpa.free(encoded_bin);
    const aligned_bin = try gpa.alignedAlloc(u8, .@"4", encoded_bin.len);
    defer gpa.free(aligned_bin);
    @memcpy(aligned_bin, encoded_bin);

    // Stage templates.bin in an isolated temporary directory outside the repository.
    const temp_root = init.environ_map.get("TEMP") orelse init.environ_map.get("TMP") orelse return error.MissingTempDir;
    var rand_bytes: [8]u8 = undefined;
    io.random(&rand_bytes);
    const rand_hex = std.fmt.bytesToHex(rand_bytes, .lower);
    var sub_buf: [64]u8 = undefined;
    const sub_name = try std.fmt.bufPrint(&sub_buf, "pyrois-bench-core-{s}", .{&rand_hex});
    var temp_base = try std.Io.Dir.openDirAbsolute(io, temp_root, .{});
    defer temp_base.close(io);
    var bin_dir = try temp_base.createDirPathOpen(io, sub_name, .{});
    defer {
        bin_dir.close(io);
        temp_base.deleteTree(io, sub_name) catch {};
    }
    try bin_dir.writeFile(io, .{ .sub_path = TemplateBin.filename, .data = encoded_bin });

    // Build realistic graduated player and 6-avatar / 6-weapon / 36-disc Loadout.Spec.
    var preset = try Preset.loadFromFile(gpa, io, "assets/presets/graduation.zon");
    defer preset.deinit();

    var graduated = try Player.initNew(gpa, &assets, @fromBackingInt(@as(u32, 1)));
    defer graduated.deinit(gpa);
    try Preset.applyGraduation(gpa, &graduated, &assets, preset.entries);

    var team_ids: [Loadout.max_avatars]u32 = undefined;
    var team_len: usize = 0;
    for (preset.entries) |entry| {
        if (entry.discs.len == 6) {
            team_ids[team_len] = entry.avatar_id;
            team_len += 1;
            if (team_len == Loadout.max_avatars) break;
        }
    }
    if (team_len != Loadout.max_avatars) return error.InsufficientPresetAvatars;

    var spec_arena: std.heap.ArenaAllocator = .init(gpa);
    defer spec_arena.deinit();
    const team_spec = try Loadout.exportFromPlayer(spec_arena.allocator(), &graduated, &team_ids);
    var total_spec_discs: usize = 0;
    for (team_spec.avatars) |av| total_spec_discs += av.discs.len;
    if (team_spec.avatars.len != 6 or total_spec_discs != 36) return error.UnexpectedLoadoutShape;

    // Build 500-disc mixed inventory fixture for DiscCleanup benchmarks:
    // 36 equipped (6 marked trashed), 114 locked unequipped, 150 unlocked trashed, 200 unlocked clean.
    var cleanup_player = try Player.initNew(gpa, &assets, @fromBackingInt(@as(u32, 2)));
    defer cleanup_player.deinit(gpa);
    clearPlayerGear(gpa, &cleanup_player);
    try cleanup_player.equipment.ensureTotalCapacityPrecise(gpa, 500);

    var next_disc_uid: u32 = 0x20000;
    var template_discs: [6]Player.Equipment = undefined;
    var tmpl_count: usize = 0;
    for (team_ids, 0..) |avatar_id, team_idx| {
        const av_src = graduated.avatar(@fromBackingInt(avatar_id)).?;
        const av_dst: *Player.Avatar = for (cleanup_player.avatars.items) |*item| {
            if (@backingInt(item.id) == avatar_id) break item;
        } else return error.MissingFixtureAvatar;
        for (av_src.equipment.values(), 1..) |dref, slot| {
            const src_disc = graduated.equip(dref.get().?).?.*;
            var disc = src_disc;
            disc.uid = @fromBackingInt(next_disc_uid);
            next_disc_uid += 1;
            disc.locked = false;
            disc.trashed = (team_idx == 0); // 6 equipped + trashed discs (must be protected)
            cleanup_player.equipment.appendAssumeCapacity(disc);
            av_dst.equipment.at(@fromBackingInt(@intCast(@as(u32, @intCast(slot))))).* = .fromUid(disc.uid);
            if (team_idx == 0) {
                template_discs[tmpl_count] = disc;
                tmpl_count += 1;
            }
        }
    }
    for (0..464) |i| {
        var disc = template_discs[i % 6];
        disc.uid = @fromBackingInt(next_disc_uid);
        next_disc_uid += 1;
        disc.locked = (i < 114);
        disc.trashed = (i >= 114 and i < 264);
        cleanup_player.equipment.appendAssumeCapacity(disc);
    }
    try cleanup_player.validate(&assets);
    const cleanup_preview = DiscCleanup.previewPlayer(&cleanup_player, .unequipped_unlocked);
    if (cleanup_preview.total != 500 or cleanup_preview.delete_count != 350) return error.UnexpectedCleanupFixture;
    const baseline_discs = try gpa.dupe(Player.Equipment, cleanup_player.equipment.items);
    defer gpa.free(baseline_discs);

    // Build realistic graduated Store.Account and serialized .pyrois frame.
    const salt: [16]u8 = @splat(0x5a);
    const pw_hash: [32]u8 = @splat(0xa5);
    const token: [64]u8 = @splat('f');
    const account: Store.Account = .{
        .id = 1,
        .name = "bench_proxy",
        .salt = &salt,
        .password_hash = &pw_hash,
        .token = &token,
        .player = graduated,
    };
    try Store.validateAccountData(&account, 1, &assets, null);

    const saved_payload = try pb.encodeAlloc(.stable, gpa, account);
    defer gpa.free(saved_payload);
    const saved_frame = try gpa.alloc(u8, Store.header_size + saved_payload.len);
    defer gpa.free(saved_frame);
    @memcpy(saved_frame[0..8], Store.magic);
    std.mem.writeInt(u32, saved_frame[8..12], Store.schema_version, .little);
    std.mem.writeInt(u32, saved_frame[12..16], @intCast(saved_payload.len), .little);
    @memcpy(saved_frame[Store.header_size..], saved_payload);

    std.debug.print(
        "Pyrois core offline hotpaths (ReleaseFast, QPC freq={d} Hz)\n" ++
            "Fixtures: templates.bin={d} B (43 tables), loadout=6 avatars/6 weapons/36 discs, " ++
            "cleanup=500 discs ({d} deleted), graduated save={d} B\n\n",
        .{ freq, aligned_bin.len, cleanup_preview.delete_count, saved_frame.len },
    );

    var counting: CountingAllocator = .{ .child = gpa };
    const ca = counting.allocator();

    // 1. TemplateBin.decodeAllTables
    {
        const warmup: usize = 10;
        const rounds: usize = 200;
        for (0..warmup) |_| std.mem.doNotOptimizeAway(try benchDecodeAllTables(gpa, aligned_bin));
        counting.reset();
        const t0 = try qpcNow();
        var chk: u64 = 0;
        for (0..rounds) |_| chk +%= try benchDecodeAllTables(ca, aligned_bin);
        const t1 = try qpcNow();
        printRow("template_bin.decode_all_tables", rounds, t1 - t0, freq, counting.allocs, counting.bytes, chk);
    }

    // 2. TemplateBin.loadGuiCatalog (from templates.bin on disk in %TEMP%)
    {
        const warmup: usize = 10;
        const rounds: usize = 200;
        for (0..warmup) |_| std.mem.doNotOptimizeAway(try benchLoadGuiCatalog(gpa, io, bin_dir));
        counting.reset();
        const t0 = try qpcNow();
        var chk: u64 = 0;
        for (0..rounds) |_| chk +%= try benchLoadGuiCatalog(ca, io, bin_dir);
        const t1 = try qpcNow();
        printRow("template_bin.load_gui_catalog", rounds, t1 - t0, freq, counting.allocs, counting.bytes, chk);
    }

    // 3a. Loadout.plan (6-avatar spec against full graduated 66-weapon / 396-disc player)
    {
        const warmup: usize = 50;
        const rounds: usize = 2_000;
        for (0..warmup) |_| std.mem.doNotOptimizeAway(try benchLoadoutPlan(gpa, &graduated, &assets, team_spec));
        counting.reset();
        const t0 = try qpcNow();
        var chk: u64 = 0;
        for (0..rounds) |_| chk +%= try benchLoadoutPlan(ca, &graduated, &assets, team_spec);
        const t1 = try qpcNow();
        printRow("loadout.plan_6av_396inv", rounds, t1 - t0, freq, counting.allocs, counting.bytes, chk);
    }

    // 3b. Loadout.apply (fresh create of 6 weapons + 36 discs)
    {
        var fresh_player = try Player.initNew(gpa, &assets, @fromBackingInt(@as(u32, 3)));
        defer fresh_player.deinit(gpa);
        const warmup: usize = 20;
        const rounds: usize = 1_000;
        for (0..warmup) |_| {
            clearPlayerGear(gpa, &fresh_player);
            std.mem.doNotOptimizeAway(try benchLoadoutApply(gpa, gpa, &assets, &fresh_player, team_spec));
        }
        counting.reset();
        var total_ticks: i64 = 0;
        var chk: u64 = 0;
        for (0..rounds) |_| {
            clearPlayerGear(gpa, &fresh_player);
            const t0 = try qpcNow();
            chk +%= try benchLoadoutApply(ca, ca, &assets, &fresh_player, team_spec);
            const t1 = try qpcNow();
            total_ticks += t1 - t0;
        }
        printRow("loadout.apply_create_6av", rounds, total_ticks, freq, counting.allocs, counting.bytes, chk);
        // Keep fresh_player equipped for 3c idempotent no-op benchmark.

        // 3c. Loadout.apply (idempotent no-op when all 42 items already match)
        const noop_warmup: usize = 50;
        const noop_rounds: usize = 2_000;
        for (0..noop_warmup) |_| {
            std.mem.doNotOptimizeAway(try benchLoadoutApply(gpa, gpa, &assets, &fresh_player, team_spec));
        }
        counting.reset();
        const nt0 = try qpcNow();
        var nchk: u64 = 0;
        for (0..noop_rounds) |_| {
            nchk +%= try benchLoadoutApply(ca, ca, &assets, &fresh_player, team_spec);
        }
        const nt1 = try qpcNow();
        printRow("loadout.apply_noop_6av", noop_rounds, nt1 - nt0, freq, counting.allocs, counting.bytes, nchk);
    }

    // 4a. DiscCleanup.previewPlayer (500-disc mixed inventory, zero allocations)
    {
        const warmup: usize = 1_000;
        const rounds: usize = 50_000;
        for (0..warmup) |_| std.mem.doNotOptimizeAway(benchDiscCleanupPreview(&cleanup_player, .unequipped_unlocked));
        counting.reset();
        const t0 = try qpcNow();
        var chk: u64 = 0;
        for (0..rounds) |_| chk +%= benchDiscCleanupPreview(&cleanup_player, .unequipped_unlocked);
        const t1 = try qpcNow();
        printRow("disc_cleanup.preview_500", rounds, t1 - t0, freq, counting.allocs, counting.bytes, chk);
    }

    // 4b. DiscCleanup.apply (500-disc mixed inventory -> 350 deleted across 2 sync batches)
    {
        const warmup: usize = 20;
        const rounds: usize = 2_000;
        for (0..warmup) |_| {
            cleanup_player.equipment.items.len = baseline_discs.len;
            @memcpy(cleanup_player.equipment.items, baseline_discs);
            std.mem.doNotOptimizeAway(try benchDiscCleanupApply(gpa, gpa, &assets, &cleanup_player, .unequipped_unlocked));
        }
        counting.reset();
        var total_ticks: i64 = 0;
        var chk: u64 = 0;
        for (0..rounds) |_| {
            cleanup_player.equipment.items.len = baseline_discs.len;
            @memcpy(cleanup_player.equipment.items, baseline_discs);
            const t0 = try qpcNow();
            chk +%= try benchDiscCleanupApply(ca, gpa, &assets, &cleanup_player, .unequipped_unlocked);
            const t1 = try qpcNow();
            total_ticks += t1 - t0;
        }
        printRow("disc_cleanup.apply_500_del350", rounds, total_ticks, freq, counting.allocs, counting.bytes, chk);
    }

    // 5a. Store account encode (protobuf stable wire + 16-byte header)
    {
        const warmup: usize = 20;
        const rounds: usize = 500;
        for (0..warmup) |_| std.mem.doNotOptimizeAway(try benchStoreEncode(gpa, account));
        counting.reset();
        const t0 = try qpcNow();
        var chk: u64 = 0;
        for (0..rounds) |_| chk +%= try benchStoreEncode(ca, account);
        const t1 = try qpcNow();
        printRow("store.account_encode", rounds, t1 - t0, freq, counting.allocs, counting.bytes, chk);
    }

    // 5b. Store.decodeRecord (header check + protobuf decode + full Player.validate)
    {
        const warmup: usize = 20;
        const rounds: usize = 500;
        for (0..warmup) |_| std.mem.doNotOptimizeAway(try benchStoreDecode(gpa, saved_frame, &assets));
        counting.reset();
        const t0 = try qpcNow();
        var chk: u64 = 0;
        for (0..rounds) |_| chk +%= try benchStoreDecode(ca, saved_frame, &assets);
        const t1 = try qpcNow();
        printRow("store.decode_record", rounds, t1 - t0, freq, counting.allocs, counting.bytes, chk);
    }
}
