const builtin = @import("builtin");
const std = @import("std");

const expected_zig_version: std.SemanticVersion = .{ .major = 0, .minor = 17, .patch = 1 };

comptime {
    if (builtin.zig_version.major != expected_zig_version.major or
        builtin.zig_version.minor != expected_zig_version.minor or
        builtin.zig_version.patch != expected_zig_version.patch)
    {
        @compileError(std.fmt.comptimePrint(
            "Eous requires Zig {f}, found {f}",
            .{ expected_zig_version, builtin.zig_version },
        ));
    }
}

pub fn build(b: *std.Build) void {
    const target = b.resolveTargetQuery(.{ .cpu_arch = .x86_64, .cpu_model = .baseline, .os_tag = .windows, .abi = .gnu });
    const optimize = b.standardOptimizeOption(.{});
    const ClientVersion = enum { cnbeta351, cnbeta353 };
    const client_version = b.option(ClientVersion, "client_version", "Target client offset profile (default: cnbeta353)") orelse .cnbeta353;
    const eous_options = b.addOptions();
    eous_options.addOption(ClientVersion, "client_version", client_version);
    const eous_options_mod = eous_options.createModule();

    const launcher = b.addExecutable(.{ .name = "Eous", .root_module = b.createModule(.{
        .root_source_file = b.path("src/launcher.zig"),
        .target = target,
        .optimize = optimize,
    }) });
    launcher.root_module.addImport("eous_options", eous_options_mod);
    for ([_][]const u8{ "kernel32", "shell32", "user32", "advapi32", "ole32", "bcrypt", "ntdll" }) |lib| launcher.root_module.linkSystemLibrary(lib, .{ .use_pkg_config = .no });
    b.installArtifact(launcher);

    const corona = b.addLibrary(.{ .name = "Corona", .linkage = .dynamic, .root_module = b.createModule(.{
        .root_source_file = b.path("src/corona.zig"),
        .target = target,
        .optimize = optimize,
    }) });
    corona.root_module.addImport("eous_options", eous_options_mod);
    corona.root_module.linkSystemLibrary("kernel32", .{ .use_pkg_config = .no });
    b.installArtifact(corona);

    const admin_fixture = b.addExecutable(.{
        .name = "eous-admin-fixture",
        .root_module = b.createModule(.{ .root_source_file = b.path("tests/require_admin.zig"), .target = target, .optimize = optimize }),
        .win32_manifest = b.path("tests/require_admin.manifest"),
    });
    const fixture_paths = b.addOptions();
    fixture_paths.addOptionPath("eous", launcher.getEmittedBin());
    fixture_paths.addOptionPath("admin_fixture", admin_fixture.getEmittedBin());
    fixture_paths.addOptionPath("corona", corona.getEmittedBin());
    const previous_corona = b.addLibrary(.{
        .name = "previous-corona-fixture",
        .linkage = .dynamic,
        .root_module = b.createModule(.{ .root_source_file = b.path("tests/previous_corona.zig"), .target = target, .optimize = optimize }),
    });
    fixture_paths.addOptionPath("previous_corona", previous_corona.getEmittedBin());

    const tests = b.step("test", "Run unit tests for patch and launcher");
    for ([_][]const u8{ "src/profile.zig", "src/launcher_test.zig", "src/patch_test.zig", "src/parameters_test.zig", "src/corona.zig" }) |path| {
        const unit = b.addTest(.{ .root_module = b.createModule(.{ .root_source_file = b.path(path), .target = target, .optimize = optimize }) });
        unit.root_module.addImport("eous_options", eous_options_mod);
        if (std.mem.eql(u8, path, "src/launcher_test.zig")) unit.root_module.addOptions("test_paths", fixture_paths);
        for ([_][]const u8{ "kernel32", "shell32", "user32", "advapi32", "ole32", "bcrypt", "ntdll" }) |lib| unit.root_module.linkSystemLibrary(lib, .{ .use_pkg_config = .no });
        tests.dependOn(&b.addRunArtifact(unit).step);
    }
}
