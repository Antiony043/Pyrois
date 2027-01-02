const std = @import("std");
const core = @import("phaethon");
const game = @import("game");
const logging = @import("logging");
const gui = @import("native.zig");
const i18n = @import("i18n.zig");
const tr = i18n.tr;
const Panel = @This();
const Backups = core.Backups;
const Io = std.Io;
const Job = enum { refresh, backup, preview, restore, import_as_new, create_preset, export_file, inspect_deletion, delete_account, delete_backup };
const Dialog = enum { create_backup, restore, import_file, create_preset, delete_account, delete_backup };
const CheckedTarget = struct {
    path: []u8,
    status: union(enum) { ready: Backups.Preview, blocked: anyerror },
    import_new: ?Backups.ImportAsNewPreview = null,
};

initialized: bool = false,
more_files: bool = false,
dialog: ?Dialog = null,
open_requested: bool = false,
refresh_after_write: bool = false,
retain_write_result: bool = false,
future: ?Io.Future(void) = null,
done: std.atomic.Value(bool) = .init(false),
pending_host: bool = false,
exclusive: bool = false,
job: Job = .refresh,
uid: u32 = 0,
job_uid: ?u32 = null,
path: [4096:0]u8 = @splat(0),
job_path: [4096:0]u8 = @splat(0),
backup_name: [64:0]u8 = @splat(0),
job_label: [64:0]u8 = @splat(0),
delete_filename: [Io.Dir.max_name_bytes + 1:0]u8 = @splat(0),
job_config: ?[]u8 = null,
job_data: ?[]u8 = null,
preview_list_target: bool = false,
message: [2048:0]u8 = @splat(0),
message_en: [2048:0]u8 = @splat(0),
message_seq: u32 = 0,
ok: bool = false,
accounts: []Backups.Summary = &.{},
listing: ?Backups.Listing = null,
backup_dir: ?[]u8 = null,
package: ?Backups.Package = null,
target: ?CheckedTarget = null,
deletion: ?Backups.Deletion = null,
restore_credentials: bool = false,
job_restore_credentials: bool = false,
import_as_new: bool = false,
import_custom_password: bool = false,
import_name: [32:0]u8 = @splat(0),
import_password: [128:0]u8 = @splat(0),
job_import_custom_password: bool = false,
job_import_name: [32:0]u8 = @splat(0),
job_import_password: [128:0]u8 = @splat(0),
preset_name: [32:0]u8 = @splat(0),
preset_password: [128:0]u8 = @splat(0),
job_preset_name: [32:0]u8 = @splat(0),
job_preset_password: [128:0]u8 = @splat(0),

pub fn busy(panel: *const Panel) bool {
    return panel.future != null or panel.pending_host;
}

pub fn requestDialog(panel: *Panel, dialog: Dialog) void {
    panel.dialog = dialog;
    panel.open_requested = true;
}

pub fn dismissDialog(panel: *Panel) void {
    panel.dialog = null;
    panel.open_requested = false;
}

fn dialogTitle(dialog: Dialog) [:0]const u8 {
    return switch (dialog) {
        .create_backup => tr("创建手动备份###backup-create", "Create manual backup###backup-create"),
        .import_file => tr("导入账号包###backup-confirm", "Import account package###backup-confirm"),
        .restore => tr("确认恢复账号###backup-confirm", "Restore account###backup-confirm"),
        .create_preset => tr("创建预制满配账号###preset-create", "Create starter account###preset-create"),
        .delete_account => tr("确认删除账号###account-delete", "Confirm account deletion###account-delete"),
        .delete_backup => tr("确认删除备份###backup-delete", "Confirm backup deletion###backup-delete"),
    };
}

pub fn deinit(panel: *Panel, host: *core.Host) void {
    if (panel.future) |*future| future.await(host.io);
    panel.clearList(host.allocator);
    panel.clearSelection(host.allocator);
}

fn clearList(panel: *Panel, allocator: std.mem.Allocator) void {
    panel.deletion = null;
    if (panel.listing) |*listing| listing.deinit();
    if (panel.backup_dir) |path| allocator.free(path);
    allocator.free(panel.accounts);
    panel.listing = null;
    panel.backup_dir = null;
    panel.accounts = &.{};
}

fn listedDataDir(panel: *const Panel) ?[]const u8 {
    return std.fs.path.dirname(panel.backup_dir orelse return null);
}

// Workers format both versions without reading the UI language. Drawing selects
// the current language only after poll has acquired the completed job.
fn report(panel: *Panel, ok: bool, comptime chinese: []const u8, comptime english: []const u8, args: anytype) void {
    panel.ok = ok;
    writeMessage(&panel.message, chinese, args, "操作结果过长，请使用较短的文件路径后重试。");
    writeMessage(&panel.message_en, english, args, "The result is too long. Use a shorter file path and retry.");
    panel.message_seq +%= 1;
}

fn writeMessage(buffer: *[2048:0]u8, comptime fmt: []const u8, args: anytype, fallback: []const u8) void {
    _ = std.fmt.bufPrintSentinel(buffer, fmt, args, 0) catch {
        @memcpy(buffer[0..fallback.len], fallback);
        buffer[fallback.len] = 0;
    };
}

const format = i18n.formatTruncate;

/// Called independently of visibility; completion cannot be lost on page change.
pub fn poll(panel: *Panel, host: *core.Host, snapshot: core.Snapshot) void {
    if (panel.future != null and panel.done.load(.acquire)) {
        panel.future.?.await(host.io);
        panel.future = null;
        panel.retain_write_result = panel.job == .refresh and panel.refresh_after_write and panel.ok;
        panel.refresh_after_write = panel.ok and (panel.job == .backup or panel.job == .restore or panel.job == .import_as_new or panel.job == .create_preset or panel.job == .delete_account or panel.job == .delete_backup);
    }
    if (panel.pending_host) {
        if (!snapshot.admin_pending) {
            panel.pending_host = false;
            panel.report(snapshot.admin_ok, "服务原始结果：{s}", "Original service result: {s}", .{std.mem.sliceTo(&snapshot.admin_result, 0)});
            panel.refresh_after_write = snapshot.admin_ok;
        }
    }
}

fn start(panel: *Panel, host: *core.Host, job: Job) void {
    if (panel.busy()) return;
    if (job == .preview or job == .inspect_deletion) panel.clearSelection(host.allocator);
    if ((job == .backup or job == .delete_account) and host.snapshot().state == .running) {
        const directory = panel.listedDataDir() orelse {
            panel.report(false, "请先刷新并读取账号列表。", "Refresh the account list first.", .{});
            return;
        };
        const request = if (job == .delete_account) deletion: {
            const selection = panel.deletion orelse {
                panel.report(false, "请重新选择并核对要删除的账号。", "Select and review the account before deleting.", .{});
                return;
            };
            if (selection.account.uid != panel.uid) {
                panel.report(false, "所选账号已变化，请重新核对。", "The selected account changed. Review it again.", .{});
                return;
            }
            break :deletion host.submitDeletionForDirectory(selection, directory);
        } else host.submitBackupForDirectory(if (panel.uid == 0) null else panel.uid, std.mem.sliceTo(&panel.job_label, 0), directory);
        request catch |err| {
            switch (err) {
                error.BackupDirectoryChanged => panel.report(false, "账号列表的数据目录与正在运行的服务不一致。请停止服务并刷新列表。", "This list belongs to a different data directory from the running service. Stop the service and refresh the list.", .{}),
                error.AccountOnline => panel.report(false, "此账号正在游戏中，请退出该账号并等待保存后再删除。", "This account is online. Sign out and wait for saving to finish before deleting.", .{}),
                else => panel.report(false, "服务未接受账号操作（{t}），请等待当前操作完成后重试。", "The service could not accept the account operation ({t}). Wait for the current operation and retry.", .{err}),
            }
            return;
        };
        panel.job = job;
        panel.deletion = null;
        panel.pending_host = true;
        return;
    }
    panel.exclusive = job == .backup or job == .restore or job == .import_as_new or job == .create_preset or job == .delete_account;
    if (panel.exclusive) host.beginStoppedOperation() catch |err| {
        panel.report(false, "此操作要求服务已停止（{t}）。请先停止服务并等待保存完成。", "This operation requires a stopped service ({t}). Stop the service and wait for saving to finish.", .{err});
        return;
    };
    panel.job_config = host.allocator.dupe(u8, host.config_path) catch |err| {
        if (panel.exclusive) host.endStoppedOperation();
        panel.report(false, "无法保留操作路径（{t}）。", "Could not retain the operation path ({t}).", .{err});
        return;
    };
    if (host.data_override) |path| {
        panel.job_data = host.allocator.dupe(u8, path) catch |err| {
            host.allocator.free(panel.job_config.?);
            panel.job_config = null;
            if (panel.exclusive) host.endStoppedOperation();
            panel.report(false, "无法保留操作路径（{t}）。", "Could not retain the operation path ({t}).", .{err});
            return;
        };
    }
    panel.job = job;
    panel.job_uid = if (panel.uid == 0) null else panel.uid;
    if (job == .preview) {
        panel.job_path = panel.path;
        panel.preview_list_target = panel.dialog == .restore;
    } else if (job == .delete_backup) {
        const name = std.mem.sliceTo(&panel.delete_filename, 0);
        @memcpy(panel.job_path[0..name.len], name);
        panel.job_path[name.len] = 0;
    }
    panel.job_restore_credentials = panel.restore_credentials;
    if (job == .import_as_new) {
        panel.job_import_custom_password = panel.import_custom_password;
        panel.job_import_name = panel.import_name;
        panel.job_import_password = panel.import_password;
        std.crypto.secureZero(u8, &panel.import_password);
    } else if (job == .create_preset) {
        panel.job_preset_name = panel.preset_name;
        panel.job_preset_password = panel.preset_password;
        std.crypto.secureZero(u8, &panel.preset_password);
    }
    panel.done.store(false, .release);
    panel.future = host.io.concurrent(work, .{ panel, host }) catch |err| {
        std.crypto.secureZero(u8, &panel.job_import_password);
        @memset(&panel.job_import_name, 0);
        std.crypto.secureZero(u8, &panel.job_preset_password);
        @memset(&panel.job_preset_name, 0);
        panel.freeJobPaths(host.allocator);
        if (panel.exclusive) host.endStoppedOperation();
        panel.report(false, "无法开始文件操作（{t}）。", "Could not start the file operation ({t}).", .{err});
        return;
    };
}

fn freeJobPaths(panel: *Panel, allocator: std.mem.Allocator) void {
    if (panel.job_config) |path| allocator.free(path);
    if (panel.job_data) |path| allocator.free(path);
    panel.job_config = null;
    panel.job_data = null;
}

fn work(panel: *Panel, host: *core.Host) void {
    defer {
        std.crypto.secureZero(u8, &panel.job_import_password);
        @memset(&panel.job_import_name, 0);
        std.crypto.secureZero(u8, &panel.job_preset_password);
        @memset(&panel.job_preset_name, 0);
        panel.freeJobPaths(host.allocator);
        if (panel.exclusive) host.endStoppedOperation();
        panel.done.store(true, .release);
        if (host.on_update) |notify| notify();
    }
    execute(panel, host) catch |err| switch (err) {
        error.BackupDirectoryChanged => panel.report(false, "当前配置的数据目录与账号列表不一致。请刷新列表后重新选择账号。", "The configured data directory has changed. Refresh the list and select the account again.", .{}),
        error.DataDirectoryInUse => panel.report(false, "数据目录正在被另一个 Pyrois／Phaethon 实例使用。请先停止该实例，再重试账号操作。", "Another Pyrois or Phaethon instance is using this data directory. Stop that instance and retry.", .{}),
        error.AccountChangedPreviewAgain => panel.report(false, "账号存档已改变。请刷新账号列表，重新核对后再删除。", "The account save has changed. Refresh the list and review the account before deleting.", .{}),
        else => panel.report(false, "账号文件操作失败（{t}）。请检查路径、磁盘权限和账号状态后重试。", "Account file operation failed ({t}). Check the paths, disk permissions and account state before retrying.", .{err}),
    };
}

fn clearSelection(panel: *Panel, a: std.mem.Allocator) void {
    if (panel.package) |*package| package.deinit(a);
    if (panel.target) |target| a.free(target.path);
    panel.package = null;
    panel.target = null;
    panel.deletion = null;
    panel.restore_credentials = false;
    panel.import_as_new = false;
    panel.import_custom_password = false;
    @memset(&panel.import_name, 0);
    std.crypto.secureZero(u8, &panel.import_password);
    @memset(&panel.preset_name, 0);
    std.crypto.secureZero(u8, &panel.preset_password);
    panel.backup_name[0] = 0;
    panel.delete_filename[0] = 0;
}

fn inspectTarget(a: std.mem.Allocator, io: Io, data_path: []const u8, assets: *const game.Assets, package: *const Backups.Package) !Backups.Preview {
    const data_dir = Io.Dir.openDirAbsolute(io, data_path, .{ .iterate = true }) catch |err| switch (err) {
        error.FileNotFound => return .{ .summary = package.summary, .replaces_existing = false },
        else => return err,
    };
    defer data_dir.close(io);
    var target = try Backups.Target.open(a, io, data_dir, assets, package);
    defer target.deinit();
    return target.preview(package);
}

fn inspectImportAsNew(a: std.mem.Allocator, io: Io, data_path: []const u8, assets: *const game.Assets, package: *const Backups.Package) !Backups.ImportAsNewPreview {
    const data_dir = Io.Dir.openDirAbsolute(io, data_path, .{ .iterate = true }) catch |err| switch (err) {
        error.FileNotFound => {
            if (package.record.data.player) |*player| try player.validate(assets);
            return .{ .next_uid = 1, .package_name_conflict = false };
        },
        else => return err,
    };
    defer data_dir.close(io);
    return Backups.previewImportAsNew(a, io, data_dir, assets, package);
}

fn execute(panel: *Panel, host: *core.Host) !void {
    const a = host.allocator;
    const io = host.io;
    if (panel.job == .refresh) panel.clearList(a);
    if (panel.job == .export_file) return panel.executeExport(a, io);
    var config = try core.Config.load(a, io, panel.job_config.?, panel.job_data);
    defer config.deinit();
    if (panel.job == .backup or panel.job == .inspect_deletion or panel.job == .delete_account or panel.job == .delete_backup or (panel.job == .preview and panel.preview_list_target)) {
        const expected = panel.listedDataDir() orelse return error.BackupDirectoryChanged;
        if (!std.mem.eql(u8, expected, config.data_dir)) return error.BackupDirectoryChanged;
    }
    if (panel.job == .delete_backup) {
        const name = std.mem.sliceTo(&panel.job_path, 0);
        var data_dir = try Io.Dir.openDirAbsolute(io, config.data_dir, .{});
        defer data_dir.close(io);
        var backups_dir = try data_dir.openDir(io, "backups", .{});
        defer backups_dir.close(io);
        try Backups.deleteBackupFile(io, backups_dir, name);
        panel.report(true, "已删除备份文件：{s}", "Deleted backup file: {s}", .{name});
        return;
    }
    if (panel.job == .restore or panel.job == .import_as_new) {
        const target = panel.target orelse return error.PreviewRequired;
        if (panel.job == .restore) {
            if (target.status != .ready) return error.PreviewRequired;
        } else {
            if (target.import_new == null) return error.PreviewRequired;
        }
        if (!std.mem.eql(u8, target.path, config.data_dir)) return error.TargetChangedPreviewAgain;
    }
    const assets_dir = try Io.Dir.openDirAbsolute(io, config.assets_dir, .{});
    defer assets_dir.close(io);
    var asset_diag: game.LoadDiagnostics = .{};
    var assets = game.Assets.loadForSaveValidationWithDiagnostics(a, io, assets_dir, &asset_diag) catch |err| {
        var diag_buf: [256]u8 = undefined;
        const summary = asset_diag.formatSummary(&diag_buf);
        if (summary.len != 0) std.log.warn("Account operation asset load failed ({t}): {s}", .{ err, summary });
        return err;
    };
    defer assets.deinit();
    if (panel.job == .preview) return panel.executePreview(a, io, config.data_dir, &assets);
    var data_dir = Io.Dir.openDirAbsolute(io, config.data_dir, .{ .iterate = true }) catch |err| blk: {
        if (err != error.FileNotFound) return err;
        if (panel.job == .restore or panel.job == .import_as_new or panel.job == .create_preset) break :blk try Io.Dir.cwd().createDirPathOpen(io, config.data_dir, .{ .open_options = .{ .iterate = true } });
        if (panel.job == .refresh) {
            panel.backup_dir = try std.fs.path.join(a, &.{ config.data_dir, "backups" });
            panel.report(true, "当前数据目录尚未创建。可先运行服务创建账号，或选择账号包导入。", "The data directory does not exist yet. Run the service to create an account, or select a package to import.", .{});
            return;
        }
        return err;
    };
    defer data_dir.close(io);
    var lease: ?core.Store.Lease = if (panel.job == .backup or panel.job == .restore or panel.job == .import_as_new or panel.job == .create_preset or panel.job == .delete_account)
        try core.Store.Lease.acquire(io, data_dir)
    else
        null;
    defer if (lease) |*held| held.release(io);
    switch (panel.job) {
        .inspect_deletion => try panel.executeInspectDeletion(a, io, data_dir, &assets),
        .delete_account => try panel.executeDeleteAccount(a, io, data_dir, &assets),
        .refresh => try panel.executeRefresh(a, io, config.data_dir, data_dir, &assets),
        .backup => try panel.executeBackup(a, io, data_dir, &assets),
        .restore => try panel.executeRestore(a, io, config.data_dir, data_dir, &assets),
        .import_as_new => try panel.executeImportAsNew(a, io, data_dir, &assets),
        .create_preset => try panel.executeCreatePreset(a, io, config.assets_dir, data_dir, &assets),
        .preview, .export_file, .delete_backup => unreachable,
    }
}

fn executeExport(panel: *Panel, a: std.mem.Allocator, io: Io) !void {
    const dest = std.mem.sliceTo(&panel.job_path, 0);
    if (panel.package) |*package| {
        Backups.exportPackage(io, Io.Dir.cwd(), dest, package) catch |err| switch (err) {
            error.PathAlreadyExists => {
                panel.report(false, "导出目标已存在。请选择新文件名，已有文件已保留。", "The export destination already exists. Choose a new filename. The existing file was preserved.", .{});
                return;
            },
            else => return err,
        };
    } else {
        const src = std.mem.sliceTo(&panel.path, 0);
        if (src.len == 0) return error.NoBackupSelected;
        const bytes = blk: {
            if (std.fs.path.isAbsolute(src)) {
                const parent = std.fs.path.dirname(src) orelse return error.InvalidPath;
                const base = std.fs.path.basename(src);
                if (base.len == 0) return error.InvalidPath;
                var src_dir = try Io.Dir.openDirAbsolute(io, parent, .{});
                defer src_dir.close(io);
                break :blk try src_dir.readFileAlloc(io, base, a, .limited(Backups.max_size));
            }
            break :blk try Io.Dir.cwd().readFileAlloc(io, src, a, .limited(Backups.max_size));
        };
        defer a.free(bytes);
        Backups.exportBytes(io, Io.Dir.cwd(), dest, bytes) catch |err| switch (err) {
            error.PathAlreadyExists => {
                panel.report(false, "导出目标已存在。请选择新文件名，已有文件已保留。", "The export destination already exists. Choose a new filename. The existing file was preserved.", .{});
                return;
            },
            else => return err,
        };
    }
    panel.report(true, "已导出账号备份包。包内包含登录身份，请妥善保管。", "Exported the account backup package. It includes sign-in identity; keep it safe.", .{});
}

fn executePreview(panel: *Panel, a: std.mem.Allocator, io: Io, data_dir_path: []const u8, assets: *const game.Assets) !void {
    var diag: game.LoadDiagnostics = .{};
    panel.package = Backups.loadWithDiagnostics(a, io, Io.Dir.cwd(), std.mem.sliceTo(&panel.job_path, 0), assets, &diag) catch |err| {
        var diag_buf: [256]u8 = undefined;
        const summary = diag.formatSummary(&diag_buf);
        if (summary.len != 0) std.log.warn("Backup package validation failed ({t}): {s}", .{ err, summary });
        switch (err) {
            error.UnsupportedBackupVersion, error.UnsupportedSchemaVersion => panel.report(false, "当前版本无法读取此账号包或存档格式（{t}：{s}）。请选择兼容的备份文件。", "This package or save format is unsupported ({t}: {s}). Select a compatible backup.", .{ err, summary }),
            error.InvalidBackupHeader, error.InvalidBackupLength, error.BackupHashMismatch, error.InvalidSaveHeader, error.InvalidSaveLength => panel.report(false, "账号包未通过完整性校验（{t}：{s}）。请重新取得完整的备份文件。", "The package failed integrity checks ({t}: {s}). Obtain a complete backup file and retry.", .{ err, summary }),
            else => panel.report(false, "无法读取或校验所选账号包（{t}：{s}）。请检查来源路径和备份内容。", "Could not read or validate the selected package ({t}: {s}). Check the source path and backup contents.", .{ err, summary }),
        }
        return;
    };
    const path = try a.dupe(u8, data_dir_path);
    const preview = inspectTarget(a, io, data_dir_path, assets, &panel.package.?) catch |err| {
        const import_new = if (err == error.AccountUidConflict or err == error.AccountNameConflict)
            inspectImportAsNew(a, io, data_dir_path, assets, &panel.package.?) catch null
        else
            null;
        panel.target = .{ .path = path, .status = .{ .blocked = err }, .import_new = import_new };
        if (import_new) |info| {
            panel.import_as_new = true;
            switch (err) {
                error.AccountUidConflict => panel.report(true, "账号包已校验；本地已有其他账号占用原 UID，无法覆盖。可作为新账号导入（分配新 UID {d}）。", "Package validated. Another account uses this UID, so overwriting is blocked. Import as a new account instead (new UID {d}).", .{info.next_uid}),
                error.AccountNameConflict => panel.report(true, "账号包已校验；本地已存在同名账号，无法直接覆盖。请设置新账号名后作为新账号导入（分配新 UID {d}）。", "Package validated. An account with this name already exists, so direct restore is blocked. Enter a new login name to import as a new account (new UID {d}).", .{info.next_uid}),
                else => unreachable,
            }
        } else {
            panel.import_as_new = false;
            panel.report(false, "账号包已校验，但当前目标无法恢复（{t}）。", "The package passed validation, but restoration to the current target is unavailable ({t}).", .{err});
        }
        return;
    };
    const import_new = if (preview.target_damaged == null)
        inspectImportAsNew(a, io, data_dir_path, assets, &panel.package.?) catch null
    else
        null;
    panel.import_as_new = false;
    panel.target = .{ .path = path, .status = .{ .ready = preview }, .import_new = import_new };
    panel.report(true, "校验通过，请核对下方内容与凭据设置。", "Package validated. Review details and credentials below.", .{});
}

fn executeInspectDeletion(panel: *Panel, a: std.mem.Allocator, io: Io, data_dir: Io.Dir, assets: *const game.Assets) !void {
    const uid = panel.job_uid orelse return error.AccountNotFound;
    const row = for (panel.accounts) |account| {
        if (account.uid == uid) break account;
    } else return error.AccountNotFound;
    panel.deletion = try Backups.inspectDeletion(a, io, data_dir, assets, row);
    panel.report(true, "已读取账号存档，请确认是否删除。", "Account save loaded. Confirm before deleting.", .{});
}

fn executeDeleteAccount(panel: *Panel, a: std.mem.Allocator, io: Io, data_dir: Io.Dir, assets: *const game.Assets) !void {
    const selection = panel.deletion orelse return error.PreviewRequired;
    defer panel.deletion = null;
    if (selection.account.uid != panel.job_uid) return error.AccountUidConflict;
    var store = try core.Store.open(a, io, data_dir, assets);
    defer store.deinit();
    var safety: [128:0]u8 = @splat(0);
    Backups.deleteAccount(&store, selection, &safety) catch |err| {
        if (safety[0] == 0) return err;
        panel.report(false, "删除失败（{t}），已保留删除前安全包：{s}。请刷新并核对账号后重试。", "Deletion failed ({t}). The pre-deletion backup is available: {s}. Refresh and review the account before retrying.", .{ err, std.mem.sliceTo(&safety, 0) });
        return;
    };
    panel.report(true, "UID {d} 已删除。可在「备份文件」标签页中恢复 {s}。", "UID {d} deleted. Restore {s} from the Backup files tab if needed.", .{ selection.account.uid, std.mem.sliceTo(&safety, 0) });
}

fn executeRefresh(panel: *Panel, a: std.mem.Allocator, io: Io, data_dir_path: []const u8, data_dir: Io.Dir, assets: *const game.Assets) !void {
    const path = try std.fs.path.join(a, &.{ data_dir_path, "backups" });
    errdefer a.free(path);
    var listing: ?Backups.Listing = null;
    if (data_dir.openDir(io, "backups", .{ .iterate = true })) |dir| {
        defer dir.close(io);
        listing = try Backups.list(a, io, dir, assets);
    } else |err| if (err != error.FileNotFound) return err;
    panel.listing = listing;
    panel.backup_dir = path;
    // A broken account must not hide the usable packages needed to fix it.
    var diag: game.LoadDiagnostics = .{};
    var store = core.Store.openWithDiagnostics(a, io, data_dir, assets, &diag) catch |err| {
        var diag_buf: [256]u8 = undefined;
        const summary = diag.formatSummary(&diag_buf);
        if (summary.len != 0) {
            std.log.warn("Account loading failed ({t}): {s}", .{ err, summary });
            panel.report(false, "账号读取失败（{t}：{s}）；备份列表已读取。可选择有效包预览对应 UID 的恢复，其它坏档仍会阻止写入。", "Account loading failed ({t}: {s}); the backup list is available. Select a valid package to preview recovery of its UID. Other invalid saves still block writes.", .{ err, summary });
        } else {
            panel.report(false, "账号读取失败（{t}）；备份列表已读取。可选择有效包预览对应 UID 的恢复，其它坏档仍会阻止写入。", "Account loading failed ({t}); the backup list is available. Select a valid package to preview recovery of its UID. Other invalid saves still block writes.", .{err});
        }
        return;
    };
    defer store.deinit();
    const accounts = a.alloc(Backups.Summary, store.records.items.len) catch |err| {
        panel.report(false, "账号列表分配失败（{t}）；备份列表仍可用。", "Could not allocate the account list ({t}); the backup list remains available.", .{err});
        return;
    };
    for (store.records.items, accounts) |record, *summary| summary.* = Backups.summarize(record);
    panel.accounts = accounts;
    if (!panel.refresh_after_write) panel.report(true, "已读取 {d} 个账号、{d} 个备份文件。", "Loaded {d} accounts and {d} backup files.", .{ accounts.len, if (listing) |value| value.entries.len else @as(usize, 0) });
}

fn executeBackup(panel: *Panel, a: std.mem.Allocator, io: Io, data_dir: Io.Dir, assets: *const game.Assets) !void {
    var store = try core.Store.open(a, io, data_dir, assets);
    defer store.deinit();
    const count = try Backups.createNamed(&store, panel.job_uid, false, std.mem.sliceTo(&panel.job_label, 0));
    panel.report(true, "已保存并备份 {d} 个账号。", "Saved and backed up {d} accounts.", .{count});
}

fn executeRestore(panel: *Panel, a: std.mem.Allocator, io: Io, data_dir_path: []const u8, data_dir: Io.Dir, assets: *const game.Assets) !void {
    const package = if (panel.package) |*package| package else return error.NoBackupSelected;
    const preview = panel.target.?.status.ready;
    var target = try Backups.Target.open(a, io, data_dir, assets, package);
    defer target.deinit();
    const current = try target.preview(package);
    if (current.replaces_existing != preview.replaces_existing or current.target_damaged != preview.target_damaged)
        return error.TargetChangedPreviewAgain;
    var result: Backups.RestoreResult = .{};
    Backups.restore(&target, package, .{ .restore_credentials = panel.job_restore_credentials }, &result) catch |err| {
        if (result.safety_name[0] != 0) {
            if (result.safety_raw) {
                panel.report(false, "恢复失败（{t}），损坏原件逐字节副本：{s}/backups/{s}。原文件保留；此副本不是可导入账号包。修复写入条件后重试当前有效包。", "Restore failed ({t}). Exact copy of the damaged original: {s}/backups/{s}. The original remains. This copy is not an importable package; fix the write error and retry the valid package.", .{ err, data_dir_path, std.mem.sliceTo(&result.safety_name, 0) });
            } else panel.report(false, "恢复失败（{t}），原件安全包：{s}/backups/{s}。修复写入条件后可重试，或选择此包恢复。", "Restore failed ({t}). The safety package is at {s}/backups/{s}. Fix the write error and retry, or select this package to restore.", .{ err, data_dir_path, std.mem.sliceTo(&result.safety_name, 0) });
            return;
        }
        return err;
    };
    defer panel.clearSelection(a);
    if (result.safety_raw) {
        panel.report(true, "UID {d} 已使用包内身份恢复。损坏原件逐字节副本：{s}/backups/{s}（不可直接导入）。", "UID {d} restored with package credentials. Exact damaged-original copy: {s}/backups/{s} (not directly importable).", .{ package.summary.uid, data_dir_path, std.mem.sliceTo(&result.safety_name, 0) });
    } else if (result.safety_name[0] != 0) {
        panel.report(true, "UID {d} 已恢复。原件安全包：{s}/backups/{s}。", "UID {d} restored. Safety package: {s}/backups/{s}.", .{ package.summary.uid, data_dir_path, std.mem.sliceTo(&result.safety_name, 0) });
    } else {
        panel.report(true, "UID {d} 已恢复。新账号已使用包内登录身份。", "UID {d} restored with the sign-in identity from the package.", .{package.summary.uid});
    }
}

fn executeImportAsNew(panel: *Panel, a: std.mem.Allocator, io: Io, data_dir: Io.Dir, assets: *const game.Assets) !void {
    const package = if (panel.package) |*package| package else return error.NoBackupSelected;
    const preview = panel.target.?.import_new orelse return error.PreviewRequired;
    var store = try core.Store.open(a, io, data_dir, assets);
    defer store.deinit();
    if (store.next_id > std.math.maxInt(u32)) return error.AccountIdsExhausted;
    var name_conflict = false;
    for (store.records.items) |record| {
        if (std.mem.eql(u8, record.data.name, package.record.data.name)) {
            name_conflict = true;
            break;
        }
    }
    if (@as(u32, @intCast(store.next_id)) != preview.next_uid or name_conflict != preview.package_name_conflict)
        return error.TargetChangedPreviewAgain;
    const custom_name = std.mem.sliceTo(&panel.job_import_name, 0);
    const custom_password = std.mem.sliceTo(&panel.job_import_password, 0);
    const res = Backups.importAsNew(&store, package, .{
        .name = if (custom_name.len != 0) custom_name else null,
        .password = if (panel.job_import_custom_password) custom_password else null,
    }) catch |err| switch (err) {
        error.AccountNameConflict => {
            panel.report(false, "目标目录中已存在同名账号，请更换新的登录账号名后重试。", "An account with this name already exists in the target folder. Enter a different login name and retry.", .{});
            return;
        },
        error.NameTooLong => {
            panel.report(false, "新账号名过长（最多 31 字节）。请缩短后重试。", "The new account name is too long (max 31 bytes). Shorten it and retry.", .{});
            return;
        },
        error.InvalidAccountName => {
            panel.report(false, "新账号名不能为空且须为有效 UTF-8 文本。", "The new account name cannot be empty and must be valid UTF-8.", .{});
            return;
        },
        error.InvalidPassword => {
            panel.report(false, "自定义密码不能为空且须为有效 UTF-8 文本。", "The custom password cannot be empty and must be valid UTF-8.", .{});
            return;
        },
        error.AccountIdsExhausted => {
            panel.report(false, "目标目录的可分配账号 UID 已达上限，无法继续新建账号。", "No more account UIDs are available in the target folder.", .{});
            return;
        },
        error.UnknownTemplate => {
            panel.report(false, "账号包包含当前游戏版本不支持的模板 ID，无法导入。", "The package contains template IDs unknown to the active assets directory and cannot be imported.", .{});
            return;
        },
        else => return err,
    };
    const source_uid = package.summary.uid;
    defer panel.clearSelection(a);
    const imported_name = std.mem.sliceTo(&res.name, 0);
    if (res.used_custom_password) {
        panel.report(true, "已作为新账号导入：{s} · 新 UID {d}（原 UID {d}），已设置新登录密码。", "Imported as new account {s} · new UID {d} (source UID {d}) using the new password.", .{ imported_name, res.uid, source_uid });
    } else {
        panel.report(true, "已作为新账号导入：{s} · 新 UID {d}（原 UID {d}），保留原包登录密码。", "Imported as new account {s} · new UID {d} (source UID {d}) with the package's password.", .{ imported_name, res.uid, source_uid });
    }
}

fn executeCreatePreset(panel: *Panel, a: std.mem.Allocator, io: Io, assets_dir: []const u8, data_dir: Io.Dir, assets: *const game.Assets) !void {
    const name = std.mem.sliceTo(&panel.job_preset_name, 0);
    const password = std.mem.sliceTo(&panel.job_preset_password, 0);
    var loaded = game.Preset.loadBesideAssets(a, io, assets_dir) catch |err| switch (err) {
        error.FileNotFound => {
            panel.report(false, "未找到预制账号模板（assets/presets/graduation.zon）。", "Starter account preset file (assets/presets/graduation.zon) was not found.", .{});
            return;
        },
        else => return err,
    };
    defer loaded.deinit();
    var store = try core.Store.open(a, io, data_dir, assets);
    defer store.deinit();
    const record = store.createPresetAccount(name, password, loaded.entries) catch |err| switch (err) {
        error.AccountNameConflict => {
            panel.report(false, "目标目录已存在同名账号，请更换登录账号名后重试。", "An account with this name already exists. Enter a different login name.", .{});
            return;
        },
        error.NameTooLong => {
            panel.report(false, "账号名过长（最多 31 字节）。请缩短后重试。", "Account name is too long (max 31 bytes).", .{});
            return;
        },
        error.InvalidAccountName => {
            panel.report(false, "账号名不能为空且须为有效 UTF-8 文本。", "Account name cannot be empty and must be valid UTF-8.", .{});
            return;
        },
        error.InvalidPassword => {
            panel.report(false, "登录密码不能为空且须为有效 UTF-8 文本。", "Password cannot be empty and must be valid UTF-8.", .{});
            return;
        },
        error.AccountIdsExhausted => {
            panel.report(false, "目标目录的可分配账号 UID 已达上限。", "No more account UIDs are available in the target folder.", .{});
            return;
        },
        else => return err,
    };
    panel.clearSelection(a);
    panel.report(true, "已创建预制满配账号：{s} · UID {d}。", "Created starter account: {s} · UID {d}.", .{ record.data.name, record.data.id });
}

fn choose(panel: *Panel, host: *core.Host, save: bool) void {
    const wide = host.allocator.alloc(u16, 32768) catch |err| {
        panel.report(false, "无法分配路径缓冲区（{t}）。", "Could not allocate path buffer ({t}).", .{err});
        return;
    };
    defer host.allocator.free(wide);
    @memset(wide, 0);
    if (save) {
        const current_src = std.mem.sliceTo(&panel.path, 0);
        const base = std.fs.path.basename(current_src);
        const default_name = if (base.len != 0) base else "account-backup.pbackup";
        const default_wide = std.unicode.utf8ToUtf16LeAllocZ(host.allocator, default_name) catch |err| {
            panel.report(false, "无法准备默认导出文件名（{t}）。", "Could not prepare default export filename ({t}).", .{err});
            return;
        };
        defer host.allocator.free(default_wide);
        if (default_wide.len < wide.len) @memcpy(wide[0..default_wide.len], default_wide);
    }
    switch (gui.pyrois_gui_choose_backup(wide.ptr, @intCast(wide.len), save)) {
        0 => {},
        1223 => return,
        else => |code| {
            panel.report(false, "无法打开文件选择器（{d}）。", "Could not open the file picker ({d}).", .{code});
            return;
        },
    }
    const path = std.unicode.utf16LeToUtf8Alloc(host.allocator, std.mem.sliceTo(wide, 0)) catch |err| {
        if (!save) {
            panel.clearSelection(host.allocator);
            panel.path[0] = 0;
        }
        panel.report(false, "无法读取所选路径（{t}）。", "Could not read the selected path ({t}).", .{err});
        return;
    };
    defer host.allocator.free(path);
    panel.choosePath(host, path, save);
}

fn choosePath(panel: *Panel, host: *core.Host, path: []const u8, save: bool) void {
    if (path.len >= panel.path.len) {
        if (!save) {
            panel.clearSelection(host.allocator);
            panel.path[0] = 0;
        }
        panel.report(false, "路径过长。请选择较短的路径。", "The path is too long. Choose a shorter path.", .{});
        return;
    }
    const destination = if (save) &panel.job_path else &panel.path;
    @memcpy(destination[0..path.len], path);
    destination[path.len] = 0;
    panel.start(host, if (save) .export_file else .preview);
}

fn timestamp(ms: u64, buffer: *[32]u8) [:0]const u8 {
    if (ms > 253402300799999) return tr("时间未知", "Unknown time");
    return logging.formatDateTimeLocal(buffer, @intCast(ms));
}

const account_col_fracs = [_]f32{ 0.31, 0.26, 0.23, 0.20 };
const account_col_rights = [_]bool{ false, false, false, true };
const file_col_fracs = [_]f32{ 0.37, 0.35, 0.28 };
const file_col_rights = [_]bool{ false, false, true };

pub fn draw(panel: *Panel, host: *core.Host, snapshot: core.Snapshot) void {
    if (panel.dialog) |dialog| {
        if (gui.pyrois_gui_other_popup_open(dialogTitle(dialog))) panel.dismissDialog();
    }
    if (!panel.initialized or (panel.refresh_after_write and !panel.busy())) {
        panel.initialized = true;
        panel.start(host, .refresh);
        if (!panel.busy()) panel.refresh_after_write = false;
    }

    const entries = if (panel.listing) |listing| listing.entries else &.{};
    var tab_buf: [64]u8 = undefined;
    const files_tab = format(&tab_buf, "备份文件 ({d})", "Backup files ({d})", .{entries.len});

    const is_busy = panel.busy();
    const busy_reason: ?[*:0]const u8 = if (is_busy) tr("正在处理账号文件", "Processing account files") else null;

    if (gui.pyrois_gui_v9_begin_topbar("accounts_topbar", tr("账号", "Accounts"))) {
        const seg_labels = [_][*:0]const u8{ tr("账号列表", "Accounts"), files_tab };
        var tab_idx: c_int = if (panel.more_files) 1 else 0;
        if (gui.pyrois_gui_v9_segmented("accounts_tab_seg", &seg_labels, 2, &tab_idx, 30, 0, is_busy, busy_reason)) {
            panel.more_files = (tab_idx == 1);
        }

        const refresh_lbl = tr("刷新", "Refresh");
        const import_lbl = tr("导入…", "Import...");
        const preset_lbl = tr("新建满配号", "Starter account");
        const backup_all_lbl = tr("备份全部", "Back up all");
        const gap_px = gui.pyrois_gui_v9_px(8);
        const total_w =
            gui.pyrois_gui_v9_measure_button_w(refresh_lbl, 62, 30) + gap_px +
            gui.pyrois_gui_v9_measure_button_w(import_lbl, 72, 30) + gap_px +
            gui.pyrois_gui_v9_measure_button_w(preset_lbl, 98, 30) + gap_px +
            gui.pyrois_gui_v9_measure_button_w(backup_all_lbl, 86, 30);
        gui.pyrois_gui_v9_align_right_px(total_w, 30);

        if (gui.pyrois_gui_v9_button("acc_refresh", refresh_lbl, if (is_busy) .disabled else .subtle, 62, 30, busy_reason)) {
            panel.start(host, .refresh);
        }
        gui.pyrois_gui_v9_same_line_gap(8);
        if (gui.pyrois_gui_v9_button("acc_import", import_lbl, if (is_busy) .disabled else .secondary, 72, 30, busy_reason)) {
            panel.requestDialog(.import_file);
            panel.choose(host, false);
            if (!panel.busy()) panel.dismissDialog();
            gui.pyrois_gui_v9_end_topbar();
            return;
        }
        gui.pyrois_gui_v9_same_line_gap(8);
        if (gui.pyrois_gui_v9_button("acc_preset", preset_lbl, if (is_busy) .disabled else .secondary, 98, 30, busy_reason)) {
            @memset(&panel.preset_name, 0);
            std.crypto.secureZero(u8, &panel.preset_password);
            panel.requestDialog(.create_preset);
        }
        gui.pyrois_gui_v9_same_line_gap(8);
        if (gui.pyrois_gui_v9_button("acc_backup_all", backup_all_lbl, if (is_busy) .disabled else .primary, 86, 30, busy_reason)) {
            panel.uid = 0;
            panel.backup_name[0] = 0;
            panel.requestDialog(.create_backup);
        }
    }
    gui.pyrois_gui_v9_end_topbar();

    const stopped = host.done.load(.acquire);
    var early_return = false;
    {
        const visible = gui.pyrois_gui_v9_begin_body("accounts_body", 48.0, true);
        defer gui.pyrois_gui_v9_end_body();
        if (visible) {
            if (is_busy) {
                gui.pyrois_gui_v9_muted_text(tr("正在处理账号文件…", "Processing account files..."));
            } else {
                const avail_w = gui.pyrois_gui_v9_avail_width();
                if (panel.more_files) {
                    const titles = [_][*:0]const u8{
                        tr("备份文件 / 账号", "Backup / Account"),
                        tr("内容与时间", "Contents & Time"),
                        tr("操作", "Actions"),
                    };
                    gui.pyrois_gui_v9_table_header(&titles, &file_col_fracs, &file_col_rights, 3, avail_w);
                    for (entries) |entry| {
                        if (panel.drawFileRow(host, entry, snapshot, stopped)) {
                            early_return = true;
                            break;
                        }
                    }
                    if (!early_return and entries.len == 0) {
                        gui.pyrois_gui_v9_vgap(14);
                        const empty_w = gui.pyrois_gui_v9_begin_soft_well("acc_empty_files", 16, 14, 0);
                        defer gui.pyrois_gui_v9_end_soft_well();
                        if (empty_w) gui.pyrois_gui_v9_muted_text(tr("暂无备份文件。停服自动备份或点击右上角「备份全部」后会在此处列出。", "No backup files yet. Auto-backups on stop or manual backups appear here."));
                    }
                } else {
                    const titles = [_][*:0]const u8{
                        tr("账号 / UID", "Account / UID"),
                        tr("资产概览", "Contents"),
                        tr("最近备份", "Latest backup"),
                        tr("操作", "Actions"),
                    };
                    gui.pyrois_gui_v9_table_header(&titles, &account_col_fracs, &account_col_rights, 4, avail_w);
                    for (panel.accounts) |account| {
                        if (panel.drawRow(host, account, latestForUid(entries, account.uid), false, snapshot, stopped)) {
                            early_return = true;
                            break;
                        }
                    }
                    if (!early_return and panel.accounts.len == 0) {
                        gui.pyrois_gui_v9_vgap(14);
                        const empty_w = gui.pyrois_gui_v9_begin_soft_well("acc_empty_list", 16, 14, 0);
                        defer gui.pyrois_gui_v9_end_soft_well();
                        if (empty_w) gui.pyrois_gui_v9_muted_text(tr("暂无账号。登录游戏后自动创建，或通过右上角「新建满配号」/「导入…」快速添加。", "No accounts yet. Sign in once, create a starter account, or import a package above."));
                    }
                }
            }
        }
    }

    {
        const footer_open = gui.pyrois_gui_v9_begin_sticky_footer("accounts_footer", 48.0);
        defer gui.pyrois_gui_v9_end_sticky_footer();
        if (footer_open) {
            var sum_buf: [160]u8 = undefined;
            const summary = format(&sum_buf, "{d} 个账号 · {d} 份备份文件", "{d} accounts · {d} backup files", .{ panel.accounts.len, entries.len });
            gui.pyrois_gui_v9_muted_text_vc(summary, 28);
            if (panel.message[0] != 0 and (!panel.ok or panel.job != .refresh or panel.retain_write_result)) {
                gui.pyrois_gui_v9_same_line_gap(12);
                const msg_txt = if (i18n.current == .en) &panel.message_en else &panel.message;
                gui.pyrois_gui_v9_status_dot_text_vc(msg_txt, if (panel.ok) .active else .failure, true, 28);
            }
            if (!stopped) {
                const note = tr("恢复或导入需先停止服务器", "Stop the server before restoring or importing");
                const note_w = gui.pyrois_gui_v9_measure_button_w(note, 80, 24);
                gui.pyrois_gui_same_line();
                gui.pyrois_gui_v9_align_right_px(note_w, 28);
                gui.pyrois_gui_v9_muted_text_vc(note, 28);
            }
        }
    }

    if (early_return) return;
    panel.drawDialog(host, snapshot);
}

fn latestForUid(entries: []const Backups.Entry, uid: u32) ?Backups.Entry {
    var latest: ?Backups.Entry = null;
    for (entries) |entry| {
        if (std.mem.startsWith(u8, entry.filename, "before-")) continue;
        const item = entry.summary orelse continue;
        if (item.uid == uid and (latest == null or item.created_ms > latest.?.summary.?.created_ms)) latest = entry;
    }
    return latest;
}

fn backupKindLabel(filename: []const u8) [:0]const u8 {
    if (std.mem.startsWith(u8, filename, "current-")) return tr("自动备份", "Auto backup");
    if (std.mem.startsWith(u8, filename, "backup-")) return tr("手动备份", "Manual backup");
    if (std.mem.startsWith(u8, filename, "before-delete-")) return tr("删号前备份", "Pre-delete backup");
    if (std.mem.startsWith(u8, filename, "before-restore-")) return tr("恢复前备份", "Pre-restore backup");
    if (std.mem.startsWith(u8, filename, "before-content-")) return tr("升级前备份", "Pre-upgrade backup");
    return tr("备份文件", "Backup file");
}

fn drawFileRow(panel: *Panel, host: *core.Host, entry: Backups.Entry, snapshot: core.Snapshot, stopped: bool) bool {
    if (entry.summary) |summary| return panel.drawRow(host, summary, entry, true, snapshot, stopped);
    var id_buffer: [32]u8 = undefined;
    const id = i18n.bufPrintTruncateZ(&id_buffer, "bad-{x}", .{std.hash.Wyhash.hash(0, entry.filename)});
    var title_buffer: [Io.Dir.max_name_bytes + 1]u8 = undefined;
    const title = i18n.bufPrintTruncateZ(&title_buffer, "{s}", .{entry.filename});
    var detail_buffer: [320]u8 = undefined;
    const diag_text = entry.diagnostic();
    const detail = if (diag_text.len != 0)
        format(&detail_buffer, "备份文件损坏（{t} · {s}）", "Corrupted backup ({t} · {s})", .{ entry.failure.?, diag_text })
    else
        format(&detail_buffer, "备份文件损坏（{t}）", "Corrupted backup ({t})", .{entry.failure.?});
    const avail_w = gui.pyrois_gui_v9_avail_width();
    _ = gui.pyrois_gui_v9_badge_vc(tr("已损坏", "Corrupted"), .err, 30);
    gui.pyrois_gui_v9_same_line_gap(8);
    _ = gui.pyrois_gui_v9_elided_text_vc(title, @max(gui.pyrois_gui_v9_px(120), avail_w * 0.45), 30, .end, null, null);
    const del_lbl = tr("删除", "Delete");
    const del_w = gui.pyrois_gui_v9_measure_button_w(del_lbl, 62, 30);
    gui.pyrois_gui_same_line();
    gui.pyrois_gui_v9_align_right_px(del_w, 0);
    if (gui.pyrois_gui_v9_button(id, del_lbl, .danger_ghost, 62, 30, null)) {
        @memcpy(panel.delete_filename[0..entry.filename.len], entry.filename);
        panel.delete_filename[entry.filename.len] = 0;
        panel.requestDialog(.delete_backup);
    }
    gui.pyrois_gui_v9_muted_text(detail);
    gui.pyrois_gui_v9_row_rule(avail_w);
    return false;
}

fn drawRow(panel: *Panel, host: *core.Host, account: Backups.Summary, entry: ?Backups.Entry, file_row: bool, snapshot: core.Snapshot, stopped: bool) bool {
    var id_buffer: [32]u8 = undefined;
    const id_base = if (file_row)
        i18n.bufPrintTruncateZ(&id_buffer, "f{x}", .{std.hash.Wyhash.hash(0, entry.?.filename)})
    else
        i18n.bufPrintTruncateZ(&id_buffer, "a{d}", .{account.uid});

    const is_online = !file_row and snapshot.online and snapshot.player_uid == account.uid;

    var title_buffer: [Io.Dir.max_name_bytes + 96]u8 = undefined;
    const title = if (file_row) (if (Backups.extractLabel(entry.?.filename)) |label|
        format(&title_buffer, "[{s}] · {s} (UID {d})", "[{s}] · {s} (UID {d})", .{ label, std.mem.sliceTo(&account.name, 0), account.uid })
    else
        format(&title_buffer, "{s} · {s} (UID {d})", "{s} · {s} (UID {d})", .{ backupKindLabel(entry.?.filename), std.mem.sliceTo(&account.name, 0), account.uid })) else format(&title_buffer, "{s}  (UID {d})", "{s}  (UID {d})", .{ std.mem.sliceTo(&account.name, 0), account.uid });

    var detail_buffer: [Io.Dir.max_name_bytes + 128]u8 = undefined;
    const detail = if (file_row) (if (account.has_player)
        format(&detail_buffer, "{d} 角色 · {d} 音擎 · {d} 盘 · {s}", "{d} agents · {d} W-E · {d} discs · {s}", .{ account.avatars, account.weapons, account.discs, entry.?.filename })
    else
        format(&detail_buffer, "尚未进入游戏 · {s}", "Not in game yet · {s}", .{entry.?.filename})) else (if (account.has_player)
        format(&detail_buffer, "{d} 角色 · {d} 音擎 · {d} 盘", "{d} / {d} / {d}", .{ account.avatars, account.weapons, account.discs })
    else
        tr("尚未进入游戏", "Not in game"));

    var time_buffer: [32]u8 = undefined;
    var date_buffer: [Io.Dir.max_name_bytes + 96]u8 = undefined;
    const date = if (entry) |file| (if (file_row)
        timestamp(file.summary.?.created_ms, &time_buffer)
    else if (Backups.extractLabel(file.filename)) |label|
        format(&date_buffer, "{s} · {s}", "{s} · {s}", .{ timestamp(file.summary.?.created_ms, &time_buffer), label })
    else
        timestamp(file.summary.?.created_ms, &time_buffer)) else tr("尚未备份", "No backup yet");

    const gap_px = gui.pyrois_gui_v9_px(8);
    var b1_id: [48]u8 = undefined;
    var b2_id: [48]u8 = undefined;
    var b3_id: [48]u8 = undefined;

    const avail_w = gui.pyrois_gui_v9_avail_width();
    const row_h: f32 = 34;
    const title_max_w = @max(
        gui.pyrois_gui_v9_px(110),
        avail_w * (if (file_row) file_col_fracs[0] else account_col_fracs[0]) - gui.pyrois_gui_v9_px(if (is_online) 28 else 12),
    );
    gui.pyrois_gui_v9_set_cursor_x_rel(gui.pyrois_gui_v9_px(4));
    if (is_online) {
        gui.pyrois_gui_v9_status_dot_text_vc("", .active, true, row_h);
        gui.pyrois_gui_v9_same_line_gap(0);
    }
    _ = gui.pyrois_gui_v9_elided_text_sized_vc(title, title_max_w, row_h, if (file_row) 15.8 else 17.0, true, false, .end);

    if (!file_row) {
        const col2_w = @max(gui.pyrois_gui_v9_px(90), avail_w * account_col_fracs[1] - gui.pyrois_gui_v9_px(14));
        const col3_w = @max(gui.pyrois_gui_v9_px(90), avail_w * account_col_fracs[2] - gui.pyrois_gui_v9_px(14));
        gui.pyrois_gui_same_line();
        gui.pyrois_gui_v9_set_cursor_x_rel(avail_w * account_col_fracs[0] + gui.pyrois_gui_v9_px(8));
        _ = gui.pyrois_gui_v9_elided_text_sized_vc(detail, col2_w, row_h, 15.8, false, false, .end);
        gui.pyrois_gui_same_line();
        gui.pyrois_gui_v9_set_cursor_x_rel(avail_w * (account_col_fracs[0] + account_col_fracs[1]) + gui.pyrois_gui_v9_px(8));
        _ = gui.pyrois_gui_v9_elided_text_sized_vc(date, col3_w, row_h, 15.2, false, true, .end);
    } else {
        gui.pyrois_gui_same_line();
        gui.pyrois_gui_v9_set_cursor_x_rel(avail_w * file_col_fracs[0] + gui.pyrois_gui_v9_px(8));
        _ = gui.pyrois_gui_v9_elided_text_sized_vc(detail, @max(gui.pyrois_gui_v9_px(80), avail_w * file_col_fracs[1] - gui.pyrois_gui_v9_px(16)), row_h, 15.0, false, false, .middle_path);
    }

    if (!file_row) {
        const bak_lbl = tr("备份", "Back up");
        const del_lbl = tr("删除", "Delete");
        const btns_w = gui.pyrois_gui_v9_measure_button_w(bak_lbl, 64, 34) + gap_px + gui.pyrois_gui_v9_measure_button_w(del_lbl, 64, 34);
        gui.pyrois_gui_same_line();
        gui.pyrois_gui_v9_align_right_in_px(avail_w - gui.pyrois_gui_v9_px(4), btns_w);
        if (gui.pyrois_gui_v9_button(i18n.bufPrintTruncateZ(&b1_id, "bak_{s}", .{id_base}), bak_lbl, .secondary, 64, 34, null)) {
            panel.uid = account.uid;
            panel.backup_name[0] = 0;
            panel.requestDialog(.create_backup);
            return false;
        }
        gui.pyrois_gui_v9_same_line_gap(8);
        if (gui.pyrois_gui_v9_button(i18n.bufPrintTruncateZ(&b2_id, "del_{s}", .{id_base}), del_lbl, .danger_ghost, 64, 34, null)) {
            panel.uid = account.uid;
            panel.requestDialog(.delete_account);
            panel.start(host, .inspect_deletion);
            return true;
        }
    } else {
        const exp_lbl = tr("导出", "Export");
        const res_lbl = tr("恢复", "Restore");
        const del_lbl = tr("删除", "Delete");
        const has_pkg = entry != null;
        const restore_disabled = !has_pkg or !stopped;
        const restore_reason: ?[*:0]const u8 = if (!has_pkg) tr("无有效备份包", "No valid package") else if (!stopped) tr("请先停止服务器再恢复备份", "Stop the server before restoring a backup") else null;
        const btns_w =
            gui.pyrois_gui_v9_measure_button_w(exp_lbl, 58, 34) + gap_px +
            gui.pyrois_gui_v9_measure_button_w(res_lbl, 58, 34) + gap_px +
            gui.pyrois_gui_v9_measure_button_w(del_lbl, 58, 34);
        gui.pyrois_gui_same_line();
        gui.pyrois_gui_v9_align_right_in_px(avail_w - gui.pyrois_gui_v9_px(4), btns_w);
        if (gui.pyrois_gui_v9_button(i18n.bufPrintTruncateZ(&b1_id, "exp_{s}", .{id_base}), exp_lbl, if (!has_pkg) .disabled else .secondary, 58, 34, if (!has_pkg) tr("无有效备份包", "No valid package") else null)) {
            const selected = entry orelse return false;
            panel.clearSelection(host.allocator);
            _ = std.fmt.bufPrintSentinel(&panel.path, "{s}{c}{s}", .{ panel.backup_dir.?, std.fs.path.sep, selected.filename }, 0) catch {
                panel.report(false, "备份路径过长。", "Backup path too long.", .{});
                return true;
            };
            panel.choose(host, true);
            return true;
        }
        gui.pyrois_gui_v9_same_line_gap(8);
        if (gui.pyrois_gui_v9_button(i18n.bufPrintTruncateZ(&b2_id, "res_{s}", .{id_base}), res_lbl, if (restore_disabled) .disabled else .danger_ghost, 58, 34, restore_reason)) {
            const selected = entry orelse return false;
            _ = std.fmt.bufPrintSentinel(&panel.path, "{s}{c}{s}", .{ panel.backup_dir.?, std.fs.path.sep, selected.filename }, 0) catch {
                panel.report(false, "备份路径过长。", "Backup path too long.", .{});
                return true;
            };
            panel.requestDialog(.restore);
            panel.start(host, .preview);
            return true;
        }
        gui.pyrois_gui_v9_same_line_gap(8);
        if (gui.pyrois_gui_v9_button(i18n.bufPrintTruncateZ(&b3_id, "fdel_{s}", .{id_base}), del_lbl, .danger_ghost, 58, 34, null)) {
            const selected = entry orelse return false;
            @memcpy(panel.delete_filename[0..selected.filename.len], selected.filename);
            panel.delete_filename[selected.filename.len] = 0;
            panel.requestDialog(.delete_backup);
            return false;
        }
        gui.pyrois_gui_v9_muted_text(date);
    }

    gui.pyrois_gui_v9_row_rule(avail_w);
    return false;
}

fn drawDetails(package: *const Backups.Package) void {
    var buffer: [512]u8 = undefined;
    const summary = package.summary;
    gui.pyrois_gui_v9_section_label(&summary.name);
    gui.pyrois_gui_muted(if (summary.has_player)
        format(&buffer, "UID {d} · 已有玩家存档", "UID {d} · player save included", .{summary.uid})
    else
        format(&buffer, "账号 ID {d} · 尚无玩家存档", "Account ID {d} · no player save yet", .{summary.uid}));
    var time_buffer: [32]u8 = undefined;
    gui.pyrois_gui_muted(format(&buffer, "备份时间  {s}", "Backed up  {s}", .{timestamp(summary.created_ms, &time_buffer)}));
    gui.pyrois_gui_v9_status_dot_text(tr("完整性校验通过", "Integrity check passed"), .active, true);
    gui.pyrois_gui_v9_vgap(4);
    gui.pyrois_gui_v9_hairline(true);
    gui.pyrois_gui_v9_section_label(tr("账号资产", "Account contents"));
    gui.pyrois_gui_v9_vgap(4);
    const labels = [_][:0]const u8{ tr("角色", "Agents"), tr("音擎", "W-Engines"), tr("驱动盘", "Drive Discs"), tr("邦布", "Bangboo"), tr("快速配队", "Quick teams") };
    const counts = [_]usize{ summary.avatars, summary.weapons, summary.discs, summary.buddies, summary.teams };
    const cell_w = gui.pyrois_gui_v9_px(96);
    for (labels, counts, 0..) |label, count, i| {
        if (i != 0) gui.pyrois_gui_v9_same_line_gap(10);
        const value = i18n.bufPrintTruncateZ(&buffer, "{d}", .{count});
        gui.pyrois_gui_v9_hero_metric(label, value, null, cell_w);
    }
    gui.pyrois_gui_v9_hairline(true);
    gui.pyrois_gui_v9_section_label(tr("文件信息", "File information"));
    gui.pyrois_gui_muted(format(&buffer, "账号包  ·  Pyrois v{d}  ·  {d} 字节", "Package  ·  Pyrois v{d}  ·  {d} bytes", .{ Backups.version, package.bytes.len }));
    var name_buffer: [32]u8 = undefined;
    gui.pyrois_gui_muted(format(&buffer, "存档  ·  {s}  ·  v{d}  ·  {d} 字节", "Save  ·  {s}  ·  v{d}  ·  {d} bytes", .{ core.Store.filename(summary.uid, &name_buffer), core.Store.schema_version, package.bytes.len - Backups.header_size }));
}

fn drawDialog(panel: *Panel, host: *core.Host, snapshot: core.Snapshot) void {
    const dialog = panel.dialog orelse return;
    const missing = switch (dialog) {
        .create_backup, .create_preset => false,
        .delete_account => panel.deletion == null,
        .delete_backup => panel.delete_filename[0] == 0,
        .import_file, .restore => panel.package == null,
    };
    if (missing) {
        panel.dismissDialog();
        return;
    }
    const title = dialogTitle(dialog);
    if (panel.open_requested) {
        gui.pyrois_gui_open_popup(title);
        panel.open_requested = false;
    }
    var open = true;
    if (gui.pyrois_gui_begin_sized_popup(title, if (dialog == .create_backup) 500 else 620, 0, &open)) {
        defer gui.pyrois_gui_end_popup();
        if (dialog == .create_backup) {
            var target_buf: [128]u8 = undefined;
            if (panel.uid == 0) {
                gui.pyrois_gui_text(format(&target_buf, "备份目标：全部账号（共 {d} 个）", "Target: All accounts ({d})", .{panel.accounts.len}));
            } else {
                var acc_name: []const u8 = "";
                for (panel.accounts) |acc| if (acc.uid == panel.uid) {
                    acc_name = std.mem.sliceTo(&acc.name, 0);
                    break;
                };
                gui.pyrois_gui_text(format(&target_buf, "备份目标：{s} (UID {d})", "Target: {s} (UID {d})", .{ acc_name, panel.uid }));
            }
            gui.pyrois_gui_v9_vgap(4);
            _ = gui.pyrois_gui_input_text(tr("备份名称（可选）", "Backup name (optional)"), &panel.backup_name, panel.backup_name.len + 1);
            gui.pyrois_gui_muted(tr("例如：抽卡前、深渊配装；留空则仅按时间自动命名。", "Example: before-pulls, spiral-team; leave blank for timestamp only."));
            gui.pyrois_gui_v9_vgap(4);
            gui.pyrois_gui_v9_hairline(true);
            gui.pyrois_gui_v9_vgap(4);
            const cancel_lbl = tr("取消", "Cancel");
            const ok_lbl = tr("确认备份", "Start backup");
            gui.pyrois_gui_v9_align_right_px(gui.pyrois_gui_v9_measure_button_w(cancel_lbl, 80, 32) + gui.pyrois_gui_v9_px(8) + gui.pyrois_gui_v9_measure_button_w(ok_lbl, 96, 32), 0);
            if (gui.pyrois_gui_v9_button("bak_modal_cancel", cancel_lbl, .secondary, 80, 32, null)) {
                open = false;
                gui.pyrois_gui_close_popup();
            }
            gui.pyrois_gui_v9_same_line_gap(8);
            if (gui.pyrois_gui_v9_button("bak_modal_confirm", ok_lbl, .primary, 96, 32, null)) {
                panel.job_label = panel.backup_name;
                panel.backup_name[0] = 0;
                panel.dismissDialog();
                gui.pyrois_gui_close_popup();
                panel.start(host, .backup);
                return;
            }
        } else if (dialog == .create_preset) {
            const desc = tr("新建一个预制满配账号：解锁全部 66 名可游玩角色（全员 60 级 / 核心 F / 技能满级），并为全员配置对应专武（限定 S 与佩洛伊斯 0+1、常驻 S 2+1、A 级 6+5）及 396 张 15 级 S 级已锁定定制驱动盘。", "Creates a pre-built starter account with all 66 playable agents (Lv.60 / Core F / Max skills), signature W-Engines & Mindscapes (Limited S & Pelois 0+1, Standard S 2+1, A-rank 6+5), and 396 locked custom S+15 Drive Discs.");
            gui.pyrois_gui_text_wrapped(desc.ptr, desc.len);
            gui.pyrois_gui_v9_vgap(4);
            _ = gui.pyrois_gui_input_text(tr("登录账号名", "Login name"), &panel.preset_name, panel.preset_name.len + 1);
            _ = gui.pyrois_gui_input_password(tr("登录密码", "Password"), &panel.preset_password, panel.preset_password.len + 1);
            const name_slice = std.mem.sliceTo(&panel.preset_name, 0);
            const pw_slice = std.mem.sliceTo(&panel.preset_password, 0);
            var issue: ImportDraftIssue = .none;
            if (name_slice.len == 0) {
                issue = .name_invalid_utf8;
            } else {
                core.Store.validateName(name_slice) catch |err| switch (err) {
                    error.NameTooLong => issue = .name_too_long,
                    error.InvalidAccountName => issue = .name_invalid_utf8,
                };
            }
            if (issue == .none) {
                for (panel.accounts) |acc| {
                    if (std.mem.eql(u8, std.mem.sliceTo(&acc.name, 0), name_slice)) {
                        issue = .name_conflict_existing;
                        break;
                    }
                }
            }
            if (issue == .none) {
                if (pw_slice.len == 0) issue = .password_empty else if (!std.unicode.utf8ValidateSlice(pw_slice)) issue = .password_invalid_utf8;
            }
            switch (issue) {
                .none => {},
                .name_conflict_existing => gui.pyrois_gui_text(tr("目标目录已存在同名账号。", "An account with this name already exists.")),
                .name_too_long => gui.pyrois_gui_text(tr("账号名最多 31 字节。", "Account name may be at most 31 bytes.")),
                .name_invalid_utf8 => if (name_slice.len != 0) gui.pyrois_gui_text(tr("账号名须为有效 UTF-8 文本。", "Account name must be valid UTF-8.")),
                .password_empty => gui.pyrois_gui_text(tr("请输入登录密码。", "Enter a password.")),
                .password_invalid_utf8 => gui.pyrois_gui_text(tr("密码须为有效 UTF-8 文本。", "Password must be valid UTF-8.")),
                .name_conflict_requires_new => unreachable,
            }
            gui.pyrois_gui_v9_vgap(4);
            gui.pyrois_gui_v9_hairline(true);
            gui.pyrois_gui_v9_vgap(4);
            const create_disabled = !host.done.load(.acquire) or issue != .none;
            const create_reason: ?[*:0]const u8 = if (!host.done.load(.acquire)) tr("请先停止服务并等待保存完成", "Stop the service first") else if (issue != .none) tr("请先修正账号名或密码", "Fix the login name or password first") else null;
            const cancel_lbl = tr("取消", "Cancel");
            const create_lbl = tr("立即创建###confirm_create_preset", "Create###confirm_create_preset");
            gui.pyrois_gui_v9_align_right_px(gui.pyrois_gui_v9_measure_button_w(cancel_lbl, 80, 32) + gui.pyrois_gui_v9_px(8) + gui.pyrois_gui_v9_measure_button_w(create_lbl, 96, 32), 0);
            if (gui.pyrois_gui_v9_button("bak_modal_cancel", cancel_lbl, .secondary, 80, 32, null)) {
                open = false;
                gui.pyrois_gui_close_popup();
            }
            gui.pyrois_gui_v9_same_line_gap(8);
            if (gui.pyrois_gui_v9_button("preset_modal_create", create_lbl, if (create_disabled) .disabled else .primary, 96, 32, create_reason)) {
                panel.dismissDialog();
                gui.pyrois_gui_close_popup();
                panel.start(host, .create_preset);
                return;
            }
        } else if (dialog == .delete_backup) {
            const name = std.mem.sliceTo(&panel.delete_filename, 0);
            var buffer: [Io.Dir.max_name_bytes + 96]u8 = undefined;
            gui.pyrois_gui_text(format(&buffer, "备份文件：{s}", "Backup file: {s}", .{name}));
            if (panel.backup_dir) |dir| {
                gui.pyrois_gui_muted(tr("所在目录", "Backup folder"));
                gui.pyrois_gui_text_wrapped(dir.ptr, dir.len);
            }
            const warning = tr("将从磁盘永久删除此备份文件，此操作不可撤销。", "Permanently delete this backup file from disk. This cannot be undone.");
            gui.pyrois_gui_text_wrapped(warning.ptr, warning.len);
            gui.pyrois_gui_v9_vgap(4);
            gui.pyrois_gui_v9_hairline(true);
            gui.pyrois_gui_v9_vgap(4);
            const cancel_lbl = tr("取消", "Cancel");
            const del_lbl = tr("确认删除", "Delete backup");
            gui.pyrois_gui_v9_align_right_px(gui.pyrois_gui_v9_measure_button_w(cancel_lbl, 80, 32) + gui.pyrois_gui_v9_px(8) + gui.pyrois_gui_v9_measure_button_w(del_lbl, 96, 32), 0);
            if (gui.pyrois_gui_v9_button("bak_modal_cancel", cancel_lbl, .secondary, 80, 32, null)) {
                open = false;
                gui.pyrois_gui_close_popup();
            }
            gui.pyrois_gui_v9_same_line_gap(8);
            if (gui.pyrois_gui_v9_button("del_bak_confirm", del_lbl, .danger, 96, 32, null)) {
                panel.start(host, .delete_backup);
                panel.delete_filename[0] = 0;
                panel.dismissDialog();
                gui.pyrois_gui_close_popup();
                return;
            }
        } else if (dialog == .delete_account) {
            const account = panel.deletion.?.account;
            var buffer: [256]u8 = undefined;
            gui.pyrois_gui_text(format(&buffer, "登录账号：{s} · UID {d}", "Login: {s} / UID {d}", .{ std.mem.sliceTo(&account.name, 0), account.uid }));
            const directory = panel.listedDataDir().?;
            gui.pyrois_gui_muted(tr("目标数据目录", "Target data directory"));
            gui.pyrois_gui_text_wrapped(directory.ptr, directory.len);
            const impact = tr("将移除此账号的登录记录和全部进度。删除前会自动生成安全备份，可随时在「备份文件」中恢复。", "Removes the account's login record and progress. A safety backup is created first and can be restored from Backup files.");
            gui.pyrois_gui_text_wrapped(impact.ptr, impact.len);
            const unavailable = if (snapshot.online and snapshot.player_uid == account.uid)
                tr("此账号正在游戏中，请退出该账号并等待保存后再删除。", "This account is online. Sign out and wait for saving to finish before deleting.")
            else if (!host.done.load(.acquire) and snapshot.state != .running)
                tr("服务状态正在切换或仍有保存操作，请等待完成后再删除。", "Wait for the service transition and pending saves to finish before deleting.")
            else
                null;
            if (unavailable) |reason| gui.pyrois_gui_text(reason);
            gui.pyrois_gui_v9_vgap(4);
            gui.pyrois_gui_v9_hairline(true);
            gui.pyrois_gui_v9_vgap(4);
            const unavailable_ptr: ?[*:0]const u8 = if (unavailable) |r| r.ptr else null;
            const cancel_lbl = tr("取消", "Cancel");
            const del_lbl = tr("确认删除账号", "Confirm deletion");
            gui.pyrois_gui_v9_align_right_px(gui.pyrois_gui_v9_measure_button_w(cancel_lbl, 80, 32) + gui.pyrois_gui_v9_px(8) + gui.pyrois_gui_v9_measure_button_w(del_lbl, 108, 32), 0);
            if (gui.pyrois_gui_v9_button("bak_modal_cancel", cancel_lbl, .secondary, 80, 32, null)) {
                open = false;
                gui.pyrois_gui_close_popup();
            }
            gui.pyrois_gui_v9_same_line_gap(8);
            if (gui.pyrois_gui_v9_button("del_acc_confirm", del_lbl, if (unavailable != null) .disabled else .danger, 108, 32, unavailable_ptr)) {
                panel.dismissDialog();
                gui.pyrois_gui_close_popup();
                panel.start(host, .delete_account);
                return;
            }
        } else {
            panel.drawConfirmation(host, &panel.package.?);
            if (panel.busy()) return;
            gui.pyrois_gui_v9_same_line_gap(8);
            if (gui.pyrois_gui_v9_button("bak_modal_cancel", tr("取消", "Cancel"), .secondary, 80, 32, null)) {
                open = false;
                gui.pyrois_gui_close_popup();
            }
        }
    } else if (open) {
        open = false;
    }
    if (!open) {
        panel.dismissDialog();
        panel.clearSelection(host.allocator);
    }
}

fn drawConfirmation(panel: *Panel, host: *core.Host, package: *const Backups.Package) void {
    var buffer: [512]u8 = undefined;
    gui.pyrois_gui_text(format(&buffer, "来源账号：{s} · UID：{d}", "Source account: {s} · UID: {d}", .{ std.mem.sliceTo(&package.summary.name, 0), package.summary.uid }));
    const source = std.mem.sliceTo(&panel.path, 0);
    gui.pyrois_gui_text_wrapped(source.ptr, source.len);
    if (gui.pyrois_gui_disclosure(tr("账号包详情", "Package details"))) {
        drawDetails(package);
        gui.pyrois_gui_v9_vgap(6);
        if (gui.pyrois_gui_v9_button("bak_export_pkg", tr("导出此包…", "Export package..."), .subtle, 84, 28, null)) {
            panel.choose(host, true);
            if (panel.busy()) panel.open_requested = true;
            return;
        }
    }
    if (panel.target) |target| {
        gui.pyrois_gui_muted(tr("目标数据目录", "Target data directory"));
        gui.pyrois_gui_text_wrapped(target.path.ptr, target.path.len);
        switch (target.status) {
            .blocked => |err| {
                if (target.import_new) |info| {
                    panel.import_as_new = true;
                    const reason = switch (err) {
                        error.AccountUidConflict => format(&buffer, "本地已有其他账号占用 UID {d}，无法覆盖原账号。可改为作为新账号导入：", "Another local account uses UID {d}, so overwriting is blocked. Import as a new account instead:", .{package.summary.uid}),
                        error.AccountNameConflict => format(&buffer, "本地已存在同名账号「{s}」，无法直接恢复。请指定新账号名后作为新账号导入：", "An account named \"{s}\" already exists here. Enter a new login name to import as a new account:", .{std.mem.sliceTo(&package.summary.name, 0)}),
                        else => format(&buffer, "无法恢复到原账号（{t}）。可改为作为新账号导入：", "Cannot restore to the original slot ({t}). Import as a new account instead:", .{err}),
                    };
                    gui.pyrois_gui_text_wrapped(reason.ptr, reason.len);
                    panel.drawImportAsNewSection(host, package, info);
                } else {
                    const warning = format(&buffer, "无法恢复到此目录（{t}）。", "Cannot restore to this folder ({t}).", .{err});
                    gui.pyrois_gui_text_wrapped(warning.ptr, warning.len);
                }
            },
            .ready => |preview| {
                if (preview.target_damaged) |reason| {
                    const warning = format(&buffer, "目标文件已损坏（{t}），无法保留其登录凭据。", "The target file is damaged ({t}); its credentials cannot be preserved.", .{reason});
                    gui.pyrois_gui_text(warning);
                }
                if (target.import_new != null) {
                    gui.pyrois_gui_checkbox(tr("作为新账号导入（分配新 UID）###import_as_new", "Import as new account (allocate new UID)###import_as_new"), &panel.import_as_new);
                } else {
                    panel.import_as_new = false;
                }
                if (panel.import_as_new) {
                    panel.drawImportAsNewSection(host, package, target.import_new.?);
                } else {
                    if (preview.replaces_existing) {
                        gui.pyrois_gui_checkbox(tr("同时恢复包内登录凭据###restore_credentials", "Use sign-in credentials from the package###restore_credentials"), &panel.restore_credentials);
                        gui.pyrois_gui_text(if (panel.restore_credentials)
                            tr("将替换进度和登录凭据；之后请使用备份时的账号密码。", "Replaces progress and credentials; sign in with the backup's credentials afterwards.")
                        else if (preview.target_damaged != null)
                            tr("目标凭据已损坏，请勾选上方选项后再恢复。", "Target credentials are damaged. Check the option above to restore.")
                        else
                            tr("仅替换角色与背包进度，保留当前密码。覆盖前会自动保存一份安全备份。", "Replaces progress while keeping current credentials, and saves a safety copy first."));
                    } else gui.pyrois_gui_text(tr("将导入为新账号，使用包内账号名与密码。", "Imports as a new account with the package's login and credentials."));
                    if (!host.done.load(.acquire)) gui.pyrois_gui_text(tr("请先停止服务并等待保存完成。", "Stop the service and wait for saving to finish."));
                    const restore_disabled = !host.done.load(.acquire) or (preview.target_damaged != null and !panel.restore_credentials);
                    const restore_reason: ?[*:0]const u8 = if (!host.done.load(.acquire)) tr("请先停止服务并等待保存完成", "Stop the service and wait for saving to finish") else if (preview.target_damaged != null and !panel.restore_credentials) tr("目标凭据已损坏，请先勾选恢复包内凭据", "Target credentials are damaged; check the option above") else null;
                    const confirm_lbl = if (panel.dialog == .import_file) tr("导入", "Import") else tr("恢复", "Restore");
                    if (gui.pyrois_gui_v9_button("bak_restore_confirm", confirm_lbl, if (restore_disabled) .disabled else .danger, 84, 30, restore_reason)) {
                        panel.dismissDialog();
                        gui.pyrois_gui_close_popup();
                        panel.start(host, .restore);
                    }
                }
            },
        }
    } else gui.pyrois_gui_text(tr("无法核对目标目录。", "Target folder unavailable."));
}

const ImportDraftIssue = enum {
    none,
    name_conflict_requires_new,
    name_conflict_existing,
    name_too_long,
    name_invalid_utf8,
    password_empty,
    password_invalid_utf8,
};

fn validateImportAsNewDraft(panel: *const Panel, package: *const Backups.Package, info: Backups.ImportAsNewPreview) ImportDraftIssue {
    const entered_name = std.mem.sliceTo(&panel.import_name, 0);
    const package_name = std.mem.sliceTo(&package.summary.name, 0);
    if (entered_name.len == 0) {
        if (info.package_name_conflict) return .name_conflict_requires_new;
    } else {
        core.Store.validateName(entered_name) catch |err| switch (err) {
            error.NameTooLong => return .name_too_long,
            error.InvalidAccountName => return .name_invalid_utf8,
        };
        if (std.mem.eql(u8, entered_name, package_name) and info.package_name_conflict) return .name_conflict_existing;
        for (panel.accounts) |account| {
            if (std.mem.eql(u8, std.mem.sliceTo(&account.name, 0), entered_name)) return .name_conflict_existing;
        }
    }
    if (panel.import_custom_password) {
        const password = std.mem.sliceTo(&panel.import_password, 0);
        if (password.len == 0) return .password_empty;
        if (!std.unicode.utf8ValidateSlice(password)) return .password_invalid_utf8;
    }
    return .none;
}

fn drawImportAsNewSection(panel: *Panel, host: *core.Host, package: *const Backups.Package, info: Backups.ImportAsNewPreview) void {
    var buffer: [512]u8 = undefined;
    const summary = format(&buffer, "将分配新 UID：{d}（原 UID {d}；同步重映射账号与玩家 UID，不覆盖现有账号）。", "Will allocate new UID {d} (source UID {d}; remaps account and player UIDs without overwriting existing saves).", .{ info.next_uid, package.summary.uid });
    gui.pyrois_gui_text_wrapped(summary.ptr, summary.len);
    _ = gui.pyrois_gui_input_text(if (info.package_name_conflict)
        tr("新账号名（必填）", "New login name (required)")
    else
        tr("新账号名（可选，留空沿用原名）", "New login name (optional)"), &panel.import_name, panel.import_name.len + 1);
    const was_custom_pw = panel.import_custom_password;
    gui.pyrois_gui_checkbox(tr("设置新的登录密码###import_custom_pw", "Set a new password###import_custom_pw"), &panel.import_custom_password);
    if (was_custom_pw and !panel.import_custom_password) std.crypto.secureZero(u8, &panel.import_password);
    if (panel.import_custom_password) {
        _ = gui.pyrois_gui_input_password(tr("新登录密码", "New password"), &panel.import_password, panel.import_password.len + 1);
    } else {
        gui.pyrois_gui_muted(tr("保留备份包内的原登录密码（并生成新会话令牌）。", "Keeps the password from the backup package (and issues a new token)."));
    }
    const issue = validateImportAsNewDraft(panel, package, info);
    switch (issue) {
        .none => {},
        .name_conflict_requires_new => gui.pyrois_gui_text(tr("目标目录已存在同名账号，请输入新的登录账号名。", "Target folder already has an account with this name. Enter a new login name.")),
        .name_conflict_existing => gui.pyrois_gui_text(tr("该账号名在目标目录中已存在，请换一个名称。", "That login name already exists in the target folder.")),
        .name_too_long => gui.pyrois_gui_text(tr("账号名最多 31 字节。", "Account names may be at most 31 bytes.")),
        .name_invalid_utf8 => gui.pyrois_gui_text(tr("账号名须为有效 UTF-8 文本。", "Account name must be valid UTF-8.")),
        .password_empty => gui.pyrois_gui_text(tr("请输入新密码，或取消勾选以保留原密码。", "Enter a new password, or uncheck to keep the original password.")),
        .password_invalid_utf8 => gui.pyrois_gui_text(tr("密码须为有效 UTF-8 文本。", "Password must be valid UTF-8.")),
    }
    if (!host.done.load(.acquire)) gui.pyrois_gui_text(tr("请先停止服务并等待保存完成。", "Stop the service and wait for saving to finish."));
    const imp_disabled = !host.done.load(.acquire) or issue != .none;
    const imp_reason: ?[*:0]const u8 = if (!host.done.load(.acquire)) tr("请先停止服务并等待保存完成", "Stop the service and wait for saving to finish") else if (issue != .none) tr("请先修正账号名或密码", "Fix the login name or password first") else null;
    if (gui.pyrois_gui_v9_button("confirm_import_new", tr("作为新账号导入###confirm_import_new", "Import as new account###confirm_import_new"), if (imp_disabled) .disabled else .primary, 120, 30, imp_reason)) {
        panel.dismissDialog();
        gui.pyrois_gui_close_popup();
        panel.start(host, .import_as_new);
    }
}

test "backup results retain both languages and original service messages" {
    const previous_language = i18n.current;
    defer i18n.current = previous_language;
    i18n.current = .en;
    var panel: Panel = .{};
    panel.report(true, "已备份 {d} 个账号。", "Backed up {d} accounts.", .{@as(u32, 2)});
    try std.testing.expectEqualStrings("已备份 2 个账号。", std.mem.sliceTo(&panel.message, 0));
    try std.testing.expectEqualStrings("Backed up 2 accounts.", std.mem.sliceTo(&panel.message_en, 0));

    var host: core.Host = .{ .io = std.testing.io, .allocator = std.testing.allocator, .config_path = "unused" };
    const original = "已保存并备份 2 个账号";
    @memcpy(host.view.admin_result[0..original.len], original);
    host.view.admin_ok = true;
    panel.pending_host = true;
    panel.poll(&host, host.snapshot());
    try std.testing.expect(!panel.busy());
    try std.testing.expect(panel.refresh_after_write);
    try std.testing.expect(panel.ok);
    try std.testing.expectEqualStrings("Original service result: " ++ original, std.mem.sliceTo(&panel.message_en, 0));
    i18n.current = .zh_cn;
    try std.testing.expectEqualStrings("服务原始结果：" ++ original, std.mem.sliceTo(&panel.message, 0));
}

test "account row actions use the latest valid package for that UID" {
    const entries = [_]Backups.Entry{
        .{ .filename = "new-other.pbackup", .summary = .{ .uid = 8, .created_ms = 200, .has_player = true }, .failure = null },
        .{ .filename = "before-restore-7.pbackup", .summary = .{ .uid = 7, .created_ms = 300, .has_player = true }, .failure = null },
        .{ .filename = "new-picked.pbackup", .summary = .{ .uid = 7, .created_ms = 150, .has_player = true }, .failure = null },
        .{ .filename = "broken.pbackup", .summary = null, .failure = error.InvalidBackupHeader },
        .{ .filename = "older-picked.pbackup", .summary = .{ .uid = 7, .created_ms = 100, .has_player = true }, .failure = null },
    };
    try std.testing.expectEqualStrings("new-picked.pbackup", latestForUid(&entries, 7).?.filename);
    try std.testing.expectEqualStrings("new-other.pbackup", latestForUid(&entries, 8).?.filename);
    try std.testing.expect(latestForUid(&entries, 9) == null);
}

test "running account deletion submits the reviewed offline UID to its owning service" {
    const a = std.testing.allocator;
    var host: core.Host = .{
        .io = std.testing.io,
        .allocator = a,
        .config_path = "unused",
        .running_data_dir = "test-data",
        .view = .{ .state = .running, .online = true, .player_uid = 4 },
    };
    host.done.store(false, .release);
    const selection: Backups.Deletion = .{ .account = .{ .uid = 4, .has_player = true }, .fingerprint = @splat(12) };
    try std.testing.expectError(error.DeletionPreviewDirectoryRequired, host.submit(.{ .delete_account = selection }));
    var panel: Panel = .{ .uid = 4, .deletion = selection, .backup_dir = try std.fs.path.join(a, &.{ "test-data", "backups" }) };
    defer panel.deinit(&host);
    panel.start(&host, .delete_account);
    try std.testing.expect(!panel.busy() and !panel.ok and host.pending_command == null);
    try std.testing.expect(std.mem.find(u8, std.mem.sliceTo(&panel.message_en, 0), "online") != null);
    host.view.online = false;
    host.running_data_dir = "other-data";
    panel.start(&host, .delete_account);
    try std.testing.expect(!panel.busy() and !panel.ok and host.pending_command == null);
    host.running_data_dir = "test-data";
    panel.start(&host, .delete_account);
    try std.testing.expect(panel.pending_host and panel.future == null);
    try std.testing.expectEqualDeep(selection, host.pending_command.?.delete_account);
    try std.testing.expect(panel.deletion == null);
}

fn runTestJob(panel: *Panel, host: *core.Host, job: Job) !void {
    panel.start(host, job);
    try std.testing.expect(panel.future != null);
    panel.future.?.await(host.io);
    panel.poll(host, host.snapshot());
}

test "a backup row cannot write to the same UID in a different data directory" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const assets_path = try Io.Dir.cwd().realPathFileAlloc(io, "assets/phlegon", a);
    defer a.free(assets_path);
    const assets_dir = try Io.Dir.openDirAbsolute(io, assets_path, .{});
    defer assets_dir.close(io);
    var assets = try game.Assets.loadForSaveValidation(a, io, assets_dir);
    defer assets.deinit();
    for ([_][]const u8{ "first", "second" }, [_][]const u8{ "Alice", "Bob" }) |path, name| {
        const data = try tmp.dir.createDirPathOpen(io, path, .{ .open_options = .{ .iterate = true } });
        defer data.close(io);
        var store = try core.Store.open(a, io, data, &assets);
        defer store.deinit();
        const account = try store.createOrLogin(name, "test-password");
        try std.testing.expectEqual(1, account.data.id);
        if (std.mem.eql(u8, name, "Alice")) _ = try Backups.create(&store, account.data.id, true);
    }
    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);
    const config_path = try std.fs.path.join(a, &.{ root, "config.zon" });
    defer a.free(config_path);
    var paths: core.Config.Paths = .{ .data_dir = "first", .assets_dir = assets_path, .keys_path = "unused.keys", .client_secret_path = "unused.secret" };
    try core.Config.savePaths(a, io, config_path, paths);
    var host: core.Host = .{ .io = io, .allocator = a, .config_path = config_path };
    var panel: Panel = .{ .initialized = true };
    defer panel.deinit(&host);
    try runTestJob(&panel, &host, .refresh);
    try std.testing.expectEqualStrings("Alice", std.mem.sliceTo(&panel.accounts[0].name, 0));
    panel.uid = 1;
    try runTestJob(&panel, &host, .inspect_deletion);
    try std.testing.expect(panel.deletion != null);
    host.done.store(false, .release);
    panel.start(&host, .delete_account);
    try std.testing.expect(!panel.busy() and !panel.ok);
    host.done.store(true, .release);
    {
        const first = try tmp.dir.openDir(io, "first", .{});
        defer first.close(io);
        var other_instance = try core.Store.Lease.acquire(io, first);
        defer other_instance.release(io);
        try runTestJob(&panel, &host, .delete_account);
        try std.testing.expect(!panel.ok);
        try first.access(io, "account-1.pyrois", .{});
    }

    paths.data_dir = "second";
    try core.Config.savePaths(a, io, config_path, paths);
    try runTestJob(&panel, &host, .delete_account);
    try std.testing.expect(!panel.ok);
    try runTestJob(&panel, &host, .inspect_deletion);
    try std.testing.expect(!panel.ok and panel.deletion == null);
    try tmp.dir.access(io, "first/account-1.pyrois", .{});
    try tmp.dir.access(io, "second/account-1.pyrois", .{});
    panel.uid = 1;
    try runTestJob(&panel, &host, .backup);
    try std.testing.expect(!panel.ok);
    try std.testing.expectError(error.FileNotFound, tmp.dir.access(io, "second/backups", .{}));

    _ = try std.fmt.bufPrintSentinel(&panel.path, "{s}/{s}", .{ panel.backup_dir.?, panel.listing.?.entries[0].filename }, 0);
    panel.requestDialog(.restore);
    try runTestJob(&panel, &host, .preview);
    try std.testing.expect(!panel.ok and panel.package == null);
    panel.requestDialog(.import_file);
    try runTestJob(&panel, &host, .preview);
    try std.testing.expectEqualStrings("Alice", std.mem.sliceTo(&panel.package.?.summary.name, 0));
    try std.testing.expectEqual(error.AccountUidConflict, panel.target.?.status.blocked);

    panel.clearList(a);
    panel.clearSelection(a);
    panel.dismissDialog();
    panel.uid = 0;
    panel.initialized = false;
    panel.refresh_after_write = false;
    panel.retain_write_result = false;
    try std.testing.expect(!panel.initialized and panel.accounts.len == 0 and panel.uid == 0);
    try runTestJob(&panel, &host, .refresh);
    try std.testing.expectEqualStrings("Bob", std.mem.sliceTo(&panel.accounts[0].name, 0));
    panel.uid = 1;
    try runTestJob(&panel, &host, .backup);
    try std.testing.expect(panel.ok);
    try tmp.dir.access(io, "second/backups", .{});
    try runTestJob(&panel, &host, .inspect_deletion);
    try runTestJob(&panel, &host, .delete_account);
    try std.testing.expect(panel.ok and panel.refresh_after_write and panel.deletion == null);
    try runTestJob(&panel, &host, .refresh);
    try std.testing.expect(panel.accounts.len == 0 and panel.retain_write_result);
    try std.testing.expectEqual(2, panel.listing.?.entries.len);
    try tmp.dir.access(io, "first/account-1.pyrois", .{});
    try std.testing.expectError(error.FileNotFound, tmp.dir.access(io, "second/account-1.pyrois", .{}));
}

test "oversized backup results have terminated fallbacks in both languages" {
    var panel: Panel = .{};
    const long_path: [2200]u8 = @splat('a');
    panel.report(false, "备份路径：{s}", "Backup path: {s}", .{&long_path});
    try std.testing.expect(!panel.ok);
    try std.testing.expectEqualStrings("操作结果过长，请使用较短的文件路径后重试。", std.mem.sliceTo(&panel.message, 0));
    try std.testing.expectEqualStrings("The result is too long. Use a shorter file path and retry.", std.mem.sliceTo(&panel.message_en, 0));
}

fn testChoosePath(panel: *Panel, host: *core.Host, path: []const u8, save: bool) !void {
    panel.choosePath(host, path, save);
    try std.testing.expect(panel.future != null);
    panel.future.?.await(host.io);
    panel.future = null;
}

test "backup selection, export and credential-confirmed recovery use the inspected package" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const data = try tmp.dir.createDirPathOpen(io, "data", .{ .open_options = .{ .iterate = true } });
    defer data.close(io);
    const assets_path = try Io.Dir.cwd().realPathFileAlloc(io, "assets/phlegon", a);
    defer a.free(assets_path);
    const assets_dir = try Io.Dir.openDirAbsolute(io, assets_path, .{});
    defer assets_dir.close(io);
    var assets = try game.Assets.loadForSaveValidation(a, io, assets_dir);
    defer assets.deinit();
    var store = try core.Store.open(a, io, data, &assets);
    defer store.deinit();
    const original = try store.createOrLogin("test-panel-recovery", "test-password");
    _ = try store.createOrLogin("test-panel-other", "test-password");
    _ = try Backups.create(&store, null, true);
    try data.writeFile(io, .{ .sub_path = "account-1.pyrois", .data = "corrupt target payload" });
    var config = Io.Writer.Allocating.init(a);
    defer config.deinit();
    try std.zon.stringify.serialize(core.Config.Paths{
        .data_dir = "data",
        .assets_dir = assets_path,
        .keys_path = "unused-test.keys",
        .client_secret_path = "unused-test.secret",
    }, .{}, &config.writer);
    try tmp.dir.writeFile(io, .{ .sub_path = "config.zon", .data = config.written() });
    const config_path = try tmp.dir.realPathFileAlloc(io, "config.zon", a);
    defer a.free(config_path);
    const package_path = try data.realPathFileAlloc(io, "backups/current-1.pbackup", a);
    defer a.free(package_path);
    const other_path = try data.realPathFileAlloc(io, "backups/current-2.pbackup", a);
    defer a.free(other_path);
    var host: core.Host = .{ .io = io, .allocator = a, .config_path = config_path };
    var panel: Panel = .{ .job_config = config_path, .job = .refresh };
    defer panel.deinit(&host);
    try execute(&panel, &host);
    try std.testing.expect(!panel.ok);
    try std.testing.expectEqual(2, panel.listing.?.entries.len);
    try std.testing.expectEqual(0, panel.accounts.len);
    try testChoosePath(&panel, &host, package_path, false);
    try std.testing.expect(panel.ok);
    try std.testing.expect(panel.target.?.status.ready.target_damaged != null);
    try std.testing.expect(!panel.restore_credentials);
    {
        // Independent writer ownership, as held by a separate Phaethon host.
        var other_writer = try core.Store.Lease.acquire(io, data);
        defer other_writer.release(io);
        panel.restore_credentials = true;
        try testChoosePath(&panel, &host, other_path, false);
        try std.testing.expect(!panel.ok and !panel.restore_credentials);
        try std.testing.expectEqual(error.InvalidSaveHeader, panel.target.?.status.blocked);
        try std.testing.expectEqual(2, panel.package.?.summary.uid);
        panel.job = .restore;
        panel.job_config = config_path;
        try std.testing.expectError(error.PreviewRequired, execute(&panel, &host));
        // A broken unrelated account blocks restore but permits inspection and export.
        const exported = try std.fs.path.join(a, &.{ std.fs.path.dirname(config_path).?, "while-leased.pbackup" });
        defer a.free(exported);
        try testChoosePath(&panel, &host, exported, true);
        try std.testing.expect(panel.ok);
        try std.testing.expectEqual(error.InvalidSaveHeader, panel.target.?.status.blocked);
        try std.testing.expectEqualStrings(other_path, std.mem.sliceTo(&panel.path, 0));
        const bytes = try tmp.dir.readFileAlloc(io, "while-leased.pbackup", a, .unlimited);
        defer a.free(bytes);
        try std.testing.expectEqualSlices(u8, panel.package.?.bytes, bytes);
        try tmp.dir.writeFile(io, .{ .sub_path = "while-leased.pbackup", .data = "corrupt invalid package" });
        try testChoosePath(&panel, &host, exported, true);
        try std.testing.expect(!panel.ok and panel.package != null);
        try std.testing.expect(std.mem.indexOf(u8, std.mem.sliceTo(&panel.message_en, 0), "Choose a new filename") != null);
        const preserved = try tmp.dir.readFileAlloc(io, "while-leased.pbackup", a, .unlimited);
        defer a.free(preserved);
        try std.testing.expectEqualStrings("corrupt invalid package", preserved);
        try testChoosePath(&panel, &host, exported, false);
        try std.testing.expect(!panel.ok and panel.target == null and panel.package == null);
        try std.testing.expect(std.mem.indexOf(u8, std.mem.sliceTo(&panel.message, 0), "InvalidBackupHeader") != null);
        try testChoosePath(&panel, &host, package_path, false);
        try std.testing.expectEqual(1, panel.target.?.status.ready.summary.uid);
        try std.testing.expect(!panel.restore_credentials);
        // Changing the source file after inspection must not change the exported or restored bytes.
        try data.writeFile(io, .{ .sub_path = "backups/current-1.pbackup", .data = "changed after preview" });
        const confirmed_export = try std.fs.path.join(a, &.{ std.fs.path.dirname(config_path).?, "confirmed.pbackup" });
        defer a.free(confirmed_export);
        try testChoosePath(&panel, &host, confirmed_export, true);
        try std.testing.expect(panel.ok);
        try std.testing.expectEqualStrings(package_path, std.mem.sliceTo(&panel.path, 0));
        const confirmed_bytes = try tmp.dir.readFileAlloc(io, "confirmed.pbackup", a, .unlimited);
        defer a.free(confirmed_bytes);
        try std.testing.expectEqualSlices(u8, panel.package.?.bytes, confirmed_bytes);
        panel.job_config = config_path;
        panel.job = .backup;
        try std.testing.expectError(error.DataDirectoryInUse, execute(&panel, &host));
        panel.job = .restore;
        panel.job_restore_credentials = true;
        try std.testing.expectError(error.DataDirectoryInUse, execute(&panel, &host));
        const blocked = try data.readFileAlloc(io, "account-1.pyrois", a, .unlimited);
        defer a.free(blocked);
        try std.testing.expectEqualStrings("corrupt target payload", blocked);
        const backups_dir = try data.openDir(io, "backups", .{ .iterate = true });
        defer backups_dir.close(io);
        var iterator = backups_dir.iterate();
        var count: usize = 0;
        while (try iterator.next(io)) |_| count += 1;
        try std.testing.expectEqual(2, count); // no safety copy created
    }
    panel.job_restore_credentials = false;
    panel.job = .restore;
    try std.testing.expectError(error.DamagedTargetRequiresPackageCredentials, execute(&panel, &host));
    const unchanged = try data.readFileAlloc(io, "account-1.pyrois", a, .unlimited);
    defer a.free(unchanged);
    try std.testing.expectEqualStrings("corrupt target payload", unchanged);
    panel.job_restore_credentials = true;
    try execute(&panel, &host);
    try std.testing.expect(panel.ok);
    try std.testing.expect(panel.target == null and panel.package == null);
    try std.testing.expect(std.mem.indexOf(u8, std.mem.sliceTo(&panel.message_en, 0), "not directly importable") != null);
    var reopened = try core.Store.open(a, io, data, &assets);
    defer reopened.deinit();
    const restored = try reopened.createOrLogin("test-panel-recovery", "test-password");
    try std.testing.expectEqualStrings(original.data.token, restored.data.token);
}

test "long pbackup label formats latest backup date line without buffer overflow" {
    const previous = i18n.current;
    defer i18n.current = previous;
    const prefix = "backup-1-20261128T000000000Z--long-manual-label-";
    const suffix = ".pbackup";
    var filename_buf: [prefix.len + 140 + suffix.len]u8 = undefined;
    @memcpy(filename_buf[0..prefix.len], prefix);
    @memset(filename_buf[prefix.len .. prefix.len + 140], 'x');
    @memcpy(filename_buf[prefix.len + 140 ..], suffix);
    const filename = filename_buf[0..];
    try std.testing.expect(filename.len > 192 and filename.len <= Io.Dir.max_name_bytes);
    const extracted = Backups.extractLabel(filename).?;
    var time_buffer: [32]u8 = undefined;
    var date_buffer: [Io.Dir.max_name_bytes + 96]u8 = undefined;
    for ([_]i18n.Language{ .zh_cn, .en }) |lang| {
        i18n.current = lang;
        const formatted = try i18n.format(&date_buffer, "最近备份：{s} · {s}", "Latest backup: {s} · {s}", .{
            timestamp(1764288000000, &time_buffer),
            extracted,
        });
        try std.testing.expect(std.mem.endsWith(u8, formatted, extracted));

        var max_name: [Io.Dir.max_name_bytes]u8 = @splat('a');
        var delete_buf: [Io.Dir.max_name_bytes + 96]u8 = undefined;
        const del_text = try i18n.format(&delete_buf, "备份文件：{s}", "Backup file: {s}", .{&max_name});
        try std.testing.expect(std.mem.endsWith(u8, del_text, &max_name));
    }
}

test "panel importAsNew resolves UID and name conflicts with next UID allocation and clears passwords" {
    const a = std.testing.allocator;
    const io = std.testing.io;
    var tmp = std.testing.tmpDir(.{ .iterate = true });
    defer tmp.cleanup();
    const assets_path = try Io.Dir.cwd().realPathFileAlloc(io, "assets/phlegon", a);
    defer a.free(assets_path);
    const assets_dir = try Io.Dir.openDirAbsolute(io, assets_path, .{});
    defer assets_dir.close(io);
    var assets = try game.Assets.loadForSaveValidation(a, io, assets_dir);
    defer assets.deinit();

    {
        const first = try tmp.dir.createDirPathOpen(io, "first", .{ .open_options = .{ .iterate = true } });
        defer first.close(io);
        var store = try core.Store.open(a, io, first, &assets);
        defer store.deinit();
        const alice = try store.createOrLogin("Alice", "alice-pw");
        const p = try store.ensurePlayer(alice);
        p.avatars.items[0].level = 55;
        alice.dirty = true;
        _ = try Backups.create(&store, alice.data.id, true);

        const second = try tmp.dir.createDirPathOpen(io, "second", .{ .open_options = .{ .iterate = true } });
        defer second.close(io);
        var store2 = try core.Store.open(a, io, second, &assets);
        defer store2.deinit();
        _ = try store2.createOrLogin("Bob", "bob-pw");
    }

    const root = try tmp.dir.realPathFileAlloc(io, ".", a);
    defer a.free(root);
    const config_path = try std.fs.path.join(a, &.{ root, "config.zon" });
    defer a.free(config_path);
    try core.Config.savePaths(a, io, config_path, .{ .data_dir = "second", .assets_dir = assets_path, .keys_path = "unused.keys", .client_secret_path = "unused.secret" });

    var host: core.Host = .{ .io = io, .allocator = a, .config_path = config_path };
    var panel: Panel = .{ .initialized = true };
    defer panel.deinit(&host);
    try runTestJob(&panel, &host, .refresh);

    const pkg_path = try tmp.dir.realPathFileAlloc(io, "first/backups/current-1.pbackup", a);
    defer a.free(pkg_path);
    _ = try std.fmt.bufPrintSentinel(&panel.path, "{s}", .{pkg_path}, 0);
    panel.requestDialog(.import_file);
    try runTestJob(&panel, &host, .preview);
    try std.testing.expect(panel.ok);
    try std.testing.expectEqual(error.AccountUidConflict, panel.target.?.status.blocked);
    try std.testing.expectEqual(@as(u32, 2), panel.target.?.import_new.?.next_uid);
    try std.testing.expect(!panel.target.?.import_new.?.package_name_conflict);
    try std.testing.expect(panel.import_as_new);
    try std.testing.expectEqual(ImportDraftIssue.none, validateImportAsNewDraft(&panel, &panel.package.?, panel.target.?.import_new.?));

    // Import Alice as UID 2 keeping package password.
    try runTestJob(&panel, &host, .import_as_new);
    try std.testing.expect(panel.ok and panel.refresh_after_write);
    try std.testing.expect(panel.package == null and panel.target == null);
    try std.testing.expect(std.mem.indexOf(u8, std.mem.sliceTo(&panel.message, 0), "UID 2") != null);
    try std.testing.expect(std.mem.indexOf(u8, std.mem.sliceTo(&panel.message_en, 0), "new UID 2") != null);

    // Previewing Alice again hits name conflict (Alice exists at UID 2); draft rejects blank name.
    try runTestJob(&panel, &host, .refresh);
    panel.requestDialog(.import_file);
    try runTestJob(&panel, &host, .preview);
    try std.testing.expect(panel.ok);
    try std.testing.expectEqual(error.AccountNameConflict, panel.target.?.status.blocked);
    try std.testing.expectEqual(@as(u32, 3), panel.target.?.import_new.?.next_uid);
    try std.testing.expect(panel.target.?.import_new.?.package_name_conflict);
    try std.testing.expectEqual(ImportDraftIssue.name_conflict_requires_new, validateImportAsNewDraft(&panel, &panel.package.?, panel.target.?.import_new.?));

    // Custom name + custom password validates cleanly and zeroes password buffers.
    _ = try std.fmt.bufPrintSentinel(&panel.import_name, "AliceTwo", .{}, 0);
    panel.import_custom_password = true;
    try std.testing.expectEqual(ImportDraftIssue.password_empty, validateImportAsNewDraft(&panel, &panel.package.?, panel.target.?.import_new.?));
    _ = try std.fmt.bufPrintSentinel(&panel.import_password, "custom-secret", .{}, 0);
    try std.testing.expectEqual(ImportDraftIssue.none, validateImportAsNewDraft(&panel, &panel.package.?, panel.target.?.import_new.?));

    try runTestJob(&panel, &host, .import_as_new);
    try std.testing.expect(panel.ok);
    try std.testing.expectEqualSlices(u8, &@as([128:0]u8, @splat(0)), &panel.import_password);
    try std.testing.expectEqualSlices(u8, &@as([128:0]u8, @splat(0)), &panel.job_import_password);
    try std.testing.expect(std.mem.indexOf(u8, std.mem.sliceTo(&panel.message_en, 0), "new UID 3") != null);

    // Opt-in importAsNew when there is no UID conflict (targeting first/ where Alice is UID 1 -> UID 2).
    try core.Config.savePaths(a, io, config_path, .{ .data_dir = "first", .assets_dir = assets_path, .keys_path = "unused.keys", .client_secret_path = "unused.secret" });
    panel.clearList(a);
    panel.clearSelection(a);
    try runTestJob(&panel, &host, .refresh);
    panel.requestDialog(.import_file);
    try runTestJob(&panel, &host, .preview);
    try std.testing.expect(panel.ok and panel.target.?.status == .ready);
    try std.testing.expect(panel.target.?.import_new.?.package_name_conflict);
    try std.testing.expect(!panel.import_as_new);
    panel.import_as_new = true;
    _ = try std.fmt.bufPrintSentinel(&panel.import_name, "AliceDup", .{}, 0);
    try runTestJob(&panel, &host, .import_as_new);
    try std.testing.expect(panel.ok);
    try std.testing.expect(std.mem.indexOf(u8, std.mem.sliceTo(&panel.message_en, 0), "new UID 2") != null);

    const second = try tmp.dir.openDir(io, "second", .{ .iterate = true });
    defer second.close(io);
    var reopened = try core.Store.open(a, io, second, &assets);
    defer reopened.deinit();
    try std.testing.expectEqual(@as(u32, 1), (try reopened.createOrLogin("Bob", "bob-pw")).data.id);
    try std.testing.expectEqual(@as(u32, 2), (try reopened.createOrLogin("Alice", "alice-pw")).data.id);
    const alice_two = try reopened.createOrLogin("AliceTwo", "custom-secret");
    try std.testing.expectEqual(@as(u32, 3), alice_two.data.id);
    try std.testing.expectEqual(@as(u32, 55), alice_two.data.player.?.avatars.items[0].level);
}

test "backup dialog state requests popup open once, replaces cleanly, and clears on dismiss" {
    var panel: Panel = .{};
    try std.testing.expect(panel.dialog == null);
    try std.testing.expect(!panel.open_requested);

    panel.requestDialog(.create_backup);
    try std.testing.expectEqual(@as(?Dialog, .create_backup), panel.dialog);
    try std.testing.expect(panel.open_requested);

    // Simulates drawDialog consuming open_requested once before BeginPopupModal.
    panel.open_requested = false;
    panel.requestDialog(.delete_backup);
    try std.testing.expectEqual(@as(?Dialog, .delete_backup), panel.dialog);
    try std.testing.expect(panel.open_requested);

    panel.dismissDialog();
    try std.testing.expect(panel.dialog == null);
    try std.testing.expect(!panel.open_requested);
}
