# Agent autonomy

Status: partly built. The four levels of the spec (§19) and scoped,
revocable policies are built (N10.3), and so are runs: execution records
with step, time and token limits and cancel (N10.4).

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

## Levels and policies (N10.3)

Each project has one level. A new project starts at **approval**, which
keeps the fixed rules above. Only the author changes it, with a reason:

```
nabokov autonomy                         # the level and the policies
nabokov autonomy set advisory --reason "drafting alone this week"
nabokov autonomy check summarize --target SCN-000002 --as agent:helper
```

| Level | An AI tool (over MCP) may |
|---|---|
| `manual` | read; it may not change anything or propose anything |
| `advisory` | read and propose (`action_propose`); every other change is refused |
| `approval` | the rules above: cheap, local, undoable actions; anything else waits for the author to accept a proposal |
| `delegated` | as approval, and also run what an active policy covers |

The author's own commands are never limited by the level: levels limit only
AI tools. An action marked "author only" in the catalog, such as
`promote_to_canon`, stays the author's at every level, and no policy can
cover it (FR-ACT-007).

A **policy** lets AI tools run one catalog action at the delegated level,
within explicit bounds, and the author can revoke it at any time:

```
nabokov policy grant summarize --kind scene_draft --provider mock \
  --max-tokens 2000 --until 2027-01-31 --reason "drafts only"
nabokov policy list
nabokov policy revoke POL-000001 --reason "enough summaries"
```

The bounds are the spec's scopes: the project (a policy belongs to one),
the action, artifact kinds, one provider, a token budget per run, an end
date, whether private material is covered (not unless `--private`), and the
depth a run may chain (1 to 5). An action that spends model tokens needs a
budget. A policy that is revoked or past its date covers nothing, but stays
listed. `autonomy check` explains a verdict: when no policy covers a run, it
names each policy and why it falls short, and the agent should propose the
action instead.

Changing the level, granting and revoking are events
(`AutonomyLevelChanged`, `PolicyGranted`, `PolicyRevoked`), so they show in
`nabokov events`, go into the export (`policies.jsonl`), and `doctor
--replay` rebuilds the policies from the log and reports any row that was
widened behind its back.

## Runs (N10.4)

A run carries out one action, one step per input, and records each step.
The author may run any runnable action. An agent may run one only when
the level lets it: what any actor may run, what a policy covers (the run
then names the policy in `authorized_by`), or an accepted proposal named
with `--proposal`, and then only on that proposal's targets. At the
advisory level an agent runs nothing; at manual it cannot reach the tools
at all. Limits on steps, seconds and tokens stop a run between steps, and
the author or whoever started it can cancel it. Each change is an event
(`RunStarted`, `RunResumed`, `RunStepRecorded`, `RunFinished`), so `doctor
--replay` rebuilds the runs too. See [the act model](../nabokov/actions.md#runs).

## Plans (N10.5)

A plan is a list of runs with dependencies and approval gates. It stops
before a gated step until the author approves it, and approving runs
nothing: the next `plan run` does. When an agent writes a plan, a step it
may not run alone gets a gate at once, so the author sees it first. An
agent runs only its own plans, and only at a level that lets it act. See
[the act model](../nabokov/actions.md#plans).

## What is not built

- No per-agent settings: a level and its policies apply to every MCP client
  of the project alike.
- Only local actions run as runs. The actions that spend tokens
  (summarize, research and the like) wait for an AI provider; the runner
  already counts a token budget for them.
- Runs and plans start from the command line only, not over MCP.

These belong to the Act Model (spec §18) and milestone M5, epic N10 in the
backlog: action definitions, proposals, plans, the four levels with their
scopes, and execution records. The action definitions (N10.1), proposals
(N10.2), the levels with policies (N10.3), runs (N10.4) and plans (N10.5)
are built:
`nabokov action list` shows each action with who may run it, what it costs
and whether it runs today; see [the act model](../nabokov/actions.md).
