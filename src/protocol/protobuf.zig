// SPDX-License-Identifier: AGPL-3.0-only
// Adapted from Remielle rmpb/src/root.zig, commit
// 749186529dacfdc543cec6af3485802cf9229852.
// Upstream license: ../../THIRD_PARTY.md.
// Copyright (c) 2026 ReversedRooms. Modified 2026-11 by Antiony043 (Pyrois).
// Pyrois changes: Zig 0.17 reflection, Aethon dual-file descriptors, owned encoding
// allocation, signed varints, exact nested/packed boundaries, tag and wire validation,
// oneof decoding, zero-copy decodeBorrowed, BoundedList.
const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;

pub const main = @import("aethon.zig");
pub const main_desc = @import("desc.zig").active;
pub const stable = @import("aethon_stable.zig");

pub const Descriptors = enum {
    main,
    stable,

    pub fn describe(comptime set: Descriptors, comptime M: type) ?type {
        // Pyrois save schemas and self-described test structs carry their own field descriptors.
        if (!@hasDecl(M, "pb_desc_name")) return M;
        const ns = switch (set) {
            .main => main_desc,
            .stable => stable,
        };
        return if (@hasDecl(ns, M.pb_desc_name)) @field(ns, M.pb_desc_name) else null;
    }
};

pub const Encoding = enum {
    standard,
    zig_zag,
};

pub const FieldDesc = struct {
    number: u29,
    xor: u32 = 0,
    encoding: Encoding = .standard,
};

fn fieldDescriptor(comptime Message: type, comptime name: []const u8) ?FieldDesc {
    if (!@hasDecl(Message, name ++ "_field_desc")) return null;
    const descriptor = @field(Message, name ++ "_field_desc");
    if (descriptor.number == 0) @compileError("protobuf field number must not be zero");
    const DescType = @TypeOf(descriptor);
    const xor: u32 = if (@hasField(DescType, "xor")) descriptor.xor else 0;
    const encoding: Encoding = if (@hasField(DescType, "encoding")) descriptor.encoding else .standard;
    return .{ .number = descriptor.number, .xor = xor, .encoding = encoding };
}

fn validateFieldEncoding(comptime Value: type, comptime field: FieldDesc) void {
    const Inner = switch (ValueKind.of(Value)) {
        .regular, .optional, .repeated, .bounded_repeated => |T| T,
    };
    if (field.xor != 0 and Inner != u32 and Inner != i32 and Inner != u64 and Inner != i64) {
        @compileError("protobuf xor key is only valid for u32, i32, u64, and i64 fields, got " ++ @typeName(Inner));
    }
    if (field.encoding == .standard) return;
    if (Inner != i32 and Inner != i64) {
        @compileError("protobuf zig_zag encoding is only valid for i32 and i64 fields, got " ++ @typeName(Inner));
    }
}

fn zigZagEncode32(value: i32) u32 {
    return (@as(u32, @bitCast(value)) << 1) ^ @as(u32, @bitCast(value >> 31));
}

fn zigZagDecode32(value: u32) i32 {
    return @bitCast((value >> 1) ^ (0 -% (value & 1)));
}

fn zigZagEncode64(value: i64) u64 {
    return (@as(u64, @bitCast(value)) << 1) ^ @as(u64, @bitCast(value >> 63));
}

fn zigZagDecode64(value: u64) i64 {
    return @bitCast((value >> 1) ^ (0 -% (value & 1)));
}

fn defaultFieldValue(comptime T: type) T {
    return switch (T) {
        bool => false,
        u32, i32, u64, i64, f32, f64 => 0,
        []const u8 => "",
        else => switch (@typeInfo(T)) {
            .optional => null,
            .@"enum" => @fromBackingInt(0),
            .@"struct" => if (@hasDecl(T, "init")) T.init else .{},
            else => @compileError("unsupported protobuf map field type: " ++ @typeName(T)),
        },
    };
}

/// Self-describing Protobuf map entry (`#1 key`, `#2 value`, `xor = 0`).
/// Omits `pb_desc_name` so `Descriptors.describe` resolves directly to this type.
pub fn KeyValue(comptime K: type, comptime V: type) type {
    comptime {
        switch (K) {
            u32, i32, u64, i64, bool, []const u8 => {},
            else => @compileError("unsupported protobuf map key type: " ++ @typeName(K)),
        }
    }
    return struct {
        pub const is_key_value = true;
        pub const Key = K;
        pub const Value = V;
        pub const key_field_desc: FieldDesc = .{ .number = 1 };
        pub const value_field_desc: FieldDesc = .{ .number = 2 };

        key: K = defaultFieldValue(K),
        value: V = defaultFieldValue(V),

        pub const init: @This() = .{};
    };
}

pub fn cmdId(comptime M: type) ?u16 {
    const descriptor = Descriptors.main.describe(M) orelse return null;
    return if (@hasDecl(descriptor, "cmd_id")) descriptor.cmd_id else null;
}

const WireType = enum(u3) {
    var_int = 0,
    int64 = 1,
    length_prefixed = 2,
    int32 = 5,
    _,

    fn of(comptime T: type) WireType {
        return switch (T) {
            u32, i32, u64, i64, bool => .var_int,
            f32 => .int32,
            f64 => .int64,
            []const u8 => .length_prefixed,
            else => switch (@typeInfo(T)) {
                .@"enum" => .var_int,
                .@"struct" => .length_prefixed,
                .optional => |optional| of(optional.child),
                else => @compileError("unsupported protobuf type: " ++ @typeName(T)),
            },
        };
    }
};

fn varintLen(value: u64) u64 {
    if (value == 0) return 1;
    return (63 - @as(u64, @clz(value))) / 7 + 1;
}

pub fn encodingLength(comptime desc_set: Descriptors, message: anytype) u64 {
    const Message = @TypeOf(message);
    const descriptor = comptime desc_set.describe(Message) orelse @compileError("missing protobuf descriptor: " ++ @typeName(Message));
    const fields = @typeInfo(Message).@"struct".field_names;
    @setEvalBranchQuota(1000 + fields.len * fields.len * 8);

    var total: u64 = 0;
    inline for (fields) |name| {
        if (comptime oneofType(@FieldType(Message, name)) != null) {
            if (@field(message, name)) |oneof| switch (oneof) {
                inline else => |value, tag| if (comptime fieldDescriptor(descriptor, @tagName(tag))) |field| {
                    comptime validateFieldEncoding(@TypeOf(value), field);
                    total += fieldEncodingLength(desc_set, field, value);
                },
            };
        } else if (comptime fieldDescriptor(descriptor, name)) |field| {
            comptime validateFieldEncoding(@FieldType(Message, name), field);
            total += fieldEncodingLength(desc_set, field, @field(message, name));
        }
    }
    return total;
}

fn tagLen(number: u29, wire: WireType) u64 {
    return varintLen((@as(u32, number) << 3) | @backingInt(wire));
}

fn scalarEncodingLength(comptime Value: type, descriptor: FieldDesc, value: Value) u64 {
    const tag_len = tagLen(descriptor.number, comptime WireType.of(Value));
    const payload_len: u64 = switch (Value) {
        bool => 1,
        u32 => varintLen(@as(u64, value ^ descriptor.xor)),
        u64 => varintLen(value ^ descriptor.xor),
        i32 => blk: {
            const xored: i32 = @bitCast(@as(u32, @bitCast(value)) ^ descriptor.xor);
            break :blk switch (descriptor.encoding) {
                .standard => varintLen(@as(u64, @bitCast(@as(i64, xored)))),
                .zig_zag => varintLen(@as(u64, zigZagEncode32(xored))),
            };
        },
        i64 => blk: {
            const xored_u64 = @as(u64, @bitCast(value)) ^ descriptor.xor;
            break :blk switch (descriptor.encoding) {
                .standard => varintLen(xored_u64),
                .zig_zag => varintLen(zigZagEncode64(@bitCast(xored_u64))),
            };
        },
        f32 => 4,
        f64 => 8,
        []const u8 => varintLen(value.len) + value.len,
        else => @compileError("unsupported scalar protobuf type: " ++ @typeName(Value)),
    };
    return tag_len + payload_len;
}

fn enumEncodingLength(descriptor: FieldDesc, raw: i64) u64 {
    return tagLen(descriptor.number, .var_int) + varintLen(@as(u64, @bitCast(raw)));
}

fn fieldEncodingLength(comptime desc_set: Descriptors, descriptor: FieldDesc, value: anytype) u64 {
    const Value = @TypeOf(value);
    switch (comptime ValueKind.of(Value)) {
        .optional => return if (value) |child| fieldEncodingLength(desc_set, descriptor, child) else 0,
        .repeated => {
            var total: u64 = 0;
            for (value.items) |item| total += fieldEncodingLength(desc_set, descriptor, item);
            return total;
        },
        .bounded_repeated => {
            var total: u64 = 0;
            for (value.constSlice()) |item| total += fieldEncodingLength(desc_set, descriptor, item);
            return total;
        },
        .regular => return switch (Value) {
            bool, u32, u64, i32, i64, f32, f64, []const u8 => scalarEncodingLength(Value, descriptor, value),
            else => switch (@typeInfo(Value)) {
                .@"enum" => enumEncodingLength(descriptor, @as(i64, @backingInt(value))),
                .@"struct" => blk: {
                    const inner = encodingLength(desc_set, value);
                    break :blk tagLen(descriptor.number, .length_prefixed) + varintLen(inner) + inner;
                },
                else => @compileError("unsupported protobuf type: " ++ @typeName(Value)),
            },
        },
    }
}

/// The returned slice is the complete allocation and can be freed by allocator.
pub fn encodeAlloc(comptime desc_set: Descriptors, allocator: Allocator, message: anytype) Allocator.Error![]const u8 {
    const len = std.math.cast(usize, encodingLength(desc_set, message)) orelse return error.OutOfMemory;
    const buffer = try allocator.alloc(u8, len);
    {
        errdefer comptime unreachable;
        var writer: Io.Writer = .fixed(buffer);
        encode(desc_set, &writer, message) catch unreachable;
        std.debug.assert(writer.end == len);
    }
    return buffer;
}

pub fn encode(comptime desc_set: Descriptors, writer: *Io.Writer, message: anytype) Io.Writer.Error!void {
    const Message = @TypeOf(message);
    const descriptor = comptime desc_set.describe(Message) orelse @compileError("missing protobuf descriptor: " ++ @typeName(Message));
    const fields = @typeInfo(Message).@"struct".field_names;
    @setEvalBranchQuota(1000 + fields.len * fields.len * 8);

    inline for (fields) |name| {
        if (comptime oneofType(@FieldType(Message, name)) != null) {
            if (@field(message, name)) |oneof| switch (oneof) {
                inline else => |value, tag| if (comptime fieldDescriptor(descriptor, @tagName(tag))) |field| {
                    comptime validateFieldEncoding(@TypeOf(value), field);
                    try encodeField(desc_set, field, writer, value);
                },
            };
        } else if (comptime fieldDescriptor(descriptor, name)) |field| {
            comptime validateFieldEncoding(@FieldType(Message, name), field);
            try encodeField(desc_set, field, writer, @field(message, name));
        }
    }
}

const VByte = packed struct(u8) { bits: u7, more: bool };

fn encodeScalar(comptime Value: type, descriptor: FieldDesc, writer: *Io.Writer, value: Value) Io.Writer.Error!void {
    try writeVarInt(writer, (@as(u32, descriptor.number) << 3) | @backingInt(comptime WireType.of(Value)));
    switch (Value) {
        bool => try writeVarInt(writer, @intFromBool(value)),
        u32 => try writeVarInt(writer, @as(u64, value ^ descriptor.xor)),
        u64 => try writeVarInt(writer, value ^ descriptor.xor),
        i32 => {
            const xored: i32 = @bitCast(@as(u32, @bitCast(value)) ^ descriptor.xor);
            switch (descriptor.encoding) {
                .standard => try writeVarInt(writer, @bitCast(@as(i64, xored))),
                .zig_zag => try writeVarInt(writer, @as(u64, zigZagEncode32(xored))),
            }
        },
        i64 => {
            const xored_u64 = @as(u64, @bitCast(value)) ^ descriptor.xor;
            switch (descriptor.encoding) {
                .standard => try writeVarInt(writer, xored_u64),
                .zig_zag => try writeVarInt(writer, zigZagEncode64(@bitCast(xored_u64))),
            }
        },
        f32 => try writer.writeInt(u32, @bitCast(value), .little),
        f64 => try writer.writeInt(u64, @bitCast(value), .little),
        []const u8 => {
            try writeVarInt(writer, value.len);
            try writer.writeAll(value);
        },
        else => @compileError("unsupported scalar protobuf type: " ++ @typeName(Value)),
    }
}

fn encodeEnumVal(descriptor: FieldDesc, writer: *Io.Writer, raw: i64) Io.Writer.Error!void {
    try writeVarInt(writer, (@as(u32, descriptor.number) << 3) | @backingInt(WireType.var_int));
    try writeVarInt(writer, @bitCast(raw));
}

fn encodeField(comptime desc_set: Descriptors, descriptor: FieldDesc, writer: *Io.Writer, value: anytype) Io.Writer.Error!void {
    const Value = @TypeOf(value);
    switch (comptime ValueKind.of(Value)) {
        .optional => if (value) |child| try encodeField(desc_set, descriptor, writer, child),
        .repeated => for (value.items) |item| try encodeField(desc_set, descriptor, writer, item),
        .bounded_repeated => for (value.constSlice()) |item| try encodeField(desc_set, descriptor, writer, item),
        .regular => switch (Value) {
            bool, u32, u64, i32, i64, f32, f64, []const u8 => try encodeScalar(Value, descriptor, writer, value),
            else => switch (@typeInfo(Value)) {
                .@"enum" => try encodeEnumVal(descriptor, writer, @as(i64, @backingInt(value))),
                .@"struct" => {
                    try writeVarInt(writer, (@as(u32, descriptor.number) << 3) | @backingInt(WireType.length_prefixed));
                    try writeVarInt(writer, encodingLength(desc_set, value));
                    try encode(desc_set, writer, value);
                },
                else => @compileError("unsupported protobuf type: " ++ @typeName(Value)),
            },
        },
    }
}

fn writeVarInt(writer: *Io.Writer, value: u64) Io.Writer.Error!void {
    var v = value;
    inline for (0..9) |_| {
        const more = v >= 0x80;
        try writer.writeByte(@bitCast(VByte{ .bits = @truncate(v), .more = more }));
        if (!more) return;
        v >>= 7;
    }
    try writer.writeByte(@intCast(v));
}

pub const DecodeError = error{Malformed} || Allocator.Error || Io.Reader.Error;
const max_bytes_field: usize = 16 * 1024 * 1024;
pub const max_nesting_depth: u8 = 32;

const StreamSource = struct {
    reader: *Io.Reader,

    fn peekByte(self: *StreamSource) DecodeError!u8 {
        return self.reader.peekByte() catch |err| switch (err) {
            error.EndOfStream => return error.EndOfStream,
            else => return err,
        };
    }

    fn takeByte(self: *StreamSource) DecodeError!u8 {
        return try self.reader.takeByte();
    }

    fn takeInt(self: *StreamSource, comptime T: type) DecodeError!T {
        return @bitCast(try self.reader.takeInt(if (T == f32) u32 else u64, .little));
    }

    fn discardAll(self: *StreamSource, len: usize) DecodeError!void {
        try self.reader.discardAll(len);
    }

    fn takeBytes(self: *StreamSource, len: u32, arena: Allocator) DecodeError![]const u8 {
        if (len == 0) return "";
        var buf: [256]u8 = undefined;
        var limited = self.reader.limited(.limited(len), &buf);
        const slice = limited.interface.allocRemaining(arena, .limited(max_bytes_field)) catch |err| switch (err) {
            error.StreamTooLong => return error.Malformed,
            error.ReadFailed => return error.ReadFailed,
            error.OutOfMemory => return error.OutOfMemory,
        };
        if (limited.remaining != .nothing) return error.EndOfStream;
        return slice;
    }

    fn decodeSub(self: *StreamSource, comptime Value: type, comptime desc_set: Descriptors, len: u32, arena: Allocator, depth: u8) DecodeError!Value {
        if (depth >= max_nesting_depth) return error.Malformed;
        var buf: [128]u8 = undefined;
        var limited = self.reader.limited(.limited(len), &buf);
        var sub: StreamSource = .{ .reader = &limited.interface };
        const value = try decodeImpl(desc_set, Value, arena, &sub, depth + 1);
        if (limited.remaining != .nothing) return error.EndOfStream;
        return value;
    }

    fn decodePacked(
        self: *StreamSource,
        comptime Value: type,
        field: FieldDesc,
        len: u32,
        arena: Allocator,
        destination: anytype,
    ) DecodeError!void {
        var buf: [128]u8 = undefined;
        var limited = self.reader.limited(.limited(len), &buf);
        var sub: StreamSource = .{ .reader = &limited.interface };
        while (true) {
            _ = sub.peekByte() catch |err| switch (err) {
                error.EndOfStream => break,
                else => return err,
            };
            try appendDecoded(destination, arena, try decodeScalar(Value, field, arena, &sub));
        }
        if (limited.remaining != .nothing) return error.EndOfStream;
    }
};

const SliceSource = struct {
    bytes: []const u8,
    pos: usize = 0,

    fn peekByte(self: *const SliceSource) DecodeError!u8 {
        if (self.pos >= self.bytes.len) return error.EndOfStream;
        return self.bytes[self.pos];
    }

    fn takeByte(self: *SliceSource) DecodeError!u8 {
        if (self.pos >= self.bytes.len) return error.EndOfStream;
        const b = self.bytes[self.pos];
        self.pos += 1;
        return b;
    }

    fn takeInt(self: *SliceSource, comptime T: type) DecodeError!T {
        const size = @sizeOf(T);
        if (self.bytes.len - self.pos < size) return error.EndOfStream;
        const raw = std.mem.readInt(if (T == f32) u32 else u64, self.bytes[self.pos..][0..size], .little);
        self.pos += size;
        return @bitCast(raw);
    }

    fn discardAll(self: *SliceSource, len: usize) DecodeError!void {
        if (len > self.bytes.len - self.pos) return error.EndOfStream;
        self.pos += len;
    }

    fn takeBytes(self: *SliceSource, len: u32, _: Allocator) DecodeError![]const u8 {
        if (len == 0) return "";
        if (len > self.bytes.len - self.pos) return error.EndOfStream;
        if (len > max_bytes_field) return error.Malformed;
        const slice = self.bytes[self.pos..][0..len];
        self.pos += len;
        return slice;
    }

    fn decodeSub(self: *SliceSource, comptime Value: type, comptime desc_set: Descriptors, len: u32, arena: Allocator, depth: u8) DecodeError!Value {
        if (depth >= max_nesting_depth) return error.Malformed;
        if (len > self.bytes.len - self.pos) return error.EndOfStream;
        var sub: SliceSource = .{ .bytes = self.bytes[self.pos..][0..len] };
        self.pos += len;
        return decodeImpl(desc_set, Value, arena, &sub, depth + 1);
    }

    fn decodePacked(
        self: *SliceSource,
        comptime Value: type,
        field: FieldDesc,
        len: u32,
        arena: Allocator,
        destination: anytype,
    ) DecodeError!void {
        if (len > self.bytes.len - self.pos) return error.EndOfStream;
        var sub: SliceSource = .{ .bytes = self.bytes[self.pos..][0..len] };
        self.pos += len;
        while (sub.pos < sub.bytes.len) {
            try appendDecoded(destination, arena, try decodeScalar(Value, field, arena, &sub));
        }
    }
};

const CompiledField = struct {
    struct_field_name: []const u8,
    variant_name: ?[]const u8,
    oneof_type: ?type,
    value_type: type,
    desc: FieldDesc,
};

fn compileFieldTable(comptime desc_set: Descriptors, comptime Message: type) []const CompiledField {
    const descriptor = comptime desc_set.describe(Message) orelse @compileError("missing protobuf descriptor: " ++ @typeName(Message));
    const info = @typeInfo(Message).@"struct";
    @setEvalBranchQuota(1000 + info.field_names.len * info.field_names.len * 8);

    var count: usize = 0;
    for (info.field_names, info.field_types) |name, T| {
        if (oneofType(T)) |Oneof| {
            for (@typeInfo(Oneof).@"union".field_names) |variant| {
                if (fieldDescriptor(descriptor, variant) != null) count += 1;
            }
        } else if (fieldDescriptor(descriptor, name) != null) {
            count += 1;
        }
    }

    var out: [count]CompiledField = undefined;
    var idx: usize = 0;
    for (info.field_names, info.field_types) |name, T| {
        if (oneofType(T)) |Oneof| {
            for (@typeInfo(Oneof).@"union".field_names, @typeInfo(Oneof).@"union".field_types) |variant, V| {
                if (fieldDescriptor(descriptor, variant)) |field| {
                    validateFieldEncoding(V, field);
                    out[idx] = .{
                        .struct_field_name = name,
                        .variant_name = variant,
                        .oneof_type = Oneof,
                        .value_type = V,
                        .desc = field,
                    };
                    idx += 1;
                }
            }
        } else if (fieldDescriptor(descriptor, name)) |field| {
            validateFieldEncoding(T, field);
            out[idx] = .{
                .struct_field_name = name,
                .variant_name = null,
                .oneof_type = null,
                .value_type = T,
                .desc = field,
            };
            idx += 1;
        }
    }
    const final = out;
    return &final;
}

fn compileFieldTagEnum(comptime entries: []const CompiledField) type {
    @setEvalBranchQuota(2000 + entries.len * entries.len * 4);
    var names: [entries.len][]const u8 = undefined;
    var values: [entries.len]u29 = undefined;
    for (entries, 0..) |entry, i| {
        for (entries[0..i]) |prev| {
            if (prev.desc.number == entry.desc.number) {
                @compileError("duplicate protobuf field number");
            }
        }
        names[i] = std.fmt.comptimePrint("f{d}", .{i});
        values[i] = entry.desc.number;
    }
    return @Enum(u29, .nonexhaustive, &names, &values);
}

/// The reader must contain exactly one message (a fixed or length-limited reader).
/// All decoded strings, bytes and repeated items belong to the caller's arena;
/// they never borrow the input. Discard the arena after an error or request end.
pub fn decode(comptime desc_set: Descriptors, comptime Message: type, arena: Allocator, reader: *Io.Reader) DecodeError!Message {
    var source: StreamSource = .{ .reader = reader };
    return decodeImpl(desc_set, Message, arena, &source, 0);
}

/// Zero-copy protobuf decoding from an in-memory message slice.
/// String (`[]const u8`) fields borrow directly from `bytes`, so `bytes` must
/// outlive the decoded message. Truncation/malformed rules match `decode`.
pub fn decodeBorrowed(comptime desc_set: Descriptors, comptime Message: type, arena: Allocator, bytes: []const u8) DecodeError!Message {
    var source: SliceSource = .{ .bytes = bytes };
    return decodeImpl(desc_set, Message, arena, &source, 0);
}

fn decodeImpl(comptime desc_set: Descriptors, comptime Message: type, arena: Allocator, source: anytype, depth: u8) DecodeError!Message {
    const info = @typeInfo(Message).@"struct";
    @setEvalBranchQuota(1000 + info.field_names.len * info.field_names.len * 8);
    var message: Message = undefined;
    inline for (info.field_names, info.field_types, info.field_attrs) |name, T, attrs| {
        // Some upstream generated oneofs omit '= null' despite their optional type.
        @field(message, name) = if (attrs.defaultValue(T)) |value| value else if (@typeInfo(T) == .optional) null else @field(Message.init, name);
    }

    const entries = comptime compileFieldTable(desc_set, Message);
    if (entries.len == 0) {
        while (true) {
            _ = source.peekByte() catch |err| switch (err) {
                error.EndOfStream => return message,
                else => return err,
            };
            const raw_tag = try readVarInt(source);
            if (raw_tag > std.math.maxInt(u32) or raw_tag >> 3 == 0) return error.Malformed;
            const wire: WireType = @fromBackingInt(@intCast(@as(u3, @truncate(raw_tag))));
            try skipField(wire, source);
        }
    }

    const FieldTag = comptime compileFieldTagEnum(entries);

    while (true) {
        // EOF is only valid before the first tag byte, never inside a varint.
        _ = source.peekByte() catch |err| switch (err) {
            error.EndOfStream => return message,
            else => return err,
        };
        const raw_tag = try readVarInt(source);
        if (raw_tag > std.math.maxInt(u32) or raw_tag >> 3 == 0) return error.Malformed;
        const number: u29 = @intCast(raw_tag >> 3);
        const wire: WireType = @fromBackingInt(@intCast(@as(u3, @truncate(raw_tag))));

        switch (@as(FieldTag, @fromBackingInt(number))) {
            inline else => |matched| {
                const entry_idx = comptime std.fmt.parseInt(usize, @tagName(matched)[1..], 10) catch unreachable;
                const entry = entries[entry_idx];
                if (comptime entry.oneof_type) |Oneof| {
                    if (wire != WireType.of(entry.value_type)) return error.Malformed;
                    const Child = switch (ValueKind.of(entry.value_type)) {
                        .optional => |C| C,
                        else => entry.value_type,
                    };
                    const value = try decodeValue(Child, desc_set, entry.desc, arena, source, depth);
                    @field(message, entry.struct_field_name) = @unionInit(Oneof, entry.variant_name.?, value);
                } else {
                    switch (comptime ValueKind.of(entry.value_type)) {
                        .regular, .optional => |V| {
                            if (wire != WireType.of(V)) return error.Malformed;
                            @field(message, entry.struct_field_name) = try decodeValue(V, desc_set, entry.desc, arena, source, depth);
                        },
                        .repeated => |Item| {
                            if (comptime WireType.of(Item) != .length_prefixed) {
                                if (wire == .length_prefixed) {
                                    try source.decodePacked(Item, entry.desc, try readLength(source), arena, &@field(message, entry.struct_field_name));
                                    continue;
                                }
                            }
                            if (wire != WireType.of(Item)) return error.Malformed;
                            try @field(message, entry.struct_field_name).append(arena, try decodeValue(Item, desc_set, entry.desc, arena, source, depth));
                        },
                        .bounded_repeated => |Item| {
                            if (comptime WireType.of(Item) != .length_prefixed) {
                                if (wire == .length_prefixed) {
                                    try source.decodePacked(Item, entry.desc, try readLength(source), arena, &@field(message, entry.struct_field_name));
                                    continue;
                                }
                            }
                            if (wire != WireType.of(Item)) return error.Malformed;
                            @field(message, entry.struct_field_name).append(try decodeValue(Item, desc_set, entry.desc, arena, source, depth)) catch return error.Malformed;
                        },
                    }
                }
            },
            _ => try skipField(wire, source),
        }
    }
}

fn decodeScalar(comptime Value: type, descriptor: FieldDesc, arena: Allocator, source: anytype) DecodeError!Value {
    return switch (Value) {
        []const u8 => try source.takeBytes(try readLength(source), arena),
        i32, u32, i64, u64 => int: {
            const value = try readVarInt(source);
            break :int switch (Value) {
                u64 => value ^ descriptor.xor,
                i64 => switch (descriptor.encoding) {
                    .standard => @bitCast(value ^ descriptor.xor),
                    .zig_zag => @bitCast(@as(u64, @bitCast(zigZagDecode64(value))) ^ descriptor.xor),
                },
                i32 => switch (descriptor.encoding) {
                    .standard => @bitCast(@as(u32, @bitCast(try signed32(value))) ^ descriptor.xor),
                    .zig_zag => blk: {
                        const raw = std.math.cast(u32, value) orelse return error.Malformed;
                        const decoded = zigZagDecode32(raw);
                        break :blk @bitCast(@as(u32, @bitCast(decoded)) ^ descriptor.xor);
                    },
                },
                u32 => (std.math.cast(u32, value) orelse return error.Malformed) ^ descriptor.xor,
                else => unreachable,
            };
        },
        bool => try readVarInt(source) != 0,
        f32 => try source.takeInt(f32),
        f64 => try source.takeInt(f64),
        else => switch (@typeInfo(Value)) {
            .@"enum" => |enumeration| enumeration: {
                const tag = @typeInfo(enumeration.tag_type).int;
                if (tag.bits > 32) @compileError("protobuf enum backing type must fit 32 bits");
                const raw = try readVarInt(source);
                if (tag.signedness == .signed)
                    break :enumeration std.enums.fromInt(Value, try signed32(raw)) orelse return error.Malformed;
                const value = std.math.cast(enumeration.tag_type, raw) orelse return error.Malformed;
                break :enumeration std.enums.fromInt(Value, value) orelse return error.Malformed;
            },
            else => @compileError("unsupported scalar protobuf type: " ++ @typeName(Value)),
        },
    };
}

fn decodeValue(comptime Value: type, comptime desc_set: Descriptors, descriptor: FieldDesc, arena: Allocator, source: anytype, depth: u8) DecodeError!Value {
    return switch (Value) {
        []const u8, i32, u32, i64, u64, bool, f32, f64 => decodeScalar(Value, descriptor, arena, source),
        else => switch (@typeInfo(Value)) {
            .@"enum" => decodeScalar(Value, descriptor, arena, source),
            .@"struct" => try source.decodeSub(Value, desc_set, try readLength(source), arena, depth),
            else => @compileError("unsupported protobuf type: " ++ @typeName(Value)),
        },
    };
}

fn signed32(value: u64) error{Malformed}!i32 {
    // Accept both the uint32 bit pattern and canonical sign-extended negatives.
    if (value <= std.math.maxInt(u32)) return @bitCast(@as(u32, @intCast(value)));
    return std.math.cast(i32, @as(i64, @bitCast(value))) orelse error.Malformed;
}

fn readLength(source: anytype) DecodeError!u32 {
    return std.math.cast(u32, try readVarInt(source)) orelse error.Malformed;
}

fn readVarInt(source: anytype) DecodeError!u64 {
    var result: u64 = 0;
    var shift: u6 = 0;
    while (true) : (shift += 7) {
        const byte = try source.takeByte();
        if (shift == 63 and byte > 1) return error.Malformed;
        result |= @as(u64, byte & 0x7f) << shift;
        if (byte < 0x80) return result;
    }
}

fn skipField(wire: WireType, source: anytype) DecodeError!void {
    switch (wire) {
        .var_int => _ = try readVarInt(source),
        .int32 => try source.discardAll(4),
        .int64 => try source.discardAll(8),
        .length_prefixed => try source.discardAll(try readLength(source)),
        // Groups are not used by the fixed game descriptions or save schema.
        _ => return error.Malformed,
    }
}

fn appendDecoded(destination: anytype, arena: Allocator, value: anytype) DecodeError!void {
    const Container = @TypeOf(destination.*);
    if (comptime @hasDecl(Container, "is_bounded_list") and Container.is_bounded_list) {
        destination.append(value) catch return error.Malformed;
    } else {
        try destination.append(arena, value);
    }
}

pub fn BoundedList(comptime T: type, comptime capacity: usize) type {
    return struct {
        pub const is_bounded_list = true;
        pub const Child = T;
        pub const max_len = capacity;
        pub const empty: @This() = .{};

        buffer: [capacity]T = std.mem.zeroes([capacity]T),
        len: std.math.IntFittingRange(0, capacity) = 0,

        pub fn constSlice(self: *const @This()) []const T {
            return self.buffer[0..self.len];
        }

        pub fn slice(self: *@This()) []T {
            return self.buffer[0..self.len];
        }

        pub fn append(self: *@This(), item: T) error{Overflow}!void {
            if (self.len >= capacity) return error.Overflow;
            self.appendAssumeCapacity(item);
        }

        pub fn appendAssumeCapacity(self: *@This(), item: T) void {
            std.debug.assert(self.len < capacity);
            self.buffer[self.len] = item;
            self.len += 1;
        }

        pub fn fromSlice(items: []const T) error{Overflow}!@This() {
            if (items.len > capacity) return error.Overflow;
            var list: @This() = .empty;
            @memcpy(list.buffer[0..items.len], items);
            list.len = @intCast(items.len);
            return list;
        }
    };
}

const ValueKind = union(enum) {
    regular: type,
    repeated: type,
    bounded_repeated: type,
    optional: type,

    fn of(comptime Value: type) ValueKind {
        return switch (@typeInfo(Value)) {
            .@"struct" => if (@hasDecl(Value, "is_bounded_list") and Value.is_bounded_list)
                .{ .bounded_repeated = Value.Child }
            else if (@hasField(Value, "items")) switch (@typeInfo(@FieldType(Value, "items"))) {
                .pointer => |ptr| if (Value == std.ArrayList(ptr.child)) .{ .repeated = ptr.child } else .{ .regular = Value },
                else => .{ .regular = Value },
            } else .{ .regular = Value },
            .optional => |optional| .{ .optional = optional.child },
            else => .{ .regular = Value },
        };
    }
};

fn oneofType(comptime T: type) ?type {
    return switch (@typeInfo(T)) {
        .optional => |optional| if (@typeInfo(optional.child) == .@"union") optional.child else null,
        else => null,
    };
}
