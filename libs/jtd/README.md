# jtd

JSON Type Definition ([RFC 8927](https://www.rfc-editor.org/rfc/rfc8927)) in
pure Gleam, built with Glust. Nabokov's contracts are JTD schemas (see the
Contracts page of the book).

```gleam
import jtd

let assert Ok(schema) = jtd.parse(schema_json)
jtd.validate(schema, value)
// [ValidationError(instance_path: "/age", schema_path: "/properties/age/type")]
```

- `parse(Json) -> Result(Schema, String)` checks that a value is a valid
  schema (RFC 8927 section 2). The error names the problem and its place.
- `validate(Schema, Json) -> List(ValidationError)` returns the errors the
  RFC defines, in order: the JSON Pointer of the bad value and of the rule.
- `is_valid` and `is_timestamp` (RFC 3339, with leap years and second 60).

It depends only on `glue/glust_json`.

## Tests

```sh
tools/glue-test.sh libs/jtd
```

This runs the unit tests and `examples/check.sh`. The check builds
`examples/jtd_cases`, a small program that answers many cases at once, and
compares every answer with `tools/contracts/jtd.py`: every contract in the
book, many small schemas, and, with `JTD_SPEC_DIR` set, the official JSON
Typedef test suite (`validation.json` and `invalid_schemas.json`). On
2026-12-11: 1339 cases without the suite and 1704 with it, 0 differences.

## How it works

`parse` turns the schema into a tree: a `Node` (nullable or not) holds one of
the eight forms of RFC 8927, and `Elements`, `Values`, the properties and the
discriminator mapping hold nodes again. `validate` walks that tree. The type is
recursive, so this library is also a test of Glust patch 0051, which boxes
such fields in the Rust output (G0.40). Before that patch the schema was kept
as JSON and read again at every step.
