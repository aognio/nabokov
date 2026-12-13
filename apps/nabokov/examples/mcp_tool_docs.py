"""Write the MCP tool reference (docs/src/nabokov/mcp-tools.md) from a live run.

Usage: python3 mcp_tool_docs.py PATH/TO/nabokov > mcp-tools.md

It starts `nabokov mcp` on a fresh database, reads `tools/list`, and calls
each tool once with the example arguments below, so every example in the
page is a real request and a real reply. Ids, times and hashes are replaced
by placeholders so the page only changes when the tools do. Synthetic demo
text only. Needs nothing but the Python standard library.
"""
import json
import os
import re
import subprocess
import sys
import tempfile

# One example per tool, in the order they run (later ones use earlier data).
# Tools in AFTER_INDEX run last, in a second session, once the author's
# `nabokov meaning index` has built the optional index they read (N12.3).
AFTER_INDEX = {"meaning_search"}
EXAMPLES = [
    ("project_create", {"name": "Lighthouse"}),
    ("project_list", {}),
    ("artifact_create", {"project": "Lighthouse", "kind": "idea", "title": "The keeper's ledger",
                         "content": "The keeper writes the weather in a ledger nobody reads.",
                         "tags": ["theme:solitude"]}),
    ("project_get", {"project": "Lighthouse"}),
    ("artifact_get", {"project": "Lighthouse", "reference": "IDE-000001"}),
    ("artifact_search", {"project": "Lighthouse", "query": "ledger"}),
    ("artifact_update", {"project": "Lighthouse", "reference": "IDE-000001",
                         "content": "The keeper writes the weather in a ledger the sea reads.",
                         "add_tags": ["place:lighthouse"]}),
    ("artifact_get_history", {"project": "Lighthouse", "reference": "IDE-000001"}),
    ("capture_creative_contributions", {"project": "Lighthouse", "items": [
        {"kind": "scene_draft", "title": "Storm night", "content": "The lamp fails; the keeper reads the ledger aloud.",
         "links": [{"type": "expands", "to": "IDE-000001", "note": "The storm grows from the ledger."}]},
        {"kind": "unresolved_question", "title": "Who reads the ledger?", "content": "Does anyone ever read it?",
         "links": [{"type": "references", "to": "#1"}]}]}),
    ("artifact_link", {"project": "Lighthouse", "from": "QST-000003", "type": "references", "to": "IDE-000001"}),
    ("artifact_get_related", {"project": "Lighthouse", "reference": "IDE-000001", "depth": 2}),
    ("artifact_set_canon", {"project": "Lighthouse", "reference": "SCN-000002", "status": "candidate",
                            "reason": "The storm scene carries the ledger idea."}),
    ("source_create", {"project": "Lighthouse", "title": "Notes on coastal weather", "type": "book", "date": "1998"}),
    ("source_get", {"project": "Lighthouse", "reference": "SRC-000001"}),
    ("conversation_import", {"project": "Lighthouse", "format": "markdown", "text":
        "# Talk about the storm\n\n## Ana (2026-03-01 10:15)\n\nWhat if the lamp fails?\n\n"
        "## Claude\n\nThen the keeper reads the ledger aloud.\n"}),
    ("composition_create", {"project": "Lighthouse", "title": "Chapter one: the storm", "form": "chapter"}),
    ("composition_add_item", {"project": "Lighthouse", "composition": "CMP-000001", "artifact": "SCN-000002",
                              "note": "Opens the chapter."}),
    ("composition_get", {"project": "Lighthouse", "composition": "CMP-000001"}),
    ("entity_create", {"project": "Lighthouse", "kind": "character", "name": "The keeper",
                       "reality": "fictional", "aliases": ["Old Tom"],
                       "notes": "Keeps the lamp and the ledger."}),
    ("entity_mention", {"project": "Lighthouse", "entity": "CHR-000001", "artifact": "SCN-000002"}),
    ("entity_create", {"project": "Lighthouse", "kind": "character", "name": "The drowned sailor",
                       "reality": "fictional"}),
    ("entity_get", {"project": "Lighthouse", "query": "tom"}),
    ("relationship_create", {"project": "Lighthouse", "subject": "CHR-000001", "predicate": "is haunted by",
                             "object": "CHR-000002", "valid_from": "~1999", "status": "hypothetical",
                             "evidence": ["SCN-000002"], "context": "Since the storm."}),
    ("relationship_get", {"project": "Lighthouse", "reference": "REL-000001"}),
    ("relationship_list", {"project": "Lighthouse", "entity": "CHR-000001"}),
    ("statement_create", {"project": "Lighthouse", "subject": "CHR-000001", "predicate": "keeps",
                          "value": "a ledger of the weather", "status": "fictionally_established",
                          "supports": ["IDE-000001"]}),
    ("statement_get", {"project": "Lighthouse", "reference": "STM-000001"}),
    ("statement_search", {"project": "Lighthouse", "query": "ledger"}),
    ("contradictions_list", {"project": "Lighthouse"}),
    ("world_list", {"project": "Lighthouse"}),
    ("knowledge_compare", {"project": "Lighthouse", "holder": "reader"}),
    ("action_list", {"status": "partial", "dimension": "pragmatic"}),
    ("action_propose", {"project": "Lighthouse", "action": "suggest_connection",
                        "targets": ["QST-000003", "SCN-000002"],
                        "motivation": "The question asks who reads the ledger; the storm scene answers it.",
                        "observations": ["the keeper reads the ledger aloud in the storm"],
                        "benefit": "the question gets an answer the author can follow",
                        "risks": ["the author may want the question left open"]}),
    ("author_infer", {"project": "Lighthouse", "text": "Lets storms carry the turns of the plot",
                      "evidence": ["SCN-000002"], "scope": "part one"}),
    ("context_build", {"project": "Lighthouse", "objective": "Draft the scene after the storm",
                       "artifacts": ["SCN-000002"], "max_context_tokens": 1500}),
    ("meaning_search", {"project": "Lighthouse", "query": "the keeper's ledger"}),
]

UUID = re.compile(r"[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}")
TIME = re.compile(r"\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(\.\d+)?Z")
HASH = re.compile(r"\b[0-9a-f]{64}\b")


def scrub(text):
    return HASH.sub("<sha256>", TIME.sub("<time>", UUID.sub("<id>", text)))


def main(program):
    db = os.path.join(tempfile.mkdtemp(prefix="nabokov-docs-"), "n.db")
    lines = [{"jsonrpc": "2.0", "id": 0, "method": "initialize",
              "params": {"protocolVersion": "2025-06-18", "capabilities": {},
                         "clientInfo": {"name": "docs", "version": "1"}}},
             {"jsonrpc": "2.0", "method": "notifications/initialized"},
             {"jsonrpc": "2.0", "id": 1, "method": "tools/list"}]
    later = lines[:2]
    for i, (name, arguments) in enumerate(EXAMPLES):
        call = {"jsonrpc": "2.0", "id": 100 + i, "method": "tools/call",
                "params": {"name": name, "arguments": arguments}}
        (later if name in AFTER_INDEX else lines).append(call)
    run = subprocess.run([program, "mcp", "--db", db], input="\n".join(json.dumps(l) for l in lines) + "\n",
                         capture_output=True, text=True, check=True)
    replies = {r["id"]: r for r in map(json.loads, run.stdout.splitlines())}
    subprocess.run([program, "meaning", "index", "--model", "mock/mock-embed", "--db", db, "--project", "Lighthouse"],
                   capture_output=True, text=True, check=True)
    run = subprocess.run([program, "mcp", "--db", db], input="\n".join(json.dumps(l) for l in later) + "\n",
                         capture_output=True, text=True, check=True)
    replies.update({r["id"]: r for r in map(json.loads, run.stdout.splitlines())})
    tools = {t["name"]: t for t in replies[1]["result"]["tools"]}
    documented = [name for name, _ in EXAMPLES]
    missing = sorted(set(tools) - set(documented))
    if missing:
        sys.exit("no example for: " + ", ".join(missing))

    out = ["# MCP tool reference", "",
           "Generated by `apps/nabokov/examples/mcp_tool_docs.py` from a live run of",
           "`nabokov mcp` on a new database; `check.sh` fails when this page and the",
           "server disagree. Ids, times and hashes are shown as `<id>`, `<time>` and",
           "`<sha256>`. The examples run in this order, so later ones use earlier data.",
           "Every tool acts as the client, recorded as `agent:<client name>`. See",
           "[The MCP server](mcp.md) for methods, resources, prompts and errors.", ""]
    for i, (name, arguments) in enumerate(EXAMPLES):
        tool = tools[name]
        schema = tool["inputSchema"]
        required = set(schema.get("required", []))
        out += [f"## `{name}`", "", tool["description"], "", "| Argument | Type | Required | Meaning |", "|---|---|---|---|"]
        for arg, spec in schema["properties"].items():
            kind = spec.get("type", "")
            if "enum" in spec:
                kind = "one of " + ", ".join(f"`{v}`" for v in spec["enum"])
            meaning = spec.get("description", "")
            out.append(f"| `{arg}` | {kind} | {'yes' if arg in required else 'no'} | {meaning} |")
        reply = replies[100 + i]
        if "error" in reply:
            sys.exit(f"example for {name} failed: {reply['error']}")
        result = reply["result"]
        if result.get("isError"):
            sys.exit(f"example for {name} was refused: {result['content'][0]['text']}")
        out += ["", "Example arguments:", "", "```json", json.dumps(arguments, indent=2, ensure_ascii=False), "```",
                "", "Reply text:", "", "```text", scrub(result["content"][0]["text"]), "```", "",
                "Structured reply:", "", "```json",
                scrub(json.dumps(result.get("structuredContent"), indent=2, ensure_ascii=False)), "```", ""]
    print("\n".join(out).rstrip() + "\n", end="")


main(sys.argv[1])
