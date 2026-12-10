# Nabokov monorepo

How we build software here: [`ENGINEERING.md`](ENGINEERING.md). Notes for agents: [`AGENTS.md`](AGENTS.md).

Nabokov is a local-first tool for writing a novel with AI help. It is written
in Gleam and compiled to a native program with Glust (Gleam to Rust).

Status (2026-12-10): planning and Glust validation. There is no working
program yet.

| Folder | What it is |
|------|------------|
| `apps/nabokov/` | The novel tool (paused draft, never compiled) |
| `glue/` | Glue packages: generic needs over Rust crates, a separate layer |
| `tools/glust-compat/` | Glust compatibility suite (12 of 12 pass) |
| `patches/glust/` | Local Glust fixes as patch files |
| `docs/` | Documentation as an mdBook (`mdbook build docs`) |
| `.tool-versions` | asdf pins: Rust 1.97.1, mdBook 0.5.4 |

Requirements, the task ledger, decisions and notes live in `.development/`,
a separate local git repository (devnotes) that this repository ignores.
