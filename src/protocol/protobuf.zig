// SPDX-License-Identifier: AGPL-3.0-only
// Adapted from Remielle rmpb/src/root.zig, commit
// 749186529dacfdc543cec6af3485802cf9229852.
// Upstream license: ../../vendor/remielle/LICENSE.
// Copyright (c) 2026 ReversedRooms. Modified 2026-11 by Antiony043 (Pyrois).
// Pyrois changes: Zig 0.17 reflection, owned encoding allocation, signed varints,
// exact nested/packed boundaries, tag and wire validation, oneof decoding.
const std = @import("std");
const Io = std.Io;
const Allocator = std.mem.Allocator;

pub const main = @import("wire_types");
pub const main_desc = @import("wire_desc");
pub const stable = @import("wire_stable");

pub const Descriptors = enum {
    main,
    stable,

    pub fn describe(comptime set: Descriptors, comptime M: type) ?type {
        // Pyrois save schemas and map entries carry their own field descriptors.
        if (!@hasDecl(M, "pb_desc_name")) return M;
        const ns = switch (set) {
            .main => main_desc,
            .stable => stable,
        };
        return if (@hasDecl(ns, M.pb_desc_name)) @field(ns, M.pb_desc_name) else null;
    }
};

pub const FieldDesc = struct {
    number: u29,
    xor: u32 = 0,
};

fn fieldDescriptor(comptime Message: type, comptime name: []const u8) ?FieldDesc {
    if (!@hasDecl(Message, name ++ "_field_desc")) return null;
    const descriptor = @field(Message, name ++ "_field_desc");
    if (descriptor.number == 0) @compileError("protobuf field number must not be zero");
    return .{ .number = descriptor.number, .xor = descriptor.xor };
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

pub fn encodingLength(comptime desc_set: Descriptors, message: anytype) u64 {
    var buf: [128]u8 = undefined;
    var discarding: Io.Writer.Discarding = .init(&buf);
    encode(desc_set, &discarding.writer, message) catch unreachable;
    return discarding.fullCount();
}

/// The returned slice is the complete allocation and can be freed by allocator.
pub fn encodeAlloc(comptime desc_set: Descriptors, allocator: Allocator, message: anytype) Allocator.Error![]const u8 {
    var allocating: Io.Writer.Allocating = .init(allocator);
    errdefer allocating.deinit();
    // Allocating's only write failure is allocation failure.
    encode(desc_set, &allocating.writer, message) catch return error.OutOfMemory;
    return allocating.toOwnedSlice();
}

pub fn encode(comptime desc_set: Descriptors, writer: *Io.Writer, message: anytype) Io.Writer.Error!void {
    const Message = @TypeOf(message);
    const descriptor = comptime desc_set.describe(Message) orelse @compileError("missing protobuf descriptor: " ++ @typeName(Message));
    const fields = @typeInfo(Message).@"struct".field_names;
    @setEvalBranchQuota(1000 + fields.len * fields.len * 8);

    inline for (fields) |name| {
        if (comptime oneofType(@FieldType(Message, name)) != null) {
            if (@field(message, name)) |oneof| switch (oneof) {
                inline else => |value, tag| try encodeField(desc_set, fieldDescriptor(descriptor, @tagName(tag)) orelse continue, writer, value),
            };
        } else {
            try encodeField(desc_set, fieldDescriptor(descriptor, name) orelse continue, writer, @field(message, name));
        }
    }
}

fn encodeField(comptime desc_set: Descriptors, comptime descriptor: FieldDesc, writer: *Io.Writer, value: anytype) Io.Writer.Error!void {
    const Value = @TypeOf(value);
    switch (comptime ValueKind.of(Value)) {
        .optional => if (value) |child| try encodeField(desc_set, descriptor, writer, child),
        .repeated => for (value.items) |item| try encodeField(desc_set, descriptor, writer, item),
        .regular => {
            try writeVarInt(writer, (@as(u32, descriptor.number) << 3) | @backingInt(WireType.of(Value)));
            switch (Value) {
                bool => try writeVarInt(writer, @intFromBool(value)),
                u32, u64 => try writeVarInt(writer, value ^ descriptor.xor),
                i32 => {
                    const signed: i32 = @bitCast(@as(u32, @bitCast(value)) ^ descriptor.xor);
                    try writeVarInt(writer, @bitCast(@as(i64, signed)));
                },
                i64 => try writeVarInt(writer, @as(u64, @bitCast(value)) ^ descriptor.xor),
                f32 => try writer.writeInt(u32, @bitCast(value), .little),
                f64 => try writer.writeInt(u64, @bitCast(value), .little),
                []const u8 => {
                    try writeVarInt(writer, value.len);
                    try writer.writeAll(value);
                },
                else => switch (@typeInfo(Value)) {
                    .@"enum" => try writeVarInt(writer, @bitCast(@as(i64, @backingInt(value)))),
                    .@"struct" => {
                        try writeVarInt(writer, encodingLength(desc_set, value));
                        try encode(desc_set, writer, value);
                    },
                    else => @compileError("unsupported protobuf type: " ++ @typeName(Value)),
                },
            }
        },
    }
}

fn writeVarInt(writer: *Io.Writer, value: u64) Io.Writer.Error!void {
    var remaining = value;
    while (remaining >= 0x80) : (remaining >>= 7) try writer.writeByte(@as(u8, @truncate(remaining)) | 0x80);
    try writer.writeByte(@intCast(remaining));
}

pub const DecodeError = error{Malformed} || Allocator.Error || Io.Reader.Error;
const max_bytes_field: usize = 16 * 1024 * 1024;

/// The reader must contain exactly one message (a fixed or length-limited reader).
/// All decoded strings, bytes and repeated items belong to the caller's arena;
/// they never borrow the input. Discard the arena after an error or request end.
pub fn decode(comptime desc_set: Descriptors, comptime Message: type, arena: Allocator, reader: *Io.Reader) DecodeError!Message {
    const descriptor = comptime desc_set.describe(Message) orelse @compileError("missing protobuf descriptor: " ++ @typeName(Message));
    const info = @typeInfo(Message).@"struct";
    @setEvalBranchQuota(1000 + info.field_names.len * info.field_names.len * 8);
    var message: Message = undefined;
    inline for (info.field_names, info.field_types, info.field_attrs) |name, T, attrs| {
        // Some upstream generated oneofs omit '= null' despite their optional type.
        @field(message, name) = if (attrs.defaultValue(T)) |value| value else if (@typeInfo(T) == .optional) null else @field(Message.init, name);
    }

    fields: while (true) {
        // EOF is only valid before the first tag byte, never inside a varint.
        _ = reader.peekByte() catch |err| switch (err) {
            error.EndOfStream => return message,
            else => return err,
        };
        const raw_tag = try readVarInt(reader);
        if (raw_tag > std.math.maxInt(u32) or raw_tag >> 3 == 0) return error.Malformed;
        const number: u29 = @intCast(raw_tag >> 3);
        const wire: WireType = @fromBackingInt(@intCast(@as(u3, @truncate(raw_tag))));

        inline for (info.field_names, info.field_types) |name, T| {
            if (comptime oneofType(T)) |Oneof| {
                inline for (@typeInfo(Oneof).@"union".field_names, @typeInfo(Oneof).@"union".field_types) |variant, V| {
                    if (comptime fieldDescriptor(descriptor, variant)) |field| {
                        if (number == field.number) {
                            if (wire != WireType.of(V)) return error.Malformed;
                            const Child = switch (ValueKind.of(V)) {
                                .optional => |C| C,
                                else => V,
                            };
                            const value = try decodeValue(Child, desc_set, field, arena, reader);
                            @field(message, name) = @unionInit(Oneof, variant, value);
                            continue :fields;
                        }
                    }
                }
            } else if (comptime fieldDescriptor(descriptor, name)) |field| {
                if (number == field.number) {
                    switch (comptime ValueKind.of(T)) {
                        .regular, .optional => |V| {
                            if (wire != WireType.of(V)) return error.Malformed;
                            @field(message, name) = try decodeValue(V, desc_set, field, arena, reader);
                        },
                        .repeated => |Item| {
                            if (WireType.of(Item) != .length_prefixed and wire == .length_prefixed) {
                                try decodePackedValues(Item, desc_set, field, arena, reader, &@field(message, name));
                            } else {
                                if (wire != WireType.of(Item)) return error.Malformed;
                                try @field(message, name).append(arena, try decodeValue(Item, desc_set, field, arena, reader));
                            }
                        },
                    }
                    continue :fields;
                }
            }
        }
        try skipField(wire, reader);
    }
}

fn decodePackedValues(comptime Value: type, comptime desc_set: Descriptors, comptime field: FieldDesc, arena: Allocator, reader: *Io.Reader, destination: *std.ArrayList(Value)) DecodeError!void {
    var buf: [128]u8 = undefined;
    var limited = reader.limited(.limited(try readLength(reader)), &buf);
    while (true) {
        _ = limited.interface.peekByte() catch |err| switch (err) {
            error.EndOfStream => break,
            else => return err,
        };
        try destination.append(arena, try decodeValue(Value, desc_set, field, arena, &limited.interface));
    }
    if (limited.remaining != .nothing) return error.EndOfStream;
}

fn decodeValue(comptime Value: type, comptime desc_set: Descriptors, comptime descriptor: FieldDesc, arena: Allocator, reader: *Io.Reader) DecodeError!Value {
    return switch (Value) {
        []const u8 => bytes: {
            const len = try readLength(reader);
            if (len == 0) break :bytes "";
            var buf: [256]u8 = undefined;
            var limited = reader.limited(.limited(len), &buf);
            const slice = limited.interface.allocRemaining(arena, .limited(max_bytes_field)) catch |err| switch (err) {
                error.StreamTooLong => return error.Malformed,
                error.ReadFailed => return error.ReadFailed,
                error.OutOfMemory => return error.OutOfMemory,
            };
            if (limited.remaining != .nothing) return error.EndOfStream;
            break :bytes slice;
        },
        i32, u32, i64, u64 => int: {
            const value = try readVarInt(reader);
            break :int switch (Value) {
                u64 => value ^ descriptor.xor,
                i64 => @bitCast(value ^ descriptor.xor),
                i32 => @bitCast(@as(u32, @bitCast(try signed32(value))) ^ descriptor.xor),
                u32 => (std.math.cast(u32, value) orelse return error.Malformed) ^ descriptor.xor,
                else => unreachable,
            };
        },
        bool => try readVarInt(reader) != 0,
        f32 => @bitCast(try reader.takeInt(u32, .little)),
        f64 => @bitCast(try reader.takeInt(u64, .little)),
        else => switch (@typeInfo(Value)) {
            .@"enum" => |enumeration| enumeration: {
                const tag = @typeInfo(enumeration.tag_type).int;
                if (tag.bits > 32) @compileError("protobuf enum backing type must fit 32 bits");
                const raw = try readVarInt(reader);
                if (tag.signedness == .signed)
                    break :enumeration std.enums.fromInt(Value, try signed32(raw)) orelse return error.Malformed;
                const value = std.math.cast(enumeration.tag_type, raw) orelse return error.Malformed;
                break :enumeration std.enums.fromInt(Value, value) orelse return error.Malformed;
            },
            .@"struct" => message: {
                var buf: [128]u8 = undefined;
                var limited = reader.limited(.limited(try readLength(reader)), &buf);
                const value = try decode(desc_set, Value, arena, &limited.interface);
                if (limited.remaining != .nothing) return error.EndOfStream;
                break :message value;
            },
            else => @compileError("unsupported protobuf type: " ++ @typeName(Value)),
        },
    };
}

fn signed32(value: u64) error{Malformed}!i32 {
    // Accept both the uint32 bit pattern and canonical sign-extended negatives.
    if (value <= std.math.maxInt(u32)) return @bitCast(@as(u32, @intCast(value)));
    return std.math.cast(i32, @as(i64, @bitCast(value))) orelse error.Malformed;
}

fn readLength(reader: *Io.Reader) DecodeError!u32 {
    return std.math.cast(u32, try readVarInt(reader)) orelse error.Malformed;
}

fn readVarInt(reader: *Io.Reader) DecodeError!u64 {
    var result: u64 = 0;
    var shift: u6 = 0;
    while (true) : (shift += 7) {
        const byte = try reader.takeByte();
        if (shift == 63 and byte > 1) return error.Malformed;
        result |= @as(u64, byte & 0x7f) << shift;
        if (byte < 0x80) return result;
    }
}

fn skipField(wire: WireType, reader: *Io.Reader) DecodeError!void {
    switch (wire) {
        .var_int => _ = try readVarInt(reader),
        .int32 => try reader.discardAll(4),
        .int64 => try reader.discardAll(8),
        .length_prefixed => try reader.discardAll(try readLength(reader)),
        // Groups are not used by the fixed game descriptions or save schema.
        _ => return error.Malformed,
    }
}

const ValueKind = union(enum) {
    regular: type,
    repeated: type,
    optional: type,

    fn of(comptime Value: type) ValueKind {
        return switch (@typeInfo(Value)) {
            .@"struct" => if (@hasField(Value, "items")) switch (@typeInfo(@FieldType(Value, "items"))) {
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
