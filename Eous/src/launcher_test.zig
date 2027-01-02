const std = @import("std");
const validate = @import("validate.zig");
const parameters = @import("parameters.zig");
const win32 = @import("win32.zig");

const launcher = @import("launcher.zig");

comptime {
    _ = launcher;
}

test "only the exact supported command lines are accepted" {
    try std.testing.expectEqual(validate.Command{ .mode = .launch, .allow_dialog = true }, try validate.parseArgs(&.{}));
    try std.testing.expectEqual(validate.Command{ .mode = .launch, .allow_dialog = false }, try validate.parseArgs(&.{"--no-dialog"}));
    try std.testing.expectEqual(validate.Command{ .mode = .check, .allow_dialog = false }, try validate.parseArgs(&.{"--check"}));
    try std.testing.expectEqual(validate.Command{ .mode = .help, .allow_dialog = false }, try validate.parseArgs(&.{"--help"}));
    for ([_][]const []const u8{
        &.{"--unknown"},
        &.{ "--check", "--help" },
        &.{ "--no-dialog", "--check" },
        &.{ "--check", "--no-dialog" },
        &.{""},
    }) |args| {
        try std.testing.expectError(error.InvalidArguments, validate.parseArgs(args));
    }
}

test "missing client reports the Windows file error" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    const root = try temp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);
    const path = try std.fs.path.join(a, &.{ root, "missing.exe" });
    defer a.free(path);
    const wide = try std.unicode.utf8ToUtf16LeAllocZ(a, path);
    defer a.free(wide);
    var status: win32.Status = .{};
    try std.testing.expectError(error.OpenFailed, validate.verifyFile(wide, .non_empty_binary, &status));
    try std.testing.expectEqual(@backingInt(win32.Win32Error.FILE_NOT_FOUND), status.code);
}

test "hash validation accepts an independent SHA256 vector and rejects another version" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    try temp.dir.writeFile(io, .{ .sub_path = "client.exe", .data = "abc" });
    const path = try temp.dir.realPathFileAlloc(io, "client.exe", a);
    defer a.free(path);
    const wide = try std.unicode.utf8ToUtf16LeAllocZ(a, path);
    defer a.free(wide);
    var status: win32.Status = .{};
    var abc: [32]u8 = undefined;
    _ = try std.fmt.hexToBytes(&abc, "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad");
    try validate.verifyFile(wide, .{ .sha256 = abc }, &status);
    try std.testing.expectError(error.VersionMismatch, validate.verifyFile(wide, .{ .sha256 = validate.client_sha256 }, &status));
    try std.testing.expectEqual(0, status.code);
    try validate.verifyFile(wide, .non_empty_binary, &status);
}

test "metadata validation enforces non-empty binaries and parameter size bounds" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    const root = try temp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);

    var status: win32.Status = .{};
    try temp.dir.writeFile(io, .{ .sub_path = "empty.bin", .data = "" });
    const empty_path = try std.fs.path.join(a, &.{ root, "empty.bin" });
    defer a.free(empty_path);
    const empty_w = try std.unicode.utf8ToUtf16LeAllocZ(a, empty_path);
    defer a.free(empty_w);
    try std.testing.expectError(error.InvalidFileSize, validate.verifyFile(empty_w, .non_empty_binary, &status));
    try std.testing.expectError(error.InvalidParameterSize, validate.verifyOptionalParameter(a, empty_w, .crypto_string, &status));

    const max_len: usize = @intCast(parameters.max_file_bytes);
    const exact = try a.alloc(u8, max_len);
    defer a.free(exact);
    @memset(exact, ' ');
    const valid_crypto: [76]u8 = @splat('Z');
    @memcpy(exact[0..valid_crypto.len], &valid_crypto);
    try temp.dir.writeFile(io, .{ .sub_path = "exact.txt", .data = exact });
    const exact_path = try std.fs.path.join(a, &.{ root, "exact.txt" });
    defer a.free(exact_path);
    const exact_w = try std.unicode.utf8ToUtf16LeAllocZ(a, exact_path);
    defer a.free(exact_w);
    try std.testing.expect(try validate.verifyOptionalParameter(a, exact_w, .crypto_string, &status));

    const over = try a.alloc(u8, max_len + 1);
    defer a.free(over);
    @memset(over, 'b');
    try temp.dir.writeFile(io, .{ .sub_path = "over.txt", .data = over });
    const over_path = try std.fs.path.join(a, &.{ root, "over.txt" });
    defer a.free(over_path);
    const over_w = try std.unicode.utf8ToUtf16LeAllocZ(a, over_path);
    defer a.free(over_w);
    try std.testing.expectError(error.InvalidParameterSize, validate.verifyOptionalParameter(a, over_w, .crypto_string, &status));
    // Binary non_empty_binary check must not cap large DLL files at 1 MiB.
    try validate.verifyFile(over_w, .non_empty_binary, &status);
}

test "windowless Eous exits promptly without blocking dialog and reports --help text" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    const root = try temp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);
    try std.Io.Dir.cwd().copyFile(@import("test_paths").eous, temp.dir, "Eous.exe", io, .{});
    const exe_path = try std.fs.path.join(a, &.{ root, "Eous.exe" });
    defer a.free(exe_path);

    const help_result = try std.process.run(a, io, .{
        .argv = &.{ exe_path, "--help" },
        .cwd = .{ .path = root },
        .create_no_window = true,
    });
    defer a.free(help_result.stdout);
    defer a.free(help_result.stderr);
    try std.testing.expectEqual(std.process.Child.Term{ .exited = 0 }, help_result.term);
    try std.testing.expectEqualStrings(validate.help_text, help_result.stdout);
    try std.testing.expect(std.mem.indexOf(u8, help_result.stdout, validate.supported_version) != null);
    try std.testing.expect(std.mem.indexOf(u8, help_result.stdout, "--no-dialog") != null);

    inline for (.{ &[_][]const u8{exe_path}, &[_][]const u8{ exe_path, "--no-dialog" } }) |argv| {
        var child = try std.process.spawn(io, .{
            .argv = argv,
            .cwd = .{ .path = root },
            .stdin = .ignore,
            .stdout = .ignore,
            .stderr = .ignore,
            .create_no_window = true,
        });
        const handle = child.id orelse return error.MissingChildHandle;
        const wait_result = win32.kernel32.WaitForSingleObject(handle, 10_000);
        if (wait_result != win32.WAIT_OBJECT_0) {
            _ = win32.kernel32.TerminateProcess(handle, 1);
            _ = child.wait(io) catch {};
            return error.UnexpectedBlockingDialog;
        }
        const term = try child.wait(io);
        try std.testing.expectEqual(std.process.Child.Term{ .exited = 1 }, term);
    }

    const log_bytes = try temp.dir.readFileAlloc(io, "Eous.log", a, .limited(16 * 1024));
    defer a.free(log_bytes);
    try std.testing.expect(std.mem.indexOf(u8, log_bytes, "Error: OpenFailed") != null);
}

test "optional eous parameter validation accepts absent files and enforces size bounds on present overrides" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var temp = std.testing.tmpDir(.{});
    defer temp.cleanup();
    const root = try temp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);

    const path = try std.fs.path.join(a, &.{ root, "eous", "crypto-string.txt" });
    defer a.free(path);
    const wide = try std.unicode.utf8ToUtf16LeAllocZ(a, path);
    defer a.free(wide);

    var status: win32.Status = .{ .code = 5 };
    try std.testing.expect(!(try validate.verifyOptionalParameter(a, wide, .crypto_string, &status)));
    try std.testing.expectEqual(0, status.code);

    try temp.dir.createDirPath(io, "eous");
    try std.testing.expect(!(try validate.verifyOptionalParameter(a, wide, .crypto_string, &status)));

    const valid_crypto: [76]u8 = @splat('X');
    try temp.dir.writeFile(io, .{ .sub_path = "eous/crypto-string.txt", .data = &valid_crypto });
    try std.testing.expect(try validate.verifyOptionalParameter(a, wide, .crypto_string, &status));

    try temp.dir.writeFile(io, .{ .sub_path = "eous/crypto-string.txt", .data = "override" });
    try std.testing.expectError(error.InvalidCryptoStringLength, validate.verifyOptionalParameter(a, wide, .crypto_string, &status));

    var nul_crypto: [76]u8 = @splat('X');
    nul_crypto[10] = 0;
    try temp.dir.writeFile(io, .{ .sub_path = "eous/crypto-string.txt", .data = &nul_crypto });
    try std.testing.expectError(error.InvalidParameterText, validate.verifyOptionalParameter(a, wide, .crypto_string, &status));

    try temp.dir.writeFile(io, .{ .sub_path = "eous/crypto-string.txt", .data = "" });
    try std.testing.expectError(error.InvalidParameterSize, validate.verifyOptionalParameter(a, wide, .crypto_string, &status));

    // Malformed JSON and non-loopback SDK endpoints are rejected during --check.
    const sdk_path = try std.fs.path.join(a, &.{ root, "eous", "sdk_check.json" });
    defer a.free(sdk_path);
    const sdk_w = try std.unicode.utf8ToUtf16LeAllocZ(a, sdk_path);
    defer a.free(sdk_w);
    try temp.dir.writeFile(io, .{ .sub_path = "eous/sdk_check.json", .data = "{bad-json" });
    try std.testing.expectError(error.SyntaxError, validate.verifyOptionalParameter(a, sdk_w, .sdk_json, &status));
    try temp.dir.writeFile(io, .{ .sub_path = "eous/sdk_check.json", .data = "[{\"api_sdk_domain\":\"https://example.com\",\"game_api_domain\":\"http://127.0.0.1:20100\"}]" });
    try std.testing.expectError(error.InvalidSdkEndpoint, validate.verifyOptionalParameter(a, sdk_w, .sdk_json, &status));
    try temp.dir.writeFile(io, .{ .sub_path = "eous/sdk_check.json", .data = "[{\"api_sdk_domain\":\"http://127.0.0.1:20100\",\"game_api_domain\":\"http://127.0.0.1:20100\"}]" });
    try std.testing.expect(try validate.verifyOptionalParameter(a, sdk_w, .sdk_json, &status));

    // Invalid RSAKeyValue XML is rejected during --check.
    const key_path = try std.fs.path.join(a, &.{ root, "eous", "sdk_public_key.xml" });
    defer a.free(key_path);
    const key_w = try std.unicode.utf8ToUtf16LeAllocZ(a, key_path);
    defer a.free(key_w);
    try temp.dir.writeFile(io, .{ .sub_path = "eous/sdk_public_key.xml", .data = "<RSAKeyValue><Modulus>bad</Modulus></RSAKeyValue>" });
    try std.testing.expectError(error.InvalidPublicKey, validate.verifyOptionalParameter(a, key_w, .public_key, &status));

    // Directory at override path must fail with OpenFailed instead of returning false.
    try temp.dir.createDirPath(io, "eous/server_pc.json");
    const dir_override = try std.fs.path.join(a, &.{ root, "eous", "server_pc.json" });
    defer a.free(dir_override);
    const dir_override_w = try std.unicode.utf8ToUtf16LeAllocZ(a, dir_override);
    defer a.free(dir_override_w);
    try std.testing.expectError(error.OpenFailed, validate.verifyOptionalParameter(a, dir_override_w, .sdk_json, &status));
    try std.testing.expect(status.code != 0);

    // version_info exact 127B (accepted) vs exact 128B (rejected).
    var ok127: [127]u8 = @splat(' ');
    @memcpy(ok127[0..validate.supported_version.len], validate.supported_version);
    try temp.dir.writeFile(io, .{ .sub_path = "version_info", .data = &ok127 });
    try validate.checkVersionMarker(io, temp.dir);

    var bad128: [128]u8 = @splat(' ');
    @memcpy(bad128[0..validate.supported_version.len], validate.supported_version);
    try temp.dir.writeFile(io, .{ .sub_path = "version_info", .data = &bad128 });
    try std.testing.expectError(error.InvalidVersionMarker, validate.checkVersionMarker(io, temp.dir));
}

test "joinPath handles drive root and subdirectory paths without double separators" {
    const a = std.testing.allocator;

    const root_dir = std.fs.path.dirname("C:\\Eous.exe").?;
    try std.testing.expectEqualStrings("C:\\", root_dir);

    const root_corona = try launcher.joinPath(a, root_dir, "Corona.dll");
    defer a.free(root_corona);
    try std.testing.expectEqualStrings("C:\\Corona.dll", root_corona);
    try std.testing.expect(std.mem.indexOf(u8, root_corona, "\\\\") == null);

    const root_override = try launcher.joinPath(a, root_dir, "eous\\server_pc.json");
    defer a.free(root_override);
    try std.testing.expectEqualStrings("C:\\eous\\server_pc.json", root_override);
    try std.testing.expect(std.mem.indexOf(u8, root_override, "\\\\") == null);

    const sub_corona = try launcher.joinPath(a, "C:\\GameDir", "Corona.dll");
    defer a.free(sub_corona);
    try std.testing.expectEqualStrings("C:\\GameDir\\Corona.dll", sub_corona);

    const sub_override = try launcher.joinPath(a, "C:\\GameDir", "eous\\server_pc.json");
    defer a.free(sub_override);
    try std.testing.expectEqualStrings("C:\\GameDir\\eous\\server_pc.json", sub_override);
}
