# Security model

Status: this page describes what is built today (R1: the command line and
the MCP server over stdio) and, at the end, what the spec asks for later.
Nothing on this page has been reviewed by a security specialist.

## What Nabokov protects

An author's unpublished work: fragments, drafts, research notes, imported
conversations and autobiographical material. The main risks are losing it,
changing it without a record, and showing private material to an AI model
or in an export by mistake.

## Where the trust boundary is

**The database file.** A project lives in one SQLite file on the author's
machine. Anyone who can read the file can read everything in it; anyone who
can write it can change anything, including the event log. Nabokov does
not encrypt the file and has no users or passwords. Keep the file where
only you can read it, and back it up (`nabokov backup PATH`; `nabokov
restore` checks a backup before it replaces the database).

**No outgoing network.** The program never connects anywhere. Its only Rust
crates are `rusqlite` (SQLite, built in), `serde_json`, `sha2` and `uuid`. The
[R1 release check](../validation/release-check.md) runs every step in a
Linux namespace with no network. It calls no AI provider and stores no API
keys.

**`nabokov serve` listens on 127.0.0.1 only.** It is the one piece of network
code (Rust std, no crate), and there is no option to listen on other
addresses. It escapes all author text in its pages. It has no login for
reading: while it runs, any program or person on the same computer can read
the projects at that port. Stop it when you are done.

Two pages can change the repository (an artifact from a selection, moving a
composition item). A change needs a secret key: 32 random bytes from the
operating system, made when the server starts, printed once in the address,
never stored. The browser keeps it in an `HttpOnly`, `SameSite=Strict` cookie
for that port, and each form carries it too; both must match. So another
web site cannot make a change (it can send neither), and the forms are shown
only to a browser that already has the cookie, so a program that reads the
pages does not learn the key. Every request must name `127.0.0.1:PORT` or
`localhost:PORT` as its host (against DNS rebinding), a browser `POST` must
come from the same origin, and every answer forbids framing and outside
scripts. Anyone who can read the printed address (the terminal, the
browser's history) can make changes while that server runs. `nabokov serve
--read-only` opens the database read-only, answers only GET and has no key.
Details: [The web pages](../nabokov/web.md).

**The person at the command line is the author.** Commands run from the
command line are recorded with the actor `author`. There is no login,
because the file permissions are the boundary.

## AI agents over MCP

`nabokov mcp` is started by the AI client as a child process and speaks
over stdin and stdout. It opens no port, so nothing else on the machine or
the network can connect to it.

What an agent can and cannot do:

- **It works only through tools.** There is no tool that runs SQL or reads
  files. Every tool goes through the same domain rules as the command line.
- **Every call is checked against the tool's schema** before it runs: a
  wrong type, a missing argument or an unknown field is refused with
  JSON-RPC error -32602 (FR-MCP-007; 140 bad calls are tested).
- **Canon belongs to the author** (ANNE-P015, FR-CAN-002). An agent may mark
  an artifact `exploratory` or `candidate`. `approved`, `rejected` and
  `superseded` are refused in the core library, not only in the MCP layer;
  the refusal is logged as a `CanonChangeRefused` event with who asked and
  why.
- **Every change is recorded with the agent's name**, as
  `agent:<client name>`, in the event log and in each revision.
- **It cannot read private material unless the author allows it**
  (FR-AUT-005). Autobiographical memories and anything tagged
  `privacy:private` are left out of every tool answer and resource: a
  request for one is a tool error, and a list that held one says how many
  were left out, without their titles. `include_private` in
  `context_build` is refused too. The author changes this per project
  with `nabokov privacy allow-agents --reason WHY` and turns it off with
  `nabokov privacy keep-private --reason WHY`; each change is an event.
  The guard works on the whole answer, so a new tool cannot forget it.
  An agent may still save a new private item, or link to one it was told
  about; the answer then confirms the change without showing the item.
  Everything else in the database can be read, and any project can be
  opened by name. If some material must never reach a model, keep it in
  a separate database file.
- **It can create, revise, tag and link artifacts** without asking. Each
  change is a new revision or event, so nothing is lost and every change
  can be seen (`nabokov history`, `nabokov events`) and undone
  (`nabokov revise REF --restore N`).

**The client name is not proof of identity.** The name in `agent:<client>`
is what the client says in `initialize`. It is useful for the record, not
for security.

## Untrusted content

Imported conversations, pasted text and anything an agent sends are
treated as data:

- Conversation import parses Markdown, plain text and JSON and keeps the
  text as text. Nothing in it is run or followed.
- Search words are rewritten into a safe full-text query, so quotes,
  dashes, `*` or `OR` never cause an error or change the query's meaning
  (FR-SRCH-003).
- A source span's quote is always taken from the stored message, not from
  the request, so an agent cannot attach invented words to a real message.
- SQL text is built only from fixed pieces in the code; every value from
  outside goes in as a bound parameter.

Text that Nabokov returns to an agent can contain instructions written by
someone else (for example, inside an imported chat). Nabokov cannot stop a
model from following them. What it guarantees is that its own rules, such
as the canon rule, are checked in code and do not depend on what the model
reads, and that every change the model makes is recorded and can be undone.

## The record of changes

The event log only grows: SQLite triggers refuse any update or delete on
`domain_events`. This protects against mistakes and bugs, not against
someone who can edit the file. `nabokov doctor` checks that the stored
state matches the events, and `doctor --replay` rebuilds every artifact and
link from the events and compares them.

## Exports

`nabokov export DIR` writes only what is in the database: no setting, key
or environment variable (FR-EXP-005). `--exclude-private` leaves out
private and autobiographical artifacts and lists what it left out.

## Planned (not built)

From the spec (§19, §29.5, §33), for later milestones:

- Remote access to the web pages, only with explicit configuration and a
  sign-in by a one-time link sent to the author (M3). The design is written
  and chosen by the owner: [Remote access and sign-in](remote-access.md).
  The local pages, including the ones that change the repository, are
  built (`nabokov serve`, above).
- Enforcing a policy's budget when an action runs (N10.4). The levels and
  the scoped, revocable policies themselves are built (N10.3); see
  [Agent autonomy](autonomy.md).
- AI provider calls with keys kept outside the database (M6).
