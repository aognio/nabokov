# The export format

`nabokov export DIR` writes one project to a new folder. The folder is the
author's archive: it can be read, searched and checked with ordinary tools
(a text editor, `grep`, `jq`, `sha256sum`, any YAML or JSON reader) and does
not need Nabokov. This page describes every file (FR-EXP-004).

Format name `nabokov-export`, version 1. A reader should check
`format_version` in `manifest.json`; a change of meaning raises it. Each
file has a JTD contract in `docs/src/contracts/export/`, and every export
the test suite makes is checked against them (see
[Contracts (JTD)](../contracts/README.md)).

```text
DIR/
  README.md            what each file is, for someone who has never used Nabokov
  manifest.json        format, project, time, counts, SHA-256 of every file
  artifacts/ALIAS.md   one file per artifact: YAML front matter, then the text
  revisions.jsonl      every revision of every artifact
  links.jsonl          typed links between artifacts
  sources.jsonl        sources, imported conversations included
  messages.jsonl       the messages of imported conversations
  spans.jsonl          the part of a source each artifact came from
  compositions.jsonl   compositions and their items in order
  entities.jsonl       entities, their other names and their mentions
  relationships.jsonl  relationships between entities, with their evidence
  statements.jsonl     statements about entities, with evidence for and against
  author.jsonl         the author's confirmed preferences, intentions and constraints
  proposals.jsonl      action proposals and how the author decided them
  policies.jsonl       the author's autonomy policies, revoked ones included
  runs.jsonl           runs of catalog actions and their steps
  plans.jsonl          plans: runs in order with approval gates
  feedback.jsonl       the author's feedback on what AI tools suggested
  candidates.jsonl     what a model found in conversations, and the author's decisions
  opportunities.jsonl  pairs of artifacts fixed rules found, and the author's decisions
  subscriptions.jsonl  artifacts that watch for new material with their themes or entities
  author_inferences.jsonl  AI tools' guesses about the author, with evidence and the author's decisions
  events.jsonl         the append-only log of every change
```

All text is UTF-8. A `.jsonl` file has one JSON object per line, ending
with a newline; an empty file has no records. Records are in a fixed order
(given below), so the same data always gives the same files, byte for byte,
except the time in `manifest.json` and `README.md`. Ids are UUIDs; aliases
such as `SCN-000002`, `SRC-000001` and `CMP-000001` are the names the author
sees. Times are UTC in RFC 3339.

Indexes are not exported: the word index and the optional index for search
by meaning are made from the data and can be built again after an import.

## manifest.json

| Field | Meaning |
|---|---|
| `format`, `format_version` | `"nabokov-export"`, `1` |
| `project` | `id`, `name`, `created_at`, and `compared_through`: the last event the subscriptions were compared with (both written since 2026-12-14) |
| `exported_at`, `generated_by` | when, and which version of Nabokov |
| `include_private` | `false` when `--exclude-private` was given |
| `private_artifacts_left_out` | how many private artifacts were left out |
| `artifacts` | how many artifact files there are |
| `files` | every other file: `path`, `records` (lines, or 1 for a Markdown file) and `sha256` of its bytes |

`sha256sum` on a file must print the same hash as the manifest.

## artifacts/ALIAS.md

The artifact as it is now. Between the two `---` lines, one field per line;
each value is written as JSON, which YAML reads the same way. After the
closing `---` and a blank line comes the artifact's text, with a newline
added at the end when the text has none (so `content_hash` matches the text
without that last newline; `revisions.jsonl` has the exact text). The text
may hold its own `---` lines; only the first closing line ends the front
matter.

Fields: `id`, `project_id`, `number`, `alias`, `kind`, `title`,
`epistemic_status`, `canon_status`, `revision` (the current one),
`content_hash` (SHA-256 of the text), `tags` (`facet:value`), `dates`
(`dimension` and `date`, such as `historical` and `2017` or `~1999`),
`created_by`, `created_at`, `updated_at`, `subtype`, `importance`,
`language`, `editorial_status` and `metadata` (an object). A missing value
is `null`.

## revisions.jsonl

Every stored revision, ordered by artifact number, then revision. Fields:
`artifact` (alias), `artifact_id`, `revision`, `title`, `content`,
`content_hash`, `created_by`, `created_at`. The last revision of an
artifact has the same text as its Markdown file. Revisions are never
removed; a restore adds a new one.

## links.jsonl

Ordered by creation time. Fields: `id`, `from` and `to` (aliases),
`from_id`, `to_id`, `type` (such as `supports` or `contradicts`), `note`,
`epistemic_status`, `created_by`, `created_at`, `closed_at` (`null` while
the link is current; closed links stay).

## sources.jsonl

Ordered by number. Fields: `alias`, `id`, `title`, `type`, `author`, `date`,
`url`, `notes`, `created_by`, `created_at`, and `conversation`: `null`, or
for an imported conversation `external_id`, `format`, `content_hash`
(of the messages), `imported_at`, `original` (the text as it was given) and
`original_hash`.

## messages.jsonl

Ordered by source, then position. Fields: `source` (alias), `source_id`,
`id`, `position` (from 1), `speaker`, `sent_at`, `text`, `content_hash`.

## spans.jsonl

Ordered by artifact number. Fields: `id`, `artifact`, `artifact_id`,
`source`, `source_id`, `message_id`, `position`, `start` and `end` (offsets
in code points into the message text), `quote`, `quote_hash`, `locator`
(such as a page), `created_by`, `created_at`.

## compositions.jsonl

Ordered by number. Fields: `alias`, `id`, `title`, `form`, `notes`,
`version`, `created_by`, `created_at`, `updated_at`, and `items` in order:
`item_id` (written since 2026-12-14), `position`, `artifact`, `artifact_id`, `composition`, `composition_id`,
`pinned_revision` (`null` follows the latest revision) and `note`. An item
holds either an artifact or another composition (FR-CMP-005); the other
pair is `null`. A public export keeps nested compositions.

## entities.jsonl

Ordered by number. Fields: `alias` (such as `CHR-000001`), `id`, `number`,
`kind`, `name`, `reality` (`real` or `fictional`), `based_on` (the id of
the real entity a fictional one is based on, or `null`), `notes`,
`created_by`, `created_at`, `updated_at`, `names` in the order they were
added (`kind`: `alias`, `historical` or `external_id`, and `value`), and
`mentions` by artifact number (`artifact`, `artifact_id`, `via`: who
attached it, `author` or `agent:NAME`, or `tag:FACET:VALUE` for a promoted
tag, and `created_at`, written since 2026-12-14).

## relationships.jsonl

Ordered by number. Fields: `alias` (such as `REL-000001`), `id`, `number`,
`subject` and `object` (entity aliases) with `subject_id` and `object_id`,
`predicate`, `direction` (`one_way` or `mutual`), `world` (`real`,
`fictional`, `reader`, `belief:ENTITY_ID` or `possible:NAME`), `context`,
`valid_from` and `valid_to` (fuzzy dates or `null`), `status`,
`confidence` (0 to 100 or `null`), `superseded_by` (an alias or `null`)
with `superseded_by_id`, `revision`, `created_by`, `created_at`,
`updated_at`, and `evidence` in order (`kind`: `source` or `artifact`,
`alias`, `id`). Private artifacts are left out of the evidence.

## statements.jsonl

Ordered by number. Fields: `alias` (such as `STM-000001`), `id`, `number`,
`subject` (an entity alias) with `subject_id`, `predicate`, `object` (an
entity alias) with `object_id`, or `value` (plain text), the other being
`null`; `negated` (`true` when the statement says something does not
hold), `world`, `basis` (how a belief was learned, or `null`),
`told_by` (the teller's alias, or `null`) with `told_by_id`, `context`,
`valid_from`, `valid_to`, `status`,
`confidence`, `superseded_by` with `superseded_by_id`, `revision`,
`created_by`, `created_at`, `updated_at`, and `evidence` in order
(`stance`: `supports` or `contradicts`, `kind`, `alias`, `id`).
Statements and relationships in possible worlds are kept: an export is a
full copy, not a canon view.

## author.jsonl

Ordered by number. One line for each preference, intention or constraint
the author confirmed, removed ones included. Fields: `item_id`, `number`,
`alias` (such as `AUT-000001`), `kind` (`preference`, `current_intention`,
`long_term_intention` or `constraint`), `text`, `scope` (where it applies;
empty for the whole work), `removed` (the reason, or `null` while it
holds), `revision`, `created_by`, `created_at`, `updated_at`.

## proposals.jsonl

Ordered by number. One line for each action proposal, decided or not.
Fields: `proposal_id`, `number`, `alias` (such as `PRP-000001`), `action`
(a name from the act model's catalog), `targets` (artifact ids),
`motivation`, `observations`, `benefit`, `cost`, `risks`, `authorization`
(the action's default when it was proposed), `status` (`pending`,
`accepted`, `declined` or `withdrawn`), `reason`, `decided_by` (`null`
while pending), `revision`, `created_by`, `created_at`, `updated_at`.

## policies.jsonl

Ordered by number. One line for each policy the author granted, revoked
ones included. Fields: `policy_id`, `number`, `alias` (such as
`POL-000001`), `action`, `kinds` (artifact kinds; empty for all),
`provider` (empty for any), `max_tokens` (a run), `until` (`null` for
never), `private`, `max_depth`, `reason`, `revoked` (the reason, or `null`
while it holds), `revoked_by`, `revision`, `created_by`, `created_at`,
`updated_at`. The project's autonomy level is not a file: it is the newest
`AutonomyLevelChanged` event, and `approval` when there is none.

## runs.jsonl

Ordered by number. One line for each run of a catalog action. Fields:
`run_id`, `number`, `alias` (such as `RUN-000001`), `action`, `inputs` (one
input object per planned step), `targets` (machine ids of the artifacts
named), `created_by`, `authorized_by` (`author`, `any_actor`, a policy or an
accepted proposal), `proposal_id` (`null` for none), `max_steps`,
`max_seconds`, `max_tokens`, `status` (`waiting`, `running`, `succeeded`,
`failed`, `stopped` or `cancelled`), `steps` (each with `number`, `ok`,
`summary`, `tokens`, `at`), `tokens_used`, `reason`, `running_since` and
`finished_at` (`null` until then), `revision`, `created_at`, `updated_at`.
With `--exclude-private`, a run that names private material is left out, as
the artifact is.

## plans.jsonl

Ordered by number. One line for each plan. Fields: `plan_id`, `number`,
`alias` (such as `PLN-000001`), `title`, `steps` (each with `number`,
`action`, `inputs`, `after`, `gate`, `approved_by`, `run_id`, `status`
(`pending`, `succeeded`, `failed` or `skipped`) and `reason`), `created_by`,
`status` (`open`, `waiting`, `succeeded`, `failed` or `cancelled`),
`reason`, `finished_at` (`null` until then), `revision`, `created_at`,
`updated_at`, and `targets` (the ids of the artifacts its steps name,
written since 2026-12-14). With `--exclude-private`, a plan whose steps
name private material is left out.

## feedback.jsonl

Ordered by number. One line for each piece of feedback. Fields:
`feedback_id`, `number`, `alias` (such as `FBK-000001`), `subject_kind`
(`proposal` or `run`), `subject_id`, `subject_alias`, `action`,
`suggested_by`, `kind` (`accepted`, `rejected`, `modified`, `corrected` or
`revoked`), `note`, `context` (the suggestion's `targets` as aliases, and
its `motivation`, or `authorized_by` and `reason` for a run, and its
`status` then), `targets` (the ids of the artifacts it is about, written
since 2026-12-14), `given_by`, `created_at`. With `--exclude-private`,
feedback on private material is left out.

## candidates.jsonl

Ordered by number. One line for each candidate a model found in an
imported conversation (FR-AI-005). Fields: `candidate_id`, `number`,
`alias` (such as `CND-000001`), `run_id`, `model`, `source_id`,
`source_alias`, `message` (from 1), `message_id`, `start`, `end`, `quote`,
`kind`, `title`, `reason`, `status` (`pending`, `kept` or `discarded`),
`artifact_id` (the artifact made when kept, or empty), `decision` (the
reason when discarded, or empty), `decided_by`, `revision`, `created_by`,
`created_at`, `updated_at`. With `--exclude-private`, a candidate kept as a
private artifact is left out.

## opportunities.jsonl

Ordered by number. One line for each creative opportunity: two artifacts
that fixed rules found to share something (FR-DEL-002, FR-DEL-003).
Fields: `opportunity_id`, `number`, `alias` (such as `OPP-000001`),
`artifacts` (the two, each with `artifact_id`, `alias` and `title` as they
were when found), `bases` (each with `mechanism`: `shared_entity`,
`shared_reference`, `shared_theme`, `overlapping_dates` or `watched`, a `key` and a
`label`), `score`, `explanation`, `benefit`, `uncertainty`, `next_action`,
`next_step`, `status` (`open`, `accepted` or `dismissed`), `decision` (the
note or the reason, or empty), `decided_by`, `revision`, `created_by`,
`created_at`, `updated_at`. With `--exclude-private`, a pair with a private
artifact is left out.

## subscriptions.jsonl

Ordered by number. One line for each subscription: an artifact that
watches for new material with some of its themes or entities (FR-DEL-004).
Fields: `subscription_id`, `number`, `alias` (such as `SUB-000001`),
`artifact_id`, `artifact_alias`, `watch` (each with `kind`: `theme` or
`entity`, a `key` and a `label`), `since_seq` (material recorded after this
event is compared), `status` (`active` or `cancelled`), `reason`,
`revision`, `created_by`, `created_at`, `updated_at`. With
`--exclude-private`, the subscription of a private artifact is left out.

## author_inferences.jsonl

Ordered by number. One line for each inference: an AI tool's guess about
the author (FR-AUT-002). Fields: `inference_id`, `number`, `alias` (such as
`INF-000001`), `kind`, `text`, `scope`, `evidence` (each with `kind`:
`artifact`, `feedback`, `proposal` or `run`, an `id` and an `alias`),
`differs_from` (confirmed items, each with `item_id` and `alias`),
`status` (`held`, `confirmed`, `rejected` or `revoked`), `reason`,
`confirmed_as` (the confirmed item it became, or `null`), `revision`,
`created_by`, `created_at`, `updated_at`. With `--exclude-private`, an
inference with any private evidence is left out.

## events.jsonl

The domain events in the order they happened. Fields: `seq`, `id`, `type`
(such as `ArtifactCaptured`, `ArtifactRevised`, `CanonDecisionRecorded`),
`aggregate_id`, `aggregate` (the artifact's alias, or `null`), `actor`
(`author` or `agent:NAME`), `occurred_at`, `schema_version`,
`correlation_id`, `causation_id`, `payload` (an object). Canon decisions,
with their reasons, are events. A restore is an `ArtifactRevised` event
with `restored_from`.

## Importing an export

`nabokov import DIR --db NEW.db` brings an export folder back as a project
(FR-CON-004). It checks first and writes nothing when a check fails:

- `manifest.json` names this format, and its `format_version` is not newer
  than 1. A newer one is refused with "this export is format version N;
  this Nabokov reads version 1 and older. Import it with a newer Nabokov".
- Every listed file is there, with the listed SHA-256 and record count, and
  the manifest names no file an export does not write.
- The database does not have the project yet (by id or by name), and does
  not use the export's event numbers.

Ids, numbers, revisions and event numbers are kept, so the imported project
is the same project: `nabokov export` on it writes the same files again,
apart from the export time, and `doctor --replay` passes. The word indexes
and the counters are rebuilt. Meaning vectors are not in an export, so run
`meaning index` again to search by meaning. Because ids and event numbers
are kept, import into a new database; a database that already has the
project, or uses those event numbers, is refused. A database made with
`nabokov init` is not new in this sense: its default project's
`ProjectCreated` event already holds event number 1. Give `--db` a file
that does not exist yet.

Older exports, written before the fields marked "since 2026-12-14", still
import. The project gets the import time as its creation time, mentions get
their entity's time, plans and feedback get no targets, and the
subscriptions compare all new material again (pairs already found or
dismissed are not found again). Their composition items get new ids, so
`doctor --replay` reports those items.

An export made with `--exclude-private` imports too, and the imported
project passes `doctor --replay`: such an export leaves out every record and
every event about private material, not only the private artifacts (see
Private material below). It is still a reading copy, not a backup, since the
private material is not in it. To move or back up a project, export it whole.

The import is a command only. It reads a folder on this computer and
writes a whole project, so it is not offered to AI clients over MCP.

## Following one artifact by hand

1. Open `artifacts/SCN-000002.md` and copy its `id`.
2. `grep ID revisions.jsonl` lists every revision, oldest first.
3. `grep ID events.jsonl` lists every change to it, with who made it and
   when, and every link or composition change that names it.
4. `grep ID links.jsonl spans.jsonl compositions.jsonl entities.jsonl relationships.jsonl statements.jsonl` shows what it is
   connected to, where it came from and where it is used.

## Private material

By default the export holds everything. `--exclude-private` leaves out
every private artifact (an autobiographical memory, or anything tagged
`privacy:private`): its Markdown file, its revisions, links that touch it,
its spans, composition items that point at it (so positions may skip a
number), proposals that name it and every event whose subject is it or whose payload names its id.
It also leaves out, whole, what was started on private material: a run,
plan, proposal or feedback whose targets include a private artifact, an
opportunity that pairs one, and anything whose first event names one of
those in turn, with every later event about them. A composition that holds
private items shows the version its other changes give, so the export
agrees with its own events. The manifest says how many artifacts were left
out.

## Secrets

The export reads only the project's records in the database. No setting,
API key, token or environment variable is ever written to it (FR-EXP-005).
