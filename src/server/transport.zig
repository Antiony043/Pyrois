const std = @import("std");
const Io = std.Io;
const net = Io.net;
const Allocator = std.mem.Allocator;

pub const BindError = net.IpAddress.ListenError || net.IpAddress.BindError;
pub const BindFailure = struct {
    endpoint: enum { sdk, dispatch, game },
    address: net.IpAddress,
    cause: BindError,
};

pub const Endpoints = struct {
    sdk: net.Server,
    dispatch: net.Server,
    game: net.Socket,

    /// All endpoints are loopback-only. Port zero is available for isolated tests.
    /// On failure, every endpoint already acquired by this call is released.
    pub fn init(io: Io, sdk_port: u16, dispatch_port: u16, game_port: u16, failure: ?*BindFailure) BindError!Endpoints {
        _ = io;
        const sdk_address: net.IpAddress = .{ .ip4 = .loopback(sdk_port) };
        WinSock.startup() catch |err| {
            if (failure) |out| out.* = .{ .endpoint = .sdk, .address = sdk_address, .cause = err };
            return err;
        };
        errdefer _ = WinSock.WSACleanup();
        const sdk_socket = WinSock.bindExclusive(sdk_address, .tcp) catch |err| {
            if (failure) |out| out.* = .{ .endpoint = .sdk, .address = sdk_address, .cause = err };
            return err;
        };
        errdefer WinSock.close(sdk_socket);
        const dispatch_address: net.IpAddress = .{ .ip4 = .loopback(dispatch_port) };
        const dispatch_socket = WinSock.bindExclusive(dispatch_address, .tcp) catch |err| {
            if (failure) |out| out.* = .{ .endpoint = .dispatch, .address = dispatch_address, .cause = err };
            return err;
        };
        errdefer WinSock.close(dispatch_socket);
        const game_address: net.IpAddress = .{ .ip4 = .loopback(game_port) };
        const game = WinSock.bindExclusive(game_address, .udp) catch |err| {
            if (failure) |out| out.* = .{ .endpoint = .game, .address = game_address, .cause = err };
            return err;
        };
        return .{
            .sdk = .{ .socket = sdk_socket, .options = .{ .mode = .stream, .protocol = .tcp } },
            .dispatch = .{ .socket = dispatch_socket, .options = .{ .mode = .stream, .protocol = .tcp } },
            .game = game,
        };
    }

    /// The owner must first cancel and drain pending reads on these endpoints.
    pub fn deinit(self: *Endpoints, io: Io) void {
        _ = io;
        WinSock.close(self.game);
        WinSock.close(self.dispatch.socket);
        WinSock.close(self.sdk.socket);
        _ = WinSock.WSACleanup();
        self.* = undefined;
    }
};

// Zig 0.17.0 Threaded binds Windows listeners with AFD Passive mode, allowing a
// second listener at the same address even when reuse_address=false. Keep only
// creation/binding in Winsock; accepted streams and all I/O still use std.Io.net.
// ABI and constants: Windows SDK 10.0.26100.0 um/WinSock2.h, Windows x64.
const WinSock = struct {
    const ws = std.os.windows.ws2_32;
    const invalid_socket = std.math.maxInt(usize);
    const Data = extern struct {
        version: u16,
        high_version: u16,
        max_sockets: u16,
        max_udp_datagram: u16,
        vendor_info: ?[*:0]u8,
        description: [257]u8,
        system_status: [129]u8,
    };

    extern "ws2_32" fn WSAStartup(version: u16, data: *Data) c_int;
    extern "ws2_32" fn WSACleanup() c_int;
    extern "ws2_32" fn WSAGetLastError() c_int;
    extern "ws2_32" fn WSASocketW(family: c_int, kind: c_int, protocol: c_int, protocol_info: ?*anyopaque, group: u32, flags: u32) usize;
    extern "ws2_32" fn setsockopt(socket: usize, level: c_int, option: c_int, value: [*]const u8, length: c_int) c_int;
    extern "ws2_32" fn bind(socket: usize, address: *const ws.sockaddr, length: c_int) c_int;
    extern "ws2_32" fn listen(socket: usize, backlog: c_int) c_int;
    extern "ws2_32" fn getsockname(socket: usize, address: *ws.sockaddr, length: *c_int) c_int;
    extern "ws2_32" fn closesocket(socket: usize) c_int;

    fn startup() BindError!void {
        var data: Data = undefined;
        const result = WSAStartup(0x0202, &data);
        if (result != 0) return translateError(result);
    }

    fn close(socket: net.Socket) void {
        _ = closesocket(@intFromPtr(socket.handle));
    }

    fn bindExclusive(address: net.IpAddress, protocol: net.Protocol) BindError!net.Socket {
        const kind: c_int = if (protocol == .tcp) ws.SOCK.STREAM else ws.SOCK.DGRAM;
        // Overlapped handles are required by std.Io; never inherit service sockets.
        const socket = WSASocketW(ws.AF.INET, kind, @intCast(@backingInt(protocol)), null, 0, 0x01 | 0x80);
        if (socket == invalid_socket) return translateError(WSAGetLastError());
        errdefer _ = closesocket(socket);
        const exclusive: c_int = 1;
        if (setsockopt(socket, ws.SOL.SOCKET, ~@as(c_int, ws.SO.REUSEADDR), std.mem.asBytes(&exclusive).ptr, @sizeOf(c_int)) != 0)
            return translateError(WSAGetLastError());
        var native: ws.sockaddr.in = .{
            .port = std.mem.nativeToBig(u16, address.ip4.port),
            .addr = @bitCast(address.ip4.bytes),
        };
        if (bind(socket, @ptrCast(&native), @sizeOf(@TypeOf(native))) != 0) return translateError(WSAGetLastError());
        if (protocol == .tcp and listen(socket, net.default_kernel_backlog) != 0) return translateError(WSAGetLastError());
        var native_size: c_int = @sizeOf(@TypeOf(native));
        if (getsockname(socket, @ptrCast(&native), &native_size) != 0) return translateError(WSAGetLastError());
        return .{ .handle = @ptrFromInt(socket), .address = .{ .ip4 = .{
            .bytes = @bitCast(native.addr),
            .port = std.mem.bigToNative(u16, native.port),
        } } };
    }

    fn translateError(code: c_int) BindError {
        return switch (code) {
            10013 => error.AccessDenied,
            10024 => error.ProcessFdQuotaExceeded,
            10043 => error.ProtocolUnsupportedBySystem,
            10047 => error.AddressFamilyUnsupported,
            10048 => error.AddressInUse,
            10049 => error.AddressUnavailable,
            10050, 10091 => error.NetworkDown,
            10055 => error.SystemResources,
            else => error.Unexpected,
        };
    }
};

// SDK login and dispatch use small JSON/form inputs. Bound the complete body,
// including chunked transfer, without adding a configurable upload facility.
pub const max_body_bytes = 64 * 1024;
const max_head_bytes = 8 * 1024;

const HttpState = struct {
    input_buffer: [max_head_bytes]u8,
    output_buffer: [4096]u8,
    transfer_buffer: [4096]u8,
    input: net.Stream.Reader,
    output: net.Stream.Writer,
    server: std.http.Server,
    request: std.http.Server.Request,
};

pub const RespondError = std.http.Server.Request.ExpectContinueError || net.Stream.Writer.Error;

/// Owns the accepted socket and arena. Move ownership once, then deinit exactly
/// once, including completed results drained from Io.Select.cancel().
pub const Request = struct {
    stream: net.Stream,
    method: std.http.Method,
    target: []const u8,
    body: []const u8,
    arena: std.heap.ArenaAllocator,
    http: *HttpState,

    pub fn respond(self: *Request, io: Io, status: std.http.Status, content_type: []const u8, body: []const u8) RespondError!void {
        self.http.output.io = io;
        self.http.request.respond(body, .{
            .status = status,
            .keep_alive = false,
            .extra_headers = &.{.{ .name = "content-type", .value = content_type }},
        }) catch |err| switch (err) {
            error.WriteFailed => return self.http.output.err orelse error.WriteFailed,
            else => return err,
        };
    }

    pub fn deinit(self: *Request, io: Io) void {
        self.stream.close(io);
        self.arena.deinit();
        self.* = undefined;
    }
};

pub const ReadError = net.Server.AcceptError || Allocator.Error || std.http.Server.ReceiveHeadError ||
    net.Stream.Reader.Error || RespondError || std.http.Reader.BodyError || error{
    BodyTooLarge,
    UnsupportedContentEncoding,
    AmbiguousBodyLength,
    HttpBodyTruncated,
};

/// Accepts one connection and reads one complete HTTP request. No business state
/// or credential logging belongs here. All failure/cancel paths close the socket.
pub fn readHttp(io: Io, allocator: Allocator, server: *net.Server) ReadError!Request {
    const stream = try server.accept(io);
    errdefer stream.close(io);
    var arena: std.heap.ArenaAllocator = .init(allocator);
    errdefer arena.deinit();
    const owned = arena.allocator();
    // Stable addresses are required by the Reader/Writer and HTTP interfaces.
    const http = try owned.create(HttpState);
    http.input = stream.reader(io, &http.input_buffer);
    http.output = stream.writer(io, &http.output_buffer);
    http.server = .init(&http.input.interface, &http.output.interface);
    http.request = http.server.receiveHead() catch |err| switch (err) {
        error.ReadFailed => return http.input.err orelse error.ReadFailed,
        else => return err,
    };
    const head = &http.request.head;
    if (head.transfer_compression != .identity) return error.UnsupportedContentEncoding;
    if (head.transfer_encoding != .none and head.content_length != null) return error.AmbiguousBodyLength;
    if (head.content_length) |length| if (length > max_body_bytes) return error.BodyTooLarge;
    // Request messages without framing have no body; do not wait for peer EOF.
    if (head.transfer_encoding == .none and head.content_length == null) head.content_length = 0;
    const content_length = head.content_length;
    const method = head.method;
    const target = try owned.dupe(u8, head.target);
    const body_reader = http.request.readerExpectContinue(&http.transfer_buffer) catch |err| switch (err) {
        error.WriteFailed => return http.output.err orelse error.WriteFailed,
        else => return err,
    };
    const body = body_reader.allocRemaining(owned, .limited(max_body_bytes)) catch |err| switch (err) {
        error.StreamTooLong => return error.BodyTooLarge,
        error.ReadFailed => {
            if (http.input.err) |cause| return cause;
            return http.server.reader.body_err orelse error.ReadFailed;
        },
        error.OutOfMemory => return error.OutOfMemory,
    };
    if (content_length) |length| if (body.len != length) return error.HttpBodyTruncated;
    return .{ .stream = stream, .method = method, .target = target, .body = body, .arena = arena, .http = http };
}
