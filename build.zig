const std = @import("std");

/// Every target the library and CLI are cross-compiled for by `zig build
/// cross`: all six platforms (PF, <OS>-<ARCH>). Runtime verification happens
/// only where a machine is available; see README.
const cross_targets = [_][]const u8{
	"x86_64-linux-musl",
	"aarch64-linux-musl",
	"x86_64-macos",
	"aarch64-macos",
	"x86_64-windows-gnu",
	"aarch64-windows-gnu",
};

/// Platform name (PF) for a target: <OS>-<ARCH>, OS linux|macos|mswin and
/// ARCH amd64|arm64. Output directories use it instead of compiler triples.
fn platformName(b: *std.Build, target: std.Target) []const u8 {
	const os = switch (target.os.tag) {
		.linux => "linux",
		.macos => "macos",
		.windows => "mswin",
		else => @panic("unsupported OS"),
	};
	const arch = switch (target.cpu.arch) {
		.x86_64 => "amd64",
		.aarch64 => "arm64",
		else => @panic("unsupported architecture"),
	};
	return b.fmt("{s}-{s}", .{ os, arch });
}

const c_flags = [_][]const u8{ "-std=c11", "-Wall", "-Wextra", "-Werror" };
/// Debug builds of the CLI announce themselves on stderr (see main()).
const c_debug_flags = c_flags ++ [_][]const u8{"-DXS_DEBUG_BUILD=1"};

const Artifacts = struct {
	static: *std.Build.Step.Compile,
	shared: *std.Build.Step.Compile,
	cli: *std.Build.Step.Compile,
};

/// The Zig core links libc only where the OS adapter needs it (macOS
/// libSystem). Linux uses raw syscalls; Windows imports kernel32 directly.
/// Native builds on a macOS host target a fixed minimum release instead of
/// the running one, so the archive links without deployment-target warnings
/// into programs built for older macOS (the Nix toolchain links for 14.0).
fn defaultTarget() std.Target.Query {
	if (@import("builtin").os.tag != .macos) return .{};
	return .{ .os_tag = .macos, .os_version_min = .{ .semver = .{ .major = 13, .minor = 0, .patch = 0 } } };
}

fn coreNeedsLibc(target: std.Build.ResolvedTarget) bool {
	return target.result.os.tag == .macos;
}

/// pkg-config metadata for C/Rust/other consumers. The prefix is derived from
/// `${pcfiledir}` so the same file works from zig-out/, the Nix store, or any
/// copied install tree (relocatable). Libs.private lists what a static link
/// needs beyond the archive itself.
fn pkgConfigFile(b: *std.Build, target: std.Build.ResolvedTarget) std.Build.LazyPath {
	const private_libs = switch (target.result.os.tag) {
		.windows => "-lkernel32",
		else => "",
	};
	const contents = b.fmt(
		\\prefix=${{pcfiledir}}/../..
		\\libdir=${{prefix}}/lib
		\\includedir=${{prefix}}/include
		\\
		\\Name: xattr_stream
		\\Description: Cross-platform binary-safe file attributes (C ABI)
		\\URL: https://github.com/pmarreck/xattr_stream
		\\Version: {s}
		\\Cflags: -I${{includedir}}
		\\Libs: -L${{libdir}} -lxattr_stream
		\\Libs.private: {s}
		\\
	, .{ @import("build.zig.zon").version, private_libs });
	return b.addWriteFiles().add("xattr_stream.pc", contents);
}

/// On Linux the CLI is built against musl so it is a fully static binary that
/// runs on any distribution (and inside the Nix sandbox, which has no
/// /lib64 loader for a glibc-linked executable). Libraries keep the
/// requested target so consumers link against their own libc.
fn cliTarget(b: *std.Build, target: std.Build.ResolvedTarget) std.Build.ResolvedTarget {
	if (target.result.os.tag != .linux or target.result.abi.isMusl()) return target;
	var q = target.query;
	q.abi = .musl;
	return b.resolveTargetQuery(q);
}

/// src/ffi.zig is the ONLY root that defines `export fn xs_*`; the
/// importable `xattr_stream` module never emits C symbols.
fn staticLib(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) *std.Build.Step.Compile {
	const mod = b.createModule(.{
		.root_source_file = b.path("src/ffi.zig"),
		.target = target,
		.optimize = optimize,
		.pic = true,
		.link_libc = coreNeedsLibc(target),
	});
	return b.addLibrary(.{
		.name = "xattr_stream",
		.linkage = .static,
		.root_module = mod,
	});
}

fn makeArtifacts(b: *std.Build, target: std.Build.ResolvedTarget, optimize: std.builtin.OptimizeMode) Artifacts {
	const libc = coreNeedsLibc(target);
	const static_lib = staticLib(b, target, optimize);

	const shared_mod = b.createModule(.{
		.root_source_file = b.path("src/ffi.zig"),
		.target = target,
		.optimize = optimize,
		.pic = true,
		.link_libc = libc,
	});
	const shared_lib = b.addLibrary(.{
		.name = "xattr_stream",
		.linkage = .dynamic,
		.root_module = shared_mod,
	});

	// The CLI is C and reaches the core only through include/xattr_stream.h.
	// Binary values in listings are rendered with printable_binary, consumed
	// the same way: its static library through its own C header.
	const cli_tgt = cliTarget(b, target);
	const cli_lib = if (cli_tgt.result.abi == target.result.abi) static_lib else staticLib(b, cli_tgt, optimize);
	const pb = b.dependency("printable_binary", .{ .target = cli_tgt, .optimize = optimize });
	const cli_mod = b.createModule(.{
		.target = cli_tgt,
		.optimize = optimize,
		.link_libc = true,
	});
	cli_mod.addIncludePath(b.path("include"));
	cli_mod.addIncludePath(pb.path("src"));
	cli_mod.addCSourceFile(.{ .file = b.path("src/xattr_stream_cli.c"), .flags = if (optimize == .Debug) &c_debug_flags else &c_flags });
	cli_mod.linkLibrary(cli_lib);
	cli_mod.linkLibrary(pb.artifact("printable_binary"));
	const cli = b.addExecutable(.{
		.name = "xattr-stream",
		.root_module = cli_mod,
	});

	return .{ .static = static_lib, .shared = shared_lib, .cli = cli };
}

pub fn build(b: *std.Build) void {
	addPages(b);
	const target = b.standardTargetOptions(.{ .default_target = defaultTarget() });
	const optimize = b.option(std.builtin.OptimizeMode, "optimize", "Optimization mode (default: ReleaseFast)") orelse .ReleaseFast;

	// Importable Zig module for sibling Zig projects (no C exports).
	_ = b.addModule("xattr_stream", .{
		.root_source_file = b.path("src/xattr_stream.zig"),
		.target = target,
		.optimize = optimize,
		.link_libc = coreNeedsLibc(target),
	});

	const native = makeArtifacts(b, target, optimize);
	b.installArtifact(native.static);
	// The DLL import library would collide with the static .lib on Windows;
	// C and Rust consumers link the static library, LuaJIT loads the DLL/.so.
	b.getInstallStep().dependOn(&b.addInstallArtifact(native.shared, .{ .implib_dir = .disabled }).step);
	b.installArtifact(native.cli);
	b.installFile("include/xattr_stream.h", "include/xattr_stream.h");
	b.getInstallStep().dependOn(&b.addInstallFile(pkgConfigFile(b, target), "lib/pkgconfig/xattr_stream.pc").step);

	const lib_step = b.step("lib", "Build only the static and shared libraries");
	lib_step.dependOn(&native.static.step);
	lib_step.dependOn(&native.shared.step);

	// Unit + integration tests. Each root pulls in its own test declarations.
	const test_step = b.step("test", "Run Zig unit and integration tests");
	const test_roots = [_][]const u8{ "src/xattr_stream.zig", "src/ffi.zig", "src/names.zig", "src/dump.zig" };
	for (test_roots) |root| {
		const t = b.addTest(.{
			.root_module = b.createModule(.{
				.root_source_file = b.path(root),
				.target = target,
				.optimize = optimize,
				.link_libc = coreNeedsLibc(target),
			}),
		});
		test_step.dependOn(&b.addRunArtifact(t).step);
	}

	// Cross-compile every supported target into <prefix>/<PF>/[musl/]<optimize>/;
	// the musl directory names the Linux C library (the targets are static
	// musl), and other platforms have none.
	const cross_step = b.step("cross", "Cross-compile library and CLI for all supported targets");
	for (cross_targets) |triple| {
		const query = std.Target.Query.parse(.{ .arch_os_abi = triple }) catch unreachable;
		const rt = b.resolveTargetQuery(query);
		const arts = makeArtifacts(b, rt, optimize);
		const variant = if (rt.result.os.tag == .linux) "/musl" else "";
		const out_dir = b.fmt("{s}{s}/{s}", .{ platformName(b, rt.result), variant, @tagName(optimize) });
		const lib_dir = b.fmt("{s}/lib", .{out_dir});
		const bin_dir = b.fmt("{s}/bin", .{out_dir});
		cross_step.dependOn(&b.addInstallArtifact(arts.static, .{
			.dest_dir = .{ .override = .{ .custom = lib_dir } },
		}).step);
		cross_step.dependOn(&b.addInstallArtifact(arts.shared, .{
			.dest_dir = .{ .override = .{ .custom = lib_dir } },
			.implib_dir = .disabled,
			.pdb_dir = .disabled,
		}).step);
		cross_step.dependOn(&b.addInstallArtifact(arts.cli, .{
			.dest_dir = .{ .override = .{ .custom = bin_dir } },
			.pdb_dir = .disabled,
		}).step);
	}
}

fn addPages(b: *std.Build) void {
	const wasm = b.resolveTargetQuery(.{ .cpu_arch = .wasm32, .os_tag = .freestanding });
	const pb = b.dependency("printable_binary", .{ .target = wasm, .optimize = std.builtin.OptimizeMode.ReleaseSmall });
	const demo = b.addExecutable(.{
		.name = "attributes",
		.root_module = b.createModule(.{
			.root_source_file = b.path("src/pages.zig"),
			.target = wasm,
			.optimize = .ReleaseSmall,
			.imports = &.{.{ .name = "printable_binary", .module = pb.module("printable_binary") }},
		}),
	});
	demo.entry = .disabled;
	demo.rdynamic = true;
	const install = b.addInstallArtifact(demo, .{});
	b.step("pages-wasm", "Build the browser metadata adapter").dependOn(&install.step);
}
