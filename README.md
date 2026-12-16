# Nabokov

<p align="center"><img src="assets/images/nabokov-sketch-optimized.png" alt="Ink sketch of Vladimir Nabokov holding a carnation" width="320"></p>

<p align="center"><em>Put the pieces of a novel or an essay together, with agents to help and the author in charge.</em></p>

## What Nabokov (the software) is good for

Writing pieces is easy now. With ChatGPT or Claude you can draft a scene,
sketch a character, invent a city or argue a point in minutes. After a few
weeks you have hundreds of fragments spread over many chats: good passages,
half ideas, three versions of one scene, world facts that contradict each
other.

There is almost no tooling for the next step: turning those pieces into one
coherent work. Which fragment is canon? Which one replaced which? Where did
this idea come from? Does chapter 9 contradict what a character knew in
chapter 3? What order makes the book work?

Nabokov is that tooling. It keeps every fragment as a card with its source,
its tags, its links and its history. You sort, tag, link and arrange the
cards into scenes, chapters and compositions. Agents can propose: capture
material from a conversation, suggest connections, point out contradictions,
build the context for the next scene. Only the author decides what becomes
canon.

## The vision: one harness, three ways in

Nabokov is an agentic harness for creative writing. It runs as:

- **A web app**: browse projects, cards, the codex of characters and places,
  timelines and canon, and work on them in the browser.
- **A command-line tool**: `nabokov` does everything from a terminal and
  scripts, with `--json` output for automation.
- **An MCP server**: `nabokov mcp` lets an outside agent, such as Claude, use
  the same tools. The agent brings the language model; Nabokov keeps the
  cards, the rules and the history.

All three use one core library, so a rule holds the same way everywhere. For
example, an agent can never approve canon, whichever door it comes in by.
Nabokov keeps its data in a local SQLite file with an event log, and you can
export a project at any time.

Where it stands: the command-line tool and the MCP server over stdio work
end to end. The web app works on your own machine; signing in from the
internet and MCP over HTTP are the next steps. Calling a model from inside
Nabokov is optional and not wired to a real provider yet.

## Why it is called Nabokov

Vladimir Nabokov wrote his novels on index cards. In his 1967 *Paris Review*
interview he said: "The pattern of the thing precedes the thing. I fill in
the gaps of the crossword at any spot I happen to choose. These bits I write
on index cards until the novel is done." The interviewer described how the
cards were "gradually copied, expanded, and rearranged until they become his
novels." He worked this way on *Lolita* and *Pale Fire*. His last,
unfinished novel, *The Original of Laura*, survives as 138 cards; the 2009
edition prints each card as a perforated page you can tear out and reorder.

Cards for organising knowledge are much older than Nabokov: scholars kept
slips and card indexes from the 16th century on. But he is one of the
best-known modern Western novelists to build fiction this way: write
fragments in any order, then arrange them until the shape is right.

That is close to what agile teams do with sticky notes on a board. Each note
holds one small idea. Notes are written fast, grouped, reordered and thrown
away until the plan makes sense. Nabokov the tool brings that way of working
to a writer's fragments, and adds agents that help sort and connect them.

Sources: [The Paris Review, "The Art of Fiction No. 40" (1967)](https://www.theparisreview.org/interviews/4310/the-art-of-fiction-no-40-vladimir-nabokov);
[The Original of Laura (Wikipedia)](https://en.wikipedia.org/wiki/The_Original_of_Laura);
[Open Culture on the *Lolita* notecards](https://www.openculture.com/2014/02/the-notecards-on-which-vladimir-nabokov-wrote-lolita.html);
Markus Krajewski, [*Paper Machines: About Cards & Catalogs, 1548-1929*](https://search.worldcat.org/oclc/698360129).

## The monorepo

How we build software here: [`ENGINEERING.md`](ENGINEERING.md). How Nabokov is built: [`ARCHITECTURE.md`](ARCHITECTURE.md). Notes for agents: [`AGENTS.md`](AGENTS.md).

### Built with Glust

Nabokov is written in [Gleam](https://gleam.run). Gleam suits a time when
coding agents write much of the code. Its compiler is strict and its type
system pushes toward simple, type-safe code. So every build is a quick
"reality check": an agent writes code, the compiler says plainly what is
wrong, and the agent fixes it before anything runs.

Gleam officially compiles to Erlang and JavaScript.
[Glust](https://github.com/glust-ecosystem/glust) is the toolchain that takes
Gleam code to Rust instead. That opens the Rust crate ecosystem to Gleam and
builds one native binary for each platform, which is how Nabokov ships.

Glust is a WIP toolchain: it has no public release yet, and building Nabokov
needs the local Glust patches in `patches/glust/`.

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

## License

Copyright (c) 2026 Antonio Ognio. No license has been chosen yet.

Made with ❤ from 🇵🇪. El Perú es clave 🔑.
