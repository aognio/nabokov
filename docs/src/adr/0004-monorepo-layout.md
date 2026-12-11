# ADR 0004: One monorepo, layers as top-level folders

Status: Decided by the owner (2026-12-10).

## Context

The owner's words: "For now, everything under a single repo, a monorepo
setup. For docs, we use mdBook at the top-level "docs"."

## Decision

One repository with `apps/`, `libs/`, `glue/`, `tools/` (including the
Glust compatibility suite), `patches/glust/` and `docs/` (this book).
`.tool-versions` at the root pins the tools. See
[Layers of the monorepo](../architecture/layers.md).

## Consequences

Every layer changes together in one commit. Stable documents live in the
book.

## Revisit when

The glue packages or the core need their own release cycle.
