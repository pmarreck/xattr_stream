//! Logical attribute-name policy: one portable name grammar mapped onto each
//! OS's native rules. Pure computation, no I/O, no allocation.
//!
//! Logical mode (default): the caller's name has no OS namespace. Linux stores
//! it under `user.<name>`. Linux and Windows escape Apple keys. The mapping is a
//! bijection, so `fromNativeInto(toNative(x)) == x`, and native names that are not
//! reachable from the logical layer (other Linux namespaces,
//! NTFS `$` streams, `Zone.Identifier`) are hidden from logical listings.
//!
//! Raw mode: names pass through untouched except for hard OS limits and, on
//! Windows, the three path-injection characters (`:`, `\`, `/`).
const std = @import("std");

pub const Os = enum { linux, macos, windows };

pub const NameOptions = struct {
	raw: bool = false,
};

pub const Rejection = enum {
	empty,
	too_long,
	control_char,
	forbidden_char,
	reserved,
	not_utf8,
	edge_whitespace_or_dot,
	/// Starts with `user.`: the Linux namespace is applied by the library and
	/// must not be spelled by the caller (it would store user.user.x on Linux).
	linux_namespace,
	/// Raw mode only: fails a hard OS limit or Windows path-injection rule.
	invalid_native,
};

pub const NameError = error{InvalidName};

/// macOS XATTR_MAXNAMELEN (127) is the strictest of the three targets, so it
/// bounds the portable grammar.
pub const max_logical_len = 127;
pub const linux_user_prefix = "user.";
/// Largest native name (Linux/Windows: 255) plus the NUL terminator.
pub const native_buf_len = 256 + 1;

/// Characters that are illegal in Windows stream names or would inject a path
/// component. Apple colons are encoded before opening a Windows stream.
const forbidden_chars = "/\\:*?\"<>|";
/// Windows path-injection characters, rejected even in raw mode.
const windows_injection_chars = ":\\/";
const reserved_prefixes_ci = [_][]const u8{"$"};
const reserved_exact_ci = [_][]const u8{"zone.identifier"};

pub fn maxNativeLen(os: Os) usize {
	return switch (os) {
		.linux, .windows => 255,
		.macos => 127,
	};
}

/// Classify a logical name. Returns null when the name is acceptable on every
/// supported OS, otherwise the first reason it is not.
pub fn validateLogical(name: []const u8) ?Rejection {
	if (name.len == 0) return .empty;
	if (name.len > max_logical_len) return .too_long;
	const metadata = std.ascii.startsWithIgnoreCase(name, "com.apple.");
	for (name) |c| {
		if (metadata and c == ':') continue;
		if (c < 0x20 or c == 0x7f) return .control_char;
		if (std.mem.indexOfScalar(u8, forbidden_chars, c) != null) return .forbidden_char;
	}
	if (!std.unicode.utf8ValidateSlice(name)) return .not_utf8;
	const last = name[name.len - 1];
	if (name[0] == ' ' or last == ' ' or last == '.') return .edge_whitespace_or_dot;
	if (std.ascii.startsWithIgnoreCase(name, linux_user_prefix)) return .linux_namespace;
	for (reserved_prefixes_ci) |p| {
		if (std.ascii.startsWithIgnoreCase(name, p)) return .reserved;
	}
	for (reserved_exact_ci) |e| {
		if (std.ascii.eqlIgnoreCase(name, e)) return .reserved;
	}
	return null;
}

/// Classify a name under the given mode: null when acceptable, otherwise why
/// not. Raw mode reports only `invalid_native`.
pub fn classify(os: Os, name: []const u8, opts: NameOptions) ?Rejection {
	if (!opts.raw) return validateLogical(name);
	var buf: [native_buf_len]u8 = undefined;
	_ = toNative(os, name, opts, &buf) catch return .invalid_native;
	return null;
}

/// Match native names so raw and logical calls use the same policy.
pub fn isQuarantine(os: Os, native: []const u8) bool {
	const key = "com.apple.quarantine";
	return switch (os) {
		.linux => std.mem.eql(u8, native, linux_user_prefix ++ key),
		.macos => std.mem.eql(u8, native, key),
		.windows => std.ascii.eqlIgnoreCase(native, key),
	};
}

/// Human-readable reason, suitable for CLI and consumer error messages.
pub fn rejectionMessage(r: Rejection) [:0]const u8 {
	return switch (r) {
		.empty => "name is empty",
		.too_long => "name is longer than 127 bytes",
		.control_char => "name contains a control character or NUL",
		.forbidden_char => "name contains one of / \\ : * ? \" < > |",
		.reserved => "name is reserved by the OS ($..., Zone.Identifier)",
		.not_utf8 => "name is not valid UTF-8",
		.edge_whitespace_or_dot => "name has leading/trailing space or a trailing dot",
		.linux_namespace => "the user. prefix is reserved: on Linux the library applies the user. namespace itself, so pass the name without it (or use raw names)",
		.invalid_native => "native name is empty, too long, contains NUL, or contains a path character",
	};
}

/// Map a caller-facing name to the NUL-terminated native name for `os`,
/// written into `buf` (at least `native_buf_len` bytes).
pub fn toNative(os: Os, name: []const u8, opts: NameOptions, buf: []u8) NameError![:0]u8 {
	if (opts.raw) {
		if (name.len == 0 or name.len > maxNativeLen(os)) return error.InvalidName;
		if (std.mem.indexOfScalar(u8, name, 0) != null) return error.InvalidName;
		if (os == .windows) {
			for (name) |c| {
				if (std.mem.indexOfScalar(u8, windows_injection_chars, c) != null) return error.InvalidName;
			}
			if (!std.unicode.utf8ValidateSlice(name)) return error.InvalidName;
		}
		return writeZ(buf, &.{name});
	}
	if (classify(os, name, opts) != null) return error.InvalidName;
	if (os == .macos) return writeZ(buf, &.{name});
	const prefix: []const u8 = if (os == .linux) linux_user_prefix else "";
	if (!appleStream(name)) return writeZ(buf, &.{ prefix, name });
	return encodeStream(prefix, name, buf);
}

// PrintableBinary's UTF-8 spelling of byte 0x3a. Only Apple keys use this
// transport. Escape literal glyphs and tildes to avoid aliasing two keys.
const colon = "꞉";

fn appleStream(name: []const u8) bool {
	return std.ascii.startsWithIgnoreCase(name, "com.apple.") and
		(std.mem.indexOfAny(u8, name, ":~") != null or std.mem.indexOf(u8, name, colon) != null);
}

fn encodeStream(prefix: []const u8, name: []const u8, buf: []u8) NameError![:0]u8 {
	// Reserve user. on both targets. At most 117 bytes after com.apple.
	// need escaping, so the compact spelling always fits (5 + 10 + 234).
	const len = name.len + std.mem.count(u8, name, ":") * 2 + std.mem.count(u8, name, "~");
	const replacement: []const u8 = if (len + linux_user_prefix.len > maxNativeLen(.linux)) "~1" else colon;
	var out = std.Io.Writer.fixed(buf);
	out.writeAll(prefix) catch return error.InvalidName;
	var rest = name;
	while (rest.len != 0) {
		const glyph = std.mem.startsWith(u8, rest, colon);
		const part: []const u8 = if (glyph) "~00" else switch (rest[0]) {
			':' => replacement,
			'~' => "~~",
			else => rest[0..1],
		};
		out.writeAll(part) catch return error.InvalidName;
		rest = rest[(if (glyph) colon.len else 1)..];
	}
	out.writeByte(0) catch return error.InvalidName;
	return buf[0 .. out.end - 1 :0];
}

/// Full inverse of toNative. The result borrows native or scratch.
pub fn fromNativeInto(os: Os, native: []const u8, opts: NameOptions, scratch: []u8) ?[]const u8 {
	if (opts.raw) return native;
	const key = switch (os) {
		.linux => if (std.mem.startsWith(u8, native, linux_user_prefix)) native[linux_user_prefix.len..] else return null,
		.macos, .windows => native,
	};
	if (os == .macos or !appleStream(key)) return if (validateLogical(key) == null) key else null;
	if (native.len > maxNativeLen(os) or scratch.len == 0) return null;
	var out = std.Io.Writer.fixed(scratch);
	var rest = key;
	while (rest.len != 0) {
		if (std.mem.startsWith(u8, rest, colon)) {
			out.writeByte(':') catch return null;
			rest = rest[colon.len..];
		} else if (std.mem.startsWith(u8, rest, "~00")) {
			out.writeAll(colon) catch return null;
			rest = rest[3..];
		} else if (rest[0] == '~') {
			if (rest.len < 2) return null;
			out.writeByte(switch (rest[1]) {
				'~' => '~',
				'1' => ':',
				else => return null,
			}) catch return null;
			rest = rest[2..];
		} else {
			out.writeByte(rest[0]) catch return null;
			rest = rest[1..];
		}
	}
	// Reject noncanonical aliases: a get of the listed key must open this stream.
	var buf: [native_buf_len]u8 = undefined;
	const logical = scratch[0..out.end];
	const check = toNative(os, logical, opts, &buf) catch return null;
	return if (std.mem.eql(u8, check, native)) logical else null;
}

/// Borrowed-only inverse. Use fromNativeInto for escaped Apple names.
pub fn fromNative(os: Os, native: []const u8, opts: NameOptions) ?[]const u8 {
	return fromNativeInto(os, native, opts, &.{});
}

fn writeZ(buf: []u8, parts: []const []const u8) NameError![:0]u8 {
	var total: usize = 0;
	for (parts) |p| total += p.len;
	if (total + 1 > buf.len) return error.InvalidName;
	var i: usize = 0;
	for (parts) |p| {
		@memcpy(buf[i..][0..p.len], p);
		i += p.len;
	}
	buf[i] = 0;
	return buf[0..i :0];
}

test {
	_ = @import("names_test.zig");
}
