# ADR 0003: Generic needs go through glue packages

Status: Decided by the owner (2026-12-10).

## Context

Nabokov needs JSON, SQLite, files, time, ids and hashing. Each needs a
Rust crate behind a Gleam API. The owner asked for these to be "some other
architectural layer, not Nabokov's own code".

## Decision

Each need gets a small Gleam package with a thin Rust port, in the
top-level `glue/` folder: `glust_fs`, `glust_hash`, `glust_json`,
`glust_sqlite`, `glust_time` and `glust_uuid`. Apps depend on them by path.
Each has its own tests, which also serve as Glust tests.

## Consequences

Glust needed path dependencies first (patch 0006). How a glue package
declares its port is described in the
[compatibility report](../glust/compatibility.md#externals-and-glue-packages).

## Revisit when

The packages are wanted by other projects, or belong with Glust itself.
