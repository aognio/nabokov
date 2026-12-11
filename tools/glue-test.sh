#!/usr/bin/env bash
# Runs `glust test` for every glue package (glue/glust_*), library and app
# (libs/*, apps/*), then the package's examples/check.sh if it has one.
# Usage: glue-test.sh [name-or-path...]  A bare name means glue/<name>;
# a path such as libs/nabokov_core is taken from the repo root.
# Needs `glust` and `cargo` on PATH. Builds share one Cargo target folder
# outside the repo ($GLUE_TEST_TARGET, default /tmp/glue-target), because
# the repo may sit on a mount that cannot run programs.
set -u
here="$(cd "$(dirname "$0")/.." && pwd)"
export CARGO_TARGET_DIR="${GLUE_TEST_TARGET:-${TMPDIR:-/tmp}/glue-target}"
cd "$here"
packages=()
for a in "$@"; do case "$a" in */*) packages+=("${a%/}");; *) packages+=("glue/$a");; esac; done
[ ${#packages[@]} -eq 0 ] && packages=(glue/glust_*/ libs/*/ apps/*/)
failed=0
for p in "${packages[@]}"; do
  p="${p%/}"
  echo "== $p"
  if ! glust test --path "$p" 2>"$p/.test.log"; then
    failed=$((failed+1)); tail -20 "$p/.test.log"; echo "PACKAGE FAILED: $p (glust test)"
  elif [ -f "$p/examples/check.sh" ] && ! bash "$p/examples/check.sh"; then
    failed=$((failed+1)); echo "PACKAGE FAILED: $p (examples/check.sh)"
  fi
done
echo "packages failing: $failed"
[ "$failed" -eq 0 ]
