//! Bounded browser adapter. No WASI, filesystem, or allocator imports.
//! Each call borrows input and replaces output. The host copies the result.
const std = @import("std");
const names = @import("names.zig");
const dump = @import("dump.zig");
const pb = @import("printable_binary");

var input: [8192]u8 = undefined;
var output: [input.len * 3 + 1]u8 = undefined;
var arena: [512 * 1024]u8 = undefined;

export fn source() usize {
	return @intFromPtr(&input);
}
export fn result() usize {
	return @intFromPtr(&output);
}
export fn capacity() usize {
	return input.len;
}

fn platform(id: u32) ?names.Os {
	return switch (id) {
		0 => .linux,
		1 => .macos,
		2 => .windows,
		else => null,
	};
}

fn copy(bytes: []const u8) i32 {
	if (bytes.len > output.len) return -1;
	@memcpy(output[0..bytes.len], bytes);
	return @intCast(bytes.len);
}

export fn native(id: u32, len: usize) i32 {
	if (len > input.len) return -1;
	const os = platform(id) orelse return -1;
	const key = names.toNative(os, input[0..len], .{}, &output) catch return -1;
	return @intCast(key.len);
}

export fn logical(id: u32, len: usize) i32 {
	if (len > input.len) return -1;
	const os = platform(id) orelse return -1;
	var scratch: [names.native_buf_len]u8 = undefined;
	return copy(names.fromNativeInto(os, input[0..len], .{}, &scratch) orelse return -1);
}

export fn quarantine(id: u32, len: usize) i32 {
	if (len > input.len) return -1;
	return @intFromBool(names.isQuarantine(platform(id) orelse return -1, input[0..len]));
}

export fn encode(len: usize) i32 {
	if (len > input.len) return -1;
	var pool = std.heap.FixedBufferAllocator.init(&arena);
	return copy(pb.encode(pool.allocator(), input[0..len], .{ .spaces = true }) catch return -1);
}

export fn decode(len: usize) i32 {
	if (len > input.len) return -1;
	var pool = std.heap.FixedBufferAllocator.init(&arena);
	return copy(pb.decode(pool.allocator(), input[0..len], .{}) catch return -1);
}

// Only UTF-8 paths and logical keys occur in the fixed sample tree.
extern "demo" fn field(key: [*]const u8, key_len: usize, value: [*]const u8, value_len: usize) void;
fn emit(ok: *bool, kind: dump.Field, key: []const u8, value: []const u8) bool {
	ok.* = switch (kind) {
		.path => dump.isContainedRelativePath(value),
		.xattr => names.validateLogical(key) == null,
		.path_pb, .xattr_pb => false,
	};
	if (ok.*) field(key.ptr, key.len, value.ptr, value.len);
	return ok.*;
}

export fn parse(len: usize) i32 {
	if (len > input.len) return -1;
	var pool = std.heap.FixedBufferAllocator.init(&arena);
	var ok = false;
	dump.parseLine(pool.allocator(), input[0..len], &ok, emit) catch return -1;
	return if (ok) 0 else -1;
}
