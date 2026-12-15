# Nabokov monorepo

<p align="center"><img src="assets/images/nabokov-sketch-optimized.png" alt="Ink sketch of Vladimir Nabokov holding a carnation" width="320"></p>

How we build software here: [`ENGINEERING.md`](ENGINEERING.md). How Nabokov is built: [`ARCHITECTURE.md`](ARCHITECTURE.md). Notes for agents: [`AGENTS.md`](AGENTS.md).

Nabokov is a local-first tool for writing a novel with AI help. It is written
in Gleam and compiled to a native program with Glust (Gleam to Rust).

Status (2026-12-11): the first slice works end to end. The `nabokov` command
captures, revises, classifies, tags, links, searches and decides canon on
artifacts, and registers sources, in a local SQLite file. Building it needs
Glust with the local patches 0001 to 0117.

| Folder | What it is |
|------|------------|
| `apps/nabokov/` | The `nabokov` command: a thin shell that does the I/O |
| `libs/nabokov_core/` | Nabokov's domain rules in pure Gleam |
| `libs/jtd/` | JSON Type Definition (RFC 8927) validation in pure Gleam |
| `glue/` | Glue packages: generic needs over Rust crates, a separate layer |
| `tools/` | `build.sh`, `test.sh`, `glue-test.sh`, and the Glust compatibility suite (125 of 125 pass) |
| `patches/glust/` | Local Glust fixes as patch files |
| `docs/` | Documentation as an mdBook (`mdbook build docs`) |
| `.tool-versions` | asdf pins: Rust 1.97.1, mdBook 0.5.4 |

Quick start: `bash tools/test.sh` runs every check; `bash tools/build.sh` builds the release program.

Requirements, the task ledger, decisions and notes live in `.development/`,
a separate local git repository (devnotes) that this repository ignores.

## Documentation checklist (NFR-010)

The spec (§38) lists the documents Nabokov must have. Where each one is:

| Document | Where | State |
|---|---|---|
| Project overview | this file; book: Introduction | done |
| Installation guide and build instructions | book: Guide > Install and build | done |
| Glust compatibility report | book: Glust > Compatibility report, Local Glust patches | done (checked against the 2026-12-11 run) |
| Architecture overview | `ARCHITECTURE.md`; book: Architecture | done |
| Domain model specification | book: Domain model (what is built; world, statement and act models come in M4 and M5) | done for M1 and M2 |
| Database schema | book: The database schema (made from the program, checked) | done |
| MCP tool reference | book: MCP tool reference (made from the program, checked) | done |
| ANNE methodology | book: ANNE principles (version 0.1.0, draft readings for the owner to review), ANNE in Nabokov | partial: readings need the owner |
| Prior-art register | book: Prior-art register (16 entries, each checked against a source) | first pass done |
| Security model | book: Security model | done |
| Agent autonomy model | book: Agent autonomy | done |
| Data export specification | book: The export format, which also covers `nabokov import` | done |
| Contracts (JTD) | book: Contracts (JTD); `docs/src/contracts/` (all 61 events, every export file, every `--json` command output and every MCP tool's input and output, checked on every test run) | done |
| Development roadmap | book: Guide > Roadmap | done |
| Contribution guidelines | book: Guide > Contributing; `AGENTS.md` | done |
| Architectural decision records | book: Architecture decisions (13 records, 3 open questions) | done |
