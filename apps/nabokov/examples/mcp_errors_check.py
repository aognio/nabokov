"""Schema-driven error checks for `nabokov mcp` (FR-MCP-007).

Usage: python3 mcp_errors_check.py PATH/TO/nabokov

Reads `tools/list` and, for every tool, sends calls that break its own
schema: each required argument left out, each argument with the wrong JSON
type, an argument the schema does not list, and arguments that are not an
object. Each must come back as JSON-RPC error -32602 whose message names
the argument. A new tool is covered without editing this file. Prints one
`ok` or `FAIL` line per tool and a summary. Standard library only.
"""
import json
import os
import subprocess
import sys
import tempfile


def good_value(name, spec):
    if name == "project":
        return "P"
    if "enum" in spec:
        return spec["enum"][0]
    return {"array": [], "integer": 1, "object": {}}.get(spec.get("type"), "x")


def wrong_value(spec):
    return "five" if spec.get("type") in ("integer", "array", "object") else 5


def main(program):
    db = os.path.join(tempfile.mkdtemp(prefix="nabokov-errors-"), "e.db")
    start = [{"jsonrpc": "2.0", "id": 0, "method": "initialize",
              "params": {"protocolVersion": "2025-06-18", "capabilities": {},
                         "clientInfo": {"name": "errors", "version": "1"}}},
             {"jsonrpc": "2.0", "id": 1, "method": "tools/list"}]

    def run(calls):
        lines = start + [{"jsonrpc": "2.0", "id": 10 + i, "method": "tools/call",
                          "params": {"name": name, "arguments": arguments}}
                         for i, (name, arguments, _, _) in enumerate(calls)]
        out = subprocess.run([program, "mcp", "--db", db], capture_output=True, text=True, check=True,
                             input="\n".join(json.dumps(line) for line in lines) + "\n")
        return {r["id"]: r for r in map(json.loads, out.stdout.splitlines())}

    tools = run([])[1]["result"]["tools"]
    calls = []  # (tool, arguments, what, word the message must contain)
    for tool in tools:
        schema = tool["inputSchema"]
        props = schema.get("properties", {})
        required = schema.get("required", [])
        base = {k: good_value(k, props[k]) for k in required}
        for name in required:
            calls.append((tool["name"], {k: v for k, v in base.items() if k != name}, f"without {name}",
                          f"{name} is required"))
        for name, spec in props.items():
            calls.append((tool["name"], dict(base, **{name: wrong_value(spec)}), f"{name} of the wrong type", name))
        if schema.get("additionalProperties") is False:
            calls.append((tool["name"], dict(base, colour="red"), "an unlisted argument", "unknown argument colour"))
        calls.append((tool["name"], ["not", "an", "object"], "arguments not an object", "must be an object"))

    replies = run(calls)
    failures = {}
    for i, (name, _, what, word) in enumerate(calls):
        reply = replies.get(10 + i, {})
        error = reply.get("error", {})
        if error.get("code") != -32602 or word not in error.get("message", ""):
            got = error.get("message") or json.dumps(reply.get("result", reply))[:120]
            failures.setdefault(name, []).append(f"{what}: {got}")
    for tool in tools:
        name = tool["name"]
        if name in failures:
            print(f"FAIL mcp errors {name}: " + "; ".join(failures[name]))
        else:
            print(f"ok   mcp errors {name}")
    print(f"{len(calls)} bad calls, {sum(map(len, failures.values()))} not refused as expected")
    return 1 if failures else 0


sys.exit(main(sys.argv[1]))
