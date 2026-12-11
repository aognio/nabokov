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

Result on 2026-12-11, with patches 0001 to 0044: **37 of 37 pass**.

| Case | Covers |
|---|---|
| `arithmetic` | Guards with arithmetic, field and tuple access and `<>`; `x / 0`, `x % 0` and `x /. 0.0` are zero, as in Gleam; constants built with `<>` (patch 0037) |
| `field_in_branches` | A record field read as the value of a case branch, with the record read again after the case (patch 0041) |
| `constructor_values` | Constructors passed to functions as values: imported and local, with and without labels, kept in a variable; a module named `box`, a Rust keyword (patch 0040) |
| `as_patterns` | `as` patterns over records and string literals, record patterns mixing positional and labelled arguments, guards, the same names inside and outside lists (patch 0036) |
| `alternatives` | Alternative patterns (`4 \| 6 \| 9 \| 11 -> 30`), with lists and with two subjects (patch 0025) |
| `branch_results` | A variable returned by a `case` branch and used again after the `case` (patch 0019); the same for the last expression of a nested block (patch 0021) |
| `bit_patterns` | Bit array patterns: byte literals and variables, utf8 literals, a `bytes` rest, guards; `io.println_error` |
| `constants` | Constants holding records, lists, tuples, strings and prelude values, used locally, from another module, in guards and as the base of a record update (patch 0032) |
| `core_shapes` | Shapes that ordinary domain code mixes: string prefix patterns, a field read then the record, case subjects reused in arms, block operands, typed constants, empty lists |
| `custom_types` | Custom types, labelled and unlabelled fields |
| `generic_equality` | `==` on values of a type parameter |
| `deep_recursion` | One million nested calls |
| `destructure_then_reuse` | A variable taken apart by a `let` tuple pattern stays usable afterwards (patch 0043) |
| `dicts` | `gleam/dict` |
| `floats` | `float.to_string` on whole and fractional numbers (patch 0022) |
| `echo_pipeline` | `echo` as a pipeline step, with a message, and as an expression (patch 0029) |
| `enum_fields` | A field of a type with several variants: shared by all variants, or narrowed by `Cat(..) as c` (patch 0028) |
| `equality` | `==` and `!=` on custom, generic and record types |
| `ffi_port` | A Rust port called through `@external` |
| `generics` | Generic functions and types |
| `imported_constructors` | Constructors imported by name, as values, in patterns and as functions |
| `internal_values` | `@internal` types, constants and functions used from another module, and a `@deprecated` function (patch 0035) |
| `keyword_names` | Gleam names that are Rust keywords, also when a list pattern binds them (patch 0026) |
| `labelled_arguments` | Record calls with positional, labelled and mixed arguments (patch 0030) |
| `list_patterns` | `[x, ..rest]` and whole-list bindings |
| `modules` | Imports between modules |
| `nested_lists` | Lists inside `Ok(...)`, records, tuples and lists; `as` on a nested list; guards; a `Result` whose `Ok` type nothing fixes |
| `option_result` | `Option`, `Result`, `result.try` |
| `pattern_shapes` | Hex, binary, octal, negative and `1_000` int patterns, float patterns, `Rect(w: 1, ..) as r`, field guards, list `as`, nested tuples, byte patterns, `"b" as b <> rest` |
| `pipe_from_variable` | A pipeline that starts from a variable or a record field leaves it usable afterwards (patch 0044) |
| `qualified_constructor` | `option.Some` written with its module |
| `stdlib_more` | `string.join`, `list.sort` and friends, `int.parse`, one-argument `io.debug`, `dict.update`/`map_values`/`combine`, `string_tree`, `list.flatten` |
| `stdlib_lists` | `gleam/list`, `gleam/int` and `gleam/option` functions added in patch 0033, called with Gleam's labels, on custom types too; a `None` whose type nothing fixes (patch 0034) |
| `strings` | Escapes and string functions |
| `strings_more` | The string functions of patch 0023: `repeat`, `pad_start`, `slice` with a negative index, `split_once`, `crop` and others |
| `tuples_pipes` | Tuples, pipes, closures returning closures |
| `update_from_field` | A record update based on a field of another record or tuple (patch 0024) |

## Known gaps

These are refused with a clear error, or differ from Gleam, as of patch
0041. Nabokov uses none of them.

| Gap | What happens |
|---|---|
| A top-level module whose name is a Rust keyword (`src/box.gleam`) | The generated `mod box;` does not compile. A nested one (`src/shapes/box.gleam`) works since patch 0040. |
| Bit array segments with `size`, `unit`, `float`, `utf16`, `utf32` or endianness options | Glust stops with "not supported yet" |
| `echo` with a message that is not a string literal | Glust stops with "not supported yet" |
| Constants built with a record update or an operator (`"a" <> "b"`) | Glust stops with "not supported yet" |
| `echo` output | Prints `__echo = <Rust debug form>` to standard error, not Gleam's file, line and Gleam syntax |
| `list.fold_until`, `list.group`, `list.shuffle`, `list.sample`, `int.random`, bitwise `int` functions | Not in Glust's stdlib yet |
| `string.inspect` | Missing; `io.debug` and `echo` print Rust's debug form instead of Gleam's |
| Functions kept in lists, tuples or records | Rust rejects them (a closure is not a `fn` pointer); see the open design question on function values |
| Glust-only names: `list.index`, `option.unwrap_or`, `option.and`, `option.value`, `result.unwrap_or`, `result.map2` | Work under Glust but not in Gleam; avoid them in portable code |
