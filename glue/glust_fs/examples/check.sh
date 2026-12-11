#!/usr/bin/env bash
# Builds examples/fs_demo and checks arguments, standard input, stderr and
# exit codes from outside the program. Run by tools/glue-test.sh.
set -u
here="$(cd "$(dirname "$0")" && pwd)"
target="${CARGO_TARGET_DIR:-${TMPDIR:-/tmp}/glue-target}"
# `glust build` transpiles and checks; cargo then builds the program.
log="$here/fs_demo/.build.log"
build="${TMPDIR:-/tmp}/glust-build/glust_fs_fs_demo"
{ GLUST_BUILD_DIR="$build" glust build --path "$here/fs_demo" && (cd "$build" && cargo build -q); } >"$log" 2>&1 || {
  tail -20 "$log"; exit 1; }
bin="$target/debug/fs_demo"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
fail=0
check() { if [ "$2" == "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fail=1; fi; }

out=$(printf 'Vera\nnaïve 🦋\r\n' | "$bin" "$tmp/out.txt"); code=$?
check "exit 0" "$code" 0
check "stdout" "$out" "wrote $tmp/out.txt"
check "file" "$(cat "$tmp/out.txt")" "$(printf '1: Vera\n2: naïve 🦋')"

err=$("$bin" </dev/null 2>&1 >/dev/null); code=$?
check "no argument exits 2" "$code" 2
check "usage on stderr" "$err" "usage: fs_demo FILE"

"$bin" "$tmp/missing/dir/out.txt" </dev/null >/dev/null 2>&1; code=$?
check "unwritable file exits 3" "$code" 3
exit $fail
