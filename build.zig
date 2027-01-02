const std = @import("std");
/// The package manifest: `ns --version` reads its `.version`, so a
/// release bumps the version in build.zig.zon alone.
const manifest = @import("build.zig.zon");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const exe = buildExe(b, target, optimize);
    b.getInstallStep().dependOn(installExe(b, exe, .bin, target));

    // Note: on macOS `zig build run` never sees the ARP table (MAC and
    // manufacturer columns stay blank) because `zig` is the parent
    // process; run ./zig-out/bin/ns from a shell instead (see
    // installExe).
    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());
    run_cmd.addPassthruArgs();
    const run_step = b.step("run", "Run the network scanner");
    run_step.dependOn(&run_cmd.step);

    const libs = buildLibraries(b, target, optimize);
    const test_module = b.createModule(.{
        .root_source_file = b.path("tests/main_test.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        .imports = &.{
            .{ .name = "core", .module = libs.core },
            .{ .name = "bindings", .module = libs.bindings },
        },
    });
    // The example output the apps' tests read too (protocol/README.md).
    for ([_][]const u8{ "discovery", "ports", "off-network", "error", "neighbors" }) |name| {
        test_module.addAnonymousImport(b.fmt("protocol_{s}", .{name}), .{
            .root_source_file = b.path(b.fmt("protocol/{s}.ndjson", .{name})),
        });
    }
    linkNativeDeps(b, test_module, target);
    const main_tests = b.addTest(.{ .root_module = test_module });

    const run_tests = b.addRunArtifact(main_tests);
    const test_step = b.step("test", "Run all tests");
    test_step.dependOn(&run_tests.step);

    const release_step = b.step("release", "Build releases for all target platforms");
    for (releaseTargets()) |t| {
        const release_target = b.resolveTargetQuery(t.query);
        const release_exe = buildExe(b, release_target, optimize);
        release_step.dependOn(installExe(b, release_exe, .{ .custom = t.dest_dir }, release_target));
    }
}

/// Reverse-DNS identifier `ns` is codesigned with on macOS.
const CODESIGN_IDENTIFIER = "io.github.criseda.netscanner";

/// macOS binaries need signing, and only a macOS host has `codesign`.
fn needsCodesign(b: *std.Build, target: std.Build.ResolvedTarget) bool {
    return target.result.os.tag == .macos and b.graph.host.result.os.tag == .macos;
}

/// Install an executable and, for macOS, ad-hoc codesign it with a
/// reverse-DNS identifier. Returns the step to depend on.
///
/// Why: macOS 27 hides the kernel neighbour (ARP) table from
/// third-party binaries unless they carry a real code identity. The
/// linker's default signature and plain `codesign -s -` (identifier
/// `ns-<hash>`) both get an empty table, which blanks the MAC and
/// manufacturer columns and the quiet-host ARP harvest. The table is
/// also hidden when a third-party program (rather than a shell) is the
/// parent process, which no signature fixes. An ad-hoc signature needs
/// no Apple developer account.
///
/// Signing works on a copy that the build step declares as its output,
/// so Zig caches it: an unchanged binary is not re-signed. codesign's
/// chatter ("replacing existing signature" on every run) is swallowed
/// and only shown if signing fails, so a clean build prints nothing.
///
/// Cross-building macOS releases on Linux or Windows leaves them
/// unsigned (no `codesign` there), so the release workflow builds on a
/// macOS runner (.github/workflows/release.yml).
fn installExe(
    b: *std.Build,
    exe: *std.Build.Step.Compile,
    dest_dir: std.Build.InstallDir,
    target: std.Build.ResolvedTarget,
) *std.Build.Step {
    if (!needsCodesign(b, target)) {
        const install = b.addInstallArtifact(exe, .{ .dest_dir = .{ .override = dest_dir } });
        return &install.step;
    }
    // $1 = linked binary, $2 = signed copy, $3 = identifier.
    const sign = b.addSystemCommand(&.{
        "/bin/sh",
        "-c",
        \\cp "$1" "$2" || exit 1
        \\out=$(codesign --force --sign - --identifier "$3" "$2" 2>&1) || {
        \\  printf '%s\n' "$out" >&2
        \\  exit 1
        \\}
        ,
        "codesign-ns",
    });
    sign.setName(b.fmt("codesign {s}", .{exe.out_filename}));
    // The `2` forms replace addArtifactArg/addOutputFileArg in Zig 0.17;
    // `.{}` passes a plain relative path, as those did.
    sign.addArtifactArg2(exe, .{});
    const signed = sign.addOutputFileArg2(exe.out_filename, .{});
    sign.addArg(CODESIGN_IDENTIFIER);
    const install = b.addInstallFileWithDir(signed, dest_dir, exe.out_filename);
    return &install.step;
}

const Libraries = struct {
    core: *std.Build.Module,
    bindings: *std.Build.Module,
    /// `build_options.version`, from build.zig.zon, for `ns --version`.
    build_options: *std.Build.Step.Options,
};

/// The Zig half of NetScanner: core logic plus the bindings to the C
/// helpers.
/// Every binary (main, tests, each release) gets its own copy per target.
fn buildLibraries(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
) Libraries {
    const core_module = b.createModule(.{
        .root_source_file = b.path("src/core/core.zig"),
        .target = target,
        .optimize = optimize,
    });
    const bindings_module = b.createModule(.{
        .root_source_file = b.path("src/c/c_bindings.zig"),
        .target = target,
        .optimize = optimize,
    });
    // The C helpers' declarations, translated from their own headers
    // (see src/c/c_api.h), so c_bindings.zig cannot drift from them.
    const c_api = b.addTranslateC(.{
        .root_source_file = b.path("src/c/c_api.h"),
        .target = target,
        .optimize = optimize,
    });
    c_api.addIncludePath(b.path("src/c"));
    bindings_module.addImport("c", c_api.createModule());
    // scanner.zig calls into the C helpers through the bindings
    // module, so core needs the import edge (bindings itself needs
    // nothing from core).
    core_module.addImport("bindings", bindings_module);
    const build_options = b.addOptions();
    build_options.addOption([]const u8, "version", engineVersion(b));
    core_module.addOptions("build_options", build_options);
    return .{ .core = core_module, .bindings = bindings_module, .build_options = build_options };
}

/// The version `ns --version` reports: the manifest's, and between
/// releases ("2.1.0-dev") the commit too ("2.1.0-dev+1a2b3c4"). The apps
/// bundle whatever engine their commit has, so without it a bug report
/// could not say which one it is about. Without git, or outside a clone
/// (the Docker lab), the commit is left out.
fn engineVersion(b: *std.Build) []const u8 {
    const version = manifest.version;
    if (!std.mem.endsWith(u8, version, "-dev")) return version;
    // Zig would reuse this answer after the next commit otherwise.
    b.graph.poisonCache();
    const git = [_][]const u8{ "git", "rev-parse", "--short=7", "HEAD" };
    return switch (b.runFallible(&git, .{ .stderr_behavior = .ignore })) {
        .success => |commit| b.fmt("{s}+{s}", .{ version, std.mem.trim(u8, commit, "\r\n") }),
        else => version,
    };
}

/// Build the `ns` executable for one target.
fn buildExe(
    b: *std.Build,
    target: std.Build.ResolvedTarget,
    optimize: std.lang.Optimize,
) *std.Build.Step.Compile {
    const libs = buildLibraries(b, target, optimize);
    const exe_module = b.createModule(.{
        .root_source_file = b.path("src/core/main.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = true,
        // main.zig reaches the rest of src/core by relative import, so
        // the exe needs only what those files import by name.
        .imports = &.{
            .{ .name = "bindings", .module = libs.bindings },
        },
    });
    exe_module.addOptions("build_options", libs.build_options);
    linkNativeDeps(b, exe_module, target);
    return b.addExecutable(.{ .name = "ns", .root_module = exe_module });
}

/// Everything compiled here also compiles the C helpers and, on
/// Windows, links the system libraries they call: iphlpapi for SendARP
/// (resolver.c), the neighbor table (neighbors.c), the routing table
/// (routes.c), the adapter list (multicast.c) and IcmpSendEcho2 (icmp_ping.c), ws2_32 for Winsock
/// (resolver.c, neighbors.c, tcp_probe.c, multicast.c), dnsapi for
/// reverse DNS (resolver.c).
fn linkNativeDeps(b: *std.Build, mod: *std.Build.Module, target: std.Build.ResolvedTarget) void {
    mod.addCSourceFile(.{ .file = b.path("src/c/resolver.c"), .flags = &[_][]const u8{"-Wall"} });
    mod.addCSourceFile(.{ .file = b.path("src/c/neighbors.c"), .flags = &[_][]const u8{"-Wall"} });
    mod.addCSourceFile(.{ .file = b.path("src/c/routes.c"), .flags = &[_][]const u8{"-Wall"} });
    mod.addCSourceFile(.{ .file = b.path("src/c/icmp_ping.c"), .flags = &[_][]const u8{"-Wall"} });
    // UDP sockets for multicast discovery (see multicast.h).
    mod.addCSourceFile(.{ .file = b.path("src/c/multicast.c"), .flags = &[_][]const u8{"-Wall"} });
    mod.addIncludePath(b.path("src/c"));
    if (target.result.os.tag == .windows) {
        // Winsock TCP probing with a timeout (see tcp_probe.h).
        mod.addCSourceFile(.{ .file = b.path("src/c/tcp_probe.c"), .flags = &[_][]const u8{"-Wall"} });
        mod.linkSystemLibrary("iphlpapi", .{});
        mod.linkSystemLibrary("ws2_32", .{});
        mod.linkSystemLibrary("dnsapi", .{});
    }
}

const ReleaseTarget = struct {
    query: std.Target.Query,
    dest_dir: []const u8,
};

/// The five platforms `zig build release` produces. Abi is left as
/// the default everywhere except Linux, where the docs use explicit
/// gnu; macOS especially must not pin one.
fn releaseTargets() [5]ReleaseTarget {
    return .{
        .{ .query = .{ .cpu_arch = .x86_64, .os_tag = .windows }, .dest_dir = "releases/windows" },
        .{ .query = .{ .cpu_arch = .x86_64, .os_tag = .macos }, .dest_dir = "releases/macos-x86_64" },
        .{ .query = .{ .cpu_arch = .aarch64, .os_tag = .macos }, .dest_dir = "releases/macos-arm64" },
        .{ .query = .{ .cpu_arch = .x86_64, .os_tag = .linux, .abi = .gnu }, .dest_dir = "releases/linux-x86_64" },
        .{ .query = .{ .cpu_arch = .aarch64, .os_tag = .linux, .abi = .gnu }, .dest_dir = "releases/linux-arm64" },
    };
}
