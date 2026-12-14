# Database schema

Status: built. This page is made from a fresh database by
`apps/nabokov/examples/schema_doc.py`, and `check.sh` fails if it no longer
matches what `nabokov init` creates.

A Nabokov database is one SQLite file (`nabokov.db` by default). It holds
every project. The program opens it in WAL mode with foreign keys on.
The event log (`domain_events`) is the record of every change; the other
tables hold the current state and are written in the same transaction as
the events. Ids are UUIDs (version 7) stored as text. Times are UTC in
ISO 8601 (`2026-12-11T17:19:10.796Z`), except `applied_at` in
`schema_migrations`, which is SQLite's own `datetime('now')`.

Schema version 31. The migrations, in order:

| Version | What it adds |
|---|---|
| 1 | artifacts and events |
| 2 | who made each revision |
| 3 | links between artifacts |
| 4 | sources |
| 5 | artifact details |
| 6 | imported conversations |
| 7 | source spans |
| 8 | search over sources and messages |
| 9 | compositions |
| 10 | indexes for large projects |
| 11 | where each artifact is in the search index |
| 12 | entities |
| 13 | relationships |
| 14 | statements |
| 15 | author model |
| 16 | action proposals |
| 17 | autonomy policies |
| 18 | execution records |
| 19 | plans with approval gates |
| 20 | feedback on suggestions |
| 21 | runs that call a model |
| 22 | extraction candidates |
| 23 | creative opportunities |
| 24 | subscriptions |
| 25 | inferred author preferences |
| 26 | nested compositions |
| 27 | how a belief was learned |
| 28 | search by meaning |
| 29 | sign-in by link |
| 30 | idempotency keys |
| 31 | project short names |

## Tables

### `schema_migrations`

One row per migration that has run. `nabokov init` runs the missing ones in order, each in its own transaction.

```sql
CREATE TABLE schema_migrations (version INTEGER PRIMARY KEY, name TEXT NOT NULL, applied_at TEXT NOT NULL);
```

### `projects`

A project is one novel or body of work. Its name is unique.

```sql
CREATE TABLE projects (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL UNIQUE,
  created_at TEXT NOT NULL
, slug TEXT);
CREATE UNIQUE INDEX projects_slug ON projects(slug);
```

### `counters`

The last number given out in each project, for artifacts, sources and compositions. Numbers are never reused, even when a transaction fails before it commits.

```sql
CREATE TABLE counters (
  project_id TEXT PRIMARY KEY REFERENCES projects(id),
  last_number INTEGER NOT NULL
, last_source_number INTEGER NOT NULL DEFAULT 0, last_composition_number INTEGER NOT NULL DEFAULT 0, last_entity_number INTEGER NOT NULL DEFAULT 0, last_relationship_number INTEGER NOT NULL DEFAULT 0, last_statement_number INTEGER NOT NULL DEFAULT 0, last_author_item_number INTEGER NOT NULL DEFAULT 0, last_proposal_number INTEGER NOT NULL DEFAULT 0, last_policy_number INTEGER NOT NULL DEFAULT 0, last_run_number INTEGER NOT NULL DEFAULT 0, last_plan_number INTEGER NOT NULL DEFAULT 0, last_feedback_number INTEGER NOT NULL DEFAULT 0, last_candidate_number INTEGER NOT NULL DEFAULT 0, last_opportunity_number INTEGER NOT NULL DEFAULT 0, last_subscription_number INTEGER NOT NULL DEFAULT 0, last_evaluated_seq INTEGER NOT NULL DEFAULT 0, last_inference_number INTEGER NOT NULL DEFAULT 0);
```

### `artifacts`

The current state of each artifact: an idea, scene, note, research item and so on. `tags`, `dates` and `metadata` hold JSON. The alias (such as `IDE-000001`) is not stored: it comes from `kind` and `number`. This table is a projection of the events and can be rebuilt from them (`doctor --replay` checks this).

```sql
CREATE TABLE artifacts (
  id TEXT PRIMARY KEY,
  project_id TEXT NOT NULL REFERENCES projects(id),
  number INTEGER NOT NULL,
  kind TEXT NOT NULL,
  title TEXT NOT NULL,
  content TEXT NOT NULL,
  epistemic TEXT NOT NULL,
  canon TEXT NOT NULL,
  revision INTEGER NOT NULL,
  content_hash TEXT NOT NULL,
  tags TEXT NOT NULL,
  dates TEXT NOT NULL,
  created_by TEXT NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL, subtype TEXT, importance TEXT, language TEXT, editorial TEXT, metadata TEXT NOT NULL DEFAULT '{}',
  UNIQUE (project_id, number)
);
CREATE INDEX artifacts_hash ON artifacts(project_id, content_hash, number);
```

### `artifact_revisions`

Every revision of every artifact. Revision 1 is the capture; the program never changes a revision once it is written.

```sql
CREATE TABLE artifact_revisions (
  artifact_id TEXT NOT NULL REFERENCES artifacts(id),
  revision INTEGER NOT NULL,
  title TEXT NOT NULL,
  content TEXT NOT NULL,
  content_hash TEXT NOT NULL,
  created_at TEXT NOT NULL, created_by TEXT NOT NULL DEFAULT 'unknown',
  PRIMARY KEY (artifact_id, revision)
);
```

### `domain_events`

The event log: one row per change, in order (`seq`). `actor` is `author` or `agent:<client name>`. `payload` is JSON. Triggers refuse any update or delete, so the log only grows.

```sql
CREATE TABLE domain_events (
  seq INTEGER PRIMARY KEY AUTOINCREMENT,
  id TEXT NOT NULL UNIQUE,
  event_type TEXT NOT NULL,
  project_id TEXT NOT NULL,
  aggregate_id TEXT NOT NULL,
  actor TEXT NOT NULL,
  occurred_at TEXT NOT NULL,
  schema_version INTEGER NOT NULL,
  correlation_id TEXT NOT NULL,
  causation_id TEXT,
  payload TEXT NOT NULL
);
CREATE TRIGGER domain_events_no_update BEFORE UPDATE ON domain_events
BEGIN SELECT RAISE(ABORT, 'domain events are append-only'); END;
CREATE TRIGGER domain_events_no_delete BEFORE DELETE ON domain_events
BEGIN SELECT RAISE(ABORT, 'domain events are append-only'); END;
CREATE INDEX domain_events_aggregate ON domain_events(aggregate_id, event_type);
```

### `artifact_search`

Full-text index (SQLite FTS5) of artifact titles and text. It is written in the same transaction as the artifact.

```sql
CREATE VIRTUAL TABLE artifact_search USING fts5(
  title, content, artifact_id UNINDEXED
);
```

### `links`

Typed links between two artifacts of a project, such as `inspired_by`. Unlinking sets `closed_at`; the row is kept.

```sql
CREATE TABLE links (
  id TEXT PRIMARY KEY,
  project_id TEXT NOT NULL REFERENCES projects(id),
  from_id TEXT NOT NULL REFERENCES artifacts(id),
  to_id TEXT NOT NULL REFERENCES artifacts(id),
  link_type TEXT NOT NULL,
  note TEXT NOT NULL,
  epistemic TEXT NOT NULL,
  created_by TEXT NOT NULL,
  created_at TEXT NOT NULL,
  closed_at TEXT,
  CHECK (from_id <> to_id)
);
CREATE INDEX links_from ON links(from_id);
CREATE INDEX links_to ON links(to_id);
```

### `sources`

Where material came from: a book, an article, a conversation and so on, numbered `SRC-000001` in each project.

```sql
CREATE TABLE sources (
  id TEXT PRIMARY KEY,
  project_id TEXT NOT NULL REFERENCES projects(id),
  number INTEGER NOT NULL,
  title TEXT NOT NULL,
  source_type TEXT NOT NULL,
  author TEXT,
  date_code TEXT,
  url TEXT,
  notes TEXT NOT NULL,
  created_by TEXT NOT NULL,
  created_at TEXT NOT NULL,
  UNIQUE (project_id, number)
);
CREATE TRIGGER sources_index AFTER INSERT ON sources BEGIN
  INSERT INTO source_search (title, body, project_id, source_id, message_id)
  VALUES (NEW.title, TRIM(COALESCE(NEW.author, '') || ' ' || NEW.notes), NEW.project_id, NEW.id, NULL);
END;
```

### `conversations`

The extra fields of a source that is an imported conversation: its format, the original text as imported, and a hash of its messages, so the same conversation is imported once per project.

```sql
CREATE TABLE conversations (
  source_id TEXT PRIMARY KEY REFERENCES sources(id),
  project_id TEXT NOT NULL REFERENCES projects(id),
  external_id TEXT,
  format TEXT NOT NULL,
  content_hash TEXT NOT NULL,
  original TEXT NOT NULL,
  original_hash TEXT NOT NULL,
  imported_at TEXT NOT NULL,
  UNIQUE (project_id, content_hash)
);
CREATE UNIQUE INDEX conversations_external ON conversations(project_id, external_id) WHERE external_id IS NOT NULL;
```

### `messages`

The messages of an imported conversation, in order, with a hash of each text.

```sql
CREATE TABLE messages (
  id TEXT PRIMARY KEY,
  source_id TEXT NOT NULL REFERENCES conversations(source_id),
  position INTEGER NOT NULL,
  speaker TEXT,
  sent_at TEXT,
  text TEXT NOT NULL,
  content_hash TEXT NOT NULL,
  UNIQUE (source_id, position)
);
CREATE TRIGGER messages_index AFTER INSERT ON messages BEGIN
  INSERT INTO source_search (title, body, project_id, source_id, message_id)
  SELECT COALESCE(NEW.speaker, ''), NEW.text, s.project_id, NEW.source_id, NEW.id
  FROM sources s WHERE s.id = NEW.source_id;
END;
```

### `source_spans`

Where an artifact came from: a span of characters in one message, or a locator and quote in another kind of source. The checks keep offsets complete and in order.

```sql
CREATE TABLE source_spans (
  id TEXT PRIMARY KEY,
  project_id TEXT NOT NULL REFERENCES projects(id),
  artifact_id TEXT NOT NULL REFERENCES artifacts(id),
  source_id TEXT NOT NULL REFERENCES sources(id),
  source_number INTEGER NOT NULL,
  message_id TEXT REFERENCES messages(id),
  position INTEGER,
  start_offset INTEGER,
  end_offset INTEGER,
  quote TEXT,
  quote_hash TEXT,
  locator TEXT,
  created_by TEXT NOT NULL,
  created_at TEXT NOT NULL,
  CHECK ((message_id IS NULL) = (start_offset IS NULL) AND (start_offset IS NULL) = (end_offset IS NULL)),
  CHECK (start_offset IS NULL OR (0 <= start_offset AND start_offset < end_offset))
);
CREATE INDEX source_spans_artifact ON source_spans(artifact_id);
CREATE INDEX source_spans_source ON source_spans(source_id);
```

### `source_search`

Full-text index of source titles, authors and notes, and of imported messages. Triggers fill it as sources and messages are added.

```sql
CREATE VIRTUAL TABLE source_search USING fts5(
  title, body, project_id UNINDEXED, source_id UNINDEXED, message_id UNINDEXED
);
```

### `compositions`

An ordered arrangement of artifacts, such as a chapter or a sequence, numbered `CMP-000001`. `version` grows with each change, so a stale change is refused.

```sql
CREATE TABLE compositions (
  id TEXT PRIMARY KEY,
  project_id TEXT NOT NULL REFERENCES projects(id),
  number INTEGER NOT NULL,
  title TEXT NOT NULL CHECK (length(trim(title)) > 0),
  form TEXT NOT NULL CHECK (form IN ('scene', 'sequence', 'chapter', 'act', 'subplot',
    'character_arc', 'montage', 'manuscript', 'other')),
  notes TEXT NOT NULL,
  version INTEGER NOT NULL CHECK (version >= 1),
  created_by TEXT NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  UNIQUE (project_id, number)
);
```

### `artifact_search_rows`

Which index row belongs to each artifact, so a new revision replaces its row by rowid. `doctor` checks that every artifact has exactly one row.

```sql
CREATE TABLE artifact_search_rows (
  artifact_id TEXT PRIMARY KEY REFERENCES artifacts(id),
  search_rowid INTEGER NOT NULL UNIQUE
);
```

### `entities`

Entities of the codex: people, characters, places, organizations and ideas, each real or fictional, numbered per project in their own series (FR-ENT-001, FR-ENT-002). `based_on` links a fictional entity to the real one it is based on; the two are never merged. `folded` is the name as compared: lower case, spaces squashed.

```sql
CREATE TABLE entities (
  id TEXT PRIMARY KEY,
  project_id TEXT NOT NULL REFERENCES projects(id),
  number INTEGER NOT NULL,
  kind TEXT NOT NULL CHECK (kind IN ('person', 'character', 'organization', 'location', 'event',
    'technology', 'concept', 'object', 'institution')),
  name TEXT NOT NULL CHECK (length(trim(name)) > 0),
  folded TEXT NOT NULL,
  reality TEXT NOT NULL CHECK (reality IN ('real', 'fictional')),
  based_on TEXT REFERENCES entities(id),
  notes TEXT NOT NULL,
  created_by TEXT NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  UNIQUE (project_id, number)
);
CREATE INDEX entities_folded ON entities(project_id, folded);
```

### `entity_names`

Other names of an entity: aliases, historical names and external ids, in the order they were added, all searchable (FR-ENT-003).

```sql
CREATE TABLE entity_names (
  entity_id TEXT NOT NULL REFERENCES entities(id),
  position INTEGER NOT NULL,
  kind TEXT NOT NULL CHECK (kind IN ('alias', 'historical', 'external_id')),
  value TEXT NOT NULL CHECK (length(trim(value)) > 0),
  folded TEXT NOT NULL,
  PRIMARY KEY (entity_id, position),
  UNIQUE (entity_id, folded)
);
CREATE INDEX entity_names_folded ON entity_names(folded);
```

### `entity_mentions`

Which artifacts mention which entities (FR-ENT-004). `via` says how: who attached it (`author` or `agent:NAME`), or `tag:<facet>:<value>` for a promoted tag.

```sql
CREATE TABLE entity_mentions (
  entity_id TEXT NOT NULL REFERENCES entities(id),
  artifact_id TEXT NOT NULL REFERENCES artifacts(id),
  via TEXT NOT NULL,
  created_at TEXT NOT NULL,
  PRIMARY KEY (entity_id, artifact_id)
);
CREATE INDEX entity_mentions_artifact ON entity_mentions(artifact_id);
```

### `relationships`

Relationships between entities (FR-ENT-005, FR-ENT-006): subject, predicate, object, one-way or mutual, the world where it holds (`real`, `fictional`, `reader`, `belief:<entity id>`, `possible:<name>`), valid time as typed plus its lower and upper bounds for `--at`, epistemic status and an optional confidence in whole percent. A replaced relationship keeps its row and names its replacement in `superseded_by`.

```sql
CREATE TABLE relationships (
  id TEXT PRIMARY KEY,
  project_id TEXT NOT NULL REFERENCES projects(id),
  number INTEGER NOT NULL,
  subject_id TEXT NOT NULL REFERENCES entities(id),
  predicate TEXT NOT NULL CHECK (length(predicate) > 0),
  object_id TEXT NOT NULL REFERENCES entities(id),
  direction TEXT NOT NULL CHECK (direction IN ('one_way', 'mutual')),
  context TEXT NOT NULL,
  valid_from TEXT,
  valid_from_low TEXT,
  valid_to TEXT,
  valid_to_high TEXT,
  world TEXT NOT NULL CHECK (world IN ('real', 'fictional', 'reader')
    OR world LIKE 'belief:_%' OR world LIKE 'possible:_%'),
  status TEXT NOT NULL CHECK (status IN ('unverified', 'hypothetical', 'supported', 'contested',
    'contradicted', 'author_confirmed', 'fictionally_established')),
  confidence INTEGER CHECK (confidence BETWEEN 0 AND 100),
  superseded_by TEXT REFERENCES relationships(id),
  revision INTEGER NOT NULL,
  created_by TEXT NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  UNIQUE (project_id, number)
);
CREATE INDEX relationships_subject ON relationships(subject_id);
CREATE INDEX relationships_object ON relationships(object_id);
```

### `relationship_evidence`

The evidence for a relationship, by position: each row is an artifact or a source, never both.

```sql
CREATE TABLE relationship_evidence (
  relationship_id TEXT NOT NULL REFERENCES relationships(id),
  position INTEGER NOT NULL,
  artifact_id TEXT REFERENCES artifacts(id),
  source_id TEXT REFERENCES sources(id),
  CHECK ((artifact_id IS NULL) <> (source_id IS NULL)),
  PRIMARY KEY (relationship_id, position),
  UNIQUE (relationship_id, artifact_id),
  UNIQUE (relationship_id, source_id)
);
```

### `statements`

Statements about entities (FR-STM-001, FR-STM-002): subject, predicate, and either an object entity or a plain `value`, never both. `negated` is 1 for a statement that something does not hold. World, valid time, status, confidence and `superseded_by` work as for relationships. Statements are optional (FR-STM-004). `basis` says how a belief or the reader's knowledge was learned (told, witnessed, inferred, suspects, could_discover), and `told_by_id` names who told it; both are null elsewhere (N12.2).

```sql
CREATE TABLE statements (
  id TEXT PRIMARY KEY,
  project_id TEXT NOT NULL REFERENCES projects(id),
  number INTEGER NOT NULL,
  subject_id TEXT NOT NULL REFERENCES entities(id),
  predicate TEXT NOT NULL CHECK (length(predicate) > 0),
  object_id TEXT REFERENCES entities(id),
  value TEXT CHECK (value IS NULL OR length(value) > 0),
  negated INTEGER NOT NULL CHECK (negated IN (0, 1)),
  world TEXT NOT NULL CHECK (world IN ('real', 'fictional', 'reader')
    OR world LIKE 'belief:_%' OR world LIKE 'possible:_%'),
  context TEXT NOT NULL,
  valid_from TEXT,
  valid_from_low TEXT,
  valid_to TEXT,
  valid_to_high TEXT,
  status TEXT NOT NULL CHECK (status IN ('unverified', 'hypothetical', 'supported', 'contested',
    'contradicted', 'author_confirmed', 'fictionally_established')),
  confidence INTEGER CHECK (confidence BETWEEN 0 AND 100),
  superseded_by TEXT REFERENCES statements(id),
  revision INTEGER NOT NULL,
  created_by TEXT NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL, basis TEXT CHECK (basis IS NULL OR basis IN ('told', 'witnessed', 'inferred', 'suspects', 'could_discover')), told_by_id TEXT REFERENCES entities(id),
  CHECK ((object_id IS NULL) <> (value IS NULL)),
  UNIQUE (project_id, number)
);
CREATE INDEX statements_subject ON statements(subject_id);
CREATE INDEX statements_object ON statements(object_id);
```

### `statement_evidence`

The evidence for and against a statement, by position: `stance` is `supports` or `contradicts`, and each row is an artifact or a source, never both.

```sql
CREATE TABLE statement_evidence (
  statement_id TEXT NOT NULL REFERENCES statements(id),
  position INTEGER NOT NULL,
  stance TEXT NOT NULL CHECK (stance IN ('supports', 'contradicts')),
  artifact_id TEXT REFERENCES artifacts(id),
  source_id TEXT REFERENCES sources(id),
  CHECK ((artifact_id IS NULL) <> (source_id IS NULL)),
  PRIMARY KEY (statement_id, position),
  UNIQUE (statement_id, artifact_id),
  UNIQUE (statement_id, source_id)
);
```

### `author_items`

The author model (FR-AUT-001, FR-AUT-002): what the author confirmed, as a `preference`, `current_intention`, `long_term_intention` or `constraint`, with free `text` and an optional `scope` (empty for the whole work). Only the author writes them; `removed` holds the reason once one no longer applies, and the row stays.

```sql
CREATE TABLE author_items (
  id TEXT PRIMARY KEY,
  project_id TEXT NOT NULL REFERENCES projects(id),
  number INTEGER NOT NULL,
  kind TEXT NOT NULL CHECK (kind IN ('preference', 'current_intention', 'long_term_intention', 'constraint')),
  text TEXT NOT NULL CHECK (length(text) > 0),
  scope TEXT NOT NULL,
  removed TEXT,
  revision INTEGER NOT NULL,
  created_by TEXT NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  UNIQUE (project_id, number)
);
```

### `proposals`

Action proposals (FR-ACT-002): an action from the act model's catalog proposed without being run, with its `targets` (artifact ids, JSON), `motivation`, `observations` and `risks` (JSON lists), `benefit` and `cost`. `status` is pending until the author accepts or declines it or its proposer withdraws it; `decided_by` and `reason` record that. Accepting runs nothing.

```sql
CREATE TABLE proposals (
  id TEXT PRIMARY KEY,
  project_id TEXT NOT NULL REFERENCES projects(id),
  number INTEGER NOT NULL,
  action TEXT NOT NULL,
  targets TEXT NOT NULL CHECK (json_valid(targets) AND json_type(targets) = 'array'),
  motivation TEXT NOT NULL CHECK (length(motivation) > 0),
  observations TEXT NOT NULL CHECK (json_valid(observations) AND json_type(observations) = 'array'),
  benefit TEXT NOT NULL,
  cost TEXT NOT NULL,
  risks TEXT NOT NULL CHECK (json_valid(risks) AND json_type(risks) = 'array'),
  authorization TEXT NOT NULL CHECK (authorization IN ('any_actor', 'agent_needs_approval', 'author_only')),
  status TEXT NOT NULL CHECK (status IN ('pending', 'accepted', 'declined', 'withdrawn')),
  reason TEXT NOT NULL,
  decided_by TEXT,
  revision INTEGER NOT NULL,
  created_by TEXT NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  UNIQUE (project_id, number)
);
CREATE INDEX proposals_status ON proposals(project_id, status);
```

### `policies`

Scoped, revocable policies (FR-ACT-004): each lets AI tools run one catalog `action` at the delegated autonomy level, within its bounds: artifact `kinds` (JSON list, empty for all), one `provider` (empty for any), `max_tokens` a run, `until` (empty for never), `private` material or not and `max_depth`. `revoked` holds the reason once the author revokes it. The level itself lives in the event log (AutonomyLevelChanged), not in a table.

```sql
CREATE TABLE policies (
  id TEXT PRIMARY KEY,
  project_id TEXT NOT NULL REFERENCES projects(id),
  number INTEGER NOT NULL,
  action TEXT NOT NULL,
  kinds TEXT NOT NULL CHECK (json_valid(kinds) AND json_type(kinds) = 'array'),
  provider TEXT NOT NULL,
  max_tokens INTEGER NOT NULL CHECK (max_tokens >= 0),
  until TEXT,
  private INTEGER NOT NULL CHECK (private IN (0, 1)),
  max_depth INTEGER NOT NULL CHECK (max_depth BETWEEN 1 AND 5),
  reason TEXT NOT NULL CHECK (length(reason) > 0),
  revoked TEXT,
  revoked_by TEXT,
  revision INTEGER NOT NULL,
  created_by TEXT NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  UNIQUE (project_id, number)
);
CREATE INDEX policies_action ON policies(project_id, action);
```

### `runs`

Execution records (FR-ACT-005): a run carries out one catalog `action`, one step per entry in `inputs` (JSON list of input objects, artifacts named by alias), on the artifacts in `targets`. `authorized_by` says on what authority it runs: author, any_actor, a policy alias or an accepted proposal (`proposal_id`). Limits: `max_steps`, `max_seconds` from `running_since`, and `max_tokens`. `steps` (JSON list) holds what each step did; `reason` says why it stopped, failed or was cancelled.

```sql
CREATE TABLE runs (
  id TEXT PRIMARY KEY,
  project_id TEXT NOT NULL REFERENCES projects(id),
  number INTEGER NOT NULL,
  action TEXT NOT NULL,
  inputs TEXT NOT NULL CHECK (json_valid(inputs) AND json_type(inputs) = 'array' AND json_array_length(inputs) BETWEEN 1 AND 100),
  targets TEXT NOT NULL CHECK (json_valid(targets) AND json_type(targets) = 'array'),
  created_by TEXT NOT NULL,
  authorized_by TEXT NOT NULL,
  proposal_id TEXT,
  max_steps INTEGER NOT NULL CHECK (max_steps BETWEEN 1 AND 100),
  max_seconds INTEGER NOT NULL CHECK (max_seconds BETWEEN 1 AND 3600),
  max_tokens INTEGER NOT NULL CHECK (max_tokens >= 0),
  status TEXT NOT NULL CHECK (status IN ('waiting', 'running', 'succeeded', 'failed', 'stopped', 'cancelled')),
  steps TEXT NOT NULL CHECK (json_valid(steps) AND json_type(steps) = 'array'),
  tokens_used INTEGER NOT NULL CHECK (tokens_used >= 0),
  reason TEXT NOT NULL,
  running_since TEXT,
  finished_at TEXT,
  revision INTEGER NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL, model TEXT NOT NULL DEFAULT '',
  UNIQUE (project_id, number)
);
CREATE INDEX runs_status ON runs(project_id, status);
```

### `plans`

Plans with approval gates (FR-ACT-006): ordered `steps` (JSON list, 1 to 20), each a run of a catalog action with its `inputs`, the earlier steps it waits for (`after`), and a `gate` the author approves (`approved_by`). Each step records the `run_id` that carried it out and its status. `targets` holds the machine ids of every artifact the steps name, so a private export can leave the plan out. `status` is open, waiting (at a gate), succeeded, failed or cancelled.

```sql
CREATE TABLE plans (
  id TEXT PRIMARY KEY,
  project_id TEXT NOT NULL REFERENCES projects(id),
  number INTEGER NOT NULL,
  title TEXT NOT NULL,
  steps TEXT NOT NULL CHECK (json_valid(steps) AND json_type(steps) = 'array' AND json_array_length(steps) BETWEEN 1 AND 20),
  targets TEXT NOT NULL CHECK (json_valid(targets) AND json_type(targets) = 'array'),
  created_by TEXT NOT NULL,
  status TEXT NOT NULL CHECK (status IN ('open', 'waiting', 'succeeded', 'failed', 'cancelled')),
  reason TEXT NOT NULL,
  finished_at TEXT,
  revision INTEGER NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  UNIQUE (project_id, number)
);
CREATE INDEX plans_status ON plans(project_id, status);
```

### `feedback`

Feedback on suggestions (FR-AUT-004): what the author made of a proposal or run an AI tool suggested (`subject_kind`, `subject_id`, `subject_alias`, `action`, `suggested_by`). `kind` is accepted, rejected, modified, corrected or revoked; the last three need a `note`. `context` keeps what the suggestion looked like then, and `targets` holds the machine ids of the material, so a private export can leave the feedback out. Accepting or declining an agent's proposal records feedback by itself.

```sql
CREATE TABLE feedback (
  id TEXT PRIMARY KEY,
  project_id TEXT NOT NULL REFERENCES projects(id),
  number INTEGER NOT NULL,
  subject_kind TEXT NOT NULL CHECK (subject_kind IN ('proposal', 'run')),
  subject_id TEXT NOT NULL,
  subject_alias TEXT NOT NULL,
  action TEXT NOT NULL,
  suggested_by TEXT NOT NULL,
  kind TEXT NOT NULL CHECK (kind IN ('accepted', 'rejected', 'modified', 'corrected', 'revoked')),
  note TEXT NOT NULL,
  context TEXT NOT NULL CHECK (json_valid(context) AND json_type(context) = 'object'),
  targets TEXT NOT NULL CHECK (json_valid(targets) AND json_type(targets) = 'array'),
  given_by TEXT NOT NULL,
  created_at TEXT NOT NULL,
  UNIQUE (project_id, number)
);
CREATE INDEX feedback_subject ON feedback(subject_id);
```

### `candidates`

Extraction candidates (FR-AI-005): artifacts a model suggested from an imported conversation in an `extract` run (`run_id`, `model`). Each quotes one message exactly (`message`, `message_id`, `start_at`, `end_at`, `quote`) and carries the suggested `kind`, `title` and `reason`. `status` is pending until the author keeps it (`artifact_id` names the unverified artifact made, with the quote as its span) or discards it (`decision` holds the reason). Only the author decides.

```sql
CREATE TABLE candidates (
  id TEXT PRIMARY KEY,
  project_id TEXT NOT NULL REFERENCES projects(id),
  number INTEGER NOT NULL,
  run_id TEXT NOT NULL REFERENCES runs(id),
  model TEXT NOT NULL,
  source_id TEXT NOT NULL REFERENCES sources(id),
  source_alias TEXT NOT NULL,
  message INTEGER NOT NULL CHECK (message >= 1),
  message_id TEXT NOT NULL,
  start_at INTEGER NOT NULL CHECK (start_at >= 0),
  end_at INTEGER NOT NULL CHECK (end_at > start_at),
  quote TEXT NOT NULL,
  kind TEXT NOT NULL,
  title TEXT NOT NULL,
  reason TEXT NOT NULL,
  status TEXT NOT NULL CHECK (status IN ('pending', 'kept', 'discarded')),
  artifact_id TEXT NOT NULL,
  decision TEXT NOT NULL,
  decided_by TEXT NOT NULL,
  revision INTEGER NOT NULL,
  created_by TEXT NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  UNIQUE (project_id, number)
);
CREATE INDEX candidates_status ON candidates(project_id, status);
CREATE INDEX candidates_source ON candidates(source_id);
```

### `opportunities`

Creative opportunities (FR-DEL-002, FR-DEL-003): pairs of artifacts that fixed rules found to share an entity, a source, a theme or a date (`bases`, a JSON list of `mechanism`, `key` and `label`; `score` weighs entities and sources 2, themes and dates 1). The pair is copied with its aliases and titles as they were (`first_*`, `second_*`), with an `explanation`, a `benefit`, an `uncertainty`, the suggested `next_action` and a `next_step` in words. `status` is open until the author accepts (`decision` holds an optional note) or dismisses it (`decision` holds the reason). A pair is found only once.

```sql
CREATE TABLE opportunities (
  id TEXT PRIMARY KEY,
  project_id TEXT NOT NULL REFERENCES projects(id),
  number INTEGER NOT NULL,
  first_id TEXT NOT NULL REFERENCES artifacts(id),
  first_alias TEXT NOT NULL,
  first_title TEXT NOT NULL,
  second_id TEXT NOT NULL REFERENCES artifacts(id),
  second_alias TEXT NOT NULL,
  second_title TEXT NOT NULL,
  bases TEXT NOT NULL CHECK (json_valid(bases) AND json_type(bases) = 'array'),
  score INTEGER NOT NULL CHECK (score >= 2),
  explanation TEXT NOT NULL,
  benefit TEXT NOT NULL,
  uncertainty TEXT NOT NULL,
  next_action TEXT NOT NULL,
  next_step TEXT NOT NULL,
  status TEXT NOT NULL CHECK (status IN ('open', 'accepted', 'dismissed')),
  decision TEXT NOT NULL,
  decided_by TEXT NOT NULL,
  revision INTEGER NOT NULL,
  created_by TEXT NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  CHECK (first_id <> second_id),
  UNIQUE (project_id, number),
  UNIQUE (project_id, first_id, second_id)
);
CREATE INDEX opportunities_status ON opportunities(project_id, status);
```

### `subscriptions`

Subscriptions (FR-DEL-004): an artifact (`artifact_id`, `artifact_alias`) that watches for new material with some of its theme tags or the entities it mentions (`watch`, a JSON list of `kind`, `key` and `label`). New material recorded after `since_seq` that carries a watched thing is compared with the artifact when it arrives; a match becomes an opportunity with a `watched` basis. One shared runtime keeps its place with the `last_evaluated_seq` counter; nothing runs per artifact. `status` is active until the author cancels it; `reason` holds why it was declared, then why it was cancelled.

```sql
CREATE TABLE subscriptions (
  id TEXT PRIMARY KEY,
  project_id TEXT NOT NULL REFERENCES projects(id),
  number INTEGER NOT NULL,
  artifact_id TEXT NOT NULL REFERENCES artifacts(id),
  artifact_alias TEXT NOT NULL,
  watch TEXT NOT NULL CHECK (json_valid(watch) AND json_type(watch) = 'array' AND json_array_length(watch) > 0),
  since_seq INTEGER NOT NULL CHECK (since_seq >= 0),
  status TEXT NOT NULL CHECK (status IN ('active', 'cancelled')),
  reason TEXT NOT NULL,
  revision INTEGER NOT NULL,
  created_by TEXT NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  UNIQUE (project_id, number)
);
CREATE INDEX subscriptions_status ON subscriptions(project_id, status);
```

### `author_inferences`

Inferences about the author (FR-AUT-002, FR-AUT-003): an AI tool's guess (`kind`, `text`, `scope`) kept apart from `author_items`, with `evidence` (a JSON list of `kind`, `id` and `alias`; never empty) and `differs_from` (the confirmed items it differs from). `status` is held until the author confirms, rejects or revokes it, or the AI tool that made it revokes it; `reason` says why. `confirmed_as` names the confirmed item made from it. A held inference that differs from a confirmed item is left out of context packages.

```sql
CREATE TABLE author_inferences (
  id TEXT PRIMARY KEY,
  project_id TEXT NOT NULL REFERENCES projects(id),
  number INTEGER NOT NULL,
  kind TEXT NOT NULL CHECK (kind IN ('preference', 'current_intention', 'long_term_intention', 'constraint')),
  text TEXT NOT NULL CHECK (length(text) > 0),
  scope TEXT NOT NULL,
  evidence TEXT NOT NULL CHECK (json_valid(evidence) AND json_type(evidence) = 'array' AND json_array_length(evidence) > 0),
  differs_from TEXT NOT NULL CHECK (json_valid(differs_from) AND json_type(differs_from) = 'array'),
  status TEXT NOT NULL CHECK (status IN ('held', 'confirmed', 'rejected', 'revoked')),
  reason TEXT NOT NULL,
  confirmed_as TEXT CHECK (confirmed_as IS NULL OR json_valid(confirmed_as)),
  revision INTEGER NOT NULL,
  created_by TEXT NOT NULL,
  created_at TEXT NOT NULL,
  updated_at TEXT NOT NULL,
  UNIQUE (project_id, number)
);
CREATE INDEX author_inferences_status ON author_inferences(project_id, status);
```

### `composition_items`

The artifacts in a composition, by position. An item either follows the artifact's latest revision (`pinned_revision` is null) or shows a pinned one. An item can instead hold another composition (`child_id`, with `artifact_id` null); such an item is never pinned and never holds its own composition, and the program refuses cycles.

```sql
CREATE TABLE "composition_items" (
  id TEXT PRIMARY KEY,
  composition_id TEXT NOT NULL REFERENCES compositions(id),
  position INTEGER NOT NULL CHECK (position >= 1),
  artifact_id TEXT REFERENCES artifacts(id),
  child_id TEXT REFERENCES compositions(id),
  pinned_revision INTEGER CHECK (pinned_revision IS NULL OR pinned_revision >= 1),
  note TEXT NOT NULL,
  UNIQUE (composition_id, position),
  CHECK ((artifact_id IS NULL) <> (child_id IS NULL)),
  CHECK (child_id IS NULL OR (pinned_revision IS NULL AND child_id <> composition_id)),
  FOREIGN KEY (artifact_id, pinned_revision) REFERENCES artifact_revisions(artifact_id, revision)
);
CREATE INDEX composition_items_artifact ON composition_items(artifact_id);
CREATE INDEX composition_items_child ON composition_items(child_id);
```

### `embeddings`

The optional index for search by meaning (N12.3, FR-SRCH-007; ADR 0014): one vector per artifact and embedding model (`provider/model`), made from the artifact's `revision`, as `dimensions` numbers separated by spaces. Derived data like the full-text index: no events, not exported, dropped and rebuilt at will. Empty until the author runs `meaning index`.

```sql
CREATE TABLE embeddings (
  artifact_id TEXT NOT NULL REFERENCES artifacts(id),
  model TEXT NOT NULL CHECK (instr(model, '/') > 1),
  revision INTEGER NOT NULL CHECK (revision >= 1),
  dimensions INTEGER NOT NULL CHECK (dimensions >= 1),
  vector TEXT NOT NULL,
  embedded_at TEXT NOT NULL,
  PRIMARY KEY (artifact_id, model)
);
CREATE INDEX embeddings_model ON embeddings(model);
```

### `signin_links`

Sign-in links for remote mode (N13.2, FR-WEB-006; design/remote-access.md): the SHA-256 of each link's token, never the token, with the address and channel it went to, when it was made, when it expires (15 minutes later) and when it was used. Not part of the novel: no events, not exported. Links that can no longer be used are forgotten after a day.

```sql
CREATE TABLE signin_links (
  token_hash TEXT PRIMARY KEY CHECK (length(token_hash) = 64),
  channel TEXT NOT NULL CHECK (channel IN ('email', 'sms', 'whatsapp')),
  address TEXT NOT NULL CHECK (address <> ''),
  created_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL CHECK (expires_at > created_at),
  used_at INTEGER
);
CREATE INDEX signin_links_address ON signin_links(channel, address);
```

### `signin_sessions`

Signed-in browsers in remote mode (N13.2, FR-WEB-007): the SHA-256 of each session's cookie token, never the token, with the address that signed in, when it started, when it was last used, when it ended and the device as the browser names it. Sessions end after 7 days without use or 30 days in all. Not exported.

```sql
CREATE TABLE signin_sessions (
  number INTEGER PRIMARY KEY,
  token_hash TEXT NOT NULL UNIQUE CHECK (length(token_hash) = 64),
  channel TEXT NOT NULL CHECK (channel IN ('email', 'sms', 'whatsapp')),
  address TEXT NOT NULL CHECK (address <> ''),
  created_at INTEGER NOT NULL,
  last_used_at INTEGER NOT NULL CHECK (last_used_at >= created_at),
  ended_at INTEGER,
  device TEXT NOT NULL DEFAULT ''
);
```

### `signin_log`

A short log of sign-ins (N13.2): a link asked for (with what happened: sent, not allowed, too often), a session started or ended, and the sending address. It never holds a token. Not exported.

```sql
CREATE TABLE signin_log (
  number INTEGER PRIMARY KEY,
  at INTEGER NOT NULL,
  what TEXT NOT NULL CHECK (what IN ('asked', 'started', 'ended')),
  channel TEXT NOT NULL DEFAULT '',
  address TEXT NOT NULL DEFAULT '',
  outcome TEXT NOT NULL DEFAULT '',
  client TEXT NOT NULL DEFAULT ''
);
CREATE INDEX signin_log_asks ON signin_log(what, client, at);
```

### `command_keys`

The first answer to each MCP call that carried an `idempotency_key` (FR-EVT-009, N15.3; see [Repeat-safe calls](mcp.md#repeat-safe-calls-idempotency-keys)). `request_hash` is the SHA-256 of the tool name and its arguments with object fields sorted; `answer` is `{"text": ..., "structured": ... or null}`. Not part of the novel: no events, not exported.

```sql
CREATE TABLE command_keys (
  idempotency_key TEXT PRIMARY KEY CHECK (length(idempotency_key) BETWEEN 1 AND 200),
  command TEXT NOT NULL CHECK (command <> ''),
  request_hash TEXT NOT NULL CHECK (length(request_hash) = 64),
  answer TEXT NOT NULL CHECK (json_valid(answer)),
  created_at TEXT NOT NULL
);
```

SQLite also keeps `sqlite_sequence` (for `seq` in the event log) and the
internal tables of each full-text index (`artifact_search_data` and so on).
