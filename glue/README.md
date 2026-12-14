# Glue packages

This folder is its own architectural layer. It is not Nabokov's code.

A glue package is a small Gleam package that gives one generic need a Gleam
API, backed by one Rust crate through a Glust port. Apps use glue packages and
never call a crate themselves.

| Package | Need | Crate | State |
|---|---|---|---|
| `glust_json` | Encode and decode JSON | serde_json | done, 8 tests |
| `glust_sqlite` | SQLite with transactions and full-text search | rusqlite (bundled) | done, 14 tests |
| `glust_fs` | Files, stdin, arguments, environment, exit codes | Rust std | done, 9 tests + 6 checks |
| `glust_time` | Current time, RFC 3339 text | Rust std | done, 6 tests |
| `glust_uuid` | UUIDv7 ids that sort by time; repeatable ones from a time and a count | uuid | done, 5 tests |
| `glust_counter` | Named counters that last as long as the process | Rust std | done, 2 tests |
| `glust_hash` | SHA-256 of text and bytes; random keys | sha2, Rust std | done, 4 tests |
| `glust_http` | A small HTTP/1.1 server on localhost (spike for the web interface) | Rust std | spike, 16 tests + 8 checks |
| `glust_build` | The version of the Glust that built the program | none (reads `GLUST_VERSION`) | done, 1 test |

Each package has its own `gleam.toml`, `glust.toml`, `src/`, `ports/`,
`test/` and README. Apps depend on them by path:

```toml
[dependencies]
glust_sqlite = { path = "../../glue/glust_sqlite" }
```

Glust compiles path dependencies with patch 0006: each package's `src/`
(not its tests), its `ports/`, and its `glust.toml` crate mappings (the
app's own mapping wins). Two packages may not define the same module name
or ship the same port file, so name modules after the package
(`glust_sqlite/...`) and ports `ports_<package>.rs`.

## Making a glue package

Copy the layout of `glust_json`:

```text
glue/glust_<name>/
  gleam.toml        name = "glust_<name>"; path dependencies only
  glust.toml        [ffi.mappings] for the crates the port uses
  src/glust_<name>.gleam        public API; more modules go under src/glust_<name>/
  ports/ports_glust_<name>.rs   the Rust port (the only Rust in the package)
  test/glust_<name>_test.gleam  `pub fn *_test()` functions for `glust test`
  README.md         what it offers, its limits, how to test
```

Rules:

- Module names and port file names start with the package name. Glust
  compiles an app and all its dependencies into one crate, so two packages
  cannot share a module or port name.
- The Gleam API speaks in plain Gleam types (`Result`, custom types). Rust
  types never leak into it.
- No Nabokov words in a glue package: it must be usable by any app.
- A Gleam type cannot hold a Rust value (a connection, a file handle). Keep
  such values in a table inside the port and give Gleam an opaque type that
  holds the id, as `glust_sqlite` does with `Connection`.
- Run all glue tests with `bash tools/glue-test.sh`. A package may add
  `examples/check.sh` for what a test inside the program cannot see
  (standard input, exit codes); the script runs it after the tests.
