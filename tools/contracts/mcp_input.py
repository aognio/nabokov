"""FR-CON-003: the JTD contract for each MCP tool's input, from the JSON
Schema the server publishes in `tools/list`.

Usage: python3 -I tools/contracts/mcp_input.py write|check TOOLS_JSON CONTRACTS_DIR

MCP clients need JSON Schema, so the server publishes that. The engineering
doctrine wants JTD contracts, so this turns each tool's inputSchema into
JTD, with the same fields, required fields, types and enums. `write` saves
them as mcp/<tool>.input.v1.jtd.json; `check` fails when a saved contract
and the server's schema no longer agree, so neither can change alone. It
refuses a JSON Schema keyword it does not know, rather than drop a rule
silently. Bounds JTD cannot say (minItems, maxItems) go in the metadata.
"""

import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import jtd  # noqa: E402

TYPES = {"string": "string", "integer": "int32", "boolean": "boolean"}
KNOWN = {"type", "description", "properties", "required", "additionalProperties",
         "enum", "items", "minItems", "maxItems"}


def convert(schema, where="/"):
    unknown = set(schema) - KNOWN
    if unknown:
        raise ValueError(f"{where}: no JTD form for {sorted(unknown)}")
    notes = [schema["description"]] if "description" in schema else []
    kind = schema.get("type")
    if "enum" in schema:
        out = {"enum": list(schema["enum"])}
    elif kind == "object":
        if schema.get("additionalProperties", True) is not False:
            raise ValueError(f"{where}: an object must set additionalProperties to false")
        required = set(schema.get("required", []))
        props = schema.get("properties", {})
        out = {}
        for group, wanted in (("properties", True), ("optionalProperties", False)):
            members = {name: convert(spec, f"{where}{name}/") for name, spec in props.items()
                       if (name in required) == wanted}
            if members or (wanted and not props):
                out[group] = members
    elif kind == "array":
        out = {"elements": convert(schema["items"], f"{where}items/")}
        bounds = [f"{word} {schema[key]}" for key, word in (("minItems", "at least"), ("maxItems", "at most"))
                  if key in schema]
        if bounds:
            notes.append(" and ".join(bounds) + " items.")
    elif kind in TYPES:
        out = {"type": TYPES[kind]}
    else:
        raise ValueError(f"{where}: no JTD form for type {kind!r}")
    if notes:
        out["metadata"] = {"description": " ".join(notes)}
    return out


def contracts(tools):
    out = {}
    for tool in tools["tools"]:
        schema = convert(tool["inputSchema"])
        schema["metadata"] = {"description": f"Arguments of the MCP tool `{tool['name']}`."}
        out[tool["name"]] = schema
    return out


def main(mode, tools_path, directory):
    with open(tools_path, encoding="utf-8") as f:
        wanted = contracts(json.load(f))
    target = os.path.join(directory, "mcp")
    problems = []
    for name, schema in sorted(wanted.items()):
        jtd.check_schema(schema)
        path = os.path.join(target, name + ".input.v1.jtd.json")
        text = json.dumps(schema, indent=2) + "\n"
        if mode == "write":
            with open(path, "w", encoding="utf-8") as f:
                f.write(text)
        elif not os.path.exists(path):
            problems.append(f"{name}: no input contract")
        else:
            with open(path, encoding="utf-8") as f:
                if json.load(f) != schema:
                    problems.append(f"{name}: input contract and the server's inputSchema differ "
                                    f"(run tools/contracts/mcp_input.py write)")
    saved = {n[: -len(".input.v1.jtd.json")] for n in os.listdir(target) if n.endswith(".input.v1.jtd.json")}
    for name in sorted(saved - set(wanted)):
        problems.append(f"{name}: input contract for a tool the server does not have")
    for p in problems:
        print("FAIL", p)
    if problems:
        return 1
    print(f"ok: {len(wanted)} tool input contracts {'written' if mode == 'write' else 'match the server'}")
    return 0


if __name__ == "__main__":
    sys.exit(main(*sys.argv[1:4]))
