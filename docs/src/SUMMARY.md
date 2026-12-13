# Summary

[Introduction](introduction.md)
[Engineering doctrine](engineering.md)

# Guide

- [Install and build](guide/install.md)
- [Roadmap](guide/roadmap.md)
- [Running behind a reverse proxy](guide/behind-a-proxy.md)
- [Contributing](guide/contributing.md)

# ANNE

- [ANNE principles](anne/principles.md)
- [ANNE in Nabokov](anne/in-nabokov.md)
- [Prior-art register](anne/prior-art.md)

# Domain

- [Domain model](domain/model.md)
- [Glossary and bounded contexts](domain/glossary.md)

# Architecture

- [Overview](architecture/overview.md)
- [Layers of the monorepo](architecture/layers.md)
- [Security model](design/security.md)
- [Agent autonomy](design/autonomy.md)
- [AI providers](design/providers.md)
- [Remote access and sign-in](design/remote-access.md)
- [Architecture decisions](adr/README.md)
  - [ADR 0001: Domain logic in Gleam, Rust only for adapters](adr/0001-gleam-domain-rust-adapters.md)
  - [ADR 0002: A core library with a thin app](adr/0002-core-library-and-thin-app.md)
  - [ADR 0003: Generic needs go through glue packages](adr/0003-glue-packages.md)
  - [ADR 0004: One monorepo, layers as top-level folders](adr/0004-monorepo-layout.md)
  - [ADR 0005: SQLite with an append-only event log](adr/0005-sqlite-event-log.md)
  - [ADR 0006: Pin the toolchain with asdf; Rust 1.97.1](adr/0006-toolchain.md)
  - [ADR 0007: Keep Glust changes as local patches](adr/0007-glust-local-patches.md)
  - [ADR 0008: A large main-thread stack instead of tail calls](adr/0008-large-stack.md)
  - [ADR 0009: Requirements and a backlog before more code](adr/0009-requirements-first.md)
  - [ADR 0010: The fixed values of artifact details](adr/0010-artifact-details-values.md)
  - [ADR 0011: An imported conversation is a source](adr/0011-conversation-is-a-source.md)
  - [ADR 0012: Protocol libraries may use glue that does no I/O](adr/0012-protocol-libraries.md)
  - [ADR 0013: Tests run natively with `glust test`](adr/0013-native-tests.md)
  - [ADR 0014: Search by meaning is an optional index](adr/0014-search-by-meaning.md)

# Nabokov

- [The program](nabokov/app.md)
- [The core library](nabokov/core.md)
- [The MCP server](nabokov/mcp.md)
  - [MCP tool reference](nabokov/mcp-tools.md)
- [The web pages](nabokov/web.md)
- [The act model](nabokov/actions.md)
- [The database schema](nabokov/schema.md)
- [The export format](nabokov/export-format.md)
- [Contracts (JTD)](contracts/README.md)

# Glust

- [Compatibility report](glust/compatibility.md)
- [Local Glust patches](glust/patches.md)

# Validation

- [M1 release check](validation/m1.md)
- [R1 release check](validation/release-check.md)
- [Performance at 50,000 artifacts](validation/performance.md)
