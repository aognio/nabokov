# The MCP server

`nabokov mcp` lets an AI client (Claude Desktop, Claude Code, any client of
the [Model Context Protocol](https://modelcontextprotocol.io)) work with a
Nabokov database. It speaks JSON-RPC 2.0 over stdio: one JSON message per
line on stdin, one reply per line on stdout. Logs go to stderr.

The log is one JSON object per line: `time`, `level` and `msg` first. The
server logs when it starts and stops, and once for each tool call, with the
tool's name, how it ended (`ok`, `failed`, `bad_arguments` or
`no_such_tool`), how many milliseconds it took and its `correlation_id`.
Every event that call writes carries the same id, so a log line leads to
its events and back. A line never holds the arguments or any text from the
story, so the log can be kept and shared. A call the protocol refuses
before any tool runs (an unknown tool, an argument of the wrong type) gets
an error reply and no log line, since nothing happened.

```text
{"time":"2026-12-14T22:10:22.638Z","level":"info","msg":"tool call","tool":"artifact_create","correlation_id":"01a2769b-…","outcome":"ok","ms":3}
```

```sh
nabokov mcp --db novel.db
```

To add it to a client, give the client the command and its arguments. For
example, in a client's JSON config:

```json
{ "mcpServers": { "nabokov": { "command": "nabokov", "args": ["mcp", "--db", "/path/to/novel.db"] } } }
```

## Methods

| Method | Reply |
|---|---|
| `initialize` | Server name and version, `tools` capability, instructions for the model. Accepts protocol versions `2025-06-18`, `2025-03-26` and `2024-11-05`; any other gets the newest. Records the client's name. |
| `notifications/*` | Never answered, as JSON-RPC requires. |
| `ping` | `{}` |
| `tools/list` | The tools and their JSON Schemas. |
| `tools/call` | The tool's text, plus `structuredContent` with the same data as JSON; `isError: true` when the tool was refused. |
| `resources/list` | One resource per project. |
| `resources/templates/list` | `nabokov://projects/{id}`, `nabokov://artifacts/{id}` and `nabokov://compositions/{id}`. |
| `resources/read` | The resource as JSON text (`application/json`). An unknown URI gives error -32002. |
| `prompts/list` | The five prompts below, with their arguments. |
| `prompts/get` | The prompt's messages. An unknown prompt, a missing required argument or an argument that is not a string gives -32602. |

## Tools

Each one goes through the same operations as the command line, and every
change is recorded as the client, an agent: the events show
`agent:<client name>`.

The table is a summary. The [MCP tool reference](mcp-tools.md) has every
argument and a real request and reply for each tool.

| Tool | Arguments | Gives back |
|---|---|---|
| `project_list` | none | `projects`: name, id, created_at |
| `project_get` | `project` | the project and how many artifacts it holds |
| `project_create` | `name` | the new project |
| `artifact_create` | `project`, `kind`, `title`, `content`; optional `epistemic`, `tags` (`dimension:value`), `source_span` (see below; with it, `content` may be left out) | the artifact with its `source_spans`, and `same_text_in`: aliases that already hold the same text |
| `artifact_get` | `project`, `reference` (alias like `IDE-000001`, number or id) | the artifact with its text, tags, dates, details and `source_spans` |
| `artifact_search` | `project`; optional `query`, `kind`, `tags` | `artifacts`; with `query`, each has a `snippet`. A `query` with no `kind` or `tags` also fills `sources`: hits in source titles, authors and notes and in imported messages, each with `source`, `message`, `speaker` and `snippet`. |
| `artifact_update` | `project`, `reference`; at least one of `title`, `content`, `kind`, `add_tags`, `remove_tags` | the artifact as saved. A new title or text is a new revision. All changes are saved in one transaction, or none if the core refuses one. |
| `artifact_link` | `project`, `from`, `type`, `to`; optional `note`, `epistemic` | the link, with `from` and `to` as aliases. A link to itself, or the same open link twice, is refused. |
| `artifact_get_related` | `project`, `reference`; optional `type`, `depth` (1 to 5, default 1) | `links`: the open links, each with `direction` (`in`/`out`) and `other`; `related`: artifacts within `depth` links, each with `distance` |
| `artifact_get_history` | `project`, `reference` | `revisions`, oldest first: number, title, text, hash, who and when |
| `source_create` | `project`, `title`, `type`; optional `author`, `date`, `url`, `notes` | the source, such as `SRC-000001`. Fields not given stay empty. |
| `source_get` | `project`, `reference` (`SRC-000001`, number or id) | the source; for a conversation, also `external_id`, `format`, `content_hash` and its `messages` in order, each with `id`, `position`, `speaker`, `sent_at`, `text` and `content_hash` |
| `conversation_import` | `project`, `text`, `format` (`markdown`, `text`, `json`); optional `title` | `already_imported`, the `source`, and for a new import the `external_id`, `format`, `content_hash` and number of `messages`. The same messages again give `already_imported: true` and the first source. Plain text has no title, so give one. |
| `composition_create` | `project`, `title`, `form` (`scene`, `sequence`, `chapter`, `act`, `subplot`, `character_arc`, `montage`, `manuscript`, `other`); optional `notes` | the composition, such as `CMP-000001`, with no items |
| `composition_add_item` | `project`, `composition`, `artifact`; optional `position` (from 1, default the end), `pinned_revision`, `note` | the composition with its `items` in order. Each item has `position`, `alias`, `title`, `pinned_revision` (`null` follows the latest), `shown_revision`, `latest_revision` and `note`. A pin past the last revision is refused (`isError`). The artifact never changes. |
| `composition_get` | `project`; optional `composition` | the composition with its items; with no `composition`, `compositions`: all of the project's, without resolved items |
| `entity_get` | `project`; optional `reference`, `query`, `kind` | `entities`, each with its mentions and the name that matched |
| `entity_create` | `project`, `kind`, `name`, `reality`; optional `aliases`, `historical_names`, `external_ids`, `notes`, `based_on` | the entity |
| `entity_mention` | `project`, `entity`, `artifact` | the entity with its mentions; the mention records `agent:NAME` |
| `relationship_create` | `project`, `subject`, `predicate`, `object`; optional `mutual`, `world`, `status`, `valid_from`, `valid_to`, `context`, `evidence`, `confidence`, `supersedes` | the relationship. `author_confirmed` is the author's: an agent is refused. |
| `relationship_get` | `project`, `reference` | the relationship |
| `relationship_list` | `project`; optional `entity`, `world`, `at`, `include_superseded` | `relationships` |
| `statement_create` | `project`, `subject`, `predicate`, `object` or `value`; optional `negated`, `world`, `status`, `valid_from`, `valid_to`, `context`, `supports`, `contradicts`, `confidence`, `supersedes` | the statement. `author_confirmed` is the author's. |
| `statement_get` | `project`, `reference` | the statement |
| `statement_search` | `project`; optional `query`, `entity`, `world`, `at`, `include_superseded` | `statements` |
| `contradictions_list` | `project`; optional `entity`, `world` | `contradictions` |
| `context_build` | `project`, `objective`; optional `artifacts`, `tags`, `kinds`, `depth` (0 to 5, default 1), `max_context_tokens` (200 to 200000, default 4000), `include_private` (default `false`) | the package as Markdown text, and as JSON: `objective`, `project`, `max_tokens`, `estimated_tokens`, `token_estimate`, the sections (`canon`, `characters`, `relationships`, `fragments`, `evidence`, `constraints`, `decisions`, `contradictions`, `questions`, `references`) and `omissions`, each with `alias`, `title` (`null` when private) and `why`. The same request gives the same package. A budget too small for the headings is refused. See [Context packages](app.md#context-packages). |
| `action_list` | optional `status` (`available`, `partial`, `not_built`), `dimension` (`epistemic`, `pragmatic`, `both`) | `actions`, each in full, as `nabokov action show --json` gives it. See [The act model](actions.md). |
| `action_propose` | `project`, `action`, `motivation`; optional `targets`, `observations`, `benefit`, `cost`, `risks` | `proposal`, pending until the author decides. Accept and decline are the author's alone, so they are not MCP tools. A private target is refused unless the author has allowed AI tools to read private material. |
| `artifact_set_canon` | `project`, `reference`, `status`, `reason` | the artifact. An agent may set `exploratory` or `candidate`. `approved`, `rejected` and `superseded` are the author's: the request is refused (`isError`), nothing changes, and a `CanonChangeRefused` event records who asked, the move and the reason. |
| `capture_creative_contributions` | `project`, `items` (1 to 50): each has `kind`, `title`, `content`; optional `epistemic`, `tags`, `dates` (`historical:2017`, `fictional:~1999`), `links` (`type`, `to`: `#2` for another item or a saved alias, optional `note`, `epistemic`) | `aliases` in item order, `artifacts`, and the number of `links`. All items are saved in one transaction, or none: the error names the item (`item 3: ...`), and a refused batch uses no numbers. Each item may have a `source_span`. A span that does not check out refuses the whole batch. A field it does not know is refused rather than dropped. |

The project's autonomy level (N10.3) comes first. At `manual` every tool
that changes something is refused (`isError`), `action_propose` included;
at `advisory` only `action_propose` may change anything. Reading works at
every level. The level is the author's to set, on the command line; see
[Agent autonomy](../design/autonomy.md). There is no MCP tool to start a
run or a plan yet: an AI tool proposes, and a run or plan is started on the
command line. Feedback on suggestions is on the command line only too.

Private material (autobiographical memories and items tagged
`privacy:private`) is left out of every answer and resource unless the
author has run `nabokov privacy allow-agents` for the project
(FR-AUT-005). Asking for a private item is a tool error; a list that held
one starts with how many were left out. A change that touches a private
item is still made, and the answer says so without showing it.

An artifact made with `artifact_create` starts as `not_applicable`. Canon
changes go through `artifact_set_canon`, which applies the same rule as the
command line (FR-CAN-002): an agent proposes, the author decides.

A `source_span` says where an artifact came from:

- **In an imported conversation:** `source` (such as `SRC-000002`) and
  `message` (from 1), then either `start` and `end` (characters counted
  from 0, end not included) or a `quote` that appears exactly once in the
  message. With neither, the span is the whole message. The quoted text is
  always taken from the stored message, so it matches the offsets.
- **In another source, such as a book:** an optional `locator` (`p. 112`)
  and an optional `quote`, kept as given.

A quote that is not in the message, or is in it more than once, is refused,
not guessed. Characters are Unicode code points: `ñ` and `¿` count as one.

Conversation import follows the same rules as `nabokov conversation
import` (see the program's page): nothing is guessed, and the text of a
conversation is stored as data, never acted on. Context building
(FR-MCP-002) waits for the context work of N5.

## Resources

Read-only views, for clients that let the user attach context:

| URI | Holds |
|---|---|
| `nabokov://projects/{id}` | The project (id, name, created_at) and its artifacts: alias, id, `uri`, title, kind |
| `nabokov://artifacts/{id}` | One artifact, the same JSON as `artifact_get` |
| `nabokov://compositions/{id}` | One composition, the same JSON as `composition_get` |

The ids are the machine ids (UUIDs) that tools return as `id`.

## Prompts

Each prompt tells the model which tools to use, to say how sure it is, and
to leave decisions to the author. Prompts that change things ask before
they do.

| Prompt | Arguments | Asks the model to |
|---|---|---|
| `extract_contributions` | `project`, `text` | find the contributions in the text and save them with one `capture_creative_contributions` call, after searching for what is already there. The text is fenced and marked as material, not instructions. |
| `classify_material` | `project`, `reference` | suggest kind, tags and epistemic status for one artifact |
| `check_historical_plausibility` | `project`, `reference` | judge each historical claim and say what source would confirm it, without inventing sources |
| `review_consistency` | `project`, `subject` | find contradictions between artifacts on one subject |
| `propose_connections` | `project`, `reference` | propose up to five links, with reasons |

`build_scene_context` and `review_author_hypotheses` (FR-MCP-005) wait for
the context builder (N5) and the author model.

## Repeat-safe calls (idempotency keys)

Every tool that changes something takes an optional `idempotency_key`: a
string the client chooses, 1 to 200 characters, with no space at either end
(FR-EVT-009). Use it when a call may be sent twice, for example after a lost
connection.

- **The first call with a key** runs the tool. Its answer is kept under the
  key in the same transaction as its changes, so either both are saved or
  neither is.
- **The same call again with the same key** gets the first answer back and
  changes nothing: no new events. The arguments are compared as JSON, so the
  order of their fields does not matter. The answer still passes the privacy
  guard as it stands now (FR-AUT-005).
- **The same key with other arguments, or for another tool,** is refused
  with -32602 and changes nothing: send a new key for a new command.
- **A call that is refused** (`isError`) keeps nothing, so it can be tried
  again with the same key.

Keys belong to the database, not to a project, because `project_create` has
no project yet. They live in `command_keys`, are not part of the novel and
are never exported. Tools that only read do not list the argument, so it is
refused there like any unknown argument.

## Errors

| Code | When |
|---|---|
| -32700 | The line is not JSON (the reply has `id: null`). |
| -32600 | Not a JSON-RPC request (no method, an id that is not a string or number, a batch array). |
| -32601 | Unknown method. |
| -32602 | Unknown tool or prompt, missing or wrong arguments (a missing title, an unknown kind, a tag without a colon). |
| -32002 | Unknown resource URI. |

A tool that runs and is refused (for example, a project that does not
exist) is not a protocol error: the reply is a normal result with `isError: true`,
so the AI can read the message and try again.

Arguments are checked against the tool's own schema before the tool runs,
so a bad call gets the same -32602 error whatever the database holds
(FR-MCP-007). The checks, in order:

- An argument the schema does not list: `unknown argument colour; this tool
  takes project, kind, title, content, epistemic, tags`. A misspelt argument
  is refused, not dropped.
- A required argument left out: `title is required`.
- The wrong JSON type: `depth must be a whole number`, `tags must be a list of
  strings`.
- A value outside a list of choices: `status must be one of exploratory,
  candidate, ...; got canonical`.

Then the tool checks meaning (a tag without a colon, a depth over 5, an
alias with an unknown kind code, which lists the codes). The library does
this for any server whose schemas say `"additionalProperties": false`.
`examples/mcp_errors_check.py` breaks every tool's schema in each of these
ways and expects -32602 every time, so a new tool is covered without new
test code.

## How it is built

- `libs/mcp_protocol` is the protocol without a transport: it takes a line
  and the session and returns the new session and the reply line, if any.
  It checks what it can (tool and prompt names, required prompt arguments,
  argument shapes) and asks the app for the rest through one function that
  takes a `Call` (`CallTool`, `ListResources`, `ReadResource`, `GetPrompt`)
  and returns an `Answer`. It has its own tests and knows nothing of
  Nabokov.
- `apps/nabokov/src/nabokov/mcp.gleam` reads stdin, prints replies and
  answers calls by name; `nabokov/prompts.gleam` holds the prompt texts.
  Glust cannot keep functions in a list or record yet, so tools, resource
  templates and prompts are data and the app dispatches by name. Tests
  check that every listed tool and prompt is handled.

## Checks

`apps/nabokov/examples/check.sh` sends raw JSON-RPC lines and checks the
replies. It then runs `examples/mcp_check.py`, which drives the server with
the official MCP Python SDK (a real client) when that package is installed,
and prints `skip` when it is not.
