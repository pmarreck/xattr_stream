//! The browser CLI uses the same C entry point, Zig library and traversal
//! as the native executable. Only these filesystem operations cross to the
//! disposable two-file workspace. The host never receives a real path.
const std = @import("std");
const xs = @import("xattr_stream.zig");
const Error = xs.Error;
const Z = [*:0]const u8;

extern "workspace" fn system_id() u32;
extern "workspace" fn attribute(op: u32, path: [*]const u8, path_len: usize, key: [*]const u8, key_len: usize, value: [*]const u8, len: usize) i32;

pub fn platform() xs.names.Os {
	return switch (system_id()) {
		0 => .linux,
		1 => .macos,
		2 => .windows,
		else => unreachable,
	};
}

const Operation = enum(u32) { size, read, write, remove, list_size, list };

fn call(op: Operation, path: Z, key: Z, bytes: []const u8) Error!usize {
	const n = attribute(@intFromEnum(op), path, std.mem.len(path), key, std.mem.len(key), bytes.ptr, bytes.len);
	return switch (n) {
		-1 => error.Missing,
		-2 => error.NotFound,
		-3 => error.BufferTooSmall,
		-4 => error.TooLarge,
		else => if (n < 0) error.Io else @intCast(n),
	};
}

pub fn size(path: Z, key: Z, _: bool) Error!usize {
	return call(.size, path, key, "");
}

pub fn read(path: Z, key: Z, _: bool, buf: []u8) Error!usize {
	return call(.read, path, key, buf);
}

pub fn write(path: Z, key: Z, _: bool, value: []const u8) Error!void {
	_ = try call(.write, path, key, value);
}

pub fn remove(path: Z, key: Z, _: bool) Error!void {
	_ = try call(.remove, path, key, "");
}

pub fn listRaw(allocator: std.mem.Allocator, path: Z, _: bool) Error![]u8 {
	const bytes = try allocator.alloc(u8, try call(.list_size, path, "", ""));
	errdefer allocator.free(bytes);
	if (try call(.list, path, "", bytes) != bytes.len) return error.Changed;
	return bytes;
}

pub fn limits(_: Z) i64 {
	return -1;
}

fn relative(path: []const u8) []const u8 {
	return if (std.mem.startsWith(u8, path, "./")) path[2..] else path;
}

pub fn kindOf(path: []const u8) Error!xs.walk.Kind {
	const name = relative(path);
	if (std.mem.eql(u8, name, ".") or std.mem.eql(u8, name, "album")) return .directory;
	if (std.mem.eql(u8, name, "photo.jpg") or std.mem.eql(u8, name, "album/notes.txt")) return .other;
	return error.NotFound;
}

pub fn children(allocator: std.mem.Allocator, path: []const u8) Error![]xs.walk.Entry {
	const root = std.mem.eql(u8, relative(path), ".");
	const entries = try allocator.alloc(xs.walk.Entry, if (root) 2 else 1);
	errdefer allocator.free(entries);
	entries[0] = .{ .name = try allocator.dupe(u8, if (root) "photo.jpg" else "notes.txt"), .kind = .other };
	errdefer allocator.free(entries[0].name);
	if (root) entries[1] = .{ .name = try allocator.dupe(u8, "album"), .kind = .directory };
	return entries;
}
