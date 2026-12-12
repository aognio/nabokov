#!/usr/bin/env bash
# Runs every Glust compatibility case: transpile, compile, run, compare output.
# Usage: run.sh [case...]   Needs `glust` and `cargo` on PATH.
# All cases share one Cargo target folder, outside the repo, so dependencies
# are built once and binaries can run even where the repo's disk forbids
# running programs. Set GLUST_COMPAT_TARGET to choose the folder.
# A case may also have expected_stderr.txt (for `echo`), compared exactly.
# A case that crashes on purpose has expected_exit.txt with the exit status.
set -u
here="$(cd "$(dirname "$0")" && pwd)"
export CARGO_TARGET_DIR="${GLUST_COMPAT_TARGET:-${TMPDIR:-/tmp}/glust-compat-target}"
cd "$here/cases"
cases=("$@"); [ ${#cases[@]} -eq 0 ] && cases=(*)
printf "%-22s %-10s %-10s %-6s %s\n" CASE TRANSPILE COMPILE RUN OUTPUT
pass=0; total=0
for c in "${cases[@]}"; do
  total=$((total+1)); dir="$here/cases/$c"; log="$dir/.log"
  t=fail; k=-; r=-; o=-
  build="${TMPDIR:-/tmp}/glust-build/compat_$c"
  if GLUST_BUILD_DIR="$build" glust build --path "$dir" >"$log" 2>&1 || [ -f "$build/src/lib.rs" ]; then
    t=ok; k=fail
    if (cd "$build" && cargo build -q >>"$log" 2>&1); then
      k=ok; r=fail
      bin="$CARGO_TARGET_DIR/debug/$c"
      out=$(cd "$dir" && timeout 20 "$bin" 2>"$dir/.stderr"); status=$?
      want=0; [ -f "$dir/expected_exit.txt" ] && want=$(cat "$dir/expected_exit.txt")
      [ "$status" -eq "$want" ] && r=ok
      cat "$dir/.stderr" >>"$log"
      if [ "$out" == "$(cat "$dir/expected.txt")" ]; then o=match; else o=diff; fi
      if [ -f "$dir/expected_stderr.txt" ] && ! cmp -s "$dir/.stderr" "$dir/expected_stderr.txt"; then o=diff; fi
    fi
  fi
  [ "$o" == match ] && [ "$r" == ok ] && pass=$((pass+1))
  printf "%-22s %-10s %-10s %-6s %s\n" "$c" "$t" "$k" "$r" "$o"
done
echo "passed $pass of $total"
