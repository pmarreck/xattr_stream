//! Link both public C ABIs for the browser build of xattr-stream.
comptime {
	_ = @import("ffi.zig");
	_ = @import("pb_ffi");
}
