# Roadmap

Status on 2026-12-14. The plan follows the spec's roadmap (§40). The
backlog with every story lives in the developer workspace (`.development/`
`TASKS.md`), which is not part of this repository.

## Milestones

| Milestone | Goal | Status |
|---|---|---|
| M0 Glust validation | Every Gleam feature Nabokov needs compiles and runs natively | Done for what M1 and M2 need; 93 of 106 Glust items closed, the rest wait on owner decisions or are improvements |
| M1 Persistent creative repository | A useful command line: projects, artifacts, numbers, revisions, sources, links, event log, search, backup | Done ([M1 release check](../validation/m1.md)) |
| M2 MCP and context | Agents use Nabokov as memory over MCP; import, compositions, context packages, export | Features and required docs done; owner decisions left (below) |
| M3 Web interface | A local web interface in the browser | Done locally (`nabokov serve`, pages that read and change); remote mode is built with a test sender, and a real email sender waits on the owner |
| M4 World and Author models | Codex, statements, worlds, canon views, author preferences | Done: entities, relationships, statements, the canon view, the timeline, the codex pages and the author model |
| M5 Act model | Actions, proposals, autonomy levels, execution records | Done: the catalog, proposals, autonomy levels, runs, plans and feedback |
| M6 Agentic intelligence | AI providers, extraction, finding creative opportunities | Done except a real AI provider, which waits on the owner's choice |
| M7 Advanced narrative engineering | Possible worlds, what each character knows, semantic search | Done: nested compositions, possible worlds, what each character knows, and optional search by meaning (real meaning waits on an AI provider) |

The first release, R1, is M0 + M1 + M2. Its exit test is the end-to-end
script for the 15 steps of spec §41, run with no network: it passes
([R1 release check](../validation/release-check.md)).

## Progress by epic

| Epic | Milestone | Stories done |
|---|---|---|
| N0 Skeleton, build and test harness | M0 | 5 of 6 |
| N1 Artifacts, identity and the event log | M1 | 9 of 9 |
| N2 Tags, dates, revisions and links | M1 | 8 of 8 |
| N3 Sources, search, backup and doctor | M1 | 7 of 7 |
| N4 MCP server | M2 | 7 of 7 |
| N5 Import, compositions, context and export | M2 | 9 of 9 |
| N6 Demo project and R1 release | M2 | 6 of 7 |
| G1 Glust for networking (HTTP) | M3 | 1 of 3 |
| N7 Web interface | M3 | done (6 of 6), local only; remote access waits on authentication |
| N13 Remote access (sign-in by magic link) | M3 | design, the sign-in core, remote mode with a test outbox and the proxy guide done (4 of 6); a real sender waits on the owner |
| N8 Codex: entities, relationships, statements | M4 | 6 of 6 (entities with names and promoted tags; relationships with worlds, periods and evidence; statements with evidence for and against; the canon and its decision history; the timeline; the codex pages; MCP tools for entities, relationships and statements) |
| N9 Author model | M4 | 3 of 3 (confirmed preferences, intentions and constraints; private material kept from AI tools unless the author allows it; a page to edit the model) |
| N10 Act model and autonomy | M5 | 6 of 6 (the catalog of actions; proposals and the inbox; levels and policies; runs with limits and cancel; plans with approval gates; feedback and contradiction listing) |
| N11 AI providers | M6 | 5 of 6; a real provider waits on the owner (the provider interface and an offline mock; `summarize` runs with it; `extract` holds what a model finds in a conversation as candidates for review; creative opportunities found by fixed rules; subscriptions that compare new material when it arrives; inferences about the author, which never override what the author confirmed) |
| N12 Advanced narrative engineering | M7 | 4 of 4 (nested compositions, with cycles refused; possible worlds kept out of canon views; what characters and the reader know against the fiction; optional search by meaning, off by default) |
| N14 Import a whole-project export | M2 | 5 of 5 (a project comes back from its export, checked event by event) |
| N15 Requirements no story covered | M1 | 13 of 13 (found by tracing every requirement id to a story and a check) |

## Left before R1

- The required documents are written (see the checklist in the
  repository's README). The ANNE principles are a draft: the specification
  gives only their names, so each reading waits for the owner's review.
- Decisions that belong to the owner:
  - the license (no license file is added until the owner chooses one);
  - where the code lives, which blocks any push;
  - how the local Glust patches reach the Glust repository;
  - a review of the demo project (FR-DEMO-003).

## Known limits carried forward

- Glust copies a list on every use, so Nabokov walks lists only with
  standard library functions (Glust tasks G0.31 and G0.33). See
  [Performance at 50,000 artifacts](../validation/performance.md).
- Building a context package grows with the square of the number of
  candidates; fine for hundreds, slow for thousands.
- A project's autonomy level and policies apply to every AI client alike,
  and an AI tool cannot yet start a run or a plan over MCP; runs start on
  the command line ([Agent autonomy](../design/autonomy.md)).
