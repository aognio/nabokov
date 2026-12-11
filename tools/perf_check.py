"""Performance check for NFR-008: capture, get and search on a project of
50,000 artifacts should each take under 100 ms.

Usage: python3 -I tools/perf_check.py NABOKOV WORKDIR [COUNT]

Generates COUNT (default 50,000) synthetic artifacts through MCP in batches
of 50, then times each operation two ways:
- through the command line, as a person types it: the time includes starting
  the program and opening the database;
- through one MCP session, as an agent calls it: the time is the request
  only.
Prints the timings as a Markdown table. The text is generated from a fixed
seed and a small invented vocabulary; it is not from any manuscript.
"""
import json
import os
import random
import statistics
import subprocess
import sys
import time

binary, workdir = sys.argv[1], sys.argv[2]
count = int(sys.argv[3]) if len(sys.argv) > 3 else 50000
os.makedirs(workdir, exist_ok=True)
db = os.path.join(workdir, "perf.db")
project = "Perf"
target_ms = 100
rng = random.Random(2017)
words = ("lamp harbour ferry ledger storm keeper letter table kitchen column dinner waiter "
         "lantern tide salt rope window chair candle bread wine coat stairs bell map "
         "winter river dust glass smoke paper door garden").split()
kinds = ["idea", "observation", "research_note", "scene_draft", "dialogue_fragment",
         "character_insight", "unresolved_question"]
names = ["Vera", "Paloma", "Ilse", "Daniel", "Tomas", "Ines", "Ruth", "Omar"]


def text(n):
    return " ".join(rng.choice(words) for _ in range(n))


def run_cli(*args):
    out = subprocess.run([binary, "--db", db, "--project", project] + list(args),
                         capture_output=True, text=True)
    if out.returncode != 0:
        raise SystemExit(f"nabokov {' '.join(args)} failed: {out.stderr.strip()}")
    return out.stdout


class Mcp:
    def __init__(self):
        self.proc = subprocess.Popen([binary, "mcp", "--db", db], stdin=subprocess.PIPE,
                                     stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
        self.next_id = 0
        self.send("initialize", {"protocolVersion": "2025-06-18", "capabilities": {},
                                 "clientInfo": {"name": "perf-check", "version": "1"}})
        self.proc.stdin.write(json.dumps({"jsonrpc": "2.0", "method": "notifications/initialized"}) + "\n")

    def send(self, method, params):
        self.next_id += 1
        self.proc.stdin.write(json.dumps({"jsonrpc": "2.0", "id": self.next_id, "method": method,
                                          "params": params}) + "\n")
        self.proc.stdin.flush()
        reply = json.loads(self.proc.stdout.readline())
        if "error" in reply or reply.get("result", {}).get("isError"):
            raise SystemExit(f"{method} failed: {json.dumps(reply)[:300]}")
        return reply["result"]

    def tool(self, name, arguments):
        return self.send("tools/call", {"name": name, "arguments": {"project": project, **arguments}})

    def close(self):
        self.proc.stdin.close()
        self.proc.wait(timeout=30)


def timed(fn, times):
    samples = []
    for i in range(times):
        start = time.perf_counter()
        fn(i)
        samples.append((time.perf_counter() - start) * 1000)
    samples.sort()
    return statistics.median(samples), samples[int(len(samples) * 0.95) - 1], samples[-1]


subprocess.run([binary, "--db", db, "init"], check=True, capture_output=True)
subprocess.run([binary, "--db", db, "project", "create", project], check=True, capture_output=True)

# Generate the project.
mcp = Mcp()
start = time.perf_counter()
made = 0
while made < count:
    batch = []
    for _ in range(min(50, count - made)):
        made += 1
        batch.append({
            "kind": rng.choice(kinds),
            "title": f"{text(3)} {made}",
            "content": text(rng.randint(20, 120)) + f" marker{made}",
            "tags": [f"character:{rng.choice(names)}", f"place:{rng.choice(words)}"],
        })
    mcp.tool("capture_creative_contributions", {"items": batch})
load_s = time.perf_counter() - start
size_mb = os.path.getsize(db) / 1e6

rows = []


def row(operation, how, timing):
    median, p95, worst = timing
    rows.append((operation, how, median, p95, worst))


repeat = 30
row("capture", "MCP", timed(lambda i: mcp.tool("artifact_create", {
    "kind": "idea", "title": f"timed capture {i}", "content": text(60) + f" timedmcp{i}"}), repeat))
row("get", "MCP", timed(lambda i: mcp.tool("artifact_get", {"reference": str(rng.randint(1, count))}), repeat))
row("search, rare word", "MCP", timed(lambda i: mcp.tool("artifact_search", {
    "query": f"marker{rng.randint(1, count)}"}), repeat))
row("search, common word", "MCP", timed(lambda i: mcp.tool("artifact_search", {"query": "lamp"}), repeat))
mcp.close()

row("capture", "command line", timed(lambda i: run_cli(
    "add", "--kind", "idea", "--title", f"timed cli {i}", "--content", text(60) + f" timedcli{i}"), repeat))
row("get", "command line", timed(lambda i: run_cli("get", str(rng.randint(1, count))), repeat))
row("search, rare word", "command line", timed(lambda i: run_cli("search", f"marker{rng.randint(1, count)}"), repeat))
row("search, common word", "command line", timed(lambda i: run_cli("search", "lamp"), repeat))

total = int(run_cli("list", "--json").count('"alias"'))
print(f"artifacts: {total}; database: {size_mb:.0f} MB; generated in {load_s:.0f} s "
      f"({count / load_s:.0f} per second, batches of 50 over MCP)")
print()
print("| Operation | Through | Median ms | 95th percentile ms | Slowest ms | Under 100 ms? |")
print("|---|---|---|---|---|---|")
over = 0
for operation, how, median, p95, worst in rows:
    verdict = "yes" if p95 < target_ms else "no"
    over += verdict == "no"
    print(f"| {operation} | {how} | {median:.1f} | {p95:.1f} | {worst:.1f} | {verdict} |")
print()
print(f"{repeat} runs each. {over} of {len(rows)} rows over the target at the 95th percentile.")
