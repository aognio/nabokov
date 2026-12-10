# Nabokov (application draft)

First implementation draft, started on 2026-12-10 and paused the same day so
that the requirements come first. It has never been compiled.

- `src/nabokov/domain/`: kinds, identifiers, uncertain dates, artifacts, events.
- `src/nabokov/support/`: text helpers and a small JSON encoder.
- `ports/`: Rust adapters for SQLite and the operating system. These will move
  into glue packages (`../../glue/`), so Nabokov keeps no ports of its own.

Known problems: `artifact.gleam` calls `string.inspect_int`, which does not
exist; `dates.gleam` and `ids.gleam` call `int.parse`, which Glust's Gleam
interface does not offer yet.
