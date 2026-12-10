# Glust compatibility suite

`tools/glust-compat/` holds one small Gleam program per language feature,
with the output it must print. `run.sh` transpiles, compiles and runs each
one and prints a table.

```sh
tools/glust-compat/run.sh            # all cases
tools/glust-compat/run.sh strings    # one case
```

All cases share one Cargo target folder outside the repository
(`$GLUST_COMPAT_TARGET`, default `/tmp/glust-compat-target`).

Result on 2026-12-10, with patches 0001 to 0003: **12 of 12 pass**.

| Case | Covers |
|---|---|
| `custom_types` | Custom types, labelled and unlabelled fields |
| `deep_recursion` | One million nested calls |
| `dicts` | `gleam/dict` |
| `ffi_port` | A Rust port called through `@external` |
| `generics` | Generic functions and types |
| `keyword_names` | Gleam names that are Rust keywords |
| `list_patterns` | `[x, ..rest]` and whole-list bindings |
| `modules` | Imports between modules |
| `option_result` | `Option`, `Result`, `result.try` |
| `qualified_constructor` | `option.Some` written with its module |
| `strings` | Escapes and string functions |
| `tuples_pipes` | Tuples, pipes, closures returning closures |
