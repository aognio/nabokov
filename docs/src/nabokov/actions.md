# The act model

The act model says what Nabokov can do (spec §18, FR-ACT-001). It is kept
apart from the world model, which says what is known (ANNE-P016). Each
action is defined as data in `libs/nabokov_core/src/nabokov_core/act.gleam`,
with:

- its inputs, as a JTD schema (RFC 8927);
- the artifact kinds it applies to (none listed means any kind);
- preconditions, expected effects and possible side effects;
- the capabilities it needs: reading or writing the repository, calling an
  AI model, reading the web;
- who may run it: the author or an agent, an agent only after the author
  approves, or the author only;
- a rough cost: local work, model tokens, or web requests and tokens;
- whether it can be undone: by restoring a revision, by another action (an
  unlink undoes a link), or nothing to undo because it only reads;
- how a result is checked;
- whether Nabokov can run it today, and how.

```sh
nabokov action list                       # the whole catalog
nabokov action list --status not_built    # available, partial or not_built
nabokov action list --dimension epistemic # epistemic, pragmatic or both
nabokov action show build_context         # one action in full
nabokov action show build_context --json  # the same as JSON
```

The JSON forms have contracts: `docs/src/contracts/cli/action_list.v1.jtd.json`
and `action_show.v1.jtd.json`. The table below is checked against the binary
by `apps/nabokov/examples/actions_doc.py`.

## Rules the catalog keeps

The core library's tests check these, so the catalog cannot drift from them:

- It has the 23 actions of spec §18.2, in the spec's order.
- Only the author promotes to canon or unlinks; an agent may not
  (FR-ACT-007, FR-CAN-002).
- Every action that spends the author's money (model tokens or web
  requests) needs the author's approval when an agent asks for it.
- An action that needs a model or the web is never shown as available:
  Nabokov has no AI provider yet (N11).
- An action that changes nothing is marked as having nothing to undo.

The authorizations are defaults. The project's autonomy level and its
revocable policies (N10.3) narrow or widen them for AI tools, but never
widen "author only"; see [agent autonomy](../design/autonomy.md).

## The catalog

| Action | What it does | Dimension | Who may run it | Today |
|---|---|---|---|---|
| `capture` | Record a new fragment as an artifact, with its kind, tags, dates and where it came from. | pragmatic | author or agent | available: nabokov add; MCP artifact_create; MCP capture_creative_contributions |
| `classify` | Give an artifact its kind when it is first captured. | epistemic | author or agent | available: nabokov add --kind; nabokov classify; MCP artifact_create |
| `annotate` | Add tags and details to an artifact without changing its text. | epistemic | author or agent | available: nabokov tag; nabokov set; MCP artifact_update |
| `extract` | Find the creative contributions in an imported conversation and hold each as a candidate, pointing at the exact part it came from, until the author keeps or discards it. | pragmatic | agent needs approval | partial: nabokov run start extract --model mock/mock-small; nabokov candidate keep; nabokov add --from; the web form under each message. Not yet: only the offline mock model exists until a real provider (N11.2) |
| `summarize` | Write a short summary of an artifact or a composition as a new artifact. | pragmatic | agent needs approval | partial: nabokov run start summarize --model mock/mock-small. Not yet: only the offline mock model exists until a real provider (N11.2); compositions are not summarized yet |
| `condense` | Write a shorter version of an artifact, keeping its substance. | pragmatic | agent needs approval | not built: Planned in N11 (an AI provider) |
| `expand` | Write a longer version of an artifact, adding detail or scene. | pragmatic | agent needs approval | not built: Planned in N11 (an AI provider) |
| `split` | Divide one artifact into several, each keeping a link to the original. | pragmatic | author or agent | partial: nabokov add; nabokov link … splits …. Not yet: one command that divides the text is not built (backlog) |
| `merge` | Combine several artifacts into one, keeping links to each. | pragmatic | author or agent | partial: nabokov add; nabokov link … combines …. Not yet: one command that combines the texts is not built (backlog) |
| `link` | Record a typed relationship between two artifacts, such as inspired_by or contradicts. | epistemic | author or agent | available: nabokov link; MCP artifact_link |
| `unlink` | Remove a link between two artifacts. The event log keeps it. | epistemic | author only | available: nabokov unlink |
| `compare` | Show what differs between two texts. | epistemic | author or agent | partial: nabokov diff. Not yet: comparing two different artifacts is not built (backlog) |
| `research` | Look for sources on a question and record what was found as research notes. | epistemic | agent needs approval | not built: Planned in N11 (an AI provider) and a web reader |
| `verify` | Check a claim, such as a date, against sources and record the result. | epistemic | agent needs approval | not built: Planned in N11 (an AI provider) and a web reader |
| `contradict` | Record that one artifact contradicts another. | epistemic | author or agent | available: nabokov link … contradicts …; MCP artifact_link |
| `reclassify` | Change the kind of an artifact that already has one. | epistemic | author or agent | available: nabokov classify; MCP artifact_update |
| `generate_variant` | Write another version of an artifact, such as a dialogue told differently. | pragmatic | agent needs approval | not built: Planned in N11 (an AI provider) |
| `detect_inconsistency` | Find material that disagrees: dates, statements, canon. | epistemic | author or agent | partial: nabokov contradictions; MCP contradictions_list; nabokov doctor (integrity). Not yet: it finds contradictions between statements; contradictions inside artifact text need a model |
| `propose_composition` | Put artifacts in an order, as a scene, chapter or other composition. | pragmatic | author or agent | available: nabokov composition create; nabokov composition add; MCP composition_create; MCP composition_add_item |
| `build_context` | Gather what a writing task needs into a ranked package within a token budget. | epistemic | author or agent | available: nabokov context build; MCP context_build; the context inspector page |
| `suggest_connection` | Propose a link between two artifacts that are not yet linked. | epistemic | agent needs approval | partial: MCP action_propose (an AI client suggests it); the MCP prompt propose_connections; nabokov opportunity discover (fixed rules, no model); nabokov subscription add (new material is compared when it arrives). Not yet: suggestions from a model's reading of the text wait for a real AI provider (N11.2) |
| `request_approval` | Ask the author to decide something, such as making an artifact canon. | pragmatic | author or agent | available: nabokov canon REF candidate; MCP artifact_set_canon (candidate); nabokov action propose; MCP action_propose |
| `promote_to_canon` | Approve an artifact as canon. Only the author decides this. | pragmatic | author only | available: nabokov canon REF approved |

## Proposals and the inbox

An agent does not run an action it may not run alone. It proposes it
(FR-ACT-002): the action, the artifacts it would act on, why, what it
observed, the benefit, the cost and the risks. The proposal waits in the
author's inbox until the author accepts or declines it, with a reason for a
decline; whoever proposed it may withdraw it. Accepting runs nothing by
itself: a run carries it out (below).

```sh
nabokov action propose suggest_connection --target SCN-000003 --target NOT-000012 \
  --motivation "both name the late ferry" --as agent:helper
nabokov inbox                              # what waits for the author
nabokov proposal accept PRP-000001
nabokov proposal decline PRP-000002 --reason "the dates do not match"
nabokov proposal withdraw PRP-000003 --as agent:helper
```

Over MCP, `action_list` reads the catalog and `action_propose` makes a
proposal; there is no MCP tool to accept or decline, because only the
author decides. A proposal that names private material is refused unless the
author has allowed AI tools to read it (FR-AUT-005).

The inbox (FR-DEL-001) groups what is pending: suggestions, research
opportunities, inconsistencies and pending approvals, then the canon
candidates, the open [creative opportunities](#creative-opportunities) and
what was decided recently.

## Runs

A run (FR-ACT-005) carries out one catalog action, one step per input, and
keeps a record of each step: what it did or why it failed, and the tokens it
spent. Five local actions run this way today: `annotate` (tags), `link`,
`contradict`, `reclassify` and `promote_to_canon`. One action calls a model:
`summarize` (see [runs that call a model](#runs-that-call-a-model)).

```sh
nabokov run start annotate --input '{"artifact":"1","tags":["theme:sea"]}' \
  --input '{"artifact":"SCN-000002","tags":["place:dock"]}'
nabokov run start reclassify --input '{"artifact":"1","kind":"scene_draft"}' \
  --proposal PRP-000001 --as agent:helper
nabokov run start link --input '{"from":"1","type":"references","to":"2"}' --hold
nabokov run resume RUN-000003
nabokov run cancel RUN-000003 --reason "not now"
nabokov run list --status stopped
nabokov run get RUN-000001
```

- Every input is checked against the action's input schema (the same JTD
  schema `action show` prints), and every artifact is found, before any
  step runs.
- Limits: `--max-steps` (1 to 100, default one per input), `--max-seconds`
  (1 to 3600, default 60, counted from when the run starts running) and
  `--max-tokens` (default 0, since these actions are local). A limit stops
  the run between steps; its status is then `stopped`, with the reason.
- A step that fails ends the run as `failed`; the steps before it stay done
  and are listed. A run is not undone as a whole.
- `--hold` plans the run and leaves it `waiting` until `run resume`. The
  author, or whoever started it, may cancel a run that has not finished.
- An agent runs only what its project's autonomy level lets it: what any
  actor may run, what a policy covers, or an accepted proposal named with
  `--proposal`, and then only on the proposal's own targets. At the advisory
  level an agent runs nothing.

### Runs that call a model

`summarize` (FR-AI-001, FR-AI-002) asks a model for two or three sentences
about one artifact and keeps them as a new research note, tagged
`origin:model`, unverified, with a `derived_from` link to the original. Such
a run names its model as `provider/model` and needs a token budget:

```sh
nabokov models
nabokov run start summarize --input '{"artifact":"SCN-000001"}' \
  --model mock/mock-small --max-tokens 2000
```

- `nabokov models` lists the models this build knows, with their prices.
  Today that is only the offline mock (`mock/mock-small` and
  `mock/mock-large`): it answers from the text it is given, on this
  computer, sends nothing out and needs no key. A real provider is N11.2.
- Before each call the run works out the most the call could spend (the
  input estimated at four bytes a token, plus the output asked for). If that
  is more than the budget left, the run stops before the call, with the
  reason. The tokens the model reports are recorded on the step and the run.
- A local action takes no `--model`; a model action without one, or without
  a budget, is a usage error.
- A policy for an agent can bound the provider and the tokens a run may
  spend (`policy grant summarize --provider mock --max-tokens 1000`).
- A model that is not on this computer is not sent private material unless
  the author allowed agents to read it (FR-AUT-005). The mock is local.
- How the provider interface works is on [AI providers](../design/providers.md).

### Extraction into candidates

`extract` (FR-AI-005) asks a model to find the creative contributions in one
imported conversation: characters, scenes, ideas, constraints and the like.
Nothing it finds goes into the project by itself. Each find is held as a
candidate (`CND-000001`) until the author keeps or discards it:

```sh
nabokov run start extract --input '{"source":"SRC-000001"}' \
  --model mock/mock-small --max-tokens 9000
nabokov candidate list --status pending
nabokov candidate keep CND-000001 --kind idea --title "Reading aloud"
nabokov candidate discard CND-000002 --reason "already kept"
```

- The model must quote the message it took each candidate from. A quote
  that is not exactly in that message, an unknown kind or a missing title is
  left out, and the run's step says how many were left out and why.
- Keeping a candidate makes an unverified artifact whose text is the quote,
  with a span pointing at the exact characters in the message. `--kind` and
  `--title` change what the model suggested.
- Only the author keeps or discards. Discarding needs a reason, which is
  kept on the candidate.
- `candidate list` takes `--status` (pending, kept or discarded) and
  `--from SRC-000001`. Doctor checks candidates against their events, replay
  rebuilds them, and export writes `candidates.jsonl`.
- The offline mock finds nothing on its own. For tests and demos it can be
  given scripted replies, as described on
  [AI providers](../design/providers.md#scripted-mock-replies).

### Creative opportunities

`opportunity discover` (FR-DEL-002, FR-DEL-003) looks for pairs of
artifacts that are not linked yet but share something, with fixed rules and
no model:

- the same entity mentioned in both (counts 2);
- the same source, through spans (counts 2);
- the same `theme:` tag (counts 1);
- dates of the same kind, historical or fictional, that overlap (counts 1).

A pair needs a score of 2 or more, so a theme alone is not enough, but a
theme and a date are. Each pair is recorded as an open opportunity
(`OPP-000001`) with why it was found, what it might give the work, why it
may be wrong, and a next step in words. Nothing is linked for the author.

```sh
nabokov opportunity discover
nabokov opportunity get OPP-000001
nabokov opportunity accept OPP-000001 --note "a pair for chapter 3"
nabokov opportunity dismiss OPP-000002 --reason "a coincidence"
```

- A pair is found only once, so a dismissed pair does not come back.
  Linked pairs, rejected and superseded canon are left out.
- A theme, entity or source shared by more than 25 artifacts is too common
  to say anything; discover names it and leaves it out. At most 50 pairs
  are recorded per run, best first; run it again for the rest.
- An AI client may run discover unless the project is manual, and it does
  not see private material unless the author allows it. Only the author
  accepts or dismisses; dismissing needs a reason.
- Open opportunities wait in the inbox. `opportunity list` takes
  `--status` (open, accepted or dismissed) and `--about ART`. Doctor checks
  them against their events, replay rebuilds them, and export writes
  `opportunities.jsonl` (a pair with private material is left out of a
  public export).

### Subscriptions

A subscription (FR-DEL-004) lets an earlier piece watch for new material.
The author declares that an artifact watches some of its own `theme:` tags
or the entities it mentions (all of them when `--watch` is left out). From
then on, each new or changed piece that carries a watched thing is compared
with the watching artifact as soon as it arrives, by the same fixed rules
as discover, and a match is recorded as an opportunity. The subscription
itself counts as one more basis (`watched`, weight 1), so a single shared
theme is enough.

```sh
nabokov subscription add HYP-000001 --reason "follow the exile idea"
nabokov add --kind research_note --title "Port records" --content "..." --tag theme:exile
#   ...
#   found OPP-000001: HYP-000001 + NOT-000003 (SUB-000001 watches theme:exile for HYP-000001)
nabokov subscription cancel SUB-000001 --reason "the idea is settled"
```

- Nothing runs per artifact. One shared runtime keeps its place in the event
  log and, after `add`, `tag`, `span add` and `entity mention`, compares
  only what arrived since. `subscription check` runs it by hand, for
  material that came another way (a revision, an import, an AI client).
- Material older than the subscription is left alone; run `opportunity
  discover` for that. A pair already found is not found again.
- Only the author declares or cancels a subscription, because it decides
  what the program looks at on its own. Cancelling needs a reason, and the
  opportunities it found stay.
- `subscription list` takes `--status` (active or cancelled) and
  `--about ART`. Doctor checks subscriptions against their events, replay
  rebuilds them, and export writes `subscriptions.jsonl` (the subscription
  of a private artifact is left out of a public export).

## Plans

A plan (FR-ACT-006) is a list of up to 20 steps, each a run of one
runnable action. A step can wait for earlier steps (`after`) and can have a
gate: the plan stops before that step until the author approves it.

```sh
nabokov plan create --title "Tag the dock, then make it canon" \
  --step '{"action":"annotate","input":{"artifact":"2","tags":["place:dock"]}}' \
  --step '{"action":"promote_to_canon","input":{"artifact":"2","reason":"it holds"},"after":[1],"gate":true}'
nabokov plan run PLN-000001        # runs step 1, then waits at step 2
nabokov plan approve PLN-000001 --step 2
nabokov plan run PLN-000001        # runs step 2; the plan succeeds
nabokov plan cancel PLN-000002 --reason "not now"
nabokov plan list --status waiting
nabokov plan get PLN-000001
```

- Writing a plan runs nothing. Every step's inputs are checked against its
  action's schema, and every artifact is found, when the plan is written.
  A step may depend only on earlier steps.
- `plan run` runs the pending steps in order, each as a normal run, and
  stops at the first gate that is not approved (the plan is then
  `waiting`). Running it again does not pass the gate.
- Only the author approves a gate. Approving runs nothing; the next `plan
  run` does, and that step's run names the plan in `authorized_by`.
- A step whose dependency did not succeed is skipped, with the reason; the
  other steps still run. A plan with a failed step ends as `failed`.
- An agent writes plans only at a level that lets it act. A step the agent
  may not run alone gets a gate when the plan is written, so the author
  sees it before it runs. An agent runs only its own plans.
- The author, or whoever wrote the plan, may cancel it with a reason; its
  pending steps are skipped.
- Each change is an event (`PlanCreated`, `PlanWaiting`,
  `PlanGateApproved`, `PlanStepFinished`, `PlanFinished`), so `doctor
  --replay` rebuilds the plans and finds an approval written behind its
  back.

## Feedback on suggestions

Feedback (FR-AUT-004) records what the author made of something an AI tool
suggested, so the tool, or the author later, can see what worked. Each
piece keeps the suggestion's context: its targets, and its motivation or
what authorized the run.

```sh
nabokov proposal accept PRP-000001 --reason "yes"     # feedback: accepted
nabokov proposal decline PRP-000002 --reason "no"     # feedback: rejected
nabokov feedback give PRP-000001 modified --note "kept the idea, changed the kind"
nabokov feedback give RUN-000001 corrected --note "the title was wrong"
nabokov feedback give PRP-000001 revoked --note "I changed my mind"
nabokov feedback list --kind revoked
nabokov feedback list --about PRP-000001
nabokov feedback get FBK-000003
```

- Accepting or declining an agent's proposal records `accepted` or
  `rejected` feedback by itself, with the reason as its note. The decision
  is the feedback, so `feedback give` does not take those two kinds.
- `modified`, `corrected` and `revoked` need a note. `modified` and
  `revoked` are for an accepted proposal; `corrected` is for an accepted
  proposal or a finished run.
- `revoked` is given once. A revoked proposal authorizes no further run;
  runs already done stay as they were.
- Only the author gives feedback, and only on what an AI tool suggested,
  not on the author's own proposals or runs.
- Each piece is a `FeedbackRecorded` event, so `doctor --replay` rebuilds
  it. Feedback is on the command line only; there is no MCP tool for it.

## Not built yet

- Model runs with a real provider (N11.2), and the other actions that call
  a model: `condense`, `expand`, `research`, `verify`, `generate_variant`.
- Runs and plans over MCP. Today an AI tool proposes and the author, or a
  run or plan started from the command line, carries it out.
