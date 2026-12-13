"""Keep the catalog table in docs/src/nabokov/actions.md in step with the binary.

Usage: python3 actions_doc.py PATH/TO/nabokov PATH/TO/actions.md [--check]

It reads every action with `nabokov action show NAME --json` and writes the
table rows of the page. With --check it changes nothing and fails when the
page and the catalog disagree. Needs nothing but the Python standard library.
"""
import json
import subprocess
import sys

WHO = {"any_actor": "author or agent", "agent_needs_approval": "agent needs approval",
       "author_only": "author only"}


def today(av):
    if av["status"] == "available":
        return "available: " + "; ".join(av["through"])
    if av["status"] == "partial":
        return "partial: " + "; ".join(av["through"]) + ". Not yet: " + av["missing"]
    return "not built: Planned in " + av["planned"]


def rows(program):
    ids = [a["id"] for a in json.loads(subprocess.check_output([program, "action", "list", "--json"]))]
    out = []
    for name in ids:
        a = json.loads(subprocess.check_output([program, "action", "show", name, "--json"]))
        out.append(f"| `{name}` | {a['description']} | {a['dimension']} | {WHO[a['authorization']]} "
                   f"| {today(a['availability'])} |")
    return out


def main(program, page, check):
    lines = open(page).read().split("\n")
    at = [k for k, line in enumerate(lines) if line.startswith("| `")]
    new = rows(program)
    if check:
        if [lines[k] for k in at] != new:
            sys.exit("actions.md: the catalog table differs from `nabokov action show`; run actions_doc.py")
        print("ok: the catalog table matches the binary")
        return
    lines[at[0]:at[-1] + 1] = new
    open(page, "w").write("\n".join(lines))


main(sys.argv[1], sys.argv[2], "--check" in sys.argv[3:])
