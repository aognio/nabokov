#!/usr/bin/env bash
# Builds examples/jtd_cases and compares the jtd library with
# tools/contracts/jtd.py on every contract in docs/src/contracts and many
# small schemas. Set JTD_SPEC_DIR to a folder holding the official JSON
# Typedef suite (validation.json, invalid_schemas.json) to run it too.
# Run by tools/glue-test.sh.
set -u
here="$(cd "$(dirname "$0")" && pwd)"
target="${CARGO_TARGET_DIR:-${TMPDIR:-/tmp}/glue-target}"
log="$here/jtd_cases/.build.log"
build="${TMPDIR:-/tmp}/glust-build/jtd_jtd_cases"
{ GLUST_BUILD_DIR="$build" glust build --path "$here/jtd_cases" && (cd "$build" && cargo build -q); } >"$log" 2>&1 || {
  tail -20 "$log"; exit 1; }
spec=()
[ -n "${JTD_SPEC_DIR:-}" ] && spec=(--spec "$JTD_SPEC_DIR")
out="$(python3 -I "$here/compare.py" "$target/debug/jtd_cases" "${spec[@]}")"; code=$?
echo "$out" | grep '^DIFF' | head -20
if [ "$code" -eq 0 ]; then echo "ok   jtd library agrees with jtd.py ($(echo "$out" | tail -1))"
else echo "FAIL jtd library and jtd.py differ ($(echo "$out" | tail -1))"; fi
exit $code
