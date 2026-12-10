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

// Zig 0.17.0/0.17.1 Threaded binds Windows listeners with AFD Passive mode, allowing a
// second listener at the same address even when reuse_address=false. Keep only
// creation/binding in Winsock; accepted streams and all I/O still use std.Io.net.
// ABI and constants: Windows SDK 10.0.26100.0 um/WinSock2.h, Windows x64.
const WinSock = struct {
    const ws = std.os.windows.ws2_32;
    const invalid_socket = std.math.maxInt(usize);
    const sio_udp_connreset: u32 = 0x9800000C; // IOC_IN | IOC_VENDOR | 12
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
    extern "ws2_32" fn WSAIoctl(
        socket: usize,
        io_control_code: u32,
        in_buffer: ?*const anyopaque,
        in_buffer_len: u32,
        out_buffer: ?*anyopaque,
        out_buffer_len: u32,
        bytes_returned: *u32,
        overlapped: ?*anyopaque,
        completion_routine: ?*anyopaque,
    ) c_int;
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
        if (protocol == .udp) {
            // Suppress Windows ICMP port-unreachable WSAECONNRESET (10054) on subsequent recvfrom calls.
            var disable: i32 = 0;
            var returned: u32 = 0;
            if (WSAIoctl(socket, sio_udp_connreset, &disable, @sizeOf(i32), null, 0, &returned, null, null) != 0)
                return translateError(WSAGetLastError());
        }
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

const ParsedRequest = struct {
    method: std.http.Method,
    target: []const u8,
    body: []const u8,
};

fn writeHttpResponse(io: Io, http: *HttpState, status: std.http.Status, content_type: []const u8, body: []const u8, location: ?[]const u8) RespondError!void {
    http.output.io = io;
    var headers: [2]std.http.Header = .{
        .{ .name = "content-type", .value = content_type },
        undefined,
    };
    var count: usize = 1;
    if (location) |loc| {
        headers[count] = .{ .name = "location", .value = loc };
        count += 1;
    }
    http.request.respond(body, .{
        .status = status,
        .keep_alive = false,
        .extra_headers = headers[0..count],
    }) catch |err| switch (err) {
        error.WriteFailed => return http.output.err orelse error.WriteFailed,
        else => return err,
    };
}

fn parseHttpStream(io: Io, stream: net.Stream, http: *HttpState, owned: Allocator) ReadError!ParsedRequest {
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
    return .{ .method = method, .target = target, .body = body };
}

/// Owns the accepted socket and arena. Move ownership once, then deinit exactly
/// once, including completed results drained from Io.Select.cancel().
pub const Request = struct {
    stream: net.Stream,
    method: std.http.Method,
    target: []const u8,
    body: []const u8,
    arena: std.heap.ArenaAllocator,
    http: *HttpState,

    pub fn respond(self: *Request, io: Io, status: std.http.Status, content_type: []const u8, body: []const u8, location: ?[]const u8) RespondError!void {
        try writeHttpResponse(io, self.http, status, content_type, body, location);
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
    HttpReadTimeout,
    SystemResources,
    Canceled,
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
    const parsed = try parseHttpStream(io, stream, http, owned);
    return .{ .stream = stream, .method = parsed.method, .target = parsed.target, .body = parsed.body, .arena = arena, .http = http };
}

fn runParseHttp(io: Io, stream: net.Stream, http: *HttpState, owned: Allocator, outcome: *(ReadError!ParsedRequest), done: *Io.Event) void {
    defer done.set(io);
    outcome.* = parseHttpStream(io, stream, http, owned);
}

/// Accepts one connection (without timing out while idle) and bounds reading
/// the complete HTTP request by `timeout`, closing the socket on stall/cancel.
pub fn readHttpWithTimeout(io: Io, allocator: Allocator, server: *net.Server, timeout: Io.Duration) ReadError!Request {
    const stream = try server.accept(io);
    errdefer stream.close(io);
    var arena: std.heap.ArenaAllocator = .init(allocator);
    errdefer arena.deinit();
    const owned = arena.allocator();
    const http = try owned.create(HttpState);
    var done: Io.Event = .unset;
    var outcome: ReadError!ParsedRequest = error.HttpReadTimeout;
    var work = io.concurrent(runParseHttp, .{ io, stream, http, owned, &outcome, &done }) catch |err| switch (err) {
        error.ConcurrencyUnavailable => return error.SystemResources,
    };
    defer work.cancel(io);
    done.waitTimeout(io, .{ .duration = .{ .raw = timeout, .clock = .awake } }) catch |err| switch (err) {
        error.Timeout => return error.HttpReadTimeout,
        error.Canceled => return error.Canceled,
    };
    work.await(io);
    const parsed = try outcome;
    return .{ .stream = stream, .method = parsed.method, .target = parsed.target, .body = parsed.body, .arena = arena, .http = http };
}

pub const HttpReply = struct {
    status: std.http.Status,
    content_type: []const u8,
    body: []const u8,
    location: ?[]const u8 = null,
};

pub const HttpHandler = struct {
    context: *const anyopaque,
    handle: *const fn (context: *const anyopaque, arena: Allocator, method: std.http.Method, target: []const u8, body: []const u8) HttpReply,
};

pub const default_http_timeout: Io.Duration = .fromSeconds(5);
pub const default_dispatch_workers: usize = 8;

/// Bounded concurrent HTTP server pool reusing per-slot HttpState and ArenaAllocator
/// buffers on the heap for stateless endpoints.
pub const HttpPool = struct {
    const Slot = struct {
        http: HttpState = undefined,
        arena: std.heap.ArenaAllocator,
    };

    allocator: Allocator,
    server: *net.Server,
    handler: HttpHandler,
    timeout: Io.Duration,
    slots: []Slot,
    free_stack: []usize,
    free_count: usize,
    mutex: Io.Mutex = .init,
    permits: Io.Semaphore,
    workers: Io.Group = .init,
    acceptor: ?Io.Future(void) = null,

    pub fn init(allocator: Allocator, server: *net.Server, max_workers: usize, timeout: Io.Duration, handler: HttpHandler) Allocator.Error!*HttpPool {
        std.debug.assert(max_workers > 0);
        const pool = try allocator.create(HttpPool);
        errdefer allocator.destroy(pool);
        const slots = try allocator.alloc(Slot, max_workers);
        errdefer allocator.free(slots);
        const free_stack = try allocator.alloc(usize, max_workers);
        errdefer allocator.free(free_stack);
        for (slots, 0..) |*slot, i| {
            slot.* = .{ .arena = .init(allocator) };
            free_stack[i] = i;
        }
        pool.* = .{
            .allocator = allocator,
            .server = server,
            .handler = handler,
            .timeout = timeout,
            .slots = slots,
            .free_stack = free_stack,
            .free_count = max_workers,
            .permits = .{ .permits = max_workers },
        };
        return pool;
    }

    pub fn start(pool: *HttpPool, io: Io) Io.ConcurrentError!void {
        std.debug.assert(pool.acceptor == null);
        pool.acceptor = try io.concurrent(acceptLoop, .{ pool, io });
    }

    pub fn stop(pool: *HttpPool, io: Io) void {
        if (pool.acceptor) |*acceptor| {
            acceptor.cancel(io);
            pool.acceptor = null;
        }
        pool.workers.cancel(io);
    }

    pub fn deinit(pool: *HttpPool, io: Io) void {
        pool.stop(io);
        for (pool.slots) |*slot| slot.arena.deinit();
        const allocator = pool.allocator;
        allocator.free(pool.free_stack);
        allocator.free(pool.slots);
        allocator.destroy(pool);
    }

    fn popSlot(pool: *HttpPool, io: Io) usize {
        pool.mutex.lockUncancelable(io);
        defer pool.mutex.unlock(io);
        pool.free_count -= 1;
        return pool.free_stack[pool.free_count];
    }

    fn releaseSlot(pool: *HttpPool, io: Io, slot_index: usize) void {
        pool.mutex.lockUncancelable(io);
        pool.free_stack[pool.free_count] = slot_index;
        pool.free_count += 1;
        pool.mutex.unlock(io);
        pool.permits.post(io);
    }

    fn acceptLoop(pool: *HttpPool, io: Io) void {
        while (true) {
            pool.permits.wait(io) catch return;
            const slot_index = pool.popSlot(io);
            const stream = pool.server.accept(io) catch |err| {
                pool.releaseSlot(io, slot_index);
                if (err == error.Canceled) return;
                std.log.warn("Dispatch accept failed: {t}", .{err});
                continue;
            };
            pool.workers.concurrent(io, serveSlot, .{ pool, io, stream, slot_index }) catch |err| {
                stream.close(io);
                pool.releaseSlot(io, slot_index);
                std.log.warn("Dispatch worker spawn failed: {t}", .{err});
                continue;
            };
        }
    }

    fn serveSlot(pool: *HttpPool, io: Io, stream: net.Stream, slot_index: usize) Io.Cancelable!void {
        const slot = &pool.slots[slot_index];
        defer {
            stream.close(io);
            _ = slot.arena.reset(.{ .retain_with_limit = 8 * 1024 });
            pool.releaseSlot(io, slot_index);
        }
        var done: Io.Event = .unset;
        var outcome: anyerror!void = {};
        var work = io.concurrent(runSlotRequest, .{ pool, io, stream, slot, &outcome, &done }) catch |err| {
            std.log.warn("Dispatch request task spawn failed: {t}", .{err});
            return;
        };
        defer work.cancel(io);
        done.waitTimeout(io, .{ .duration = .{ .raw = pool.timeout, .clock = .awake } }) catch |err| switch (err) {
            error.Timeout => {
                std.log.warn("Dispatch HTTP request timed out", .{});
                return;
            },
            error.Canceled => return error.Canceled,
        };
        work.await(io);
        outcome catch |err| {
            if (err != error.Canceled) std.log.warn("Dispatch HTTP request rejected: {t}", .{err});
        };
    }

    fn runSlotRequest(pool: *HttpPool, io: Io, stream: net.Stream, slot: *Slot, outcome: *(anyerror!void), done: *Io.Event) void {
        defer done.set(io);
        outcome.* = handleSlotStream(pool, io, stream, slot);
    }

    fn handleSlotStream(pool: *HttpPool, io: Io, stream: net.Stream, slot: *Slot) !void {
        const arena = slot.arena.allocator();
        const parsed = try parseHttpStream(io, stream, &slot.http, arena);
        const reply = pool.handler.handle(pool.handler.context, arena, parsed.method, parsed.target, parsed.body);
        try writeHttpResponse(io, &slot.http, reply.status, reply.content_type, reply.body, reply.location);
    }
};
