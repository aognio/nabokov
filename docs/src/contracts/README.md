# Contracts (JTD)

Every domain event, every file of an export, every command's `--json`
output and every MCP tool's input and output has a contract written in JSON Type Definition (JTD,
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
import must do. `check.sh` runs it on every export it makes, and checks
the refusal on a copy marked version 2. `nabokov import` refuses the same
copy with a message (see [Importing an export](../nabokov/export-format.md#importing-an-export)),
and `check.sh` imports every export it makes into a new database.

## Command output (FR-CON-002)

Every read command that takes `--json` has a contract under `cli/`, named
after the command. Programs and agents that call the CLI can rely on these
shapes. The text output without `--json` is for people and may change.

| Contract | Command and what it prints |
|---|---|
| [`composition_list`](cli/composition_list.v1.jtd.json) | `composition list --json` |
| [`composition_show`](cli/composition_show.v1.jtd.json) | `composition show CMP --json`: the composition with its items resolved |
| [`context_build`](cli/context_build.v1.jtd.json) | `context build --json`: a context package for one writing task (FR-CTX-004) |
| [`conversation_list`](cli/conversation_list.v1.jtd.json) | `conversation list --json`: imported conversations, as sources |
| [`conversation_show`](cli/conversation_show.v1.jtd.json) | `conversation show SRC --json` |
| [`diff`](cli/diff.v1.jtd.json) | `diff REF [FROM [TO]] --json`: a line diff of two revisions |
| [`doctor`](cli/doctor.v1.jtd.json) | `doctor [--replay] --json`: one entry per check, in order; the command still exits non-zero when any check fails |
| [`events`](cli/events.v1.jtd.json) | `events [--artifact REF] --json`: the event log, oldest first |
| [`get`](cli/get.v1.jtd.json) | `get REF --json`: the artifact with its source spans, current links and the compositions that use it |
| [`history`](cli/history.v1.jtd.json) | `history REF --json`: every revision, oldest first |
| [`list`](cli/list.v1.jtd.json) | `list [FILTERS] --json`: matching artifacts |
| [`project_list`](cli/project_list.v1.jtd.json) | `project list --json` |
| [`related`](cli/related.v1.jtd.json) | `related REF [--type T] [--depth N] --json`: artifacts reached by open links, each once, with how many steps away; [] when nothing is linked |
| [`search`](cli/search.v1.jtd.json) | `search WORDS --json`: matching artifacts, best first, each with a snippet ([word] marks a hit) |
| [`show`](cli/show.v1.jtd.json) | `show REF REVISION --json`: one revision |
| [`source_get`](cli/source_get.v1.jtd.json) | `source get SRC --json` |
| [`source_list`](cli/source_list.v1.jtd.json) | `source list --json` |
| [`source_search`](cli/source_search.v1.jtd.json) | `source search WORDS --json`: hits in sources and imported messages |
| [`tags`](cli/tags.v1.jtd.json) | `tags [--facet FACET] --json`: each tag with how many artifacts carry it |

Artifacts appear in the same shape everywhere: the fields of an export's
`artifacts.jsonl` record. `related --json` adds `distance`, as the MCP tool
`artifact_get_related` does. `doctor --json` prints its findings and still
exits with 1 when a check fails, so a script can read the list and the exit
code.

`tools/contracts/cli_samples.sh` builds a small synthetic project and runs
every one of these commands with `--json`, once more for `context build`
with a small budget so that its list of omissions is filled.
`tools/contracts/check_cli.py` then checks each output against its
contract. It fails when a command's output has no contract, or a contract
has no output, so a new command cannot be added without one. It also checks
each event payload in `events --json` against the event contracts. Both run
in `apps/nabokov/examples/check.sh`.

Writing these contracts found that `related` and `doctor` ignored `--json`
and printed text. Both now print JSON.

## MCP tools (FR-CON-003)

Each of the 22 MCP tools has two contracts under `mcp/`: one for its
arguments and one for the `structuredContent` of its answer.

| Tool | Arguments | Answer |
|---|---|---|
| `artifact_create` | [input](mcp/artifact_create.input.v1.jtd.json) | [output](mcp/artifact_create.output.v1.jtd.json) |
| `artifact_get` | [input](mcp/artifact_get.input.v1.jtd.json) | [output](mcp/artifact_get.output.v1.jtd.json) |
| `artifact_get_history` | [input](mcp/artifact_get_history.input.v1.jtd.json) | [output](mcp/artifact_get_history.output.v1.jtd.json) |
| `artifact_get_related` | [input](mcp/artifact_get_related.input.v1.jtd.json) | [output](mcp/artifact_get_related.output.v1.jtd.json) |
| `artifact_link` | [input](mcp/artifact_link.input.v1.jtd.json) | [output](mcp/artifact_link.output.v1.jtd.json) |
| `artifact_search` | [input](mcp/artifact_search.input.v1.jtd.json) | [output](mcp/artifact_search.output.v1.jtd.json) |
| `artifact_set_canon` | [input](mcp/artifact_set_canon.input.v1.jtd.json) | [output](mcp/artifact_set_canon.output.v1.jtd.json) |
| `artifact_update` | [input](mcp/artifact_update.input.v1.jtd.json) | [output](mcp/artifact_update.output.v1.jtd.json) |
| `capture_creative_contributions` | [input](mcp/capture_creative_contributions.input.v1.jtd.json) | [output](mcp/capture_creative_contributions.output.v1.jtd.json) |
| `composition_add_item` | [input](mcp/composition_add_item.input.v1.jtd.json) | [output](mcp/composition_add_item.output.v1.jtd.json) |
| `composition_create` | [input](mcp/composition_create.input.v1.jtd.json) | [output](mcp/composition_create.output.v1.jtd.json) |
| `composition_get` | [input](mcp/composition_get.input.v1.jtd.json) | [output](mcp/composition_get.output.v1.jtd.json) |
| `context_build` | [input](mcp/context_build.input.v1.jtd.json) | [output](mcp/context_build.output.v1.jtd.json) |
| `conversation_import` | [input](mcp/conversation_import.input.v1.jtd.json) | [output](mcp/conversation_import.output.v1.jtd.json) |
| `project_create` | [input](mcp/project_create.input.v1.jtd.json) | [output](mcp/project_create.output.v1.jtd.json) |
| `project_get` | [input](mcp/project_get.input.v1.jtd.json) | [output](mcp/project_get.output.v1.jtd.json) |
| `project_list` | [input](mcp/project_list.input.v1.jtd.json) | [output](mcp/project_list.output.v1.jtd.json) |
| `source_create` | [input](mcp/source_create.input.v1.jtd.json) | [output](mcp/source_create.output.v1.jtd.json) |
| `source_get` | [input](mcp/source_get.input.v1.jtd.json) | [output](mcp/source_get.output.v1.jtd.json) |

MCP clients read a tool's arguments as JSON Schema, so the server still
publishes JSON Schema in `tools/list`. The input contracts are made from
that schema by `tools/contracts/mcp_input.py`: same fields, same required
fields, same types and enums. Limits JTD cannot say, such as "1 to 50
items", are in the field descriptions. The check fails when the two stop
agreeing, so the server's schema and the contract cannot change alone. To
update the contracts after changing a tool, run `mcp_input.py write`.

Answers reuse the shapes of the CLI contracts: an artifact, a link, a
source, a composition and a context package look the same in both. Two
answers have more than one shape. `composition_get` returns one
composition when asked for one, and the list `compositions` when not.
`conversation_import` returns the counts only on a first import; a second
import of the same text says `already_imported` and changes nothing.

`tools/contracts/mcp_samples.py` builds a small synthetic project through
the MCP server, calling every tool at least once (27 calls).
`tools/contracts/check_mcp.py` then checks:

- each call's arguments against the input contract, and each answer
  against the output contract;
- that every tool has both contracts and a sample call;
- that calls which break an input contract are refused. For every tool it
  sends calls with a required field left out, a field of the wrong type, a
  field the contract does not list, and arguments that are not an object
  (153 calls on 2026-12-11). Each must come back as error -32602, and the
  database must hold the same number of events afterwards.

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

A second validator, the pure-Gleam library `libs/jtd`, checks the same
things from Gleam code. `libs/jtd/examples/check.sh` compares the two on
every contract, every CLI and MCP sample and many small schemas, and on the
official JSON Typedef test suite when it is present. On 2026-12-11 they
agreed on all 1704 cases. The official suite also found four schemas that
`jtd.py` wrongly accepted (a keyword with the wrong type, `additionalProperties`
without properties, and `discriminator` without `mapping`); they are fixed
and in its self-test.

The first run found two real problems. `ArtifactRevised` has an optional
`restored_from` field when a revision restores an older one, which the first
draft of its contract left out. And `--as agent:researcher` stored the actor
as `agent:agent:researcher`; the core library now reads the `agent:` prefix
(test `kinds_test.actor_codes_round_trip_test`).

## Not covered yet

- An import command that refuses a newer export version itself.
- Checking events inside the Gleam code itself, through a `glust_jtd` glue
  package (GL0.7). Today the check runs outside the program.
