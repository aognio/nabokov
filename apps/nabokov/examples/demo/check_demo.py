"""Checks the loaded demo project against FR-DEMO-001 and FR-DEMO-002.

Usage: python3 -I check_demo.py path/to/nabokov DB
Prints one line per problem, or "demo ok" and the counts.
"""
import json
import subprocess
import sys

binary, db = sys.argv[1], sys.argv[2]
base = [binary, "--db", db, "--project", "The Saffron Table"]


def run(*args):
    out = subprocess.run(base + list(args) + ["--json"], capture_output=True, text=True, check=True)
    return json.loads(out.stdout)


listed = run("list")
full = [run("get", a["alias"]) for a in listed]
sources = {s["alias"]: s for s in run("source", "list")}
problems = []


def count(kind, **where):
    return sum(1 for a in full if a["kind"] == kind and all(a[k] == v for k, v in where.items()))


# FR-DEMO-001: everything the demo is meant to hold.
wanted = [
    ("research notes", count("research_note"), 3),
    ("historical hypotheses", count("historical_hypothesis"), 1),
    ("narrative hypotheses", count("narrative_hypothesis"), 1),
    ("dialogue variants", count("dialogue_fragment"), 2),
    ("philosophical notes", count("philosophical_concept"), 1),
    ("characters", count("character_insight"), 2),
    ("preferences", count("observation", subtype="preference"), 1),
    ("open questions", count("unresolved_question"), 2),
    ("scene drafts", count("scene_draft"), 3),
    ("approved decisions", count("authorial_decision", canon_status="approved"), 1),
    ("rejected alternatives", count("scene_draft", canon_status="rejected"), 1),
]
for name, have, need in wanted:
    if have < need:
        problems.append(f"{name}: {have}, want at least {need}")
if not any(s["type"] != "conversation" for s in sources.values()):
    problems.append("no references besides the conversation")
hypothetical_links = [l for a in full for l in a["links"] if l.get("epistemic") in ("hypothetical", "contested")]
if not hypothetical_links:
    problems.append("no hypothetical or contested relationship")

# A later scene that refers to the dinner.
dinner = {a["id"] for a in full if a["kind"] == "scene_draft" and a["canon_status"] == "approved"}
later = [
    a for a in full
    if a["kind"] == "scene_draft"
    and any(d["dimension"] == "fictional" and d["date"] > "2017-12" for d in a["dates"])
    and any(l["type"] == "references" and l.get("to_id") in dinner for l in a["links"])
]
if not later:
    problems.append("no later scene that refers to the dinner")

# FR-DEMO-002: every artifact has a status, and only sourced facts are
# supported: each supported artifact cites a source that is not the chat.
for a in full:
    if not a["epistemic_status"]:
        problems.append(f"{a['alias']}: no epistemic status")
    if a["epistemic_status"] == "supported":
        cited = [s for s in a["source_spans"] if sources.get(s["source"], {}).get("type") != "conversation"]
        if not cited:
            problems.append(f"{a['alias']}: supported but cites no source")
    if a["kind"] in ("historical_hypothesis", "narrative_hypothesis", "scene_draft", "dialogue_fragment",
                     "character_insight") and a["epistemic_status"] == "supported":
        problems.append(f"{a['alias']}: invention marked supported")

for p in problems:
    print("FAIL demo " + p)
if not problems:
    print(f"demo ok: {len(full)} artifacts, {len(sources)} sources")
