const std = @import("std");
const transport = @import("transport.zig");
const io = std.testing.io;

test "three loopback endpoints bind ephemeral ports and release them" {
    var endpoints = try transport.Endpoints.init(io, 0, 0, 0, null);
    const sdk = endpoints.sdk.socket.address;
    const dispatch = endpoints.dispatch.socket.address;
    const game = endpoints.game.address;
    try std.testing.expect(sdk.getPort() != 0 and dispatch.getPort() != 0 and game.getPort() != 0);
    try std.testing.expectEqualSlices(u8, &.{ 127, 0, 0, 1 }, &sdk.ip4.bytes);
    endpoints.deinit(io);
    var rebound = try transport.Endpoints.init(io, sdk.getPort(), dispatch.getPort(), game.getPort(), null);
    defer rebound.deinit(io);
}

fn serveSegmented(server: *std.Io.net.Server) !void {
    var request = try transport.readHttp(io, std.testing.allocator, server);
    defer request.deinit(io);
    try std.testing.expectEqual(std.http.Method.POST, request.method);
    try std.testing.expectEqualStrings("/api/test?value=1", request.target);
    try std.testing.expectEqualStrings("{\"test\":true}", request.body);
    try request.respond(io, .ok, "application/json", "{\"ok\":true}");
}

test "segmented HTTP headers and body produce a complete close response" {
    var endpoints = try transport.Endpoints.init(io, 0, 0, 0, null);
    defer endpoints.deinit(io);
    var serving = try io.concurrent(serveSegmented, .{&endpoints.sdk});
    defer _ = serving.cancel(io) catch {};
    const client = try endpoints.sdk.socket.address.connect(io, .{ .mode = .stream });
    defer client.close(io);
    var write_buffer: [256]u8 = undefined;
    var writer = client.writer(io, &write_buffer);
    for ([_][]const u8{ "POST /api/test?value=1 HTTP/1.1\r\nHost: local\r\nCon", "tent-Length: 13\r\n\r\n{\"test", "\":true}" }) |part| {
        try writer.interface.writeAll(part);
        try writer.interface.flush();
        try io.sleep(.fromMilliseconds(5), .awake);
    }
    var read_buffer: [256]u8 = undefined;
    var reader = client.reader(io, &read_buffer);
    const response = try reader.interface.allocRemaining(std.testing.allocator, .limited(4096));
    defer std.testing.allocator.free(response);
    try std.testing.expect(std.mem.startsWith(u8, response, "HTTP/1.1 200 OK\r\n"));
    try std.testing.expect(std.mem.indexOf(u8, response, "connection: close\r\n") != null);
    try std.testing.expect(std.mem.endsWith(u8, response, "\r\n\r\n{\"ok\":true}"));
    try serving.await(io);
}

fn serveBody(server: *std.Io.net.Server, expected_body: []const u8, method: std.http.Method) !void {
    var request = try transport.readHttp(io, std.testing.allocator, server);
    defer request.deinit(io);
    try std.testing.expectEqual(method, request.method);
    try std.testing.expectEqualStrings("/copy-before-body", request.target);
    try std.testing.expectEqualSlices(u8, expected_body, request.body);
    try request.respond(io, .ok, "text/plain", "accepted");
}

test "target survives header buffer reuse and maximum length body is accepted" {
    var endpoints = try transport.Endpoints.init(io, 0, 0, 0, null);
    defer endpoints.deinit(io);
    const payload = try std.testing.allocator.alloc(u8, transport.max_body_bytes);
    defer std.testing.allocator.free(payload);
    @memset(payload, 'x');
    var serving = try io.concurrent(serveBody, .{ &endpoints.sdk, payload, std.http.Method.POST });
    defer _ = serving.cancel(io) catch {};
    const client = try endpoints.sdk.socket.address.connect(io, .{ .mode = .stream });
    defer client.close(io);
    var write_buffer: [256]u8 = undefined;
    var writer = client.writer(io, &write_buffer);
    try writer.interface.print("POST /copy-before-body HTTP/1.1\r\nContent-Length: {d}\r\n\r\n", .{payload.len});
    try writer.interface.flush();
    try writer.interface.writeAll(payload);
    try writer.interface.flush();
    try serving.await(io);
}

test "chunked bodies and a POST without a body finish without peer EOF" {
    var endpoints = try transport.Endpoints.init(io, 0, 0, 0, null);
    defer endpoints.deinit(io);
    const cases = [_]struct { wire: []const u8, body: []const u8 }{
        .{ .wire = "POST /copy-before-body HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n3\r\nabc\r\n2\r\nde\r\n0\r\n\r\n", .body = "abcde" },
        .{ .wire = "POST /copy-before-body HTTP/1.1\r\n\r\n", .body = "" },
    };
    for (cases) |case| {
        var serving = try io.concurrent(serveBody, .{ &endpoints.sdk, case.body, std.http.Method.POST });
        defer _ = serving.cancel(io) catch {};
        const client = try endpoints.sdk.socket.address.connect(io, .{ .mode = .stream });
        defer client.close(io);
        var write_buffer: [256]u8 = undefined;
        var writer = client.writer(io, &write_buffer);
        try writer.interface.writeAll(case.wire);
        try writer.interface.flush();
        try serving.await(io);
    }
}

fn expectReadFailure(server: *std.Io.net.Server, expected: anyerror) !void {
    if (transport.readHttp(io, std.testing.allocator, server)) |request_value| {
        var request = request_value;
        defer request.deinit(io);
        return error.ExpectedReadFailure;
    } else |err| try std.testing.expectEqual(expected, err);
}

fn expectPeerClosed(client: std.Io.net.Stream) !void {
    var buffer: [256]u8 = undefined;
    var reader = client.reader(io, &buffer);
    if (reader.interface.takeByte()) |_| {
        return error.ExpectedClosedConnection;
    } else |err| switch (err) {
        error.EndOfStream => {},
        error.ReadFailed => try std.testing.expectEqual(error.ConnectionResetByPeer, reader.err.?),
    }
}

test "bad headers body limits and truncated input close the accepted socket" {
    var endpoints = try transport.Endpoints.init(io, 0, 0, 0, null);
    defer endpoints.deinit(io);
    const cases = [_]struct { wire: []const u8, expected: anyerror }{
        .{ .wire = "INVALID / HTTP/1.1\r\n\r\n", .expected = error.HttpHeadersInvalid },
        .{ .wire = "POST / HTTP/1.1\r\nContent-Length: 65537\r\n\r\n", .expected = error.BodyTooLarge },
        .{ .wire = "POST / HTTP/1.1\r\nContent-Length: 5\r\n\r\nab", .expected = error.HttpBodyTruncated },
        .{ .wire = "POST / HTTP/1.1\r\nContent-Length:", .expected = error.HttpRequestTruncated },
        .{ .wire = "POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n3\r\nab", .expected = error.HttpChunkTruncated },
        .{ .wire = "POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\nContent-Length: 0\r\n\r\n", .expected = error.AmbiguousBodyLength },
        .{ .wire = "POST / HTTP/1.1\r\nContent-Encoding: gzip\r\nContent-Length: 0\r\n\r\n", .expected = error.UnsupportedContentEncoding },
    };
    for (cases) |case| {
        var serving = try io.concurrent(expectReadFailure, .{ &endpoints.sdk, case.expected });
        defer _ = serving.cancel(io) catch {};
        const client = try endpoints.sdk.socket.address.connect(io, .{ .mode = .stream });
        defer client.close(io);
        var write_buffer: [256]u8 = undefined;
        var writer = client.writer(io, &write_buffer);
        try writer.interface.writeAll(case.wire);
        try writer.interface.flush();
        try client.shutdown(io, .send);
        try serving.await(io);
        try expectPeerClosed(client);
    }
}

test "chunked input cannot bypass the body limit" {
    var endpoints = try transport.Endpoints.init(io, 0, 0, 0, null);
    defer endpoints.deinit(io);
    const payload = try std.testing.allocator.alloc(u8, transport.max_body_bytes + 1);
    defer std.testing.allocator.free(payload);
    @memset(payload, 'x');
    var serving = try io.concurrent(expectReadFailure, .{ &endpoints.sdk, @as(anyerror, error.BodyTooLarge) });
    defer _ = serving.cancel(io) catch {};
    const client = try endpoints.sdk.socket.address.connect(io, .{ .mode = .stream });
    defer client.close(io);
    var buffer: [256]u8 = undefined;
    var writer = client.writer(io, &buffer);
    try writer.interface.print("POST / HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n{x}\r\n", .{payload.len});
    try writer.interface.writeAll(payload);
    try writer.interface.flush();
    try serving.await(io);
    try expectPeerClosed(client);
}

test "cancellation during accept and during an accepted body releases ownership" {
    var endpoints = try transport.Endpoints.init(io, 0, 0, 0, null);
    defer endpoints.deinit(io);
    var pending_accept = try io.concurrent(transport.readHttp, .{ io, std.testing.allocator, &endpoints.sdk });
    try std.testing.expectError(error.Canceled, pending_accept.cancel(io));

    var pending_body = try io.concurrent(transport.readHttp, .{ io, std.testing.allocator, &endpoints.sdk });
    var pending = true;
    defer if (pending) {
        if (pending_body.cancel(io)) |request_value| {
            var request = request_value;
            request.deinit(io);
        } else |_| {}
    };
    const client = try endpoints.sdk.socket.address.connect(io, .{ .mode = .stream });
    defer client.close(io);
    var write_buffer: [256]u8 = undefined;
    var writer = client.writer(io, &write_buffer);
    try writer.interface.writeAll("POST / HTTP/1.1\r\nContent-Length: 10\r\nExpect: 100-continue\r\n\r\n");
    try writer.interface.flush();
    var read_buffer: [256]u8 = undefined;
    var reader = client.reader(io, &read_buffer);
    // The interim response proves accept and header parsing completed before cancel.
    try std.testing.expectEqualStrings("HTTP/1.1 100 Continue\r\n\r\n", try reader.interface.take(25));
    const result = pending_body.cancel(io);
    pending = false;
    try std.testing.expectError(error.Canceled, result);
    try expectPeerClosed(client);
}

fn readAndSignal(server: *std.Io.net.Server, completed: *std.Io.Event) transport.ReadError!transport.Request {
    const request = try transport.readHttp(io, std.testing.allocator, server);
    completed.set(io);
    return request;
}

test "select cancellation drains an already owned request" {
    var endpoints = try transport.Endpoints.init(io, 0, 0, 0, null);
    defer endpoints.deinit(io);
    const Result = union(enum) { http: transport.ReadError!transport.Request };
    var results: [1]Result = undefined;
    var select: std.Io.Select(Result) = .init(io, &results);
    defer while (select.cancel()) |result| {
        if (result.http) |request_value| {
            var request = request_value;
            request.deinit(io);
        } else |_| {}
    };
    var completed: std.Io.Event = .unset;
    try select.concurrent(.http, readAndSignal, .{ &endpoints.sdk, &completed });
    const client = try endpoints.sdk.socket.address.connect(io, .{ .mode = .stream });
    defer client.close(io);
    var buffer: [128]u8 = undefined;
    var writer = client.writer(io, &buffer);
    try writer.interface.writeAll("GET /owned HTTP/1.1\r\n\r\n");
    try writer.interface.flush();
    try completed.wait(io);
    const result = select.cancel().?;
    var request = try result.http;
    try std.testing.expectEqualStrings("/owned", request.target);
    request.deinit(io);
    try std.testing.expect(select.cancel() == null);
    try expectPeerClosed(client);
}

test "occupied endpoint reports its address and rolls back prior binds" {
    var reservation = try transport.Endpoints.init(io, 0, 0, 0, null);
    const sdk_address = reservation.sdk.socket.address;
    const dispatch_address = reservation.dispatch.socket.address;
    const game_address = reservation.game.address;
    reservation.deinit(io);
    var failure: transport.BindFailure = undefined;
    {
        var occupied = try sdk_address.listen(io, .{});
        defer occupied.deinit(io);
        try std.testing.expectError(error.AddressInUse, transport.Endpoints.init(io, sdk_address.getPort(), 0, 0, &failure));
        try std.testing.expectEqual(.sdk, failure.endpoint);
        try std.testing.expectEqual(sdk_address.getPort(), failure.address.getPort());
        try std.testing.expectEqual(error.AddressInUse, failure.cause);
    }
    {
        var occupied = try dispatch_address.listen(io, .{});
        defer occupied.deinit(io);
        try std.testing.expectError(error.AddressInUse, transport.Endpoints.init(io, sdk_address.getPort(), dispatch_address.getPort(), 0, &failure));
        try std.testing.expectEqual(.dispatch, failure.endpoint);
        var rebound = try sdk_address.listen(io, .{});
        defer rebound.deinit(io);
    }
    {
        const occupied = try game_address.bind(io, .{ .mode = .dgram, .protocol = .udp });
        defer occupied.close(io);
        try std.testing.expectError(error.AddressInUse, transport.Endpoints.init(io, sdk_address.getPort(), dispatch_address.getPort(), game_address.getPort(), &failure));
        try std.testing.expectEqual(.game, failure.endpoint);
        var rebound_sdk = try sdk_address.listen(io, .{});
        defer rebound_sdk.deinit(io);
        var rebound_dispatch = try dispatch_address.listen(io, .{});
        defer rebound_dispatch.deinit(io);
    }
}

test "Winsock UDP supports std Io send receive cancellation and exclusive binding" {
    var endpoints = try transport.Endpoints.init(io, 0, 0, 0, null);
    defer endpoints.deinit(io);
    const local: std.Io.net.IpAddress = .{ .ip4 = .loopback(0) };
    const client = try local.bind(io, .{ .mode = .dgram, .protocol = .udp });
    defer client.close(io);
    try client.send(io, &endpoints.game.address, "test-udp");
    var server_buffer: [256]u8 = undefined;
    const incoming = try endpoints.game.receive(io, &server_buffer);
    try std.testing.expectEqualStrings("test-udp", incoming.data);
    try std.testing.expect(!incoming.flags.trunc);
    try endpoints.game.send(io, &incoming.from, incoming.data);
    var client_buffer: [256]u8 = undefined;
    const response = try client.receive(io, &client_buffer);
    try std.testing.expectEqualStrings("test-udp", response.data);

    var pending = try io.concurrent(std.Io.net.Socket.receive, .{ &endpoints.game, io, server_buffer[0..] });
    try std.testing.expectError(error.Canceled, pending.cancel(io));
    try std.testing.expectError(error.AddressInUse, endpoints.game.address.bind(io, .{ .mode = .dgram, .protocol = .udp }));
    var failure: transport.BindFailure = undefined;
    try std.testing.expectError(error.AddressInUse, transport.Endpoints.init(io, endpoints.sdk.socket.address.getPort(), 0, 0, &failure));
    try std.testing.expectEqual(.sdk, failure.endpoint);
    try std.testing.expectError(error.AddressInUse, transport.Endpoints.init(io, 0, 0, endpoints.game.address.getPort(), &failure));
    try std.testing.expectEqual(.game, failure.endpoint);
}

test "oversized HTTP head is rejected and HEAD response omits its body" {
    var endpoints = try transport.Endpoints.init(io, 0, 0, 0, null);
    defer endpoints.deinit(io);
    {
        const client = try endpoints.sdk.socket.address.connect(io, .{ .mode = .stream });
        defer client.close(io);
        var buffer: [256]u8 = undefined;
        var writer = client.writer(io, &buffer);
        try writer.interface.writeAll("GET /");
        try writer.interface.splatByteAll('x', 9000);
        try writer.interface.writeAll(" HTTP/1.1\r\n\r\n");
        try writer.interface.flush();
        // The rejection closes the peer. Queue the short fixture before reading
        // so its final write cannot race that expected close on Windows.
        try expectReadFailure(&endpoints.sdk, error.HttpHeadersOversize);
        try expectPeerClosed(client);
    }
    {
        var serving = try io.concurrent(serveBody, .{ &endpoints.sdk, @as([]const u8, ""), std.http.Method.HEAD });
        defer _ = serving.cancel(io) catch {};
        const client = try endpoints.sdk.socket.address.connect(io, .{ .mode = .stream });
        defer client.close(io);
        var write_buffer: [128]u8 = undefined;
        var writer = client.writer(io, &write_buffer);
        try writer.interface.writeAll("HEAD /copy-before-body HTTP/1.1\r\n\r\n");
        try writer.interface.flush();
        var read_buffer: [256]u8 = undefined;
        var reader = client.reader(io, &read_buffer);
        const response = try reader.interface.allocRemaining(std.testing.allocator, .limited(4096));
        defer std.testing.allocator.free(response);
        try std.testing.expect(std.mem.endsWith(u8, response, "\r\n\r\n"));
        try std.testing.expect(std.mem.indexOf(u8, response, "content-length: 8\r\n") != null);
        try serving.await(io);
    }
}
