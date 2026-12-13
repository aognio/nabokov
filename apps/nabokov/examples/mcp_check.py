"""Talk to `nabokov mcp` with the official MCP Python SDK, a real client.

Usage: python3 mcp_check.py PATH/TO/nabokov [DATABASE]
Prints one `ok` or `FAIL` line per check and exits non-zero on failure.
Needs the `mcp` Python package; prints `skip` and exits 0 without it.
"""
import asyncio
import os
import subprocess
import sys
import tempfile

try:
    from mcp import ClientSession, StdioServerParameters
    from mcp.client.stdio import stdio_client
    try:
        from mcp.shared.exceptions import MCPError as McpError  # mcp 2.x
    except ImportError:
        from mcp.shared.exceptions import McpError  # mcp 1.x
except ImportError:
    print("skip mcp_check (the mcp Python package is not installed)")
    sys.exit(0)

failures = 0


def field(obj, *names):
    """Read the first attribute that exists: mcp 1.x uses camelCase, 2.x snake_case."""
    for name in names:
        if hasattr(obj, name):
            return getattr(obj, name)
    raise AttributeError(names[0])


def check(name, condition):
    global failures
    print(("ok   " if condition else "FAIL ") + name)
    if not condition:
        failures += 1


async def main(program, db):
    params = StdioServerParameters(command=program, args=["mcp", "--db", db])
    async with stdio_client(params) as (read, write):
        async with ClientSession(read, write) as session:
            init = await session.initialize()
            check("mcp initialize names the server", field(init, "server_info", "serverInfo").name == "nabokov")
            tools = await session.list_tools()
            names = sorted(t.name for t in tools.tools)
            check("mcp tools/list has every tool", names == sorted([
                "project_list", "project_get", "project_create",
                "artifact_create", "artifact_get", "artifact_search",
                "artifact_update", "artifact_link", "artifact_get_related", "artifact_get_history",
                "source_create", "source_get", "capture_creative_contributions", "artifact_set_canon",
                "conversation_import", "composition_create", "composition_add_item", "composition_get",
                "entity_get", "entity_create", "entity_mention", "context_build",
                "relationship_create", "relationship_get", "relationship_list",
                "statement_create", "statement_get", "statement_search", "contradictions_list",
                "action_list", "action_propose", "author_infer", "world_list", "knowledge_compare", "meaning_search"]))
            check("mcp every tool has an input schema",
                  all(field(t, "input_schema", "inputSchema")["type"] == "object" for t in tools.tools))

            async def call(name, arguments):
                result = await session.call_tool(name, arguments)
                data = field(result, "structured_content", "structuredContent")
                return field(result, "is_error", "isError"), result.content[0].text, data

            error, text, data = await call("project_create", {"name": "Lighthouse"})
            check("mcp project_create", not error and data["name"] == "Lighthouse")
            error, text, data = await call("project_list", {})
            check("mcp project_list", not error and "Lighthouse" in [p["name"] for p in data["projects"]])

            # Synthetic demo text only.
            fragment = {"project": "Lighthouse", "kind": "idea", "title": "The keeper's ledger",
                        "content": "The keeper writes the weather in a ledger nobody reads.",
                        "tags": ["theme:solitude", "character:keeper"]}
            error, text, data = await call("artifact_create", fragment)
            check("mcp artifact_create", not error and data["alias"] == "IDE-000001" and data["same_text_in"] == [])
            check("mcp artifact_create keeps tags", data["tags"] == ["theme:solitude", "character:keeper"])
            error, text, data = await call("artifact_create", fragment)
            check("mcp artifact_create notes the same text", data["same_text_in"] == ["IDE-000001"])
            error, text, data = await call("artifact_create", dict(fragment, epistemic="author_confirmed"))
            check("mcp an agent cannot mark its claim author_confirmed",
                  error and "only the author can mark something author_confirmed" in text)
            error, text, data = await call("artifact_get", {"project": "Lighthouse", "reference": "IDE-000001"})
            check("mcp artifact_get", not error and data["content"].startswith("The keeper writes"))
            error, text, data = await call("project_get", {"project": "Lighthouse"})
            check("mcp project_get counts artifacts", not error and data["artifacts"] == 2)
            error, text, data = await call("artifact_search", {"project": "Lighthouse", "query": "ledger"})
            check("mcp artifact_search finds text", not error and len(data["artifacts"]) == 2
                  and "ledger" in data["artifacts"][0]["snippet"])
            error, text, data = await call("artifact_search", {"project": "Lighthouse", "query": "ledger", "limit": 1})
            check("mcp artifact_search limit keeps the best hit and the total",
                  not error and len(data["artifacts"]) == 1 and data["total"] == 2
                  and "1 more not shown (2 match)" in text)
            error, text, data = await call("artifact_search", {"project": "Lighthouse", "kind": "scene_draft"})
            check("mcp artifact_search filters by kind", not error and data["artifacts"] == [])

            # Changes: a new revision, a new kind and tags, saved together.
            error, text, data = await call("artifact_update", {
                "project": "Lighthouse", "reference": "IDE-000001",
                "content": "The keeper writes the weather in a ledger the sea reads.",
                "add_tags": ["place:lighthouse"], "remove_tags": ["character:keeper"]})
            check("mcp artifact_update", not error and data["content"].endswith("the sea reads.")
                  and data["tags"] == ["theme:solitude", "place:lighthouse"])
            error, text, data = await call("artifact_get_history", {"project": "Lighthouse", "reference": "1"})
            check("mcp artifact_get_history", not error and [r["revision"] for r in data["revisions"]] == [1, 2]
                  and data["revisions"][0]["content"].endswith("nobody reads."))
            check("mcp history names the agent", data["revisions"][1]["created_by"] == "agent:mcp")
            error, text, data = await call("artifact_update", {
                "project": "Lighthouse", "reference": "2", "kind": "scene_draft", "remove_tags": ["place:nowhere"]})
            check("mcp artifact_update refuses a missing tag", error and "none of those tags" in text)
            error, text, data = await call("artifact_get", {"project": "Lighthouse", "reference": "2"})
            check("mcp a refused update changes nothing", data["kind"] == "idea")

            # Links and what they reach.
            scene = {"project": "Lighthouse", "kind": "scene_draft", "title": "Storm night",
                     "content": "The lamp fails; the keeper reads the ledger aloud."}
            error, text, data = await call("artifact_create", scene)
            scene_alias = data["alias"]
            error, text, data = await call("artifact_link", {
                "project": "Lighthouse", "from": scene_alias, "type": "expands", "to": "IDE-000001",
                "note": "The storm scene grows from the ledger idea."})
            check("mcp artifact_link", not error and data["from"] == scene_alias and data["to"] == "IDE-000001"
                  and data["type"] == "expands")
            error, text, data = await call("artifact_link", {
                "project": "Lighthouse", "from": scene_alias, "type": "expands", "to": "IDE-000001"})
            check("mcp artifact_link refuses the same link twice", error)
            error, text, data = await call("artifact_link", {
                "project": "Lighthouse", "from": "1", "type": "supports", "to": "1"})
            check("mcp artifact_link refuses a link to itself", error)
            error, text, data = await call("artifact_get_related", {"project": "Lighthouse", "reference": "1"})
            check("mcp artifact_get_related", not error
                  and [(l["direction"], l["type"], l["other"]) for l in data["links"]] == [("in", "expands", scene_alias)]
                  and [(a["alias"], a["distance"]) for a in data["related"]] == [(scene_alias, 1)])

            # Sources keep only what was given.
            error, text, data = await call("source_create", {
                "project": "Lighthouse", "title": "Notes on coastal weather", "type": "book", "date": "1998"})
            check("mcp source_create", not error and data["alias"] == "SRC-000001" and data["author"] is None)
            error, text, data = await call("source_get", {"project": "Lighthouse", "reference": "SRC-000001"})
            check("mcp source_get", not error and data["title"] == "Notes on coastal weather")
            error, text, data = await call("source_get", {"project": "Lighthouse", "reference": "SRC-000009"})
            check("mcp source_get unknown source is a tool error", error)

            # Synthetic demo conversation.
            talk = ("# Talk about the storm\n\nExternal id: talk-7\n\n## Ana (2026-03-01 10:15)\n\n"
                    "What if the lamp fails?\n\n## Claude\n\nThen the keeper reads the ledger aloud.\n")
            imported = {"project": "Lighthouse", "text": talk, "format": "markdown"}
            error, text, data = await call("conversation_import", imported)
            check("mcp conversation_import", not error and data["already_imported"] is False
                  and data["source"]["alias"] == "SRC-000002" and data["messages"] == 2
                  and data["external_id"] == "talk-7")
            error, text, data = await call("conversation_import", imported)
            check("mcp conversation_import again changes nothing",
                  not error and data["already_imported"] is True and data["source"]["alias"] == "SRC-000002")
            error, text, data = await call("source_get", {"project": "Lighthouse", "reference": "SRC-000002"})
            check("mcp source_get shows the messages", not error and data["alias"] == "SRC-000002"
                  and data["type"] == "conversation" and data["external_id"] == "talk-7"
                  and [m["speaker"] for m in data["messages"]] == ["Ana", "Claude"]
                  and data["messages"][1]["text"] == "Then the keeper reads the ledger aloud.")
            error, text, data = await call("conversation_import", {
                "project": "Lighthouse", "text": "Ana: hello\n\nClaude: hi", "format": "text"})
            check("mcp conversation_import without a title is a tool error",
                  error and "a conversation needs a title" in text)

            # Source spans: an artifact from a selected part of a message.
            error, text, data = await call("source_get", {"project": "Lighthouse", "reference": "SRC-000002"})
            messages = data["messages"]
            error, text, data = await call("artifact_create", {
                "project": "Lighthouse", "kind": "idea", "title": "Reading aloud",
                "source_span": {"source": "SRC-000002", "message": 2, "quote": "reads the ledger aloud"}})
            span = data["source_spans"][0] if not error else {}
            check("mcp artifact_create from a quote", not error and data["content"] == "reads the ledger aloud"
                  and messages[1]["text"][span["start"]:span["end"]] == span["quote"]
                  and span["message_id"] == messages[1]["id"] and span["source"] == "SRC-000002")
            alias = data["alias"]
            error, text, data = await call("artifact_get", {"project": "Lighthouse", "reference": alias})
            check("mcp artifact_get shows the span", not error and len(data["source_spans"]) == 1
                  and "from SRC-000002 message 2" in text)
            error, text, data = await call("capture_creative_contributions", {"project": "Lighthouse", "items": [
                {"kind": "unresolved_question", "title": "Lamp", "source_span": {"source": "SRC-000002", "message": 1}},
                {"kind": "idea", "title": "Atlas note", "content": "Weather words.",
                 "source_span": {"source": "SRC-000001", "locator": "p. 12"}}]})
            check("mcp batch items carry spans", not error and len(data["aliases"]) == 2)
            if not error:
                error, text, data = await call("artifact_get", {"project": "Lighthouse", "reference": data["aliases"][0]})
                check("mcp a batch span with no text takes the whole message",
                      data["content"] == "What if the lamp fails?" and data["source_spans"][0]["start"] == 0)
            before = (await call("project_get", {"project": "Lighthouse"}))[2]["artifacts"]
            error, text, data = await call("capture_creative_contributions", {"project": "Lighthouse", "items": [
                {"kind": "idea", "title": "Fine", "content": "Fine."},
                {"kind": "idea", "title": "Bad", "content": "Bad.", "source_span": {"source": "SRC-000002", "message": 9}}]})
            after = (await call("project_get", {"project": "Lighthouse"}))[2]["artifacts"]
            check("mcp a bad span refuses the whole batch", error and "item 2: SRC-000002 has 2 messages" in text
                  and before == after)
            error, text, data = await call("artifact_search", {"project": "Lighthouse", "query": "aloud"})
            check("mcp artifact_search also finds messages", not error and data["sources"]
                  and data["sources"][0]["source"] == "SRC-000002" and data["sources"][0]["message"] == 2
                  and "SRC-000002 message 2 (Claude)" in text)
            error, text, data = await call("artifact_search", {"project": "Lighthouse", "query": "aloud", "kind": "idea"})
            check("mcp a filtered artifact_search leaves sources out", not error and data["sources"] == [])
            try:
                await call("artifact_create", {"project": "Lighthouse", "kind": "idea", "title": "No text"})
                check("mcp artifact_create needs content or a span", False)
            except McpError as e:
                check("mcp artifact_create needs content or a span", "content is required, unless source_span" in str(e))

            # Batches: all items or none (FR-MCP-003).
            def contribution(n, **extra):
                return dict({"kind": "observation", "title": f"Gull {n}",
                             "content": f"Gull number {n} circles the lamp."}, **extra)
            error, text, data = await call("project_get", {"project": "Lighthouse"})
            before = data["artifacts"]
            items = [contribution(1, tags=["theme:watching"], dates=["fictional:~1999"]),
                     contribution(2, links=[{"type": "expands", "to": "#1"}]),
                     contribution(3, links=[{"type": "supports", "to": "IDE-000001", "note": "both watch"}]),
                     contribution(4), contribution(5, links=[{"type": "references", "to": "#4"}])]
            error, text, data = await call("capture_creative_contributions", {"project": "Lighthouse", "items": items})
            check("mcp batch of 5 returns 5 aliases", not error and len(data["aliases"]) == 5
                  and len(set(data["aliases"])) == 5 and data["links"] == 3)
            first = data["artifacts"][0]
            check("mcp batch keeps tags and dates", first["tags"] == ["theme:watching"]
                  and len(first["dates"]) == 1)
            error, text, data = await call("artifact_get_related", {
                "project": "Lighthouse", "reference": first["alias"]})
            check("mcp batch links between items", [l["other"] for l in data["links"]] == [
                data["related"][0]["alias"]])
            error, text, data = await call("project_get", {"project": "Lighthouse"})
            after_good = data["artifacts"]
            check("mcp batch saved 5", after_good == before + 5)

            bad = [contribution(6), contribution(7, title="  "), contribution(8)]
            error, text, data = await call("capture_creative_contributions", {"project": "Lighthouse", "items": bad})
            check("mcp batch with a bad item names it", error and text.startswith("item 2: "))
            selfish = [contribution(9), contribution(10, links=[{"type": "supports", "to": "#2"}])]
            error, text, data = await call("capture_creative_contributions", {"project": "Lighthouse", "items": selfish})
            check("mcp batch with a bad link names it", error and "item 2: an artifact cannot link to itself" in text)
            error, text, data = await call("project_get", {"project": "Lighthouse"})
            check("mcp a refused batch saves nothing", data["artifacts"] == after_good)
            error, text, data = await call("capture_creative_contributions", {
                "project": "Lighthouse", "items": [contribution(11)]})
            check("mcp a refused batch uses no numbers",
                  not error and int(data["artifacts"][0]["number"]) == after_good + 1)

            # Canon (FR-CAN-002, FR-MCP-006): an agent proposes, the author decides.
            error, text, data = await call("artifact_set_canon", {
                "project": "Lighthouse", "reference": scene_alias, "status": "candidate",
                "reason": "The storm scene carries the ledger idea."})
            check("mcp an agent may propose a candidate", not error and data["canon_status"] == "candidate")
            error, text, data = await call("artifact_set_canon", {
                "project": "Lighthouse", "reference": scene_alias, "status": "approved", "reason": "It is good."})
            check("mcp an agent cannot approve canon", error and "only the author" in text and "recorded" in text)
            error, text, data = await call("artifact_get", {"project": "Lighthouse", "reference": scene_alias})
            check("mcp a refused approval changes nothing", data["canon_status"] == "candidate")

            # Resources (FR-MCP-004) and prompts (FR-MCP-005).
            resources = await session.list_resources()
            project_res = [r for r in resources.resources if r.name == "Lighthouse"]
            check("mcp resources/list lists the project", len(project_res) == 1
                  and str(project_res[0].uri).startswith("nabokov://projects/"))
            templates = await session.list_resource_templates()
            check("mcp resource templates", sorted(field(t, "uri_template", "uriTemplate")
                                                   for t in field(templates, "resource_templates", "resourceTemplates"))
                  == ["nabokov://artifacts/{id}", "nabokov://compositions/{id}", "nabokov://projects/{id}"])
            import json as _json
            read = await session.read_resource(project_res[0].uri)
            body = _json.loads(read.contents[0].text)
            check("mcp read a project resource", body["name"] == "Lighthouse"
                  and body["artifacts"][0]["alias"] == "IDE-000001")
            read = await session.read_resource(body["artifacts"][0]["uri"])
            art = _json.loads(read.contents[0].text)
            check("mcp read an artifact resource", art["alias"] == "IDE-000001"
                  and field(read.contents[0], "mime_type", "mimeType") == "application/json")
            try:
                await session.read_resource("nabokov://artifacts/no-such-id")
                check("mcp unknown resource is an error", False)
            except McpError as e:
                check("mcp unknown resource is an error", "Resource not found" in str(e))
            # Compositions (FR-CMP-001 to 004): arrangements that never change artifacts.
            error, text, data = await call("composition_create", {
                "project": "Lighthouse", "title": "Chapter one", "form": "chapter", "notes": "first try"})
            check("mcp composition_create", not error and data["alias"] == "CMP-000001" and data["items"] == []
                  and data["version"] == 1)
            comp_id = data.get("composition_id")
            error, text, data = await call("composition_add_item", {
                "project": "Lighthouse", "composition": "CMP-000001", "artifact": "IDE-000001", "note": "opening"})
            check("mcp composition_add_item follows the latest", not error and data["items"][0]["alias"] == "IDE-000001"
                  and data["items"][0]["pinned_revision"] is None and data["items"][0]["note"] == "opening")
            error, text, data = await call("composition_add_item", {
                "project": "Lighthouse", "composition": "1", "artifact": scene_alias, "position": 1,
                "pinned_revision": 1})
            check("mcp composition_add_item pins and inserts", not error
                  and [i["alias"] for i in data["items"]] == [scene_alias, "IDE-000001"]
                  and data["items"][0]["shown_revision"] == 1 and data["version"] == 3)
            error, text, data = await call("composition_add_item", {
                "project": "Lighthouse", "composition": "1", "artifact": scene_alias, "pinned_revision": 99})
            check("mcp a pin past the last revision is a tool error", error and "there is no revision 99" in text)
            error, text, data = await call("composition_get", {"project": "Lighthouse", "composition": "CMP-000001"})
            check("mcp composition_get", not error and len(data["items"]) == 2 and data["items"][1]["position"] == 2)
            error, text, data = await call("composition_get", {"project": "Lighthouse"})
            check("mcp composition_get lists compositions", not error and len(data["compositions"]) == 1)
            error, text, data = await call("composition_get", {"project": "Lighthouse", "composition": "CMP-000009"})
            check("mcp composition_get unknown is a tool error", error and "no composition CMP-000009" in text)
            read = await session.read_resource(f"nabokov://compositions/{comp_id}")
            check("mcp read a composition resource", _json.loads(read.contents[0].text)["alias"] == "CMP-000001")

            # Entities of the codex (N8.1): find, create, mention.
            error, text, data = await call("entity_create", {
                "project": "Lighthouse", "kind": "character", "name": "The keeper", "reality": "fictional",
                "aliases": ["Old Tom"]})
            check("mcp entity_create", not error and data["entity"]["alias"] == "CHR-000001"
                  and data["entity"]["names"] == [{"kind": "alias", "value": "Old Tom"}])
            error, text, data = await call("entity_mention", {
                "project": "Lighthouse", "entity": "CHR-000001", "artifact": "IDE-000001"})
            check("mcp entity_mention names the agent",
                  not error and data["entity"]["mentions"][0]["via"].startswith("agent:"))
            error, text, data = await call("entity_mention", {
                "project": "Lighthouse", "entity": "CHR-000001", "artifact": "IDE-000001"})
            check("mcp entity_mention twice is a tool error", error)
            error, text, data = await call("entity_get", {"project": "Lighthouse", "query": "old tom"})
            check("mcp entity_get finds an alias", not error and [m["matched"] for m in data["entities"]] == ["Old Tom"])
            error, text, data = await call("entity_get", {"project": "Lighthouse", "reference": "CHR-000009"})
            check("mcp entity_get unknown is a tool error", error)

            # Relationships and statements (N8.2a).
            error, text, data = await call("entity_create", {
                "project": "Lighthouse", "kind": "character", "name": "The sailor", "reality": "fictional"})
            check("mcp a second entity", not error and data["entity"]["alias"] == "CHR-000002")
            error, text, data = await call("relationship_create", {
                "project": "Lighthouse", "subject": "CHR-000001", "predicate": "is haunted by", "object": "CHR-000002",
                "valid_from": "~1999", "evidence": ["IDE-000001"]})
            check("mcp relationship_create names the agent", not error
                  and data["relationship"]["alias"] == "REL-000001"
                  and data["relationship"]["predicate"] == "is_haunted_by"
                  and data["relationship"]["created_by"].startswith("agent:"))
            try:
                await call("relationship_create", {
                    "project": "Lighthouse", "subject": "CHR-000001", "predicate": "knows", "object": "CHR-000002",
                    "status": "author_confirmed"})
                check("mcp an agent cannot confirm a relationship", False)
            except McpError as e:
                check("mcp an agent cannot confirm a relationship", "only the author" in str(e))
            error, text, data = await call("relationship_list", {"project": "Lighthouse", "entity": "CHR-000002"})
            check("mcp relationship_list", not error and [r["alias"] for r in data["relationships"]] == ["REL-000001"])
            error, text, data = await call("statement_create", {
                "project": "Lighthouse", "subject": "CHR-000002", "predicate": "drowned in",
                "value": "the storm", "negated": True, "world": "belief:CHR-000001"})
            check("mcp statement_create", not error and data["statement"]["negated"] is True
                  and data["statement"]["world_shown"] == "belief:CHR-000001")
            try:
                await call("statement_create", {
                    "project": "Lighthouse", "subject": "CHR-000002", "predicate": "x", "object": "CHR-000001",
                    "value": "both"})
                check("mcp an object and a value is refused", False)
            except McpError as e:
                check("mcp an object and a value is refused", "Invalid arguments" in str(e))
            error, text, data = await call("statement_search", {"project": "Lighthouse", "query": "storm"})
            check("mcp statement_search", not error and [s["alias"] for s in data["statements"]] == ["STM-000001"])
            error, text, data = await call("contradictions_list", {"project": "Lighthouse"})
            check("mcp contradictions_list", not error and data["contradictions"] == [] and text == "no contradictions found")
            error, text, data = await call("world_list", {"project": "Lighthouse"})
            check("mcp world_list", not error and all(not w["possible"] for w in data["worlds"]))
            error, text, data = await call("statement_get", {"project": "Lighthouse", "reference": "STM-000009"})
            check("mcp statement_get unknown is a tool error", error)

            # Context packages (M2 N5.6): FR-CTX-001 to 007.
            ask = {"project": "Lighthouse", "objective": "Draft the scene after the storm", "artifacts": [scene_alias]}
            error, text, data = await call("context_build", ask)
            check("mcp context_build", not error and text.startswith("# Context package")
                  and data["objective"] == "Draft the scene after the storm"
                  and any(i["alias"] == scene_alias for i in data["fragments"] + data["canon"]))
            again = await call("context_build", ask)
            check("mcp context_build is deterministic", again == (error, text, data))
            check("mcp context_build stays in its budget", data["estimated_tokens"] <= data["max_tokens"])

            listed = await session.list_prompts()
            prompt_names = sorted(p.name for p in listed.prompts)
            check("mcp prompts/list has five prompts", prompt_names == sorted([
                "extract_contributions", "classify_material", "check_historical_plausibility",
                "review_consistency", "propose_connections"]))
            fetched = 0
            for p in listed.prompts:
                args = {a.name: ("Lighthouse" if a.name == "project" else "1") for a in p.arguments}
                got = await session.get_prompt(p.name, args)
                if got.messages and "Lighthouse" in got.messages[0].content.text:
                    fetched += 1
            check("mcp every prompt can be fetched", fetched == 5)
            try:
                await session.get_prompt("classify_material", {"project": "Lighthouse"})
                check("mcp a prompt without its argument is an error", False)
            except McpError as e:
                check("mcp a prompt without its argument is an error", "reference" in str(e))

            # A refusal is a tool result the model can read; bad arguments are a protocol error.
            error, text, data = await call("artifact_get", {"project": "Nowhere", "reference": "1"})
            check("mcp unknown project is a tool error", error)
            for name, arguments, words in [
                ("artifact_create", {"project": "Lighthouse", "kind": "idea"}, "title is required"),
                ("artifact_create", dict(fragment, kind="poem"), "kind"),
                ("artifact_create", dict(fragment, tags=["no-colon"]), "tag"),
                ("artifact_update", {"project": "Lighthouse", "reference": "1"}, "nothing to change"),
                ("artifact_get_related", {"project": "Lighthouse", "reference": "1", "depth": 9}, "depth"),
                ("artifact_link", {"project": "Lighthouse", "from": "1", "type": "likes", "to": "2"},
                 "type must be one of derived_from, inspired_by"),
                ("source_create", {"project": "Lighthouse", "title": "X", "type": "poem"},
                 "type must be one of book, article"),
                ("capture_creative_contributions", {"project": "Lighthouse", "items": []}, "the batch is empty"),
                ("capture_creative_contributions",
                 {"project": "Lighthouse", "items": [{"kind": "idea", "title": "T", "content": "C",
                                                      "source_span": {"from": 1}}]},
                 "item 1: source_span: unknown field from"),
                ("capture_creative_contributions",
                 {"project": "Lighthouse", "items": [{"kind": "idea", "title": "T", "content": "C", "colour": "red"}]},
                 "unknown field colour"),
                ("capture_creative_contributions",
                 {"project": "Lighthouse", "items": [{"kind": "idea", "title": "T", "content": "C", "dates": ["1999"]}]},
                 "item 1: dates look like"),
                ("artifact_set_canon", {"project": "Lighthouse", "reference": "1", "status": "approved"},
                 "reason is required"),
                ("artifact_set_canon", {"project": "Lighthouse", "reference": "1", "status": "canonical", "reason": "x"},
                 "status must be one of"),
                ("artifact_create", dict(fragment, colour="red"), "unknown argument colour; this tool takes project"),
                ("artifact_get", {"project": "Lighthouse", "reference": "UNQ-000001"}, "UNQ is not a kind code"),
                ("artifact_get", {"project": "No such project", "reference": 7}, "reference must be a string"),
                ("conversation_import", {"project": "Lighthouse", "text": "x", "format": "html"},
                 "format must be one of markdown, text, json"),
                ("composition_create", {"project": "Lighthouse", "title": "X", "form": "novella"},
                 "form must be one of scene, sequence"),
                ("composition_add_item", {"project": "Lighthouse", "composition": "1", "artifact": "1",
                                          "position": "first"}, "position must be a whole number"),
                ("context_build", {"project": "Lighthouse", "objective": "  "}, "needs an objective"),
                ("context_build", {"project": "Lighthouse", "objective": "x", "artifacts": ["1"],
                                   "max_context_tokens": 200}, "max tokens 200 is too small"),
                ("context_build", {"project": "Lighthouse", "objective": "x", "depth": 9}, "depth is a number"),
                ("context_build", {"project": "Lighthouse", "objective": "x", "include_private": "yes"},
                 "include_private"),
                ("context_build", {"project": "Lighthouse", "objective": "x", "kinds": ["poem"]}, "poem"),
                ("no_such_tool", {}, "Unknown tool"),
            ]:
                try:
                    await call(name, arguments)
                    check(f"mcp {name} rejects {words!r}", False)
                except McpError as e:
                    check(f"mcp {name} rejects {words!r}", words in str(e))
            # FR-ACT-001/002: an agent reads the catalog and proposes; it
            # cannot run or accept anything.
            error, text, data = await call("action_list", {"status": "not_built"})
            check("mcp action_list filters by status", not error and "condense" in [a["id"] for a in data["actions"]]
                  and all(a["availability"]["status"] == "not_built" for a in data["actions"]))
            error, text, data = await call("action_list", {})
            check("mcp action_list has the 23 actions", not error and len(data["actions"]) == 23)
            error, text, data = await call("action_propose", {
                "project": "Lighthouse", "action": "suggest_connection", "targets": [scene_alias, "IDE-000001"],
                "motivation": "Both pages watch the weather from the lamp room.",
                "observations": ["the ledger names the same storm"], "risks": ["it may be a coincidence"]})
            check("mcp action_propose waits for the author", not error and data["proposal"]["alias"] == "PRP-000001"
                  and data["proposal"]["status"] == "pending" and data["proposal"]["created_by"].startswith("agent:")
                  and data["proposal"]["target_aliases"] == [scene_alias, "IDE-000001"])
            try:
                await call("action_propose", {"project": "Lighthouse", "action": "rewrite_everything", "motivation": "x"})
                check("mcp action_propose names the catalog for an unknown action", False)
            except McpError as e:
                check("mcp action_propose names the catalog for an unknown action", "the catalog has" in str(e))
            # FR-AUT-002: an AI tool's guess about the author is held apart,
            # with its evidence, until the author confirms it.
            error, text, data = await call("author_infer", {
                "project": "Lighthouse", "text": "Storms carry the plot", "evidence": [scene_alias]})
            check("mcp author_infer holds a guess with its evidence", not error
                  and data["inference"]["status"] == "held" and data["inference"]["created_by"].startswith("agent:")
                  and data["inference"]["evidence"][0]["alias"] == scene_alias)
            inbox = subprocess.run([program, "inbox", "--json", "--db", db, "--project", "Lighthouse"],
                                   capture_output=True, text=True).stdout
            check("the agent's proposal is in the author's inbox", "PRP-000001" in inbox)
            # FR-ACT-003: the level the author sets limits what an AI tool
            # may change; reading is never limited.
            def autonomy(*words):
                return subprocess.run([program, "autonomy", *words, "--db", db, "--project", "Lighthouse"],
                                      capture_output=True, text=True).returncode
            check("an agent cannot change the level", autonomy("set", "manual", "--reason", "x", "--as", "agent:mcp") == 1)
            check("the author makes the project advisory", autonomy("set", "advisory", "--reason", "reading week") == 0)
            error, text, data = await call("artifact_create", {"project": "Lighthouse", "kind": "idea", "title": "x",
                                                               "content": "Synthetic."})
            check("mcp advisory: a tool that writes is refused", error and "advisory" in text and "action_propose" in text)
            error, text, data = await call("artifact_search", {"project": "Lighthouse", "query": "ledger"})
            check("mcp advisory: reading still works", not error)
            error, text, data = await call("action_propose", {"project": "Lighthouse", "action": "link",
                                                              "targets": [scene_alias, "IDE-000001"], "motivation": "x"})
            check("mcp advisory: proposing still works", not error and data["proposal"]["alias"] == "PRP-000002")
            check("the author makes the project manual", autonomy("set", "manual", "--reason", "drafting alone") == 0)
            error, text, data = await call("action_propose", {"project": "Lighthouse", "action": "link",
                                                              "targets": [scene_alias], "motivation": "x"})
            check("mcp manual: proposing is refused too", error and "manual" in text)
            check("the author sets the level back", autonomy("set", "approval", "--reason", "back to work") == 0)
            error, text, data = await call("artifact_search", {"project": "Lighthouse", "query": "ledger"})
            check("mcp approval: tools work again", not error)
            # FR-AUT-005: private material is kept from AI tools until the
            # author allows it, on the command line, with a reason.
            def privacy(*words):
                return subprocess.run([program, "privacy", *words, "--db", db, "--project", "Lighthouse"],
                                      capture_output=True, text=True).returncode
            error, text, data = await call("artifact_create", {
                "project": "Lighthouse", "kind": "autobiographical_memory", "title": "The kitchen in winter",
                "content": "A synthetic memory: the stove, the radio, the window."})
            check("mcp a private item an agent saves is not shown back", not error and data is None
                  and "private material" in text)
            memory = subprocess.run([program, "list", "--kind", "autobiographical_memory", "--db", db,
                                     "--project", "Lighthouse"], capture_output=True, text=True).stdout.split()[0]
            error, text, data = await call("artifact_get", {"project": "Lighthouse", "reference": memory})
            check("mcp artifact_get on a private item is a tool error", error and "FR-AUT-005" in text)
            error, text, data = await call("artifact_link", {
                "project": "Lighthouse", "from": scene_alias, "type": "inspired_by", "to": memory})
            check("mcp a link to a private item is made, without showing it", not error and "private material" in text
                  and memory not in text)
            error, text, data = await call("artifact_get_related", {"project": "Lighthouse", "reference": scene_alias})
            check("mcp related leaves the private item out and says so",
                  not error and "private items were left out" in text and memory not in text)
            try:
                error, text, data = await call("context_build", {
                    "project": "Lighthouse", "objective": "x", "artifacts": [scene_alias], "include_private": True})
                check("mcp include_private needs the author's permission", error and "permission" in text)
            except McpError as e:
                check("mcp include_private needs the author's permission", False)
            check("an agent cannot allow itself", privacy("allow-agents", "--reason", "x", "--as", "agent:mcp") == 1)
            check("the author allows AI tools to read private material",
                  privacy("allow-agents", "--reason", "for the memoir chapter") == 0)
            error, text, data = await call("artifact_get", {"project": "Lighthouse", "reference": memory})
            check("mcp artifact_get on a private item once allowed", not error and data["title"] == "The kitchen in winter")
            error, text, data = await call("context_build", {
                "project": "Lighthouse", "objective": "x", "artifacts": [memory], "include_private": True})
            check("mcp include_private once allowed", not error and "The kitchen in winter" in text)
            check("the author keeps it private again", privacy("keep-private", "--reason", "chapter done") == 0)
            error, text, data = await call("action_propose", {
                "project": "Lighthouse", "action": "suggest_connection", "targets": [memory], "motivation": "x"})
            check("mcp action_propose on a private item is refused", error and "FR-AUT-005" in text)
            error, text, data = await call("artifact_get", {"project": "Lighthouse", "reference": memory})
            check("mcp artifact_get on a private item after keep-private", error)
            res = await session.read_resource(project_res[0].uri)
            check("mcp the project resource leaves private items out",
                  memory not in [a["alias"] for a in __import__("json").loads(res.contents[0].text)["artifacts"]])

            await session.send_ping()
            check("mcp ping", True)


asyncio.run(main(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else os.path.join(tempfile.mkdtemp(prefix="nabokov-mcp-"), "n.db")))
sys.exit(1 if failures else 0)
