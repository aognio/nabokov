# The MCP server

`nabokov mcp` lets an AI client (Claude Desktop, Claude Code, any client of
the [Model Context Protocol](https://modelcontextprotocol.io)) work with a
Nabokov database. It speaks JSON-RPC 2.0 over stdio: one JSON message per
line on stdin, one reply per line on stdout. Logs go to stderr.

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

## Tools

Each one goes through the same operations as the command line, and every
change is recorded as the client, an agent: the events show
`agent:<client name>`.

| Tool | Arguments | Gives back |
|---|---|---|
| `project_list` | none | `projects`: name, id, created_at |
| `project_get` | `project` | the project and how many artifacts it holds |
| `project_create` | `name` | the new project |
| `artifact_create` | `project`, `kind`, `title`, `content`; optional `epistemic`, `tags` (`dimension:value`) | the artifact, and `same_text_in`: aliases that already hold the same text |
| `artifact_get` | `project`, `reference` (alias like `IDE-000001`, number or id) | the artifact with its text, tags, dates and details |
| `artifact_search` | `project`; optional `query`, `kind`, `tags` | `artifacts`; with `query`, each has a `snippet` |
| `artifact_update` | `project`, `reference`; at least one of `title`, `content`, `kind`, `add_tags`, `remove_tags` | the artifact as saved. A new title or text is a new revision. All changes are saved in one transaction, or none if the core refuses one. |
| `artifact_link` | `project`, `from`, `type`, `to`; optional `note`, `epistemic` | the link, with `from` and `to` as aliases. A link to itself, or the same open link twice, is refused. |
| `artifact_get_related` | `project`, `reference`; optional `type`, `depth` (1 to 5, default 1) | `links`: the open links, each with `direction` (`in`/`out`) and `other`; `related`: artifacts within `depth` links, each with `distance` |
| `artifact_get_history` | `project`, `reference` | `revisions`, oldest first: number, title, text, hash, who and when |
| `source_create` | `project`, `title`, `type`; optional `author`, `date`, `url`, `notes` | the source, such as `SRC-000001`. Fields not given stay empty. |
| `source_get` | `project`, `reference` (`SRC-000001`, number or id) | the source |
| `capture_creative_contributions` | `project`, `items` (1 to 50): each has `kind`, `title`, `content`; optional `epistemic`, `tags`, `dates` (`historical:2017`, `fictional:~1999`), `links` (`type`, `to`: `#2` for another item or a saved alias, optional `note`, `epistemic`) | `aliases` in item order, `artifacts`, and the number of `links`. All items are saved in one transaction, or none: the error names the item (`item 3: ...`), and a refused batch uses no numbers. A field it does not know, such as `source_span`, is refused rather than dropped. |

Agents cannot set an artifact's canon status through `artifact_create`: it
starts as `not_applicable`. Canon changes come later, with the permission
checks of N4.6.

Conversation import and context building (FR-MCP-002) wait for the
conversation and context work of N5.

## Errors

| Code | When |
|---|---|
| -32700 | The line is not JSON (the reply has `id: null`). |
| -32600 | Not a JSON-RPC request (no method, an id that is not a string or number, a batch array). |
| -32601 | Unknown method. |
| -32602 | Unknown tool, missing or wrong arguments (a missing title, an unknown kind, a tag without a colon). |

A tool that runs and is refused (for example, a project that does not
exist) is not a protocol error: the reply is a normal result with `isError: true`,
so the AI can read the message and try again.

## How it is built

- `libs/mcp_protocol` is the protocol without a transport: it takes a line
  and the session and returns the new session and the reply line, if any.
  It has its own tests and knows nothing of Nabokov.
- `apps/nabokov/src/nabokov/mcp.gleam` reads stdin, prints replies and
  runs tools by name. Glust cannot keep functions in a list yet, so the
  server describes its tools as data and the app dispatches by name.

## Checks

`apps/nabokov/examples/check.sh` sends raw JSON-RPC lines and checks the
replies. It then runs `examples/mcp_check.py`, which drives the server with
the official MCP Python SDK (a real client) when that package is installed,
and prints `skip` when it is not.
