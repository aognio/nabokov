# ADR 0008: A large main-thread stack instead of tail calls

Status: Decided for now.

## Context

Gleam has no loops, so recursion is how code repeats. Glust emits plain
Rust recursion, and one million nested calls overflowed the default stack.

## Decision

Generated programs run `main` on a thread with a 1 GiB stack and exit with
code 101 if it panics (patch 0001). Since patch 0110 a Gleam crash
(`panic`, `todo`, a failed `assert`) exits with code 1 and Gleam's own report,
as `gleam run` does; other panics keep 101.

## Consequences

The memory is reserved, not used, so the cost is low. Recursion that is not
in tail position over very large inputs can still overflow. Tail-call
elimination in Glust is planned but not done.

## Revisit when

Much larger inputs are needed, or Glust gains tail-call elimination.
