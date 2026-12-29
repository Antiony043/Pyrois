//! Loopback TCP/UDP integration tests against an isolated temporary data directory.
const std = @import("std");
const core = @import("phaethon");
const protocol = @import("protocol");
const game = @import("game");
const Store = @import("store");
const management_console = @import("management_console.zig");
const Io = std.Io;
const io = std.testing.io;
const gpa = std.testing.allocator;
const codec = protocol.pb;
const pb = codec.main;
const kcp = protocol.kcp;
const game_address: Io.net.IpAddress = .{ .ip4 = .loopback(20501) };
const dispatch_query = "version=" ++ core.client_version ++ "&language=2&channel_id=1&sub_channel_id=1&platform=3";

fn nowMs() i64 {
    return @intCast(@divTrunc(Io.Timestamp.now(io, .awake).nanoseconds, std.time.ns_per_ms));
}

fn waitState(host: *core.Host, expected: core.State) !void {
    const end = nowMs() + 10000;
    while (nowMs() < end) {
        const view = host.snapshot();
        if (view.state == expected) return;
        if (view.state == .failed) {
            std.debug.print("Host failed: {s}\n", .{std.mem.sliceTo(&view.detail, 0)});
            return error.HostFailed;
        }
        try io.sleep(.fromMilliseconds(10), .awake);
    }
    const view = host.snapshot();
    std.debug.print("Host state deadline: wanted {t}, got {t}: {s}\n", .{ expected, view.state, std.mem.sliceTo(&view.detail, 0) });
    return error.Timeout;
}

fn stopHost(host: *core.Host) !void {
    host.requestStop();
    try joinStopped(host);
}

fn joinStopped(host: *core.Host) !void {
    try waitState(host, .stopped);
    const end = nowMs() + 5000;
    while (!host.done.load(.acquire)) {
        if (nowMs() >= end) return error.Timeout;
        try io.sleep(.fromMilliseconds(10), .awake);
    }
    host.join();
    try std.testing.expect(host.future == null);
}

const Fixture = struct {
    tmp: std.testing.TmpDir,
    arena: std.heap.ArenaAllocator,
    host: core.Host,

    fn init() !Fixture {
        var tmp = std.testing.tmpDir(.{ .iterate = true });
        errdefer tmp.cleanup();
        var arena = std.heap.ArenaAllocator.init(gpa);
        errdefer arena.deinit();
        const a = arena.allocator();
        var path_buffer: [std.fs.max_path_bytes]u8 = undefined;
        const directory = path_buffer[0..try tmp.dir.realPath(io, &path_buffer)];
        const config_path = try std.fs.path.join(a, &.{ directory, "phaethon.zon" });
        const assets_path = try Io.Dir.cwd().realPathFileAlloc(io, "assets/phlegon", a);
        // Deliberately insecure n/e/d fixture. Exponent 1 makes RSA blocks
        // inspectable and is never a production key. Construct all 512 bytes here.
        var keys: [512]u8 = @splat(0);
        @memset(keys[0..128], 0xff);
        keys[127] = 0xfd;
        keys[255] = 1;
        @memcpy(keys[256..384], keys[0..128]);
        keys[511] = 1;
        try tmp.dir.writeFile(io, .{ .sub_path = "test.keys", .data = &keys });
        try tmp.dir.writeFile(io, .{ .sub_path = "test.secret", .data = "test-client-secret\n" });
        var config = Io.Writer.Allocating.init(a);
        try std.zon.stringify.serialize(.{
            .data_dir = "data",
            .assets_dir = assets_path,
            .keys_path = "test.keys",
            .client_secret_path = "test.secret",
        }, .{}, &config.writer);
        try tmp.dir.writeFile(io, .{ .sub_path = "phaethon.zon", .data = config.written() });
        return .{ .tmp = tmp, .arena = arena, .host = .{ .io = io, .allocator = gpa, .config_path = config_path } };
    }

    fn deinit(f: *Fixture) void {
        // Normal paths explicitly stop and join. Failure cleanup still requests
        // a stop, with bounded waiting before cancellation of this test's worker.
        if (f.host.future != null) {
            stopHost(&f.host) catch {
                if (f.host.future) |*future| future.cancel(io);
                f.host.future = null;
            };
        }
        f.arena.deinit();
        f.tmp.cleanup();
    }

    fn start(f: *Fixture) !void {
        try f.host.start();
        try waitState(&f.host, .running);
        try std.testing.expect(!f.host.done.load(.acquire));
    }
};

fn httpExchange(a: std.mem.Allocator, port: u16, method: []const u8, target: []const u8, body: []const u8, expected: std.http.Status) ![]const u8 {
    const address: Io.net.IpAddress = .{ .ip4 = .loopback(port) };
    // Windows Threaded 0.17 has no ConnectOptions.timeout implementation;
    // http() bounds and cancels the entire exchange via Io.Select instead.
    const stream = try address.connect(io, .{ .mode = .stream });
    defer stream.close(io);
    var write_buffer: [1024]u8 = undefined;
    var writer = stream.writer(io, &write_buffer);
    try writer.interface.print("{s} {s} HTTP/1.1\r\nHost: 127.0.0.1\r\nContent-Length: {d}\r\nConnection: close\r\n\r\n{s}", .{ method, target, body.len, body });
    try writer.interface.flush();
    var read_buffer: [4096]u8 = undefined;
    var reader = stream.reader(io, &read_buffer);
    const response = try reader.interface.allocRemaining(a, .limited(128 * 1024));
    const status_line = try a.print("HTTP/1.1 {d} {s}\r\n", .{ @backingInt(expected), expected.phrase().? });
    try std.testing.expect(std.mem.startsWith(u8, response, status_line));
    const split = std.mem.find(u8, response, "\r\n\r\n") orelse return error.InvalidHttpResponse;
    return response[split + 4 ..];
}

fn http(a: std.mem.Allocator, port: u16, method: []const u8, target: []const u8, body: []const u8) !std.json.Value {
    const Event = union(enum) { response: anyerror![]const u8, deadline: Io.Cancelable!void };
    var events: [2]Event = undefined;
    var select = Io.Select(Event).init(io, &events);
    defer while (select.cancel()) |_| {};
    try select.concurrent(.response, httpExchange, .{ a, port, method, target, body, .ok });
    try select.concurrent(.deadline, Io.sleep, .{ io, Io.Duration.fromMilliseconds(5000), .awake });
    const bytes = switch (try select.await()) {
        .response => |result| try result,
        .deadline => return error.Timeout,
    };
    return std.json.parseFromSliceLeaky(std.json.Value, a, bytes, .{});
}

// Independent PKCS#1 type-2 construction. With exponent 1 this is also the
// ciphertext; do not use product encrypt to generate the login fixture.
fn encrypted(a: std.mem.Allocator, plain: []const u8) ![]const u8 {
    std.debug.assert(plain.len <= 117);
    var block: [128]u8 = @splat(0xff);
    block[0] = 0;
    block[1] = 2;
    block[127 - plain.len] = 0;
    @memcpy(block[128 - plain.len ..], plain);
    const output = try a.alloc(u8, 172);
    return std.base64.standard.Encoder.encode(output, &block);
}

const Account = struct { id: u32, token: []const u8 };

fn login(a: std.mem.Allocator, name: []const u8, password: []const u8) !std.json.Value {
    const body = try std.json.Stringify.valueAlloc(a, .{ .account = try encrypted(a, name), .password = try encrypted(a, password) }, .{});
    return http(a, 20100, "POST", "/nap_cn/account/ma-passport/api/appLoginByPassword", body);
}

fn accountFrom(value: std.json.Value) !Account {
    try std.testing.expectEqual(0, value.object.get("retcode").?.integer);
    const data = value.object.get("data").?.object;
    return .{
        .id = try std.fmt.parseInt(u32, data.get("user_info").?.object.get("aid").?.string, 10),
        .token = data.get("token").?.object.get("token").?.string,
    };
}

const Incoming = struct {
    command: u16,
    body: []const u8,
    head: codec.stable.PacketHead,
    head_bytes: []const u8,

    fn decode(incoming: Incoming, comptime T: type, a: std.mem.Allocator) !T {
        try std.testing.expectEqual(codec.cmdId(T).?, incoming.command);
        var reader = Io.Reader.fixed(incoming.body);
        return codec.decode(.main, T, a, &reader);
    }
};

// Threaded's Windows batch API cannot currently perform net_send/net_receive
// with timeout. Select uses cancelable blocking operations on worker threads.
fn sendDatagram(socket: *const Io.net.Socket, bytes: []const u8) !void {
    const Event = union(enum) { sent: Io.net.Socket.SendError!void, deadline: Io.Cancelable!void };
    var events: [2]Event = undefined;
    var select = Io.Select(Event).init(io, &events);
    defer while (select.cancel()) |_| {};
    try select.concurrent(.sent, Io.net.Socket.send, .{ socket, io, &game_address, bytes });
    try select.concurrent(.deadline, Io.sleep, .{ io, Io.Duration.fromMilliseconds(3000), .awake });
    return switch (try select.await()) {
        .sent => |result| result,
        .deadline => error.Timeout,
    };
}

fn receiveDatagram(socket: *const Io.net.Socket, bytes: []u8, ms: i64) !Io.net.IncomingMessage {
    const Event = union(enum) { received: Io.net.Socket.ReceiveError!Io.net.IncomingMessage, deadline: Io.Cancelable!void };
    var events: [2]Event = undefined;
    var select = Io.Select(Event).init(io, &events);
    defer while (select.cancel()) |_| {};
    try select.concurrent(.received, Io.net.Socket.receive, .{ socket, io, bytes });
    try select.concurrent(.deadline, Io.sleep, .{ io, Io.Duration.fromMilliseconds(ms), .awake });
    return switch (try select.await()) {
        .received => |result| result,
        .deadline => error.Timeout,
    };
}

const Client = struct {
    socket: Io.net.Socket,
    session: kcp.Session,
    pad: protocol.Xorpad = protocol.Xorpad.initial,
    next_packet: u32 = 1,
    received_packet: u32 = 0,
    disconnect_code: ?u32 = null,

    fn connect() !Client {
        const local: Io.net.IpAddress = .{ .ip4 = .loopback(0) };
        const socket = try local.bind(io, .{ .mode = .dgram, .protocol = .udp });
        errdefer socket.close(io);
        const control = (kcp.Control{ .kind = .connect, .conv = 0, .token = 0, .userdata = 0 }).encode();
        try sendDatagram(&socket, &control);
        var buffer: [1500]u8 = undefined;
        const incoming = try receiveDatagram(&socket, &buffer, 3000);
        try std.testing.expect(incoming.from.eql(&game_address));
        const reply = try kcp.Control.decode(incoming.data);
        try std.testing.expectEqual(kcp.Control.Kind.send_back_conv, reply.kind);
        try std.testing.expect(reply.conv != 0);
        return .{ .socket = socket, .session = kcp.Session.init(gpa, reply.conv, reply.token) };
    }

    fn deinit(client: *Client) void {
        client.session.deinit();
        client.socket.close(io);
    }

    fn flush(client: *Client) !void {
        var output = kcp.Output.init(gpa);
        defer output.deinit();
        try client.session.update(@truncate(@as(u64, @intCast(nowMs()))), &output);
        for (output.datagrams.items) |datagram| try sendDatagram(&client.socket, datagram);
    }

    fn send(client: *Client, a: std.mem.Allocator, message: anytype) !u32 {
        return client.sendBody(a, codec.cmdId(@TypeOf(message)).?, try codec.encodeAlloc(.main, a, message));
    }

    fn sendBody(client: *Client, a: std.mem.Allocator, command: u16, body: []const u8) !u32 {
        const id = client.next_packet;
        client.next_packet += 1;
        const head = try codec.encodeAlloc(.stable, a, codec.stable.PacketHead{ .packet_id = id });
        var frame = Io.Writer.Allocating.init(a);
        try protocol.frame.encode(&frame.writer, command, head, body, &client.pad);
        try client.session.send(frame.written());
        try client.flush();
        return id;
    }

    fn sendNotify(client: *Client, a: std.mem.Allocator, command: u16, body: []const u8) !void {
        const head = try codec.encodeAlloc(.stable, a, codec.stable.PacketHead{ .packet_id = 0 });
        var frame = Io.Writer.Allocating.init(a);
        try protocol.frame.encode(&frame.writer, command, head, body, &client.pad);
        try client.session.send(frame.written());
        try client.flush();
    }

    fn receive(client: *Client, a: std.mem.Allocator) !Incoming {
        return client.readIncoming(a, true);
    }

    fn readIncoming(client: *Client, a: std.mem.Allocator, send_pending: bool) !Incoming {
        const end = nowMs() + 5000;
        while (nowMs() < end) {
            if (try client.session.receive()) |packet| {
                defer gpa.free(packet);
                const frame = try protocol.frame.decode(packet, &client.pad);
                try std.testing.expectEqual(packet.len, frame.consumed);
                var head_reader = Io.Reader.fixed(frame.head);
                const head = try codec.decode(.stable, codec.stable.PacketHead, a, &head_reader);
                if (head.packet_id != 0) {
                    try std.testing.expectEqual(client.received_packet + 1, head.packet_id);
                    client.received_packet = head.packet_id;
                }
                if (send_pending) try client.flush();
                return .{ .command = frame.command, .head = head, .head_bytes = try a.dupe(u8, frame.head), .body = try a.dupe(u8, frame.body) };
            }
            if (send_pending) try client.flush();
            var buffer: [65535]u8 = undefined;
            const incoming = receiveDatagram(&client.socket, &buffer, 20) catch |err| switch (err) {
                error.Timeout => continue,
                else => return err,
            };
            try std.testing.expect(incoming.from.eql(&game_address));
            if (incoming.data.len == kcp.Control.size) {
                const control = try kcp.Control.decode(incoming.data);
                try std.testing.expectEqual(client.session.conv, control.conv);
                try std.testing.expectEqual(client.session.token, control.token);
                if (control.kind == .disconnect) {
                    client.disconnect_code = control.userdata;
                    return error.Disconnected;
                }
                return error.UnexpectedControl;
            }
            try client.session.input(incoming.data, @truncate(@as(u64, @intCast(nowMs()))));
        }
        return error.Timeout;
    }

    fn authenticate(client: *Client, a: std.mem.Allocator, account: Account) !void {
        const client_random: u64 = 0x12345678abcdef01;
        var random: [8]u8 = undefined;
        std.mem.writeInt(u64, &random, client_random, .little);
        _ = try client.send(a, pb.PlayerGetTokenCsReq{
            .account_uid = try a.print("{d}", .{account.id}),
            .token = account.token,
            .rsa_ver = 1,
            .client_rand_key = try encrypted(a, &random),
        });
        const packet = try client.receive(a); // Still decrypts with the initial pad.
        const reply = try packet.decode(pb.PlayerGetTokenScRsp, a);
        // Fixed reference onAuthSucceeded writes both zero-valued PacketHead
        // fields. Checking bytes also catches an accidentally empty head.
        try std.testing.expectEqualSlices(u8, &.{ 0x08, 0x00, 0x58, 0x00 }, packet.head_bytes);
        try std.testing.expectEqual(0, packet.head.packet_id);
        try std.testing.expectEqual(0, packet.head.ack_packet_id);
        try std.testing.expectEqual(0, reply.retcode);
        try std.testing.expectEqual(account.id, reply.uid);
        var block: [128]u8 = undefined;
        try std.base64.standard.Decoder.decode(&block, reply.server_rand_key);
        try std.testing.expectEqualSlices(u8, &.{ 0, 2 }, block[0..2]);
        try std.testing.expectEqual(0, block[119]);
        const server_random = std.mem.readInt(u64, block[120..128], .little);
        var signature: [128]u8 = undefined;
        try std.base64.standard.Decoder.decode(&signature, reply.sign);
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(block[120..128], &digest, .{});
        try std.testing.expectEqualSlices(u8, &digest, signature[96..128]);
        client.pad = protocol.Xorpad.fromSeed(client_random ^ server_random);
    }

    fn enterWorld(client: *Client, a: std.mem.Allocator) !pb.HallSceneData {
        const login_id = try client.send(a, pb.PlayerLoginCsReq{});
        const login_reply = try client.receive(a);
        _ = try login_reply.decode(pb.PlayerLoginScRsp, a);
        try std.testing.expectEqual(login_id, login_reply.head.ack_packet_id);
        const enter_id = try client.send(a, pb.EnterWorldCsReq{});
        const scene_packet = try client.receive(a);
        const scene = try scene_packet.decode(pb.EnterSceneScNotify, a);
        try std.testing.expectEqual(0, scene_packet.head.ack_packet_id);
        const enter_reply = try client.receive(a);
        _ = try enter_reply.decode(pb.EnterWorldScRsp, a);
        try std.testing.expectEqual(enter_id, enter_reply.head.ack_packet_id);
        return scene.scene.?.hall_scene_data.?;
    }

    fn ack(client: *Client, a: std.mem.Allocator, request_id: u32) !void {
        const reply = try client.receive(a);
        try std.testing.expectEqual(codec.cmdId(pb.DummyScRsp).?, reply.command);
        try std.testing.expectEqual(0, reply.body.len);
        try std.testing.expectEqual(request_id, reply.head.ack_packet_id);
    }

    fn avatarChange(client: *Client, a: std.mem.Allocator, request: anytype) !pb.AvatarSync {
        const request_id = try client.send(a, request);
        const notify = try client.receive(a);
        try std.testing.expectEqual(0, notify.head.ack_packet_id);
        const sync = try notify.decode(pb.PlayerSyncScNotify, a);
        try client.ack(a, request_id);
        return sync.avatar orelse error.MissingAvatarSync;
    }
};

test "online submitted operations notify the authenticated client and restore the same instances" {
    var f = try Fixture.init();
    defer f.deinit();
    const a = f.arena.allocator();
    try f.start();
    const account = try accountFrom(try login(a, "test-management", "test-password"));
    var weapon_uid: u32 = undefined;
    var disc_uid: u32 = undefined;
    const disc_source = ".{ .uid = 1, .operation = .{ .discs = .{ .{ .id = 31041, .level = 7, .star = 5, .properties = .{ .{ .key = 11103, .base_value = 550, .add_value = 1 }, .{ .key = 12103, .base_value = 19, .add_value = 3 } } } } } }";
    {
        var client = try Client.connect();
        defer client.deinit();
        try client.authenticate(a, account);
        _ = try client.enterWorld(a);
        const wrong = try manage(&f, .{ .edit = .{ .uid = account.id, .source = ".{ .uid = 999, .operation = .{ .weapons = .{} } }" } }, false);
        try std.testing.expect(!wrong.admin_ok);
        try std.testing.expect(std.mem.find(u8, &wrong.admin_result, "UID 999 与所选 UID 1 不符") != null);
        const bad = try manage(&f, .{ .edit = .{ .uid = account.id, .source = ".{ .uid = 1, .operation = .{ .weapons = .{ .{ .id = 14001, .level = 2, .star = 1, .refine = 1 }, .{ .id = 0, .level = 1, .star = 1, .refine = 1 } } } }" } }, false);
        try std.testing.expect(std.mem.find(u8, &bad.admin_result, "UnknownTemplate") != null);
        _ = try manage(&f, .{ .edit = .{ .uid = account.id, .source = ".{ .uid = 1, .operation = .{ .avatar = .{ .id = 1011, .field = .{ .talents = 2 } } } }" } }, true);
        const edited = try (try client.receive(a)).decode(pb.PlayerSyncScNotify, a);
        try std.testing.expectEqual(2, edited.avatar.?.avatar_list.items[0].unlocked_talent_num);
        _ = try manage(&f, .{ .edit = .{ .uid = account.id, .source = ".{ .uid = 1, .operation = .{ .weapons = .{ .{ .id = 14001, .level = 2, .star = 1, .refine = 1 } } } }" } }, true);
        const weapons = try (try client.receive(a)).decode(pb.PlayerSyncScNotify, a);
        weapon_uid = weapons.item.?.weapon_list.items[0].uid;
        try std.testing.expectEqual(0x10000 + 109, weapon_uid);
        const view = try manage(&f, .{ .edit = .{ .uid = account.id, .source = disc_source } }, true);
        try std.testing.expect(!view.dirty);
        const discs = try (try client.receive(a)).decode(pb.PlayerSyncScNotify, a);
        disc_uid = discs.item.?.equip_list.items[0].uid;
        try std.testing.expectEqual(0x20000, disc_uid);
        try stopHost(&f.host);
    }
    try f.start();
    try std.testing.expect(!f.host.snapshot().online);
    var client = try Client.connect();
    defer client.deinit();
    try client.authenticate(a, account);
    _ = try client.enterWorld(a);
    _ = try client.send(a, pb.GetAvatarDataCsReq{});
    const roster = try (try client.receive(a)).decode(pb.GetAvatarDataScRsp, a);
    try std.testing.expectEqual(2, roster.avatar_list.items[0].unlocked_talent_num);
    _ = try client.send(a, pb.GetWeaponDataCsReq{});
    const weapons = (try (try client.receive(a)).decode(pb.GetWeaponDataScRsp, a)).weapon_list.items;
    try std.testing.expectEqual(110, weapons.len);
    try std.testing.expectEqual(weapon_uid, weapons[109].uid);
    try std.testing.expectEqual(2, weapons[109].level);
    _ = try client.send(a, pb.GetEquipDataCsReq{});
    const discs = (try (try client.receive(a)).decode(pb.GetEquipDataScRsp, a)).equip_list.items;
    try std.testing.expectEqual(1, discs.len);
    try std.testing.expectEqual(disc_uid, discs[0].uid);
    try std.testing.expectEqual(7, discs[0].level);
    try std.testing.expectEqual(11103, discs[0].propertys.items[0].key);
    try std.testing.expectEqual(19, discs[0].sub_propertys.items[0].base_value);
    try std.testing.expectEqual(3, discs[0].sub_propertys.items[0].add_value);

    // An authenticated, idle client sends no UDP after submission. Completion
    // covers the server change and queued notification, before a client read.
    try io.sleep(.fromMilliseconds(100), .awake);
    try f.host.submit(.{ .edit = .{ .uid = account.id, .source = disc_source } });
    const deadline = nowMs() + 3000;
    while (f.host.snapshot().admin_pending) {
        if (nowMs() >= deadline) return error.AdminTimeout;
        try io.sleep(.fromMilliseconds(10), .awake);
    }
    const idle = f.host.snapshot();
    try std.testing.expect(idle.admin_ok and !idle.dirty);
    // Even receiving the notification must not require another client datagram.
    const notification = try (try client.readIncoming(a, false)).decode(pb.PlayerSyncScNotify, a);
    try std.testing.expectEqual(1, notification.item.?.equip_list.items.len);
    _ = try client.send(a, pb.GetEquipDataCsReq{});
    const inventory = try (try client.receive(a)).decode(pb.GetEquipDataScRsp, a);
    try std.testing.expectEqual(2, inventory.equip_list.items.len);
    try stopHost(&f.host);
}

fn manage(f: *Fixture, command: core.ManagementCommand, expect_ok: bool) !core.Snapshot {
    try f.host.submit(command);
    f.host.waitManagement();
    const view = f.host.snapshot();
    if (view.admin_ok != expect_ok) std.debug.print("Management result: {s}\n", .{std.mem.sliceTo(&view.admin_result, 0)});
    try std.testing.expectEqual(expect_ok, view.admin_ok);
    return view;
}

fn copyPlayerView(allocator: std.mem.Allocator) !void {
    var avatars = [_]game.Player.Avatar{.{ .id = @fromBackingInt(1011), .level = 27, .weapon_uid = @fromBackingInt(65536), .equipment = .{ .one = @fromBackingInt(1) } }};
    var weapons = [_]game.Player.Weapon{.{ .uid = @fromBackingInt(65536), .id = @fromBackingInt(14001), .level = 12 }};
    var properties = [_]game.Player.Equipment.Property{.{ .key = 11103, .base_value = 550, .add_value = 1 }};
    var discs = [_]game.Player.Equipment{
        .{ .uid = @fromBackingInt(1), .id = @fromBackingInt(31041), .level = 7, .properties = try .fromSlice(&properties) },
        .{ .uid = @fromBackingInt(2), .id = @fromBackingInt(31041), .level = 15, .properties = try .fromSlice(&properties) },
    };
    const player: game.Player = .{
        .uid = @fromBackingInt(9),
        .avatars = .fromOwnedSlice(&avatars),
        .weapons = .fromOwnedSlice(&weapons),
        .equipment = .fromOwnedSlice(&discs),
    };
    var view = try core.PlayerView.init(allocator, &player);
    defer view.deinit(allocator);
    avatars[0].level = 60;
    weapons[0].level = 60;
    properties[0].base_value = 999;
    try std.testing.expectEqual(9, view.uid);
    try std.testing.expectEqual(27, view.avatars[0].level);
    try std.testing.expectEqual(12, view.weapons[0].level);
    try std.testing.expectEqual(view.weapons[0].uid, view.avatars[0].weapon_uid.get().?);
    try std.testing.expectEqual(view.equipment[0].uid, view.avatars[0].equipment.one.get().?);
    for (view.equipment) |disc| try std.testing.expectEqual(550, disc.properties.constSlice()[0].base_value);
}

test "player view owns nested inventory data and releases partial copies on allocation failure" {
    try std.testing.checkAllAllocationFailures(gpa, copyPlayerView, .{});
}

test "management targets online and offline players, retries only the save and shares the restored calendar" {
    var f = try Fixture.init();
    defer f.deinit();
    const a = f.arena.allocator();
    try f.start();
    _ = try manage(&f, .{ .schedule = ".{ .{ .entrance_id = 9, .zone_id = 690431 } }" }, true);
    var first = try accountFrom(try login(a, "managed-first", "test-password"));
    const second = try accountFrom(try login(a, "managed-second", "test-password"));
    try std.testing.expectEqual(0, (try f.host.accountIds(a)).len);
    const uninitialized = try manage(&f, .{ .inspect = second.id }, false);
    try std.testing.expect(std.mem.find(u8, &uninitialized.admin_result, "PlayerNotFound") != null);
    try std.testing.expect(f.host.takePlayerView() == null);
    {
        var lock = try FileLock.open(a, f.tmp.dir, "data/account-2.pyrois");
        defer lock.close();
        var client = try Client.connect();
        defer client.deinit();
        try std.testing.expectError(error.Disconnected, client.authenticate(a, second));
        try std.testing.expectEqualSlices(u32, &.{second.id}, try f.host.accountIds(a));
        try std.testing.expect(f.host.snapshot().dirty);
        lock.close();
        const saved = try manage(&f, .{ .save = second.id }, true);
        try std.testing.expect(!saved.dirty);
    }
    {
        var b = try Client.connect();
        defer b.deinit();
        try b.authenticate(a, second);
        _ = try b.enterWorld(a);
    }
    {
        var client = try Client.connect();
        defer client.deinit();
        try client.authenticate(a, first);
        _ = try client.enterWorld(a);
        const ids = try f.host.accountIds(a);
        try std.testing.expectEqual(2, ids.len);
        for ([_]u32{ first.id, second.id }) |uid| try std.testing.expect(std.mem.findScalar(u32, ids, uid) != null);

        const first_edit = ".{ .uid = 1, .operation = .{ .avatar = .{ .id = 1011, .field = .{ .talents = 2 } } } }";
        _ = try manage(&f, .{ .edit = .{ .uid = first.id, .source = first_edit } }, true);
        const edited = try (try client.receive(a)).decode(pb.PlayerSyncScNotify, a);
        try std.testing.expectEqual(2, edited.avatar.?.avatar_list.items[0].unlocked_talent_num);
        _ = try manage(&f, .{ .edit = .{ .uid = second.id, .source = first_edit } }, false);
        const second_edit = ".{ .uid = 2, .operation = .{ .avatar = .{ .id = 1011, .field = .{ .talents = 3 } } } }";
        _ = try manage(&f, .{ .edit = .{ .uid = second.id, .source = second_edit } }, true);

        // Inspection reads the saved online state without requiring a client packet,
        // and can independently select a different offline initialized account.
        const first_bytes = try f.tmp.dir.readFileAlloc(io, "data/account-1.pyrois", a, .unlimited);
        const second_bytes = try f.tmp.dir.readFileAlloc(io, "data/account-2.pyrois", a, .unlimited);
        const before_read = f.host.snapshot();
        try std.testing.expect(!before_read.dirty);
        for ([_]Account{ first, second, first }, [_]u32{ 2, 3, 2 }) |account, expected_talents| {
            const read = try manage(&f, .{ .inspect = account.id }, true);
            var player = f.host.takePlayerView() orelse return error.MissingPlayerView;
            defer player.deinit(gpa);
            try std.testing.expectEqual(account.id, player.uid);
            try std.testing.expectEqual(expected_talents, player.avatars[0].talents);
            try std.testing.expectEqual(109, player.weapons.len);
            try std.testing.expect(f.host.takePlayerView() == null);
            try std.testing.expectEqual(before_read.dirty, read.dirty);
            try std.testing.expectEqual(before_read.online, read.online);
            try std.testing.expectEqual(before_read.player_uid, read.player_uid);
        }
        // An unclaimed successful result must not survive a later failed read.
        _ = try manage(&f, .{ .inspect = first.id }, true);
        const unknown = try manage(&f, .{ .inspect = 999 }, false);
        try std.testing.expect(std.mem.find(u8, &unknown.admin_result, "PlayerNotFound") != null);
        try std.testing.expect(f.host.takePlayerView() == null);
        try std.testing.expectEqualSlices(u8, first_bytes, try f.tmp.dir.readFileAlloc(io, "data/account-1.pyrois", a, .unlimited));
        try std.testing.expectEqualSlices(u8, second_bytes, try f.tmp.dir.readFileAlloc(io, "data/account-2.pyrois", a, .unlimited));

        const new_weapon = ".{ .uid = 2, .operation = .{ .weapons = .{ .{ .id = 14001, .level = 4, .star = 1, .refine = 1 } } } }";
        var lock = try FileLock.open(a, f.tmp.dir, "data/account-2.pyrois");
        defer lock.close();
        _ = try manage(&f, .{ .edit = .{ .uid = second.id, .source = new_weapon } }, false);
        lock.close();
        // A repeated creation after the failed save must still be refused once
        // the disk is writable. Only the explicit save commits that first edit.
        _ = try manage(&f, .{ .edit = .{ .uid = second.id, .source = new_weapon } }, false);
        _ = try manage(&f, .{ .save = second.id }, true);

        const rejected = try manage(&f, .{ .schedule = ".{ .{ .entrance_id = 9, .zone_id = 690441 }, .{ .entrance_id = 13, .zone_id = 620671 } }" }, false);
        try std.testing.expectEqual(690431, rejected.schedule_zones[0]);
        try std.testing.expect(std.mem.find(u8, std.mem.sliceTo(&rejected.admin_result, 0), "入口 13") != null);

        const wrong_group = try manage(&f, .{ .schedule = ".{ .{ .entrance_id = 16, .zone_id = 690531 } }" }, false);
        const wrong_group_msg = std.mem.sliceTo(&wrong_group.admin_result, 0);
        try std.testing.expect(std.mem.find(u8, wrong_group_msg, "危局绝境 1") != null);
        try std.testing.expect(std.mem.find(u8, wrong_group_msg, "690531") != null);
        try std.testing.expect(std.mem.find(u8, wrong_group_msg, "危局试炼") != null);
        try std.testing.expect(std.mem.find(u8, wrong_group_msg, "status") == null);

        const unknown_zone = try manage(&f, .{ .schedule = ".{ .{ .entrance_id = 9, .zone_id = 690571 } }" }, false);
        const unknown_zone_msg = std.mem.sliceTo(&unknown_zone.admin_result, 0);
        try std.testing.expect(std.mem.find(u8, unknown_zone_msg, "危局试炼 1") != null);
        try std.testing.expect(std.mem.find(u8, unknown_zone_msg, "690571") != null);
        try std.testing.expect(std.mem.find(u8, unknown_zone_msg, "不存在") != null);

        // Compare Assault period and its battles in pushes and subsequent queries (including entrance 21 rotation 6905711).
        for ([_]u32{ 6905411, 6905711, 690431 }, [_][]const u32{ &.{ 1, 2, 3 }, &.{ 1, 2, 3 }, &.{ 1, 2, 3 } }) |zone, indices| {
            const source = try a.print(".{{ .{{ .entrance_id = 9, .zone_id = {d} }} }}", .{zone});
            _ = try manage(&f, .{ .schedule = source }, true);
            const calendar = try (try client.receive(a)).decode(pb.PlayerSyncScNotify, a);
            const change = calendar.hadal_zone.?.sync_entrance_list.items[5];
            try std.testing.expectEqual(9, change.entrance_id);
            const pushed = change.cur_zone_record_sync.?;
            try std.testing.expectEqual(zone, pushed.zone_id);
            try std.testing.expectEqual(indices.len, pushed.layer_record_list.items.len);
            for (indices, pushed.layer_record_list.items) |index, layer| try std.testing.expectEqual(index, layer.layer_index);
            _ = try client.send(a, pb.GetHadalZoneDataCsReq{});
            const queried = try (try client.receive(a)).decode(pb.GetHadalZoneDataScRsp, a);
            const record = queried.hadal_entrance_list.items[5].cur_zone_record.?;
            try std.testing.expectEqual(zone, record.zone_id);
            try std.testing.expectEqualDeep(pushed.layer_record_list.items, record.layer_record_list.items);
        }

        _ = try manage(&f, .{ .kick = second.id }, false);
        _ = try client.send(a, pb.GetWeaponDataCsReq{});
        const unchanged = try (try client.receive(a)).decode(pb.GetWeaponDataScRsp, a);
        try std.testing.expectEqual(109, unchanged.weapon_list.items.len);
        _ = try manage(&f, .{ .kick = first.id }, true);
        const kick = try client.receive(a);
        try std.testing.expectEqual(codec.cmdId(pb.PlayerKickScNotify).?, kick.command);
        try std.testing.expectEqual(0, kick.head.ack_packet_id);
        const notice = try kick.decode(pb.PlayerKickScNotify, a);
        try std.testing.expectEqual(pb.PlayerKickReason.server_close, notice.reason.?);
        try std.testing.expectError(error.Disconnected, client.receive(a));
        try std.testing.expectEqual(404, client.disconnect_code);
        try std.testing.expect(!f.host.snapshot().online);
        var first_lock = try FileLock.open(a, f.tmp.dir, "data/account-1.pyrois");
        defer first_lock.close();
        const unsaved = try manage(&f, .{ .edit = .{ .uid = first.id, .source = ".{ .uid = 1, .operation = .{ .avatar = .{ .id = 1011, .field = .{ .level = 42 } } } }" } }, false);
        try std.testing.expect(unsaved.dirty);
        first_lock.close();
        const saved = try manage(&f, .{ .save = first.id }, true);
        try std.testing.expect(!saved.dirty);
    }
    {
        // Re-enter as the kicked account while the same host is still running,
        // and verify graceful server shutdown delivers PlayerKickScNotify before KCP disconnect.
        first = try accountFrom(try login(a, "managed-first", "test-password"));
        var returning = try Client.connect();
        defer returning.deinit();
        try returning.authenticate(a, first);
        _ = try returning.enterWorld(a);
        try std.testing.expect(f.host.snapshot().online);
        try std.testing.expectEqual(first.id, f.host.snapshot().player_uid);

        f.host.requestStop();
        try std.testing.expectError(error.ServiceNotRunning, f.host.submit(.{ .kick = first.id }));
        try std.testing.expectError(error.ServiceNotRunning, f.host.submit(.{ .inspect = first.id }));
        const shutdown_kick = try returning.receive(a);
        try std.testing.expectEqual(codec.cmdId(pb.PlayerKickScNotify).?, shutdown_kick.command);
        const shutdown_notice = try shutdown_kick.decode(pb.PlayerKickScNotify, a);
        try std.testing.expectEqual(pb.PlayerKickReason.server_close, shutdown_notice.reason.?);
        try std.testing.expectError(error.Disconnected, returning.receive(a));
    }
    try joinStopped(&f.host);
    try f.start();
    try std.testing.expectEqual(690431, f.host.snapshot().schedule_zones[0]);
    for ([_]Account{ first, second }, [_]u32{ 2, 3 }) |account, expected_talents| {
        _ = try manage(&f, .{ .inspect = account.id }, true);
        var player = f.host.takePlayerView() orelse return error.MissingPlayerView;
        defer player.deinit(gpa);
        try std.testing.expectEqual(account.id, player.uid);
        try std.testing.expectEqual(expected_talents, player.avatars[0].talents);
        try std.testing.expect(!f.host.snapshot().online);
    }
    for ([_]Account{ first, second }, [_]u32{ 2, 3 }) |account, expected_talents| {
        var client = try Client.connect();
        defer client.deinit();
        try client.authenticate(a, account);
        _ = try client.enterWorld(a);
        _ = try client.send(a, pb.GetAvatarDataCsReq{});
        const roster = try (try client.receive(a)).decode(pb.GetAvatarDataScRsp, a);
        try std.testing.expectEqual(expected_talents, roster.avatar_list.items[0].unlocked_talent_num);
        _ = try client.send(a, pb.GetHadalZoneDataCsReq{});
        const calendar = try (try client.receive(a)).decode(pb.GetHadalZoneDataScRsp, a);
        const entrance = calendar.hadal_entrance_list.items[5];
        try std.testing.expectEqual(9, entrance.entrance_id);
        try std.testing.expectEqual(690431, entrance.cur_zone_record.?.zone_id);
        if (account.id == second.id) {
            _ = try client.send(a, pb.GetWeaponDataCsReq{});
            const weapons = (try (try client.receive(a)).decode(pb.GetWeaponDataScRsp, a)).weapon_list.items;
            try std.testing.expectEqual(110, weapons.len);
            try std.testing.expectEqual(0x10000 + 109, weapons[109].uid);
            try std.testing.expectEqual(4, weapons[109].level);
        }
    }
    try stopHost(&f.host);
}

test "saved schema 1 discs and avatar changes can be applied over KCP and restored" {
    var fixture = try Fixture.init();
    defer fixture.deinit();
    const a = fixture.arena.allocator();
    var assets_dir = try Io.Dir.cwd().openDir(io, "assets/phlegon", .{});
    defer assets_dir.close(io);
    var assets = try game.Assets.load(gpa, io, assets_dir);
    defer assets.deinit();
    try fixture.tmp.dir.createDir(io, "data", .default_dir);
    var data_dir = try fixture.tmp.dir.openDir(io, "data", .{ .iterate = true });
    defer data_dir.close(io);
    {
        var store = try Store.open(gpa, io, data_dir, &assets);
        defer store.deinit();
        const record = try store.createOrLogin("test-discs", "test-password");
        const player = try store.ensurePlayer(record);
        for ([_]u32{ 31041, 31141 }, 0..) |id, i| {
            try player.equipment.append(record.arena.allocator(), .{ .id = @fromBackingInt(id), .uid = @fromBackingInt(@as(u32, @intCast(i)) + 0x20000) });
        }
        try store.save(record);
    }
    try fixture.start();
    const account = try accountFrom(try login(a, "test-discs", "test-password"));
    {
        var client = try Client.connect();
        defer client.deinit();
        try client.authenticate(a, account);
        _ = try client.avatarChange(a, pb.EquipmentDressCsReq{ .avatar_id = 1011, .dress_index = 1, .equip_uid = 0x20000 });
        _ = try client.avatarChange(a, pb.EquipmentDressCsReq{ .avatar_id = 1021, .dress_index = 1, .equip_uid = 0x20001 });
        _ = try client.avatarChange(a, pb.EquipmentDressCsReq{ .avatar_id = 1011, .dress_index = 1, .equip_uid = 0x20001 });
        _ = try client.avatarChange(a, pb.AvatarFavoriteCsReq{ .avatar_id = 1021, .is_favorite = true });
        _ = try client.avatarChange(a, pb.AvatarUnlockAwakeCsReq{ .avatar_id = 1021 });
        _ = try client.avatarChange(a, pb.AvatarSkinDressCsReq{ .avatar_id = 1011, .avatar_skin_id = 3110110 });
        const mod_id = try client.send(a, pb.ModAvatarCsReq{ .control_avatar_id = 2021, .control_guise_avatar_id = 1011 });
        _ = try (try client.receive(a)).decode(pb.PlayerSyncScNotify, a);
        try client.ack(a, mod_id);
        try stopHost(&fixture.host);
    }
    try fixture.start();
    {
        var client = try Client.connect();
        defer client.deinit();
        try client.authenticate(a, account);
        const hall = try client.enterWorld(a);
        try std.testing.expectEqual(1011, hall.control_guise_avatar_id);
        _ = try client.send(a, pb.GetAvatarDataCsReq{});
        const avatars = (try (try client.receive(a)).decode(pb.GetAvatarDataScRsp, a)).avatar_list.items;
        var restored: usize = 0;
        for (avatars) |avatar| switch (avatar.id) {
            1011 => {
                try std.testing.expectEqual(3110110, avatar.avatar_skin_id);
                try std.testing.expectEqual(0x20001, avatar.dressed_equip_list.items[0].equip_uid);
                restored += 1;
            },
            1021 => {
                try std.testing.expect(avatar.is_favorite and avatar.is_awake_enabled);
                try std.testing.expectEqual(102100, avatar.awake_id);
                try std.testing.expectEqual(0x20000, avatar.dressed_equip_list.items[0].equip_uid);
                restored += 1;
            },
            else => {},
        };
        try std.testing.expectEqual(2, restored);
        try stopHost(&fixture.host);
    }
}

test "schema 1 without quick teams accepts edits, restores the lineup and enters stable battle over KCP" {
    var fixture = try Fixture.init();
    defer fixture.deinit();
    const a = fixture.arena.allocator();
    try fixture.start();
    const account = try accountFrom(try login(a, "test-team", "test-password"));
    {
        var client = try Client.connect();
        defer client.deinit();
        try client.authenticate(a, account);
        _ = try client.enterWorld(a);
        // An empty repeated quick_teams field encodes as zero bytes, matching pre-quick-team schema 1 saves.
        try stopHost(&fixture.host);
    }
    // Simulate an existing data directory that lacks a version marker file.
    const data_dir = try fixture.tmp.dir.openDir(io, "data", .{});
    defer data_dir.close(io);
    try data_dir.deleteFile(io, Store.Upgrade.marker);
    var name_buffer: [32]u8 = undefined;
    const save_name = Store.filename(account.id, &name_buffer);
    const old_save = try data_dir.readFileAlloc(io, save_name, a, .unlimited);
    try fixture.start();
    {
        const snapshots = try data_dir.openDir(io, Store.Upgrade.snapshots_dir, .{ .iterate = true });
        defer snapshots.close(io);
        var iter = snapshots.iterate();
        const snapshot = (try iter.next(io)).?;
        try std.testing.expect(std.mem.startsWith(u8, snapshot.name, "snapshot-"));
        const backup = try snapshots.openDir(io, snapshot.name, .{});
        defer backup.close(io);
        try std.testing.expectEqualSlices(u8, old_save, try backup.readFileAlloc(io, save_name, a, .unlimited));
        try std.testing.expect(try iter.next(io) == null);
    }
    {
        var client = try Client.connect();
        defer client.deinit();
        try client.authenticate(a, account);
        const initial_hall = try client.enterWorld(a);
        try std.testing.expectEqual(game.Player.default_guise_id, initial_hall.control_guise_avatar_id);
        _ = try client.send(a, pb.GetMiscDataCsReq{});
        const misc = (try (try client.receive(a)).decode(pb.GetMiscDataScRsp, a)).data.?;
        const slots = misc.quick_team.?.quick_team_list.items;
        try std.testing.expectEqual(20, slots.len);
        try std.testing.expectEqual(0, slots[19].avatar_list.items[0].avatar_id);
        var slot: pb.QuickTeam = .{ .slot = 20 };
        try slot.avatar_list.append(a, .{ .avatar_id = 1021 });
        try slot.avatar_list.append(a, .{ .avatar_id = 1011 });
        try slot.buddy_list.append(a, .{ .buddy_id = 50002 });
        var team: pb.QuickTeamData = .{};
        try team.quick_team_list.append(a, slot);
        const edit = try client.send(a, pb.QuickTeamEditCsReq{ .quick_team = team });
        _ = try (try client.receive(a)).decode(pb.PlayerSyncScNotify, a);
        try client.ack(a, edit);
        const rename = try client.send(a, pb.QuickTeamModNameCsReq{ .slot = 20, .name = "测试队" });
        const updated = try (try client.receive(a)).decode(pb.PlayerSyncScNotify, a);
        try std.testing.expectEqualStrings("测试队", updated.misc.?.quick_team.?.quick_team_list.items[0].name);
        try client.ack(a, rename);
        var pg_req: pb.ModPostGirlCsReq = .{ .post_girl_random_toggle = true };
        try pg_req.show_post_girl_id_list.appendSlice(a, &.{ 3510000, game.Player.default_post_girl_id });
        const pg_id = try client.send(a, pg_req);
        const pg_sync = try (try client.receive(a)).decode(pb.PlayerSyncScNotify, a);
        try std.testing.expectEqualSlices(u32, &.{ 3510000, game.Player.default_post_girl_id }, pg_sync.misc.?.post_girl.?.show_post_girl_id_list.items);
        try std.testing.expect(pg_sync.misc.?.post_girl.?.post_girl_random_toggle);
        try client.ack(a, pg_id);
        try stopHost(&fixture.host);
    }
    try fixture.start();
    var client = try Client.connect();
    defer client.deinit();
    try client.authenticate(a, account);
    const hall = try client.enterWorld(a);
    _ = try client.send(a, pb.GetMiscDataCsReq{});
    const misc = (try (try client.receive(a)).decode(pb.GetMiscDataScRsp, a)).data.?;
    try std.testing.expectEqualSlices(u32, &.{ 3510000, game.Player.default_post_girl_id }, misc.post_girl.?.show_post_girl_id_list.items);
    try std.testing.expect(misc.post_girl.?.post_girl_random_toggle);
    const slot = misc.quick_team.?.quick_team_list.items[19];
    try std.testing.expectEqualStrings("测试队", slot.name);
    for (slot.avatar_list.items, [_]u32{ 1021, 1011, 0 }) |member, expected| try std.testing.expectEqual(expected, member.avatar_id);
    try std.testing.expectEqual(50002, slot.buddy_list.items[0].buddy_id);
    _ = try client.send(a, pb.GetHadalZoneDataCsReq{});
    const data = try (try client.receive(a)).decode(pb.GetHadalZoneDataScRsp, a);
    const zone = for (data.hadal_entrance_list.items) |entry| {
        if (entry.entrance_id == 2) break entry.cur_zone_record.?;
    } else return error.MissingStableEntrance;
    try std.testing.expectEqual(61001, zone.zone_id);
    var start: pb.StartHadalZoneBattleCsReq = .{ .zone_id = zone.zone_id, .layer_index = zone.layer_record_list.items[0].layer_index, .first_room_buddy_id = slot.buddy_list.items[0].buddy_id };
    for (slot.avatar_list.items) |member| if (member.avatar_id != 0) {
        try start.first_room_avatar_id_list.append(a, member.avatar_id);
    };
    const enter_id = try client.send(a, start);
    const battle = try (try client.receive(a)).decode(pb.EnterSceneScNotify, a);
    try std.testing.expectEqual(9, battle.scene.?.scene_type);
    try std.testing.expectEqual(1021, battle.dungeon.?.avatar_list.items[0].avatar_id);
    try std.testing.expectEqual(1011, battle.dungeon.?.avatar_list.items[1].avatar_id);
    try std.testing.expect(battle.dungeon.?.avatar_list.items[1].properties.items.len > 0);
    const response = try client.receive(a);
    try std.testing.expectEqual(enter_id, response.head.ack_packet_id);
    try std.testing.expectEqual(0, (try response.decode(pb.StartHadalZoneBattleScRsp, a)).retcode);
    _ = try client.send(a, pb.EndBattleCsReq{ .fight_result = .{ .result = 1 } });
    const finished = try (try client.receive(a)).decode(pb.DungeonQuestFinishedScNotify, a);
    try std.testing.expectEqual(battle.dungeon.?.quest_id, finished.quest_id);
    try std.testing.expectEqual(4, finished.rank);
    try std.testing.expect((try (try client.receive(a)).decode(pb.EndBattleScRsp, a)).fight_settle != null);
    const leave = try client.send(a, pb.LeaveCurSceneCsReq{});
    const returned = try (try client.receive(a)).decode(pb.EnterSceneScNotify, a);
    try std.testing.expectEqual(hall.section_id, returned.scene.?.hall_scene_data.?.section_id);
    try client.ack(a, leave);
    // Rejected drill emits non-zero DummyScRsp retcode. The same session can still train.
    const drill_id = try client.send(a, pb.StartTrainingQuestCsReq{ .quest_id = 99999999, .avatar_id_list = start.first_room_avatar_id_list });
    const drill_rsp = try client.receive(a);
    try std.testing.expectEqual(drill_id, drill_rsp.head.ack_packet_id);
    const drill_dummy = try drill_rsp.decode(pb.DummyScRsp, a);
    try std.testing.expectEqual(pb.Retcode.quest_not_found.int(), drill_dummy.retcode);
    const train_id = try client.send(a, pb.StartTrainingQuestCsReq{ .quest_id = 12254000, .avatar_id_list = start.first_room_avatar_id_list });
    const training = try (try client.receive(a)).decode(pb.EnterSceneScNotify, a);
    try std.testing.expectEqual(19800014, training.scene.?.scene_id);
    try std.testing.expectEqual(2, training.dungeon.?.dungeon_package_info.?.avatar_list.items.len);
    try client.ack(a, train_id);
    const exit_id = try client.send(a, pb.LeaveCurSceneCsReq{});
    const back = try (try client.receive(a)).decode(pb.EnterSceneScNotify, a);
    try std.testing.expectEqual(hall.section_id, back.scene.?.hall_scene_data.?.section_id);
    try client.ack(a, exit_id);
    try stopHost(&fixture.host);
}

test "unsupported game requests get receipt only and do not stall following login" {
    const Trace = struct {
        var events: [32]core.GameTrace = undefined;
        var count: usize = 0;
        var continuous = true;
        fn observe(sequence: u64, event: core.GameTrace) void {
            continuous = continuous and sequence == count + 1;
            if (count < events.len) events[count] = event;
            count += 1;
        }
    };
    var fixture = try Fixture.init();
    defer fixture.deinit();
    const a = fixture.arena.allocator();
    Trace.count = 0;
    Trace.continuous = true;
    fixture.host.on_game_trace = Trace.observe;
    try fixture.start();
    const account = try accountFrom(try login(a, "test-receipt", "test-password"));
    var client = try Client.connect();
    defer client.deinit();
    try client.authenticate(a, account);

    // An unhandled command gets a receipt without a typed business response.
    const unknown_id = try client.sendBody(a, 65535, "");
    try client.ack(a, unknown_id);

    // Put an unsupported notification and a valid login in one UDP datagram.
    // packet_id=0 must not produce a logical reply or defer the later login.
    const login_id = client.next_packet;
    client.next_packet += 1;
    for ([_]struct { command: u16, packet_id: u32 }{
        .{ .command = 65535, .packet_id = 0 },
        .{ .command = codec.cmdId(pb.PlayerLoginCsReq).?, .packet_id = login_id },
    }) |request| {
        const head = try codec.encodeAlloc(.stable, a, codec.stable.PacketHead{ .packet_id = request.packet_id });
        var frame = Io.Writer.Allocating.init(a);
        try protocol.frame.encode(&frame.writer, request.command, head, "", &client.pad);
        try client.session.send(frame.written());
    }
    var output = kcp.Output.init(gpa);
    defer output.deinit();
    try client.session.update(@truncate(@as(u64, @intCast(nowMs()))), &output);
    var batch = Io.Writer.Allocating.init(a);
    for (output.datagrams.items) |datagram| try batch.writer.writeAll(datagram);
    try sendDatagram(&client.socket, batch.written());
    const login_reply = try client.receive(a);
    _ = try login_reply.decode(pb.PlayerLoginScRsp, a);
    try std.testing.expectEqual(login_id, login_reply.head.ack_packet_id);
    try std.testing.expectEqual(2, login_reply.head.packet_id);
    // Two IDs corresponding to VideoGetInfo and AbyssGetData have different contracts.
    const video_id = try client.sendBody(a, codec.cmdId(pb.VideoGetInfoCsReq).?, "");
    const video_reply = try client.receive(a);
    try std.testing.expectEqual(video_id, video_reply.head.ack_packet_id);
    const video = try video_reply.decode(pb.VideoGetInfoScRsp, a);
    try std.testing.expectEqual(0, video.video_key_map.items.len);
    try std.testing.expectEqual(7, video.video_key_v2_map.items.len);
    try client.ack(a, try client.sendBody(a, codec.cmdId(pb.AbyssGetDataCsReq).?, ""));
    _ = try client.enterWorld(a);
    try stopHost(&fixture.host);

    // Inspect only after the service thread has joined. The two occurrences of
    // 65535 must be distinguishable even when the second requests no reply.
    const first = [_]core.GameTrace{
        .{ .kind = .begin },
        .{ .kind = .auth, .cmd = codec.cmdId(pb.PlayerGetTokenCsReq).? },
        .{ .kind = .queued, .cmd = codec.cmdId(pb.PlayerGetTokenScRsp).? },
        .{ .kind = .rx, .cmd = 65535, .packet = unknown_id },
        .{ .kind = .queued, .cmd = codec.cmdId(pb.DummyScRsp).?, .packet = 1, .ack = unknown_id },
        .{ .kind = .rx, .cmd = 65535 },
        .{ .kind = .rx, .cmd = codec.cmdId(pb.PlayerLoginCsReq).?, .packet = login_id },
        .{ .kind = .queued, .cmd = codec.cmdId(pb.PlayerLoginScRsp).?, .packet = 2, .ack = login_id },
    };
    try std.testing.expect(Trace.continuous and Trace.count > first.len and Trace.count <= Trace.events.len);
    try std.testing.expectEqualSlices(core.GameTrace, &first, Trace.events[0..first.len]);
    try std.testing.expectEqual(.end, Trace.events[Trace.count - 1].kind);
}

test "reconnecting without a disconnect saves the old session and preserves single account state" {
    var fixture = try Fixture.init();
    defer fixture.deinit();
    const a = fixture.arena.allocator();
    try fixture.start();
    const account = try accountFrom(try login(a, "test-reconnect", "test-password"));
    {
        var client = try Client.connect();
        defer client.deinit(); // Close UDP without the optional disconnect control.
        try client.authenticate(a, account);
        _ = try client.enterWorld(a);
        var position = [_]f64{ 25, 1, -3 };
        var rotation = [_]f64{ 0, 90, 0 };
        try client.ack(a, try client.send(a, pb.SavePosInMainCityCsReq{
            .section_id = 1,
            .real_save = true,
            .position = .{ .position = .fromOwnedSlice(&position), .rotation = .fromOwnedSlice(&rotation) },
        }));
        const time_id = try client.send(a, pb.ModMainCityTimeCsReq{ .time_period = 3 });
        _ = try (try client.receive(a)).decode(pb.HallRefreshScNotify, a);
        try client.ack(a, time_id);
    }
    // The host stays running. A new UDP endpoint must not be locked out by
    // an authenticated client that has already gone away.
    {
        var client = try Client.connect();
        defer client.deinit();
        try client.authenticate(a, account);
        const hall = try client.enterWorld(a);
        try std.testing.expectEqual(1080, hall.scene_time_in_minutes);
        try std.testing.expectEqual(25, hall.position.?.position.items[0]);
        try std.testing.expect(!fixture.host.snapshot().dirty);
    }
    const second = try accountFrom(try login(a, "test-reconnect-other", "test-password"));
    {
        var client = try Client.connect();
        defer client.deinit();
        try client.authenticate(a, second);
        const hall = try client.enterWorld(a);
        try std.testing.expectEqual(360, hall.scene_time_in_minutes);
        try std.testing.expect(hall.position == null);
    }
    try stopHost(&fixture.host);
    try fixture.start();
    {
        var client = try Client.connect();
        defer client.deinit();
        try client.authenticate(a, account);
        const hall = try client.enterWorld(a);
        try std.testing.expectEqual(1080, hall.scene_time_in_minutes);
        try std.testing.expectEqual(25, hall.position.?.position.items[0]);
    }
    try stopHost(&fixture.host);
}

test "Host TCP dispatch and KCP persistence" {
    var fixture = try Fixture.init();
    defer fixture.deinit();
    const a = fixture.arena.allocator();
    var assets_dir = try Io.Dir.cwd().openDir(io, "assets/phlegon", .{});
    defer assets_dir.close(io);
    var assets = try game.Assets.load(gpa, io, assets_dir);
    defer assets.deinit();
    try fixture.start();
    try std.testing.expectError(error.AlreadyRunning, fixture.host.start());
    const sdk = try http(a, 20100, "GET", "/nap_cn/mdk/shield/api/loadConfig", "");
    try std.testing.expectEqual(0, sdk.object.get("retcode").?.integer);
    try std.testing.expectEqualStrings("nap_cn", sdk.object.get("data").?.object.get("game_key").?.string);
    const first = try accountFrom(try login(a, "test-first", "test-password"));
    const second = try accountFrom(try login(a, "test-second", "other-password"));
    try std.testing.expectEqual(1, first.id);
    try std.testing.expectEqual(2, second.id);
    try std.testing.expect(!std.mem.eql(u8, first.token, second.token));
    const bad_password = try login(a, "test-first", "wrong-password");
    try std.testing.expectEqual(-101, bad_password.object.get("retcode").?.integer);
    const bad_token = try http(a, 20100, "POST", "/account/ma-passport/token/verifySToken", "{\"mid\":\"1\",\"stoken\":\"wrong-token\"}");
    try std.testing.expectEqual(-101, bad_token.object.get("retcode").?.integer);
    const verify_body = try std.json.Stringify.valueAlloc(a, .{ .mid = "1", .stoken = first.token }, .{});
    _ = try accountFrom(try http(a, 20100, "POST", "/account/ma-passport/token/verifySToken", verify_body));
    const combo_data = try std.json.Stringify.valueAlloc(a, .{ .uid = "1", .token = first.token }, .{});
    const combo_body = try std.json.Stringify.valueAlloc(a, .{ .data = combo_data }, .{});
    const combo = try http(a, 20100, "POST", "/nap_cn/combo/granter/login/v2/login", combo_body);
    try std.testing.expectEqual(0, combo.object.get("retcode").?.integer);
    try std.testing.expectEqualStrings(first.token, combo.object.get("data").?.object.get("combo_token").?.string);
    const cross_account_body = try std.json.Stringify.valueAlloc(a, .{ .mid = "1", .stoken = second.token }, .{});
    const cross_account = try http(a, 20100, "POST", "/account/ma-passport/token/verifySToken", cross_account_body);
    try std.testing.expectEqual(-101, cross_account.object.get("retcode").?.integer);
    const rejected = try http(a, 12401, "GET", "/query_dispatch?version=CNBetaWin3.4.3&language=2&channel_id=1&sub_channel_id=1&platform=3", "");
    try std.testing.expectEqual(72, rejected.object.get("retcode").?.integer);
    // Verify HEAD probes on dispatch and gateway endpoints before GET.
    const dispatch_head = try httpExchange(a, 12401, "HEAD", "/query_dispatch?" ++ dispatch_query ++ "&", "", .ok);
    try std.testing.expectEqual(0, dispatch_head.len);
    const incomplete = try httpExchange(a, 12401, "HEAD", "/query_gateway/pyrois", "", .bad_request);
    try std.testing.expectEqual(0, incomplete.len);
    const dispatch = try http(a, 12401, "GET", "/query_dispatch?" ++ dispatch_query, "");
    try std.testing.expectEqual(0, dispatch.object.get("retcode").?.integer);
    const gateway = try http(a, 12401, "GET", "/query_gateway/pyrois?" ++ dispatch_query ++ "&rsa_ver=1&seed=testseed&token=testtoken", "");
    const content = gateway.object.get("content").?.string;
    const ciphertext = try a.alloc(u8, try std.base64.standard.Decoder.calcSizeForSlice(content));
    try std.base64.standard.Decoder.decode(ciphertext, content);
    var plain = Io.Writer.Allocating.init(a);
    var offset: usize = 0;
    while (offset < ciphertext.len) : (offset += 128) {
        const block = ciphertext[offset..][0..128];
        try std.testing.expectEqualSlices(u8, &.{ 0, 2 }, block[0..2]);
        const separator = std.mem.findScalarPos(u8, block, 2, 0) orelse return error.InvalidCiphertext;
        try plain.writer.writeAll(block[separator + 1 ..]);
    }
    const gateway_data = try std.json.parseFromSliceLeaky(std.json.Value, a, plain.written(), .{});
    try std.testing.expectEqualStrings("test-client-secret", gateway_data.object.get("client_secret_key").?.string);
    try std.testing.expectEqual(20501, gateway_data.object.get("gateway").?.object.get("port").?.integer);
    {
        var rejected_client = try Client.connect();
        defer rejected_client.deinit();
        try std.testing.expectError(error.Disconnected, rejected_client.authenticate(a, .{ .id = first.id, .token = "wrong-token" }));
        try std.testing.expectEqual(0, fixture.host.snapshot().player_uid);
    }
    {
        var client = try Client.connect();
        defer client.deinit();
        try client.authenticate(a, first);
        const hall = try client.enterWorld(a);
        try std.testing.expectEqual(1, hall.section_id);
        try std.testing.expectEqual(360, hall.scene_time_in_minutes);
        try std.testing.expectEqual(41, hall.npc_list.items.len);
        // This response exceeds one UDP payload and exercises actual reassembly.
        const avatar_id = try client.send(a, pb.GetAvatarDataCsReq{});
        const avatars = try client.receive(a);
        try std.testing.expect(avatars.body.len > kcp.mss);
        try std.testing.expectEqual(avatar_id, avatars.head.ack_packet_id);
        const roster = (try avatars.decode(pb.GetAvatarDataScRsp, a)).avatar_list.items;
        try std.testing.expectEqual(67, roster.len);
        _ = try client.avatarChange(a, pb.WeaponDressCsReq{ .avatar_id = roster[0].id, .weapon_uid = 0x10000 });
        _ = try client.avatarChange(a, pb.WeaponDressCsReq{ .avatar_id = roster[1].id, .weapon_uid = 0x10001 });
        const swap = try client.avatarChange(a, pb.WeaponDressCsReq{ .avatar_id = roster[0].id, .weapon_uid = 0x10001 });
        try std.testing.expectEqual(2, swap.avatar_list.items.len);
        var position = [_]f64{ 12.5, 1, -3 };
        var rotation = [_]f64{ 0, 90, 0 };
        try client.ack(a, try client.send(a, pb.SavePosInMainCityCsReq{
            .section_id = 1,
            .real_save = true,
            .position = .{ .position = .fromOwnedSlice(&position), .rotation = .fromOwnedSlice(&rotation) },
        }));
        const time_id = try client.send(a, pb.ModMainCityTimeCsReq{ .time_period = 2 });
        const refresh = try (try client.receive(a)).decode(pb.HallRefreshScNotify, a);
        try std.testing.expectEqual(720, refresh.scene_time_in_minutes);
        try client.ack(a, time_id);
        // No further client messages or explicit save: the gateway persists the batch.
        const due = nowMs() + 5000;
        while (fixture.host.snapshot().dirty) {
            if (nowMs() >= due) return error.GameSaveTimeout;
            try io.sleep(.fromMilliseconds(10), .awake);
        }
        const saved_bytes = try fixture.tmp.dir.readFileAlloc(io, "data/account-1.pyrois", a, .unlimited);
        const persisted = try Store.decodeRecord(gpa, saved_bytes, first.id, &assets);
        defer Store.destroyRecord(gpa, persisted);
        try std.testing.expectEqual(720, persisted.data.player.?.city_time.minutes);
        try stopHost(&fixture.host);
    }
    // Starting the same Host again also proves that all three listeners closed.
    try fixture.start();
    const restored_account = try accountFrom(try login(a, "test-first", "test-password"));
    try std.testing.expectEqual(first.id, restored_account.id);
    try std.testing.expectEqualStrings(first.token, restored_account.token);
    {
        var client = try Client.connect();
        defer client.deinit();
        try client.authenticate(a, restored_account);
        const hall = try client.enterWorld(a);
        try std.testing.expectEqual(720, hall.scene_time_in_minutes);
        try std.testing.expectEqual(12.5, hall.position.?.position.items[0]);
        try std.testing.expectEqual(90, hall.position.?.rotation.items[1]);
        _ = try client.send(a, pb.GetAvatarDataCsReq{});
        const roster = try (try client.receive(a)).decode(pb.GetAvatarDataScRsp, a);
        try std.testing.expectEqual(1011, roster.avatar_list.items[0].id);
        try std.testing.expectEqual(0x10001, roster.avatar_list.items[0].cur_weapon_uid);
        try std.testing.expectEqual(0x10000, roster.avatar_list.items[1].cur_weapon_uid);
        _ = try client.avatarChange(a, pb.WeaponUnDressCsReq{ .avatar_id = roster.avatar_list.items[1].id });
        try stopHost(&fixture.host);
    }
    try fixture.start();
    {
        var client = try Client.connect();
        defer client.deinit();
        try client.authenticate(a, second);
        const hall = try client.enterWorld(a);
        try std.testing.expectEqual(360, hall.scene_time_in_minutes);
        try std.testing.expect(hall.position == null);
        try std.testing.expectEqual(second.id, fixture.host.snapshot().player_uid);
        try stopHost(&fixture.host);
    }
    var data_dir = try fixture.tmp.dir.openDir(io, "data", .{ .iterate = true });
    defer data_dir.close(io);
    var saved = try Store.open(gpa, io, data_dir, &assets);
    defer saved.deinit();
    try std.testing.expectEqual(720, saved.getById(first.id).?.data.player.?.city_time.minutes);
    try std.testing.expectEqual(12.5, saved.getById(first.id).?.data.player.?.hall.transform.?.position.x);
    try std.testing.expectEqual(360, saved.getById(second.id).?.data.player.?.city_time.minutes);
    try std.testing.expect(saved.getById(second.id).?.data.player.?.hall.transform == null);
    try std.testing.expectEqual(.none, saved.getById(second.id).?.data.player.?.avatars.items[0].weapon_uid);
    var output: Io.Writer.Allocating = .init(a);
    try Store.exportSaved(io, data_dir, first.id, &assets, gpa, &output.writer);
    const Export = struct { player: struct { avatars: []const struct { id: u32, weapon_uid: u32 } } };
    var diagnostics: std.zon.parse.Diagnostics = undefined;
    const exported = try std.zon.parse.fromSlice(Export, .{ .gpa = gpa, .arena = a, .source = try a.dupeSentinel(u8, output.written(), 0), .ignore_unknown_fields = true, .diagnostics = &diagnostics });
    try std.testing.expectEqual(1011, exported.player.avatars[0].id);
    try std.testing.expectEqual(0x10001, exported.player.avatars[0].weapon_uid);
    try std.testing.expectEqual(0, exported.player.avatars[1].weapon_uid);
}

// Windows SDK CreateFileW, with FILE_SHARE_READ only. Denying WRITE and DELETE
// makes Atomic.replace fail against a real open target, without replacing IO.
const FileLock = struct {
    const windows = std.os.windows;
    extern "kernel32" fn CreateFileW([*:0]const u16, u32, u32, ?*anyopaque, u32, u32, ?windows.HANDLE) callconv(.winapi) windows.HANDLE;
    extern "kernel32" fn CloseHandle(windows.HANDLE) callconv(.winapi) c_int;

    handle: ?windows.HANDLE,

    fn open(a: std.mem.Allocator, dir: Io.Dir, sub_path: []const u8) !FileLock {
        const path = try dir.realPathFileAlloc(io, sub_path, a);
        const wide = try std.unicode.utf8ToUtf16LeAllocZ(a, path);
        const handle = CreateFileW(wide, 0x80000000, 1, null, 3, 0x80, null);
        if (handle == windows.INVALID_HANDLE_VALUE) return error.OpenLockFailed;
        return .{ .handle = handle };
    }

    fn close(lock: *FileLock) void {
        if (lock.handle) |handle| {
            if (CloseHandle(handle) == 0) @panic("Closing this test's file lock failed");
        }
        lock.handle = null;
    }
};

test "a saved player can reconnect and stop while its account file is held for reading" {
    var fixture = try Fixture.init();
    defer fixture.deinit();
    const a = fixture.arena.allocator();
    try fixture.start();
    const account = try accountFrom(try login(a, "test-clean-disconnect", "test-password"));
    var first = try Client.connect();
    defer first.deinit();
    try first.authenticate(a, account);
    try std.testing.expect(!fixture.host.snapshot().dirty);

    var lock = try FileLock.open(a, fixture.tmp.dir, "data/account-1.pyrois");
    defer lock.close();
    var second = try Client.connect();
    defer second.deinit();
    try second.authenticate(a, account);
    try stopHost(&fixture.host);
}

test "Host retains unsaved player after Windows replacement failure and retries shutdown save" {
    var fixture = try Fixture.init();
    defer fixture.deinit();
    const a = fixture.arena.allocator();
    try fixture.start();
    const account = try accountFrom(try login(a, "test-save-failure", "test-password"));
    {
        var client = try Client.connect();
        defer client.deinit();
        try client.authenticate(a, account);
        const before = try fixture.tmp.dir.readFileAlloc(io, "data/account-1.pyrois", a, .unlimited);
        var lock = try FileLock.open(a, fixture.tmp.dir, "data/account-1.pyrois");
        defer lock.close();
        const time_id = try client.send(a, pb.ModMainCityTimeCsReq{ .time_period = 3 });
        const refresh = try (try client.receive(a)).decode(pb.HallRefreshScNotify, a);
        try std.testing.expectEqual(1080, refresh.scene_time_in_minutes);
        try client.ack(a, time_id);
        const save_deadline = nowMs() + 5000;
        while (std.mem.find(u8, &fixture.host.snapshot().detail, "保存失败") == null) {
            if (nowMs() >= save_deadline) return error.MissingAutosaveFailure;
            try io.sleep(.fromMilliseconds(10), .awake);
        }
        // Replacing a connection must not discard the dirty player if the
        // outgoing session's save fails. No new session may authenticate.
        try std.testing.expectError(error.Timeout, Client.connect());
        try std.testing.expect(fixture.host.snapshot().dirty);
        try std.testing.expectEqual(account.id, fixture.host.snapshot().player_uid);
        fixture.host.requestSave();
        const end = nowMs() + 5000;
        while (fixture.host.snapshot().save_pending) {
            if (nowMs() >= end) return error.Timeout;
            try io.sleep(.fromMilliseconds(10), .awake);
        }
        const save_failure = fixture.host.snapshot();
        try std.testing.expectEqual(core.State.running, save_failure.state);
        try std.testing.expect(save_failure.dirty);
        try std.testing.expectEqual(account.id, save_failure.player_uid);
        try std.testing.expect(std.mem.find(u8, std.mem.sliceTo(&save_failure.detail, 0), "保存失败") != null);
        fixture.host.requestStop();
        try waitState(&fixture.host, .save_failed);
        const stop_failure = fixture.host.snapshot();
        try std.testing.expect(!fixture.host.done.load(.acquire));
        try std.testing.expect(stop_failure.dirty);
        try std.testing.expectEqual(account.id, stop_failure.player_uid);
        const unchanged = try fixture.tmp.dir.readFileAlloc(io, "data/account-1.pyrois", a, .unlimited);
        try std.testing.expectEqualSlices(u8, before, unchanged);
        lock.close();
        fixture.host.requestSave();
        try joinStopped(&fixture.host);
        try std.testing.expect(!fixture.host.snapshot().dirty);
        const saved = try fixture.tmp.dir.readFileAlloc(io, "data/account-1.pyrois", a, .unlimited);
        try std.testing.expect(!std.mem.eql(u8, before, saved));
    }
    try fixture.start();
    var client = try Client.connect();
    defer client.deinit();
    try client.authenticate(a, account);
    const restored = try client.enterWorld(a);
    try std.testing.expectEqual(1080, restored.scene_time_in_minutes);
    try stopHost(&fixture.host);
}

test "running Host deletes only reviewed offline accounts and retires its current record" {
    var f = try Fixture.init();
    defer f.deinit();
    const a = f.arena.allocator();
    try f.start();
    const data = try f.tmp.dir.openDir(io, "data", .{ .iterate = true });
    defer data.close(io);
    const actual_data = try f.tmp.dir.realPathFileAlloc(io, "data", a);
    const assets_dir = try Io.Dir.cwd().openDir(io, "assets/phlegon", .{});
    defer assets_dir.close(io);
    var assets = try game.Assets.load(gpa, io, assets_dir);
    defer assets.deinit();

    const offline = try accountFrom(try login(a, "offline-delete", "test-password"));
    const kept = try accountFrom(try login(a, "keep-until-logout", "test-password"));
    var store = try Store.open(gpa, io, data, &assets);
    defer store.deinit();
    const review = try core.Backups.inspectDeletion(gpa, io, data, &assets, core.Backups.summarize(store.getById(offline.id).?));
    try f.host.submitDeletionForDirectory(review, actual_data);
    f.host.waitManagement();
    try std.testing.expect(f.host.snapshot().admin_ok);
    try std.testing.expectError(error.FileNotFound, data.access(io, "account-1.pyrois", .{}));
    try data.access(io, "account-2.pyrois", .{});

    const row = core.Backups.summarize(store.getById(kept.id).?);
    const stale = try core.Backups.inspectDeletion(gpa, io, data, &assets, row);
    var client = try Client.connect();
    defer client.deinit();
    try client.authenticate(a, kept);
    try std.testing.expectError(error.AccountOnline, f.host.submitDeletionForDirectory(stale, actual_data));
    _ = try manage(&f, .{ .kick = kept.id }, true);
    try f.host.submitDeletionForDirectory(stale, actual_data);
    f.host.waitManagement();
    try std.testing.expect(!f.host.snapshot().admin_ok);
    try data.access(io, "account-2.pyrois", .{});

    const final_review = try core.Backups.inspectDeletion(gpa, io, data, &assets, row);
    try f.host.submitDeletionForDirectory(final_review, actual_data);
    f.host.waitManagement();
    try std.testing.expect(f.host.snapshot().admin_ok and f.host.snapshot().player_uid == 0);
    try std.testing.expectEqual(0, (try f.host.accountIds(a)).len);
    try std.testing.expectError(error.FileNotFound, data.access(io, "account-2.pyrois", .{}));
    try stopHost(&f.host);
    const dir = try data.openDir(io, "backups", .{ .iterate = true });
    defer dir.close(io);
    var listing = try core.Backups.list(gpa, io, dir, &assets);
    defer listing.deinit();
    try std.testing.expectEqual(2, listing.entries.len);
    for (listing.entries) |entry| try std.testing.expect(entry.summary != null and std.mem.startsWith(u8, entry.filename, "before-delete-"));
}

test "Host saves dirty online player before manual backup and creates current packages on normal stop" {
    var f = try Fixture.init();
    defer f.deinit();
    const a = f.arena.allocator();
    try f.host.beginStoppedOperation();
    try std.testing.expectError(error.AlreadyRunning, f.host.start());
    f.host.endStoppedOperation();
    f.host.auto_backup.store(true, .release);
    try f.start();
    try std.testing.expectError(error.ServiceNotStopped, f.host.beginStoppedOperation());
    const account = try accountFrom(try login(a, "test-backup-host", "test-password"));
    var client = try Client.connect();
    defer client.deinit();
    try client.authenticate(a, account);
    _ = try client.enterWorld(a);
    _ = try manage(&f, .{ .edit = .{ .uid = account.id, .source = ".{ .uid = 1, .operation = .{ .avatar = .{ .id = 1011, .field = .{ .talents = 2 } } } }" } }, true);
    _ = try (try client.receive(a)).decode(pb.PlayerSyncScNotify, a);
    try std.testing.expectError(error.BackupDirectoryChanged, f.host.submitBackupForDirectory(null, "", "other-data-directory"));
    try std.testing.expect(!f.host.snapshot().admin_pending);
    const actual_data = try f.tmp.dir.realPathFileAlloc(io, "data", a);
    try f.host.submitBackupForDirectory(account.id, "manual-tag", actual_data);
    f.host.waitManagement();
    try std.testing.expect(f.host.snapshot().admin_ok);
    try std.testing.expect(!f.host.snapshot().dirty);
    const assets_dir = try Io.Dir.cwd().openDir(io, "assets/phlegon", .{});
    defer assets_dir.close(io);
    var assets = try game.Assets.load(gpa, io, assets_dir);
    defer assets.deinit();
    const dir = try f.tmp.dir.openDir(io, "data/backups", .{ .iterate = true });
    defer dir.close(io);
    var listing = try core.Backups.list(gpa, io, dir, &assets);
    defer listing.deinit();
    try std.testing.expectEqual(1, listing.entries.len);
    try std.testing.expect(std.mem.indexOf(u8, listing.entries[0].filename, "--manual-tag.pbackup") != null);
    var manual = try core.Backups.load(gpa, io, dir, listing.entries[0].filename, &assets);
    defer manual.deinit(gpa);
    var found = false;
    for (manual.record.data.player.?.avatars.items) |avatar| if (@backingInt(avatar.id) == 1011) {
        try std.testing.expectEqual(2, avatar.talents);
        found = true;
    };
    try std.testing.expect(found);
    try stopHost(&f.host);
    var automatic = try core.Backups.load(gpa, io, dir, "current-1.pbackup", &assets);
    defer automatic.deinit(gpa);
    try std.testing.expectEqual(account.id, automatic.summary.uid);
}

test "big scene floor flow, portal queries and hadal retry work over KCP" {
    var f = try Fixture.init();
    defer f.deinit();
    try f.start();
    const a = f.arena.allocator();
    const account = try accountFrom(try login(a, "test-bigscene", "test-password"));
    var client = try Client.connect();
    defer client.deinit();
    try client.authenticate(a, account);
    _ = try client.enterWorld(a);

    // Portal & floor group queries.
    const assets_dir = try Io.Dir.cwd().openDir(io, "assets/phlegon", .{});
    defer assets_dir.close(io);
    var assets = try game.Assets.load(std.testing.allocator, io, assets_dir);
    defer assets.deinit();
    const floor = assets.world.floors[0];

    _ = try client.send(a, pb.GetFloorActiveGroupListCsReq{ .floor_id = floor.id });
    const active = try (try client.receive(a)).decode(pb.GetFloorActiveGroupListScRsp, a);
    try std.testing.expectEqual(floor.group_ids.len, active.group_id_list.items.len);

    // BigScene team replace + EnterFloor + EnterFloorDone + RollbackPoint + EnterWorld resume.
    var replace = pb.BigSceneTeamReplaceCsReq{};
    try replace.new_team_avatar_id_list.appendSlice(a, &.{ 1011, 1021 });
    const rep_id = try client.send(a, replace);
    const sync = try (try client.receive(a)).decode(pb.PlayerSyncScNotify, a);
    try std.testing.expect(sync.big_scene.?.is_team_replaced);
    try client.ack(a, rep_id);

    const ef_id = try client.send(a, pb.EnterFloorCsReq{
        .floor_id = floor.id,
        .rollback_point = .{ .position = .{ .x = 5, .y = 0, .z = 5 }, .rotation = .{ .y = 90 } },
    });
    const ef_notify = try (try client.receive(a)).decode(pb.EnterFloorScNotify, a);
    try std.testing.expectEqual(floor.id, ef_notify.floor_id);
    try client.ack(a, ef_id);

    const efd_id = try client.send(a, pb.EnterFloorDoneCsReq{ .floor_md5 = floor.md5, .floor_version = 1 });
    const appear = try (try client.receive(a)).decode(pb.SceneEntityAppearScNotify, a);
    try std.testing.expectEqual(1011, appear.entity_list.items[0].entity.?.Avatar.avatar_id);
    while (true) {
        const msg = try client.receive(a);
        if (msg.head.ack_packet_id == efd_id) {
            try std.testing.expectEqual(0, msg.body.len);
            break;
        }
    }

    const rbp_id = try client.send(a, pb.ActiveRollbackPointCsReq{
        .rollback_point = .{ .position = .{ .x = 12, .y = 1, .z = 18 }, .rotation = .{} },
    });
    try client.ack(a, rbp_id);

    const ew_id = try client.send(a, pb.EnterWorldCsReq{});
    const resume_floor = try (try client.receive(a)).decode(pb.EnterFloorScNotify, a);
    try std.testing.expectEqual(floor.id, resume_floor.floor_id);
    _ = try client.receive(a); // EnterWorldScRsp
    _ = ew_id;

    // Exit big scene back to city section.
    const es_id = try client.send(a, pb.EnterSectionCsReq{ .section_id = 101 });
    const city = try (try client.receive(a)).decode(pb.EnterSceneScNotify, a);
    try std.testing.expectEqual(101, city.scene.?.hall_scene_data.?.section_id);
    try std.testing.expect(city.scene.?.hall_scene_data.?.npc_list.items.len > 0);
    try client.ack(a, es_id);

    // Hadal 61003 ambush battle + RestartHadalZoneBattle retry.
    var ambush = pb.StartHadalZoneBattleCsReq{ .zone_id = 61003, .layer_index = 1 };
    try ambush.first_room_avatar_id_list.append(a, 1011);
    const amb_id = try client.send(a, ambush);
    const amb_scene = try (try client.receive(a)).decode(pb.EnterSceneScNotify, a);
    try std.testing.expectEqual(6100201, amb_scene.scene.?.scene_id);
    const amb_rsp = try (try client.receive(a)).decode(pb.StartHadalZoneBattleScRsp, a);
    try std.testing.expectEqual(0, amb_rsp.retcode);
    _ = amb_id;

    const retry_id = try client.send(a, pb.RestartHadalZoneBattleCsReq{});
    const retry_scene = try (try client.receive(a)).decode(pb.EnterSceneScNotify, a);
    try std.testing.expectEqual(6100201, retry_scene.scene.?.scene_id);
    const retry_reply = try client.receive(a);
    try std.testing.expectEqual(retry_id, retry_reply.head.ack_packet_id);
    const retry_rsp = try retry_reply.decode(pb.RestartHadalZoneBattleScRsp, a);
    try std.testing.expectEqual(0, retry_rsp.retcode);

    try stopHost(&f.host);
}

test "server starts with built-in default keys and client secret when omitted from config" {
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    const directory = try tmp.dir.realPathFileAlloc(io, ".", a);
    const config_path = try std.fs.path.join(a, &.{ directory, "phaethon.zon" });
    const assets_path = try Io.Dir.cwd().realPathFileAlloc(io, "assets/phlegon", a);
    var config_writer = Io.Writer.Allocating.init(a);
    try std.zon.stringify.serialize(.{
        .data_dir = "data",
        .assets_dir = assets_path,
    }, .{}, &config_writer.writer);
    try tmp.dir.writeFile(io, .{ .sub_path = "phaethon.zon", .data = config_writer.written() });

    var host: core.Host = .{ .io = io, .allocator = gpa, .config_path = config_path };
    defer if (host.future != null) {
        stopHost(&host) catch {
            if (host.future) |*future| future.cancel(io);
            host.future = null;
        };
    };
    try host.start();
    try waitState(&host, .running);

    const dispatch_rsp = try http(a, 12401, "GET", "/query_dispatch?" ++ dispatch_query, "");
    try std.testing.expectEqual(0, dispatch_rsp.object.get("retcode").?.integer);
    try std.testing.expect(dispatch_rsp.object.get("region_list").?.array.items.len > 0);

    const gateway_rsp = try http(a, 12401, "GET", "/query_gateway/pyrois?version=" ++ core.client_version ++ "&rsa_ver=1&language=2&platform=3&seed=test&channel_id=1&sub_channel_id=1&token=test", "");
    try std.testing.expect(gateway_rsp.object.get("content").?.string.len > 0);
    try std.testing.expect(gateway_rsp.object.get("sign").?.string.len > 0);

    try stopHost(&host);
}

test "stale conv and foreign UDP packets neither kill pending handshake nor pollute status detail" {
    var f = try Fixture.init();
    defer f.deinit();
    try f.start();
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    const a = arena.allocator();

    const account = try accountFrom(try login(a, "stale-udp-user", "secret123"));
    var client = try Client.connect();
    defer client.deinit();

    // Send a stale-conv KCP packet from the SAME client UDP port while handshake is still unauthenticated.
    const stale_header: kcp.Header = .{
        .conv = client.session.conv +% 999,
        .token = client.session.token,
        .command = .push,
        .fragment = 0,
        .window = 256,
        .timestamp = 0,
        .sequence = 0,
        .unacknowledged = 0,
        .length = 0,
    };
    try sendDatagram(&client.socket, &stale_header.encode());
    try io.sleep(.fromMilliseconds(30), .awake);

    // The unauthenticated handshake MUST remain intact and succeed normally.
    try client.authenticate(a, account);
    const expected_detail = std.mem.sliceTo(&f.host.snapshot().detail, 0);

    // While authenticated, send both a stale-conv packet and a foreign-peer packet.
    try sendDatagram(&client.socket, &stale_header.encode());
    const foreign_local: Io.net.IpAddress = .{ .ip4 = .loopback(0) };
    const foreign = try foreign_local.bind(io, .{ .mode = .dgram, .protocol = .udp });
    defer foreign.close(io);
    try sendDatagram(&foreign, &stale_header.encode());
    try io.sleep(.fromMilliseconds(30), .awake);

    // Status bar detail must not be overwritten with a failure message.
    const after = f.host.snapshot();
    try std.testing.expect(after.online);
    try std.testing.expectEqualStrings(expected_detail, std.mem.sliceTo(&after.detail, 0));

    try stopHost(&f.host);
}

test "idle timeout auto-disconnects silent client, persists dirty state and unlocks account" {
    var f = try Fixture.init();
    defer f.deinit();
    f.host.idle_timeout_ms = 150;
    try f.start();
    const a = f.arena.allocator();

    const account = try accountFrom(try login(a, "idle-timeout-user", "secret123"));
    {
        var client = try Client.connect();
        defer client.deinit();
        try client.authenticate(a, account);
        _ = try client.enterWorld(a);
        // Trigger a dirty mutation that relies on the 1s coalesced save window;
        // the 150ms idle timeout fires before game_save_due and must flush the save on disconnect.
        _ = try client.avatarChange(a, pb.AvatarFavoriteCsReq{ .avatar_id = 1011, .is_favorite = true });
        try std.testing.expect(f.host.snapshot().online);

        const deadline = nowMs() + 2000;
        while (f.host.snapshot().online) {
            if (nowMs() >= deadline) return error.Timeout;
            try io.sleep(.fromMilliseconds(15), .awake);
        }
        const snap = f.host.snapshot();
        try std.testing.expect(!snap.online);
        try std.testing.expect(!snap.dirty);
    }

    // Restart server and confirm the dirty mutation was durably saved by idle disconnect.
    try stopHost(&f.host);
    try f.start();
    var client2 = try Client.connect();
    defer client2.deinit();
    try client2.authenticate(a, account);
    _ = try client2.enterWorld(a);
    _ = try client2.send(a, pb.GetAvatarDataCsReq{});
    const roster = try (try client2.receive(a)).decode(pb.GetAvatarDataScRsp, a);
    var found = false;
    for (roster.avatar_list.items) |av| if (av.id == 1011) {
        try std.testing.expect(av.is_favorite);
        found = true;
    };
    try std.testing.expect(found);
    try stopHost(&f.host);
}

test "batch partial error flushes ACKs and drains subsequent valid messages in same UDP datagram" {
    var f = try Fixture.init();
    defer f.deinit();
    try f.start();
    const a = f.arena.allocator();

    const account = try accountFrom(try login(a, "batch-partial-user", "secret123"));
    var client = try Client.connect();
    defer client.deinit();
    try client.authenticate(a, account);
    _ = try client.enterWorld(a);

    // Queue malformed frame #1 + valid GetAvatarDataCsReq #2, then flush both in one coalesced UDP datagram.
    try client.session.send("not-a-valid-frame");
    const req_id = client.next_packet;
    client.next_packet += 1;
    const head = try codec.encodeAlloc(.stable, a, codec.stable.PacketHead{ .packet_id = req_id });
    const body = try codec.encodeAlloc(.main, a, pb.GetAvatarDataCsReq{});
    var frame_writer = Io.Writer.Allocating.init(a);
    try protocol.frame.encode(&frame_writer.writer, codec.cmdId(pb.GetAvatarDataCsReq).?, head, body, &client.pad);
    try client.session.send(frame_writer.written());
    try client.flush();

    // Valid message #2 MUST still be processed and replied to without waiting for another client packet.
    const reply = try client.receive(a);
    try std.testing.expectEqual(req_id, reply.head.ack_packet_id);
    const avatars = try reply.decode(pb.GetAvatarDataScRsp, a);
    try std.testing.expect(avatars.avatar_list.items.len > 0);
    try std.testing.expectEqual(0, client.session.pendingSegments());

    try stopHost(&f.host);
}

test "KCP edges: rapid reconnect saves old account, over-MTU multi-fragment packet, and zero-window shutdown" {
    var f = try Fixture.init();
    defer f.deinit();
    try f.start();
    const a = f.arena.allocator();

    const acc_a = try accountFrom(try login(a, "kcp-edge-a", "secret123"));
    const acc_b = try accountFrom(try login(a, "kcp-edge-b", "secret123"));

    // 1. Rapid reconnect takeover without disconnect: dirty state on Account A must be saved before Account B takes over.
    var client_a = try Client.connect();
    defer client_a.deinit();
    try client_a.authenticate(a, acc_a);
    _ = try client_a.enterWorld(a);
    _ = try client_a.avatarChange(a, pb.AvatarFavoriteCsReq{ .avatar_id = 1011, .is_favorite = true });

    var client_b = try Client.connect();
    defer client_b.deinit();
    try client_b.authenticate(a, acc_b);
    _ = try client_b.enterWorld(a);

    // 2. Over-MTU (> 2*MSS) multi-fragment frame round-trip + subsequent normal request after arena/buffer reset.
    const large_payload: [kcp.mss * 2 + 250]u8 = @splat(0x5a);
    const large_id = try client_b.sendBody(a, 59999, &large_payload);
    try client_b.ack(a, large_id);
    _ = try client_b.send(a, pb.GetAvatarDataCsReq{});
    const roster_b = try (try client_b.receive(a)).decode(pb.GetAvatarDataScRsp, a);
    try std.testing.expect(roster_b.avatar_list.items.len > 0);

    // 3. Zero remote receive window during shutdown must not block graceful save & stop.
    _ = try client_b.avatarChange(a, pb.AvatarFavoriteCsReq{ .avatar_id = 1021, .is_favorite = true });
    const zero_win: kcp.Header = .{
        .conv = client_b.session.conv,
        .token = client_b.session.token,
        .command = .wins,
        .fragment = 0,
        .window = 0,
        .timestamp = @truncate(@as(u64, @intCast(nowMs()))),
        .sequence = 0,
        .unacknowledged = client_b.session.receive_next,
        .length = 0,
    };
    try sendDatagram(&client_b.socket, &zero_win.encode());
    try io.sleep(.fromMilliseconds(30), .awake);
    try stopHost(&f.host);

    // Restart and verify BOTH Account A (saved on takeover) and Account B (saved on zero-window shutdown) persisted.
    try f.start();
    for ([_]struct { acc: Account, avatar_id: u32 }{
        .{ .acc = acc_a, .avatar_id = 1011 },
        .{ .acc = acc_b, .avatar_id = 1021 },
    }) |check| {
        var c = try Client.connect();
        defer c.deinit();
        try c.authenticate(a, check.acc);
        _ = try c.enterWorld(a);
        _ = try c.send(a, pb.GetAvatarDataCsReq{});
        const r = try (try c.receive(a)).decode(pb.GetAvatarDataScRsp, a);
        var fav = false;
        for (r.avatar_list.items) |av| if (av.id == check.avatar_id) {
            try std.testing.expect(av.is_favorite);
            fav = true;
        };
        try std.testing.expect(fav);
    }
    try stopHost(&f.host);
}

test "offline edit save failure surfaces Snapshot.dirty and recovers via requestSave" {
    var f = try Fixture.init();
    defer f.deinit();
    const a = f.arena.allocator();
    try f.start();

    // Create account 1 and initialize its Player once, then disconnect so runtime.current == null on restart.
    const account = try accountFrom(try login(a, "offline-dirty-test", "test-password"));
    {
        var client = try Client.connect();
        defer client.deinit();
        try client.authenticate(a, account);
        _ = try client.enterWorld(a);
    }
    try stopHost(&f.host);

    // Restart cleanly: no player is logged in (runtime.current == null).
    try f.start();
    try std.testing.expectEqual(@as(u32, 0), f.host.snapshot().player_uid);
    try std.testing.expect(!f.host.snapshot().dirty);

    const before = try f.tmp.dir.readFileAlloc(io, "data/account-1.pyrois", a, .unlimited);
    var lock = try FileLock.open(a, f.tmp.dir, "data/account-1.pyrois");
    defer lock.close();

    const edit_source =
        \\.{
        \\  .uid = 1,
        \\  .operation = .{ .weapons = .{ .{ .id = 14001, .level = 20, .star = 2, .refine = 2 } } },
        \\}
    ;

    // 1. Offline edit fails to save while file is locked: admin_ok == false AND Snapshot.dirty == true.
    try f.host.submit(.{ .edit = .{ .uid = 1, .source = edit_source } });
    const deadline1 = nowMs() + 5000;
    while (f.host.snapshot().admin_pending) {
        if (nowMs() >= deadline1) return error.AdminTimeout;
        try io.sleep(.fromMilliseconds(10), .awake);
    }
    const failed_snap = f.host.snapshot();
    try std.testing.expect(!failed_snap.admin_ok);
    try std.testing.expect(failed_snap.dirty);

    // 2. Second offline edit on the same dirty account is rejected with RetrySaveFirst.
    try f.host.submit(.{ .edit = .{ .uid = 1, .source = edit_source } });
    const deadline2 = nowMs() + 5000;
    while (f.host.snapshot().admin_pending) {
        if (nowMs() >= deadline2) return error.AdminTimeout;
        try io.sleep(.fromMilliseconds(10), .awake);
    }
    try std.testing.expect(!f.host.snapshot().admin_ok);
    try std.testing.expect(f.host.snapshot().dirty);

    // 3. Unlock file and call Host.requestSave(): saveAllDirty flushes the offline record and clears Snapshot.dirty.
    lock.close();
    f.host.requestSave();
    const deadline3 = nowMs() + 5000;
    while (f.host.snapshot().save_pending) {
        if (nowMs() >= deadline3) return error.Timeout;
        try io.sleep(.fromMilliseconds(10), .awake);
    }
    try std.testing.expect(!f.host.snapshot().dirty);
    const after = try f.tmp.dir.readFileAlloc(io, "data/account-1.pyrois", a, .unlimited);
    try std.testing.expect(!std.mem.eql(u8, before, after));

    // 4. Subsequent offline edit succeeds now that the record is clean.
    try f.host.submit(.{ .edit = .{ .uid = 1, .source = edit_source } });
    const deadline4 = nowMs() + 5000;
    while (f.host.snapshot().admin_pending) {
        if (nowMs() >= deadline4) return error.AdminTimeout;
        try io.sleep(.fromMilliseconds(10), .awake);
    }
    try std.testing.expect(f.host.snapshot().admin_ok);
    try std.testing.expect(!f.host.snapshot().dirty);

    try stopHost(&f.host);
}

test "PlayerLogoutNotify saves dirty state immediately, frees session for relogin, and preserves unsaved on save failure" {
    var f = try Fixture.init();
    defer f.deinit();
    try f.start();
    const a = f.arena.allocator();

    const account = try accountFrom(try login(a, "logout-immediate-save", "secret123"));

    // 1. Dirty mutation within 1s debounce window + one-way PlayerLogoutNotify (cmd=5808, packet_id=0)
    //    must disconnect immediately, flush save, tolerate trailing UDP KCP disconnect, and allow immediate relogin.
    {
        var client = try Client.connect();
        defer client.deinit();
        try client.authenticate(a, account);
        _ = try client.enterWorld(a);
        _ = try client.avatarChange(a, pb.AvatarFavoriteCsReq{ .avatar_id = 1011, .is_favorite = true });
        try std.testing.expect(f.host.snapshot().online);

        try client.sendNotify(a, codec.cmdId(pb.PlayerLogoutCsNotify).?, "");
        try std.testing.expectError(error.Disconnected, client.receive(a));
        try std.testing.expectEqual(@as(?u32, 0), client.disconnect_code);

        // Redundant client UDP KCP disconnect arriving right after logout must be safely ignored.
        const redundant_disc = (kcp.Control{
            .kind = .disconnect,
            .conv = client.session.conv,
            .token = client.session.token,
            .userdata = 0,
        }).encode();
        try sendDatagram(&client.socket, &redundant_disc);
        try io.sleep(.fromMilliseconds(30), .awake);

        const snap = f.host.snapshot();
        try std.testing.expect(!snap.online);
        try std.testing.expect(!snap.dirty);
        try std.testing.expect(std.mem.find(u8, std.mem.sliceTo(&snap.detail, 0), "游戏已离线，状态已保存") != null);
    }

    // Immediate relogin succeeds without waiting for idle timeout.
    {
        var relogin = try Client.connect();
        defer relogin.deinit();
        try relogin.authenticate(a, account);
        _ = try relogin.enterWorld(a);
    }

    // Restart Host and verify the favorite change was durably saved by logout.
    try stopHost(&f.host);
    try f.start();
    {
        var verify_client = try Client.connect();
        defer verify_client.deinit();
        try verify_client.authenticate(a, account);
        _ = try verify_client.enterWorld(a);
        _ = try verify_client.send(a, pb.GetAvatarDataCsReq{});
        const roster = try (try verify_client.receive(a)).decode(pb.GetAvatarDataScRsp, a);
        var found = false;
        for (roster.avatar_list.items) |av| if (av.id == 1011) {
            try std.testing.expect(av.is_favorite);
            found = true;
        };
        try std.testing.expect(found);

        // 2. Logout save failure preserves runtime.unsaved protection and recovers via requestSave.
        var lock = try FileLock.open(a, f.tmp.dir, "data/account-1.pyrois");
        defer lock.close();
        _ = try verify_client.avatarChange(a, pb.AvatarFavoriteCsReq{ .avatar_id = 1011, .is_favorite = false });
        try verify_client.sendNotify(a, codec.cmdId(pb.PlayerLogoutCsNotify).?, "");
        try std.testing.expectError(error.Disconnected, verify_client.receive(a));

        const deadline_off = nowMs() + 3000;
        while (f.host.snapshot().online) {
            if (nowMs() >= deadline_off) return error.Timeout;
            try io.sleep(.fromMilliseconds(10), .awake);
        }
        const fail_snap = f.host.snapshot();
        try std.testing.expect(!fail_snap.online);
        try std.testing.expect(fail_snap.dirty);
        try std.testing.expect(std.mem.find(u8, std.mem.sliceTo(&fail_snap.detail, 0), "离线保存失败") != null);

        // New connections must be blocked while unsaved progress is held in memory.
        try std.testing.expectError(error.Timeout, Client.connect());

        // Unlock and recover via requestSave().
        lock.close();
        f.host.requestSave();
        const deadline_save = nowMs() + 5000;
        while (f.host.snapshot().save_pending) {
            if (nowMs() >= deadline_save) return error.Timeout;
            try io.sleep(.fromMilliseconds(10), .awake);
        }
        try std.testing.expect(!f.host.snapshot().dirty);
    }

    // Confirm recovered state persisted after unlock + requestSave.
    try stopHost(&f.host);
    try f.start();
    var after_client = try Client.connect();
    defer after_client.deinit();
    try after_client.authenticate(a, account);
    _ = try after_client.enterWorld(a);
    _ = try after_client.send(a, pb.GetAvatarDataCsReq{});
    const roster_after = try (try after_client.receive(a)).decode(pb.GetAvatarDataScRsp, a);
    var verified_false = false;
    for (roster_after.avatar_list.items) |av| if (av.id == 1011) {
        try std.testing.expect(!av.is_favorite);
        verified_false = true;
    };
    try std.testing.expect(verified_false);
    try stopHost(&f.host);
}

test "practice_override hot-switches wood dummy battle, rejects invalid buff, and persists across restart" {
    var f = try Fixture.init();
    defer f.deinit();
    try f.start();
    const a = f.arena.allocator();

    // 1. Submit valid override via Host.submitPracticeOverride and confirm snapshot updates.
    const valid_target: game.Hadal.PracticeOverride = .{ .target = .{ .zone_id = 6905411, .layer_index = 1, .layer_item_id = 69015401 } };
    _ = try f.host.submitPracticeOverride(valid_target);
    const deadline_ok = nowMs() + 5000;
    while (f.host.snapshot().admin_pending) {
        if (nowMs() >= deadline_ok) return error.AdminTimeout;
        try io.sleep(.fromMilliseconds(10), .awake);
    }
    const snap_ok = f.host.snapshot();
    try std.testing.expect(snap_ok.admin_ok);
    try std.testing.expectEqualDeep(valid_target, snap_ok.practice_override);

    // 2. Invalid buff is rejected and preserves active override.
    const snap_bad = try manage(&f, .{ .practice_override = .{ .target = .{ .zone_id = 6905411, .layer_index = 1, .layer_item_id = 999999 } } }, false);
    try std.testing.expectEqualDeep(valid_target, snap_bad.practice_override);

    // 3. Authenticated client enters wood dummy 890011 -> overridden to 6905411 L1 69015401, settles, hot-switches to 6905421, retries.
    const account = try accountFrom(try login(a, "practice-override-user", "secret123"));
    var client = try Client.connect();
    defer client.deinit();
    try client.authenticate(a, account);
    _ = try client.enterWorld(a);

    var start: pb.StartHadalZoneBattleCsReq = .{
        .zone_id = game.Hadal.wood_dummy_zone_id,
        .layer_index = 1,
        .layer_item_id = 1009917,
    };
    try start.first_room_avatar_id_list.appendSlice(a, &.{ 1011, 1021 });
    const start_id = try client.send(a, start);
    const enter1 = try (try client.receive(a)).decode(pb.EnterSceneScNotify, a);
    try std.testing.expectEqual(@as(u32, 6905411), enter1.scene.?.hadal_zone_scene_data.?.zone_id);
    try std.testing.expectEqual(@as(u32, 69015401), enter1.scene.?.hadal_zone_scene_data.?.layer_item_id);
    const start_rsp_msg = try client.receive(a);
    try std.testing.expectEqual(start_id, start_rsp_msg.head.ack_packet_id);
    try std.testing.expectEqual(@as(i32, 0), (try start_rsp_msg.decode(pb.StartHadalZoneBattleScRsp, a)).retcode);

    const end_id = try client.send(a, pb.EndBattleCsReq{ .fight_result = .{ .result = 1 } });
    while (true) {
        const msg = try client.receive(a);
        if (msg.head.ack_packet_id == end_id) {
            try std.testing.expectEqual(@as(i32, 0), (try msg.decode(pb.EndBattleScRsp, a)).retcode);
            break;
        }
    }

    const next_target: game.Hadal.PracticeOverride = .{ .target = .{ .zone_id = 6905421, .layer_index = 1, .layer_item_id = 0 } };
    const snap_next = try manage(&f, .{ .practice_override = next_target }, true);
    try std.testing.expectEqualDeep(next_target, snap_next.practice_override);

    const retry_id = try client.send(a, pb.RestartHadalZoneBattleCsReq{});
    const enter2 = try (try client.receive(a)).decode(pb.EnterSceneScNotify, a);
    try std.testing.expectEqual(@as(u32, 6905421), enter2.scene.?.hadal_zone_scene_data.?.zone_id);
    try std.testing.expectEqual(@as(u32, 0), enter2.scene.?.hadal_zone_scene_data.?.layer_item_id);
    const retry_rsp_msg = try client.receive(a);
    try std.testing.expectEqual(retry_id, retry_rsp_msg.head.ack_packet_id);
    try std.testing.expectEqual(@as(i32, 0), (try retry_rsp_msg.decode(pb.RestartHadalZoneBattleScRsp, a)).retcode);

    // 4. Restart Host and verify practice_override persisted in phaethon.zon.
    try stopHost(&f.host);
    try f.start();
    try std.testing.expectEqualDeep(next_target, f.host.snapshot().practice_override);
    try stopHost(&f.host);
}

test "KCP EndBattle publishes BattleSummary to Host ring buffer and resolves asset names" {
    var f = try Fixture.init();
    defer f.deinit();
    try f.start();
    const a = f.arena.allocator();

    // Host has borrowed Assets while running so avatar/skill names resolve without src/gui/.
    var name_buf: [128]u8 = undefined;
    try std.testing.expect(f.host.resolveAvatarName(1011, &name_buf) != null);
    var skill_buf: [128]u8 = undefined;
    const skill_label = f.host.resolveSkillName(1011001, 1, &skill_buf);
    try std.testing.expect(skill_label.len > 0);
    try std.testing.expectEqualStrings("Other/Passive", f.host.resolveSkillName(0, 0, &skill_buf));
    try std.testing.expectEqualStrings("Core", f.host.resolveSkillName(0, 7, &skill_buf));

    const account = try accountFrom(try login(a, "battle-summary-kcp", "secret123"));
    var client = try Client.connect();
    defer client.deinit();
    try client.authenticate(a, account);
    _ = try client.enterWorld(a);

    var start: pb.StartTrainingQuestCsReq = .{ .quest_id = 12254000 };
    try start.avatar_id_list.append(a, 1011);
    const start_id = try client.send(a, start);
    _ = try (try client.receive(a)).decode(pb.EnterSceneScNotify, a);
    try client.ack(a, start_id);

    const end_id = try client.sendBody(a, codec.cmdId(pb.EndBattleCsReq).?, &protocol.test_end_battle_sample);
    while (true) {
        const msg = try client.receive(a);
        if (msg.head.ack_packet_id == end_id) {
            try std.testing.expectEqual(@as(i32, 0), (try msg.decode(pb.EndBattleScRsp, a)).retcode);
            break;
        }
    }

    const snap = f.host.snapshot();
    try std.testing.expectEqual(@as(u64, 1), snap.battle_summary_seq);
    try std.testing.expectEqual(@as(u16, 1), snap.battle_summary_count);
    const latest = f.host.latestBattleSummary().?;
    try std.testing.expectEqual(account.id, latest.uid);
    try std.testing.expectEqual(game.Session.BattleMode.training, latest.mode);
    try std.testing.expectEqual(@as(u64, 3_769_909), latest.total_damage);
    try std.testing.expectEqual(@as(u64, 94_936), latest.total_dps);
    try std.testing.expectEqual(@as(u64, 2_678_960), latest.memberSlice()[0].anomaly_damage);

    try stopHost(&f.host);
}

test "apply_loadout syncs atomically, re-plans live against TOCTOU, and battle snapshot captures pre-swap gear" {
    var f = try Fixture.init();
    defer f.deinit();
    try f.start();
    const a = f.arena.allocator();

    const account = try accountFrom(try login(a, "loadout-kcp-user", "secret123"));
    var client = try Client.connect();
    defer client.deinit();
    try client.authenticate(a, account);
    _ = try client.enterWorld(a);

    const loadout_src =
        \\.{
        \\    .version = 1,
        \\    .avatars = .{
        \\        .{
        \\            .id = 1011,
        \\            .weapon = .{ .id = 14001, .level = 60, .star = 5, .refine = 5 },
        \\            .discs = .{
        \\                .{
        \\                    .slot = 1,
        \\                    .id = 31041,
        \\                    .level = 15,
        \\                    .star = 5,
        \\                    .properties = .{
        \\                        .{ .key = 11103, .base_value = 550, .add_value = 1 },
        \\                        .{ .key = 12103, .base_value = 19, .add_value = 3 },
        \\                    },
        \\                },
        \\            },
        \\        },
        \\    },
        \\}
    ;

    // 1. Apply loadout online -> reuses starter weapon 14001, creates disc 31041, single PlayerSyncScNotify.
    const snap1 = try manage(&f, .{ .apply_loadout = .{ .uid = account.id, .source = loadout_src } }, true);
    try std.testing.expect(std.mem.find(u8, std.mem.sliceTo(&snap1.admin_result, 0), "created 1") != null or
        std.mem.find(u8, std.mem.sliceTo(&snap1.admin_result, 0), "新建 1") != null);
    try std.testing.expect(std.mem.find(u8, std.mem.sliceTo(&snap1.admin_result, 0), "reused 1") != null or
        std.mem.find(u8, std.mem.sliceTo(&snap1.admin_result, 0), "复用 1") != null);
    const sync_msg = try (try client.receive(a)).decode(pb.PlayerSyncScNotify, a);
    try std.testing.expectEqual(@as(usize, 0), sync_msg.item.?.weapon_list.items.len);
    try std.testing.expectEqual(@as(usize, 1), sync_msg.item.?.equip_list.items.len);
    try std.testing.expectEqual(@as(usize, 1), sync_msg.avatar.?.avatar_list.items.len);

    // 2. Second identical apply is idempotent (kept 2, created 0).
    const snap2 = try manage(&f, .{ .apply_loadout = .{ .uid = account.id, .source = loadout_src } }, true);
    try std.testing.expect(std.mem.find(u8, std.mem.sliceTo(&snap2.admin_result, 0), "created 0") != null or
        std.mem.find(u8, std.mem.sliceTo(&snap2.admin_result, 0), "新建 0") != null);

    // 3. Battle snapshot captures weapon 14001 at EndBattle time BEFORE post-battle gear change.
    var start: pb.StartTrainingQuestCsReq = .{ .quest_id = 12254000 };
    try start.avatar_id_list.append(a, 1011);
    const start_id = try client.send(a, start);
    _ = try (try client.receive(a)).decode(pb.EnterSceneScNotify, a);
    try client.ack(a, start_id);
    const end_id = try client.send(a, pb.EndBattleCsReq{ .fight_result = .{ .result = 1, .total_time = 5_000 } });
    while (true) {
        const msg = try client.receive(a);
        if (msg.head.ack_packet_id == end_id) break;
    }

    // Now clear avatar 1011's gear via apply_loadout (TOCTOU simulation: live state changes after battle).
    const clear_src = ".{ .version = 1, .avatars = .{ .{ .id = 1011, .weapon = null, .discs = .{} } } }";
    _ = try manage(&f, .{ .apply_loadout = .{ .uid = account.id, .source = clear_src } }, true);
    _ = try (try client.receive(a)).decode(pb.PlayerSyncScNotify, a);

    // Battle record #1 still holds the battle-time weapon 14001 and disc 31041!
    const rec = f.host.copyBattleRecord(0).?;
    try std.testing.expectEqual(@as(u8, 1), rec.loadout.avatar_count);
    try std.testing.expectEqual(@as(u32, 1011), rec.loadout.avatars[0].avatar_id);
    try std.testing.expectEqual(@as(u32, 14001), rec.loadout.avatars[0].weapon.?.id);
    try std.testing.expectEqual(@as(u32, 31041), rec.loadout.avatars[0].discs[0].?.id);

    // Re-applying original loadout now REUSES the idle items (created 0, reused 2).
    const snap3 = try manage(&f, .{ .apply_loadout = .{ .uid = account.id, .source = loadout_src } }, true);
    try std.testing.expect(std.mem.find(u8, std.mem.sliceTo(&snap3.admin_result, 0), "reused 2") != null or
        std.mem.find(u8, std.mem.sliceTo(&snap3.admin_result, 0), "复用 2") != null);
    _ = try (try client.receive(a)).decode(pb.PlayerSyncScNotify, a);

    try stopHost(&f.host);
}

test "Host.start resets stopped save_pending and battle history across restarts" {
    var f = try Fixture.init();
    defer f.deinit();

    // Mutate transient state while stopped: requestSave() + synthetic battle record.
    f.host.requestSave();
    _ = f.host.recordBattleSummary(.{
        .uid = 1,
        .duration_ms = 5_000,
        .total_damage = 25_000,
        .total_dps = 5_000,
    });
    try std.testing.expect(f.host.snapshot().save_pending);
    try std.testing.expect(f.host.latestBattleSummary() != null);
    try std.testing.expect(f.host.copyBattleRecord(0) != null);

    // Starting the service clears stale save_pending and resets battle_history.
    try f.start();
    const running = f.host.snapshot();
    try std.testing.expect(!running.save_pending);
    try std.testing.expectEqual(@as(u64, 0), running.battle_summary_seq);
    try std.testing.expectEqual(@as(u16, 0), running.battle_summary_count);
    try std.testing.expectEqual(@as(?core.BattleSummary, null), f.host.latestBattleSummary());
    try std.testing.expectEqual(@as(?core.BattleRecord, null), f.host.copyBattleRecord(0));

    // Requesting save during stop still clears save_pending when the worker exits.
    f.host.requestSave();
    try stopHost(&f.host);
    try std.testing.expect(!f.host.snapshot().save_pending);
}

fn manageCleanupDiscs(f: *Fixture, uid: u32, mode: game.DiscCleanup.Mode, expect_ok: bool) !core.Snapshot {
    _ = try f.host.submitCleanupDiscs(uid, mode);
    f.host.waitManagement();
    const snap = f.host.snapshot();
    try std.testing.expectEqual(expect_ok, snap.admin_ok);
    return snap;
}

test "disc cleanup previews accurately, syncs online deletions like EquipDecompose, cleans offline, and frees UID holes" {
    var f = try Fixture.init();
    defer f.deinit();
    const a = f.arena.allocator();
    try f.start();
    const account = try accountFrom(try login(a, "disc-cleanup-user", "test-password"));

    var d0: u32 = 0;
    var d1: u32 = 0;
    var d2: u32 = 0;
    var d3: u32 = 0;

    {
        var client = try Client.connect();
        defer client.deinit();
        try client.authenticate(a, account);
        _ = try client.enterWorld(a);

        // Seed 4 identical S-rank discs via Admin edit.
        const seed_src = try a.print(
            \\.{{
            \\    .uid = {d},
            \\    .operation = .{{ .discs = .{{
            \\        .{{ .id = 31041, .level = 15, .star = 5, .properties = .{{ .{{ .key = 11103, .base_value = 550, .add_value = 1 }} }} }},
            \\        .{{ .id = 31041, .level = 15, .star = 5, .properties = .{{ .{{ .key = 11103, .base_value = 550, .add_value = 1 }} }} }},
            \\        .{{ .id = 31041, .level = 15, .star = 5, .properties = .{{ .{{ .key = 11103, .base_value = 550, .add_value = 1 }} }} }},
            \\        .{{ .id = 31041, .level = 15, .star = 5, .properties = .{{ .{{ .key = 11103, .base_value = 550, .add_value = 1 }} }} }},
            \\    }} }},
            \\}}
        , .{account.id});
        _ = try manage(&f, .{ .edit = .{ .uid = account.id, .source = seed_src } }, true);
        const seed_sync = try (try client.receive(a)).decode(pb.PlayerSyncScNotify, a);
        try std.testing.expectEqual(@as(usize, 4), seed_sync.item.?.equip_list.items.len);
        d0 = seed_sync.item.?.equip_list.items[0].uid;
        d1 = seed_sync.item.?.equip_list.items[1].uid;
        d2 = seed_sync.item.?.equip_list.items[2].uid;
        d3 = seed_sync.item.?.equip_list.items[3].uid;

        // Equip d0 on 1011 slot 1 AND mark d0 trashed (extreme state -> must still be protected).
        const dress_id = try client.send(a, pb.EquipmentDressCsReq{ .avatar_id = 1011, .dress_index = 1, .equip_uid = d0 });
        _ = try (try client.receive(a)).decode(pb.PlayerSyncScNotify, a);
        try client.ack(a, dress_id);

        const trash0_id = try client.send(a, pb.EquipDiscardCsReq{ .equip_uid = d0, .trashed = true });
        _ = try (try client.receive(a)).decode(pb.PlayerSyncScNotify, a);
        try client.ack(a, trash0_id);

        // Lock d1 (must be protected).
        const lock1_id = try client.send(a, pb.EquipLockCsReq{ .equip_uid = d1, .locked = true });
        _ = try (try client.receive(a)).decode(pb.PlayerSyncScNotify, a);
        try client.ack(a, lock1_id);

        // Mark d2 trashed (unequipped + unlocked + trashed -> deleted by .trashed).
        const trash2_id = try client.send(a, pb.EquipDiscardCsReq{ .equip_uid = d2, .trashed = true });
        _ = try (try client.receive(a)).decode(pb.PlayerSyncScNotify, a);
        try client.ack(a, trash2_id);

        // d3 stays unequipped, unlocked, not trashed (kept by .trashed, deleted offline by .unequipped_unlocked).
        // Inspect PlayerView and verify previewView counts for both modes.
        _ = try manage(&f, .{ .inspect = account.id }, true);
        var view = f.host.takePlayerView().?;
        defer view.deinit(gpa);
        const pt = game.DiscCleanup.previewView(&view, .trashed);
        try std.testing.expectEqual(@as(usize, 4), pt.total);
        try std.testing.expectEqual(@as(usize, 1), pt.delete_count);
        try std.testing.expectEqual(@as(usize, 1), pt.equipped_kept);
        try std.testing.expectEqual(@as(usize, 1), pt.locked_kept);
        try std.testing.expectEqual(@as(usize, 1), pt.other_kept);

        const pu = game.DiscCleanup.previewView(&view, .unequipped_unlocked);
        try std.testing.expectEqual(@as(usize, 2), pu.delete_count);

        // Online cleanup (.trashed): deletes d2 only and emits EquipDecompose-compatible del_ids_{1,5,7,14,15}.
        _ = try manageCleanupDiscs(&f, account.id, .trashed, true);
        const del_sync = try (try client.receive(a)).decode(pb.PlayerSyncScNotify, a);
        try std.testing.expectEqualSlices(u32, &.{d2}, del_sync.item.?.del_ids_1.items);
        try std.testing.expectEqualSlices(u32, &.{d2}, del_sync.item.?.del_ids_5.items);
        try std.testing.expectEqualSlices(u32, &.{d2}, del_sync.item.?.del_ids_7.items);
        try std.testing.expectEqualSlices(u32, &.{d2}, del_sync.item.?.del_ids_14.items);
        try std.testing.expectEqualSlices(u32, &.{d2}, del_sync.item.?.del_ids_15.items);

        // Re-running .trashed deletes 0 and emits no sync packet.
        _ = try manageCleanupDiscs(&f, account.id, .trashed, true);

        // Disconnect client cleanly to test offline cleanup.
        const logout_id = try client.send(a, pb.PlayerLogoutCsNotify{});
        try client.ack(a, logout_id);
        const deadline = nowMs() + 5000;
        while (f.host.snapshot().online and nowMs() < deadline) {
            try io.sleep(.fromMilliseconds(10), .awake);
        }
        try std.testing.expect(!f.host.snapshot().online);
    }

    // Offline cleanup (.unequipped_unlocked): removes d3, preserves equipped d0 and locked d1, persists to disk.
    _ = try manageCleanupDiscs(&f, account.id, .unequipped_unlocked, true);

    // Restart Host to verify cleaned state persisted and passes full Player.validate on reload.
    try stopHost(&f.host);
    try f.start();
    _ = try manage(&f, .{ .inspect = account.id }, true);
    var after = f.host.takePlayerView().?;
    defer after.deinit(gpa);
    try std.testing.expectEqual(@as(usize, 2), after.equipment.len);
    try std.testing.expectEqual(d0, @backingInt(after.equipment[0].uid));
    try std.testing.expectEqual(d1, @backingInt(after.equipment[1].uid));

    // Creating 2 new discs offline reuses freed UID holes d2 and d3 cleanly.
    const refill_src = try a.print(
        \\.{{
        \\    .uid = {d},
        \\    .operation = .{{ .discs = .{{
        \\        .{{ .id = 31042, .level = 12, .star = 5, .properties = .{{ .{{ .key = 12103, .base_value = 316, .add_value = 1 }} }} }},
        \\        .{{ .id = 31042, .level = 12, .star = 5, .properties = .{{ .{{ .key = 12103, .base_value = 316, .add_value = 1 }} }} }},
        \\    }} }},
        \\}}
    , .{account.id});
    _ = try manage(&f, .{ .edit = .{ .uid = account.id, .source = refill_src } }, true);
    _ = try manage(&f, .{ .inspect = account.id }, true);
    var refilled = f.host.takePlayerView().?;
    defer refilled.deinit(gpa);
    try std.testing.expectEqual(@as(usize, 4), refilled.equipment.len);
    try std.testing.expectEqual(d2, @backingInt(refilled.equipment[2].uid));
    try std.testing.expectEqual(d3, @backingInt(refilled.equipment[3].uid));

    try stopHost(&f.host);
}

test "end-to-end encrypted KCP combat testing loop: loadout, practice hot-swap, real battle stats, retry, cleanup, kick, reload" {
    var f = try Fixture.init();
    defer f.deinit();
    const a = f.arena.allocator();
    try f.start();
    const account = try accountFrom(try login(a, "e2e-loop-user", "test-password"));

    {
        var client = try Client.connect();
        defer client.deinit();
        try client.authenticate(a, account);
        _ = try client.enterWorld(a);

        // 1. Apply ZON loadout online for 1651 (Kafka) and verify PlayerSyncScNotify wire payload.
        const loadout_src =
            \\.{
            \\    .version = 1,
            \\    .avatars = .{
            \\        .{
            \\            .id = 1651,
            \\            .weapon = .{ .id = 14001, .level = 55, .star = 5, .refine = 4 },
            \\            .discs = .{
            \\                .{
            \\                    .slot = 1,
            \\                    .id = 31041,
            \\                    .level = 15,
            \\                    .star = 5,
            \\                    .properties = .{
            \\                        .{ .key = 11103, .base_value = 550, .add_value = 1 },
            \\                        .{ .key = 12103, .base_value = 19, .add_value = 2 },
            \\                    },
            \\                },
            \\            },
            \\        },
            \\    },
            \\}
        ;
        _ = try manage(&f, .{ .apply_loadout = .{ .uid = account.id, .source = loadout_src } }, true);
        const gear_sync = try (try client.receive(a)).decode(pb.PlayerSyncScNotify, a);
        try std.testing.expectEqual(@as(usize, 1), gear_sync.item.?.weapon_list.items.len);
        try std.testing.expectEqual(@as(usize, 1), gear_sync.item.?.equip_list.items.len);
        try std.testing.expectEqual(@as(usize, 1), gear_sync.avatar.?.avatar_list.items.len);

        // Second idempotent apply produces zero changes and emits no sync packet.
        const idem_snap = try manage(&f, .{ .apply_loadout = .{ .uid = account.id, .source = loadout_src } }, true);
        try std.testing.expect(std.mem.find(u8, std.mem.sliceTo(&idem_snap.admin_result, 0), "created 0") != null or
            std.mem.find(u8, std.mem.sliceTo(&idem_snap.admin_result, 0), "新建 0") != null);

        // 2. Configure wood-dummy practice override -> zone 6905411 L1 with valid buff 69015401.
        _ = try manage(&f, .{ .practice_override = .{ .target = .{
            .zone_id = 6905411,
            .layer_index = 1,
            .layer_item_id = 69015401,
        } } }, true);

        // 3. Enter wood dummy (890011) over encrypted KCP and confirm redirected EnterSceneScNotify.
        var start_req: pb.StartHadalZoneBattleCsReq = .{
            .zone_id = 890011,
            .layer_index = 1,
            .room_index = 0,
            .layer_item_id = 1009917,
        };
        try start_req.first_room_avatar_id_list.appendSlice(a, &.{ 1651, 1661, 1691 });
        const start_id = try client.send(a, start_req);
        const enter1 = try (try client.receive(a)).decode(pb.EnterSceneScNotify, a);
        const hadal1 = enter1.scene.?.hadal_zone_scene_data.?;
        try std.testing.expectEqual(@as(u32, 6905411), hadal1.zone_id);
        try std.testing.expectEqual(@as(u32, 1), hadal1.layer_index);
        try std.testing.expectEqual(@as(u32, 69015401), hadal1.layer_item_id);
        const start_rsp = try (try client.receive(a)).decode(pb.StartHadalZoneBattleScRsp, a);
        _ = start_id;
        try std.testing.expectEqual(@as(i32, 0), start_rsp.retcode);

        // 4. Submit real captured EndBattleCsReq wire sample over KCP and verify DPS/anomaly/snapshot.
        const end_id = try client.sendBody(a, codec.cmdId(pb.EndBattleCsReq).?, &protocol.test_end_battle_sample);
        var saw_end_ack = false;
        while (!saw_end_ack) {
            const msg = try client.receive(a);
            if (msg.head.ack_packet_id == end_id) saw_end_ack = true;
        }
        const rec = f.host.copyBattleRecord(0).?;
        try std.testing.expect(!rec.summary.degraded);
        try std.testing.expectEqual(@as(u64, 39_710), rec.summary.duration_ms);
        try std.testing.expectEqual(@as(u64, 3_769_909), rec.summary.total_damage);
        try std.testing.expectEqual(@as(u64, 94_936), rec.summary.total_dps);
        try std.testing.expectEqual(@as(u8, 3), rec.summary.member_count);
        try std.testing.expectEqual(@as(u32, 1651), rec.summary.members[0].id);
        try std.testing.expectEqual(@as(u64, 2_678_960), rec.summary.members[0].anomaly_damage);
        try std.testing.expect(rec.summary.members[0].top_skill_count > 0);
        try std.testing.expectEqual(@as(u8, 3), rec.loadout.avatar_count);
        try std.testing.expectEqual(@as(u32, 1651), rec.loadout.avatars[0].avatar_id);
        try std.testing.expectEqual(@as(u32, 14001), rec.loadout.avatars[0].weapon.?.id);
        try std.testing.expectEqual(@as(u32, 31041), rec.loadout.avatars[0].discs[0].?.id);

        // 5. Hot-swap practice target to 6905421 L1 (no buff) and trigger RestartHadalZoneBattleCsReq without relog.
        _ = try manage(&f, .{ .practice_override = .{ .target = .{
            .zone_id = 6905421,
            .layer_index = 1,
            .layer_item_id = 0,
        } } }, true);
        const retry_id = try client.send(a, pb.RestartHadalZoneBattleCsReq{});
        const enter2 = try (try client.receive(a)).decode(pb.EnterSceneScNotify, a);
        const hadal2 = enter2.scene.?.hadal_zone_scene_data.?;
        try std.testing.expectEqual(@as(u32, 6905421), hadal2.zone_id);
        try std.testing.expectEqual(@as(u32, 1), hadal2.layer_index);
        try std.testing.expectEqual(@as(u32, 0), hadal2.layer_item_id);
        const retry_rsp = try (try client.receive(a)).decode(pb.RestartHadalZoneBattleScRsp, a);
        _ = retry_id;
        try std.testing.expectEqual(@as(i32, 0), retry_rsp.retcode);

        // 6. Seed 2 spare idle discs, clean unequipped_unlocked online, verify del_ids_7 wire sync & equipped disc preserved.
        const spare_src = try a.print(
            \\.{{
            \\    .uid = {d},
            \\    .operation = .{{ .discs = .{{
            \\        .{{ .id = 31042, .level = 15, .star = 5, .properties = .{{ .{{ .key = 12103, .base_value = 316, .add_value = 1 }} }} }},
            \\        .{{ .id = 31043, .level = 15, .star = 5, .properties = .{{ .{{ .key = 13103, .base_value = 184, .add_value = 1 }} }} }},
            \\    }} }},
            \\}}
        , .{account.id});
        _ = try manage(&f, .{ .edit = .{ .uid = account.id, .source = spare_src } }, true);
        const spare_sync = try (try client.receive(a)).decode(pb.PlayerSyncScNotify, a);
        try std.testing.expectEqual(@as(usize, 2), spare_sync.item.?.equip_list.items.len);
        const spare0 = spare_sync.item.?.equip_list.items[0].uid;
        const spare1 = spare_sync.item.?.equip_list.items[1].uid;

        _ = try manageCleanupDiscs(&f, account.id, .unequipped_unlocked, true);
        const clean_sync = try (try client.receive(a)).decode(pb.PlayerSyncScNotify, a);
        try std.testing.expectEqualSlices(u32, &.{ spare0, spare1 }, clean_sync.item.?.del_ids_7.items);

        // 7. Graceful server stop sends PlayerKickScNotify before closing session.
        f.host.requestStop();
        const kick = try (try client.receive(a)).decode(pb.PlayerKickScNotify, a);
        try std.testing.expectEqual(pb.PlayerKickReason.server_close, kick.reason.?);
    }
    try joinStopped(&f.host);

    // 8. Restart Host and verify persisted player reload passes validation with 1651's gear intact and spares gone.
    try f.start();
    _ = try manage(&f, .{ .inspect = account.id }, true);
    var reloaded = f.host.takePlayerView().?;
    defer reloaded.deinit(gpa);
    try std.testing.expectEqual(@as(usize, 1), reloaded.equipment.len);
    try std.testing.expectEqual(@as(u32, 31041), @backingInt(reloaded.equipment[0].id));
    var found_1651 = false;
    for (reloaded.avatars) |av| {
        if (@backingInt(av.id) == 1651) {
            const wuid = av.weapon_uid.get().?;
            var matched_weapon = false;
            for (reloaded.weapons) |w| {
                if (w.uid == wuid) {
                    try std.testing.expectEqual(@as(u32, 14001), @backingInt(w.id));
                    try std.testing.expectEqual(@as(u32, 55), w.level);
                    try std.testing.expectEqual(@as(u32, 4), w.refine);
                    matched_weapon = true;
                    break;
                }
            }
            try std.testing.expect(matched_weapon);
            try std.testing.expectEqual(reloaded.equipment[0].uid, av.equipment.values()[0].get().?);
            found_1651 = true;
            break;
        }
    }
    try std.testing.expect(found_1651);

    try stopHost(&f.host);
}

test "Shiyu Defense schedule E2E: PYROISC3 upgrade, CLI status/schedule set, KCP sync, and PYROISC4 reload" {
    var f = try Fixture.init();
    defer f.deinit();
    const a = f.arena.allocator();

    // 1. Seed a legacy 36-byte PYROISC3 calendar before first start (Trial 1 = 690431, Extreme 1 = 690432).
    try f.tmp.dir.createDirPath(io, "data");
    const c3_zones = [_]u32{ 690431, 6905511, 6905611, 690432, 6905421, 6905521, 6905621 };
    var c3_bytes: [36]u8 = undefined;
    @memcpy(c3_bytes[0..8], "PYROISC3");
    for (c3_zones, 0..) |zone, i| std.mem.writeInt(u32, c3_bytes[8 + i * 4 ..][0..4], zone, .little);
    try f.tmp.dir.writeFile(io, .{ .sub_path = "data/" ++ game.Hadal.Calendar.filename, .data = &c3_bytes });

    try f.start();
    // Legacy C3 keeps Deadly Assault (690431, 690432) and fills Shiyu with asset default (620661) without rewriting disk.
    const initial_snap = f.host.snapshot();
    try std.testing.expectEqual([2]u32{ 690431, 690432 }, initial_snap.schedule_zones);
    try std.testing.expectEqual([1]u32{620661}, initial_snap.shiyu_zones);
    const untouched = try f.tmp.dir.readFileAlloc(io, "data/" ++ game.Hadal.Calendar.filename, a, .unlimited);
    try std.testing.expectEqualSlices(u8, &c3_bytes, untouched);

    // 2. CLI status reports Deadly Assault + Shiyu current/default and available zones.
    var cli_buf: std.Io.Writer.Allocating = .init(gpa);
    defer cli_buf.deinit();
    try std.testing.expectEqual(management_console.Result.done, try management_console.command(&f.host, &cli_buf.writer, "status"));
    const status_text = cli_buf.written();
    try std.testing.expect(std.mem.indexOf(u8, status_text, "Entrance 9: current zone 690431, default 6905411") != null);
    try std.testing.expect(std.mem.indexOf(u8, status_text, "Entrance 16: current zone 690432, default 690502") != null);
    try std.testing.expect(std.mem.indexOf(u8, status_text, "Entrance 1 (Shiyu Critical Node): current zone 620661, default 620661") != null);
    try std.testing.expect(std.mem.indexOf(u8, status_text, "Entrance 1 available zones (Shiyu): 62001") != null);
    try std.testing.expect(std.mem.indexOf(u8, status_text, " 620661 620671 620681") != null);
    try std.testing.expect(std.mem.indexOf(u8, status_text, "700001") == null);

    // 3. Authenticate a KCP client and test separate/combined updates + cross-entrance rejection via CLI.
    const account = try accountFrom(try login(a, "shiyu-e2e", "test-password"));
    {
        var client = try Client.connect();
        defer client.deinit();
        try client.authenticate(a, account);
        _ = try client.enterWorld(a);

        // 3a. Cross-entrance mixes and invalid zones via CLI schedule set fail cleanly without mutating state.
        for ([_][]const u8{
            "schedule set shiyu 6905411",
            "schedule set shiyu 61001",
            "schedule set shiyu 700001",
            "schedule set trial 62001",
            "schedule set extreme 620661",
            "schedule set 13 620671",
            "schedule set shiyu 62001 extreme 690571",
        }) |bad_cmd| {
            cli_buf.clearRetainingCapacity();
            try std.testing.expectEqual(management_console.Result.failed, try management_console.command(&f.host, &cli_buf.writer, bad_cmd));
            const snap = f.host.snapshot();
            try std.testing.expectEqual([2]u32{ 690431, 690432 }, snap.schedule_zones);
            try std.testing.expectEqual([1]u32{620661}, snap.shiyu_zones);
        }

        // 3b. Separate Shiyu update to 7-layer period 62001 -> verify live KCP push & GetHadalZoneDataScRsp.
        cli_buf.clearRetainingCapacity();
        try std.testing.expectEqual(management_console.Result.done, try management_console.command(&f.host, &cli_buf.writer, "schedule set shiyu 62001"));
        const push1 = try (try client.receive(a)).decode(pb.PlayerSyncScNotify, a);
        const shiyu_sync1 = push1.hadal_zone.?.sync_entrance_list.items[1];
        try std.testing.expectEqual(@as(u32, 1), shiyu_sync1.entrance_id);
        try std.testing.expectEqual(@as(u32, 62001), shiyu_sync1.cur_zone_record_sync.?.zone_id);
        try std.testing.expectEqual(@as(usize, 7), shiyu_sync1.cur_zone_record_sync.?.layer_record_list.items.len);

        _ = try client.send(a, pb.GetHadalZoneDataCsReq{});
        const query1 = try (try client.receive(a)).decode(pb.GetHadalZoneDataScRsp, a);
        try std.testing.expectEqual(@as(u32, 62001), query1.hadal_entrance_list.items[1].cur_zone_record.?.zone_id);
        try std.testing.expectEqual(@as(usize, 7), query1.hadal_entrance_list.items[1].cur_zone_record.?.layer_record_list.items.len);
        try std.testing.expectEqual(@as(u32, 690431), query1.hadal_entrance_list.items[5].cur_zone_record.?.zone_id);

        // 3c. Combined shorthand update: Shiyu 62067 -> 620671 (5-layer, 8 rows), Trial 690571 -> 6905711, Extreme 690531 -> 690532.
        cli_buf.clearRetainingCapacity();
        try std.testing.expectEqual(management_console.Result.done, try management_console.command(&f.host, &cli_buf.writer, "schedule set shiyu 62067 trial 690571 extreme 690531"));
        const push2 = try (try client.receive(a)).decode(pb.PlayerSyncScNotify, a);
        const sync_list2 = push2.hadal_zone.?.sync_entrance_list.items;
        try std.testing.expectEqual(@as(u32, 620671), sync_list2[1].cur_zone_record_sync.?.zone_id);
        try std.testing.expectEqual(@as(usize, 8), sync_list2[1].cur_zone_record_sync.?.layer_record_list.items.len);
        try std.testing.expectEqual(@as(u32, 6905711), sync_list2[5].cur_zone_record_sync.?.zone_id);
        try std.testing.expectEqual(@as(u32, 690532), sync_list2[10].cur_zone_record_sync.?.zone_id);

        // 3d. ZON file schedule command also supports combined Shiyu + Deadly Assault updates.
        const zon_path = try std.fs.path.join(a, &.{ try f.tmp.dir.realPathFileAlloc(io, ".", a), "combined.zon" });
        try f.tmp.dir.writeFile(io, .{ .sub_path = "combined.zon", .data = ".{ .{ .entrance_id = 1, .zone_id = 62037 }, .{ .entrance_id = 9, .zone_id = 6905411 } }\n" });
        const zon_cmd = try a.print("schedule \"{s}\"", .{zon_path});
        cli_buf.clearRetainingCapacity();
        try std.testing.expectEqual(management_console.Result.done, try management_console.command(&f.host, &cli_buf.writer, zon_cmd));
        const push3 = try (try client.receive(a)).decode(pb.PlayerSyncScNotify, a);
        try std.testing.expectEqual(@as(u32, 62037), push3.hadal_zone.?.sync_entrance_list.items[1].cur_zone_record_sync.?.zone_id);
        try std.testing.expectEqual(@as(usize, 7), push3.hadal_zone.?.sync_entrance_list.items[1].cur_zone_record_sync.?.layer_record_list.items.len);
        try std.testing.expectEqual(@as(u32, 6905411), push3.hadal_zone.?.sync_entrance_list.items[5].cur_zone_record_sync.?.zone_id);
    }

    try stopHost(&f.host);

    // 4. Saved file on disk is 20-byte PYROISC4, and restart restores both Deadly Assault and Shiyu periods.
    const saved_bytes = try f.tmp.dir.readFileAlloc(io, "data/" ++ game.Hadal.Calendar.filename, a, .unlimited);
    try std.testing.expectEqual(@as(usize, 20), saved_bytes.len);
    try std.testing.expectEqualStrings("PYROISC4", saved_bytes[0..8]);

    try f.start();
    const reloaded = f.host.snapshot();
    try std.testing.expectEqual([2]u32{ 6905411, 690532 }, reloaded.schedule_zones);
    try std.testing.expectEqual([1]u32{62037}, reloaded.shiyu_zones);

    {
        var client = try Client.connect();
        defer client.deinit();
        try client.authenticate(a, account);
        _ = try client.enterWorld(a);
        _ = try client.send(a, pb.GetHadalZoneDataCsReq{});
        const queried = try (try client.receive(a)).decode(pb.GetHadalZoneDataScRsp, a);
        try std.testing.expectEqual(@as(u32, 62037), queried.hadal_entrance_list.items[1].cur_zone_record.?.zone_id);
        try std.testing.expectEqual(@as(usize, 7), queried.hadal_entrance_list.items[1].cur_zone_record.?.layer_record_list.items.len);
        try std.testing.expectEqual(@as(u32, 6905411), queried.hadal_entrance_list.items[5].cur_zone_record.?.zone_id);
        try std.testing.expectEqual(@as(u32, 690532), queried.hadal_entrance_list.items[10].cur_zone_record.?.zone_id);
    }

    try stopHost(&f.host);
}
