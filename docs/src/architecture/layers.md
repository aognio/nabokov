# Layers of the monorepo

Everything lives in one repository. Each top-level folder is one layer, and a
layer may only depend on the layers below it in this list.

| Folder | Layer | May depend on |
|---|---|---|
| `apps/` | Applications. `apps/nabokov/` is the novel tool. | `glue/`, Glust stdlib |
| `glue/` | Glue packages: small Gleam packages that give a generic need (JSON, SQLite, files, HTTP) a Gleam API over one Rust crate. Not Nabokov code. | Glust stdlib, Rust crates through ports |
| `tools/` | Developer tools, such as the Glust compatibility suite. | Glust |
| `patches/` | Local changes to tools we depend on (Glust), kept as patch files. | — |
| `docs/` | This book. | — |

## Rules

- Application code never talks to a Rust crate directly. If an app needs
  something generic, it goes into a glue package first.
- A glue package does one job and names the crate it wraps in its README.
- Apps and glue packages depend on each other by path in `gleam.toml`.
  Glust does not support this yet; it is the next Glust change after the
  test runner and the missing stdlib functions.
