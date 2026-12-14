# Domain model

Status: describes what is built on 2026-12-13 (`libs/nabokov_core`).
Entities, relationships, worlds and statements (spec §14 to §16) are built;
canon views, the author model and the act model (spec §17 and §18) are
planned for milestones M4 and M5 and are not here yet.

## Project

A project is one novel or body of work. Everything below belongs to one
project, and numbers (`IDE-000001`, `SRC-000001`, `CMP-000001`) count within
it. A project has a short name (its slug: 1 to 60 of a to z, 0 to 9 and
hyphens, such as `novel`) for commands, and a display name for people
(`The Novel`). Both are unique, and neither may equal the other kind of
name of another project, so `--project` takes either and means one project.
`project create NAME` alone makes the short name from the name: `My novel`
gives `my-novel`. Projects made before schema step 31 got their name in
lower case with spaces as hyphens.

## Artifact

The central object: one independently identifiable creative contribution
(ANNE-P002). It has:

- **Identity:** a UUID that never changes, and a number in the project. Its
  alias is a prefix from its kind plus the number, so reclassifying an
  artifact changes the prefix but not the number.
- **Kind**, one of 14, with its alias prefix:

  | Kind | Prefix | Kind | Prefix |
  |---|---|---|---|
  | `idea` | IDE | `scene_draft` | SCN |
  | `observation` | OBS | `character_insight` | CHR |
  | `research_note` | NOT | `philosophical_concept` | CON |
  | `autobiographical_memory` | MEM | `creative_constraint` | CST |
  | `historical_hypothesis` | HYP | `authorial_decision` | DEC |
  | `narrative_hypothesis` | HYP | `unresolved_question` | QST |
  | `dialogue_fragment` | DLG | `methodological_principle` | PRN |

- **Title and text**, with a SHA-256 hash of the text. The title is trimmed;
  the text is kept exactly as written.
- **Revision:** every new title or text is a new revision. Revisions are
  never changed; restoring an old one adds a new revision with its text.
- **Epistemic status** (how sure it is): `unverified`, `hypothetical`,
  `supported`, `contested`, `contradicted`, `author_confirmed`,
  `fictionally_established`. Only the author may use `author_confirmed`.
- **Canon status** (is it part of the story): `not_applicable`,
  `exploratory`, `candidate`, `approved`, `superseded`, `rejected`. Agents
  may set the first three; only the author approves, rejects or
  supersedes, and only approved work can be superseded.
- **Tags:** `dimension:value` pairs such as `character:Vera`, with no fixed
  list. `privacy:private` marks an artifact private; autobiographical
  memories are private by default.
- **Dates:** any number of `historical:` and `fictional:` dates. A date can
  be partial (`2017-11`), approximate (`~2017`), a range (`between 2016 and
  2018`) or open (`before 2018-06`, `after 2019`); each also gets a lower
  and upper bound for filtering.
- **Details** (optional): a subtype (up to 80 characters), importance (`low`,
  `medium`, `high`, `essential`), a language (BCP 47, such as `es-PE`), an
  editorial status (`raw`, `drafted`, `revised`, `polished`, `final`) and
  custom metadata (a JSON object, up to 4,096 bytes).
- **Who and when:** the actor that created it and each revision, and times.

## Link

A typed, directed link from one artifact to another in the same project,
with an optional note and its own epistemic status. The 13 types are
`derived_from`, `inspired_by`, `expands`, `condenses`, `contradicts`,
`supports`, `revises`, `supersedes`, `combines`, `splits`, `references`,
`foreshadows` and `explains`. An artifact cannot link to itself, and the
same open link cannot be made twice. Unlinking closes the link; it is kept.

## Source

Where material came from: a `book`, `article`, `interview`, `video`,
`document`, `personal_note` or `conversation`, with optional author, date,
URL and notes. A **conversation** is a source with its messages in order;
the same messages imported twice give the first source back.

## Source span

Ties an artifact to the place it came from: a range of characters in one
message of a conversation (counted in Unicode code points), or a locator
(`p. 112`) and quote in another source. A quote must appear exactly once in
its message, and the stored quote is always taken from the message.

## Composition

An ordered arrangement of artifacts, such as a chapter (forms: `scene`,
`sequence`, `chapter`, `act`, `subplot`, `character_arc`, `montage`,
`manuscript`, `other`). Each item either follows the artifact's latest
revision or is pinned to one. A composition never copies or changes the
artifacts it holds, and one artifact can be in many compositions. Its
version grows with each change, so a change based on an old view is
refused. A composition can hold other compositions, such as chapters in
an act, but never itself, directly or through the ones it holds (that
would be a cycle). A composition can be exported as a manuscript, which is
marked as derived; nested compositions are read in order.

## Entity

Something the novel is about, kept apart from the artifacts that mention
it: a person, character, organization, location, event, technology,
concept, object or institution. It has a canonical name, other names
(aliases, historical names, external ids), notes, and is real or
fictional. Entities are numbered in their own series and shown with a
prefix for their kind (`CHR-000001`); the number alone names one. A
fictional entity may be based on a real entity of the same project; the
two stay separate and are never merged. An artifact mentions an entity
by the author's hand or through a promoted tag; a mention records which.

## Relationship

How two entities of the same project relate: a subject, a predicate
(folded to `lower_case_words`) and an object, numbered in their own series
(`REL-000001`). It is one-way or mutual, and belongs to a world: the real
world, the fiction, the reader's knowledge, a character's or person's
belief, or a named possible world (an experiment that canon views leave
out unless it is named or asked for). A real-world relationship may not name
a fictional entity. It may hold only from or until a date (the same fuzzy
dates as artifacts), and carries an epistemic status, a confidence from 0
to 100, a context note and evidence: sources and artifacts, in order. A
change bumps its revision; a correction that is really a new claim
supersedes the old relationship, which is kept and points to the new one.
Relationships are never deleted.

## Statement

One piece of structured knowledge about an entity, numbered in its own
series (`STM-000001`): a subject entity, a predicate, and either an object
entity or a plain value (at most 500 characters). It holds in one world,
as a relationship does, and may be *negated*: it says that something does
not hold there. So "Marek is loyal to Ilse" can be true in the fiction and
false in Ilse's beliefs, as two statements. It has a period, an epistemic
status, a confidence, a context note, and evidence in order, each piece
marked as supporting or contradicting it. Changes make revisions; a
different claim supersedes it. Statements are never deleted, and they are
optional: artifacts never need to be turned into statements.

A statement in a belief world or the reader's knowledge may have a
*basis*: how it was learned (told, witnessed, inferred, suspects, could
discover). A told statement may name its teller, a character or person of
the project other than the holder. Comparing a holder's statements with the
fiction's (the `knowledge` command) sorts them into known, mistaken,
unconfirmed and within reach, and lists the fiction's statements they do
not know; two statements match when they share subject, predicate, object
or value, and overlapping periods.

## Contradictions

A read-only finding over the current statements (FR-STM-005), stored
nowhere. Two statements *oppose* each other when they are in the same
world, about the same subject, predicate and object, one negated and one
not, with periods that can share a day. Two statements give *two values*
when, in the same world and at overlapping times, they give different
plain values for one subject and predicate; that may be a conflict, since
some predicates take more than one value, so it is listed for the author
to judge. A statement that some evidence contradicts is listed too.
Statements in different worlds never conflict, and superseded ones are
left out. `nabokov contradictions` and the AI tool `contradictions_list`
show them.

## Views: canon and timeline

Two read-only views are made from the records above and store nothing of
their own. The *canon view* is the approved artifacts, with the history of
canon decisions read from `CanonDecisionRecorded` and `CanonChangeRefused`
events. The *timeline* is every dated reference of an artifact (historical
dates in the real world, fictional dates in the fiction) and every period
of a current relationship or statement, ordered by the earliest day each
can mean.

## Actor

Who did something: `author` (the person at the command line), `agent:<name>`
(an MCP client) or `system`. Every event and revision records its actor.

## Event

Every change is a domain event, written in the same transaction as the
change and never altered: `ArtifactCaptured`, `ArtifactRevised`,
`ArtifactClassified`, `ArtifactTagged`, `ArtifactUntagged`,
`ArtifactDetailsChanged`, `CanonDecisionRecorded`, `CanonChangeRefused`,
`ArtifactLinked`, `ArtifactUnlinked`, `SourceRegistered`,
`ConversationImported`, `SourceSpanAttached`, `CompositionCreated`,
`CompositionItemAdded`, `CompositionItemMoved`, `CompositionItemRemoved`,
`CompositionItemPinned`, `CompositionItemAnnotated`, `EntityCreated`,
`EntityNamesChanged`, `EntityMentioned`, `EntityUnmentioned`,
`RelationshipRecorded`, `RelationshipChanged`, `RelationshipSuperseded`,
`StatementAsserted`, `StatementChanged`, `StatementSuperseded` and
`ProjectCreated`, among others; the full list is the `event_type` enum in
`contracts/envelope.v1.jtd.json`. Artifacts and links can be rebuilt from
their events (`doctor --replay`). A project made before December 14, 2026
has no `ProjectCreated` event: older logs are not filled in afterwards.

## Context package

Not stored: built on request for one writing task. From an objective and
starting artifacts, it adds what they link to, what shares their tags and
the author's constraints and principles, ranks them by fixed rules and fits
them in a token budget. It marks approved items as canon. It leaves out
private items unless the request allows them, and rejected or superseded
items unless they are among the starting artifacts. It lists every
omission with its reason. The same request on the same data gives the same
package.
