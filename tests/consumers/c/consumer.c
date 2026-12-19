/*
 * Independent C consumer of the public header, compiled with a compiler
 * other than Zig's (clang, -std=c99 -pedantic) against libxattr_stream.a.
 * Creates its own fixture file in the current directory and removes it.
 */
#include "xattr_stream.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static int failures = 0;
#define CHECK(cond, msg) do { if (!(cond)) { failures++; fprintf(stderr, "FAIL: %s\n", msg); } } while (0)

int main(void) {
	const char *path = "xs_consumer_c.tmp";
	FILE *f = fopen(path, "wb");
	if (!f) { perror("fopen"); return 1; }
	fclose(f);

	unsigned char all[256];
	for (int i = 0; i < 256; i++) all[i] = (unsigned char)i;

	int st = xs_set(path, strlen(path), "probe", 5, all, sizeof all, NULL);
	if (st == XS_UNSUPPORTED) {
		/* Fatal unless declared (the Nix build sandbox refuses setxattr). */
		const char *declared = getenv("XS_EXPECT_UNSUPPORTED");
		remove(path);
		if (declared && strcmp(declared, "1") == 0) return 0;
		fprintf(stderr, "FAIL: filesystem does not support attributes; set XS_EXPECT_UNSUPPORTED=1 where that is expected\n");
		return 1;
	}
	CHECK(st == XS_OK, "xs_set");

	uint64_t len = 0;
	CHECK(xs_size(path, strlen(path), "probe", 5, NULL, &len) == XS_OK && len == 256, "xs_size == 256");

	xs_buffer b = {0};
	CHECK(xs_get(path, strlen(path), "probe", 5, NULL, &b) == XS_OK, "xs_get");
	CHECK(b.len == 256 && memcmp(b.data, all, 256) == 0, "round trip bytes");
	xs_buffer_free(&b);
	CHECK(b.data == NULL && b.len == 0, "xs_buffer_free zeroes");

	unsigned char small[16];
	size_t got = 0;
	CHECK(xs_get_into(path, strlen(path), "probe", 5, small, sizeof small, NULL, &got) == XS_BUFFER_TOO_SMALL, "get_into too small");

	xs_buffer names = {0};
	size_t count = 0;
	CHECK(xs_list(path, strlen(path), NULL, &names, &count) == XS_OK && count == 1, "xs_list count 1");
	CHECK(names.len == 6 && memcmp(names.data, "probe\0", 6) == 0, "xs_list packing");
	xs_buffer_free(&names);

	CHECK(xs_set(path, strlen(path), "a:b", 3, "v", 1, NULL) == XS_INVALID_NAME, "invalid name");
	CHECK(strcmp(xs_status_name(XS_INVALID_NAME), "XS_INVALID_NAME") == 0, "status name");
	CHECK(xs_remove(path, strlen(path), "probe", 5, NULL) == XS_OK, "xs_remove");
	CHECK(xs_remove(path, strlen(path), "probe", 5, NULL) == XS_MISSING, "remove again is missing");
	CHECK(xs_size(path, strlen(path), "probe", 5, NULL, &len) == XS_MISSING, "size after remove");
	const char *q = "com.apple.quarantine";
	const char marker[] = "0081;12345678;Test;";
	xs_options filtered = { 0, 0 };
	xs_options preserve = { XS_FLAG_PRESERVE_QUARANTINE, 0 };
	CHECK(xs_set(path, strlen(path), q, strlen(q), marker, sizeof marker - 1, &preserve) == XS_OK, "set quarantine");
	CHECK(xs_size(path, strlen(path), q, strlen(q), &filtered, &len) == XS_MISSING, "filtered size");
	CHECK(xs_get(path, strlen(path), q, strlen(q), &filtered, &b) == XS_MISSING, "filtered get");
	CHECK(xs_get_into(path, strlen(path), q, strlen(q), small, sizeof small, &filtered, &got) == XS_MISSING, "filtered get_into");
	CHECK(xs_list(path, strlen(path), &filtered, &names, &count) == XS_OK && count == 0, "filtered list");
	xs_buffer_free(&names);
	CHECK(xs_size(path, strlen(path), q, strlen(q), &preserve, &len) == XS_OK && len == sizeof marker - 1, "filter preserves source");
	CHECK(xs_set(path, strlen(path), q, strlen(q), marker, sizeof marker - 1, NULL) == XS_OK, "remove on restore");
	CHECK(xs_size(path, strlen(path), q, strlen(q), &preserve, &len) == XS_MISSING, "destination clear");
	CHECK(xs_set(path, strlen(path), q, strlen(q), marker, sizeof marker - 1, &filtered) == XS_OK, "repeat restore");
	CHECK(strcmp(xs_version(), XS_VERSION) == 0, "version matches header");

	remove(path);
	if (failures == 0) printf("C consumer: ok (%s, %s)\n", xs_version(), xs_target());
	return failures;
}
