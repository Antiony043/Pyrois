// SPDX-License-Identifier: AGPL-3.0-only

//! Player login, keep-alive, basic info, and server timestamp handlers.

const ext = @import("../ext_proto.zig");
const pack = @import("pack.zig");
const Context = @import("context.zig").Context;
const pb = @import("protocol").pb.main;

pub fn handlePlayerLogin(ctx: *Context(pb.PlayerLoginCsReq), _: pb.PlayerLoginCsReq) !void {
    try ctx.respondMinimal();
}

pub fn handleKeepAlive(_: *Context(pb.KeepAliveNotify), _: pb.KeepAliveNotify) !void {}

pub fn handleGetSelfBasicInfo(ctx: *Context(pb.GetSelfBasicInfoCsReq), _: pb.GetSelfBasicInfoCsReq) !void {
    try ctx.respond(ext.GetSelfBasicInfoScRsp{
        .self_basic_info = pack.packBasic(ctx.player()),
    });
}

pub fn handleGetServerTimestamp(ctx: *Context(pb.GetServerTimestampCsReq), _: pb.GetServerTimestampCsReq) !void {
    const unix_ms = ctx.unixMs();
    if (unix_ms < 0) {
        try ctx.respond(pb.GetServerTimestampScRsp{ .timestamp = 0, .utc_offset = 8 });
    } else {
        try ctx.respond(pb.GetServerTimestampScRsp{ .timestamp = @intCast(unix_ms), .utc_offset = 8 });
    }
}
