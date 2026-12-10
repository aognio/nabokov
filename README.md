# Nabokov

Nabokov is a local-first tool for writing a novel with AI help, following the
ANNE method (Agentic Nonlinear Narrative Engineering). It is written in Gleam
and compiled to a native program with Glust (Gleam to Rust).

Status (2026-12-10): planning and Glust validation. Nothing here is a working
program yet.

| Path | What it is |
|------|------------|
| `glust-compat/` | Glust compatibility programs and runner |
| `drafts/` | First code draft, never compiled; waits on the requirements review |
| `.tool-versions` | asdf pin: Rust 1.97.1 |

Requirements, the task ledger, decisions and notes live in `.development/`,
a separate local git repository (devnotes). This repository ignores it.

Generic needs (JSON, SQLite, files, HTTP) will come from glue packages in
`../glue/`, a separate layer. Glust fixes made for this work are in
`../glust-patches/`.
