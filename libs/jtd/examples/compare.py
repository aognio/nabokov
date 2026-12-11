"""Compare the Gleam jtd library with tools/contracts/jtd.py, case by case.

Usage: python3 -I compare.py PATH/TO/jtd_cases [--spec DIR] [--samples CONTRACT SAMPLE...]

Cases always include every contract under docs/src/contracts with a few
plain instances, and many small schemas. With --spec DIR, the official JSON
Typedef suite (validation.json, invalid_schemas.json) is added and the
expected errors are checked too. With --samples, each SAMPLE file is
checked against CONTRACT. Both validators must refuse the same schemas and
report the same errors, in any order. Prints differences and a summary;
exits 1 on any.
"""
import json
import os
import subprocess
import sys
import tempfile

here = os.path.dirname(os.path.abspath(__file__))
root = os.path.abspath(os.path.join(here, "..", "..", ".."))
sys.path.insert(0, os.path.join(root, "tools", "contracts"))
import jtd  # noqa: E402

PLAIN = [None, True, 0, -1, 3.0, 2.5, 300, "x", "2026-12-11T21:01:52Z", [], [1, "a"], {}, {"a": 1}]
SMALL = [{}, {"type": "string"}, {"type": "uint8", "nullable": True}, {"type": "timestamp"},
         {"enum": ["a", "b"]}, {"elements": {"type": "int8"}}, {"values": {"type": "boolean"}},
         {"properties": {"a": {"type": "string"}}, "optionalProperties": {"b": {}}},
         {"optionalProperties": {"a": {}}, "additionalProperties": True},
         {"definitions": {"n": {"type": "int32"}}, "elements": {"ref": "n"}},
         {"discriminator": "k", "mapping": {"a": {"properties": {"v": {"type": "string"}}}}},
         {"type": "int64"}, {"additionalProperties": True}, {"ref": "x"}, {"enum": []}, [], 5]


def pointer(tokens):
    return "".join("/" + str(t).replace("~", "~0").replace("/", "~1") for t in tokens)


def python_answer(schema, instance):
    try:
        jtd.check_schema(schema)
    except jtd.SchemaError:
        return None
    return sorted(jtd.validate(schema, instance))


def main(argv):
    program, rest = argv[0], argv[1:]
    cases, labels, expected = [], [], []
    contracts = os.path.join(root, "docs", "src", "contracts")
    for dirpath, _, files in os.walk(contracts):
        for name in sorted(files):
            if name.endswith(".jtd.json"):
                with open(os.path.join(dirpath, name), encoding="utf-8") as f:
                    schema = json.load(f)
                for i, instance in enumerate(PLAIN):
                    cases.append({"schema": schema, "instance": instance})
                    labels.append(f"{name} plain {i}")
                    expected.append(None)
    for i, schema in enumerate(SMALL):
        for j, instance in enumerate(PLAIN):
            cases.append({"schema": schema, "instance": instance})
            labels.append(f"small {i} plain {j}")
            expected.append(None)
    if "--spec" in rest:
        spec = rest[rest.index("--spec") + 1]
        with open(os.path.join(spec, "validation.json"), encoding="utf-8") as f:
            for name, case in json.load(f).items():
                cases.append({"schema": case["schema"], "instance": case["instance"]})
                labels.append(f"spec {name}")
                expected.append(sorted((pointer(e["instancePath"]), pointer(e["schemaPath"]))
                                       for e in case["errors"]))
        with open(os.path.join(spec, "invalid_schemas.json"), encoding="utf-8") as f:
            for name, schema in json.load(f).items():
                cases.append({"schema": schema, "instance": None})
                labels.append(f"spec invalid {name}")
                expected.append("refused")
    if "--samples" in rest:
        args = rest[rest.index("--samples") + 1:]
        for contract, sample in zip(args[0::2], args[1::2]):
            with open(contract, encoding="utf-8") as f:
                schema = json.load(f)
            with open(sample, encoding="utf-8") as f:
                cases.append({"schema": schema, "instance": json.load(f)})
            labels.append(f"sample {os.path.basename(sample)}")
            expected.append(None)
    with tempfile.NamedTemporaryFile("w", suffix=".json", delete=False, encoding="utf-8") as f:
        json.dump(cases, f)
    try:
        run = subprocess.run([program, f.name], capture_output=True, text=True, check=True)
    finally:
        os.unlink(f.name)
    answers = json.loads(run.stdout)
    differences = 0
    for label, case, answer, want in zip(labels, cases, answers, expected):
        gleam = None if "schema_error" in answer else sorted(tuple(e) for e in answer["errors"])
        python = python_answer(case["schema"], case["instance"])
        problems = []
        if gleam != python:
            problems.append(f"gleam {gleam} but python {python}")
        if want == "refused" and gleam is not None:
            problems.append("the suite says this schema is invalid")
        elif isinstance(want, list) and gleam != want:
            problems.append(f"the suite expects {want}")
        if problems:
            differences += 1
            print(f"DIFF {label}: " + "; ".join(problems))
    print(f"{len(cases)} cases, {differences} differences")
    return 1 if differences else 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
