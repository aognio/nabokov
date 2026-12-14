//// Database migrations. Each migration runs once, in order, inside a
//// transaction, and is recorded in `schema_migrations`.

pub type Migration {
  Migration(version: Int, name: String, sql: String)
}

pub fn migrations() -> List(Migration) {
  [
    Migration(1, "artifacts and events", migration_0001),
    Migration(2, "who made each revision", migration_0002),
    Migration(3, "links between artifacts", migration_0003),
    Migration(4, "sources", migration_0004),
    Migration(5, "artifact details", migration_0005),
    Migration(6, "imported conversations", migration_0006),
    Migration(7, "source spans", migration_0007),
    Migration(8, "search over sources and messages", migration_0008),
    Migration(9, "compositions", migration_0009),
    Migration(10, "indexes for large projects", migration_0010),
    Migration(11, "where each artifact is in the search index", migration_0011),
    Migration(12, "entities", migration_0012),
    Migration(13, "relationships", migration_0013),
    Migration(14, "statements", migration_0014),
    Migration(15, "author model", migration_0015),
    Migration(16, "action proposals", migration_0016),
    Migration(17, "autonomy policies", migration_0017),
    Migration(18, "execution records", migration_0018),
    Migration(19, "plans with approval gates", migration_0019),
    Migration(20, "feedback on suggestions", migration_0020),
    Migration(21, "runs that call a model", migration_0021),
    Migration(22, "extraction candidates", migration_0022),
    Migration(23, "creative opportunities", migration_0023),
    Migration(24, "subscriptions", migration_0024),
    Migration(25, "inferred author preferences", migration_0025),
    Migration(26, "nested compositions", migration_0026),
    Migration(27, "how a belief was learned", migration_0027),
    Migration(28, "search by meaning", migration_0028),
    Migration(29, "sign-in by link", migration_0029),
    Migration(30, "idempotency keys", migration_0030),
    Migration(31, "project short names", migration_0031),
  ]
}

const migration_0001 = "
CREATE TABLE projects (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL UNIQUE,
  created_at TEXT NOT NULL
);

-- The last human number given out per project. Numbers are never reused,
-- even if an artifact is later removed.
CREATE TABLE counters (
  project_id TEXT PRIMARY KEY REFERENCES projects(id),
  last_number INTEGER NOT NULL
);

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
  updated_at TEXT NOT NULL,
  UNIQUE (project_id, number)
);

CREATE TABLE artifact_revisions (
  artifact_id TEXT NOT NULL REFERENCES artifacts(id),
  revision INTEGER NOT NULL,
  title TEXT NOT NULL,
  content TEXT NOT NULL,
  content_hash TEXT NOT NULL,
  created_at TEXT NOT NULL,
  PRIMARY KEY (artifact_id, revision)
);

-- Append-only: the triggers refuse updates and deletes.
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

CREATE VIRTUAL TABLE artifact_search USING fts5(
  title, content, artifact_id UNINDEXED
);
"

/// FR-REV-004: history shows who made each revision. Older revisions get
/// the actor from the event that made them (revision 1 from
/// ArtifactCaptured, later ones from ArtifactRevised), else "unknown".
const migration_0002 = "
ALTER TABLE artifact_revisions ADD COLUMN created_by TEXT NOT NULL DEFAULT 'unknown';
UPDATE artifact_revisions SET created_by = COALESCE((
  SELECT e.actor FROM domain_events e
  WHERE e.aggregate_id = artifact_revisions.artifact_id
    AND ((artifact_revisions.revision = 1 AND e.event_type = 'ArtifactCaptured')
      OR (e.event_type = 'ArtifactRevised'
          AND json_extract(e.payload, '$.revision') = artifact_revisions.revision))
  ORDER BY e.seq LIMIT 1
), 'unknown');
"

/// FR-LNK-001 to 004: typed links by machine id. A closed link keeps its
/// row; `closed_at` says when it stopped being current.
const migration_0003 = "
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
"

/// FR-SRC-001: sources the author works from. Sources have their own
/// number series (SRC-000001), kept in `counters` next to the artifact one.
const migration_0004 = "
ALTER TABLE counters ADD COLUMN last_source_number INTEGER NOT NULL DEFAULT 0;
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
"

/// FR-ART-013, FR-ART-014: subtype, importance, language, editorial status
/// and custom metadata (a JSON object of at most 4096 bytes). Missing values
/// are NULL; metadata is never NULL.
const migration_0005 = "
ALTER TABLE artifacts ADD COLUMN subtype TEXT;
ALTER TABLE artifacts ADD COLUMN importance TEXT;
ALTER TABLE artifacts ADD COLUMN language TEXT;
ALTER TABLE artifacts ADD COLUMN editorial TEXT;
ALTER TABLE artifacts ADD COLUMN metadata TEXT NOT NULL DEFAULT '{}';
"

/// FR-SRC-002 to FR-SRC-005: an imported conversation is a source of type
/// `conversation`. `content_hash` covers the messages only (speaker, time,
/// text, in order), so the same conversation is found again whatever file
/// it came in; `original` is the text as given, with its own hash. Missing
/// speakers, times, ids and URLs stay NULL.
const migration_0006 = "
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
"

// A span points an artifact at the exact part of a source it came from.
// Offsets are Unicode code points in the message text, end not included.
const migration_0007 = "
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
"

// FR-SRCH-005: search covers sources and imported messages. Sources and
// messages are only ever inserted, so triggers keep the index in the same
// transaction as the row (FR-SRCH-006). Existing rows are indexed here.
const migration_0008 = "
CREATE VIRTUAL TABLE source_search USING fts5(
  title, body, project_id UNINDEXED, source_id UNINDEXED, message_id UNINDEXED
);
CREATE TRIGGER sources_index AFTER INSERT ON sources BEGIN
  INSERT INTO source_search (title, body, project_id, source_id, message_id)
  VALUES (NEW.title, TRIM(COALESCE(NEW.author, '') || ' ' || NEW.notes), NEW.project_id, NEW.id, NULL);
END;
CREATE TRIGGER messages_index AFTER INSERT ON messages BEGIN
  INSERT INTO source_search (title, body, project_id, source_id, message_id)
  SELECT COALESCE(NEW.speaker, ''), NEW.text, s.project_id, NEW.source_id, NEW.id
  FROM sources s WHERE s.id = NEW.source_id;
END;
INSERT INTO source_search (title, body, project_id, source_id, message_id)
  SELECT title, TRIM(COALESCE(author, '') || ' ' || notes), project_id, id, NULL FROM sources;
INSERT INTO source_search (title, body, project_id, source_id, message_id)
  SELECT COALESCE(m.speaker, ''), m.text, s.project_id, m.source_id, m.id
  FROM messages m JOIN sources s ON s.id = m.source_id;
"

/// FR-CMP-001 to 004: compositions arrange references to artifacts. They
/// never copy text. Items are kept by position; `pinned_revision` is NULL
/// when the item follows the artifact's latest revision. `version` counts
/// changes, so two writers cannot overwrite each other unseen.
const migration_0009 = "
ALTER TABLE counters ADD COLUMN last_composition_number INTEGER NOT NULL DEFAULT 0;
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
CREATE TABLE composition_items (
  id TEXT PRIMARY KEY,
  composition_id TEXT NOT NULL REFERENCES compositions(id),
  position INTEGER NOT NULL CHECK (position >= 1),
  artifact_id TEXT NOT NULL REFERENCES artifacts(id),
  pinned_revision INTEGER CHECK (pinned_revision IS NULL OR pinned_revision >= 1),
  note TEXT NOT NULL,
  UNIQUE (composition_id, position),
  FOREIGN KEY (artifact_id, pinned_revision) REFERENCES artifact_revisions(artifact_id, revision)
);
CREATE INDEX composition_items_artifact ON composition_items(artifact_id);
"

/// NFR-008: indexes for large projects. Each capture looks for artifacts
/// with the same text (by hash); without an index that was a full scan, so
/// capture slowed as the project grew (39 ms at 50,000 artifacts). `number`
/// is in the index so the lookup also comes out in order. Doctor and
/// `events --artifact` look up events by aggregate; without an index the
/// doctor checks were quadratic (minutes at 50,000 artifacts).
const migration_0010 = "
CREATE INDEX artifacts_hash ON artifacts(project_id, content_hash, number);
CREATE INDEX domain_events_aggregate ON domain_events(aggregate_id, event_type);
"

/// NFR-008: replacing an artifact's row in the search index looked it up by
/// `artifact_id`, which FTS5 cannot index, so every capture and revision
/// read the whole index (27 MB at 50,000 artifacts). This table remembers
/// each artifact's row in the index. FTS5 keeps its rowids through VACUUM.
const migration_0011 = "
CREATE TABLE artifact_search_rows (
  artifact_id TEXT PRIMARY KEY REFERENCES artifacts(id),
  search_rowid INTEGER NOT NULL UNIQUE
);
INSERT INTO artifact_search_rows (artifact_id, search_rowid)
  SELECT artifact_id, max(rowid) FROM artifact_search GROUP BY artifact_id;
"

/// FR-ENT-001 to FR-ENT-004: entities of the codex, their other names, and
/// which artifacts mention them. Entities have their own number series.
/// `folded` is the name as compared (lower case, spaces squashed), made by
/// the app, because SQLite's lower() only knows ASCII.
const migration_0012 = "
ALTER TABLE counters ADD COLUMN last_entity_number INTEGER NOT NULL DEFAULT 0;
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
CREATE TABLE entity_mentions (
  entity_id TEXT NOT NULL REFERENCES entities(id),
  artifact_id TEXT NOT NULL REFERENCES artifacts(id),
  via TEXT NOT NULL,
  created_at TEXT NOT NULL,
  PRIMARY KEY (entity_id, artifact_id)
);
CREATE INDEX entity_mentions_artifact ON entity_mentions(artifact_id);
"

// Relationships between entities (N8.2; FR-ENT-005, FR-ENT-006). Valid
// times keep the author's text and its lower and upper bounds, so that
// `relation list --at` can filter in SQL. Evidence is an artifact or a
// source, never both.
const migration_0013 = "
ALTER TABLE counters ADD COLUMN last_relationship_number INTEGER NOT NULL DEFAULT 0;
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
"

const migration_0014 = "
ALTER TABLE counters ADD COLUMN last_statement_number INTEGER NOT NULL DEFAULT 0;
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
  updated_at TEXT NOT NULL,
  CHECK ((object_id IS NULL) <> (value IS NULL)),
  UNIQUE (project_id, number)
);
CREATE INDEX statements_subject ON statements(subject_id);
CREATE INDEX statements_object ON statements(object_id);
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
"

const migration_0015 = "
ALTER TABLE counters ADD COLUMN last_author_item_number INTEGER NOT NULL DEFAULT 0;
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
"

const migration_0016 = "
ALTER TABLE counters ADD COLUMN last_proposal_number INTEGER NOT NULL DEFAULT 0;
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
"

const migration_0017 = "
ALTER TABLE counters ADD COLUMN last_policy_number INTEGER NOT NULL DEFAULT 0;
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
"

const migration_0018 = "
ALTER TABLE counters ADD COLUMN last_run_number INTEGER NOT NULL DEFAULT 0;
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
  updated_at TEXT NOT NULL,
  UNIQUE (project_id, number)
);
CREATE INDEX runs_status ON runs(project_id, status);
"

const migration_0019 = "
ALTER TABLE counters ADD COLUMN last_plan_number INTEGER NOT NULL DEFAULT 0;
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
"

/// N11.5 (FR-DEL-002, FR-DEL-003): pairs of artifacts found by fixed rules,
/// held for the author to accept or dismiss. `bases` is a JSON array.
const migration_0025 = "
ALTER TABLE counters ADD COLUMN last_inference_number INTEGER NOT NULL DEFAULT 0;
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
"

const migration_0024 = "
ALTER TABLE counters ADD COLUMN last_subscription_number INTEGER NOT NULL DEFAULT 0;
ALTER TABLE counters ADD COLUMN last_evaluated_seq INTEGER NOT NULL DEFAULT 0;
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
"

const migration_0023 = "
ALTER TABLE counters ADD COLUMN last_opportunity_number INTEGER NOT NULL DEFAULT 0;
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
"

const migration_0022 = "
ALTER TABLE counters ADD COLUMN last_candidate_number INTEGER NOT NULL DEFAULT 0;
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
"

const migration_0021 = "
ALTER TABLE runs ADD COLUMN model TEXT NOT NULL DEFAULT '';
"

const migration_0020 = "
ALTER TABLE counters ADD COLUMN last_feedback_number INTEGER NOT NULL DEFAULT 0;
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
"

/// FR-CMP-005: an item holds an artifact or another composition, never
/// both. SQLite cannot make a column nullable in place, so the table is
/// rebuilt with its rows.
const migration_0026 = "
CREATE TABLE composition_items_new (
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
INSERT INTO composition_items_new (id, composition_id, position, artifact_id, child_id, pinned_revision, note)
  SELECT id, composition_id, position, artifact_id, NULL, pinned_revision, note FROM composition_items;
DROP TABLE composition_items;
ALTER TABLE composition_items_new RENAME TO composition_items;
CREATE INDEX composition_items_artifact ON composition_items(artifact_id);
CREATE INDEX composition_items_child ON composition_items(child_id);
"

/// N12.2 (spec 15.3): how the holder of a belief, or the reader, came to a
/// statement, and who told them. Only belief and reader worlds have one.
const migration_0027 = "
ALTER TABLE statements ADD COLUMN basis TEXT CHECK (basis IS NULL OR basis IN ('told', 'witnessed', 'inferred', 'suspects', 'could_discover'));
ALTER TABLE statements ADD COLUMN told_by_id TEXT REFERENCES entities(id);
"

/// N12.3 (FR-SRCH-007; ADR 0014): the optional index for search by
/// meaning. One vector per artifact and model (`provider/model`), with the
/// revision it was made from. Derived data, like the full-text index: no
/// events, not exported, rebuilt at will.
const migration_0028 = "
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
"

// Sign-in by link for remote mode (N13.2; design/remote-access.md). Not
// part of the novel: no events, never exported. Tokens are kept only as
// their SHA-256 (64 hex digits); times are milliseconds since 1970.
const migration_0029 = "
CREATE TABLE signin_links (
  token_hash TEXT PRIMARY KEY CHECK (length(token_hash) = 64),
  channel TEXT NOT NULL CHECK (channel IN ('email', 'sms', 'whatsapp')),
  address TEXT NOT NULL CHECK (address <> ''),
  created_at INTEGER NOT NULL,
  expires_at INTEGER NOT NULL CHECK (expires_at > created_at),
  used_at INTEGER
);
CREATE INDEX signin_links_address ON signin_links(channel, address);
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
"

// Idempotency keys for commands (FR-EVT-009, N15.3; command_keys.gleam).
// Not part of the novel: no events, never exported. `answer` is the first
// answer as JSON: {"text": ..., "structured": ... or null}.
const migration_0030 = "
CREATE TABLE command_keys (
  idempotency_key TEXT PRIMARY KEY CHECK (length(idempotency_key) BETWEEN 1 AND 200),
  command TEXT NOT NULL CHECK (command <> ''),
  request_hash TEXT NOT NULL CHECK (length(request_hash) = 64),
  answer TEXT NOT NULL CHECK (json_valid(answer)),
  created_at TEXT NOT NULL
);
"

/// FR-PRJ-001: a short name (slug) for each project, apart from its display
/// name. A project made before this step gets its name in lower case with
/// spaces as hyphens; when two such names meet, the later project's slug
/// gets its row number after a hyphen. New slugs are checked in the core
/// (nabokov_core/project.check_slug).
const migration_0031 = "
ALTER TABLE projects ADD COLUMN slug TEXT;
UPDATE projects SET slug = lower(replace(trim(name), ' ', '-'));
UPDATE projects SET slug = slug || '-' || rowid
  WHERE EXISTS (SELECT 1 FROM projects p WHERE p.slug = projects.slug AND p.rowid < projects.rowid);
CREATE UNIQUE INDEX projects_slug ON projects(slug);
"
