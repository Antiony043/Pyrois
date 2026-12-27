const std = @import("std");
const pb = @import("protobuf.zig");
const verify = @import("verify.zig");
const active_end_battle_sample = @import("root.zig").test_end_battle_sample;

fn Number(comptime T: type, comptime xor: u32) type {
    return struct {
        pub const init: @This() = .{};
        pub const value_field_desc: pb.FieldDesc = .{ .number = 1, .xor = xor };
        value: T = 0,
    };
}

fn expectEncoding(comptime set: pb.Descriptors, message: anytype, expected: []const u8) !void {
    const encoded = try pb.encodeAlloc(set, std.testing.allocator, message);
    defer std.testing.allocator.free(encoded);
    try std.testing.expectEqualSlices(u8, expected, encoded);
    try std.testing.expectEqual(expected.len, pb.encodingLength(set, message));
}

const Scalar = struct {
    pub const init: @This() = .{};
    pub const value_field_desc = .{ .number = 1, .xor = 0 };
    value: i32 = 0,
};

test "negative int32 uses ten-byte sign-extended varint" {
    const encoded = try pb.encodeAlloc(.main, std.testing.allocator, Scalar{ .value = -1 });
    defer std.testing.allocator.free(encoded);
    try std.testing.expectEqualSlices(u8, &.{ 0x08, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x01 }, encoded);
}

test "truncated tag is not an empty message" {
    var reader: std.Io.Reader = .fixed(&.{0x80});
    try std.testing.expectError(error.EndOfStream, pb.decode(.main, Scalar, std.testing.allocator, &reader));
}

test "known field rejects mismatched wire type" {
    var reader: std.Io.Reader = .fixed(&.{ 0x0a, 0x00 });
    try std.testing.expectError(error.Malformed, pb.decode(.main, Scalar, std.testing.allocator, &reader));
}

test "truncated packed value is not a valid repeated list" {
    const List = struct {
        pub const init: @This() = .{};
        pub const values_field_desc = .{ .number = 1, .xor = 0 };
        values: std.ArrayList(u32) = .empty,
    };
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var reader: std.Io.Reader = .fixed(&.{ 0x0a, 0x01, 0x80 });
    try std.testing.expectError(error.EndOfStream, pb.decode(.main, List, arena.allocator(), &reader));
}

// Reference wire bytes for the stable PacketHead are documented in
// src/protocol/fixtures/protobuf/README.md. Here we verify full round-trip
// fidelity on the active descriptor alongside the stable PacketHead encoding.
test "reference token response and stable packet header" {
    const response: pb.main.PlayerGetTokenScRsp = .{
        .sign = "fixture-sign",
        .uid = 10001,
        .retcode = 0,
        .blacklist_end_timestamp = 0,
        .blacklist_reason = 0,
        .server_rand_key = "fixture-rand",
    };
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    try std.testing.expectEqual(@as(?u16, 8734), pb.cmdId(pb.main.PlayerGetTokenScRsp));
    try std.testing.expectEqual(@as(?u16, 6698), pb.cmdId(pb.main.PlayerGetTokenCsReq));
    const reencoded = try pb.encodeAlloc(.main, arena.allocator(), response);
    var reader2: std.Io.Reader = .fixed(reencoded);
    try std.testing.expectEqualDeep(response, try pb.decode(.main, pb.main.PlayerGetTokenScRsp, arena.allocator(), &reader2));
    const head: pb.stable.PacketHead = .{ .packet_id = 300, .ack_packet_id = 7 };
    try expectEncoding(.stable, head, &.{ 0x08, 0xac, 0x02, 0x58, 0x07 });
    var reader: std.Io.Reader = .fixed(&.{ 0x08, 0xac, 0x02, 0x58, 0x07 });
    try std.testing.expectEqualDeep(head, try pb.decode(.stable, pb.stable.PacketHead, arena.allocator(), &reader));
    try std.testing.expectEqual(null, pb.cmdId(Scalar));
}

test "independent unsigned varint boundaries and overflow" {
    const cases = [_]struct { value: u64, bytes: []const u8 }{
        .{ .value = 0, .bytes = &.{ 0x08, 0x00 } },
        .{ .value = 127, .bytes = &.{ 0x08, 0x7f } },
        .{ .value = 128, .bytes = &.{ 0x08, 0x80, 0x01 } },
        .{ .value = 16383, .bytes = &.{ 0x08, 0xff, 0x7f } },
        .{ .value = 16384, .bytes = &.{ 0x08, 0x80, 0x80, 0x01 } },
        .{ .value = 0xffffffff, .bytes = &.{ 0x08, 0xff, 0xff, 0xff, 0xff, 0x0f } },
        .{ .value = 0xffffffffffffffff, .bytes = &.{ 0x08, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x01 } },
    };
    for (cases) |case| {
        try expectEncoding(.main, Number(u64, 0){ .value = case.value }, case.bytes);
        var reader: std.Io.Reader = .fixed(case.bytes);
        const decoded = try pb.decode(.main, Number(u64, 0), std.testing.allocator, &reader);
        try std.testing.expectEqual(case.value, decoded.value);
    }
    const malformed = [_][]const u8{
        &.{ 0x08, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x02 },
        &.{ 0x08, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80 },
    };
    for (malformed) |bytes| {
        var reader: std.Io.Reader = .fixed(bytes);
        try std.testing.expectError(error.Malformed, pb.decode(.main, Number(u64, 0), std.testing.allocator, &reader));
    }
    var overflow: std.Io.Reader = .fixed(&.{ 0x08, 0x80, 0x80, 0x80, 0x80, 0x10 });
    try std.testing.expectError(error.Malformed, pb.decode(.main, Number(u32, 0), std.testing.allocator, &overflow));
}

test "signed integers and field xor use the declared width" {
    const minus_one = [_]u8{ 0x08, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x01 };
    const min32 = [_]u8{ 0x08, 0x80, 0x80, 0x80, 0x80, 0xf8, 0xff, 0xff, 0xff, 0xff, 0x01 };
    const min64 = [_]u8{ 0x08, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x80, 0x01 };
    try expectEncoding(.main, Number(i64, 0){ .value = -1 }, &minus_one);
    try expectEncoding(.main, Number(i32, 0){ .value = std.math.minInt(i32) }, &min32);
    try expectEncoding(.main, Number(i64, 0){ .value = std.math.minInt(i64) }, &min64);
    try expectEncoding(.main, Number(i32, 0xffffffff){ .value = 0 }, &minus_one);
    try expectEncoding(.main, Number(i32, 1){ .value = -2 }, &minus_one);
    inline for (.{ i32, i64 }) |T| {
        var reader: std.Io.Reader = .fixed(&minus_one);
        try std.testing.expectEqual(@as(T, -1), (try pb.decode(.main, Number(T, 0), std.testing.allocator, &reader)).value);
        reader = .fixed(if (T == i32) &min32 else &min64);
        try std.testing.expectEqual(std.math.minInt(T), (try pb.decode(.main, Number(T, 0), std.testing.allocator, &reader)).value);
    }
    var reader: std.Io.Reader = .fixed(&minus_one);
    try std.testing.expectEqual(0, (try pb.decode(.main, Number(i32, 0xffffffff), std.testing.allocator, &reader)).value);
    try expectEncoding(.main, Number(u32, 0x55){ .value = 0x155 }, &.{ 0x08, 0x80, 0x02 });
}

test "truncated field values lengths and nested messages fail" {
    const Bytes = struct {
        pub const value_field_desc: pb.FieldDesc = .{ .number = 1 };
        value: []const u8 = "",
    };
    const Nested = struct {
        pub const value_field_desc: pb.FieldDesc = .{ .number = 1 };
        value: ?Scalar = null,
    };
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    inline for (.{ Scalar, Bytes, Nested }) |T| {
        const cases: []const []const u8 = if (T == Scalar) &.{ &.{0x08}, &.{ 0x08, 0x80 } } else &.{ &.{0x0a}, &.{ 0x0a, 0x80 }, &.{ 0x0a, 0x02 }, &.{ 0x0a, 0x02, 0x08 }, &.{ 0x0a, 0x03, 0x08, 0x01 } };
        for (cases) |bytes| {
            var reader: std.Io.Reader = .fixed(bytes);
            try std.testing.expectError(error.EndOfStream, pb.decode(.main, T, arena.allocator(), &reader));
        }
    }
    var oversized: std.Io.Reader = .fixed(&.{ 0x0a, 0x80, 0x80, 0x80, 0x80, 0x10 });
    try std.testing.expectError(error.Malformed, pb.decode(.main, Bytes, arena.allocator(), &oversized));
    var fixed32: std.Io.Reader = .fixed(&.{ 0x0d, 0, 0, 0 });
    try std.testing.expectError(error.EndOfStream, pb.decode(.main, Number(f32, 0), arena.allocator(), &fixed32));
    var fixed64: std.Io.Reader = .fixed(&.{ 0x09, 0, 0, 0, 0, 0, 0, 0 });
    try std.testing.expectError(error.EndOfStream, pb.decode(.main, Number(f64, 0), arena.allocator(), &fixed64));
}

test "unknown fields skip exact wire payload and empty messages still validate" {
    const bytes = [_]u8{
        0x10, 0xac, 0x02,
        0x19, 1,    2,
        3,    4,    5,
        6,    7,    8,
        0x22, 3,    'a',
        'b',  'c',  0x2d,
        9,    10,   11,
        12,   0x08, 42,
    };
    var reader: std.Io.Reader = .fixed(&bytes);
    try std.testing.expectEqual(42, (try pb.decode(.main, Scalar, std.testing.allocator, &reader)).value);
    const Empty = struct {};
    reader = .fixed(&bytes);
    _ = try pb.decode(.main, Empty, std.testing.allocator, &reader);
    const malformed = [_][]const u8{ &.{0}, &.{0x0b}, &.{0x0c}, &.{0x0e}, &.{0x0f}, &.{ 0x80, 0x80, 0x80, 0x80, 0x10 } };
    for (malformed) |bad| {
        reader = .fixed(bad);
        try std.testing.expectError(error.Malformed, pb.decode(.main, Empty, std.testing.allocator, &reader));
    }
    const truncated = [_][]const u8{ &.{0x80}, &.{0x10}, &.{ 0x19, 1 }, &.{ 0x22, 2, 'a' }, &.{ 0x2d, 9 } };
    for (truncated) |bad| {
        reader = .fixed(bad);
        try std.testing.expectError(error.EndOfStream, pb.decode(.main, Empty, std.testing.allocator, &reader));
    }
}

test "packed and unpacked repeated values append with xor and fixed floats" {
    const Lists = struct {
        pub const values_field_desc: pb.FieldDesc = .{ .number = 1, .xor = 0x55 };
        pub const floats_field_desc: pb.FieldDesc = .{ .number = 2 };
        values: std.ArrayList(u32) = .empty,
        floats: std.ArrayList(f32) = .empty,
    };
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var reader: std.Io.Reader = .fixed(&.{ 0x0a, 3, 0x55, 0x80, 0x02, 0x08, 0x54, 0x0a, 0, 0x12, 4, 0, 0, 0x80, 0x3f });
    const decoded = try pb.decode(.main, Lists, arena.allocator(), &reader);
    try std.testing.expectEqualSlices(u32, &.{ 0, 0x155, 1 }, decoded.values.items);
    try std.testing.expectEqualSlices(f32, &.{1}, decoded.floats.items);
    const truncated = [_][]const u8{ &.{ 0x0a, 2, 0x55 }, &.{ 0x12, 3, 0, 0, 0 }, &.{ 0x12, 8, 0, 0, 0, 0 } };
    for (truncated) |bytes| {
        reader = .fixed(bytes);
        try std.testing.expectError(error.EndOfStream, pb.decode(.main, Lists, arena.allocator(), &reader));
    }
}

test "self-described oneof handles last choice and optional messages" {
    const Choice = struct {
        pub const integer_field_desc: pb.FieldDesc = .{ .number = 1, .xor = 0x55 };
        pub const text_field_desc: pb.FieldDesc = .{ .number = 2 };
        pub const child_field_desc: pb.FieldDesc = .{ .number = 3 };
        // Deliberately matches generated optional oneofs without a default.
        choice: ?union(enum) { integer: i32, text: []const u8, child: ?Scalar },
    };
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var reader: std.Io.Reader = .fixed(&.{ 0x08, 0x54, 0x12, 3, 'a', 'b', 'c' });
    const decoded = try pb.decode(.main, Choice, arena.allocator(), &reader);
    try std.testing.expectEqualStrings("abc", decoded.choice.?.text);
    try expectEncoding(.main, decoded, &.{ 0x12, 3, 'a', 'b', 'c' });
    reader = .fixed(&.{ 0x1a, 2, 0x08, 7 });
    const nested = try pb.decode(.main, Choice, arena.allocator(), &reader);
    try std.testing.expectEqual(7, nested.choice.?.child.?.value);
    try expectEncoding(.main, nested, &.{ 0x1a, 2, 0x08, 7 });
    reader = .fixed("");
    try std.testing.expectEqual(null, (try pb.decode(.main, Choice, arena.allocator(), &reader)).choice);
    reader = .fixed(&.{ 0x08, 0x54 });
    try std.testing.expectEqual(1, (try pb.decode(.main, Choice, arena.allocator(), &reader)).choice.?.integer);
    reader = .fixed(&.{ 0x0a, 0 });
    try std.testing.expectError(error.Malformed, pb.decode(.main, Choice, arena.allocator(), &reader));
}

test "decoded bytes own their storage and open enum preserves unknown value" {
    const Message = struct {
        const Open = enum(i32) { zero = 0, _ };
        pub const bytes_field_desc: pb.FieldDesc = .{ .number = 1 };
        pub const value_field_desc: pb.FieldDesc = .{ .number = 2 };
        bytes: []const u8 = "",
        value: Open = .zero,
    };
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var input = [_]u8{ 0x0a, 3, 'a', 'b', 'c', 0x10, 42 };
    var reader: std.Io.Reader = .fixed(&input);
    const decoded = try pb.decode(.main, Message, arena.allocator(), &reader);
    input[2] = 'x';
    try std.testing.expectEqualStrings("abc", decoded.bytes);
    try std.testing.expectEqual(42, @backingInt(decoded.value));
    try expectEncoding(.main, decoded, &.{ 0x0a, 3, 'a', 'b', 'c', 0x10, 42 });
}

test "unsigned enum identities retain the complete u32 domain" {
    const Message = struct {
        const Uid = enum(u32) { zero = 0, _ };
        pub const uid_field_desc: pb.FieldDesc = .{ .number = 1 };
        uid: Uid = .zero,
    };
    const cases = [_]struct { uid: u32, bytes: []const u8 }{
        .{ .uid = 0x80000000, .bytes = &.{ 0x08, 0x80, 0x80, 0x80, 0x80, 0x08 } },
        .{ .uid = 0xffffffff, .bytes = &.{ 0x08, 0xff, 0xff, 0xff, 0xff, 0x0f } },
    };
    for (cases) |case| {
        try expectEncoding(.main, Message{ .uid = @fromBackingInt(@intCast(case.uid)) }, case.bytes);
        var reader: std.Io.Reader = .fixed(case.bytes);
        const decoded = try pb.decode(.main, Message, std.testing.allocator, &reader);
        try std.testing.expectEqual(case.uid, @backingInt(decoded.uid));
    }
    var overflow: std.Io.Reader = .fixed(&.{ 0x08, 0x80, 0x80, 0x80, 0x80, 0x10 });
    try std.testing.expectError(error.Malformed, pb.decode(.main, Message, std.testing.allocator, &overflow));
}

test "fixed floats bool and closed enum have explicit wire semantics" {
    try expectEncoding(.main, Number(f32, 0){ .value = 1.5 }, &.{ 0x0d, 0, 0, 0xc0, 0x3f });
    try expectEncoding(.main, Number(f64, 0){ .value = -2 }, &.{ 0x09, 0, 0, 0, 0, 0, 0, 0, 0xc0 });
    const Message = struct {
        const Closed = enum(i32) { zero = 0, negative = -1 };
        pub const flag_field_desc: pb.FieldDesc = .{ .number = 1 };
        pub const state_field_desc: pb.FieldDesc = .{ .number = 2 };
        flag: bool = false,
        state: Closed = .zero,
    };
    var reader: std.Io.Reader = .fixed(&.{ 0x08, 2, 0x10, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 1 });
    const decoded = try pb.decode(.main, Message, std.testing.allocator, &reader);
    try std.testing.expect(decoded.flag);
    try std.testing.expectEqual(Message.Closed.negative, decoded.state);
    try expectEncoding(.main, decoded, &.{ 0x08, 1, 0x10, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 1 });
    reader = .fixed(&.{ 0x10, 42 });
    try std.testing.expectError(error.Malformed, pb.decode(.main, Message, std.testing.allocator, &reader));
}

fn allocationCase(allocator: std.mem.Allocator) !void {
    const Entry = struct {
        pub const name_field_desc: pb.FieldDesc = .{ .number = 1 };
        name: []const u8 = "",
    };
    const Message = struct {
        pub const entries_field_desc: pb.FieldDesc = .{ .number = 1 };
        entries: std.ArrayList(Entry) = .empty,
    };
    const bytes = "\x0a\x05\x0a\x03abc\x0a\x05\x0a\x03def";
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    var reader: std.Io.Reader = .fixed(bytes);
    const decoded = try pb.decode(.main, Message, arena.allocator(), &reader);
    try std.testing.expectEqual(2, decoded.entries.items.len);
    try std.testing.expectEqualStrings("abc", decoded.entries.items[0].name);
    try std.testing.expectEqualStrings("def", decoded.entries.items[1].name);
    const encoded = try pb.encodeAlloc(.main, allocator, decoded);
    defer allocator.free(encoded);
    try std.testing.expectEqualSlices(u8, bytes, encoded);
}

test "nested repeated ownership and allocation failures clean up through caller arena" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, allocationCase, .{});
}

test "login data and city messages roundtrip" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    inline for (.{
        pb.main.PlayerGetTokenCsReq,       pb.main.PlayerGetTokenScRsp,
        pb.main.PlayerLoginCsReq,          pb.main.PlayerLoginScRsp,
        pb.main.GetSelfBasicInfoCsReq,     pb.main.GetSelfBasicInfoScRsp,
        pb.main.GetAvatarDataCsReq,        pb.main.GetAvatarDataScRsp,
        pb.main.GetBuddyDataCsReq,         pb.main.GetBuddyDataScRsp,
        pb.main.GetWeaponDataCsReq,        pb.main.GetWeaponDataScRsp,
        pb.main.GetEquipDataCsReq,         pb.main.GetEquipDataScRsp,
        pb.main.GetItemDataCsReq,          pb.main.GetItemDataScRsp,
        pb.main.GetWishlistDataCsReq,      pb.main.GetWishlistDataScRsp,
        pb.main.GetMiscDataCsReq,          pb.main.GetMiscDataScRsp,
        pb.main.GetServerTimestampCsReq,   pb.main.GetServerTimestampScRsp,
        pb.main.GetAreaMapDataCsReq,       pb.main.GetAreaMapDataScRsp,
        pb.main.GetNewAreaPortalListCsReq, pb.main.GetNewAreaPortalListScRsp,
        pb.main.EnterWorldCsReq,           pb.main.EnterWorldScRsp,
        pb.main.LeaveCurSceneCsReq,        pb.main.EnterSectionCsReq,
        pb.main.EnterSectionCompleteCsReq, pb.main.EnterSectionCompleteScRsp,
        pb.main.SavePosInMainCityCsReq,    pb.main.ModMainCityTimeCsReq,
        pb.main.SectionRefreshCsReq,       pb.main.SectionRefreshScRsp,
        pb.main.EnterSceneScNotify,        pb.main.HallRefreshScNotify,
        pb.main.KeepAliveNotify,
    }) |T| {
        var reader: std.Io.Reader = .fixed("");
        const decoded = try pb.decode(.main, T, arena.allocator(), &reader);
        const encoded = try pb.encodeAlloc(.main, arena.allocator(), decoded);
        reader = .fixed(encoded);
        try std.testing.expectEqualDeep(decoded, try pb.decode(.main, T, arena.allocator(), &reader));
    }
}

test "Aethon schema compiles and verifies recursively with semantic identifiers" {
    comptime verify.verifyAethonSchema(pb.main, pb.main_desc);
    try std.testing.expectEqualStrings("AETHON01", pb.main_desc.schema_magic);
    try std.testing.expect(pb.main_desc.client_version.len > 0);
    try std.testing.expect(pb.main_desc.pe_timestamp != 0);
}

test "real 3277B EndBattleCsReq decodes FightResult and BattleStatistics faithfully" {
    var arena_state: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena_state.deinit();
    const a = arena_state.allocator();

    try std.testing.expectEqual(@as(usize, 3277), active_end_battle_sample.len);
    const req = try pb.decodeBorrowed(.main, pb.main.EndBattleCsReq, a, &active_end_battle_sample);
    const fr = req.fight_result.?;
    try std.testing.expectEqual(@as(i32, 1), fr.result);
    try std.testing.expectEqual(@as(usize, 3143), fr.battle_stats_raw.len);

    const stats = try pb.decodeBorrowed(.main, pb.main.BattleStatistics, a, fr.battle_stats_raw);
    try std.testing.expectEqual(@as(u32, 19800116), stats.scene_id);
    try std.testing.expectEqual(@as(i64, 39), stats.duration_sec);
    try std.testing.expectEqual(@as(i64, 39710), stats.duration_ms);
    try std.testing.expectEqual(@as(i32, 1), stats.result);
    try std.testing.expectEqual(@as(usize, 3), stats.avatar_list.items.len);
    try std.testing.expectEqual(@as(usize, 0), stats.buddy_list.items.len);
    try std.testing.expectEqual(@as(u32, 1651), stats.avatar_list.items[0].avatar_id);
    try std.testing.expectEqual(@as(i64, 3367434), stats.avatar_list.items[0].damage);
    try std.testing.expectEqual(@as(usize, 12), stats.avatar_list.items[0].skill_list.items.len);
    try std.testing.expectEqual(@as(i64, 688474), stats.avatar_list.items[0].skill_damage);
    try std.testing.expectEqual(@as(usize, 2), stats.avatar_list.items[0].anomaly_list.items.len);
    try std.testing.expectEqual(@as(i64, 490881), stats.avatar_list.items[0].anomaly_list.items[0].damage);
    try std.testing.expectEqual(@as(i64, 2188079), stats.avatar_list.items[0].anomaly_list.items[1].damage);
    var anomaly_sum: i64 = 0;
    for (stats.avatar_list.items[0].anomaly_list.items) |entry| anomaly_sum += entry.damage;
    try std.testing.expectEqual(@as(i64, 2678960), anomaly_sum);
    try std.testing.expectEqual(stats.avatar_list.items[0].damage, stats.avatar_list.items[0].skill_damage + anomaly_sum);
    try std.testing.expectEqual(@as(u32, 1661), stats.avatar_list.items[1].avatar_id);
    try std.testing.expectEqual(@as(i64, 157878), stats.avatar_list.items[1].damage);
    try std.testing.expectEqual(@as(usize, 3), stats.avatar_list.items[1].skill_list.items.len);
    try std.testing.expectEqual(@as(u32, 1691), stats.avatar_list.items[2].avatar_id);
    try std.testing.expectEqual(@as(i64, 244597), stats.avatar_list.items[2].damage);
    try std.testing.expectEqual(@as(usize, 7), stats.avatar_list.items[2].skill_list.items.len);
}

test "avatar weapon position and time vectors" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();
    var reader: std.Io.Reader = .fixed("");

    var avatar: pb.main.GetAvatarDataScRsp = .init;
    try avatar.avatar_list.append(allocator, .{ .id = 1011, .level = 60, .rank = 6, .cur_weapon_uid = 20001, .unlocked_talent_num = 6 });
    const rt_avatar = try pb.encodeAlloc(.main, allocator, avatar);
    reader = .fixed(rt_avatar);
    try std.testing.expectEqualDeep(avatar.avatar_list.items, (try pb.decode(.main, pb.main.GetAvatarDataScRsp, allocator, &reader)).avatar_list.items);

    var weapon: pb.main.GetWeaponDataScRsp = .init;
    try weapon.weapon_list.append(allocator, .{ .id = 12001, .uid = 20001, .level = 60, .star = 5, .refine_level = 5 });
    const rt_weapon = try pb.encodeAlloc(.main, allocator, weapon);
    reader = .fixed(rt_weapon);
    try std.testing.expectEqualDeep(weapon.weapon_list.items, (try pb.decode(.main, pb.main.GetWeaponDataScRsp, allocator, &reader)).weapon_list.items);

    var pos: pb.main.SavePosInMainCityCsReq = .{ .section_id = 1, .real_save = true, .position = .init };
    try pos.position.?.position.appendSlice(allocator, &.{ 1.5, -2.0, 3.0 });
    try pos.position.?.rotation.appendSlice(allocator, &.{ 0.0, 90.0, 0.0 });
    const rt_pos = try pb.encodeAlloc(.main, allocator, pos);
    reader = .fixed(rt_pos);
    const decoded_pos2 = try pb.decode(.main, pb.main.SavePosInMainCityCsReq, allocator, &reader);
    try std.testing.expect(decoded_pos2.real_save);
    try std.testing.expectEqual(@as(u32, 1), decoded_pos2.section_id);
    try std.testing.expectEqualSlices(f64, &.{ 1.5, -2, 3 }, decoded_pos2.position.?.position.items);
    try std.testing.expectEqualSlices(f64, &.{ 0, 90, 0 }, decoded_pos2.position.?.rotation.items);

    const rt_time = try pb.encodeAlloc(.main, allocator, pb.main.ModMainCityTimeCsReq{ .time_period = 3 });
    reader = .fixed(rt_time);
    try std.testing.expectEqual(@as(u32, 3), (try pb.decode(.main, pb.main.ModMainCityTimeCsReq, allocator, &reader)).time_period);
}

test "truncated 4 GiB length-delimited field fails before huge allocation" {
    const Bytes = struct {
        pub const value_field_desc: pb.FieldDesc = .{ .number = 1 };
        value: []const u8 = "",
    };
    var reader: std.Io.Reader = .fixed(&.{ 0x0a, 0xff, 0xff, 0xff, 0xff, 0x0f });
    try std.testing.expectError(error.EndOfStream, pb.decode(.main, Bytes, std.testing.allocator, &reader));
}

test "decodeBorrowed borrows string slices zero-copy and matches decode boundaries" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const allocator = arena.allocator();

    const response: pb.main.PlayerGetTokenScRsp = .{
        .sign = "borrowed-sign-value",
        .uid = 10001,
        .server_rand_key = "borrowed-rand-key",
    };
    const encoded = try pb.encodeAlloc(.main, std.testing.allocator, response);
    defer std.testing.allocator.free(encoded);
    try std.testing.expectEqual(encoded.len, pb.encodingLength(.main, response));

    const decoded = try pb.decodeBorrowed(.main, pb.main.PlayerGetTokenScRsp, allocator, encoded);
    try std.testing.expectEqualDeep(response, decoded);
    try std.testing.expect(@intFromPtr(decoded.sign.ptr) >= @intFromPtr(encoded.ptr));
    try std.testing.expect(@intFromPtr(decoded.sign.ptr) < @intFromPtr(encoded.ptr) + encoded.len);

    // Truncated / malformed boundaries must match decode() without heap allocation.
    try std.testing.expectError(error.EndOfStream, pb.decodeBorrowed(.main, pb.main.PlayerGetTokenScRsp, std.testing.allocator, encoded[0 .. encoded.len - 1]));
    try std.testing.expectError(error.Malformed, pb.decodeBorrowed(.main, Scalar, std.testing.allocator, &.{ 0x0a, 0x00 }));
}

test "BoundedList matches ArrayList wire encoding and rejects overflow" {
    const Entry = struct {
        pub const key_field_desc: pb.FieldDesc = .{ .number = 1 };
        pub const value_field_desc: pb.FieldDesc = .{ .number = 2 };
        key: u32 = 0,
        value: u32 = 0,
    };
    const ArrayMsg = struct {
        pub const entries_field_desc: pb.FieldDesc = .{ .number = 5 };
        entries: std.ArrayList(Entry) = .empty,
    };
    const BoundedMsg = struct {
        pub const entries_field_desc: pb.FieldDesc = .{ .number = 5 };
        entries: pb.BoundedList(Entry, 5) = .empty,
    };

    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var arr_msg: ArrayMsg = .{};
    var bnd_msg: BoundedMsg = .{};
    for ([_]Entry{
        .{ .key = 11103, .value = 550 },
        .{ .key = 12103, .value = 300 },
        .{ .key = 13103, .value = 450 },
    }) |entry| {
        try arr_msg.entries.append(a, entry);
        try bnd_msg.entries.append(entry);
    }

    const expected = try pb.encodeAlloc(.main, a, arr_msg);
    const actual = try pb.encodeAlloc(.main, a, bnd_msg);
    try std.testing.expectEqualSlices(u8, expected, actual);

    var reader: std.Io.Reader = .fixed(actual);
    const dec_stream = try pb.decode(.main, BoundedMsg, a, &reader);
    try std.testing.expectEqualDeep(bnd_msg, dec_stream);
    const dec_borrowed = try pb.decodeBorrowed(.main, BoundedMsg, a, actual);
    try std.testing.expectEqualDeep(bnd_msg, dec_borrowed);

    var too_many: ArrayMsg = .{};
    for (0..6) |i| try too_many.entries.append(a, .{ .key = @intCast(i + 1), .value = 10 });
    const over_wire = try pb.encodeAlloc(.main, a, too_many);
    var over_reader: std.Io.Reader = .fixed(over_wire);
    try std.testing.expectError(error.Malformed, pb.decode(.main, BoundedMsg, a, &over_reader));
    try std.testing.expectError(error.Malformed, pb.decodeBorrowed(.main, BoundedMsg, a, over_wire));
}

test "decode and decodeBorrowed enforce maximum message nesting depth" {
    const Node = struct {
        pub const child_field_desc: pb.FieldDesc = .{ .number = 1 };
        child: std.ArrayList(@This()) = .empty,
    };

    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // Build nested length-delimited payloads of depth D (D wrappers around empty leaf).
    const buildNested = struct {
        fn run(alloc: std.mem.Allocator, depth: usize) ![]u8 {
            var current: []u8 = try alloc.alloc(u8, 0);
            for (0..depth) |_| {
                var next = try alloc.alloc(u8, 2 + current.len);
                next[0] = 0x0a; // field 1, length-delimited
                next[1] = @intCast(current.len);
                @memcpy(next[2..], current);
                current = next;
            }
            return current;
        }
    }.run;

    const ok_wire = try buildNested(a, pb.max_nesting_depth);
    var ok_reader: std.Io.Reader = .fixed(ok_wire);
    _ = try pb.decode(.main, Node, a, &ok_reader);
    _ = try pb.decodeBorrowed(.main, Node, a, ok_wire);

    const too_deep = try buildNested(a, pb.max_nesting_depth + 1);
    var deep_reader: std.Io.Reader = .fixed(too_deep);
    try std.testing.expectError(error.Malformed, pb.decode(.main, Node, a, &deep_reader));
    try std.testing.expectError(error.Malformed, pb.decodeBorrowed(.main, Node, a, too_deep));
}

test "KeyValue encodes #1 key #2 value and roundtrips Aethon map messages" {
    const SubMsg = struct {
        pub const init: @This() = .{};
        pub const count_field_desc: pb.FieldDesc = .{ .number = 1 };
        count: u32 = 0,
    };
    const MapMsg = struct {
        pub const init: @This() = .{};
        pub const u32_i32_field_desc: pb.FieldDesc = .{ .number = 1 };
        pub const str_i32_field_desc: pb.FieldDesc = .{ .number = 2 };
        pub const u32_u64_field_desc: pb.FieldDesc = .{ .number = 3 };
        pub const u32_str_field_desc: pb.FieldDesc = .{ .number = 4 };
        pub const u32_sub_field_desc: pb.FieldDesc = .{ .number = 5 };
        u32_i32: std.ArrayList(pb.KeyValue(u32, i32)) = .empty,
        str_i32: std.ArrayList(pb.KeyValue([]const u8, i32)) = .empty,
        u32_u64: std.ArrayList(pb.KeyValue(u32, u64)) = .empty,
        u32_str: std.ArrayList(pb.KeyValue(u32, []const u8)) = .empty,
        u32_sub: std.ArrayList(pb.KeyValue(u32, ?SubMsg)) = .empty,
    };

    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // Exact wire byte check against manual #1 key / #2 value encoding
    const StrIntOnly = struct {
        pub const init: @This() = .{};
        pub const entries_field_desc: pb.FieldDesc = .{ .number = 1 };
        entries: std.ArrayList(pb.KeyValue([]const u8, i32)) = .empty,
    };
    var manual_msg: StrIntOnly = .init;
    try manual_msg.entries.append(a, .{ .key = "k", .value = 7 });
    // field 1 (0x0a), len 5, [key #1 (0x0a), len 1, 'k', val #2 (0x10), 7]
    try expectEncoding(.main, manual_msg, &.{ 0x0a, 0x05, 0x0a, 0x01, 'k', 0x10, 0x07 });

    var msg: MapMsg = .init;
    try msg.u32_i32.append(a, .{ .key = 10, .value = -5 });
    try msg.str_i32.append(a, .{ .key = "OpenType", .value = 1 });
    try msg.u32_u64.append(a, .{ .key = 42, .value = 0x1_0000_0001 });
    try msg.u32_str.append(a, .{ .key = 2813, .value = "abc" });
    try msg.u32_sub.append(a, .{ .key = 1, .value = null });
    try msg.u32_sub.append(a, .{ .key = 2, .value = .{ .count = 9 } });

    const wire = try pb.encodeAlloc(.main, a, msg);
    try std.testing.expectEqual(wire.len, pb.encodingLength(.main, msg));

    var reader: std.Io.Reader = .fixed(wire);
    const dec_stream = try pb.decode(.main, MapMsg, a, &reader);
    try std.testing.expectEqualDeep(msg, dec_stream);

    const dec_borrowed = try pb.decodeBorrowed(.main, MapMsg, a, wire);
    try std.testing.expectEqualDeep(msg, dec_borrowed);

    // Roundtrip real Aethon map messages
    var entity: pb.main.SceneEntityInfo = .init;
    try entity.member_variables.append(a, .{ .key = "OpenType", .value = 0 });
    const entity_wire = try pb.encodeAlloc(.main, a, entity);
    var entity_r: std.Io.Reader = .fixed(entity_wire);
    try std.testing.expectEqualDeep(entity, try pb.decode(.main, pb.main.SceneEntityInfo, a, &entity_r));
    try std.testing.expectEqualDeep(entity, try pb.decodeBorrowed(.main, pb.main.SceneEntityInfo, a, entity_wire));

    var input_settings: pb.main.InputSettings = .init;
    try input_settings.input_key_map.append(a, .{ .key = 7, .value = -1 });
    var sys_settings: pb.main.SystemSettings = .init;
    try sys_settings.input_settings_map.append(a, .{ .key = 1, .value = input_settings });
    const sys_wire = try pb.encodeAlloc(.main, a, sys_settings);
    var sys_r: std.Io.Reader = .fixed(sys_wire);
    try std.testing.expectEqualDeep(sys_settings, try pb.decode(.main, pb.main.SystemSettings, a, &sys_r));
    try std.testing.expectEqualDeep(sys_settings, try pb.decodeBorrowed(.main, pb.main.SystemSettings, a, sys_wire));

    var video: pb.main.VideoGetInfoScRsp = .init;
    try video.video_key_map.append(a, .{ .key = 11, .value = 999 });
    try video.video_key_v2_map.append(a, .{ .key = 2813, .value = "v2" });
    const video_wire = try pb.encodeAlloc(.main, a, video);
    var video_r: std.Io.Reader = .fixed(video_wire);
    try std.testing.expectEqualDeep(video, try pb.decode(.main, pb.main.VideoGetInfoScRsp, a, &video_r));
    try std.testing.expectEqualDeep(video, try pb.decodeBorrowed(.main, pb.main.VideoGetInfoScRsp, a, video_wire));

    var hadal_summary: pb.main.HadalDungeonSummary = .init;
    try hadal_summary.battle_data_record_map.append(a, .{
        .key = 89001011,
        .value = .{ .buddy_member_data = .{ .buddy_id = 54024, .damage = 1234 } },
    });
    const hadal_wire = try pb.encodeAlloc(.main, a, hadal_summary);
    var hadal_r: std.Io.Reader = .fixed(hadal_wire);
    try std.testing.expectEqualDeep(hadal_summary, try pb.decode(.main, pb.main.HadalDungeonSummary, a, &hadal_r));
    try std.testing.expectEqualDeep(hadal_summary, try pb.decodeBorrowed(.main, pb.main.HadalDungeonSummary, a, hadal_wire));
}

test "zig_zag encoding handles sint32 sint64 boundaries xor and packed repeated" {
    const Sint32 = struct {
        pub const init: @This() = .{};
        pub const value_field_desc: pb.FieldDesc = .{ .number = 1, .xor = 0, .encoding = .zig_zag };
        value: i32 = 0,
    };
    const Sint64 = struct {
        pub const init: @This() = .{};
        pub const value_field_desc: pb.FieldDesc = .{ .number = 1, .xor = 0, .encoding = .zig_zag };
        value: i64 = 0,
    };
    const Sint32Xor = struct {
        pub const init: @This() = .{};
        pub const value_field_desc: pb.FieldDesc = .{ .number = 1, .xor = 0x55, .encoding = .zig_zag };
        value: i32 = 0,
    };
    const Sint32XorMax = struct {
        pub const init: @This() = .{};
        pub const value_field_desc: pb.FieldDesc = .{ .number = 1, .xor = 0xffffffff, .encoding = .zig_zag };
        value: i32 = 0,
    };
    const Sint64Xor = struct {
        pub const init: @This() = .{};
        pub const value_field_desc: pb.FieldDesc = .{ .number = 1, .xor = 0x55, .encoding = .zig_zag };
        value: i64 = 0,
    };
    const Sint64XorMax = struct {
        pub const init: @This() = .{};
        pub const value_field_desc: pb.FieldDesc = .{ .number = 1, .xor = 0xffffffff, .encoding = .zig_zag };
        value: i64 = 0,
    };

    const cases32 = [_]struct { value: i32, bytes: []const u8 }{
        .{ .value = 0, .bytes = &.{ 0x08, 0x00 } },
        .{ .value = -1, .bytes = &.{ 0x08, 0x01 } },
        .{ .value = 1, .bytes = &.{ 0x08, 0x02 } },
        .{ .value = -2, .bytes = &.{ 0x08, 0x03 } },
        .{ .value = std.math.maxInt(i32), .bytes = &.{ 0x08, 0xfe, 0xff, 0xff, 0xff, 0x0f } },
        .{ .value = std.math.minInt(i32), .bytes = &.{ 0x08, 0xff, 0xff, 0xff, 0xff, 0x0f } },
    };
    for (cases32) |case| {
        try expectEncoding(.main, Sint32{ .value = case.value }, case.bytes);
        var reader: std.Io.Reader = .fixed(case.bytes);
        try std.testing.expectEqual(case.value, (try pb.decode(.main, Sint32, std.testing.allocator, &reader)).value);
        try std.testing.expectEqual(case.value, (try pb.decodeBorrowed(.main, Sint32, std.testing.allocator, case.bytes)).value);
    }

    const cases64 = [_]struct { value: i64, bytes: []const u8 }{
        .{ .value = 0, .bytes = &.{ 0x08, 0x00 } },
        .{ .value = -1, .bytes = &.{ 0x08, 0x01 } },
        .{ .value = 1, .bytes = &.{ 0x08, 0x02 } },
        .{ .value = -2, .bytes = &.{ 0x08, 0x03 } },
        .{ .value = std.math.maxInt(i64), .bytes = &.{ 0x08, 0xfe, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x01 } },
        .{ .value = std.math.minInt(i64), .bytes = &.{ 0x08, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0x01 } },
    };
    for (cases64) |case| {
        try expectEncoding(.main, Sint64{ .value = case.value }, case.bytes);
        var reader: std.Io.Reader = .fixed(case.bytes);
        try std.testing.expectEqual(case.value, (try pb.decode(.main, Sint64, std.testing.allocator, &reader)).value);
        try std.testing.expectEqual(case.value, (try pb.decodeBorrowed(.main, Sint64, std.testing.allocator, case.bytes)).value);
    }

    // Overflow varint (0x1_0000_0000) must be rejected for zig_zag i32
    const overflow32 = [_]u8{ 0x08, 0x80, 0x80, 0x80, 0x80, 0x10 };
    var ov_reader: std.Io.Reader = .fixed(&overflow32);
    try std.testing.expectError(error.Malformed, pb.decode(.main, Sint32, std.testing.allocator, &ov_reader));
    try std.testing.expectError(error.Malformed, pb.decodeBorrowed(.main, Sint32, std.testing.allocator, &overflow32));

    // Roundtrip with non-zero xor masks
    const vals32 = [_]i32{ 0, -1, 1, std.math.minInt(i32), std.math.maxInt(i32) };
    inline for (.{ Sint32Xor, Sint32XorMax }) |Msg| {
        for (vals32) |v| {
            const wire = try pb.encodeAlloc(.main, std.testing.allocator, Msg{ .value = v });
            defer std.testing.allocator.free(wire);
            try std.testing.expectEqual(wire.len, pb.encodingLength(.main, Msg{ .value = v }));
            var r: std.Io.Reader = .fixed(wire);
            try std.testing.expectEqual(v, (try pb.decode(.main, Msg, std.testing.allocator, &r)).value);
            try std.testing.expectEqual(v, (try pb.decodeBorrowed(.main, Msg, std.testing.allocator, wire)).value);
        }
    }
    const vals64 = [_]i64{ 0, -1, 1, std.math.minInt(i64), std.math.maxInt(i64) };
    inline for (.{ Sint64Xor, Sint64XorMax }) |Msg| {
        for (vals64) |v| {
            const wire = try pb.encodeAlloc(.main, std.testing.allocator, Msg{ .value = v });
            defer std.testing.allocator.free(wire);
            try std.testing.expectEqual(wire.len, pb.encodingLength(.main, Msg{ .value = v }));
            var r: std.Io.Reader = .fixed(wire);
            try std.testing.expectEqual(v, (try pb.decode(.main, Msg, std.testing.allocator, &r)).value);
            try std.testing.expectEqual(v, (try pb.decodeBorrowed(.main, Msg, std.testing.allocator, wire)).value);
        }
    }

    // Packed repeated sint32
    const PackedSint32 = struct {
        pub const init: @This() = .{};
        pub const values_field_desc: pb.FieldDesc = .{ .number = 1, .xor = 0, .encoding = .zig_zag };
        values: std.ArrayList(i32) = .empty,
    };
    const packed_wire = [_]u8{ 0x0a, 0x04, 0x00, 0x01, 0x02, 0x03 };
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    var pr: std.Io.Reader = .fixed(&packed_wire);
    const dec_stream = try pb.decode(.main, PackedSint32, arena.allocator(), &pr);
    try std.testing.expectEqualSlices(i32, &.{ 0, -1, 1, -2 }, dec_stream.values.items);
    const dec_borrowed = try pb.decodeBorrowed(.main, PackedSint32, arena.allocator(), &packed_wire);
    try std.testing.expectEqualSlices(i32, &.{ 0, -1, 1, -2 }, dec_borrowed.values.items);

    // Schema verification accepts valid zig_zag i32/i64 descriptors
    const ZigZagSchema = struct {
        pub const Sample = struct {
            pub const pb_desc_name = "Sample";
            delta: i32 = 0,
            big_delta: i64 = 0,
            pub const init: @This() = .{};
        };
    };
    const ZigZagDesc = struct {
        pub const schema_magic = "AETHON01";
        pub const client_version = "CNBetaWinZigZag";
        pub const pe_timestamp: u32 = 1;
        pub const Sample = struct {
            pub const delta_field_desc: pb.FieldDesc = .{ .number = 1, .xor = 0, .encoding = .zig_zag };
            pub const big_delta_field_desc: pb.FieldDesc = .{ .number = 2, .xor = 0, .encoding = .zig_zag };
        };
    };
    comptime verify.verifyAethonSchema(ZigZagSchema, ZigZagDesc);
}

test "KeyValue handles negative signed keys, bool keys, missing or duplicate fields, unknown fields, and malformed payloads" {
    const Msg = struct {
        pub const init: @This() = .{};
        pub const i32_map_field_desc: pb.FieldDesc = .{ .number = 1 };
        pub const i64_map_field_desc: pb.FieldDesc = .{ .number = 2 };
        pub const bool_map_field_desc: pb.FieldDesc = .{ .number = 3 };
        i32_map: std.ArrayList(pb.KeyValue(i32, u32)) = .empty,
        i64_map: std.ArrayList(pb.KeyValue(i64, i32)) = .empty,
        bool_map: std.ArrayList(pb.KeyValue(bool, []const u8)) = .empty,
    };

    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    var msg: Msg = .init;
    try msg.i32_map.append(a, .{ .key = -1, .value = 10 });
    try msg.i32_map.append(a, .{ .key = std.math.minInt(i32), .value = 20 });
    try msg.i64_map.append(a, .{ .key = -42, .value = -7 });
    try msg.i64_map.append(a, .{ .key = std.math.minInt(i64), .value = std.math.maxInt(i32) });
    try msg.bool_map.append(a, .{ .key = false, .value = "off" });
    try msg.bool_map.append(a, .{ .key = true, .value = "on" });

    const wire = try pb.encodeAlloc(.main, a, msg);
    try std.testing.expectEqual(wire.len, pb.encodingLength(.main, msg));
    var r: std.Io.Reader = .fixed(wire);
    try std.testing.expectEqualDeep(msg, try pb.decode(.main, Msg, a, &r));
    try std.testing.expectEqualDeep(msg, try pb.decodeBorrowed(.main, Msg, a, wire));

    // Missing #1 / #2 default to zero; duplicate #1 / #2 keep last value; unknown #3 is skipped.
    const SimpleMap = struct {
        pub const init: @This() = .{};
        pub const entries_field_desc: pb.FieldDesc = .{ .number = 1 };
        entries: std.ArrayList(pb.KeyValue(u32, u32)) = .empty,
    };
    const edge_wire = [_]u8{
        0x0a, 0x00, // empty entry -> key=0, value=0
        0x0a, 0x02, 0x08, 0x05, // key=5, missing value -> value=0
        0x0a, 0x02, 0x10, 0x09, // missing key -> key=0, value=9
        0x0a, 0x0a, 0x08, 0x01, 0x10, 0x02, 0x18, 0x7f, 0x08, 0x03, 0x10, 0x04, // dup #1/#2 + unknown #3 -> (3, 4)
    };
    var er: std.Io.Reader = .fixed(&edge_wire);
    const dec_stream = try pb.decode(.main, SimpleMap, a, &er);
    const dec_borrowed = try pb.decodeBorrowed(.main, SimpleMap, a, &edge_wire);
    for ([_]SimpleMap{ dec_stream, dec_borrowed }) |dec| {
        try std.testing.expectEqual(@as(usize, 4), dec.entries.items.len);
        try std.testing.expectEqual(pb.KeyValue(u32, u32){ .key = 0, .value = 0 }, dec.entries.items[0]);
        try std.testing.expectEqual(pb.KeyValue(u32, u32){ .key = 5, .value = 0 }, dec.entries.items[1]);
        try std.testing.expectEqual(pb.KeyValue(u32, u32){ .key = 0, .value = 9 }, dec.entries.items[2]);
        try std.testing.expectEqual(pb.KeyValue(u32, u32){ .key = 3, .value = 4 }, dec.entries.items[3]);
    }

    // Truncated entry and wrong wire type on #1 / #2 are rejected by both decoders.
    const truncated = [_]u8{ 0x0a, 0x03, 0x08, 0x01 };
    var tr: std.Io.Reader = .fixed(&truncated);
    try std.testing.expectError(error.EndOfStream, pb.decode(.main, SimpleMap, a, &tr));
    try std.testing.expectError(error.EndOfStream, pb.decodeBorrowed(.main, SimpleMap, a, &truncated));

    const wrong_wt = [_]u8{ 0x0a, 0x02, 0x0a, 0x00 }; // key #1 with length-delimited wire type instead of varint
    var wr: std.Io.Reader = .fixed(&wrong_wt);
    try std.testing.expectError(error.Malformed, pb.decode(.main, SimpleMap, a, &wr));
    try std.testing.expectError(error.Malformed, pb.decodeBorrowed(.main, SimpleMap, a, &wrong_wt));
}

test "zig_zag covers optional scalars, BoundedList overflow, oneof with xor, packed i64 with xor, and schema xor types" {
    const OptMsg = struct {
        pub const init: @This() = .{};
        pub const opt32_field_desc: pb.FieldDesc = .{ .number = 1, .xor = 0x55, .encoding = .zig_zag };
        pub const opt64_field_desc: pb.FieldDesc = .{ .number = 2, .xor = 0xaa, .encoding = .zig_zag };
        opt32: ?i32 = null,
        opt64: ?i64 = null,
    };
    const BoundedMsg = struct {
        pub const init: @This() = .{};
        pub const vals_field_desc: pb.FieldDesc = .{ .number = 1, .xor = 0, .encoding = .zig_zag };
        vals: pb.BoundedList(i32, 3) = .empty,
    };
    const OneofMsg = struct {
        pub const init: @This() = .{};
        pub const delta_field_desc: pb.FieldDesc = .{ .number = 1, .xor = 0x1234, .encoding = .zig_zag };
        pub const label_field_desc: pb.FieldDesc = .{ .number = 2 };
        choice: ?union(enum) { delta: i32, label: []const u8 } = null,
    };
    const PackedI64Xor = struct {
        pub const init: @This() = .{};
        pub const vals_field_desc: pb.FieldDesc = .{ .number = 1, .xor = 0x55aa, .encoding = .zig_zag };
        vals: std.ArrayList(i64) = .empty,
    };

    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();

    // Optional zig_zag i32 / i64 with non-zero xor.
    const opt_val: OptMsg = .{ .opt32 = -12345, .opt64 = std.math.minInt(i64) + 7 };
    const opt_wire = try pb.encodeAlloc(.main, a, opt_val);
    var opt_r: std.Io.Reader = .fixed(opt_wire);
    try std.testing.expectEqualDeep(opt_val, try pb.decode(.main, OptMsg, a, &opt_r));
    try std.testing.expectEqualDeep(opt_val, try pb.decodeBorrowed(.main, OptMsg, a, opt_wire));

    // BoundedList(i32, 3) zig_zag roundtrip and packed overflow rejection.
    var bmsg: BoundedMsg = .init;
    try bmsg.vals.append(-1);
    try bmsg.vals.append(0);
    try bmsg.vals.append(2);
    const bwire = try pb.encodeAlloc(.main, a, bmsg);
    var br: std.Io.Reader = .fixed(bwire);
    try std.testing.expectEqualDeep(bmsg, try pb.decode(.main, BoundedMsg, a, &br));
    try std.testing.expectEqualDeep(bmsg, try pb.decodeBorrowed(.main, BoundedMsg, a, bwire));

    const packed_overflow = [_]u8{ 0x0a, 0x04, 0x00, 0x01, 0x02, 0x03 }; // 4 elements > capacity 3
    var ovr: std.Io.Reader = .fixed(&packed_overflow);
    try std.testing.expectError(error.Malformed, pb.decode(.main, BoundedMsg, a, &ovr));
    try std.testing.expectError(error.Malformed, pb.decodeBorrowed(.main, BoundedMsg, a, &packed_overflow));

    // Oneof i32 variant with non-zero xor + zig_zag.
    const oneof_val: OneofMsg = .{ .choice = .{ .delta = -98765 } };
    const oneof_wire = try pb.encodeAlloc(.main, a, oneof_val);
    var oneof_r: std.Io.Reader = .fixed(oneof_wire);
    try std.testing.expectEqualDeep(oneof_val, try pb.decode(.main, OneofMsg, a, &oneof_r));
    try std.testing.expectEqualDeep(oneof_val, try pb.decodeBorrowed(.main, OneofMsg, a, oneof_wire));

    // Packed i64 with non-zero xor + zig_zag.
    var p64: PackedI64Xor = .init;
    try p64.vals.appendSlice(a, &.{ 0, -1, 1, std.math.minInt(i64), std.math.maxInt(i64) });
    const p64_wire = try pb.encodeAlloc(.main, a, p64);
    var p64_r: std.Io.Reader = .fixed(p64_wire);
    try std.testing.expectEqualSlices(i64, p64.vals.items, (try pb.decode(.main, PackedI64Xor, a, &p64_r)).vals.items);
    try std.testing.expectEqualSlices(i64, p64.vals.items, (try pb.decodeBorrowed(.main, PackedI64Xor, a, p64_wire)).vals.items);

    // Schema verification accepts integer xor masks across optional/list/oneof fields.
    const XorSchema = struct {
        pub const Sample = struct {
            pub const pb_desc_name = "Sample";
            a_u32: u32 = 0,
            b_i32: ?i32 = null,
            c_u64: std.ArrayList(u64) = .empty,
            d_i64: pb.BoundedList(i64, 4) = .empty,
            e_oneof: ?union(enum) { v: i32, s: []const u8 } = null,
            pub const init: @This() = .{};
        };
    };
    const XorDesc = struct {
        pub const schema_magic = "AETHON01";
        pub const client_version = "CNBetaWinXor";
        pub const pe_timestamp: u32 = 1;
        pub const Sample = struct {
            pub const a_u32_field_desc: pb.FieldDesc = .{ .number = 1, .xor = 1 };
            pub const b_i32_field_desc: pb.FieldDesc = .{ .number = 2, .xor = 2, .encoding = .zig_zag };
            pub const c_u64_field_desc: pb.FieldDesc = .{ .number = 3, .xor = 3 };
            pub const d_i64_field_desc: pb.FieldDesc = .{ .number = 4, .xor = 4, .encoding = .zig_zag };
            pub const v_field_desc: pb.FieldDesc = .{ .number = 5, .xor = 5 };
            pub const s_field_desc: pb.FieldDesc = .{ .number = 6, .xor = 0 };
        };
    };
    comptime verify.verifyAethonSchema(XorSchema, XorDesc);
}
