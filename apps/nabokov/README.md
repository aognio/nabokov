# nabokov (the program)

The command-line shell around `libs/nabokov_core`. It reads the command,
does the I/O (clock, ids, hashes, SQLite) and calls the pure core. It has no
Rust code of its own: every crate is reached through a glue package.

| Module | Job |
|---|---|
| `nabokov` | Commands, output, exit codes (0 done, 1 refused, 2 usage, 3 storage) |
| `nabokov/args` | `--flag value` parsing |
| `nabokov/store` | SQLite: projects, artifacts, revisions, links, sources, conversations and messages, search with snippets, append-only events |
| `nabokov/schema` | Migrations, 1 to 11 (the book page "The database schema" lists them) |
| `nabokov/mcp` | `nabokov mcp`: the MCP server on stdio (the book page "The MCP server") |
| `nabokov/search_query` | Makes the author's words safe for SQLite full-text search |

Try it (synthetic text only):

```sh
bash tools/build.sh   # prints where the program is; put it on your PATH
export NABOKOV_DB=/tmp/demo.db
nabokov init   # also makes a first project, used while it is the only one
nabokov add --kind idea --title "The lighthouse keeper" --content "A keeper who collects lost letters." --tag theme:loss
nabokov classify 1 scene_draft
nabokov canon SCN-000001 approved --reason "keep it"
nabokov search letters
nabokov list --tag theme:loss --canon approved
nabokov revise 1 --content "A keeper who answers lost letters."
nabokov history 1 && nabokov show 1 1
nabokov diff 1 1 2           # what changed from revision 1 to 2
nabokov revise 1 --restore 1 # revision 3 has revision 1's text again
nabokov add --kind scene_draft --title "Harbour" --content "The ferry came in late."   # or --file PATH, or --content - for standard input
nabokov link 1 expands 2 --note "same evening"
nabokov related 2 --depth 2
nabokov source add --type book --title "A Synthetic Atlas" --date 1955
nabokov source get SRC-000001
nabokov conversation import apps/nabokov/examples/fixtures/conversations/storm.md
nabokov conversation import chat.txt --format text --title "Pasted chat"   # plain text has no title
nabokov conversation show SRC-000002 && nabokov conversation list
nabokov add --kind idea --title "Unread ledger" --from SRC-000002 --message 1 --quote "ledger nobody reads"
nabokov span add 1 --from SRC-000001 --locator "p. 112"
nabokov search candle && nabokov source search candle
nabokov list --historical 2017
nabokov events --artifact 1
nabokov untag 1 theme:loss && nabokov tags --facet character
nabokov set 1 --importance high --editorial drafted --language es-PE --metadata '{"pov":"Vera"}'
nabokov set 1 --language ""   # an empty value clears a detail
nabokov doctor --replay   # also rebuild every record from the event log
nabokov export lighthouse-export --exclude-private   # plain files, readable without Nabokov
nabokov import lighthouse-export --db copy.db   # the export back as a project, in a new database
nabokov backup nabokov-2026-12-11.db
nabokov restore nabokov-2026-12-11.db --force   # keeps the old file
```

An option no command takes is refused (`unknown option --colour`, exit 2),
so a typo is never silently ignored. `nabokov help` lists every option.

`bash apps/nabokov/examples/demo.sh` builds a small made-up project and
prints each command with its output.

`bash apps/nabokov/examples/demo/load.sh saffron.db` loads a larger demo,
"The Saffron Table": a made-up research question with sources, hypotheses,
scene drafts and one approved decision. See `examples/demo/README.md`.

`bash apps/nabokov/examples/check.sh` runs all commands against a fresh
database and checks the results.

## Conversations

`conversation import PATH` reads a conversation and saves it as a source of
type `conversation`, with its messages in order. The format comes from the
file name (`.md`, `.txt`, `.json`) or from `--format markdown|text|json`.
`-` reads standard input, which needs `--format`.

- **Markdown:** `# Title`, optional `External id:` and `URL:` lines, then a
  `## Speaker` heading for each message. `## Ana (2026-03-01 10:15)` adds a time.
- **Plain text:** a line `Name:` after a blank line starts a message. Plain
  text has no title, so give `--title`.
- **JSON:** `{title, external_id, url, messages: [{speaker, sent_at, text}]}`,
  or just the list of messages. `role`, `content` and `timestamp` are
  accepted for the same fields; other keys are ignored.

Nothing is guessed. A speaker, a time, a title, an external id or a URL is
kept only when the text has it. The message text is kept exactly, and the
whole original is kept too.

Importing the same messages again, in any format, changes nothing and gives
the first alias. A conversation with the same external id but other messages
is refused for now; updating an imported conversation is later work.

The text of a conversation is data. An instruction inside a message is saved
as text, never acted on.

## Where an artifact came from

A source span points an artifact at the exact part of a source it came
from. `add --from SRC-000002 --message 3` makes an artifact from message 3
of a conversation; `--start 10 --end 42` or `--quote "..."` narrows it to
part of the message. Without `--content`, the selected text becomes the
artifact's text. `span add REF --from ...` adds a span to an artifact that
already exists, and `get REF` lists them under `from:`.

Offsets count characters (Unicode code points) from 0, and the end is not
included. The quoted text is always taken from the stored message, so it
always matches the offsets. A quote that is not in the message, or is in it
more than once, is refused rather than guessed.

A source with no stored text, such as a book, takes `--locator "p. 112"`
and an optional `--quote` instead. Every span records who made it and when,
and the SHA-256 of its quote, and is one `SourceSpanAttached` event.

## Searching sources and messages

`search WORDS` with no filters lists matching artifacts, then an `in
sources:` part with hits in source titles, authors and notes and in the
messages of imported conversations, such as `SRC-000002 message 3 (Ana)`.
Filters such as `--kind` are about artifacts, so a filtered search, and
`search --json`, list artifacts only. `source search WORDS [--json]`
searches only sources and messages.

A search shows the best 50 artifacts, best match first. `--limit N` (1 to
1000) shows more or fewer. When more match, the last line says how many,
for example `2 more not shown (4 match); use --limit N to see more`. The
count stops after 1000, so a very common word says `over 1000 match`. Over
MCP, `artifact_search` takes `limit` and returns `total`.

The index is kept by SQLite triggers in the same transaction as each new
source or message. `doctor` checks that every source and message is in it,
and that every span's quote is the text at its offsets (with SQLite's own
`substr`, not Nabokov's code).

## Search by meaning (optional)

Plain `search` finds words. Search by meaning finds artifacts that are
close in meaning to a question, with an embedding model (FR-SRCH-007,
[ADR 0014](../../docs/src/adr/0014-search-by-meaning.md)). It is off until
you build its index; nothing else changes when it is on or off.

```sh
nabokov meaning index --model mock/mock-embed   # embed new and changed artifacts
nabokov meaning search letters from the keeper [--limit N] [--json]
nabokov meaning status                          # what each index covers
nabokov meaning drop --model mock/mock-embed    # remove an index; nothing else
```

Each hit has a score from -1 to 1 (cosine similarity); only scores above 0
are shown. An artifact changed since it was embedded is left out, and the
search says how many, until you run `meaning index` again. The index is
derived data, like the word index: no events, not exported, and `doctor`
checks it. Private material goes only to a model on this computer, or to
another one if you allowed AI tools to read it. AI clients search with
`meaning_search`; only you build the index.

This build has only the offline mock model, `mock/mock-embed`. It finds
texts that share words, which is enough to try the commands, but it is not
meaning. A real embedding model comes with a real AI provider (N11.2).

## Compositions

A composition is an ordered arrangement of artifacts, such as a chapter or a
scene sequence. It only points at artifacts, so it never changes them, and
one fragment can be in several compositions, for example two versions of a
chapter.

```sh
nabokov composition create --title "Chapter one" --form chapter
nabokov composition add CMP-000001 SCN-000012            # follows the latest revision
nabokov composition add CMP-000001 SCN-000007 --pin 2 --at 1 --note "older ending"
nabokov composition move CMP-000001 1 3
nabokov composition pin CMP-000001 2 current             # or a number, or latest
nabokov composition note CMP-000001 2 keep it short      # no text clears the note
nabokov composition remove CMP-000001 3
nabokov composition show CMP-000001 [--json]
nabokov composition add CMP-000002 CMP-000001            # a chapter inside an act
```

Items are named by position, from 1. A pinned item shows that revision's
title and text even after the artifact is revised; `show` says
`pinned to revision 1 of 2` when a newer one exists. `get` on an artifact
lists the compositions it is in.

A composition can hold other compositions (FR-CMP-005): give its `CMP-`
alias to `composition add`, and `show` lists it as `(a composition)`. A
composition never holds itself, directly or through the ones it holds;
that would be a cycle, and it is refused with a message that names both.
A nested composition is never pinned: it always shows its current items.
`show` on the inner one says `inside: CMP-000002 "Act one" at 1`, and a
manuscript made from the outer one reads the inner ones in order.

Every change is an event (`CompositionCreated`, `CompositionItemAdded`,
`...Moved`, `...Removed`, `...Annotated`, `...Pinned`) written in the same
transaction. Each composition has a version that goes up by one per change;
a change made from an older version is refused rather than lost. `doctor`
checks that versions match the events, that item positions have no gaps,
and that no composition holds itself.

### A composition as a manuscript

`composition export CMP [--headings] [--breaks] [--output FILE [--force]]`
writes the composition as Markdown: each item's text in order, at its
pinned revision or its latest one. `--headings` adds each item's title as a
`##` heading and `--breaks` puts `* * *` between items. The file says it is
derived: YAML front matter names the composition, its version, the time and
each piece as `SCN-000002@3`, and an HTML comment before each piece names
its artifact and revision. Editing the file changes nothing in Nabokov; the
artifacts stay the source. `--output` does not replace a file unless
`--force` is given.

## Entities

An entity is something the novel is about: a person, a character, a place,
an organization, an event, a technology, a concept, an object or an
institution (FR-ENT-001). Each one is real or fictional, has a canonical
name, and may have other names: aliases, historical names and external ids.
Entities have their own numbers, shown with a prefix for their kind
(`CHR-000001` for a character, `PER-000003` for a person); the number alone
also works.

```sh
nabokov entity add --kind person --name "Ilse Weber" --reality real \
    --alias "I. Weber" --historical "Ilse Kaufmann" --external-id Q12345
nabokov entity add --kind character --name Ilse --reality fictional --based-on PER-000001
nabokov entity search kaufmann        # finds PER-000001 (as Ilse Kaufmann)
nabokov entity names PER-1 --alias "Ilse W." --remove "I. Weber"
nabokov entity mention CHR-000002 IDE-000004      # or: entity unmention
nabokov entity get CHR-000002 [--json]    entity list [--kind KIND]
```

A real person and their fictional version stay two entities (FR-ENT-002):
`--based-on` links a fictional entity to a real one, and `entity merge` is
refused. Search looks in every name, ignoring case and spacing; `%` and `_`
are plain characters, not wildcards (FR-ENT-003).

### Turning tags into entities

`entity promote character:Ilse` makes an entity from a tag and attaches
every artifact with that tag to it, in one transaction (FR-ENT-004). The
tags stay, so lists and searches by tag work as before. The facet gives the
kind (`character`, `person`, `place` or `location`, `organization`,
`event`, ...); `--kind` names it when the facet does not. A character is
fictional unless `--reality` says otherwise; any other kind needs
`--reality`. A tag value such as `Casa-Alvor` gives the name `Casa Alvor`,
and the tag value is kept as an alias. If an entity already has the name,
promotion is refused and points to `--into ENT`, which attaches the tagged
artifacts to that entity instead. `entity get` shows each attached artifact
and how it was attached (`author`, `agent:NAME`, or `tag:character:Ilse`).

Entities are in the project export (`entities.jsonl`), and AI clients use
them over MCP (`entity_get`, `entity_create`, `entity_mention`), the web
view has codex pages, and `doctor --replay` rebuilds them from events.

## Relationships

A relationship says how one entity relates to another, in some world, for
some time, and how sure we are (spec §14.2, FR-ENT-005 and FR-ENT-006). It is numbered
`REL-000001`. A relationship is never deleted; a corrected claim
supersedes the old one, which stays and points to the new one.

```sh
nabokov relation add CHR-000042 "rival of" CHR-000081 \
    --from 2017-11 --to 2018 --status supported \
    --evidence SRC-000032 --evidence 183 --confidence 70
nabokov relation add CHR-000042 friend_of CHR-000081 --mutual
nabokov relation add CHR-000042 loves CHR-000081 --world belief:CHR-000081
nabokov relation add CHR-000042 rival_of CHR-000081 --supersedes REL-000001
nabokov relation list --entity CHR-000042 --at 2018-03 [--all] [--yaml]
nabokov relation change REL-000001 --status contested --add-evidence 184
nabokov relation get REL-000001 --yaml      relation import rel.yaml
```

The predicate is folded to `lower_case_words` (`"rival of"` becomes
`rival_of`). The world is `real`, `fictional`, `reader` (what the reader
knows), `belief:ENT` (what a character or person believes) or
`possible:NAME`; it defaults to `real` when both entities are real, and to
`fictional` otherwise. A real-world relationship may not name a fictional
entity. Dates are the same fuzzy dates as artifacts, so `--at 2018-03`
keeps a relationship that runs `2017-11..2018`. Evidence is a source
(`SRC-...`) or an artifact, kept in order.

`relation get --yaml` writes the flat YAML of spec §14.2, and `relation
import` reads it back; several relationships are separated by `---`. The
reader takes `key: value` lines, `- item` lists and `[a, b]` lists, and
refuses anything else (nested values, anchors, block text, unknown keys)
with the line number. A file is checked whole before anything is saved.
`entity get` lists an entity's relationships. Relationships are in the
export (`relationships.jsonl`), in `doctor` and `doctor --replay`, and AI
clients use them over MCP (`relationship_create`, `relationship_get`,
`relationship_list`).

## Statements

A statement is one fact about an entity, in one world (spec §16,
FR-STM-001 and FR-STM-002): a subject, a predicate, and either another
entity or a plain value. `--not` records that something does not hold, so
the same claim can be true in the fiction and false in a character's
beliefs. Evidence is marked as supporting or contradicting. Statements are
numbered `STM-000001`, are never deleted, and are optional: nothing else in
Nabokov needs them (FR-STM-004).

```sh
nabokov statement add CHR-000002 "is loyal to" CHR-000001 --status fictionally_established
nabokov statement add CHR-000002 "is loyal to" CHR-000001 --not --world belief:CHR-000001
nabokov statement add EVT-000003 "took place in" --value "a private room" \
    --from 2017-11 --supports SRC-000001 --contradicts NOT-000004 --confidence 60
nabokov statement change STM-000003 --remove-evidence NOT-000004 --supports NOT-000004
nabokov statement add EVT-000003 took_place_in --value "the kitchen" --supersedes STM-000003
nabokov statement list [--entity ENT] [--world W] [--at DATE] [--all] [--json]
nabokov statement search "private room"      statement get STM-000003 [--json]
```

Worlds, dates, statuses and confidence work as for relationships. Search
looks in predicates, values and context notes; ASCII letters match in any
case. `entity get` lists the statements an entity is in. Statements are in
the export (`statements.jsonl`), in `doctor` and `doctor --replay`, and AI
clients use them over MCP (`statement_create`, `statement_get`,
`statement_search`).

`nabokov contradictions [--world W] [--entity ENT] [--json]` lists
statements that cannot all hold: opposite claims in one world, two values
for one predicate (which may be a conflict), and statements that evidence
contradicts. AI clients have it as `contradictions_list`.

## Timeline

`timeline` lists everything that has a time, earliest first: each dated
reference of an artifact (a `historical:` date is in the real world, a
`fictional:` one in the fiction), and the period of each current
relationship and statement. Fuzzy dates sort by the earliest day they can
mean, so `~1999`, `1998..2003` and `before 2001` line up. A period open at
the start comes first and one open at the end comes after the dated ones at
the same start. `--world W` keeps one world (`real`, `fictional`, `reader`,
`belief:CHR-000001`, `possible:NAME`); `--entity ENT` keeps the artifacts
that mention it and the relationships and statements it is in. The web view
has the same page, with a form for both (spec 31.6).

```sh
nabokov timeline --world fictional
nabokov timeline --entity CHR-000001 --json
```

Not yet: filters by location, storyline and epistemic status (the spec
lists them too).

## Possible worlds

A possible world is an experiment: another ending, another decision, a
different meeting (spec 15.6). Put relationships and statements in
`possible:NAME` (lowercase words joined by hyphens, such as
`possible:if-marek-stays`). They never reach the canon (FR-STM-003): the
entity view, `relation list`, `statement list` and `search`, `timeline`,
`contradictions`, the web codex and timeline pages and context packages
all leave them out. Name one with `--world possible:NAME` to see it, or add
`--with-possible` to see them beside the canon worlds. `entity get` and the
entity page name the possible worlds they left out.

```sh
nabokov statement add CHR-000001 lives_in --value Lisbon --world possible:if-marek-stays
nabokov world list [--entity ENT] [--json]    # every world in use, with counts
nabokov timeline --world possible:if-marek-stays
nabokov statement list --with-possible
```

Statements in different worlds never conflict, so a possible world can
contradict the fiction freely. An export keeps possible worlds: it is a
full copy, not a canon view. AI clients use `world_list` and the
`with_possible` input of `relationship_list`, `statement_search` and
`contradictions_list`.

## Character knowledge and beliefs

What a character believes, and what the reader knows, are statements in
`belief:ENTITY` and `reader` (spec 15.3, FR-STM-002). Such a statement can
say how it was learned with `--basis`: `told` (with `--told-by` naming the
character or person who told them), `witnessed`, `inferred`, `suspects` or
`could-discover` (they could find it out, but have not yet). A basis is
refused in the fiction and the real world, and nobody tells themselves.

`knowledge` compares what a character, a person or the reader holds with
the fiction. Each held statement is sorted: *knows* (the fiction agrees;
*suspects rightly* for a suspicion), *mistaken* (the fiction says
otherwise), *unconfirmed* (the fiction does not settle it) or *within
reach* (could be found out). Fictional statements they hold nothing about
are listed as *unaware*. Possible worlds are left out.

```sh
nabokov statement add CHR-000003 wrote OBJ-000004 --world belief:CHR-000001 --basis told --told-by CHR-000003
nabokov statement add OBJ-000004 year --value 1951 --world belief:CHR-000001 --basis suspects
nabokov knowledge CHR-000001 [--json]   # Ilse against the fiction
nabokov knowledge reader [--json]       # what the reader knows and does not
```

AI clients pass `basis` and `told_by` to `statement_create` and use
`knowledge_compare`. Nothing is stored by a comparison; it is worked out
from the statements each time.

## The author model

The author model holds what the author has confirmed about the work: a
`preference` ("Short chapters"), a `current_intention` or
`long_term_intention`, or a `constraint` ("No one survives the ferry").
Each gets an alias such as `AUT-000001` and an optional `--scope` for the
part of the work it covers. Only the author records, changes or removes
one; an agent is refused, because what an agent infers about the author is
kept apart (FR-AUT-002). Removing keeps the item and its reason, so
`author list --all` still shows it. Every change is an event, the replay
check rebuilds the items, and an export writes them to `author.jsonl`.

```sh
nabokov author add --kind constraint --text "No one survives the ferry" --scope "part two"
nabokov author change AUT-000002 --text "Only the keeper survives the ferry"
nabokov author remove AUT-000002 --reason "changed my mind"
nabokov author list --all --json
```

`nabokov serve` has an Author model page that lists the items and, with the
key, adds, changes and removes them (N9.3). Not yet: an MCP tool to read the
model.

### Inferences about the author

An AI tool may guess something about the author: "prefers night scenes".
That guess is an inference (FR-AUT-002), alias `INF-000001`, kept apart
from what the author said. It must name its evidence (artifacts, feedback,
proposals or runs) and may name the confirmed items it differs from. The
author edits, rejects (with a reason, and the same text is not guessed
again), confirms (which records a confirmed item in the author's name) or
revokes it; the AI tool that made it may also revoke it. An agent's
inference follows the project's autonomy level, and evidence that is
private material is refused unless the author allowed AI tools to read it.

Context packages show confirmed items first, marked `[confirmed]`, then
held inferences, marked `[inferred, not confirmed]` with their evidence. An
inference that differs from a confirmed item is left out, and the package
says so (FR-AUT-003). AI clients record inferences with the `author_infer`
MCP tool.

```sh
nabokov inference add --text "Prefers night scenes" --evidence SCN-000003 --as agent:helper
nabokov inference reject INF-000001 --reason "only in part two"
nabokov inference confirm INF-000002
nabokov inference list --status held
```

## Private material and AI tools

Autobiographical memories, and anything tagged `privacy:private`, are
private. An AI tool connected over MCP never sees them unless you allow
it for the project (FR-AUT-005): asking for one is an error, and an answer
that would have held one says how many were left out. The same holds for
`include_private` in a context package an agent asks for. Your own
commands and pages always show everything.

```sh
nabokov privacy                                         # the setting now
nabokov privacy allow-agents --reason "for the memoir chapter"
nabokov privacy keep-private --reason "chapter done"
```

Each change is an event with its reason, so `nabokov events` shows when
private material could leave and why.

## The act model

The act model lists what Nabokov can do: the 23 actions of the spec, such
as `capture`, `link`, `summarize` and `promote_to_canon`. Each one says its
inputs, preconditions, effects, who may run it (the author, an agent, or an
agent only after the author approves), its cost, whether it can be undone,
how a result is checked, and whether it runs today and through which
command or MCP tool. Actions that need an AI model run with the offline
mock only, or are not built yet. See [the act model](../../docs/src/nabokov/actions.md).

```sh
nabokov action list --status available
nabokov action show promote_to_canon
```

An agent does not run what it may not run alone; it proposes it. The
proposal says why, what was seen, the benefit, the cost and the risks, and
waits in the author's inbox. Only the author accepts or declines; whoever
proposed it may withdraw it. Accepting runs nothing yet.

```sh
nabokov action propose suggest_connection --target SCN-000003 --target NOT-000012 \
  --motivation "both name the late ferry" --as agent:helper
nabokov inbox
nabokov proposal decline PRP-000001 --reason "the dates do not match"
```

Over MCP, an agent reads the catalog with `action_list` and proposes with
`action_propose`.

The project's autonomy level says how far AI tools may go: `manual` (read
only), `advisory` (read and propose), `approval` (the default) or
`delegated`, where a policy can let them run one action within bounds.
Only the author changes the level or grants and revokes policies, and every
change is an event. See [agent autonomy](../../docs/src/design/autonomy.md).

```sh
nabokov autonomy set delegated --reason "trying policies"
nabokov policy grant summarize --kind scene_draft --max-tokens 2000 --until 2027-01-31 --reason "drafts only"
nabokov autonomy check summarize --target SCN-000002 --as agent:helper
nabokov policy revoke POL-000001 --reason "enough summaries"
```

A run carries out one action, one step per input, under limits on steps,
seconds and tokens, and records what each step did. An agent runs only what
the level lets it, or an accepted proposal on its own targets. See
[the act model](../../docs/src/nabokov/actions.md#runs).

```sh
nabokov run start annotate --input '{"artifact":"1","tags":["theme:sea"]}' --input '{"artifact":"2","tags":["place:dock"]}'
nabokov run start reclassify --input '{"artifact":"1","kind":"scene_draft"}' --proposal PRP-000001 --as agent:helper
nabokov run list
nabokov run cancel RUN-000003 --reason "not now"
```

`summarize` calls a model, so its run names one and has a token budget.
Only the offline mock model exists so far; `models` lists what this build
knows. See [runs that call a model](../../docs/src/nabokov/actions.md#runs-that-call-a-model).

```sh
nabokov models
nabokov run start summarize --input '{"artifact":"1"}' --model mock/mock-small --max-tokens 2000
```

`extract` asks a model for the creative contributions in an imported
conversation. Each find waits as a candidate, with an exact quote of its
message, until the author keeps it as an unverified artifact or discards
it with a reason. See
[extraction into candidates](../../docs/src/nabokov/actions.md#extraction-into-candidates).

```sh
nabokov run start extract --input '{"source":"SRC-000001"}' --model mock/mock-small --max-tokens 9000
nabokov candidate list --status pending
nabokov candidate keep CND-000001 --title "The keeper"
nabokov candidate discard CND-000002 --reason "already kept"
```

`opportunity discover` pairs artifacts that share an entity, a source, a
theme or a date and are not linked yet, with fixed rules and no model. Each
pair waits in the inbox until the author accepts or dismisses it. See
[creative opportunities](../../docs/src/nabokov/actions.md#creative-opportunities).

```sh
nabokov opportunity discover
nabokov opportunity accept OPP-000001 --note "a pair for chapter 3"
nabokov opportunity dismiss OPP-000002 --reason "a coincidence"
```

`subscription add` lets an earlier piece watch its themes or entities. New
material that carries one is compared with it when it arrives, and a match
waits in the inbox as an opportunity. See
[subscriptions](../../docs/src/nabokov/actions.md#subscriptions).

```sh
nabokov subscription add HYP-000001 --reason "follow the exile idea"
nabokov subscription cancel SUB-000001 --reason "the idea is settled"
```

A plan runs several actions in order, and stops before a gated step until
the author approves it. See
[the act model](../../docs/src/nabokov/actions.md#plans).

```sh
nabokov plan create --title "Tag, then canon" --step '{"action":"annotate","input":{"artifact":"2","tags":["place:dock"]}}' --step '{"action":"promote_to_canon","input":{"artifact":"2","reason":"it holds"},"after":[1],"gate":true}'
nabokov plan run PLN-000001
nabokov plan approve PLN-000001 --step 2
nabokov plan run PLN-000001
```

The author's feedback on what an AI tool suggested is kept with its
context. Accepting or declining an agent's proposal records it by itself.
See [the act model](../../docs/src/nabokov/actions.md#feedback-on-suggestions).

```sh
nabokov feedback give PRP-000001 modified --note "kept the idea, changed the kind"
nabokov feedback give PRP-000001 revoked --note "I changed my mind"
nabokov feedback list
```

## The canon and its decisions

`canon REF STATUS --reason TEXT` moves an artifact between the canon
statuses. Rejected material is kept and can be moved back to exploratory or
candidate. Only approved material can be superseded, and superseded is final,
except that the author can restore it to approved. A move that is not allowed
is refused with the reason (FR-CAN-003, FR-CAN-004).

`canon` lists the approved material, the book as it stands, and says how
many artifacts were superseded or rejected. It takes the same `--kind` and
`--tag` filters as `list` (use `list --canon STATUS` for any other status).
`canon history` lists every canon decision, oldest first: when, who (the
author or `agent:NAME`), which artifact, the move and the reason. A change an
agent asked for but may not make is listed too, marked `REFUSED` with why, so
you can see what agents proposed. `--artifact REF` keeps one artifact's
decisions. Both take `--json`; the web view has the same on the project's
Canon page (FR-CAN-006).

```sh
nabokov canon --kind scene_draft
nabokov canon history --artifact SCN-000001
```

## Comparing and restoring revisions

`diff REF [FROM [TO]]` shows what changed between two revisions as a
unified line diff, the same format `diff -u` prints, with a line first when
the title changed. With no numbers it compares the last two revisions;
`--context N` sets how many unchanged lines show around each change
(default 3), and `--json` gives each line as `same`, `removed` or `added`
with the counts. Texts over 20000 lines are not compared.

`revise REF --restore N` brings back revision N's title and text as a new
revision. History is never rewritten: after revision 3, restoring 1 makes
revision 4, and its `ArtifactRevised` event has `restored_from: 1`. Restoring
the current revision, or one with the same text and title as now, is
refused.

## Checking the event log

Every change is an event, and the tables are the current state those events
lead to. `doctor --replay` checks that this is still true: it plays the
events for captures, revisions, kinds, canon decisions, details, tags,
links, sources, imported conversations and their messages, source spans,
compositions and their items, entities and their names, relationships and
statements, and compares the result with the stored rows. A row changed behind
Nabokov's back shows up like this:

```text
FAIL  replay matches stored state: 1 differences: SCN-000001: title is "Changed by hand" but the events give "Tide"
```

Plain `doctor` stays fast and does not replay. Entity mentions are checked
by plain `doctor` against their last event.

`doctor` opens the database read-only, so a check never changes the file:
`doctor --db backup.db` leaves a backup exactly as it was, and a path with no
database is an error (exit 3), not a new empty database. `backup` and
`restore` check the backup the same way.

### Repeatable runs (the test clock)

Every id and time that Nabokov stores comes from one place,
`src/nabokov/ports.gleam`: the clock and the id generator. Normally they read
the system clock and make random version 7 UUIDs. For tests, set
`NABOKOV_TEST_CLOCK` to an RFC 3339 time. The clock then starts at that time
and moves one millisecond on every read, and each id is made from the clock
and a count. The same commands with the same start write the same ids,
times and events, byte for byte.

```sh
NABOKOV_TEST_CLOCK=2026-01-01T01:00:00Z nabokov add --kind idea --title Rain --content "It rained."
```

Give each command its own start, later than the one before: two commands
that start at the same time make the same ids. `tools/contracts/repeatable.sh`
runs the sample script twice this way and compares every table. Times that
are never stored, such as how long a call took or when a sign-in link runs
out, keep the system clock. Never set it on a real database.

## Web pages

`nabokov serve` shows the repository in a browser:

```sh
nabokov serve --db novel.db              # prints http://127.0.0.1:8080/?key=...
nabokov serve --db novel.db --port 0     # any free port; the first line says which
nabokov serve --db novel.db --read-only  # no page can change anything
```

The pages are the project list (with counts), a project's artifacts (search,
filters by kind, tag and canon, sorting by number, title or last change, and
a list or card view), and an artifact with its facts,
text, links, where it came from, the compositions that hold it, and its
revisions (each one can be opened to read its old text). Each project also has
a sources page; an imported conversation shows its messages, and an artifact's
"where it came from" links to the message it was taken from. A compositions
page lists them, and each one reads in order: a contents list, then each
item's text as the composition shows it (pinned revision or latest). The
context inspector builds the context package an agent would get for an
objective and some artifacts, and shows why each item is in it and what was
left out. Private artifacts are never included from the web pages. A Canon page
lists the approved artifacts and the history of canon decisions, a
Timeline page lists dated material by world and character, and the Codex
lists the entities by kind or name, each with its names, mentions,
relationships and statements. The Author model page lists the author's
preferences, intentions and constraints, removed ones apart with their
reason, and says whether AI tools may read private material.

Three pages change the repository: under each message of a conversation, a
form makes an artifact from the part you select (its "where it came from"
points to that message), arrows move the items of a composition, and the
Author model page adds, changes and removes items. They
need the key in the printed address; open that address once and the browser
keeps it. It listens on 127.0.0.1 only. There is no login for reading:
anyone on the same computer can read it while it runs. Stop it with Ctrl-C.
`--requests N` stops it after N requests, for scripts. See
[the web pages](../../docs/src/nabokov/web.md) for how the key works.

### Remote mode (sign-in by link)

To reach the pages from another device, put Nabokov behind a reverse proxy
that ends TLS (such as Caddy) and start it in remote mode:

```sh
nabokov serve --db novel.db --port 8080 \
  --public-url https://nabokov.example.org \
  --sign-in-to author@example.org --sender outbox
```

It still listens on 127.0.0.1 only and answers only requests that name the
public host. Every page needs a sign-in: `/sign-in` asks for an address
and always gives the same answer; an allowed address gets a link that works
once, for 15 minutes, and only through the "Sign in on this device" button
on the page it opens. A session lasts 7 days without use or 30 days in all,
and each form carries a key of its own session. `/sign-out` ends a session;
`nabokov web sessions` lists them (`--log` shows the sign-in log) and
`nabokov web sign-out --all` or `--session N` ends them from the command
line. Only hashes of links and sessions are stored.

For now the only sender is `outbox`, which writes each link to
`novel.db.outbox.txt` next to the database and sends nothing, so only
someone who can read that file can sign in. A real email sender waits on
the owner's choice. See [remote access](../../docs/src/design/remote-access.md).

## Exporting a project

`export DIR` writes the whole project to a new folder as plain files: each
artifact as Markdown with YAML front matter, and JSON Lines for every
revision, link, source, message, span, composition, entity and event, with a
`manifest.json` that holds a SHA-256 for every file. The folder can be read
without Nabokov; `docs/src/nabokov/export-format.md` (in the book: "The export format")
describes every file. `--exclude-private` leaves out private material. The
export never holds keys or settings, and it never replaces an existing
folder.

## Context packages

Before you ask a model to draft or review, `context build` gathers what it
needs for one task and nothing more (FR-CTX-001 to 007):

```sh
nabokov context build --objective "Write the scene after dusk" --from SCN-000002
```

It starts from the artifacts given with `--from` (repeat it), follows their
links for `--depth` steps (default 1, up to 5; 0 follows none), adds what
shares the tags given with `--tag`, or else the starting artifacts' own
tags, and always adds the author's constraints and principles. `--kind`
narrows what is found around the starting artifacts. It reads only what it
needs, never the whole project.

The order is fixed: what you asked for, then approved canon, decisions,
project rules, linked items (nearer first), then tagged ones; ties go to
higher importance, then the lower number. So the same request on the same
data gives the same package, byte for byte.

The package is Markdown (or `--json`, the same content) with twelve
sections: objective, project, approved canon, characters, relationships,
fragments, evidence, author constraints, decisions, open contradictions and
questions, source references, and what was left out. An empty section says
"none". Each item is marked `[canon]` (approved) or `[exploratory]` and says
why it is there.

It stays within `--max-tokens` (default 4000, from 200 to 200000), counting
four characters as one token. Items that do not fit are dropped from the
bottom and listed under "What was left out" with their size. Rejected and
superseded items are left out unless you asked for them by name. Private
items (autobiographical memories, or anything tagged `privacy:private`) are
left out, without their titles, unless you add `--include-private`. Read
the package before you send it to any outside model.
