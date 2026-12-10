#!/usr/bin/env bash
# Runs every Glust compatibility case: transpile, compile, run, compare output.
# Usage: run.sh [case...]   Needs `glust` and `cargo` on PATH.
set -u
here="$(cd "$(dirname "$0")" && pwd)"
cd "$here/cases"
cases=("$@"); [ ${#cases[@]} -eq 0 ] && cases=(*)
printf "%-22s %-10s %-10s %-6s %s\n" CASE TRANSPILE COMPILE RUN OUTPUT
pass=0; total=0
for c in "${cases[@]}"; do
  total=$((total+1)); dir="$here/cases/$c"; log="$dir/.log"
  t=fail; k=-; r=-; o=-
  if glust build --path "$dir" >"$log" 2>&1 || [ -f "$dir/.glust/src/lib.rs" ]; then
    t=ok; k=fail
    if (cd "$dir/.glust" && cargo build -q >>"$log" 2>&1); then
      k=ok; r=fail
      bin="$dir/.glust/target/debug/$c"
      if out=$(cd "$dir" && timeout 20 "$bin" 2>>"$log"); then r=ok; fi
      if [ "$out" == "$(cat "$dir/expected.txt")" ]; then o=match; else o=diff; fi
    fi
  fi
  [ "$o" == match ] && [ "$r" == ok ] && pass=$((pass+1))
  printf "%-22s %-10s %-10s %-6s %s\n" "$c" "$t" "$k" "$r" "$o"
done
echo "passed $pass of $total"
