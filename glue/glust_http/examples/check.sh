#!/usr/bin/env bash
# Builds examples/hello_server, starts it, and asks it for pages with curl.
# Run by tools/glue-test.sh.
set -u
here="$(cd "$(dirname "$0")" && pwd)"
target="${CARGO_TARGET_DIR:-${TMPDIR:-/tmp}/glue-target}"
log="$here/hello_server/.build.log"
build="${TMPDIR:-/tmp}/glust-build/glust_http_hello_server"
{ GLUST_BUILD_DIR="$build" glust build --path "$here/hello_server" && (cd "$build" && cargo build -q); } >"$log" 2>&1 || {
  tail -20 "$log"; exit 1; }
bin="$target/debug/hello_server"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"; kill "$pid" 2>/dev/null' EXIT
fail=0
check() { if [ "$2" == "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fail=1; fi; }

"$bin" 5 >"$tmp/out" 2>"$tmp/err" & pid=$!
for _ in $(seq 50); do grep -q '^listening on' "$tmp/out" && break; sleep 0.1; done
port="$(sed -n 's/^listening on //p' "$tmp/out")"
check "listens on a port" "$([ -n "$port" ] && echo yes)" "yes"
get() { curl -s --max-time 5 "$@"; }
check "home page" "$(get "http://127.0.0.1:$port/")" "<h1>Nabokov</h1><p>A page served by Glust.</p>"
check "path part" "$(get "http://127.0.0.1:$port/hello/Vera")" "Hello, Vera!"
check "404" "$(get -o /dev/null -w '%{http_code}' "http://127.0.0.1:$port/missing")" "404"
check "405" "$(get -o /dev/null -w '%{http_code}' -X POST -d x "http://127.0.0.1:$port/")" "405"
check "content type" "$(get -D - -o /dev/null "http://127.0.0.1:$port/" | tr -d '\r' | grep -i '^content-type')" "content-type: text/html; charset=utf-8"
wait "$pid"; code=$?
check "exits 0 after five requests" "$code" 0
check "nothing refused" "$(cat "$tmp/err")" ""
exit $fail
