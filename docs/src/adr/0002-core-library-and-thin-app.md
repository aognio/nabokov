# ADR 0002: A core library with a thin app

Status: Decided by the owner (2026-12-10); reversible.

## Context

The owner's engineering doctrine asks for library-first design and ports
and adapters, applied in proportion.

## Decision

`libs/nabokov_core` holds the domain and use cases in pure Gleam: no I/O
and no glue packages. `apps/nabokov` is the program: it reads the clock,
makes ids and hashes, opens the transaction, calls the pure core function
and stores what it returns ("functional core, imperative shell"). It also
holds the inbound adapters (command line and MCP).

The first plan passed ports into the core as records of functions. Glust
cannot yet keep a closure in a record field, so the core takes plain values
instead.

## Consequences

The dependency rule is: `apps/` may use `libs/` and `glue/`; `libs/` may
not use `apps/`. The core is tested without a database. Going back to one
package means moving one folder and deleting one path dependency.

## Revisit when

Glust supports function fields, or a provider port needs them.
