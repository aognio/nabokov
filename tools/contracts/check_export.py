"""FR-CON-004: a Nabokov export folder matches its JTD contracts.

Usage: python3 -I tools/contracts/check_export.py <contracts dir> <export dir>...

For each export: the manifest matches export/manifest.v1.jtd.json and its
format version is one this checker knows (a newer major version is refused
with a message, as an import must); every file the manifest lists exists,
has the SHA-256 and record count it states; every artifacts/*.md front
matter, every line of each .jsonl file and every event payload matches its
contract. Prints one `ok` line per export, or `FAIL` lines, and exits 1 on
any failure.
"""

import hashlib
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import jtd  # noqa: E402

KNOWN_VERSION = 1
JSONL = {"revisions.jsonl": "revision", "links.jsonl": "link", "sources.jsonl": "source",
         "messages.jsonl": "message", "spans.jsonl": "span", "compositions.jsonl": "composition",
         "entities.jsonl": "entity", "relationships.jsonl": "relationship",
         "statements.jsonl": "statement", "author.jsonl": "author_item", "proposals.jsonl": "proposal", "policies.jsonl": "policy", "runs.jsonl": "run", "plans.jsonl": "plan", "feedback.jsonl": "feedback", "candidates.jsonl": "candidate", "opportunities.jsonl": "opportunity", "subscriptions.jsonl": "subscription", "author_inferences.jsonl": "author_inference",
         "events.jsonl": "event"}


def load(path):
    with open(path, encoding="utf-8") as f:
        schema = json.load(f)
    jtd.check_schema(schema)
    return schema


def front_matter(text):
    """The front matter of an artifact file as a dict, and its text."""
    lines = text.split("\n")
    if lines[0] != "---":
        raise ValueError("does not start with ---")
    end = lines.index("---", 1)
    fields = {}
    for line in lines[1:end]:
        key, _, value = line.partition(": ")
        fields[key] = json.loads(value)
    body = "\n".join(lines[end + 1:])
    if not body.startswith("\n"):
        raise ValueError("no blank line after the front matter")
    return fields, body[1:]


def check(contracts, export):
    fail = []
    schemas = {name: load(os.path.join(contracts, "export", f"{name}.v1.jtd.json"))
               for name in ["manifest", "artifact"] + list(JSONL.values())}
    payloads = {}
    for name in os.listdir(os.path.join(contracts, "events")):
        event_type, version = name[: -len(".jtd.json")].rsplit(".v", 1)
        payloads[(event_type, int(version))] = load(os.path.join(contracts, "events", name))

    def errors(what, schema, value):
        for ipath, spath in jtd.validate(schema, value):
            fail.append(f"{what}: {ipath or '/'} breaks schema {spath or '(root)'}")

    with open(os.path.join(export, "manifest.json"), encoding="utf-8") as f:
        manifest = json.load(f)
    if isinstance(manifest.get("format_version"), int) and manifest["format_version"] > KNOWN_VERSION:
        return [f"manifest.json: format version {manifest['format_version']} is newer than "
                f"{KNOWN_VERSION}, the newest this checker knows; refused"]
    errors("manifest.json", schemas["manifest"], manifest)
    records = 0
    for entry in manifest.get("files", []):
        path = os.path.join(export, entry["path"])
        if not os.path.isfile(path):
            fail.append(f"{entry['path']}: listed in the manifest but missing")
            continue
        data = open(path, "rb").read()
        if hashlib.sha256(data).hexdigest() != entry["sha256"]:
            fail.append(f"{entry['path']}: SHA-256 differs from the manifest")
        text = data.decode("utf-8")
        name = entry["path"]
        if name.startswith("artifacts/"):
            try:
                fields, body = front_matter(text)
            except ValueError as e:
                fail.append(f"{name}: {e}")
                continue
            errors(name, schemas["artifact"], fields)
            # The text gets a final newline when it has none, so the hash
            # is of the body with or without that one newline.
            hashes = {hashlib.sha256(body.encode()).hexdigest()}
            if body.endswith("\n"):
                hashes.add(hashlib.sha256(body[:-1].encode()).hexdigest())
            if fields.get("content_hash") not in hashes:
                fail.append(f"{name}: the text does not match content_hash")
        elif name in JSONL:
            lines = text.split("\n")[:-1] if text else []
            if text and not text.endswith("\n"):
                fail.append(f"{name}: last line has no newline")
            if len(lines) != entry["records"]:
                fail.append(f"{name}: {len(lines)} lines, manifest says {entry['records']}")
            for i, line in enumerate(lines, 1):
                record = json.loads(line)
                records += 1
                errors(f"{name} line {i}", schemas[JSONL[name]], record)
                if name == "events.jsonl":
                    schema = payloads.get((record.get("type"), record.get("schema_version")))
                    if schema is None:
                        fail.append(f"{name} line {i}: no payload schema for {record.get('type')}")
                    else:
                        errors(f"{name} line {i} payload", schema, record.get("payload"))
    listed = {e["path"] for e in manifest.get("files", [])}
    for name in sorted(os.listdir(os.path.join(export, "artifacts"))):
        if f"artifacts/{name}" not in listed:
            fail.append(f"artifacts/{name}: not listed in the manifest")
    if not fail:
        print(f"ok   export contract: {os.path.basename(export)}: {manifest['artifacts']} artifacts, "
              f"{records} records")
    return fail


def main(contracts, exports):
    failures = []
    for export in exports:
        failures += [f"{os.path.basename(export)}: {line}" for line in check(contracts, export)]
    for line in failures:
        print(f"FAIL {line}")
    return 1 if failures else 0


if __name__ == "__main__":
    if len(sys.argv) < 3:
        sys.exit(__doc__)
    sys.exit(main(sys.argv[1], sys.argv[2:]))
