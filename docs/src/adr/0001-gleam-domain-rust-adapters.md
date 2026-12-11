# ADR 0001: Domain logic in Gleam, Rust only for adapters

Status: Decided (required by the specification, §1 and §8.3).

## Context

Nabokov could be written mostly in Rust, which would avoid Glust's gaps.
The specification rules this out: Gleam is a deliberate constraint, and
Nabokov exists partly to validate Glust.

## Decision

All rules (validation, numbering, canon, events, queries, context
building) are written in Gleam. Rust appears only in small ports for
SQLite, files and process, time, ids and hashing. Ports take and return
plain values and hold no business rules. When Glust lacks something, the
fix goes into Glust: a minimal repro, the smallest general fix and a
regression test.

## Consequences

Some Nabokov work becomes Glust work; see
[Local Glust patches](../glust/patches.md). SQL text is written in Gleam
and the SQLite port only runs it.

## Revisit when

The owner changes the language constraint.
