# Architecture

This is the short map of how Nabokov is built. The rules behind it are in
[`ENGINEERING.md`](ENGINEERING.md). Decisions and their reasons are in
`.development/decisions/`.

## The shape: a pure core and a thin shell

```
          you
           │  commands, text on stdin
           ▼
  apps/nabokov            the shell: reads arguments, does all I/O
   ├─ nabokov.gleam       commands, output, exit codes
   ├─ nabokov/mcp         `nabokov mcp`: stdin/stdout loop, tool dispatch
   ├─ nabokov/args        --flag parsing
   ├─ nabokov/store       SQLite: projects, artifacts, revisions, search, events
   └─ nabokov/schema      migrations
           │  plain values in, records and events out
           ▼
  libs/nabokov_core       the core: domain rules, pure Gleam
  libs/mcp_protocol       MCP messages and lifecycle, no transport
           ▲
           │  (never imports glue)
  glue/glust_*            generic needs over one Rust crate each
   sqlite · fs · json · time · uuid · hash
```

## The dependency rule

Each layer may depend only on the layers below it.

| Layer | Folder | May use |
|---|---|---|
| Applications | `apps/` | `libs/`, `glue/`, the Glust stdlib |
| Domain libraries | `libs/` | the Glust stdlib only |
| Protocol libraries | `libs/` | the Glust stdlib, glue that does no I/O (`glust_json`) |
| Glue packages | `glue/` | the Glust stdlib, one Rust crate through ports |

So the core has no files, no database and no clock. It cannot do I/O even
by accident, because it has no package that does I/O in its `gleam.toml`.

## Ports

There are two kinds of boundary.

1. **Rust crates.** Only glue packages talk to Rust. Each one declares
   `@external(erlang, "ports_x", "fn")` functions and maps them to a crate
   in its `glust.toml`. The app never declares a port itself.
2. **The core's needs.** The core does not call out for the time, a new id
   or a content hash. The app gets those values first and passes them in.
   For the one value that must be read inside a database transaction, the
   next human number, the store takes a build function:

   ```gleam
   store.capture(db, project_id, build: fn(number) {
     artifact.capture(ctx, new, number)   // pure: returns #(Artifact, DomainEvent)
   })
   ```

   We planned records of functions for this, but Glust cannot compile a
   record that holds a closure yet. Plain values turned out simpler, so we
   kept them (decision update, 2026-12-10).

## What one command does

`nabokov add --kind idea --title T --content C`:

1. `args` parses the flags. A bad flag is exit code 2.
2. The shell reads the clock, makes a UUID and hashes the content through
   the glue packages, and builds an `event.Context` (who, when).
3. `store.capture` opens a transaction, reads the project's counter and
   calls the build function. The core checks the input and returns the new
   artifact and its `artifact_captured` event, or a refusal (exit code 1).
4. The store writes the counter, the artifact, its first revision, the
   search row and the event, then commits. A storage error is exit code 3.
5. If earlier artifacts have the same content hash, the shell prints a note
   on stderr naming them. Capture still succeeds.

## Storage

One SQLite file per user (`--db`, or `NABOKOV_DB`, default `nabokov.db`).

- `artifacts` holds the current state; `artifact_revisions` keeps every
  version of the text.
- `domain_events` is append-only: triggers refuse `UPDATE` and `DELETE`.
- `artifact_search` is an FTS5 index over titles and text.
- `schema_migrations` records which migrations ran.

Tags and dates are stored as JSON text for now.

## Testing

- `bash tools/test.sh` runs everything: the Glust compatibility suite,
  each package's Gleam tests, and the outside checks
  (`apps/nabokov/examples/check.sh` runs every command on a fresh database).
- The core's tests need no disk and run in milliseconds.
- `bash tools/build.sh` builds the release program and writes the repo and
  Glust commits next to it.
- All scripts keep build output outside the repo (`GLUST_BUILD_DIR`,
  `CARGO_TARGET_DIR` under `/tmp`), because the repo may be on a slow
  shared drive.

## Known limits

- Glust is patched locally (`patches/glust/`, 0001 to 0039). Building needs
  a Glust with those patches.
- No records of functions and no list constants until Glust supports them.
