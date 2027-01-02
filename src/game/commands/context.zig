// SPDX-License-Identifier: AGPL-3.0-only

//! Shared dispatch environment, typed handler Context, minimal response
//! resolution, and deduplicated PlayerSyncScNotify staging.
// Adapted from Remielle 7491865 / Pyrois messaging pipeline.

const std = @import("std");
const Assets = @import("../assets.zig");
const Player = @import("../player.zig");
const Session = @import("../session.zig");
const hadal = @import("../hadal.zig");
const Training = @import("../training.zig");
const protocol = @import("protocol");
const codec = protocol.pb;
const pb = codec.main;
const frame = protocol.frame;
const Allocator = std.mem.Allocator;

pub const Outgoing = struct {
    command: u16,
    body: []const u8,
    reply_to: u32 = 0,
    /// Preframed buffer (`preframe_prefix + body.len + 4`) for zero-copy in-place framing & XOR.
    preframed: ?[]u8 = null,
};

pub const Result = struct {
    outgoing: std.ArrayList(Outgoing) = .empty,
    logout_requested: bool = false,
    battle_summary: ?Session.BattleSummary = null,
    battle_loadout: ?@import("../loadout.zig").BattleLoadoutSnapshot = null,

    pub fn emit(result: *Result, arena: Allocator, reply_to: u32, message: anytype) !void {
        const body_len = std.math.cast(usize, codec.encodingLength(.main, message)) orelse return error.OutOfMemory;
        const total = std.math.add(usize, frame.preframe_prefix + 4, body_len) catch return error.OutOfMemory;
        const raw = try arena.alloc(u8, total);
        const body_dst = raw[frame.preframe_prefix..][0..body_len];
        {
            errdefer comptime unreachable;
            var writer: std.Io.Writer = .fixed(body_dst);
            codec.encode(.main, &writer, message) catch unreachable;
            std.debug.assert(writer.end == body_len);
        }
        try result.outgoing.append(arena, .{
            .command = cmd(@TypeOf(message)),
            .body = body_dst,
            .reply_to = reply_to,
            .preframed = raw,
        });
    }

    pub fn success(result: *Result, arena: Allocator, reply_to: u32) !void {
        try result.outgoing.append(arena, .{
            .command = cmd(pb.DummyScRsp),
            .body = "",
            .reply_to = reply_to,
        });
    }

    pub fn fail(result: *Result, arena: Allocator, reply_to: u32, retcode: pb.Retcode) !void {
        try result.emit(arena, reply_to, pb.DummyScRsp{ .retcode = retcode.int() });
    }
};

pub fn cmd(comptime T: type) u16 {
    return codec.cmdId(T).?;
}

pub fn decode(comptime T: type, arena: Allocator, body: []const u8) !T {
    return codec.decodeBorrowed(.main, T, arena, body);
}

pub const DispatchEnv = struct {
    arena: Allocator,
    assets: *const Assets,
    edit: Player.Edit,
    session: *Session,
    packet_id: u32,
    unix_ms: i64,
    calendar: *const hadal.Calendar,
    training_override: *const Training.TrainingOverride,
    practice_override: *const hadal.PracticeOverride,
};

pub fn shortTypeName(comptime T: type) []const u8 {
    if (@hasDecl(T, "pb_desc_name")) return T.pb_desc_name;
    const full = @typeName(T);
    const dot = std.mem.lastIndexOfScalar(u8, full, '.') orelse return full;
    return full[dot + 1 ..];
}

/// Resolves the dedicated `XxxScRsp` type if present with a valid descriptor
/// `cmd_id`; returns `null` when the wire protocol falls back to `DummyScRsp`.
pub fn minimalResponseType(comptime Request: type) ?type {
    const req_name = shortTypeName(Request);
    if (!std.mem.endsWith(u8, req_name, "CsReq")) return null;
    const rsp_name = req_name[0 .. req_name.len - "CsReq".len] ++ "ScRsp";
    if (@hasDecl(codec.main, rsp_name) and
        @hasDecl(codec.main_desc, rsp_name) and
        @hasDecl(@field(codec.main_desc, rsp_name), "cmd_id"))
    {
        return @field(codec.main, rsp_name);
    }
    return null;
}

pub const MinimalResponder = *const fn (*Result, Allocator, u32) anyerror!void;

fn defaultMinimalResponder(result: *Result, arena: Allocator, reply_to: u32) anyerror!void {
    try result.success(arena, reply_to);
}

pub fn minimalResponder(comptime Request: type) MinimalResponder {
    if (comptime minimalResponseType(Request)) |Rsp| {
        return struct {
            fn call(result: *Result, arena: Allocator, reply_to: u32) anyerror!void {
                try result.emit(arena, reply_to, Rsp{});
            }
        }.call;
    }
    return &defaultMinimalResponder;
}

/// Non-generic handler context shared across all command routes.
pub const Context = struct {
    env: *DispatchEnv,
    result: Result = .{},
    minimal_rsp: MinimalResponder = &defaultMinimalResponder,

    pub fn arena(self: *const Context) Allocator {
        return self.env.arena;
    }

    pub fn assets(self: *const Context) *const Assets {
        return self.env.assets;
    }

    pub fn edit(self: *const Context) Player.Edit {
        return self.env.edit;
    }

    pub fn player(self: *const Context) *Player {
        return self.env.edit.player;
    }

    pub fn session(self: *const Context) *Session {
        return self.env.session;
    }

    pub fn packetId(self: *const Context) u32 {
        return self.env.packet_id;
    }

    pub fn unixMs(self: *const Context) i64 {
        return self.env.unix_ms;
    }

    pub fn calendar(self: *const Context) *const hadal.Calendar {
        return self.env.calendar;
    }

    pub fn trainingOverride(self: *const Context) Training.TrainingOverride {
        return self.env.training_override.*;
    }

    pub fn practiceOverride(self: *const Context) hadal.PracticeOverride {
        return self.env.practice_override.*;
    }

    pub fn notify(self: *Context, message: anytype) !void {
        try self.result.emit(self.env.arena, 0, message);
    }

    pub fn respond(self: *Context, message: anytype) !void {
        try self.result.emit(self.env.arena, self.env.packet_id, message);
    }

    pub fn respondMinimal(self: *Context) !void {
        try self.minimal_rsp(&self.result, self.env.arena, self.env.packet_id);
    }

    pub fn fail(self: *Context, retcode: pb.Retcode) !void {
        try self.result.fail(self.env.arena, self.env.packet_id, retcode);
    }
};

/// Staged `PlayerSyncScNotify` builder preventing duplicate same-ID entries
/// and overflowing static slots before serialization succeeds.
pub const SyncBuilder = struct {
    sync: pb.PlayerSyncScNotify = .{},
    dirty: bool = false,

    fn ensureMisc(self: *SyncBuilder) *pb.MiscSync {
        if (self.sync.misc == null) self.sync.misc = .{};
        return &self.sync.misc.?;
    }

    pub fn setSelfBasic(self: *SyncBuilder, info: pb.SelfBasicInfo) void {
        self.sync.self_basic_info = info;
        self.dirty = true;
    }

    pub fn setAccessory(self: *SyncBuilder, accessory: pb.PlayerAccessorySync) void {
        self.ensureMisc().player_accessory = accessory;
        self.dirty = true;
    }

    pub fn setBigScene(self: *SyncBuilder, big_scene: pb.BigSceneSync) void {
        self.sync.big_scene = big_scene;
        self.dirty = true;
    }

    pub fn setQuickTeam(self: *SyncBuilder, quick_team: pb.QuickTeamSync) void {
        self.ensureMisc().quick_team = quick_team;
        self.dirty = true;
    }

    pub fn setPostGirl(self: *SyncBuilder, post_girl: pb.PostGirlSync) void {
        self.ensureMisc().post_girl = post_girl;
        self.dirty = true;
    }

    pub fn setPhotoCamera(self: *SyncBuilder, photo_camera: pb.PhotoCameraSync) void {
        self.ensureMisc().photo_camera = photo_camera;
        self.dirty = true;
    }

    pub fn addAvatar(self: *SyncBuilder, arena: Allocator, info: pb.AvatarInfo) !void {
        if (self.sync.avatar == null) self.sync.avatar = .{};
        const list = &self.sync.avatar.?.avatar_list;
        for (list.items) |*existing| {
            if (existing.id == info.id) {
                existing.* = info;
                self.dirty = true;
                return;
            }
        }
        try list.append(arena, info);
        self.dirty = true;
    }

    pub fn addMaterial(self: *SyncBuilder, arena: Allocator, item: pb.MaterialInfo) !void {
        if (self.sync.item == null) self.sync.item = .{};
        const list = &self.sync.item.?.material_list;
        for (list.items) |*existing| {
            if (existing.id == item.id) {
                existing.* = item;
                self.dirty = true;
                return;
            }
        }
        try list.append(arena, item);
        self.dirty = true;
    }

    pub fn addEquip(self: *SyncBuilder, arena: Allocator, info: pb.EquipInfo) !void {
        if (self.sync.item == null) self.sync.item = .{};
        const list = &self.sync.item.?.equip_list;
        for (list.items) |*existing| {
            if (existing.uid == info.uid) {
                existing.* = info;
                self.dirty = true;
                return;
            }
        }
        try list.append(arena, info);
        self.dirty = true;
    }

    pub fn addWeapon(self: *SyncBuilder, arena: Allocator, info: pb.WeaponInfo) !void {
        if (self.sync.item == null) self.sync.item = .{};
        const list = &self.sync.item.?.weapon_list;
        for (list.items) |*existing| {
            if (existing.uid == info.uid) {
                existing.* = info;
                self.dirty = true;
                return;
            }
        }
        try list.append(arena, info);
        self.dirty = true;
    }

    pub fn setDelEquips(self: *SyncBuilder, arena: Allocator, uids: []const u32) !void {
        if (self.sync.item == null) self.sync.item = .{};
        try self.sync.item.?.del_ids_1.appendSlice(arena, uids);
        try self.sync.item.?.del_ids_5.appendSlice(arena, uids);
        try self.sync.item.?.del_ids_7.appendSlice(arena, uids);
        try self.sync.item.?.del_ids_14.appendSlice(arena, uids);
        try self.sync.item.?.del_ids_15.appendSlice(arena, uids);
        self.dirty = true;
    }

    /// Emits weapon deletion IDs (`ItemSync.del_ids_1`, wire field 5).
    pub fn setDelWeapons(self: *SyncBuilder, arena: Allocator, uids: []const u32) !void {
        if (self.sync.item == null) self.sync.item = .{};
        try self.sync.item.?.del_ids_1.appendSlice(arena, uids);
        self.dirty = true;
    }

    /// Emits Drive Disc deletion IDs (`ItemSync.del_ids_15`, wire field 12).
    pub fn setDelDiscs(self: *SyncBuilder, arena: Allocator, uids: []const u32) !void {
        if (self.sync.item == null) self.sync.item = .{};
        try self.sync.item.?.del_ids_15.appendSlice(arena, uids);
        self.dirty = true;
    }

    pub fn emit(self: *const SyncBuilder, arena: Allocator, result: *Result) !void {
        if (!self.dirty) return;
        try result.emit(arena, 0, self.sync);
    }
};
