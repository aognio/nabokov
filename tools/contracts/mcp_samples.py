"""FR-CON-003: call every MCP tool on a small synthetic project and save
what went in and what came out, for check_mcp.py.

Usage: python3 -I tools/contracts/mcp_samples.py PATH/TO/nabokov OUT

Talks JSON-RPC to `nabokov mcp` over standard input and output, with the
standard library only. For each call it writes OUT/<sample>.args.json (the
arguments) and OUT/<sample>.json (the result's structuredContent), where a
sample is the tool name, or <tool>@<variant> for a second call of one
tool. It also writes OUT/tools.json, the server's `tools/list` answer. Any
call that fails stops the script, since a sample must be a real answer.
"""
import json
import os
import subprocess
import sys

P = "Samples"
TALK = ("# Talk about the storm\n\nExternal id: talk-7\n\n## Ana (2026-03-01 10:15)\n\n"
        "What if the lamp fails?\n\n## Claude\n\nThen the keeper reads the ledger aloud.\n")

# Search by meaning works only once the author has built its index, which
# no AI tool may do; these calls run in a second session after
# `nabokov meaning index` (N12.3).
AFTER_INDEX = [
    ("meaning_search", "meaning_search", {"project": P, "query": "keeper letters", "limit": 3}),
]

CALLS = [
    ("project_create", "project_create", {"name": P}),
    ("artifact_create", "artifact_create", {
        "project": P, "kind": "idea", "title": "The keeper", "content": "A keeper who answers letters.",
        "tags": ["theme:loss"]}),
    ("artifact_create@duplicate", "artifact_create", {
        "project": P, "kind": "idea", "title": "The keeper again", "content": "A keeper who answers letters."}),
    ("artifact_create@scene", "artifact_create", {
        "project": P, "kind": "scene_draft", "title": "Ferry", "content": "The ferry came in late.",
        "epistemic": "hypothetical"}),
    ("project_list", "project_list", {}),
    ("project_get", "project_get", {"project": P}),
    ("artifact_update", "artifact_update", {
        "project": P, "reference": "SCN-000003", "content": "The ferry came in late, lights counted twice.",
        "add_tags": ["place:harbour"]}),
    ("artifact_link", "artifact_link", {
        "project": P, "from": "SCN-000003", "type": "expands", "to": "IDE-000001", "note": "same harbour"}),
    ("source_create", "source_create", {
        "project": P, "title": "A Synthetic Atlas", "type": "book", "author": "Ada Example", "date": "1955"}),
    ("conversation_import", "conversation_import", {"project": P, "text": TALK, "format": "markdown"}),
    ("conversation_import@again", "conversation_import", {"project": P, "text": TALK, "format": "markdown"}),
    ("source_get", "source_get", {"project": P, "reference": "SRC-000002"}),
    ("source_get@book", "source_get", {"project": P, "reference": "SRC-000001"}),
    ("artifact_create@span", "artifact_create", {
        "project": P, "kind": "idea", "title": "Reading aloud",
        "source_span": {"source": "SRC-000002", "message": 2, "quote": "reads the ledger aloud"}}),
    ("capture_creative_contributions", "capture_creative_contributions", {"project": P, "items": [
        {"kind": "character_insight", "title": "Vera", "content": "Vera counts things when afraid.",
         "tags": ["character:vera"], "dates": ["fictional:~1999"],
         "links": [{"type": "references", "to": "SCN-000003"}]},
        {"kind": "unresolved_question", "title": "Lamp",
         "source_span": {"source": "SRC-000002", "message": 1},
         "links": [{"type": "supports", "to": "#1", "note": "fear"}, {"type": "references", "to": "SCN-000003"}]},
        {"kind": "research_note", "title": "Atlas note", "content": "Weather words.",
         "source_span": {"source": "SRC-000001", "locator": "p. 12"},
         "links": [{"type": "supports", "to": "SCN-000003"}]},
        {"kind": "creative_constraint", "title": "No dates", "content": "Never name the year.",
         "links": [{"type": "explains", "to": "SCN-000003"}]},
        {"kind": "authorial_decision", "title": "One night", "content": "The chapter covers one night.",
         "links": [{"type": "supports", "to": "SCN-000003"}]},
        {"kind": "observation", "title": "Calm sea", "content": "The sea was calm that night.",
         "links": [{"type": "contradicts", "to": "SCN-000003", "note": "the talk says rough"}]}]}),
    ("artifact_get", "artifact_get", {"project": P, "reference": "CHR-000005"}),
    ("artifact_search", "artifact_search", {"project": P, "query": "keeper", "limit": 5}),
    ("artifact_get_related", "artifact_get_related", {"project": P, "reference": "IDE-000001", "depth": 2}),
    ("artifact_get_history", "artifact_get_history", {"project": P, "reference": "SCN-000003"}),
    ("artifact_set_canon", "artifact_set_canon", {
        "project": P, "reference": "SCN-000003", "status": "candidate", "reason": "A strong start."}),
    ("composition_create", "composition_create", {"project": P, "title": "Chapter one", "form": "chapter"}),
    ("composition_add_item", "composition_add_item", {
        "project": P, "composition": "CMP-000001", "artifact": "SCN-000003", "pinned_revision": 1,
        "note": "opening"}),
    ("composition_add_item@second", "composition_add_item", {
        "project": P, "composition": "CMP-000001", "artifact": "IDE-000001", "position": 1}),
    ("composition_create@act", "composition_create", {"project": P, "title": "Act one", "form": "act"}),
    ("composition_add_item@nested", "composition_add_item", {
        "project": P, "composition": "CMP-000002", "artifact": "CMP-000001", "note": "a chapter inside"}),
    ("composition_get", "composition_get", {"project": P, "composition": "CMP-000001"}),
    ("composition_get@nested", "composition_get", {"project": P, "composition": "CMP-000002"}),
    ("composition_get@all", "composition_get", {"project": P}),
    ("entity_create", "entity_create", {
        "project": P, "kind": "person", "name": "Vera Example", "reality": "real",
        "aliases": ["V. Example"], "external_ids": ["Q0"]}),
    ("entity_create@fictional", "entity_create", {
        "project": P, "kind": "character", "name": "Vera", "reality": "fictional", "based_on": "PER-000001",
        "historical_names": ["Vera Keeper"], "notes": "The keeper's sister."}),
    ("entity_mention", "entity_mention", {"project": P, "entity": "CHR-000002", "artifact": "CHR-000005"}),
    ("entity_get", "entity_get", {"project": P, "reference": "CHR-000002"}),
    ("entity_get@query", "entity_get", {"project": P, "query": "keeper"}),
    ("entity_get@all", "entity_get", {"project": P, "kind": "person"}),
    ("relationship_create", "relationship_create", {
        "project": P, "subject": "CHR-000002", "predicate": "is modelled on", "object": "PER-000001",
        "valid_from": "1990", "valid_to": "before 2001", "status": "hypothetical",
        "evidence": ["SRC-000001", "CHR-000005"], "confidence": 60, "context": "the atlas years"}),
    ("relationship_create@belief", "relationship_create", {
        "project": P, "subject": "CHR-000002", "predicate": "trusts", "object": "PER-000001",
        "world": "belief:CHR-000002", "mutual": True}),
    ("relationship_create@supersedes", "relationship_create", {
        "project": P, "subject": "CHR-000002", "predicate": "admires", "object": "PER-000001",
        "supersedes": "REL-000001"}),
    ("relationship_get", "relationship_get", {"project": P, "reference": "REL-000001"}),
    ("relationship_list", "relationship_list", {"project": P, "entity": "CHR-000002", "include_superseded": True}),
    ("relationship_list@world", "relationship_list", {"project": P, "world": "belief:CHR-000002"}),
    ("relationship_list@possible", "relationship_list", {"project": P, "with_possible": True}),
    ("statement_create", "statement_create", {
        "project": P, "subject": "PER-000001", "predicate": "lived in", "value": "a lighthouse", "world": "real",
        "valid_from": "1990", "valid_to": "2000", "supports": ["SRC-000001"], "contradicts": ["CHR-000005"],
        "confidence": 70, "context": "the atlas years"}),
    ("statement_create@negated", "statement_create", {
        "project": P, "subject": "CHR-000002", "predicate": "trusts", "object": "PER-000001", "negated": True,
        "world": "belief:CHR-000002"}),
    ("statement_create@possible", "statement_create", {
        "project": P, "subject": "PER-000001", "predicate": "born in", "value": "1949",
        "world": "possible:other-birth"}),
    ("statement_create@belief", "statement_create", {
        "project": P, "subject": "PER-000001", "predicate": "born in", "value": "1950",
        "world": "belief:CHR-000002", "basis": "told", "told_by": "PER-000001"}),
    ("statement_get", "statement_get", {"project": P, "reference": "STM-000001"}),
    ("statement_search", "statement_search", {"project": P, "query": "lighthouse"}),
    ("statement_search@all", "statement_search", {"project": P, "include_superseded": True, "at": "1995"}),
    ("contradictions_list", "contradictions_list", {"project": P}),
    ("contradictions_list@world", "contradictions_list", {"project": P, "world": "belief:CHR-000002"}),
    ("contradictions_list@possible", "contradictions_list", {"project": P, "with_possible": True}),
    ("statement_search@possible", "statement_search", {"project": P, "with_possible": True}),
    ("world_list", "world_list", {"project": P}),
    ("knowledge_compare", "knowledge_compare", {"project": P, "holder": "CHR-000002"}),
    ("knowledge_compare@reader", "knowledge_compare", {"project": P, "holder": "reader"}),
    ("context_build", "context_build", {"project": P, "objective": "Write the ferry scene",
                                        "artifacts": ["SCN-000003"], "depth": 2}),
    ("action_list", "action_list", {}),
    ("action_list@not_built", "action_list", {"status": "not_built", "dimension": "epistemic"}),
    ("action_propose", "action_propose", {
        "project": P, "action": "suggest_connection", "targets": ["SCN-000003", "CHR-000005"],
        "motivation": "The ferry scene and the harbour log name the same night.",
        "observations": ["both mention the late ferry"], "benefit": "a link the author can follow",
        "risks": ["the dates may not match"]}),
    ("author_infer", "author_infer", {
        "project": P, "text": "Likes endings at night", "evidence": ["SCN-000003"], "kind": "preference",
        "scope": "chapter endings", "differs_from": []}),
    ("context_build@tight", "context_build", {"project": P, "objective": "Write the ferry scene",
                                              "artifacts": ["SCN-000003"], "depth": 2,
                                              "max_context_tokens": 420}),
]


def main(program, out):
    os.makedirs(out, exist_ok=True)
    db = os.path.join(out, "samples.db")
    if os.path.exists(db):
        os.remove(db)
    lines = [{"jsonrpc": "2.0", "id": 0, "method": "initialize",
              "params": {"protocolVersion": "2025-06-18", "capabilities": {},
                         "clientInfo": {"name": "contracts", "version": "1"}}},
             {"jsonrpc": "2.0", "method": "notifications/initialized"},
             {"jsonrpc": "2.0", "id": 1, "method": "tools/list"}]
    lines += [{"jsonrpc": "2.0", "id": 10 + i, "method": "tools/call",
               "params": {"name": tool, "arguments": args}} for i, (_, tool, args) in enumerate(CALLS)]
    run = subprocess.run([program, "mcp", "--db", db], capture_output=True, text=True, check=True,
                         input="\n".join(json.dumps(line) for line in lines) + "\n")
    answers = {r["id"]: r for r in map(json.loads, run.stdout.splitlines())}
    subprocess.run([program, "meaning", "index", "--model", "mock/mock-embed", "--db", db, "--project", P],
                   capture_output=True, text=True, check=True)
    later = lines[:2] + [{"jsonrpc": "2.0", "id": 10 + len(CALLS) + i, "method": "tools/call",
                          "params": {"name": tool, "arguments": args}}
                         for i, (_, tool, args) in enumerate(AFTER_INDEX)]
    run = subprocess.run([program, "mcp", "--db", db], capture_output=True, text=True, check=True,
                         input="\n".join(json.dumps(line) for line in later) + "\n")
    answers.update({r["id"]: r for r in map(json.loads, run.stdout.splitlines())})
    with open(os.path.join(out, "tools.json"), "w", encoding="utf-8") as f:
        json.dump(answers[1]["result"], f, indent=1)
    for i, (sample, _, args) in enumerate(CALLS + AFTER_INDEX):
        answer = answers.get(10 + i, {})
        result = answer.get("result", {})
        if "error" in answer or result.get("isError") or "structuredContent" not in result:
            sys.exit(f"{sample}: no structured answer: {json.dumps(answer)[:300]}")
        with open(os.path.join(out, sample + ".args.json"), "w", encoding="utf-8") as f:
            json.dump(args, f, indent=1)
        with open(os.path.join(out, sample + ".json"), "w", encoding="utf-8") as f:
            json.dump(result["structuredContent"], f, indent=1)
    print(f"{len(CALLS) + len(AFTER_INDEX)} calls saved")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
