"""FR-CON-002: every `--json` output of the CLI matches its JTD contract.

Usage: python3 -I tools/contracts/check_cli.py <contracts dir> <samples dir>

The samples dir holds <name>.json files written by cli_samples.sh, and
<name>@<variant>.json for a second run of the same command. Each name
must have a contract at <contracts dir>/cli/<name>.v1.jtd.json, and each
contract must have a sample, so a new command cannot slip through
without one. The payload of every `events --json` entry is checked too,
against events/<type>.v1.jtd.json. Prints one `ok` line, or a `FAIL`
line per problem, and exits 1 on any failure.
"""

import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import jtd  # noqa: E402

SUFFIX = ".v1.jtd.json"


def load(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def main(contracts, samples):
    cli = os.path.join(contracts, "cli")
    schemas = {n[: -len(SUFFIX)] for n in os.listdir(cli) if n.endswith(SUFFIX)}
    files = sorted(n[:-5] for n in os.listdir(samples) if n.endswith(".json"))
    outputs = {f.split("@")[0] for f in files}
    problems = []
    for name in sorted(schemas - outputs):
        problems.append(f"{name}: contract has no sample output")
    for name in sorted(outputs - schemas):
        problems.append(f"{name}: output has no contract")
    checked = 0
    for name in sorted(schemas & outputs):
        schema = load(os.path.join(cli, name + SUFFIX))
        try:
            jtd.check_schema(schema)
        except jtd.SchemaError as err:
            problems.append(f"{name}: contract is not valid JTD: {err}")
            continue
        for sample in [f for f in files if f.split("@")[0] == name]:
            try:
                value = load(os.path.join(samples, sample + ".json"))
            except ValueError as err:
                problems.append(f"{sample}: output is not JSON: {err}")
                continue
            for instance_path, schema_path in jtd.validate(schema, value):
                problems.append(f"{sample}: {instance_path or '/'} breaks {schema_path}")
            if name == "events" and isinstance(value, list):
                for i, entry in enumerate(value):
                    path = os.path.join(contracts, "events", str(entry.get("type")) + SUFFIX)
                    if not os.path.exists(path):
                        continue  # the type enum above already failed
                    for instance_path, schema_path in jtd.validate(load(path), entry.get("payload")):
                        problems.append(f"{sample}: /{i}/payload{instance_path} breaks {entry['type']} {schema_path}")
            checked += 1
    for p in problems:
        print("FAIL", p)
    if problems:
        return 1
    print(f"ok: {checked} command outputs match their contracts")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1], sys.argv[2]))
