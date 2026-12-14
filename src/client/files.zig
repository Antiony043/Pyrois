const std = @import("std");
pub fn hash(io: std.Io, dir: std.Io.Dir, path: []const u8) ![32]u8 {
    const file = try dir.openFile(io, path, .{});
    defer file.close(io);
    var state = std.crypto.hash.sha2.Sha256.init(.{});
    var buffer: [65536]u8 = undefined;
    var offset: u64 = 0;
    while (true) {
        const count = try file.readPositionalAll(io, &buffer, offset);
        if (count == 0) break;
        state.update(buffer[0..count]);
        offset += count;
    }
    return state.finalResult();
}

/// Bounded streaming read of the version field Zift uses in resources.assets.
pub fn version(a: std.mem.Allocator, io: std.Io, dir: std.Io.Dir) ![]u8 {
    const file = try dir.openFile(io, "ZenlessZoneZeroBeta_Data/resources.assets", .{});
    defer file.close(io);
    const overlap = 8192 + 10;
    var buffer: [65536 + overlap]u8 = undefined;
    var tail: usize = 0;
    var offset: u64 = 0;
    while (true) {
        const count = try file.readPositionalAll(io, buffer[tail..], offset);
        const data = buffer[0 .. tail + count];
        var start: usize = 0;
        while (std.mem.indexOfPos(u8, data, start, "app_version")) |at| {
            start = at + 11;
            const window = data[start..@min(data.len, start + 8192)];
            const key = std.mem.indexOf(u8, window, "\"DispatchVersion\"") orelse continue;
            var value = std.mem.trimStart(u8, window[key + 17 ..], " \t\r\n");
            if (value.len == 0 or value[0] != ':') continue;
            value = std.mem.trimStart(u8, value[1..], " \t\r\n");
            if (value.len == 0 or value[0] != '"') continue;
            const end = std.mem.indexOfScalarPos(u8, value, 1, '"') orelse continue;
            value = value[1..end];
            validVersion(value) catch continue;
            return a.dupe(u8, value);
        }
        if (count == 0) return error.ClientVersionNotFound;
        offset += count;
        tail = @min(data.len, overlap);
        std.mem.copyForwards(u8, buffer[0..tail], data[data.len - tail ..]);
    }
}

pub fn validVersion(value: []const u8) !void {
    if (value.len == 0 or value.len > 128) return error.InvalidClientVersion;
    for (value) |ch| if (!std.ascii.isAlphanumeric(ch) and ch != '.' and ch != '_' and ch != '-') return error.InvalidClientVersion;
}

/// Read-only inspection of the client's persisted `audio_version_persist` file size.
/// Returns null when the file does not exist or is unreadable.
pub fn cachedAudioVersionSize(io: std.Io, dir: std.Io.Dir) ?u64 {
    const st = dir.statFile(io, "ZenlessZoneZeroBeta_Data/Persistent/audio_version_persist", .{}) catch return null;
    if (st.kind != .file or st.size == 0) return null;
    return st.size;
}
