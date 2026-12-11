# ADR 0013: Tests run natively with `glust test`

Status: Decided (2026-12-10).

## Context

Gleam's own test runner runs on the BEAM. Nabokov ships as a native program,
so a test that passes on the BEAM says nothing about the Rust that Glust
generates. Glust had no test command.

## Decision

Tests are ordinary Gleam: every public, zero-argument function whose name
ends in `_test`, in a file under `test/`. `glust test --path <package>`
(added by patch 0004) compiles the package with its tests to Rust, runs
each test, reports each failure (a failed `let assert`, a `panic` or a
`todo`) on its own line, and exits with code 1 if any failed. Domain rules
get unit tests in the package that owns them; what a user sees gets an
end-to-end check that drives the real program (`examples/check.sh`).
`tools/test.sh` runs everything.

## Consequences

Every test also tests Glust. Tests use no test library, only `let assert`.
The same files still type-check with the Gleam compiler.

## Revisit when

Glust gains a richer test runner, or Gleam's test libraries work under
Glust.
