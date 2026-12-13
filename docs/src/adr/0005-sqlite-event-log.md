# ADR 0005: SQLite with an append-only event log

Status: Decided (required by the specification, §7, §25 and §26).

## Context

Creative work must never lose history, and state must be rebuildable.
The specification asks for local-first storage with few dependencies.

## Decision

SQLite through `rusqlite` with its bundled SQLite. Every change writes one
domain event and updates the current-state tables in the same transaction.
`domain_events` refuses UPDATE and DELETE through triggers. Foreign keys
are on, the journal is in WAL mode, migrations are numbered and search uses
FTS5. Numbers come from a per-project counter that is updated only while it
still holds the expected value, so a number is never used twice.

## Consequences

Reads are fast because they use the current-state tables. `doctor
--replay` rebuilds every record (artifacts, links, sources, conversations,
spans, compositions, entities, relationships, statements) from events and
compares. Server
databases, graph stores and vector stores are left out of the first
versions.

## Revisit when

A single file stops being enough, for example for several writers at once.
