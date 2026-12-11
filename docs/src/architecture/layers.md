# Layers of the monorepo

Everything lives in one repository. Each top-level folder is one layer, and a
layer may only depend on the layers below it in this list.

| Folder | Layer | May depend on |
|---|---|---|
| `apps/` | Applications. `apps/nabokov/` is the novel tool's thin shell: it reads commands, builds the ports from glue packages and calls the core. | `libs/`, `glue/`, Glust stdlib |
| `libs/` | Libraries with the product's logic. `libs/nabokov_core/` holds Nabokov's domain and use cases in pure Gleam: no files, no database, no clock. | Glust stdlib only |
| `glue/` | Glue packages: small Gleam packages that give a generic need (JSON, SQLite, files, HTTP) a Gleam API over one Rust crate. Not Nabokov code. | Glust stdlib, Rust crates through ports |
| `tools/` | Developer tools, such as the Glust compatibility suite. | Glust |
| `patches/` | Local changes to tools we depend on (Glust), kept as patch files. | — |
| `docs/` | This book. | — |

## Rules

- Application code never talks to a Rust crate directly. If an app needs
  something generic, it goes into a glue package first.
- A glue package does one job and names the crate it wraps in its README.
- Apps and glue packages depend on each other by path in `gleam.toml`.
  (Glust compiles path dependencies since patch 0006.)
- `libs/` never imports a glue package. The app reads the clock, makes ids
  and hashes, and passes them to the core as plain values. Storage stays in
  the app; the store gives the core a build function only for the next human
  number, which must be read inside a transaction. This keeps the core
  testable without a disk or a database. (Records of functions were the
  first plan; Glust cannot compile them yet. See `ARCHITECTURE.md`.)
- The split into `libs/` and `apps/` is a reversible decision (2026-12-10).
