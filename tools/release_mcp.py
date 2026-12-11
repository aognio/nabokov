"""Step 13 of the release check: fetch artifacts through MCP.

Talks to `nabokov mcp` over stdio with plain JSON-RPC lines, using only the
Python standard library, so the check needs no MCP SDK and no network.
Usage: python3 -I release_mcp.py NABOKOV DB PROJECT ALIAS QUERY
Prints "ok" lines, or "FAIL ..." lines and exits 1.
"""
import json
import subprocess
import sys

binary, db, project, alias, query = sys.argv[1:6]
proc = subprocess.Popen([binary, "mcp", "--db", db], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                        stderr=subprocess.DEVNULL, text=True)
next_id = 0


def call(method, params=None, notify=False):
    global next_id
    message = {"jsonrpc": "2.0", "method": method}
    if params is not None:
        message["params"] = params
    if not notify:
        next_id += 1
        message["id"] = next_id
    proc.stdin.write(json.dumps(message) + "\n")
    proc.stdin.flush()
    if notify:
        return None
    return json.loads(proc.stdout.readline())


failures = []
init = call("initialize", {"protocolVersion": "2025-06-18", "capabilities": {},
                           "clientInfo": {"name": "release-check", "version": "1"}})
call("notifications/initialized", notify=True)
if "result" not in init:
    failures.append(f"initialize: {init}")
tools = [t["name"] for t in call("tools/list")["result"]["tools"]]
for needed in ("artifact_get", "artifact_search", "context_build"):
    if needed not in tools:
        failures.append(f"tools/list has no {needed}")
got = call("tools/call", {"name": "artifact_get", "arguments": {"project": project, "reference": alias}})["result"]
if got.get("isError") or got["structuredContent"]["alias"] != alias:
    failures.append(f"artifact_get {alias}: {got}")
else:
    print(f"ok    MCP artifact_get {alias}: {got['structuredContent']['title']}")
found = call("tools/call", {"name": "artifact_search", "arguments": {"project": project, "query": query}})["result"]
aliases = [a["alias"] for a in found.get("structuredContent", {}).get("artifacts", [])]
if alias not in aliases:
    failures.append(f"artifact_search {query!r} does not find {alias}: {aliases}")
else:
    print(f"ok    MCP artifact_search {query!r}: {', '.join(aliases)}")
proc.stdin.close()
proc.wait(timeout=10)
for f in failures:
    print("FAIL  " + f)
sys.exit(1 if failures else 0)
