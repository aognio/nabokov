"""A small JSON Type Definition (RFC 8927) validator, standard library only.

It checks that a schema is well formed (section 2) and validates an
instance against it (section 3.3), returning the errors as
(instance path, schema path) pairs of JSON Pointers, as the RFC defines.
Used by tools/contracts/check_events.py. Run it alone to self-test:
    python3 -I tools/contracts/jtd.py
"""

import datetime
import math
import re

FORM_KEYWORDS = {
    "empty": set(),
    "ref": {"ref"},
    "type": {"type"},
    "enum": {"enum"},
    "elements": {"elements"},
    "properties": {"properties", "optionalProperties", "additionalProperties"},
    "values": {"values"},
    "discriminator": {"discriminator", "mapping"},
}
SHARED = {"metadata", "nullable", "definitions"}
KEYWORD_TYPES = {"metadata": dict, "nullable": bool, "definitions": dict, "ref": str, "type": str,
                 "enum": list, "properties": dict, "optionalProperties": dict,
                 "additionalProperties": bool, "discriminator": str, "mapping": dict}
KIND_NAMES = {dict: "object", bool: "boolean", str: "string", list: "array"}
TYPES = {"boolean", "string", "timestamp", "float32", "float64",
         "int8", "uint8", "int16", "uint16", "int32", "uint32"}
INT_RANGES = {"int8": (-128, 127), "uint8": (0, 255), "int16": (-32768, 32767),
              "uint16": (0, 65535), "int32": (-2**31, 2**31 - 1), "uint32": (0, 2**32 - 1)}
RFC3339 = re.compile(
    r"^\d{4}-\d{2}-\d{2}[Tt]\d{2}:\d{2}:(\d{2})(\.\d+)?([Zz]|[+-]\d{2}:\d{2})$")


class SchemaError(ValueError):
    pass


def form(schema):
    """The one form a schema has, or SchemaError."""
    found = [name for name, keys in FORM_KEYWORDS.items()
             if keys and keys & schema.keys()]
    if len(found) > 1:
        raise SchemaError(f"keywords of several forms: {sorted(schema)}")
    name = found[0] if found else "empty"
    unknown = set(schema) - FORM_KEYWORDS[name] - SHARED
    if unknown:
        raise SchemaError(f"unknown keywords {sorted(unknown)}")
    return name


def check_schema(schema, root=None, is_root=True):
    """Raise SchemaError if `schema` is not a valid JTD schema."""
    if not isinstance(schema, dict):
        raise SchemaError("a schema must be a JSON object")
    root = schema if root is None else root
    for key, kind in KEYWORD_TYPES.items():
        if key in schema and not isinstance(schema[key], kind):
            raise SchemaError(f"{key} must be a JSON {KIND_NAMES[kind]}")
    if "definitions" in schema:
        if not is_root:
            raise SchemaError("definitions are only allowed at the root")
        for sub in schema["definitions"].values():
            check_schema(sub, root, False)
    if "nullable" in schema and not isinstance(schema["nullable"], bool):
        raise SchemaError("nullable must be a boolean")
    kind = form(schema)
    if kind == "ref":
        if schema["ref"] not in root.get("definitions", {}):
            raise SchemaError(f"ref to a missing definition: {schema['ref']}")
    elif kind == "type":
        if schema["type"] not in TYPES:
            raise SchemaError(f"unknown type {schema['type']}")
    elif kind == "enum":
        values = schema["enum"]
        if not values or len(set(values)) != len(values) or not all(isinstance(v, str) for v in values):
            raise SchemaError("enum must be a non-empty list of distinct strings")
    elif kind == "elements":
        check_schema(schema["elements"], root, False)
    elif kind == "values":
        check_schema(schema["values"], root, False)
    elif kind == "properties":
        if "properties" not in schema and "optionalProperties" not in schema:
            raise SchemaError("additionalProperties needs properties or optionalProperties")
        if not isinstance(schema.get("additionalProperties", False), bool):
            raise SchemaError("additionalProperties must be a boolean")
        required = schema.get("properties", {})
        optional = schema.get("optionalProperties", {})
        if set(required) & set(optional):
            raise SchemaError("a property is both required and optional")
        for sub in list(required.values()) + list(optional.values()):
            check_schema(sub, root, False)
    elif kind == "discriminator":
        if "discriminator" not in schema or "mapping" not in schema:
            raise SchemaError("a discriminator form needs both discriminator and mapping")
        if not isinstance(schema["discriminator"], str):
            raise SchemaError("discriminator must be a string")
        if not isinstance(schema["mapping"], dict):
            raise SchemaError("mapping must be an object")
        for sub in schema["mapping"].values():
            if form(sub) != "properties" or sub.get("nullable"):
                raise SchemaError("discriminator mapping values must be non-nullable properties forms")
            tag = schema["discriminator"]
            if tag in sub.get("properties", {}) or tag in sub.get("optionalProperties", {}):
                raise SchemaError("a mapping value may not define the discriminator tag")
            check_schema(sub, root, False)


def _timestamp_ok(text):
    match = RFC3339.match(text)
    if not match:
        return False
    # Section 3.3.3 allows a leap second (60): check the rest with :59.
    if match.group(1) == "60":
        text = text[:17] + "59" + text[19:]
    try:
        datetime.datetime.fromisoformat(text.replace("z", "Z").replace("t", "T").replace("Z", "+00:00"))
    except ValueError:
        return False
    return True


def _esc(token):
    return str(token).replace("~", "~0").replace("/", "~1")


def validate(schema, instance, root=None, ipath="", spath="", tag=None):
    """The errors of `instance` against `schema`: (instance path, schema path)."""
    root = schema if root is None else root
    errors = []
    if schema.get("nullable") and instance is None:
        return errors
    kind = form(schema)
    if kind == "ref":
        return validate(root["definitions"][schema["ref"]], instance, root, ipath,
                        f"/definitions/{_esc(schema['ref'])}")
    if kind == "type":
        t = schema["type"]
        ok = {
            "boolean": lambda v: isinstance(v, bool),
            "string": lambda v: isinstance(v, str),
            "timestamp": lambda v: isinstance(v, str) and _timestamp_ok(v),
            "float32": lambda v: isinstance(v, (int, float)) and not isinstance(v, bool),
            "float64": lambda v: isinstance(v, (int, float)) and not isinstance(v, bool),
        }.get(t)
        if ok is None:
            low, high = INT_RANGES[t]
            ok = lambda v: (isinstance(v, (int, float)) and not isinstance(v, bool)
                            and math.isfinite(v) and float(v).is_integer() and low <= v <= high)
        if not ok(instance):
            errors.append((ipath, spath + "/type"))
    elif kind == "enum":
        if not isinstance(instance, str) or instance not in schema["enum"]:
            errors.append((ipath, spath + "/enum"))
    elif kind == "elements":
        if not isinstance(instance, list):
            errors.append((ipath, spath + "/elements"))
        else:
            for i, item in enumerate(instance):
                errors += validate(schema["elements"], item, root, f"{ipath}/{i}", spath + "/elements")
    elif kind == "values":
        if not isinstance(instance, dict):
            errors.append((ipath, spath + "/values"))
        else:
            for key, value in instance.items():
                errors += validate(schema["values"], value, root, f"{ipath}/{_esc(key)}", spath + "/values")
    elif kind == "properties":
        if not isinstance(instance, dict):
            key = "properties" if "properties" in schema else "optionalProperties"
            errors.append((ipath, f"{spath}/{key}"))
        else:
            required = schema.get("properties", {})
            optional = schema.get("optionalProperties", {})
            for key, sub in required.items():
                if key not in instance:
                    errors.append((ipath, f"{spath}/properties/{_esc(key)}"))
                else:
                    errors += validate(sub, instance[key], root, f"{ipath}/{_esc(key)}",
                                       f"{spath}/properties/{_esc(key)}")
            for key, sub in optional.items():
                if key in instance:
                    errors += validate(sub, instance[key], root, f"{ipath}/{_esc(key)}",
                                       f"{spath}/optionalProperties/{_esc(key)}")
            if not schema.get("additionalProperties", False):
                for key in instance:
                    if key not in required and key not in optional and key != tag:
                        errors.append((f"{ipath}/{_esc(key)}", spath))
    elif kind == "discriminator":
        name = schema["discriminator"]
        if not isinstance(instance, dict):
            errors.append((ipath, spath + "/discriminator"))
        elif name not in instance:
            errors.append((ipath, spath + "/discriminator"))
        elif not isinstance(instance[name], str):
            errors.append((f"{ipath}/{_esc(name)}", spath + "/discriminator"))
        elif instance[name] not in schema["mapping"]:
            errors.append((f"{ipath}/{_esc(name)}", spath + "/mapping"))
        else:
            key = instance[name]
            errors += validate(schema["mapping"][key], instance, root, ipath,
                               f"{spath}/mapping/{_esc(key)}", tag=name)
    return errors


def _self_test():
    cases = [
        ({}, None, []),
        ({"type": "string"}, None, [("", "/type")]),
        ({"type": "string", "nullable": True}, None, []),
        ({"type": "uint8"}, 256, [("", "/type")]),
        ({"type": "int32"}, 3.0, []),
        ({"type": "int32"}, 3.5, [("", "/type")]),
        ({"type": "int32"}, True, [("", "/type")]),
        ({"type": "timestamp"}, "1990-12-31T23:59:60Z", []),
        ({"type": "timestamp"}, "2026-12-11T21:01:52.105Z", []),
        ({"type": "timestamp"}, "2026-12-11 21:01", [("", "/type")]),
        ({"enum": ["a", "b"]}, "c", [("", "/enum")]),
        ({"elements": {"type": "string"}}, ["a", 1], [("/1", "/elements/type")]),
        ({"values": {"type": "string"}}, {"a/b": 1}, [("/a~1b", "/values/type")]),
        ({"properties": {"a": {"type": "string"}}}, {}, [("", "/properties/a")]),
        ({"properties": {"a": {"type": "string"}}}, {"a": "x", "b": 1}, [("/b", "")]),
        ({"optionalProperties": {"a": {"type": "string"}}}, {"a": 1}, [("/a", "/optionalProperties/a/type")]),
        ({"properties": {}, "additionalProperties": True}, {"b": 1}, []),
        ({"definitions": {"s": {"type": "string"}}, "ref": "s"}, 1, [("", "/definitions/s/type")]),
        ({"discriminator": "k", "mapping": {"x": {"properties": {"n": {"type": "int8"}}}}},
         {"k": "x", "n": 1}, []),
        ({"discriminator": "k", "mapping": {"x": {"properties": {}}}}, {"k": "y"}, [("/k", "/mapping")]),
    ]
    for schema, instance, want in cases:
        check_schema(schema)
        got = validate(schema, instance)
        assert sorted(got) == sorted(want), (schema, instance, got, want)
    bads = [{"type": "int64"}, {"ref": "missing"}, {"type": "string", "enum": ["a"]},
                {"elements": {"definitions": {}}}, {"enum": ["a", "a"]},
                {"properties": {"a": {}}, "optionalProperties": {"a": {}}}, {"what": 1},
                # Found by the official suite (tools/contracts/jtd_spec_check.py):
                {"properties": {}, "additionalProperties": "yes"}, {"additionalProperties": True},
                {"discriminator": 1, "mapping": {}}, {"mapping": {}}]
    bad_schemas = 0
    for bad in bads:
        bad_schemas += 1
        try:
            check_schema(bad)
        except SchemaError:
            continue
        raise AssertionError(f"accepted a bad schema: {bad}")
    print(f"ok   jtd self-test ({len(cases)} instances, {bad_schemas} bad schemas)")


if __name__ == "__main__":
    _self_test()
