# Contracts (JTD)

Every domain event, and every file of an export, has a contract written in JSON Type Definition (JTD,
[RFC 8927](https://www.rfc-editor.org/rfc/rfc8927)), as the engineering
doctrine asks for event payloads. A contract says which fields an event
has, which may be null, and which values an enum field allows. Agents and
other programs can rely on these shapes instead of reading the code.

## The envelope

[`envelope.v1.jtd.json`](envelope.v1.jtd.json) describes the fields every
event has, as stored in the `domain_events` table: `id`, `event_type`,
`project_id`, `aggregate_id`, `actor`, `occurred_at` (an RFC 3339
timestamp), `schema_version`, `correlation_id`, `causation_id` (may be
null) and `payload`.

The payload has its own contract, chosen by the event type and the schema
version: `events/<event_type>.v<schema_version>.jtd.json`. All events are at
schema version 1 today. When a payload changes shape, its version goes up
and a new file sits beside the old one, so old events still have their
contract.

## Payloads

| Event | What it records |
|---|---|
| [`ArtifactCaptured`](events/ArtifactCaptured.v1.jtd.json) | A new artifact, in full (its first revision). |
| [`ArtifactClassified`](events/ArtifactClassified.v1.jtd.json) | The artifact kind changed. The id and number stay. |
| [`ArtifactDetailsChanged`](events/ArtifactDetailsChanged.v1.jtd.json) | Only the descriptive fields that changed, with their new values. |
| [`ArtifactLinked`](events/ArtifactLinked.v1.jtd.json) | A new link between two artifacts, in full. |
| [`ArtifactRevised`](events/ArtifactRevised.v1.jtd.json) | A new revision of the title and content, or a restore of an older revision as a new one. |
| [`ArtifactTagged`](events/ArtifactTagged.v1.jtd.json) | Tags added; tags the artifact already had are left out. |
| [`ArtifactUnlinked`](events/ArtifactUnlinked.v1.jtd.json) | A link was closed. It stays in history. |
| [`ArtifactUntagged`](events/ArtifactUntagged.v1.jtd.json) | Tags removed. |
| [`CanonChangeRefused`](events/CanonChangeRefused.v1.jtd.json) | A canon change the actor was not allowed to make. The artifact did not change. |
| [`CanonDecisionRecorded`](events/CanonDecisionRecorded.v1.jtd.json) | The canon status changed. |
| [`CompositionCreated`](events/CompositionCreated.v1.jtd.json) | A new composition, in full. |
| [`CompositionItemAdded`](events/CompositionItemAdded.v1.jtd.json) | An artifact added to a composition at a position (from 1). |
| [`CompositionItemAnnotated`](events/CompositionItemAnnotated.v1.jtd.json) | The item's note changed; the event has the item with its new note. |
| [`CompositionItemMoved`](events/CompositionItemMoved.v1.jtd.json) | An item moved from one position to another. |
| [`CompositionItemPinned`](events/CompositionItemPinned.v1.jtd.json) | The item's pinned revision changed; null means it follows the latest. |
| [`CompositionItemRemoved`](events/CompositionItemRemoved.v1.jtd.json) | An item removed; the artifact itself does not change. |
| [`ConversationImported`](events/ConversationImported.v1.jtd.json) | An imported conversation: its source and its messages. |
| [`SourceRegistered`](events/SourceRegistered.v1.jtd.json) | A new source, in full. |
| [`SourceSpanAttached`](events/SourceSpanAttached.v1.jtd.json) | A span of a source attached to an artifact as evidence. |

## The export format (FR-CON-004)

`docs/src/contracts/export/` describes each file of an export folder (see
[The export format](../nabokov/export-format.md)):

| Contract | Describes |
|---|---|
| [`manifest`](export/manifest.v1.jtd.json) | `manifest.json` |
| [`artifact`](export/artifact.v1.jtd.json) | the front matter of `artifacts/ALIAS.md` |
| [`revision`](export/revision.v1.jtd.json) | one line of `revisions.jsonl` |
| [`link`](export/link.v1.jtd.json) | one line of `links.jsonl` |
| [`source`](export/source.v1.jtd.json) | one line of `sources.jsonl` |
| [`message`](export/message.v1.jtd.json) | one line of `messages.jsonl` |
| [`span`](export/span.v1.jtd.json) | one line of `spans.jsonl` |
| [`composition`](export/composition.v1.jtd.json) | one line of `compositions.jsonl` |
| [`event`](export/event.v1.jtd.json) | one line of `events.jsonl`; its payload uses the event contracts above |

`tools/contracts/check_export.py` checks a whole export folder: the
manifest, every listed file's SHA-256 and record count, each artifact's
front matter and text hash, every `.jsonl` line and every event payload. It
refuses a `format_version` newer than 1 with a message, which is what an
import must do. `check.sh` runs it on all eight exports it makes, and checks
the refusal on a copy marked version 2. Nabokov has no import command yet,
so the refusal is only shown by the checker for now.

## What JTD cannot say

JTD has no patterns, so some rules are only written in the field
descriptions: a fuzzy date code (`~1999`, `2016..2018`), a tag code
(`facet:value`), an actor code (`author`, `system` or `agent:<name>`) and an
alias (`IDE-000001`). Ids are UUIDv7 strings. Custom `metadata` is any JSON
object of at most 4096 bytes. The core library still checks all of these
when it makes an event.

## How the contracts are checked (FR-CON-001)

`tools/contracts/check_events.py` reads every database that
`apps/nabokov/examples/check.sh` builds, and checks each stored event: the
envelope against its contract, the payload against the contract for its
type and version. It also checks that every contract is valid JTD, and that
the envelope's list of event types and the payload files agree. It runs as
part of `tools/test.sh`. On 2026-12-11 it checked 190 events of all 19
types.

The validator is `tools/contracts/jtd.py`, a small RFC 8927 validator that
uses only the Python standard library, with its own self-test. It reports
errors as the RFC does: the JSON Pointer of the bad value and of the schema
rule it breaks.

The first run found two real problems. `ArtifactRevised` has an optional
`restored_from` field when a revision restores an older one, which the first
draft of its contract left out. And `--as agent:researcher` stored the actor
as `agent:agent:researcher`; the core library now reads the `agent:` prefix
(test `kinds_test.actor_codes_round_trip_test`).

## Not covered yet

- The `--json` output of read commands (FR-CON-002) and the MCP tools'
  inputs and outputs (FR-CON-003).
- An import command that refuses a newer export version itself.
- Checking events inside the Gleam code itself, through a `glust_jtd` glue
  package (GL0.7). Today the check runs outside the program.
