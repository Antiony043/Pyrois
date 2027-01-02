const std = @import("std");

pub const max_file_bytes: i64 = 1024 * 1024;

// PtrToStringAnsi is used by this fixed client; inputs are ASCII (JSON may use
// escaped Unicode). Reject truncation or lossy code-page conversion at entry.
pub fn validateText(text: []const u8) !void {
    if (text.len == 0) return error.InvalidParameterText;
    for (text) |byte| if (byte == 0 or byte > 0x7f) return error.InvalidParameterText;
}

pub fn validateCryptoString(text: []const u8) !void {
    if (text.len != 76) return error.InvalidCryptoStringLength;
    try validateText(text);
}

pub fn validateSdk(allocator: std.mem.Allocator, text: []const u8) !void {
    try validateText(text);
    const parsed = try std.json.parseFromSlice(std.json.Value, allocator, text, .{});
    defer parsed.deinit();
    if (parsed.value != .array or parsed.value.array.items.len == 0) return error.InvalidSdkConfig;
    var found_endpoint = false;
    for (parsed.value.array.items) |entry| {
        if (entry != .object) return error.InvalidSdkConfig;
        // Some fixed-profile records only hold app/channel metadata.
        if (!entry.object.contains("api_sdk_domain") and !entry.object.contains("game_api_domain")) continue;
        for ([_][]const u8{ "api_sdk_domain", "game_api_domain" }) |name| {
            const domain = entry.object.get(name) orelse return error.InvalidSdkConfig;
            if (domain != .string or !std.mem.eql(u8, domain.string, "http://127.0.0.1:20100")) return error.InvalidSdkEndpoint;
        }
        found_endpoint = true;
    }
    if (!found_endpoint) return error.InvalidSdkConfig;
}

// This package accepts the two-element RSAKeyValue format it actually uses,
// rather than a general XML document or private key material.
pub fn validatePublicKey(allocator: std.mem.Allocator, text: []const u8) !void {
    try validateText(text);
    var rest = std.mem.trim(u8, text, " \t\r\n");
    const open = "<RSAKeyValue>";
    if (!std.mem.startsWith(u8, rest, open)) return error.InvalidPublicKey;
    rest = rest[open.len..];
    inline for (.{ "Modulus", "Exponent" }) |tag| {
        rest = std.mem.trimStart(u8, rest, " \t\r\n");
        const start = "<" ++ tag ++ ">";
        const end = "</" ++ tag ++ ">";
        if (!std.mem.startsWith(u8, rest, start)) return error.InvalidPublicKey;
        const length = std.mem.indexOf(u8, rest, end) orelse return error.InvalidPublicKey;
        if (length <= start.len) return error.InvalidPublicKey;
        const content = rest[start.len..length];
        const decoded_size = std.base64.standard.Decoder.calcSizeForSlice(content) catch return error.InvalidPublicKey;
        if (decoded_size == 0) return error.InvalidPublicKey;
        const decoded = try allocator.alloc(u8, decoded_size);
        defer allocator.free(decoded);
        std.base64.standard.Decoder.decode(decoded, content) catch return error.InvalidPublicKey;
        if (std.mem.allEqual(u8, decoded, 0)) return error.InvalidPublicKey;
        rest = rest[length + end.len ..];
    }
    if (!std.mem.eql(u8, std.mem.trim(u8, rest, " \t\r\n"), "</RSAKeyValue>")) return error.InvalidPublicKey;
}
