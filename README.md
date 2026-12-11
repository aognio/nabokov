# Nabokov monorepo

How we build software here: [`ENGINEERING.md`](ENGINEERING.md). How Nabokov is built: [`ARCHITECTURE.md`](ARCHITECTURE.md). Notes for agents: [`AGENTS.md`](AGENTS.md).

Nabokov is a local-first tool for writing a novel with AI help. It is written
in Gleam and compiled to a native program with Glust (Gleam to Rust).

Status (2026-12-11): the first slice works end to end. The `nabokov` command
captures, revises, classifies, tags, links, searches and decides canon on
artifacts, and registers sources, in a local SQLite file. Building it needs
Glust with the local patches 0001 to 0032.

| Folder | What it is |
|------|------------|
| `apps/nabokov/` | The `nabokov` command: a thin shell that does the I/O |
| `libs/nabokov_core/` | Nabokov's domain rules in pure Gleam |
| `glue/` | Glue packages: generic needs over Rust crates, a separate layer |
| `tools/` | `build.sh`, `test.sh`, `glue-test.sh`, and the Glust compatibility suite (29 of 29 pass) |
| `patches/glust/` | Local Glust fixes as patch files |
| `docs/` | Documentation as an mdBook (`mdbook build docs`) |
| `.tool-versions` | asdf pins: Rust 1.97.1, mdBook 0.5.4 |

Quick start: `bash tools/test.sh` runs every check; `bash tools/build.sh` builds the release program.

Requirements, the task ledger, decisions and notes live in `.development/`,
a separate local git repository (devnotes) that this repository ignores.
