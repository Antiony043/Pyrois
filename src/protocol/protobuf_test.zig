const std = @import("std");
const pb = @import("protobuf.zig");
const verify = @import("verify.zig");
const end_battle_sample = @import("fixtures/end_battle_1623.zig").bytes;
const active_end_battle_sample = @import("root.zig").test_end_battle_sample;
const is_351 = std.mem.eql(u8, pb.main_desc.client_version, "CNBetaWin3.5.1");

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

// Reference wire bytes for CNBetaWin3.5.1 (documented in
// src/protocol/fixtures/protobuf/README.md). Aethon omits unconsumed wire
// fields so we verify decoding the reference bytes on 3.5.1 and full round-trip fidelity on all versions.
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
    if (is_351) {
        const token_bytes = &[_]u8{ 0x7a, 0x0c, 0x66, 0x69, 0x78, 0x74, 0x75, 0x72, 0x65, 0x2d, 0x73, 0x69, 0x67, 0x6e, 0x18, 0x8a, 0x18, 0x38, 0x8f, 0x54, 0x70, 0xe2, 0x34, 0x30, 0x94, 0x17, 0x5a, 0x0c, 0x66, 0x69, 0x78, 0x74, 0x75, 0x72, 0x65, 0x2d, 0x72, 0x61, 0x6e, 0x64 };
        var ref_reader: std.Io.Reader = .fixed(token_bytes);
        const decoded = try pb.decode(.main, pb.main.PlayerGetTokenScRsp, arena.allocator(), &ref_reader);
        try std.testing.expectEqualDeep(response, decoded);
        try std.testing.expectEqual(@as(?u16, 8116), pb.cmdId(pb.main.PlayerGetTokenScRsp));
        try std.testing.expectEqual(@as(?u16, 5794), pb.cmdId(pb.main.PlayerGetTokenCsReq));
    } else {
        try std.testing.expectEqual(@as(?u16, 8734), pb.cmdId(pb.main.PlayerGetTokenScRsp));
        try std.testing.expectEqual(@as(?u16, 6698), pb.cmdId(pb.main.PlayerGetTokenCsReq));
    }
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
    if (is_351) {
        try std.testing.expectEqualSlices(u8, &end_battle_sample, &active_end_battle_sample);
    }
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
    var buffer: [256]u8 = undefined;
    var reader: std.Io.Reader = .fixed("");

    var avatar: pb.main.GetAvatarDataScRsp = .init;
    try avatar.avatar_list.append(allocator, .{ .id = 1011, .level = 60, .rank = 6, .cur_weapon_uid = 20001, .unlocked_talent_num = 6 });
    if (is_351) {
        const avatar_bytes = try std.fmt.hexToBytes(&buffer, "5a2d3095ea0120a83f58a27d080018f35b38f84368fc4128a00b789875a015a41f902bc601a87e00c01c9802980a0010fe3c");
        reader = .fixed(avatar_bytes);
        const decoded_avatar = try pb.decode(.main, pb.main.GetAvatarDataScRsp, allocator, &reader);
        try std.testing.expectEqualDeep(avatar.avatar_list.items, decoded_avatar.avatar_list.items);
    }
    const rt_avatar = try pb.encodeAlloc(.main, allocator, avatar);
    reader = .fixed(rt_avatar);
    try std.testing.expectEqualDeep(avatar.avatar_list.items, (try pb.decode(.main, pb.main.GetAvatarDataScRsp, allocator, &reader)).avatar_list.items);

    var weapon: pb.main.GetWeaponDataScRsp = .init;
    try weapon.weapon_list.append(allocator, .{ .id = 12001, .uid = 20001, .level = 60, .star = 5, .refine_level = 5 });
    if (is_351) {
        const weapon_bytes = try std.fmt.hexToBytes(&buffer, "20ab28521538b70960873740e063580020f1e70128a35e109a33");
        reader = .fixed(weapon_bytes);
        const decoded_weapon = try pb.decode(.main, pb.main.GetWeaponDataScRsp, allocator, &reader);
        try std.testing.expectEqualDeep(weapon.weapon_list.items, decoded_weapon.weapon_list.items);
    }
    const rt_weapon = try pb.encodeAlloc(.main, allocator, weapon);
    reader = .fixed(rt_weapon);
    try std.testing.expectEqualDeep(weapon.weapon_list.items, (try pb.decode(.main, pb.main.GetWeaponDataScRsp, allocator, &reader)).weapon_list.items);

    var pos: pb.main.SavePosInMainCityCsReq = .{ .section_id = 1, .real_save = true, .position = .init };
    try pos.position.?.position.appendSlice(allocator, &.{ 1.5, -2.0, 3.0 });
    try pos.position.?.rotation.appendSlice(allocator, &.{ 0.0, 90.0, 0.0 });
    if (is_351) {
        const position_bytes = try std.fmt.hexToBytes(&buffer, "68a92710012a3609000000000000f83f0900000000000000c0090000000000000840110000000000000000110000000000805640110000000000000000");
        reader = .fixed(position_bytes);
        const decoded_pos = try pb.decode(.main, pb.main.SavePosInMainCityCsReq, allocator, &reader);
        try std.testing.expect(decoded_pos.real_save);
        try std.testing.expectEqual(1, decoded_pos.section_id);
        try std.testing.expectEqualSlices(f64, &.{ 1.5, -2, 3 }, decoded_pos.position.?.position.items);
        try std.testing.expectEqualSlices(f64, &.{ 0, 90, 0 }, decoded_pos.position.?.rotation.items);
    }
    const rt_pos = try pb.encodeAlloc(.main, allocator, pos);
    reader = .fixed(rt_pos);
    const decoded_pos2 = try pb.decode(.main, pb.main.SavePosInMainCityCsReq, allocator, &reader);
    try std.testing.expect(decoded_pos2.real_save);
    try std.testing.expectEqual(@as(u32, 1), decoded_pos2.section_id);
    try std.testing.expectEqualSlices(f64, &.{ 1.5, -2, 3 }, decoded_pos2.position.?.position.items);
    try std.testing.expectEqualSlices(f64, &.{ 0, 90, 0 }, decoded_pos2.position.?.rotation.items);

    if (is_351) {
        try expectEncoding(.main, pb.main.ModMainCityTimeCsReq{ .time_period = 3 }, &.{ 0x10, 0xf5, 0x69 });
        reader = .fixed(&.{ 0x10, 0xf5, 0x69 });
        try std.testing.expectEqual(3, (try pb.decode(.main, pb.main.ModMainCityTimeCsReq, allocator, &reader)).time_period);
    }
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
