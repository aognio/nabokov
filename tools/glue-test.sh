#!/usr/bin/env bash
# Runs `glust test` for every package in glue/, then the package's
# examples/check.sh if it has one. Usage: glue-test.sh [name...]
# Needs `glust` and `cargo` on PATH. Builds share one Cargo target folder
# outside the repo ($GLUE_TEST_TARGET, default /tmp/glue-target).
set -u
here="$(cd "$(dirname "$0")/.." && pwd)"
export CARGO_TARGET_DIR="${GLUE_TEST_TARGET:-${TMPDIR:-/tmp}/glue-target}"
cd "$here/glue"
packages=("$@"); [ ${#packages[@]} -eq 0 ] && packages=(glust_*/)
failed=0
for p in "${packages[@]}"; do
  p="${p%/}"
  echo "== $p"
  if ! glust test --path "$p" 2>"$p/.test.log"; then
    failed=$((failed+1)); tail -20 "$p/.test.log"
  elif [ -f "$p/examples/check.sh" ] && ! bash "$p/examples/check.sh"; then
    failed=$((failed+1))
  fi
done
echo "glue packages failing: $failed"
[ "$failed" -eq 0 ]
