const builtin = @import("builtin");
const std = @import("std");

const expected_zig_version: std.SemanticVersion = .{ .major = 0, .minor = 17, .patch = 1 };

comptime {
    if (builtin.zig_version.major != expected_zig_version.major or
        builtin.zig_version.minor != expected_zig_version.minor or
        builtin.zig_version.patch != expected_zig_version.patch)
    {
        @compileError(std.fmt.comptimePrint(
            "Pyrois requires Zig {f}, found {f}",
            .{ expected_zig_version, builtin.zig_version },
        ));
    }
}

pub fn build(b: *std.Build) void {
    const target = b.resolveTargetQuery(.{
        .cpu_arch = .x86_64,
        .cpu_model = .baseline,
        .os_tag = .windows,
        .abi = .gnu,
    });
    const optimize = b.standardOptimizeOption(.{});
    const default_assets_subdir = "assets/phlegon";
    const atomic_fs = b.createModule(.{ .root_source_file = b.path("src/game/atomic_fs.zig"), .target = target, .optimize = optimize });
    const logging = b.createModule(.{ .root_source_file = b.path("src/logging.zig"), .target = target, .optimize = optimize });
    logging.addImport("atomic_fs", atomic_fs);
    const client_process = b.createModule(.{ .root_source_file = b.path("src/client/process.zig"), .target = target, .optimize = optimize });
    const client_profile = b.createModule(.{ .root_source_file = b.path("Eous/src/profile.zig"), .target = target, .optimize = optimize });
    const client_files = b.createModule(.{ .root_source_file = b.path("src/client/files.zig"), .target = target, .optimize = optimize });
    const client_patch = b.createModule(.{ .root_source_file = b.path("src/client/patch.zig"), .target = target, .optimize = optimize });
    client_patch.addImport("client_profile", client_profile);
    client_patch.addImport("client_files", client_files);
    client_patch.linkSystemLibrary("kernel32", .{ .use_pkg_config = .no });
    const zift = buildZiftModule(b, target, optimize);
    const release = b.addOptions();
    release.addOption([]const u8, "version", @import("build.zig.zon").version);
    const release_module = release.createModule();
    const exe = b.addExecutable(.{
        .name = "Pyrois",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    exe.subsystem = .windows;
    exe.root_module.addImport("release", release_module);
    exe.root_module.addImport("logging", logging);
    exe.root_module.addImport("client_process", client_process);
    exe.root_module.addImport("client_profile", client_profile);
    exe.root_module.addImport("client_files", client_files);
    exe.root_module.addImport("client_patch", client_patch);
    exe.root_module.addImport("zift", zift);
    exe.root_module.addAnonymousImport("client_public", .{
        .root_source_file = b.path("src/protocol/fixtures/crypto/client-public.bin"),
    });
    configureNativeGui(b, exe.root_module);
    b.installArtifact(exe);
    b.installFile("LICENSE", "bin/LICENSE");
    b.installFile("THIRD_PARTY.md", "bin/THIRD_PARTY.md");
    b.installFile("vendor/imgui/LICENSE.txt", "bin/licenses/Dear-ImGui-MIT.txt");
    b.installFile("packaging/stb.txt", "bin/licenses/stb.txt");
    b.installFile("vendor/zift/LICENSE.txt", "bin/licenses/Zift-AGPL-3.0.txt");
    b.installFile("vendor/zift/zstd-LICENSE.txt", "bin/licenses/zstd-BSD.txt");

    const run = b.addRunArtifact(exe);
    run.step.dependOn(b.getInstallStep());
    run.addPassthruArgs();
    b.step("run", "Build and run the Windows desktop app").dependOn(&run.step);

    const smoke = b.addRunArtifact(exe);
    smoke.addArg("--smoke");
    smoke.has_side_effects = true;
    b.step("smoke", "Create a hidden native window, render three frames and exit").dependOn(&smoke.step);

    const tests = b.step("test", "Run all unit and fixed-port integration tests without the GUI");
    const unit_tests = b.step("test-unit", "Run unit tests without fixed server ports");
    const integration_tests = b.step("test-integration", "Run core integration tests using fixed server ports");
    tests.dependOn(unit_tests);
    tests.dependOn(integration_tests);
    const protocol = b.createModule(.{ .root_source_file = b.path("src/protocol/root.zig"), .target = target, .optimize = optimize });
    protocol.addAnonymousImport("initial_xorpad", .{ .root_source_file = b.path(default_assets_subdir ++ "/initial_xorpad.bytes") });
    unit_tests.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = protocol })).step);
    const game = b.createModule(.{ .root_source_file = b.path("src/game/root.zig"), .target = target, .optimize = optimize });
    game.addImport("protocol", protocol);
    game.addImport("atomic_fs", atomic_fs);
    const store = b.createModule(.{ .root_source_file = b.path("src/storage/store.zig"), .target = target, .optimize = optimize });
    store.addImport("game", game);
    store.addImport("protocol", protocol);
    store.addImport("atomic_fs", atomic_fs);
    const phaethon = b.createModule(.{ .root_source_file = b.path("src/server/core.zig"), .target = target, .optimize = optimize });
    phaethon.addImport("protocol", protocol);
    phaethon.addImport("game", game);
    phaethon.addImport("store", store);
    phaethon.addImport("release", release_module);
    phaethon.linkSystemLibrary("ws2_32", .{ .use_pkg_config = .no });
    phaethon.linkSystemLibrary("winhttp", .{ .use_pkg_config = .no });
    exe.root_module.addImport("phaethon", phaethon);
    exe.root_module.addImport("game", game);
    const server_module = b.createModule(.{ .root_source_file = b.path("src/server/main.zig"), .target = target, .optimize = optimize });
    server_module.addImport("phaethon", phaethon);
    server_module.addImport("game", game);
    server_module.addImport("store", store);
    server_module.addImport("release", release_module);
    server_module.addImport("logging", logging);
    configurePhaethonResources(b, server_module);
    const server = b.addExecutable(.{ .name = "Phaethon", .root_module = server_module });
    const server_test_module = b.createModule(.{ .root_source_file = b.path("src/server/main.zig"), .target = target, .optimize = optimize });
    server_test_module.addImport("phaethon", phaethon);
    server_test_module.addImport("game", game);
    server_test_module.addImport("store", store);
    server_test_module.addImport("release", release_module);
    server_test_module.addImport("logging", logging);
    unit_tests.dependOn(&b.addRunArtifact(b.addTest(.{ .root_module = server_test_module })).step);
    const install_server = b.addInstallArtifact(server, .{});
    const install_assets_bincfg = b.addInstallDirectory(.{ .source_dir = b.path(default_assets_subdir ++ "/bincfg"), .install_dir = .bin, .install_subdir = default_assets_subdir ++ "/bincfg" });
    const install_assets_graphs = b.addInstallDirectory(.{ .source_dir = b.path(default_assets_subdir ++ "/graphs"), .install_dir = .bin, .install_subdir = default_assets_subdir ++ "/graphs" });
    const install_assets_world = b.addInstallDirectory(.{ .source_dir = b.path(default_assets_subdir ++ "/world"), .install_dir = .bin, .install_subdir = default_assets_subdir ++ "/world" });
    const install_presets = b.addInstallDirectory(.{ .source_dir = b.path("assets/presets"), .install_dir = .bin, .install_subdir = "assets/presets" });
    const template_compiler = b.addExecutable(.{
        .name = "compile-templates",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/compile_templates.zig"),
            .target = b.graph.host,
            .optimize = .small,
            .imports = &.{.{
                .name = "assets",
                .module = b.createModule(.{
                    .root_source_file = b.path("src/game/assets.zig"),
                    .target = b.graph.host,
                    .optimize = .small,
                }),
            }},
        }),
    });
    const compile_templates = b.addRunArtifact(template_compiler);
    compile_templates.addDirectoryArg(b.path(default_assets_subdir));
    const compiled_templates = compile_templates.addOutputFileArg("templates.bin");
    _ = compile_templates.addDepFileOutputArg("compile_templates.d");
    const install_templates = b.addInstallFile(compiled_templates, "bin/" ++ default_assets_subdir ++ "/templates.bin");
    const build_server = b.step("build-server", "Build and install Phaethon and assets without the GUI");
    build_server.dependOn(&install_server.step);
    build_server.dependOn(&install_assets_bincfg.step);
    build_server.dependOn(&install_assets_graphs.step);
    build_server.dependOn(&install_assets_world.step);
    build_server.dependOn(&install_templates.step);
    build_server.dependOn(&install_presets.step);
    b.getInstallStep().dependOn(build_server);
    const run_server = b.addRunArtifact(server);
    run_server.step.dependOn(build_server);
    run_server.addPassthruArgs();
    b.step("server", "Run the shared Phaethon core without GUI").dependOn(&run_server.step);
    const packet_head_bench = b.addExecutable(.{
        .name = "bench-packet-head",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/benchmarks/packet_head.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "protocol", .module = protocol }},
        }),
    });
    packet_head_bench.root_module.linkSystemLibrary("kernel32", .{ .use_pkg_config = .no });
    const run_bench = b.addRunArtifact(packet_head_bench);
    run_bench.has_side_effects = true;
    b.step("bench-packet-head", "Run PacketHead protobuf round-trip microbenchmark").dependOn(&run_bench.step);
    const core_hotpaths_bench = b.addExecutable(.{
        .name = "bench-core",
        .root_module = b.createModule(.{
            .root_source_file = b.path("tools/benchmarks/core_hotpaths.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "protocol", .module = protocol },
                .{ .name = "game", .module = game },
                .{ .name = "store", .module = store },
            },
        }),
    });
    core_hotpaths_bench.root_module.linkSystemLibrary("kernel32", .{ .use_pkg_config = .no });
    const run_bench_core = b.addRunArtifact(core_hotpaths_bench);
    run_bench_core.has_side_effects = true;
    b.step("bench-core", "Run core offline hotpath microbenchmarks").dependOn(&run_bench_core.step);
    const client_test_fixtures = buildClientTestFixtures(b, target, optimize);
    const patch_test_paths = blk: {
        const current_corona = b.addLibrary(.{
            .name = "patch-current-corona-fixture",
            .linkage = .dynamic,
            .root_module = b.createModule(.{
                .root_source_file = b.path("Eous/src/corona.zig"),
                .target = target,
                .optimize = optimize,
            }),
        });
        current_corona.root_module.linkSystemLibrary("kernel32", .{ .use_pkg_config = .no });
        const previous_corona = b.addLibrary(.{
            .name = "patch-previous-corona-fixture",
            .linkage = .dynamic,
            .root_module = b.createModule(.{
                .root_source_file = b.path("Eous/tests/previous_corona.zig"),
                .target = target,
                .optimize = optimize,
            }),
        });
        const opts = b.addOptions();
        opts.addOptionPath("current_corona", current_corona.getEmittedBin());
        opts.addOptionPath("previous_corona", previous_corona.getEmittedBin());
        break :blk opts;
    };
    const TestSpec = struct {
        path: []const u8,
        atomic_fs: bool = false,
        protocol: bool = false,
        game: bool = false,
        store: bool = false,
        phaethon: bool = false,
        logging: bool = false,
        release: bool = false,
        net_libs: bool = false,
        client_base: bool = false,
        client_patch: bool = false,
        zift: bool = false,
        client_public: bool = false,
        client_fixtures: bool = false,
        patch_paths: bool = false,
        integration: bool = false,
    };
    for ([_]TestSpec{
        .{ .path = "src/game/tests.zig", .atomic_fs = true, .protocol = true },
        .{ .path = "src/storage/tests.zig", .atomic_fs = true, .protocol = true, .game = true },
        .{ .path = "src/server/tests.zig", .protocol = true, .game = true, .store = true, .logging = true, .release = true, .net_libs = true },
        .{ .path = "src/logging_test.zig", .atomic_fs = true },
        .{ .path = "src/gui/tests.zig", .protocol = true, .game = true, .store = true, .phaethon = true, .logging = true, .client_base = true, .client_patch = true, .client_public = true, .client_fixtures = true, .patch_paths = true },
        .{ .path = "src/client/process.zig" },
        .{ .path = "src/client/patch.zig", .client_base = true },
        .{ .path = "src/client/tests.zig", .client_base = true, .client_patch = true, .client_fixtures = true, .patch_paths = true },
        .{ .path = "src/main.zig", .protocol = true, .game = true, .store = true, .phaethon = true, .logging = true, .release = true, .client_base = true, .client_patch = true, .zift = true, .client_public = true, .client_fixtures = true, .patch_paths = true },
        .{ .path = "src/server/core_test.zig", .protocol = true, .game = true, .store = true, .phaethon = true, .integration = true },
    }) |spec| {
        const unit = b.addTest(.{ .root_module = b.createModule(.{
            .root_source_file = b.path(spec.path),
            .target = target,
            .optimize = optimize,
        }) });
        if (spec.atomic_fs) unit.root_module.addImport("atomic_fs", atomic_fs);
        if (spec.protocol) unit.root_module.addImport("protocol", protocol);
        if (spec.game) unit.root_module.addImport("game", game);
        if (spec.store) unit.root_module.addImport("store", store);
        if (spec.phaethon) unit.root_module.addImport("phaethon", phaethon);
        if (spec.logging) unit.root_module.addImport("logging", logging);
        if (spec.client_base) {
            unit.root_module.addImport("client_process", client_process);
            unit.root_module.addImport("client_profile", client_profile);
            unit.root_module.addImport("client_files", client_files);
        }
        if (spec.client_patch) {
            unit.root_module.addImport("client_patch", client_patch);
        }
        if (spec.release) unit.root_module.addImport("release", release_module);
        if (spec.zift) {
            unit.root_module.addImport("zift", zift);
        }
        if (spec.client_public) {
            unit.root_module.addAnonymousImport("client_public", .{
                .root_source_file = b.path("src/protocol/fixtures/crypto/client-public.bin"),
            });
            unit.root_module.linkSystemLibrary("bcrypt", .{ .use_pkg_config = .no });
        }
        if (spec.client_fixtures) {
            unit.root_module.addOptions("client_test_fixtures", client_test_fixtures);
        }
        if (spec.net_libs) {
            unit.root_module.linkSystemLibrary("ws2_32", .{ .use_pkg_config = .no });
            unit.root_module.linkSystemLibrary("winhttp", .{ .use_pkg_config = .no });
        }
        if (spec.patch_paths) {
            unit.root_module.addOptions("patch_test_paths", patch_test_paths);
        }
        const test_group = if (spec.integration) integration_tests else unit_tests;
        test_group.dependOn(&b.addRunArtifact(unit).step);
    }
}

fn configureNativeGui(b: *std.Build, module: *std.Build.Module) void {
    const flags = [_][]const u8{ "-std=c++17", "-fno-exceptions", "-fno-rtti" };
    module.addIncludePath(b.path("src/gui"));
    module.addIncludePath(b.path("vendor/imgui"));
    module.addIncludePath(b.path("vendor/imgui/backends"));
    module.addCSourceFiles(.{
        .files = &.{
            "src/gui/platform_win32.cpp",
            "src/gui/ui_primitives.cpp",
            "src/gui/native.cpp",
            "src/gui/console_widgets.cpp",
            "vendor/imgui/imgui.cpp",
            "vendor/imgui/imgui_draw.cpp",
            "vendor/imgui/imgui_tables.cpp",
            "vendor/imgui/imgui_widgets.cpp",
            "vendor/imgui/backends/imgui_impl_win32.cpp",
            "vendor/imgui/backends/imgui_impl_dx11.cpp",
        },
        .flags = &flags,
    });
    module.link_libc = true;
    module.link_libcpp = true;
    for ([_][]const u8{ "user32", "gdi32", "dwmapi", "d3d11", "dxgi", "d3dcompiler_47", "comdlg32", "shell32", "bcrypt" }) |library| {
        module.linkSystemLibrary(library, .{ .use_pkg_config = .no });
    }
    const version_str = @import("build.zig.zon").version;
    const semver = comptime std.SemanticVersion.parse(version_str) catch @compileError("invalid build.zig.zon version");
    const version_files = b.addWriteFiles();
    _ = version_files.add("pyrois_version.h", b.fmt(
        \\#define PYROIS_VERSION_CSV {d},{d},{d},0
        \\#define PYROIS_VERSION_NUL "{s}\0"
        \\#define PYROIS_FILE_VERSION_NUL "{d}.{d}.{d}.0\0"
        \\
    , .{ semver.major, semver.minor, semver.patch, version_str, semver.major, semver.minor, semver.patch }));
    _ = version_files.add("app.manifest", b.fmt(
        \\<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        \\<assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0">
        \\  <assemblyIdentity version="{d}.{d}.{d}.0" processorArchitecture="amd64" name="Pyrois.Desktop" type="win32" />
        \\  <trustInfo xmlns="urn:schemas-microsoft-com:asm.v3">
        \\    <security><requestedPrivileges><requestedExecutionLevel level="asInvoker" uiAccess="false" /></requestedPrivileges></security>
        \\  </trustInfo>
        \\  <application xmlns="urn:schemas-microsoft-com:asm.v3">
        \\    <windowsSettings>
        \\      <dpiAwareness xmlns="http://schemas.microsoft.com/SMI/2016/WindowsSettings">PerMonitorV2</dpiAwareness>
        \\    </windowsSettings>
        \\  </application>
        \\</assembly>
        \\
    , .{ semver.major, semver.minor, semver.patch }));
    module.addWin32ResourceFile(.{
        .file = b.path("src/gui/app.rc"),
        .include_paths = &.{ version_files.getDirectory(), b.path("src/gui"), b.path("assets/branding") },
    });
}

fn configurePhaethonResources(b: *std.Build, module: *std.Build.Module) void {
    const version_str = @import("build.zig.zon").version;
    const semver = comptime std.SemanticVersion.parse(version_str) catch @compileError("invalid build.zig.zon version");
    const version_files = b.addWriteFiles();
    _ = version_files.add("phaethon_version.h", b.fmt(
        \\#define PHAETHON_VERSION_CSV {d},{d},{d},0
        \\#define PHAETHON_VERSION_NUL "{s}\0"
        \\#define PHAETHON_FILE_VERSION_NUL "{d}.{d}.{d}.0\0"
        \\
    , .{ semver.major, semver.minor, semver.patch, version_str, semver.major, semver.minor, semver.patch }));
    module.addWin32ResourceFile(.{
        .file = b.path("src/server/phaethon.rc"),
        .include_paths = &.{ version_files.getDirectory(), b.path("assets/branding") },
    });
}

fn buildClientTestFixtures(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.lang.Optimize) *std.Build.Step.Options {
    const Spec = struct { option: []const u8, name: []const u8, path: []const u8, windowed: bool };
    const options = b.addOptions();
    for ([_]Spec{
        .{ .option = "updater_stub", .name = "updater-stub-fixture", .path = "src/client/test_fixtures/updater_stub.zig", .windowed = false },
        .{ .option = "sleep_stub", .name = "sleep-stub-fixture", .path = "src/client/test_fixtures/sleep_stub.zig", .windowed = false },
        .{ .option = "launcher_stub", .name = "launcher-stub-fixture", .path = "src/client/test_fixtures/launcher_stub.zig", .windowed = true },
        .{ .option = "bridge_stub", .name = "bridge-stub-fixture", .path = "src/client/test_fixtures/bridge_stub.zig", .windowed = true },
    }) |spec| {
        const stub = b.addExecutable(.{
            .name = spec.name,
            .root_module = b.createModule(.{
                .root_source_file = b.path(spec.path),
                .target = target,
                .optimize = optimize,
            }),
        });
        if (spec.windowed) {
            stub.subsystem = .windows;
            stub.root_module.linkSystemLibrary("kernel32", .{ .use_pkg_config = .no });
            stub.root_module.linkSystemLibrary("user32", .{ .use_pkg_config = .no });
        }
        options.addOptionPath(spec.option, stub.getEmittedBin());
    }
    return options;
}

fn buildZiftModule(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.lang.Optimize) *std.Build.Module {
    const module = b.createModule(.{
        .root_source_file = b.path("vendor/zift/source/src/apply.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
    });
    module.addIncludePath(b.path("vendor/zift/source/zstd/lib"));
    module.addIncludePath(b.path("vendor/zift/source/zstd/lib/common"));
    module.addIncludePath(b.path("vendor/zift/source/zstd/lib/compress"));
    module.addIncludePath(b.path("vendor/zift/source/zstd/lib/decompress"));
    // `apply.zig` -> `activity.zig` references `hdiff.createAt` in a runtime union switch,
    // which links single-threaded `ZSTD_compressStream2`. Drop multithreading (`pool.c`,
    // `threading.c`, `zstdmt_compress.c`) and heavy block compressors via official zstd
    // exclude macros without touching `vendor/zift/`.
    module.addCSourceFiles(.{
        .files = &.{
            "vendor/zift/source/zstd/lib/common/entropy_common.c",
            "vendor/zift/source/zstd/lib/common/error_private.c",
            "vendor/zift/source/zstd/lib/common/fse_decompress.c",
            "vendor/zift/source/zstd/lib/common/xxhash.c",
            "vendor/zift/source/zstd/lib/common/zstd_common.c",
            "vendor/zift/source/zstd/lib/decompress/huf_decompress.c",
            "vendor/zift/source/zstd/lib/decompress/zstd_ddict.c",
            "vendor/zift/source/zstd/lib/decompress/zstd_decompress.c",
            "vendor/zift/source/zstd/lib/decompress/zstd_decompress_block.c",
            "vendor/zift/source/zstd/lib/compress/fse_compress.c",
            "vendor/zift/source/zstd/lib/compress/hist.c",
            "vendor/zift/source/zstd/lib/compress/huf_compress.c",
            "vendor/zift/source/zstd/lib/compress/zstd_compress.c",
            "vendor/zift/source/zstd/lib/compress/zstd_compress_literals.c",
            "vendor/zift/source/zstd/lib/compress/zstd_compress_sequences.c",
            "vendor/zift/source/zstd/lib/compress/zstd_compress_superblock.c",
            "vendor/zift/source/zstd/lib/compress/zstd_preSplit.c",
            "vendor/zift/source/zstd/lib/compress/zstd_fast.c",
            "vendor/zift/source/zstd/lib/compress/zstd_ldm.c",
        },
        .flags = &.{
            "-O3",
            "-DNDEBUG",
            "-DZSTD_NO_TRACE=1",
            "-DZSTD_DISABLE_ASM=1",
            "-DZSTD_LEGACY_SUPPORT=0",
            "-DZSTD_LIB_DEPRECATED=0",
            "-DZSTD_NO_UNUSED_FUNCTIONS=1",
            "-DZSTD_EXCLUDE_DFAST_BLOCK_COMPRESSOR",
            "-DZSTD_EXCLUDE_GREEDY_BLOCK_COMPRESSOR",
            "-DZSTD_EXCLUDE_LAZY_BLOCK_COMPRESSOR",
            "-DZSTD_EXCLUDE_LAZY2_BLOCK_COMPRESSOR",
            "-DZSTD_EXCLUDE_BTLAZY2_BLOCK_COMPRESSOR",
            "-DZSTD_EXCLUDE_BTOPT_BLOCK_COMPRESSOR",
            "-DZSTD_EXCLUDE_BTULTRA_BLOCK_COMPRESSOR",
        },
    });
    return module;
}
