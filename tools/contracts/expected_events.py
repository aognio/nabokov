"""FR-EVT-001: which events each command of the sample script wrote.

Reads the database and the command log from a test-clock run of
tools/contracts/repeatable.sh. The wrapper there starts command N's clock at
N hours after 2026-01-01T00:00Z, so an event's time names its command.
Prints one line per command: its number, its words (paths shortened), and
the types of the events it wrote, in order. Read commands must write none.

Usage: python3 -I expected_events.py RUN_DIR REPO_ROOT
"""
import datetime
import sqlite3
import sys

run, repo = sys.argv[1], sys.argv[2]
base = datetime.datetime(2026, 1, 1, tzinfo=datetime.timezone.utc)
commands = {}
for line in open(f"{run}/commands.log", encoding="utf-8"):
    number, words = line.rstrip("\n").split("\t", 1)
    words = words.replace(repo, "$REPO").replace(run, "$RUN")
    commands[int(number)] = words if len(words) <= 70 else words[:67] + "..."
events = {}
db = sqlite3.connect(f"{run}/out/samples.db")
for occurred, kind in db.execute("SELECT occurred_at, event_type FROM domain_events ORDER BY seq"):
    at = datetime.datetime.fromisoformat(occurred.replace("Z", "+00:00"))
    number = int((at - base).total_seconds() // 3600)
    if number not in commands:
        sys.exit(f"an event at {occurred} belongs to no command")
    events.setdefault(number, []).append(kind)
for number in sorted(commands):
    print(f"{number:3}  {commands[number]}")
    print(f"     -> {', '.join(events.get(number, [])) or 'no events'}")
