# The Saffron Table: the demo project

A small made-up project that shows what Nabokov is for. A fictional author
asks whether two tech executives and a food journalist could have shared a
private dinner in Lisbon in November 2017, and writes the novel around the
question.

Every person, company, restaurant, event and source here is invented. None
of it comes from a real manuscript or a real life (FR-DEMO-003).

Load it into a new database with one command:

```sh
bash apps/nabokov/examples/demo/load.sh saffron.db
nabokov --db saffron.db --project "The Saffron Table" list
```

A second path argument names the `nabokov` program if it is not on `PATH`.
Loading into a database that already has the project stops with an error.

## What is in it

- 4 sources: a conference programme, a restaurant column and a radio
  interview (all invented, inside the story world), and the author's
  brainstorm with an assistant (`brainstorm.md`, imported as a conversation).
- 19 artifacts: research notes, a historical and a narrative hypothesis,
  characters, a preference, two dialogue variants, a philosophical note, two
  open questions, a rule and a constraint, three scene drafts (one revised
  twice, one rejected, one set in 2023 that refers to the dinner) and one
  approved decision.
- Links between them, some marked hypothetical or contested, and spans that
  say which source or message each note came from.
- Chapter 3 as a composition, with the main scene pinned to its last
  revision.

## Evidence and invention

Each artifact has an epistemic status (FR-DEMO-002):

- `supported`: only research notes, and each one cites an invented source.
- `hypothetical`: the guesses about who sat at the table.
- `fictionally_established`: what the novel decides about its people.
- `author_confirmed`: the author's own rules and decisions.
- `unverified`: the open questions.

`check_demo.py` checks this, and that every kind of material above is
present. The end-to-end check (`examples/check.sh`) runs it.
