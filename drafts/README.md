# Draft code (paused)

This folder holds the first implementation draft, started on 2026-12-10 and
paused the same day so that the requirements and backlog come first.

- Not compiled yet. Treat it as a sketch, not working code.
- `app/src/nabokov/domain/`: kinds, identifiers, uncertain dates, artifacts, events.
- `app/src/nabokov/support/`: text helpers and a small JSON encoder.
- `app/ports/`: Rust adapters for SQLite (rusqlite, bundled) and the operating system.

The Glust compatibility suite in `../glust-compat/` does run; see the backlog.
