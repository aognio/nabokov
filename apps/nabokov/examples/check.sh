#!/usr/bin/env bash
# End-to-end check of the nabokov program: builds it, runs every command
# against a fresh database in a temporary folder and checks the output,
# exit codes and the append-only event log. Synthetic demo text only.
# Run by tools/glue-test.sh, or alone: bash apps/nabokov/examples/check.sh
set -u
here="$(cd "$(dirname "$0")/.." && pwd)"
target="${CARGO_TARGET_DIR:-${TMPDIR:-/tmp}/glue-target}"
log="$here/.build.log"
build="${TMPDIR:-/tmp}/glust-build/apps_nabokov_check"
{ GLUST_BUILD_DIR="$build" glust build --path "$here" && (cd "$build" && CARGO_TARGET_DIR="$target" cargo build -q); } >"$log" 2>&1 || {
  tail -20 "$log"; exit 1; }
n="$target/debug/nabokov"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
export NABOKOV_DB="$tmp/demo.db" NABOKOV_PROJECT=Demo
fail=0
check() { if [ "$2" == "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3], got [$2]"; fail=1; fi; }
code() { "$@" >/dev/null 2>&1; echo $?; }

# FR-CLI-007 (N15.2): version names this program, the Glust that built it and its SQLite.
check "version --json has the same three" "$("$n" version --json | python3 -I -c 'import json,sys; v=json.load(sys.stdin); print(" ".join(k + " " + v[k] for k in ("nabokov", "glust", "sqlite")))')" "$("$n" version | tr '\n' ' ' | sed 's/ $//')"
check "version" "$("$n" version | head -1)" "nabokov 0.1.0"
check "version names Glust and SQLite" "$("$n" version | sed -n '2,3p' | sed -E 's/^(glust|sqlite) [0-9]+\.[0-9]+\.[0-9]+.*$/\1 ok/')" "glust ok
sqlite ok"
check "help word" "$("$n" help | head -1 | cut -d: -f1)" "nabokov 0.1.0"
check "init" "$(code "$n" init)" 0
# FR-EVT-007
check "init again keeps the schema" "$("$n" init | grep -o 'schema version [0-9]*')" "schema version 31"
# FR-PRJ-003, FR-PRJ-004 (N15.1): init makes a project in a new database, and
# a command without a project name uses it while it is the only one.
check "init makes a first project" "$(env -u NABOKOV_PROJECT "$n" init --db "$tmp/first.db" | sed -n 2p)" \
  "created the project My novel; commands use it while it is the only project"
check "add needs no project name at first" \
  "$(echo 'A first line.' | env -u NABOKOV_PROJECT "$n" add --kind idea --title First --db "$tmp/first.db" | head -1)" "IDE-000001  First"
check "init again makes no second project" "$("$n" init --db "$tmp/first.db" >/dev/null; "$n" project list --db "$tmp/first.db" | wc -l)" 1
# FR-PRJ-002
check "project list shows the count and when it was made" \
  "$("$n" project list --db "$tmp/first.db" | sed 's/created [0-9]\{4\}-[0-9][0-9]-[0-9][0-9]T[0-9:.]*Z/created TIME/')" "my-novel  My novel  (1 artifact, created TIME)"
check "project list --json has the artifact count" \
  "$(env -u NABOKOV_PROJECT "$n" add --kind idea --title Second --content "A second line." --db "$tmp/first.db" >/dev/null; "$n" project list --json --db "$tmp/first.db" | python3 -I -c 'import json,sys; print([p["artifact_count"] for p in json.load(sys.stdin)])')" "[2]"
# FR-CLI-005: the database is --db, then NABOKOV_DB, then ./nabokov.db.
mkdir "$tmp/where"
check "--db comes before NABOKOV_DB" \
  "$(cd "$tmp/where" && NABOKOV_DB="$tmp/where/env.db" env -u NABOKOV_PROJECT "$n" init --db "$tmp/where/flag.db" >/dev/null; ls "$tmp/where" | tr '\n' ' ')" "flag.db "
check "NABOKOV_DB comes before ./nabokov.db" \
  "$(cd "$tmp/where" && NABOKOV_DB="$tmp/where/env.db" env -u NABOKOV_PROJECT "$n" init >/dev/null; ls "$tmp/where" | tr '\n' ' ')" "env.db flag.db "
check "./nabokov.db when neither is given" \
  "$(cd "$tmp/where" && env -u NABOKOV_DB -u NABOKOV_PROJECT "$n" init >/dev/null; ls "$tmp/where" | tr '\n' ' ')" "env.db flag.db nabokov.db "
"$n" project create Second --db "$tmp/first.db" >/dev/null
check "with two projects a name is needed" "$(env -u NABOKOV_PROJECT "$n" list --db "$tmp/first.db" 2>&1 | head -1)" \
  "nabokov: say which project with --project NAME or NABOKOV_PROJECT; this database has My novel, Second"
check "with no project the message says how to make one" "$(env -u NABOKOV_PROJECT "$n" list --db "$tmp/empty.db" 2>&1 | head -1)" \
  "nabokov: this database has no project yet; run nabokov init, or nabokov project create NAME"
# NFR-010: the schema page in the book is made from a fresh database, so it
# cannot drift from the program. Regenerate it with schema_doc.py.
check "schema page matches the database" \
  "$(python3 -I "$here/examples/schema_doc.py" "$n" 2>&1 | diff -q - "$here/../../docs/src/nabokov/schema.md" >/dev/null && echo same || echo differs)" same
check "project create" "$("$n" project create Demo)" "created project Demo (short name demo)"
check "duplicate project refused" "$(code "$n" project create Demo)" 1
check "unknown project refused" "$(NABOKOV_PROJECT= code "$n" list --project Nope)" 1

first=$("$n" add --kind idea --title "  The lighthouse keeper " --content "A keeper who collects lost letters." \
  --tag theme:loss --tag theme:loss --tag place:coast --date fictional:~1999 | head -3)
check "add prints alias and title" "$(echo "$first" | head -1)" "IDE-000001  The lighthouse keeper"
check "duplicate tags dropped" "$(echo "$first" | sed -n 3p)" "tags: theme:loss, place:coast"
check "add from stdin" "$(echo "Rain on the window." | "$n" add --kind scene_draft --title Rain | head -1)" "SCN-000002  Rain"
check "bad kind is a usage error" "$(code "$n" add --kind poem --title X --content Y)" 2
check "empty title refused" "$(code "$n" add --kind idea --title " " --content Y)" 1
check "long form" "$("$n" artifact list | wc -l | tr -d ' ')" 2
check "list" "$("$n" list | wc -l | tr -d ' ')" 2
check "list by kind" "$("$n" list --kind scene_draft)" "SCN-000002  Rain  [not_applicable]"
# FR-ART-004, FR-ART-007, FR-SRCH-001: six-digit numbers, and four ways to
# name one artifact.
id1="$("$n" get 1 --json | python3 -I -c 'import json, sys; print(json.load(sys.stdin)["id"])')"
check "four references find one artifact" \
  "$(for r in 1 000001 IDE-000001 "$id1"; do "$n" get "$r" | head -1; done | uniq)" "IDE-000001  The lighthouse keeper"
check "a bad reference says so" "$("$n" get 99 2>&1 | head -1)" "nabokov: no artifact 000099 in this project"
# FR-ART-010: titles are 1 to 200 characters; content is required.
check "empty content refused" "$("$n" add --kind idea --title X --content "" 2>&1 | head -1)" "nabokov: an artifact needs some content"
check "a 201-character title refused" "$("$n" add --kind idea --title "$(printf 'a%.0s' $(seq 201))" --content Y 2>&1 | head -1)" \
  "nabokov: titles are limited to 200 characters"
# FR-CLI-004, NFR-018 (N15.5): an option no command takes is refused, not dropped.
check "an unknown option is refused" "$(code "$n" add --kind idea --title X --content Y --colour red)" 2
check "an unknown option is named" "$("$n" list --colour red 2>&1 | head -1)" "nabokov: unknown option --colour"
check "every option the program reads is in the help" "$(python3 -I - "$here/src" "$("$n" help)" <<'PY'
import os, re, sys
read = set()
for top, _, files in os.walk(sys.argv[1]):
    for name in files:
        if name.endswith(".gleam"):
            with open(os.path.join(top, name), encoding="utf-8") as f:
                read |= set(re.findall(r'args\.(?:flag|flag_or|all|has)\([a-z_]+, "([a-z0-9-]+)"', f.read()))
helped = set(re.findall(r"--([a-z0-9-]+)", sys.argv[2]))
print(" ".join(sorted(read - helped)) or "all")
PY
)" all
# FR-CLI-002 (N15.6): the text from an argument, from a file and from
# standard input is the same artifact text.
text_db="$tmp/text.db"; printf 'Fog at noon.' > "$tmp/fog.txt"
"$n" init --db "$text_db" >/dev/null
"$n" add --db "$text_db" --project "My novel" --kind idea --title A --content 'Fog at noon.' >/dev/null
"$n" add --db "$text_db" --project "My novel" --kind idea --title B --file "$tmp/fog.txt" >/dev/null 2>&1
printf 'Fog at noon.' | "$n" add --db "$text_db" --project "My novel" --kind idea --title C --content - >/dev/null
check "argument, file and standard input give the same text" \
  "$(for r in 1 2 3; do "$n" get "$r" --db "$text_db" --project "My novel" | tail -1; done | uniq)" "Fog at noon."
check "--content and --file together are refused" \
  "$(code "$n" add --db "$text_db" --project "My novel" --kind idea --title D --content x --file "$tmp/fog.txt")" 2
# FR-LNK-006: no link to an artifact in another project.
"$n" project create Other --db "$text_db" >/dev/null
"$n" add --db "$text_db" --project Other --kind idea --title Elsewhere --content "Far away." >/dev/null
other="$("$n" get 1 --db "$text_db" --project Other --json | python3 -I -c 'import json, sys; print(json.load(sys.stdin)["id"])')"
check "a link to another project is refused" "$(code "$n" link 1 supports "$other" --db "$text_db" --project "My novel")" 1

check "classify keeps the number" "$("$n" classify 1 scene_draft | head -1)" "SCN-000001  The lighthouse keeper"
check "old alias still finds it" "$("$n" get IDE-000001 | head -1)" "SCN-000001  The lighthouse keeper"
# FR-ART-009, N15.10: reclassifying to the same kind is refused, in plain words.
check "same kind refused" "$("$n" classify 1 scene_draft 2>&1 | head -1)" "nabokov: the artifact is already of kind scene_draft"
check "agent cannot approve" "$(code "$n" canon 1 approved --reason ok --as agent:researcher)" 1
check "agent may propose" "$("$n" canon 1 candidate --reason maybe --as agent:researcher | sed -n 2p)" \
  "kind: scene_draft, epistemic: unverified, canon: candidate, revision 1"
check "author approves" "$(code "$n" canon 1 approved --reason keep)" 0
check "approved may go back to candidate" "$(code "$n" canon 1 candidate --reason x)" 0
check "only approved can be superseded" "$(code "$n" canon 2 superseded --reason x)" 1
# FR-CAN-003, FR-CAN-004 in a database of their own, so the canon history
# below stays as it is.
can=(--db "$tmp/canon.db" --project Canon)
"$n" init --db "$tmp/canon.db" >/dev/null; "$n" project create Canon --db "$tmp/canon.db" >/dev/null
"$n" add --kind idea --title Old --content "The first ending." "${can[@]}" >/dev/null
check "refusing a supersede says why" "$("$n" canon 1 superseded --reason x "${can[@]}" 2>&1 | head -1)" \
  "nabokov: cannot move canon status from not_applicable to superseded: only approved material can be superseded"
check "superseded is final" "$("$n" canon 1 approved --reason ok "${can[@]}" >/dev/null; "$n" canon 1 superseded --reason newer "${can[@]}" >/dev/null; "$n" canon 1 candidate --reason x "${can[@]}" 2>&1 | head -1)" \
  "nabokov: cannot move canon status from superseded to candidate: superseded is final; it can only be restored to approved"
check "an agent cannot restore it" "$(code "$n" canon 1 approved --reason back --as agent:helper "${can[@]}")" 1
check "the author restores an earlier decision" "$("$n" canon 1 approved --reason "the new ending failed" "${can[@]}" | sed -n 2p | grep -o 'canon: approved')" "canon: approved"
check "rejected work is kept and reconsidered" "$("$n" canon 1 rejected --reason no "${can[@]}" >/dev/null; "$n" canon 1 exploratory --reason "another look" --as agent:helper "${can[@]}" >/dev/null; "$n" get 1 "${can[@]}" | sed -n '2p;7p' | tr '\n' ';')" \
  "kind: idea, epistemic: unverified, canon: exploratory, revision 1;The first ending.;"

check "revise" "$("$n" revise 2 --content "Rain on the glass." | sed -n 2p)" \
  "kind: scene_draft, epistemic: unverified, canon: not_applicable, revision 2"
# FR-REV-003
check "same text refused" "$(code "$n" revise 2 --content "Rain on the glass.")" 1
check "tag" "$("$n" tag 2 character:Vera | sed -n 3p)" "tags: character:Vera"
check "search finds the latest text" "$("$n" search glass | head -1)" "SCN-000002  Rain  [not_applicable]"
check "search shows the matching words" "$("$n" search glass | sed -n 2p)" "    Rain on the [glass]."
check "search json has the snippet" "$("$n" search glass --json | grep -o '"snippet":"[^"]*"')" '"snippet":"Rain on the [glass]."'
check "search misses the old text" "$("$n" search window)" "no artifacts"
# Words that mean something to FTS5 must still search as plain words.
check "hyphen searches as a phrase" "$("$n" search lost-letters | grep -o SCN-000001)" "SCN-000001"
check "apostrophe is safe" "$(code "$n" search "keeper's")" 0
check "quote is safe" "$(code "$n" search 'say "hi')" 0
check "operator word is safe" "$(code "$n" search OR)" 0
check "trailing star finds by prefix" "$("$n" search lett* | grep -o SCN-000001)" "SCN-000001"
# Filters (N2.8). SCN-000001 is a candidate tagged theme:loss; SCN-000002
# is tagged character:Vera.
check "filter by tag" "$("$n" list --tag character:Vera | grep -o 'SCN-[0-9]*')" "SCN-000002"
check "filter by canon" "$("$n" list --canon candidate | grep -o 'SCN-[0-9]*')" "SCN-000001"
check "filter with no match" "$("$n" list --canon approved)" "no artifacts"
check "filter by kind and tag" "$("$n" list --kind scene_draft --tag theme:loss | grep -o 'SCN-[0-9]*')" "SCN-000001"
check "search with a filter" "$("$n" search rain --tag theme:loss)" "no artifacts"
check "bad filter value refused" "$(code "$n" list --canon maybe)" 2
# Canon view and decision history (N8.4; FR-CAN-006). SCN-000001 was
# refused approval for an agent, proposed, approved, then put back.
check "canon view with nothing approved" "$("$n" canon | head -1)" "approved canon of Demo: 0 artifacts"
check "canon view takes no --canon" "$(code "$n" canon --canon rejected)" 2
check "canon history lists every decision" "$("$n" canon history | wc -l | tr -d ' ')" 4
check "canon history shows the refusal" "$("$n" canon history | head -1 | grep -o 'agent:researcher.*REFUSED: only the author can mark an artifact approved' | cut -c1-16)" "agent:researcher"
check "canon history keeps the reason" "$("$n" canon history | sed -n 3p | grep -o 'candidate -> approved  "keep"')" 'candidate -> approved  "keep"'
check "canon history of one artifact" "$("$n" canon history --artifact 2)" "no canon decisions yet"
check "canon history json" "$("$n" canon history --json | grep -o '"refused":null' | wc -l | tr -d ' ')" 3
# Revisions (N2.4). SCN-000002 was captured from stdin, then revised.
check "history lists every revision" "$("$n" history 2 | grep -c '^rev ')" "2"
check "history names the actor" "$("$n" history 2 | sed -n 2p | awk '{print $4}')" "author"
check "old text reads back intact" "$("$n" show 2 1 --json | grep -o '"content":"[^"]*"')" '"content":"Rain on the window.\n"'
# FR-REV-007
check "hash matches the stored text" "$("$n" history 2 --json | grep -o '"content_hash":"[0-9a-f]*"' | tail -1 | cut -d'"' -f4)" \
  "$(printf '%s' 'Rain on the glass.' | sha256sum | cut -d' ' -f1)"
check "missing revision refused" "$(code "$n" show 2 9)" 1
# Events (N3.4): the log in order, for the project or one artifact.
check "events for one artifact" "$("$n" events --artifact 2 | awk '{print $4}' | tr '\n' ' ')" "ArtifactCaptured ArtifactRevised ArtifactTagged "
check "events name the artifact" "$("$n" events | awk '$4 != "ProjectCreated"' | head -1 | awk '{print $5}')" "SCN-000001"
check "events as json" "$("$n" events --artifact 2 --json | grep -o '"type":"ArtifactRevised"')" '"type":"ArtifactRevised"'
check "json output" "$("$n" get 2 --json | grep -o '"revision":2')" '"revision":2'
# Requirements audit (2026-12-14), in a database of its own.
"$n" init --db "$tmp/audit.db" >/dev/null; aud=(--db "$tmp/audit.db" --project "My novel")
"$n" add --kind idea --title Rain --content "It rained." "${aud[@]}" >/dev/null
uid() { "$n" get 1 --json "${aud[@]}" | python3 -I -c 'import json, sys; print(json.load(sys.stdin)["id"])'; }
first_id="$(uid)"
# FR-ART-003: a version 7 UUID that revise, classify and canon leave alone.
check "the id is a version 7 UUID" "$(echo "$first_id" | grep -cE '^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')" 1
"$n" revise 1 --content "It rained all week." "${aud[@]}" >/dev/null
"$n" classify 1 observation "${aud[@]}" >/dev/null
"$n" canon 1 candidate --reason "worth keeping" "${aud[@]}" >/dev/null
check "the id stays through revise, classify and canon" "$(uid)" "$first_id"
# FR-CAN-005: a canon decision holds where it came from, where it went, and why.
check "a canon event holds from, to and the reason" "$("$n" events --json "${aud[@]}" | python3 -I -c '
import json, sys
e = [e for e in json.load(sys.stdin) if e["type"] == "CanonDecisionRecorded"][-1]["payload"]
print(e["from"], e["to"], e["reason"])')" "not_applicable candidate worth keeping"
# FR-EVT-003: the database itself refuses to change or remove an event.
check "events cannot be changed or removed" "$(python3 -I -c '
import sqlite3, sys
d = sqlite3.connect(sys.argv[1])
for sql in ("UPDATE domain_events SET actor = actor", "DELETE FROM domain_events"):
    try:
        d.execute(sql); print("allowed")
    except sqlite3.DatabaseError as e:
        print(e)' "$tmp/audit.db" | sort -u)" "domain events are append-only"
# FR-EVT-002, FR-ART-005: a capture whose event cannot be written saves
# nothing, and the next capture still gets a number nobody else has.
python3 -I -c '
import sqlite3, sys
d = sqlite3.connect(sys.argv[1])
d.execute("CREATE TRIGGER injected_fault BEFORE INSERT ON domain_events BEGIN SELECT RAISE(ABORT, \"injected fault\"); END")
d.commit()' "$tmp/audit.db"
counts() { python3 -I -c '
import sqlite3, sys
d = sqlite3.connect(sys.argv[1])
print(d.execute("SELECT count(*) FROM artifacts").fetchone()[0], d.execute("SELECT count(*) FROM domain_events").fetchone()[0])' "$tmp/audit.db"; }
before="$(counts)"
check "a failed write is an error" "$(code "$n" add --kind idea --title Snow --content "It snowed." "${aud[@]}")" 1
check "a failed write saves no artifact and no event" "$(counts)" "$before"
python3 -I -c '
import sqlite3, sys
d = sqlite3.connect(sys.argv[1]); d.execute("DROP TRIGGER injected_fault"); d.commit()' "$tmp/audit.db"
"$n" add --kind idea --title Snow --content "It snowed." "${aud[@]}" >/dev/null
check "numbers stay unique after a failed write" "$("$n" list "${aud[@]}" | awk '{print substr($1, 5)}' | sort | uniq -d)" ""
check "doctor passes after a failed write" "$(code "$n" doctor --replay "${aud[@]}")" 0
# FR-SRCH-003: text that means something to the search engine, or to the
# shell, never makes search fail. A bare -- ends the options.
for q in '"' "'" - '*' OR 'AND OR NOT' '(' ')' 'a:b' '"open' 'NEAR(a b)' '^' '{}' '%' '\\' -rain; do
  "$n" search "$q" "${aud[@]}" >/dev/null 2>&1 || echo "[$q]"
done >"$tmp/awkward"
check "awkward search text never fails" "$(cat "$tmp/awkward")" ""
# FR-PRJ-001: one name, one project.
"$n" project create Lighthouse "${aud[@]}" >/dev/null
check "a second project with the same name is refused" "$("$n" project create Lighthouse "${aud[@]}" 2>&1)" \
  "nabokov: a project named Lighthouse already exists"
# FR-EVT-001 (N15.19): making a project is one ProjectCreated event, and a
# refused name writes none.
check "creating a project is an event" "$("$n" events --project Lighthouse --db "$tmp/audit.db" --json | python3 -I -c '
import json, sys
print([(e["type"], e["payload"]["name"]) for e in json.load(sys.stdin)])')" "[('ProjectCreated', 'Lighthouse')]"
check "a refused project name writes no event" "$(python3 -I -c '
import sqlite3, sys
print(sqlite3.connect(sys.argv[1]).execute("SELECT count(*) FROM domain_events WHERE event_type = ?", ("ProjectCreated",)).fetchone()[0])' "$tmp/audit.db")" 2
# FR-PRJ-001 (N15.18): a project has a short name and a display name; both
# are unique, and --project takes either.
check "project create takes a short name and a name" "$("$n" project create sea --name "The Sea" "${aud[@]}")" \
  "created project The Sea (short name sea)"
check "a project name alone makes the short name" "$("$n" project create "Sea & Sky" "${aud[@]}")" \
  "created project Sea & Sky (short name sea-sky)"
check "--project takes the short name" "$("$n" add --kind idea --title Tide --content "Low water." --db "$tmp/audit.db" --project sea >/dev/null; "$n" list --db "$tmp/audit.db" --project "The Sea" | awk '{print $1}')" "IDE-000001"
check "a second project with the same short name is refused" "$("$n" project create sea --name "Other" "${aud[@]}" 2>&1)" \
  "nabokov: a project with the short name sea already exists"
check "a name cannot be another project's short name" "$("$n" project create beam --name "lighthouse" "${aud[@]}" 2>&1)" \
  "nabokov: the name lighthouse is the short name of the project Lighthouse"
check "a bad short name is a usage error" "$(code "$n" project create "Sea Two" --name "Sea Two" "${aud[@]}")" 2
check "the project event names the short name" "$("$n" events --project sea --db "$tmp/audit.db" --json | python3 -I -c '
import json, sys
print([e["payload"]["slug"] for e in json.load(sys.stdin) if e["type"] == "ProjectCreated"])')" "['sea']"
# FR-ART-006: after classify the old prefix still finds the artifact.
check "the old prefix still finds a reclassified artifact" "$("$n" get IDE-000001 "${aud[@]}" | head -1)" "OBS-000001  Rain"
check "an empty search is a usage error" "$(code "$n" search " " "${aud[@]}")" 2
check "-- ends the options" "$(code "$n" search "${aud[@]}" -- --rain)" 0
check "unknown command" "$(code "$n" frob)" 2

warn=$("$n" add --kind idea --title Copy --content "A keeper who collects lost letters." 2>&1 >/dev/null)
check "duplicate text named" "$warn" "nabokov: note: the same text is already in SCN-000001"

# Numbers are never reused: a failed add must not use up a number either.
"$n" add --kind idea --title " " --content x >/dev/null 2>&1
check "next number after a failed add" "$("$n" add --kind idea --title Next --content x | head -1)" "IDE-000004  Next"

# Date ranges (N2.3), the acceptance test of FR-MET-007.
for d in 2017-11-18 "~2017" 2016..2018 2019; do
  "$n" add --kind research_note --title "Dated $d" --content "Synthetic note for $d." --date "historical:$d" >/dev/null
done
check "historical range" "$("$n" list --historical 2017 | awk '{print $3}' | tr '\n' ' ')" "2017-11-18 ~2017 2016..2018 "
check "fictional is a separate dimension" "$("$n" list --fictional 2017)" "no artifacts"
check "search with a date range" "$("$n" search synthetic --historical 2019 | head -1 | awk '{print $3}')" "2019"
check "bad date refused" "$(code "$n" list --historical 2017-13)" 2
# Search limits (NFR-008): four notes match "synthetic".
check "search limit shows the best hits" "$("$n" search synthetic --limit 2 | grep -c '^NOT-')" 2
check "search limit says how many are left out" "$("$n" search synthetic --limit 2 | tail -1)" \
  "2 more not shown (4 match); use --limit N to see more"
check "a filtered search counts after the filter" "$("$n" search synthetic --historical 2017 --limit 1 | tail -1)" \
  "2 more not shown (3 match); use --limit N to see more"
check "no line when all hits fit" "$("$n" search synthetic | grep -c 'more not shown')" 0
check "json keeps a plain list" "$("$n" search synthetic --limit 1 --json | python3 -c 'import json,sys; print(len(json.load(sys.stdin)))')" 1
check "limit 0 refused" "$(code "$n" search synthetic --limit 0)" 2
check "limit over 1000 refused" "$(code "$n" search synthetic --limit 1001)" 2

# Links (N2.5). SCN-000001 and SCN-000002 exist; NOT-000005 is a dated note.
check "link" "$("$n" link 1 supports 2 --note "same harbour")" "linked SCN-000001 supports SCN-000002"
check "get shows the outgoing link" "$("$n" get 1 | tail -1)" "  -> supports SCN-000002 [unverified]  (same harbour)"
check "get shows the incoming link" "$("$n" get 2 | tail -1)" "  <- supports SCN-000001 [unverified]  (same harbour)"
# FR-ART-011
check "get shows who made it and when" "$("$n" get 1 | grep '^created: ' | sed 's/[0-9]/9/g')" "created: 9999-99-99T99:99:99.999Z by author"
# FR-LNK-003
check "get shows a link's own status" "$("$n" link 1 explains 2 --epistemic contested >/dev/null; "$n" get 1 | grep explains; "$n" unlink 1 explains 2 >/dev/null)" "  -> explains SCN-000002 [contested]"
check "same link twice refused" "$(code "$n" link 1 supports 2)" 1
# FR-LNK-006
check "self-link refused" "$(code "$n" link 1 explains 1)" 1
check "unknown link type refused" "$(code "$n" link 1 loves 2)" 2
# FR-LNK-002
check "rename keeps the link" "$("$n" revise 1 --title "The keeper" >/dev/null; "$n" get 2 | tail -1)" "  <- supports SCN-000001 [unverified]  (same harbour)"
check "unlink" "$("$n" unlink 1 supports 2)" "unlinked SCN-000001 supports SCN-000002"
check "unlinked link no longer current" "$("$n" get 2 --json | grep -o '"links":\[\]')" '"links":[]'
check "unlink is in the event log" "$("$n" events --artifact 1 | tail -1 | awk '{print $4}')" "ArtifactUnlinked"
check "unlink twice refused" "$(code "$n" unlink 1 supports 2)" 1

# Related artifacts (N2.6): SCN-000001 -> SCN-000002 -> IDE-000003, and
# NOT-000005 contradicts SCN-000001.
"$n" link 1 supports 2 >/dev/null; "$n" link 2 expands 3 >/dev/null; "$n" link 5 contradicts 1 >/dev/null
check "related one step" "$("$n" related 1 | awk '{print $1}' | tr '\n' ' ')" "SCN-000002 NOT-000005 "
check "related two steps once each" "$("$n" related 1 --depth 2 | awk '{print $1}' | tr '\n' ' ')" "SCN-000002 NOT-000005 IDE-000003 "
check "related says how far" "$("$n" related 1 --depth 2 | tail -1 | grep -o '(2 steps)')" "(2 steps)"
check "related by type" "$("$n" related 1 --type contradicts | awk '{print $1}')" "NOT-000005"
check "bad depth refused" "$(code "$n" related 1 --depth 9)" 2
check "related --json lists aliases and distance" \
  "$("$n" related 1 --depth 2 --json | python3 -c 'import json,sys; print(" ".join(a["alias"] + ":" + str(a["distance"]) for a in json.load(sys.stdin)))')" \
  "SCN-000002:1 NOT-000005:1 IDE-000003:2"

# Sources (N3.1): their own number series, SRC-000001 and up.
check "source add" "$("$n" source add --type book --title "A Synthetic Atlas" --author "Ada Example" --date 1955 --url https://example.org/atlas | head -1)" "SRC-000001  book  A Synthetic Atlas"
check "source get" "$("$n" source get SRC-000001 | sed -n 2,4p | tr '\n' '|')" "author: Ada Example|date: 1955|url: https://example.org/atlas|"
check "source numbers are their own" "$("$n" source add --type personal_note --title "Walk notes" | head -1)" "SRC-000002  personal_note  Walk notes"
check "artifact numbers unchanged by sources" "$("$n" add --kind idea --title "After sources" --content "Written after the sources." | head -1 | cut -c1-3)" "IDE"
check "missing fields stay empty" "$("$n" source get 2 --json | grep -o '"author":null,"date":null,"url":null')" '"author":null,"date":null,"url":null'
check "source list" "$("$n" source list | awk '{print $1}' | tr '\n' ' ')" "SRC-000001 SRC-000002 "
check "bad source type is a usage error" "$(code "$n" source add --type podcast --title X)" 2
check "source without title refused" "$(code "$n" source add --type book --title " ")" 1
check "source URL must be a web address" "$(code "$n" source add --type book --title X --url example.org)" 1
check "refused source uses no number" "$("$n" source add --type video --title Clip | head -1 | cut -c1-10)" "SRC-000003"
check "unknown source refused" "$(code "$n" source get SRC-000099)" 1
check "source event in the log" "$("$n" events | grep SourceRegistered | head -1 | awk '{print $4, $5}')" "SourceRegistered SRC-000001"

# Tags (N2.1): remove, and counts per facet and value.
"$n" tag 1 character:Vera >/dev/null
check "tags with counts" "$("$n" tags | grep '^character:Vera')" "character:Vera (2)"
check "tags for one facet" "$("$n" tags --facet character)" "character:Vera (2)"
check "untag" "$("$n" untag 1 character:Vera | grep -c 'character:Vera')" "0"
check "untag is an event" "$("$n" events --artifact 1 | tail -1 | awk '{print $4}')" "ArtifactUntagged"
check "counts follow removal" "$("$n" tags --facet character)" "character:Vera (1)"
check "untag a missing tag is no change" "$("$n" untag 1 character:Vera 2>&1 >/dev/null)" "nabokov: no change: the artifact has none of those tags"
# FR-MET-002
check "tag twice is no change" "$("$n" tag 2 character:Vera 2>&1 >/dev/null)" "nabokov: no change: the artifact already has those tags"
check "bad tag refused" "$(code "$n" untag 1 nofacet)" 2
check "tags as JSON" "$("$n" tags --facet character --json)" '[{"facet":"character","value":"Vera","count":1}]'

# N2.7: subtype, importance, language, editorial status and metadata.
d=$("$n" add --kind character_insight --title "Vera at sea" --content "Vera learns the harbour codes." \
  --subtype backstory --importance high --language es-PE --editorial drafted --metadata '{"pov":"Vera","age":31}' | sed -n 4p)
check "add with details" "$d" 'subtype: backstory, importance: high, language: es-PE, editorial_status: drafted, metadata: {"pov":"Vera","age":31}'
dn=$("$n" list | tail -1 | cut -c5-10)
check "no details, no line" "$("$n" get 2 | sed -n 4p)" "id: $("$n" get 2 --json | sed 's/.*"id":"\([^"]*\)".*/\1/')"
check "set changes only what is given" "$("$n" set "$dn" --importance essential --editorial polished | sed -n 4p)" \
  'subtype: backstory, importance: essential, language: es-PE, editorial_status: polished, metadata: {"pov":"Vera","age":31}'
check "set is one event" "$("$n" events --artifact "$dn" | tail -1 | awk '{print $4}')" "ArtifactDetailsChanged"
check "event lists only changes" "$("$n" events --artifact "$dn" --json | grep -o '"changed":{[^}]*}' | tail -1)" \
  '"changed":{"importance":"essential","editorial_status":"polished"}'
check "same details is no change" "$("$n" set "$dn" --importance essential 2>&1 >/dev/null)" \
  "nabokov: no change: the artifact already has those details"
check "empty value clears" "$("$n" set "$dn" --subtype "" | sed -n 4p | cut -d, -f1)" "importance: essential"
check "bad importance is a usage error" "$(code "$n" set "$dn" --importance huge)" 2
check "bad language refused" "$(code "$n" set "$dn" --language english)" 1
# FR-SRCH-006: a refused capture leaves nothing in the search index.
check "a refused capture is not searchable" \
  "$(code "$n" add --kind idea --title Lost --language english --content "Zyxwvut quokka paragraph."; "$n" search quokka)" "1
no artifacts"
check "metadata must be an object" "$("$n" set "$dn" --metadata '[1]' 2>&1 >/dev/null)" \
  'nabokov: custom metadata must be a JSON object, like {"pov": "Vera"}'
check "broken JSON is a usage error" "$(code "$n" set "$dn" --metadata '{pov')" 2
big=$(python3 -c 'print("{\"text\":\"" + "x"*5000 + "\"}")')
check "metadata size limit" "$("$n" set "$dn" --metadata "$big" 2>&1 >/dev/null)" \
  "nabokov: custom metadata is limited to 4096 bytes of JSON"
check "details in JSON" "$("$n" get "$dn" --json | grep -o '"importance":"[a-z]*","language":"[^"]*"')" \
  '"importance":"essential","language":"es-PE"'

# Doctor, backup and restore (N3.5, N3.6).
check "doctor on a healthy database" "$("$n" doctor | grep -c '^FAIL')" "0"
check "doctor runs every check" "$("$n" doctor | wc -l | tr -d ' ')" "50"
# FR-EVT-006 (N15.7): doctor reports WAL mode and the migrations.
check "doctor reports WAL and the migrations" \
  "$("$n" doctor | grep -c '^ok    \(journal mode wal\|migrations 1 to 31, each once\)$')" 2
check "backup" "$("$n" backup "$tmp/one.bak" | cut -c1-14)" "backup written"
check "backup keeps the counts" "$("$n" backup "$tmp/two.bak" | sed 's/.*checked: //')" "$("$n" backup "$tmp/three.bak" | sed 's/.*checked: //')"
check "backup over a file refused" "$(code "$n" backup "$tmp/one.bak")" 1
check "backup passes doctor" "$("$n" doctor --db "$tmp/one.bak" | grep -c '^FAIL')" "0"
# GL0.8: checking a backup does not change it (read-only open: the journal
# mode stays as VACUUM INTO left it, and no -wal or -shm file appears).
sum_before="$(cksum < "$tmp/one.bak")"
"$n" doctor --db "$tmp/one.bak" >/dev/null
check "doctor leaves a backup unchanged" "$(cksum < "$tmp/one.bak")" "$sum_before"
check "doctor makes no -wal or -shm next to a backup" "$(ls "$tmp" | grep -c 'one.bak-')" "0"
check "doctor on a missing database" "$(code "$n" doctor --db "$tmp/missing.db")" 3
check "doctor creates no missing database" "$(ls "$tmp" | grep -c 'missing.db')" "0"
# NFR-008: the search index is found through artifact_search_rows.
cp "$tmp/one.bak" "$tmp/unindexed.db"
python3 -I -c 'import sqlite3,sys; c=sqlite3.connect(sys.argv[1]); c.execute("DELETE FROM artifact_search_rows WHERE rowid IN (SELECT rowid FROM artifact_search_rows LIMIT 1)"); c.commit()' "$tmp/unindexed.db"
check "doctor finds an artifact missing from the search index" \
  "$("$n" doctor --db "$tmp/unindexed.db" 2>/dev/null | grep '^FAIL' | cut -c1-48)" "FAIL  every artifact in the search index once: 2"
check "restore needs --force over a database" "$(code "$n" restore "$tmp/one.bak")" 1
"$n" add --kind idea --title "Made after the backup" --content "Gone after restore." >/dev/null
check "restore with --force" "$("$n" restore "$tmp/one.bak" --force | cut -c1-8)" "restored"
check "restore brings back the old state" "$("$n" list | grep -c 'Made after the backup')" "0"
check "restore keeps the replaced database" "$(ls "$tmp" | grep -c 'demo.db.before-restore-')" "1"
check "kept database has the newer artifact" "$("$n" list --db "$(ls -d "$tmp"/demo.db.before-restore-* | head -1)" | grep -c 'Made after the backup')" "1"
check "restore into a new file" "$("$n" restore "$tmp/one.bak" --db "$tmp/fresh.db" | cut -c1-8)" "restored"
printf 'not a database, just text\n' > "$tmp/bad.bak"
check "corrupt backup refused" "$(code "$n" restore "$tmp/bad.bak" --force)" 1
check "missing backup refused" "$(code "$n" restore "$tmp/none.bak" --force)" 1
check "database unchanged after a refused restore" "$("$n" doctor | grep -c '^FAIL')" "0"
if command -v python3 >/dev/null; then
  cp "$tmp/one.bak" "$tmp/broken.db"
  python3 -I - "$tmp/broken.db" <<'PY'
import sqlite3, sys
db = sqlite3.connect(sys.argv[1])
p = db.execute("SELECT project_id FROM artifacts LIMIT 1").fetchone()[0]
db.execute("INSERT INTO links VALUES ('l-broken', ?, 'no-such-artifact', 'other-missing', 'supports', '', 'unverified', 'author', '2026-12-11T00:00:00Z', NULL)", (p,))
db.commit()
PY
  check "doctor finds a broken link" "$("$n" doctor --db "$tmp/broken.db" | grep '^FAIL' | cut -d: -f1 | tr -s ' ' | tr '\n' '|')" "FAIL foreign keys|FAIL links point at artifacts|"
  check "doctor fails on faults" "$(code "$n" doctor --db "$tmp/broken.db")" 1
  check "doctor --json names the failed checks" \
    "$("$n" doctor --json --db "$tmp/broken.db" 2>/dev/null | python3 -c 'import json,sys; print("|".join(f["check"] for f in json.load(sys.stdin) if f["status"] == "fail"))')" \
    "foreign keys|links point at artifacts"
  check "broken backup refused" "$(code "$n" restore "$tmp/broken.db" --db "$tmp/other.db")" 1
fi

# Migration 0002 on an older database: take the column away again, as a
# schema-1 file would be, and let `init` upgrade it (0003 is already there). The actors must come
# back from the event log, not as "unknown". (Needs python3 for sqlite.)
if command -v python3 >/dev/null; then
  old="$NABOKOV_DB.old"; cp "$NABOKOV_DB" "$old"
  python3 -I - "$old" <<'PY'
import sqlite3, sys
db = sqlite3.connect(sys.argv[1])
db.execute("ALTER TABLE artifact_revisions DROP COLUMN created_by")
db.execute("DELETE FROM schema_migrations WHERE version = 2")
db.commit()
PY
  check "upgrade to the latest schema" "$("$n" init --db "$old" | grep -o 'schema version [0-9]*')" "schema version 31"
  check "upgrade fills actors from events" "$("$n" history 2 --db "$old" | awk '/^rev/ {print $4}' | sort -u)" "author"
fi

# Migration 0031 on an older database (FR-PRJ-001): take the short names
# away, with two names that give the same one, and let `init` add them.
if command -v python3 >/dev/null; then
  slugless="$tmp/slugless.db"
  "$n" init --db "$slugless" >/dev/null
  "$n" project create "a-b" --db "$slugless" >/dev/null
  python3 -I - "$slugless" <<'PY'
import sqlite3, sys
db = sqlite3.connect(sys.argv[1])
db.execute("INSERT INTO projects (id, name, created_at) SELECT 'old-two', 'A b', created_at FROM projects LIMIT 1")
db.execute("DROP INDEX projects_slug")
db.execute("ALTER TABLE projects DROP COLUMN slug")
db.execute("DELETE FROM schema_migrations WHERE version = 31")
db.commit()
PY
  check "upgrade gives old projects short names" "$("$n" init --db "$slugless" | grep -o 'schema version [0-9]*'; "$n" project list --db "$slugless" | awk '{print $1}' | sort | tr '\n' ' ')" \
    "schema version 31
a-b a-b-3 my-novel "
fi

# Conversation import (N5.1): FR-SRC-002 to FR-SRC-005 and FR-SRC-008, on
# the synthetic fixtures in examples/fixtures/conversations.
fx="$here/examples/fixtures/conversations"
conv=(--db "$tmp/conv.db" --project Talks)
"$n" init --db "$tmp/conv.db" >/dev/null && "$n" project create Talks --db "$tmp/conv.db" >/dev/null
check "import markdown" "$("$n" conversation import "$fx/storm.md" "${conv[@]}")" "imported SRC-000001  Storm night at the lighthouse
3 messages from markdown"
check "same file again is already imported" "$("$n" conversation import "$fx/storm.md" "${conv[@]}")" \
  "already imported as SRC-000001  Storm night at the lighthouse"
check "same messages as JSON are the same conversation" \
  "$("$n" conversation import "$fx/storm.json" "${conv[@]}" | cut -c1-30)" "already imported as SRC-000001"
"$n" conversation import "$fx/pasted.txt" "${conv[@]}" >/dev/null 2>&1
check "plain text without a title is refused" "$?" 1
check "a refused import uses no number" "$("$n" conversation import "$fx/pasted.txt" --title "Winter visitors" "${conv[@]}" | head -1)" \
  "imported SRC-000002  Winter visitors"
check "plain text keeps pasted speakers" \
  "$("$n" conversation show SRC-000002 "${conv[@]}" | grep '^--- message' | cut -c16-)" "You said
ChatGPT said
You said"
"$n" conversation import "$fx/no-times.json" --title Stamps "${conv[@]}" >/dev/null
check "missing speaker and time stay empty" \
  "$("$n" conversation show SRC-000003 --json "${conv[@]}" | python3 -c 'import json,sys; m=json.load(sys.stdin)["messages"][1]; print(m["speaker"], m["sent_at"])')" "None None"
check "markdown keeps given times and fenced headings" \
  "$("$n" conversation show SRC-000001 --json "${conv[@]}" | python3 -c 'import json,sys; c=json.load(sys.stdin); m=c["messages"]; print(m[0]["sent_at"], m[2]["sent_at"], len(m), c["external_id"], "## This line" in m[1]["text"])')" \
  "2026-03-01T21:04:00Z None 3 demo-chat-001 True"
check "stored text matches the fixture exactly" \
  "$("$n" conversation show SRC-000001 --json "${conv[@]}" | python3 -c 'import json,sys; c=json.load(sys.stdin); f=json.load(open(sys.argv[1])); print([m["text"] for m in c["messages"]] == [m.get("text", m.get("content")) for m in f["messages"]])' "$fx/storm.json")" True
before="$("$n" list "${conv[@]}"; "$n" project list --db "$tmp/conv.db")"
check "text that gives orders is imported as text" "$("$n" conversation import "$fx/instructions.md" "${conv[@]}" | head -1)" \
  "imported SRC-000004  Text that looks like orders"
check "and nothing in it ran" "$("$n" list "${conv[@]}"; "$n" project list --db "$tmp/conv.db")" "$before"
sed 's/nobody reads/everybody reads/' "$fx/storm.md" > "$tmp/storm-changed.md"
check "a changed conversation with the same external id is refused" \
  "$("$n" conversation import "$tmp/storm-changed.md" "${conv[@]}" 2>&1)" \
  "nabokov: a different version of this conversation (external id demo-chat-001) is already imported as SRC-000001; importing a changed conversation is not supported yet"
check "standard input with --format" "$(printf '## Ana\nHello.\n' | "$n" conversation import - --format markdown --title Short "${conv[@]}" | head -1)" \
  "imported SRC-000005  Short"
check "standard input needs --format" "$(printf 'x' | "$n" conversation import - --title X "${conv[@]}" 2>&1 | head -1)" \
  "nabokov: reading standard input needs --format markdown, text or json"
check "conversations are not registered by hand" "$("$n" source add --type conversation --title X "${conv[@]}" 2>&1)" \
  "nabokov: conversations are imported, not registered: use conversation import"
check "each import is one event" "$("$n" events --project Talks --db "$tmp/conv.db" | awk '$4 != "ProjectCreated" {print $4}' | sort | uniq -c | tr -s ' ')" " 5 ConversationImported"
check "conversations are sources" "$("$n" source get SRC-000002 "${conv[@]}" | head -1)" "SRC-000002  conversation  Winter visitors"

# Source spans (M2 N5.2): an artifact points at the exact part of a source
# it came from. Offsets are code points; Python's own slicing checks them.
slice_ok='import json,sys; s=json.load(sys.stdin)["source_spans"][-1]; c=json.load(open(sys.argv[1])); m=c["messages"][s["message"]-1]; print(m["text"][s["start"]:s["end"]] == s["quote"], s["start"], s["end"], m["id"] == s["message_id"])'
check "artifact from a whole message" "$("$n" add --kind idea --title "Unread ledger" --from SRC-000001 --message 1 "${conv[@]}" | sed -n '1p;7p')" \
  "IDE-000001  Unread ledger
The keeper writes the weather in a ledger nobody reads."
"$n" conversation show SRC-000001 --json "${conv[@]}" > "$tmp/storm-view.json"
check "artifact from a quote: the quote is at its offsets" \
  "$("$n" add --kind unresolved_question --title "Nobody reads" --from SRC-000001 --message 1 --quote "ledger nobody reads" --json "${conv[@]}" | python3 -c "$slice_ok" "$tmp/storm-view.json")" \
  "True 35 54 True"
check "artifact from offsets takes the text there" \
  "$("$n" add --kind idea --title Storm --from SRC-000001 --message 2 --start 12 --end 21 "${conv[@]}" | sed -n 7p)" "storm mak"
printf '## Vera\nSeñora, ¿quién lee el cuaderno?\n' | "$n" conversation import - --format markdown --title Cuaderno "${conv[@]}" >/dev/null
"$n" conversation show SRC-000006 --json "${conv[@]}" > "$tmp/cuaderno.json"
check "offsets count code points in Spanish text" \
  "$("$n" add --kind idea --title Quien --from SRC-000006 --message 1 --quote "¿quién lee" --json "${conv[@]}" | python3 -c "$slice_ok" "$tmp/cuaderno.json")" \
  "True 8 18 True"
check "a quote found twice is refused" "$("$n" add --kind idea --title X --from SRC-000001 --message 1 --quote "e" "${conv[@]}" 2>&1 | cut -c1-38)" \
  "nabokov: the quote appears 11 times in"
check "a quote not in the message is refused" "$(code "$n" add --kind idea --title X --from SRC-000001 --message 1 --quote "Nobody" "${conv[@]}")" 1
check "offsets past the end are refused" "$("$n" add --kind idea --title X --from SRC-000001 --message 1 --start 50 --end 99 "${conv[@]}" 2>&1)" \
  "nabokov: start and end must satisfy 0 <= start < end <= 55 (message 1 has 55 characters); got 50 and 99"
check "a refused span uses no number" "$("$n" add --kind idea --title Next --content "Next." "${conv[@]}" | head -1)" "IDE-000005  Next"
check "span options need --from" "$(code "$n" add --kind idea --title X --content Y --quote Z "${conv[@]}")" 2
"$n" source add --type book --title "A Synthetic Atlas" "${conv[@]}" >/dev/null
check "a book span takes a locator" "$("$n" span add 1 --from SRC-000007 --locator "p. 112" --quote "the sea reads" "${conv[@]}")" \
  'IDE-000001 from SRC-000007 p. 112: "the sea reads"'
check "a book has no offsets" "$(code "$n" span add 1 --from SRC-000007 --message 1 "${conv[@]}")" 1
check "get shows where it came from" "$("$n" get 1 "${conv[@]}" | tail -3)" "from:
  SRC-000001 message 1, 0 to 55: \"The keeper writes the weather in a ledger nobody reads.\"
  SRC-000007 p. 112: \"the sea reads\""
check "get --json has the spans and their hashes" \
  "$("$n" get 1 --json "${conv[@]}" | python3 -c 'import json,sys,hashlib; s=json.load(sys.stdin)["source_spans"]; print(len(s), all(x["quote_hash"] == hashlib.sha256(x["quote"].encode()).hexdigest() for x in s))')" "2 True"
check "each span is one event" "$("$n" events --project Talks --db "$tmp/conv.db" | awk '$4 == "SourceSpanAttached"' | wc -l | tr -d ' ')" 5
# Search across sources and messages (M2 N5.3).
check "a phrase only in a message is found, with its source" \
  "$("$n" search candle "${conv[@]}")" "no artifacts

in sources:
SRC-000001 message 3 (Author)  Storm night at the lighthouse
    Yes. The lamp fails and he reads by [candle]."
check "source search finds Spanish text" \
  "$("$n" source search cuaderno --json "${conv[@]}" | python3 -c 'import json,sys; h=json.load(sys.stdin); m=[x for x in h if x["message"]]; print(len(h), m[0]["source"], m[0]["message"], m[0]["speaker"])')" "2 SRC-000006 1 Vera"
check "source search finds a book by title" "$("$n" source search atlas "${conv[@]}" | head -1)" "SRC-000007  A Synthetic Atlas"
check "a filtered search stays with artifacts" "$("$n" search ledger --kind idea "${conv[@]}" | grep -c 'in sources')" 0
check "doctor passes with conversations and spans" "$(code "$n" doctor --db "$tmp/conv.db")" 0

# Compositions (M2 N5.4): FR-CMP-001 to 004. A composition points at
# artifacts by position; moving, removing, noting and pinning never change
# the artifacts, and one artifact can be in two compositions.
cmp=(--db "$tmp/cmp.db" --project Book)
"$n" project create Book --db "$tmp/cmp.db" >/dev/null
"$n" add --kind scene_draft --title Dusk --content "The lamp fails at dusk." "${cmp[@]}" >/dev/null
"$n" add --kind scene_draft --title Ledger --content "The keeper reads the ledger." "${cmp[@]}" >/dev/null
"$n" add --kind scene_draft --title Dawn --content "Gulls at dawn." "${cmp[@]}" >/dev/null
"$n" revise 2 --content "The keeper reads the wet ledger aloud." "${cmp[@]}" >/dev/null
before="$("$n" list --json "${cmp[@]}" | python3 -c 'import json,sys,hashlib; print(hashlib.sha256(sys.stdin.buffer.read()).hexdigest())')"
check "composition create" "$("$n" composition create --title "Chapter one" --form chapter "${cmp[@]}" | head -1)" \
  'CMP-000001 (chapter): "Chapter one", 0 items'
check "composition create refuses an unknown form" "$(code "$n" composition create --title X --form novella "${cmp[@]}")" 2
"$n" composition add 1 1 "${cmp[@]}" >/dev/null
"$n" composition add 1 SCN-000002 --pin 1 --note "older reading" "${cmp[@]}" >/dev/null
check "composition add at a position" \
  "$("$n" composition add 1 3 --at 1 "${cmp[@]}" | sed -n '2,5p')" \
  "  1. SCN-000003  Dawn  (latest, revision 1)
  2. SCN-000001  Dusk  (latest, revision 1)
  3. SCN-000002  Ledger  (pinned to revision 1 of 2)
     note: older reading"
check "a pinned item keeps the old text after a revision" \
  "$("$n" composition show 1 --json "${cmp[@]}" | python3 -c 'import json,sys; i=json.load(sys.stdin)["items"][2]; print(i["title"], i["shown_revision"], i["latest_revision"])')" "Ledger 1 2"
check "composition move" "$("$n" composition move 1 1 3 "${cmp[@]}" | grep '^  [0-9]' | awk '{print $2}' | tr '\n' ' ')" "SCN-000001 SCN-000002 SCN-000003 "
check "composition pin current" "$("$n" composition pin 1 2 current "${cmp[@]}" | sed -n 3p)" "  2. SCN-000002  Ledger  (pinned to revision 2)"
check "composition note clears with no text" "$("$n" composition note 1 2 "${cmp[@]}" | grep -c 'note:')" 0
check "composition remove" "$("$n" composition remove 1 3 "${cmp[@]}" | head -1)" 'CMP-000001 (chapter): "Chapter one", 2 items'
check "composition refuses a missing item" "$("$n" composition remove 1 9 "${cmp[@]}" 2>&1 | head -1)" \
  "nabokov: CMP-000001 has items 1 to 2; there is no item 9"
check "composition refuses a revision that does not exist" "$(code "$n" composition add 1 2 --pin 7 "${cmp[@]}")" 1
"$n" composition create --title "Chapter one, other version" --form chapter "${cmp[@]}" >/dev/null
"$n" composition add 1 3 "${cmp[@]}" >/dev/null
for r in 3 2 1; do "$n" composition add 2 "$r" "${cmp[@]}" >/dev/null; done
check "an artifact can be in two compositions" "$("$n" get 2 "${cmp[@]}" | sed -n '/in compositions:/,$p' | tail -2 | awk '{print $1, $3}' | tr '\n' ' ')" "CMP-000001 2 CMP-000002 2 "
ids() { "$n" composition show "$1" --json "${cmp[@]}" | python3 -c 'import json,sys; print(" ".join(sorted(i["artifact_id"] for i in json.load(sys.stdin)["items"])))'; }
check "two chapter versions share three fragments, in their own orders" \
  "$([ "$(ids 1)" == "$(ids 2)" ] && "$n" composition show 2 "${cmp[@]}" | grep '^  [0-9]' | awk '{print $2}' | tr '\n' ' ')" "SCN-000003 SCN-000002 SCN-000001 "
check "compositions never change the artifacts" \
  "$("$n" list --json "${cmp[@]}" | python3 -c 'import json,sys,hashlib; print(hashlib.sha256(sys.stdin.buffer.read()).hexdigest())')" "$before"
check "composition list" "$("$n" composition list "${cmp[@]}")" 'CMP-000001 (chapter): "Chapter one", 3 items
CMP-000002 (chapter): "Chapter one, other version", 3 items'
check "every composition change is an event" \
  "$("$n" events "${cmp[@]}" | awk '{print $4}' | grep -c '^Composition')" 13
check "doctor passes with compositions" "$(code "$n" doctor --db "$tmp/cmp.db")" 0

# A composition as a Markdown manuscript (M2 N5.5, FR-CMP-006): marked as
# derived, items in order, each at its pinned or latest revision.
"$n" revise 2 --content "The keeper burns the ledger." "${cmp[@]}" >/dev/null
check "export is marked as derived" "$("$n" composition export 1 "${cmp[@]}" | sed -n '2,3p')" "derived: true
derived_from: CMP-000001"
check "export follows the item order and the pins" \
  "$("$n" composition export 1 "${cmp[@]}" | sed -n '/^# Chapter one$/,$p')" "# Chapter one

<!-- SCN-000001 revision 1 -->

The lamp fails at dusk.

<!-- SCN-000002 revision 2 -->

The keeper reads the wet ledger aloud.

<!-- SCN-000003 revision 1 -->

Gulls at dawn."
check "export of a version that follows the latest shows the new text" \
  "$("$n" composition export 2 --headings --breaks "${cmp[@]}" | grep -A2 '^## Ledger')" "## Ledger

The keeper burns the ledger."
check "export --output writes the file" "$("$n" composition export 2 --output "$tmp/ch2.md" "${cmp[@]}")" \
  "wrote $tmp/ch2.md from CMP-000002 (chapter): \"Chapter one, other version\", 3 items"
check "export --output keeps an existing file" "$(code "$n" composition export 2 --output "$tmp/ch2.md" "${cmp[@]}")" 1
check "--pin-current takes no value" \
  "$("$n" composition add 2 1 --pin-current --note last "${cmp[@]}" | grep '^  4\.')" "  4. SCN-000001  Dusk  (pinned to revision 1)"

# Context packages (M2 N5.6): FR-CTX-001 to 007. The acceptance test is a
# later scene's context: approved canon and constraints in, the scene's
# links and tags followed, private and rejected material left out and named,
# the same package twice, and a small budget that lists what it dropped.
ctx=(--db "$tmp/ctx.db" --project Lamp)
"$n" project create Lamp --db "$tmp/ctx.db" >/dev/null
"$n" add --kind character_insight --title "The keeper" --content "The keeper counts the gulls to stay awake." --canon approved --tag character:keeper "${ctx[@]}" >/dev/null
"$n" add --kind scene_draft --title Dusk --content "The lamp fails at dusk and the keeper climbs." --tag character:keeper --tag place:tower "${ctx[@]}" >/dev/null
"$n" add --kind creative_constraint --title "No said-bookisms" --content "Keep dialogue tags plain." --canon approved "${ctx[@]}" >/dev/null
"$n" add --kind autobiographical_memory --title "A boat" --content "A private memory of a boat." --tag character:keeper "${ctx[@]}" >/dev/null
"$n" add --kind research_note --title "Lamp oil" --content "Lighthouses burned colza oil before kerosene." "${ctx[@]}" >/dev/null
"$n" add --kind scene_draft --title "Old dusk" --content "A rejected version." --canon rejected --tag character:keeper "${ctx[@]}" >/dev/null
"$n" add --kind unresolved_question --title "Does the keeper leave?" --content "Open." --tag character:keeper "${ctx[@]}" >/dev/null
"$n" link NOT-000005 supports SCN-000002 "${ctx[@]}" >/dev/null
ask=(context build --objective "Write the scene after dusk" --from SCN-000002 "${ctx[@]}")
package="$("$n" "${ask[@]}")"
check "context items in rank order" "$(grep '^### ' <<<"$package")" \
"### CHR-000001 The keeper [canon]
### SCN-000002 Dusk [exploratory]
### NOT-000005 Lamp oil [exploratory]
### CST-000003 No said-bookisms [canon]
### QST-000007 Does the keeper leave? [exploratory]"
check "context names its reasons" "$(grep -c 'asked for\|linked\|tagged character:keeper\|project rule' <<<"$package")" 5
check "context lists the relationship" "$(grep '^- NOT' <<<"$package")" "- NOT-000005 supports SCN-000002"
check "context leaves out private and rejected items, and says so" "$(sed -n '/^## What was left out/,$p' <<<"$package" | tail -2)" \
"- MEM-000004: private (allow with include private)
- SCN-000006 \"Old dusk\": rejected"
check "context never shows a private title" "$(grep -c 'A boat' <<<"$package")" 0
check "context is the same twice" "$("$n" "${ask[@]}" --json | sha256sum)" "$("$n" "${ask[@]}" --json | sha256sum)"
check "context with private items allowed" "$("$n" "${ask[@]}" --include-private | grep -c '^### MEM-000004 A boat')" 1
small="$("$n" "${ask[@]}" --max-tokens 300)"
check "context small budget keeps the asked scene" "$(grep -c '^### SCN-000002' <<<"$small")" 1
check "context small budget names what it dropped" "$(grep -c 'over the token budget' <<<"$small")" 3
check "context JSON stays in its budget" "$("$n" "${ask[@]}" --max-tokens 300 --json | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d["estimated_tokens"] <= d["max_tokens"])')" True
check "context refuses a budget below the headings" "$(code "$n" "${ask[@]}" --max-tokens 200)" 2
check "context needs an objective" "$(code "$n" context build --from 2 "${ctx[@]}")" 2
check "context kinds filter keeps the asked and the rules" "$("$n" "${ask[@]}" --kind research_note | grep '^### ' | cut -d' ' -f2 | tr '\n' ' ')" \
  "SCN-000002 NOT-000005 CST-000003 "
check "context depth 0 follows no links" "$("$n" "${ask[@]}" --depth 0 | grep -c '^### NOT-000005')" 0

# Revision diff and restore (M2 N5.7): FR-REV-005, FR-REV-006. The diff is
# checked against `diff -u` on the same texts; a restore adds a revision.
rev=(--db "$tmp/rev.db" --project Tide)
"$n" project create Tide --db "$tmp/rev.db" >/dev/null
v1=$'The lamp fails at dusk.\nThe keeper climbs.\nGulls wheel.'
v2=$'The lamp fails at dusk.\nThe keeper waits below.\nGulls wheel.\nThe tide turns.'
v3=$'Night.\nThe lamp fails at dusk.\nThe keeper waits below.\nGulls wheel.\nThe tide turns.'
"$n" add --kind scene_draft --title Dusk --content "$v1" "${rev[@]}" >/dev/null
"$n" revise 1 --content "$v2" "${rev[@]}" >/dev/null
"$n" revise 1 --title "Dusk, waiting" --content "$v3" "${rev[@]}" >/dev/null
printf '%s\n' "$v1" >"$tmp/v1.txt"; printf '%s\n' "$v3" >"$tmp/v3.txt"
check "diff 1 3 matches diff -u" "$("$n" diff SCN-000001 1 3 "${rev[@]}" | tail -n +2)" \
  "$(diff -u --label 'SCN-000001 revision 1' --label 'SCN-000001 revision 3' "$tmp/v1.txt" "$tmp/v3.txt")"
check "diff names a title change" "$("$n" diff 1 1 3 "${rev[@]}" | head -1)" 'title: "Dusk" became "Dusk, waiting"'
check "diff with no numbers compares the last two" "$("$n" diff 1 "${rev[@]}" | sed -n '2,3p')" \
"--- SCN-000001 revision 2
+++ SCN-000001 revision 3"
check "diff --context 0" "$("$n" diff 1 1 2 --context 0 "${rev[@]}" | grep -c '^ ')" 0
check "diff JSON counts" "$("$n" diff 1 1 3 --json "${rev[@]}" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d["added"], d["removed"], len(d["lines"]))')" "3 1 6"
check "diff of a missing revision is refused" "$("$n" diff 1 1 9 "${rev[@]}" 2>&1 >/dev/null | head -1)" \
  "nabokov: SCN-000001 has no revision 9; it has revisions 1 to 3"
check "restore revision 1" "$("$n" revise 1 --restore 1 "${rev[@]}" | sed -n '1p;2s/.*revision /revision /p')" \
"SCN-000001  Dusk
revision 4"
check "restore keeps every revision" "$("$n" history 1 "${rev[@]}" | grep -c '^rev ')" 4
check "restored text equals revision 1" "$("$n" diff 1 1 4 "${rev[@]}")" "revisions 1 and 4 have the same text"
check "restore records where it came from" \
  "$("$n" events "${rev[@]}" --json | python3 -c 'import json,sys; print([e["payload"].get("restored_from") for e in json.load(sys.stdin) if e["type"]=="ArtifactRevised"])')" \
  "[None, None, 1]"
check "restore of the same text is refused" "$(code "$n" revise 1 --restore 1 "${rev[@]}")" 1
check "restore of the current revision is refused" "$(code "$n" revise 1 --restore 4 "${rev[@]}")" 1
check "restore with new text is refused" "$(code "$n" revise 1 --restore 2 --content x "${rev[@]}")" 2
check "doctor passes after a restore" "$(code "$n" doctor --db "$tmp/rev.db")" 0

# Project export (M2 N5.8): FR-EXP-003 to 006. Every record comes out as
# plain files a reader can check without Nabokov: Markdown with YAML front
# matter for artifacts, JSON Lines for the rest, a manifest with hashes.
NABOKOV_API_KEY=sk-fake-export-key ANTHROPIC_API_KEY=sk-ant-fake-export-key "$n" export "$tmp/exp" >/dev/null
check "export refuses an existing folder" "$(code "$n" export "$tmp/exp")" 1
check "export leaves no partial folder" "$(ls -d "$tmp"/exp.partial-* 2>/dev/null | wc -l)" 0
check "export has a file per artifact" "$(ls "$tmp/exp/artifacts" | wc -l)" "$("$n" list --json | python3 -c 'import json,sys; print(len(json.load(sys.stdin)))')"
check "export has every event" "$(wc -l <"$tmp/exp/events.jsonl")" "$("$n" events --json | python3 -c 'import json,sys; print(len(json.load(sys.stdin)))')"
check "export files read with standard tools" "$(python3 - "$tmp/exp" <<'PY'
import json, sys, os, hashlib
root = sys.argv[1]
m = json.load(open(os.path.join(root, "manifest.json")))
bad = [f["path"] for f in m["files"]
       if hashlib.sha256(open(os.path.join(root, f["path"]), "rb").read()).hexdigest() != f["sha256"]]
for name in os.listdir(root):
    if name.endswith(".jsonl"):
        for line in open(os.path.join(root, name)):
            json.loads(line)
for name in os.listdir(os.path.join(root, "artifacts")):
    text = open(os.path.join(root, "artifacts", name)).read()
    head, _, body = text[4:].partition("\n---\n\n")
    fields = {k: json.loads(v) for k, v in (l.split(": ", 1) for l in head.splitlines())}
    assert fields["alias"] + ".md" == name and "content" not in fields
    revs = [json.loads(l) for l in open(os.path.join(root, "revisions.jsonl"))]
    last = [r for r in revs if r["artifact_id"] == fields["id"]][-1]
    assert last["revision"] == fields["revision"] and body.rstrip("\n") == last["content"].rstrip("\n"), name
print(m["format"], m["format_version"], len(m["files"]), "files", "bad:", bad)
PY
)" "nabokov-export 1 $(( $(ls "$tmp/exp/artifacts" | wc -l) + 21 )) files bad: []"
check "export has no secret from the environment" "$(grep -rl 'sk-fake-export-key\|sk-ant-fake' "$tmp/exp" | wc -l)" 0
"$n" export "$tmp/exp-again" >/dev/null
check "export is the same twice but for the time" "$(diff -r -x manifest.json -x README.md "$tmp/exp" "$tmp/exp-again" && echo same)" same
"$n" export "$tmp/exp-conv" --db "$tmp/conv.db" --project Talks >/dev/null
check "export has conversations, messages and spans" "$(wc -l <"$tmp/exp-conv/messages.jsonl") $(wc -l <"$tmp/exp-conv/spans.jsonl") $(grep -c '"conversation":{' "$tmp/exp-conv/sources.jsonl")" \
  "$(python3 -c 'import sqlite3,sys; c=sqlite3.connect(sys.argv[1]); print(*[c.execute(q).fetchone()[0] for q in ("select count(*) from messages","select count(*) from source_spans","select count(*) from conversations")])' "$tmp/conv.db")"
"$n" export "$tmp/exp-cmp" "${cmp[@]}" >/dev/null
check "export has compositions with items in order" "$(python3 -c 'import json,sys; print([[i["position"] for i in json.loads(l)["items"]] for l in open(sys.argv[1])])' "$tmp/exp-cmp/compositions.jsonl")" \
  "$(python3 -c 'import sqlite3,sys; c=sqlite3.connect(sys.argv[1]); print([[r[0] for r in c.execute("select position from composition_items where composition_id=? order by position",(i,))] for (i,) in c.execute("select id from compositions order by number")])' "$tmp/cmp.db")"
"$n" export "$tmp/exp-rev" "${rev[@]}" >/dev/null
check "export keeps a full history by hand" "$(grep -c '"artifact":"SCN-000001"' "$tmp/exp-rev/revisions.jsonl") $(grep -c '"restored_from":1' "$tmp/exp-rev/events.jsonl")" "4 1"
check "export with private material" "$("$n" export "$tmp/exp-ctx" "${ctx[@]}" | grep -o '7 artifacts')" "7 artifacts"
check "export --exclude-private" "$("$n" export "$tmp/exp-pub" --exclude-private "${ctx[@]}" | grep -o 'left out 1 private artifacts')" "left out 1 private artifacts"
private_id="$(sed -n 's/^id: "\(.*\)"/\1/p' "$tmp/exp-ctx/artifacts/MEM-000004.md")"
check "export --exclude-private leaves no trace of it" "$(grep -rl "$private_id\|A private memory\|MEM-000004" "$tmp/exp-pub" | wc -l)" 0
check "export manifest says private was left out" "$(python3 -c 'import json,sys; m=json.load(open(sys.argv[1])); print(m["include_private"], m["private_artifacts_left_out"])' "$tmp/exp-pub/manifest.json")" "False 1"

# Event replay (N5.9, FR-EVT-005): doctor --replay rebuilds artifacts and
# links from the event log and compares them with the stored rows.
for db in "$NABOKOV_DB" "$tmp/conv.db" "$tmp/cmp.db" "$tmp/rev.db" "$tmp/ctx.db"; do
  check "replay matches $(basename "$db")" "$("$n" doctor --replay --db "$db" | grep '^ok' | grep -c 'replay matches')" 1
done
check "doctor without --replay skips it" "$("$n" doctor | grep -c 'replay')" 0
check "replay counts what it rebuilt" "$("$n" doctor --replay "${rev[@]}" | grep 'replay matches' | grep -o '[0-9]* events rebuilt [0-9]* artifacts' | sed 's/^[0-9]* //')" \
  "events rebuilt $("$n" list --json "${rev[@]}" | python3 -c 'import json,sys; print(len(json.load(sys.stdin)))') artifacts"
cp "$tmp/rev.db" "$tmp/tampered.db"
python3 - "$tmp/tampered.db" <<'PY'
import sqlite3, sys
db = sqlite3.connect(sys.argv[1])
db.execute("UPDATE artifacts SET title = 'Changed by hand' WHERE number = 1")
db.commit()
PY
check "replay finds a row changed behind the log" "$("$n" doctor --replay --db "$tmp/tampered.db" --project Tide | grep '^FAIL' | grep -o 'title is "Changed by hand" but the events give')" 'title is "Changed by hand" but the events give'
check "replay fault fails doctor" "$(code "$n" doctor --replay --db "$tmp/tampered.db")" 1
check "plain doctor does not see it" "$(code "$n" doctor --db "$tmp/tampered.db")" 0
# N5.9a: sources, conversations (their messages), spans and compositions
# rebuild from their events too. Each is changed by hand on its own.
tamper() { # db table "SET ..." expected-text
  cp "$1" "$tmp/material-tampered.db"
  python3 -I -c "import sqlite3,sys; c=sqlite3.connect(sys.argv[1]); n=c.execute(f'UPDATE {sys.argv[2]} {sys.argv[3]}').rowcount; c.commit(); print(n)" \
    "$tmp/material-tampered.db" "$2" "$3" >/dev/null
  "$n" doctor --replay --json --db "$tmp/material-tampered.db" 2>/dev/null \
    | python3 -I -c "import json,sys; f=[x for x in json.load(sys.stdin) if x['check']=='replay matches stored state'][0]; print(f['status'], sys.argv[1] in f.get('detail', ''))" "$4"
}
check "replay finds a source changed by hand" "$(tamper "$tmp/conv.db" sources "SET title = 'Edited by hand' WHERE number = 1" 'title is "Edited by hand"')" "fail True"
check "replay finds a message changed by hand" "$(tamper "$tmp/conv.db" messages "SET text = 'Edited by hand' WHERE position = 1 AND rowid = (SELECT min(rowid) FROM messages)" ': messages is ')" "fail True"
check "replay finds a span changed by hand" "$(tamper "$tmp/conv.db" source_spans "SET quote = 'Edited by hand' WHERE rowid = (SELECT min(rowid) FROM source_spans)" 'quote is "Edited by hand"')" "fail True"
check "replay finds a composition changed by hand" "$(tamper "$tmp/cmp.db" composition_items "SET note = 'Edited by hand' WHERE rowid = (SELECT min(rowid) FROM composition_items)" ': items is ')" "fail True"

# The demo project (N6.1, FR-DEMO-001..003): loads with one command, holds
# every kind of material the spec asks for, and keeps evidence apart from
# invention. check_demo.py does the content checks.
demo=(--db "$tmp/saffron.db" --project "The Saffron Table")
check "demo loads with one command" "$(bash "$here/examples/demo/load.sh" "$tmp/saffron.db" "$n" | sed -n 1p)" "loaded The Saffron Table into $tmp/saffron.db:"
check "demo refuses to load twice" "$(bash "$here/examples/demo/load.sh" "$tmp/saffron.db" "$n" >/dev/null 2>&1; echo $?)" 1
check "demo content" "$(python3 -I "$here/examples/demo/check_demo.py" "$n" "$tmp/saffron.db")" "demo ok: 19 artifacts, 4 sources"
check "demo passes doctor --replay" "$(code "$n" doctor --replay "${demo[@]}")" 0

# nabokov serve --read-only (N7.1): pages over the demo. --requests 11 makes
# it stop by itself; the database file must be the same afterwards.
before="$(cksum < "$tmp/saffron.db")"
"$n" serve --read-only --db "$tmp/saffron.db" --port 0 --requests 11 >"$tmp/serve.out" 2>"$tmp/serve.err" & spid=$!
for _ in $(seq 50); do grep -q '^serving' "$tmp/serve.out" && break; sleep 0.1; done
port="$(sed -n 's|^serving http://127.0.0.1:\([0-9]*\)/ (read-only)$|\1|p' "$tmp/serve.out")"
check "serve prints its address" "$([ -n "$port" ] && echo yes)" yes
# Every page fetched from this server is kept in pages.html too.
web() { curl -s --max-time 5 "$@" | tee -a "$tmp/pages.html"; }
first_ref="$("$n" list "${demo[@]}" | head -1 | cut -d' ' -f1)"
check "serve home links the project" "$(web "http://127.0.0.1:$port/" | grep -o 'href="/projects/The%20Saffron%20Table">The Saffron Table<')" \
  'href="/projects/The%20Saffron%20Table">The Saffron Table<'
check "serve project page lists the demo" "$(web "http://127.0.0.1:$port/projects/The%20Saffron%20Table" | grep -o '[0-9]* artifacts\.')" "19 artifacts."
check "serve artifact page" "$(web "http://127.0.0.1:$port/projects/The%20Saffron%20Table/artifacts/$first_ref" | grep -o "<h1>$first_ref ")" "<h1>$first_ref "
srch="$(web "http://127.0.0.1:$port/projects/The%20Saffron%20Table?q=Varga+Osei")"
check "serve search keeps the words" "$(echo "$srch" | grep -o 'value="Varga Osei"')" 'value="Varga Osei"'
check "serve search finds hits" "$(echo "$srch" | grep -c '<li><a href="/projects/The%20Saffron%20Table/artifacts/' | sed 's/^[1-9][0-9]*$/some/')" some
check "serve detail shows where it came from" "$(web "http://127.0.0.1:$port/projects/The%20Saffron%20Table/artifacts/NOT-000001" | grep -o '<h2>Where it came from</h2><ul><li><a href="/projects/The%20Saffron%20Table/sources/SRC-000001">SRC-000001 ')" \
  '<h2>Where it came from</h2><ul><li><a href="/projects/The%20Saffron%20Table/sources/SRC-000001">SRC-000001 '
check "serve filters, sorts and shows cards" "$(web "http://127.0.0.1:$port/projects/The%20Saffron%20Table?kind=research_note&sort=title&view=cards" | grep -o '[0-9]* of 19 artifacts\.\|<article class="card">' | sort | uniq -c | awk '{print $1}' | tr '\n' ' ')" \
  "$(n_notes=$("$n" list --kind research_note "${demo[@]}" | wc -l | tr -d ' '); echo "1 $n_notes ")"
check "serve lists the demo sources" "$(web "http://127.0.0.1:$port/projects/The%20Saffron%20Table/sources" | grep -o '<p>[0-9]* sources\.</p>')" "<p>4 sources.</p>"
check "serve shows an imported conversation" "$(web "http://127.0.0.1:$port/projects/The%20Saffron%20Table/sources/SRC-000004" | grep -o '<h2>Conversation</h2><section id="m1">')" '<h2>Conversation</h2><section id="m1">'
check "serve reads a composition in order" "$(web "http://127.0.0.1:$port/projects/The%20Saffron%20Table/compositions/CMP-000001" | grep -o '<section id="i[0-9]*">' | tr -d '\n')" \
  '<section id="i1"><section id="i2"><section id="i3">'
check "serve context inspector" "$(web "http://127.0.0.1:$port/projects/The%20Saffron%20Table/context?objective=Draft+the+dinner+scene&artifacts=HYP-000004" | grep -o '<td>asked for</td>\|<pre># Context package' | tr -d '\n')" \
  '<td>asked for</td><pre># Context package'
check "serve refuses POST" "$(web -o /dev/null -w '%{http_code}' -X POST -d x "http://127.0.0.1:$port/")" 405
wait "$spid"; check "serve stops after --requests" "$?" 0
web() { curl -s --max-time 5 "$@"; }
# FR-WEB-003, FR-WEB-004: the pages bring their own CSS from the program and
# load nothing else; the one script only fills a form from a selection, so
# reading works with JavaScript off.
check "pages load no outside script, style or font" \
  "$(grep -c '<script[^>]*src=\|<link[^>]*stylesheet\|@import\|url(' "$tmp/pages.html")" 0
check "every page carries its own style" \
  "$(grep -o '<html' "$tmp/pages.html" | wc -l | tr -d ' ') $(grep -o '</title><style>' "$tmp/pages.html" | wc -l | tr -d ' ')" \
  "$(grep -o '<html' "$tmp/pages.html" | wc -l | tr -d ' ') $(grep -o '<html' "$tmp/pages.html" | wc -l | tr -d ' ')"
check "serve leaves the database as it was" "$(cksum < "$tmp/saffron.db")" "$before"
check "serve says nothing on stderr" "$(cat "$tmp/serve.err")" ""
check "serve bad port is a usage error" "$(code "$n" serve --db "$tmp/saffron.db" --port 70000)" 2
check "serve without a database is a storage error" "$(code "$n" serve --db "$tmp/none.db" --port 0 --requests 1)" 3
check "serve creates no database" "$([ -e "$tmp/none.db" ] && echo made || echo none)" none
check "serve --read-only without a database is a storage error" "$(code "$n" serve --read-only --db "$tmp/none.db" --port 0 --requests 1)" 3

# nabokov serve without --read-only (N7.4, N7.5): the pages that write, on a
# copy of the demo. The printed address carries the key; curl keeps the
# cookie in a jar, as a browser would.
cp "$tmp/saffron.db" "$tmp/saffron-web.db"
"$n" serve --db "$tmp/saffron-web.db" --port 0 --requests 19 >"$tmp/serve-w.out" 2>"$tmp/serve-w.err" & spid=$!
for _ in $(seq 50); do grep -q '^serving' "$tmp/serve-w.out" && break; sleep 0.1; done
port="$(sed -n 's|^serving http://127.0.0.1:\([0-9]*\)/?key=[0-9a-f]\{64\} (open this address.*$|\1|p' "$tmp/serve-w.out")"
key="$(sed -n 's|^serving http://127.0.0.1:[0-9]*/?key=\([0-9a-f]*\) .*$|\1|p' "$tmp/serve-w.out")"
check "serve prints an address with a key" "$([ -n "$port" ] && [ ${#key} -eq 64 ] && echo yes)" yes
site="http://127.0.0.1:$port"
P="$site/projects/The%20Saffron%20Table"
status() { web -o /dev/null -w '%{http_code}' "$@"; }
check "serve refuses a wrong key" "$(status "$site/?key=0000")" 403
check "serve takes the key and sets a cookie" "$(status -c "$tmp/jar" "$site/?key=$key") $(grep -c "nabokov_key_$port" "$tmp/jar")" "303 1"
check "serve hides the forms without the cookie" "$(web "$P/sources/SRC-000004" | grep -o 'open the address that nabokov serve printed' | head -1)" \
  "open the address that nabokov serve printed"
check "serve shows the forms with the cookie" "$(web -b "$tmp/jar" "$P/sources/SRC-000004" | grep -o 'Make an artifact from part of this message' | wc -l | tr -d ' ')" 5
take=(--data-urlencode "key=$key" --data-urlencode message=4 --data-urlencode kind=idea --data-urlencode "title=He breaks his rule" --data-urlencode "quote=He breaks his own rule once")
check "serve refuses a change without the cookie" "$(status "${take[@]}" "$P/sources/SRC-000004/artifacts")" 403
check "serve refuses a change from another site" "$(status -b "$tmp/jar" -H "Origin: http://evil.example" "${take[@]}" "$P/sources/SRC-000004/artifacts")" 403
check "serve refuses another host name" "$(status -H "Host: evil.example:$port" "$P")" 403
check "serve makes an artifact from a selection" "$(web -b "$tmp/jar" -o /dev/null -w '%{http_code} %{redirect_url}' "${take[@]}" "$P/sources/SRC-000004/artifacts")" \
  "303 $P/artifacts/IDE-000020"
check "serve's new artifact keeps the quote and its span" "$(web -b "$tmp/jar" "$P/artifacts/IDE-000020" | grep -o '<p>He breaks his own rule once</p>\|<a href="/projects/The%20Saffron%20Table/sources/SRC-000004#m4">' | tr -d '\n')" \
  '<p>He breaks his own rule once</p><a href="/projects/The%20Saffron%20Table/sources/SRC-000004#m4">'
check "serve refuses a quote that is not in the message" "$(status -b "$tmp/jar" --data-urlencode "key=$key" --data-urlencode message=1 --data-urlencode kind=idea --data-urlencode title=X --data-urlencode "quote=not in it" "$P/sources/SRC-000004/artifacts")" 404
version="$(web -b "$tmp/jar" "$P/compositions/CMP-000001" | grep -o 'name="version" value="[0-9]*"' | head -1 | grep -o '[0-9]*')"
first="$(web -b "$tmp/jar" "$P/compositions/CMP-000001" | grep -o '<section id="i1"><h2>1\. [^<]*' | sed 's/.*<h2>1\. //')"
move=(--data-urlencode "key=$key" --data-urlencode "version=$version" --data-urlencode from=1 --data-urlencode to=2)
check "serve moves a composition item" "$(web -b "$tmp/jar" -o /dev/null -w '%{http_code} %{redirect_url}' "${move[@]}" "$P/compositions/CMP-000001/move")" \
  "303 $P/compositions/CMP-000001#i2"
check "serve refuses a move from an old page" "$(status -b "$tmp/jar" "${move[@]}" "$P/compositions/CMP-000001/move")" 409
aform=(--data-urlencode "key=$key" --data-urlencode kind=constraint --data-urlencode "text=Mira never cooks lamb" --data-urlencode "scope=the dinner")
check "serve adds an author model item" "$(web -b "$tmp/jar" -o /dev/null -w '%{http_code} %{redirect_url}' "${aform[@]}" "$P/author")" \
  "303 $P/author#AUT-000001"
check "serve shows the author model with its forms" "$(web -b "$tmp/jar" "$P/author" | grep -o 'Mira never cooks lamb\|<form method="post"' | sort | uniq -c | tr -s ' ' | tr '\n' ';')" \
  " 3 <form method=\"post\"; 2 Mira never cooks lamb;"
achange=(--data-urlencode "key=$key" --data-urlencode revision=1 --data-urlencode kind=constraint --data-urlencode "text=Mira cooks lamb once" --data-urlencode scope=)
check "serve changes an author model item" "$(status -b "$tmp/jar" "${achange[@]}" "$P/author/AUT-000001/change")" 303
check "serve refuses a change from an old author page" "$(status -b "$tmp/jar" "${achange[@]}" "$P/author/AUT-000001/change")" 409
check "serve refuses PUT" "$(status -X PUT "$site/")" 405
wait "$spid"; check "serve with a key stops after --requests" "$?" 0
check "serve with a key says nothing on stderr" "$(cat "$tmp/serve-w.err")" ""
check "the moved item is second" "$("$n" composition show CMP-000001 --db "$tmp/saffron-web.db" --project "The Saffron Table" | grep -c "^ *2\. .*$first" | sed 's/^[1-9]$/yes/')" yes
check "the new artifact has its span" "$("$n" get IDE-000020 --db "$tmp/saffron-web.db" --project "The Saffron Table" | grep -c 'SRC-000004')" 1
check "the author item changed" "$("$n" author get AUT-000001 --db "$tmp/saffron-web.db" --project "The Saffron Table" | grep -c 'Mira cooks lamb once')" 1
check "serve's changes pass doctor --replay" "$(code "$n" doctor --replay --db "$tmp/saffron-web.db")" 0
cp "$tmp/saffron.db" "$tmp/saffron-bad.db"
"$n" --db "$tmp/saffron-bad.db" --project "The Saffron Table" add --kind scene_draft --title "Made up" --content "An invented scene." --epistemic supported >/dev/null
check "demo check catches invention marked supported" "$(python3 -I "$here/examples/demo/check_demo.py" "$n" "$tmp/saffron-bad.db" | sort)" \
  "FAIL demo SCN-000020: invention marked supported
FAIL demo SCN-000020: supported but cites no source"
check "demo search finds the lamb" "$("$n" search lamb "${demo[@]}" | grep '^[A-Z]' | cut -d' ' -f1)" "SCN-000018"
check "demo history keeps the drafts" "$("$n" history 16 "${demo[@]}" | grep -c '^rev ')" 3
check "demo context leaves out the rejected draft" "$("$n" context build --objective "Write the dinner scene" --from 16 "${demo[@]}" | grep 'SCN-000017')" \
  '- SCN-000017 "Alternative: the dinner never happens": rejected'
check "demo exports" "$("$n" export "$tmp/saffron-export" "${demo[@]}" | grep -o '19 artifacts')" "19 artifacts"

# The MCP server (M2). Raw JSON-RPC lines first, then a real client: the
# official MCP Python SDK, when it is installed (mcp_check.py prints `skip`
# without it).
mcp_out="$(printf '%s\n' '{"jsonrpc":"2.0","id":1,"method":"ping"}' 'not json' \
  '{"jsonrpc":"2.0","id":2,"method":"no/such"}' '{"jsonrpc":"2.0","method":"notifications/initialized"}' \
  | "$n" mcp --db "$NABOKOV_DB" 2>/dev/null)"
check "mcp answers ping" "$(echo "$mcp_out" | sed -n 1p)" '{"jsonrpc":"2.0","id":1,"result":{}}'
check "mcp parse error" "$(echo "$mcp_out" | sed -n 2p | grep -o '"code":-32700')" '"code":-32700'
check "mcp unknown method" "$(echo "$mcp_out" | sed -n 3p | grep -o '"code":-32601')" '"code":-32601'
check "mcp never answers a notification" "$(echo "$mcp_out" | wc -l | tr -d ' ')" 3
# FR-EVT-009 (N15.3): the same tool call sent twice with one idempotency key
# leaves one set of events and gets the first answer back.
keys_db="$tmp/keys.db"; "$n" init --db "$keys_db" >/dev/null
call() { echo "{\"jsonrpc\":\"2.0\",\"id\":$1,\"method\":\"tools/call\",\"params\":{\"name\":\"artifact_create\",\"arguments\":$2}}"; }
keys_out="$(printf '%s\n' \
  "$(call 1 '{"project":"My novel","kind":"idea","title":"Rain","content":"It rained all week.","idempotency_key":"k-1"}')" \
  "$(call 2 '{"idempotency_key":"k-1","content":"It rained all week.","title":"Rain","kind":"idea","project":"My novel"}')" \
  "$(call 3 '{"project":"My novel","kind":"idea","title":"Snow","content":"It snowed.","idempotency_key":"k-1"}')" \
  "$(call 4 '{"project":"My novel","kind":"idea","title":"Rain","content":"x","idempotency_key":""}')" \
  | "$n" mcp --db "$keys_db" 2>/dev/null)"
check "a repeated key gets the first answer" \
  "$(echo "$keys_out" | sed -n '1,2p' | sed -E 's/^\{"jsonrpc":"2.0","id":[0-9]+,//' | uniq | wc -l | tr -d ' ')" 1
check "a repeated key leaves one set of events" "$(python3 -I -c '
import sqlite3, sys
d = sqlite3.connect(sys.argv[1])
print(d.execute("SELECT count(*) FROM artifacts").fetchone()[0], d.execute("SELECT count(*) FROM domain_events WHERE event_type LIKE ?", ("Artifact%",)).fetchone()[0], d.execute("SELECT count(*) FROM command_keys").fetchone()[0])' "$keys_db")" "1 1 1"
check "a key used for other arguments is refused" "$(echo "$keys_out" | sed -n 3p | grep -o 'already used for another artifact_create call with different arguments')" \
  "already used for another artifact_create call with different arguments"
check "an empty key is refused" "$(echo "$keys_out" | sed -n 4p | grep -o '"code":-32602')" '"code":-32602'
# NFR-019 (N15.15): the server logs JSON lines on stderr, one per tool call
# with the correlation id its events carry, and never the story's text.
log_db="$tmp/log.db"; "$n" init --db "$log_db" >/dev/null
call 1 '{"project":"My novel","kind":"idea","title":"LOGSENTINEL title","content":"LOGSENTINEL content","idempotency_key":"LOGSENTINEL-key"}' \
  | "$n" mcp --db "$log_db" >/dev/null 2>"$tmp/log.err"
check "mcp logs are JSON lines" "$(python3 -I -c '
import json, sys
lines = open(sys.argv[1]).read().splitlines()
print(len(lines), all(set(("time", "level", "msg")) <= set(json.loads(l)) for l in lines))' "$tmp/log.err")" "3 True"
check "a tool call's log line carries its events' correlation id" "$(python3 -I -c '
import json, sqlite3, sys
line = [json.loads(l) for l in open(sys.argv[1]) if "tool call" in l][0]
ids = {r[0] for r in sqlite3.connect(sys.argv[2]).execute("SELECT correlation_id FROM domain_events WHERE event_type LIKE ?", ("Artifact%",))}
print(line["tool"], line["outcome"], ids == {line["correlation_id"]})' "$tmp/log.err" "$log_db")" "artifact_create ok True"
check "the log holds no arguments or story text" "$(grep -c LOGSENTINEL "$tmp/log.err")" 0
if command -v python3 >/dev/null; then
  mcp_db="$NABOKOV_DB.mcp"
  # A crash in the script fails the run with a line that says so (NFR-013).
  out="$(python3 -I "$here/examples/mcp_check.py" "$n" "$mcp_db" 2>"$mcp_db.err")" \
    || { fail=1; out="$out
FAIL mcp_check.py stopped: $(tail -1 "$mcp_db.err")"; }
  echo "$out"
  # FR-MCP-008: changes made over MCP are recorded as the client, an agent
  # (the privacy setting and the autonomy levels mcp_check.py changes on
  # the command line are the author's).
  case "$out" in
    skip*) ;;
    *) check "mcp changes are the client's, as an agent" \
         "$("$n" events --project Lighthouse --db "$mcp_db" | awk '$4 != "PrivacyPermissionChanged" && $4 != "AutonomyLevelChanged" {print $3}' | sort -u)" "agent:mcp"
       check "mcp a refused approval is logged" \
         "$("$n" events --project Lighthouse --db "$mcp_db" | awk '$3 == "agent:mcp" && $4 == "CanonChangeRefused"' | wc -l | tr -d ' ')" 1 ;;
  esac
  # FR-MCP-007: every tool refuses calls that break its own schema with -32602.
  errors_out="$(python3 -I "$here/examples/mcp_errors_check.py" "$n" 2>&1)" || fail=1
  echo "$errors_out"
  # NFR-010: the tool reference in the book is made from a live run, so it
  # cannot drift from the server. Regenerate it with mcp_tool_docs.py.
  page="$here/../../docs/src/nabokov/mcp-tools.md"
  check "mcp tool reference matches the server" \
    "$(python3 -I "$here/examples/mcp_tool_docs.py" "$n" 2>&1 | diff -q - "$page" >/dev/null && echo same || echo differs)" same
fi

# FR-ENT-001 to FR-ENT-004: entities with other names, real and fictional
# kept apart, tags promoted with every tagged artifact attached.
ent=(--db "$tmp/ent.db" --project Codex)
"$n" init --db "$tmp/ent.db" >/dev/null; "$n" project create Codex --db "$tmp/ent.db" >/dev/null
"$n" add --kind idea --title "At the station" --content "She waits." --tag character:Ilse --tag place:Casa-Alvor "${ent[@]}" >/dev/null
"$n" add --kind idea --title "Leaving" --content "She goes." --tag character:Ilse "${ent[@]}" >/dev/null
"$n" add --kind idea --title "Bruno" --content "He stays." --tag character:Bruno "${ent[@]}" >/dev/null
check "promote a character tag" "$("$n" entity promote character:Ilse "${ent[@]}")" "CHR-000001 Ilse: attached 2 artifacts with the tag character:Ilse"
check "promoted artifacts listed with how" "$("$n" entity get CHR-000001 "${ent[@]}" | grep -c '(tag:character:Ilse)')" 2
check "the tags stay after promotion" "$("$n" list --tag character:Ilse "${ent[@]}" | wc -l | tr -d ' ')" 2
check "promoting the same name again is refused" "$(code "$n" entity promote character:Ilse "${ent[@]}")" 1
check "a place needs its reality" "$(code "$n" entity promote place:Casa-Alvor "${ent[@]}")" 2
check "promote a place, tag value kept as alias" "$("$n" entity promote place:Casa-Alvor --reality fictional "${ent[@]}" >/dev/null; "$n" entity get LOC-000002 "${ent[@]}" | sed -n 2p)" "also: Casa-Alvor (alias)"
check "promote into an existing entity" "$("$n" entity promote character:Bruno --into CHR-000001 "${ent[@]}")" "CHR-000001 Ilse: attached 1 artifact with the tag character:Bruno"
check "--into with --kind is bad usage" "$(code "$n" entity promote character:Bruno --into 1 --kind person "${ent[@]}")" 2
check "add a real person with other names" "$("$n" entity add --kind person --name "Ilse  Weber" --reality real --alias "I. Weber" --historical "Ilse Kaufmann" --external-id Q12345 "${ent[@]}" | head -1)" "PER-000003  person  real  Ilse Weber"
check "a fictional entity based on a real one" "$("$n" entity add --kind character --name "Ilse W." --reality fictional --based-on PER-000003 "${ent[@]}" | grep '^based on')" "based on: PER-000003 Ilse Weber (real)"
check "a real entity is not based on another" "$(code "$n" entity add --kind person --name X --reality real --based-on 3 "${ent[@]}")" 2
check "entity add without --reality is bad usage" "$(code "$n" entity add --kind person --name X "${ent[@]}")" 2
check "entities are never merged" "$(code "$n" entity merge 3 4 "${ent[@]}")" 1
check "search finds a historical name" "$("$n" entity search kaufmann "${ent[@]}")" "PER-000003  person  real  Ilse Weber  (as Ilse Kaufmann)"
check "search finds an external id" "$("$n" entity search q12345 "${ent[@]}" | cut -c1-10)" "PER-000003"
check "search finds a promoted tag value" "$("$n" entity search casa-alvor "${ent[@]}" | cut -c1-10)" "LOC-000002"
check "list by kind" "$("$n" entity list --kind character "${ent[@]}" | cut -c1-10 | tr '\n' ' ')" "CHR-000001 CHR-000004 "
check "remove and add other names" "$("$n" entity names PER-3 --remove "i. weber" --alias "Ilse W." "${ent[@]}" | grep -c '^also:')" 3
check "removing a name it lacks is refused" "$(code "$n" entity names 3 --remove nobody "${ent[@]}")" 1
check "mention by hand" "$("$n" entity mention CHR-000004 3 "${ent[@]}")" "IDE-000003 now mentions CHR-000004 Ilse W."
check "mention twice is refused" "$(code "$n" entity mention 4 3 "${ent[@]}")" 1
check "unmention" "$("$n" entity unmention 4 3 "${ent[@]}")" "IDE-000003 no longer mentions CHR-000004 Ilse W."
check "entity events" "$("$n" events "${ent[@]}" | awk '$4 ~ /^Entity/ {print $4}' | sort | uniq -c | awk '{print $2"="$1}' | tr '\n' ' ')" "EntityCreated=4 EntityMentioned=5 EntityNamesChanged=1 EntityUnmentioned=1 "
check "doctor checks entities" "$("$n" doctor --db "$tmp/ent.db" | grep -c '^ok    \(entity numbers\|entities match\|mentions match\)')" 3
"$n" export "$tmp/exp-ent" "${ent[@]}" >/dev/null
check "export has every entity" "$(wc -l < "$tmp/exp-ent/entities.jsonl" | tr -d ' ')" 4
check "export keeps promoted mentions" "$(python3 -I -c 'import json,sys; e=json.loads(open(sys.argv[1]).readline()); print(e["alias"], [m["artifact"] + " " + m["via"] for m in e["mentions"]])' "$tmp/exp-ent/entities.jsonl")" \
  "CHR-000001 ['IDE-000001 tag:character:Ilse', 'IDE-000002 tag:character:Ilse', 'IDE-000003 tag:character:Bruno']"
check "export keeps other names in order" "$(python3 -I -c 'import json,sys; e=[json.loads(l) for l in open(sys.argv[1])][2]; print([n["kind"] + ":" + n["value"] for n in e["names"]])' "$tmp/exp-ent/entities.jsonl")" \
  "['historical:Ilse Kaufmann', 'external_id:Q12345', 'alias:Ilse W.']"
cp "$tmp/ent.db" "$tmp/ent-broken.db"
python3 -I -c "import sqlite3,sys; c=sqlite3.connect(sys.argv[1]); c.execute('DELETE FROM entity_mentions WHERE rowid = (SELECT min(rowid) FROM entity_mentions)'); c.commit()" "$tmp/ent-broken.db"
check "doctor finds a lost mention" "$("$n" doctor --db "$tmp/ent-broken.db" | grep '^FAIL')" "FAIL  mentions match events: 1 mentions that differ from the last EntityMentioned or EntityUnmentioned event"

# FR-ENT-005, FR-ENT-006: relationships between entities, in worlds, with
# time, status, evidence and revisions. The spec 14.2 example itself is
# stored and read back in apps/nabokov/test/relationship_store_test.gleam.
"$n" source add --type book --title "Station records" "${ent[@]}" >/dev/null
cat > "$tmp/rel.yaml" <<'YAML'
# two relationships in the spec's shape
subject: CHR-000004
predicate: knows
object: CHR-000001
world: fictional
valid_from: 2017
status: hypothetical
evidence:
  - SRC-000001
  - IDE-000002
---
subject: CHR-000001
predicate: admires
object: CHR-000004
YAML
check "import relationships from YAML" "$("$n" relation import "$tmp/rel.yaml" "${ent[@]}" | head -1)" "recorded 2 relationships"
check "a relationship reads back as written" "$("$n" relation get REL-000001 --yaml "${ent[@]}")" "$(sed -n 2,10p "$tmp/rel.yaml")"
check "one-way: A admires B says nothing about B" "$("$n" relation get REL-000002 --json "${ent[@]}" | python3 -I -c 'import json,sys; r=json.load(sys.stdin); print(r["subject_entity"]["alias"], r["predicate"], r["object_entity"]["alias"], r["direction"])')" \
  "CHR-000001 admires CHR-000004 one_way"
check "a belief that the fiction may contradict" "$("$n" relation add CHR-000004 "is trustworthy to" CHR-000001 --world belief:CHR-000001 --status contested "${ent[@]}" | head -1)" \
  "REL-000003  CHR-000004 Ilse W. is_trustworthy_to CHR-000001 Ilse  [belief:CHR-000001, contested]"
check "only a character or person believes" "$(code "$n" relation add 1 knows 4 --world belief:LOC-000002 "${ent[@]}")" 2
check "a real-world relationship needs real entities" "$(code "$n" relation add 1 met 3 --world real "${ent[@]}")" 2
check "the default world follows the entities" "$("$n" relation add PER-000003 "wrote to" PER-000003 "${ent[@]}" | head -1 | grep -o '\[[a-z, ]*\]')" "[real, unverified]"
check "mutual with itself is refused" "$(code "$n" relation add 3 knows 3 --mutual "${ent[@]}")" 2
check "an end before the start is refused" "$(code "$n" relation add 1 knows 4 --from 2019 --to 2018 "${ent[@]}")" 2
check "confidence is a whole percent" "$(code "$n" relation add 1 knows 4 --confidence 120 "${ent[@]}")" 2
check "change makes a revision" "$("$n" relation change 1 --status supported --to "before 2020" --add-evidence IDE-000001 --confidence 80% "${ent[@]}" | grep -c '^revision 2\|^confidence: 80%\|^  IDE-000001')" 3
check "a change that changes nothing is refused" "$(code "$n" relation change 1 --status supported "${ent[@]}")" 1
check "time-bound: holds in 2018, not in 2021" "$("$n" relation list --at 2018 --entity 4 "${ent[@]}" | cut -c1-10 | tr '\n' ' ')/$("$n" relation list --at 2021 --entity 4 "${ent[@]}" | cut -c1-10 | tr '\n' ' ')" \
  "REL-000001 REL-000002 REL-000003 /REL-000002 REL-000003 "
check "supersede keeps the old one readable" "$("$n" relation add 1 envies 4 --supersedes REL-000002 "${ent[@]}" >/dev/null; "$n" relation get 2 "${ent[@]}" | head -1 | grep -o 'superseded by REL-[0-9]*')" "superseded by REL-000005"
check "superseded ones are listed only with --all" "$("$n" relation list "${ent[@]}" | grep -c REL-000002)/$("$n" relation list --all "${ent[@]}" | grep -c '^REL-000002')" "0/1"
check "a superseded relationship does not change" "$(code "$n" relation change 2 --status contested "${ent[@]}")" 1
check "relationships are not deleted" "$(code "$n" relation delete 1 "${ent[@]}")" 1
check "an unknown YAML key is refused" "$(printf 'subject: 1\nmood: grey\n' | code "$n" relation import - "${ent[@]}")" 2
check "a file with one bad relationship saves none" "$(printf 'subject: 1\npredicate: knows\nobject: 4\n---\nsubject: 1\npredicate: knows\nobject: 99\n' | code "$n" relation import - "${ent[@]}")/$("$n" relation list --all "${ent[@]}" | wc -l | tr -d ' ')" "1/5"
check "the entity page lists its relationships" "$("$n" entity get CHR-000004 "${ent[@]}" | grep -c '^  REL-')" 3
check "relationship events" "$("$n" events "${ent[@]}" | awk '$4 ~ /^Relationship/ {print $4}' | sort | uniq -c | awk '{print $2"="$1}' | tr '\n' ' ')" "RelationshipChanged=1 RelationshipRecorded=5 RelationshipSuperseded=1 "
"$n" export "$tmp/exp-rel" "${ent[@]}" >/dev/null
check "export has every relationship" "$(wc -l < "$tmp/exp-rel/relationships.jsonl" | tr -d ' ')" 5
check "export keeps evidence and replacement" "$(python3 -I -c 'import json,sys; r=[json.loads(l) for l in open(sys.argv[1])]; print(r[0]["subject"], r[0]["predicate"], r[0]["object"], [e["alias"] for e in r[0]["evidence"]], r[1]["superseded_by"])' "$tmp/exp-rel/relationships.jsonl")" \
  "CHR-000004 knows CHR-000001 ['SRC-000001', 'IDE-000002', 'IDE-000001'] REL-000005"
check "doctor checks relationships" "$("$n" doctor --db "$tmp/ent.db" | grep -c '^ok    \(relationship numbers\|relationships match\)')" 2
cp "$tmp/ent.db" "$tmp/rel-broken.db"
python3 -I -c "import sqlite3,sys; c=sqlite3.connect(sys.argv[1]); c.execute('UPDATE relationships SET revision = 7 WHERE number = 1'); c.commit()" "$tmp/rel-broken.db"
check "doctor finds a relationship changed outside its events" "$("$n" doctor --db "$tmp/rel-broken.db" | grep '^FAIL' | cut -c1-60)" "FAIL  relationships match events: 1 relationships without th"

# FR-STM-001, FR-STM-002: statements with a subject, a predicate, an object
# or a value, a world, a time, a status and evidence for and against.
check "a statement with an entity object" "$("$n" statement add CHR-000004 "is loyal to" CHR-000001 --status fictionally_established "${ent[@]}" | head -1)" \
  "STM-000001  CHR-000004 Ilse W. is_loyal_to CHR-000001 Ilse  [fictional, fictionally_established]"
check "true in the fiction, false in a belief: two statements" "$("$n" statement add CHR-000004 "is loyal to" CHR-000001 --not --world belief:CHR-000001 "${ent[@]}" | head -1)" \
  "STM-000002  CHR-000004 Ilse W. NOT is_loyal_to CHR-000001 Ilse  [belief:CHR-000001, unverified]"
check "a statement with a value and evidence both ways" "$("$n" statement add PER-000003 "lived in" --value "a harbour   house" --from 1990 --to 2000 --supports SRC-000001 --contradicts IDE-000002 --confidence 70 "${ent[@]}" | sed -n '1p;3,5p' | tr '\n' '|')" \
  'STM-000003  PER-000003 Ilse Weber lived_in "a harbour house"  [real, unverified]  1990..2000|evidence:|  supports SRC-000001|  contradicts IDE-000002|'
check "an object and a value is bad usage" "$(code "$n" statement add 1 knows 4 --value x "${ent[@]}")" 2
check "neither object nor value is bad usage" "$(code "$n" statement add 1 knows "${ent[@]}")" 2
check "a real-world statement needs real entities" "$(code "$n" statement add 1 is --value brave --world real "${ent[@]}")" 2
check "only a character or person believes" "$(code "$n" statement add 1 is --value brave --world belief:LOC-000002 "${ent[@]}")" 2
check "the same evidence for and against is refused" "$(code "$n" statement add 3 born_in --value 1950 --supports IDE-000001 --contradicts IDE-000001 "${ent[@]}")" 2
check "evidence moves from against to for" "$("$n" statement change 3 --remove-evidence IDE-000002 --supports IDE-000002 --status supported "${ent[@]}" | grep -c '^revision 2\|^  supports IDE-000002')" 2
check "a change that changes nothing is refused" "$(code "$n" statement change 3 --status supported "${ent[@]}")" 1
check "time-bound: holds in 1995, not in 2005" "$("$n" statement list --at 1995 --entity PER-3 "${ent[@]}" | cut -c1-10)/$("$n" statement list --at 2005 --entity PER-3 "${ent[@]}" | wc -l | tr -d ' ')" "STM-000003/0"
check "list by world" "$("$n" statement list --world belief:CHR-000001 "${ent[@]}" | cut -c1-10)" "STM-000002"
check "search in values, any case" "$("$n" statement search HARBOUR "${ent[@]}" | cut -c1-10)" "STM-000003"
check "search in predicates" "$("$n" statement search "loyal to" "${ent[@]}" | cut -c1-10 | tr '\n' ' ')" "STM-000001 STM-000002 "
check "supersede keeps the old one readable" "$("$n" statement add PER-3 lived_in --value "a lighthouse" --supersedes STM-000003 "${ent[@]}" >/dev/null; "$n" statement get 3 "${ent[@]}" | head -1 | grep -o 'superseded by STM-[0-9]*')" "superseded by STM-000004"
check "superseded ones are listed only with --all" "$("$n" statement list "${ent[@]}" | grep -c STM-000003)/$("$n" statement list --all "${ent[@]}" | grep -c '^STM-000003')" "0/1"
check "a superseded statement does not change" "$(code "$n" statement change 3 --status contested "${ent[@]}")" 1
check "statements are not deleted" "$(code "$n" statement delete 1 "${ent[@]}")" 1
check "the entity page lists its statements" "$("$n" entity get CHR-000001 "${ent[@]}" | grep -c '^  STM-')" 2
check "statement events" "$("$n" events "${ent[@]}" | awk '$4 ~ /^Statement/ {print $4}' | sort | uniq -c | awk '{print $2"="$1}' | tr '\n' ' ')" "StatementAsserted=4 StatementChanged=1 StatementSuperseded=1 "
"$n" export "$tmp/exp-stm" "${ent[@]}" >/dev/null
check "export has every statement" "$(wc -l < "$tmp/exp-stm/statements.jsonl" | tr -d ' ')" 4
check "export keeps negation, value, evidence and replacement" "$(python3 -I -c 'import json,sys; r=[json.loads(l) for l in open(sys.argv[1])]; print(r[1]["negated"], r[2]["value"], [e["stance"] + " " + e["alias"] for e in r[2]["evidence"]], r[2]["superseded_by"])' "$tmp/exp-stm/statements.jsonl")" \
  "True a harbour house ['supports SRC-000001', 'supports IDE-000002'] STM-000004"
check "doctor checks statements" "$("$n" doctor --db "$tmp/ent.db" | grep -c '^ok    \(statement numbers\|statements match\)')" 2
cp "$tmp/ent.db" "$tmp/stm-broken.db"
python3 -I -c "import sqlite3,sys; c=sqlite3.connect(sys.argv[1]); c.execute('UPDATE statements SET superseded_by = NULL WHERE number = 3'); c.commit()" "$tmp/stm-broken.db"
check "doctor finds a replacement lost outside the events" "$("$n" doctor --db "$tmp/stm-broken.db" | grep '^FAIL' | cut -c1-60)" "FAIL  statements match events: 1 statements without their St"
# Timeline (N8.5, spec 31.6): dated artifacts and the periods of current
# relationships and statements. REL-000001 runs 2017..<2020; the 1990..2000
# statement was superseded, so it is left out.
"$n" add --kind idea --title "Ilse arrives" --content "x" --date fictional:2016 "${ent[@]}" >/dev/null
"$n" add --kind research_note --title "Lamps automated" --content "x" --date historical:1990..1995 "${ent[@]}" >/dev/null
"$n" entity mention CHR-000001 "$("$n" list --kind idea "${ent[@]}" | grep 'Ilse arrives' | cut -c1-10)" "${ent[@]}" >/dev/null
check "timeline in time order" "$("$n" timeline "${ent[@]}" | awk '{print $1}' | tr '\n' ' ')" "1990..1995 2016 2017..<2020 "
check "timeline of one world" "$("$n" timeline --world real "${ent[@]}" | grep -o 'Lamps automated')" "Lamps automated"
check "timeline of one character" "$("$n" timeline --entity CHR-000001 "${ent[@]}" | wc -l | tr -d ' ')" 2
check "timeline of an empty world" "$("$n" timeline --world reader "${ent[@]}")" "nothing dated yet"
check "timeline needs a known world" "$(code "$n" timeline --world mars "${ent[@]}")" 2
check "timeline needs a known entity" "$(code "$n" timeline --entity CHR-000099 "${ent[@]}")" 1
# Replay of the codex (N5.9a, FR-EVT-005): entities, relationships and
# statements rebuild from their events; a row changed by hand is named.
check "replay rebuilds the codex" "$("$n" doctor --replay --db "$tmp/ent.db" | grep '^ok    replay matches' | grep -o '[0-9]* entities, [0-9]* relationships, [0-9]* statements')" \
  "$(python3 -I -c "import sqlite3,sys; c=sqlite3.connect(sys.argv[1]); print('%d entities, %d relationships, %d statements' % tuple(c.execute(f'SELECT count(*) FROM {t}').fetchone()[0] for t in ('entities','relationships','statements')))" "$tmp/ent.db")"
cp "$tmp/ent.db" "$tmp/codex-tampered.db"
python3 -I - "$tmp/codex-tampered.db" <<'PY'
import sqlite3, sys
db = sqlite3.connect(sys.argv[1])
db.execute("UPDATE entities SET notes = 'Edited by hand' WHERE number = 1")
db.execute("UPDATE relationships SET context = 'Edited by hand' WHERE number = 1")
db.execute("UPDATE statements SET status = 'author_confirmed' WHERE number = 1")
db.commit()
PY
codex_fault="$("$n" doctor --replay --db "$tmp/codex-tampered.db" | grep '^FAIL  replay')"
check "replay finds an entity changed by hand" "$(echo "$codex_fault" | grep -o ': notes is "Edited by hand" but the events give' | head -1)" ': notes is "Edited by hand" but the events give'
check "replay finds a relationship changed by hand" "$(echo "$codex_fault" | grep -o 'REL-000001: context is "Edited by hand"')" 'REL-000001: context is "Edited by hand"'
check "replay finds a statement changed by hand" "$(echo "$codex_fault" | grep -o 'STM-000001: status is "author_confirmed"')" 'STM-000001: status is "author_confirmed"'
check "the plain doctor misses those edits" "$(code "$n" doctor --db "$tmp/codex-tampered.db")" 0

# FR-AUT-001, FR-AUT-002: the author's confirmed preferences, intentions
# and constraints, kept apart from anything an agent infers.
aut=(--db "$tmp/aut.db" --project Tide)
"$n" init --db "$tmp/aut.db" >/dev/null; "$n" project create Tide --db "$tmp/aut.db" >/dev/null
check "record a preference" "$("$n" author add --kind preference --text "Short chapters, under ten pages" "${aut[@]}")" \
  "AUT-000001  preference           Short chapters, under ten pages"
check "record a constraint with a scope" "$("$n" author add --kind constraint --text "No one survives the ferry" --scope "part two" "${aut[@]}")" \
  "AUT-000002  constraint           (part two)  No one survives the ferry"
"$n" author add --kind current_intention --text "Finish the harbour chapters this month" "${aut[@]}" >/dev/null
check "an unknown kind is bad usage" "$(code "$n" author add --kind wish --text x "${aut[@]}")" 2
check "text is needed" "$(code "$n" author add --kind preference "${aut[@]}")" 2
check "an agent cannot record one" "$(code "$n" author add --kind preference --text "More dialogue" --as agent:researcher "${aut[@]}")" 1
check "an agent cannot change one" "$(code "$n" author change 1 --text "Long chapters" --as agent:researcher "${aut[@]}")" 1
check "change the text" "$("$n" author change 1 --text "Short chapters, under eight pages" "${aut[@]}" | head -1)" \
  "AUT-000001  preference           Short chapters, under eight pages"
check "list by kind" "$("$n" author list --kind constraint "${aut[@]}" | cut -c1-10)" "AUT-000002"
check "remove keeps the item" "$("$n" author remove 3 --reason "done early" "${aut[@]}")" "removed AUT-000003; it stays readable with author list --all"
check "remove keeps the reason" "$("$n" author list --all "${aut[@]}" | grep -o '\[removed: done early\]')" "[removed: done early]"
check "removing twice is refused" "$(code "$n" author remove 3 --reason again "${aut[@]}")" 1
check "a change that changes nothing is refused" "$(code "$n" author change 2 --scope "part two" "${aut[@]}")" 1
check "removed ones are listed only with --all" "$("$n" author list "${aut[@]}" | wc -l | tr -d ' ')/$("$n" author list --all "${aut[@]}" | wc -l | tr -d ' ')" "2/3"
check "a removed one does not change" "$(code "$n" author change 3 --text again "${aut[@]}")" 1
check "author events" "$("$n" events "${aut[@]}" | awk '$4 ~ /^AuthorItem/ {print $4}' | sort | uniq -c | awk '{print $2"="$1}' | tr '\n' ' ')" "AuthorItemChanged=1 AuthorItemRecorded=3 AuthorItemRemoved=1 "
check "doctor checks author items" "$("$n" doctor --db "$tmp/aut.db" | grep -c '^ok    author item')" 2
check "replay rebuilds author items" "$("$n" doctor --replay --db "$tmp/aut.db" | grep -o '3 author items')" "3 author items"
cp "$tmp/aut.db" "$tmp/aut-tampered.db"
python3 -I -c "import sqlite3,sys; c=sqlite3.connect(sys.argv[1]); c.execute(\"UPDATE author_items SET text = 'Edited by hand' WHERE number = 2\"); c.commit()" "$tmp/aut-tampered.db"
check "replay finds an author item changed by hand" "$("$n" doctor --replay --db "$tmp/aut-tampered.db" | grep '^FAIL  replay' | grep -o 'AUT-000002: text is "Edited by hand"')" 'AUT-000002: text is "Edited by hand"'
"$n" export "$tmp/exp-aut" "${aut[@]}" >/dev/null
check "export has every author item, removed too" "$(python3 -I -c 'import json,sys; r=[json.loads(l) for l in open(sys.argv[1])]; print(len(r), r[0]["alias"], r[0]["revision"], r[2]["removed"])' "$tmp/exp-aut/author.jsonl")" \
  "3 AUT-000001 2 done early"

# FR-AUT-005: private material is kept from AI tools unless the author
# allows it, with a reason; the MCP side is checked in mcp_check.py.
"$n" add --kind autobiographical_memory --title "The kitchen in winter" --content "A synthetic memory." "${aut[@]}" >/dev/null
"$n" add --kind idea --title "Ferry plan" --content "x" --tag privacy:private "${aut[@]}" >/dev/null
check "private by default" "$("$n" privacy "${aut[@]}")" "private material is kept from AI tools in Tide (2 private items)"
# FR-CLI-003
check "privacy --json" "$("$n" privacy --json "${aut[@]}")" '{"project":"Tide","agents_may_read_private":false,"private_items":2}'
check "allowing needs a reason" "$(code "$n" privacy allow-agents "${aut[@]}")" 2
check "an agent cannot allow itself" "$(code "$n" privacy allow-agents --reason please --as agent:helper "${aut[@]}")" 1
check "an agent's context package cannot include private items" "$(code "$n" context build --objective x --include-private --as agent:helper "${aut[@]}")" 1
check "the author's own package can" "$(code "$n" context build --objective x --include-private "${aut[@]}")" 0
check "the author allows it" "$("$n" privacy allow-agents --reason "for the memoir chapter" "${aut[@]}")" "AI tools may read private material in Tide"
check "allowing twice is refused" "$(code "$n" privacy allow-agents --reason again "${aut[@]}")" 1
check "then an agent's package can" "$(code "$n" context build --objective x --include-private --as agent:helper "${aut[@]}")" 0
check "the author keeps it private again" "$("$n" privacy keep-private --reason "chapter done" "${aut[@]}")" "private material is kept from AI tools in Tide"
check "each change is an event with its reason" "$("$n" events --json "${aut[@]}" | python3 -I -c 'import json,sys; print([(e["actor"], e["payload"]["agents_may_read_private"], e["payload"]["reason"]) for e in json.load(sys.stdin) if e["type"] == "PrivacyPermissionChanged"])')" \
  "[('author', True, 'for the memoir chapter'), ('author', False, 'chapter done')]"

# The act model's catalog (N10.1, FR-ACT-001): no database needed.
check "the catalog lists the 23 actions of spec 18.2" "$("$n" action list | tail -1)" "23 of 23 actions"
check "the catalog says which actions need a model" "$("$n" action list --status not_built | sed '$d' | awk '{print $1}' | tr '\n' ' ')" \
  "condense expand research verify generate_variant "
check "only the author promotes to canon" "$("$n" action show promote_to_canon | grep '^authorization')" \
  "authorization: author_only (an agent may not run it alone)"
check "an action names how it runs today" "$("$n" action show link | tail -1)" "runs today through: nabokov link; MCP artifact_link"
check "an unknown action is a usage error" "$(code "$n" action show teleport)" 2
check "a bad status is a usage error" "$(code "$n" action list --status done)" 2
check "the book's catalog table matches the binary" "$(python3 -I "$here/examples/actions_doc.py" "$n" "$here/../../docs/src/nabokov/actions.md" --check)" \
  "ok: the catalog table matches the binary"

# Proposals and the inbox (N10.2, FR-ACT-002, FR-DEL-001).
prp=(--db "$tmp/prp.db" --project Tide)
"$n" init --db "$tmp/prp.db" >/dev/null; "$n" project create Tide --db "$tmp/prp.db" >/dev/null
"$n" add --kind idea --title "Ferry" --content "The ferry leaves at dawn." "${prp[@]}" >/dev/null
"$n" add --kind scene_draft --title "Dock" --content "At the dock in 1953." --canon candidate "${prp[@]}" >/dev/null
"$n" add --kind autobiographical_memory --title "My father's boat" --content "Private." "${prp[@]}" >/dev/null
check "an agent proposes an action" "$("$n" action propose link --target 1 --target 2 --motivation "Both are about the ferry" --observation "same place" --risk "may be unrelated" --as agent:helper "${prp[@]}")" \
  "proposed PRP-000001 (link); it waits in the inbox for the author"
"$n" action propose research --target 2 --motivation "Check the ferry schedule of 1953" --as agent:helper "${prp[@]}" >/dev/null
"$n" action propose promote_to_canon --target 2 --motivation "It is ready" --as agent:helper "${prp[@]}" >/dev/null
check "proposing runs nothing" "$("$n" related 1 "${prp[@]}" | grep -c SCN-000002) $("$n" get 2 "${prp[@]}" | grep -o 'canon: candidate')" "0 canon: candidate"
check "a proposal needs a known action" "$(code "$n" action propose teleport --motivation x "${prp[@]}")" 2
check "a proposal needs a motivation" "$(code "$n" action propose link --target 1 "${prp[@]}")" 2
check "a proposal's target must exist" "$(code "$n" action propose link --target 9 --motivation x "${prp[@]}")" 1
check "an agent may not name private material" "$(code "$n" action propose summarize --target 3 --motivation x --as agent:helper "${prp[@]}")" 1
check "the inbox sorts the proposals" "$("$n" inbox "${prp[@]}" | grep -v '^  ' | tr '\n' ';')" \
  "Suggestions;Research opportunities;Waiting for your approval;Candidates for canon;"
check "an agent cannot accept" "$(code "$n" proposal accept 3 --as agent:helper "${prp[@]}")" 1
check "a decline needs a reason" "$(code "$n" proposal decline 1 "${prp[@]}")" 2
check "the author declines with a reason" "$("$n" proposal decline 1 --reason "not related" "${prp[@]}")" "declined PRP-000001"
check "another agent cannot withdraw it" "$(code "$n" proposal withdraw 2 --as agent:other "${prp[@]}")" 1
check "the proposer withdraws its own" "$("$n" proposal withdraw 2 --as agent:helper "${prp[@]}")" "withdrawn PRP-000002"
check "accepting runs nothing" "$("$n" proposal accept 3 "${prp[@]}" | cut -d: -f1)" "accepted PRP-000003; nothing has run yet"
check "a decided proposal stays decided" "$(code "$n" proposal accept 1 "${prp[@]}")" 1
check "the inbox keeps the decisions" "$("$n" inbox "${prp[@]}" | grep -A3 '^Decided recently' | awk 'NR>1 {print $1, $2}' | tr '\n' ';')" \
  "PRP-000003 accepted;PRP-000002 withdrawn;PRP-000001 declined;"
check "proposal list by status" "$("$n" proposal list --status pending "${prp[@]}")" "no proposals"
check "each step is an event by its actor" "$("$n" events --json "${prp[@]}" | python3 -I -c 'import json,sys; print([(e["type"], e["actor"]) for e in json.load(sys.stdin) if e["type"].startswith("Proposal")][2:])')" \
  "[('ProposalCreated', 'agent:helper'), ('ProposalDecided', 'author'), ('ProposalDecided', 'agent:helper'), ('ProposalDecided', 'author')]"
check "doctor checks proposals" "$("$n" doctor --db "$tmp/prp.db" | grep -c '^ok    proposal')" 2
check "replay rebuilds proposals" "$("$n" doctor --replay --db "$tmp/prp.db" | grep -o '3 proposals')" "3 proposals"
cp "$tmp/prp.db" "$tmp/prp-tampered.db"
python3 -I -c 'import sqlite3,sys; c=sqlite3.connect(sys.argv[1]); c.execute("UPDATE proposals SET status = ? WHERE number = 1", ("accepted",)); c.commit()' "$tmp/prp-tampered.db"
check "replay finds a tampered decision" "$(code "$n" doctor --replay --db "$tmp/prp-tampered.db")" 1
"$n" export "$tmp/exp-prp" "${prp[@]}" >/dev/null
check "export has every proposal" "$(python3 -I -c 'import json,sys; r=[json.loads(l) for l in open(sys.argv[1])]; print(len(r), r[0]["status"], r[0]["reason"], r[2]["authorization"])' "$tmp/exp-prp/proposals.jsonl")" \
  "3 declined not related author_only"

# Autonomy levels and policies (N10.3, FR-ACT-003, FR-ACT-004).
aut3=(--db "$tmp/pol.db" --project Tide)
"$n" init --db "$tmp/pol.db" >/dev/null; "$n" project create Tide --db "$tmp/pol.db" >/dev/null
"$n" add --kind idea --title "Ferry" --content "The ferry leaves at dawn." "${aut3[@]}" >/dev/null
"$n" add --kind scene_draft --title "Dock" --content "At the dock in 1953." "${aut3[@]}" >/dev/null
check "a project starts at approval" "$("$n" autonomy "${aut3[@]}" | head -1 | cut -d: -f1)" "approval"
check "approval: a link is allowed" "$("$n" autonomy check link --target 1 --target 2 --as agent:helper "${aut3[@]}" | cut -d: -f1)" "allowed"
check "approval: a summary waits for approval" "$("$n" autonomy check summarize --target 2 --as agent:helper "${aut3[@]}" | cut -d: -f1)" "needs_approval"
check "the author's own command is never limited" "$("$n" autonomy check promote_to_canon --target 2 "${aut3[@]}" | cut -d: -f1)" "allowed"
check "promote stays the author's" "$("$n" autonomy check promote_to_canon --target 2 --as agent:helper "${aut3[@]}" | cut -d: -f1)" "blocked"
check "an agent cannot change the level" "$(code "$n" autonomy set delegated --reason x --as agent:helper "${aut3[@]}")" 1
check "a level change needs a reason" "$(code "$n" autonomy set delegated "${aut3[@]}")" 2
check "an unknown level is a usage error" "$(code "$n" autonomy set full --reason x "${aut3[@]}")" 2
check "only the author grants" "$(code "$n" policy grant summarize --max-tokens 100 --reason x --as agent:helper "${aut3[@]}")" 1
check "no policy for an author-only action" "$(code "$n" policy grant promote_to_canon --reason x "${aut3[@]}")" 1
check "a model action needs a token budget" "$(code "$n" policy grant summarize --reason x "${aut3[@]}")" 2
check "the author grants a scoped policy" "$("$n" policy grant summarize --kind scene_draft --provider mock --max-tokens 2000 --until 2099-12-31 --reason "drafts only" "${aut3[@]}")" \
  "granted POL-000001 (summarize): kinds scene_draft; provider mock; 2000 tokens a run; depth 1; no private material; until 2099-12-31T23:59:59Z; it applies at the delegated level"
check "--private takes no value" "$("$n" policy grant summarize --private --max-depth 2 --max-tokens 10 --reason "wide" "${aut3[@]}" | cut -d' ' -f1-2)" "granted POL-000002"
"$n" policy revoke 2 --reason "too wide" "${aut3[@]}" >/dev/null
check "a policy does nothing below delegated" "$("$n" autonomy check summarize --target 2 --provider mock --as agent:helper "${aut3[@]}" | cut -d: -f1)" "needs_approval"
"$n" autonomy set delegated --reason "trying policies" "${aut3[@]}" >/dev/null
check "delegated: the policy covers it" "$("$n" autonomy check summarize --target 2 --provider mock --tokens 1500 --as agent:helper "${aut3[@]}")" "allowed: POL-000001 covers it"
check "delegated: outside the kinds" "$("$n" autonomy check summarize --target 1 --provider mock --as agent:helper "${aut3[@]}")" \
  "needs_approval: POL-000001 does not cover kind idea; POL-000002 is revoked; propose it instead"
check "delegated: over the budget" "$("$n" autonomy check summarize --target 2 --provider mock --tokens 5000 --as agent:helper "${aut3[@]}" | grep -o 'allows 2000 tokens a run, not 5000')" \
  "allows 2000 tokens a run, not 5000"
check "delegated: another provider" "$("$n" autonomy check summarize --target 2 --provider other --as agent:helper "${aut3[@]}" | grep -o 'covers provider mock only')" "covers provider mock only"
check "delegated: too deep" "$("$n" autonomy check summarize --target 2 --provider mock --depth 2 --as agent:helper "${aut3[@]}" | grep -o 'allows depth 1, not 2')" "allows depth 1, not 2"
check "only the author revokes" "$(code "$n" policy revoke 1 --reason x --as agent:helper "${aut3[@]}")" 1
check "the author revokes the policy" "$("$n" policy revoke POL-000001 --reason "enough summaries" "${aut3[@]}")" "revoked POL-000001; it covers nothing from now on"
check "a revoked policy blocks the next run" "$("$n" autonomy check summarize --target 2 --provider mock --as agent:helper "${aut3[@]}")" \
  "needs_approval: POL-000001 is revoked; POL-000002 is revoked; propose it instead"
check "revoked policies stay listed" "$("$n" policy list "${aut3[@]}" | awk '{print $1, $2}' | tr '\n' ' ')" "POL-000001 revoked POL-000002 revoked "
"$n" autonomy set manual --reason "drafting alone" "${aut3[@]}" >/dev/null
check "manual: an agent cannot propose" "$(code "$n" action propose link --target 1 --motivation x --as agent:helper "${aut3[@]}")" 1
check "manual: the author still works" "$(code "$n" link 1 references 2 "${aut3[@]}")" 0
check "each change is an event" "$("$n" events --json "${aut3[@]}" | python3 -I -c 'import json,sys; print([e["type"] for e in json.load(sys.stdin) if e["type"].startswith(("Autonomy", "Policy"))])')" \
  "['PolicyGranted', 'PolicyGranted', 'PolicyRevoked', 'AutonomyLevelChanged', 'PolicyRevoked', 'AutonomyLevelChanged']"
check "doctor checks policies" "$("$n" doctor --db "$tmp/pol.db" | grep -c '^ok    polic')" 2
check "replay rebuilds policies" "$("$n" doctor --replay --db "$tmp/pol.db" | grep -o '2 policies')" "2 policies"
cp "$tmp/pol.db" "$tmp/pol-tampered.db"
python3 -I -c 'import sqlite3,sys; c=sqlite3.connect(sys.argv[1]); c.execute("UPDATE policies SET max_tokens = 999999"); c.commit()' "$tmp/pol-tampered.db"
check "replay finds a widened policy" "$(code "$n" doctor --replay --db "$tmp/pol-tampered.db")" 1
"$n" export "$tmp/exp-pol" "${aut3[@]}" >/dev/null
check "export has the policies" "$(python3 -I -c 'import json,sys; r=[json.loads(l) for l in open(sys.argv[1])]; print(len(r), r[0]["action"], r[0]["revoked"], r[0]["private"])' "$tmp/exp-pol/policies.jsonl")" \
  "2 summarize enough summaries False"

# Execution records (N10.4, FR-ACT-005): a run carries out a catalog
# action step by step, under step, time and token limits, and can be
# held, resumed and cancelled.
run=(--db "$tmp/run.db" --project Tide)
"$n" init --db "$tmp/run.db" >/dev/null; "$n" project create Tide --db "$tmp/run.db" >/dev/null
"$n" add --kind idea --title "Ferry" --content "The ferry leaves at dawn." "${run[@]}" >/dev/null
"$n" add --kind scene_draft --title "Dock" --content "At the dock in 1953." "${run[@]}" >/dev/null
"$n" add --kind autobiographical_memory --title "My father's boat" --content "Private." "${run[@]}" >/dev/null
check "the author runs an action, one step per input" "$("$n" run start annotate --input '{"artifact":"1","tags":["theme:sea"]}' --input '{"artifact":"2","tags":["place:dock"]}' "${run[@]}" | head -1)" \
  "RUN-000001 annotate: succeeded, 2 of 2 steps, 0 tokens"
check "the run did the work" "$("$n" get 2 "${run[@]}" | grep -c 'place:dock')" 1
check "every input is checked before anything runs" "$(code "$n" run start annotate --input '{"artifact":"1","tags":["a:b"]}' --input '{"artifact":"1","tag":["a:b"]}' "${run[@]}")" 2
check "the input schema speaks plainly" "$("$n" run start link --input '{"from":"1","to":"2"}' "${run[@]}" 2>&1 | head -1)" \
  "nabokov: input 1: type is missing; see nabokov action show link"
check "an unknown artifact stops the run before it starts" "$(code "$n" run start link --input '{"from":"1","type":"references","to":"9"}' "${run[@]}")" 1
check "an unknown kind stops the run before it starts" "$(code "$n" run start reclassify --input '{"artifact":"1","kind":"nope"}' "${run[@]}")" 2
check "an action not built yet does not run" "$("$n" run start condense --input '{"artifact":"1"}' "${run[@]}" 2>&1 | head -1 | cut -d';' -f1)" \
  "nabokov: condense does not run as a run yet"
check "the step limit stops a run" "$("$n" run start annotate --input '{"artifact":"1","tags":["x:a"]}' --input '{"artifact":"2","tags":["x:b"]}' --max-steps 1 "${run[@]}" 2>&1 | head -1)" \
  "nabokov: RUN-000002 annotate: stopped, 1 of 2 steps, 0 tokens; the step limit of 1 was reached after 1 of 2 steps"
check "a failed step fails the run" "$("$n" run start link --input '{"from":"1","type":"references","to":"2"}' --input '{"from":"1","type":"references","to":"2"}' "${run[@]}" 2>&1 | head -1 | cut -d';' -f1)" \
  "nabokov: RUN-000003 link: failed, 2 of 2 steps, 0 tokens"
check "a held run waits" "$("$n" run start annotate --input '{"artifact":"1","tags":["y:a"]}' --hold "${run[@]}" | head -1)" "RUN-000004 annotate: waiting, 0 of 1 step, 0 tokens"
check "a cancel needs a reason" "$(code "$n" run cancel 4 "${run[@]}")" 2
check "another agent cannot cancel it" "$(code "$n" run cancel 4 --reason x --as agent:other "${run[@]}")" 1
check "the author cancels a held run" "$("$n" run cancel 4 --reason "changed my mind" "${run[@]}" | head -1)" \
  "RUN-000004 annotate: cancelled, 0 of 1 step, 0 tokens; cancelled by author after 0 of 1 step: changed my mind"
check "a cancelled run cannot resume" "$(code "$n" run resume 4 "${run[@]}")" 1
"$n" run start annotate --input '{"artifact":"2","tags":["z:a"]}' --hold "${run[@]}" >/dev/null
check "a held run resumes" "$("$n" run resume 5 "${run[@]}" | head -1)" "RUN-000005 annotate: succeeded, 1 of 1 step, 0 tokens"
check "an agent runs what any actor may" "$("$n" run start link --input '{"from":"2","type":"references","to":"1"}' --as agent:helper "${run[@]}" | sed -n 2p | cut -d';' -f1)" \
  "started by agent:helper (any_actor)"
check "an agent cannot run what is the author's" "$(code "$n" run start promote_to_canon --input '{"artifact":"2","reason":"x"}' --as agent:helper "${run[@]}")" 1
"$n" action propose reclassify --target 1 --motivation "it reads like a scene" --as agent:helper "${run[@]}" >/dev/null
check "a pending proposal does not run" "$(code "$n" run start reclassify --input '{"artifact":"1","kind":"scene_draft"}' --proposal 1 --as agent:helper "${run[@]}")" 1
"$n" proposal accept 1 "${run[@]}" >/dev/null
check "a run under a proposal touches only its targets" "$(code "$n" run start reclassify --input '{"artifact":"2","kind":"idea"}' --proposal 1 --as agent:helper "${run[@]}")" 1
check "an accepted proposal runs" "$("$n" run start reclassify --input '{"artifact":"1","kind":"scene_draft"}' --proposal 1 --as agent:helper "${run[@]}" | sed -n 2p | cut -d';' -f1)" \
  "started by agent:helper (PRP-000001)"
"$n" run start annotate --input '{"artifact":"3","tags":["family"]}' "${run[@]}" >/dev/null
"$n" autonomy set advisory --reason "reading only" "${run[@]}" >/dev/null
check "advisory: an agent may not run" "$(code "$n" run start annotate --input '{"artifact":"2","tags":["q:a"]}' --as agent:helper "${run[@]}")" 1
check "runs are listed by status" "$("$n" run list --status cancelled "${run[@]}" | awk '{print $1}')" "RUN-000004"
check "a run reads back as JSON" "$("$n" run get 1 --json "${run[@]}" | python3 -I -c 'import json,sys; r=json.load(sys.stdin); print(r["status"], r["steps_done"], r["planned"], r["inputs"][1]["artifact"])')" \
  "succeeded 2 2 SCN-000002"
check "each change is an event" "$("$n" events --json "${run[@]}" | python3 -I -c 'import json,sys; print(sorted({e["type"] for e in json.load(sys.stdin) if e["type"].startswith("Run")}))')" \
  "['RunFinished', 'RunResumed', 'RunStarted', 'RunStepRecorded']"
check "doctor checks runs" "$("$n" doctor --db "$tmp/run.db" | grep -c '^ok    run')" 2
check "replay rebuilds runs" "$("$n" doctor --replay --db "$tmp/run.db" | grep -o '[0-9][0-9]* runs')" "8 runs"
cp "$tmp/run.db" "$tmp/run-tampered.db"
python3 -I -c 'import sqlite3,sys; c=sqlite3.connect(sys.argv[1]); c.execute("UPDATE runs SET steps = json_array() WHERE number = 1"); c.commit()' "$tmp/run-tampered.db"
check "doctor finds a run whose steps were cut" "$(code "$n" doctor --db "$tmp/run-tampered.db")" 1
"$n" export "$tmp/exp-run" "${run[@]}" >/dev/null
check "export has the runs" "$(python3 -I -c 'import json,sys; r=[json.loads(l) for l in open(sys.argv[1])]; print(len(r), r[0]["action"], r[0]["status"])' "$tmp/exp-run/runs.jsonl")" \
  "8 annotate succeeded"
"$n" export "$tmp/exp-run-public" --exclude-private "${run[@]}" >/dev/null
check "--exclude-private leaves out runs on private material" "$(wc -l < "$tmp/exp-run-public/runs.jsonl" | tr -d ' ')" 7

# Plans with approval gates (N10.5, FR-ACT-006): ordered steps, each a run,
# with dependencies; a plan stops before a gate until the author approves.
pln=(--db "$tmp/plan.db" --project Tide)
"$n" init --db "$tmp/plan.db" >/dev/null; "$n" project create Tide --db "$tmp/plan.db" >/dev/null
"$n" add --kind idea --title "Ferry" --content "The ferry leaves at dawn." "${pln[@]}" >/dev/null
"$n" add --kind scene_draft --title "Dock" --content "At the dock in 1953." "${pln[@]}" >/dev/null
"$n" add --kind autobiographical_memory --title "My father's boat" --content "Private." "${pln[@]}" >/dev/null
check "a plan is written, and nothing runs" "$("$n" plan create --title "Tag the dock, then make it canon" \
  --step '{"action":"annotate","input":{"artifact":"2","tags":["place:dock"]}}' \
  --step '{"action":"promote_to_canon","input":{"artifact":"2","reason":"it holds"},"after":[1],"gate":true}' "${pln[@]}")" \
  "planned PLN-000001 (2 steps); nothing has run: nabokov plan run PLN-000001 runs it"
check "nothing ran yet" "$("$n" run list "${pln[@]}")" "no runs"
check "a two-step plan waits at its approval gate" "$("$n" plan run 1 "${pln[@]}" | head -1)" \
  "PLN-000001 waiting: Tag the dock, then make it canon (1 of 2 steps ran)"
check "it says how to approve" "$("$n" plan get 1 "${pln[@]}" | tail -1)" \
  "waiting for the author to approve step 2: nabokov plan approve PLN-000001 --step 2"
check "running it again does not pass the gate" "$("$n" plan run 1 "${pln[@]}" | head -1 | cut -d: -f1)" "PLN-000001 waiting"
check "the gated step has not run" "$("$n" get 2 "${pln[@]}" | grep -c 'canon: approved')" 0
check "an agent cannot approve" "$(code "$n" plan approve 1 --step 2 --as agent:helper "${pln[@]}")" 1
check "a step without a gate cannot be approved" "$(code "$n" plan approve 1 --step 1 "${pln[@]}")" 1
check "approving runs nothing" "$("$n" plan approve 1 --step 2 "${pln[@]}" | head -1 | cut -d: -f1)" "PLN-000001 open"
check "the plan finishes once approved" "$("$n" plan run 1 "${pln[@]}" | head -1)" \
  "PLN-000001 succeeded: Tag the dock, then make it canon (2 of 2 steps ran)"
check "the gated step ran on the plan's authority" "$("$n" run get 2 "${pln[@]}" | sed -n 2p | cut -d';' -f1)" "started by author (PLN-000001)"
check "a finished plan does not run again" "$(code "$n" plan run 1 "${pln[@]}")" 1
check "a step depends only on earlier steps" "$(code "$n" plan create --title x --step '{"action":"link","input":{"from":"1","type":"references","to":"2"},"after":[1]}' "${pln[@]}")" 2
check "every step's inputs are checked first" "$("$n" plan create --title x --step '{"action":"link","input":{"from":"1","to":"2"}}' "${pln[@]}" 2>&1 | head -1)" \
  "nabokov: step 1, input 1: type is missing; see nabokov action show link"
check "a step must be runnable" "$(code "$n" plan create --title x --step '{"action":"summarize","input":{"artifact":"1"}}' "${pln[@]}")" 2
check "a step has only known fields" "$(code "$n" plan create --title x --step '{"action":"link","input":{},"when":"now"}' "${pln[@]}")" 2
check "an agent's step it may not run alone gets a gate" "$("$n" plan create --title "Agent plan" \
  --step '{"action":"link","input":{"from":"1","type":"references","to":"2"}}' \
  --step '{"action":"promote_to_canon","input":{"artifact":"1","reason":"x"}}' --as agent:helper "${pln[@]}" | tail -1)" \
  "step 2 got a gate: an AI tool may not run it alone"
check "the agent runs what it may" "$("$n" plan run 2 --as agent:helper "${pln[@]}" | head -1 | cut -d: -f1)" "PLN-000002 waiting"
check "another agent cannot run it" "$(code "$n" plan run 2 --as agent:other "${pln[@]}")" 1
check "the writer cancels a plan" "$("$n" plan cancel 2 --reason "not now" --as agent:helper "${pln[@]}" | head -1)" \
  "PLN-000002 cancelled: Agent plan (1 of 2 steps ran); cancelled by agent:helper: not now"
"$n" plan create --title "Fails" --step '{"action":"link","input":{"from":"1","type":"references","to":"2"}}' \
  --step '{"action":"annotate","input":{"artifact":"1","tags":["a:b"]},"after":[1]}' \
  --step '{"action":"annotate","input":{"artifact":"3","tags":["c:d"]}}' "${pln[@]}" >/dev/null
check "a failed step fails the plan" "$(code "$n" plan run 3 "${pln[@]}")" 1
check "what depends on it is skipped, the rest runs" "$("$n" plan get 3 "${pln[@]}" | awk 'NR>2 {print $1, $2}' | tr '\n' ';')" \
  "1 failed;2 skipped;3 succeeded;"
check "plans are listed by status" "$("$n" plan list --status failed "${pln[@]}" | awk '{print $1}')" "PLN-000003"
check "a plan reads back as JSON" "$("$n" plan get 1 --json "${pln[@]}" | python3 -I -c 'import json,sys; p=json.load(sys.stdin); print(p["status"], p["steps_run"], p["steps"][1]["gate"], p["steps"][1]["approved_by"])')" \
  "succeeded 2 True author"
check "each change is an event" "$("$n" events --json "${pln[@]}" | python3 -I -c 'import json,sys; print(sorted({e["type"] for e in json.load(sys.stdin) if e["type"].startswith("Plan")}))')" \
  "['PlanCreated', 'PlanFinished', 'PlanGateApproved', 'PlanStepFinished', 'PlanWaiting']"
check "doctor checks plans" "$("$n" doctor --db "$tmp/plan.db" | grep -c '^ok    plan')" 2
check "replay rebuilds plans" "$("$n" doctor --replay --db "$tmp/plan.db" | grep -o '[0-9][0-9]* plans')" "3 plans"
cp "$tmp/plan.db" "$tmp/plan-tampered.db"
python3 -I -c 'import sqlite3,sys; c=sqlite3.connect(sys.argv[1]); c.execute("UPDATE plans SET steps = json_set(steps, \"$[1].approved_by\", \"agent:helper\") WHERE number = 1"); c.commit()' "$tmp/plan-tampered.db"
check "replay finds a forged approval" "$(code "$n" doctor --replay --db "$tmp/plan-tampered.db")" 1
"$n" export "$tmp/exp-plan" "${pln[@]}" >/dev/null
check "export has the plans" "$(wc -l < "$tmp/exp-plan/plans.jsonl" | tr -d ' ')" 3
"$n" export "$tmp/exp-plan-public" --exclude-private "${pln[@]}" >/dev/null
check "--exclude-private leaves out plans on private material" "$(wc -l < "$tmp/exp-plan-public/plans.jsonl" | tr -d ' ')" 2

# Contradictions (N10.6, FR-STM-005): statements that cannot all hold.
ctr=(--db "$tmp/ctr.db" --project Tide)
"$n" init --db "$tmp/ctr.db" >/dev/null; "$n" project create Tide --db "$tmp/ctr.db" >/dev/null
"$n" entity add --kind character --name Marek --reality fictional "${ctr[@]}" >/dev/null
"$n" entity add --kind character --name Ilse --reality fictional "${ctr[@]}" >/dev/null
"$n" entity add --kind event --name "The dinner" --reality fictional "${ctr[@]}" >/dev/null
"$n" add --kind scene_draft --title "Dinner" --content "The dinner, in 1957." "${ctr[@]}" >/dev/null
check "no statements, no contradictions" "$("$n" contradictions "${ctr[@]}")" "no contradictions found"
"$n" statement add CHR-000001 "is loyal to" CHR-000002 "${ctr[@]}" >/dev/null
"$n" statement add CHR-000001 "is loyal to" CHR-000002 --not --world belief:CHR-000002 "${ctr[@]}" >/dev/null
check "true in the fiction, false in a belief is no contradiction" "$("$n" contradictions "${ctr[@]}")" "no contradictions found"
"$n" statement add CHR-000001 "is loyal to" CHR-000002 --not --to 1940 "${ctr[@]}" >/dev/null
check "a seeded contradiction is listed" "$("$n" contradictions "${ctr[@]}" | head -1)" \
  "opposite   STM-000001 and STM-000003 say opposite things in the same world"
check "it shows both statements" "$("$n" contradictions "${ctr[@]}" | sed -n 3p)" \
  "    STM-000003  CHR-000001 Marek NOT is_loyal_to CHR-000002 Ilse  [fictional, unverified]  ..1940"
"$n" statement add CHR-000001 "is loyal to" CHR-000002 --supersedes STM-000003 --from 1941 "${ctr[@]}" >/dev/null
check "a superseded statement is left out" "$("$n" contradictions "${ctr[@]}")" "no contradictions found"
"$n" statement add EVT-000003 "took place in" --value 1953 --contradicts SCN-000001 "${ctr[@]}" >/dev/null
"$n" statement add EVT-000003 "took place in" --value 1957 "${ctr[@]}" >/dev/null
check "two values may be a conflict" "$("$n" contradictions "${ctr[@]}" | grep -c '^two_values STM-000005 and STM-000006 give two values for "took place in"')" 1
check "evidence that contradicts is listed" "$("$n" contradictions "${ctr[@]}" | grep '^evidence')" \
  "evidence   STM-000005 is contradicted by 1 piece of evidence"
check "one world at a time" "$("$n" contradictions --world belief:CHR-000002 "${ctr[@]}")" "no contradictions found"
check "contradictions as JSON" "$("$n" contradictions --entity EVT-000003 --json "${ctr[@]}" | python3 -I -c 'import json,sys; print([(c["kind"], [s["alias"] for s in c["statements"]]) for c in json.load(sys.stdin)])')" \
  "[('two_values', ['STM-000005', 'STM-000006']), ('evidence', ['STM-000005'])]"
check "listing changes nothing" "$("$n" events --json "${ctr[@]}" | python3 -I -c 'import json,sys; print(len(json.load(sys.stdin)))')" \
  "$("$n" contradictions "${ctr[@]}" >/dev/null; "$n" events --json "${ctr[@]}" | python3 -I -c 'import json,sys; print(len(json.load(sys.stdin)))')"

# Feedback on suggestions (N10.6, FR-AUT-004): the author says what became of
# what an AI tool suggested, with the context; a revoke stops its runs.
fbk=(--db "$tmp/fbk.db" --project Tide)
"$n" init --db "$tmp/fbk.db" >/dev/null; "$n" project create Tide --db "$tmp/fbk.db" >/dev/null
"$n" add --kind idea --title "Ferry" --content "The ferry." "${fbk[@]}" >/dev/null
"$n" add --kind scene_draft --title "Dock" --content "The dock." "${fbk[@]}" >/dev/null
"$n" add --kind autobiographical_memory --title "My father's boat" --content "Private." "${fbk[@]}" >/dev/null
"$n" action propose reclassify --target 1 --motivation "reads like a scene" --as agent:helper "${fbk[@]}" >/dev/null
"$n" action propose link --target 1 --target 2 --motivation "same ferry" --as agent:helper "${fbk[@]}" >/dev/null
"$n" action propose annotate --target 2 --motivation "tag it" "${fbk[@]}" >/dev/null
check "no feedback yet" "$("$n" feedback list "${fbk[@]}")" "no feedback"
"$n" proposal accept 1 --reason "yes" "${fbk[@]}" >/dev/null
"$n" proposal decline 2 --reason "a coincidence" "${fbk[@]}" >/dev/null
"$n" proposal accept 3 --reason "mine" "${fbk[@]}" >/dev/null
check "accepting and declining an agent's proposal is feedback" "$("$n" feedback list "${fbk[@]}")" \
  "FBK-000001  accepted  PRP-000001 reclassify by agent:helper: yes
FBK-000002  rejected  PRP-000002 link by agent:helper: a coincidence"
check "a modification is recorded with its note" "$("$n" feedback give PRP-000001 modified --note "kept the idea, changed the kind" "${fbk[@]}" | head -1)" \
  "FBK-000003  modified  PRP-000001 reclassify by agent:helper: kept the idea, changed the kind"
check "it keeps the context" "$("$n" feedback get 3 "${fbk[@]}" | tail -1)" \
  'context: {"targets":["IDE-000001"],"motivation":"reads like a scene","status":"accepted"}'
check "accepting is the decision, not feedback" "$(code "$n" feedback give PRP-000001 accepted "${fbk[@]}")" 1
check "a declined proposal cannot be corrected" "$(code "$n" feedback give PRP-000002 corrected --note x "${fbk[@]}")" 1
check "the author's own proposal gets no feedback" "$(code "$n" feedback give PRP-000003 modified --note x "${fbk[@]}")" 1
check "a correction needs a note" "$(code "$n" feedback give PRP-000001 corrected "${fbk[@]}")" 2
check "only the author gives feedback" "$(code "$n" feedback give PRP-000001 corrected --note y --as agent:helper "${fbk[@]}")" 1
"$n" run start reclassify --input '{"artifact":"1","kind":"scene_draft"}' --proposal 1 --as agent:helper "${fbk[@]}" >/dev/null
check "a finished run is corrected" "$("$n" feedback give RUN-000001 corrected --note "the title was wrong" "${fbk[@]}" | head -1)" \
  "FBK-000004  corrected RUN-000001 reclassify by agent:helper: the title was wrong"
check "a run is not revoked" "$(code "$n" feedback give RUN-000001 revoked --note x "${fbk[@]}")" 1
"$n" feedback give PRP-000001 revoked --note "I changed my mind" "${fbk[@]}" >/dev/null
check "a revoke is given once" "$(code "$n" feedback give PRP-000001 revoked --note again "${fbk[@]}")" 1
check "a revoked proposal authorizes no run" "$("$n" run start reclassify --input '{"artifact":"1","kind":"idea"}' --proposal 1 --as agent:helper "${fbk[@]}" 2>&1)" \
  "nabokov: PRP-000001 was revoked by the author (FBK-000005): I changed my mind"
check "an unknown kind is a usage error" "$(code "$n" feedback give PRP-000001 liked "${fbk[@]}")" 2
check "feedback is listed by kind and by subject" "$("$n" feedback list --kind rejected "${fbk[@]}" | cut -c1-10; "$n" feedback list --about RUN-000001 "${fbk[@]}" | cut -c1-10)" \
  "FBK-000002
FBK-000004"
check "feedback reads back as JSON" "$("$n" feedback get 3 --json "${fbk[@]}" | python3 -I -c 'import json,sys; f=json.load(sys.stdin); print(f["kind"], f["subject_alias"], f["suggested_by"], f["context"]["targets"])')" \
  "modified PRP-000001 agent:helper ['IDE-000001']"
check "each piece of feedback is an event" "$("$n" events --json "${fbk[@]}" | python3 -I -c 'import json,sys; print(sum(e["type"] == "FeedbackRecorded" for e in json.load(sys.stdin)))')" 5
check "doctor checks feedback" "$("$n" doctor --db "$tmp/fbk.db" | grep -c '^ok    feedback')" 2
check "replay rebuilds feedback" "$("$n" doctor --replay --db "$tmp/fbk.db" | grep -o '[0-9][0-9]* pieces of feedback')" "5 pieces of feedback"
cp "$tmp/fbk.db" "$tmp/fbk-tampered.db"
python3 -I -c 'import sqlite3,sys; c=sqlite3.connect(sys.argv[1]); c.execute("UPDATE feedback SET kind = \"accepted\" WHERE number = 2"); c.commit()' "$tmp/fbk-tampered.db"
check "replay finds changed feedback" "$(code "$n" doctor --replay --db "$tmp/fbk-tampered.db")" 1
"$n" privacy allow-agents --reason "for this check" "${fbk[@]}" >/dev/null
"$n" action propose annotate --target 3 --motivation "tag the boat" --as agent:helper "${fbk[@]}" >/dev/null
"$n" proposal accept 4 --reason "fine" "${fbk[@]}" >/dev/null
"$n" export "$tmp/exp-fbk" "${fbk[@]}" >/dev/null
check "export has the feedback" "$(wc -l < "$tmp/exp-fbk/feedback.jsonl" | tr -d ' ')" 6
"$n" export "$tmp/exp-fbk-public" --exclude-private "${fbk[@]}" >/dev/null
check "--exclude-private leaves out feedback on private material" "$(wc -l < "$tmp/exp-fbk-public/feedback.jsonl" | tr -d ' ')" 5

# Runs that call a model (N11.1, FR-AI-001, FR-AI-002): summarize with the
# offline mock, within a token budget, with the tokens recorded.
mdl=(--db "$tmp/mdl.db" --project Tide)
"$n" init --db "$tmp/mdl.db" >/dev/null; "$n" project create Tide --db "$tmp/mdl.db" >/dev/null
"$n" add --kind scene_draft --title "Dock" --content "At the dock in 1953, Marek waits for the ferry that never comes." "${mdl[@]}" >/dev/null
check "the models this build knows" "$("$n" models | awk '{print $1}' | tr '\n' ' ')" "mock/mock-small mock/mock-large "
check "models as JSON" "$("$n" models --json | python3 -I -c 'import json,sys; print([(m["model"], m["local"]) for m in json.load(sys.stdin)])')" \
  "[('mock/mock-small', True), ('mock/mock-large', True)]"
check "summarize needs a model" "$("$n" run start summarize --input '{"artifact":"1"}' "${mdl[@]}" 2>&1 | head -1)" \
  "nabokov: summarize calls a model; name one, such as mock/mock-small"
check "and a token budget" "$(code "$n" run start summarize --input '{"artifact":"1"}' --model mock/mock-small "${mdl[@]}")" 2
check "an unknown provider is a usage error" "$("$n" run start summarize --input '{"artifact":"1"}' --model nowhere/big --max-tokens 900 "${mdl[@]}" 2>&1 | head -1)" \
  "nabokov: no AI provider nowhere; this build knows mock"
check "a local action takes no model" "$(code "$n" run start annotate --input '{"artifact":"1","tags":["a:b"]}' --model mock/mock-small "${mdl[@]}")" 2
check "a budget too small stops the run before the call" "$("$n" run start summarize --input '{"artifact":"1"}' --model mock/mock-small --max-tokens 100 "${mdl[@]}" 2>&1 | head -1 | cut -d';' -f1)" \
  "nabokov: RUN-000001 summarize: stopped, 0 of 1 step, 0 tokens"
check "nothing was made" "$("$n" list "${mdl[@]}" | wc -l | tr -d ' ')" 1
check "a summary is made with the mock" "$("$n" run start summarize --input '{"artifact":"1"}' --model mock/mock-small --max-tokens 2000 "${mdl[@]}" | sed -n 3p)" \
  "  1 ok     summarized SCN-000001 as NOT-000002 with mock/mock-small"
check "it is an unverified note from a model" "$("$n" get 2 "${mdl[@]}" | sed -n '2,3p' | tr '\n' ';')" \
  "kind: research_note, epistemic: unverified, canon: not_applicable, revision 1;tags: origin:model;"
check "linked to what it summarizes" "$("$n" get 2 "${mdl[@]}" | grep -- '->')" "  -> derived_from SCN-000001 [unverified]  (summary by mock/mock-small)"
check "the run records the model and the tokens" "$("$n" run get 2 --json "${mdl[@]}" | python3 -I -c 'import json,sys; r=json.load(sys.stdin); print(r["model"], r["tokens_used"] > 0, r["tokens_used"] == r["steps"][0]["tokens"])')" \
  "mock/mock-small True True"
check "the same request gives the same summary" "$("$n" run start summarize --input '{"artifact":"1"}' --model mock/mock-small --max-tokens 2000 "${mdl[@]}" >/dev/null; "$n" get 2 "${mdl[@]}" | sed -n 7p)" \
  "$("$n" get 3 "${mdl[@]}" | sed -n 7p)"
"$n" autonomy set delegated --reason "trying a model" "${mdl[@]}" >/dev/null
"$n" policy grant summarize --provider mock --max-tokens 1000 --reason "the mock only" "${mdl[@]}" >/dev/null
check "a policy bounds an agent's tokens" "$("$n" run start summarize --input '{"artifact":"1"}' --model mock/mock-small --max-tokens 2000 --as agent:helper "${mdl[@]}" 2>&1)" \
  "nabokov: POL-000001 allows 1000 tokens a run, not 2000; propose it instead"
check "within it the agent summarizes" "$("$n" run start summarize --input '{"artifact":"1"}' --model mock/mock-small --max-tokens 900 --as agent:helper "${mdl[@]}" | sed -n 2p | cut -d';' -f1)" \
  "started by agent:helper (POL-000001)"
check "replay rebuilds runs with their model" "$("$n" doctor --replay --db "$tmp/mdl.db" | grep -c '^ok    replay')" 1
"$n" export "$tmp/exp-mdl" "${mdl[@]}" >/dev/null
check "export keeps the model of each run" "$(python3 -I -c 'import json,sys; print(sorted({json.loads(l).get("model", "") for l in open(sys.argv[1])}))' "$tmp/exp-mdl/runs.jsonl")" \
  "['mock/mock-small']"

# Extraction into candidates (N11.3, FR-AI-005): a model reads a conversation
# and proposes artifacts; each waits for the author to keep or discard it.
cnd=(--db "$tmp/cnd.db" --project Tide)
rules="$here/examples/fixtures/mock/extract-storm.json"
"$n" init --db "$tmp/cnd.db" >/dev/null; "$n" project create Tide --db "$tmp/cnd.db" >/dev/null
"$n" conversation import "$fx/storm.md" "${cnd[@]}" >/dev/null
"$n" add --kind scene_draft --title Dock --content "At the dock." "${cnd[@]}" >/dev/null
check "extract needs a model" "$(code "$n" run start extract --input '{"source":"SRC-000001"}' "${cnd[@]}")" 2
check "only a conversation can be extracted from" "$(code "$n" run start extract --input '{"source":"SCN-000002"}' --model mock/mock-small --max-tokens 9000 "${cnd[@]}")" 1
check "the plain mock finds nothing" "$("$n" run start extract --input '{"source":"SRC-000001"}' --model mock/mock-small --max-tokens 9000 "${cnd[@]}" | sed -n 3p)" \
  "  1 ok     found no candidates in SRC-000001 with mock/mock-small"
check "scripted replies give candidates; a quote not in the text is left out" \
  "$(NABOKOV_MOCK_RULES="$rules" "$n" run start extract --input '{"source":"SRC-000001"}' --model mock/mock-small --max-tokens 9000 "${cnd[@]}" | sed -n 3p)" \
  "  1 ok     found 2 candidates in SRC-000001 (CND-000001 to CND-000002) with mock/mock-small; left out 1, such as candidate 3: the quote is not in message 2; it must match the text exactly"
check "nothing is in the project yet" "$("$n" list "${cnd[@]}" | wc -l | tr -d ' ')" 1
check "candidates wait for review" "$("$n" candidate list --status pending "${cnd[@]}" | awk '{print $1, $2, $3}' | tr '\n' ';')" \
  "CND-000001 pending character_insight;CND-000002 pending scene_draft;"
check "each keeps its span in the conversation" "$("$n" candidate get 2 --json "${cnd[@]}" | python3 -I -c 'import json,sys; c=json.load(sys.stdin); print(c["source_alias"], c["message"], c["start"], c["end"], c["quote"])')" \
  "SRC-000001 3 5 43 The lamp fails and he reads by candle."
check "an agent cannot keep a candidate" "$("$n" candidate keep 1 --as agent:helper "${cnd[@]}" 2>&1)" "nabokov: only the author keeps or discards a candidate"
check "the author keeps one as an unverified artifact" "$("$n" candidate keep 1 "${cnd[@]}")" "kept CND-000001 as CHR-000002 (character_insight): The keeper
from SRC-000001 message 1, unverified"
check "the artifact holds the quote and its span" "$("$n" get 2 "${cnd[@]}" | tail -1)" \
  '  SRC-000001 message 1, 0 to 41: "The keeper writes the weather in a ledger"'
check "a kept candidate stays kept" "$("$n" candidate keep 1 "${cnd[@]}" 2>&1)" "nabokov: CND-000001 is already kept"
check "kind and title can change when kept" "$("$n" candidate keep 2 --kind idea --title "Reading aloud" "${cnd[@]}" | head -1)" \
  "kept CND-000002 as IDE-000003 (idea): Reading aloud"
NABOKOV_MOCK_RULES="$rules" "$n" run start extract --input '{"source":"SRC-000001"}' --model mock/mock-small --max-tokens 9000 "${cnd[@]}" >/dev/null
check "discarding needs a reason" "$(code "$n" candidate discard 3 "${cnd[@]}")" 2
check "a discarded candidate keeps the reason" "$("$n" candidate discard 3 --reason "already kept as CHR-000002" "${cnd[@]}" | grep '^discarded')" \
  "discarded by author: already kept as CHR-000002"
check "candidate events" "$("$n" events --project Tide --db "$tmp/cnd.db" | awk '$4 ~ /^Candidate/ {print $4}' | sort | uniq -c | tr -s ' ' | tr '\n' ';')" \
  " 1 CandidateDiscarded; 4 CandidateExtracted; 2 CandidateKept;"
check "doctor checks candidates against events" "$("$n" doctor --db "$tmp/cnd.db" | grep -c 'candidate')" 2
check "replay rebuilds candidates" "$("$n" doctor --replay --db "$tmp/cnd.db" | grep -c '^ok    replay.* 4 candidates, ')" 1
"$n" export "$tmp/exp-cnd" "${cnd[@]}" >/dev/null
check "export keeps each candidate" "$(python3 -I -c 'import json,sys; print([json.loads(l)["status"] for l in open(sys.argv[1])])' "$tmp/exp-cnd/candidates.jsonl")" \
  "['kept', 'kept', 'discarded', 'pending']"

# Creative opportunities (N11.5, FR-DEL-002, FR-DEL-003): fixed rules pair
# artifacts that share entities, sources, themes or dates; rejected canon,
# linked pairs and (for an agent) private material are left out; the author
# accepts or dismisses each, and both are recorded.
opp=(--db "$tmp/opp.db" --project Tide)
"$n" init --db "$tmp/opp.db" >/dev/null
"$n" project create Tide --db "$tmp/opp.db" >/dev/null
"$n" add --kind scene_draft --title "Harbour at dusk" --content "The boats come in late." --tag theme:loss --date fictional:1953 "${opp[@]}" >/dev/null
"$n" add --kind idea --title "Letters never sent" --content "A drawer of unsent letters." --tag theme:loss --date fictional:~1953 "${opp[@]}" >/dev/null
"$n" add --kind scene_draft --title "Old harbour" --content "A rejected harbour scene." --tag theme:loss --date fictional:1953 --canon rejected "${opp[@]}" >/dev/null
"$n" add --kind autobiographical_memory --title "My father's boat" --content "A private memory of a boat." --tag theme:loss --date fictional:1953 "${opp[@]}" >/dev/null
"$n" add --kind observation --title "Marek at the pier" --content "He waits at the pier." "${opp[@]}" >/dev/null
"$n" add --kind observation --title "Marek writes" --content "He writes at night." "${opp[@]}" >/dev/null
"$n" entity add --kind character --name Marek --reality fictional "${opp[@]}" >/dev/null
"$n" entity mention CHR-000001 5 "${opp[@]}" >/dev/null
"$n" entity mention CHR-000001 6 "${opp[@]}" >/dev/null
"$n" link 5 supports 6 "${opp[@]}" >/dev/null
found="$("$n" opportunity discover --as agent:helper "${opp[@]}")"
check "a theme and a date make one opportunity" "$(head -1 <<<"$found")" "1 new opportunity:"
check "the pair and how it was found" "$(sed -n 2p <<<"$found")" \
  "OPP-000001  open      score 2  SCN-000001 + IDE-000002  (shared_theme, overlapping_dates)"
check "rejected canon is left out" "$("$n" opportunity list --about 3 "${opp[@]}")" "no opportunities"
check "an agent does not pair private material" "$("$n" opportunity list --about 4 "${opp[@]}")" "no opportunities"
check "the author's discovery includes private material" "$("$n" opportunity discover "${opp[@]}" | head -1)" "2 new opportunities:"
check "a linked pair is not found" "$("$n" opportunity list --about 5 "${opp[@]}")" "no opportunities"
check "a pair is found only once" "$("$n" opportunity discover "${opp[@]}")" "no new opportunities"
check "an opportunity says why" "$("$n" opportunity get 1 "${opp[@]}" | grep '^why:')" \
  "why: SCN-000001 and IDE-000002 share theme:loss and fictional dates 1953 and ~1953, which overlap"
check "an opportunity names the next step" "$("$n" opportunity get OPP-000001 "${opp[@]}" | grep '^next:')" \
  "next: if they belong together, link them (nabokov link SCN-000001 TYPE IDE-000002) or put both in a composition"
check "an agent cannot accept" "$(code "$n" opportunity accept 1 --as agent:helper "${opp[@]}")" 1
check "dismissing needs a reason" "$(code "$n" opportunity dismiss 2 "${opp[@]}")" 2
check "a dismissal keeps its reason" "$("$n" opportunity dismiss 2 --reason "the memory stays mine" "${opp[@]}" | grep '^dismissed')" \
  "dismissed by author: the memory stays mine"
check "accept with a note" "$("$n" opportunity accept 1 --note "a pair for chapter 3" "${opp[@]}" | grep '^note:')" "note: a pair for chapter 3"
check "a decided opportunity is not decided again" "$(code "$n" opportunity accept 1 "${opp[@]}")" 1
check "list by status" "$("$n" opportunity list --status open "${opp[@]}" | cut -c1-10)" "OPP-000003"
check "an unknown status is a usage error" "$(code "$n" opportunity list --status maybe "${opp[@]}")" 2
check "opportunity events" "$("$n" events --project Tide --db "$tmp/opp.db" | awk '$4 ~ /^Opportunity/ {print $4}' | sort | uniq -c | tr -s ' ' | tr '\n' ';')" \
  " 1 OpportunityAccepted; 1 OpportunityDismissed; 3 OpportunityFound;"
check "doctor checks opportunities against events" "$("$n" doctor --db "$tmp/opp.db" | grep -c '^ok    opportunit')" 2
check "replay rebuilds opportunities" "$("$n" doctor --replay --db "$tmp/opp.db" | grep -c '^ok    replay.* 3 opportunities, ')" 1
check "open opportunities wait in the inbox" "$("$n" inbox "${opp[@]}" | sed -n '/^Creative opportunities/,/^[A-Z]/p' | grep -o 'OPP-[0-9]*')" "OPP-000003"
"$n" autonomy set manual --reason "drafting alone" "${opp[@]}" >/dev/null
check "a manual project refuses an agent's discovery" "$(code "$n" opportunity discover --as agent:helper "${opp[@]}")" 1
"$n" export "$tmp/exp-opp" "${opp[@]}" >/dev/null
"$n" export "$tmp/exp-opp-public" --exclude-private "${opp[@]}" >/dev/null
check "export keeps each opportunity" "$(python3 -I -c 'import json,sys; print([json.loads(l)["status"] for l in open(sys.argv[1])])' "$tmp/exp-opp/opportunities.jsonl")" \
  "['accepted', 'dismissed', 'open']"
check "a public export leaves out pairs with private material" "$(wc -l < "$tmp/exp-opp-public/opportunities.jsonl" | tr -d ' ')" 1

# Subscriptions (N11.6, FR-DEL-004): an artifact declares what it watches
# (its theme tags or the entities it mentions); new material that carries a
# watched thing is compared with it when it arrives, and a match is recorded
# as an opportunity. One shared runtime with a cursor, not an agent per piece.
sub=(--db "$tmp/sub.db" --project Tide)
"$n" init --db "$tmp/sub.db" >/dev/null
"$n" project create Tide --db "$tmp/sub.db" >/dev/null
"$n" add --kind historical_hypothesis --title "Exiles kept the letters" --content "They kept every letter." --tag theme:exile "${sub[@]}" >/dev/null
"$n" add --kind research_note --title "Older note" --content "Written before the watch." --tag theme:exile "${sub[@]}" >/dev/null
"$n" entity add --kind character --name Irena --reality fictional "${sub[@]}" >/dev/null
"$n" entity mention CHR-000001 1 "${sub[@]}" >/dev/null
check "a subscription names what it watches" "$("$n" subscription add 1 --reason "follow the exile idea" "${sub[@]}" | head -1)" \
  "SUB-000001  active    HYP-000001 watches theme:exile, Irena (CHR-000001)"
check "only what the piece carries can be watched" "$(code "$n" subscription add 1 --watch theme:sea "${sub[@]}")" 1
check "an agent cannot declare a subscription" "$(code "$n" subscription add 1 --as agent:helper "${sub[@]}")" 1
check "material older than the subscription is left alone" "$("$n" subscription check "${sub[@]}")" "no new opportunities"
check "new material with a watched theme finds an opportunity" "$("$n" add --kind research_note --title "Port records" --content "Ship lists from 1953." --tag theme:exile "${sub[@]}" | tail -1)" \
  "found OPP-000001: HYP-000001 + NOT-000003 (SUB-000001 watches theme:exile for HYP-000001)"
"$n" add --kind observation --title "Irena at the station" --content "She waits for a train." "${sub[@]}" >/dev/null
check "a mention of a watched entity finds an opportunity" "$("$n" entity mention CHR-000001 4 "${sub[@]}" | tail -1)" \
  "found OPP-000002: HYP-000001 + OBS-000004 (SUB-000001 watches Irena (CHR-000001) for HYP-000001)"
check "unwatched material finds nothing" "$("$n" add --kind idea --title "Lighthouse" --content "A light at sea." --tag theme:sea "${sub[@]}" | grep -c '^found')" 0
check "json output stays clean" "$("$n" add --kind idea --title "Exile again" --content "More exile." --tag theme:exile --json "${sub[@]}" | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["alias"])')" "IDE-000006"
check "the runtime caught up already" "$("$n" subscription check "${sub[@]}")" "no new opportunities"
check "the opportunity says which subscription found it" "$("$n" opportunity get 1 "${sub[@]}" | grep '^why:')" \
  "why: HYP-000001 and NOT-000003 share theme:exile; SUB-000001 watches theme:exile for HYP-000001"
check "cancelling needs a reason" "$(code "$n" subscription cancel 1 "${sub[@]}")" 2
check "a cancelled subscription keeps its reason" "$("$n" subscription cancel 1 --reason "the idea is settled" "${sub[@]}" | grep '^cancelled')" \
  "cancelled at $("$n" subscription get 1 --json "${sub[@]}" | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["updated_at"])'): the idea is settled"
check "a cancelled subscription finds nothing" "$("$n" add --kind idea --title "Exile once more" --content "Still exile." --tag theme:exile "${sub[@]}" | grep -c '^found')" 0
check "a cancelled subscription is not cancelled again" "$(code "$n" subscription cancel 1 --reason again "${sub[@]}")" 1
check "list by status" "$("$n" subscription list --status cancelled "${sub[@]}" | cut -c1-20)" "SUB-000001  cancelle"
check "subscription events" "$("$n" events --project Tide --db "$tmp/sub.db" | awk '$4 ~ /^Subscription/ {print $4}' | sort | uniq -c | tr -s ' ' | tr '\n' ';')" \
  " 1 SubscriptionCancelled; 1 SubscriptionDeclared;"
check "doctor checks subscriptions against events" "$("$n" doctor --db "$tmp/sub.db" | grep -c '^ok    subscription')" 2
check "replay rebuilds subscriptions" "$("$n" doctor --replay --db "$tmp/sub.db" | grep -c '^ok    replay.* 3 opportunities, 1 subscriptions and')" 1
"$n" add --kind autobiographical_memory --title "My own exile" --content "A private memory." --tag theme:exile "${sub[@]}" >/dev/null
"$n" subscription add 8 --reason "my own story" "${sub[@]}" >/dev/null
"$n" export "$tmp/exp-sub" "${sub[@]}" >/dev/null
"$n" export "$tmp/exp-sub-public" --exclude-private "${sub[@]}" >/dev/null
check "export keeps each subscription" "$(python3 -I -c 'import json,sys; print([json.loads(l)["status"] for l in open(sys.argv[1])])' "$tmp/exp-sub/subscriptions.jsonl")" \
  "['cancelled', 'active']"
check "a public export leaves out a private piece's subscription" "$(wc -l < "$tmp/exp-sub-public/subscriptions.jsonl" | tr -d ' ')" 1

# Inferred author preferences (N11.4, FR-AUT-002, FR-AUT-003): an AI tool's
# guess about the author is kept apart from what the author said, with the
# evidence it rests on; the author edits, rejects, confirms or revokes it,
# and a guess that differs from a confirmed item never reaches the model.
inf=(--db "$tmp/inf.db" --project Reed)
"$n" init --db "$tmp/inf.db" >/dev/null
"$n" project create Reed --db "$tmp/inf.db" >/dev/null
"$n" add --kind idea --title "Storm page" --content "Short lines in a storm." "${inf[@]}" >/dev/null
"$n" add --kind autobiographical_memory --title "My diary" --content "A private memory." "${inf[@]}" >/dev/null
"$n" author add --kind constraint --text "Keep dialogue short" --scope dialogue "${inf[@]}" >/dev/null
check "an agent's inference is held, with its evidence" "$("$n" inference add --text "Likes storms as omens." --evidence 1 --as agent:helper "${inf[@]}" | head -2 | tr '\n' ';')" \
  "INF-000001  held       preference: Likes storms as omens.;evidence: IDE-000001 (artifact);"
check "an inference may say which confirmed item it differs from" "$("$n" inference add --text "Long speeches" --scope dialogue --evidence 1 --differs-from AUT-000001 --as agent:helper "${inf[@]}" | grep '^differs')" \
  "differs from: AUT-000001"
check "an inference needs evidence" "$(code "$n" inference add --text x --as agent:helper "${inf[@]}")" 2
check "the author does not infer about themselves" "$(code "$n" inference add --text x --evidence 1 "${inf[@]}")" 1
check "private evidence is refused to an agent" "$("$n" inference add --text "Hides the diary" --evidence 2 --as agent:helper "${inf[@]}" 2>&1 | head -1)" \
  "nabokov: a piece of evidence is private material, and the author has not allowed AI tools to read it (FR-AUT-005)"
"$n" autonomy set manual --reason "drafting alone" "${inf[@]}" >/dev/null
check "a manual project refuses an agent's inference" "$(code "$n" inference add --text x --evidence 1 --as agent:helper "${inf[@]}")" 1
"$n" autonomy set approval --reason "back to work" "${inf[@]}" >/dev/null
check "the context package shows confirmed items first" "$("$n" context build --objective "write the storm" "${inf[@]}" | grep -A6 '^## Author model' | grep '^- ' | tr '\n' ';')" \
  "- AUT-000001 constraint (dialogue): Keep dialogue short [confirmed];- INF-000001 preference: Likes storms as omens. [inferred, not confirmed; evidence IDE-000001];"
check "a confirmed item wins over an inference that differs (FR-AUT-003)" "$("$n" context build --objective "write the storm" "${inf[@]}" | grep 'INF-000002')" \
  "- INF-000002: differs from confirmed AUT-000001, which wins (FR-AUT-003)"
check "context json carries the author model" "$("$n" context build --objective "write the storm" --json "${inf[@]}" | python3 -I -c 'import json,sys; print([l["alias"]+" "+l["standing"] for l in json.load(sys.stdin)["author_model"]])')" \
  "['AUT-000001 confirmed', 'INF-000001 inferred']"
check "an agent cannot reject an inference" "$(code "$n" inference reject 2 --reason x --as agent:other "${inf[@]}")" 1
check "rejecting needs a reason" "$(code "$n" inference reject 2 "${inf[@]}")" 2
check "the author rejects an inference and the record stays" "$("$n" inference reject 2 --reason "I like them short" "${inf[@]}" >/dev/null; "$n" inference get 2 "${inf[@]}" | head -1)" \
  "INF-000002  rejected   preference (dialogue): Long speeches"
check "a rejected guess is not made again" "$("$n" inference add --text "long speeches." --evidence 1 --as agent:helper "${inf[@]}" 2>&1 | head -1)" \
  "nabokov: the author rejected this as INF-000002: I like them short"
check "the author edits an inference" "$("$n" inference change 1 --text "Storms carry the plot" "${inf[@]}" | head -1)" \
  "INF-000001  held       preference: Storms carry the plot"
check "confirming makes a confirmed item in the author's name" "$("$n" inference confirm 1 "${inf[@]}" | head -1)" \
  "confirmed INF-000001 as AUT-000002, in your name"
check "a confirmed inference is not changed again" "$(code "$n" inference change 1 --text x "${inf[@]}")" 1
"$n" inference add --text "Prefers night scenes" --evidence 1 --as agent:helper "${inf[@]}" >/dev/null
check "only the author or its maker revokes it" "$(code "$n" inference revoke 3 --reason x --as agent:other "${inf[@]}")" 1
check "the agent that made it revokes it" "$(code "$n" inference revoke 3 --reason "a wrong guess" --as agent:helper "${inf[@]}")" 0
check "list by status" "$("$n" inference list --status confirmed "${inf[@]}" | cut -c1-21)" "INF-000001  confirmed"
check "inference events" "$("$n" events --project Reed --db "$tmp/inf.db" | awk '$4 ~ /^AuthorInference/ {print $4}' | sort | uniq -c | tr -s ' ' | tr '\n' ';')" \
  " 1 AuthorInferenceChanged; 1 AuthorInferenceConfirmed; 3 AuthorInferenceRecorded; 1 AuthorInferenceRejected; 1 AuthorInferenceRevoked;"
check "doctor checks inferences against events" "$("$n" doctor --db "$tmp/inf.db" | grep -c '^ok    inference')" 2
check "replay rebuilds inferences" "$("$n" doctor --replay --db "$tmp/inf.db" | grep -c '^ok    replay.* 3 inferences)')" 1
"$n" privacy allow-agents --reason "for this test" "${inf[@]}" >/dev/null
"$n" inference add --text "Writes from memory" --evidence 2 --as agent:helper "${inf[@]}" >/dev/null
"$n" export "$tmp/exp-inf" "${inf[@]}" >/dev/null
"$n" export "$tmp/exp-inf-public" --exclude-private "${inf[@]}" >/dev/null
check "export keeps each inference" "$(python3 -I -c 'import json,sys; print([json.loads(l)["status"] for l in open(sys.argv[1])])' "$tmp/exp-inf/author_inferences.jsonl")" \
  "['confirmed', 'rejected', 'revoked', 'held']"
check "a public export leaves out an inference that rests on private material" "$(wc -l < "$tmp/exp-inf-public/author_inferences.jsonl" | tr -d ' ')" 3

# Nested compositions (N12.4, FR-CMP-005): a composition holds another
# (a chapter inside an act) by its CMP alias. A composition never holds
# itself, directly or through the ones it holds, and is never pinned;
# a manuscript made from the outer one reads the inner ones in order.
nst=(--db "$tmp/nst.db" --project Loom)
"$n" init --db "$tmp/nst.db" >/dev/null
"$n" project create Loom --db "$tmp/nst.db" >/dev/null
"$n" add --kind idea --title "Harbour" --content "Boats at dawn." "${nst[@]}" >/dev/null
"$n" add --kind idea --title "Storm" --content "Rain on the sea." "${nst[@]}" >/dev/null
"$n" composition create --title "Chapter one" --form chapter "${nst[@]}" >/dev/null
"$n" composition create --title "Act one" --form act "${nst[@]}" >/dev/null
"$n" composition create --title "The book" --form manuscript "${nst[@]}" >/dev/null
"$n" composition add 1 1 "${nst[@]}" >/dev/null
"$n" composition add 1 2 "${nst[@]}" >/dev/null
check "a chapter goes inside an act" "$("$n" composition add 2 CMP-000001 --note opening "${nst[@]}" | sed -n 2p)" \
  "  1. CMP-000001  Chapter one  (a composition)"
check "an act inside its own chapter is refused" "$("$n" composition add 1 CMP-000002 "${nst[@]}" 2>&1 | head -1)" \
  "nabokov: CMP-000002 already holds CMP-000001, so CMP-000001 cannot hold CMP-000002: that would be a cycle (FR-CMP-005)"
"$n" composition add 3 CMP-000002 "${nst[@]}" >/dev/null
check "a longer cycle is refused" "$(code "$n" composition add 1 CMP-000003 "${nst[@]}")" 1
check "a composition never holds itself" "$("$n" composition add 1 CMP-000001 "${nst[@]}" 2>&1 | head -1)" \
  "nabokov: CMP-000001 cannot hold itself"
check "a nested composition takes no pin" "$(code "$n" composition add 3 CMP-000001 --pin-current "${nst[@]}")" 2
check "a nested item is not pinned later" "$("$n" composition pin 2 1 current "${nst[@]}" 2>&1 | head -1)" \
  "nabokov: item 1 is a composition; only artifacts are pinned"
check "show says where a composition sits" "$("$n" composition show 1 "${nst[@]}" | sed -n 2p)" 'inside: CMP-000002 "Act one" at 1'
check "show --json names the inner composition" "$("$n" composition show 2 --json "${nst[@]}" | python3 -I -c 'import json,sys; i=json.load(sys.stdin)["items"][0]; print(i["alias"], i["kind"], "artifact_id" in i)')" \
  "CMP-000001 composition False"
check "a manuscript reads nested compositions in order" "$("$n" composition export 3 "${nst[@]}" | grep '^  - ' | tr '\n' ';')" \
  "  - IDE-000001@1;  - IDE-000002@1;"
check "doctor checks nesting" "$("$n" doctor --db "$tmp/nst.db" | grep -c '^ok    nested compositions without cycles')" 1
check "replay rebuilds nested compositions" "$("$n" doctor --replay --db "$tmp/nst.db" | grep -c '^ok    replay.* 3 compositions,')" 1
"$n" export "$tmp/exp-nst" "${nst[@]}" >/dev/null
check "export names the inner composition" "$(python3 -I -c 'import json,sys; c=[json.loads(l) for l in open(sys.argv[1])][1]; print(c["items"][0]["composition"], c["items"][0]["artifact"])' "$tmp/exp-nst/compositions.jsonl")" \
  "CMP-000001 None"
"$n" add --kind autobiographical_memory --title "A boat" --content "A private memory." "${nst[@]}" >/dev/null
"$n" composition add 1 3 "${nst[@]}" >/dev/null
"$n" export "$tmp/exp-nst-public" --exclude-private "${nst[@]}" >/dev/null
check "a public export keeps nested items and leaves out private ones" "$(python3 -I -c 'import json,sys; print([len(json.loads(l)["items"]) for l in open(sys.argv[1])])' "$tmp/exp-nst-public/compositions.jsonl")" \
  "[2, 1, 1]"

# Possible worlds (N12.1, FR-STM-003, spec 15.6): an experiment such as
# another ending lives in possible:NAME. Canon views (the entity view,
# relation and statement lists, the timeline, contradictions) and context
# packages leave it out unless it is named or --with-possible asks for it.
pw=(--db "$tmp/pw.db" --project Fork)
"$n" init --db "$tmp/pw.db" >/dev/null
"$n" project create Fork --db "$tmp/pw.db" >/dev/null
"$n" add --kind idea --title "Marek leaves" --content "Marek takes the night train." "${pw[@]}" >/dev/null
"$n" entity add --kind character --name Marek --reality fictional "${pw[@]}" >/dev/null
"$n" entity add --kind character --name Ilse --reality fictional "${pw[@]}" >/dev/null
"$n" relation add CHR-000001 trusts CHR-000002 --from 1951 --to 1953 "${pw[@]}" >/dev/null
"$n" relation add CHR-000001 marries CHR-000002 --world possible:if-marek-stays --from 1954 "${pw[@]}" >/dev/null
"$n" statement add CHR-000001 lives_in --value Vienna --from 1950 "${pw[@]}" >/dev/null
"$n" statement add CHR-000001 lives_in --value Lisbon --world possible:if-marek-stays --from 1950 "${pw[@]}" >/dev/null
"$n" statement add CHR-000001 dies_in --value 1960 --world possible:draft-b "${pw[@]}" >/dev/null
check "world list shows canon worlds first, then possible ones" "$("$n" world list "${pw[@]}" | tr '\n' ';')" \
  "fictional  1 statement, 1 relationship;possible:draft-b  1 statement  (possible: kept out of canon views);possible:if-marek-stays  1 statement, 1 relationship  (possible: kept out of canon views);"
check "statement list leaves out possible worlds" "$("$n" statement list "${pw[@]}" | cut -c1-10 | tr '\n' ' ')" "STM-000001 "
check "statement list --with-possible shows them" "$("$n" statement list --with-possible "${pw[@]}" | cut -c1-10 | tr '\n' ' ')" "STM-000001 STM-000002 STM-000003 "
check "a possible world is shown when named" "$("$n" statement list --world possible:draft-b "${pw[@]}" | cut -c1-10)" "STM-000003"
check "relation list leaves out possible worlds" "$("$n" relation list "${pw[@]}" | cut -c1-10 | tr '\n' ' ')" "REL-000001 "
check "relation list --with-possible shows them" "$("$n" relation list --with-possible "${pw[@]}" | cut -c1-10 | tr '\n' ' ')" "REL-000001 REL-000002 "
check "the entity view keeps possible worlds apart and names them" "$("$n" entity get CHR-000001 "${pw[@]}" | grep -c 'Lisbon\|marries'; "$n" entity get CHR-000001 "${pw[@]}" | grep '^in possible')" \
  "0
in possible worlds, left out above: possible:draft-b, possible:if-marek-stays (see world list and statement list --world NAME)"
check "the timeline leaves out possible worlds" "$("$n" timeline "${pw[@]}" | grep -c possible)" 0
check "the timeline --with-possible shows them" "$("$n" timeline --with-possible "${pw[@]}" | grep -c 'possible:if-marek-stays')" 2
check "statements in different worlds do not conflict" "$("$n" contradictions --with-possible "${pw[@]}")" "no contradictions found"
check "a context package never holds a possible world" "$("$n" context build --objective "write Marek's last day" --artifact 1 "${pw[@]}" | grep -c 'Lisbon\|possible:')" 0
check "world list --json" "$("$n" world list --entity CHR-000002 --json "${pw[@]}")" \
  '[{"world":"fictional","possible":false,"relationships":1,"statements":0},{"world":"possible:if-marek-stays","possible":true,"relationships":1,"statements":0}]'
"$n" export "$tmp/exp-pw" "${pw[@]}" >/dev/null
check "export keeps possible worlds" "$(grep -c 'possible:' "$tmp/exp-pw/statements.jsonl")" 2

# Character knowledge and beliefs (N12.2, FR-STM-002, spec 15.3): what a
# character or the reader holds, against the fiction. A belief can say how
# it was learned (told by whom, witnessed, inferred, suspects, could
# discover); `knowledge` sorts it into knows, mistaken, unconfirmed and
# within reach, and lists what they do not know.
kn=(--db "$tmp/kn.db" --project Letters)
"$n" init --db "$tmp/kn.db" >/dev/null
"$n" project create Letters --db "$tmp/kn.db" >/dev/null
for who in Ilse Marek Vera; do "$n" entity add --kind character --name "$who" --reality fictional "${kn[@]}" >/dev/null; done
"$n" entity add --kind object --name Letter --reality fictional "${kn[@]}" >/dev/null
"$n" statement add CHR-000002 "is loyal to" CHR-000001 "${kn[@]}" >/dev/null
"$n" statement add CHR-000003 wrote OBJ-000004 "${kn[@]}" >/dev/null
"$n" statement add OBJ-000004 year --value 1949 "${kn[@]}" >/dev/null
"$n" statement add CHR-000002 "brother of" CHR-000003 "${kn[@]}" >/dev/null
"$n" statement add CHR-000002 "is loyal to" CHR-000001 --not --world belief:CHR-000001 "${kn[@]}" >/dev/null
"$n" statement add CHR-000003 wrote OBJ-000004 --world belief:CHR-000001 --basis told --told-by CHR-000003 "${kn[@]}" >/dev/null
"$n" statement add OBJ-000004 year --value 1951 --world belief:CHR-000001 --basis suspects "${kn[@]}" >/dev/null
"$n" statement add CHR-000002 loves CHR-000003 --world belief:CHR-000001 "${kn[@]}" >/dev/null
"$n" statement add CHR-000002 "brother of" CHR-000003 --world belief:CHR-000001 --basis could-discover "${kn[@]}" >/dev/null
"$n" statement add CHR-000003 wrote OBJ-000004 --world reader --basis suspects "${kn[@]}" >/dev/null
check "true in the fiction and false in a belief are two statements" "$("$n" statement list --entity CHR-000002 "${kn[@]}" | grep -c 'is_loyal_to')" 2
check "a statement shows who told it" "$("$n" statement get STM-000006 "${kn[@]}" | head -1)" \
  "STM-000006  CHR-000003 Vera wrote OBJ-000004 Letter  [belief:CHR-000001, unverified, told by CHR-000003 Vera]"
check "knowledge sums up a character against the fiction" "$("$n" knowledge CHR-000001 "${kn[@]}" | head -1)" \
  "Ilse (CHR-000001) against the fiction: 1 knows, 2 mistaken, 1 unconfirmed, 1 within reach"
check "knowledge lists each finding in order" "$("$n" knowledge CHR-000001 "${kn[@]}" | grep -v '^  ' | tail -n +2)" \
  "Ilse knows STM-000006: the fiction agrees (STM-000002)
Ilse is mistaken in STM-000005: the fiction says otherwise (STM-000001)
Ilse is mistaken in STM-000007: the fiction says otherwise (STM-000003)
Ilse believes STM-000008, which the fiction does not settle
Ilse could find out STM-000009, which is true (STM-000004)"
check "the reader's knowledge, with what they do not know" "$("$n" knowledge reader "${kn[@]}" | grep -v '^  ')" \
  "The reader against the fiction: 1 suspects rightly, 3 unaware
The reader suspects STM-000010, rightly: the fiction agrees (STM-000002)
The reader does not know STM-000001
The reader does not know STM-000003
The reader does not know STM-000004"
check "knowledge --json counts" "$("$n" knowledge CHR-000001 --json "${kn[@]}" | python3 -c 'import json,sys; print(json.load(sys.stdin)["counts"])')" \
  "{'knows': 1, 'suspects_rightly': 0, 'mistaken': 2, 'unconfirmed': 1, 'within_reach': 1, 'unaware': 0}"
out="$("$n" knowledge OBJ-000004 "${kn[@]}" 2>&1)"; code=$?
check "only a character or a person holds beliefs" "$code $(echo "$out" | head -1)" "2 nabokov: only a character or a person holds beliefs: OBJ-000004"
out="$("$n" statement add CHR-000003 wrote OBJ-000004 --basis told "${kn[@]}" 2>&1)"; code=$?
check "a basis is refused outside belief and reader worlds" "$code $(echo "$out" | head -1)" \
  "2 nabokov: how it was learned (--basis) is for a belief world or the reader's knowledge, not fictional"
out="$("$n" statement add CHR-000003 wrote OBJ-000004 --world reader --basis witnessed --told-by CHR-000003 "${kn[@]}" 2>&1)"; code=$?
check "who told them goes with --basis told" "$code $(echo "$out" | head -1)" "2 nabokov: who told them (--told-by) goes with --basis told"
out="$("$n" statement add CHR-000003 wrote OBJ-000004 --world belief:CHR-000001 --basis told --told-by CHR-000001 "${kn[@]}" 2>&1)"; code=$?
check "nobody tells themselves" "$code $(echo "$out" | head -1)" "2 nabokov: someone does not tell themselves: CHR-000001"
check "doctor checks bases" "$("$n" doctor "${kn[@]}" | grep 'statement bases')" "ok    statement bases fit their worlds"
# N12.5: entity numbers are shared by every kind, so a prefix must be the
# entity's own; OBJ-000001 does not quietly find the character CHR-000001.
check "a wrong entity prefix is refused" "$("$n" entity get OBJ-000001 "${kn[@]}" 2>&1; echo "exit $?")" "nabokov: no entity OBJ-000001: number 1 is CHR-000001, a character
exit 1"
check "a wrong prefix in a statement is refused" "$(code "$n" statement add LOC-000001 wrote OBJ-000004 "${kn[@]}")" 1
"$n" export "$tmp/exp-kn" "${kn[@]}" >/dev/null
check "export keeps how a belief was learned" "$(grep -c '"basis":"told","told_by":"CHR-000003"' "$tmp/exp-kn/statements.jsonl")" 1

# Search by meaning (N12.3, FR-SRCH-007, ADR 0014): an optional index, off
# until the author builds it with an embedding model. The offline mock
# embeds by words, so texts that share words are found together.
mn=(--db "$tmp/mn.db" --project Sea)
"$n" init --db "$tmp/mn.db" >/dev/null
"$n" project create Sea --db "$tmp/mn.db" >/dev/null
"$n" add --kind scene_draft --title "The ferry at night" --content "The ferry crossed the dark harbour while Vera watched the lamp." "${mn[@]}" >/dev/null
"$n" add --kind idea --title "Lighthouse keeper" --content "A keeper writes letters to the sea." "${mn[@]}" >/dev/null
"$n" add --kind autobiographical_memory --title "My grandmother" --content "She kept a lamp by the window." "${mn[@]}" >/dev/null
check "search by meaning is off by default" "$("$n" meaning status "${mn[@]}")" \
  "search by meaning is off: nothing is indexed (nabokov meaning index --model PROVIDER/MODEL)"
check "searching before indexing says how to turn it on" "$(code "$n" meaning search ferry "${mn[@]}")" 2
check "indexing needs an embedding model" "$("$n" meaning index --model mock/mock-small "${mn[@]}" 2>&1 | head -1)" \
  "nabokov: mock has no embedding model mock-small; it has mock-embed"
check "indexing embeds every artifact" "$("$n" meaning index --model mock/mock-embed "${mn[@]}")" "mock/mock-embed: embedded 3, already current 0"
check "indexing again embeds nothing new" "$("$n" meaning index --model mock/mock-embed --json "${mn[@]}")" \
  '{"model":"mock/mock-embed","embedded":0,"current":3,"private_left_out":0}'
check "search by meaning ranks by score" "$("$n" meaning search ferry "${mn[@]}")" "by meaning with mock/mock-embed:
0.333  SCN-000001  The ferry at night"
check "nothing in common finds nothing" "$("$n" meaning search zebra "${mn[@]}" | tail -1)" "no artifacts"
"$n" revise 1 --content "The ferry left at dawn." "${mn[@]}" >/dev/null
check "a changed artifact is left out until indexed again" "$("$n" meaning search lamp "${mn[@]}" | tail -1)" \
  "left out: 1 changed since they were embedded; run nabokov meaning index --model mock/mock-embed"
check "the status counts what changed" "$("$n" meaning status "${mn[@]}")" "mock/mock-embed: 2 current, 1 changed since, 0 not embedded"
"$n" meaning index --model mock/mock-embed "${mn[@]}" >/dev/null
check "search --json" "$("$n" meaning search "letters keeper" --limit 1 --json "${mn[@]}" | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d["hits"][0]["alias"], d["hits"][0]["score"], d["stale"], d["missing"])')" \
  "IDE-000002 0.64 0 0"
check "the limit is checked" "$(code "$n" meaning search ferry --limit 0 "${mn[@]}")" 2
check "doctor checks vectors" "$("$n" doctor "${mn[@]}" | grep 'meaning vectors')" "ok    meaning vectors fit their models"
check "dropping the index changes nothing else" "$("$n" meaning drop --model mock/mock-embed "${mn[@]}"; "$n" list "${mn[@]}" | wc -l | tr -d ' ')" \
  "dropped 3 vectors; nothing else changed
3"
"$n" export "$tmp/exp-mn" "${mn[@]}" >/dev/null
check "the index is not exported" "$(ls "$tmp/exp-mn" | grep -c embedding)" 0

# Remote mode (N13.3, FR-WEB-005..008; design/remote-access.md): sign-in by
# link through the test outbox, which writes links to a file and sends
# nothing. curl plays the reverse proxy (Host and X-Forwarded-For) and the
# browser (the cookie). Addresses are made up (example.org).
rdb="$tmp/rm.db"; "$n" init --db "$rdb" >/dev/null; "$n" project create Harbour --db "$rdb" >/dev/null
check "remote mode needs an author's address" "$(code "$n" serve --db "$rdb" --port 0 --public-url https://nabokov.example.org --sender outbox)" 2
check "remote mode needs a sender" "$(code "$n" serve --db "$rdb" --port 0 --public-url https://nabokov.example.org --sign-in-to author@example.org)" 2
check "remote mode has no real sender yet" "$(code "$n" serve --db "$rdb" --port 0 --public-url https://nabokov.example.org --sign-in-to author@example.org --sender sendmail)" 2
check "remote mode needs https" "$(code "$n" serve --db "$rdb" --port 0 --public-url http://nabokov.example.org --sign-in-to author@example.org --sender outbox)" 2
"$n" serve --db "$rdb" --port 0 --public-url https://nabokov.example.org --sign-in-to author@example.org --sender outbox --requests 17 >"$tmp/rm.out" 2>"$tmp/rm.err" & spid=$!
for _ in $(seq 50); do grep -q '^trial sender' "$tmp/rm.out" && break; sleep 0.1; done
port="$(sed -n 's|^serving https://nabokov.example.org/ through http://127.0.0.1:\([0-9]*\)/ (remote mode.*$|\1|p' "$tmp/rm.out")"
check "remote mode prints both addresses" "$([ -n "$port" ] && echo yes)" yes
check "remote mode says the outbox sends nothing" "$(sed -n 2p "$tmp/rm.out")" "trial sender: links are written to $rdb.outbox.txt and sent to no one"
R="http://127.0.0.1:$port"
rweb() { curl -s --max-time 5 -H "Host: nabokov.example.org" "$@"; }
rstatus() { rweb -o /dev/null -w '%{http_code}' "$@"; }
check "remote refuses another host" "$(curl -s --max-time 5 -o /dev/null -w '%{http_code}' "$R/sign-in")" 403
check "remote sends a page without a session to sign in" "$(rweb -o /dev/null -w '%{http_code} %{redirect_url}' "$R/projects/Harbour")" "303 $R/sign-in"
check "remote refuses a change without a session" "$(rstatus --data "key=x&kind=constraint&text=t" "$R/projects/Harbour/author")" 403
check "remote shows the sign-in page" "$(rweb "$R/sign-in" | grep -o 'Send me a link')" "Send me a link"
same="If that address can sign in, a link is on its way. It works once, for 15 minutes."
check "remote answers a stranger the same way" "$(rweb -H 'X-Forwarded-For: 198.51.100.7' --data-urlencode 'address=someone@example.org' "$R/sign-in" | grep -o "$same")" "$same"
check "remote sends a stranger nothing" "$([ -e "$rdb.outbox.txt" ] && echo sent || echo nothing)" nothing
check "remote answers the author the same way" "$(rweb --data-urlencode 'address=Author@example.org' "$R/sign-in" | grep -o "$same")" "$same"
tok="$(grep -o 'https://nabokov.example.org/sign-in/confirm?token=[0-9a-f]*' "$rdb.outbox.txt" | tail -1 | sed 's/.*token=//')"
check "remote writes one link to the outbox" "$(grep -c '^To: email:author@example.org$' "$rdb.outbox.txt") ${#tok}" "1 64"
check "remote opening the link only shows a button" "$(rweb "$R/sign-in/confirm?token=$tok" | grep -o 'Sign in on this device')" "Sign in on this device"
check "remote refuses a confirm from another site" "$(rstatus -H 'Origin: https://evil.example' --data "token=$tok" "$R/sign-in/confirm")" 403
rweb -D "$tmp/rm.h" -o /dev/null -H 'Origin: https://nabokov.example.org' --data "token=$tok" "$R/sign-in/confirm"
cookie="$(grep -io '__Host-nabokov_session=[0-9a-f]*' "$tmp/rm.h")"
check "remote signs in with a guarded cookie" "$(head -1 "$tmp/rm.h" | tr -d '\r') $(grep -io 'set-cookie: __Host-nabokov_session=[0-9a-f]\{64\}; Max-Age=2592000; Path=/; Secure; HttpOnly; SameSite=Lax' "$tmp/rm.h" | wc -l | tr -d ' ')" "HTTP/1.1 303 See Other 1"
check "remote link works only once" "$(rweb --data "token=$tok" "$R/sign-in/confirm" | grep -o 'This link no longer works. Ask for a new one.')" "This link no longer works. Ask for a new one."
check "remote shows pages with a session" "$(rstatus -H "Cookie: $cookie" "$R/projects/Harbour")" 200
fkey="$(rweb -H "Cookie: $cookie" "$R/projects/Harbour/author" | grep -o 'name="key" value="[0-9a-f]*"' | head -1 | cut -d'"' -f4)"
check "remote forms carry the session's form key" "${#fkey}" 64
check "remote refuses a change with a wrong form key" "$(rstatus -H "Cookie: $cookie" --data "key=0000&kind=constraint&text=Bells+at+dawn" "$R/projects/Harbour/author")" 403
check "remote makes a change with the form key" "$(rstatus -H "Cookie: $cookie" -H 'Origin: https://nabokov.example.org' --data "key=$fkey&kind=constraint&text=Bells+at+dawn" "$R/projects/Harbour/author")" 303
check "remote sign-out page has a button" "$(rweb -H "Cookie: $cookie" "$R/sign-out" | grep -o 'Sign out of this device')" "Sign out of this device"
check "remote signs out" "$(rweb -o /dev/null -w '%{http_code} %{redirect_url}' -H "Cookie: $cookie" --data "key=$fkey" "$R/sign-out")" "303 $R/sign-in"
check "remote refuses a signed-out session" "$(rstatus -H "Cookie: $cookie" "$R/projects/Harbour")" 303
wait "$spid"; check "remote stops after --requests" "$?" 0
check "remote says nothing on stderr" "$(cat "$tmp/rm.err")" ""
check "remote change is the author's" "$("$n" author list --project Harbour --db "$rdb" | grep -c 'Bells at dawn')" 1
check "remote keeps no token, only hashes" "$(python3 -I -c 'import sqlite3,sys; c=sqlite3.connect(sys.argv[1]); t=sys.argv[2]; rows=[str(r) for tb in ("signin_links","signin_sessions","signin_log") for r in c.execute("select * from "+tb)]; print(sum(t in r for r in rows), sum(sys.argv[3] in r for r in rows))' "$rdb" "$tok" "${cookie#*=}")" "0 0"
check "web sessions lists the session" "$("$n" web sessions --db "$rdb" | grep -o '^1  signed out  author@example.org  started ')" "1  signed out  author@example.org  started "
check "web sessions --log keeps the asks" "$("$n" web sessions --log --json --db "$rdb" | python3 -I -c 'import json,sys; print(" ".join(e["what"]+":"+e["outcome"] for e in json.load(sys.stdin)["log"]))')" \
  "asked:not allowed asked:sent by outbox started: ended:signed out on the web"
check "web sign-out needs --all or --session" "$(code "$n" web sign-out --db "$rdb")" 2
check "web sign-out --all with none open" "$("$n" web sign-out --all --db "$rdb")" "signed out 0 sessions"
check "web sign-out of an unknown session" "$(code "$n" web sign-out --session 9 --db "$rdb")" 1

# FR-CON-001: every event the runs above wrote matches its JTD contract
# (docs/src/contracts/). The damaged copies made for doctor are left out.
contract_dbs=()
for db in demo.db demo.db.mcp cmp.db conv.db ctx.db rev.db saffron.db other.db fresh.db ent.db aut.db prp.db pol.db run.db plan.db fbk.db mdl.db cnd.db opp.db sub.db inf.db nst.db pw.db kn.db mn.db; do
  [ -f "$tmp/$db" ] && contract_dbs+=("$tmp/$db")
done
contracts_out="$(python3 -I "$here/../../tools/contracts/jtd.py" && \
  python3 -I "$here/../../tools/contracts/check_events.py" "$here/../../docs/src/contracts" "${contract_dbs[@]}")" || fail=1
echo "$contracts_out"
# FR-CON-004: every export made above matches the export contracts, and a
# newer major format version is refused with a message.
contract_exports=()
for e in exp exp-again exp-conv exp-cmp exp-rev exp-ctx exp-pub saffron-export exp-ent exp-rel exp-stm exp-aut exp-prp exp-pol exp-run exp-run-public exp-plan exp-plan-public exp-fbk exp-fbk-public exp-mdl exp-cnd exp-opp exp-opp-public exp-sub exp-sub-public exp-inf exp-inf-public exp-nst exp-nst-public exp-pw exp-kn exp-mn; do
  [ -d "$tmp/$e" ] && contract_exports+=("$tmp/$e")
done
python3 -I "$here/../../tools/contracts/check_export.py" "$here/../../docs/src/contracts" "${contract_exports[@]}" || fail=1
cp -r "$tmp/exp" "$tmp/exp-v2"
sed -i.orig 's/"format_version": 1/"format_version": 2/' "$tmp/exp-v2/manifest.json"
check "export contract refuses a newer format version" \
  "$(python3 -I "$here/../../tools/contracts/check_export.py" "$here/../../docs/src/contracts" "$tmp/exp-v2" | grep -c 'newer than 1')" 1
# FR-CON-002: every read command's --json output matches its contract,
# on a small synthetic project built for the purpose.
bash "$here/../../tools/contracts/cli_samples.sh" "$n" "$tmp/cli-samples" || fail=1
python3 -I "$here/../../tools/contracts/check_cli.py" "$here/../../docs/src/contracts" "$tmp/cli-samples" || fail=1
# NFR-007: local-first. The same run of nearly every command, under strace,
# opens no internet socket (IPv4 or IPv6). Only `web` binds one, when asked.
if command -v strace >/dev/null 2>&1; then
  strace -f -qq -e trace=socket,connect -o "$tmp/net.trace" \
    bash "$here/../../tools/contracts/cli_samples.sh" "$n" "$tmp/net-samples" >/dev/null 2>&1
  check "no network without a provider or a binding" "$? $(grep -c 'AF_INET' "$tmp/net.trace")" "0 0"
else
  echo "skip no network without a provider or a binding: strace is not installed"
fi
# NFR-017 (N15.14): with the test clock (NABOKOV_TEST_CLOCK), the same run
# of the sample script twice writes the same ids, times and events.
rep="$(bash "$here/../../tools/contracts/repeatable.sh" "$n" "$tmp/repeat")"
check "the same script twice on the test clock writes the same data" "$(echo "$rep" | head -1)" same
check "the test clock starts where the script set it" "$(python3 -I -c '
import sqlite3, sys
print(sqlite3.connect(sys.argv[1]).execute("SELECT min(occurred_at) FROM domain_events").fetchone()[0][:11])' "$tmp/repeat/a/out/samples.db")" "2026-01-01T"
# FR-EVT-001 (N15.17): each command of the sample script writes exactly
# the events listed in tools/contracts/expected-events.txt; read commands
# write none.
repo="$(cd "$here/../.." && pwd)"
check "each sample command writes the expected events" \
  "$(python3 -I "$repo/tools/contracts/expected_events.py" "$tmp/repeat/a" "$repo" | diff - <(grep -v '^#' "$repo/tools/contracts/expected-events.txt") | head -6)" ""
# FR-CON-004 (N14): an export comes back with nabokov import. Every export
# above imports into a new database and passes doctor --replay, also the
# ones made with --exclude-private (the -public ones), which leave out every
# record and event about private material (N14.5). The sample project, which has every kind of record, exports again to the
# same files and its tables come back row for row (meaning vectors are not
# exported).
for e in "${contract_exports[@]}"; do
  name="$(basename "$e")"
  check "import $name" "$(code "$n" import "$e" --db "$tmp/back-$name.db")" 0
  check "imported $name passes doctor --replay" "$("$n" doctor --replay --db "$tmp/back-$name.db" | grep -c '^FAIL')" 0
done
"$n" export "$tmp/samples-export" --db "$tmp/cli-samples/samples.db" --project Samples >/dev/null
"$n" import "$tmp/samples-export" --db "$tmp/samples-back.db" >/dev/null
"$n" export "$tmp/samples-again" --db "$tmp/samples-back.db" --project Samples >/dev/null
check "export, import and export again give the same files" \
  "$(diff -r -x manifest.json -x README.md "$tmp/samples-export" "$tmp/samples-again" && echo same)" same
check "import brings back every row" "$(python3 -I - "$tmp/cli-samples/samples.db" "$tmp/samples-back.db" <<'PY'
import sqlite3, sys
a, b = sqlite3.connect(sys.argv[1]), sqlite3.connect(sys.argv[2])
tables = [r[0] for r in a.execute("SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'"
          " AND name NOT LIKE '%search%' AND name NOT IN ('schema_migrations', 'embeddings')")]
pid = a.execute("SELECT id FROM projects WHERE name = 'Samples'").fetchone()[0]
def rows(db, t):
    # Only the Samples project: init also made My novel in the original.
    cols = [c[1] for c in db.execute(f"PRAGMA table_info({t})")]
    where = " WHERE id = ?" if t == "projects" else " WHERE project_id = ?" if "project_id" in cols else ""
    return db.execute(f"SELECT * FROM {t}{where} ORDER BY 1, 2", (pid,) if where else ()).fetchall()
print(len(tables) > 25, [t for t in tables if rows(a, t) != rows(b, t)])
PY
)" "True []"
check "import finds the words again" "$("$n" search ferry --db "$tmp/samples-back.db" --project Samples | grep -c '^[A-Z]')" \
  "$("$n" search ferry --db "$tmp/cli-samples/samples.db" --project Samples | grep -c '^[A-Z]')"
check "import refuses the database it came from" "$("$n" import "$tmp/samples-export" --db "$tmp/cli-samples/samples.db" 2>&1 | grep -c 'already has the project Samples')" 1
check "import refuses a newer format version" "$("$n" import "$tmp/exp-v2" --db "$tmp/v2.db" 2>&1 | grep -c 'format version 2; this Nabokov reads version 1')" 1
cp -r "$tmp/samples-export" "$tmp/samples-changed"
sed -i 's/ferry/barge/' "$tmp/samples-changed/revisions.jsonl"
check "import refuses a changed file" "$("$n" import "$tmp/samples-changed" --db "$tmp/changed.db" 2>&1 | grep -c 'revisions.jsonl changed after the export')" 1
"$n" project create Elsewhere --db "$tmp/busy.db" >/dev/null
"$n" add --kind idea --title "Taken" --content "Uses event 1." --db "$tmp/busy.db" --project Elsewhere >/dev/null
check "import refuses event numbers that are taken" "$("$n" import "$tmp/samples-export" --db "$tmp/busy.db" 2>&1 | grep -c 'import into a new database')" 1
check "a refused import writes nothing" "$("$n" project list --db "$tmp/busy.db" | wc -l) $("$n" events --db "$tmp/busy.db" --project Elsewhere --json | python3 -I -c 'import json,sys; print(len(json.load(sys.stdin)))')" "1 2"
check "import needs a folder" "$(code "$n" import "$tmp/no-such-export" --db "$tmp/none.db") $([ -e "$tmp/none.db" ] && echo made || echo none)" "2 none"
# FR-CON-003: every MCP tool's input and output match their contracts, the
# input contracts agree with the server's published inputSchema, and input
# that breaks a contract is refused before anything changes.
python3 -I "$here/../../tools/contracts/mcp_samples.py" "$n" "$tmp/mcp-samples" || fail=1
python3 -I "$here/../../tools/contracts/check_mcp.py" "$n" "$here/../../docs/src/contracts" "$tmp/mcp-samples" || fail=1

exit $fail
