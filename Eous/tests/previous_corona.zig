const win = @import("std").os.windows;

pub export const CoronaClientVersion: u32 = 0x00030405;

pub export fn DllMain(_: win.HANDLE, _: u32, _: ?*anyopaque) callconv(.winapi) win.BOOL {
    return .TRUE;
}

pub export fn CoronaInitialize(_: ?*anyopaque) callconv(.winapi) u32 {
    // This fixture must only be mapped for export inspection.
    @trap();
}
