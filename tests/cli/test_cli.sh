#!/usr/bin/env bash
# CLI surface tests for xattr-stream. Driven against a compiled binary given
# as argv[1]. No `set -e`: commands under test are expected to fail; the
# harness asserts on exit codes explicitly and accumulates failures.
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=../lib/capture.bash
source "$ROOT/tests/lib/capture.bash"
# shellcheck source=../../scripts/pf.bash
source "$ROOT/scripts/pf.bash"

BIN="${1:-}"
if [[ -z "$BIN" || ! -x "$BIN" ]]; then
	echo "usage: test_cli.sh <path/to/xattr-stream>" >&2
	exit 2
fi
BIN="$(cd "$(dirname "$BIN")" && pwd)/$(basename "$BIN")"

failures=0
passes=0
current=""

pass() { passes=$((passes + 1)); }
# A check that cannot apply on this platform (not a failure, not a pass):
# printed and counted so the summary never looks greener than it is.
not_applicable=0
na() {
	not_applicable=$((not_applicable + 1))
	printf 'n/a [%s]: %s\n' "$current" "$*"
}
fail() {
	failures=$((failures + 1))
	printf 'FAIL [%s]: %s\n' "$current" "$*" >&2
}
assert_rc() { [[ "$rc" -eq "$1" ]] && pass || fail "expected rc=$1 got rc=$rc (stderr=$err)"; }
assert_out() { [[ "$out" == "$1" ]] && pass || fail "expected stdout '$1' got '$out'"; }
assert_err_has() { [[ "$err" == *"$1"* ]] && pass || fail "expected stderr to contain '$1' got '$err'"; }
assert_err_empty() { [[ -z "$err" ]] && pass || fail "expected empty stderr got '$err'"; }

os_name() { uname -s; }

# Windows conventions follow the effective platform: the OS environment
# variable when it is linux, macos or mswin, else the platform the binary was
# built for (so Windows' own OS=Windows_NT changes nothing). Under mswin, text
# output ends lines with CRLF and switches may also be spelled /name.
compiled_os="$(OS= "$BIN" --about)"
compiled_os="${compiled_os##* PF=}"
compiled_os="${compiled_os%%-*}"
case "${OS:-}" in
	linux|macos|mswin) eff_os="$OS" ;;
	*) eff_os="$compiled_os" ;;
esac

# Every capture checks the line endings of the effective platform, then
# normalizes CRLF to LF so each assertion below is written once for both.
# `get` without --json writes raw value bytes, never translated, so its
# stdout is left alone.
eval "capture_raw() $(declare -f capture | tail -n +2)"
check_eol() {
	local -n s="$1"
	if [[ "$2" == mswin ]]; then
		local rest="${s//$'\r\n'/}"
		[[ "$rest" != *$'\n'* ]] || fail "$1 has a line ending in bare LF under mswin: '$s'"
		s="${s//$'\r\n'/$'\n'}"
		s="${s%$'\r'}"
	else
		[[ "$s" != *$'\r'* ]] || fail "$1 has CR off Windows: '$s'"
	fi
}
# The same check as a filter, for output read through a pipe: it removes the
# CR of each CRLF under mswin, and marks any line that breaks the rule so the
# assertion that follows fails.
eol() {
	if [[ "$eff_os" == mswin ]]; then
		awk '{ if (sub(/\r$/, "")) print; else print $0 "<<bare LF>>" }'
	else
		awk '{ if (/\r/) print $0 "<<CR>>"; else print }'
	fi
}
capture() {
	capture_raw "$@"
	local a got=0 json=0 os="$eff_os"
	# `capture env OS=<value> "$BIN" ...` sets the platform for that call.
	if [[ "${1:-}" == env && "${2:-}" == OS=* ]]; then
		case "${2#OS=}" in linux|macos|mswin) os="${2#OS=}" ;; *) os="$compiled_os" ;; esac
	fi
	for a in "$@"; do
		[[ "$a" == get ]] && got=1
		[[ "$a" == --json || "$a" == /json ]] && json=1
	done
	[[ $got -eq 1 && $json -eq 0 ]] || check_eol out "$os"
	check_eol err "$os"
}

# Native spelling of a logical name on this OS (mirrors names.zig for --raw tests).
native_name() {
	case "$(os_name)" in
		Linux) printf 'user.%s' "$1" ;;
		*) printf '%s' "$1" ;;
	esac
}

tmpdir="$(mktemp -d "${TMPDIR:-/tmp}/xattr_stream_cli.XXXXXX")"
cleanup() { rm -rf "$tmpdir"; }
trap cleanup EXIT

allbytes="$tmpdir/allbytes.bin"
for i in $(seq 0 255); do printf "\\$(printf '%03o' "$i")"; done >"$allbytes"

new_file() {
	local f="$tmpdir/$1"
	: >"$f"
	printf '%s' "$f"
}

# Probe once: a filesystem that cannot hold attributes at all fails the suite,
# unless the run declares that case with XS_EXPECT_UNSUPPORTED=1 (the Nix
# build sandbox refuses setxattr everywhere). Then the probe's XS_UNSUPPORTED
# exit and message are the whole verdict.
probe="$(new_file probe)"
out=""; err=""; rc=0
capture "$BIN" put "$probe" probe <<<"x"
if [[ "$rc" -eq 3 ]]; then
	if [[ "${XS_EXPECT_UNSUPPORTED:-}" == 1 ]]; then
		[[ "$err" == *"XS_UNSUPPORTED"* ]] || { echo "FAIL: unsupported put did not name XS_UNSUPPORTED: $err" >&2; exit 1; }
		echo "CLI tests: declared unsupported; attribute tests not run ($tmpdir refuses attributes)"
		exit 0
	fi
	echo "FAIL: $tmpdir does not support attributes; set XS_EXPECT_UNSUPPORTED=1 where that is expected" >&2
	exit 1
fi

current="help"
out=""; err=""; rc=0; capture "$BIN" --help
assert_rc 0
for word in put get len del lst dump dmp limits lim load --root --allow-unsafe-paths --nofollow --raw --preserve-quarantine --no-quarantine --limit --json --quiet --recurse --depth --depth-first --values --debug --color --no-color --hex --max-width --utf8 --tsv --csv --table --md --cols --about; do
	[[ "$out" == *"$word"* ]] && pass || fail "help missing '$word'"
done
out=""; err=""; rc=0; capture "$BIN" -h
assert_rc 0

current="version"
out=""; err=""; rc=0; capture "$BIN" --version
assert_rc 0
[[ "$out" =~ ^xattr-stream\ [0-9]+\.[0-9]+\.[0-9]+$ ]] && pass || fail "unexpected version line '$out'"

current="probe quarantine support before --version"
version_line="$out"
capture "$BIN" --preserve-quarantine --version
assert_rc 0
assert_out "$version_line"
capture "$BIN" --unknown-quarantine-option --version
assert_rc 2
assert_err_has "unknown option"

current="about"
out=""; err=""; rc=0; capture "$BIN" --about
assert_rc 0
[[ "$(printf '%s' "$out" | wc -l)" -eq 0 ]] && pass || fail "--about must be one line"
[[ "$out" == *"xattr-stream"* && "$out" =~ [0-9]+\.[0-9]+\.[0-9]+ ]] && pass || fail "--about missing name/version: '$out'"
# The platform name (PF) comes from uname, independently of the binary. On
# Linux the C library variant comes from the executable's own ELF header: a
# glibc loader means gnu, a static or musl-loaded binary means musl. Other
# platforms report no variant.
case "$(host_pf)" in
	linux-*)
		case "$(file -L "$BIN")" in
			*ld-linux*) want_variant=" VARIANT=gnu" ;;
			*"statically linked"*|*ld-musl*) want_variant=" VARIANT=musl" ;;
			*) want_variant=" VARIANT=unknown" ;;
		esac ;;
	*) want_variant="" ;;
esac
[[ "$out" == *" PF=$(host_pf)$want_variant" ]] && pass || fail "--about should end with 'PF=$(host_pf)$want_variant': '$out'"

current="usage errors"
out=""; err=""; rc=0; capture "$BIN"
assert_rc 2
assert_err_has "Usage"
out=""; err=""; rc=0; capture "$BIN" --bogus
assert_rc 2
out=""; err=""; rc=0; capture "$BIN" get onlyonearg
assert_rc 2
out=""; err=""; rc=0; capture "$BIN" frobnicate a b
assert_rc 2
out=""; err=""; rc=0; capture "$BIN" --limit notanumber len a b
assert_rc 2

current="len missing"
f="$(new_file f1)"
out=""; err=""; rc=0; capture "$BIN" len "$f" nope
assert_rc 0
assert_out "-1"
assert_err_empty

current="binary round trip"
f="$(new_file f2)"
out=""; err=""; rc=0; capture "$BIN" put "$f" llc.mecha.probe <"$allbytes"
assert_rc 0
assert_err_empty
out=""; err=""; rc=0; capture "$BIN" len "$f" llc.mecha.probe
assert_rc 0
assert_out "256"
"$BIN" get "$f" llc.mecha.probe >"$tmpdir/got.bin" 2>"$tmpdir/got.err"
[[ $? -eq 0 ]] && pass || fail "get rc"
cmp -s "$allbytes" "$tmpdir/got.bin" && pass || fail "get round-trip bytes differ"
[[ ! -s "$tmpdir/got.err" ]] && pass || fail "get wrote to stderr: $(cat "$tmpdir/got.err")"

current="set alias and overwrite"
out=""; err=""; rc=0; capture "$BIN" set "$f" llc.mecha.probe <<<"short"
assert_rc 0
out=""; err=""; rc=0; capture "$BIN" len "$f" llc.mecha.probe
assert_out "6"

current="empty value"
f="$(new_file f3)"
out=""; err=""; rc=0; capture "$BIN" put "$f" empty </dev/null
assert_rc 0
out=""; err=""; rc=0; capture "$BIN" len "$f" empty
assert_out "0"
out=""; err=""; rc=0; capture "$BIN" get "$f" empty
assert_rc 0
assert_out ""
out=""; err=""; rc=0; capture "$BIN" lst "$f"
assert_out "empty"

current="get missing"
out=""; err=""; rc=0; capture "$BIN" get "$f" nope
assert_rc 4
assert_err_has "XS_MISSING"
assert_out ""

current="del and lst"
f="$(new_file f4)"
for n in alpha beta.gamma delta; do "$BIN" put "$f" "$n" <<<"$n" || fail "put $n"; done
out=""; err=""; rc=0; capture "$BIN" lst "$f"
assert_rc 0
[[ "$(printf '%s\n' "$out" | sort | tr '\n' ' ')" == "alpha beta.gamma delta " ]] && pass || fail "lst mismatch: '$out'"
out=""; err=""; rc=0; capture "$BIN" list "$f"
assert_rc 0
out=""; err=""; rc=0; capture "$BIN" del "$f" beta.gamma
assert_rc 0
out=""; err=""; rc=0; capture "$BIN" del "$f" beta.gamma
assert_rc 0
out=""; err=""; rc=0; capture "$BIN" lst "$f"
[[ "$out" != *"beta.gamma"* ]] && pass || fail "beta.gamma still listed"
out=""; err=""; rc=0; capture "$BIN" len "$f" beta.gamma
assert_out "-1"

current="json output"
out=""; err=""; rc=0; capture "$BIN" --json lst "$f"
assert_rc 0
assert_out '["alpha","delta"]'
out=""; err=""; rc=0; capture "$BIN" --json len "$f" alpha
assert_out '{"len":6}'
out=""; err=""; rc=0; capture "$BIN" --json len "$f" nope
assert_out '{"len":-1}'
out=""; err=""; rc=0; capture "$BIN" --json limits "$f"
[[ "$out" =~ ^\{\"max_value_bytes\":-?[0-9]+\}$ ]] && pass || fail "json limits: '$out'"
out=""; err=""; rc=0; capture "$BIN" --json get "$f" nope
assert_rc 4
[[ "$err" =~ ^\{\"status\":\"XS_MISSING\" ]] && pass || fail "json error: '$err'"
out=""; err=""; rc=0; capture "$BIN" --json lst "$(new_file f5)"
assert_out '[]'

current="Apple attributes and quarantine policy"
apple="$(new_file apple)"
q=com.apple.quarantine
native_q="$(native_name "$q")"
printf '0081;12345678;Test;' | "$BIN" --preserve-quarantine put "$apple" "$q" || fail "put quarantine"
printf keep | "$BIN" put "$apple" "$q.extra" || fail "put neighbor"
capture "$BIN" --raw --preserve-quarantine get "$apple" "$native_q"
assert_rc 0
assert_out '0081;12345678;Test;'
capture "$BIN" --json dump "$apple"
assert_rc 0
assert_out "{\"path\":\"$apple\",\"xattrs\":{\"$q.extra\":\"keep\"}}"
capture "$BIN" --raw --preserve-quarantine --dequarantine lst "$apple"
assert_rc 0
assert_out "$native_q.extra"
capture "$BIN" --no-quarantine --preserve-quarantine --json dump "$apple"
assert_rc 0
apple_dump="$out"
capture "$BIN" --raw len "$apple" "$native_q"
assert_out -1
capture "$BIN" --preserve-quarantine --unquarantine get "$apple" "$q"
assert_rc 4
capture "$BIN" --allow-unsafe-paths load <<<"$apple_dump"
assert_rc 0
capture "$BIN" --preserve-quarantine len "$apple" "$q"
assert_out -1
capture "$BIN" --preserve-quarantine --allow-unsafe-paths load <<<"$apple_dump"
assert_rc 0
capture "$BIN" --preserve-quarantine get "$apple" "$q"
assert_out '0081;12345678;Test;'

current="Apple values over the selected limit never truncate"
capture "$BIN" --preserve-quarantine --limit 4 --json dump "$apple"
assert_rc 1
assert_err_has XS_TOO_LARGE
assert_out "{\"path\":\"$apple\",\"xattrs\":{\"$q.extra\":\"keep\"}}"
capture "$BIN" --limit 4 --root "$tmpdir" load <<<'{"path":"apple","xattrs":{"com.apple.quarantine.extra":"12345"}}'
assert_rc 1
assert_err_has XS_TOO_LARGE
capture "$BIN" get "$apple" "$q.extra"
assert_out keep

if [[ "$(os_name)" == Linux ]]; then
	current="Mac metadata in a Linux user attribute"
	key=com.apple.metadata:kMDItemWhereFroms
	"$BIN" put "$apple" "$key" <"$allbytes" || fail "write metadata"
	"$BIN" --raw get "$apple" "user.com.apple.metadata꞉kMDItemWhereFroms" >"$tmpdir/metadata"
	cmp -s "$allbytes" "$tmpdir/metadata" && pass || fail "native metadata bytes differ"
	(cd "$tmpdir" && "$BIN" --json dump apple) >"$tmpdir/apple.jsonl" || fail "dump metadata"
	"$BIN" del "$apple" "$key" || fail "delete metadata"
	"$BIN" load --root "$tmpdir" "$tmpdir/apple.jsonl" || fail "restore metadata"
	"$BIN" get "$apple" "$key" >"$tmpdir/restored"
	cmp -s "$allbytes" "$tmpdir/restored" && pass || fail "restored metadata bytes differ"
fi

current="invalid names"
missing_path="$tmpdir/does-not-exist"
for n in "a:b" "..\\x" '$DATA' "Zone.Identifier" "trailing." ""; do
	out=""; err=""; rc=0; capture "$BIN" put "$missing_path" "$n" <<<"v"
	assert_rc 8
	assert_err_has "XS_INVALID_NAME"
	out=""; err=""; rc=0; capture "$BIN" len "$missing_path" "$n"
	assert_rc 8
done

current="user. prefix is reserved for Linux"
f="$(new_file f5b)"
out=""; err=""; rc=0; capture "$BIN" put "$f" user.foo <<<"v"
assert_rc 8
assert_err_has "XS_INVALID_NAME"
assert_err_has "Linux"
assert_err_has "user."
out=""; err=""; rc=0; capture "$BIN" --json len "$f" user.foo
assert_rc 8
[[ "$err" == *'"reason":"XS_NAME_LINUX_NAMESPACE"'* ]] && pass || fail "json error should carry the name rejection reason: '$err'"
out=""; err=""; rc=0; capture "$BIN" --raw put "$f" "$(native_name rawok)" <<<"v"
assert_rc 0

current="portability warning above 3916 bytes"
# 3916 is the largest value one 4 KiB ext4 attribute block holds next to the
# longest valid name (4044 - 128); measured on ext4 as 4044 - round_up4(len).
f="$(new_file f5c)"
head -c 3916 /dev/zero >"$tmpdir/exact4k"
head -c 3917 /dev/zero >"$tmpdir/over4k"
out=""; err=""; rc=0; capture "$BIN" put "$f" k <"$tmpdir/exact4k"
assert_rc 0
assert_err_empty
out=""; err=""; rc=0; capture "$BIN" put "$f" k <"$tmpdir/over4k"
assert_rc 0
assert_err_has "warning"
assert_err_has "3916"
out=""; err=""; rc=0; capture "$BIN" --quiet put "$f" k <"$tmpdir/over4k"
assert_rc 0
assert_err_empty
out=""; err=""; rc=0; capture "$BIN" --json put "$f" k <"$tmpdir/over4k"
assert_rc 0
[[ "$err" =~ ^\{\"warning\": ]] && pass || fail "json warning: '$err'"
out=""; err=""; rc=0; capture "$BIN" len "$f" k
assert_out "3917"

current="recursive listing"
tree="$tmpdir/tree"
mkdir -p "$tree/a/x" "$tree/b"
: >"$tree/a/x/deep"; : >"$tree/a/y"; : >"$tree/b/z"; : >"$tree/f1"
ln -s a "$tree/l"
printf 'r' | "$BIN" put "$tree" root.attr
printf 'A' | "$BIN" put "$tree/a" a.attr
"$BIN" put "$tree/a/x/deep" deep.attr <"$allbytes"
printf 'one' | "$BIN" put "$tree/f1" f1.attr
printf 'two' | "$BIN" put "$tree/f1" f1.other
"$BIN" put "$tree/b/z" z.attr </dev/null
bfs="$tree	root.attr
$tree/a	a.attr
$tree/f1	f1.attr
$tree/f1	f1.other
$tree/l	a.attr
$tree/b/z	z.attr
$tree/a/x/deep	deep.attr"
out=""; err=""; rc=0; capture "$BIN" lst -r "$tree"
assert_rc 0
assert_err_empty
assert_out "$bfs"
out=""; err=""; rc=0; capture "$BIN" --recurse lst "$tree"
assert_out "$bfs"
out=""; err=""; rc=0; capture "$BIN" lst -r --depth-first "$tree"
assert_out "$tree	root.attr
$tree/a	a.attr
$tree/a/x/deep	deep.attr
$tree/b/z	z.attr
$tree/f1	f1.attr
$tree/f1	f1.other
$tree/l	a.attr"
# --nofollow: the symlink's own (empty) attribute set, not its target's
out=""; err=""; rc=0; capture "$BIN" --nofollow lst -r "$tree"
[[ "$out" != *"$tree/l"* ]] && pass || fail "nofollow recursion should not list the link target's attributes"
# non-recursive output is unchanged
out=""; err=""; rc=0; capture "$BIN" lst "$tree/f1"
assert_out "f1.attr
f1.other"

current="depth limits"
d1="$tree	root.attr
$tree/a	a.attr
$tree/f1	f1.attr
$tree/f1	f1.other
$tree/l	a.attr"
for form in "-d 1" "-d=1" "--depth 1" "--depth=1"; do
	# shellcheck disable=SC2086
	out=""; err=""; rc=0; capture "$BIN" lst $form "$tree"
	assert_rc 0
	assert_out "$d1"
done
out=""; err=""; rc=0; capture "$BIN" lst -d 0 "$tree"
assert_out "$tree	root.attr"
out=""; err=""; rc=0; capture "$BIN" lst -d nope "$tree"
assert_rc 2

current="values: printable-binary by default, utf8 on request, type never says text"
out=""; err=""; rc=0; capture "$BIN" lst --values -d 1 "$tree"
assert_out "$tree	root.attr	r
$tree/a	a.attr	A
$tree/f1	f1.attr	one
$tree/f1	f1.other	two
$tree/l	a.attr	A"
# Every value goes through printable-binary (one reversible line, no control
# chars, `printable-binary -d` restores it). The fixture was produced by the
# independent LuaJIT implementation, not by this program.
allpb="$(cat "$ROOT/tests/cli/fixtures/allbytes.pb")"
allhex="$(od -An -v -tx1 "$allbytes" | tr -d ' \n')"
out=""; err=""; rc=0; capture "$BIN" lst --values "$tree/a/x/deep"
assert_out "deep.attr	$allpb"
out=""; err=""; rc=0; capture "$BIN" --hex lst --values "$tree/a/x/deep"
assert_out "deep.attr	$allhex"
printf '\x00\x01\xfe\xff' | "$BIN" put "$tree/a/x/deep" small.bin
out=""; err=""; rc=0; capture "$BIN" dump "$tree/a/x/deep"
assert_out "deep.attr	$allpb
small.bin	·¯żŻ"
"$BIN" del "$tree/a/x/deep" small.bin
out=""; err=""; rc=0; capture "$BIN" lst --values "$tree/b/z"
assert_out "z.attr	"
out=""; err=""; rc=0; capture "$BIN" dump "$tree/f1"
assert_out "f1.attr	one
f1.other	two"
# Three-letter aliases, like put/get/len/del/lst.
out=""; err=""; rc=0; capture "$BIN" dmp "$tree/f1"
assert_out "f1.attr	one
f1.other	two"
out=""; err=""; rc=0; capture "$BIN" lim "$tree/f1"
assert_rc 0
[[ "$out" =~ ^-?[0-9]+$ ]] && pass || fail "lim alias: '$out'"
printf 'multi\nline' | "$BIN" put "$tree/f1" f1.multi
printf 'ünï' | "$BIN" put "$tree/f1" f1.uni
printf 'sunny day' | "$BIN" put "$tree/f1" f1.spaced
out=""; err=""; rc=0; capture "$BIN" dump "$tree/f1"
assert_out "f1.attr	one
f1.multi	multi¶line
f1.other	two
f1.spaced	sunny day
f1.uni	ĹǩnĹȟ"
# --utf8: values that are printable single-line UTF-8 pass through verbatim
# and a type column says which representation each row uses.
out=""; err=""; rc=0; capture "$BIN" --utf8 dump "$tree/f1"
assert_out "f1.attr	utf8	one
f1.multi	pb	multi¶line
f1.other	utf8	two
f1.spaced	utf8	sunny day
f1.uni	utf8	ünï"
out=""; err=""; rc=0; capture "$BIN" --utf8 --hex dump "$tree/f1"
assert_out "f1.attr	utf8	one
f1.multi	hex	6d756c74690a6c696e65
f1.other	utf8	two
f1.spaced	utf8	sunny day
f1.uni	utf8	ünï"
out=""; err=""; rc=0; capture "$BIN" --hex dump "$tree/f1"
assert_out "f1.attr	6f6e65
f1.multi	6d756c74690a6c696e65
f1.other	74776f
f1.spaced	73756e6e7920646179
f1.uni	c3bc6ec3af"
for n in f1.multi f1.uni f1.spaced; do "$BIN" del "$tree/f1" "$n"; done

current="recursive json"
out=""; err=""; rc=0; capture "$BIN" --json lst -d 1 "$tree"
assert_rc 0
assert_out "[{\"path\":\"$tree\",\"name\":\"root.attr\"},{\"path\":\"$tree/a\",\"name\":\"a.attr\"},{\"path\":\"$tree/f1\",\"name\":\"f1.attr\"},{\"path\":\"$tree/f1\",\"name\":\"f1.other\"},{\"path\":\"$tree/l\",\"name\":\"a.attr\"}]"
# JSON with values: one object per file (newline-delimited), values always
# printable-binary with literal spaces, so --utf8 and --hex do not apply.
f1json="{\"path\":\"$tree/f1\",\"xattrs\":{\"f1.attr\":\"one\",\"f1.other\":\"two\"}}"
out=""; err=""; rc=0; capture "$BIN" --json lst --values "$tree/f1"
assert_out "$f1json"
for flag in --utf8 --hex; do
	out=""; err=""; rc=0; capture "$BIN" --json "$flag" dump "$tree/f1"
	assert_out "$f1json"
done
printf '\x00\x01\xfe\xff' | "$BIN" put "$tree/a/x/deep" small.bin
printf 'sunny day\x00' | "$BIN" put "$tree/a/x/deep" spaced
out=""; err=""; rc=0; capture "$BIN" --json dump "$tree/a/x/deep"
[[ "$out" == *'"small.bin":"·¯żŻ"'* ]] && pass || fail "json pb value: '$out'"
[[ "$out" == *'"spaced":"sunny day·"'* ]] && pass || fail "json keeps literal spaces: '$out'"
"$BIN" del "$tree/a/x/deep" small.bin
"$BIN" del "$tree/a/x/deep" spaced
# Recursive: one line per file that has attributes, in walk order; files
# without attributes produce no line.
out=""; err=""; rc=0; capture "$BIN" --json dump -d 1 "$tree"
assert_rc 0
assert_out "{\"path\":\"$tree\",\"xattrs\":{\"root.attr\":\"r\"}}
{\"path\":\"$tree/a\",\"xattrs\":{\"a.attr\":\"A\"}}
$f1json
{\"path\":\"$tree/l\",\"xattrs\":{\"a.attr\":\"A\"}}"
out=""; err=""; rc=0; capture "$BIN" --json dump "$(new_file jempty)"
assert_rc 0
assert_out ""

current="dangling symlinks are skipped silently when recursing"
ln -s does-not-exist "$tree/dangling"
out=""; err=""; rc=0; capture "$BIN" lst -r "$tree"
assert_rc 0
assert_err_empty
[[ "$out" != *"dangling"* ]] && pass || fail "dangling link should not appear: '$out'"
# Asked for directly it is still an error, because the caller named it.
out=""; err=""; rc=0; capture "$BIN" lst "$tree/dangling"
assert_rc 7
# With --nofollow the link itself is the subject and has no attributes: no warning either.
out=""; err=""; rc=0; capture "$BIN" --nofollow lst -r "$tree"
assert_rc 0
assert_err_empty
# --debug or DEBUG=<non-empty, not 0> shows the skips as debug notes; exit code unaffected.
out=""; err=""; rc=0; capture "$BIN" --debug lst -r "$tree"
assert_rc 0
assert_err_has "debug"
assert_err_has "$tree/dangling"
out=""; err=""; rc=0; DEBUG=1 capture "$BIN" lst -r "$tree"
assert_rc 0
assert_err_has "$tree/dangling"
out=""; err=""; rc=0; DEBUG=0 capture "$BIN" lst -r "$tree"
assert_err_empty
out=""; err=""; rc=0; DEBUG= capture "$BIN" lst -r "$tree"
assert_err_empty
out=""; err=""; rc=0; capture "$BIN" --json --debug lst -r "$tree"
[[ "$err" =~ ^\{\"debug\": ]] && pass || fail "json debug note: '$err'"
rm -f "$tree/dangling"


current="max width truncates displayed values with an ellipsis and byte count"
ESC=$'\e'
wf="$(new_file wide)"
printf 'abcdefghij' | "$BIN" put "$wf" long
printf 'one' | "$BIN" put "$wf" short
printf 'ünï' | "$BIN" put "$wf" uni
printf '\x00\x01\xfe\xff' | "$BIN" put "$wf" bin
for form in "-w 4" "-w=4" "--max-width 4" "--max-width=4"; do
	# shellcheck disable=SC2086
	out=""; err=""; rc=0; capture "$BIN" dump $form "$wf"
	assert_rc 0
	assert_out "bin	·¯żŻ
long	abcd…(10 bytes)
short	one
uni	ĹǩnĹ…(5 bytes)"
done
# Cuts fall on code points, never inside a UTF-8 sequence.
out=""; err=""; rc=0; capture "$BIN" --utf8 dump -w 2 "$wf"
assert_out "bin	pb	·¯…(4 bytes)
long	utf8	ab…(10 bytes)
short	utf8	on…(3 bytes)
uni	utf8	ün…(5 bytes)"
out=""; err=""; rc=0; capture "$BIN" --hex dump -w 4 "$wf"
[[ "$out" == *"bin	0001…(4 bytes)"* ]] && pass || fail "hex truncation: '$out'"
out=""; err=""; rc=0; capture "$BIN" dump -w 8 "$tree/a/x/deep"
assert_out "deep.attr	·¯«»ϟ¿¡ª…(256 bytes)"
# 0 means unlimited; JSON is never truncated; garbage is a usage error.
out=""; err=""; rc=0; capture "$BIN" dump -w 4 -w 0 "$wf"
[[ "$out" == *"long	abcdefghij"* ]] && pass || fail "-w 0 should lift the limit: '$out'"
out=""; err=""; rc=0; capture "$BIN" --json dump -w 4 "$wf"
[[ "$out" == *'"long":"abcdefghij"'* ]] && pass || fail "JSON must not be truncated: '$out'"
out=""; err=""; rc=0; capture "$BIN" dump -w nope "$wf"
assert_rc 2
out=""; err=""; rc=0; capture "$BIN" --color dump -w 4 "$wf"
[[ "$out" == *"${ESC}[38;5;208mlong${ESC}[0m	${ESC}[38;5;117mabcd${ESC}[0m…(10 bytes)"* ]] && pass || fail "colored truncation: '$out'"

current="ansi color: names bright orange, values light blue, only on a terminal"
orange="${ESC}[38;5;208m"; blue="${ESC}[38;5;117m"; reset="${ESC}[0m"
# Captured output is not a terminal: no ANSI by default.
out=""; err=""; rc=0; capture "$BIN" dump "$tree/f1"
[[ "$out" != *"$ESC"* ]] && pass || fail "no ANSI when stdout is not a tty"
# --color forces it, exact bytes.
out=""; err=""; rc=0; capture "$BIN" --color dump "$tree/f1"
assert_out "${orange}f1.attr${reset}	${blue}one${reset}
${orange}f1.other${reset}	${blue}two${reset}"
out=""; err=""; rc=0; capture "$BIN" --color --utf8 dump "$tree/f1"
assert_out "${orange}f1.attr${reset}	utf8	${blue}one${reset}
${orange}f1.other${reset}	utf8	${blue}two${reset}"
out=""; err=""; rc=0; capture "$BIN" --color lst -d 0 "$tree"
assert_out "$tree	${orange}root.attr${reset}"
out=""; err=""; rc=0; capture "$BIN" --color lst "$tree/f1"
assert_out "${orange}f1.attr${reset}
${orange}f1.other${reset}"
# Later switches win; JSON is never colored; NO_COLOR is honored.
for off in --no-color --no-ansi --simple; do
	out=""; err=""; rc=0; capture "$BIN" --color "$off" dump "$tree/f1"
	[[ "$out" != *"$ESC"* ]] && pass || fail "$off should disable color"
done
out=""; err=""; rc=0; capture "$BIN" --color --json dump "$tree/f1"
[[ "$out" != *"$ESC"* ]] && pass || fail "JSON must never carry ANSI"
if [[ "$(os_name)" == "Linux" ]] && command -v script >/dev/null 2>&1; then
	out="$(env -u NO_COLOR script -qec "$BIN dump '$tree/f1'" /dev/null | tr -d '\r')"
	[[ "$out" == *"$orange"* && "$out" == *"$blue"* ]] && pass || fail "expected ANSI on a pty: '$out'"
	out="$(NO_COLOR=1 script -qec "$BIN dump '$tree/f1'" /dev/null | tr -d '\r')"
	[[ "$out" != *"$ESC"* ]] && pass || fail "NO_COLOR should disable ANSI on a pty"
fi

current="output formats: tsv, csv, ascii table, markdown, --cols"
fmt="$tmpdir/fmt"
mkdir -p "$fmt"
: >"$fmt/plain"; : >"$fmt/we,ird|f"
printf 'one' | "$BIN" put "$fmt/plain" key
printf 'a,b|c"d' | "$BIN" put "$fmt/we,ird|f" 'k,e_y'
# Relative paths keep the expectations independent of the temp directory.
run_in_tmp() { (cd "$tmpdir" && "$BIN" "$@") | eol; return "${PIPESTATUS[0]}"; }
out="$(run_in_tmp --tsv dump -r fmt)"; rc=$?
assert_rc 0
assert_out 'fmt/plain	key	one
fmt/we,ird|f	k,e_y	a٫b∣cˮd'
# CSV: header row, RFC 4180 quoting for paths, names and values through
# printable-binary so no delimiter can appear in them.
out="$(run_in_tmp --csv dump -r fmt)"; rc=$?
assert_rc 0
assert_out 'path,name,value
fmt/plain,key,one
"fmt/we,ird|f",k٫e_y,a٫b∣cˮd'
out="$(run_in_tmp --csv --utf8 dump fmt/plain)"; rc=$?
assert_out 'name,value
key,one'
# ASCII table with explicit widths: paths ellipsis on the left (the end is
# what matters), everything else on the right; names via printable-binary;
# any remaining | in a cell becomes ∣ so the frame stays parseable.
out="$(run_in_tmp --cols 10,6,8 dump -r fmt)"; rc=$?
assert_rc 0
assert_out '+------------+--------+----------+
| path       | name   | value    |
+------------+--------+----------+
| fmt/plain  | key    | one      |
| …/we,ird∣f | k٫e_y  | a٫b∣cˮd  |
+------------+--------+----------+'
out="$(run_in_tmp --table --cols 4,2 dump fmt/plain)"; rc=$?
assert_out '+------+----+
| name | v… |
+------+----+
| key  | o… |
+------+----+'
# Default widths: name 24, value 40 (path 48, type 4 when present).
out="$(run_in_tmp --table dump fmt/plain)"; rc=$?
assert_out '+--------------------------+------------------------------------------+
| name                     | value                                    |
+--------------------------+------------------------------------------+
| key                      | one                                      |
+--------------------------+------------------------------------------+'
out="$(run_in_tmp --table lst fmt/plain)"; rc=$?
assert_out '+--------------------------+
| name                     |
+--------------------------+
| key                      |
+--------------------------+'
out="$(run_in_tmp --utf8 --table --cols 4,4,4 dump fmt/plain)"; rc=$?
assert_out '+------+------+------+
| name | type | val… |
+------+------+------+
| key  | utf8 | one  |
+------+------+------+'
# Markdown: same cells, | escaped as \| in paths and utf8 values.
out="$(run_in_tmp --md --cols 10,6,8 dump -r fmt)"; rc=$?
assert_rc 0
assert_out '| path       | name   | value    |
|------------|--------|----------|
| fmt/plain  | key    | one      |
| …/we,ird\|f | k٫e_y  | a٫b∣cˮd  |'
out="$(run_in_tmp --cols 4,8 --markdown dump fmt/plain)"; rc=$?
assert_out '| name | value    |
|------|----------|
| key  | one      |'
# A width of 0 means no truncation and no padding for that column.
out="$(run_in_tmp --cols 0,0 dump fmt/plain)"; rc=$?
assert_out '+------+-------+
| name | value |
+------+-------+
| key | one |
+------+-------+'
out=""; err=""; rc=0; capture "$BIN" --cols x dump "$fmt/plain"
assert_rc 2
# Table flags never leak into JSON.
out="$(run_in_tmp --json --table dump fmt/plain)"; rc=$?
assert_out '{"path":"fmt/plain","xattrs":{"key":"one"}}'
# Paths that are not UTF-8 cannot appear in JSON verbatim: they go under
# path_pb, printable-binary encoded. Raw names that are not UTF-8 go under
# xattrs_pb. Expected encodings come from the independent LuaJIT encoder.
mkdir -p "$tmpdir/jd"
nonutf="$tmpdir/jd/caf"$'\xe9'
# Some filesystems (APFS, NTFS) refuse names that are not UTF-8, so no such
# path can exist there; probe instead of assuming by OS.
nonutf_fs=0
{ : >"$nonutf"; } 2>/dev/null && nonutf_fs=1
if [[ $nonutf_fs -eq 1 ]]; then
	printf 'v' | "$BIN" put "$nonutf" k
	out="$(run_in_tmp --json dump jd/caf$'\xe9')"; rc=$?
	assert_rc 0
	assert_out '{"path_pb":"jd⁄cafȚ","xattrs":{"k":"v"}}'
	if [[ "$(os_name)" == "Linux" ]]; then
		printf 'raw' | "$BIN" --raw put "$nonutf" user.k$'\xff'
		out="$(run_in_tmp --raw --json dump jd/caf$'\xe9')"; rc=$?
		assert_rc 0
		assert_out '{"path_pb":"jd⁄cafȚ","xattrs":{"user.k":"v"},"xattrs_pb":{"user.kŻ":"raw"}}'
	fi
	# Names-only recursive JSON follows the same rule.
	out="$(run_in_tmp --json lst -r jd)"; rc=$?
	[[ "$out" == *'{"path_pb":"jd⁄cafȚ","name":"k"}'* && "$out" != *$'\xe9'* ]] && pass || fail "names-only JSON with non-UTF-8 path: '$out'"
	# JSON errors on stderr follow the same rule for a non-UTF-8 path.
	err="$(cd "$tmpdir" && "$BIN" --json get jd/caf$'\xe9' nope 2>&1 >/dev/null)"
	[[ "$err" == *'"path_pb":"jd⁄cafȚ"'* && "$err" != *$'\xe9'* ]] && pass || fail "JSON error with non-UTF-8 path: '$err'"
else
	na "this filesystem refuses non-UTF-8 file names, so path_pb output cannot arise"
fi
# Every line of a recursive dump is a JSON document.

if command -v jq >/dev/null 2>&1; then
	out="$(run_in_tmp --json dump -r .)"; rc=$?
	assert_rc 0
	printf '%s\n' "$out" | jq -e . >/dev/null 2>&1 && pass || fail "recursive JSON dump does not parse: '$out'"
fi

current="syscall budget: one listxattr per node, one getxattr per small value"
if [[ "$(os_name)" == "Linux" ]] && command -v strace >/dev/null 2>&1; then
	sc="$tmpdir/strace.txt"
	strace -f -e trace=listxattr,getxattr -c -o "$sc" "$BIN" lst -r "$tree" >/dev/null 2>&1
	n_list="$(awk '$NF=="listxattr"{print $4}' "$sc")"
	[[ "${n_list:-0}" -eq 9 ]] && pass || fail "expected 9 listxattr for 9 visited nodes, got '${n_list:-0}'"
	strace -f -e trace=listxattr,getxattr -c -o "$sc" "$BIN" dump -r "$tree" >/dev/null 2>&1
	n_get="$(awk '$NF=="getxattr"{print $4}' "$sc")"
	[[ "${n_get:-0}" -eq 7 ]] && pass || fail "expected 7 getxattr for 7 small values, got '${n_get:-0}'"
fi

current="unreadable subdirectory is a warning, not a stop"
if [[ "$(id -u)" -ne 0 ]]; then
	chmod 000 "$tree/b"
	out=""; err=""; rc=0; capture "$BIN" lst -r "$tree"
	chmod 755 "$tree/b"
	assert_rc 1
	assert_err_has "warning"
	assert_err_has "$tree/b"
	[[ "$out" == *"deep.attr"* ]] && pass || fail "walk should continue past an unreadable directory"
fi

current="not found path"
out=""; err=""; rc=0; capture "$BIN" put "$missing_path" k <<<"v"
assert_rc 7
assert_err_has "XS_NOT_FOUND"
out=""; err=""; rc=0; capture "$BIN" lst "$missing_path"
assert_rc 7

current="limit"
f="$(new_file f6)"
out=""; err=""; rc=0; capture "$BIN" --limit 4 put "$f" k <<<"1234"
assert_rc 6
assert_err_has "XS_TOO_LARGE"
out=""; err=""; rc=0; capture "$BIN" --limit 4 --limit 100 put "$f" k <<<"1234"
assert_rc 0
out=""; err=""; rc=0; capture "$BIN" --limit 4 get "$f" k
assert_rc 6
# Default bound is 64 KiB on every OS (the smallest OS ceiling, Linux's).
head -c 65537 /dev/zero >"$tmpdir/big"
out=""; err=""; rc=0; capture "$BIN" put "$f" big <"$tmpdir/big"
assert_rc 6
assert_err_has "XS_TOO_LARGE"
out=""; err=""; rc=0; capture "$BIN" --help
[[ "$out" == *"65536"* ]] && pass || fail "help should state the 65536 default limit"
if [[ "$(os_name)" == "Linux" ]]; then
	out=""; err=""; rc=0; capture "$BIN" limits "$f"
	assert_out "65536"
	# A larger caller limit cannot lift the Linux kernel ceiling.
	capture "$BIN" --quiet --limit 65537 put "$apple" "$q.extra" <"$tmpdir/big"
	assert_rc 6
	assert_err_has XS_TOO_LARGE
	capture "$BIN" get "$apple" "$q.extra"
	assert_out keep
fi

current="limits"
out=""; err=""; rc=0; capture "$BIN" limits "$f"
assert_rc 0
[[ "$out" =~ ^-?[0-9]+$ ]] && pass || fail "limits not an integer: '$out'"
out=""; err=""; rc=0; capture "$BIN" limits
assert_rc 0

current="raw names"
f="$(new_file f7)"
"$BIN" put "$f" rawtest <<<"v" || fail "put"
out=""; err=""; rc=0; capture "$BIN" --raw len "$f" "$(native_name rawtest)"
assert_out "2"
out=""; err=""; rc=0; capture "$BIN" --raw lst "$f"
[[ "$out" == *"$(native_name rawtest)"* ]] && pass || fail "raw lst missing native name: '$out'"
out=""; err=""; rc=0; capture "$BIN" --raw del "$f" "$(native_name rawtest)"
assert_rc 0
out=""; err=""; rc=0; capture "$BIN" len "$f" rawtest
assert_out "-1"

current="paths with spaces"
mkdir -p "$tmpdir/dir with spaces"
f="$tmpdir/dir with spaces/file name.txt"
: >"$f"
out=""; err=""; rc=0; capture "$BIN" put "$f" k <<<"spaced"
assert_rc 0
out=""; err=""; rc=0; capture "$BIN" get "$f" k
assert_out "spaced"
out=""; err=""; rc=0; capture "$BIN" put "$tmpdir/dir with spaces" k <<<"on-dir"
assert_rc 0
out=""; err=""; rc=0; capture "$BIN" get "$tmpdir/dir with spaces" k
assert_out "on-dir"

current="option order and --"
f="$(new_file f8)"
out=""; err=""; rc=0; capture "$BIN" put --limit 100 "$f" k <<<"v"
assert_rc 0
out=""; err=""; rc=0; capture "$BIN" len "$f" --json k
assert_out '{"len":2}'
out=""; err=""; rc=0; capture "$BIN" put -- "$f" k <<<"w"
assert_rc 0
out=""; err=""; rc=0; capture "$BIN" get -- "$f" k
assert_out "w"

current="numeric options take plain decimal digits"
# strtoull would accept " 5", "+5" and "-1" (wrapping to 2^64-1); a wrapped
# --cols width made table padding loop practically forever.
f="$(new_file f9)"
"$BIN" put "$f" k <<<"v"
# Output is cut at 1000 bytes and the run bounded, so a regression fails
# instead of filling memory.
refused() {
	local errf="$tmpdir/numeric.err" outf="$tmpdir/numeric.out" st
	timeout 10 "$BIN" "$@" 2>"$errf" | head -c 1000 >"$outf"
	st="${PIPESTATUS[0]}"
	[[ $st -eq 2 && ! -s "$outf" ]] && grep -q "needs" "$errf"
}
bad_numbers=0
for spec in "--cols=-1" "--cols= 3" "--cols=+2" "--cols=1,-1" "--cols=1x" "--max-width=-1" "-w= 2" "-w=+1" "--depth=+1" "--depth= 1" "-d=-0"; do
	refused "$spec" dump "$f" && bad_numbers=$((bad_numbers + 1))
done
for spec in " 5" "+5" "-1" "5 "; do
	refused --limit "$spec" len "$f" k && bad_numbers=$((bad_numbers + 1))
done
[[ $bad_numbers -eq 15 ]] && pass || fail "expected all 15 malformed numbers refused with exit 2, refused $bad_numbers"
good_numbers=0
for spec in "--cols=0,3" "--cols=12" "--max-width=0" "-w=4" "--depth=0" "-d=1"; do
	out=""; err=""; rc=0; capture "$BIN" "$spec" dump "$f"
	[[ $rc -eq 0 ]] && good_numbers=$((good_numbers + 1))
done
out=""; err=""; rc=0; capture "$BIN" --limit 0 len "$f" k
[[ $rc -eq 0 ]] && good_numbers=$((good_numbers + 1))
[[ $good_numbers -eq 7 ]] && pass || fail "expected all 7 plain numbers accepted, accepted $good_numbers"
# The largest --limit must not overflow the bounded stdin read (limit + 1
# once wrapped to 0 and spun forever on zero-byte reads).
printf 'big limit' | timeout 10 "$BIN" --limit 18446744073709551615 put "$f" k >/dev/null 2>&1
[[ $? -eq 0 && "$("$BIN" get "$f" k)" == "big limit" ]] && pass || fail "--limit 18446744073709551615 put should store the value"

current="symlink policy"
f="$(new_file target)"
ln -s "$f" "$tmpdir/link"
out=""; err=""; rc=0; capture "$BIN" put "$tmpdir/link" k <<<"via-link"
assert_rc 0
out=""; err=""; rc=0; capture "$BIN" len "$f" k
assert_out "9"
out=""; err=""; rc=0; capture "$BIN" --nofollow put "$tmpdir/link" k <<<"on-link"
case "$(os_name)" in
	Linux)
		assert_rc 5
		assert_err_has "XS_PERMISSION"
		;;
	*)
		assert_rc 0
		out=""; err=""; rc=0; capture "$BIN" --nofollow len "$tmpdir/link" k
		assert_out "8"
		;;
esac

current="load restores a JSON dump byte-exact"
# Metamorphic round trip: dump a tree with relative paths, load it into a
# fresh copy of the tree, dump the copy; the two dumps must be identical,
# and a 256-byte value must come back byte for byte.
mktree() {
	mkdir -p "$1/a/x" "$1/sp ace"
	: >"$1/f1"; : >"$1/a/x/deep"; : >"$1/sp ace/g h"
}
mktree "$tmpdir/lsrc"
printf 'root' | "$BIN" put "$tmpdir/lsrc" r
printf 'sunny day' | "$BIN" put "$tmpdir/lsrc/f1" k1
: | "$BIN" put "$tmpdir/lsrc/f1" empty
"$BIN" put "$tmpdir/lsrc/a/x/deep" all <"$allbytes"
printf 'v' | "$BIN" put "$tmpdir/lsrc/sp ace/g h" "n m"
(cd "$tmpdir/lsrc" && "$BIN" --json dump -r .) >"$tmpdir/the dump.ndjson"
mktree "$tmpdir/dst dir"
before="$(cd "$tmpdir/dst dir" && "$BIN" --json dump -r .)"
[[ -z "$before" ]] && pass || fail "fresh tree should have no attributes: '$before'"
out=""; err=""; rc=0; capture "$BIN" load --root "$tmpdir/dst dir" "$tmpdir/the dump.ndjson"
assert_rc 0
assert_err_empty
assert_out ""
after="$(cd "$tmpdir/dst dir" && "$BIN" --json dump -r .)"
[[ "$after" == "$(cat "$tmpdir/the dump.ndjson")" && -n "$after" ]] && pass || fail "dump after load differs: '$after'"
"$BIN" get "$tmpdir/dst dir/a/x/deep" all >"$tmpdir/back.bin"
cmp -s "$allbytes" "$tmpdir/back.bin" && pass || fail "256-byte value did not survive dump and load"
out=""; err=""; rc=0; capture "$BIN" len "$tmpdir/dst dir/f1" empty
assert_out "0"
# stdin as -, @stdin, or no file at all.
for src in - @stdin none; do
	mktree "$tmpdir/dst-$src"
	if [[ "$src" == none ]]; then
		out=""; err=""; rc=0; capture "$BIN" load --root "$tmpdir/dst-$src" <"$tmpdir/the dump.ndjson"
	else
		out=""; err=""; rc=0; capture "$BIN" load --root "$tmpdir/dst-$src" "$src" <"$tmpdir/the dump.ndjson"
	fi
	assert_rc 0
	out=""; err=""; rc=0; capture "$BIN" get "$tmpdir/dst-$src/f1" k1
	assert_out "sunny day"
done
# Without --root, relative paths resolve against the current directory.
mktree "$tmpdir/dst-cwd"
(cd "$tmpdir/dst-cwd" && "$BIN" load "$tmpdir/the dump.ndjson") && pass || fail "load relative to cwd failed"
out=""; err=""; rc=0; capture "$BIN" get "$tmpdir/dst-cwd/sp ace/g h" "n m"
assert_out "v"

current="load refuses absolute paths and .. unless allowed"
mkdir -p "$tmpdir/lr"
: >"$tmpdir/lr/inside"; : >"$tmpdir/outside"; : >"$tmpdir/abs"
printf '%s\n' '{"path":"/xs-never-written","xattrs":{"k":"v"}}' '{"path":"../outside","xattrs":{"k":"v"}}' '{"path":"inside","xattrs":{"k":"ok"}}' >"$tmpdir/unsafe.ndjson"
out=""; err=""; rc=0; capture "$BIN" load --root "$tmpdir/lr" "$tmpdir/unsafe.ndjson"
assert_rc 1
assert_err_has "line 1"
assert_err_has "line 2"
assert_err_has "--allow-unsafe-paths"
out=""; err=""; rc=0; capture "$BIN" get "$tmpdir/lr/inside" k
assert_out "ok"
out=""; err=""; rc=0; capture "$BIN" len "$tmpdir/outside" k
assert_out "-1"
printf '%s\n' '{"path":"../outside","xattrs":{"k":"v"}}' "{\"path\":\"$tmpdir/abs\",\"xattrs\":{\"k\":\"a\"}}" >"$tmpdir/unsafe2.ndjson"
out=""; err=""; rc=0; capture "$BIN" load --allow-unsafe-paths --root "$tmpdir/lr" "$tmpdir/unsafe2.ndjson"
assert_rc 0
out=""; err=""; rc=0; capture "$BIN" get "$tmpdir/outside" k
assert_out "v"
# An absolute path is used as written; --root applies only to relative ones.
out=""; err=""; rc=0; capture "$BIN" get "$tmpdir/abs" k
assert_out "a"

current="load reports bad lines by number and keeps going"
printf '%s\n' 'not json' '' '{"path":"nope","xattrs":{"k":"v"}}' '{"path":"inside","xattrs":{"k":"again"}}' >"$tmpdir/bad.ndjson"
out=""; err=""; rc=0; capture "$BIN" load --root "$tmpdir/lr" "$tmpdir/bad.ndjson"
assert_rc 1
assert_err_has "line 1"
assert_err_has "line 3"
assert_err_has "XS_NOT_FOUND"
[[ "$err" != *"line 2"* ]] && pass || fail "a blank line is not an error: '$err'"
out=""; err=""; rc=0; capture "$BIN" get "$tmpdir/lr/inside" k
assert_out "again"
out=""; err=""; rc=0; capture "$BIN" --json load --root "$tmpdir/lr" "$tmpdir/bad.ndjson"
assert_rc 1
if command -v jq >/dev/null 2>&1; then
	printf '%s\n' "$err" | jq -e 'select(.op == "load") | .line' >/dev/null 2>&1 && pass || fail "JSON load errors: '$err'"
fi
[[ "$err" == *'"line":1'* && "$err" == *'"line":3'* ]] && pass || fail "JSON load errors carry line numbers: '$err'"
out=""; err=""; rc=0; capture "$BIN" load --root "$tmpdir/lr" "$tmpdir/no such dump"
assert_rc 7

if [[ "$(os_name)" == "Linux" ]]; then
	current="load decodes path_pb and raw xattrs_pb"
	if [[ $nonutf_fs -eq 1 ]]; then
		out="$(cd "$tmpdir" && printf '%s\n' '{"path_pb":"jd⁄cafȚ","xattrs":{"k2":"z"}}' | "$BIN" load 2>&1)"; rc=$?
		assert_rc 0
		out=""; err=""; rc=0; capture "$BIN" get "$nonutf" k2
		assert_out "z"
	else
		na "this filesystem refuses non-UTF-8 file names, so load of path_pb cannot be exercised"
	fi
	: >"$tmpdir/jd/plain"
	line='{"path":"jd/plain","xattrs_pb":{"user.kŻ":"raw2"}}'
	out="$(cd "$tmpdir" && printf '%s\n' "$line" | "$BIN" --raw load 2>&1)"; rc=$?
	assert_rc 0
	out=""; err=""; rc=0; capture "$BIN" --raw get "$tmpdir/jd/plain" user.k$'\xff'
	assert_out "raw2"
	# Without --raw the same name is not a valid logical name.
	err="$(cd "$tmpdir" && printf '%s\n' "$line" | "$BIN" load 2>&1 >/dev/null)"; rc=$?
	assert_rc 1
	assert_err_has "XS_INVALID_NAME"
fi

# Exact bytes, independent of the capture normalization above.
current="line endings: CRLF exactly when the effective platform is mswin"
f="$(new_file eol)"
"$BIN" put "$f" k <<<"v" >/dev/null 2>&1
for os in mswin linux macos Windows_NT ""; do
	case "$os" in linux|macos|mswin) want="$os" ;; *) want="$compiled_os" ;; esac
	if [[ "$want" == mswin ]]; then nl=$'\r\n'; else nl=$'\n'; fi
	OS="$os" "$BIN" len "$f" k >"$tmpdir/eol.out" 2>/dev/null
	cmp -s "$tmpdir/eol.out" <(printf '2%s' "$nl") && pass || fail "OS='$os': len should print 2 then $(printf '%q' "$nl")"
	OS="$os" "$BIN" --help >"$tmpdir/eol.out" 2>/dev/null
	lf="$(tr -cd '\n' <"$tmpdir/eol.out" | wc -c)"
	crlf="$(grep -c $'\r$' "$tmpdir/eol.out")"
	if [[ "$want" == mswin ]]; then
		[[ "$lf" -gt 10 && "$crlf" -eq "$lf" ]] && pass || fail "OS='$os': every help line should end CRLF ($crlf of $lf)"
	else
		[[ "$lf" -gt 10 && "$crlf" -eq 0 ]] && pass || fail "OS='$os': help lines should end LF only ($crlf CR of $lf)"
	fi
	OS="$os" "$BIN" get "$f" nope >/dev/null 2>"$tmpdir/eol.err"
	[[ "$(tail -c 2 "$tmpdir/eol.err" | od -An -tx1 | tr -d ' ')" == "$([[ "$want" == mswin ]] && echo 0d0a || echo "$(tail -c 2 "$tmpdir/eol.err" | head -c 1 | od -An -tx1 | tr -d ' ')0a")" ]] && pass || fail "OS='$os': stderr message line ending"
	[[ "$want" == mswin ]] || { grep -q $'\r' "$tmpdir/eol.err" && fail "OS='$os': CR on stderr off Windows" || pass; }
done

current="line endings: raw get values are never translated"
printf 'a\nb\r\nc\n' >"$tmpdir/eol.val"
OS=mswin "$BIN" put "$f" raw <"$tmpdir/eol.val" >/dev/null 2>&1
OS=mswin "$BIN" get "$f" raw >"$tmpdir/eol.got" 2>/dev/null
cmp -s "$tmpdir/eol.val" "$tmpdir/eol.got" && pass || fail "OS=mswin get must write the value's bytes unchanged"

current="line endings: load accepts CRLF-terminated lines"
: >"$tmpdir/crlf-load"
(cd "$tmpdir" && printf '{"path":"crlf-load","xattrs":{"k":"v1"}}\r\n{"path":"crlf-load","xattrs":{"k2":"v2"}}\r\n' | "$BIN" load >/dev/null 2>&1); rc=$?
assert_rc 0
out=""; err=""; rc=0; capture "$BIN" get "$tmpdir/crlf-load" k2
assert_out "v2"

current="windows switches: /name spellings under mswin"
d="$tmpdir/slash"; mkdir -p "$d/sub"; : >"$d/sub/g"
printf vv | "$BIN" put "$d/sub/g" k >/dev/null 2>&1
out=""; err=""; rc=0; capture env OS=mswin "$BIN" /json len "$d/sub/g" k
assert_rc 0; assert_out '{"len":2}'
out=""; err=""; rc=0; capture env OS=mswin "$BIN" '/?'
assert_rc 0; [[ "$out" == *"Usage"* ]] && pass || fail "/? should print help"
out=""; err=""; rc=0; capture env OS=mswin "$BIN" /h
assert_rc 0; [[ "$out" == *"Usage"* ]] && pass || fail "/h should print help"
out=""; err=""; rc=0; capture env OS=mswin "$BIN" /about
assert_rc 0; [[ "$out" == *" PF="* ]] && pass || fail "/about should print the about line"
out=""; err=""; rc=0; capture env OS=mswin "$BIN" /r /depth:2 /tsv lst "$d"
assert_rc 0; [[ "$out" == *"sub/g"* || "$out" == *'sub\g'* ]] && pass || fail "/r /depth:2 should reach sub/g: '$out'"
out=""; err=""; rc=0; capture env OS=mswin "$BIN" /depth=1 /r /tsv lst "$d"
assert_rc 0; [[ "$out" != *"g"$'\t'* ]] && pass || fail "/depth=1 should not reach sub/g: '$out'"
out=""; err=""; rc=0; capture env OS=mswin "$BIN" /limit:1 put "$d/sub/g" k2 <<<"toolong"
assert_rc 6
out=""; err=""; rc=0; capture env OS=mswin "$BIN" /w:5 /cols:3,4 lst "$d/sub/g"
assert_rc 0
out=""; err=""; rc=0; capture env OS=mswin "$BIN" /bogus len "$d/sub/g" k
assert_rc 2; assert_err_has "unknown option '/bogus'"
# A name with a path separator is a path, as is anything after --.
out=""; err=""; rc=0; capture env OS=mswin "$BIN" len "$d/sub/g" k
assert_rc 0; assert_out "2"
out=""; err=""; rc=0; capture env OS=mswin "$BIN" len -- /json k
assert_rc 7
# Off Windows, /name is an ordinary positional argument.
out=""; err=""; rc=0; capture env OS=linux "$BIN" /about
assert_rc 2; assert_err_has "unknown command '/about'"

current="--limit=N spelling"
out=""; err=""; rc=0; capture "$BIN" --limit=1 put "$d/sub/g" k3 <<<"toolong"
assert_rc 6

echo "CLI tests: $passes passed, $failures failed, $not_applicable not applicable on this platform"

exit "$failures"
