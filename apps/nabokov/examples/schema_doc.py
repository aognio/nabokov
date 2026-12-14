"""Write the database schema page (docs/src/nabokov/schema.md) from a live database.

Usage: python3 -I schema_doc.py PATH/TO/nabokov > schema.md

It runs `nabokov init` on a fresh database and reads SQLite's own record of
the schema, so the page shows exactly what the program creates. Each table
gets a short description from DESCRIPTIONS below; a table without one makes
the script fail, so a new table cannot be left out. Needs nothing but the
Python standard library.
"""
import os
import sqlite3
import subprocess
import sys
import tempfile

DESCRIPTIONS = {
    "schema_migrations": "One row per migration that has run. `nabokov init` runs the missing ones in order, each in its own transaction.",
    "projects": "A project is one novel or body of work. Its name is unique.",
    "counters": "The last number given out in each project, for artifacts, sources and compositions. Numbers are never reused, even when a transaction fails before it commits.",
    "artifacts": "The current state of each artifact: an idea, scene, note, research item and so on. `tags`, `dates` and `metadata` hold JSON. The alias (such as `IDE-000001`) is not stored: it comes from `kind` and `number`. This table is a projection of the events and can be rebuilt from them (`doctor --replay` checks this).",
    "artifact_revisions": "Every revision of every artifact. Revision 1 is the capture; the program never changes a revision once it is written.",
    "domain_events": "The event log: one row per change, in order (`seq`). `actor` is `author` or `agent:<client name>`. `payload` is JSON. Triggers refuse any update or delete, so the log only grows.",
    "links": "Typed links between two artifacts of a project, such as `inspired_by`. Unlinking sets `closed_at`; the row is kept.",
    "sources": "Where material came from: a book, an article, a conversation and so on, numbered `SRC-000001` in each project.",
    "conversations": "The extra fields of a source that is an imported conversation: its format, the original text as imported, and a hash of its messages, so the same conversation is imported once per project.",
    "messages": "The messages of an imported conversation, in order, with a hash of each text.",
    "source_spans": "Where an artifact came from: a span of characters in one message, or a locator and quote in another kind of source. The checks keep offsets complete and in order.",
    "compositions": "An ordered arrangement of artifacts, such as a chapter or a sequence, numbered `CMP-000001`. `version` grows with each change, so a stale change is refused.",
    "entities": "Entities of the codex: people, characters, places, organizations and ideas, each real or fictional, numbered per project in their own series (FR-ENT-001, FR-ENT-002). `based_on` links a fictional entity to the real one it is based on; the two are never merged. `folded` is the name as compared: lower case, spaces squashed.",
    "entity_names": "Other names of an entity: aliases, historical names and external ids, in the order they were added, all searchable (FR-ENT-003).",
    "entity_mentions": "Which artifacts mention which entities (FR-ENT-004). `via` says how: who attached it (`author` or `agent:NAME`), or `tag:<facet>:<value>` for a promoted tag.",
    "relationships": "Relationships between entities (FR-ENT-005, FR-ENT-006): subject, predicate, object, one-way or mutual, the world where it holds (`real`, `fictional`, `reader`, `belief:<entity id>`, `possible:<name>`), valid time as typed plus its lower and upper bounds for `--at`, epistemic status and an optional confidence in whole percent. A replaced relationship keeps its row and names its replacement in `superseded_by`.",
    "relationship_evidence": "The evidence for a relationship, by position: each row is an artifact or a source, never both.",
    "embeddings": "The optional index for search by meaning (N12.3, FR-SRCH-007; ADR 0014): one vector per artifact and embedding model (`provider/model`), made from the artifact's `revision`, as `dimensions` numbers separated by spaces. Derived data like the full-text index: no events, not exported, dropped and rebuilt at will. Empty until the author runs `meaning index`.",
    "signin_links": "Sign-in links for remote mode (N13.2, FR-WEB-006; design/remote-access.md): the SHA-256 of each link's token, never the token, with the address and channel it went to, when it was made, when it expires (15 minutes later) and when it was used. Not part of the novel: no events, not exported. Links that can no longer be used are forgotten after a day.",
    "signin_sessions": "Signed-in browsers in remote mode (N13.2, FR-WEB-007): the SHA-256 of each session's cookie token, never the token, with the address that signed in, when it started, when it was last used, when it ended and the device as the browser names it. Sessions end after 7 days without use or 30 days in all. Not exported.",
    "signin_log": "A short log of sign-ins (N13.2): a link asked for (with what happened: sent, not allowed, too often), a session started or ended, and the sending address. It never holds a token. Not exported.",
    "command_keys": "The first answer to each MCP call that carried an `idempotency_key` (FR-EVT-009, N15.3; see [Repeat-safe calls](mcp.md#repeat-safe-calls-idempotency-keys)). `request_hash` is the SHA-256 of the tool name and its arguments with object fields sorted; `answer` is `{\"text\": ..., \"structured\": ... or null}`. Not part of the novel: no events, not exported.",
    "statements": "Statements about entities (FR-STM-001, FR-STM-002): subject, predicate, and either an object entity or a plain `value`, never both. `negated` is 1 for a statement that something does not hold. World, valid time, status, confidence and `superseded_by` work as for relationships. Statements are optional (FR-STM-004). `basis` says how a belief or the reader's knowledge was learned (told, witnessed, inferred, suspects, could_discover), and `told_by_id` names who told it; both are null elsewhere (N12.2).",
    "policies": "Scoped, revocable policies (FR-ACT-004): each lets AI tools run one catalog `action` at the delegated autonomy level, within its bounds: artifact `kinds` (JSON list, empty for all), one `provider` (empty for any), `max_tokens` a run, `until` (empty for never), `private` material or not and `max_depth`. `revoked` holds the reason once the author revokes it. The level itself lives in the event log (AutonomyLevelChanged), not in a table.",
    "plans": "Plans with approval gates (FR-ACT-006): ordered `steps` (JSON list, 1 to 20), each a run of a catalog action with its `inputs`, the earlier steps it waits for (`after`), and a `gate` the author approves (`approved_by`). Each step records the `run_id` that carried it out and its status. `targets` holds the machine ids of every artifact the steps name, so a private export can leave the plan out. `status` is open, waiting (at a gate), succeeded, failed or cancelled.",
    "candidates": "Extraction candidates (FR-AI-005): artifacts a model suggested from an imported conversation in an `extract` run (`run_id`, `model`). Each quotes one message exactly (`message`, `message_id`, `start_at`, `end_at`, `quote`) and carries the suggested `kind`, `title` and `reason`. `status` is pending until the author keeps it (`artifact_id` names the unverified artifact made, with the quote as its span) or discards it (`decision` holds the reason). Only the author decides.",
    "opportunities": "Creative opportunities (FR-DEL-002, FR-DEL-003): pairs of artifacts that fixed rules found to share an entity, a source, a theme or a date (`bases`, a JSON list of `mechanism`, `key` and `label`; `score` weighs entities and sources 2, themes and dates 1). The pair is copied with its aliases and titles as they were (`first_*`, `second_*`), with an `explanation`, a `benefit`, an `uncertainty`, the suggested `next_action` and a `next_step` in words. `status` is open until the author accepts (`decision` holds an optional note) or dismisses it (`decision` holds the reason). A pair is found only once.",
    "subscriptions": "Subscriptions (FR-DEL-004): an artifact (`artifact_id`, `artifact_alias`) that watches for new material with some of its theme tags or the entities it mentions (`watch`, a JSON list of `kind`, `key` and `label`). New material recorded after `since_seq` that carries a watched thing is compared with the artifact when it arrives; a match becomes an opportunity with a `watched` basis. One shared runtime keeps its place with the `last_evaluated_seq` counter; nothing runs per artifact. `status` is active until the author cancels it; `reason` holds why it was declared, then why it was cancelled.",
    "author_inferences": "Inferences about the author (FR-AUT-002, FR-AUT-003): an AI tool's guess (`kind`, `text`, `scope`) kept apart from `author_items`, with `evidence` (a JSON list of `kind`, `id` and `alias`; never empty) and `differs_from` (the confirmed items it differs from). `status` is held until the author confirms, rejects or revokes it, or the AI tool that made it revokes it; `reason` says why. `confirmed_as` names the confirmed item made from it. A held inference that differs from a confirmed item is left out of context packages.",
    "feedback": "Feedback on suggestions (FR-AUT-004): what the author made of a proposal or run an AI tool suggested (`subject_kind`, `subject_id`, `subject_alias`, `action`, `suggested_by`). `kind` is accepted, rejected, modified, corrected or revoked; the last three need a `note`. `context` keeps what the suggestion looked like then, and `targets` holds the machine ids of the material, so a private export can leave the feedback out. Accepting or declining an agent's proposal records feedback by itself.",
    "runs": "Execution records (FR-ACT-005): a run carries out one catalog `action`, one step per entry in `inputs` (JSON list of input objects, artifacts named by alias), on the artifacts in `targets`. `authorized_by` says on what authority it runs: author, any_actor, a policy alias or an accepted proposal (`proposal_id`). Limits: `max_steps`, `max_seconds` from `running_since`, and `max_tokens`. `steps` (JSON list) holds what each step did; `reason` says why it stopped, failed or was cancelled.",
    "proposals": "Action proposals (FR-ACT-002): an action from the act model's catalog proposed without being run, with its `targets` (artifact ids, JSON), `motivation`, `observations` and `risks` (JSON lists), `benefit` and `cost`. `status` is pending until the author accepts or declines it or its proposer withdraws it; `decided_by` and `reason` record that. Accepting runs nothing.",
    "author_items": "The author model (FR-AUT-001, FR-AUT-002): what the author confirmed, as a `preference`, `current_intention`, `long_term_intention` or `constraint`, with free `text` and an optional `scope` (empty for the whole work). Only the author writes them; `removed` holds the reason once one no longer applies, and the row stays.",
    "statement_evidence": "The evidence for and against a statement, by position: `stance` is `supports` or `contradicts`, and each row is an artifact or a source, never both.",
    "composition_items": "The artifacts in a composition, by position. An item either follows the artifact's latest revision (`pinned_revision` is null) or shows a pinned one. An item can instead hold another composition (`child_id`, with `artifact_id` null); such an item is never pinned and never holds its own composition, and the program refuses cycles.",
    "artifact_search": "Full-text index (SQLite FTS5) of artifact titles and text. It is written in the same transaction as the artifact.",
    "artifact_search_rows": "Which index row belongs to each artifact, so a new revision replaces its row by rowid. `doctor` checks that every artifact has exactly one row.",
    "source_search": "Full-text index of source titles, authors and notes, and of imported messages. Triggers fill it as sources and messages are added.",
}

# Tables SQLite makes for itself or for an FTS5 index.
INTERNAL_SUFFIXES = ("_data", "_idx", "_content", "_docsize", "_config")


def main():
    binary = sys.argv[1]
    with tempfile.TemporaryDirectory() as folder:
        db = os.path.join(folder, "schema.db")
        subprocess.run([binary, "--db", db, "init"], check=True, capture_output=True)
        con = sqlite3.connect(db)
        rows = con.execute(
            "SELECT type, name, tbl_name, sql FROM sqlite_master WHERE sql IS NOT NULL ORDER BY rowid").fetchall()
        migrations = con.execute("SELECT version, name FROM schema_migrations ORDER BY version").fetchall()
        con.close()

    fts = [name for kind, name, _, sql in rows if kind == "table" and "USING fts5" in sql]
    tables = [(name, sql) for kind, name, _, sql in rows
              if kind == "table" and name != "sqlite_sequence"
              and not any(name == f + s for f in fts for s in INTERNAL_SUFFIXES)]
    missing = [name for name, _ in tables if name not in DESCRIPTIONS]
    if missing:
        sys.exit("no description for: " + ", ".join(missing))

    out = []
    out.append("# Database schema\n")
    out.append("Status: built. This page is made from a fresh database by\n"
               "`apps/nabokov/examples/schema_doc.py`, and `check.sh` fails if it no longer\n"
               "matches what `nabokov init` creates.\n")
    out.append("A Nabokov database is one SQLite file (`nabokov.db` by default). It holds\n"
               "every project. The program opens it in WAL mode with foreign keys on.\n"
               "The event log (`domain_events`) is the record of every change; the other\n"
               "tables hold the current state and are written in the same transaction as\n"
               "the events. Ids are UUIDs (version 7) stored as text. Times are UTC in\n"
               "ISO 8601 (`2026-12-11T17:19:10.796Z`), except `applied_at` in\n"
               "`schema_migrations`, which is SQLite's own `datetime('now')`.\n")
    out.append(f"Schema version {migrations[-1][0]}. The migrations, in order:\n")
    out.append("| Version | What it adds |")
    out.append("|---|---|")
    for version, name in migrations:
        out.append(f"| {version} | {name} |")
    out.append("")
    out.append("## Tables\n")
    for name, sql in tables:
        out.append(f"### `{name}`\n")
        out.append(DESCRIPTIONS[name] + "\n")
        out.append("```sql")
        out.append(sql.strip() + ";")
        for kind, other, table, other_sql in rows:
            if kind in ("index", "trigger") and table == name:
                out.append(other_sql.strip() + ";")
        out.append("```\n")
    out.append("SQLite also keeps `sqlite_sequence` (for `seq` in the event log) and the\n"
               "internal tables of each full-text index (`artifact_search_data` and so on).\n")
    print("\n".join(out).rstrip())


main()
