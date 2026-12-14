#!/usr/bin/env bash
# The core stays pure (NFR-002, NFR-015, NFR-016; ENGINEERING §4, §5):
# no dependencies, no Rust, and no module that does I/O. Time and ids come
# in as arguments, so its tests need no database, clock or file.
# Run by tools/glue-test.sh, or alone: bash libs/nabokov_core/examples/check.sh
set -u
here="$(cd "$(dirname "$0")/.." && pwd)"
fail=0
check() { if [ "$2" == "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fail=1; fi; }
check "the core depends on no package" "$(grep -c '^\[.*dependencies\]' "$here/gleam.toml")" 0
check "the core calls no Rust" "$(grep -rl '@external' "$here/src" "$here/test" | wc -l | tr -d ' ')" 0
# Only the pure parts of the standard library, and the core itself.
check "the core imports only pure modules" \
  "$(grep -rh '^import ' "$here/src" "$here/test" | sed 's/^import //; s/[.{ ].*//' | sort -u \
     | grep -v '^nabokov_core/' | grep -vx 'gleam/\(dict\|float\|int\|list\|option\|order\|result\|set\|string\|bool\|pair\|function\)')" ""
exit $fail
