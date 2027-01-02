// SPDX-License-Identifier: AGPL-3.0-only
// Runtime hook flow informed by Remielle-patch / Thaumiel (see ../THIRD_PARTY.md).
// Copyright (c) 2026 ReversedRooms. Modified 2026-11 by Antiony043 (Pyrois).
const std = @import("std");
const profile = @import("profile.zig");
const defaults = @import("defaults.zig");
const patch = @import("patch.zig");
const parameters = @import("parameters.zig");
const win32 = @import("win32.zig");
const W = std.unicode.utf8ToUtf16LeStringLiteral;

// Inputs, loaded module and log belong to this DLL for the client's lifetime.
// Eous never unloads Corona from a running client. Process exit releases them.
var self_module: win32.HANDLE = undefined;
var arena: std.heap.ArenaAllocator = undefined;
var log_file: ?win32.HANDLE = null;
var ready_event: std.atomic.Value(?win32.HANDLE) = .init(null);
var startup_gate_state: std.atomic.Value(u8) = .init(0);
var set_login_json_state: std.atomic.Value(u8) = .init(0);
var game_assembly: GameAssembly = undefined;
var sdk_config: [:0]const u8 = undefined;
var sdk_public_key: [:0]const u8 = undefined;
var server_public_key: [:0]const u8 = undefined;
var crypto_string: [:0]const u8 = undefined;
const dither_replacement: [:0]const u8 = "InvalidProperty";
var login_hook: patch.Hook = undefined;
var device_original: *const fn (*anyopaque, ?*const anyopaque) callconv(.c) *ManagedString = undefined;

// Read as data by Eous, without executing DLL code in the launcher.
pub export const CoronaClientVersion: u32 = profile.client_version;

const Diagnostics = struct {
    stage: []const u8 = "initialize",
    win32: win32.Status = .{},

    fn at(self: *Diagnostics, stage_name: []const u8) void {
        self.stage = stage_name;
        self.win32.clear();
    }

    fn fail(self: *Diagnostics) error{WindowsApiFailed} {
        return self.win32.fail(error.WindowsApiFailed);
    }
};

pub export fn DllMain(module: win32.HANDLE, reason: u32, _: ?*anyopaque) callconv(.winapi) win32.BOOL {
    // Do not load GameAssembly, allocate, or patch under the loader lock.
    if (reason == win32.DLL_PROCESS_ATTACH) self_module = module;
    return .TRUE;
}

pub export fn CoronaInitialize(_: ?*anyopaque) callconv(.winapi) u32 {
    var diag: Diagnostics = .{};
    initialize(&diag) catch |err| {
        reportFailure(&diag, err);
        if (log_file) |file| {
            win32.closeHandle(file);
            log_file = null;
        }
        return 1;
    };
    return 0;
}

fn writeDiagnosticLine(comptime format: []const u8, args: anytype) void {
    var buffer: [768]u8 = undefined;
    const text = std.fmt.bufPrintSentinel(&buffer, format ++ "\r\n", args, 0) catch {
        win32.kernel32.OutputDebugStringA("Corona: diagnostic message exceeded buffer.\r\n");
        return;
    };
    win32.kernel32.OutputDebugStringA(text);
    if (log_file) |file| {
        var count: u32 = 0;
        if (win32.kernel32.WriteFile(file, text.ptr, @intCast(text.len), &count, null) == .FALSE or count != text.len) {
            win32.kernel32.OutputDebugStringA("Corona: failed to write diagnostic log.\r\n");
        }
    }
}

fn logInfo(comptime format: []const u8, args: anytype) void {
    writeDiagnosticLine(format, args);
}

fn reportFailure(diag: *const Diagnostics, err: anyerror) void {
    writeDiagnosticLine("failure stage={s} reason={s} win32={d}", .{ diag.stage, @errorName(err), diag.win32.code });
}

fn fatalAt(diag: *const Diagnostics, err: anyerror) noreturn {
    reportFailure(diag, err);
    // Abort startup if connection patching partially failed.
    win32.kernel32.ExitProcess(0xe001);
}

fn pathAt(directory: []const u16, comptime name: []const u8, buffer: []u16) ![:0]const u16 {
    const suffix = W("\\" ++ name);
    const length = directory.len + suffix.len;
    if (length >= buffer.len) return error.PathTooLong;
    @memcpy(buffer[0..directory.len], directory);
    @memcpy(buffer[directory.len..length], suffix);
    buffer[length] = 0;
    return buffer[0..length :0];
}

const ParameterResult = struct {
    value: [:0]const u8,
    from_disk: bool,
};

fn readParameter(
    out_allocator: std.mem.Allocator,
    scratch: std.mem.Allocator,
    directory: []const u16,
    path_buffer: []u16,
    comptime name: []const u8,
    fallback: [:0]const u8,
    diag: *Diagnostics,
) !ParameterResult {
    diag.at(name);
    const path = try pathAt(directory, "eous\\" ++ name, path_buffer);
    const file = win32.kernel32.CreateFileW(
        path,
        win32.GENERIC_READ,
        win32.FILE_SHARE_READ,
        null,
        win32.OPEN_EXISTING,
        win32.FILE_ATTRIBUTE_NORMAL,
        null,
    );
    if (file == win32.INVALID_HANDLE_VALUE) {
        const err = win32.getLastError();
        if (err == .FILE_NOT_FOUND or err == .PATH_NOT_FOUND) {
            const text = std.mem.trim(u8, fallback, " \t\r\n");
            try parameters.validateText(text);
            return .{ .value = try out_allocator.dupeSentinel(u8, text, 0), .from_disk = false };
        }
        return diag.win32.failWith(error.WindowsApiFailed, @backingInt(err));
    }
    defer win32.closeHandle(file);
    var size: i64 = 0;
    if (win32.kernel32.GetFileSizeEx(file, &size) == .FALSE) return diag.fail();
    if (size <= 0 or size > parameters.max_file_bytes) return error.InvalidParameterSize;
    const bytes = try scratch.alloc(u8, @intCast(size));
    var offset: usize = 0;
    while (offset < bytes.len) {
        var count: u32 = 0;
        if (win32.kernel32.ReadFile(file, bytes.ptr + offset, @intCast(bytes.len - offset), &count, null) == .FALSE) return diag.fail();
        if (count == 0) return error.ParameterReadIncomplete;
        offset += count;
    }
    const text = std.mem.trim(u8, bytes, " \t\r\n");
    try parameters.validateText(text);
    return .{ .value = try out_allocator.dupeSentinel(u8, text, 0), .from_disk = true };
}

fn initialize(diag: *Diagnostics) !void {
    arena = .init(std.heap.page_allocator);
    errdefer arena.deinit();

    // Large path and validation scratch buffers stay off the remote thread stack
    // and are released as soon as initialization finishes.
    var scratch_arena: std.heap.ArenaAllocator = .init(std.heap.page_allocator);
    defer scratch_arena.deinit();
    const scratch = scratch_arena.allocator();

    const self_path = try scratch.alloc(u16, 32768);
    const length = win32.kernel32.GetModuleFileNameW(self_module, self_path.ptr, @intCast(self_path.len));
    if (length == 0) return diag.fail();
    if (length == self_path.len) return error.PathTooLong;
    const separator = std.mem.lastIndexOfScalar(u16, self_path[0..length], '\\') orelse return error.InvalidModulePath;
    const directory = self_path[0..separator];
    const path_buffer = try scratch.alloc(u16, 32768);

    diag.at("open Corona.log");
    const file = win32.kernel32.CreateFileW(
        try pathAt(directory, "Corona.log", path_buffer),
        win32.FILE_APPEND_DATA,
        win32.FILE_SHARE_READ | win32.FILE_SHARE_WRITE,
        null,
        win32.OPEN_ALWAYS,
        win32.FILE_ATTRIBUTE_NORMAL,
        null,
    );
    if (file == win32.INVALID_HANDLE_VALUE) return diag.fail();
    log_file = file;
    logInfo("Corona " ++ profile.version ++ " initialize pid={d}", .{win32.kernel32.GetCurrentProcessId()});

    var overrides: usize = 0;
    const sdk_res = try readParameter(arena.allocator(), scratch, directory, path_buffer, "server_pc.json", defaults.server_pc_json, diag);
    sdk_config = sdk_res.value;
    if (sdk_res.from_disk) overrides += 1;
    try parameters.validateSdk(scratch, sdk_config);
    const sdk_key_res = try readParameter(arena.allocator(), scratch, directory, path_buffer, "sdk_public_key.xml", defaults.sdk_public_key_xml, diag);
    sdk_public_key = sdk_key_res.value;
    if (sdk_key_res.from_disk) overrides += 1;
    try parameters.validatePublicKey(scratch, sdk_public_key);
    const server_key_res = try readParameter(arena.allocator(), scratch, directory, path_buffer, "server_public_key.xml", defaults.server_public_key_xml, diag);
    server_public_key = server_key_res.value;
    if (server_key_res.from_disk) overrides += 1;
    try parameters.validatePublicKey(scratch, server_public_key);
    const crypto_res = try readParameter(arena.allocator(), scratch, directory, path_buffer, "crypto-string.txt", defaults.crypto_string, diag);
    crypto_string = crypto_res.value;
    if (crypto_res.from_disk) overrides += 1;
    try parameters.validateCryptoString(crypto_string);
    logInfo("parameters validated (external overrides={d}); SDK endpoint=http://127.0.0.1:20100", .{overrides});

    diag.at("open launcher ready event");
    var event_name: [96]u8 = undefined;
    const event_utf8 = try std.fmt.bufPrint(&event_name, "Local\\Pyrois.Corona.ready.{d}", .{win32.kernel32.GetCurrentProcessId()});
    const event_wide = try std.unicode.utf8ToUtf16LeAllocZ(scratch, event_utf8);
    const opened_event = win32.kernel32.OpenEventW(win32.EVENT_MODIFY_STATE, .FALSE, event_wide) orelse return diag.fail();
    ready_event.store(opened_event, .release);
    errdefer if (ready_event.swap(null, .acq_rel)) |event| {
        win32.closeHandle(event);
    };

    diag.at("load GameAssembly.dll");
    // Do not FreeLibrary(GameAssembly.dll) on initialization error: Eous immediately
    // terminates the suspended child process, and unloading here risks crashing or
    // deadlocking inside DLL_PROCESS_DETACH before Corona.log records the error.
    const module = win32.kernel32.LoadLibraryW(try pathAt(directory, "GameAssembly.dll", path_buffer)) orelse return diag.fail();
    game_assembly = .{ .base = @intFromPtr(module) };

    diag.at("verify loaded GameAssembly PE identity");
    const header: [*]const u8 = @ptrFromInt(game_assembly.base);
    try profile.verifyImage(header[0..4096]);

    diag.at("install startup hook");
    _ = try patch.Hook.install(game_assembly.address(.startup_gate), @intFromPtr(&startupGate), &diag.win32);
    logInfo("startup hook installed; waiting for client runtime", .{});
}

const ManagedString = opaque {
    const max_slice_units: usize = 4096;

    fn from(text: [:0]const u8) *ManagedString {
        return game_assembly.managedString(text);
    }

    fn slice(self: *const ManagedString) []const u16 {
        const address = @intFromPtr(self);
        const raw_len = @as(*const i32, @ptrFromInt(address + 16)).*;
        if (raw_len <= 0) return &.{};
        const length = @min(@as(usize, @intCast(raw_len)), max_slice_units);
        return @as([*]const u16, @ptrFromInt(address + 20))[0..length];
    }
};

const GameAssembly = struct {
    base: usize,

    const Offset = enum {
        startup_gate,
        string_from_ansi,
        set_login_json,
        load_sdk_file,
        crypto_string,
        device_fp,
        rsa_create,
        rsa_from_xml,
        statics,
    };

    fn address(self: GameAssembly, comptime field: Offset) usize {
        return self.base + @field(profile, @tagName(field));
    }

    fn resolveSlot(self: GameAssembly, offset: usize) usize {
        return self.base + offset;
    }

    fn managedString(self: GameAssembly, text: [:0]const u8) *ManagedString {
        const from_ansi: *const fn ([*:0]const u8) callconv(.c) *ManagedString = @ptrFromInt(self.address(.string_from_ansi));
        return from_ansi(text.ptr);
    }

    fn setLoginSettingByJson(self: GameAssembly, json: [:0]const u8) void {
        const set_login: *const fn (*ManagedString) callconv(.c) void = @ptrFromInt(self.address(.set_login_json));
        set_login(self.managedString(json));
    }

    fn applyPublicParameters(self: GameAssembly, sdk_key_xml: [:0]const u8, crypto_str: [:0]const u8) void {
        const sdk_key = self.managedString(sdk_key_xml);
        for (profile.sdk_keys) |offset| {
            @as(**ManagedString, @ptrFromInt(self.resolveSlot(offset))).* = sdk_key;
        }
        @as(**ManagedString, @ptrFromInt(self.address(.crypto_string))).* = self.managedString(crypto_str);
    }

    fn disableCameraDitherFor(self: GameAssembly, offsets: []const usize) bool {
        if (offsets.len == 0) return false;
        const replacement = self.managedString(dither_replacement);
        for (offsets) |offset| {
            @as(**ManagedString, @ptrFromInt(self.resolveSlot(offset))).* = replacement;
        }
        return true;
    }

    fn disableCameraDither(self: GameAssembly) bool {
        return self.disableCameraDitherFor(profile.dither_alpha_strings);
    }

    fn setServerRsaKey(self: GameAssembly, server_key_xml: [:0]const u8) !void {
        const create: *const fn () callconv(.c) ?*anyopaque = @ptrFromInt(self.address(.rsa_create));
        const from_xml: *const fn (*anyopaque, *ManagedString) callconv(.c) void = @ptrFromInt(self.address(.rsa_from_xml));
        const statics = @as(*?*anyopaque, @ptrFromInt(self.address(.statics))).* orelse return error.StaticsNotReady;
        const rsa = create() orelse return error.RsaCreationFailed;
        from_xml(rsa, self.managedString(server_key_xml));
        @as(**anyopaque, @ptrFromInt(@intFromPtr(statics) + profile.server_rsa_field)).* = rsa;
    }
};

fn beginOnce(state: *std.atomic.Value(u8)) bool {
    while (true) {
        if (state.cmpxchgWeak(0, 1, .acq_rel, .acquire)) |cur| {
            if (cur == 2) return false;
            win32.kernel32.Sleep(1);
        } else {
            return true;
        }
    }
}

fn startupGate() callconv(.c) bool {
    if (!beginOnce(&startup_gate_state)) return false;
    var diag: Diagnostics = .{ .stage = "install connection hooks" };
    installConnectionPatches(&diag) catch |err| fatalAt(&diag, err);
    startup_gate_state.store(2, .release);
    return false;
}

fn installConnectionPatches(diag: *Diagnostics) !void {
    diag.at("install connection hooks");
    login_hook = try patch.Hook.install(game_assembly.address(.set_login_json), @intFromPtr(&setLoginJson), &diag.win32);
    _ = try patch.Hook.install(game_assembly.address(.load_sdk_file), @intFromPtr(&loadSdkFile), &diag.win32);
    const device_entry = game_assembly.address(.device_fp);
    device_original = @ptrCast(try patch.prepareDeviceFpOriginal(device_entry, profile.device_fp_prefix, &diag.win32));
    _ = try patch.Hook.install(device_entry, @intFromPtr(&deviceFingerprint), &diag.win32);
    diag.at("apply paired public parameters");
    game_assembly.applyPublicParameters(sdk_public_key, crypto_string);
    diag.at("disable camera character dither");
    if (game_assembly.disableCameraDither()) {
        logInfo("camera character dither disabled ({d} shader property slots)", .{profile.dither_alpha_strings.len});
    } else {
        logInfo("warn: optional camera character dither offsets absent; skipped", .{});
    }
    diag.at("set server rsa key");
    try game_assembly.setServerRsaKey(server_public_key);
    // Future calls keep the fixed false result without reinstalling hooks over
    // their own bytes. Only this known startup gate is replaced (`xor eax, eax; ret`).
    diag.at("patch startup gate");
    try patch.write(game_assembly.address(.startup_gate), &.{ 0x31, 0xc0, 0xc3 }, &diag.win32);
    logInfo("connection hooks installed; waiting for login settings", .{});
}

fn setLoginJson(_: ?*const ManagedString) callconv(.c) void {
    if (!beginOnce(&set_login_json_state)) return;
    var diag: Diagnostics = .{ .stage = "apply local dispatch settings" };
    login_hook.restore(&diag.win32) catch |err| fatalAt(&diag, err);
    game_assembly.setLoginSettingByJson(profile.login_json);
    // Short-circuit future calls (`ret`) so dispatch settings stay local.
    patch.write(login_hook.address, &.{0xc3}, &diag.win32) catch |err| fatalAt(&diag, err);
    logInfo("dispatch applied=http://127.0.0.1:12401/query_dispatch; connection adaptation ready (not login success)", .{});
    const event = ready_event.swap(null, .acq_rel) orelse fatalAt(&diag, error.ReadyEventMissing);
    defer win32.closeHandle(event);
    if (win32.kernel32.SetEvent(event) == .FALSE) fatalAt(&diag, diag.fail());
    set_login_json_state.store(2, .release);
}

fn formatSdkPathPreview(out: *[256]u8, utf16: []const u16) []const u8 {
    const max_units = 64;
    const truncated = utf16.len > max_units;
    const prefix = utf16[0..@min(utf16.len, max_units)];
    // Up to 64 UTF-16 code units produce at most 192 UTF-8 bytes plus "...".
    const written = std.fmt.bufPrint(out, "{f}", .{std.unicode.fmtUtf16Le(prefix)}) catch return "<invalid-path>";
    for (written) |*byte| {
        if (byte.* < 0x20 or byte.* == 0x7f) byte.* = '?';
    }
    var len = written.len;
    if (truncated and len + 3 <= out.len) {
        @memcpy(out[len..][0..3], "...");
        len += 3;
    }
    return out[0..len];
}

fn loadSdkFile(_: *anyopaque, path: ?*const ManagedString) callconv(.c) *ManagedString {
    const value = path orelse {
        logInfo("SDK LoadFileDelegate received null path; fixed-profile empty result", .{});
        return ManagedString.from("");
    };
    if (std.mem.eql(u16, value.slice(), W("Config/server_pc.json"))) {
        logInfo("SDK local server_pc.json supplied", .{});
        return ManagedString.from(sdk_config);
    }
    // Log a bounded path preview (never file contents) so unexpected SDK requests stay observable.
    var preview_buf: [256]u8 = undefined;
    const preview = formatSdkPathPreview(&preview_buf, value.slice());
    logInfo("SDK LoadFileDelegate requested path=\"{s}\"; fixed-profile empty result", .{preview});
    return ManagedString.from("");
}

fn deviceFingerprint(instance: *anyopaque, method: ?*const anyopaque) callconv(.c) *ManagedString {
    var diag: Diagnostics = .{ .stage = "refresh server public key" };
    game_assembly.setServerRsaKey(server_public_key) catch |err| fatalAt(&diag, err);
    logInfo("server public key refreshed for SDK device query", .{});
    return device_original(instance, method);
}

test "GameAssembly computes typed offsets and variable-length SDK key slots" {
    const sample: GameAssembly = .{ .base = 0x1000_0000 };
    try std.testing.expectEqual(0x1000_0000 + profile.startup_gate, sample.address(.startup_gate));
    try std.testing.expectEqual(0x1000_0000 + profile.statics, sample.address(.statics));
    try std.testing.expectEqual(@as(usize, 5), profile.sdk_keys.len);
    for (profile.sdk_keys) |offset| {
        try std.testing.expectEqual(0x1000_0000 + offset, sample.resolveSlot(offset));
    }
    const three_slots: []const usize = &.{ 0x1000, 0x1008, 0x1010 };
    for (three_slots) |offset| {
        try std.testing.expectEqual(0x1000_0000 + offset, sample.resolveSlot(offset));
    }
}

test "GameAssembly optional dither alpha string slots skip cleanly when empty" {
    const sample: GameAssembly = .{ .base = 0x1000_0000 };
    try std.testing.expectEqual(@as(usize, 2), profile.dither_alpha_strings.len);
    try std.testing.expectEqual(@as(usize, 8), profile.dither_alpha_strings[1] - profile.dither_alpha_strings[0]);
    for (profile.dither_alpha_strings) |offset| {
        try std.testing.expectEqual(0x1000_0000 + offset, sample.resolveSlot(offset));
    }
    try std.testing.expect(!sample.disableCameraDitherFor(&.{}));
    try std.testing.expectEqualStrings("InvalidProperty", dither_replacement);
}

test "Diagnostics.at clears stale Win32 error codes" {
    var diag: Diagnostics = .{ .stage = "old", .win32 = .{ .code = 5 } };
    diag.at("next");
    try std.testing.expectEqualStrings("next", diag.stage);
    try std.testing.expectEqual(0, diag.win32.code);
}

test "formatSdkPathPreview formats UTF-16LE safely, sanitizes controls and truncates long paths" {
    var buf: [256]u8 = undefined;
    try std.testing.expectEqualStrings("Config/other.json", formatSdkPathPreview(&buf, W("Config/other.json")));
    try std.testing.expectEqualStrings("配置/测试.json", formatSdkPathPreview(&buf, W("配置/测试.json")));
    const with_control = [_]u16{ 'a', '\r', '\n', '\t', 0x7f, 'b' };
    try std.testing.expectEqualStrings("a????b", formatSdkPathPreview(&buf, &with_control));
    const unpaired = [_]u16{ 'x', 0xD800, 'y' };
    try std.testing.expectEqualStrings("x\xef\xbf\xbdy", formatSdkPathPreview(&buf, &unpaired));
    var long: [80]u16 = @splat('p');
    const preview = formatSdkPathPreview(&buf, &long);
    try std.testing.expectEqual(67, preview.len);
    try std.testing.expect(std.mem.endsWith(u8, preview, "..."));
}

test "built-in default client parameters satisfy all Corona validators" {
    const a = std.testing.allocator;
    try parameters.validateSdk(a, defaults.server_pc_json);
    try parameters.validatePublicKey(a, defaults.sdk_public_key_xml);
    try parameters.validatePublicKey(a, defaults.server_public_key_xml);
    try parameters.validateText(defaults.crypto_string);
    try parameters.validateCryptoString(defaults.crypto_string);
}

test "readParameter falls back to built-in defaults when eous/ is absent, prefers disk overrides, and rejects invalid overrides" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(dir);
    const dir_w = try std.unicode.utf8ToUtf16LeAlloc(a, dir);
    defer a.free(dir_w);

    var scratch = std.heap.ArenaAllocator.init(a);
    defer scratch.deinit();
    const path_buffer = try scratch.allocator().alloc(u16, 32768);
    var diag: Diagnostics = .{};
    const fallback = try readParameter(a, scratch.allocator(), dir_w, path_buffer, "crypto-string.txt", defaults.crypto_string, &diag);
    defer a.free(fallback.value);
    try std.testing.expect(!fallback.from_disk);
    try std.testing.expectEqualStrings(defaults.crypto_string, fallback.value);

    try tmp.dir.createDirPath(io, "eous");
    const custom_crypto: [76]u8 = @splat('Z');
    try tmp.dir.writeFile(io, .{ .sub_path = "eous/crypto-string.txt", .data = &custom_crypto });
    const override = try readParameter(a, scratch.allocator(), dir_w, path_buffer, "crypto-string.txt", defaults.crypto_string, &diag);
    defer a.free(override.value);
    try std.testing.expect(override.from_disk);
    try std.testing.expectEqualStrings(&custom_crypto, override.value);

    try tmp.dir.writeFile(io, .{ .sub_path = "eous/crypto-string.txt", .data = "" });
    try std.testing.expectError(error.InvalidParameterSize, readParameter(a, scratch.allocator(), dir_w, path_buffer, "crypto-string.txt", defaults.crypto_string, &diag));

    // Oversized parameter file (> max_file_bytes) is rejected.
    const over = try a.alloc(u8, @intCast(parameters.max_file_bytes + 1));
    defer a.free(over);
    @memset(over, 'A');
    try tmp.dir.writeFile(io, .{ .sub_path = "eous/crypto-string.txt", .data = over });
    try std.testing.expectError(error.InvalidParameterSize, readParameter(a, scratch.allocator(), dir_w, path_buffer, "crypto-string.txt", defaults.crypto_string, &diag));

    // Embedded NUL and non-ASCII bytes are rejected.
    try tmp.dir.writeFile(io, .{ .sub_path = "eous/crypto-string.txt", .data = "abc\x00def" });
    try std.testing.expectError(error.InvalidParameterText, readParameter(a, scratch.allocator(), dir_w, path_buffer, "crypto-string.txt", defaults.crypto_string, &diag));
    try tmp.dir.writeFile(io, .{ .sub_path = "eous/crypto-string.txt", .data = "abc\xffdef" });
    try std.testing.expectError(error.InvalidParameterText, readParameter(a, scratch.allocator(), dir_w, path_buffer, "crypto-string.txt", defaults.crypto_string, &diag));

    // A directory at the override path fails with WindowsApiFailed instead of falling back to defaults.
    try tmp.dir.createDirPath(io, "eous/server_pc.json");
    try std.testing.expectError(error.WindowsApiFailed, readParameter(a, scratch.allocator(), dir_w, path_buffer, "server_pc.json", defaults.server_pc_json, &diag));
    try std.testing.expect(diag.win32.code != 0);
}

test "beginOnce runs exactly once and ManagedString.slice guards negative or oversized lengths" {
    var gate = std.atomic.Value(u8).init(0);
    try std.testing.expect(beginOnce(&gate));
    gate.store(2, .release);
    try std.testing.expect(!beginOnce(&gate));

    const FakeManagedString = extern struct {
        header: [16]u8 = @splat(0),
        length: i32,
        chars: [4100]u16 = @splat('A'),
    };
    var negative: FakeManagedString = .{ .length = -5 };
    const neg_ptr: *const ManagedString = @ptrCast(&negative);
    try std.testing.expectEqual(@as(usize, 0), neg_ptr.slice().len);

    var normal: FakeManagedString = .{ .length = 3 };
    normal.chars[0] = 'x';
    normal.chars[1] = 'y';
    normal.chars[2] = 'z';
    const norm_ptr: *const ManagedString = @ptrCast(&normal);
    try std.testing.expectEqualSlices(u16, &.{ 'x', 'y', 'z' }, norm_ptr.slice());

    var huge: FakeManagedString = .{ .length = 4099 };
    const huge_ptr: *const ManagedString = @ptrCast(&huge);
    try std.testing.expectEqual(ManagedString.max_slice_units, huge_ptr.slice().len);
}
