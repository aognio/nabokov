#!/usr/bin/env bash
# Builds the release `nabokov` program: Gleam -> Rust with Glust, then
# `cargo build --release`. Prints where the program is and which Glust
# commit made it, and writes that to <target>/release/nabokov.build-info.
# Needs `glust` and `cargo` on PATH. Usage: bash tools/build.sh
set -eu
here="$(cd "$(dirname "$0")/.." && pwd)"
. "$here/tools/toolchain.sh"
export CARGO_TARGET_DIR="${NABOKOV_TARGET:-${TMPDIR:-/tmp}/nabokov-target}"
app="$here/apps/nabokov"
build="${TMPDIR:-/tmp}/glust-build/apps_nabokov_release"
GLUST_BUILD_DIR="$build" glust build --path "$app" >"$app/.build.log" 2>&1 || { tail -20 "$app/.build.log"; exit 1; }
(cd "$build" && cargo build --release -q)
bin="$CARGO_TARGET_DIR/release/nabokov"
glust_bin="$(command -v glust)"
glust_src="$(cd "$(dirname "$glust_bin")/../.." 2>/dev/null && git -c safe.directory='*' rev-parse --short HEAD 2>/dev/null || echo unknown)"
repo="$(git -c safe.directory='*' -C "$here" rev-parse --short HEAD 2>/dev/null || echo unknown)"
printf 'nabokov %s\nrepo commit: %s\nglust: %s (commit %s)\nbuilt: %s\n' \
  "$("$bin" version | cut -d' ' -f2)" "$repo" "$glust_bin" "$glust_src" "$(date -u +%FT%TZ)" \
  | tee "$bin.build-info"
echo "program: $bin"
