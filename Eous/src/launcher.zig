const std = @import("std");
const validate = @import("validate.zig");
const profile = @import("profile.zig");
const win32 = @import("win32.zig");
const W = std.unicode.utf8ToUtf16LeStringLiteral;

const Context = struct {
    allocator: std.mem.Allocator,
    log_file: ?win32.HANDLE = null,
    stage: []const u8 = "Parse arguments",
    target: []const u8 = "Eous",
    status: win32.Status = .{},

    fn at(self: *Context, stage: []const u8, target: []const u8) void {
        self.stage = stage;
        self.target = target;
        self.status.clear();
    }

    fn failed(self: *Context) error{WindowsApiFailed} {
        return self.status.fail(error.WindowsApiFailed);
    }

    fn log(self: *Context, comptime format: []const u8, args: anytype) !void {
        const message = try self.allocator.print(format ++ "\r\n", args);
        defer self.allocator.free(message);
        std.debug.print("{s}", .{message});
        if (self.log_file) |file| {
            var count: u32 = 0;
            if (win32.kernel32.WriteFile(file, message.ptr, @intCast(message.len), &count, null) == .FALSE) return self.failed();
            if (count != message.len) return error.LogWriteIncomplete;
        }
    }
};

fn ownsVisibleConsole() bool {
    const window = win32.kernel32.GetConsoleWindow() orelse return false;
    if (!win32.user32.IsWindowVisible(window).toBool()) return false;
    var process_ids: [2]u32 = undefined;
    return win32.kernel32.GetConsoleProcessList(&process_ids, process_ids.len) == 1;
}

pub fn main(init: std.process.Init) u8 {
    // Diagnostics include UTF-8 filenames. The calling shell shares this console.
    const previous_cp = if (std.Io.File.stderr().isTty(init.io) catch false) win32.kernel32.GetConsoleOutputCP() else 0;
    const changed_cp = previous_cp != 0 and previous_cp != win32.CP_UTF8 and win32.kernel32.SetConsoleOutputCP(win32.CP_UTF8).toBool();
    defer if (changed_cp) {
        _ = win32.kernel32.SetConsoleOutputCP(previous_cp);
    };
    var context: Context = .{ .allocator = init.arena.allocator() };
    var interactive = false;
    defer if (context.log_file) |file| win32.closeHandle(file);
    return run(init, &context, &interactive) catch |err| {
        const code = context.status.code;
        context.log("Failed at {s}. Target: {s}. Error: {s} (Win32 {d}). See Eous.log in the client folder.", .{ context.stage, context.target, @errorName(err), code }) catch |log_error| {
            std.debug.print("Could not write the diagnostic log: {s} (Win32 {d}).\n", .{ @errorName(log_error), context.status.code });
        };
        if (interactive and err != error.ElevationCancelled) {
            _ = win32.user32.MessageBoxW(
                null,
                W("Eous could not finish launching the game.\nSee Eous.log in the client folder for the failed step and error."),
                W("Eous"),
                win32.MB_ICONERROR,
            );
        }
        return 1;
    };
}

pub fn joinPath(allocator: std.mem.Allocator, dir: []const u8, rel: []const u8) std.mem.Allocator.Error![]u8 {
    return std.fs.path.join(allocator, &.{ dir, rel });
}

fn run(init: std.process.Init, context: *Context, interactive: *bool) !u8 {
    const allocator = context.allocator;
    const args = try init.minimal.args.toSlice(allocator);
    const command = validate.parseArgs(args[1..]) catch {
        std.debug.print("Invalid Eous arguments. Use --help for usage.\n", .{});
        return 1;
    };
    interactive.* = command.allow_dialog and ownsVisibleConsole();
    if (command.mode == .help) {
        var buffer: [512]u8 = undefined;
        var output = std.Io.File.stdout().writerStreaming(init.io, &buffer);
        try output.interface.writeAll(validate.help_text);
        try output.interface.flush();
        return 0;
    }

    context.at("Locate launcher folder", "Eous.exe");
    const self_path = try allocator.alloc(u16, 32768);
    defer allocator.free(self_path);
    const count = win32.kernel32.GetModuleFileNameW(null, self_path.ptr, @intCast(self_path.len));
    if (count == 0) return context.failed();
    if (count == self_path.len) return error.PathTooLong;
    const utf8_path = try std.unicode.utf16LeToUtf8Alloc(allocator, self_path[0..count]);
    const directory = std.fs.path.dirname(utf8_path) orelse return error.NoExecutableDirectory;
    const log_path = try joinPath(allocator, directory, "Eous.log");
    const log_wide = try std.unicode.utf8ToUtf16LeAllocZ(allocator, log_path);
    context.at("Open log file", log_path);
    const log_file = win32.kernel32.CreateFileW(
        log_wide,
        win32.FILE_APPEND_DATA,
        win32.FILE_SHARE_READ | win32.FILE_SHARE_WRITE,
        null,
        win32.OPEN_ALWAYS,
        win32.FILE_ATTRIBUTE_NORMAL,
        null,
    );
    if (log_file == win32.INVALID_HANDLE_VALUE) return context.failed();
    context.log_file = log_file;
    try context.log("\nEous / " ++ validate.supported_version ++ ": {s}", .{if (command.mode == .check) "check" else "launch"});
    if (command.mode == .check) {
        context.at("Check game version (expected " ++ validate.supported_version ++ ")", "version_info");
        var dir = try std.Io.Dir.cwd().openDir(init.io, directory, .{});
        defer dir.close(init.io);
        try validate.checkVersionMarker(init.io, dir);
    }

    const FileSpec = struct { []const u8, validate.FileCheck };
    const files = [_]FileSpec{
        .{ "ZenlessZoneZeroBeta.exe", .{ .sha256 = validate.client_sha256 } },
        .{ "GameAssembly.dll", .{ .sha256 = validate.assembly_sha256 } },
        .{ "Corona.dll", .non_empty_binary },
    };
    for (files) |entry| {
        const path = try joinPath(allocator, directory, entry[0]);
        const wide = try std.unicode.utf8ToUtf16LeAllocZ(allocator, path);
        context.at("Validate file", path);
        try validate.verifyFile(wide, entry[1], &context.status);
    }
    const OverrideSpec = struct { []const u8, validate.ParameterKind };
    for ([_]OverrideSpec{
        .{ "eous\\server_pc.json", .sdk_json },
        .{ "eous\\sdk_public_key.xml", .public_key },
        .{ "eous\\server_public_key.xml", .public_key },
        .{ "eous\\crypto-string.txt", .crypto_string },
    }) |entry| {
        const path = try joinPath(allocator, directory, entry[0]);
        const wide = try std.unicode.utf8ToUtf16LeAllocZ(allocator, path);
        context.at("Validate optional override", path);
        _ = try validate.verifyOptionalParameter(allocator, wide, entry[1], &context.status);
    }
    const corona = try joinPath(allocator, directory, "Corona.dll");
    const corona_w = try std.unicode.utf8ToUtf16LeAllocZ(allocator, corona);
    context.at("Check Corona version and exports", corona);
    const initialize_rva = try inspectCorona(context, corona_w);
    if (command.mode == .check) {
        try context.log("File verification passed (" ++ profile.version ++ ").", .{});
        return 0;
    }
    try context.log("File verification passed (" ++ profile.version ++ "). Launching game client.", .{});

    const client = try joinPath(allocator, directory, "ZenlessZoneZeroBeta.exe");
    launch(context, directory, client, corona, initialize_rva) catch |err| {
        if (err != error.ClientRequiresElevation) return err;
        return restartElevated(context, utf8_path, directory, interactive.*);
    };
    return 0;
}

fn samePath(a: []const u16, b: []const u16) bool {
    return win32.kernel32.CompareStringOrdinal(a.ptr, @intCast(a.len), b.ptr, @intCast(b.len), .TRUE) == win32.CSTR_EQUAL;
}

fn moduleAtPath(context: *Context, pid: u32, path: []const u16) !win32.ModuleEntry {
    // Retry briefly when Windows reports ERROR_BAD_LENGTH while loader structures settle.
    const max_attempts = 16;
    const snapshot = blk: {
        var attempt: usize = 0;
        while (true) : (attempt += 1) {
            const handle = win32.kernel32.CreateToolhelp32Snapshot(win32.TH32CS_SNAPMODULE | win32.TH32CS_SNAPMODULE32, pid);
            if (handle != win32.INVALID_HANDLE_VALUE) break :blk handle;
            const err = win32.getLastError();
            if ((err != .BAD_LENGTH and err != .PARTIAL_COPY) or attempt + 1 >= max_attempts) {
                return context.status.failWith(error.WindowsApiFailed, @backingInt(err));
            }
            win32.kernel32.Sleep(10);
        }
    };
    defer win32.closeHandle(snapshot);
    var entry: win32.ModuleEntry = std.mem.zeroes(win32.ModuleEntry);
    entry.size = @sizeOf(win32.ModuleEntry);
    if (win32.kernel32.Module32FirstW(snapshot, &entry) == .FALSE) {
        if (win32.getLastError() == .NO_MORE_FILES) return error.LoadedModuleNotFound;
        return context.failed();
    }
    while (true) {
        if (samePath(std.mem.sliceTo(&entry.path, 0), path)) return entry;
        if (win32.kernel32.Module32NextW(snapshot, &entry) == .FALSE) {
            const last = win32.getLastError();
            if (last != .NO_MORE_FILES) {
                return context.status.failWith(error.WindowsApiFailed, @backingInt(last));
            }
            return error.LoadedModuleNotFound;
        }
    }
}

fn callRemote(context: *Context, process: win32.HANDLE, start: win32.ThreadStart, parameter: ?*anyopaque) !u32 {
    const thread = win32.kernel32.CreateRemoteThread(process, null, 0, start, parameter, 0, null) orelse return context.failed();
    defer win32.closeHandle(thread);
    const handles = [_]win32.HANDLE{ process, thread };
    switch (win32.kernel32.WaitForMultipleObjects(handles.len, &handles, .FALSE, 30_000)) {
        win32.WAIT_OBJECT_0 => return error.ClientExitedDuringInitialization,
        win32.WAIT_OBJECT_0 + 1 => {},
        win32.WAIT_TIMEOUT => return error.RemoteThreadTimeout,
        win32.WAIT_FAILED => return context.failed(),
        else => return error.UnexpectedWaitResult,
    }
    var result: u32 = 0;
    if (win32.kernel32.GetExitCodeThread(thread, &result) == .FALSE) return context.failed();
    return result;
}

fn isElevated(context: *Context) !bool {
    var token: win32.HANDLE = undefined;
    if (win32.advapi32.OpenProcessToken(win32.kernel32.GetCurrentProcess(), win32.TOKEN_QUERY, &token) == .FALSE) {
        return context.failed();
    }
    defer win32.closeHandle(token);
    var elevated: u32 = 0;
    var size: u32 = 0;
    if (win32.advapi32.GetTokenInformation(token, win32.TOKEN_ELEVATION_CLASS, &elevated, @sizeOf(u32), &size) == .FALSE) {
        return context.failed();
    }
    return elevated != 0;
}

fn notifyBridgePid(child: win32.HANDLE) void {
    const stdout = win32.kernel32.GetStdHandle(win32.STD_OUTPUT_HANDLE) orelse return;
    if (stdout == win32.INVALID_HANDLE_VALUE) return;
    if (win32.kernel32.GetFileType(stdout) != win32.FILE_TYPE_PIPE) return;
    const pid = win32.kernel32.GetProcessId(child);
    if (pid == 0) return;
    var buf: [48]u8 = undefined;
    const line = std.fmt.bufPrint(&buf, "PYROIS_BRIDGE_PID={d}\n", .{pid}) catch return;
    var written: u32 = 0;
    _ = win32.kernel32.WriteFile(stdout, line.ptr, @intCast(line.len), &written, null);
}

fn restartElevated(context: *Context, executable: []const u8, directory: []const u8, allow_dialog: bool) !u8 {
    context.at("Check client elevation requirement", executable);
    if (try isElevated(context)) {
        return context.status.failWith(error.ClientRequiresElevation, @backingInt(win32.Win32Error.ELEVATION_REQUIRED));
    }
    try context.log("The client requires administrator privileges (Win32 740). Windows will ask for permission. Cancel to stop this launch.", .{});
    const executable_w = try std.unicode.utf8ToUtf16LeAllocZ(context.allocator, executable);
    const directory_w = try std.unicode.utf8ToUtf16LeAllocZ(context.allocator, directory);
    context.at("Initialize Windows Shell", executable);
    const com_result = win32.ole32.CoInitializeEx(null, win32.COINIT_APARTMENTTHREADED | win32.COINIT_DISABLE_OLE1DDE);
    if (com_result < 0 and com_result != win32.RPC_E_CHANGED_MODE) {
        try context.log("Could not initialize Windows Shell COM (HRESULT 0x{x}).", .{@as(u32, @bitCast(com_result))});
        return error.ShellInitializationFailed;
    }
    defer if (com_result >= 0) win32.ole32.CoUninitialize();
    var request = std.mem.zeroes(win32.ShellExecuteInfo);
    request.size = @sizeOf(win32.ShellExecuteInfo);
    // Retain the child handle; finish Shell work before returning; own errors.
    request.mask = win32.SEE_MASK_NOCLOSEPROCESS | win32.SEE_MASK_NOASYNC | win32.SEE_MASK_FLAG_NO_UI;
    request.verb = W("runas");
    request.file = executable_w;
    request.parameters = if (allow_dialog) null else W("--no-dialog");
    request.directory = directory_w;
    request.show = win32.SW_SHOWNORMAL;
    context.at("Request elevated Eous", executable);
    if (win32.shell32.ShellExecuteExW(&request) == .FALSE) {
        const err = context.failed();
        if (context.status.code == @backingInt(win32.Win32Error.CANCELLED)) {
            try context.log("Elevation cancelled. No game process was created.", .{});
            return error.ElevationCancelled;
        }
        return err;
    }
    const child = request.process orelse return error.ElevatedProcessHandleMissing;
    defer win32.closeHandle(child);
    notifyBridgePid(child);
    try context.log("Elevated Eous started. Waiting for its launch result.", .{});
    context.at("Wait for elevated Eous", executable);
    if (win32.kernel32.WaitForSingleObject(child, win32.INFINITE) != win32.WAIT_OBJECT_0) return context.failed();
    var result: u32 = 0;
    if (win32.kernel32.GetExitCodeProcess(child, &result) == .FALSE) return context.failed();
    try context.log("Elevated Eous exited with code {d}. See the logs in the client folder.", .{result});
    return if (result == 0) 0 else 1;
}

fn createSuspended(context: *Context, directory: [:0]const u16, client: [:0]const u16, command: [:0]u16) !win32.PROCESS_INFORMATION {
    var startup = std.mem.zeroes(win32.STARTUPINFOW);
    startup.cb = @sizeOf(win32.STARTUPINFOW);
    var process: win32.PROCESS_INFORMATION = undefined;
    if (win32.os.kernel32.CreateProcessW(client, command, null, null, .FALSE, .{ .create_suspended = true }, null, directory, &startup, &process) == .FALSE) {
        const err = context.failed();
        if (context.status.code == @backingInt(win32.Win32Error.ELEVATION_REQUIRED)) return error.ClientRequiresElevation;
        return err;
    }
    return process;
}

test "manifest requiring administrator maps actual CreateProcess 740 to elevation request" {
    const allocator = std.testing.allocator;
    var context: Context = .{ .allocator = allocator };
    if (try isElevated(&context)) return error.SkipZigTest;
    const path = @import("test_paths").admin_fixture;
    const client = try std.unicode.utf8ToUtf16LeAllocZ(allocator, path);
    defer allocator.free(client);
    const directory = try std.unicode.utf8ToUtf16LeAllocZ(allocator, std.fs.path.dirname(path).?);
    defer allocator.free(directory);
    const command_utf8 = try allocator.print("\"{s}\"", .{path});
    defer allocator.free(command_utf8);
    const command = try std.unicode.utf8ToUtf16LeAllocZ(allocator, command_utf8);
    defer allocator.free(command);
    const result = createSuspended(&context, directory, client, command);
    if (result) |unexpected| {
        _ = win32.kernel32.TerminateProcess(unexpected.hProcess, 1);
        win32.closeHandle(unexpected.hThread);
        win32.closeHandle(unexpected.hProcess);
    } else |_| {}
    try std.testing.expectError(error.ClientRequiresElevation, result);
    try std.testing.expectEqual(@backingInt(win32.Win32Error.ELEVATION_REQUIRED), context.status.code);
}

fn inspectCorona(context: *Context, path: [:0]const u16) !usize {
    // Inspect exports without running DllMain or CoronaInitialize in Eous.
    const local_corona = win32.kernel32.LoadLibraryExW(path, null, win32.DONT_RESOLVE_DLL_REFERENCES) orelse return context.failed();
    defer _ = win32.kernel32.FreeLibrary(local_corona);
    const flags = win32.GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS | win32.GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT;
    const version = win32.kernel32.GetProcAddress(local_corona, "CoronaClientVersion") orelse return error.CoronaVersionMismatch;
    var export_owner: win32.HANDLE = undefined;
    if (win32.kernel32.GetModuleHandleExW(flags, version, &export_owner) == .FALSE) return context.failed();
    if (export_owner != local_corona) return error.CoronaVersionMismatch;
    if (std.mem.readInt(u32, @as(*const [4]u8, @ptrCast(version)), .little) != profile.client_version) return error.CoronaVersionMismatch;
    const initialize = win32.kernel32.GetProcAddress(local_corona, "CoronaInitialize") orelse return context.failed();
    if (win32.kernel32.GetModuleHandleExW(flags, initialize, &export_owner) == .FALSE) return context.failed();
    if (export_owner != local_corona) return error.ForwardedInitializationExport;
    const local_base = @intFromPtr(local_corona);
    const initialize_address = @intFromPtr(initialize);
    if (initialize_address < local_base) return error.InvalidInitializationExport;
    return initialize_address - local_base;
}

test "current Corona exports its matching version without initializing the game" {
    const allocator = std.testing.allocator;
    var context: Context = .{ .allocator = allocator };
    const path = try std.unicode.utf8ToUtf16LeAllocZ(allocator, @import("test_paths").corona);
    defer allocator.free(path);
    try std.testing.expect(try inspectCorona(&context, path) > 0);
    const previous = try std.unicode.utf8ToUtf16LeAllocZ(allocator, @import("test_paths").previous_corona);
    defer allocator.free(previous);
    try std.testing.expectError(error.CoronaVersionMismatch, inspectCorona(&context, previous));
}

fn launch(context: *Context, directory: []const u8, client: []const u8, corona: []const u8, initialize_rva: usize) !void {
    const allocator = context.allocator;
    const directory_w = try std.unicode.utf8ToUtf16LeAllocZ(allocator, directory);
    const client_w = try std.unicode.utf8ToUtf16LeAllocZ(allocator, client);
    const corona_w = try std.unicode.utf8ToUtf16LeAllocZ(allocator, corona);
    const command = try allocator.print("\"{s}\"", .{client});
    const command_w = try std.unicode.utf8ToUtf16LeAllocZ(allocator, command);

    context.at("Create suspended client", client);
    const process = try createSuspended(context, directory_w, client_w, command_w);
    var ready = false;
    defer {
        // Terminate child process on failure or timeout (OS reclaims remote allocation).
        if (!ready) {
            const saved_code = context.status.code;
            defer context.status.code = saved_code;
            if (win32.kernel32.TerminateProcess(process.hProcess, 1) == .FALSE) {
                const cleanup_error = win32.lastErrorCode();
                if (win32.kernel32.WaitForSingleObject(process.hProcess, 0) != win32.WAIT_OBJECT_0) {
                    context.log("Could not stop the client started by Eous (PID {d}, Win32 {d}). Close this process manually.", .{ process.dwProcessId, cleanup_error }) catch |err| std.debug.print("Could not log cleanup: {s}.\n", .{@errorName(err)});
                }
            } else if (win32.kernel32.WaitForSingleObject(process.hProcess, 5000) != win32.WAIT_OBJECT_0) {
                context.log("Could not confirm cleanup for PID {d}. Check whether this client is still running.", .{process.dwProcessId}) catch |err| std.debug.print("Could not log cleanup: {s}.\n", .{@errorName(err)});
            }
        }
        win32.closeHandle(process.hThread);
        win32.closeHandle(process.hProcess);
    }
    try context.log("Suspended client created (PID {d}): {s}", .{ process.dwProcessId, client });

    context.at("Create patch readiness event", corona);
    const event_name = try allocator.print("Local\\Pyrois.Corona.ready.{d}", .{process.dwProcessId});
    const event_w = try std.unicode.utf8ToUtf16LeAllocZ(allocator, event_name);
    const event = win32.kernel32.CreateEventW(null, .FALSE, .FALSE, event_w) orelse return context.failed();
    defer win32.closeHandle(event);
    if (win32.kernel32.ResetEvent(event) == .FALSE) return context.failed();

    context.at("Load Corona.dll", corona);
    const remote_bytes = (corona_w.len + 1) * @sizeOf(u16);
    const remote = win32.kernel32.VirtualAllocEx(
        process.hProcess,
        null,
        remote_bytes,
        .{ .COMMIT = true, .RESERVE = true },
        .{ .READWRITE = true },
    ) orelse return context.failed();
    var written: usize = 0;
    if (win32.kernel32.WriteProcessMemory(process.hProcess, remote, corona_w.ptr, remote_bytes, &written) == .FALSE) return context.failed();
    if (written != remote_bytes) return error.RemoteWriteIncomplete;
    const kernel = win32.kernel32.GetModuleHandleW(W("kernel32.dll")) orelse return context.failed();
    const load_library = win32.kernel32.GetProcAddress(kernel, "LoadLibraryW") orelse return context.failed();
    // Use the standard same-bitness Windows system-DLL loading entry point.
    // A suspended process cannot yet provide a usable Toolhelp loader snapshot.
    // The result of this thread is only DWORD-sized, never an x64 HMODULE.
    _ = try callRemote(context, process.hProcess, @ptrCast(load_library), remote);
    if (win32.kernel32.VirtualFreeEx(process.hProcess, remote, 0, .{ .RELEASE = true }) == .FALSE) return context.failed();
    const loaded = try moduleAtPath(context, process.dwProcessId, corona_w);
    if (initialize_rva >= loaded.image_size) return error.InvalidInitializationExport;
    try context.log("Corona module verified (PID {d}, base 0x{x}): {s}", .{ process.dwProcessId, @intFromPtr(loaded.base), corona });

    context.at("Initialize Corona", corona);
    const result = try callRemote(context, process.hProcess, @ptrFromInt(@intFromPtr(loaded.base) + initialize_rva), null);
    if (result != 0) {
        try context.log("CoronaInitialize returned error {d}. See Corona.log for details.", .{result});
        return error.CoronaInitializationFailed;
    }
    try context.log("Corona initialization returned 0. Waiting for connection setup after the client resumes.", .{});
    context.at("Resume client main thread", client);
    if (win32.kernel32.ResumeThread(process.hThread) == win32.RESUME_THREAD_FAILED) return context.failed();

    context.at("Wait up to 90 seconds for connection setup", corona);
    const handles = [_]win32.HANDLE{ process.hProcess, event };
    switch (win32.kernel32.WaitForMultipleObjects(handles.len, &handles, .FALSE, 90_000)) {
        win32.WAIT_OBJECT_0 => {
            var exit_code: u32 = 0;
            if (win32.kernel32.GetExitCodeProcess(process.hProcess, &exit_code) == .FALSE) return context.failed();
            try context.log("Client exited before setup completed (PID {d}, exit code {d}).", .{ process.dwProcessId, exit_code });
            return error.ClientExitedBeforeReady;
        },
        win32.WAIT_OBJECT_0 + 1 => {},
        win32.WAIT_TIMEOUT => return error.CoronaReadyTimeout,
        win32.WAIT_FAILED => return context.failed(),
        else => return error.UnexpectedWaitResult,
    }
    ready = true;
    try context.log("Corona bridge ready (PID {d}).", .{process.dwProcessId});
}
