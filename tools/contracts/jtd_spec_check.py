"""Run jtd.py against the official JTD test suite.

Usage: python3 -I tools/contracts/jtd_spec_check.py DIR

DIR holds validation.json and invalid_schemas.json from the tests folder of
github.com/jsontypedef/json-typedef-spec. They are not kept in this repo,
because that repo states no license; download them by hand to run this.
Every validation case must give exactly the expected errors, and every
invalid schema must be refused. Prints one line per difference and a
summary; exits 1 on any difference.
"""

import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import jtd  # noqa: E402


def pointer(tokens):
    return "".join("/" + str(t).replace("~", "~0").replace("/", "~1") for t in tokens)


def main(directory):
    with open(os.path.join(directory, "validation.json"), encoding="utf-8") as f:
        cases = json.load(f)
    with open(os.path.join(directory, "invalid_schemas.json"), encoding="utf-8") as f:
        invalid = json.load(f)
    differences = 0
    for name, case in cases.items():
        try:
            jtd.check_schema(case["schema"])
        except jtd.SchemaError as err:
            print(f"DIFF {name}: valid schema refused: {err}")
            differences += 1
            continue
        want = sorted((pointer(e["instancePath"]), pointer(e["schemaPath"])) for e in case["errors"])
        got = sorted(jtd.validate(case["schema"], case["instance"]))
        if want != got:
            print(f"DIFF {name}: want {want}, got {got}")
            differences += 1
    for name, schema in invalid.items():
        try:
            jtd.check_schema(schema)
        except jtd.SchemaError:
            continue
        print(f"DIFF {name}: invalid schema accepted")
        differences += 1
    print(f"{len(cases)} validation cases, {len(invalid)} invalid schemas, {differences} differences")
    return 1 if differences else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1]))
