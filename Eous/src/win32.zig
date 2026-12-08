const std = @import("std");
pub const os = std.os.windows;

pub const HANDLE = os.HANDLE;
pub const BOOL = os.BOOL;
pub const PAGE = os.PAGE;
pub const MEM = os.MEM;
pub const Win32Error = os.Win32Error;
pub const NTSTATUS = os.NTSTATUS;
pub const INVALID_HANDLE_VALUE = os.INVALID_HANDLE_VALUE;
pub const STARTUPINFOW = os.STARTUPINFOW;
pub const PROCESS_INFORMATION = os.PROCESS.INFORMATION;
pub const closeHandle = os.CloseHandle;
pub const getLastError = os.GetLastError;

pub fn lastErrorCode() u32 {
    return @backingInt(os.GetLastError());
}

/// Caller-owned diagnostic Windows status captured at the failing Win32 boundary.
pub const Status = struct {
    code: u32 = 0,

    pub fn clear(self: *Status) void {
        self.code = 0;
    }

    pub fn captureLastError(self: *Status) void {
        self.code = lastErrorCode();
    }

    pub fn fail(self: *Status, comptime err: anytype) @TypeOf(err) {
        self.captureLastError();
        return err;
    }

    pub fn failWith(self: *Status, comptime err: anytype, code: u32) @TypeOf(err) {
        self.code = code;
        return err;
    }
};

// File access, sharing, disposition and attribute flags.
pub const GENERIC_READ: u32 = 0x80000000;
pub const FILE_APPEND_DATA: u32 = 0x00000004;
pub const FILE_SHARE_READ: u32 = 0x00000001;
pub const FILE_SHARE_WRITE: u32 = 0x00000002;
pub const OPEN_EXISTING: u32 = 3;
pub const OPEN_ALWAYS: u32 = 4;
pub const FILE_ATTRIBUTE_NORMAL: u32 = 0x00000080;
pub const FILE_FLAG_SEQUENTIAL_SCAN: u32 = 0x08000000;

// DLL, module, synchronization and Toolhelp snapshot constants.
pub const DLL_PROCESS_ATTACH: u32 = 1;
pub const EVENT_MODIFY_STATE: u32 = 0x0002;
pub const DONT_RESOLVE_DLL_REFERENCES: u32 = 0x00000001;
pub const GET_MODULE_HANDLE_EX_FLAG_UNCHANGED_REFCOUNT: u32 = 0x00000002;
pub const GET_MODULE_HANDLE_EX_FLAG_FROM_ADDRESS: u32 = 0x00000004;
pub const TH32CS_SNAPMODULE: u32 = 0x00000008;
pub const TH32CS_SNAPMODULE32: u32 = 0x00000010;
pub const WAIT_OBJECT_0: u32 = 0x00000000;
pub const WAIT_TIMEOUT: u32 = 0x00000102;
pub const WAIT_FAILED: u32 = 0xffffffff;
pub const INFINITE: u32 = 0xffffffff;
pub const CSTR_EQUAL: i32 = 2;
pub const RESUME_THREAD_FAILED: u32 = 0xffffffff;

// Console, token, COM, ShellExecute and MessageBox constants.
pub const STD_OUTPUT_HANDLE: u32 = @bitCast(@as(i32, -11));
pub const FILE_TYPE_PIPE: u32 = 3;
pub const CP_UTF8: u32 = 65001;
pub const TOKEN_QUERY: u32 = 0x0008;
pub const TOKEN_ELEVATION_CLASS: u32 = 20;
pub const COINIT_APARTMENTTHREADED: u32 = 0x00000002;
pub const COINIT_DISABLE_OLE1DDE: u32 = 0x00000004;
pub const RPC_E_CHANGED_MODE: i32 = @bitCast(@as(u32, 0x80010106));
pub const SEE_MASK_NOCLOSEPROCESS: u32 = 0x00000040;
pub const SEE_MASK_NOASYNC: u32 = 0x00000100;
pub const SEE_MASK_FLAG_NO_UI: u32 = 0x00000400;
pub const SW_SHOWNORMAL: i32 = 1;
pub const MB_ICONERROR: u32 = 0x00000010;

pub const ThreadStart = *const fn (?*anyopaque) callconv(.winapi) u32;

/// MODULEENTRY32W from the Windows SDK.
pub const ModuleEntry = extern struct {
    size: u32,
    module_id: u32,
    process_id: u32,
    global_refs: u32,
    process_refs: u32,
    base: [*]u8,
    image_size: u32,
    module: HANDLE,
    name: [256]u16,
    path: [260]u16,
};

/// SHELLEXECUTEINFOW from the Windows SDK; the icon/monitor union is one HANDLE.
pub const ShellExecuteInfo = extern struct {
    size: u32,
    mask: u32,
    window: ?HANDLE,
    verb: ?[*:0]const u16,
    file: ?[*:0]const u16,
    parameters: ?[*:0]const u16,
    directory: ?[*:0]const u16,
    show: i32,
    instance: ?HANDLE,
    id_list: ?*anyopaque,
    class: ?[*:0]const u16,
    class_key: ?HANDLE,
    hot_key: u32,
    icon_or_monitor: ?HANDLE,
    process: ?HANDLE,
};

/// MEMORY_BASIC_INFORMATION for x64 Windows.
pub const MemoryBasicInformation = extern struct {
    base_address: ?*anyopaque,
    allocation_base: ?*anyopaque,
    allocation_protect: PAGE,
    partition_id: u16,
    region_size: usize,
    state: u32,
    protect: PAGE,
    region_type: u32,
};

comptime {
    std.debug.assert(@sizeOf(MemoryBasicInformation) == 48);
}

pub const kernel32 = struct {
    pub extern "kernel32" fn GetCurrentProcess() callconv(.winapi) HANDLE;
    pub extern "kernel32" fn GetCurrentProcessId() callconv(.winapi) u32;
    pub extern "kernel32" fn GetProcessId(HANDLE) callconv(.winapi) u32;
    pub extern "kernel32" fn GetStdHandle(u32) callconv(.winapi) ?HANDLE;
    pub extern "kernel32" fn GetFileType(HANDLE) callconv(.winapi) u32;
    pub extern "kernel32" fn GetModuleFileNameW(?HANDLE, [*]u16, u32) callconv(.winapi) u32;
    pub extern "kernel32" fn GetModuleHandleW(?[*:0]const u16) callconv(.winapi) ?HANDLE;
    pub extern "kernel32" fn GetModuleHandleExW(u32, *const anyopaque, *HANDLE) callconv(.winapi) BOOL;
    pub extern "kernel32" fn GetProcAddress(HANDLE, [*:0]const u8) callconv(.winapi) ?*anyopaque;
    pub extern "kernel32" fn LoadLibraryW([*:0]const u16) callconv(.winapi) ?HANDLE;
    pub extern "kernel32" fn LoadLibraryExW([*:0]const u16, ?HANDLE, u32) callconv(.winapi) ?HANDLE;
    pub extern "kernel32" fn FreeLibrary(HANDLE) callconv(.winapi) BOOL;

    pub extern "kernel32" fn CreateFileW([*:0]const u16, u32, u32, ?*const anyopaque, u32, u32, ?HANDLE) callconv(.winapi) HANDLE;
    pub extern "kernel32" fn GetFileSizeEx(HANDLE, *i64) callconv(.winapi) BOOL;
    pub extern "kernel32" fn ReadFile(HANDLE, [*]u8, u32, *u32, ?*anyopaque) callconv(.winapi) BOOL;
    pub extern "kernel32" fn WriteFile(HANDLE, [*]const u8, u32, *u32, ?*anyopaque) callconv(.winapi) BOOL;

    pub extern "kernel32" fn VirtualAlloc(?*anyopaque, usize, MEM.ALLOCATE, PAGE) callconv(.winapi) ?*anyopaque;
    pub extern "kernel32" fn VirtualFree(*anyopaque, usize, MEM.FREE) callconv(.winapi) BOOL;
    pub extern "kernel32" fn VirtualProtect(*anyopaque, usize, PAGE, *PAGE) callconv(.winapi) BOOL;
    pub extern "kernel32" fn VirtualQuery(?*const anyopaque, *MemoryBasicInformation, usize) callconv(.winapi) usize;
    pub extern "kernel32" fn VirtualAllocEx(HANDLE, ?*anyopaque, usize, MEM.ALLOCATE, PAGE) callconv(.winapi) ?*anyopaque;
    pub extern "kernel32" fn VirtualFreeEx(HANDLE, *anyopaque, usize, MEM.FREE) callconv(.winapi) BOOL;
    pub extern "kernel32" fn WriteProcessMemory(HANDLE, *anyopaque, *const anyopaque, usize, *usize) callconv(.winapi) BOOL;
    pub extern "kernel32" fn FlushInstructionCache(HANDLE, *const anyopaque, usize) callconv(.winapi) BOOL;

    pub extern "kernel32" fn CreateRemoteThread(HANDLE, ?*anyopaque, usize, ThreadStart, ?*anyopaque, u32, ?*u32) callconv(.winapi) ?HANDLE;
    pub extern "kernel32" fn WaitForMultipleObjects(u32, [*]const HANDLE, BOOL, u32) callconv(.winapi) u32;
    pub extern "kernel32" fn WaitForSingleObject(HANDLE, u32) callconv(.winapi) u32;
    pub extern "kernel32" fn GetExitCodeThread(HANDLE, *u32) callconv(.winapi) BOOL;
    pub extern "kernel32" fn GetExitCodeProcess(HANDLE, *u32) callconv(.winapi) BOOL;
    pub extern "kernel32" fn ResumeThread(HANDLE) callconv(.winapi) u32;
    pub extern "kernel32" fn TerminateProcess(HANDLE, u32) callconv(.winapi) BOOL;
    pub extern "kernel32" fn Sleep(u32) callconv(.winapi) void;

    pub extern "kernel32" fn CreateEventW(?*anyopaque, BOOL, BOOL, [*:0]const u16) callconv(.winapi) ?HANDLE;
    pub extern "kernel32" fn OpenEventW(u32, BOOL, [*:0]const u16) callconv(.winapi) ?HANDLE;
    pub extern "kernel32" fn ResetEvent(HANDLE) callconv(.winapi) BOOL;
    pub extern "kernel32" fn SetEvent(HANDLE) callconv(.winapi) BOOL;

    pub extern "kernel32" fn CreateToolhelp32Snapshot(u32, u32) callconv(.winapi) HANDLE;
    pub extern "kernel32" fn Module32FirstW(HANDLE, *ModuleEntry) callconv(.winapi) BOOL;
    pub extern "kernel32" fn Module32NextW(HANDLE, *ModuleEntry) callconv(.winapi) BOOL;
    pub extern "kernel32" fn CompareStringOrdinal([*]const u16, i32, [*]const u16, i32, BOOL) callconv(.winapi) i32;

    pub extern "kernel32" fn GetConsoleOutputCP() callconv(.winapi) u32;
    pub extern "kernel32" fn SetConsoleOutputCP(u32) callconv(.winapi) BOOL;
    pub extern "kernel32" fn GetConsoleWindow() callconv(.winapi) ?HANDLE;
    pub extern "kernel32" fn GetConsoleProcessList([*]u32, u32) callconv(.winapi) u32;

    pub extern "kernel32" fn OutputDebugStringA([*:0]const u8) callconv(.winapi) void;
    pub extern "kernel32" fn ExitProcess(u32) callconv(.winapi) noreturn;
};

pub const user32 = struct {
    pub extern "user32" fn MessageBoxW(?HANDLE, [*:0]const u16, [*:0]const u16, u32) callconv(.winapi) i32;
    pub extern "user32" fn IsWindowVisible(HANDLE) callconv(.winapi) BOOL;
};

pub const advapi32 = struct {
    pub extern "advapi32" fn OpenProcessToken(HANDLE, u32, *HANDLE) callconv(.winapi) BOOL;
    pub extern "advapi32" fn GetTokenInformation(HANDLE, u32, *anyopaque, u32, *u32) callconv(.winapi) BOOL;
};

pub const shell32 = struct {
    pub extern "shell32" fn ShellExecuteExW(*ShellExecuteInfo) callconv(.winapi) BOOL;
};

pub const ole32 = struct {
    pub extern "ole32" fn CoInitializeEx(?*anyopaque, u32) callconv(.winapi) i32;
    pub extern "ole32" fn CoUninitialize() callconv(.winapi) void;
};

pub const bcrypt = struct {
    pub extern "bcrypt" fn BCryptOpenAlgorithmProvider(*HANDLE, [*:0]const u16, ?[*:0]const u16, u32) callconv(.winapi) NTSTATUS;
    pub extern "bcrypt" fn BCryptCloseAlgorithmProvider(HANDLE, u32) callconv(.winapi) NTSTATUS;
    pub extern "bcrypt" fn BCryptCreateHash(HANDLE, *HANDLE, ?[*]u8, u32, ?[*]const u8, u32, u32) callconv(.winapi) NTSTATUS;
    pub extern "bcrypt" fn BCryptDestroyHash(HANDLE) callconv(.winapi) NTSTATUS;
    pub extern "bcrypt" fn BCryptHashData(HANDLE, [*]const u8, u32, u32) callconv(.winapi) NTSTATUS;
    pub extern "bcrypt" fn BCryptFinishHash(HANDLE, [*]u8, u32, u32) callconv(.winapi) NTSTATUS;
};

pub const ntdll = struct {
    pub extern "ntdll" fn RtlNtStatusToDosError(NTSTATUS) callconv(.winapi) u32;
};
