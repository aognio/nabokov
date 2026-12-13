# ADR 0014: Search by meaning is an optional index beside the text search

Status: Made by Claude; reversible; the owner can change it.

## Context

FR-SRCH-007 asks for a place for semantic (embedding) search without
requiring it, and N12.3 for that search, off by default. The provider
interface already has an optional `embed` (FR-AI-001). The only provider in
this build is the offline mock, whose vectors follow the letters of a text,
not its meaning. No new crates may be added without the owner.

## Decision

- Search by meaning is a separate index, beside the full-text index, kept
  in the table `embeddings`: one row per artifact and model, with the
  artifact's revision and the vector. Like the full-text index it is
  derived data: it is not an event, not exported, and can be dropped and
  rebuilt at any time.
- It is off by default. Nothing is embedded until the author runs
  `nabokov meaning index --model PROVIDER/MODEL`; nothing searches by
  meaning unless asked with `nabokov meaning search` (or the MCP input
  `by_meaning`). Plain `search` never changes.
- Ranking is cosine similarity over the current rows, computed in the core
  library; an artifact whose revision moved on since it was embedded is
  left out until it is indexed again, and the status says how many.
- Private material goes to a model only when the provider runs on this
  computer or the author allows AI tools to read it (FR-AUT-005).
  Otherwise it is left out of the index, and the command says how many.
- Vectors are stored as text (numbers separated by spaces), so SQLite and
  Gleam need nothing new. Search reads every row: fine for tens of
  thousands of artifacts and short vectors, revisited for real models.

## Consequences

The design is in place and tested offline, but with the mock the results
only find texts with similar letters. Real meaning needs a real provider
(N11.2). When one is added, each indexing sends text off this computer, so
it will then be recorded as an event, like other AI calls.

## Revisit when

A real embedding model arrives (N11.2), vectors grow past a few hundred
numbers, or a project grows past about 100,000 artifacts.
