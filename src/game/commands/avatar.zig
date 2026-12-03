// SPDX-License-Identifier: AGPL-3.0-only

//! Avatar, Bangboo, and staged AvatarChange handlers.

const std = @import("std");
const AvatarChange = @import("../avatar_change.zig");
const ext = @import("../ext_proto.zig");
const pack = @import("pack.zig");
const ctx_mod = @import("context.zig");
const Context = ctx_mod.Context;
const pb = @import("protocol").pb.main;

pub fn handleGetAvatarData(ctx: *Context(pb.GetAvatarDataCsReq), _: pb.GetAvatarDataCsReq) !void {
    const player = ctx.player();
    const arena = ctx.arena();
    var response: pb.GetAvatarDataScRsp = .{};
    try response.avatar_list.ensureTotalCapacity(arena, player.avatars.items.len);
    for (player.avatars.items) |*avatar| {
        response.avatar_list.appendAssumeCapacity(try pack.packAvatar(arena, avatar));
    }
    try ctx.respond(response);
}

pub fn handleGetBuddyData(ctx: *Context(pb.GetBuddyDataCsReq), _: pb.GetBuddyDataCsReq) !void {
    const player = ctx.player();
    const arena = ctx.arena();
    var response: pb.GetBuddyDataScRsp = .{};
    try response.buddy_list.ensureTotalCapacity(arena, player.buddies.items.len);
    for (player.buddies.items) |buddy| {
        response.buddy_list.appendAssumeCapacity(try pack.packBuddy(arena, buddy));
    }
    try ctx.respond(response);
}

pub fn handleAvatarChange(comptime Request: type) fn (*Context(Request), Request) anyerror!void {
    return struct {
        fn call(ctx: *Context(Request), request: Request) !void {
            const change = AvatarChange.prepare(ctx.player(), ctx.assets(), request) catch |err| {
                std.log.warn("Player change rejected: cmd={d}, reason={t}", .{ ctx_mod.cmd(Request), err });
                try ctx.respond(ext.DummyScRsp{ .retcode = AvatarChange.errorRetcode(err) });
                return;
            };
            ctx.result = try pack.finishChange(ctx.arena(), ctx.edit(), &change, ctx.packetId());
        }
    }.call;
}
