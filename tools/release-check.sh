#!/usr/bin/env bash
# The R1 release check (N6.2, FR-REL-001..003): the 15 steps of spec §41,
# each run and checked, with the network turned off.
#
#   bash tools/release-check.sh
#
# Builds Nabokov from source into an empty folder (about 2 to 3 minutes),
# then runs every step against a new database. Prints one line per check and
# exits non-zero if any fails. Needs `glust`, `cargo` and `python3`.
# Where `unshare -rn` works, the whole run is in a namespace with no network,
# so nothing can reach an AI provider (FR-REL-002). Set
# CARGO_TARGET_DIR to reuse an earlier Rust build.
set -u
here="$(cd "$(dirname "$0")/.." && pwd)"

# Run again without a network, once.
if [ -z "${NABOKOV_RELEASE_NETNS:-}" ] && unshare -rn true 2>/dev/null; then
  NABOKOV_RELEASE_NETNS=1 exec unshare -rn bash "$0" "$@"
fi
. "$here/tools/toolchain.sh"
export CARGO_NET_OFFLINE=true

work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
fail=0
ok() { echo "ok    $*"; }
bad() { echo "FAIL  $*"; fail=1; }
# check NAME ACTUAL EXPECTED
check() { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1: expected [$3], got [$2]"; fi; }
step() { echo; echo "step $*"; }

if python3 -I -c 'import socket; socket.create_connection(("1.1.1.1", 443), timeout=3)' 2>/dev/null; then
  echo "network: on (unshare -rn is not available here, so FR-REL-002 is not shown)"
else
  echo "network: off"
fi

step "1. Compile Nabokov from Gleam source through Glust"
build="$work/build"
GLUST_BUILD_DIR="$build" CARGO_TARGET_DIR="${CARGO_TARGET_DIR:-$work/target}" \
  glust build --path "$here/apps/nabokov" --release >"$work/build.log" 2>&1
check "glust build --release" "$?" 0
check "Rust generated from the Gleam modules" "$(ls "$build"/src/*.rs 2>/dev/null | wc -l | awk '$1 > 10 { print "yes" }')" yes

step "2. Produce a native executable"
n="${CARGO_TARGET_DIR:-$work/target}/release/nabokov"
check "executable exists" "$([ -x "$n" ] && echo yes)" yes
check "native machine code" "$(file -b "$n" | cut -d, -f1 | grep -o 'ELF [0-9]*-bit')" "ELF 64-bit"
check "it runs" "$("$n" version | cut -d' ' -f1)" nabokov
export NABOKOV_DB="$work/novel.db" NABOKOV_PROJECT="The Saffron Table"

step "3. Initialize an SQLite database"
check "init" "$("$n" init | cut -d' ' -f1-2)" "database ready:"
check "it is SQLite" "$(head -c 15 "$NABOKOV_DB")" "SQLite format 3"

step "4. Create a literary project"
check "project create" "$("$n" project create "The Saffron Table")" "created project The Saffron Table"

step "5. Import a conversation"
chat="$("$n" conversation import "$here/apps/nabokov/examples/demo/brainstorm.md" | grep -o 'SRC-[0-9]*' | head -1)"
check "conversation imported as a source" "$chat" "SRC-000001"
check "with its 5 messages" "$("$n" conversation show "$chat" | grep -c '^--- message')" 5

step "6. Create multiple independent creative artifacts"
"$n" add --kind research_note --title "Both speakers in Lisbon" --epistemic supported \
  --content "The programme lists both speakers on the same days." >/dev/null
"$n" add --kind historical_hypothesis --title "The table was theirs" --epistemic hypothetical \
  --content "The unnamed table in the column could be theirs." >/dev/null
"$n" add --kind scene_draft --title "The first course" --content "Paloma arrived first." >/dev/null
"$n" add --kind creative_constraint --title "No verdict" --epistemic author_confirmed \
  --content "The book never says whether the dinner happened." >/dev/null
check "four artifacts of four kinds" "$("$n" list | cut -d' ' -f1 | tr '\n' ' ')" "NOT-000001 HYP-000002 SCN-000003 CST-000004 "

step "7. Assign stable identifiers"
id="$("$n" get 3 --json | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["id"])')"
check "number, alias and id name the same artifact" \
  "$("$n" get SCN-000003 --json | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["id"])') $("$n" get "$id" --json | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["id"])')" "$id $id"

step "8. Attach metadata"
"$n" tag 3 character:Paloma place:Casa-Alvor >/dev/null
"$n" set 3 --importance high --editorial drafted --language en --metadata '{"pov":"Paloma"}' >/dev/null
"$n" add --kind dialogue_fragment --title "On the record" --date fictional:2017-11-08 \
  --content '"Is this on the record?" "Not until the dessert."' >/dev/null
check "tags, details and free metadata kept" "$("$n" get 3 --json | python3 -I -c '
import json, sys
a = json.load(sys.stdin)
print(sorted(a["tags"]), a["importance"], a["editorial_status"], a["language"], a["metadata"])')" \
  "['character:Paloma', 'place:Casa-Alvor'] high drafted en {'pov': 'Paloma'}"
check "fictional date kept" "$("$n" list --fictional 2017 | cut -d' ' -f1)" "DLG-000005"

step "9. Preserve source references"
"$n" span add 2 --from "$chat" --message 2 --quote "That makes the dinner possible." >/dev/null
check "the span quotes the message" "$("$n" get 2 | grep -A1 '^from:' | tail -1 | sed 's/^ *//')" \
  "SRC-000001 message 2, 74 to 105: \"That makes the dinner possible.\""

step "10. Create relationships between artifacts"
"$n" link 2 derived_from 1 --note "same evening" >/dev/null
"$n" link 3 derived_from 2 >/dev/null
check "related, two steps out" "$("$n" related 3 --depth 2 | cut -d' ' -f1 | tr '\n' ' ')" "HYP-000002 NOT-000001 "

step "11. Revise an artifact without destroying its history"
"$n" revise 3 --content "Paloma arrived first and chose the chair facing the kitchen." >/dev/null
"$n" revise 3 --content "Paloma arrived first and chose the chair facing the kitchen. Ilse came in ordering." >/dev/null
check "three revisions" "$("$n" history 3 | grep -c '^rev ')" 3
check "revision 1 unchanged" "$("$n" show 3 1 | tail -1)" "Paloma arrived first."
check "the change is visible" "$("$n" diff 3 1 3 | grep -c '^+')" 2

step "12. Search the repository"
check "full-text search" "$("$n" search kitchen | grep '^[A-Z]' | cut -d' ' -f1)" "SCN-000003"
check "search reaches the imported conversation" "$("$n" source search "possible" | grep -o 'SRC-000001' | head -1)" "SRC-000001"

step "13. Retrieve artifacts through MCP"
out="$(python3 -I "$here/tools/release_mcp.py" "$n" "$NABOKOV_DB" "$NABOKOV_PROJECT" SCN-000003 kitchen)"
echo "$out"
case "$out" in *FAIL*) fail=1 ;; esac

step "14. Construct a useful context package"
context="$("$n" context build --objective "Write the dinner scene" --from 3 --depth 2 --max-tokens 2000)"
check "has the scene, what it came from and the constraint" \
  "$(echo "$context" | grep -o 'SCN-000003\|HYP-000002\|NOT-000001\|CST-000004' | sort -u | tr '\n' ' ')" \
  "CST-000004 HYP-000002 NOT-000001 SCN-000003 "
check "within its token budget" "$("$n" context build --objective "Write the dinner scene" --from 3 --depth 2 --max-tokens 2000 --json | python3 -I -c '
import json, sys
c = json.load(sys.stdin)
print(c["estimated_tokens"] <= c["max_tokens"])')" True

step "15. Export the project"
"$n" export "$work/export" >/dev/null
check "manifest hashes match the files" "$(python3 -I - "$work/export" <<'PY'
import hashlib, json, os, sys
root = sys.argv[1]
manifest = json.load(open(os.path.join(root, "manifest.json")))
bad = [f["path"] for f in manifest["files"]
       if hashlib.sha256(open(os.path.join(root, f["path"]), "rb").read()).hexdigest() != f["sha256"]]
print(len(manifest["files"]), "files, bad:", bad)
PY
)" "$(( $(ls "$work/export/artifacts" | wc -l) + 8 )) files, bad: []"
check "an artifact reads as Markdown" "$(grep -c '^Paloma arrived first and chose the chair' "$work/export/artifacts/"*SCN-000003*.md)" 1

echo
check "doctor --replay on the finished database" "$("$n" doctor --replay | grep -c '^FAIL')" 0
echo
if [ "$fail" -eq 0 ]; then echo "release check: all 15 steps pass"; else echo "release check: FAILED"; fi
exit "$fail"
