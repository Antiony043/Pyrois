// SPDX-License-Identifier: AGPL-3.0-only

//! Zero-draw pure Zig state controller for named `.zon` team loadouts.
//! Integrates `game.LoadoutLibrary` and `game.Loadout.planFromView`, supporting
//! preset search, read-only diff preview, selecting 1-6 account avatars to export
//! a new team preset, and saving a battle loadout snapshot directly into the library.

const std = @import("std");
const core = @import("phaethon");
const game = @import("game");
const i18n = @import("i18n.zig");

const State = @This();
const Assets = game.Assets;
const Loadout = game.Loadout;
const LoadoutLibrary = game.LoadoutLibrary;

pub const SamplePreset = struct {
    name_zh: [:0]const u8,
    name_en: [:0]const u8,
    spec: Loadout.Spec,
};

const miyabi_discs = [_]Loadout.DiscSpec{
    .{ .slot = 1, .id = 32741, .level = 15, .star = 5, .properties = &.{ .{ .key = 11103, .base_value = 550, .add_value = 1 }, .{ .key = 20103, .base_value = 240, .add_value = 4 }, .{ .key = 21103, .base_value = 480, .add_value = 2 }, .{ .key = 12102, .base_value = 300, .add_value = 1 } } },
    .{ .slot = 2, .id = 32742, .level = 15, .star = 5, .properties = &.{ .{ .key = 12103, .base_value = 79, .add_value = 1 }, .{ .key = 20103, .base_value = 240, .add_value = 3 }, .{ .key = 21103, .base_value = 480, .add_value = 3 }, .{ .key = 12102, .base_value = 300, .add_value = 1 } } },
    .{ .slot = 3, .id = 32743, .level = 15, .star = 5, .properties = &.{ .{ .key = 13103, .base_value = 46, .add_value = 1 }, .{ .key = 21103, .base_value = 480, .add_value = 4 }, .{ .key = 20103, .base_value = 240, .add_value = 2 }, .{ .key = 12102, .base_value = 300, .add_value = 1 } } },
    .{ .slot = 4, .id = 32744, .level = 15, .star = 5, .properties = &.{ .{ .key = 21103, .base_value = 1200, .add_value = 1 }, .{ .key = 20103, .base_value = 240, .add_value = 4 }, .{ .key = 12102, .base_value = 300, .add_value = 2 }, .{ .key = 23203, .base_value = 9, .add_value = 1 } } },
    .{ .slot = 5, .id = 31045, .level = 15, .star = 5, .properties = &.{ .{ .key = 31703, .base_value = 750, .add_value = 1 }, .{ .key = 20103, .base_value = 240, .add_value = 3 }, .{ .key = 21103, .base_value = 480, .add_value = 3 }, .{ .key = 12102, .base_value = 300, .add_value = 1 } } },
    .{ .slot = 6, .id = 31046, .level = 15, .star = 5, .properties = &.{ .{ .key = 12102, .base_value = 750, .add_value = 1 }, .{ .key = 20103, .base_value = 240, .add_value = 3 }, .{ .key = 21103, .base_value = 480, .add_value = 3 }, .{ .key = 23203, .base_value = 9, .add_value = 1 } } },
};

const yanagi_discs = [_]Loadout.DiscSpec{
    .{ .slot = 1, .id = 31841, .level = 15, .star = 5, .properties = &.{ .{ .key = 11103, .base_value = 550, .add_value = 1 }, .{ .key = 31203, .base_value = 9, .add_value = 4 }, .{ .key = 12102, .base_value = 300, .add_value = 2 }, .{ .key = 23203, .base_value = 9, .add_value = 1 } } },
    .{ .slot = 2, .id = 31842, .level = 15, .star = 5, .properties = &.{ .{ .key = 12103, .base_value = 79, .add_value = 1 }, .{ .key = 31203, .base_value = 9, .add_value = 4 }, .{ .key = 12102, .base_value = 300, .add_value = 2 }, .{ .key = 23203, .base_value = 9, .add_value = 1 } } },
    .{ .slot = 3, .id = 31843, .level = 15, .star = 5, .properties = &.{ .{ .key = 13103, .base_value = 46, .add_value = 1 }, .{ .key = 31203, .base_value = 9, .add_value = 3 }, .{ .key = 12102, .base_value = 300, .add_value = 3 }, .{ .key = 23203, .base_value = 9, .add_value = 1 } } },
    .{ .slot = 4, .id = 31844, .level = 15, .star = 5, .properties = &.{ .{ .key = 31203, .base_value = 23, .add_value = 1 }, .{ .key = 12102, .base_value = 300, .add_value = 4 }, .{ .key = 23203, .base_value = 9, .add_value = 2 }, .{ .key = 12103, .base_value = 19, .add_value = 1 } } },
    .{ .slot = 5, .id = 31145, .level = 15, .star = 5, .properties = &.{ .{ .key = 31803, .base_value = 750, .add_value = 1 }, .{ .key = 31203, .base_value = 9, .add_value = 4 }, .{ .key = 12102, .base_value = 300, .add_value = 2 }, .{ .key = 23203, .base_value = 9, .add_value = 1 } } },
    .{ .slot = 6, .id = 31146, .level = 15, .star = 5, .properties = &.{ .{ .key = 31402, .base_value = 750, .add_value = 1 }, .{ .key = 31203, .base_value = 9, .add_value = 4 }, .{ .key = 12102, .base_value = 300, .add_value = 2 }, .{ .key = 23203, .base_value = 9, .add_value = 1 } } },
};

const astra_discs = [_]Loadout.DiscSpec{
    .{ .slot = 1, .id = 32841, .level = 15, .star = 5, .properties = &.{ .{ .key = 11103, .base_value = 550, .add_value = 1 }, .{ .key = 12102, .base_value = 300, .add_value = 4 }, .{ .key = 12103, .base_value = 19, .add_value = 2 } } },
    .{ .slot = 2, .id = 32842, .level = 15, .star = 5, .properties = &.{ .{ .key = 12103, .base_value = 79, .add_value = 1 }, .{ .key = 12102, .base_value = 300, .add_value = 4 }, .{ .key = 20103, .base_value = 240, .add_value = 2 } } },
    .{ .slot = 3, .id = 32843, .level = 15, .star = 5, .properties = &.{ .{ .key = 13103, .base_value = 46, .add_value = 1 }, .{ .key = 12102, .base_value = 300, .add_value = 4 }, .{ .key = 12103, .base_value = 19, .add_value = 2 } } },
    .{ .slot = 4, .id = 32844, .level = 15, .star = 5, .properties = &.{ .{ .key = 12102, .base_value = 750, .add_value = 1 }, .{ .key = 12103, .base_value = 19, .add_value = 4 }, .{ .key = 20103, .base_value = 240, .add_value = 2 } } },
    .{ .slot = 5, .id = 32245, .level = 15, .star = 5, .properties = &.{ .{ .key = 12102, .base_value = 750, .add_value = 1 }, .{ .key = 12103, .base_value = 19, .add_value = 4 }, .{ .key = 21103, .base_value = 480, .add_value = 2 } } },
    .{ .slot = 6, .id = 32246, .level = 15, .star = 5, .properties = &.{ .{ .key = 30502, .base_value = 1500, .add_value = 1 }, .{ .key = 12102, .base_value = 300, .add_value = 4 }, .{ .key = 12103, .base_value = 19, .add_value = 2 } } },
};

const burnice_discs = [_]Loadout.DiscSpec{
    .{ .slot = 1, .id = 31841, .level = 15, .star = 5, .properties = &.{ .{ .key = 11103, .base_value = 550, .add_value = 1 }, .{ .key = 31203, .base_value = 9, .add_value = 4 }, .{ .key = 12102, .base_value = 300, .add_value = 2 } } },
    .{ .slot = 2, .id = 31842, .level = 15, .star = 5, .properties = &.{ .{ .key = 12103, .base_value = 79, .add_value = 1 }, .{ .key = 31203, .base_value = 9, .add_value = 4 }, .{ .key = 12102, .base_value = 300, .add_value = 2 } } },
    .{ .slot = 3, .id = 31843, .level = 15, .star = 5, .properties = &.{ .{ .key = 13103, .base_value = 46, .add_value = 1 }, .{ .key = 31203, .base_value = 9, .add_value = 3 }, .{ .key = 12102, .base_value = 300, .add_value = 3 } } },
    .{ .slot = 4, .id = 31844, .level = 15, .star = 5, .properties = &.{ .{ .key = 31203, .base_value = 23, .add_value = 1 }, .{ .key = 12102, .base_value = 300, .add_value = 4 }, .{ .key = 12103, .base_value = 19, .add_value = 2 } } },
    .{ .slot = 5, .id = 31145, .level = 15, .star = 5, .properties = &.{ .{ .key = 31603, .base_value = 750, .add_value = 1 }, .{ .key = 31203, .base_value = 9, .add_value = 4 }, .{ .key = 12102, .base_value = 300, .add_value = 2 } } },
    .{ .slot = 6, .id = 31146, .level = 15, .star = 5, .properties = &.{ .{ .key = 31402, .base_value = 750, .add_value = 1 }, .{ .key = 31203, .base_value = 9, .add_value = 4 }, .{ .key = 12102, .base_value = 300, .add_value = 2 } } },
};

const sample_frost_avatars = [_]Loadout.AvatarSpec{
    .{ .id = 1091, .weapon = .{ .id = 14109, .level = 60, .star = 5, .refine = 1 }, .discs = &miyabi_discs },
    .{ .id = 1221, .weapon = .{ .id = 14122, .level = 60, .star = 5, .refine = 1 }, .discs = &yanagi_discs },
    .{ .id = 1311, .weapon = .{ .id = 14131, .level = 60, .star = 5, .refine = 1 }, .discs = &astra_discs },
};

const sample_disorder_avatars = [_]Loadout.AvatarSpec{
    .{ .id = 1221, .weapon = .{ .id = 14122, .level = 60, .star = 5, .refine = 1 }, .discs = &yanagi_discs },
    .{ .id = 1171, .weapon = .{ .id = 14117, .level = 60, .star = 5, .refine = 1 }, .discs = &burnice_discs },
    .{ .id = 1311, .weapon = .{ .id = 14131, .level = 60, .star = 5, .refine = 1 }, .discs = &astra_discs },
};

const built_in_samples = [_]SamplePreset{
    .{
        .name_zh = "星见雅 · 霜裂异常队",
        .name_en = "Miyabi · Frost Anomaly",
        .spec = .{ .version = 1, .avatars = &sample_frost_avatars },
    },
    .{
        .name_zh = "月城柳 · 灼电紊乱队",
        .name_en = "Yanagi · Shock-Burn Disorder",
        .spec = .{ .version = 1, .avatars = &sample_disorder_avatars },
    },
};

/// Built-in read-only sample presets shown only when the user's `loadouts/` folder is empty.
pub fn samplePresets() []const SamplePreset {
    return &built_in_samples;
}

pub const DiffSummary = struct {
    counts: Loadout.PlanCounts = .{},
    create_weapons: usize = 0,
    create_discs: usize = 0,
    avatar_count: usize = 0,
    weapon_count: usize = 0,
    disc_count: usize = 0,
    ready_to_apply: bool = false,
    no_changes: bool = false,
    plan_error: ?anyerror = null,
};

pub const ApplyPayload = struct {
    uid: u32,
    source: []const u8,
};

pub const CreateDraft = struct {
    name: [LoadoutLibrary.max_name_bytes + 2:0]u8 = @splat(0),
    selected_avatars: [Loadout.max_avatars]u32 = @splat(0),
    selected_count: usize = 0,

    pub fn reset(self: *CreateDraft) void {
        self.name = @splat(0);
        self.selected_avatars = @splat(0);
        self.selected_count = 0;
    }

    pub fn setName(self: *CreateDraft, input: []const u8) void {
        _ = i18n.bufPrintTruncateZ(&self.name, "{s}", .{input});
    }

    pub fn nameSlice(self: *const CreateDraft) []const u8 {
        return std.mem.sliceTo(&self.name, 0);
    }

    pub fn nameError(self: *const CreateDraft) ?LoadoutLibrary.NameError {
        LoadoutLibrary.validateName(self.nameSlice()) catch |err| return err;
        return null;
    }

    pub fn selectedSlice(self: *const CreateDraft) []const u32 {
        return self.selected_avatars[0..self.selected_count];
    }

    pub fn isSelected(self: *const CreateDraft, avatar_id: u32) bool {
        return std.mem.findScalar(u32, self.selectedSlice(), avatar_id) != null;
    }

    /// Toggles `avatar_id` in the 1-6 avatar creation list. Returns `true` if now selected.
    pub fn toggleAvatar(
        self: *CreateDraft,
        view: *const core.PlayerView,
        avatar_id: u32,
    ) error{ AvatarNotOwned, TooManyAvatars }!bool {
        if (std.mem.findScalar(u32, self.selectedSlice(), avatar_id)) |idx| {
            var pos = idx;
            while (pos + 1 < self.selected_count) : (pos += 1) {
                self.selected_avatars[pos] = self.selected_avatars[pos + 1];
            }
            self.selected_count -= 1;
            self.selected_avatars[self.selected_count] = 0;
            return false;
        }
        if (!viewOwnsAvatar(view, avatar_id)) return error.AvatarNotOwned;
        if (self.selected_count >= Loadout.max_avatars) return error.TooManyAvatars;
        self.selected_avatars[self.selected_count] = avatar_id;
        self.selected_count += 1;
        return true;
    }

    /// Drops any avatar IDs no longer owned after switching or refreshing accounts.
    pub fn pruneAgainstView(self: *CreateDraft, maybe_view: ?*const core.PlayerView) void {
        const view = maybe_view orelse {
            self.selected_count = 0;
            self.selected_avatars = @splat(0);
            return;
        };
        var write_idx: usize = 0;
        for (self.selectedSlice()) |id| {
            if (viewOwnsAvatar(view, id)) {
                self.selected_avatars[write_idx] = id;
                write_idx += 1;
            }
        }
        for (write_idx..Loadout.max_avatars) |i| self.selected_avatars[i] = 0;
        self.selected_count = write_idx;
    }

    pub fn validate(self: *const CreateDraft) (LoadoutLibrary.NameError || error{NoAvatarsSelected})!void {
        try LoadoutLibrary.validateName(self.nameSlice());
        if (self.selected_count == 0) return error.NoAvatarsSelected;
    }

    pub fn canSave(self: *const CreateDraft) bool {
        self.validate() catch return false;
        return true;
    }
};

library: LoadoutLibrary.List = .{},
filtered: std.ArrayList(usize) = .empty,
search: [96:0]u8 = @splat(0),
selected_name: [LoadoutLibrary.max_name_bytes + 1:0]u8 = @splat(0),
selected_source: ?[]u8 = null,
preview_arena: std.heap.ArenaAllocator,
selected_spec: ?Loadout.Spec = null,
load_error: ?anyerror = null,
diff: DiffSummary = .{},
create_draft: CreateDraft = .{},

pub fn init(allocator: std.mem.Allocator) State {
    return .{
        .preview_arena = .init(allocator),
    };
}

pub fn deinit(self: *State, allocator: std.mem.Allocator) void {
    self.clearSelectedPreview(allocator);
    self.preview_arena.deinit();
    self.filtered.deinit(allocator);
    self.library.deinit(allocator);
    self.selected_name = @splat(0);
    self.search = @splat(0);
    self.create_draft.reset();
}

pub fn refreshLibrary(self: *State, allocator: std.mem.Allocator, io: std.Io, dir_path: []const u8) !void {
    var next = try LoadoutLibrary.list(allocator, io, dir_path);
    errdefer next.deinit(allocator);
    try self.filtered.ensureTotalCapacity(allocator, next.names.len);

    const prev_name = self.selectedName();
    var preserved = false;
    if (prev_name) |wanted| {
        for (next.names) |candidate| {
            if (std.mem.eql(u8, candidate, wanted)) {
                preserved = true;
                break;
            }
        }
    }

    self.library.deinit(allocator);
    self.library = next;
    if (!preserved) {
        self.selected_name[0] = 0;
        self.clearSelectedPreview(allocator);
    }
    self.rebuildFilterAssumeCapacity();
}

pub fn setSearch(self: *State, allocator: std.mem.Allocator, query: []const u8) !void {
    _ = i18n.bufPrintTruncateZ(&self.search, "{s}", .{query});
    try self.rebuildFilter(allocator);
}

pub fn searchSlice(self: *const State) []const u8 {
    return std.mem.sliceTo(&self.search, 0);
}

pub fn filteredIndices(self: *const State) []const usize {
    return self.filtered.items;
}

pub fn nameAt(self: *const State, index: usize) []const u8 {
    return self.library.names[index];
}

pub fn selectedName(self: *const State) ?[]const u8 {
    const s = std.mem.sliceTo(&self.selected_name, 0);
    return if (s.len != 0) s else null;
}

/// Loads `<dir_path>/<name>.zon` into read-only preview state and computes the diff summary
/// against `view` and `assets` when both are available. Invalid ZON files record `load_error`
/// without throwing out of the UI selection path (allocation errors still propagate).
pub fn selectPreset(
    self: *State,
    allocator: std.mem.Allocator,
    io: std.Io,
    dir_path: []const u8,
    name: []const u8,
    view: ?*const core.PlayerView,
    assets: ?*const Assets,
) !void {
    try LoadoutLibrary.validateName(name);
    self.clearSelectedPreview(allocator);
    _ = i18n.bufPrintTruncateZ(&self.selected_name, "{s}", .{name});
    errdefer {
        _ = self.preview_arena.reset(.free_all);
        self.selected_name[0] = 0;
    }

    const source = LoadoutLibrary.readSource(allocator, io, dir_path, name) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {
            self.load_error = err;
            return;
        },
    };
    errdefer allocator.free(source);

    const spec = Loadout.parse(allocator, self.preview_arena.allocator(), source) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {
            allocator.free(source);
            _ = self.preview_arena.reset(.free_all);
            self.load_error = err;
            return;
        },
    };
    const next_diff = try computeDiff(allocator, spec, view, assets);
    // Point of no return: transfer ownership without risking errdefer double-free.
    self.selected_source = source;
    self.selected_spec = spec;
    self.load_error = null;
    self.diff = next_diff;
}

pub fn clearSelection(self: *State, allocator: std.mem.Allocator) void {
    self.selected_name[0] = 0;
    self.clearSelectedPreview(allocator);
}

pub fn recomputeDiff(
    self: *State,
    allocator: std.mem.Allocator,
    maybe_view: ?*const core.PlayerView,
    maybe_assets: ?*const Assets,
) !void {
    const spec = self.selected_spec orelse {
        self.diff = .{};
        return;
    };
    self.diff = try computeDiff(allocator, spec, maybe_view, maybe_assets);
}

fn computeDiff(
    allocator: std.mem.Allocator,
    spec: Loadout.Spec,
    maybe_view: ?*const core.PlayerView,
    maybe_assets: ?*const Assets,
) !DiffSummary {
    var summary: DiffSummary = .{
        .avatar_count = spec.avatars.len,
    };
    for (spec.avatars) |av| {
        if (av.weapon != null) summary.weapon_count += 1;
        summary.disc_count += av.discs.len;
    }

    const view = maybe_view orelse return summary;
    const assets = maybe_assets orelse return summary;

    var plan_arena: std.heap.ArenaAllocator = .init(allocator);
    defer plan_arena.deinit();

    const planned = Loadout.planFromView(plan_arena.allocator(), view, assets, spec) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {
            summary.plan_error = err;
            summary.ready_to_apply = false;
            return summary;
        },
    };
    summary.counts = planned.counts;
    summary.create_weapons = planned.create_weapons;
    summary.create_discs = planned.create_discs;
    summary.no_changes = planned.counts.reused == 0 and planned.counts.created == 0 and planned.counts.unequipped == 0;
    summary.ready_to_apply = true;
    return summary;
}

pub fn selectPresetWithHost(
    self: *State,
    allocator: std.mem.Allocator,
    io: std.Io,
    dir_path: []const u8,
    name: []const u8,
    host: *core.Host,
    maybe_view: ?*const core.PlayerView,
) !void {
    try LoadoutLibrary.validateName(name);
    self.clearSelectedPreview(allocator);
    _ = i18n.bufPrintTruncateZ(&self.selected_name, "{s}", .{name});
    errdefer {
        _ = self.preview_arena.reset(.free_all);
        self.selected_name[0] = 0;
    }

    const source = LoadoutLibrary.readSource(allocator, io, dir_path, name) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {
            self.load_error = err;
            return;
        },
    };
    errdefer allocator.free(source);

    const spec = Loadout.parse(allocator, self.preview_arena.allocator(), source) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {
            allocator.free(source);
            _ = self.preview_arena.reset(.free_all);
            self.load_error = err;
            return;
        },
    };
    const next_diff = try computeDiffWithHost(allocator, spec, host, maybe_view);
    self.selected_source = source;
    self.selected_spec = spec;
    self.load_error = null;
    self.diff = next_diff;
}

pub fn recomputeDiffWithHost(
    self: *State,
    allocator: std.mem.Allocator,
    host: *core.Host,
    maybe_view: ?*const core.PlayerView,
) !void {
    const spec = self.selected_spec orelse {
        self.diff = .{};
        return;
    };
    self.diff = try computeDiffWithHost(allocator, spec, host, maybe_view);
}

fn computeDiffWithHost(
    allocator: std.mem.Allocator,
    spec: Loadout.Spec,
    host: *core.Host,
    maybe_view: ?*const core.PlayerView,
) !DiffSummary {
    var summary: DiffSummary = .{
        .avatar_count = spec.avatars.len,
    };
    for (spec.avatars) |av| {
        if (av.weapon != null) summary.weapon_count += 1;
        summary.disc_count += av.discs.len;
    }

    const view = maybe_view orelse return summary;
    const planned = host.planLoadoutFromView(allocator, view, spec) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => {
            summary.plan_error = err;
            summary.ready_to_apply = false;
            return summary;
        },
    } orelse return summary;

    summary.counts = planned.counts;
    summary.create_weapons = planned.create_weapons;
    summary.create_discs = planned.create_discs;
    summary.no_changes = planned.counts.reused == 0 and planned.counts.created == 0 and planned.counts.unequipped == 0;
    summary.ready_to_apply = true;
    return summary;
}

pub fn exportTeamWithHost(
    self: *State,
    allocator: std.mem.Allocator,
    io: std.Io,
    dir_path: []const u8,
    host: *core.Host,
    view: *const core.PlayerView,
) !void {
    try self.create_draft.validate();
    const name = self.create_draft.nameSlice();

    var export_arena: std.heap.ArenaAllocator = .init(allocator);
    defer export_arena.deinit();
    const spec = try Loadout.exportFromView(export_arena.allocator(), view, self.create_draft.selectedSlice());
    try LoadoutLibrary.writeSpec(allocator, io, dir_path, name, spec);

    var saved_name_buf: [LoadoutLibrary.max_name_bytes + 1:0]u8 = @splat(0);
    const saved_name = i18n.bufPrintTruncateZ(&saved_name_buf, "{s}", .{name});
    try self.refreshLibrary(allocator, io, dir_path);
    try self.selectPresetWithHost(allocator, io, dir_path, saved_name, host, view);
}

pub fn saveFromBattleSnapshotWithHost(
    self: *State,
    allocator: std.mem.Allocator,
    io: std.Io,
    dir_path: []const u8,
    name: []const u8,
    snapshot: *const Loadout.BattleLoadoutSnapshot,
    host: *core.Host,
    view: ?*const core.PlayerView,
) !void {
    try LoadoutLibrary.validateName(name);
    if (snapshot.avatar_count == 0) return error.EmptyBattleLoadout;

    const zon_bytes = try formatZon(allocator, snapshot);
    defer allocator.free(zon_bytes);
    try LoadoutLibrary.writeSource(allocator, io, dir_path, name, zon_bytes);

    try self.refreshLibrary(allocator, io, dir_path);
    try self.selectPresetWithHost(allocator, io, dir_path, name, host, view);
}

pub fn buildApplyPayload(self: *const State, uid: u32) error{ InvalidUid, NoPresetSelected, PresetNotApplicable }!ApplyPayload {
    if (uid == 0) return error.InvalidUid;
    const source = self.selected_source orelse return error.NoPresetSelected;
    if (!self.diff.ready_to_apply) return error.PresetNotApplicable;
    return .{ .uid = uid, .source = source };
}

/// Validates the 1-6 selected avatars and filename in `create_draft`, exports their
/// current gear from `view` to `<dir_path>/<name>.zon`, refreshes the library, and selects it.
pub fn exportTeam(
    self: *State,
    allocator: std.mem.Allocator,
    io: std.Io,
    dir_path: []const u8,
    view: *const core.PlayerView,
    assets: ?*const Assets,
) !void {
    try self.create_draft.validate();
    const name = self.create_draft.nameSlice();

    var export_arena: std.heap.ArenaAllocator = .init(allocator);
    defer export_arena.deinit();
    const spec = try Loadout.exportFromView(export_arena.allocator(), view, self.create_draft.selectedSlice());
    try LoadoutLibrary.writeSpec(allocator, io, dir_path, name, spec);

    var saved_name_buf: [LoadoutLibrary.max_name_bytes + 1:0]u8 = @splat(0);
    const saved_name = i18n.bufPrintTruncateZ(&saved_name_buf, "{s}", .{name});
    try self.refreshLibrary(allocator, io, dir_path);
    try self.selectPreset(allocator, io, dir_path, saved_name, view, assets);
}

/// Saves a captured battle loadout snapshot directly into `<dir_path>/<name>.zon`,
/// refreshes the library, and selects the newly saved preset.
pub fn saveFromBattleSnapshot(
    self: *State,
    allocator: std.mem.Allocator,
    io: std.Io,
    dir_path: []const u8,
    name: []const u8,
    snapshot: *const Loadout.BattleLoadoutSnapshot,
    view: ?*const core.PlayerView,
    assets: ?*const Assets,
) !void {
    try LoadoutLibrary.validateName(name);
    if (snapshot.avatar_count == 0) return error.EmptyBattleLoadout;

    const zon_bytes = try formatZon(allocator, snapshot);
    defer allocator.free(zon_bytes);
    try LoadoutLibrary.writeSource(allocator, io, dir_path, name, zon_bytes);

    try self.refreshLibrary(allocator, io, dir_path);
    try self.selectPreset(allocator, io, dir_path, name, view, assets);
}

fn formatZon(allocator: std.mem.Allocator, snapshot: *const Loadout.BattleLoadoutSnapshot) ![]u8 {
    var zon_buf: std.Io.Writer.Allocating = .init(allocator);
    defer zon_buf.deinit();
    snapshot.stringifyZon(allocator, &zon_buf.writer) catch |err| switch (err) {
        error.WriteFailed => return error.OutOfMemory,
        else => return err,
    };
    return zon_buf.toOwnedSlice();
}

fn clearSelectedPreview(self: *State, allocator: std.mem.Allocator) void {
    if (self.selected_source) |src| allocator.free(src);
    self.selected_source = null;
    self.selected_spec = null;
    self.load_error = null;
    self.diff = .{};
    _ = self.preview_arena.reset(.free_all);
}

fn rebuildFilter(self: *State, allocator: std.mem.Allocator) !void {
    try self.filtered.ensureTotalCapacity(allocator, self.library.names.len);
    self.rebuildFilterAssumeCapacity();
}

fn rebuildFilterAssumeCapacity(self: *State) void {
    self.filtered.clearRetainingCapacity();
    const query = std.mem.trim(u8, self.searchSlice(), " \t\r\n");
    for (self.library.names, 0..) |name, i| {
        if (query.len == 0 or std.ascii.findIgnoreCase(name, query) != null) {
            self.filtered.appendAssumeCapacity(i);
        }
    }
}

fn viewOwnsAvatar(view: *const core.PlayerView, avatar_id: u32) bool {
    for (view.avatars) |av| {
        if (@backingInt(av.id) == avatar_id) return true;
    }
    return false;
}

test "loadout state integrates library search, read-only diff summary, team preset export, and battle snapshot save" {
    const a = std.testing.allocator;
    const io = std.testing.io;

    var asset_dir = try std.Io.Dir.cwd().openDir(io, "assets/phlegon", .{});
    defer asset_dir.close(io);
    var assets = try Assets.load(a, io, asset_dir);
    defer assets.deinit();

    var player = try game.Player.initNew(a, &assets, @fromBackingInt(@as(u32, 42)));
    defer player.deinit(a);

    // Equip avatar 1011 with weapon 14001 and a valid slot-1 disc so exportTeam captures rich gear.
    var arena_state: std.heap.ArenaAllocator = .init(a);
    defer arena_state.deinit();
    var dirty = false;
    const seed_spec: Loadout.Spec = .{ .avatars = &.{.{
        .id = 1011,
        .weapon = .{ .id = 14001, .level = 60, .star = 5, .refine = 5 },
        .discs = &.{.{
            .slot = 1,
            .id = 31041,
            .level = 15,
            .star = 5,
            .properties = &.{
                .{ .key = 11103, .base_value = 550, .add_value = 1 },
                .{ .key = 20103, .base_value = 240, .add_value = 3 },
            },
        }},
    }} };
    _ = try Loadout.apply(arena_state.allocator(), &assets, .{ .player = &player, .allocator = a, .needs_save = &dirty }, seed_spec);

    var view = try core.PlayerView.init(a, &player);
    defer view.deinit(a);

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);
    const lib_dir = try std.fs.path.join(a, &.{ root, "loadouts" });
    defer a.free(lib_dir);

    var state = State.init(a);
    defer state.deinit(a);

    // 1. Missing directory scans cleanly to empty library.
    try state.refreshLibrary(a, io, lib_dir);
    try std.testing.expectEqual(@as(usize, 0), state.filteredIndices().len);
    try std.testing.expectError(error.NoPresetSelected, state.buildApplyPayload(42));

    // 2. Create-from-team draft validation: empty name, reserved name, 0 avatars, unowned avatar, >6 avatars.
    try std.testing.expect(!state.create_draft.canSave());
    try std.testing.expectError(error.EmptyName, state.create_draft.validate());
    state.create_draft.setName("CON");
    try std.testing.expectEqual(@as(?LoadoutLibrary.NameError, error.ReservedDeviceName), state.create_draft.nameError());
    const over65: [LoadoutLibrary.max_name_bytes + 1]u8 = @splat('a');
    state.create_draft.setName(&over65);
    try std.testing.expectEqual(@as(?LoadoutLibrary.NameError, error.NameTooLong), state.create_draft.nameError());
    const exact64: [LoadoutLibrary.max_name_bytes]u8 = @splat('b');
    state.create_draft.setName(&exact64);
    try std.testing.expectEqual(@as(?LoadoutLibrary.NameError, null), state.create_draft.nameError());
    try std.testing.expectEqualStrings(&exact64, state.create_draft.nameSlice());
    state.create_draft.setName("alpha-team");
    try std.testing.expectError(error.NoAvatarsSelected, state.create_draft.validate());
    try std.testing.expectError(error.AvatarNotOwned, state.create_draft.toggleAvatar(&view, 999999));

    // Toggle up to 6 owned avatars -> 7th fails with TooManyAvatars.
    try std.testing.expect(view.avatars.len >= 7);
    for (view.avatars[0..Loadout.max_avatars]) |av| {
        try std.testing.expect(try state.create_draft.toggleAvatar(&view, @backingInt(av.id)));
    }
    try std.testing.expectError(error.TooManyAvatars, state.create_draft.toggleAvatar(&view, @backingInt(view.avatars[Loadout.max_avatars].id)));

    // Untoggle all and select 1011 + 1021 to export as a team preset.
    state.create_draft.reset();
    state.create_draft.setName("主队配装-1");
    try std.testing.expect(try state.create_draft.toggleAvatar(&view, 1011));
    try std.testing.expect(try state.create_draft.toggleAvatar(&view, 1021));
    try std.testing.expect(state.create_draft.canSave());

    try state.exportTeam(a, io, lib_dir, &view, &assets);
    try std.testing.expectEqualStrings("主队配装-1", state.selectedName().?);
    try std.testing.expect(state.diff.ready_to_apply);
    try std.testing.expect(state.diff.no_changes);
    try std.testing.expectEqual(@as(usize, 2), state.diff.avatar_count);
    try std.testing.expectEqual(@as(usize, 1), state.diff.weapon_count);
    try std.testing.expectEqual(@as(usize, 1), state.diff.disc_count);
    try std.testing.expectEqual(@as(usize, 2), state.diff.counts.kept);
    try std.testing.expectEqual(@as(usize, 0), state.diff.counts.created);
    const payload = try state.buildApplyPayload(42);
    try std.testing.expectEqual(@as(u32, 42), payload.uid);
    try std.testing.expect(payload.source.len > 0);
    try std.testing.expectError(error.InvalidUid, state.buildApplyPayload(0));

    // 3. Save from battle report snapshot into the library.
    const empty_snap: Loadout.BattleLoadoutSnapshot = .{};
    try std.testing.expectError(error.EmptyBattleLoadout, state.saveFromBattleSnapshot(a, io, lib_dir, "empty-run", &empty_snap, &view, &assets));
    const live_snap = Loadout.BattleLoadoutSnapshot.captureFromPlayer(&player, &.{1011});
    try std.testing.expectError(error.PathTraversal, state.saveFromBattleSnapshot(a, io, lib_dir, "..evil", &live_snap, &view, &assets));
    try state.saveFromBattleSnapshot(a, io, lib_dir, "BossRun-A", &live_snap, &view, &assets);
    try std.testing.expectEqualStrings("BossRun-A", state.selectedName().?);
    try std.testing.expect(state.diff.ready_to_apply);
    try std.testing.expect(state.diff.no_changes);

    // 4. Case-insensitive list search filters library cleanly.
    try state.setSearch(a, "bossrun");
    try std.testing.expectEqual(@as(usize, 1), state.filteredIndices().len);
    try std.testing.expectEqualStrings("BossRun-A", state.nameAt(state.filteredIndices()[0]));
    try state.setSearch(a, "");
    try std.testing.expectEqual(@as(usize, 2), state.filteredIndices().len);

    // 5. Diff summary reflects required creations against a fresh account without that gear.
    var fresh = try game.Player.initNew(a, &assets, @fromBackingInt(@as(u32, 99)));
    defer fresh.deinit(a);
    var fresh_view = try core.PlayerView.init(a, &fresh);
    defer fresh_view.deinit(a);
    try state.recomputeDiff(a, &fresh_view, &assets);
    try std.testing.expect(state.diff.ready_to_apply);
    try std.testing.expect(!state.diff.no_changes);
    try std.testing.expectEqual(@as(usize, 1), state.diff.counts.created);
    try std.testing.expectEqual(@as(usize, 1), state.diff.counts.reused);

    // 6. Corrupt preset file records load_error gracefully without crashing or allowing apply.
    try LoadoutLibrary.writeSource(a, io, lib_dir, "broken", "not valid zon\n");
    try state.refreshLibrary(a, io, lib_dir);
    try state.selectPreset(a, io, lib_dir, "broken", &view, &assets);
    try std.testing.expect(state.load_error != null);
    try std.testing.expect(!state.diff.ready_to_apply);
    try std.testing.expectError(error.NoPresetSelected, state.buildApplyPayload(42));

    // 7. Pruning create_draft removes avatars missing from a narrower view.
    var narrow_view: core.PlayerView = .{
        .uid = 100,
        .avatars = view.avatars[0..1],
        .weapons = &.{},
        .equipment = &.{},
    };
    state.create_draft.pruneAgainstView(&narrow_view);
    for (state.create_draft.selectedSlice()) |id| {
        try std.testing.expectEqual(@backingInt(narrow_view.avatars[0].id), id);
    }
    state.create_draft.pruneAgainstView(null);
    try std.testing.expectEqual(@as(usize, 0), state.create_draft.selected_count);
}

fn loadoutRefreshAndSelectWithFailures(
    allocator: std.mem.Allocator,
    lib_dir: []const u8,
    view: *const core.PlayerView,
    assets: *const Assets,
) !void {
    var state = State.init(allocator);
    defer state.deinit(allocator);
    try state.refreshLibrary(allocator, std.testing.io, lib_dir);
    state.selectPreset(allocator, std.testing.io, lib_dir, "oom-team", view, assets) catch |err| {
        try std.testing.expectEqual(error.OutOfMemory, err);
        // On OOM, selection must be fully rolled back (no dangling selected_name or unloaded preview).
        try std.testing.expect(state.selectedName() == null);
        try std.testing.expect(state.selected_source == null);
        try std.testing.expect(state.selected_spec == null);
        try std.testing.expect(state.load_error == null);
        return err;
    };
    try std.testing.expect(state.diff.ready_to_apply);
}

test "loadout state refreshLibrary and selectPreset leak or double-free zero memory across OOM" {
    const a = std.testing.allocator;
    const io = std.testing.io;

    var asset_dir = try std.Io.Dir.cwd().openDir(io, "assets/phlegon", .{});
    defer asset_dir.close(io);
    var assets = try Assets.load(a, io, asset_dir);
    defer assets.deinit();

    var player = try game.Player.initNew(a, &assets, @fromBackingInt(@as(u32, 77)));
    defer player.deinit(a);
    var view = try core.PlayerView.init(a, &player);
    defer view.deinit(a);

    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);
    const lib_dir = try std.fs.path.join(a, &.{ root, "loadouts" });
    defer a.free(lib_dir);

    const sample: Loadout.Spec = .{ .avatars = &.{.{
        .id = 1011,
        .weapon = .{ .id = 14001, .level = 60, .star = 5, .refine = 5 },
    }} };
    try LoadoutLibrary.writeSpec(a, io, lib_dir, "oom-team", sample);

    try std.testing.checkAllAllocationFailures(a, loadoutRefreshAndSelectWithFailures, .{ lib_dir, &view, &assets });
}

test "Host.planLoadoutFromView returns null when assets absent and computes counts when loaded" {
    const a = std.testing.allocator;
    const io = std.testing.io;

    var asset_dir = try std.Io.Dir.cwd().openDir(io, "assets/phlegon", .{});
    defer asset_dir.close(io);
    var assets = try Assets.load(a, io, asset_dir);
    defer assets.deinit();

    var player = try game.Player.initNew(a, &assets, @fromBackingInt(@as(u32, 88)));
    defer player.deinit(a);
    var view = try core.PlayerView.init(a, &player);
    defer view.deinit(a);

    const spec: Loadout.Spec = .{ .avatars = &.{.{
        .id = 1011,
        .weapon = .{ .id = 14001, .level = 60, .star = 5, .refine = 5 },
    }} };

    var host: core.Host = .{ .allocator = a, .io = io, .config_path = "unused" };
    try std.testing.expectEqual(@as(?core.Host.LoadoutPlanSummary, null), try host.planLoadoutFromView(a, &view, spec));

    host.assets = &assets;
    var ref_arena: std.heap.ArenaAllocator = .init(a);
    defer ref_arena.deinit();
    const expected = try Loadout.planFromView(ref_arena.allocator(), &view, &assets, spec);
    const planned = (try host.planLoadoutFromView(a, &view, spec)).?;
    try std.testing.expectEqual(expected.create_weapons, planned.create_weapons);
    try std.testing.expectEqual(expected.create_discs, planned.create_discs);
    try std.testing.expectEqualDeep(expected.counts, planned.counts);
    try std.testing.expectEqual(@as(usize, 1), planned.counts.kept + planned.counts.reused + planned.counts.created);
}

test "loadout state built-in sample presets cover 3 agents, 3 weapons, and 18 discs each" {
    const samples = samplePresets();
    try std.testing.expectEqual(@as(usize, 2), samples.len);
    for (samples) |sp| {
        try std.testing.expectEqual(@as(usize, 3), sp.spec.avatars.len);
        var discs: usize = 0;
        for (sp.spec.avatars) |av| {
            try std.testing.expect(av.weapon != null);
            try std.testing.expectEqual(@as(usize, 6), av.discs.len);
            discs += av.discs.len;
        }
        try std.testing.expectEqual(@as(usize, 18), discs);
    }
}
