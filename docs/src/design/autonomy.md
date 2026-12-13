# Agent autonomy

Status: partly built. Nabokov has one fixed rule set today. The adjustable
autonomy levels of the spec (§19) are planned for milestone M5.

## The levels in the spec

| Level | Name | What the system may do |
|---|---|---|
| 0 | Manual | Act only on explicit commands |
| 1 | Advisory | Suggest, but not change creative material |
| 2 | Approval-based | Make plans and ask permission to carry them out |
| 3 | Delegated | Carry out given kinds of operations within explicit limits |

The spec asks that an authorization be scoped by project, action type,
artifact kind, provider, budget, time, data sensitivity and depth, and that
the author can take it back at any time. Changing canon needs the author's
explicit permission, and an agent must never silently turn its own guess
into an established fact.

## What is built

**Nabokov itself is at level 0.** It never acts on its own: it has no
background jobs, no schedule and no AI provider. It does exactly what a
command or an MCP call asks, and nothing more.

**An AI agent connected over MCP works under one fixed rule set.** The rules
are in the core library (`libs/nabokov_core`), so the command line, the MCP
server and any later interface apply the same ones.

| An agent may | An agent may not |
|---|---|
| Read every project, artifact, source and composition | Approve, reject or supersede canon (refused, and logged as a `CanonChangeRefused` event) |
| Capture artifacts, alone or in batches of up to 50 | Mark an artifact or a link `author_confirmed` (refused) |
| Revise, retitle, reclassify and tag artifacts | Run SQL or read files: there is no such tool |
| Link artifacts, register sources, import conversations | Delete or unlink: no MCP tool removes material |
| Create compositions and add items to them | |
| Propose canon: mark an artifact `exploratory` or `candidate` | |
| Build context packages (private items left out unless asked, and an agent may ask only if the author allowed it) | |

In the spec's terms, capturing and organizing material is delegated with a
fixed scope (like level 3), and canon is approval-based (like level 2): the
agent proposes, the author decides with `nabokov canon REF approved`.

**Every agent change can be seen and undone.** Each change is an event with
the actor `agent:<client name>`, and each new text is a new revision.
`nabokov events` and `nabokov history REF` show them; `nabokov revise REF
--restore N` brings back an earlier revision as a new one. No revision or
event is ever overwritten or deleted, so a bad change never loses the
author's work (ANNE-P023).

## What is not built

- No per-project or per-agent settings: every MCP client gets the same
  rules, and the author cannot narrow them (for example, read only) except
  by giving the agent a different database file.
- No way to revoke an agent: the rules apply to whatever client starts
  `nabokov mcp`.
- No budgets, time limits or depth limits.
- No plans that wait for approval. Single actions can be proposed and wait
  in the author's inbox (N10.2), but accepting one does not run it yet.

These belong to the Act Model (spec §18) and milestone M5, epic N10 in the
backlog: action definitions, proposals, plans, the four levels with their
scopes, and execution records. The action definitions are built (N10.1):
`nabokov action list` shows each action with who may run it, what it costs
and whether it runs today; see [the act model](../nabokov/actions.md).
