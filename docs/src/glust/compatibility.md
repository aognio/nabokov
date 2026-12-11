# Glust compatibility suite

Unit tests for a Gleam package run with `glust test --path <package>`: every
public, zero-argument `*_test` function under `test/` runs, failures (a failed
`let assert`, `panic`, `todo`) are reported one per line, and the command
exits 1 if any test fails. This needs patch 0004.

## The suite

`tools/glust-compat/` holds one small Gleam program per language feature,
with the output it must print. `run.sh` transpiles, compiles and runs each
one and prints a table.

```sh
tools/glust-compat/run.sh            # all cases
tools/glust-compat/run.sh strings    # one case
```

All cases share one Cargo target folder outside the repository
(`$GLUST_COMPAT_TARGET`, default `/tmp/glust-compat-target`).

Result on 2026-12-11, with patches 0001 to 0028: **26 of 26 pass**.

| Case | Covers |
|---|---|
| `alternatives` | Alternative patterns (`4 \| 6 \| 9 \| 11 -> 30`), with lists and with two subjects (patch 0025) |
| `branch_results` | A variable returned by a `case` branch and used again after the `case` (patch 0019); the same for the last expression of a nested block (patch 0021) |
| `bit_patterns` | Bit array patterns: byte literals and variables, utf8 literals, a `bytes` rest, guards; `io.println_error` |
| `core_shapes` | Shapes that ordinary domain code mixes: string prefix patterns, a field read then the record, case subjects reused in arms, block operands, typed constants, empty lists |
| `custom_types` | Custom types, labelled and unlabelled fields |
| `generic_equality` | `==` on values of a type parameter |
| `deep_recursion` | One million nested calls |
| `dicts` | `gleam/dict` |
| `floats` | `float.to_string` on whole and fractional numbers (patch 0022) |
| `enum_fields` | A field of a type with several variants: shared by all variants, or narrowed by `Cat(..) as c` (patch 0028) |
| `equality` | `==` and `!=` on custom, generic and record types |
| `ffi_port` | A Rust port called through `@external` |
| `generics` | Generic functions and types |
| `imported_constructors` | Constructors imported by name, as values, in patterns and as functions |
| `keyword_names` | Gleam names that are Rust keywords, also when a list pattern binds them (patch 0026) |
| `list_patterns` | `[x, ..rest]` and whole-list bindings |
| `modules` | Imports between modules |
| `nested_lists` | Lists inside `Ok(...)`, records, tuples and lists; `as` on a nested list; guards; a `Result` whose `Ok` type nothing fixes |
| `option_result` | `Option`, `Result`, `result.try` |
| `pattern_shapes` | Hex, binary, octal, negative and `1_000` int patterns, float patterns, `Rect(w: 1, ..) as r`, field guards, list `as`, nested tuples, byte patterns, `"b" as b <> rest` |
| `qualified_constructor` | `option.Some` written with its module |
| `stdlib_more` | `string.join`, `list.sort` and friends, `int.parse`, one-argument `io.debug`, `dict.update`/`map_values`/`combine`, `string_tree`, `list.flatten` |
| `strings` | Escapes and string functions |
| `strings_more` | The string functions of patch 0023: `repeat`, `pad_start`, `slice` with a negative index, `split_once`, `crop` and others |
| `tuples_pipes` | Tuples, pipes, closures returning closures |
| `update_from_field` | A record update based on a field of another record or tuple (patch 0024) |
