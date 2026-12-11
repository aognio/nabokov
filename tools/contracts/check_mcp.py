"""FR-CON-003: every MCP tool's input and output match their JTD contracts,
and input that breaks its contract is refused before anything changes.

Usage: python3 -I tools/contracts/check_mcp.py PATH/TO/nabokov CONTRACTS_DIR SAMPLES_DIR

SAMPLES_DIR is what mcp_samples.py wrote. The check:
1. the saved input contracts agree with the server's inputSchema
   (mcp_input.py check);
2. every tool has an input contract, an output contract and at least one
   sample, and no contract is left without a tool;
3. each sample's arguments match the tool's input contract, and its
   structuredContent matches the output contract;
4. for every tool, calls that break the input contract (a required field
   left out, a field of the wrong type, a field the contract does not
   list, arguments that are not an object) come back as error -32602, and
   the database has exactly as many events afterwards as before.
Prints one `ok` line, or a `FAIL` line per problem; exits 1 on failure.
"""

import json
import os
import shutil
import sqlite3
import subprocess
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import jtd  # noqa: E402
import mcp_input  # noqa: E402


def load(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def wrong(schema):
    """A value of the wrong JSON type for this contract."""
    if schema.get("type") in ("string",) or "enum" in schema:
        return 5
    return "five"


def bad_calls(name, schema, good):
    props = schema.get("properties", {})
    optional = schema.get("optionalProperties", {})
    calls = []
    for field in props:
        calls.append((f"{name} without {field}", {k: v for k, v in good.items() if k != field}))
    for field, spec in {**props, **optional}.items():
        calls.append((f"{name} with {field} of the wrong type", dict(good, **{field: wrong(spec)})))
    calls.append((f"{name} with an unlisted field", dict(good, unlisted_field=1)))
    calls.append((f"{name} with arguments that are not an object", ["not", "an", "object"]))
    for what, arguments in calls:
        if not jtd.validate(schema, arguments):
            raise AssertionError(f"{what}: the contract accepts it, so it is not a bad call")
    return calls


def events(db):
    with sqlite3.connect(db) as conn:
        return conn.execute("select count(*) from domain_events").fetchone()[0]


def main(program, contracts, samples):
    problems = []
    if mcp_input.main("check", os.path.join(samples, "tools.json"), contracts) != 0:
        problems.append("input contracts and the server disagree (see above)")
    tools = [t["name"] for t in load(os.path.join(samples, "tools.json"))["tools"]]
    directory = os.path.join(contracts, "mcp")
    files = os.listdir(directory)
    names = [n[:-5] for n in os.listdir(samples)
             if n.endswith(".json") and not n.endswith(".args.json") and n != "tools.json"]
    for kind in ("input", "output"):
        saved = {n[: -len(f".{kind}.v1.jtd.json")] for n in files if n.endswith(f".{kind}.v1.jtd.json")}
        for t in sorted(set(tools) - saved):
            problems.append(f"{t}: no {kind} contract")
        for t in sorted(saved - set(tools)):
            problems.append(f"{t}: {kind} contract for a tool the server does not have")
    sampled = {n.split("@")[0] for n in names}
    for t in sorted(set(tools) - sampled):
        problems.append(f"{t}: no sample call")
    checked = 0
    good = {}
    for sample in sorted(names):
        tool = sample.split("@")[0]
        paths = [os.path.join(directory, f"{tool}.{k}.v1.jtd.json") for k in ("input", "output")]
        if not all(os.path.exists(p) for p in paths):
            continue
        inp, out = (load(p) for p in paths)
        args = load(os.path.join(samples, sample + ".args.json"))
        good.setdefault(tool, args)
        for ip, sp in jtd.validate(inp, args):
            problems.append(f"{sample}: arguments {ip or '/'} break input {sp}")
        for ip, sp in jtd.validate(out, load(os.path.join(samples, sample + ".json"))):
            problems.append(f"{sample}: output {ip or '/'} breaks {sp}")
        checked += 1
    # Bad input changes nothing, on a copy of the samples database.
    db = os.path.join(samples, "refusals.db")
    shutil.copyfile(os.path.join(samples, "samples.db"), db)
    before = events(db)
    calls = []
    for tool in tools:
        path = os.path.join(directory, f"{tool}.input.v1.jtd.json")
        if tool in good and os.path.exists(path):
            calls += [(what, tool, arguments) for what, arguments in bad_calls(tool, load(path), good[tool])]
    lines = [{"jsonrpc": "2.0", "id": 0, "method": "initialize",
              "params": {"protocolVersion": "2025-06-18", "capabilities": {},
                         "clientInfo": {"name": "contracts", "version": "1"}}}]
    lines += [{"jsonrpc": "2.0", "id": 10 + i, "method": "tools/call",
               "params": {"name": tool, "arguments": arguments}} for i, (_, tool, arguments) in enumerate(calls)]
    run = subprocess.run([program, "mcp", "--db", db], capture_output=True, text=True, check=True,
                         input="\n".join(json.dumps(line) for line in lines) + "\n")
    answers = {r["id"]: r for r in map(json.loads, run.stdout.splitlines())}
    for i, (what, _, _) in enumerate(calls):
        code = answers.get(10 + i, {}).get("error", {}).get("code")
        if code != -32602:
            problems.append(f"{what}: expected error -32602, got {json.dumps(answers.get(10 + i))[:200]}")
    after = events(db)
    if after != before:
        problems.append(f"refused calls changed the database: {before} events before, {after} after")
    for p in problems:
        print("FAIL", p)
    if problems:
        return 1
    print(f"ok: {len(tools)} tools, {checked} sample calls match their contracts; "
          f"{len(calls)} calls that break an input contract were refused and changed nothing")
    return 0


if __name__ == "__main__":
    sys.exit(main(*sys.argv[1:4]))
