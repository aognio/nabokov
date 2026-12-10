# Glue packages

This folder is its own architectural layer. It is not Nabokov's code.

A glue package is a small Gleam package that gives one generic need a Gleam
API, backed by one Rust crate through a Glust port. Apps use glue packages and
never call a crate themselves.

Planned packages (none exists yet):

| Package | Need | Crate |
|---|---|---|
| `glust_json` | Encode and decode JSON | serde_json |
| `glust_sqlite` | SQLite with transactions and full-text search | rusqlite (bundled) |
| `glust_fs` | Files, stdin, arguments, environment, exit codes | Rust std |
| `glust_http` (later) | HTTP server for the web interface | to be chosen |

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
