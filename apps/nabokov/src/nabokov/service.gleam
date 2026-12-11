//// The operations the command line and the MCP server share. Each one does
//// the I/O it needs (clock, ids, hashes, the database), calls the pure core
//// and returns plain values. Formatting stays with the caller: text for the
//// command line, JSON for MCP.

import gleam/list
import gleam/string
import glust_hash
import glust_sqlite.{type Connection}
import glust_time
import glust_uuid
import nabokov/store.{type Hit, type Project}
import nabokov_core/artifact.{type Artifact, type NewArtifact}
import nabokov_core/event.{type Context, Context}
import nabokov_core/filter.{type Filter}
import nabokov_core/ids
import nabokov_core/kinds.{type Actor}

pub type Failure {
  /// A rule of the domain said no (a missing project, an unknown number).
  Refused(String)
  /// The request itself was wrong (an empty name, a bad reference).
  Usage(String)
  /// The database failed.
  Storage(String)
}

pub fn failure_message(failure: Failure) -> String {
  case failure {
    Refused(message) -> message
    Usage(message) -> message
    Storage(message) -> message
  }
}

/// Who acts, and when: the time and a fresh correlation id are read here.
pub fn context(actor: Actor) -> Context {
  Context(actor: actor, now: glust_time.now_rfc3339(), correlation_id: glust_uuid.v7())
}

pub fn create_project(db: Connection, name: String) -> Result(Project, Failure) {
  case string.trim(name) {
    "" -> Error(Usage("a project needs a name"))
    trimmed ->
      case store.create_project(db, glust_uuid.v7(), trimmed, glust_time.now_rfc3339()) {
        Ok(project) -> Ok(project)
        Error(message) -> Error(Refused(message))
      }
  }
}

pub fn list_projects(db: Connection) -> Result(List(Project), Failure) {
  case store.list_projects(db) {
    Ok(projects) -> Ok(projects)
    Error(message) -> Error(Storage(message))
  }
}

pub fn find_project(db: Connection, name: String) -> Result(Project, Failure) {
  case store.find_project(db, name) {
    Ok(project) -> Ok(project)
    Error(message) -> Error(Refused(message))
  }
}

/// Capture a new artifact. Returns it with the aliases of other artifacts
/// that already hold the same text (FR-ART-012: allowed, but worth saying).
pub fn capture(
  db: Connection,
  project: Project,
  input: NewArtifact,
  ctx: Context,
) -> Result(#(Artifact, List(String)), Failure) {
  let artifact_id = glust_uuid.v7()
  let event_id = glust_uuid.v7()
  let hash = glust_hash.sha256_text(input.content)
  let captured =
    store.capture(db, project.id, fn(number) {
      artifact.capture(ctx, project.id, number, input, artifact_id, hash, event_id)
    })
  case captured {
    Ok(#(captured, _)) -> Ok(#(captured, duplicates(db, captured)))
    Error(message) -> Error(Refused(message))
  }
}

fn duplicates(db: Connection, captured: Artifact) -> List(String) {
  case store.with_hash(db, captured.project_id, captured.content_hash) {
    Ok(same) ->
      same
      |> list.filter(fn(other) { other.id != captured.id })
      |> list.map(artifact.alias)
    Error(_) -> []
  }
}

/// Find an artifact by its alias (`IDE-000001`), number (`1`) or machine id.
pub fn find(db: Connection, project: Project, reference: String) -> Result(Artifact, Failure) {
  case ids.parse_reference(reference) {
    Error(message) -> Error(Usage(message))
    Ok(r) ->
      case store.get(db, project.id, r) {
        Ok(found) -> Ok(found)
        Error(message) -> Error(Refused(message))
      }
  }
}

pub fn list_artifacts(db: Connection, project: Project, wanted: Filter) -> Result(List(Artifact), Failure) {
  case store.list_artifacts(db, project.id, "") {
    Ok(found) -> Ok(filter.apply(wanted, found))
    Error(message) -> Error(Storage(message))
  }
}

pub fn search(db: Connection, project: Project, words: String, wanted: Filter) -> Result(List(Hit), Failure) {
  case string.trim(words) {
    "" -> Error(Usage("say what to search for"))
    _ ->
      case store.search(db, project.id, words) {
        Ok(found) -> Ok(list.filter(found, fn(hit) { filter.matches(wanted, hit.artifact) }))
        Error(message) -> Error(Refused(message))
      }
  }
}
