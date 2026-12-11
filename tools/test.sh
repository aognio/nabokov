#!/usr/bin/env bash
# Runs every test in the monorepo: the Glust compatibility suite, then the
# tests and outside checks of every glue package, library and app.
# Prints the counts and exits non-zero if anything failed.
# Needs `glust` and `cargo` on PATH. Usage: bash tools/test.sh
set -u
here="$(cd "$(dirname "$0")/.." && pwd)"
compat_log="$(mktemp)"; packages_log="$(mktemp)"
trap 'rm -f "$compat_log" "$packages_log"' EXIT
bash "$here/tools/glust-compat/run.sh" >"$compat_log" 2>&1; compat=$?
bash "$here/tools/glue-test.sh" >"$packages_log" 2>&1; packages=$?
grep -E "^FAIL" "$packages_log" || true
echo "compat: $(tail -1 "$compat_log")"
echo "tests: $(grep -Eo '^[0-9]+ passed' "$packages_log" | awk '{s+=$1} END {print s+0}') passed, $(grep -Eo ', [0-9]+ failed' "$packages_log" | tr -dc '0-9\n' | awk '{s+=$1} END {print s+0}') failed"
# Gleam test lines name a test module (`ok   x_test.name`); the outside
# checks of examples/check.sh do not.
echo "outside checks: $(grep '^ok ' "$packages_log" | grep -vc '_test\.') passed, $(grep '^FAIL ' "$packages_log" | grep -vc '_test\.') failed"
[ "$compat" -eq 0 ] && [ "$packages" -eq 0 ]
