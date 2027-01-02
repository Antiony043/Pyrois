const std = @import("std");
const parameters = @import("parameters.zig");

test "SDK config requires a local SDK endpoint and valid JSON" {
    const valid = "[{\"api_sdk_domain\":\"http://127.0.0.1:20100\",\"game_api_domain\":\"http://127.0.0.1:20100\"}]";
    try parameters.validateSdk(std.testing.allocator, valid);
    // Fixed server_pc.json also has metadata-only entries without endpoints.
    try parameters.validateSdk(std.testing.allocator, "[{\"api_sdk_domain\":\"http://127.0.0.1:20100\",\"game_api_domain\":\"http://127.0.0.1:20100\"},{\"app_id\":\"test\"}]");
    try std.testing.expectError(error.InvalidSdkConfig, parameters.validateSdk(std.testing.allocator, "[{\"app_id\":\"test\"}]"));
    try std.testing.expectError(error.InvalidSdkConfig, parameters.validateSdk(std.testing.allocator, "[]"));
    try std.testing.expectError(error.InvalidSdkConfig, parameters.validateSdk(std.testing.allocator, "{}"));
    try std.testing.expectError(error.InvalidSdkEndpoint, parameters.validateSdk(std.testing.allocator, "[{\"api_sdk_domain\":\"https://example.org\",\"game_api_domain\":\"http://127.0.0.1:20100\"}]"));
    try std.testing.expectError(error.UnexpectedEndOfInput, parameters.validateSdk(std.testing.allocator, "["));
}

test "RSA public XML accepts public components and rejects private or malformed keys" {
    try parameters.validatePublicKey(std.testing.allocator, "<RSAKeyValue><Modulus>AQIDBA==</Modulus><Exponent>AQAB</Exponent></RSAKeyValue>");
    try std.testing.expectError(error.InvalidPublicKey, parameters.validatePublicKey(std.testing.allocator, "<RSAKeyValue><Modulus>!</Modulus><Exponent>AQAB</Exponent></RSAKeyValue>"));
    try std.testing.expectError(error.InvalidPublicKey, parameters.validatePublicKey(std.testing.allocator, "<RSAKeyValue><Modulus>AQIDBA==</Modulus><Exponent></Exponent></RSAKeyValue>"));
    try std.testing.expectError(error.InvalidPublicKey, parameters.validatePublicKey(std.testing.allocator, "<RSAKeyValue><Modulus>AQIDBA==</Modulus><Exponent>AQAB</Exponent><D>AQAB</D></RSAKeyValue>"));
}

test "parameter text is nonempty ASCII without embedded NUL" {
    try parameters.validateText("abc123");
    try std.testing.expectError(error.InvalidParameterText, parameters.validateText(""));
    try std.testing.expectError(error.InvalidParameterText, parameters.validateText("a\x00b"));
    try std.testing.expectError(error.InvalidParameterText, parameters.validateText("\xff"));
}

test "fixed client crypto string requires exactly 76 bytes" {
    try std.testing.expectEqual(1024 * 1024, parameters.max_file_bytes);
    const text: [2768]u8 = @splat('a');
    try parameters.validateCryptoString(text[0..76]);
    for ([_]usize{ 75, 77, 2768, 0 }) |length| {
        try std.testing.expectError(error.InvalidCryptoStringLength, parameters.validateCryptoString(text[0..length]));
    }
    var with_nul: [76]u8 = @splat('a');
    with_nul[10] = 0;
    try std.testing.expectError(error.InvalidParameterText, parameters.validateCryptoString(&with_nul));
    var non_ascii: [76]u8 = @splat('a');
    non_ascii[10] = 0xff;
    try std.testing.expectError(error.InvalidParameterText, parameters.validateCryptoString(&non_ascii));
}
