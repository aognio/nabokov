# ADR 0006: Pin the toolchain with asdf; Rust 1.97.1

Status: Decided by the owner (2026-12-10).

## Context

Builds must be the same on the owner's machines and elsewhere. The owner
uses asdf on all his computers.

## Decision

`.tool-versions` pins `rust 1.97.1` (the version Glust was developed with)
and `mdbook 0.5.4`.

## Consequences

Where asdf's Rust plugin cannot download its installer, the same Rust
version installed with rustup works too (`RUSTUP_TOOLCHAIN=1.97.1`).

## Revisit when

Glust moves to a newer Rust.
