# Architecture decisions

Each record says what was decided, why, and when to look at it again.
Records marked as made by Claude are choices the specification left open;
the owner can change them.

| Number | Decision | Status |
|---|---|---|
| 0001 | [Domain logic in Gleam, Rust only for adapters](0001-gleam-domain-rust-adapters.md) | Decided (required by the specification, §1 and §8.3) |
| 0002 | [A core library with a thin app](0002-core-library-and-thin-app.md) | Decided by the owner (2026-12-10); reversible |
| 0003 | [Generic needs go through glue packages](0003-glue-packages.md) | Decided by the owner (2026-12-10) |
| 0004 | [One monorepo, layers as top-level folders](0004-monorepo-layout.md) | Decided by the owner (2026-12-10) |
| 0005 | [SQLite with an append-only event log](0005-sqlite-event-log.md) | Decided (required by the specification, §7, §25 and §26) |
| 0006 | [Pin the toolchain with asdf; Rust 1.97.1](0006-toolchain.md) | Decided by the owner (2026-12-10) |
| 0007 | [Keep Glust changes as local patches](0007-glust-local-patches.md) | Decided for now; how they are merged is open |
| 0008 | [A large main-thread stack instead of tail calls](0008-large-stack.md) | Decided for now |
| 0009 | [Requirements and a backlog before more code](0009-requirements-first.md) | Decided by the owner (2026-12-10) |
| 0010 | [The fixed values of artifact details](0010-artifact-details-values.md) | Made by Claude; reversible; the owner can change it |
| 0011 | [An imported conversation is a source](0011-conversation-is-a-source.md) | Made by Claude; reversible; the owner can change it |
| 0012 | [Protocol libraries may use glue that does no I/O](0012-protocol-libraries.md) | Made by Claude; reversible; the owner can change it |
| 0013 | [Tests run natively with `glust test`](0013-native-tests.md) | Decided (2026-12-10) |
| 0014 | [Search by meaning is an optional index beside the text search](0014-search-by-meaning.md) | Made by Claude; reversible; the owner can change it |

## Open, waiting on the owner

- **Where the code lives:** which repository, public or private, and when anything may be pushed. Nothing is pushed until then.
- **How the Glust patches are merged:** one pull request per fix, one per patch, or applied by the owner.
- **License:** no license file exists on purpose; the specification (§39) leaves the choice to the owner.
