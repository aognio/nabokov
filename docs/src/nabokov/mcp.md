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

## What works today (N4.1)

| Method | Reply |
|---|---|
| `initialize` | Server name and version, `tools` capability, instructions. Accepts protocol versions `2025-06-18`, `2025-03-26` and `2024-11-05`; any other gets the newest. |
| `notifications/*` | Never answered, as JSON-RPC requires. |
| `ping` | `{}` |
| `tools/list` | The tools and their JSON Schemas. |
| `tools/call` | The tool's text result, or `isError: true` when the tool failed. |

There is one tool so far, `echo`, which returns its `text` argument. It
proves the round trip. The project and fragment tools come in N4.2.

## Errors

| Code | When |
|---|---|
| -32700 | The line is not JSON (the reply has `id: null`). |
| -32600 | Not a JSON-RPC request (no method, an id that is not a string or number, a batch array). |
| -32601 | Unknown method. |
| -32602 | Unknown tool, missing or wrong arguments. |

A tool that runs and fails (for example, a fragment that does not exist)
is not a protocol error: the reply is a normal result with `isError: true`,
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
