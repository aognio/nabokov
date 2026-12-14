//// SQLite storage for projects, artifacts and domain events. Every change
//// to an artifact is written together with its event in one transaction.
import gleam/int
import gleam/list
import gleam/result
import gleam/option.{type Option, None, Some}
import gleam/string
import glust_json
import glust_sqlite.{type Connection, type Value, Int, Null, SqlError, Text}
import nabokov/json_bridge
import nabokov/schema
import nabokov/search_query
import nabokov_core/artifact.{type Artifact, Artifact, DatedReference}
import nabokov_core/author
import nabokov_core/composition.{type Composition, Composition}
import nabokov_core/conversation.{type Imported, type Message}
import nabokov_core/dates
import nabokov_core/details.{type Details, Details}
import nabokov_core/entity.{type Entity}
import nabokov_core/event.{type DomainEvent}
import nabokov_core/ids.{type Reference, ByMachineId, ByNumber}
import nabokov_core/json
import nabokov_core/kinds
import nabokov_core/autonomy.{type Level, type Policy}
import nabokov_core/proposal.{type Proposal}
import nabokov_core/execution.{type Run}
import nabokov_core/plan.{type Plan}
import nabokov_core/feedback.{type Feedback}
import nabokov_core/candidate.{type Candidate}
import nabokov_core/opportunity.{type Opportunity}
import nabokov_core/subscription.{type Subscription}
import nabokov_core/inference.{type Inference}
import nabokov_core/link.{type Link, Link}
import nabokov_core/relationship.{type Relationship}
import nabokov_core/statement.{type Statement}
import nabokov_core/source.{type Source, Source}
import nabokov_core/span.{type Span, Span}
import nabokov_core/world

pub type Project {
  Project(id: String, name: String, created_at: String, slug: String)
}

/// Open the database file and bring its schema up to date.
pub fn open(path: String) -> Result(Connection, String) {
  case glust_sqlite.open(path) {
    Error(SqlError(message)) -> Error("cannot open " <> path <> ": " <> message)
    Ok(db) ->
      case migrate(db) {
        Ok(_) -> Ok(db)
        Error(message) -> Error(message)
      }
  }
}

fn migrate(db: Connection) -> Result(Nil, String) {
  let created =
    glust_sqlite.execute_batch(
      db,
      "CREATE TABLE IF NOT EXISTS schema_migrations (version INTEGER PRIMARY KEY, name TEXT NOT NULL, applied_at TEXT NOT NULL)",
    )
  case created {
    Error(SqlError(message)) -> Error("cannot prepare the database: " <> message)
    Ok(_) -> apply_all(db, schema.migrations())
  }
}

fn apply_all(db: Connection, pending: List(schema.Migration)) -> Result(Nil, String) {
  case pending {
    [] -> Ok(Nil)
    [m, ..rest] -> {
      let done =
        glust_sqlite.query(db, "SELECT 1 FROM schema_migrations WHERE version = ?", [
          Int(m.version),
        ])
      case done {
        Ok([_, ..]) -> apply_all(db, rest)
        Ok([]) -> {
          let applied =
            glust_sqlite.transaction(db, fn(tx) {
              case glust_sqlite.execute_batch(tx, m.sql) {
                Error(e) -> Error(e)
                Ok(_) ->
                  glust_sqlite.execute(
                    tx,
                    "INSERT INTO schema_migrations (version, name, applied_at) VALUES (?, ?, datetime('now'))",
                    [Int(m.version), Text(m.name)],
                  )
              }
            })
          case applied {
            Ok(_) -> apply_all(db, rest)
            Error(SqlError(message)) ->
              Error("migration " <> int.to_string(m.version) <> " failed: " <> message)
          }
        }
        Error(SqlError(message)) -> Error("cannot read migrations: " <> message)
      }
    }
  }
}

pub fn schema_version(db: Connection) -> Int {
  case glust_sqlite.query(db, "SELECT max(version) FROM schema_migrations", []) {
    Ok([[Int(v)]]) -> v
    _ -> 0
  }
}

// Projects ----------------------------------------------------------------

/// Store a new project, its counter and its ProjectCreated event, in one
/// transaction.
pub fn create_project(
  db: Connection,
  id: String,
  slug: String,
  name: String,
  now: String,
  evt: DomainEvent,
) -> Result(Project, String) {
  let inserted =
    glust_sqlite.transaction(db, fn(tx) {
      case
        glust_sqlite.execute(tx, "INSERT INTO projects (id, name, created_at, slug) VALUES (?, ?, ?, ?)", [
          Text(id),
          Text(name),
          Text(now),
          Text(slug),
        ])
      {
        Error(e) -> Error(e)
        Ok(_) ->
          case
            glust_sqlite.execute(tx, "INSERT INTO counters (project_id, last_number) VALUES (?, 0)", [
              Text(id),
            ])
          {
            Error(e) -> Error(e)
            Ok(_) -> append(tx, evt)
          }
      }
    })
  case inserted {
    Ok(_) -> Ok(Project(id, name, now, slug))
    Error(SqlError(message)) ->
      case string.contains(message, "UNIQUE") {
        True ->
          case string.contains(message, "slug") {
            True -> Error("a project with the short name " <> slug <> " already exists")
            False -> Error("a project named " <> name <> " already exists")
          }
        False -> Error("cannot create the project: " <> message)
      }
  }
}

pub fn list_projects(db: Connection) -> Result(List(Project), String) {
  case glust_sqlite.query(db, "SELECT id, name, created_at, slug FROM projects ORDER BY name", []) {
    Error(SqlError(message)) -> Error(message)
    Ok(rows) -> Ok(list.filter_map(rows, to_project))
  }
}

fn to_project(row: List(Value)) -> Result(Project, Nil) {
  case row {
    [Text(id), Text(name), Text(created_at), Text(slug)] -> Ok(Project(id, name, created_at, slug))
    _ -> Error(Nil)
  }
}

/// The project with this short name, or else with this display name.
pub fn find_project(db: Connection, name: String) -> Result(Project, String) {
  case
    glust_sqlite.query(
      db,
      "SELECT id, name, created_at, slug FROM projects WHERE slug = ?1 OR name = ?1 ORDER BY slug = ?1 DESC LIMIT 1",
      [Text(name)],
    )
  {
    Ok([row]) ->
      case to_project(row) {
        Ok(project) -> Ok(project)
        Error(_) -> Error("the project row for " <> name <> " is damaged")
      }
    Ok(_) -> Error("no project named " <> name <> "; create it with: nabokov project create " <> name)
    Error(SqlError(message)) -> Error(message)
  }
}

// Artifacts ----------------------------------------------------------------

/// Reserve the project's next number and store what `build` makes from it,
/// in one transaction. If `build` fails, nothing is stored and the number
/// is not used.
pub fn capture(
  db: Connection,
  project_id: String,
  build: fn(Int) -> Result(#(Artifact, DomainEvent), String),
) -> Result(#(Artifact, DomainEvent), String) {
  capture_with_spans(db, project_id, build, [])
}

/// Like `capture`, and also save source spans of the new artifact, with
/// their events, in the same transaction.
pub fn capture_with_spans(
  db: Connection,
  project_id: String,
  build: fn(Int) -> Result(#(Artifact, DomainEvent), String),
  spans: List(#(Span, DomainEvent)),
) -> Result(#(Artifact, DomainEvent), String) {
  let result =
    glust_sqlite.transaction(db, fn(tx) {
      case
        glust_sqlite.query(tx, "SELECT last_number FROM counters WHERE project_id = ?", [
          Text(project_id),
        ])
      {
        Ok([[Int(last)]]) ->
          case build(last + 1) {
            Error(message) -> Error(SqlError(message))
            Ok(#(a, evt)) ->
              case
                glust_sqlite.execute(
                  tx,
                  "UPDATE counters SET last_number = ? WHERE project_id = ?",
                  [Int(a.number), Text(project_id)],
                )
              {
                Error(e) -> Error(e)
                Ok(_) ->
                  case insert_artifact(tx, a) {
                    Error(e) -> Error(e)
                    Ok(_) ->
                      case append(tx, evt) {
                        Error(e) -> Error(e)
                        Ok(_) ->
                          case insert_spans(tx, spans) {
                            Error(e) -> Error(e)
                            Ok(_) -> Ok(#(a, evt))
                          }
                      }
                  }
              }
          }
        Ok(_) -> Error(SqlError("the project has no number counter"))
        Error(e) -> Error(e)
      }
    })
  case result {
    Ok(value) -> Ok(value)
    Error(SqlError(message)) -> Error(message)
  }
}

/// Append one event on its own, such as a refusal that changes nothing else.
pub fn record_event(db: Connection, evt: DomainEvent) -> Result(Nil, String) {
  case glust_sqlite.transaction(db, fn(tx) { append(tx, evt) }) {
    Ok(_) -> Ok(Nil)
    Error(SqlError(message)) -> Error(message)
  }
}

/// Store a changed artifact and its event, in one transaction.
pub fn update(db: Connection, a: Artifact, evt: DomainEvent) -> Result(Nil, String) {
  update_all(db, [#(a, evt)])
}

/// Save several changes to artifacts in one transaction: all of them or
/// none. Each pair is the artifact after its change and the change's event,
/// in order (FR-MCP-006: one tool call, one outcome).
pub fn update_all(db: Connection, changes: List(#(Artifact, DomainEvent))) -> Result(Nil, String) {
  let result =
    glust_sqlite.transaction(db, fn(tx) {
      list.try_fold(changes, Nil, fn(_, change) { update_in(tx, change.0, change.1) })
    })
  case result {
    Ok(_) -> Ok(Nil)
    Error(SqlError(message)) -> Error(message)
  }
}

fn update_in(tx: Connection, a: Artifact, evt: DomainEvent) -> Result(Nil, glust_sqlite.SqlError) {
  case
    glust_sqlite.execute(
      tx,
      "UPDATE artifacts SET kind = ?, title = ?, content = ?, epistemic = ?, canon = ?, revision = ?, content_hash = ?, tags = ?, dates = ?, updated_at = ?, subtype = ?, importance = ?, language = ?, editorial = ?, metadata = ? WHERE id = ?",
      [
        Text(kinds.kind_code(a.kind)),
        Text(a.title),
        Text(a.content),
        Text(kinds.epistemic_code(a.epistemic)),
        Text(kinds.canon_code(a.canon)),
        Int(a.revision),
        Text(a.content_hash),
        Text(tags_text(a)),
        Text(dates_text(a)),
        Text(a.updated_at),
        ..list.append(details_values(a.details), [Text(a.id)])
      ],
    )
  {
    Error(e) -> Error(e)
    Ok(_) ->
      case write_revision_and_search(tx, a, kinds.actor_code(evt.actor)) {
        Error(e) -> Error(e)
        Ok(_) ->
          case append(tx, evt) {
            Error(e) -> Error(e)
            Ok(_) -> Ok(Nil)
          }
      }
  }
}

fn insert_artifact(tx: Connection, a: Artifact) -> Result(Int, glust_sqlite.SqlError) {
  case
    glust_sqlite.execute(
      tx,
      "INSERT INTO artifacts (id, project_id, number, kind, title, content, epistemic, canon, revision, content_hash, tags, dates, created_by, created_at, updated_at, subtype, importance, language, editorial, metadata) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
      [
        Text(a.id),
        Text(a.project_id),
        Int(a.number),
        Text(kinds.kind_code(a.kind)),
        Text(a.title),
        Text(a.content),
        Text(kinds.epistemic_code(a.epistemic)),
        Text(kinds.canon_code(a.canon)),
        Int(a.revision),
        Text(a.content_hash),
        Text(tags_text(a)),
        Text(dates_text(a)),
        Text(a.created_by),
        Text(a.created_at),
        Text(a.updated_at),
        ..details_values(a.details)
      ],
    )
  {
    Error(e) -> Error(e)
    Ok(_) -> write_revision_and_search(tx, a, a.created_by)
  }
}

/// Keep every revision's text, and keep the search index on the latest.
fn write_revision_and_search(
  tx: Connection,
  a: Artifact,
  actor: String,
) -> Result(Int, glust_sqlite.SqlError) {
  case
    glust_sqlite.execute(
      tx,
      "INSERT OR IGNORE INTO artifact_revisions (artifact_id, revision, title, content, content_hash, created_at, created_by) VALUES (?, ?, ?, ?, ?, ?, ?)",
      [
        Text(a.id),
        Int(a.revision),
        Text(a.title),
        Text(a.content),
        Text(a.content_hash),
        Text(a.updated_at),
        Text(actor),
      ],
    )
  {
    Error(e) -> Error(e)
    Ok(_) ->
      // artifact_search_rows says which index row is this artifact's, so
      // the old row is found without reading the whole index (NFR-008).
      case
        glust_sqlite.execute(
          tx,
          "DELETE FROM artifact_search WHERE rowid = (SELECT search_rowid FROM artifact_search_rows WHERE artifact_id = ?)",
          [Text(a.id)],
        )
      {
        Error(e) -> Error(e)
        Ok(_) ->
          case
            glust_sqlite.execute(
              tx,
              "INSERT INTO artifact_search (title, content, artifact_id) VALUES (?, ?, ?)",
              [Text(a.title), Text(a.content), Text(a.id)],
            )
          {
            Error(e) -> Error(e)
            Ok(_) ->
              glust_sqlite.execute(
                tx,
                "INSERT OR REPLACE INTO artifact_search_rows (artifact_id, search_rowid) VALUES (?, last_insert_rowid())",
                [Text(a.id)],
              )
          }
      }
  }
}

fn append(tx: Connection, evt: DomainEvent) -> Result(Int, glust_sqlite.SqlError) {
  let causation = case evt.causation_id {
    option.Some(id) -> Text(id)
    option.None -> Null
  }
  glust_sqlite.execute(
    tx,
    "INSERT INTO domain_events (id, event_type, project_id, aggregate_id, actor, occurred_at, schema_version, correlation_id, causation_id, payload) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
    [
      Text(evt.id),
      Text(evt.event_type),
      Text(evt.project_id),
      Text(evt.aggregate_id),
      Text(kinds.actor_code(evt.actor)),
      Text(evt.occurred_at),
      Int(evt.schema_version),
      Text(evt.correlation_id),
      causation,
      Text(json.to_string(evt.payload)),
    ],
  )
}

fn tags_text(a: Artifact) -> String {
  json.to_string(json.string_list(list.map(a.tags, artifact.tag_code)))
}

fn dates_text(a: Artifact) -> String {
  json.to_string(
    json.JArray(
      list.map(a.dates, fn(d) {
        json.JArray([
          json.JString(artifact.dimension_code(d.dimension)),
          json.JString(dates.to_code(d.date)),
        ])
      }),
    ),
  )
}

const columns = "id, project_id, number, kind, title, content, epistemic, canon, revision, content_hash, tags, dates, created_by, created_at, updated_at, subtype, importance, language, editorial, metadata"

pub fn get(db: Connection, project_id: String, reference: Reference) -> Result(Artifact, String) {
  let #(where, key) = case reference {
    ByNumber(n) -> #("number = ?", Int(n))
    ByMachineId(id) -> #("id = ?", Text(id))
  }
  case
    glust_sqlite.query(
      db,
      "SELECT " <> columns <> " FROM artifacts WHERE project_id = ? AND " <> where,
      [Text(project_id), key],
    )
  {
    Ok([row]) -> to_artifact(row)
    Ok(_) -> Error("no artifact " <> describe(reference) <> " in this project")
    Error(SqlError(message)) -> Error(message)
  }
}

fn describe(reference: Reference) -> String {
  case reference {
    ByNumber(n) -> ids.format_number(n)
    ByMachineId(id) -> id
  }
}

/// Artifacts of a project whose current text has this hash, oldest first.
pub fn with_hash(db: Connection, project_id: String, hash: String) -> Result(List(Artifact), String) {
  case
    glust_sqlite.query(
      db,
      "SELECT " <> columns <> " FROM artifacts WHERE project_id = ? AND content_hash = ? ORDER BY number",
      [Text(project_id), Text(hash)],
    )
  {
    Error(SqlError(message)) -> Error(message)
    Ok(rows) -> all_artifacts(rows, [])
  }
}

/// Artifacts of a project, oldest first. `kind` "" means every kind.
pub fn list_artifacts(db: Connection, project_id: String, kind: String) -> Result(List(Artifact), String) {
  let #(filter, params) = case kind {
    "" -> #("", [Text(project_id)])
    _ -> #(" AND kind = ?", [Text(project_id), Text(kind)])
  }
  case
    glust_sqlite.query(
      db,
      "SELECT " <> columns <> " FROM artifacts WHERE project_id = ?" <> filter <> " ORDER BY number",
      params,
    )
  {
    Error(SqlError(message)) -> Error(message)
    Ok(rows) -> all_artifacts(rows, [])
  }
}

/// Full-text search over titles and contents, best match first.
/// The author's words are made safe for FTS5 first (see `search_query`), so
/// `half-burned` or `keeper's` search for those words instead of failing.
/// A search result: the artifact and a short piece of the matching text,
/// with the matched words in [brackets] (FR-SRCH-002).
pub type Hit {
  Hit(artifact: Artifact, snippet: String)
}

/// The best `limit` hits, best first; a negative limit means all of them.
pub fn search(db: Connection, project_id: String, words: String, limit: Int) -> Result(List(Hit), String) {
  case search_query.to_fts(words) {
    Error(Nil) -> Ok([])
    Ok(query) -> run_search(db, project_id, query, limit)
  }
}

/// How many artifacts in the project match, counting no further than
/// `cap`. A full count of a common word would read every match (63 ms at
/// 50,000 artifacts); a capped count stops early.
pub fn count_hits(db: Connection, project_id: String, words: String, cap: Int) -> Result(Int, String) {
  case search_query.to_fts(words) {
    Error(Nil) -> Ok(0)
    Ok(query) ->
      case
        glust_sqlite.query(
          db,
          "SELECT count(*) FROM (SELECT 1 FROM artifact_search s JOIN artifacts a ON a.id = s.artifact_id WHERE artifact_search MATCH ? AND a.project_id = ? LIMIT ?)",
          [Text(query), Text(project_id), Int(cap)],
        )
      {
        Ok([[Int(n)]]) -> Ok(n)
        Ok(_) -> Error("unexpected result when counting search hits")
        Error(SqlError(message)) -> Error("search failed: " <> message)
      }
  }
}

fn run_search(db: Connection, project_id: String, query: String, limit: Int) -> Result(List(Hit), String) {
  case
    glust_sqlite.query(
      db,
      "SELECT "
        <> qualified_columns()
        // Column -1: FTS5 picks the column (title or text) that matched best.
        <> ", snippet(artifact_search, -1, '[', ']', '...', 10)"
        <> " FROM artifact_search s JOIN artifacts a ON a.id = s.artifact_id WHERE artifact_search MATCH ? AND a.project_id = ? ORDER BY rank LIMIT ?",
      [Text(query), Text(project_id), Int(limit)],
    )
  {
    Error(SqlError(message)) -> Error("search failed: " <> message)
    Ok(rows) -> all_hits(rows, [])
  }
}

/// A search hit in a source: the source itself (its title, author or
/// notes), or one message of an imported conversation (FR-SRCH-005).
pub type SourceHit {
  SourceHit(
    source_id: String,
    number: Int,
    title: String,
    source_type: String,
    message_id: Option(String),
    position: Option(Int),
    speaker: Option(String),
    snippet: String,
  )
}

/// Full-text search over source titles, authors and notes, and over the
/// messages of imported conversations, best match first.
pub fn search_sources(db: Connection, project_id: String, words: String) -> Result(List(SourceHit), String) {
  case search_query.to_fts(words) {
    Error(Nil) -> Ok([])
    Ok(query) ->
      case
        glust_sqlite.query(
          db,
          "SELECT src.id, src.number, src.title, src.source_type, m.id, m.position, m.speaker, snippet(source_search, -1, '[', ']', '...', 10)"
            <> " FROM source_search x JOIN sources src ON src.id = x.source_id LEFT JOIN messages m ON m.id = x.message_id"
            <> " WHERE source_search MATCH ? AND x.project_id = ? ORDER BY rank",
          [Text(query), Text(project_id)],
        )
      {
        Error(SqlError(message)) -> Error("search failed: " <> message)
        Ok(rows) ->
          case list.try_map(rows, to_source_hit) {
            Ok(hits) -> Ok(hits)
            Error(Nil) -> Error("unexpected row in source search results")
          }
      }
  }
}

fn to_source_hit(row: List(Value)) -> Result(SourceHit, Nil) {
  case row {
    [Text(id), Int(number), Text(title), Text(source_type), message_id, position, speaker, Text(snippet)] ->
      Ok(SourceHit(
        source_id: id,
        number: number,
        title: title,
        source_type: source_type,
        message_id: optional_text(message_id),
        position: optional_int(position),
        speaker: optional_text(speaker),
        snippet: snippet,
      ))
    _ -> Error(Nil)
  }
}

fn all_hits(rows: List(List(Value)), done: List(Hit)) -> Result(List(Hit), String) {
  // One pass (see all_sources on G0.31).
  let hits =
    list.try_map(rows, fn(row) {
      // The snippet is the last column; the artifact's columns come first.
      case list.reverse(row) {
        [Text(snippet), ..columns_reversed] ->
          case to_artifact(list.reverse(columns_reversed)) {
            Ok(a) -> Ok(Hit(a, snippet))
            Error(e) -> Error(e)
          }
        _ -> Error("unexpected row in search results")
      }
    })
  case hits {
    Ok(found) -> Ok(list.append(list.reverse(done), found))
    Error(e) -> Error(e)
  }
}

fn qualified_columns() -> String {
  string.split(columns, ", ")
  |> list.map(fn(c) { "a." <> c })
  |> string.join(", ")
}

// Glust stores a Gleam list as a Rust Vec, so `[row, ..rest]` copies the
// rest on every step and a hand-written loop is quadratic (G0.31).
// list.try_map runs in one pass.
fn all_artifacts(rows: List(List(Value)), acc: List(Artifact)) -> Result(List(Artifact), String) {
  case list.try_map(rows, to_artifact) {
    Ok(artifacts) -> Ok(list.append(list.reverse(acc), artifacts))
    Error(e) -> Error(e)
  }
}

fn to_artifact(row: List(Value)) -> Result(Artifact, String) {
  case row {
    [
      Text(id),
      Text(project_id),
      Int(number),
      Text(kind),
      Text(title),
      Text(content),
      Text(epistemic),
      Text(canon),
      Int(revision),
      Text(content_hash),
      Text(tags),
      Text(dated),
      Text(created_by),
      Text(created_at),
      Text(updated_at),
      subtype,
      importance,
      language,
      editorial,
      Text(metadata),
    ] ->
      case
        kinds.parse_kind(kind),
        kinds.parse_epistemic(epistemic),
        kinds.parse_canon(canon),
        parse_tags(tags),
        parse_dates(dated),
        parse_details(subtype, importance, language, editorial, metadata)
      {
        Ok(k), Ok(e), Ok(c), Ok(t), Ok(d), Ok(extra) ->
          Ok(Artifact(
            id,
            project_id,
            number,
            k,
            title,
            content,
            e,
            c,
            revision,
            content_hash,
            t,
            d,
            created_by,
            created_at,
            updated_at,
            extra,
          ))
        _, _, _, _, _, _ -> Error("the stored artifact " <> id <> " is damaged")
      }
    _ -> Error("an artifact row has an unexpected shape")
  }
}

/// The details columns, in the order of `columns`.
fn details_values(d: Details) -> List(Value) {
  [
    text_or_null(d.subtype),
    text_or_null(option.map(d.importance, details.importance_code)),
    text_or_null(d.language),
    text_or_null(option.map(d.editorial, details.editorial_code)),
    Text(json.to_string(d.metadata)),
  ]
}

fn text_or_null(value: Option(String)) -> Value {
  case value {
    Some(text) -> Text(text)
    None -> Null
  }
}

fn stored_text(value: Value) -> Result(Option(String), Nil) {
  case value {
    Text(text) -> Ok(Some(text))
    Null -> Ok(None)
    _ -> Error(Nil)
  }
}

fn stored_code(value: Value, parse: fn(String) -> Result(a, String)) -> Result(Option(a), Nil) {
  case stored_text(value) {
    Ok(Some(code)) ->
      case parse(code) {
        Ok(parsed) -> Ok(Some(parsed))
        Error(_) -> Error(Nil)
      }
    Ok(None) -> Ok(None)
    Error(_) -> Error(Nil)
  }
}

fn parse_details(
  subtype: Value,
  importance: Value,
  language: Value,
  editorial: Value,
  metadata: String,
) -> Result(Details, Nil) {
  case
    stored_text(subtype),
    stored_code(importance, details.parse_importance),
    stored_text(language),
    stored_code(editorial, details.parse_editorial),
    json_bridge.parse(metadata)
  {
    Ok(s), Ok(i), Ok(l), Ok(e), Ok(m) -> Ok(Details(s, i, l, e, m))
    _, _, _, _, _ -> Error(Nil)
  }
}

fn parse_tags(text: String) -> Result(List(artifact.Tag), Nil) {
  case glust_json.parse(text) {
    Error(_) -> Error(Nil)
    Ok(value) ->
      case glust_json.as_list(value) {
        Error(_) -> Error(Nil)
        Ok(items) ->
          list.fold(items, Ok([]), fn(acc, item) {
            case acc, glust_json.as_string(item) {
              Ok(tags), Ok(code) ->
                case artifact.parse_tag(code) {
                  Ok(tag) -> Ok(list.append(tags, [tag]))
                  Error(_) -> Error(Nil)
                }
              _, _ -> Error(Nil)
            }
          })
      }
  }
}

fn parse_dates(text: String) -> Result(List(artifact.DatedReference), Nil) {
  case glust_json.parse(text) {
    Error(_) -> Error(Nil)
    Ok(value) ->
      case glust_json.as_list(value) {
        Error(_) -> Error(Nil)
        Ok(items) ->
          list.fold(items, Ok([]), fn(acc, item) {
            case acc, glust_json.as_list(item) {
              Ok(found), Ok([dimension, date]) ->
                case glust_json.as_string(dimension), glust_json.as_string(date) {
                  Ok(dim_code), Ok(date_code) ->
                    case artifact.parse_dimension(dim_code), dates.parse(date_code) {
                      Ok(dim), Ok(d) -> Ok(list.append(found, [DatedReference(dim, d)]))
                      _, _ -> Error(Nil)
                    }
                  _, _ -> Error(Nil)
                }
              _, _ -> Error(Nil)
            }
          })
      }
  }
}

pub fn count_events(db: Connection, project_id: String) -> Int {
  case
    glust_sqlite.query(db, "SELECT count(*) FROM domain_events WHERE project_id = ?", [
      Text(project_id),
    ])
  {
    Ok([[Int(n)]]) -> n
    _ -> 0
  }
}

// Revisions ------------------------------------------------------------------

/// One stored version of an artifact's title and text (FR-REV-002).
pub type Revision {
  Revision(
    revision: Int,
    title: String,
    content: String,
    content_hash: String,
    created_by: String,
    created_at: String,
  )
}

/// Every revision of an artifact, oldest first.
pub fn revisions(db: Connection, artifact_id: String) -> Result(List(Revision), String) {
  case
    glust_sqlite.query(
      db,
      "SELECT revision, title, content, content_hash, created_by, created_at FROM artifact_revisions WHERE artifact_id = ? ORDER BY revision",
      [Text(artifact_id)],
    )
  {
    Error(SqlError(message)) -> Error(message)
    Ok(rows) -> all_revisions(rows, [])
  }
}

fn all_revisions(rows: List(List(Value)), done: List(Revision)) -> Result(List(Revision), String) {
  case rows {
    [] -> Ok(list.reverse(done))
    [[Int(n), Text(title), Text(content), Text(hash), Text(by), Text(at)], ..rest] ->
      all_revisions(rest, [Revision(n, title, content, hash, by, at), ..done])
    _ -> Error("unexpected row in artifact_revisions")
  }
}

// Events ---------------------------------------------------------------------

/// One entry of the append-only log, as `events` shows it (FR-EVT-004).
/// `subject` is the current alias of the artifact or source the event is
/// about, or "" when it is about neither.
pub type LoggedEvent {
  LoggedEvent(
    seq: Int,
    event_type: String,
    subject: String,
    actor: String,
    occurred_at: String,
    payload: String,
  )
}

/// Events of a project, oldest first; only one artifact's when
/// `artifact_id` is not "".
pub fn events(db: Connection, project_id: String, artifact_id: String) -> Result(List(LoggedEvent), String) {
  let #(only, params) = case artifact_id {
    "" -> #("", [Text(project_id)])
    id -> #(" AND e.aggregate_id = ?", [Text(project_id), Text(id)])
  }
  case
    glust_sqlite.query(
      db,
      "SELECT e.seq, e.event_type, COALESCE(a.kind, CASE WHEN s.id IS NULL THEN NULL ELSE 'source' END), COALESCE(a.number, s.number), e.actor, e.occurred_at, e.payload FROM domain_events e LEFT JOIN artifacts a ON a.id = e.aggregate_id LEFT JOIN sources s ON s.id = e.aggregate_id WHERE e.project_id = ?"
        <> only
        <> " ORDER BY e.seq",
      params,
    )
  {
    Error(SqlError(message)) -> Error(message)
    Ok(rows) -> all_events(rows, [])
  }
}

fn all_events(rows: List(List(Value)), done: List(LoggedEvent)) -> Result(List(LoggedEvent), String) {
  case rows {
    [] -> Ok(list.reverse(done))
    [[Int(seq), Text(event_type), kind, number, Text(actor), Text(at), Text(payload)], ..rest] ->
      all_events(rest, [
        LoggedEvent(seq, event_type, subject(kind, number), actor, at, payload),
        ..done
      ])
    _ -> Error("unexpected row in domain_events")
  }
}

fn subject(kind: Value, number: Value) -> String {
  case kind, number {
    Text("source"), Int(n) -> source.prefix <> "-" <> ids.format_number(n)
    Text(code), Int(n) ->
      case kinds.parse_kind(code) {
        Ok(k) -> ids.alias(k, n)
        Error(_) -> ""
      }
    _, _ -> ""
  }
}

// Links ----------------------------------------------------------------------

/// Store a new link and its event, in one transaction.
pub fn add_link(db: Connection, l: Link, evt: DomainEvent) -> Result(Nil, String) {
  let result = glust_sqlite.transaction(db, fn(tx) { insert_link(tx, l, evt) })
  case result {
    Ok(_) -> Ok(Nil)
    Error(SqlError(message)) -> Error(message)
  }
}

fn insert_link(tx: Connection, l: Link, evt: DomainEvent) -> Result(Int, glust_sqlite.SqlError) {
  case
    glust_sqlite.execute(
      tx,
      "INSERT INTO links (id, project_id, from_id, to_id, link_type, note, epistemic, created_by, created_at, closed_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, NULL)",
      [
        Text(l.id),
        Text(l.project_id),
        Text(l.from_id),
        Text(l.to_id),
        Text(link.type_code(l.link_type)),
        Text(l.note),
        Text(kinds.epistemic_code(l.epistemic)),
        Text(l.created_by),
        Text(l.created_at),
      ],
    )
  {
    Error(e) -> Error(e)
    Ok(_) -> append(tx, evt)
  }
}

/// Save a batch of new artifacts and their links in one transaction
/// (FR-MCP-003). `build` gets the first free number and returns the plan;
/// the counter is raised past the last artifact. If `build` refuses or any
/// write fails, nothing is saved and no number is used.
pub fn capture_batch(
  db: Connection,
  project_id: String,
  build: fn(Int) -> Result(#(List(#(Artifact, DomainEvent)), List(#(Link, DomainEvent))), String),
  spans: List(#(Span, DomainEvent)),
) -> Result(List(Artifact), String) {
  let result =
    glust_sqlite.transaction(db, fn(tx) {
      case
        glust_sqlite.query(tx, "SELECT last_number FROM counters WHERE project_id = ?", [
          Text(project_id),
        ])
      {
        Ok([[Int(last)]]) ->
          case build(last + 1) {
            Error(message) -> Error(SqlError(message))
            Ok(#(artifacts, links)) -> {
              let saved =
                list.try_fold(artifacts, Nil, fn(_, pair) {
                  case insert_artifact(tx, pair.0) {
                    Error(e) -> Error(e)
                    Ok(_) -> result_nil(append(tx, pair.1))
                  }
                })
              let linked = case saved {
                Error(e) -> Error(e)
                Ok(_) -> list.try_fold(links, Nil, fn(_, pair) { result_nil(insert_link(tx, pair.0, pair.1)) })
              }
              let linked = case linked {
                Error(e) -> Error(e)
                Ok(_) -> insert_spans(tx, spans)
              }
              case linked {
                Error(e) -> Error(e)
                Ok(_) ->
                  case
                    glust_sqlite.execute(tx, "UPDATE counters SET last_number = ? WHERE project_id = ?", [
                      Int(last + list.length(artifacts)),
                      Text(project_id),
                    ])
                  {
                    Error(e) -> Error(e)
                    Ok(_) -> Ok(list.map(artifacts, fn(pair) { pair.0 }))
                  }
              }
            }
          }
        Ok(_) -> Error(SqlError("the project has no number counter"))
        Error(e) -> Error(e)
      }
    })
  case result {
    Ok(value) -> Ok(value)
    Error(SqlError(message)) -> Error(message)
  }
}

fn result_nil(outcome: Result(a, glust_sqlite.SqlError)) -> Result(Nil, glust_sqlite.SqlError) {
  case outcome {
    Ok(_) -> Ok(Nil)
    Error(e) -> Error(e)
  }
}

/// Mark a link closed and record the event, in one transaction.
pub fn close_link(db: Connection, l: Link, evt: DomainEvent) -> Result(Nil, String) {
  let closed_at = case l.closed_at {
    option.Some(at) -> Text(at)
    option.None -> Null
  }
  let result =
    glust_sqlite.transaction(db, fn(tx) {
      case
        glust_sqlite.execute(tx, "UPDATE links SET closed_at = ? WHERE id = ?", [
          closed_at,
          Text(l.id),
        ])
      {
        Error(e) -> Error(e)
        Ok(_) -> append(tx, evt)
      }
    })
  case result {
    Ok(_) -> Ok(Nil)
    Error(SqlError(message)) -> Error(message)
  }
}

/// Every link that starts or ends at an artifact, open and closed, oldest
/// first.
pub fn links_of(db: Connection, artifact_id: String) -> Result(List(Link), String) {
  case
    glust_sqlite.query(
      db,
      "SELECT id, project_id, from_id, to_id, link_type, note, epistemic, created_by, created_at, closed_at FROM links WHERE from_id = ? OR to_id = ? ORDER BY created_at, id",
      [Text(artifact_id), Text(artifact_id)],
    )
  {
    Error(SqlError(message)) -> Error(message)
    Ok(rows) -> all_links(rows, [])
  }
}

fn all_links(rows: List(List(Value)), done: List(Link)) -> Result(List(Link), String) {
  case rows {
    [] -> Ok(list.reverse(done))
    [
      [
        Text(id),
        Text(project_id),
        Text(from_id),
        Text(to_id),
        Text(type_code),
        Text(note),
        Text(epistemic_code),
        Text(by),
        Text(at),
        closed,
      ],
      ..rest
    ] ->
      case link.parse_type(type_code), kinds.parse_epistemic(epistemic_code) {
        Ok(t), Ok(e) -> {
          let closed_at = case closed {
            Text(when) -> option.Some(when)
            _ -> option.None
          }
          all_links(rest, [
            Link(id, project_id, from_id, to_id, t, note, e, by, at, closed_at),
            ..done
          ])
        }
        _, _ -> Error("unreadable link " <> id)
      }
    _ -> Error("unexpected row in links")
  }
}

/// Every link of a project, open and closed.
pub fn project_links(db: Connection, project_id: String) -> Result(List(Link), String) {
  case
    glust_sqlite.query(
      db,
      "SELECT id, project_id, from_id, to_id, link_type, note, epistemic, created_by, created_at, closed_at FROM links WHERE project_id = ? ORDER BY created_at, id",
      [Text(project_id)],
    )
  {
    Error(SqlError(message)) -> Error(message)
    Ok(rows) -> all_links(rows, [])
  }
}

/// The current alias of an artifact, by machine id, for showing links.
pub fn alias_of(db: Connection, artifact_id: String) -> String {
  case
    glust_sqlite.query(db, "SELECT kind, number FROM artifacts WHERE id = ?", [
      Text(artifact_id),
    ])
  {
    Ok([[kind, number]]) -> subject(kind, number)
    _ -> artifact_id
  }
}

// Sources --------------------------------------------------------------------

/// Reserve the project's next source number and store what `build` makes
/// from it, with its event, in one transaction. If `build` fails, nothing is
/// stored and the number is not used.
pub fn register_source(
  db: Connection,
  project_id: String,
  build: fn(Int) -> Result(#(Source, DomainEvent), String),
) -> Result(#(Source, DomainEvent), String) {
  let result =
    glust_sqlite.transaction(db, fn(tx) {
      case
        glust_sqlite.query(tx, "SELECT last_source_number FROM counters WHERE project_id = ?", [
          Text(project_id),
        ])
      {
        Ok([[Int(last)]]) ->
          case build(last + 1) {
            Error(message) -> Error(SqlError(message))
            Ok(#(s, evt)) ->
              case
                glust_sqlite.execute(
                  tx,
                  "UPDATE counters SET last_source_number = ? WHERE project_id = ?",
                  [Int(s.number), Text(project_id)],
                )
              {
                Error(e) -> Error(e)
                Ok(_) ->
                  case insert_source(tx, s) {
                    Error(e) -> Error(e)
                    Ok(_) ->
                      case append(tx, evt) {
                        Error(e) -> Error(e)
                        Ok(_) -> Ok(#(s, evt))
                      }
                  }
              }
          }
        Ok(_) -> Error(SqlError("the project has no number counter"))
        Error(e) -> Error(e)
      }
    })
  case result {
    Ok(value) -> Ok(value)
    Error(SqlError(message)) -> Error(message)
  }
}

fn insert_source(tx: Connection, s: Source) {
  glust_sqlite.execute(
    tx,
    "INSERT INTO sources (id, project_id, number, title, source_type, author, date_code, url, notes, created_by, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
    [
      Text(s.id),
      Text(s.project_id),
      Int(s.number),
      Text(s.title),
      Text(source.type_code(s.source_type)),
      maybe_text(s.author),
      case s.date {
        option.Some(d) -> Text(dates.to_code(d))
        option.None -> Null
      },
      maybe_text(s.url),
      Text(s.notes),
      Text(s.created_by),
      Text(s.created_at),
    ],
  )
}

fn maybe_text(value: option.Option(String)) -> Value {
  case value {
    option.Some(v) -> Text(v)
    option.None -> Null
  }
}

const source_columns = "id, project_id, number, title, source_type, author, date_code, url, notes, created_by, created_at"

pub fn get_source(db: Connection, project_id: String, reference: source.Reference) -> Result(Source, String) {
  let #(where, key, shown) = case reference {
    source.ByNumber(n) -> #("number = ?", Int(n), source.prefix <> "-" <> ids.format_number(n))
    source.ByMachineId(id) -> #("id = ?", Text(id), id)
  }
  case
    glust_sqlite.query(
      db,
      "SELECT " <> source_columns <> " FROM sources WHERE project_id = ? AND " <> where,
      [Text(project_id), key],
    )
  {
    Ok([row]) -> to_source(row)
    Ok(_) -> Error("no source " <> shown <> " in this project")
    Error(SqlError(message)) -> Error(message)
  }
}

/// Sources of a project by number.
pub fn list_sources(db: Connection, project_id: String) -> Result(List(Source), String) {
  case
    glust_sqlite.query(
      db,
      "SELECT " <> source_columns <> " FROM sources WHERE project_id = ? ORDER BY number",
      [Text(project_id)],
    )
  {
    Error(SqlError(message)) -> Error(message)
    Ok(rows) -> all_sources(rows, [])
  }
}

// Glust stores a Gleam list as a Rust Vec, so `[row, ..rest]` copies the
// rest on every step and a hand-written loop is quadratic (G0.31).
// list.try_map runs in one pass.
fn all_sources(rows: List(List(Value)), done: List(Source)) -> Result(List(Source), String) {
  case list.try_map(rows, to_source) {
    Ok(sources) -> Ok(list.append(list.reverse(done), sources))
    Error(message) -> Error(message)
  }
}

fn to_source(row: List(Value)) -> Result(Source, String) {
  case row {
    [
      Text(id),
      Text(project_id),
      Int(number),
      Text(title),
      Text(type_code),
      author,
      date_code,
      url,
      Text(notes),
      Text(by),
      Text(at),
    ] -> {
      let date = case date_code {
        Text(code) ->
          case dates.parse(code) {
            Ok(d) -> Ok(option.Some(d))
            Error(message) -> Error(message)
          }
        _ -> Ok(option.None)
      }
      case source.parse_type(type_code), date {
        Ok(t), Ok(d) ->
          Ok(Source(id, project_id, number, title, t, optional_text(author), d, optional_text(url), notes, by, at))
        Error(message), _ -> Error(message)
        _, Error(message) -> Error("source " <> id <> " has a damaged date: " <> message)
      }
    }
    _ -> Error("unexpected row in sources")
  }
}

fn optional_text(value: Value) -> option.Option(String) {
  case value {
    Text(v) -> option.Some(v)
    _ -> option.None
  }
}

// Backup and health -----------------------------------------------------------

/// FR-EXP-001: a consistent copy of the whole database, made by SQLite while
/// the database may be in use. The target must not exist yet.
pub fn backup_into(db: Connection, path: String) -> Result(Nil, String) {
  case glust_sqlite.execute(db, "VACUUM INTO ?", [Text(path)]) {
    Ok(_) -> Ok(Nil)
    Error(SqlError(message)) -> Error("cannot write the backup " <> path <> ": " <> message)
  }
}

/// One line of the `doctor` report. `skipped` means the check does not
/// apply to this schema version.
pub type Finding {
  Passed(check: String)
  Fault(check: String, detail: String)
  Skipped(check: String, reason: String)
}

/// FR-EVT-006 (N15.7): every migration up to this program's is recorded,
/// each once.
fn migrations_applied(db: Connection, latest: Int) -> Finding {
  let name = "migrations 1 to " <> int.to_string(latest) <> ", each once"
  case
    glust_sqlite.query(
      db,
      "SELECT count(*), count(DISTINCT version), coalesce(min(version), 0), coalesce(max(version), 0) FROM schema_migrations",
      [],
    )
  {
    Ok([[Int(n), Int(distinct), Int(low), Int(high)]]) if n == latest && distinct == latest && low == 1 && high == latest ->
      Passed(name)
    Ok([[Int(n), Int(distinct), _, _]]) if n != distinct -> Fault(name, "a migration is recorded twice")
    Ok([[Int(n), _, _, _]]) -> Fault(name, int.to_string(n) <> " recorded")
    Ok(_) -> Fault(name, "unexpected answer")
    Error(SqlError(message)) -> Fault(name, message)
  }
}

/// FR-EVT-006 (N15.7): the database is in WAL mode, so readers and the
/// writer do not block each other.
fn journal_mode(db: Connection) -> Finding {
  case glust_sqlite.query(db, "PRAGMA journal_mode", []) {
    Ok([[Text("wal")]]) -> Passed("journal mode wal")
    // A backup is written by VACUUM INTO, which leaves it in the default
    // mode; the program sets WAL again when it opens it to write.
    Ok([[Text("delete")]]) ->
      Skipped("journal mode wal", "not set yet (a backup or a copy); it is set when Nabokov opens it to write")
    Ok([[Text("memory")]]) -> Skipped("journal mode wal", "an in-memory database has no journal file")
    Ok([[Text(mode)]]) -> Fault("journal mode wal", "the journal mode is " <> mode)
    Ok(_) -> Fault("journal mode wal", "unexpected answer")
    Error(SqlError(message)) -> Fault("journal mode wal", message)
  }
}

pub fn is_fault(f: Finding) -> Bool {
  case f {
    Fault(_, _) -> True
    _ -> False
  }
}

/// FR-EVT-008: SQLite's own integrity check, then Nabokov's rules: human
/// numbers unique and below the counter, every artifact and source has the
/// event that created it, no link points at a missing artifact, and the
/// schema is one this program knows.
pub fn doctor(db: Connection) -> List(Finding) {
  let latest = list.length(schema.migrations())
  let version = schema_version(db)
  [
    integrity(db),
    case version {
      v if v > latest ->
        Fault("schema", "version " <> int.to_string(v) <> " is newer than this program (" <> int.to_string(latest) <> ")")
      v if v == 0 -> Fault("schema", "no schema_migrations table: not a Nabokov database")
      _ -> Passed("schema")
    },
    migrations_applied(db, latest),
    journal_mode(db),
    zero(db, "foreign keys", "SELECT count(*) FROM pragma_foreign_key_check", "rows point at missing rows"),
    zero(
      db,
      "artifact numbers unique",
      "SELECT count(*) FROM (SELECT project_id, number FROM artifacts GROUP BY project_id, number HAVING count(*) > 1)",
      "numbers used twice",
    ),
    zero(
      db,
      "every artifact in the search index once",
      "SELECT (SELECT count(*) FROM artifacts a WHERE NOT EXISTS (SELECT 1 FROM artifact_search_rows r JOIN artifact_search s ON s.rowid = r.search_rowid WHERE r.artifact_id = a.id AND s.artifact_id = a.id))"
        <> " + (SELECT count(*) FROM artifact_search s WHERE s.rowid NOT IN (SELECT search_rowid FROM artifact_search_rows))",
      "artifacts missing from the search index, or extra index rows",
    ),
    zero(
      db,
      "artifact numbers within counter",
      "SELECT count(*) FROM artifacts a JOIN counters c ON c.project_id = a.project_id WHERE a.number > c.last_number",
      "artifacts above their project's counter",
    ),
    zero(
      db,
      "artifacts match events",
      "SELECT count(*) FROM artifacts a WHERE NOT EXISTS (SELECT 1 FROM domain_events e WHERE e.aggregate_id = a.id AND e.event_type = 'ArtifactCaptured')",
      "artifacts without an ArtifactCaptured event",
    ),
    zero(
      db,
      "events match artifacts",
      "SELECT count(*) FROM domain_events e WHERE e.event_type = 'ArtifactCaptured' AND NOT EXISTS (SELECT 1 FROM artifacts a WHERE a.id = e.aggregate_id)",
      "ArtifactCaptured events without an artifact",
    ),
    zero(
      db,
      "links point at artifacts",
      "SELECT count(*) FROM links l WHERE NOT EXISTS (SELECT 1 FROM artifacts a WHERE a.id = l.from_id) OR NOT EXISTS (SELECT 1 FROM artifacts a WHERE a.id = l.to_id)",
      "links to missing artifacts",
    ),
    zero(
      db,
      "source numbers unique",
      "SELECT count(*) FROM (SELECT project_id, number FROM sources GROUP BY project_id, number HAVING count(*) > 1)",
      "numbers used twice",
    ),
    zero(
      db,
      "sources match events",
      "SELECT count(*) FROM sources s WHERE NOT EXISTS (SELECT 1 FROM domain_events e WHERE e.aggregate_id = s.id AND e.event_type = CASE s.source_type WHEN 'conversation' THEN 'ConversationImported' ELSE 'SourceRegistered' END)",
      "sources without the event that made them",
    ),
    zero(
      db,
      "conversations have their messages",
      "SELECT count(*) FROM sources s WHERE s.source_type = 'conversation' AND NOT EXISTS (SELECT 1 FROM messages m WHERE m.source_id = s.id)",
      "conversations without messages",
    ),
    // SQLite's substr counts characters (code points) of UTF-8 text, from 1:
    // a check of the offsets that does not use Nabokov's own code.
    zero(
      db,
      "spans match their messages",
      "SELECT count(*) FROM source_spans sp JOIN messages m ON m.id = sp.message_id WHERE sp.quote IS NOT substr(m.text, sp.start_offset + 1, sp.end_offset - sp.start_offset) OR sp.end_offset > length(m.text)",
      "spans whose quote is not the text at their offsets",
    ),
    zero(
      db,
      "spans match events",
      "SELECT count(*) FROM source_spans sp WHERE NOT EXISTS (SELECT 1 FROM domain_events e WHERE e.aggregate_id = sp.artifact_id AND e.event_type = 'SourceSpanAttached' AND json_extract(e.payload, '$.span_id') = sp.id)",
      "spans without a SourceSpanAttached event",
    ),
    zero(
      db,
      "composition numbers unique",
      "SELECT count(*) FROM (SELECT project_id, number FROM compositions GROUP BY project_id, number HAVING count(*) > 1)",
      "numbers used twice",
    ),
    zero(
      db,
      "compositions match events",
      "SELECT count(*) FROM compositions c WHERE NOT EXISTS (SELECT 1 FROM domain_events e WHERE e.aggregate_id = c.id AND e.event_type = 'CompositionCreated') OR c.version <> 1 + (SELECT count(*) FROM domain_events e WHERE e.aggregate_id = c.id AND e.event_type LIKE 'CompositionItem%')",
      "compositions whose version does not match their events",
    ),
    zero(
      db,
      "nested compositions without cycles",
      "WITH RECURSIVE reach(start, id) AS (SELECT composition_id, child_id FROM composition_items WHERE child_id IS NOT NULL UNION SELECT r.start, i.child_id FROM reach r JOIN composition_items i ON i.composition_id = r.id WHERE i.child_id IS NOT NULL) SELECT (SELECT count(DISTINCT start) FROM reach WHERE start = id) + (SELECT count(*) FROM composition_items i JOIN compositions p ON p.id = i.composition_id JOIN compositions k ON k.id = i.child_id WHERE p.project_id <> k.project_id)",
      "compositions that hold themselves, or hold one from another project",
    ),
    zero(
      db,
      "composition items in order",
      "SELECT count(*) FROM (SELECT composition_id FROM composition_items GROUP BY composition_id HAVING min(position) <> 1 OR max(position) <> count(*))",
      "compositions with gaps in their item positions",
    ),
    zero(
      db,
      "entity numbers within counter",
      "SELECT count(*) FROM entities e JOIN counters c ON c.project_id = e.project_id WHERE e.number > c.last_entity_number",
      "entities above their project's counter",
    ),
    zero(
      db,
      "entities match events",
      "SELECT (SELECT count(*) FROM entities n WHERE NOT EXISTS (SELECT 1 FROM domain_events e WHERE e.aggregate_id = n.id AND e.event_type = 'EntityCreated')) + (SELECT count(*) FROM domain_events e WHERE e.event_type = 'EntityCreated' AND NOT EXISTS (SELECT 1 FROM entities n WHERE n.id = e.aggregate_id))",
      "entities without their EntityCreated event, or the other way round",
    ),
    zero(
      db,
      "mentions match events",
      "WITH last AS (SELECT aggregate_id AS entity_id, json_extract(payload, '$.artifact_id') AS artifact_id, event_type, max(seq) FROM domain_events WHERE event_type IN ('EntityMentioned', 'EntityUnmentioned') GROUP BY 1, 2) SELECT (SELECT count(*) FROM last l WHERE l.event_type = 'EntityMentioned' AND NOT EXISTS (SELECT 1 FROM entity_mentions m WHERE m.entity_id = l.entity_id AND m.artifact_id = l.artifact_id)) + (SELECT count(*) FROM entity_mentions m WHERE NOT EXISTS (SELECT 1 FROM last l WHERE l.entity_id = m.entity_id AND l.artifact_id = m.artifact_id AND l.event_type = 'EntityMentioned'))",
      "mentions that differ from the last EntityMentioned or EntityUnmentioned event",
    ),
    zero(
      db,
      "relationship numbers within counter",
      "SELECT count(*) FROM relationships r JOIN counters c ON c.project_id = r.project_id WHERE r.number > c.last_relationship_number",
      "relationships above their project's counter",
    ),
    zero(
      db,
      "relationships match events",
      "SELECT (SELECT count(*) FROM relationships r WHERE NOT EXISTS (SELECT 1 FROM domain_events e WHERE e.aggregate_id = r.id AND e.event_type = 'RelationshipRecorded'))"
        <> " + (SELECT count(*) FROM domain_events e WHERE e.event_type = 'RelationshipRecorded' AND NOT EXISTS (SELECT 1 FROM relationships r WHERE r.id = e.aggregate_id))"
        <> " + (SELECT count(*) FROM relationships r WHERE r.revision <> 1 + (SELECT count(*) FROM domain_events e WHERE e.aggregate_id = r.id AND e.event_type IN ('RelationshipChanged', 'RelationshipSuperseded')))"
        <> " + (SELECT count(*) FROM relationships r WHERE coalesce(r.superseded_by, '') <> coalesce((SELECT json_extract(e.payload, '$.superseded_by') FROM domain_events e WHERE e.aggregate_id = r.id AND e.event_type = 'RelationshipSuperseded'), ''))",
      "relationships without their RelationshipRecorded event (or the other way round), or whose revision or replacement differs from their events",
    ),
    zero(
      db,
      "statement numbers within counter",
      "SELECT count(*) FROM statements s JOIN counters c ON c.project_id = s.project_id WHERE s.number > c.last_statement_number",
      "statements above their project's counter",
    ),
    zero(
      db,
      "statements match events",
      "SELECT (SELECT count(*) FROM statements s WHERE NOT EXISTS (SELECT 1 FROM domain_events e WHERE e.aggregate_id = s.id AND e.event_type = 'StatementAsserted'))"
        <> " + (SELECT count(*) FROM domain_events e WHERE e.event_type = 'StatementAsserted' AND NOT EXISTS (SELECT 1 FROM statements s WHERE s.id = e.aggregate_id))"
        <> " + (SELECT count(*) FROM statements s WHERE s.revision <> 1 + (SELECT count(*) FROM domain_events e WHERE e.aggregate_id = s.id AND e.event_type IN ('StatementChanged', 'StatementSuperseded')))"
        <> " + (SELECT count(*) FROM statements s WHERE coalesce(s.superseded_by, '') <> coalesce((SELECT json_extract(e.payload, '$.superseded_by') FROM domain_events e WHERE e.aggregate_id = s.id AND e.event_type = 'StatementSuperseded'), ''))",
      "statements without their StatementAsserted event (or the other way round), or whose revision or replacement differs from their events",
    ),
    zero(
      db,
      "statement bases fit their worlds",
      "SELECT count(*) FROM statements WHERE (basis IS NOT NULL AND world <> 'reader' AND world NOT LIKE 'belief:%')"
        <> " OR (told_by_id IS NOT NULL AND coalesce(basis, '') <> 'told')"
        <> " OR coalesce(basis, '') <> coalesce((SELECT json_extract(e.payload, '$.basis') FROM domain_events e WHERE e.aggregate_id = statements.id AND e.event_type = 'StatementAsserted'), '')"
        <> " OR coalesce(told_by_id, '') <> coalesce((SELECT json_extract(e.payload, '$.told_by') FROM domain_events e WHERE e.aggregate_id = statements.id AND e.event_type = 'StatementAsserted'), '')",
      "statements with how-it-was-learned outside a belief or reader world, a teller without --basis told, or a basis that differs from their event (N12.2)",
    ),
    zero(
      db,
      "meaning vectors fit their models",
      "SELECT count(*) FROM embeddings WHERE length(trim(vector)) - length(replace(trim(vector), ' ', '')) + 1 <> dimensions"
        <> " OR revision > (SELECT a.revision FROM artifacts a WHERE a.id = embeddings.artifact_id)"
        <> " OR dimensions <> (SELECT min(e.dimensions) FROM embeddings e WHERE e.model = embeddings.model)",
      "vectors for search by meaning whose length differs from their model's, or made from a revision the artifact never had (N12.3)",
    ),
    zero(
      db,
      "author item numbers within counter",
      "SELECT count(*) FROM author_items a JOIN counters c ON c.project_id = a.project_id WHERE a.number > c.last_author_item_number",
      "author items above their project's counter",
    ),
    zero(
      db,
      "author items match events",
      "SELECT (SELECT count(*) FROM author_items a WHERE NOT EXISTS (SELECT 1 FROM domain_events e WHERE e.aggregate_id = a.id AND e.event_type = 'AuthorItemRecorded'))"
        <> " + (SELECT count(*) FROM domain_events e WHERE e.event_type = 'AuthorItemRecorded' AND NOT EXISTS (SELECT 1 FROM author_items a WHERE a.id = e.aggregate_id))"
        <> " + (SELECT count(*) FROM author_items a WHERE a.revision <> 1 + (SELECT count(*) FROM domain_events e WHERE e.aggregate_id = a.id AND e.event_type IN ('AuthorItemChanged', 'AuthorItemRemoved')))",
      "author items without their AuthorItemRecorded event (or the other way round), or whose revision differs from their events",
    ),
    zero(
      db,
      "proposal numbers within counter",
      "SELECT count(*) FROM proposals p JOIN counters c ON c.project_id = p.project_id WHERE p.number > c.last_proposal_number",
      "proposals above their project's counter",
    ),
    zero(
      db,
      "proposals match events",
      "SELECT (SELECT count(*) FROM proposals p WHERE NOT EXISTS (SELECT 1 FROM domain_events e WHERE e.aggregate_id = p.id AND e.event_type = 'ProposalCreated'))"
        <> " + (SELECT count(*) FROM domain_events e WHERE e.event_type = 'ProposalCreated' AND NOT EXISTS (SELECT 1 FROM proposals p WHERE p.id = e.aggregate_id))"
        <> " + (SELECT count(*) FROM proposals p WHERE p.revision <> 1 + (SELECT count(*) FROM domain_events e WHERE e.aggregate_id = p.id AND e.event_type = 'ProposalDecided'))"
        <> " + (SELECT count(*) FROM proposals p WHERE (p.status = 'pending') <> (p.decided_by IS NULL))",
      "proposals without their ProposalCreated event (or the other way round), whose revision differs from their events, or decided without a decider",
    ),
    zero(
      db,
      "policy numbers within counter",
      "SELECT count(*) FROM policies p JOIN counters c ON c.project_id = p.project_id WHERE p.number > c.last_policy_number",
      "policies above their project's counter",
    ),
    zero(
      db,
      "policies match events",
      "SELECT (SELECT count(*) FROM policies p WHERE NOT EXISTS (SELECT 1 FROM domain_events e WHERE e.aggregate_id = p.id AND e.event_type = 'PolicyGranted'))"
        <> " + (SELECT count(*) FROM domain_events e WHERE e.event_type = 'PolicyGranted' AND NOT EXISTS (SELECT 1 FROM policies p WHERE p.id = e.aggregate_id))"
        <> " + (SELECT count(*) FROM policies p WHERE p.revision <> 1 + (SELECT count(*) FROM domain_events e WHERE e.aggregate_id = p.id AND e.event_type = 'PolicyRevoked'))"
        <> " + (SELECT count(*) FROM policies p WHERE (p.revoked IS NULL) <> (p.revoked_by IS NULL))",
      "policies without their PolicyGranted event (or the other way round), whose revision differs from their events, or revoked without a name",
    ),
    zero(
      db,
      "run numbers within counter",
      "SELECT count(*) FROM runs r JOIN counters c ON c.project_id = r.project_id WHERE r.number > c.last_run_number",
      "runs above their project's counter",
    ),
    zero(
      db,
      "runs match events",
      "SELECT (SELECT count(*) FROM runs r WHERE NOT EXISTS (SELECT 1 FROM domain_events e WHERE e.aggregate_id = r.id AND e.event_type = 'RunStarted'))"
        <> " + (SELECT count(*) FROM domain_events e WHERE e.event_type = 'RunStarted' AND NOT EXISTS (SELECT 1 FROM runs r WHERE r.id = e.aggregate_id))"
        <> " + (SELECT count(*) FROM runs r WHERE r.revision <> 1 + (SELECT count(*) FROM domain_events e WHERE e.aggregate_id = r.id"
        <> " AND e.event_type IN ('RunResumed', 'RunStepRecorded', 'RunFinished')))"
        <> " + (SELECT count(*) FROM runs r WHERE json_array_length(r.steps) <> (SELECT count(*) FROM domain_events e"
        <> " WHERE e.aggregate_id = r.id AND e.event_type = 'RunStepRecorded'))"
        <> " + (SELECT count(*) FROM runs r WHERE (r.status IN ('waiting', 'running')) <> (r.finished_at IS NULL))"
        <> " + (SELECT count(*) FROM runs r WHERE json_array_length(r.steps) > json_array_length(r.inputs))",
      "runs without their RunStarted event (or the other way round), whose revision or steps differ from their events, finished without a time (or the other way round), or with more steps than inputs",
    ),
    zero(
      db,
      "plan numbers within counter",
      "SELECT count(*) FROM plans p JOIN counters c ON c.project_id = p.project_id WHERE p.number > c.last_plan_number",
      "plans above their project's counter",
    ),
    zero(
      db,
      "plans match events",
      "SELECT (SELECT count(*) FROM plans p WHERE NOT EXISTS (SELECT 1 FROM domain_events e WHERE e.aggregate_id = p.id AND e.event_type = 'PlanCreated'))"
        <> " + (SELECT count(*) FROM domain_events e WHERE e.event_type = 'PlanCreated' AND NOT EXISTS (SELECT 1 FROM plans p WHERE p.id = e.aggregate_id))"
        <> " + (SELECT count(*) FROM plans p WHERE p.revision <> 1 + (SELECT count(*) FROM domain_events e WHERE e.aggregate_id = p.id"
        <> " AND e.event_type IN ('PlanGateApproved', 'PlanWaiting', 'PlanStepFinished', 'PlanFinished')))"
        <> " + (SELECT count(*) FROM plans p WHERE (p.status IN ('open', 'waiting')) <> (p.finished_at IS NULL))",
      "plans without their PlanCreated event (or the other way round), whose revision differs from their events, or finished without a time (or the other way round)",
    ),
    zero(
      db,
      "feedback numbers within counter",
      "SELECT count(*) FROM feedback f JOIN counters c ON c.project_id = f.project_id WHERE f.number > c.last_feedback_number",
      "feedback above its project's counter",
    ),
    zero(
      db,
      "feedback matches events",
      "SELECT (SELECT count(*) FROM feedback f WHERE (SELECT count(*) FROM domain_events e WHERE e.aggregate_id = f.id) <> 1"
        <> " OR NOT EXISTS (SELECT 1 FROM domain_events e WHERE e.aggregate_id = f.id AND e.event_type = 'FeedbackRecorded'))"
        <> " + (SELECT count(*) FROM domain_events e WHERE e.event_type = 'FeedbackRecorded' AND NOT EXISTS (SELECT 1 FROM feedback f WHERE f.id = e.aggregate_id))",
      "feedback without exactly one FeedbackRecorded event (or the other way round); feedback is never changed",
    ),
    zero(
      db,
      "candidate numbers within counter",
      "SELECT count(*) FROM candidates x JOIN counters c ON c.project_id = x.project_id WHERE x.number > c.last_candidate_number",
      "candidates above their project's counter",
    ),
    zero(
      db,
      "candidates match events",
      "SELECT (SELECT count(*) FROM candidates x WHERE NOT EXISTS (SELECT 1 FROM domain_events e WHERE e.aggregate_id = x.id AND e.event_type = 'CandidateExtracted'))"
        <> " + (SELECT count(*) FROM domain_events e WHERE e.event_type = 'CandidateExtracted' AND NOT EXISTS (SELECT 1 FROM candidates x WHERE x.id = e.aggregate_id))"
        <> " + (SELECT count(*) FROM candidates x WHERE x.revision <> (SELECT count(*) FROM domain_events e WHERE e.aggregate_id = x.id))"
        <> " + (SELECT count(*) FROM candidates x WHERE (x.status = 'kept') <> (x.artifact_id <> ''))"
        <> " + (SELECT count(*) FROM candidates x WHERE x.status = 'kept' AND NOT EXISTS (SELECT 1 FROM artifacts a WHERE a.id = x.artifact_id))",
      "candidates without their CandidateExtracted event (or the other way round), whose revision differs from their events, or kept without an artifact (or the other way round)",
    ),
    zero(
      db,
      "opportunity numbers within counter",
      "SELECT count(*) FROM opportunities x JOIN counters c ON c.project_id = x.project_id WHERE x.number > c.last_opportunity_number",
      "opportunities above their project's counter",
    ),
    zero(
      db,
      "opportunities match events",
      "SELECT (SELECT count(*) FROM opportunities x WHERE NOT EXISTS (SELECT 1 FROM domain_events e WHERE e.aggregate_id = x.id AND e.event_type = 'OpportunityFound'))"
        <> " + (SELECT count(*) FROM domain_events e WHERE e.event_type = 'OpportunityFound' AND NOT EXISTS (SELECT 1 FROM opportunities x WHERE x.id = e.aggregate_id))"
        <> " + (SELECT count(*) FROM opportunities x WHERE x.revision <> (SELECT count(*) FROM domain_events e WHERE e.aggregate_id = x.id))"
        <> " + (SELECT count(*) FROM opportunities x WHERE (x.status = 'open') <> (x.decided_by = ''))",
      "opportunities without their OpportunityFound event (or the other way round), whose revision differs from their events, or decided without a decider (or the other way round)",
    ),
    zero(
      db,
      "subscription numbers within counter",
      "SELECT count(*) FROM subscriptions x JOIN counters c ON c.project_id = x.project_id WHERE x.number > c.last_subscription_number",
      "subscriptions above their project's counter",
    ),
    zero(
      db,
      "subscriptions match events",
      "SELECT (SELECT count(*) FROM subscriptions x WHERE NOT EXISTS (SELECT 1 FROM domain_events e WHERE e.aggregate_id = x.id AND e.event_type = 'SubscriptionDeclared'))"
        <> " + (SELECT count(*) FROM domain_events e WHERE e.event_type = 'SubscriptionDeclared' AND NOT EXISTS (SELECT 1 FROM subscriptions x WHERE x.id = e.aggregate_id))"
        <> " + (SELECT count(*) FROM subscriptions x WHERE x.revision <> (SELECT count(*) FROM domain_events e WHERE e.aggregate_id = x.id))",
      "subscriptions without their SubscriptionDeclared event (or the other way round), or whose revision differs from their events",
    ),
    zero(
      db,
      "inference numbers within counter",
      "SELECT count(*) FROM author_inferences x JOIN counters c ON c.project_id = x.project_id WHERE x.number > c.last_inference_number",
      "inferences above their project's counter",
    ),
    zero(
      db,
      "inferences match events",
      "SELECT (SELECT count(*) FROM author_inferences x WHERE NOT EXISTS (SELECT 1 FROM domain_events e WHERE e.aggregate_id = x.id AND e.event_type = 'AuthorInferenceRecorded'))"
        <> " + (SELECT count(*) FROM domain_events e WHERE e.event_type = 'AuthorInferenceRecorded' AND NOT EXISTS (SELECT 1 FROM author_inferences x WHERE x.id = e.aggregate_id))"
        <> " + (SELECT count(*) FROM author_inferences x WHERE x.revision <> (SELECT count(*) FROM domain_events e WHERE e.aggregate_id = x.id))"
        <> " + (SELECT count(*) FROM author_inferences x WHERE (x.status = 'confirmed') <> (x.confirmed_as IS NOT NULL))",
      "inferences without their AuthorInferenceRecorded event (or the other way round), whose revision differs from their events, or confirmed without the item they became (or the other way round)",
    ),
    zero(
      db,
      "search covers messages",
      "SELECT (SELECT count(*) FROM messages) + (SELECT count(*) FROM sources) - (SELECT count(*) FROM source_search)",
      "sources or messages missing from the search index (or extra entries)",
    ),
  ]
}

fn integrity(db: Connection) -> Finding {
  case glust_sqlite.query(db, "PRAGMA integrity_check", []) {
    Ok([[Text("ok")]]) -> Passed("integrity")
    Ok(rows) -> Fault("integrity", int.to_string(list.length(rows)) <> " problems found by SQLite")
    Error(SqlError(message)) -> Fault("integrity", message)
  }
}

/// A check whose query counts faults. A table this schema version does not
/// have yet makes the check not apply.
fn zero(db: Connection, check: String, sql: String, what: String) -> Finding {
  case glust_sqlite.query(db, sql, []) {
    Ok([[Int(0)]]) -> Passed(check)
    Ok([[Int(n)]]) -> Fault(check, int.to_string(n) <> " " <> what)
    Ok(_) -> Fault(check, "unexpected result")
    Error(SqlError(message)) ->
      case string.contains(message, "no such table") {
        True -> Skipped(check, "not in this schema version")
        False -> Fault(check, message)
      }
  }
}

/// How much a database holds, to compare a backup with its original.
pub fn counts(db: Connection) -> List(#(String, Int)) {
  list.map(
    [
      #("projects", "projects"),
      #("artifacts", "artifacts"),
      #("sources", "sources"),
      #("links", "links"),
      #("events", "domain_events"),
    ],
    fn(pair) {
      let #(label, table) = pair
      case glust_sqlite.query(db, "SELECT count(*) FROM " <> table, []) {
        Ok([[Int(n)]]) -> #(label, n)
        _ -> #(label, 0)
      }
    },
  )
}

// Conversations -------------------------------------------------------------

/// An earlier import of the same conversation: the same messages, or the
/// same external id. `same_messages` is False when only the id matches.
pub type EarlierImport {
  EarlierImport(source_id: String, same_messages: Bool)
}

pub fn earlier_import(
  db: Connection,
  project_id: String,
  content_hash: String,
  external_id: Option(String),
) -> Result(Option(EarlierImport), String) {
  let by_id = case external_id {
    Some(id) -> #(" OR external_id = ?", [Text(id)])
    None -> #("", [])
  }
  case
    glust_sqlite.query(
      db,
      "SELECT source_id, content_hash FROM conversations WHERE project_id = ? AND (content_hash = ?"
        <> by_id.0
        <> ") ORDER BY content_hash = ? DESC LIMIT 1",
      list.flatten([[Text(project_id), Text(content_hash)], by_id.1, [Text(content_hash)]]),
    )
  {
    Ok([[Text(source_id), Text(hash)]]) -> Ok(Some(EarlierImport(source_id, hash == content_hash)))
    Ok(_) -> Ok(None)
    Error(SqlError(message)) -> Error(message)
  }
}

/// Store a conversation in one transaction: the next source number, the
/// source, the conversation, its messages (each with the id and hash in
/// `message_keys`, in order) and the event.
pub fn import_conversation(
  db: Connection,
  project_id: String,
  original: String,
  original_hash: String,
  message_keys: List(#(String, String)),
  build: fn(Int) -> Result(#(Imported, DomainEvent), String),
) -> Result(#(Imported, DomainEvent), String) {
  let result =
    glust_sqlite.transaction(db, fn(tx) {
      case
        glust_sqlite.query(tx, "SELECT last_source_number FROM counters WHERE project_id = ?", [
          Text(project_id),
        ])
      {
        Ok([[Int(last)]]) ->
          case build(last + 1) {
            Error(message) -> Error(SqlError(message))
            Ok(#(c, evt)) -> {
              use _ <- sql_then(glust_sqlite.execute(
                tx,
                "UPDATE counters SET last_source_number = ? WHERE project_id = ?",
                [Int(c.source.number), Text(project_id)],
              ))
              use _ <- sql_then(insert_source(tx, c.source))
              use _ <- sql_then(glust_sqlite.execute(
                tx,
                "INSERT INTO conversations (source_id, project_id, external_id, format, content_hash, original, original_hash, imported_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
                [
                  Text(c.source.id),
                  Text(project_id),
                  maybe_text(c.external_id),
                  Text(conversation.format_code(c.format)),
                  Text(c.content_hash),
                  Text(original),
                  Text(original_hash),
                  Text(c.source.created_at),
                ],
              ))
              use _ <- sql_then(insert_messages(tx, c.source.id, list.zip(c.messages, message_keys)))
              use _ <- sql_then(append(tx, evt))
              Ok(#(c, evt))
            }
          }
        Ok(_) -> Error(SqlError("the project has no number counter"))
        Error(e) -> Error(e)
      }
    })
  case result {
    Ok(value) -> Ok(value)
    Error(SqlError(message)) -> Error(message)
  }
}

fn insert_messages(
  tx: Connection,
  source_id: String,
  messages: List(#(Message, #(String, String))),
) -> Result(Nil, glust_sqlite.SqlError) {
  // list.try_fold runs natively; a `[m, ..rest]` loop is quadratic in
  // Glust (G0.31).
  list.try_fold(messages, Nil, fn(_, entry) {
    let #(m, #(id, hash)) = entry
    case
      glust_sqlite.execute(
        tx,
        "INSERT INTO messages (id, source_id, position, speaker, sent_at, text, content_hash) VALUES (?, ?, ?, ?, ?, ?, ?)",
        [Text(id), Text(source_id), Int(m.position), maybe_text(m.speaker), maybe_text(m.sent_at), Text(m.text), Text(hash)],
      )
    {
      Ok(_) -> Ok(Nil)
      Error(e) -> Error(e)
    }
  })
}

fn sql_then(
  outcome: Result(a, glust_sqlite.SqlError),
  next: fn(a) -> Result(b, glust_sqlite.SqlError),
) -> Result(b, glust_sqlite.SqlError) {
  case outcome {
    Ok(value) -> next(value)
    Error(e) -> Error(e)
  }
}

/// A stored message, as shown back.
pub type StoredMessage {
  StoredMessage(id: String, position: Int, speaker: Option(String), sent_at: Option(String), text: String, content_hash: String)
}

/// The conversation details of a source: external id, format, content hash
/// and messages in order. Error for a source that is not a conversation.
pub fn conversation_of(db: Connection, source_id: String) -> Result(#(Option(String), String, String, List(StoredMessage)), String) {
  case
    glust_sqlite.query(db, "SELECT external_id, format, content_hash FROM conversations WHERE source_id = ?", [
      Text(source_id),
    ])
  {
    Ok([[external_id, Text(format), Text(hash)]]) ->
      case
        glust_sqlite.query(
          db,
          "SELECT id, position, speaker, sent_at, text, content_hash FROM messages WHERE source_id = ? ORDER BY position",
          [Text(source_id)],
        )
      {
        Ok(rows) ->
          case all_messages(rows, []) {
            Ok(messages) -> Ok(#(optional_text(external_id), format, hash, messages))
            Error(Nil) -> Error("a stored message of this conversation is malformed")
          }
        Error(SqlError(message)) -> Error(message)
      }
    Ok(_) -> Error("not an imported conversation")
    Error(SqlError(message)) -> Error(message)
  }
}

// Glust stores a Gleam list as a Rust Vec, so `[row, ..rest]` copies the
// rest on every step and a hand-written loop is quadratic (G0.31).
// list.try_map runs in one pass.
fn all_messages(rows: List(List(Value)), done: List(StoredMessage)) -> Result(List(StoredMessage), Nil) {
  case list.try_map(rows, to_message) {
    Ok(messages) -> Ok(list.append(list.reverse(done), messages))
    Error(Nil) -> Error(Nil)
  }
}

fn to_message(row: List(Value)) -> Result(StoredMessage, Nil) {
  case row {
    [Text(id), Int(position), speaker, sent_at, Text(body), Text(hash)] ->
      Ok(StoredMessage(id, position, optional_text(speaker), optional_text(sent_at), body, hash))
    _ -> Error(Nil)
  }
}

// Source spans ---------------------------------------------------------------

fn insert_spans(tx: Connection, spans: List(#(Span, DomainEvent))) -> Result(Nil, glust_sqlite.SqlError) {
  list.try_fold(spans, Nil, fn(_, pair) {
    let s = pair.0
    case
      glust_sqlite.execute(
        tx,
        "INSERT INTO source_spans (id, project_id, artifact_id, source_id, source_number, message_id, position, start_offset, end_offset, quote, quote_hash, locator, created_by, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
        [
          Text(s.id),
          Text(s.project_id),
          Text(s.artifact_id),
          Text(s.source_id),
          Int(s.source_number),
          text_or_null(s.message_id),
          int_or_null(s.position),
          int_or_null(s.start),
          int_or_null(s.end),
          text_or_null(s.quote),
          text_or_null(s.quote_hash),
          text_or_null(s.locator),
          Text(s.created_by),
          Text(s.created_at),
        ],
      )
    {
      Error(e) -> Error(e)
      Ok(_) -> result_nil(append(tx, pair.1))
    }
  })
}

fn int_or_null(value: Option(Int)) -> Value {
  case value {
    Some(n) -> Int(n)
    None -> Null
  }
}

/// Add a source span to an artifact that is already saved.
pub fn attach_span(db: Connection, s: Span, evt: DomainEvent) -> Result(Nil, String) {
  case glust_sqlite.transaction(db, fn(tx) { insert_spans(tx, [#(s, evt)]) }) {
    Ok(_) -> Ok(Nil)
    Error(SqlError(message)) -> Error(message)
  }
}

/// The spans of one artifact, oldest first.
pub fn spans_of(db: Connection, artifact_id: String) -> Result(List(Span), String) {
  case
    glust_sqlite.query(
      db,
      "SELECT id, project_id, artifact_id, source_id, source_number, message_id, position, start_offset, end_offset, quote, quote_hash, locator, created_by, created_at FROM source_spans WHERE artifact_id = ? ORDER BY created_at, rowid",
      [Text(artifact_id)],
    )
  {
    Ok(rows) ->
      case list.try_map(rows, to_span) {
        Ok(spans) -> Ok(spans)
        Error(Nil) -> Error("a stored source span is malformed")
      }
    Error(SqlError(message)) -> Error(message)
  }
}

/// Every source span in the database, for the replay check.
pub fn all_spans(db: Connection) -> Result(List(Span), String) {
  case
    glust_sqlite.query(
      db,
      "SELECT id, project_id, artifact_id, source_id, source_number, message_id, position, start_offset, end_offset, quote, quote_hash, locator, created_by, created_at FROM source_spans ORDER BY id",
      [],
    )
  {
    Ok(rows) ->
      case list.try_map(rows, to_span) {
        Ok(spans) -> Ok(spans)
        Error(Nil) -> Error("a stored source span is malformed")
      }
    Error(SqlError(message)) -> Error(message)
  }
}

/// The source ids of every imported conversation, for the replay check.
pub fn conversation_ids(db: Connection) -> Result(List(String), String) {
  case glust_sqlite.query(db, "SELECT source_id FROM conversations ORDER BY source_id", []) {
    Ok(rows) ->
      list.try_map(rows, fn(row) {
        case row {
          [Text(id)] -> Ok(id)
          _ -> Error("unexpected row in conversations")
        }
      })
    Error(SqlError(message)) -> Error(message)
  }
}

fn to_span(row: List(Value)) -> Result(Span, Nil) {
  case row {
    [
      Text(id),
      Text(project_id),
      Text(artifact_id),
      Text(source_id),
      Int(number),
      message_id,
      position,
      start,
      end,
      quote,
      quote_hash,
      locator,
      Text(created_by),
      Text(created_at),
    ] ->
      Ok(Span(
        id: id,
        project_id: project_id,
        artifact_id: artifact_id,
        source_id: source_id,
        source_number: number,
        message_id: optional_text(message_id),
        position: optional_int(position),
        start: optional_int(start),
        end: optional_int(end),
        quote: optional_text(quote),
        quote_hash: optional_text(quote_hash),
        locator: optional_text(locator),
        created_by: created_by,
        created_at: created_at,
      ))
    _ -> Error(Nil)
  }
}

fn optional_int(value: Value) -> Option(Int) {
  case value {
    Int(n) -> Some(n)
    _ -> None
  }
}

// Compositions -----------------------------------------------------------------

const composition_columns = "id, project_id, number, title, form, notes, version, created_by, created_at, updated_at"

/// Reserve the project's next composition number and store what `build`
/// makes from it, with its event, in one transaction.
pub fn create_composition(
  db: Connection,
  project_id: String,
  build: fn(Int) -> Result(#(Composition, DomainEvent), String),
) -> Result(#(Composition, DomainEvent), String) {
  let result =
    glust_sqlite.transaction(db, fn(tx) {
      case
        glust_sqlite.query(tx, "SELECT last_composition_number FROM counters WHERE project_id = ?", [
          Text(project_id),
        ])
      {
        Ok([[Int(last)]]) ->
          case build(last + 1) {
            Error(message) -> Error(SqlError(message))
            Ok(#(c, evt)) ->
              sql_then(
                glust_sqlite.execute(
                  tx,
                  "UPDATE counters SET last_composition_number = ? WHERE project_id = ?",
                  [Int(c.number), Text(project_id)],
                ),
                fn(_) {
                  sql_then(
                    glust_sqlite.execute(
                      tx,
                      "INSERT INTO compositions (" <> composition_columns <> ") VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                      [
                        Text(c.id),
                        Text(c.project_id),
                        Int(c.number),
                        Text(c.title),
                        Text(composition.form_code(c.form)),
                        Text(c.notes),
                        Int(c.version),
                        Text(c.created_by),
                        Text(c.created_at),
                        Text(c.updated_at),
                      ],
                    ),
                    fn(_) {
                      case append(tx, evt) {
                        Error(e) -> Error(e)
                        Ok(_) -> Ok(#(c, evt))
                      }
                    },
                  )
                },
              )
          }
        Ok(_) -> Error(SqlError("the project has no number counter"))
        Error(e) -> Error(e)
      }
    })
  case result {
    Ok(value) -> Ok(value)
    Error(SqlError(message)) -> Error(message)
  }
}

/// Store a changed composition and its event. `before` is the version the
/// change was made from: if the stored one differs, someone else changed
/// the composition first and nothing is written.
pub fn save_composition(db: Connection, before: Int, c: Composition, evt: DomainEvent) -> Result(Nil, String) {
  let result =
    glust_sqlite.transaction(db, fn(tx) {
      case
        glust_sqlite.execute(
          tx,
          "UPDATE compositions SET title = ?, notes = ?, version = ?, updated_at = ? WHERE id = ? AND version = ?",
          [Text(c.title), Text(c.notes), Int(c.version), Text(c.updated_at), Text(c.id), Int(before)],
        )
      {
        Error(e) -> Error(e)
        Ok(1) ->
          sql_then(
            glust_sqlite.execute(tx, "DELETE FROM composition_items WHERE composition_id = ?", [Text(c.id)]),
            fn(_) {
              sql_then(insert_items(tx, c.id, c.items, 1), fn(_) {
                case append(tx, evt) {
                  Error(e) -> Error(e)
                  Ok(_) -> Ok(Nil)
                }
              })
            },
          )
        Ok(_) ->
          Error(SqlError(
            composition.alias(c) <> " was changed by someone else since it was read; read it again and retry",
          ))
      }
    })
  case result {
    Ok(_) -> Ok(Nil)
    Error(SqlError(message)) -> Error(message)
  }
}

fn insert_items(tx: Connection, composition_id: String, items: List(composition.Item), position: Int) {
  case items {
    [] -> Ok(0)
    [item, ..rest] ->
      sql_then(
        glust_sqlite.execute(
          tx,
          "INSERT INTO composition_items (id, composition_id, position, artifact_id, child_id, pinned_revision, note) VALUES (?, ?, ?, ?, ?, ?, ?)",
          [
            Text(item.id),
            Text(composition_id),
            Int(position),
            case item.child {
              Some(_) -> Null
              None -> Text(item.artifact_id)
            },
            case item.child {
              Some(child) -> Text(child)
              None -> Null
            },
            int_or_null(item.pin),
            Text(item.note),
          ],
        ),
        fn(_) { insert_items(tx, composition_id, rest, position + 1) },
      )
  }
}

pub fn get_composition(
  db: Connection,
  project_id: String,
  reference: composition.Reference,
) -> Result(Composition, String) {
  let #(where, key, shown) = case reference {
    composition.ByNumber(n) -> #("number = ?", Int(n), composition.prefix <> "-" <> ids.format_number(n))
    composition.ById(id) -> #("id = ?", Text(id), id)
  }
  case
    glust_sqlite.query(
      db,
      "SELECT " <> composition_columns <> " FROM compositions WHERE project_id = ? AND " <> where,
      [Text(project_id), key],
    )
  {
    Ok([row]) -> to_composition(db, row)
    Ok(_) -> Error("no composition " <> shown <> " in this project")
    Error(SqlError(message)) -> Error(message)
  }
}

pub fn list_compositions(db: Connection, project_id: String) -> Result(List(Composition), String) {
  case
    glust_sqlite.query(
      db,
      "SELECT " <> composition_columns <> " FROM compositions WHERE project_id = ? ORDER BY number",
      [Text(project_id)],
    )
  {
    Error(SqlError(message)) -> Error(message)
    Ok(rows) -> all_compositions(db, rows, [])
  }
}

/// The ids of every composition that `composition_id` holds, at any depth
/// (FR-CMP-005). The walk stops at ids it has seen, so a damaged database
/// with a cycle still ends.
pub fn held_compositions(db: Connection, composition_id: String) -> Result(List(String), String) {
  case
    glust_sqlite.query(
      db,
      "WITH RECURSIVE held(id) AS (SELECT child_id FROM composition_items WHERE composition_id = ?1 AND child_id IS NOT NULL UNION SELECT i.child_id FROM composition_items i JOIN held h ON i.composition_id = h.id WHERE i.child_id IS NOT NULL) SELECT id FROM held",
      [Text(composition_id)],
    )
  {
    Error(SqlError(message)) -> Error(message)
    Ok(rows) ->
      Ok(
        list.filter_map(rows, fn(row) {
          case row {
            [Text(id)] -> Ok(id)
            _ -> Error(Nil)
          }
        }),
      )
  }
}

/// Compositions that hold `composition_id` directly, with its positions
/// there.
pub fn compositions_holding(db: Connection, composition_id: String) -> Result(List(#(String, String, Int)), String) {
  case
    glust_sqlite.query(
      db,
      "SELECT c.number, c.title, i.position FROM composition_items i JOIN compositions c ON c.id = i.composition_id WHERE i.child_id = ? ORDER BY c.number, i.position",
      [Text(composition_id)],
    )
  {
    Error(SqlError(message)) -> Error(message)
    Ok(rows) ->
      Ok(
        list.filter_map(rows, fn(row) {
          case row {
            [Int(n), Text(title), Int(position)] ->
              Ok(#(composition.prefix <> "-" <> ids.format_number(n), title, position))
            _ -> Error(Nil)
          }
        }),
      )
  }
}

/// Compositions that hold an artifact, with the positions it has there.
pub fn compositions_with(db: Connection, artifact_id: String) -> Result(List(#(String, String, Int)), String) {
  case
    glust_sqlite.query(
      db,
      "SELECT c.number, c.title, i.position FROM composition_items i JOIN compositions c ON c.id = i.composition_id WHERE i.artifact_id = ? ORDER BY c.number, i.position",
      [Text(artifact_id)],
    )
  {
    Error(SqlError(message)) -> Error(message)
    Ok(rows) ->
      Ok(
        list.filter_map(rows, fn(row) {
          case row {
            [Int(n), Text(title), Int(position)] ->
              Ok(#(composition.prefix <> "-" <> ids.format_number(n), title, position))
            _ -> Error(Nil)
          }
        }),
      )
  }
}

// Glust stores a Gleam list as a Rust Vec, so `[row, ..rest]` copies the
// rest on every step and a hand-written loop is quadratic (G0.31).
// list.try_map runs in one pass.
fn all_compositions(db: Connection, rows: List(List(Value)), done: List(Composition)) -> Result(List(Composition), String) {
  case list.try_map(rows, fn(row) { to_composition(db, row) }) {
    Ok(compositions) -> Ok(list.append(list.reverse(done), compositions))
    Error(message) -> Error(message)
  }
}

fn to_composition(db: Connection, row: List(Value)) -> Result(Composition, String) {
  case row {
    [
      Text(id),
      Text(project_id),
      Int(number),
      Text(title),
      Text(form_code),
      Text(notes),
      Int(version),
      Text(by),
      Text(at),
      Text(updated),
    ] ->
      case composition.parse_form(form_code), items_of(db, id) {
        Ok(form), Ok(items) -> Ok(Composition(id, project_id, number, title, form, notes, items, version, by, at, updated))
        Error(message), _ | _, Error(message) -> Error(message)
      }
    _ -> Error("unexpected row in compositions")
  }
}

fn items_of(db: Connection, composition_id: String) -> Result(List(composition.Item), String) {
  case
    glust_sqlite.query(
      db,
      "SELECT id, coalesce(artifact_id, ''), child_id, pinned_revision, note FROM composition_items WHERE composition_id = ? ORDER BY position",
      [Text(composition_id)],
    )
  {
    Error(SqlError(message)) -> Error(message)
    Ok(rows) ->
      list.try_map(rows, fn(row) {
        case row {
          [Text(id), Text(artifact_id), child, pin, Text(note)] ->
            Ok(composition.Item(id, artifact_id, optional_int(pin), note, case child {
              Text(c) -> Some(c)
              _ -> None
            }))
          _ -> Error("unexpected row in composition_items")
        }
      })
  }
}

// Context builder ------------------------------------------------------------

/// Artifacts with one tag (`facet:value`), found by SQL, not by loading
/// the project.
pub fn with_tag(db: Connection, project_id: String, tag_code: String) -> Result(List(Artifact), String) {
  case
    glust_sqlite.query(
      db,
      "SELECT " <> columns <> " FROM artifacts WHERE project_id = ? AND EXISTS (SELECT 1 FROM json_each(artifacts.tags) WHERE json_each.value = ?) ORDER BY number",
      [Text(project_id), Text(tag_code)],
    )
  {
    Error(SqlError(message)) -> Error(message)
    Ok(rows) -> all_artifacts(rows, [])
  }
}

pub fn count_artifacts(db: Connection, project_id: String) -> Result(Int, String) {
  case glust_sqlite.query(db, "SELECT count(*) FROM artifacts WHERE project_id = ?", [Text(project_id)]) {
    Ok([[Int(n)]]) -> Ok(n)
    Ok(_) -> Error("unexpected count")
    Error(SqlError(message)) -> Error(message)
  }
}

// Project export (FR-EXP-003) -----------------------------------------------

/// The records of one export file as JSON text, one per line, built by
/// SQLite itself. `aliases` is a JSON object from artifact id to alias;
/// `left_out` is a JSON array of artifact ids to leave out (private ones).
/// Every query has a fixed order, so the same data gives the same lines.
pub fn export_lines(
  db: Connection,
  project_id: String,
  file: String,
  aliases: String,
  left_out: String,
) -> Result(List(String), String) {
  let alias_of = fn(column) { "json_extract(?2, '$.\"' || " <> column <> " || '\"')" }
  let kept = fn(column) { column <> " NOT IN (SELECT value FROM json_each(?3))" }
  let sql = case file {
    "revisions.jsonl" ->
      Ok(
        "SELECT json_object('artifact', " <> alias_of("r.artifact_id") <> ", 'artifact_id', r.artifact_id,"
        <> " 'revision', r.revision, 'title', r.title, 'content', r.content, 'content_hash', r.content_hash,"
        <> " 'created_by', r.created_by, 'created_at', r.created_at)"
        <> " FROM artifact_revisions r JOIN artifacts a ON a.id = r.artifact_id"
        <> " WHERE a.project_id = ?1 AND " <> kept("r.artifact_id") <> " ORDER BY a.number, r.revision",
      )
    "links.jsonl" ->
      Ok(
        "SELECT json_object('id', l.id, 'from', " <> alias_of("l.from_id") <> ", 'from_id', l.from_id,"
        <> " 'type', l.link_type, 'to', " <> alias_of("l.to_id") <> ", 'to_id', l.to_id, 'note', l.note,"
        <> " 'epistemic_status', l.epistemic, 'created_by', l.created_by, 'created_at', l.created_at,"
        <> " 'closed_at', l.closed_at)"
        <> " FROM links l WHERE l.project_id = ?1 AND " <> kept("l.from_id") <> " AND " <> kept("l.to_id")
        <> " ORDER BY l.created_at, l.id",
      )
    "sources.jsonl" ->
      Ok(
        "SELECT json_object('alias', printf('SRC-%06d', s.number), 'id', s.id, 'title', s.title,"
        <> " 'type', s.source_type, 'author', s.author, 'date', s.date_code, 'url', s.url, 'notes', s.notes,"
        <> " 'created_by', s.created_by, 'created_at', s.created_at, 'conversation', CASE WHEN c.source_id IS NULL"
        <> " THEN NULL ELSE json_object('external_id', c.external_id, 'format', c.format, 'content_hash',"
        <> " c.content_hash, 'imported_at', c.imported_at, 'original', c.original, 'original_hash',"
        <> " c.original_hash) END)"
        <> " FROM sources s LEFT JOIN conversations c ON c.source_id = s.id WHERE s.project_id = ?1"
        <> " AND ?2 = ?2 AND ?3 = ?3 ORDER BY s.number",
      )
    "messages.jsonl" ->
      Ok(
        "SELECT json_object('source', printf('SRC-%06d', s.number), 'source_id', m.source_id, 'id', m.id,"
        <> " 'position', m.position, 'speaker', m.speaker, 'sent_at', m.sent_at, 'text', m.text,"
        <> " 'content_hash', m.content_hash)"
        <> " FROM messages m JOIN sources s ON s.id = m.source_id WHERE s.project_id = ?1"
        <> " AND ?2 = ?2 AND ?3 = ?3 ORDER BY s.number, m.position",
      )
    "spans.jsonl" ->
      Ok(
        "SELECT json_object('id', p.id, 'artifact', " <> alias_of("p.artifact_id") <> ", 'artifact_id',"
        <> " p.artifact_id, 'source', printf('SRC-%06d', p.source_number), 'source_id', p.source_id,"
        <> " 'message_id', p.message_id, 'position', p.position, 'start', p.start_offset, 'end', p.end_offset,"
        <> " 'quote', p.quote, 'quote_hash', p.quote_hash, 'locator', p.locator, 'created_by', p.created_by,"
        <> " 'created_at', p.created_at)"
        <> " FROM source_spans p JOIN artifacts a ON a.id = p.artifact_id WHERE p.project_id = ?1 AND "
        <> kept("p.artifact_id") <> " ORDER BY a.number, p.created_at, p.id",
      )
    "compositions.jsonl" ->
      Ok(
        "SELECT json_object('alias', printf('CMP-%06d', c.number), 'id', c.id, 'title', c.title, 'form', c.form,"
        <> " 'notes', c.notes, 'version', CASE WHEN ?3 = '[]' THEN c.version ELSE 1 + (SELECT count(*)"
        <> " FROM domain_events e WHERE e.aggregate_id = c.id AND e.event_type LIKE 'CompositionItem%' AND NOT EXISTS"
        <> " (SELECT 1 FROM json_each(?3) x WHERE instr(e.payload, x.value) > 0)) END,"
        <> " 'created_by', c.created_by, 'created_at', c.created_at,"
        <> " 'updated_at', c.updated_at, 'items', json((SELECT json_group_array(json(item)) FROM"
        <> " (SELECT json_object('item_id', i.id, 'position', i.position, 'artifact', " <> alias_of("i.artifact_id") <> ","
        <> " 'artifact_id', i.artifact_id, 'composition', (SELECT printf('CMP-%06d', h.number) FROM compositions h"
        <> " WHERE h.id = i.child_id), 'composition_id', i.child_id, 'pinned_revision', i.pinned_revision,"
        <> " 'note', i.note) AS item"
        <> " FROM composition_items i WHERE i.composition_id = c.id AND (i.artifact_id IS NULL OR " <> kept("i.artifact_id") <> ")"
        <> " ORDER BY i.position))))"
        <> " FROM compositions c WHERE c.project_id = ?1 ORDER BY c.number",
      )
    "entities.jsonl" ->
      Ok(
        "SELECT json_object('alias', CASE n.kind WHEN 'person' THEN 'PER' WHEN 'character' THEN 'CHR'"
        <> " WHEN 'organization' THEN 'ORG' WHEN 'location' THEN 'LOC' WHEN 'event' THEN 'EVT'"
        <> " WHEN 'technology' THEN 'TEC' WHEN 'concept' THEN 'CPT' WHEN 'object' THEN 'OBJ' ELSE 'INS' END"
        <> " || printf('-%06d', n.number), 'id', n.id, 'number', n.number, 'kind', n.kind, 'name', n.name,"
        <> " 'reality', n.reality, 'based_on', n.based_on, 'notes', n.notes, 'created_by', n.created_by,"
        <> " 'created_at', n.created_at, 'updated_at', n.updated_at,"
        <> " 'names', json((SELECT json_group_array(json_object('kind', x.kind, 'value', x.value)) FROM"
        <> " (SELECT kind, value FROM entity_names WHERE entity_id = n.id ORDER BY position) x)),"
        <> " 'mentions', json((SELECT json_group_array(json(m)) FROM (SELECT json_object('artifact', "
        <> alias_of("em.artifact_id") <> ", 'artifact_id', em.artifact_id, 'via', em.via, 'created_at', em.created_at) AS m"
        <> " FROM entity_mentions em JOIN artifacts a ON a.id = em.artifact_id WHERE em.entity_id = n.id AND "
        <> kept("em.artifact_id") <> " ORDER BY a.number))))"
        <> " FROM entities n WHERE n.project_id = ?1 ORDER BY n.number",
      )
    "relationships.jsonl" ->
      Ok(
        "SELECT json_object('alias', printf('REL-%06d', r.number), 'id', r.id, 'number', r.number,"
        <> " 'subject', " <> entity_alias_sql("r.subject_id") <> ", 'subject_id', r.subject_id,"
        <> " 'predicate', r.predicate, 'object', " <> entity_alias_sql("r.object_id") <> ", 'object_id', r.object_id,"
        <> " 'direction', r.direction, 'world', r.world, 'context', r.context, 'valid_from', r.valid_from,"
        <> " 'valid_to', r.valid_to, 'status', r.status, 'confidence', r.confidence,"
        <> " 'superseded_by', (SELECT printf('REL-%06d', x.number) FROM relationships x WHERE x.id = r.superseded_by),"
        <> " 'superseded_by_id', r.superseded_by, 'revision', r.revision, 'created_by', r.created_by,"
        <> " 'created_at', r.created_at, 'updated_at', r.updated_at,"
        <> " 'evidence', json((SELECT json_group_array(json(v)) FROM (SELECT CASE WHEN ev.artifact_id IS NOT NULL"
        <> " THEN json_object('kind', 'artifact', 'alias', " <> alias_of("ev.artifact_id") <> ", 'id', ev.artifact_id)"
        <> " ELSE json_object('kind', 'source', 'alias', (SELECT printf('SRC-%06d', s.number) FROM sources s"
        <> " WHERE s.id = ev.source_id), 'id', ev.source_id) END AS v FROM relationship_evidence ev"
        <> " WHERE ev.relationship_id = r.id AND (ev.artifact_id IS NULL OR " <> kept("ev.artifact_id") <> ")"
        <> " ORDER BY ev.position))))"
        <> " FROM relationships r WHERE r.project_id = ?1 ORDER BY r.number",
      )
    "statements.jsonl" ->
      Ok(
        "SELECT json_object('alias', printf('STM-%06d', t.number), 'id', t.id, 'number', t.number,"
        <> " 'subject', " <> entity_alias_sql("t.subject_id") <> ", 'subject_id', t.subject_id,"
        <> " 'predicate', t.predicate, 'object', " <> entity_alias_sql("t.object_id") <> ", 'object_id', t.object_id,"
        <> " 'value', t.value, 'negated', json(CASE t.negated WHEN 1 THEN 'true' ELSE 'false' END),"
        <> " 'world', t.world, 'basis', t.basis, 'told_by', " <> entity_alias_sql("t.told_by_id") <> ", 'told_by_id', t.told_by_id,"
        <> " 'context', t.context, 'valid_from', t.valid_from,"
        <> " 'valid_to', t.valid_to, 'status', t.status, 'confidence', t.confidence,"
        <> " 'superseded_by', (SELECT printf('STM-%06d', x.number) FROM statements x WHERE x.id = t.superseded_by),"
        <> " 'superseded_by_id', t.superseded_by, 'revision', t.revision, 'created_by', t.created_by,"
        <> " 'created_at', t.created_at, 'updated_at', t.updated_at,"
        <> " 'evidence', json((SELECT json_group_array(json(v)) FROM (SELECT CASE WHEN ev.artifact_id IS NOT NULL"
        <> " THEN json_object('stance', ev.stance, 'kind', 'artifact', 'alias', " <> alias_of("ev.artifact_id") <> ", 'id', ev.artifact_id)"
        <> " ELSE json_object('stance', ev.stance, 'kind', 'source', 'alias', (SELECT printf('SRC-%06d', s.number) FROM sources s"
        <> " WHERE s.id = ev.source_id), 'id', ev.source_id) END AS v FROM statement_evidence ev"
        <> " WHERE ev.statement_id = t.id AND (ev.artifact_id IS NULL OR " <> kept("ev.artifact_id") <> ")"
        <> " ORDER BY ev.position))))"
        <> " FROM statements t WHERE t.project_id = ?1 ORDER BY t.number",
      )
    "author.jsonl" ->
      Ok(
        "SELECT json_object('item_id', u.id, 'number', u.number, 'alias', printf('AUT-%06d', u.number),"
        <> " 'kind', u.kind, 'text', u.text, 'scope', u.scope, 'removed', u.removed, 'revision', u.revision,"
        <> " 'created_by', u.created_by, 'created_at', u.created_at, 'updated_at', u.updated_at)"
        <> " FROM author_items u WHERE u.project_id = ?1 AND ?2 = ?2 AND ?3 = ?3 ORDER BY u.number",
      )
    "proposals.jsonl" ->
      Ok(
        "SELECT json_object('proposal_id', p.id, 'number', p.number, 'alias', printf('PRP-%06d', p.number),"
        <> " 'action', p.action, 'targets', json(p.targets), 'motivation', p.motivation,"
        <> " 'observations', json(p.observations), 'benefit', p.benefit, 'cost', p.cost, 'risks', json(p.risks),"
        <> " 'authorization', p.authorization, 'status', p.status, 'reason', p.reason, 'decided_by', p.decided_by,"
        <> " 'revision', p.revision, 'created_by', p.created_by, 'created_at', p.created_at, 'updated_at', p.updated_at)"
        <> " FROM proposals p WHERE p.project_id = ?1 AND ?2 = ?2 AND NOT EXISTS (SELECT 1 FROM json_each(?3) x"
        <> " WHERE x.value = p.id OR instr(p.targets, x.value) > 0) ORDER BY p.number",
      )
    "policies.jsonl" ->
      Ok(
        "SELECT json_object('policy_id', p.id, 'number', p.number, 'alias', printf('POL-%06d', p.number),"
        <> " 'action', p.action, 'kinds', json(p.kinds), 'provider', p.provider, 'max_tokens', p.max_tokens,"
        <> " 'until', p.until, 'private', json(CASE p.private WHEN 1 THEN 'true' ELSE 'false' END),"
        <> " 'max_depth', p.max_depth, 'reason', p.reason, 'revoked', p.revoked, 'revoked_by', p.revoked_by,"
        <> " 'revision', p.revision, 'created_by', p.created_by, 'created_at', p.created_at, 'updated_at', p.updated_at)"
        <> " FROM policies p WHERE p.project_id = ?1 AND ?2 = ?2 AND ?3 = ?3 ORDER BY p.number",
      )
    "runs.jsonl" ->
      Ok(
        "SELECT json_object('run_id', r.id, 'number', r.number, 'alias', printf('RUN-%06d', r.number),"
        <> " 'action', r.action, 'inputs', json(r.inputs), 'targets', json(r.targets), 'created_by', r.created_by,"
        <> " 'authorized_by', r.authorized_by, 'proposal_id', r.proposal_id, 'model', r.model, 'max_steps', r.max_steps,"
        <> " 'max_seconds', r.max_seconds, 'max_tokens', r.max_tokens, 'status', r.status, 'steps', json(r.steps),"
        <> " 'tokens_used', r.tokens_used, 'reason', r.reason, 'running_since', r.running_since,"
        <> " 'finished_at', r.finished_at, 'revision', r.revision, 'created_at', r.created_at, 'updated_at', r.updated_at)"
        <> " FROM runs r WHERE r.project_id = ?1 AND ?2 = ?2 AND NOT EXISTS (SELECT 1 FROM json_each(?3) x"
        <> " WHERE x.value = r.id OR instr(r.targets, x.value) > 0) ORDER BY r.number",
      )
    "plans.jsonl" ->
      Ok(
        "SELECT json_object('plan_id', p.id, 'number', p.number, 'alias', printf('PLN-%06d', p.number),"
        <> " 'title', p.title, 'steps', json(p.steps), 'targets', json(p.targets), 'created_by', p.created_by, 'status', p.status,"
        <> " 'reason', p.reason, 'finished_at', p.finished_at, 'revision', p.revision, 'created_at', p.created_at,"
        <> " 'updated_at', p.updated_at)"
        <> " FROM plans p WHERE p.project_id = ?1 AND ?2 = ?2 AND NOT EXISTS (SELECT 1 FROM json_each(?3) x"
        <> " WHERE x.value = p.id OR instr(p.targets, x.value) > 0) ORDER BY p.number",
      )
    "candidates.jsonl" ->
      Ok(
        "SELECT json_object('candidate_id', x.id, 'number', x.number, 'alias', printf('CND-%06d', x.number),"
        <> " 'run_id', x.run_id, 'model', x.model, 'source_id', x.source_id, 'source_alias', x.source_alias,"
        <> " 'message', x.message, 'message_id', x.message_id, 'start', x.start_at, 'end', x.end_at, 'quote', x.quote,"
        <> " 'kind', x.kind, 'title', x.title, 'reason', x.reason, 'status', x.status, 'artifact_id', x.artifact_id,"
        <> " 'decision', x.decision, 'decided_by', x.decided_by, 'revision', x.revision, 'created_by', x.created_by,"
        <> " 'created_at', x.created_at, 'updated_at', x.updated_at)"
        <> " FROM candidates x WHERE x.project_id = ?1 AND ?2 = ?2 AND NOT EXISTS (SELECT 1 FROM json_each(?3) p"
        <> " WHERE p.value = x.id OR p.value = x.artifact_id) ORDER BY x.number",
      )
    "opportunities.jsonl" ->
      Ok(
        "SELECT json_object('opportunity_id', x.id, 'number', x.number, 'alias', printf('OPP-%06d', x.number),"
        <> " 'artifacts', json_array(json_object('artifact_id', x.first_id, 'alias', x.first_alias, 'title', x.first_title),"
        <> " json_object('artifact_id', x.second_id, 'alias', x.second_alias, 'title', x.second_title)),"
        <> " 'bases', json(x.bases), 'score', x.score, 'explanation', x.explanation, 'benefit', x.benefit,"
        <> " 'uncertainty', x.uncertainty, 'next_action', x.next_action, 'next_step', x.next_step, 'status', x.status,"
        <> " 'decision', x.decision, 'decided_by', x.decided_by, 'revision', x.revision, 'created_by', x.created_by,"
        <> " 'created_at', x.created_at, 'updated_at', x.updated_at)"
        <> " FROM opportunities x WHERE x.project_id = ?1 AND ?2 = ?2 AND NOT EXISTS (SELECT 1 FROM json_each(?3) p"
        <> " WHERE p.value = x.id OR p.value = x.first_id OR p.value = x.second_id) ORDER BY x.number",
      )
    "author_inferences.jsonl" ->
      Ok(
        "SELECT json_object('inference_id', x.id, 'number', x.number, 'alias', printf('INF-%06d', x.number),"
        <> " 'kind', x.kind, 'text', x.text, 'scope', x.scope, 'evidence', json(x.evidence), 'differs_from', json(x.differs_from),"
        <> " 'status', x.status, 'reason', x.reason, 'confirmed_as', json(x.confirmed_as), 'revision', x.revision,"
        <> " 'created_by', x.created_by, 'created_at', x.created_at, 'updated_at', x.updated_at)"
        <> " FROM author_inferences x WHERE x.project_id = ?1 AND ?2 = ?2 AND NOT EXISTS (SELECT 1 FROM json_each(?3) p"
        <> " JOIN json_each(x.evidence) v ON json_extract(v.value, '$.id') = p.value)"
        <> " AND x.id NOT IN (SELECT value FROM json_each(?3)) ORDER BY x.number",
      )
    "subscriptions.jsonl" ->
      Ok(
        "SELECT json_object('subscription_id', x.id, 'number', x.number, 'alias', printf('SUB-%06d', x.number),"
        <> " 'artifact_id', x.artifact_id, 'artifact_alias', x.artifact_alias, 'watch', json(x.watch),"
        <> " 'since_seq', x.since_seq, 'status', x.status, 'reason', x.reason, 'revision', x.revision,"
        <> " 'created_by', x.created_by, 'created_at', x.created_at, 'updated_at', x.updated_at)"
        <> " FROM subscriptions x WHERE x.project_id = ?1 AND ?2 = ?2 AND NOT EXISTS (SELECT 1 FROM json_each(?3) p"
        <> " WHERE p.value = x.id OR p.value = x.artifact_id) ORDER BY x.number",
      )
    "feedback.jsonl" ->
      Ok(
        "SELECT json_object('feedback_id', f.id, 'number', f.number, 'alias', printf('FBK-%06d', f.number),"
        <> " 'subject_kind', f.subject_kind, 'subject_id', f.subject_id, 'subject_alias', f.subject_alias,"
        <> " 'action', f.action, 'suggested_by', f.suggested_by, 'kind', f.kind, 'note', f.note,"
        <> " 'context', json(f.context), 'targets', json(f.targets), 'given_by', f.given_by, 'created_at', f.created_at)"
        <> " FROM feedback f WHERE f.project_id = ?1 AND ?2 = ?2 AND NOT EXISTS (SELECT 1 FROM json_each(?3) x"
        <> " WHERE x.value = f.id OR instr(f.targets, x.value) > 0) ORDER BY f.number",
      )
    "events.jsonl" ->
      Ok(
        "SELECT json_object('seq', e.seq, 'id', e.id, 'type', e.event_type, 'aggregate_id', e.aggregate_id,"
        <> " 'aggregate', " <> alias_of("e.aggregate_id") <> ", 'actor', e.actor, 'occurred_at', e.occurred_at,"
        <> " 'schema_version', e.schema_version, 'correlation_id', e.correlation_id, 'causation_id',"
        <> " e.causation_id, 'payload', json(e.payload))"
        <> " FROM domain_events e WHERE e.project_id = ?1 AND NOT EXISTS (SELECT 1 FROM json_each(?3) x"
        <> " WHERE e.aggregate_id = x.value OR instr(e.payload, x.value) > 0) ORDER BY e.seq",
      )
    other -> Error("no export file " <> other)
  }
  case sql {
    Error(message) -> Error(message)
    Ok(query) ->
      case glust_sqlite.query(db, query, [Text(project_id), Text(aliases), Text(left_out)]) {
        Error(SqlError(message)) -> Error(message)
        Ok(rows) ->
          list.try_map(rows, fn(row) {
            case row {
              [Text(line)] -> Ok(line)
              _ -> Error("unexpected row in the " <> file <> " export")
            }
          })
      }
  }
}

/// The ids a public export leaves out: the private artifacts given, and
/// every aggregate whose first event is left out because it names one of
/// them (a run started on a private artifact, a proposal about one, an
/// opportunity that pairs one), and so on for what names those in turn.
/// Leaving out the first event and keeping the later ones would make an
/// export whose events describe records it does not have (N14.5).
pub fn left_out_closure(db: Connection, project_id: String, left_out: String) -> Result(String, String) {
  let sql =
    "WITH RECURSIVE gone(id) AS (SELECT value FROM json_each(?2)"
    <> " UNION SELECT t.id FROM (SELECT id, project_id, targets FROM proposals UNION ALL SELECT id, project_id, targets"
    <> " FROM runs UNION ALL SELECT id, project_id, targets FROM plans UNION ALL SELECT id, project_id, targets"
    <> " FROM feedback) t JOIN json_each(?2) x ON instr(t.targets, x.value) > 0 WHERE t.project_id = ?1 UNION"
    <> " SELECT e.aggregate_id FROM domain_events e JOIN gone g ON e.aggregate_id = g.id"
    <> " OR instr(e.payload, g.id) > 0 WHERE e.project_id = ?1 AND e.seq = (SELECT min(f.seq)"
    <> " FROM domain_events f WHERE f.project_id = ?1 AND f.aggregate_id = e.aggregate_id))"
    <> " SELECT json_group_array(id) FROM gone"
  case glust_sqlite.query(db, sql, [Text(project_id), Text(left_out)]) {
    Ok([[Text(ids)]]) -> Ok(ids)
    Ok(_) -> Error("unexpected result while listing what a public export leaves out")
    Error(SqlError(message)) -> Error(message)
  }
}

// Project import (FR-CON-004, N14) ------------------------------------------

/// One export file to bring back: its name and its records as one JSON
/// array (the lines of a .jsonl file joined, or the artifacts' front matter
/// with their text under "content").
pub type ImportFile {
  ImportFile(name: String, records: String)
}

/// Write a project from an export into this database in one transaction:
/// every row keeps its id, so nothing else in the export has to change.
/// Events keep their numbers too, since a subscription's event names the
/// event it started after; a database that already uses those numbers is
/// refused before anything is written. Each table is filled by one statement over `json_each`, the inverse of
/// `export_lines`. The caller has checked the manifest and every hash.
pub fn import_project(
  db: Connection,
  project: Project,
  compared_through: Int,
  files: List(ImportFile),
) -> Result(Nil, String) {
  let records = fn(name) {
    case list.find(files, fn(f) { f.name == name }) {
      Ok(f) -> f.records
      Error(Nil) -> "[]"
    }
  }
  let get = fn(path) { "json_extract(value, '$." <> path <> "')" }
  let number_of = fn(path) { "CAST(substr(" <> get(path) <> ", 5) AS INTEGER)" }
  let steps = [
    #(
      "artifacts",
      "INSERT INTO artifacts (" <> columns <> ") SELECT " <> get("id") <> ", ?2, CAST(" <> get("number")
        <> " AS INTEGER), " <> get("kind") <> ", " <> get("title") <> ", " <> get("content") <> ", "
        <> get("epistemic_status") <> ", " <> get("canon_status") <> ", " <> get("revision") <> ", "
        <> get("content_hash") <> ", " <> get("tags") <> ", (SELECT json_group_array(json_array("
        <> "json_extract(d.value, '$.dimension'), json_extract(d.value, '$.date'))) FROM (SELECT value FROM"
        <> " json_each(a.value, '$.dates') ORDER BY key) d), " <> get("created_by") <> ", " <> get("created_at")
        <> ", " <> get("updated_at") <> ", " <> get("subtype") <> ", " <> get("importance") <> ", "
        <> get("language") <> ", " <> get("editorial_status") <> ", " <> get("metadata")
        <> " FROM json_each(?1) a",
      "artifacts",
    ),
    #(
      "revisions.jsonl",
      "INSERT INTO artifact_revisions (artifact_id, revision, title, content, content_hash, created_at, created_by)"
        <> " SELECT " <> get("artifact_id") <> ", " <> get("revision") <> ", " <> get("title") <> ", "
        <> get("content") <> ", " <> get("content_hash") <> ", " <> get("created_at") <> ", " <> get("created_by")
        <> " FROM json_each(?1) WHERE ?2 = ?2",
      "revisions.jsonl",
    ),
    #(
      "search",
      "INSERT INTO artifact_search (title, content, artifact_id) SELECT title, content, id FROM artifacts"
        <> " WHERE project_id = ?2 AND ?1 = ?1 ORDER BY number",
      "",
    ),
    #(
      "search rows",
      "INSERT INTO artifact_search_rows (artifact_id, search_rowid) SELECT s.artifact_id, s.rowid FROM"
        <> " artifact_search s JOIN artifacts a ON a.id = s.artifact_id WHERE a.project_id = ?2 AND ?1 = ?1",
      "",
    ),
    #(
      "links.jsonl",
      "INSERT INTO links (id, project_id, from_id, to_id, link_type, note, epistemic, created_by, created_at, closed_at)"
        <> " SELECT " <> get("id") <> ", ?2, " <> get("from_id") <> ", " <> get("to_id") <> ", " <> get("type")
        <> ", " <> get("note") <> ", " <> get("epistemic_status") <> ", " <> get("created_by") <> ", "
        <> get("created_at") <> ", " <> get("closed_at") <> " FROM json_each(?1)",
      "links.jsonl",
    ),
    #(
      "sources.jsonl",
      "INSERT INTO sources (id, project_id, number, title, source_type, author, date_code, url, notes, created_by, created_at)"
        <> " SELECT " <> get("id") <> ", ?2, " <> number_of("alias") <> ", " <> get("title") <> ", " <> get("type")
        <> ", " <> get("author") <> ", " <> get("date") <> ", " <> get("url") <> ", " <> get("notes") <> ", "
        <> get("created_by") <> ", " <> get("created_at") <> " FROM json_each(?1)",
      "sources.jsonl",
    ),
    #(
      "conversations",
      "INSERT INTO conversations (source_id, project_id, external_id, format, content_hash, original, original_hash, imported_at)"
        <> " SELECT " <> get("id") <> ", ?2, " <> get("conversation.external_id") <> ", " <> get("conversation.format")
        <> ", " <> get("conversation.content_hash") <> ", " <> get("conversation.original") <> ", "
        <> get("conversation.original_hash") <> ", " <> get("conversation.imported_at")
        <> " FROM json_each(?1) WHERE json_type(value, '$.conversation') = 'object'",
      "sources.jsonl",
    ),
    #(
      "messages.jsonl",
      "INSERT INTO messages (id, source_id, position, speaker, sent_at, text, content_hash) SELECT " <> get("id")
        <> ", " <> get("source_id") <> ", " <> get("position") <> ", " <> get("speaker") <> ", " <> get("sent_at")
        <> ", " <> get("text") <> ", " <> get("content_hash") <> " FROM json_each(?1) WHERE ?2 = ?2",
      "messages.jsonl",
    ),
    #(
      "spans.jsonl",
      "INSERT INTO source_spans (id, project_id, artifact_id, source_id, source_number, message_id, position,"
        <> " start_offset, end_offset, quote, quote_hash, locator, created_by, created_at) SELECT " <> get("id")
        <> ", ?2, " <> get("artifact_id") <> ", " <> get("source_id") <> ", " <> number_of("source") <> ", "
        <> get("message_id") <> ", " <> get("position") <> ", " <> get("start") <> ", " <> get("end") <> ", "
        <> get("quote") <> ", " <> get("quote_hash") <> ", " <> get("locator") <> ", " <> get("created_by") <> ", "
        <> get("created_at") <> " FROM json_each(?1)",
      "spans.jsonl",
    ),
    #(
      "compositions.jsonl",
      "INSERT INTO compositions (id, project_id, number, title, form, notes, version, created_by, created_at, updated_at)"
        <> " SELECT " <> get("id") <> ", ?2, " <> number_of("alias") <> ", " <> get("title") <> ", " <> get("form")
        <> ", " <> get("notes") <> ", " <> get("version") <> ", " <> get("created_by") <> ", " <> get("created_at")
        <> ", " <> get("updated_at") <> " FROM json_each(?1)",
      "compositions.jsonl",
    ),
    #(
      "composition items",
      // An export from before item ids were written gets new random ones.
      "INSERT INTO composition_items (id, composition_id, position, artifact_id, child_id, pinned_revision, note)"
        <> " SELECT coalesce(json_extract(i.value, '$.item_id'), lower(hex(randomblob(16)))),"
        <> " json_extract(c.value, '$.id'), json_extract(i.value, '$.position'), json_extract(i.value, '$.artifact_id'),"
        <> " json_extract(i.value, '$.composition_id'), json_extract(i.value, '$.pinned_revision'),"
        <> " json_extract(i.value, '$.note') FROM json_each(?1) c, json_each(c.value, '$.items') i WHERE ?2 = ?2",
      "compositions.jsonl",
    ),
    #(
      "entities.jsonl",
      "INSERT INTO entities (id, project_id, number, kind, name, folded, reality, based_on, notes, created_by, created_at, updated_at)"
        <> " SELECT " <> get("id") <> ", ?2, " <> get("number") <> ", " <> get("kind") <> ", " <> get("name") <> ", "
        <> get("folded") <> ", " <> get("reality") <> ", " <> get("based_on") <> ", " <> get("notes") <> ", "
        <> get("created_by") <> ", " <> get("created_at") <> ", " <> get("updated_at") <> " FROM json_each(?1)",
      "entities.jsonl",
    ),
    #(
      "entity names",
      "INSERT INTO entity_names (entity_id, position, kind, value, folded) SELECT json_extract(e.value, '$.id'),"
        <> " n.key + 1, json_extract(n.value, '$.kind'), json_extract(n.value, '$.value'), json_extract(n.value, '$.folded')"
        <> " FROM json_each(?1) e, json_each(e.value, '$.names') n WHERE ?2 = ?2",
      "entities.jsonl",
    ),
    #(
      "entity mentions",
      // An export from before mentions had a time gets the entity's.
      "INSERT INTO entity_mentions (entity_id, artifact_id, via, created_at) SELECT json_extract(e.value, '$.id'),"
        <> " json_extract(m.value, '$.artifact_id'), json_extract(m.value, '$.via'),"
        <> " coalesce(json_extract(m.value, '$.created_at'), json_extract(e.value, '$.created_at'))"
        <> " FROM json_each(?1) e, json_each(e.value, '$.mentions') m WHERE ?2 = ?2",
      "entities.jsonl",
    ),
    #(
      "relationships.jsonl",
      "INSERT INTO relationships (id, project_id, number, subject_id, predicate, object_id, direction, context, valid_from,"
        <> " valid_from_low, valid_to, valid_to_high, world, status, confidence, superseded_by, revision, created_by,"
        <> " created_at, updated_at) SELECT " <> get("id") <> ", ?2, " <> get("number") <> ", " <> get("subject_id")
        <> ", " <> get("predicate") <> ", " <> get("object_id") <> ", " <> get("direction") <> ", " <> get("context")
        <> ", " <> get("valid_from") <> ", " <> get("valid_from_low") <> ", " <> get("valid_to") <> ", "
        <> get("valid_to_high") <> ", " <> get("world") <> ", " <> get("status") <> ", " <> get("confidence") <> ", "
        <> get("superseded_by_id") <> ", " <> get("revision") <> ", " <> get("created_by") <> ", " <> get("created_at")
        <> ", " <> get("updated_at") <> " FROM json_each(?1)",
      "relationships.jsonl",
    ),
    #(
      "relationship evidence",
      "INSERT INTO relationship_evidence (relationship_id, position, artifact_id, source_id) SELECT"
        <> " json_extract(r.value, '$.id'), v.key + 1,"
        <> " CASE json_extract(v.value, '$.kind') WHEN 'artifact' THEN json_extract(v.value, '$.id') END,"
        <> " CASE json_extract(v.value, '$.kind') WHEN 'source' THEN json_extract(v.value, '$.id') END"
        <> " FROM json_each(?1) r, json_each(r.value, '$.evidence') v WHERE ?2 = ?2",
      "relationships.jsonl",
    ),
    #(
      "statements.jsonl",
      "INSERT INTO statements (id, project_id, number, subject_id, predicate, object_id, value, negated, world, context,"
        <> " valid_from, valid_from_low, valid_to, valid_to_high, status, confidence, superseded_by, revision, created_by,"
        <> " created_at, updated_at, basis, told_by_id) SELECT " <> get("id") <> ", ?2, " <> get("number") <> ", "
        <> get("subject_id") <> ", " <> get("predicate") <> ", " <> get("object_id") <> ", " <> get("value") <> ", "
        <> get("negated") <> ", " <> get("world") <> ", " <> get("context") <> ", " <> get("valid_from") <> ", "
        <> get("valid_from_low") <> ", " <> get("valid_to") <> ", " <> get("valid_to_high") <> ", " <> get("status")
        <> ", " <> get("confidence") <> ", " <> get("superseded_by_id") <> ", " <> get("revision") <> ", "
        <> get("created_by") <> ", " <> get("created_at") <> ", " <> get("updated_at") <> ", " <> get("basis") <> ", "
        <> get("told_by_id") <> " FROM json_each(?1)",
      "statements.jsonl",
    ),
    #(
      "statement evidence",
      "INSERT INTO statement_evidence (statement_id, position, stance, artifact_id, source_id) SELECT"
        <> " json_extract(t.value, '$.id'), v.key + 1, json_extract(v.value, '$.stance'),"
        <> " CASE json_extract(v.value, '$.kind') WHEN 'artifact' THEN json_extract(v.value, '$.id') END,"
        <> " CASE json_extract(v.value, '$.kind') WHEN 'source' THEN json_extract(v.value, '$.id') END"
        <> " FROM json_each(?1) t, json_each(t.value, '$.evidence') v WHERE ?2 = ?2",
      "statements.jsonl",
    ),
    #(
      "author.jsonl",
      "INSERT INTO author_items (id, project_id, number, kind, text, scope, removed, revision, created_by, created_at, updated_at)"
        <> " SELECT " <> get("item_id") <> ", ?2, " <> get("number") <> ", " <> get("kind") <> ", " <> get("text") <> ", "
        <> get("scope") <> ", " <> get("removed") <> ", " <> get("revision") <> ", " <> get("created_by") <> ", "
        <> get("created_at") <> ", " <> get("updated_at") <> " FROM json_each(?1)",
      "author.jsonl",
    ),
    #(
      "proposals.jsonl",
      "INSERT INTO proposals (id, project_id, number, action, targets, motivation, observations, benefit, cost, risks,"
        <> " authorization, status, reason, decided_by, revision, created_by, created_at, updated_at) SELECT "
        <> get("proposal_id") <> ", ?2, " <> get("number") <> ", " <> get("action") <> ", " <> get("targets") <> ", "
        <> get("motivation") <> ", " <> get("observations") <> ", " <> get("benefit") <> ", " <> get("cost") <> ", "
        <> get("risks") <> ", " <> get("authorization") <> ", " <> get("status") <> ", " <> get("reason") <> ", "
        <> get("decided_by") <> ", " <> get("revision") <> ", " <> get("created_by") <> ", " <> get("created_at") <> ", "
        <> get("updated_at") <> " FROM json_each(?1)",
      "proposals.jsonl",
    ),
    #(
      "policies.jsonl",
      "INSERT INTO policies (id, project_id, number, action, kinds, provider, max_tokens, until, private, max_depth, reason,"
        <> " revoked, revoked_by, revision, created_by, created_at, updated_at) SELECT " <> get("policy_id") <> ", ?2, "
        <> get("number") <> ", " <> get("action") <> ", " <> get("kinds") <> ", " <> get("provider") <> ", "
        <> get("max_tokens") <> ", " <> get("until") <> ", " <> get("private") <> ", " <> get("max_depth") <> ", "
        <> get("reason") <> ", " <> get("revoked") <> ", " <> get("revoked_by") <> ", " <> get("revision") <> ", "
        <> get("created_by") <> ", " <> get("created_at") <> ", " <> get("updated_at") <> " FROM json_each(?1)",
      "policies.jsonl",
    ),
    #(
      "runs.jsonl",
      "INSERT INTO runs (id, project_id, number, action, inputs, targets, created_by, authorized_by, proposal_id, model,"
        <> " max_steps, max_seconds, max_tokens, status, steps, tokens_used, reason, running_since, finished_at, revision,"
        <> " created_at, updated_at) SELECT " <> get("run_id") <> ", ?2, " <> get("number") <> ", " <> get("action") <> ", "
        <> get("inputs") <> ", " <> get("targets") <> ", " <> get("created_by") <> ", " <> get("authorized_by") <> ", "
        <> get("proposal_id") <> ", " <> get("model") <> ", " <> get("max_steps") <> ", " <> get("max_seconds") <> ", "
        <> get("max_tokens") <> ", " <> get("status") <> ", " <> get("steps") <> ", " <> get("tokens_used") <> ", "
        <> get("reason") <> ", " <> get("running_since") <> ", " <> get("finished_at") <> ", " <> get("revision") <> ", "
        <> get("created_at") <> ", " <> get("updated_at") <> " FROM json_each(?1)",
      "runs.jsonl",
    ),
    #(
      "plans.jsonl",
      // An export from before plans had targets gets none.
      "INSERT INTO plans (id, project_id, number, title, steps, targets, created_by, status, reason, finished_at, revision,"
        <> " created_at, updated_at) SELECT " <> get("plan_id") <> ", ?2, " <> get("number") <> ", " <> get("title") <> ", "
        <> get("steps") <> ", coalesce(" <> get("targets") <> ", '[]'), " <> get("created_by") <> ", " <> get("status")
        <> ", " <> get("reason") <> ", " <> get("finished_at") <> ", " <> get("revision") <> ", " <> get("created_at")
        <> ", " <> get("updated_at") <> " FROM json_each(?1)",
      "plans.jsonl",
    ),
    #(
      "feedback.jsonl",
      "INSERT INTO feedback (id, project_id, number, subject_kind, subject_id, subject_alias, action, suggested_by, kind,"
        <> " note, context, targets, given_by, created_at) SELECT " <> get("feedback_id") <> ", ?2, " <> get("number")
        <> ", " <> get("subject_kind") <> ", " <> get("subject_id") <> ", " <> get("subject_alias") <> ", "
        <> get("action") <> ", " <> get("suggested_by") <> ", " <> get("kind") <> ", " <> get("note") <> ", "
        <> get("context") <> ", coalesce(" <> get("targets") <> ", '[]'), " <> get("given_by") <> ", "
        <> get("created_at") <> " FROM json_each(?1)",
      "feedback.jsonl",
    ),
    #(
      "candidates.jsonl",
      "INSERT INTO candidates (id, project_id, number, run_id, model, source_id, source_alias, message, message_id,"
        <> " start_at, end_at, quote, kind, title, reason, status, artifact_id, decision, decided_by, revision, created_by,"
        <> " created_at, updated_at) SELECT " <> get("candidate_id") <> ", ?2, " <> get("number") <> ", " <> get("run_id")
        <> ", " <> get("model") <> ", " <> get("source_id") <> ", " <> get("source_alias") <> ", " <> get("message")
        <> ", " <> get("message_id") <> ", " <> get("start") <> ", " <> get("end") <> ", " <> get("quote") <> ", "
        <> get("kind") <> ", " <> get("title") <> ", " <> get("reason") <> ", " <> get("status") <> ", "
        <> get("artifact_id") <> ", " <> get("decision") <> ", " <> get("decided_by") <> ", " <> get("revision") <> ", "
        <> get("created_by") <> ", " <> get("created_at") <> ", " <> get("updated_at") <> " FROM json_each(?1)",
      "candidates.jsonl",
    ),
    #(
      "opportunities.jsonl",
      "INSERT INTO opportunities (id, project_id, number, first_id, first_alias, first_title, second_id, second_alias,"
        <> " second_title, bases, score, explanation, benefit, uncertainty, next_action, next_step, status, decision,"
        <> " decided_by, revision, created_by, created_at, updated_at) SELECT " <> get("opportunity_id") <> ", ?2, "
        <> get("number") <> ", " <> get("artifacts[0].artifact_id") <> ", " <> get("artifacts[0].alias") <> ", "
        <> get("artifacts[0].title") <> ", " <> get("artifacts[1].artifact_id") <> ", " <> get("artifacts[1].alias")
        <> ", " <> get("artifacts[1].title") <> ", " <> get("bases") <> ", " <> get("score") <> ", "
        <> get("explanation") <> ", " <> get("benefit") <> ", " <> get("uncertainty") <> ", " <> get("next_action")
        <> ", " <> get("next_step") <> ", " <> get("status") <> ", " <> get("decision") <> ", " <> get("decided_by")
        <> ", " <> get("revision") <> ", " <> get("created_by") <> ", " <> get("created_at") <> ", " <> get("updated_at")
        <> " FROM json_each(?1)",
      "opportunities.jsonl",
    ),
    #(
      "author_inferences.jsonl",
      "INSERT INTO author_inferences (id, project_id, number, kind, text, scope, evidence, differs_from, status, reason,"
        <> " confirmed_as, revision, created_by, created_at, updated_at) SELECT " <> get("inference_id") <> ", ?2, "
        <> get("number") <> ", " <> get("kind") <> ", " <> get("text") <> ", " <> get("scope") <> ", " <> get("evidence")
        <> ", " <> get("differs_from") <> ", " <> get("status") <> ", " <> get("reason") <> ", " <> get("confirmed_as")
        <> ", " <> get("revision") <> ", " <> get("created_by") <> ", " <> get("created_at") <> ", " <> get("updated_at")
        <> " FROM json_each(?1)",
      "author_inferences.jsonl",
    ),
    #(
      "counters",
      "INSERT INTO counters (project_id, last_number, last_source_number, last_composition_number, last_entity_number,"
        <> " last_relationship_number, last_statement_number, last_author_item_number, last_proposal_number,"
        <> " last_policy_number, last_run_number, last_plan_number, last_feedback_number, last_candidate_number,"
        <> " last_opportunity_number, last_subscription_number, last_inference_number) SELECT ?2"
        <> string.concat(
          list.map(
            [
              "artifacts", "sources", "compositions", "entities", "relationships", "statements", "author_items",
              "proposals", "policies", "runs", "plans", "feedback", "candidates", "opportunities", "subscriptions",
              "author_inferences",
            ],
            fn(table) { ", (SELECT coalesce(max(number), 0) FROM " <> table <> " WHERE project_id = ?2)" },
          ),
        )
        <> " WHERE ?1 = ?1",
      "",
    ),
  ]
  let outcome =
    glust_sqlite.transaction(db, fn(tx) {
      let events = records("events.jsonl")
      use _ <- result.try(case
        glust_sqlite.query(
          tx,
          "SELECT coalesce((SELECT max(seq) FROM domain_events), 0), coalesce((SELECT min(" <> get("seq")
            <> ") FROM json_each(?1)), 0)",
          [Text(events)],
        )
      {
        Ok([[Int(used), Int(first)]]) if first > 0 && used >= first ->
          Error(SqlError(
            "this database already has events numbered up to " <> int.to_string(used)
            <> " and the export's start at " <> int.to_string(first)
            <> "; event numbers are kept because the project's own records refer to them, so import into a new database",
          ))
        Ok(_) -> Ok(Nil)
        Error(e) -> Error(SqlError("events.jsonl: " <> e.message))
      })
      use _ <- result.try(glust_sqlite.execute(
        tx,
        "INSERT INTO projects (id, name, created_at, slug) VALUES (?, ?, ?, ?)",
        [Text(project.id), Text(project.name), Text(project.created_at), Text(project.slug)],
      ))
      use _ <- result.try(
        list.try_each(steps, fn(step) {
          let #(label, sql, file) = step
          glust_sqlite.execute(tx, sql, [Text(records(file)), Text(project.id)])
          |> result.map_error(fn(e) { SqlError(label <> ": " <> e.message) })
        }),
      )
      use _ <- result.try(
        glust_sqlite.execute(
          tx,
          "INSERT INTO domain_events (seq, id, event_type, project_id, aggregate_id, actor, occurred_at, schema_version,"
            <> " correlation_id, causation_id, payload) SELECT " <> get("seq") <> ", " <> get("id") <> ", "
            <> get("type") <> ", ?2, " <> get("aggregate_id") <> ", " <> get("actor") <> ", " <> get("occurred_at")
            <> ", " <> get("schema_version") <> ", " <> get("correlation_id") <> ", " <> get("causation_id") <> ", "
            <> get("payload") <> " FROM json_each(?1) ORDER BY key",
          [Text(events), Text(project.id)],
        )
        |> result.map_error(fn(e) { SqlError("events.jsonl: " <> e.message) }),
      )
      // A subscription names the event it started after, so it comes after the events.
      use _ <- result.try(
        glust_sqlite.execute(
          tx,
          "INSERT INTO subscriptions (id, project_id, number, artifact_id, artifact_alias, watch, since_seq, status, reason,"
            <> " revision, created_by, created_at, updated_at) SELECT " <> get("subscription_id") <> ", ?2, "
            <> get("number") <> ", " <> get("artifact_id") <> ", " <> get("artifact_alias") <> ", " <> get("watch")
            <> ", " <> get("since_seq") <> ", " <> get("status") <> ", " <> get("reason") <> ", " <> get("revision")
            <> ", " <> get("created_by") <> ", " <> get("created_at") <> ", " <> get("updated_at") <> " FROM json_each(?1)",
          [Text(records("subscriptions.jsonl")), Text(project.id)],
        )
        |> result.map_error(fn(e) { SqlError("subscriptions.jsonl: " <> e.message) }),
      )
      // Where the subscriptions stopped reading the log.
      use _ <- result.try(
        glust_sqlite.execute(
          tx,
          "UPDATE counters SET last_subscription_number = (SELECT coalesce(max(number), 0) FROM subscriptions"
            <> " WHERE project_id = ?1), last_evaluated_seq = ?2"
            <> " WHERE project_id = ?1",
          [Text(project.id), Int(compared_through)],
        ),
      )
      Ok(Nil)
    })
  case outcome {
    Ok(Nil) -> Ok(Nil)
    Error(SqlError(message)) -> Error(message)
  }
}

// Event replay (FR-EVT-005) --------------------------------------------------

/// What a replay needs: every event (seq, type, aggregate id, payload text)
/// in order, every artifact, and every link id with whether it is open.
pub fn replay_inputs(
  db: Connection,
) -> Result(#(List(#(Int, String, String, String)), List(Artifact), List(#(String, Bool))), String) {
  case
    glust_sqlite.query(db, "SELECT seq, event_type, aggregate_id, payload FROM domain_events ORDER BY seq", []),
    glust_sqlite.query(db, "SELECT " <> columns <> " FROM artifacts ORDER BY project_id, number", []),
    glust_sqlite.query(db, "SELECT id, closed_at IS NULL FROM links ORDER BY id", [])
  {
    Error(SqlError(message)), _, _ | _, Error(SqlError(message)), _ | _, _, Error(SqlError(message)) ->
      Error(message)
    Ok(event_rows), Ok(artifact_rows), Ok(link_rows) -> {
      let events =
        list.try_map(event_rows, fn(row) {
          case row {
            [Int(seq), Text(event_type), Text(aggregate), Text(payload)] -> Ok(#(seq, event_type, aggregate, payload))
            _ -> Error("unexpected row in domain_events")
          }
        })
      let links =
        list.try_map(link_rows, fn(row) {
          case row {
            [Text(id), Int(open)] -> Ok(#(id, open == 1))
            _ -> Error("unexpected row in links")
          }
        })
      case events, all_artifacts(artifact_rows, []), links {
        Ok(e), Ok(a), Ok(l) -> Ok(#(e, a, l))
        Error(message), _, _ | _, Error(message), _ | _, _, Error(message) -> Error(message)
      }
    }
  }
}

// Entities (FR-ENT-001 to FR-ENT-004) ---------------------------------------

/// Reserve the project's next entity number, store what `build` makes from
/// it, and the mentions `then` asks for, with every event, in one
/// transaction. A promoted tag (FR-ENT-004) makes the entity and attaches
/// every tagged artifact at once, or nothing at all.
pub fn create_entity(
  db: Connection,
  project_id: String,
  build: fn(Int) -> Result(#(Entity, DomainEvent), String),
  then: fn(Entity) -> List(Mention),
) -> Result(Entity, String) {
  let result =
    glust_sqlite.transaction(db, fn(tx) {
      case glust_sqlite.query(tx, "SELECT last_entity_number FROM counters WHERE project_id = ?", [Text(project_id)]) {
        Ok([[Int(last)]]) ->
          case build(last + 1) {
            Error(message) -> Error(SqlError(message))
            Ok(#(e, evt)) -> {
              use _ <- sql_then(
                glust_sqlite.execute(tx, "UPDATE counters SET last_entity_number = ? WHERE project_id = ?", [
                  Int(e.number),
                  Text(project_id),
                ]),
              )
              use _ <- sql_then(
                glust_sqlite.execute(
                  tx,
                  "INSERT INTO entities (id, project_id, number, kind, name, folded, reality, based_on, notes, created_by, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                  [
                    Text(e.id),
                    Text(e.project_id),
                    Int(e.number),
                    Text(entity.kind_code(e.kind)),
                    Text(e.name),
                    Text(entity.fold(e.name)),
                    Text(entity.reality_code(e.reality)),
                    maybe_text(e.based_on),
                    Text(e.notes),
                    Text(e.created_by),
                    Text(e.created_at),
                    Text(e.updated_at),
                  ],
                ),
              )
              use _ <- sql_then(insert_names(tx, e))
              use _ <- sql_then(append(tx, evt))
              use _ <- sql_then(insert_mentions(tx, e, then(e)))
              Ok(e)
            }
          }
        Ok(_) -> Error(SqlError("the project has no number counter"))
        Error(e) -> Error(e)
      }
    })
  case result {
    Ok(e) -> Ok(e)
    Error(SqlError(message)) -> Error(message)
  }
}

/// An artifact to attach to an entity, how, and the event that says so.
pub type Mention {
  Mention(artifact_id: String, via: String, at: String, event: DomainEvent)
}

fn insert_names(tx: Connection, e: Entity) -> Result(Nil, glust_sqlite.SqlError) {
  list.index_fold(e.names, Ok(Nil), fn(done, n, i) {
    use _ <- sql_then(done)
    glust_sqlite.execute(
      tx,
      "INSERT INTO entity_names (entity_id, position, kind, value, folded) VALUES (?, ?, ?, ?, ?)",
      [Text(e.id), Int(i + 1), Text(entity.name_kind_code(n.kind)), Text(n.value), Text(entity.fold(n.value))],
    )
    |> result_nil_sql
  })
}

fn insert_mentions(tx: Connection, e: Entity, mentions: List(Mention)) -> Result(Nil, glust_sqlite.SqlError) {
  list.fold(mentions, Ok(Nil), fn(done, m) {
    use _ <- sql_then(done)
    use _ <- sql_then(
      glust_sqlite.execute(
        tx,
        "INSERT INTO entity_mentions (entity_id, artifact_id, via, created_at) VALUES (?, ?, ?, ?)",
        [Text(e.id), Text(m.artifact_id), Text(m.via), Text(m.at)],
      ),
    )
    append(tx, m.event) |> result_nil_sql
  })
}

fn result_nil_sql(outcome: Result(a, glust_sqlite.SqlError)) -> Result(Nil, glust_sqlite.SqlError) {
  case outcome {
    Ok(_) -> Ok(Nil)
    Error(e) -> Error(e)
  }
}

/// Store an entity's new names with their event.
pub fn save_entity_names(db: Connection, e: Entity, evt: DomainEvent) -> Result(Nil, String) {
  let result =
    glust_sqlite.transaction(db, fn(tx) {
      use _ <- sql_then(glust_sqlite.execute(tx, "DELETE FROM entity_names WHERE entity_id = ?", [Text(e.id)]))
      use _ <- sql_then(insert_names(tx, e))
      use _ <- sql_then(
        glust_sqlite.execute(tx, "UPDATE entities SET updated_at = ? WHERE id = ?", [Text(e.updated_at), Text(e.id)]),
      )
      append(tx, evt) |> result_nil_sql
    })
  case result {
    Ok(_) -> Ok(Nil)
    Error(SqlError(message)) -> Error(message)
  }
}

/// Attach artifacts to an entity, with their events, in one transaction.
pub fn add_mentions(db: Connection, e: Entity, mentions: List(Mention)) -> Result(Nil, String) {
  case glust_sqlite.transaction(db, fn(tx) { insert_mentions(tx, e, mentions) }) {
    Ok(_) -> Ok(Nil)
    Error(SqlError(message)) -> Error(message)
  }
}

pub fn remove_mention(db: Connection, e: Entity, artifact_id: String, evt: DomainEvent) -> Result(Nil, String) {
  let result =
    glust_sqlite.transaction(db, fn(tx) {
      case
        glust_sqlite.execute(tx, "DELETE FROM entity_mentions WHERE entity_id = ? AND artifact_id = ?", [
          Text(e.id),
          Text(artifact_id),
        ])
      {
        Ok(1) -> append(tx, evt) |> result_nil_sql
        Ok(_) -> Error(SqlError("the artifact does not mention " <> entity.alias(e)))
        Error(err) -> Error(err)
      }
    })
  case result {
    Ok(_) -> Ok(Nil)
    Error(SqlError(message)) -> Error(message)
  }
}

const entity_columns = "id, project_id, number, kind, name, reality, based_on, notes, created_by, created_at, updated_at"

pub fn get_entity(db: Connection, project_id: String, reference: entity.Reference) -> Result(Entity, String) {
  let #(where, key, shown) = case reference {
    entity.ByNumber(n) -> #("number = ?", Int(n), "number " <> ids.format_number(n))
    entity.ByMachineId(id) -> #("id = ?", Text(id), id)
  }
  case
    glust_sqlite.query(db, "SELECT " <> entity_columns <> " FROM entities WHERE project_id = ? AND " <> where, [
      Text(project_id),
      key,
    ])
  {
    Ok([row]) -> entity_of_row(db, row)
    Ok(_) -> Error("no entity " <> shown <> " in this project")
    Error(SqlError(message)) -> Error(message)
  }
}

/// Entities of a project by number, of one kind when `kind` is not "".
pub fn list_entities(db: Connection, project_id: String, kind: String) -> Result(List(Entity), String) {
  let #(filter, params) = case kind {
    "" -> #("", [Text(project_id)])
    k -> #(" AND kind = ?", [Text(project_id), Text(k)])
  }
  case
    glust_sqlite.query(db, "SELECT " <> entity_columns <> " FROM entities WHERE project_id = ?" <> filter <> " ORDER BY number", params)
  {
    Error(SqlError(message)) -> Error(message)
    Ok(rows) -> list.try_map(rows, fn(row) { entity_of_row(db, row) })
  }
}

/// Entities whose name or other names hold `folded` (already folded), with
/// the name that matched (FR-ENT-003).
pub fn search_entities(db: Connection, project_id: String, folded: String) -> Result(List(#(Entity, String)), String) {
  let pattern = "%" <> like_escape(folded) <> "%"
  case
    glust_sqlite.query(
      db,
      "SELECT e.id, e.name, (SELECT n.value FROM entity_names n WHERE n.entity_id = e.id AND n.folded LIKE ?2 ESCAPE '\\' ORDER BY n.position LIMIT 1) FROM entities e WHERE e.project_id = ?1 AND (e.folded LIKE ?2 ESCAPE '\\' OR EXISTS (SELECT 1 FROM entity_names n WHERE n.entity_id = e.id AND n.folded LIKE ?2 ESCAPE '\\')) ORDER BY e.number",
      [Text(project_id), Text(pattern)],
    )
  {
    Error(SqlError(message)) -> Error(message)
    Ok(rows) ->
      list.try_map(rows, fn(row) {
        case row {
          [Text(id), Text(name), other] ->
            case get_entity(db, project_id, entity.ByMachineId(id)) {
              Ok(e) ->
                case string.contains(entity.fold(name), folded), other {
                  True, _ -> Ok(#(e, name))
                  False, Text(value) -> Ok(#(e, value))
                  False, _ -> Ok(#(e, name))
                }
              Error(message) -> Error(message)
            }
          _ -> Error("unexpected row in entity search")
        }
      })
  }
}

fn like_escape(text: String) -> String {
  text |> string.replace("\\", "\\\\") |> string.replace("%", "\\%") |> string.replace("_", "\\_")
}

/// The artifacts that mention an entity, by artifact number, with how each
/// was attached.
pub fn mentions_of(db: Connection, project_id: String, entity_id: String) -> Result(List(#(Artifact, String)), String) {
  case
    glust_sqlite.query(
      db,
      "SELECT m.via, " <> prefixed_columns("a") <> " FROM entity_mentions m JOIN artifacts a ON a.id = m.artifact_id WHERE m.entity_id = ? AND a.project_id = ? ORDER BY a.number",
      [Text(entity_id), Text(project_id)],
    )
  {
    Error(SqlError(message)) -> Error(message)
    Ok(rows) ->
      list.try_map(rows, fn(row) {
        case row {
          [Text(via), ..rest] -> result_map(to_artifact(rest), fn(a) { #(a, via) })
          _ -> Error("unexpected row in mentions")
        }
      })
  }
}

/// The entities an artifact mentions, by entity number.
pub fn entities_of(db: Connection, project_id: String, artifact_id: String) -> Result(List(Entity), String) {
  case
    glust_sqlite.query(
      db,
      "SELECT e.id FROM entity_mentions m JOIN entities e ON e.id = m.entity_id WHERE m.artifact_id = ? AND e.project_id = ? ORDER BY e.number",
      [Text(artifact_id), Text(project_id)],
    )
  {
    Error(SqlError(message)) -> Error(message)
    Ok(rows) ->
      list.try_map(rows, fn(row) {
        case row {
          [Text(id)] -> get_entity(db, project_id, entity.ByMachineId(id))
          _ -> Error("unexpected row in mentions")
        }
      })
  }
}

fn prefixed_columns(table: String) -> String {
  string.split(columns, ", ") |> list.map(fn(c) { table <> "." <> c }) |> string.join(", ")
}

fn result_map(outcome: Result(a, String), f: fn(a) -> b) -> Result(b, String) {
  case outcome {
    Ok(value) -> Ok(f(value))
    Error(message) -> Error(message)
  }
}

fn entity_of_row(db: Connection, row: List(Value)) -> Result(Entity, String) {
  case row {
    [
      Text(id),
      Text(project_id),
      Int(number),
      Text(kind),
      Text(name),
      Text(reality),
      based_on,
      Text(notes),
      Text(created_by),
      Text(created_at),
      Text(updated_at),
    ] ->
      case entity.parse_kind(kind), entity.parse_reality(reality), names_of(db, id) {
        Ok(k), Ok(r), Ok(names) ->
          Ok(entity.Entity(
            id: id,
            project_id: project_id,
            number: number,
            kind: k,
            name: name,
            names: names,
            reality: r,
            based_on: optional_text(based_on),
            notes: notes,
            created_by: created_by,
            created_at: created_at,
            updated_at: updated_at,
          ))
        Error(message), _, _ | _, Error(message), _ | _, _, Error(message) -> Error(message)
      }
    _ -> Error("unexpected row in entities")
  }
}

fn names_of(db: Connection, entity_id: String) -> Result(List(entity.Name), String) {
  case
    glust_sqlite.query(db, "SELECT kind, value FROM entity_names WHERE entity_id = ? ORDER BY position", [
      Text(entity_id),
    ])
  {
    Error(SqlError(message)) -> Error(message)
    Ok(rows) ->
      list.try_map(rows, fn(row) {
        case row {
          [Text(kind), Text(value)] -> result_map(entity.parse_name_kind(kind), fn(k) { entity.Name(k, value) })
          _ -> Error("unexpected row in entity names")
        }
      })
  }
}

// Relationships between entities (N8.2) ----------------------------------------

/// Record a relationship and, in the same transaction, save the
/// relationships it changes (the one it supersedes), each with its event.
pub fn create_relationship(
  db: Connection,
  project_id: String,
  build: fn(Int) -> Result(#(Relationship, DomainEvent), String),
  then: fn(Relationship) -> Result(List(#(Relationship, DomainEvent)), String),
) -> Result(Relationship, String) {
  let result =
    glust_sqlite.transaction(db, fn(tx) {
      case
        glust_sqlite.query(tx, "SELECT last_relationship_number FROM counters WHERE project_id = ?", [
          Text(project_id),
        ])
      {
        Ok([[Int(last)]]) ->
          case build(last + 1) {
            Error(message) -> Error(SqlError(message))
            Ok(#(r, evt)) -> {
              use _ <- sql_then(
                glust_sqlite.execute(tx, "UPDATE counters SET last_relationship_number = ? WHERE project_id = ?", [
                  Int(r.number),
                  Text(project_id),
                ]),
              )
              let #(from, from_low) = period_values(r.valid_from, True)
              let #(to, to_high) = period_values(r.valid_to, False)
              use _ <- sql_then(
                glust_sqlite.execute(
                  tx,
                  "INSERT INTO relationships (id, project_id, number, subject_id, predicate, object_id, direction, context, valid_from, valid_from_low, valid_to, valid_to_high, world, status, confidence, superseded_by, revision, created_by, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                  [
                    Text(r.id),
                    Text(r.project_id),
                    Int(r.number),
                    Text(r.subject),
                    Text(r.predicate),
                    Text(r.object),
                    Text(relationship.direction_code(r.direction)),
                    Text(r.context),
                    from,
                    from_low,
                    to,
                    to_high,
                    Text(world.code(r.world)),
                    Text(kinds.epistemic_code(r.status)),
                    maybe_int(r.confidence),
                    maybe_text(r.superseded_by),
                    Int(r.revision),
                    Text(r.created_by),
                    Text(r.created_at),
                    Text(r.updated_at),
                  ],
                ),
              )
              use _ <- sql_then(insert_evidence(tx, r))
              use _ <- sql_then(append(tx, evt))
              case then(r) {
                Error(message) -> Error(SqlError(message))
                Ok(updates) -> {
                  use _ <- sql_then(
                    list.fold(updates, Ok(Nil), fn(done, pair) {
                      use _ <- sql_then(done)
                      update_relationship(tx, pair.0, pair.1)
                    }),
                  )
                  Ok(r)
                }
              }
            }
          }
        Ok(_) -> Error(SqlError("the project has no number counter"))
        Error(e) -> Error(e)
      }
    })
  case result {
    Ok(r) -> Ok(r)
    Error(SqlError(message)) -> Error(message)
  }
}

/// Save a changed relationship and its event.
pub fn save_relationship(db: Connection, r: Relationship, evt: DomainEvent) -> Result(Nil, String) {
  case glust_sqlite.transaction(db, fn(tx) { update_relationship(tx, r, evt) }) {
    Ok(_) -> Ok(Nil)
    Error(SqlError(message)) -> Error(message)
  }
}

fn update_relationship(tx: Connection, r: Relationship, evt: DomainEvent) -> Result(Nil, glust_sqlite.SqlError) {
  let #(from, from_low) = period_values(r.valid_from, True)
  let #(to, to_high) = period_values(r.valid_to, False)
  use _ <- sql_then(
    glust_sqlite.execute(
      tx,
      "UPDATE relationships SET direction = ?, context = ?, valid_from = ?, valid_from_low = ?, valid_to = ?, valid_to_high = ?, status = ?, confidence = ?, superseded_by = ?, revision = ?, updated_at = ? WHERE id = ?",
      [
        Text(relationship.direction_code(r.direction)),
        Text(r.context),
        from,
        from_low,
        to,
        to_high,
        Text(kinds.epistemic_code(r.status)),
        maybe_int(r.confidence),
        maybe_text(r.superseded_by),
        Int(r.revision),
        Text(r.updated_at),
        Text(r.id),
      ],
    ),
  )
  use _ <- sql_then(
    glust_sqlite.execute(tx, "DELETE FROM relationship_evidence WHERE relationship_id = ?", [Text(r.id)]),
  )
  use _ <- sql_then(insert_evidence(tx, r))
  append(tx, evt) |> result_nil_sql
}

fn insert_evidence(tx: Connection, r: Relationship) -> Result(Nil, glust_sqlite.SqlError) {
  list.index_fold(r.evidence, Ok(Nil), fn(done, e, i) {
    use _ <- sql_then(done)
    let #(artifact_id, source_id) = case e.kind {
      relationship.ArtifactEvidence -> #(Text(e.id), Null)
      relationship.SourceEvidence -> #(Null, Text(e.id))
    }
    glust_sqlite.execute(
      tx,
      "INSERT INTO relationship_evidence (relationship_id, position, artifact_id, source_id) VALUES (?, ?, ?, ?)",
      [Text(r.id), Int(i + 1), artifact_id, source_id],
    )
    |> result_nil_sql
  })
}

/// A valid time as stored: the author's text and its lower bound (for a
/// start) or upper bound (for an end).
fn period_values(date: Option(dates.FuzzyDate), start: Bool) -> #(Value, Value) {
  case date {
    None -> #(Null, Null)
    Some(d) -> {
      let #(low, high) = dates.bounds(d)
      #(Text(dates.to_code(d)), case start {
        True -> Text(low)
        False -> Text(high)
      })
    }
  }
}

fn maybe_int(value: Option(Int)) -> Value {
  case value {
    Some(n) -> Int(n)
    None -> Null
  }
}

const relationship_columns = "id, project_id, number, subject_id, predicate, object_id, direction, context, valid_from, valid_to, world, status, confidence, superseded_by, revision, created_by, created_at, updated_at"

pub fn get_relationship(db: Connection, project_id: String, reference: Reference) -> Result(Relationship, String) {
  let #(where, key, shown) = case reference {
    ByNumber(n) -> #("number = ?", Int(n), relationship.prefix <> "-" <> ids.format_number(n))
    ByMachineId(id) -> #("id = ?", Text(id), id)
  }
  case
    glust_sqlite.query(
      db,
      "SELECT " <> relationship_columns <> " FROM relationships WHERE project_id = ? AND " <> where,
      [Text(project_id), key],
    )
  {
    Ok([row]) -> relationship_of_row(db, row)
    Ok(_) -> Error("no relationship " <> shown <> " in this project")
    Error(SqlError(message)) -> Error(message)
  }
}

/// What `list_relationships` keeps.
pub type RelationshipFilter {
  RelationshipFilter(
    /// Relationships this entity is in, as subject or object.
    entity_id: Option(String),
    /// A stored world code.
    world: Option(String),
    /// With no world named, keep possible worlds too (FR-STM-003: canon
    /// views leave them out).
    possible: Bool,
    /// Relationships that hold at some time: its lower and upper bounds.
    at: Option(#(String, String)),
    /// Keep superseded relationships too.
    superseded: Bool,
  )
}

pub fn list_relationships(
  db: Connection,
  project_id: String,
  filter: RelationshipFilter,
) -> Result(List(Relationship), String) {
  let parts = [
    #("project_id = ?", [Text(project_id)]),
    ..list.flatten([
      case filter.entity_id {
        Some(id) -> [#("(subject_id = ? OR object_id = ?)", [Text(id), Text(id)])]
        None -> []
      },
      case filter.world, filter.possible {
        Some(w), _ -> [#("world = ?", [Text(w)])]
        None, True -> []
        None, False -> [#("world NOT LIKE 'possible:%'", [])]
      },
      case filter.at {
        Some(#(low, high)) -> [
          #("(valid_from_low IS NULL OR valid_from_low <= ?) AND (valid_to_high IS NULL OR valid_to_high >= ?)", [
            Text(high),
            Text(low),
          ]),
        ]
        None -> []
      },
      case filter.superseded {
        True -> []
        False -> [#("superseded_by IS NULL", [])]
      },
    ])
  ]
  let sql =
    "SELECT " <> relationship_columns <> " FROM relationships WHERE "
    <> string.join(list.map(parts, fn(p) { p.0 }), " AND ")
    <> " ORDER BY number"
  case glust_sqlite.query(db, sql, list.flat_map(parts, fn(p) { p.1 })) {
    Error(SqlError(message)) -> Error(message)
    Ok(rows) -> list.try_map(rows, fn(row) { relationship_of_row(db, row) })
  }
}

fn relationship_of_row(db: Connection, row: List(Value)) -> Result(Relationship, String) {
  case row {
    [
      Text(id),
      Text(project_id),
      Int(number),
      Text(subject),
      Text(predicate),
      Text(object),
      Text(direction),
      Text(context),
      valid_from,
      valid_to,
      Text(world_code),
      Text(status),
      confidence,
      superseded_by,
      Int(revision),
      Text(created_by),
      Text(created_at),
      Text(updated_at),
    ] -> {
      let parsed = {
        use d <- result_then(relationship.parse_direction(direction))
        use w <- result_then(world.from_code(world_code))
        use s <- result_then(kinds.parse_epistemic(status))
        use from <- result_then(stored_date(valid_from))
        use to <- result_then(stored_date(valid_to))
        use evidence <- result_then(evidence_of(db, id))
        Ok(relationship.Relationship(
          id: id,
          project_id: project_id,
          number: number,
          subject: subject,
          predicate: predicate,
          object: object,
          direction: d,
          context: context,
          valid_from: from,
          valid_to: to,
          world: w,
          status: s,
          evidence: evidence,
          confidence: case confidence {
            Int(n) -> Some(n)
            _ -> None
          },
          superseded_by: optional_text(superseded_by),
          revision: revision,
          created_by: created_by,
          created_at: created_at,
          updated_at: updated_at,
        ))
      }
      parsed
    }
    _ -> Error("unexpected row in relationships")
  }
}

fn stored_date(value: Value) -> Result(Option(dates.FuzzyDate), String) {
  case value {
    Text(code) ->
      case dates.parse(code) {
        Ok(d) -> Ok(Some(d))
        Error(message) -> Error(message)
      }
    _ -> Ok(None)
  }
}

fn evidence_of(db: Connection, relationship_id: String) -> Result(List(relationship.Evidence), String) {
  case
    glust_sqlite.query(
      db,
      "SELECT artifact_id, source_id FROM relationship_evidence WHERE relationship_id = ? ORDER BY position",
      [Text(relationship_id)],
    )
  {
    Error(SqlError(message)) -> Error(message)
    Ok(rows) ->
      list.try_map(rows, fn(row) {
        case row {
          [Text(a), Null] -> Ok(relationship.Evidence(relationship.ArtifactEvidence, a))
          [Null, Text(s)] -> Ok(relationship.Evidence(relationship.SourceEvidence, s))
          _ -> Error("unexpected row in relationship_evidence")
        }
      })
  }
}

fn result_then(r: Result(a, String), next: fn(a) -> Result(b, String)) -> Result(b, String) {
  case r {
    Ok(v) -> next(v)
    Error(e) -> Error(e)
  }
}

/// SQL for an entity's alias (CHR-000001) from its id column.
fn entity_alias_sql(column: String) -> String {
  "(SELECT CASE n.kind WHEN 'person' THEN 'PER' WHEN 'character' THEN 'CHR' WHEN 'organization' THEN 'ORG'"
  <> " WHEN 'location' THEN 'LOC' WHEN 'event' THEN 'EVT' WHEN 'technology' THEN 'TEC' WHEN 'concept' THEN 'CPT'"
  <> " WHEN 'object' THEN 'OBJ' ELSE 'INS' END || printf('-%06d', n.number) FROM entities n WHERE n.id = "
  <> column
  <> ")"
}

// Statements (N8.3) ------------------------------------------------------------

/// Record a statement and, in the same transaction, save the statements it
/// changes (the one it supersedes), each with its event.
pub fn create_statement(
  db: Connection,
  project_id: String,
  build: fn(Int) -> Result(#(Statement, DomainEvent), String),
  then: fn(Statement) -> Result(List(#(Statement, DomainEvent)), String),
) -> Result(Statement, String) {
  let result =
    glust_sqlite.transaction(db, fn(tx) {
      case
        glust_sqlite.query(tx, "SELECT last_statement_number FROM counters WHERE project_id = ?", [Text(project_id)])
      {
        Ok([[Int(last)]]) ->
          case build(last + 1) {
            Error(message) -> Error(SqlError(message))
            Ok(#(s, evt)) -> {
              use _ <- sql_then(
                glust_sqlite.execute(tx, "UPDATE counters SET last_statement_number = ? WHERE project_id = ?", [
                  Int(s.number),
                  Text(project_id),
                ]),
              )
              let #(from, from_low) = period_values(s.valid_from, True)
              let #(to, to_high) = period_values(s.valid_to, False)
              let #(object_id, value) = case s.object {
                statement.EntityObject(id) -> #(Text(id), Null)
                statement.Value(v) -> #(Null, Text(v))
              }
              use _ <- sql_then(
                glust_sqlite.execute(
                  tx,
                  "INSERT INTO statements (id, project_id, number, subject_id, predicate, object_id, value, negated, world, context, valid_from, valid_from_low, valid_to, valid_to_high, status, confidence, superseded_by, revision, created_by, created_at, updated_at, basis, told_by_id) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                  [
                    Text(s.id),
                    Text(s.project_id),
                    Int(s.number),
                    Text(s.subject),
                    Text(s.predicate),
                    object_id,
                    value,
                    Int(case s.negated {
                      True -> 1
                      False -> 0
                    }),
                    Text(world.code(s.world)),
                    Text(s.context),
                    from,
                    from_low,
                    to,
                    to_high,
                    Text(kinds.epistemic_code(s.status)),
                    maybe_int(s.confidence),
                    maybe_text(s.superseded_by),
                    Int(s.revision),
                    Text(s.created_by),
                    Text(s.created_at),
                    Text(s.updated_at),
                    maybe_text(option.map(s.basis, statement.basis_code)),
                    maybe_text(s.told_by),
                  ],
                ),
              )
              use _ <- sql_then(insert_cited(tx, s))
              use _ <- sql_then(append(tx, evt))
              case then(s) {
                Error(message) -> Error(SqlError(message))
                Ok(updates) -> {
                  use _ <- sql_then(
                    list.fold(updates, Ok(Nil), fn(done, pair) {
                      use _ <- sql_then(done)
                      update_statement(tx, pair.0, pair.1)
                    }),
                  )
                  Ok(s)
                }
              }
            }
          }
        Ok(_) -> Error(SqlError("the project has no number counter"))
        Error(e) -> Error(e)
      }
    })
  case result {
    Ok(s) -> Ok(s)
    Error(SqlError(message)) -> Error(message)
  }
}

/// Save a changed statement and its event.
pub fn save_statement(db: Connection, s: Statement, evt: DomainEvent) -> Result(Nil, String) {
  case glust_sqlite.transaction(db, fn(tx) { update_statement(tx, s, evt) }) {
    Ok(_) -> Ok(Nil)
    Error(SqlError(message)) -> Error(message)
  }
}

fn update_statement(tx: Connection, s: Statement, evt: DomainEvent) -> Result(Nil, glust_sqlite.SqlError) {
  let #(from, from_low) = period_values(s.valid_from, True)
  let #(to, to_high) = period_values(s.valid_to, False)
  use _ <- sql_then(
    glust_sqlite.execute(
      tx,
      "UPDATE statements SET context = ?, valid_from = ?, valid_from_low = ?, valid_to = ?, valid_to_high = ?, status = ?, confidence = ?, superseded_by = ?, revision = ?, updated_at = ? WHERE id = ?",
      [
        Text(s.context),
        from,
        from_low,
        to,
        to_high,
        Text(kinds.epistemic_code(s.status)),
        maybe_int(s.confidence),
        maybe_text(s.superseded_by),
        Int(s.revision),
        Text(s.updated_at),
        Text(s.id),
      ],
    ),
  )
  use _ <- sql_then(glust_sqlite.execute(tx, "DELETE FROM statement_evidence WHERE statement_id = ?", [Text(s.id)]))
  use _ <- sql_then(insert_cited(tx, s))
  append(tx, evt) |> result_nil_sql
}

fn insert_cited(tx: Connection, s: Statement) -> Result(Nil, glust_sqlite.SqlError) {
  list.index_fold(s.evidence, Ok(Nil), fn(done, c, i) {
    use _ <- sql_then(done)
    let #(artifact_id, source_id) = case c.evidence.kind {
      relationship.ArtifactEvidence -> #(Text(c.evidence.id), Null)
      relationship.SourceEvidence -> #(Null, Text(c.evidence.id))
    }
    glust_sqlite.execute(
      tx,
      "INSERT INTO statement_evidence (statement_id, position, stance, artifact_id, source_id) VALUES (?, ?, ?, ?, ?)",
      [Text(s.id), Int(i + 1), Text(statement.stance_code(c.stance)), artifact_id, source_id],
    )
    |> result_nil_sql
  })
}

const statement_columns = "id, project_id, number, subject_id, predicate, object_id, value, negated, world, context, valid_from, valid_to, status, confidence, superseded_by, revision, created_by, created_at, updated_at, basis, told_by_id"

pub fn get_statement(db: Connection, project_id: String, reference: Reference) -> Result(Statement, String) {
  let #(where, key, shown) = case reference {
    ByNumber(n) -> #("number = ?", Int(n), statement.prefix <> "-" <> ids.format_number(n))
    ByMachineId(id) -> #("id = ?", Text(id), id)
  }
  case
    glust_sqlite.query(
      db,
      "SELECT " <> statement_columns <> " FROM statements WHERE project_id = ? AND " <> where,
      [Text(project_id), key],
    )
  {
    Ok([row]) -> statement_of_row(db, row)
    Ok(_) -> Error("no statement " <> shown <> " in this project")
    Error(SqlError(message)) -> Error(message)
  }
}

/// What `list_statements` keeps.
pub type StatementFilter {
  StatementFilter(
    /// Statements about this entity, as subject or object.
    entity_id: Option(String),
    /// A stored world code.
    world: Option(String),
    /// With no world named, keep possible worlds too (FR-STM-003: canon
    /// views leave them out).
    possible: Bool,
    /// Statements that hold at some time: its lower and upper bounds.
    at: Option(#(String, String)),
    /// Words to find in the predicate, value or context (ASCII letters
    /// match in any case).
    text: Option(String),
    /// Keep superseded statements too.
    superseded: Bool,
  )
}

pub fn list_statements(db: Connection, project_id: String, filter: StatementFilter) -> Result(List(Statement), String) {
  let parts = [
    #("project_id = ?", [Text(project_id)]),
    ..list.flatten([
      case filter.entity_id {
        Some(id) -> [#("(subject_id = ? OR object_id = ?)", [Text(id), Text(id)])]
        None -> []
      },
      case filter.world, filter.possible {
        Some(w), _ -> [#("world = ?", [Text(w)])]
        None, True -> []
        None, False -> [#("world NOT LIKE 'possible:%'", [])]
      },
      case filter.at {
        Some(#(low, high)) -> [
          #("(valid_from_low IS NULL OR valid_from_low <= ?) AND (valid_to_high IS NULL OR valid_to_high >= ?)", [
            Text(high),
            Text(low),
          ]),
        ]
        None -> []
      },
      case filter.text {
        Some(words) -> [
          #("(replace(predicate, '_', ' ') || ' ' || coalesce(value, '') || ' ' || context) LIKE ? ESCAPE '\\'", [
            Text("%" <> like_escape(words) <> "%"),
          ]),
        ]
        None -> []
      },
      case filter.superseded {
        True -> []
        False -> [#("superseded_by IS NULL", [])]
      },
    ])
  ]
  let sql =
    "SELECT " <> statement_columns <> " FROM statements WHERE "
    <> string.join(list.map(parts, fn(p) { p.0 }), " AND ")
    <> " ORDER BY number"
  case glust_sqlite.query(db, sql, list.flat_map(parts, fn(p) { p.1 })) {
    Error(SqlError(message)) -> Error(message)
    Ok(rows) -> list.try_map(rows, fn(row) { statement_of_row(db, row) })
  }
}

fn statement_of_row(db: Connection, row: List(Value)) -> Result(Statement, String) {
  case row {
    [
      Text(id),
      Text(project_id),
      Int(number),
      Text(subject),
      Text(predicate),
      object_id,
      value,
      Int(negated),
      Text(world_code),
      Text(context),
      valid_from,
      valid_to,
      Text(status),
      confidence,
      superseded_by,
      Int(revision),
      Text(created_by),
      Text(created_at),
      Text(updated_at),
      basis,
      told_by,
    ] -> {
      use basis <- result_then(case basis {
        Text(code) -> statement.parse_basis(code) |> result.map(Some)
        _ -> Ok(None)
      })
      use object <- result_then(case object_id, value {
        Text(o), Null -> Ok(statement.EntityObject(o))
        Null, Text(v) -> Ok(statement.Value(v))
        _, _ -> Error("a statement row has both or neither of object and value")
      })
      use w <- result_then(world.from_code(world_code))
      use s <- result_then(kinds.parse_epistemic(status))
      use from <- result_then(stored_date(valid_from))
      use to <- result_then(stored_date(valid_to))
      use evidence <- result_then(cited_of(db, id))
      Ok(statement.Statement(
        id: id,
        project_id: project_id,
        number: number,
        subject: subject,
        predicate: predicate,
        object: object,
        negated: negated == 1,
        world: w,
        basis: basis,
        told_by: optional_text(told_by),
        context: context,
        valid_from: from,
        valid_to: to,
        status: s,
        evidence: evidence,
        confidence: case confidence {
          Int(n) -> Some(n)
          _ -> None
        },
        superseded_by: optional_text(superseded_by),
        revision: revision,
        created_by: created_by,
        created_at: created_at,
        updated_at: updated_at,
      ))
    }
    _ -> Error("unexpected row in statements")
  }
}

fn cited_of(db: Connection, statement_id: String) -> Result(List(statement.Cited), String) {
  case
    glust_sqlite.query(
      db,
      "SELECT stance, artifact_id, source_id FROM statement_evidence WHERE statement_id = ? ORDER BY position",
      [Text(statement_id)],
    )
  {
    Error(SqlError(message)) -> Error(message)
    Ok(rows) ->
      list.try_map(rows, fn(row) {
        case row {
          [Text(stance), a, s] -> {
            use stance <- result_then(statement.parse_stance(stance))
            case a, s {
              Text(a), Null -> Ok(statement.Cited(stance, relationship.Evidence(relationship.ArtifactEvidence, a)))
              Null, Text(s) -> Ok(statement.Cited(stance, relationship.Evidence(relationship.SourceEvidence, s)))
              _, _ -> Error("unexpected row in statement_evidence")
            }
          }
          _ -> Error("unexpected row in statement_evidence")
        }
      })
  }
}

// Canon decision history (N8.4) -------------------------------------------------

/// One canon decision, or one refused canon change, as its event recorded
/// it (FR-CAN-005, FR-CAN-006).
pub type CanonDecision {
  CanonDecision(
    seq: Int,
    occurred_at: String,
    actor: String,
    artifact_id: String,
    /// The artifact's alias and title now.
    alias: String,
    title: String,
    from: String,
    to: String,
    reason: String,
    /// Why the change was refused; None for a decision that was made.
    refusal: Option(String),
  )
}

/// Canon decisions and refusals of a project, oldest first; only one
/// artifact's when `artifact_id` is not "".
pub fn canon_history(db: Connection, project_id: String, artifact_id: String) -> Result(List(CanonDecision), String) {
  let #(only, params) = case artifact_id {
    "" -> #("", [Text(project_id)])
    id -> #(" AND e.aggregate_id = ?", [Text(project_id), Text(id)])
  }
  case
    glust_sqlite.query(
      db,
      "SELECT e.seq, e.occurred_at, e.actor, e.aggregate_id, a.kind, a.number, a.title,"
        <> " coalesce(json_extract(e.payload, '$.from'), ''), coalesce(json_extract(e.payload, '$.to'), ''),"
        <> " coalesce(json_extract(e.payload, '$.reason'), ''), json_extract(e.payload, '$.refusal')"
        <> " FROM domain_events e JOIN artifacts a ON a.id = e.aggregate_id"
        <> " WHERE e.project_id = ? AND e.event_type IN ('CanonDecisionRecorded', 'CanonChangeRefused')"
        <> only
        <> " ORDER BY e.seq",
      params,
    )
  {
    Error(SqlError(message)) -> Error(message)
    Ok(rows) ->
      list.try_map(rows, fn(row) {
        case row {
          [
            Int(seq),
            Text(at),
            Text(actor),
            Text(id),
            kind,
            number,
            Text(title),
            Text(from),
            Text(to),
            Text(reason),
            refusal,
          ] -> Ok(CanonDecision(seq, at, actor, id, subject(kind, number), title, from, to, reason, optional_text(refusal)))
          _ -> Error("unexpected row in canon history")
        }
      })
  }
}

/// Artifacts with at least one dated reference, oldest first; only those
/// that mention `entity_id` when it is given (the timeline, N8.5).
pub fn dated_artifacts(db: Connection, project_id: String, entity_id: Option(String)) -> Result(List(Artifact), String) {
  let #(mention, params) = case entity_id {
    None -> #("", [Text(project_id)])
    Some(id) -> #(
      " AND id IN (SELECT artifact_id FROM entity_mentions WHERE entity_id = ?)",
      [Text(project_id), Text(id)],
    )
  }
  case
    glust_sqlite.query(
      db,
      "SELECT " <> columns <> " FROM artifacts WHERE project_id = ? AND dates <> '[]'" <> mention <> " ORDER BY number",
      params,
    )
  {
    Error(SqlError(message)) -> Error(message)
    Ok(rows) -> all_artifacts(rows, [])
  }
}

// The author model (N9.1) ------------------------------------------------------

/// Record an author item with the project's next number, and its event.
pub fn create_author_item(
  db: Connection,
  project_id: String,
  build: fn(Int) -> Result(#(author.Item, DomainEvent), String),
) -> Result(author.Item, String) {
  let result =
    glust_sqlite.transaction(db, fn(tx) {
      case
        glust_sqlite.query(tx, "SELECT last_author_item_number FROM counters WHERE project_id = ?", [Text(project_id)])
      {
        Ok([[Int(last)]]) ->
          case build(last + 1) {
            Error(message) -> Error(SqlError(message))
            Ok(#(item, evt)) -> {
              use _ <- sql_then(
                glust_sqlite.execute(tx, "UPDATE counters SET last_author_item_number = ? WHERE project_id = ?", [
                  Int(item.number),
                  Text(project_id),
                ]),
              )
              use _ <- sql_then(
                glust_sqlite.execute(
                  tx,
                  "INSERT INTO author_items (id, project_id, number, kind, text, scope, removed, revision, created_by, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                  [
                    Text(item.id),
                    Text(item.project_id),
                    Int(item.number),
                    Text(author.kind_code(item.kind)),
                    Text(item.text),
                    Text(item.scope),
                    maybe_text(item.removed),
                    Int(item.revision),
                    Text(item.created_by),
                    Text(item.created_at),
                    Text(item.updated_at),
                  ],
                ),
              )
              use _ <- sql_then(append(tx, evt))
              Ok(item)
            }
          }
        Ok(_) -> Error(SqlError("the project has no number counter"))
        Error(e) -> Error(e)
      }
    })
  case result {
    Ok(item) -> Ok(item)
    Error(SqlError(message)) -> Error(message)
  }
}

/// Save a changed or removed author item and its event.
pub fn save_author_item(db: Connection, item: author.Item, evt: DomainEvent) -> Result(Nil, String) {
  let result =
    glust_sqlite.transaction(db, fn(tx) {
      use _ <- sql_then(
        glust_sqlite.execute(
          tx,
          "UPDATE author_items SET kind = ?, text = ?, scope = ?, removed = ?, revision = ?, updated_at = ? WHERE id = ?",
          [
            Text(author.kind_code(item.kind)),
            Text(item.text),
            Text(item.scope),
            maybe_text(item.removed),
            Int(item.revision),
            Text(item.updated_at),
            Text(item.id),
          ],
        ),
      )
      append(tx, evt) |> result_nil_sql
    })
  case result {
    Ok(_) -> Ok(Nil)
    Error(SqlError(message)) -> Error(message)
  }
}

const author_item_columns = "id, project_id, number, kind, text, scope, removed, revision, created_by, created_at, updated_at"

fn author_item_of_row(row: List(Value)) -> Result(author.Item, String) {
  case row {
    [
      Text(id),
      Text(project_id),
      Int(number),
      Text(kind),
      Text(item_text),
      Text(scope),
      removed,
      Int(revision),
      Text(created_by),
      Text(created_at),
      Text(updated_at),
    ] ->
      case author.parse_kind(kind), removed {
        Ok(k), Null -> Ok(author.Item(id, project_id, number, k, item_text, scope, None, revision, created_by, created_at, updated_at))
        Ok(k), Text(why) ->
          Ok(author.Item(id, project_id, number, k, item_text, scope, Some(why), revision, created_by, created_at, updated_at))
        _, _ -> Error("a stored author item is malformed")
      }
    _ -> Error("unexpected row in author_items")
  }
}

pub fn get_author_item(db: Connection, project_id: String, reference: Reference) -> Result(author.Item, String) {
  let #(where, key, shown) = case reference {
    ByNumber(n) -> #("number = ?", Int(n), author.prefix <> "-" <> ids.format_number(n))
    ByMachineId(id) -> #("id = ?", Text(id), id)
  }
  case
    glust_sqlite.query(
      db,
      "SELECT " <> author_item_columns <> " FROM author_items WHERE project_id = ? AND " <> where,
      [Text(project_id), key],
    )
  {
    Ok([row]) -> author_item_of_row(row)
    Ok(_) -> Error("no author item " <> shown <> " in this project")
    Error(SqlError(message)) -> Error(message)
  }
}

/// A project's author items in number order: of one kind (a stored code)
/// or all, and with or without removed ones.
pub fn list_author_items(
  db: Connection,
  project_id: String,
  kind: Option(String),
  include_removed: Bool,
) -> Result(List(author.Item), String) {
  let #(kind_sql, params) = case kind {
    Some(k) -> #(" AND kind = ?", [Text(project_id), Text(k)])
    None -> #("", [Text(project_id)])
  }
  let removed_sql = case include_removed {
    True -> ""
    False -> " AND removed IS NULL"
  }
  case
    glust_sqlite.query(
      db,
      "SELECT " <> author_item_columns <> " FROM author_items WHERE project_id = ?" <> kind_sql <> removed_sql <> " ORDER BY number",
      params,
    )
  {
    Ok(rows) -> list.try_map(rows, author_item_of_row)
    Error(SqlError(message)) -> Error(message)
  }
}

// Action proposals (N10.2) ---------------------------------------------------

fn string_array(items: List(String)) -> Value {
  Text(json.to_string(json.string_list(items)))
}

fn parse_strings(text: String) -> Result(List(String), Nil) {
  case glust_json.parse(text) {
    Error(_) -> Error(Nil)
    Ok(value) ->
      case glust_json.as_list(value) {
        Error(_) -> Error(Nil)
        Ok(items) -> list.try_map(items, fn(i) { glust_json.as_string(i) |> nil_error })
      }
  }
}

fn nil_error(r: Result(a, e)) -> Result(a, Nil) {
  case r {
    Ok(v) -> Ok(v)
    Error(_) -> Error(Nil)
  }
}

/// Record a proposal with the project's next number, and its event.
pub fn create_proposal(
  db: Connection,
  project_id: String,
  build: fn(Int) -> Result(#(Proposal, DomainEvent), String),
) -> Result(Proposal, String) {
  let result =
    glust_sqlite.transaction(db, fn(tx) {
      case glust_sqlite.query(tx, "SELECT last_proposal_number FROM counters WHERE project_id = ?", [Text(project_id)]) {
        Ok([[Int(last)]]) ->
          case build(last + 1) {
            Error(message) -> Error(SqlError(message))
            Ok(#(p, evt)) -> {
              use _ <- sql_then(
                glust_sqlite.execute(tx, "UPDATE counters SET last_proposal_number = ? WHERE project_id = ?", [
                  Int(p.number),
                  Text(project_id),
                ]),
              )
              use _ <- sql_then(
                glust_sqlite.execute(
                  tx,
                  "INSERT INTO proposals (" <> proposal_columns <> ") VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                  [
                    Text(p.id),
                    Text(p.project_id),
                    Int(p.number),
                    Text(p.action),
                    string_array(p.targets),
                    Text(p.motivation),
                    string_array(p.observations),
                    Text(p.benefit),
                    Text(p.cost),
                    string_array(p.risks),
                    Text(p.authorization),
                    Text(proposal.status_code(p.status)),
                    Text(p.reason),
                    Null,
                    Int(p.revision),
                    Text(p.created_by),
                    Text(p.created_at),
                    Text(p.updated_at),
                  ],
                ),
              )
              use _ <- sql_then(append(tx, evt))
              Ok(p)
            }
          }
        Ok(_) -> Error(SqlError("the project has no number counter"))
        Error(e) -> Error(e)
      }
    })
  case result {
    Ok(p) -> Ok(p)
    Error(SqlError(message)) -> Error(message)
  }
}

/// Save a decided proposal and its event.
pub fn save_proposal(db: Connection, p: Proposal, evt: DomainEvent) -> Result(Nil, String) {
  let result = glust_sqlite.transaction(db, fn(tx) { update_proposal(tx, p, evt) })
  case result {
    Ok(_) -> Ok(Nil)
    Error(SqlError(message)) -> Error(message)
  }
}

/// Save a proposal's decision and, in the same transaction, the feedback
/// it gives (FR-AUT-004): accepting records accepted, declining rejected.
pub fn save_proposal_with_feedback(
  db: Connection,
  p: Proposal,
  evt: DomainEvent,
  build: fn(Int) -> Result(#(Feedback, DomainEvent), String),
) -> Result(Nil, String) {
  let result =
    glust_sqlite.transaction(db, fn(tx) {
      use _ <- sql_then(update_proposal(tx, p, evt))
      insert_feedback(tx, p.project_id, p.targets, build) |> result_nil_sql
    })
  case result {
    Ok(_) -> Ok(Nil)
    Error(SqlError(message)) -> Error(message)
  }
}

fn update_proposal(tx: Connection, p: Proposal, evt: DomainEvent) -> Result(Nil, glust_sqlite.SqlError) {
      use _ <- sql_then(
        glust_sqlite.execute(
          tx,
          "UPDATE proposals SET status = ?, reason = ?, decided_by = ?, revision = ?, updated_at = ? WHERE id = ?",
          [
            Text(proposal.status_code(p.status)),
            Text(p.reason),
            case p.decided_by {
              "" -> Null
              who -> Text(who)
            },
            Int(p.revision),
            Text(p.updated_at),
            Text(p.id),
          ],
        ),
      )
      append(tx, evt) |> result_nil_sql
}

const proposal_columns = "id, project_id, number, action, targets, motivation, observations, benefit, cost, risks, authorization, status, reason, decided_by, revision, created_by, created_at, updated_at"

fn proposal_of_row(row: List(Value)) -> Result(Proposal, String) {
  case row {
    [
      Text(id),
      Text(project_id),
      Int(number),
      Text(action),
      Text(targets),
      Text(motivation),
      Text(observations),
      Text(benefit),
      Text(cost),
      Text(risks),
      Text(authorization),
      Text(status),
      Text(reason),
      decided_by,
      Int(revision),
      Text(created_by),
      Text(created_at),
      Text(updated_at),
    ] ->
      case parse_strings(targets), parse_strings(observations), parse_strings(risks), proposal.parse_status(status) {
        Ok(t), Ok(o), Ok(r), Ok(st) ->
          Ok(proposal.Proposal(
            id: id,
            project_id: project_id,
            number: number,
            action: action,
            targets: t,
            motivation: motivation,
            observations: o,
            benefit: benefit,
            cost: cost,
            risks: r,
            authorization: authorization,
            status: st,
            reason: reason,
            decided_by: case decided_by {
              Text(who) -> who
              _ -> ""
            },
            revision: revision,
            created_by: created_by,
            created_at: created_at,
            updated_at: updated_at,
          ))
        _, _, _, _ -> Error("a stored proposal is malformed")
      }
    _ -> Error("unexpected row in proposals")
  }
}

pub fn get_proposal(db: Connection, project_id: String, reference: Reference) -> Result(Proposal, String) {
  let #(where, key, shown) = case reference {
    ByNumber(n) -> #("number = ?", Int(n), proposal.prefix <> "-" <> ids.format_number(n))
    ByMachineId(id) -> #("id = ?", Text(id), id)
  }
  case
    glust_sqlite.query(db, "SELECT " <> proposal_columns <> " FROM proposals WHERE project_id = ? AND " <> where, [
      Text(project_id),
      key,
    ])
  {
    Ok([row]) -> proposal_of_row(row)
    Ok(_) -> Error("no proposal " <> shown <> " in this project")
    Error(SqlError(message)) -> Error(message)
  }
}

/// A project's proposals in number order, of one status (a stored code)
/// or all.
pub fn list_proposals(db: Connection, project_id: String, status: Option(String)) -> Result(List(Proposal), String) {
  let #(status_sql, params) = case status {
    Some(st) -> #(" AND status = ?", [Text(project_id), Text(st)])
    None -> #("", [Text(project_id)])
  }
  case
    glust_sqlite.query(
      db,
      "SELECT " <> proposal_columns <> " FROM proposals WHERE project_id = ?" <> status_sql <> " ORDER BY number",
      params,
    )
  {
    Ok(rows) -> list.try_map(rows, proposal_of_row)
    Error(SqlError(message)) -> Error(message)
  }
}

// Autonomy levels and policies (N10.3) --------------------------------------

/// A project's autonomy level: the last AutonomyLevelChanged event decides,
/// and with none it is the default.
pub fn autonomy_level(db: Connection, project_id: String) -> Result(Level, String) {
  case
    glust_sqlite.query(
      db,
      "SELECT json_extract(payload, '$.level') FROM domain_events"
        <> " WHERE project_id = ? AND event_type = 'AutonomyLevelChanged' ORDER BY seq DESC LIMIT 1",
      [Text(project_id)],
    )
  {
    Ok([]) -> Ok(autonomy.default_level())
    Ok([[Text(code)]]) -> autonomy.parse_level(code)
    Ok(_) -> Error("unexpected autonomy level")
    Error(SqlError(message)) -> Error(message)
  }
}

/// Record a policy with the project's next number, and its event.
pub fn create_policy(
  db: Connection,
  project_id: String,
  build: fn(Int) -> Result(#(Policy, DomainEvent), String),
) -> Result(Policy, String) {
  let result =
    glust_sqlite.transaction(db, fn(tx) {
      case glust_sqlite.query(tx, "SELECT last_policy_number FROM counters WHERE project_id = ?", [Text(project_id)]) {
        Ok([[Int(last)]]) ->
          case build(last + 1) {
            Error(message) -> Error(SqlError(message))
            Ok(#(p, evt)) -> {
              use _ <- sql_then(
                glust_sqlite.execute(tx, "UPDATE counters SET last_policy_number = ? WHERE project_id = ?", [
                  Int(p.number),
                  Text(project_id),
                ]),
              )
              use _ <- sql_then(
                glust_sqlite.execute(
                  tx,
                  "INSERT INTO policies (" <> policy_columns <> ") VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                  [
                    Text(p.id),
                    Text(p.project_id),
                    Int(p.number),
                    Text(p.action),
                    string_array(p.kinds),
                    Text(p.provider),
                    Int(p.max_tokens),
                    empty_as_null(p.until),
                    Int(case p.private {
                      True -> 1
                      False -> 0
                    }),
                    Int(p.max_depth),
                    Text(p.reason),
                    Null,
                    Null,
                    Int(p.revision),
                    Text(p.created_by),
                    Text(p.created_at),
                    Text(p.updated_at),
                  ],
                ),
              )
              use _ <- sql_then(append(tx, evt))
              Ok(p)
            }
          }
        Ok(_) -> Error(SqlError("the project has no number counter"))
        Error(e) -> Error(e)
      }
    })
  case result {
    Ok(p) -> Ok(p)
    Error(SqlError(message)) -> Error(message)
  }
}

/// Save a revoked policy and its event.
pub fn save_policy(db: Connection, p: Policy, evt: DomainEvent) -> Result(Nil, String) {
  let result =
    glust_sqlite.transaction(db, fn(tx) {
      use _ <- sql_then(
        glust_sqlite.execute(tx, "UPDATE policies SET revoked = ?, revoked_by = ?, revision = ?, updated_at = ? WHERE id = ?", [
          empty_as_null(p.revoked),
          empty_as_null(p.revoked_by),
          Int(p.revision),
          Text(p.updated_at),
          Text(p.id),
        ]),
      )
      append(tx, evt) |> result_nil_sql
    })
  case result {
    Ok(_) -> Ok(Nil)
    Error(SqlError(message)) -> Error(message)
  }
}

fn empty_as_null(t: String) -> Value {
  case t {
    "" -> Null
    _ -> Text(t)
  }
}

fn text_or_empty_value(v: Value) -> String {
  case v {
    Text(t) -> t
    _ -> ""
  }
}

const policy_columns = "id, project_id, number, action, kinds, provider, max_tokens, until, private, max_depth, reason, revoked, revoked_by, revision, created_by, created_at, updated_at"

fn policy_of_row(row: List(Value)) -> Result(Policy, String) {
  case row {
    [
      Text(id),
      Text(project_id),
      Int(number),
      Text(action),
      Text(kinds),
      Text(provider),
      Int(max_tokens),
      until,
      Int(private),
      Int(max_depth),
      Text(reason),
      revoked,
      revoked_by,
      Int(revision),
      Text(created_by),
      Text(created_at),
      Text(updated_at),
    ] ->
      case parse_strings(kinds) {
        Ok(k) ->
          Ok(autonomy.Policy(
            id: id,
            project_id: project_id,
            number: number,
            action: action,
            kinds: k,
            provider: provider,
            max_tokens: max_tokens,
            until: text_or_empty_value(until),
            private: private == 1,
            max_depth: max_depth,
            reason: reason,
            revoked: text_or_empty_value(revoked),
            revoked_by: text_or_empty_value(revoked_by),
            revision: revision,
            created_by: created_by,
            created_at: created_at,
            updated_at: updated_at,
          ))
        Error(_) -> Error("a stored policy is malformed")
      }
    _ -> Error("unexpected row in policies")
  }
}

pub fn get_policy(db: Connection, project_id: String, reference: Reference) -> Result(Policy, String) {
  let #(where, key, shown) = case reference {
    ByNumber(n) -> #("number = ?", Int(n), autonomy.prefix <> "-" <> ids.format_number(n))
    ByMachineId(id) -> #("id = ?", Text(id), id)
  }
  case
    glust_sqlite.query(db, "SELECT " <> policy_columns <> " FROM policies WHERE project_id = ? AND " <> where, [
      Text(project_id),
      key,
    ])
  {
    Ok([row]) -> policy_of_row(row)
    Ok(_) -> Error("no policy " <> shown <> " in this project")
    Error(SqlError(message)) -> Error(message)
  }
}

/// A project's policies in number order, revoked ones included.
pub fn list_policies(db: Connection, project_id: String) -> Result(List(Policy), String) {
  case
    glust_sqlite.query(db, "SELECT " <> policy_columns <> " FROM policies WHERE project_id = ? ORDER BY number", [
      Text(project_id),
    ])
  {
    Ok(rows) -> list.try_map(rows, policy_of_row)
    Error(SqlError(message)) -> Error(message)
  }
}

// Execution records (N10.4) --------------------------------------------------

const run_columns = "id, project_id, number, action, inputs, targets, created_by, authorized_by, proposal_id, max_steps, max_seconds, max_tokens, status, steps, tokens_used, reason, running_since, finished_at, revision, created_at, updated_at, model"

fn steps_value(r: Run) -> Value {
  Text(json.to_string(json.JArray(list.map(r.steps, execution.step_json))))
}

/// Record a run with the project's next number, and its RunStarted event.
pub fn create_run(
  db: Connection,
  project_id: String,
  build: fn(Int) -> Result(#(Run, DomainEvent), String),
) -> Result(Run, String) {
  let result =
    glust_sqlite.transaction(db, fn(tx) {
      case glust_sqlite.query(tx, "SELECT last_run_number FROM counters WHERE project_id = ?", [Text(project_id)]) {
        Ok([[Int(last)]]) ->
          case build(last + 1) {
            Error(message) -> Error(SqlError(message))
            Ok(#(r, evt)) -> {
              use _ <- sql_then(
                glust_sqlite.execute(tx, "UPDATE counters SET last_run_number = ? WHERE project_id = ?", [
                  Int(r.number),
                  Text(project_id),
                ]),
              )
              use _ <- sql_then(
                glust_sqlite.execute(
                  tx,
                  "INSERT INTO runs (" <> run_columns <> ") VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                  [
                    Text(r.id),
                    Text(r.project_id),
                    Int(r.number),
                    Text(r.action),
                    Text(json.to_string(json.JArray(r.inputs))),
                    string_array(r.targets),
                    Text(r.created_by),
                    Text(r.authorized_by),
                    empty_as_null(r.proposal_id),
                    Int(r.limits.max_steps),
                    Int(r.limits.max_seconds),
                    Int(r.limits.max_tokens),
                    Text(execution.status_code(r.status)),
                    steps_value(r),
                    Int(r.tokens_used),
                    Text(r.reason),
                    empty_as_null(r.running_since),
                    empty_as_null(r.finished_at),
                    Int(r.revision),
                    Text(r.created_at),
                    Text(r.updated_at),
                    Text(r.model),
                  ],
                ),
              )
              use _ <- sql_then(append(tx, evt))
              Ok(r)
            }
          }
        Ok(_) -> Error(SqlError("the project has no number counter"))
        Error(e) -> Error(e)
      }
    })
  case result {
    Ok(r) -> Ok(r)
    Error(SqlError(message)) -> Error(message)
  }
}

/// Save a run's new state and the event that changed it.
pub fn save_run(db: Connection, r: Run, evt: DomainEvent) -> Result(Nil, String) {
  let result =
    glust_sqlite.transaction(db, fn(tx) {
      use _ <- sql_then(
        glust_sqlite.execute(
          tx,
          "UPDATE runs SET status = ?, steps = ?, tokens_used = ?, reason = ?, running_since = ?, finished_at = ?,"
            <> " revision = ?, updated_at = ? WHERE id = ?",
          [
            Text(execution.status_code(r.status)),
            steps_value(r),
            Int(r.tokens_used),
            Text(r.reason),
            empty_as_null(r.running_since),
            empty_as_null(r.finished_at),
            Int(r.revision),
            Text(r.updated_at),
            Text(r.id),
          ],
        ),
      )
      append(tx, evt) |> result_nil_sql
    })
  case result {
    Ok(_) -> Ok(Nil)
    Error(SqlError(message)) -> Error(message)
  }
}

fn step_of(value: json.Json) -> Result(execution.Step, Nil) {
  case value {
    json.JObject(fields) ->
      case
        list.key_find(fields, "number"),
        list.key_find(fields, "ok"),
        list.key_find(fields, "summary"),
        list.key_find(fields, "tokens"),
        list.key_find(fields, "at")
      {
        Ok(json.JInt(n)), Ok(json.JBool(ok)), Ok(json.JString(summary)), Ok(json.JInt(tokens)), Ok(json.JString(at)) ->
          Ok(execution.Step(number: n, ok: ok, summary: summary, tokens: tokens, at: at))
        _, _, _, _, _ -> Error(Nil)
      }
    _ -> Error(Nil)
  }
}

fn run_of_row(row: List(Value)) -> Result(Run, String) {
  case row {
    [
      Text(id),
      Text(project_id),
      Int(number),
      Text(action),
      Text(inputs),
      Text(targets),
      Text(created_by),
      Text(authorized_by),
      proposal_id,
      Int(max_steps),
      Int(max_seconds),
      Int(max_tokens),
      Text(status),
      Text(steps),
      Int(tokens_used),
      Text(reason),
      running_since,
      finished_at,
      Int(revision),
      Text(created_at),
      Text(updated_at),
      Text(model),
    ] ->
      case json_bridge.parse(inputs), json_bridge.parse(steps), execution.parse_status(status), parse_strings(targets) {
        Ok(json.JArray(ins)), Ok(json.JArray(st)), Ok(s), Ok(tg) ->
          case list.try_map(st, step_of) {
            Ok(done) ->
              Ok(execution.Run(
                id: id,
                project_id: project_id,
                number: number,
                action: action,
                inputs: ins,
                targets: tg,
                created_by: created_by,
                authorized_by: authorized_by,
                proposal_id: text_or_empty_value(proposal_id),
                model: model,
                limits: execution.Limits(max_steps, max_seconds, max_tokens),
                status: s,
                steps: done,
                tokens_used: tokens_used,
                reason: reason,
                running_since: text_or_empty_value(running_since),
                finished_at: text_or_empty_value(finished_at),
                revision: revision,
                created_at: created_at,
                updated_at: updated_at,
              ))
            Error(_) -> Error("a stored run has malformed steps")
          }
        _, _, _, _ -> Error("a stored run is malformed")
      }
    _ -> Error("unexpected row in runs")
  }
}

pub fn get_run(db: Connection, project_id: String, reference: Reference) -> Result(Run, String) {
  let #(where, key, shown) = case reference {
    ByNumber(n) -> #("number = ?", Int(n), execution.prefix <> "-" <> ids.format_number(n))
    ByMachineId(id) -> #("id = ?", Text(id), id)
  }
  case
    glust_sqlite.query(db, "SELECT " <> run_columns <> " FROM runs WHERE project_id = ? AND " <> where, [
      Text(project_id),
      key,
    ])
  {
    Ok([row]) -> run_of_row(row)
    Ok(_) -> Error("no run " <> shown <> " in this project")
    Error(SqlError(message)) -> Error(message)
  }
}

/// A project's runs in number order; `status` "" for all.
pub fn list_runs(db: Connection, project_id: String, status: String) -> Result(List(Run), String) {
  case
    glust_sqlite.query(
      db,
      "SELECT " <> run_columns <> " FROM runs WHERE project_id = ?1 AND (?2 = '' OR status = ?2) ORDER BY number",
      [Text(project_id), Text(status)],
    )
  {
    Ok(rows) -> list.try_map(rows, run_of_row)
    Error(SqlError(message)) -> Error(message)
  }
}

// Plans with approval gates (N10.5) -----------------------------------------

const plan_columns = "id, project_id, number, title, steps, created_by, status, reason, finished_at, revision, created_at, updated_at"

fn plan_steps_value(p: Plan) -> Value {
  Text(json.to_string(json.JArray(list.map(p.steps, plan.step_json))))
}

/// Record a plan with the project's next number, and its PlanCreated
/// event. `targets` are the machine ids its steps name, kept for the export.
pub fn create_plan(
  db: Connection,
  project_id: String,
  targets: List(String),
  build: fn(Int) -> Result(#(Plan, DomainEvent), String),
) -> Result(Plan, String) {
  let result =
    glust_sqlite.transaction(db, fn(tx) {
      case glust_sqlite.query(tx, "SELECT last_plan_number FROM counters WHERE project_id = ?", [Text(project_id)]) {
        Ok([[Int(last)]]) ->
          case build(last + 1) {
            Error(message) -> Error(SqlError(message))
            Ok(#(p, evt)) -> {
              use _ <- sql_then(
                glust_sqlite.execute(tx, "UPDATE counters SET last_plan_number = ? WHERE project_id = ?", [
                  Int(p.number),
                  Text(project_id),
                ]),
              )
              use _ <- sql_then(
                glust_sqlite.execute(
                  tx,
                  "INSERT INTO plans (" <> plan_columns <> ", targets) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                  [
                    Text(p.id),
                    Text(p.project_id),
                    Int(p.number),
                    Text(p.title),
                    plan_steps_value(p),
                    Text(p.created_by),
                    Text(plan.status_code(p.status)),
                    Text(p.reason),
                    empty_as_null(p.finished_at),
                    Int(p.revision),
                    Text(p.created_at),
                    Text(p.updated_at),
                    string_array(list.unique(targets)),
                  ],
                ),
              )
              use _ <- sql_then(append(tx, evt))
              Ok(p)
            }
          }
        Ok(_) -> Error(SqlError("the project has no number counter"))
        Error(e) -> Error(e)
      }
    })
  case result {
    Ok(p) -> Ok(p)
    Error(SqlError(message)) -> Error(message)
  }
}

/// Save a plan's new state and the event that changed it.
pub fn save_plan(db: Connection, p: Plan, evt: DomainEvent) -> Result(Nil, String) {
  let result =
    glust_sqlite.transaction(db, fn(tx) {
      use _ <- sql_then(
        glust_sqlite.execute(
          tx,
          "UPDATE plans SET steps = ?, status = ?, reason = ?, finished_at = ?, revision = ?, updated_at = ? WHERE id = ?",
          [
            plan_steps_value(p),
            Text(plan.status_code(p.status)),
            Text(p.reason),
            empty_as_null(p.finished_at),
            Int(p.revision),
            Text(p.updated_at),
            Text(p.id),
          ],
        ),
      )
      append(tx, evt) |> result_nil_sql
    })
  case result {
    Ok(_) -> Ok(Nil)
    Error(SqlError(message)) -> Error(message)
  }
}

fn plan_of_row(row: List(Value)) -> Result(Plan, String) {
  case row {
    [
      Text(id),
      Text(project_id),
      Int(number),
      Text(title),
      Text(steps),
      Text(created_by),
      Text(status),
      Text(reason),
      finished_at,
      Int(revision),
      Text(created_at),
      Text(updated_at),
    ] ->
      case json_bridge.parse(steps), plan.parse_status(status) {
        Ok(json.JArray(st)), Ok(s) ->
          case list.try_map(st, plan.step_from_json) {
            Ok(parsed) ->
              Ok(plan.Plan(
                id: id,
                project_id: project_id,
                number: number,
                title: title,
                steps: parsed,
                created_by: created_by,
                status: s,
                reason: reason,
                finished_at: text_or_empty_value(finished_at),
                revision: revision,
                created_at: created_at,
                updated_at: updated_at,
              ))
            Error(_) -> Error("a stored plan has malformed steps")
          }
        _, _ -> Error("a stored plan is malformed")
      }
    _ -> Error("unexpected row in plans")
  }
}

pub fn get_plan(db: Connection, project_id: String, reference: Reference) -> Result(Plan, String) {
  let #(where, key, shown) = case reference {
    ByNumber(n) -> #("number = ?", Int(n), plan.prefix <> "-" <> ids.format_number(n))
    ByMachineId(id) -> #("id = ?", Text(id), id)
  }
  case
    glust_sqlite.query(db, "SELECT " <> plan_columns <> " FROM plans WHERE project_id = ? AND " <> where, [
      Text(project_id),
      key,
    ])
  {
    Ok([row]) -> plan_of_row(row)
    Ok(_) -> Error("no plan " <> shown <> " in this project")
    Error(SqlError(message)) -> Error(message)
  }
}

/// A project's plans in number order; `status` "" for all.
pub fn list_plans(db: Connection, project_id: String, status: String) -> Result(List(Plan), String) {
  case
    glust_sqlite.query(
      db,
      "SELECT " <> plan_columns <> " FROM plans WHERE project_id = ?1 AND (?2 = '' OR status = ?2) ORDER BY number",
      [Text(project_id), Text(status)],
    )
  {
    Ok(rows) -> list.try_map(rows, plan_of_row)
    Error(SqlError(message)) -> Error(message)
  }
}

// Feedback on suggestions (N10.6, FR-AUT-004) --------------------------------

const feedback_columns = "id, project_id, number, subject_kind, subject_id, subject_alias, action, suggested_by, kind, note, context, given_by, created_at"

fn insert_feedback(
  tx: Connection,
  project_id: String,
  targets: List(String),
  build: fn(Int) -> Result(#(Feedback, DomainEvent), String),
) -> Result(Feedback, glust_sqlite.SqlError) {
  case glust_sqlite.query(tx, "SELECT last_feedback_number FROM counters WHERE project_id = ?", [Text(project_id)]) {
    Ok([[Int(last)]]) ->
      case build(last + 1) {
        Error(message) -> Error(SqlError(message))
        Ok(#(f, evt)) -> {
          use _ <- sql_then(
            glust_sqlite.execute(tx, "UPDATE counters SET last_feedback_number = ? WHERE project_id = ?", [
              Int(f.number),
              Text(project_id),
            ]),
          )
          use _ <- sql_then(
            glust_sqlite.execute(
              tx,
              "INSERT INTO feedback (" <> feedback_columns <> ", targets) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
              [
                Text(f.id),
                Text(f.project_id),
                Int(f.number),
                Text(f.subject.kind),
                Text(f.subject.id),
                Text(f.subject.alias),
                Text(f.subject.action),
                Text(f.subject.suggested_by),
                Text(feedback.kind_code(f.kind)),
                Text(f.note),
                Text(json.to_string(f.subject.context)),
                Text(f.given_by),
                Text(f.created_at),
                string_array(list.unique(targets)),
              ],
            ),
          )
          use _ <- sql_then(append(tx, evt))
          Ok(f)
        }
      }
    Ok(_) -> Error(SqlError("the project has no number counter"))
    Error(e) -> Error(e)
  }
}

/// Record feedback with the next number. `targets` are the machine ids of
/// the artifacts the suggestion names, so a private export can leave the
/// feedback out.
pub fn record_feedback(
  db: Connection,
  project_id: String,
  targets: List(String),
  build: fn(Int) -> Result(#(Feedback, DomainEvent), String),
) -> Result(Feedback, String) {
  case glust_sqlite.transaction(db, fn(tx) { insert_feedback(tx, project_id, targets, build) }) {
    Ok(f) -> Ok(f)
    Error(SqlError(message)) -> Error(message)
  }
}

fn feedback_of_row(row: List(Value)) -> Result(Feedback, String) {
  case row {
    [
      Text(id),
      Text(project_id),
      Int(number),
      Text(subject_kind),
      Text(subject_id),
      Text(subject_alias),
      Text(action),
      Text(suggested_by),
      Text(kind),
      Text(note),
      Text(context),
      Text(given_by),
      Text(created_at),
    ] ->
      case feedback.parse_kind(kind), json_bridge.parse(context) {
        Ok(k), Ok(ctx) ->
          Ok(feedback.Feedback(
            id: id,
            project_id: project_id,
            number: number,
            subject: feedback.Subject(subject_kind, subject_id, subject_alias, action, suggested_by, ctx),
            kind: k,
            note: note,
            given_by: given_by,
            created_at: created_at,
          ))
        _, _ -> Error("a stored piece of feedback is malformed")
      }
    _ -> Error("unexpected row in feedback")
  }
}

pub fn get_feedback(db: Connection, project_id: String, reference: Reference) -> Result(Feedback, String) {
  let #(where, key, shown) = case reference {
    ByNumber(n) -> #("number = ?", Int(n), feedback.prefix <> "-" <> ids.format_number(n))
    ByMachineId(id) -> #("id = ?", Text(id), id)
  }
  case
    glust_sqlite.query(db, "SELECT " <> feedback_columns <> " FROM feedback WHERE project_id = ? AND " <> where, [
      Text(project_id),
      key,
    ])
  {
    Ok([row]) -> feedback_of_row(row)
    Ok(_) -> Error("no feedback " <> shown <> " in this project")
    Error(SqlError(message)) -> Error(message)
  }
}

/// A project's feedback in number order; `kind` and `subject_id` "" for all.
pub fn list_feedback(db: Connection, project_id: String, kind: String, subject_id: String) -> Result(List(Feedback), String) {
  case
    glust_sqlite.query(
      db,
      "SELECT " <> feedback_columns <> " FROM feedback WHERE project_id = ?1 AND (?2 = '' OR kind = ?2)"
        <> " AND (?3 = '' OR subject_id = ?3) ORDER BY number",
      [Text(project_id), Text(kind), Text(subject_id)],
    )
  {
    Ok(rows) -> list.try_map(rows, feedback_of_row)
    Error(SqlError(message)) -> Error(message)
  }
}

// Private material and AI tools (FR-AUT-005) --------------------------------

/// Whether the author has let AI tools read private material in this
/// project: the last PrivacyPermissionChanged event decides, and with none
/// the answer is no.
pub fn agents_may_read_private(db: Connection, project_id: String) -> Result(Bool, String) {
  case
    glust_sqlite.query(
      db,
      "SELECT json_extract(payload, '$.agents_may_read_private') FROM domain_events"
        <> " WHERE project_id = ? AND event_type = 'PrivacyPermissionChanged' ORDER BY seq DESC LIMIT 1",
      [Text(project_id)],
    )
  {
    Ok([]) -> Ok(False)
    Ok([[Int(1)]]) -> Ok(True)
    Ok([[Int(0)]]) -> Ok(False)
    Ok(_) -> Error("unexpected privacy setting")
    Error(SqlError(message)) -> Error(message)
  }
}

/// The ids of the project's private artifacts: autobiographical memories
/// and anything tagged privacy:private (the same rule as
/// context.is_private).
pub fn private_artifact_ids(db: Connection, project_id: String) -> Result(List(String), String) {
  case
    glust_sqlite.query(
      db,
      "SELECT id FROM artifacts WHERE project_id = ? AND (kind = 'autobiographical_memory'"
        <> " OR EXISTS (SELECT 1 FROM json_each(artifacts.tags) WHERE value = 'privacy:private')) ORDER BY number",
      [Text(project_id)],
    )
  {
    Ok(rows) ->
      list.try_map(rows, fn(row) {
        case row {
          [Text(id)] -> Ok(id)
          _ -> Error("unexpected private artifact row")
        }
      })
    Error(SqlError(message)) -> Error(message)
  }
}

// Extraction candidates (N11.3, FR-AI-005) -----------------------------------

const candidate_columns = "id, project_id, number, run_id, model, source_id, source_alias, message, message_id, start_at, end_at, quote, kind, title, reason, status, artifact_id, decision, decided_by, revision, created_by, created_at, updated_at"

/// Record the candidates one step found, with the next numbers, in one
/// transaction. `build` makes each from an item and its number.
pub fn record_candidates(
  db: Connection,
  project_id: String,
  items: List(a),
  build: fn(a, Int) -> #(Candidate, DomainEvent),
) -> Result(List(Candidate), String) {
  let count = list.length(items)
  let outcome =
    glust_sqlite.transaction(db, fn(tx) {
      case glust_sqlite.query(tx, "SELECT last_candidate_number FROM counters WHERE project_id = ?", [Text(project_id)]) {
        Ok([[Int(last)]]) -> {
          let made = list.index_map(items, fn(item, i) { build(item, last + 1 + i) })
          use _ <- sql_then(
            glust_sqlite.execute(tx, "UPDATE counters SET last_candidate_number = ? WHERE project_id = ?", [
              Int(last + count),
              Text(project_id),
            ]),
          )
          use _ <- sql_then(
            list.try_map(made, fn(pair) {
              use _ <- sql_then(insert_candidate(tx, pair.0))
              append(tx, pair.1)
            }),
          )
          Ok(list.map(made, fn(pair) { pair.0 }))
        }
        Ok(_) -> Error(SqlError("the project has no number counter"))
        Error(e) -> Error(e)
      }
    })
  case outcome {
    Ok(made) -> Ok(made)
    Error(SqlError(message)) -> Error(message)
  }
}

fn insert_candidate(tx: Connection, c: Candidate) -> Result(Nil, glust_sqlite.SqlError) {
  glust_sqlite.execute(
    tx,
    "INSERT INTO candidates (" <> candidate_columns <> ") VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
    candidate_values(c),
  )
  |> result_nil_sql
}

fn candidate_values(c: Candidate) -> List(Value) {
  [
    Text(c.id),
    Text(c.project_id),
    Int(c.number),
    Text(c.run_id),
    Text(c.model),
    Text(c.source_id),
    Text(c.source_alias),
    Int(c.found.position),
    Text(c.found.message_id),
    Int(c.found.start),
    Int(c.found.end),
    Text(c.found.quote),
    Text(kinds.kind_code(c.found.kind)),
    Text(c.found.title),
    Text(c.found.reason),
    Text(candidate.status_code(c.status)),
    Text(c.artifact_id),
    Text(c.decision),
    Text(c.decided_by),
    Int(c.revision),
    Text(c.created_by),
    Text(c.created_at),
    Text(c.updated_at),
  ]
}

/// Save a reviewed candidate and its event.
pub fn save_candidate(db: Connection, c: Candidate, evt: DomainEvent) -> Result(Nil, String) {
  let outcome =
    glust_sqlite.transaction(db, fn(tx) {
      use _ <- sql_then(
        glust_sqlite.execute(
          tx,
          "UPDATE candidates SET status = ?, artifact_id = ?, decision = ?, decided_by = ?, revision = ?, updated_at = ? WHERE id = ? AND revision = ?",
          [
            Text(candidate.status_code(c.status)),
            Text(c.artifact_id),
            Text(c.decision),
            Text(c.decided_by),
            Int(c.revision),
            Text(c.updated_at),
            Text(c.id),
            Int(c.revision - 1),
          ],
        ),
      )
      append(tx, evt) |> result_nil_sql
    })
  case outcome {
    Ok(_) -> Ok(Nil)
    Error(SqlError(message)) -> Error(message)
  }
}

fn candidate_of_row(row: List(Value)) -> Result(Candidate, String) {
  case row {
    [
      Text(id),
      Text(project_id),
      Int(number),
      Text(run_id),
      Text(model),
      Text(source_id),
      Text(source_alias),
      Int(position),
      Text(message_id),
      Int(start),
      Int(end),
      Text(quote),
      Text(kind),
      Text(title),
      Text(reason),
      Text(status),
      Text(artifact_id),
      Text(decision),
      Text(decided_by),
      Int(revision),
      Text(created_by),
      Text(created_at),
      Text(updated_at),
    ] ->
      case kinds.parse_kind(kind), candidate.parse_status(status) {
        Ok(k), Ok(s) ->
          Ok(candidate.Candidate(
            id: id,
            project_id: project_id,
            number: number,
            run_id: run_id,
            model: model,
            source_id: source_id,
            source_alias: source_alias,
            found: candidate.Found(position, message_id, start, end, quote, k, title, reason),
            status: s,
            artifact_id: artifact_id,
            decision: decision,
            decided_by: decided_by,
            revision: revision,
            created_by: created_by,
            created_at: created_at,
            updated_at: updated_at,
          ))
        _, _ -> Error("a stored candidate is malformed")
      }
    _ -> Error("unexpected row in candidates")
  }
}

pub fn get_candidate(db: Connection, project_id: String, reference: Reference) -> Result(Candidate, String) {
  let #(where, value, shown) = case reference {
    ByNumber(n) -> #("number = ?", Int(n), candidate.prefix <> "-" <> ids.format_number(n))
    ByMachineId(id) -> #("id = ?", Text(id), id)
  }
  case
    glust_sqlite.query(db, "SELECT " <> candidate_columns <> " FROM candidates WHERE project_id = ? AND " <> where, [
      Text(project_id),
      value,
    ])
  {
    Ok([row]) -> candidate_of_row(row)
    Ok(_) -> Error("no candidate " <> shown <> " in this project")
    Error(SqlError(message)) -> Error(message)
  }
}

/// A project's candidates in number order; `status` and `source_id` "" for
/// all.
pub fn list_candidates(db: Connection, project_id: String, status: String, source_id: String) -> Result(List(Candidate), String) {
  case
    glust_sqlite.query(
      db,
      "SELECT " <> candidate_columns <> " FROM candidates WHERE project_id = ?1 AND (?2 = '' OR status = ?2)"
        <> " AND (?3 = '' OR source_id = ?3) ORDER BY number",
      [Text(project_id), Text(status), Text(source_id)],
    )
  {
    Ok(rows) -> list.try_map(rows, candidate_of_row)
    Error(SqlError(message)) -> Error(message)
  }
}

// Creative opportunities (N11.5, FR-DEL-002, FR-DEL-003) ----------------------

const opportunity_columns = "id, project_id, number, first_id, first_alias, first_title, second_id, second_alias, second_title, bases, score, explanation, benefit, uncertainty, next_action, next_step, status, decision, decided_by, revision, created_by, created_at, updated_at"

/// What discovery needs besides the artifacts: who each artifact mentions
/// (artifact id, entity id), which sources it points to (artifact id,
/// source id, source number), and the pairs already linked or already
/// found, as `opportunity.pair_key`s.
pub type OpportunityInputs {
  OpportunityInputs(mentions: List(#(String, String)), sources: List(#(String, String, Int)), known: List(String))
}

pub fn opportunity_inputs(db: Connection, project_id: String) -> Result(OpportunityInputs, String) {
  let pairs = fn(sql) {
    case glust_sqlite.query(db, sql, [Text(project_id)]) {
      Ok(rows) ->
        Ok(list.filter_map(rows, fn(row) {
          case row {
            [Text(a), Text(b)] -> Ok(#(a, b))
            _ -> Error(Nil)
          }
        }))
      Error(SqlError(message)) -> Error(message)
    }
  }
  use mentions <- result.try(pairs(
    "SELECT m.artifact_id, m.entity_id FROM entity_mentions m JOIN entities e ON e.id = m.entity_id WHERE e.project_id = ? ORDER BY m.artifact_id, m.entity_id",
  ))
  use linked <- result.try(pairs(
    "SELECT from_id, to_id FROM links WHERE project_id = ? AND closed_at IS NULL",
  ))
  use found <- result.try(pairs("SELECT first_id, second_id FROM opportunities WHERE project_id = ?"))
  use sources <- result.try(
    case
      glust_sqlite.query(
        db,
        "SELECT DISTINCT artifact_id, source_id, source_number FROM source_spans WHERE project_id = ? ORDER BY artifact_id, source_number",
        [Text(project_id)],
      )
    {
      Ok(rows) ->
        Ok(list.filter_map(rows, fn(row) {
          case row {
            [Text(a), Text(s), Int(n)] -> Ok(#(a, s, n))
            _ -> Error(Nil)
          }
        }))
      Error(SqlError(message)) -> Error(message)
    },
  )
  Ok(OpportunityInputs(
    mentions: mentions,
    sources: sources,
    known: list.map(list.append(linked, found), fn(p) { opportunity.pair_key(p.0, p.1) }),
  ))
}

/// Record what one discovery found, with the next numbers, in one
/// transaction. `build` makes each from an item and its number.
pub fn record_opportunities(
  db: Connection,
  project_id: String,
  items: List(a),
  build: fn(a, Int) -> #(Opportunity, DomainEvent),
) -> Result(List(Opportunity), String) {
  let count = list.length(items)
  let outcome =
    glust_sqlite.transaction(db, fn(tx) {
      case glust_sqlite.query(tx, "SELECT last_opportunity_number FROM counters WHERE project_id = ?", [Text(project_id)]) {
        Ok([[Int(last)]]) -> {
          let made = list.index_map(items, fn(item, i) { build(item, last + 1 + i) })
          use _ <- sql_then(
            glust_sqlite.execute(tx, "UPDATE counters SET last_opportunity_number = ? WHERE project_id = ?", [
              Int(last + count),
              Text(project_id),
            ]),
          )
          use _ <- sql_then(
            list.try_map(made, fn(pair) {
              use _ <- sql_then(insert_opportunity(tx, pair.0))
              append(tx, pair.1)
            }),
          )
          Ok(list.map(made, fn(pair) { pair.0 }))
        }
        Ok(_) -> Error(SqlError("the project has no number counter"))
        Error(e) -> Error(e)
      }
    })
  case outcome {
    Ok(made) -> Ok(made)
    Error(SqlError(message)) -> Error(message)
  }
}

fn insert_opportunity(tx: Connection, o: Opportunity) -> Result(Nil, glust_sqlite.SqlError) {
  glust_sqlite.execute(
    tx,
    "INSERT INTO opportunities (" <> opportunity_columns <> ") VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
    [
      Text(o.id),
      Text(o.project_id),
      Int(o.number),
      Text(o.first.id),
      Text(o.first.alias),
      Text(o.first.title),
      Text(o.second.id),
      Text(o.second.alias),
      Text(o.second.title),
      Text(json.to_string(opportunity.bases_to_json(o.bases))),
      Int(o.score),
      Text(o.explanation),
      Text(o.benefit),
      Text(o.uncertainty),
      Text(o.next_action),
      Text(o.next_step),
      Text(opportunity.status_code(o.status)),
      Text(o.decision),
      Text(o.decided_by),
      Int(o.revision),
      Text(o.created_by),
      Text(o.created_at),
      Text(o.updated_at),
    ],
  )
  |> result_nil_sql
}

/// Save an accepted or dismissed opportunity and its event.
pub fn save_opportunity(db: Connection, o: Opportunity, evt: DomainEvent) -> Result(Nil, String) {
  let outcome =
    glust_sqlite.transaction(db, fn(tx) {
      use _ <- sql_then(
        glust_sqlite.execute(
          tx,
          "UPDATE opportunities SET status = ?, decision = ?, decided_by = ?, revision = ?, updated_at = ? WHERE id = ? AND revision = ?",
          [
            Text(opportunity.status_code(o.status)),
            Text(o.decision),
            Text(o.decided_by),
            Int(o.revision),
            Text(o.updated_at),
            Text(o.id),
            Int(o.revision - 1),
          ],
        ),
      )
      append(tx, evt) |> result_nil_sql
    })
  case outcome {
    Ok(_) -> Ok(Nil)
    Error(SqlError(message)) -> Error(message)
  }
}

fn opportunity_of_row(row: List(Value)) -> Result(Opportunity, String) {
  case row {
    [
      Text(id),
      Text(project_id),
      Int(number),
      Text(first_id),
      Text(first_alias),
      Text(first_title),
      Text(second_id),
      Text(second_alias),
      Text(second_title),
      Text(bases),
      Int(score),
      Text(explanation),
      Text(benefit),
      Text(uncertainty),
      Text(next_action),
      Text(next_step),
      Text(status),
      Text(decision),
      Text(decided_by),
      Int(revision),
      Text(created_by),
      Text(created_at),
      Text(updated_at),
    ] -> {
      let parsed = case json_bridge.parse(bases) {
        Ok(json.JArray(items)) -> list.try_map(items, opportunity.basis_from_json)
        _ -> Error("bases are not a list")
      }
      case parsed, opportunity.parse_status(status) {
        Ok(b), Ok(s) ->
          Ok(opportunity.Opportunity(
            id: id,
            project_id: project_id,
            number: number,
            first: opportunity.Side(first_id, first_alias, first_title),
            second: opportunity.Side(second_id, second_alias, second_title),
            bases: b,
            score: score,
            explanation: explanation,
            benefit: benefit,
            uncertainty: uncertainty,
            next_action: next_action,
            next_step: next_step,
            status: s,
            decision: decision,
            decided_by: decided_by,
            revision: revision,
            created_by: created_by,
            created_at: created_at,
            updated_at: updated_at,
          ))
        _, _ -> Error("a stored opportunity is malformed")
      }
    }
    _ -> Error("unexpected row in opportunities")
  }
}

pub fn get_opportunity(db: Connection, project_id: String, reference: Reference) -> Result(Opportunity, String) {
  let #(where, value, shown) = case reference {
    ByNumber(n) -> #("number = ?", Int(n), opportunity.prefix <> "-" <> ids.format_number(n))
    ByMachineId(id) -> #("id = ?", Text(id), id)
  }
  case
    glust_sqlite.query(db, "SELECT " <> opportunity_columns <> " FROM opportunities WHERE project_id = ? AND " <> where, [
      Text(project_id),
      value,
    ])
  {
    Ok([row]) -> opportunity_of_row(row)
    Ok(_) -> Error("no opportunity " <> shown <> " in this project")
    Error(SqlError(message)) -> Error(message)
  }
}

/// A project's opportunities in number order; `status` and `artifact_id`
/// "" for all.
pub fn list_opportunities(db: Connection, project_id: String, status: String, artifact_id: String) -> Result(List(Opportunity), String) {
  case
    glust_sqlite.query(
      db,
      "SELECT " <> opportunity_columns <> " FROM opportunities WHERE project_id = ?1 AND (?2 = '' OR status = ?2)"
        <> " AND (?3 = '' OR first_id = ?3 OR second_id = ?3) ORDER BY number",
      [Text(project_id), Text(status), Text(artifact_id)],
    )
  {
    Ok(rows) -> list.try_map(rows, opportunity_of_row)
    Error(SqlError(message)) -> Error(message)
  }
}

// Inferred author preferences (N11.4, FR-AUT-002) ------------------------------

const inference_columns = "id, project_id, number, kind, text, scope, evidence, differs_from, status, reason, confirmed_as, revision, created_by, created_at, updated_at"

fn inference_values(i: Inference) -> List(Value) {
  [
    Text(i.id),
    Text(i.project_id),
    Int(i.number),
    Text(author.kind_code(i.kind)),
    Text(i.text),
    Text(i.scope),
    Text(json.to_string(json.JArray(list.map(i.evidence, inference.evidence_to_json)))),
    Text(json.to_string(inference.refs_to_json(i.differs_from))),
    Text(inference.status_code(i.status)),
    Text(i.reason),
    case i.confirmed_as {
      Some(r) -> Text(json.to_string(inference.ref_to_json(r)))
      None -> Null
    },
    Int(i.revision),
    Text(i.created_by),
    Text(i.created_at),
    Text(i.updated_at),
  ]
}

/// Record an inference with the next number. `build` gets the number.
pub fn record_inference(
  db: Connection,
  project_id: String,
  build: fn(Int) -> Result(#(Inference, DomainEvent), String),
) -> Result(Inference, String) {
  let outcome =
    glust_sqlite.transaction(db, fn(tx) {
      case glust_sqlite.query(tx, "SELECT last_inference_number FROM counters WHERE project_id = ?", [Text(project_id)]) {
        Ok([[Int(last)]]) ->
          case build(last + 1) {
            Error(message) -> Error(SqlError(message))
            Ok(#(i, evt)) -> {
              use _ <- sql_then(
                glust_sqlite.execute(tx, "UPDATE counters SET last_inference_number = ? WHERE project_id = ?", [
                  Int(i.number),
                  Text(project_id),
                ]),
              )
              use _ <- sql_then(
                glust_sqlite.execute(
                  tx,
                  "INSERT INTO author_inferences (" <> inference_columns <> ") VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                  inference_values(i),
                ),
              )
              use _ <- sql_then(append(tx, evt))
              Ok(i)
            }
          }
        Ok(_) -> Error(SqlError("the project has no number counter"))
        Error(e) -> Error(e)
      }
    })
  case outcome {
    Ok(i) -> Ok(i)
    Error(SqlError(message)) -> Error(message)
  }
}

fn update_inference(tx: Connection, i: Inference, evt: DomainEvent) -> Result(Nil, glust_sqlite.SqlError) {
  use _ <- sql_then(
    glust_sqlite.execute(
      tx,
      "UPDATE author_inferences SET kind = ?, text = ?, scope = ?, differs_from = ?, status = ?, reason = ?, confirmed_as = ?,"
        <> " revision = ?, updated_at = ? WHERE id = ? AND revision = ?",
      [
        Text(author.kind_code(i.kind)),
        Text(i.text),
        Text(i.scope),
        Text(json.to_string(inference.refs_to_json(i.differs_from))),
        Text(inference.status_code(i.status)),
        Text(i.reason),
        case i.confirmed_as {
          Some(r) -> Text(json.to_string(inference.ref_to_json(r)))
          None -> Null
        },
        Int(i.revision),
        Text(i.updated_at),
        Text(i.id),
        Int(i.revision - 1),
      ],
    ),
  )
  append(tx, evt) |> result_nil_sql
}

/// Save a changed, rejected or revoked inference and its event.
pub fn save_inference(db: Connection, i: Inference, evt: DomainEvent) -> Result(Nil, String) {
  case glust_sqlite.transaction(db, fn(tx) { update_inference(tx, i, evt) }) {
    Ok(_) -> Ok(Nil)
    Error(SqlError(message)) -> Error(message)
  }
}

/// Confirm an inference: record the confirmed author item it becomes and
/// mark the inference confirmed, in one transaction. `build` gets the
/// author item's number.
pub fn confirm_inference(
  db: Connection,
  project_id: String,
  build: fn(Int) -> Result(#(author.Item, DomainEvent, Inference, DomainEvent), String),
) -> Result(#(author.Item, Inference), String) {
  let outcome =
    glust_sqlite.transaction(db, fn(tx) {
      case
        glust_sqlite.query(tx, "SELECT last_author_item_number FROM counters WHERE project_id = ?", [Text(project_id)])
      {
        Ok([[Int(last)]]) ->
          case build(last + 1) {
            Error(message) -> Error(SqlError(message))
            Ok(#(item, item_evt, i, evt)) -> {
              use _ <- sql_then(
                glust_sqlite.execute(tx, "UPDATE counters SET last_author_item_number = ? WHERE project_id = ?", [
                  Int(item.number),
                  Text(project_id),
                ]),
              )
              use _ <- sql_then(
                glust_sqlite.execute(
                  tx,
                  "INSERT INTO author_items (id, project_id, number, kind, text, scope, removed, revision, created_by, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
                  [
                    Text(item.id),
                    Text(item.project_id),
                    Int(item.number),
                    Text(author.kind_code(item.kind)),
                    Text(item.text),
                    Text(item.scope),
                    maybe_text(item.removed),
                    Int(item.revision),
                    Text(item.created_by),
                    Text(item.created_at),
                    Text(item.updated_at),
                  ],
                ),
              )
              use _ <- sql_then(append(tx, item_evt))
              use _ <- sql_then(update_inference(tx, i, evt))
              Ok(#(item, i))
            }
          }
        Ok(_) -> Error(SqlError("the project has no number counter"))
        Error(e) -> Error(e)
      }
    })
  case outcome {
    Ok(pair) -> Ok(pair)
    Error(SqlError(message)) -> Error(message)
  }
}

fn inference_of_row(row: List(Value)) -> Result(Inference, String) {
  case row {
    [
      Text(id),
      Text(project_id),
      Int(number),
      Text(kind),
      Text(t),
      Text(scope),
      Text(evidence),
      Text(differs),
      Text(status),
      Text(reason),
      confirmed,
      Int(revision),
      Text(created_by),
      Text(created_at),
      Text(updated_at),
    ] -> {
      let ev = case json_bridge.parse(evidence) {
        Ok(json.JArray(items)) -> list.try_map(items, inference.evidence_from_json)
        _ -> Error("evidence is not a list")
      }
      let df = case json_bridge.parse(differs) {
        Ok(json.JArray(items)) -> list.try_map(items, inference.ref_from_json)
        _ -> Error("differs_from is not a list")
      }
      let ca = case confirmed {
        Null -> Ok(None)
        Text(c) ->
          case json_bridge.parse(c) {
            Ok(v) -> result.map(inference.ref_from_json(v), Some)
            Error(_) -> Error("confirmed_as is not JSON")
          }
        _ -> Error("confirmed_as is malformed")
      }
      case author.parse_kind(kind), ev, df, ca, inference.parse_status(status) {
        Ok(k), Ok(e), Ok(d), Ok(c), Ok(st) ->
          Ok(inference.Inference(
            id: id,
            project_id: project_id,
            number: number,
            kind: k,
            text: t,
            scope: scope,
            evidence: e,
            differs_from: d,
            status: st,
            reason: reason,
            confirmed_as: c,
            revision: revision,
            created_by: created_by,
            created_at: created_at,
            updated_at: updated_at,
          ))
        _, _, _, _, _ -> Error("a stored inference is malformed")
      }
    }
    _ -> Error("unexpected row in author_inferences")
  }
}

pub fn get_inference(db: Connection, project_id: String, reference: Reference) -> Result(Inference, String) {
  let #(where, value, shown) = case reference {
    ByNumber(n) -> #("number = ?", Int(n), inference.prefix <> "-" <> ids.format_number(n))
    ByMachineId(id) -> #("id = ?", Text(id), id)
  }
  case
    glust_sqlite.query(db, "SELECT " <> inference_columns <> " FROM author_inferences WHERE project_id = ? AND " <> where, [
      Text(project_id),
      value,
    ])
  {
    Ok([row]) -> inference_of_row(row)
    Ok(_) -> Error("no inference " <> shown <> " in this project")
    Error(SqlError(message)) -> Error(message)
  }
}

/// A project's inferences in number order; `status` "" for all.
pub fn list_inferences(db: Connection, project_id: String, status: String) -> Result(List(Inference), String) {
  case
    glust_sqlite.query(
      db,
      "SELECT " <> inference_columns <> " FROM author_inferences WHERE project_id = ?1 AND (?2 = '' OR status = ?2) ORDER BY number",
      [Text(project_id), Text(status)],
    )
  {
    Ok(rows) -> list.try_map(rows, inference_of_row)
    Error(SqlError(message)) -> Error(message)
  }
}

// Subscriptions (N11.6, FR-DEL-004) -------------------------------------------

const subscription_columns = "id, project_id, number, artifact_id, artifact_alias, watch, since_seq, status, reason, revision, created_by, created_at, updated_at"

/// The newest event's sequence number in a project, 0 when there is none.
pub fn last_event_seq(db: Connection, project_id: String) -> Result(Int, String) {
  case glust_sqlite.query(db, "SELECT coalesce(max(seq), 0) FROM domain_events WHERE project_id = ?", [Text(project_id)]) {
    Ok([[Int(n)]]) -> Ok(n)
    Ok(_) -> Error("unexpected answer for the last event")
    Error(SqlError(message)) -> Error(message)
  }
}

/// Record a subscription with the next number. `build` gets the number.
pub fn record_subscription(
  db: Connection,
  project_id: String,
  build: fn(Int) -> #(Subscription, DomainEvent),
) -> Result(Subscription, String) {
  let outcome =
    glust_sqlite.transaction(db, fn(tx) {
      case glust_sqlite.query(tx, "SELECT last_subscription_number FROM counters WHERE project_id = ?", [Text(project_id)]) {
        Ok([[Int(last)]]) -> {
          let #(s, evt) = build(last + 1)
          use _ <- sql_then(
            glust_sqlite.execute(tx, "UPDATE counters SET last_subscription_number = ? WHERE project_id = ?", [
              Int(last + 1),
              Text(project_id),
            ]),
          )
          use _ <- sql_then(
            glust_sqlite.execute(
              tx,
              "INSERT INTO subscriptions (" <> subscription_columns <> ") VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
              [
                Text(s.id),
                Text(s.project_id),
                Int(s.number),
                Text(s.artifact_id),
                Text(s.artifact_alias),
                Text(json.to_string(subscription.watch_list_to_json(s.watch))),
                Int(s.since_seq),
                Text(subscription.status_code(s.status)),
                Text(s.reason),
                Int(s.revision),
                Text(s.created_by),
                Text(s.created_at),
                Text(s.updated_at),
              ],
            ),
          )
          use _ <- sql_then(append(tx, evt))
          Ok(s)
        }
        Ok(_) -> Error(SqlError("the project has no number counter"))
        Error(e) -> Error(e)
      }
    })
  case outcome {
    Ok(s) -> Ok(s)
    Error(SqlError(message)) -> Error(message)
  }
}

/// Save a cancelled subscription and its event.
pub fn save_subscription(db: Connection, s: Subscription, evt: DomainEvent) -> Result(Nil, String) {
  let outcome =
    glust_sqlite.transaction(db, fn(tx) {
      use _ <- sql_then(
        glust_sqlite.execute(
          tx,
          "UPDATE subscriptions SET status = ?, reason = ?, revision = ?, updated_at = ? WHERE id = ? AND revision = ?",
          [
            Text(subscription.status_code(s.status)),
            Text(s.reason),
            Int(s.revision),
            Text(s.updated_at),
            Text(s.id),
            Int(s.revision - 1),
          ],
        ),
      )
      append(tx, evt) |> result_nil_sql
    })
  case outcome {
    Ok(_) -> Ok(Nil)
    Error(SqlError(message)) -> Error(message)
  }
}

fn subscription_of_row(row: List(Value)) -> Result(Subscription, String) {
  case row {
    [
      Text(id),
      Text(project_id),
      Int(number),
      Text(artifact_id),
      Text(artifact_alias),
      Text(watch),
      Int(since_seq),
      Text(status),
      Text(reason),
      Int(revision),
      Text(created_by),
      Text(created_at),
      Text(updated_at),
    ] -> {
      let parsed = case json_bridge.parse(watch) {
        Ok(json.JArray(items)) -> list.try_map(items, subscription.watch_from_json)
        _ -> Error("watch is not a list")
      }
      case parsed, subscription.parse_status(status) {
        Ok(w), Ok(st) ->
          Ok(subscription.Subscription(
            id: id,
            project_id: project_id,
            number: number,
            artifact_id: artifact_id,
            artifact_alias: artifact_alias,
            watch: w,
            since_seq: since_seq,
            status: st,
            reason: reason,
            revision: revision,
            created_by: created_by,
            created_at: created_at,
            updated_at: updated_at,
          ))
        _, _ -> Error("a stored subscription is malformed")
      }
    }
    _ -> Error("unexpected row in subscriptions")
  }
}

pub fn get_subscription(db: Connection, project_id: String, reference: Reference) -> Result(Subscription, String) {
  let #(where, value, shown) = case reference {
    ByNumber(n) -> #("number = ?", Int(n), subscription.prefix <> "-" <> ids.format_number(n))
    ByMachineId(id) -> #("id = ?", Text(id), id)
  }
  case
    glust_sqlite.query(db, "SELECT " <> subscription_columns <> " FROM subscriptions WHERE project_id = ? AND " <> where, [
      Text(project_id),
      value,
    ])
  {
    Ok([row]) -> subscription_of_row(row)
    Ok(_) -> Error("no subscription " <> shown <> " in this project")
    Error(SqlError(message)) -> Error(message)
  }
}

/// A project's subscriptions in number order; `status` and `artifact_id`
/// "" for all.
pub fn list_subscriptions(db: Connection, project_id: String, status: String, artifact_id: String) -> Result(List(Subscription), String) {
  case
    glust_sqlite.query(
      db,
      "SELECT " <> subscription_columns <> " FROM subscriptions WHERE project_id = ?1 AND (?2 = '' OR status = ?2)"
        <> " AND (?3 = '' OR artifact_id = ?3) ORDER BY number",
      [Text(project_id), Text(status), Text(artifact_id)],
    )
  {
    Ok(rows) -> list.try_map(rows, subscription_of_row)
    Error(SqlError(message)) -> Error(message)
  }
}

/// Where the subscription runtime stopped reading the log.
pub fn evaluated_seq(db: Connection, project_id: String) -> Result(Int, String) {
  case glust_sqlite.query(db, "SELECT last_evaluated_seq FROM counters WHERE project_id = ?", [Text(project_id)]) {
    Ok([[Int(n)]]) -> Ok(n)
    Ok(_) -> Error("the project has no counter")
    Error(SqlError(message)) -> Error(message)
  }
}

pub fn set_evaluated_seq(db: Connection, project_id: String, seq: Int) -> Result(Nil, String) {
  case
    glust_sqlite.execute(db, "UPDATE counters SET last_evaluated_seq = max(last_evaluated_seq, ?) WHERE project_id = ?", [
      Int(seq),
      Text(project_id),
    ])
  {
    Ok(_) -> Ok(Nil)
    Error(SqlError(message)) -> Error(message)
  }
}

/// Artifacts that new material reached after `seq`: captured, revised,
/// tagged, given a mention or a span. Each with the newest such event's
/// sequence number, oldest first.
pub fn touched_since(db: Connection, project_id: String, seq: Int) -> Result(List(#(String, Int)), String) {
  case
    glust_sqlite.query(
      db,
      "SELECT t.artifact_id, max(t.seq) FROM (SELECT CASE WHEN e.event_type = 'EntityMentioned'"
        <> " THEN json_extract(e.payload, '$.artifact_id') ELSE e.aggregate_id END AS artifact_id, e.seq AS seq"
        <> " FROM domain_events e WHERE e.project_id = ?1 AND e.seq > ?2 AND e.event_type IN"
        <> " ('ArtifactCaptured', 'ArtifactRevised', 'ArtifactTagged', 'ArtifactDetailsChanged', 'EntityMentioned', 'SourceSpanAttached')) t"
        <> " JOIN artifacts a ON a.id = t.artifact_id GROUP BY t.artifact_id ORDER BY max(t.seq)",
      [Text(project_id), Int(seq)],
    )
  {
    Ok(rows) ->
      Ok(list.filter_map(rows, fn(row) {
        case row {
          [Text(id), Int(n)] -> Ok(#(id, n))
          _ -> Error(Nil)
        }
      }))
    Error(SqlError(message)) -> Error(message)
  }
}

// Search by meaning (N12.3, FR-SRCH-007; ADR 0014) ---------------------------

/// One stored vector, as text, with the revision it was made from and the
/// artifact's current revision.
pub type MeaningRow {
  MeaningRow(artifact_id: String, revision: Int, vector: String, current_revision: Int)
}

/// The vectors a model made for a project's artifacts, by artifact number.
pub fn meaning_rows(db: Connection, project_id: String, model: String) -> Result(List(MeaningRow), String) {
  case
    glust_sqlite.query(
      db,
      "SELECT e.artifact_id, e.revision, e.vector, a.revision FROM embeddings e JOIN artifacts a ON a.id = e.artifact_id"
        <> " WHERE a.project_id = ? AND e.model = ? ORDER BY a.number",
      [Text(project_id), Text(model)],
    )
  {
    Error(SqlError(message)) -> Error(message)
    Ok(rows) ->
      list.try_map(rows, fn(row) {
        case row {
          [Text(id), Int(revision), Text(vector), Int(current)] -> Ok(MeaningRow(id, revision, vector, current))
          _ -> Error("unexpected embedding row")
        }
      })
  }
}

/// Keep the vectors for `model`, replacing older ones: each item is the
/// artifact id, its revision and the vector as text. One transaction.
pub fn save_meanings(
  db: Connection,
  model: String,
  dimensions: Int,
  items: List(#(String, Int, String)),
  now: String,
) -> Result(Nil, String) {
  let result =
    glust_sqlite.transaction(db, fn(tx) {
      list.try_each(items, fn(item) {
        glust_sqlite.execute(
          tx,
          "INSERT INTO embeddings (artifact_id, model, revision, dimensions, vector, embedded_at) VALUES (?, ?, ?, ?, ?, ?)"
            <> " ON CONFLICT (artifact_id, model) DO UPDATE SET revision = excluded.revision,"
            <> " dimensions = excluded.dimensions, vector = excluded.vector, embedded_at = excluded.embedded_at",
          [Text(item.0), Text(model), Int(item.1), Int(dimensions), Text(item.2), Text(now)],
        )
      })
    })
  case result {
    Ok(_) -> Ok(Nil)
    Error(SqlError(message)) -> Error(message)
  }
}

/// Remove a model's vectors for a project; how many were removed.
pub fn drop_meanings(db: Connection, project_id: String, model: String) -> Result(Int, String) {
  case
    glust_sqlite.execute(
      db,
      "DELETE FROM embeddings WHERE model = ? AND artifact_id IN (SELECT id FROM artifacts WHERE project_id = ?)",
      [Text(model), Text(project_id)],
    )
  {
    Ok(n) -> Ok(n)
    Error(SqlError(message)) -> Error(message)
  }
}

/// Per model with vectors in the project: how many artifacts it holds and
/// how many of them are for the artifact's current revision.
pub fn meaning_models(db: Connection, project_id: String) -> Result(List(#(String, Int, Int)), String) {
  case
    glust_sqlite.query(
      db,
      "SELECT e.model, count(*), sum(e.revision = a.revision) FROM embeddings e JOIN artifacts a ON a.id = e.artifact_id"
        <> " WHERE a.project_id = ? GROUP BY e.model ORDER BY e.model",
      [Text(project_id)],
    )
  {
    Error(SqlError(message)) -> Error(message)
    Ok(rows) ->
      list.try_map(rows, fn(row) {
        case row {
          [Text(model), Int(all), Int(current)] -> Ok(#(model, all, current))
          _ -> Error("unexpected embedding count row")
        }
      })
  }
}
