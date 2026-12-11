//// The operations the command line and the MCP server share. Each one does
//// the I/O it needs (clock, ids, hashes, the database), calls the pure core
//// and returns plain values. Formatting stays with the caller: text for the
//// command line, JSON for MCP.

import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import glust_hash
import glust_sqlite.{type Connection}
import glust_time
import glust_uuid
import nabokov/store.{type Hit, type Project, type Revision}
import nabokov_core/artifact.{type Artifact, type NewArtifact, type Tag}
import nabokov_core/batch
import nabokov_core/event.{type Context, type DomainEvent, Context}
import nabokov_core/filter.{type Filter}
import nabokov_core/ids
import nabokov_core/kinds.{type Actor, type ArtifactKind, type CanonStatus, type EpistemicStatus}
import nabokov_core/link.{type Link, type LinkType}
import nabokov_core/source.{type Source}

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

/// Save one change the core made, or say why it refused.
pub fn save(
  db: Connection,
  outcome: Result(#(Artifact, DomainEvent), String),
) -> Result(Artifact, Failure) {
  save_all(db, result_list(outcome))
}

fn result_list(outcome: Result(a, String)) -> Result(List(a), String) {
  case outcome {
    Ok(value) -> Ok([value])
    Error(message) -> Error(message)
  }
}

/// Save a chain of changes in one transaction and return the last state.
fn save_all(
  db: Connection,
  changes: Result(List(#(Artifact, DomainEvent)), String),
) -> Result(Artifact, Failure) {
  case changes {
    Error(message) -> Error(Refused(message))
    Ok([]) -> Error(Usage("nothing to change"))
    Ok(steps) ->
      case store.update_all(db, steps), list.last(steps) {
        Ok(_), Ok(#(last, _)) -> Ok(last)
        Error(message), _ -> Error(Storage(message))
        _, Error(Nil) -> Error(Usage("nothing to change"))
      }
  }
}

/// What one update asks for; `None` and `[]` leave a part alone.
pub type Changes {
  Changes(
    title: Option(String),
    content: Option(String),
    kind: Option(ArtifactKind),
    add_tags: List(Tag),
    remove_tags: List(Tag),
  )
}

/// Apply several changes to one artifact as one step: a new revision of the
/// text (when `title` or `content` is given), a new kind, tags added and
/// tags removed, in that order. The core checks each; if any is refused,
/// nothing is saved.
pub fn update(db: Connection, current: Artifact, changes: Changes, ctx: Context) -> Result(Artifact, Failure) {
  // Glust cannot keep functions in a list, so the four steps are spelled out.
  let steps =
    Ok(#(current, []))
    |> step(fn(a) {
      case changes.title, changes.content {
        None, None -> Ok(None)
        title, content -> {
          let text = option.unwrap(content, a.content)
          some(artifact.revise(ctx, a, title, text, glust_hash.sha256_text(text), glust_uuid.v7()))
        }
      }
    })
    |> step(fn(a) {
      case changes.kind {
        None -> Ok(None)
        Some(kind) -> some(artifact.classify(ctx, a, kind, glust_uuid.v7()))
      }
    })
    |> step(fn(a) {
      case changes.add_tags {
        [] -> Ok(None)
        tags -> some(artifact.add_tags(ctx, a, tags, glust_uuid.v7()))
      }
    })
    |> step(fn(a) {
      case changes.remove_tags {
        [] -> Ok(None)
        tags -> some(artifact.remove_tags(ctx, a, tags, glust_uuid.v7()))
      }
    })
  save_all(db, result_map(steps, fn(pair) { list.reverse(pair.1) }))
}

fn some(outcome: Result(a, String)) -> Result(Option(a), String) {
  case outcome {
    Ok(value) -> Ok(Some(value))
    Error(message) -> Error(message)
  }
}

fn result_map(outcome: Result(a, String), f: fn(a) -> b) -> Result(b, String) {
  case outcome {
    Ok(value) -> Ok(f(value))
    Error(message) -> Error(message)
  }
}

fn step(
  so_far: Result(#(Artifact, List(#(Artifact, DomainEvent))), String),
  next: fn(Artifact) -> Result(Option(#(Artifact, DomainEvent)), String),
) -> Result(#(Artifact, List(#(Artifact, DomainEvent))), String) {
  case so_far {
    Error(message) -> Error(message)
    Ok(#(current, done)) ->
      case next(current) {
        Error(message) -> Error(message)
        Ok(None) -> Ok(#(current, done))
        Ok(Some(#(changed, evt))) -> Ok(#(changed, [#(changed, evt), ..done]))
      }
  }
}

/// Link two artifacts (FR-LNK-001). The core refuses a link to itself and a
/// link that is already open.
pub fn link(
  db: Connection,
  from: Artifact,
  link_type: LinkType,
  to: Artifact,
  note: String,
  epistemic: EpistemicStatus,
  ctx: Context,
) -> Result(Link, Failure) {
  case store.links_of(db, from.id) {
    Error(message) -> Error(Storage(message))
    Ok(existing) ->
      case link.link(ctx, from, link_type, to, note, epistemic, existing, glust_uuid.v7(), glust_uuid.v7()) {
        Error(message) -> Error(Refused(message))
        Ok(#(made, evt)) ->
          case store.add_link(db, made, evt) {
            Ok(_) -> Ok(made)
            Error(message) -> Error(Storage(message))
          }
      }
  }
}

/// The open links of one artifact.
pub fn links_of(db: Connection, found: Artifact) -> Result(List(Link), Failure) {
  case store.links_of(db, found.id) {
    Ok(links) -> Ok(list.filter(links, link.is_open))
    Error(message) -> Error(Storage(message))
  }
}

/// Artifacts reachable from `start` within `depth` links, each with how
/// many steps away it is (FR-LNK-005).
pub fn related(
  db: Connection,
  project: Project,
  start: Artifact,
  only: Option(LinkType),
  depth: Int,
) -> Result(List(#(Artifact, Int)), Failure) {
  case depth >= 1 && depth <= 5 {
    False -> Error(Usage("depth is a number from 1 to 5"))
    True ->
      case store.project_links(db, project.id) {
        Error(message) -> Error(Storage(message))
        Ok(links) ->
          Ok(
            list.filter_map(link.related(start.id, links, only, depth), fn(pair) {
              case store.get(db, project.id, ids.ByMachineId(pair.0)) {
                Ok(other) -> Ok(#(other, pair.1))
                Error(_) -> Error(Nil)
              }
            }),
          )
      }
  }
}

/// Every revision of an artifact's text, oldest first (FR-ART-006).
pub fn history(db: Connection, found: Artifact) -> Result(List(Revision), Failure) {
  case store.revisions(db, found.id) {
    Ok(revisions) -> Ok(revisions)
    Error(message) -> Error(Storage(message))
  }
}

/// Register a source (FR-SRC-001); the core checks the title, date and URL.
pub fn register_source(db: Connection, project: Project, draft: source.Draft, ctx: Context) -> Result(Source, Failure) {
  let source_id = glust_uuid.v7()
  let event_id = glust_uuid.v7()
  case
    store.register_source(db, project.id, fn(number) {
      source.register(ctx, project.id, number, draft, source_id, event_id)
    })
  {
    Ok(#(made, _)) -> Ok(made)
    Error(message) -> Error(Refused(message))
  }
}

/// Find an artifact by its id in any project (for MCP resources, which name
/// artifacts by id alone).
pub fn find_anywhere(db: Connection, id: String) -> Result(Artifact, Failure) {
  case store.list_projects(db) {
    Error(message) -> Error(Storage(message))
    Ok(projects) ->
      case list.find_map(projects, fn(p) { store.get(db, p.id, ids.ByMachineId(id)) |> result_nil }) {
        Ok(found) -> Ok(found)
        Error(Nil) -> Error(Refused("no artifact with id " <> id))
      }
  }
}

fn result_nil(outcome: Result(a, String)) -> Result(a, Nil) {
  case outcome {
    Ok(value) -> Ok(value)
    Error(_) -> Error(Nil)
  }
}

/// Find a source by `SRC-000001`, `1` or its id.
pub fn find_source(db: Connection, project: Project, reference: String) -> Result(Source, Failure) {
  case source.parse_reference(reference) {
    Error(message) -> Error(Usage(message))
    Ok(r) ->
      case store.get_source(db, project.id, r) {
        Ok(found) -> Ok(found)
        Error(message) -> Error(Refused(message))
      }
  }
}

/// One item of a batch as the caller gives it. A link target is `#2` for the
/// second item of the same batch, or a reference to a saved artifact.
pub type BatchItem {
  BatchItem(input: NewArtifact, links: List(BatchLink))
}

pub type BatchLink {
  BatchLink(link_type: LinkType, target: String, note: String, epistemic: EpistemicStatus)
}

/// Save many contributions at once (FR-MCP-003): all of them, or none if
/// any item is refused. Returns the saved artifacts in item order.
pub fn capture_batch(
  db: Connection,
  project: Project,
  items: List(BatchItem),
  ctx: Context,
) -> Result(List(Artifact), Failure) {
  case contributions(db, project, items, 1, []) {
    Error(f) -> Error(f)
    Ok(prepared) ->
      case
        store.capture_batch(db, project.id, fn(first) {
          case batch.plan(ctx, project.id, first, prepared) {
            Ok(plan) -> Ok(#(plan.artifacts, plan.links))
            Error(message) -> Error(message)
          }
        })
      {
        Ok(saved) -> Ok(saved)
        Error(message) -> Error(Refused(message))
      }
  }
}

fn contributions(
  db: Connection,
  project: Project,
  items: List(BatchItem),
  index: Int,
  done: List(batch.Contribution),
) -> Result(List(batch.Contribution), Failure) {
  case items {
    [] -> Ok(list.reverse(done))
    [item, ..rest] ->
      case list.try_map(item.links, fn(l) { proposed(db, project, l) }) {
        Error(f) -> Error(prefix(index, f))
        Ok(links) -> {
          let c =
            batch.Contribution(
              input: item.input,
              links: links,
              artifact_id: glust_uuid.v7(),
              content_hash: glust_hash.sha256_text(item.input.content),
              event_id: glust_uuid.v7(),
            )
          contributions(db, project, rest, index + 1, [c, ..done])
        }
      }
  }
}

fn proposed(db: Connection, project: Project, l: BatchLink) -> Result(batch.ProposedLink, Failure) {
  let target = case string.starts_with(l.target, "#") {
    True ->
      case int.parse(string.drop_start(l.target, 1)) {
        Ok(k) -> Ok(batch.InBatch(k))
        Error(Nil) -> Error(Usage("a link to another item looks like #2: " <> l.target))
      }
    False ->
      case find(db, project, l.target) {
        Ok(a) -> Ok(batch.Existing(a))
        Error(f) -> Error(f)
      }
  }
  case target {
    Error(f) -> Error(f)
    Ok(t) -> Ok(batch.ProposedLink(l.link_type, t, l.note, l.epistemic, glust_uuid.v7(), glust_uuid.v7()))
  }
}

fn prefix(index: Int, f: Failure) -> Failure {
  let label = "item " <> int.to_string(index) <> ": "
  case f {
    Refused(message) -> Refused(label <> message)
    Usage(message) -> Usage(label <> message)
    Storage(message) -> Storage(label <> message)
  }
}

/// Change an artifact's canon status (FR-CAN-002 to 005). Only the author may
/// approve, reject or supersede; when anyone else asks, the refusal itself
/// is recorded as a `CanonChangeRefused` event and nothing else changes.
pub fn change_canon(
  db: Connection,
  current: Artifact,
  to: CanonStatus,
  reason: String,
  ctx: Context,
) -> Result(Artifact, Failure) {
  case string.trim(reason) {
    "" -> Error(Usage("say why: a canon change needs a reason"))
    reason ->
      case artifact.may_set_canon(ctx, to) {
        True -> save(db, artifact.change_canon(ctx, current, to, reason, glust_uuid.v7()))
        False -> {
          let refused = artifact.canon_refused(ctx, current, to, reason, glust_uuid.v7())
          case store.record_event(db, refused) {
            Ok(_) ->
              Error(Refused(
                "only the author can mark an artifact "
                <> kinds.canon_code(to)
                <> "; agents may propose exploratory or candidate. The request was recorded.",
              ))
            Error(message) -> Error(Storage(message))
          }
        }
      }
  }
}
