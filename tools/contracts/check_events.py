"""FR-CON-001: every stored domain event matches its JTD contract.

Usage: python3 -I tools/contracts/check_events.py <contracts dir> <db>...

Checks that every schema under the contracts dir is valid JTD, that the
envelope's event_type list and the payload schema files name the same
events, then validates every row of each database's domain_events table:
the envelope against envelope.v1.jtd.json and the payload against
events/<event_type>.v<schema_version>.jtd.json. Prints one `ok` line, or a
`FAIL` line per problem, and exits 1 on any failure.
"""

import json
import os
import sqlite3
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import jtd  # noqa: E402

COLUMNS = ["id", "event_type", "project_id", "aggregate_id", "actor", "occurred_at",
           "schema_version", "correlation_id", "causation_id", "payload"]


def load(path):
    with open(path, encoding="utf-8") as f:
        schema = json.load(f)
    jtd.check_schema(schema)
    return schema


def main(contracts, dbs):
    failures = []
    envelope = load(os.path.join(contracts, "envelope.v1.jtd.json"))
    payloads = {}
    events_dir = os.path.join(contracts, "events")
    for name in sorted(os.listdir(events_dir)):
        if name.endswith(".jtd.json"):
            event_type, version = name[: -len(".jtd.json")].rsplit(".v", 1)
            payloads[(event_type, int(version))] = load(os.path.join(events_dir, name))
    listed = set(envelope["properties"]["event_type"]["enum"])
    files = {event_type for event_type, _ in payloads}
    if listed != files:
        failures.append(f"envelope event types and payload files differ: {sorted(listed ^ files)}")

    count, seen = 0, set()
    for db in dbs:
        conn = sqlite3.connect(f"file:{db}?mode=ro", uri=True)
        rows = conn.execute(f"SELECT seq, {', '.join(COLUMNS)} FROM domain_events ORDER BY seq").fetchall()
        conn.close()
        for row in rows:
            count += 1
            seq, values = row[0], dict(zip(COLUMNS, row[1:]))
            where = f"{os.path.basename(db)} event {seq} ({values['event_type']})"
            try:
                values["payload"] = json.loads(values["payload"])
            except ValueError:
                failures.append(f"{where}: payload is not JSON")
                continue
            for ipath, spath in jtd.validate(envelope, values):
                failures.append(f"{where}: envelope {ipath or '/'} breaks schema {spath or '(root)'}")
            key = (values["event_type"], values["schema_version"])
            schema = payloads.get(key)
            if schema is None:
                failures.append(f"{where}: no payload schema for version {key[1]}")
                continue
            seen.add(key[0])
            for ipath, spath in jtd.validate(schema, values["payload"]):
                failures.append(f"{where}: payload {ipath or '/'} breaks schema {spath or '(root)'}")

    for line in failures:
        print(f"FAIL contracts: {line}")
    if not failures:
        unseen = sorted(files - seen)
        note = f"; not written by these runs: {', '.join(unseen)}" if unseen else ""
        print(f"ok   contracts: {count} events of {len(seen)} types match their JTD schemas{note}")
    return 1 if failures else 0


if __name__ == "__main__":
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    sys.exit(main(sys.argv[1], sys.argv[2:]))
