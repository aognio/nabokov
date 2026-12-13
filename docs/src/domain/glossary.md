# Glossary and bounded contexts

Status: 2026-12-11. Terms come from the specification; where Nabokov's code
uses a different word, both are given. "Planned" means the term is in the
specification but not built yet.

## Bounded contexts

The specification (§9) names seven logical repositories. They are domain
boundaries, not separate databases: today all live in one SQLite file.

| Context | Holds | Built | Where in the code |
|---|---|---|---|
| Corpus | Original material: conversations, messages, books, articles, notes | Sources, conversations with their messages, source spans | `source`, `conversation`, `span` |
| Genesis | Creative material: ideas, observations, fragments, dialogue, questions, constraints | Artifacts with kinds, revisions, tags, dates, details and links | `artifact`, `kinds`, `dates`, `details`, `link`, `diff` |
| Composition | Arrangements: scenes, chapters, arcs, manuscripts | Compositions and their items; manuscript export | `composition`, `manuscript` |
| Canon | What the author has approved | A canon status on each artifact, changed only by recorded decisions | `artifact` (canon rules), canon events |
| Codex | Lasting knowledge of people, characters, places, events, objects | Planned (M4, world model) | none yet |
| Author | An inspectable model of the author: preferences, intentions, constraints | Items the author confirmed (`AUT-000001`): preferences, current and long-term intentions, constraints, each with an optional scope; changed and removed only by the author, with events | `author` (core), `author_items` table |
| Deliberation | The system's own working knowledge: observations, proposals, plans, results | Action proposals (`PRP-000001`) that wait for the author, and the inbox that groups them; plans and results are planned (M5) | `act`, `proposal` (core), `proposals` table |

The context builder (`context`), the event log (`event`, `replay`) and the
export (`export`) work across contexts.

## Terms

**Actor.** Who made a change: the author, an agent (named by its MCP
client) or the system. Stored as `author`, `agent:<name>` or `system`.

**Agent.** A program, usually an AI assistant, that uses Nabokov through the
MCP server. It may capture and propose, but not approve canon or mark its
own claims as author-confirmed.

**Alias.** An artifact's human number with its kind's prefix, such as
`IDE-000042`. The number never changes; the prefix follows the kind.

**ANNE.** Agentic Nonlinear Narrative Engineering: the methodology Nabokov
implements, kept independent of any language, database or AI provider. See
[ANNE principles](../anne/principles.md).

**Artifact.** One independently identifiable creative contribution: an
idea, a scene draft, a question. The central object; see
[Domain model](model.md).

**Artifact kind.** One of 14 kinds, such as `idea`, `scene_draft` or
`unresolved_question`.

**Author.** The person who owns the work. Only the author approves canon.

**Autonomy level.** How much an agent may do without asking, from manual to
delegated (spec §19). Planned (M5); until then agents work under one fixed
rule set ([Agent autonomy](../design/autonomy.md)).

**Canon.** The currently accepted state of the fictional work (spec §9.5).

**Canon status.** Where an artifact stands toward canon: `not_applicable`,
`exploratory`, `candidate`, `approved`, `superseded` or `rejected`.

**Canon decision.** A recorded change of canon status, with its actor and
reason. A refused change is recorded too.

**Candidate (extraction).** An artifact a model suggested from one message of
an imported conversation, with an exact quote. It waits until the author
keeps it (it becomes an unverified artifact with a span) or discards it.
Not the same as the canon status `candidate`.

**Composition.** An ordered arrangement of artifacts, such as a chapter. It
never copies the artifacts it holds.

**Composition item.** One place in a composition. It follows the artifact's
latest revision unless it is **pinned** to one revision. An item can also
hold another composition (a chapter inside an act); such an item is never
pinned, and no composition holds itself, directly or through others.

**Context package.** A selection of material built on request for one
writing task, within a token budget, with every omission and its reason
listed. The same request on the same data gives the same package.

**Contradiction.** Statements that cannot all hold: opposite claims in one
world at overlapping times, two plain values for one predicate (which may be
a conflict), or a statement that evidence contradicts. Listed by `nabokov
contradictions`; nothing is stored.

**Conversation.** A source of type `conversation`: an imported chat with its
messages in order.

**Dated reference.** A date on an artifact, either `historical` or
`fictional`. It may be partial, approximate, a range or open-ended.

**Domain event.** A record of one change, written in the same transaction
as the change and never altered. The event log is the history; the current
tables are projections of it.

**Entity.** Something the novel is about: a person, character, place,
organization, event, technology, concept, object or institution, real or
fictional, with a canonical name and other names (spec §14). Numbered in
its own series with a prefix for its kind, such as `CHR-000001`. A
fictional entity can be based on a real one; the two are never merged.
Artifacts mention entities, and a tag can be promoted to an entity.

**Relationship.** A statement that one entity relates to another, such as
`CHR-000042 rival_of CHR-000081` (spec §14.2). It is one-way or mutual,
belongs to a world, may hold only for a period, has an epistemic status,
evidence (sources or artifacts) and a confidence. A relationship is never
deleted: a newer one supersedes it.

**World.** Where a statement holds: `real`, `fictional`, `reader` (what
the reader knows), `belief:<entity>` (what a character or person believes)
or `possible:<name>` (a possible world).

**Possible world.** A named experiment, such as another ending
(`possible:if-marek-stays`). Its relationships and statements never appear
in canon views or default context packages; they are shown only when the
world is named or asked for.

**Basis.** How a character or the reader came to hold a statement: told
(by a named character or person), witnessed, inferred, suspects, or could
discover. Only belief and reader statements have one.

**Knowledge comparison.** What a character, a person or the reader holds,
set against the fiction: what they know, where they are mistaken, what the
fiction does not settle, what they could find out, and what they do not
know. Worked out each time, never stored.

**Search by meaning.** An optional search that ranks artifacts by how close
their meaning is to a question, using vectors from an embedding model. Off
until the author builds its index; the index is derived data and is never
exported.

**Epistemic status.** How certain a piece of knowledge is: `unverified`,
`hypothetical`, `supported`, `contested`, `contradicted`,
`author_confirmed` or `fictionally_established`.

**Autonomy level.** How far AI tools may act in a project: `manual`,
`advisory`, `approval` (the default) or `delegated`. Only the author
changes it. `nabokov autonomy`. See [Agent autonomy](../design/autonomy.md).

**Glue package.** A small Gleam package that wraps one Rust crate behind a
Gleam API, in the top-level `glue/` folder.

**Glust.** The experimental compiler from Gleam to Rust that Nabokov is
written for. See [Compatibility report](../glust/compatibility.md).

**Inbox.** What waits for the author: proposals grouped as suggestions,
research opportunities, inconsistencies and pending approvals, then canon
candidates, open creative opportunities and recent decisions (FR-DEL-001). `nabokov inbox`.

**Link.** A typed, directed connection between two artifacts, such as
`derived_from` or `contradicts`, with its own epistemic status.

**Manuscript.** A composition exported as continuous text.

**MCP.** Model Context Protocol: how agents talk to Nabokov. See
[The MCP server](../nabokov/mcp.md).

**Nabokov.** The open-source software that implements ANNE.

**Omission.** An item the context builder left out, with the reason
(private, rejected, superseded, over the token budget).

**Opportunity (creative).** Two artifacts that fixed rules found to share
an entity, a source, a theme or a date, and that are not linked yet. It
records why, what it might give, why it may be wrong and a next step, and
waits in the inbox until the author accepts or dismisses it. It is found by
`opportunity discover`, or by a subscription when new material arrives.

**Port.** A small Rust function behind a Gleam `@external` declaration; the
only place Rust code is written by hand.

**Proposal.** An action an agent (or the author) suggests without running
it: the action, its targets, why, what was observed, the benefit, cost and
risks. It stays pending until the author accepts or declines it, or its
proposer withdraws it. Accepting does not run it; a run does. Alias `PRP-000001`.

**Feedback.** What the author made of something an AI tool suggested: a
proposal accepted, rejected, modified or revoked, or a run corrected, with a
note and what the suggestion looked like then. Alias `FBK-000001`.

**Plan.** Up to 20 steps, each a run of one action, with dependencies and
approval gates. It stops before a gated step until the author approves it.
Alias `PLN-000001`.

**Policy.** The author's scoped, revocable permission for AI tools to run
one action at the delegated level, within bounds: artifact kinds, provider,
tokens a run, an end date, private material and depth. Alias `POL-000001`.

**Project.** One novel or body of work. Numbers count within a project.

**Projection.** A table of current state kept up to date from events, such
as `artifacts`.

**Replay.** Rebuilding projections from events to check that they agree
(`nabokov doctor --replay`).

**Run.** An execution record: one catalog action carried out step by step,
one step per input, under limits on steps, seconds and tokens. It can be
held, resumed and cancelled, and keeps what each step did. Alias
`RUN-000001`.

**Revision.** One saved version of an artifact's title and text. Revisions
are never changed; restoring an old one adds a new revision.

**Source.** Where material came from: a book, article, interview, video,
document, personal note or conversation.

**Source span.** The exact place in a source that an artifact came from: a
character range in a message, or a locator and quote.

**Statement.** A claim about an entity in one world, such as
`EVT-000003 took_place_in "a private room"` (spec §16). It has a predicate
and an object entity or a plain value, may say that something does *not*
hold, and carries a period, an epistemic status, evidence that supports or
contradicts it, and a confidence. Statements are optional: prose never has
to be turned into them.

**Inference (about the author).** An AI tool's guess about the author's
preferences, intentions or constraints, with the evidence it rests on
(FR-AUT-002). It is kept apart from the author model, which holds only what
the author confirmed, and never overrides a confirmed item (FR-AUT-003).
The author edits, rejects, confirms or revokes it.

**Subscription.** An artifact's standing request to be compared with new
material that carries some of its themes or entities (FR-DEL-004). One
shared runtime does the comparing when material arrives, and a match
becomes an opportunity; no program runs per artifact. Only the author
declares or cancels one.

**Tag.** A `dimension:value` pair, such as `character:Vera`. Dimensions are
open; `privacy:private` marks an artifact private.

**Timeline.** Dated material in time order: artifacts' historical and
fictional dates and the periods of relationships and statements, for one
world or one entity, or all of them. Fuzzy dates sort by their earliest day.

**World model.** Explicit models of the real world, the fictional world,
what each character knows, and possible worlds (spec §15). The real and
fictional worlds, beliefs, the reader's knowledge and possible worlds kept
out of canon views exist; richer character knowledge is planned (M7).
