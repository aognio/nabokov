//// The operations the command line and the MCP server share. Each one does
//// the I/O it needs (clock, ids, hashes, the database), calls the pure core
//// and returns plain values. Formatting stays with the caller: text for the
//// command line, JSON for MCP.

import gleam/dict
import gleam/float
import gleam/int
import gleam/list
import gleam/order
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import glust_fs
import glust_hash
import glust_json
import glust_sqlite.{type Connection}
import glust_time
import nabokov/json_bridge
import nabokov/ports
import nabokov_core/details
import nabokov/providers
import nabokov_core/provider
import nabokov/store.{type Hit, type Project, type Revision}
import nabokov_core/artifact.{type Artifact, type NewArtifact, type Tag}
import nabokov_core/act
import nabokov_core/author
import nabokov_core/autonomy.{type Level, type Policy, type Verdict}
import nabokov_core/project as project_event
import nabokov_core/proposal.{type Proposal}
import nabokov_core/execution.{type Run}
import nabokov_core/plan.{type Plan}
import nabokov_core/feedback.{type Feedback}
import nabokov_core/candidate.{type Candidate}
import nabokov_core/opportunity.{type Opportunity}
import nabokov_core/subscription.{type Subscription}
import nabokov_core/inference.{type Inference}
import jtd
import nabokov_core/batch
import nabokov_core/composition.{type Composition, type PinChoice}
import nabokov_core/context
import nabokov_core/privacy
import nabokov_core/diff
import nabokov_core/entity.{type Entity}
import nabokov_core/export
import nabokov_core/replay
import nabokov_core/relationship.{type Relationship}
import nabokov_core/statement.{type Statement}
import nabokov_core/text
import nabokov_core/timeline
import nabokov_core/contradiction.{type Contradiction}
import nabokov_core/knowledge
import nabokov_core/semantic
import nabokov_core/flatyaml
import nabokov_core/dates
import nabokov_core/world
import nabokov_core/conversation.{type Format, type Imported, type Parsed}
import nabokov_core/event.{type Context, type DomainEvent, Context}
import nabokov_core/filter.{type Filter}
import nabokov_core/ids
import nabokov_core/manuscript
import nabokov_core/kinds.{type Actor, type ArtifactKind, type CanonStatus, type EpistemicStatus}
import nabokov_core/json
import nabokov_core/link.{type Link, type LinkType}
import nabokov_core/source.{type Source}
import nabokov_core/span.{type Span}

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
  Context(actor: actor, now: ports.now(), correlation_id: ports.new_id())
}

/// A new project named only by its display name: its short name is made
/// from the name ("My novel" gives my-novel). Recorded as a ProjectCreated
/// event (FR-EVT-001).
pub fn create_project(db: Connection, name: String, ctx: Context) -> Result(Project, Failure) {
  case string.trim(name) {
    "" -> Error(Usage("a project needs a name"))
    trimmed ->
      case project_event.slug_of(trimmed) {
        Ok(slug) -> create_project_as(db, slug, trimmed, ctx)
        Error(Nil) ->
          Error(Usage(
            "cannot make a short name from " <> trimmed
            <> "; name one: nabokov project create SHORT-NAME --name \"" <> trimmed <> "\"",
          ))
      }
  }
}

/// A new project with a short name (slug) and a display name (FR-PRJ-001).
/// Each must be new among both the short names and the names, so a
/// `--project` word always means one project.
pub fn create_project_as(db: Connection, slug: String, name: String, ctx: Context) -> Result(Project, Failure) {
  use slug <- then(project_event.check_slug(slug) |> result.map_error(Usage))
  use name <- then(case string.trim(name) {
    "" -> Error(Usage("a project needs a name"))
    trimmed -> Ok(trimmed)
  })
  use _ <- then(case store.find_project(db, name), store.find_project(db, slug) {
    Ok(p), _ if p.name == name -> Error(Refused("a project named " <> name <> " already exists"))
    _, Ok(p) if p.slug == slug -> Error(Refused("a project with the short name " <> slug <> " already exists"))
    Ok(p), _ -> Error(Refused("the name " <> name <> " is the short name of the project " <> p.name))
    _, Ok(p) -> Error(Refused("the short name " <> slug <> " is the name of the project " <> p.name))
    _, _ -> Ok(Nil)
  })
  let id = ports.new_id()
  let evt = project_event.created(ctx, id, slug, name, ports.new_id())
  case store.create_project(db, id, slug, name, ctx.now, evt) {
    Ok(project) -> Ok(project)
    Error(message) -> Error(Refused(message))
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
  case capture_with_spans(db, project, input, [], ctx) {
    Ok(#(a, same, _)) -> Ok(#(a, same))
    Error(f) -> Error(f)
  }
}

/// Where an artifact came from: a source reference (`SRC-000002`, a number
/// or an id) and what to point at in it.
pub type SpanAsk {
  SpanAsk(source: String, request: span.Request)
}

/// Capture a new artifact with source spans (FR-SRC-006, 007), all in one
/// transaction. When the text is left empty, the first span's quote becomes
/// the text: that is "an artifact from a selection". A span that does not
/// check out refuses the whole capture, and no number is used.
pub fn capture_with_spans(
  db: Connection,
  project: Project,
  input: NewArtifact,
  asks: List(SpanAsk),
  ctx: Context,
) -> Result(#(Artifact, List(String), List(Span)), Failure) {
  let artifact_id = ports.new_id()
  case list.try_map(asks, fn(ask) { prepare_span(db, project, artifact_id, ask, ctx) }) {
    Error(f) -> Error(f)
    Ok(spans) -> {
      let input = text_from_quote(input, list.map(spans, fn(pair) { pair.0 }))
      let event_id = ports.new_id()
      let hash = glust_hash.sha256_text(input.content)
      let captured =
        store.capture_with_spans(
          db,
          project.id,
          fn(number) { artifact.capture(ctx, project.id, number, input, artifact_id, hash, event_id) },
          spans,
        )
      case captured {
        Ok(#(captured, _)) -> Ok(#(captured, duplicates(db, captured), list.map(spans, fn(pair) { pair.0 })))
        Error(message) -> Error(Refused(message))
      }
    }
  }
}

fn text_from_quote(input: NewArtifact, spans: List(Span)) -> NewArtifact {
  case string.trim(input.content), spans {
    "", [first, ..] ->
      case first.quote {
        Some(quote) -> artifact.NewArtifact(..input, content: quote)
        None -> input
      }
    _, _ -> input
  }
}

/// Check one span request against its source and make the span and its
/// event. Nothing is saved here.
fn prepare_span(
  db: Connection,
  project: Project,
  artifact_id: String,
  ask: SpanAsk,
  ctx: Context,
) -> Result(#(Span, DomainEvent), Failure) {
  case find_source(db, project, ask.source) {
    Error(f) -> Error(f)
    Ok(found) -> {
      let alias = source.alias(found)
      let target = case found.source_type {
        source.ConversationSource ->
          case store.conversation_of(db, found.id) {
            Ok(#(_, _, _, messages)) ->
              Ok(span.Conversation(alias, list.map(messages, fn(m) { #(m.position, m.id, m.text) })))
            Error(message) -> Error(Storage(message))
          }
        other -> Ok(span.NoText(alias, source.type_code(other)))
      }
      case target {
        Error(f) -> Error(f)
        Ok(target) ->
          case span.resolve(target, ask.request) {
            Error(message) -> Error(Refused(message))
            Ok(resolved) -> {
              let span_id = ports.new_id()
              let quote_hash = option.map(resolved.quote, glust_hash.sha256_text)
              let s = span.make(ctx, span_id, project.id, artifact_id, found.id, found.number, resolved, quote_hash)
              Ok(#(s, span.attached(ctx, ports.new_id(), s)))
            }
          }
      }
    }
  }
}

/// Add a source span to an artifact that is already saved.
pub fn attach_span(db: Connection, project: Project, reference: String, ask: SpanAsk, ctx: Context) -> Result(#(Artifact, Span), Failure) {
  case find(db, project, reference) {
    Error(f) -> Error(f)
    Ok(found) ->
      case prepare_span(db, project, found.id, ask, ctx) {
        Error(f) -> Error(f)
        Ok(#(s, evt)) ->
          case store.attach_span(db, s, evt) {
            Ok(_) -> Ok(#(found, s))
            Error(message) -> Error(Storage(message))
          }
      }
  }
}

/// The source spans of an artifact, oldest first.
pub fn spans_of(db: Connection, a: Artifact) -> Result(List(Span), Failure) {
  case store.spans_of(db, a.id) {
    Ok(spans) -> Ok(spans)
    Error(message) -> Error(Storage(message))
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

/// Search sources and imported messages (FR-SRCH-005).
pub fn search_sources(db: Connection, project: Project, words: String) -> Result(List(store.SourceHit), Failure) {
  case string.trim(words) {
    "" -> Error(Usage("say what to search for"))
    _ ->
      case store.search_sources(db, project.id, words) {
        Ok(found) -> Ok(found)
        Error(message) -> Error(Refused(message))
      }
  }
}

/// `SRC-000002 message 3 (Ana)` or `SRC-000001` for a hit in a source.
pub fn source_hit_place(hit: store.SourceHit) -> String {
  let alias = "SRC-" <> ids.format_number(hit.number)
  case hit.position, hit.speaker {
    Some(p), Some(who) -> alias <> " message " <> int.to_string(p) <> " (" <> who <> ")"
    Some(p), None -> alias <> " message " <> int.to_string(p)
    None, _ -> alias
  }
}

pub fn source_hit_json(hit: store.SourceHit) -> json.Json {
  json.JObject([
    #("source", json.JString("SRC-" <> ids.format_number(hit.number))),
    #("source_id", json.JString(hit.source_id)),
    #("title", json.JString(hit.title)),
    #("type", json.JString(hit.source_type)),
    #("message", case hit.position {
      Some(p) -> json.JInt(p)
      None -> json.JNull
    }),
    #("message_id", case hit.message_id {
      Some(id) -> json.JString(id)
      None -> json.JNull
    }),
    #("speaker", case hit.speaker {
      Some(who) -> json.JString(who)
      None -> json.JNull
    }),
    #("snippet", json.JString(hit.snippet)),
  ])
}

/// How many hits a search shows when the caller does not say.
pub const default_search_limit = 50

/// The most hits one search may show.
pub const max_search_limit = 1000

/// The best `limit` hits and how many artifacts match. The count stops
/// after `max_search_limit + 1`: a bigger count only says "over 1000".
/// Without filters the database ranks and cuts the list, so a common word
/// stays fast on a large project (NFR-008). Filters are checked here, after
/// the whole ranked list is read, so a filtered search of a common word is
/// slower.
pub fn search(
  db: Connection,
  project: Project,
  words: String,
  wanted: Filter,
  limit: Int,
) -> Result(#(List(Hit), Int), Failure) {
  case string.trim(words), limit >= 1 && limit <= max_search_limit {
    "", _ -> Error(Usage("say what to search for"))
    _, False -> Error(Usage("the limit is a number from 1 to " <> int.to_string(max_search_limit)))
    _, True ->
      case wanted == filter.everything() {
        True ->
          case store.search(db, project.id, words, limit), store.count_hits(db, project.id, words, max_search_limit + 1) {
            Ok(found), Ok(total) -> Ok(#(found, total))
            Error(message), _ | _, Error(message) -> Error(Refused(message))
          }
        False ->
          case store.search(db, project.id, words, -1) {
            Ok(found) -> {
              let matching = list.filter(found, fn(hit) { filter.matches(wanted, hit.artifact) })
              Ok(#(list.take(matching, limit), int.min(list.length(matching), max_search_limit + 1)))
            }
            Error(message) -> Error(Refused(message))
          }
      }
  }
}

/// A line that says how many hits were left out, or nothing. A total over
/// `max_search_limit` was not counted to the end.
pub fn more_hits_line(shown: Int, total: Int, how: String) -> String {
  case total > max_search_limit, total > shown {
    True, _ -> "\n\nmore not shown (over " <> int.to_string(max_search_limit) <> " match); " <> how
    False, True ->
      "\n\n" <> int.to_string(total - shown) <> " more not shown (" <> int.to_string(total) <> " match); " <> how
    False, False -> ""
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

/// Change an artifact's details (FR-ART-012 to FR-ART-014). One event lists
/// only the fields that changed.
pub fn set_details(db: Connection, current: Artifact, wanted: details.Details, ctx: Context) -> Result(Artifact, Failure) {
  save(db, artifact.set_details(ctx, current, wanted, ports.new_id()))
}

/// Close the current link of one type from one artifact to another
/// (FR-LNK-004). The link stays in the history, closed by an event.
pub fn unlink(db: Connection, from: Artifact, link_type: LinkType, to: Artifact, ctx: Context) -> Result(Nil, Failure) {
  case store.links_of(db, from.id) {
    Error(message) -> Error(Storage(message))
    Ok(links) ->
      case
        list.find(links, fn(l) {
          link.is_open(l) && l.from_id == from.id && l.to_id == to.id && l.link_type == link_type
        })
      {
        Error(_) ->
          Error(Refused(
            "no current link: "
            <> artifact.alias(from)
            <> " "
            <> link.type_code(link_type)
            <> " "
            <> artifact.alias(to),
          ))
        Ok(l) ->
          case link.unlink(ctx, l, ports.new_id()) {
            Error(message) -> Error(Refused(message))
            Ok(#(closed, evt)) ->
              case store.close_link(db, closed, evt) {
                Error(message) -> Error(Storage(message))
                Ok(_) -> Ok(Nil)
              }
          }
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
          some(artifact.revise(ctx, a, title, text, glust_hash.sha256_text(text), ports.new_id()))
        }
      }
    })
    |> step(fn(a) {
      case changes.kind {
        None -> Ok(None)
        Some(kind) -> some(artifact.classify(ctx, a, kind, ports.new_id()))
      }
    })
    |> step(fn(a) {
      case changes.add_tags {
        [] -> Ok(None)
        tags -> some(artifact.add_tags(ctx, a, tags, ports.new_id()))
      }
    })
    |> step(fn(a) {
      case changes.remove_tags {
        [] -> Ok(None)
        tags -> some(artifact.remove_tags(ctx, a, tags, ports.new_id()))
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
      case link.link(ctx, from, link_type, to, note, epistemic, existing, ports.new_id(), ports.new_id()) {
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
  let source_id = ports.new_id()
  let event_id = ports.new_id()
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
  BatchItem(input: NewArtifact, links: List(BatchLink), spans: List(SpanAsk))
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
  case contributions(db, project, items, ctx, 1, [], []) {
    Error(f) -> Error(f)
    Ok(#(prepared, spans)) ->
      case
        store.capture_batch(
          db,
          project.id,
          fn(first) {
            case batch.plan(ctx, project.id, first, prepared) {
              Ok(plan) -> Ok(#(plan.artifacts, plan.links))
              Error(message) -> Error(message)
            }
          },
          spans,
        )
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
  ctx: Context,
  index: Int,
  done: List(batch.Contribution),
  spans: List(#(Span, DomainEvent)),
) -> Result(#(List(batch.Contribution), List(#(Span, DomainEvent))), Failure) {
  case items {
    [] -> Ok(#(list.reverse(done), spans))
    [item, ..rest] -> {
      let artifact_id = ports.new_id()
      let checked = case list.try_map(item.links, fn(l) { proposed(db, project, l) }) {
        Error(f) -> Error(f)
        Ok(links) ->
          case list.try_map(item.spans, fn(ask) { prepare_span(db, project, artifact_id, ask, ctx) }) {
            Error(f) -> Error(f)
            Ok(made) -> Ok(#(links, made))
          }
      }
      case checked {
        Error(f) -> Error(prefix(index, f))
        Ok(#(links, made)) -> {
          let input = text_from_quote(item.input, list.map(made, fn(pair) { pair.0 }))
          let c =
            batch.Contribution(
              input: input,
              links: links,
              artifact_id: artifact_id,
              content_hash: glust_hash.sha256_text(input.content),
              event_id: ports.new_id(),
            )
          contributions(db, project, rest, ctx, index + 1, [c, ..done], list.append(spans, made))
        }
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
    Ok(t) -> Ok(batch.ProposedLink(l.link_type, t, l.note, l.epistemic, ports.new_id(), ports.new_id()))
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
        True -> save(db, artifact.change_canon(ctx, current, to, reason, ports.new_id()))
        False -> {
          let refused = artifact.canon_refused(ctx, current, to, reason, ports.new_id())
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

// Conversations -------------------------------------------------------------

pub type ImportResult {
  /// Stored now.
  NewConversation(Imported)
  /// The same messages were imported before; nothing changed (FR-SRC-005).
  AlreadyImported(Source)
}

/// Import a conversation from its text. The same messages a second time
/// give AlreadyImported with the first source. The same external id with
/// different messages is refused for now: keeping versions of a changed
/// conversation is later work.
pub fn import_conversation(
  db: Connection,
  project: Project,
  input: String,
  format: Format,
  title: String,
  ctx: Context,
) -> Result(ImportResult, Failure) {
  use parsed <- usage(parse_conversation(input, format))
  let content_hash = glust_hash.sha256_text(conversation.canonical(parsed))
  case store.earlier_import(db, project.id, content_hash, parsed.external_id) {
    Error(message) -> Error(Storage(message))
    Ok(Some(earlier)) ->
      case store.get_source(db, project.id, source.ByMachineId(earlier.source_id)), earlier.same_messages {
        Ok(first), True -> Ok(AlreadyImported(first))
        Ok(first), False ->
          Error(Refused(
            "a different version of this conversation (external id "
            <> option.unwrap(parsed.external_id, "")
            <> ") is already imported as "
            <> source.alias(first)
            <> "; importing a changed conversation is not supported yet",
          ))
        Error(message), _ -> Error(Storage(message))
      }
    Ok(None) -> {
      let source_id = ports.new_id()
      let event_id = ports.new_id()
      let keys = list.map(parsed.messages, fn(m) { #(ports.new_id(), glust_hash.sha256_text(m.text)) })
      case
        store.import_conversation(db, project.id, input, glust_hash.sha256_text(input), keys, fn(number) {
          conversation.import_conversation(ctx, project.id, number, parsed, title, format, content_hash, source_id, event_id)
        })
      {
        Ok(#(imported, _)) -> Ok(NewConversation(imported))
        Error(message) -> Error(Refused(message))
      }
    }
  }
}

fn usage(parsed: Result(a, String), next: fn(a) -> Result(b, Failure)) -> Result(b, Failure) {
  case parsed {
    Ok(value) -> next(value)
    Error(message) -> Error(Usage(message))
  }
}

/// Read conversation text in the given format. JSON is read here, where the
/// JSON parser lives; the core checks the fields.
pub fn parse_conversation(input: String, format: Format) -> Result(Parsed, String) {
  case format {
    conversation.Markdown -> conversation.parse_markdown(input)
    conversation.PlainText -> conversation.parse_plain(input)
    conversation.JsonFormat ->
      case glust_json.parse(input) {
        Error(e) ->
          Error(
            "the JSON does not parse at line " <> int.to_string(e.line) <> ", column " <> int.to_string(e.column)
            <> ": " <> e.message,
          )
        Ok(glust_json.Array(items)) -> json_conversation(None, None, None, items)
        Ok(glust_json.Object(_) as root) ->
          case glust_json.field(root, "messages") {
            Ok(glust_json.Array(items)) ->
              json_conversation(
                json_text(root, "title"),
                json_text(root, "external_id"),
                json_text(root, "url"),
                items,
              )
            _ -> Error("a JSON conversation needs a messages list")
          }
        Ok(_) -> Error("a JSON conversation is an object with a messages list, or a list of messages")
      }
  }
}

fn json_conversation(
  title: Option(String),
  external_id: Option(String),
  url: Option(String),
  items: List(glust_json.Json),
) -> Result(Parsed, String) {
  case json_messages(items, 1, []) {
    Ok(messages) -> conversation.from_fields(title, external_id, url, messages)
    Error(message) -> Error(message)
  }
}

/// Each message is an object with `text` (or `content`), and optionally
/// `speaker` (or `role`) and `sent_at` (or `timestamp`), all strings. Other
/// keys are ignored.
fn json_messages(
  items: List(glust_json.Json),
  position: Int,
  done: List(#(Option(String), Option(String), String)),
) -> Result(List(#(Option(String), Option(String), String)), String) {
  // One pass: a `[item, ..rest]` loop copies the rest at every step in
  // Glust (G0.31).
  let found =
    list.index_map(items, fn(item, i) { #(item, position + i) })
    |> list.try_map(fn(pair) { json_message(pair.0, pair.1) })
  case found {
    Ok(messages) -> Ok(list.append(list.reverse(done), messages))
    Error(message) -> Error(message)
  }
}

fn json_message(item: glust_json.Json, position: Int) -> Result(#(Option(String), Option(String), String), String) {
  let name = "message " <> int.to_string(position)
  case either(item, "text", "content"), either(item, "speaker", "role"), either(item, "sent_at", "timestamp") {
    Error(Nil), _, _ -> Error(name <> " needs its text as a string (text or content)")
    _, Error(Nil), _ -> Error(name <> ": speaker must be a string")
    _, _, Error(Nil) -> Error(name <> ": sent_at must be a string such as 2026-03-01T10:15:00Z")
    Ok(Some(body)), Ok(speaker), Ok(sent_at) -> Ok(#(speaker, sent_at, body))
    Ok(None), _, _ -> Error(name <> " needs its text as a string (text or content)")
  }
}

/// The string under `key` or else `alias`: Ok(None) when neither is there
/// (or it is null), Error when it is there but not a string.
fn either(item: glust_json.Json, key: String, alias: String) -> Result(Option(String), Nil) {
  case glust_json.field(item, key), glust_json.field(item, alias) {
    Ok(glust_json.String(value)), _ -> Ok(Some(value))
    Ok(glust_json.Null), _ | Error(Nil), Error(Nil) | Error(Nil), Ok(glust_json.Null) -> Ok(None)
    Error(Nil), Ok(glust_json.String(value)) -> Ok(Some(value))
    _, _ -> Error(Nil)
  }
}

fn json_text(root: glust_json.Json, key: String) -> Option(String) {
  case glust_json.field(root, key) {
    Ok(glust_json.String(value)) -> Some(value)
    _ -> None
  }
}

/// A conversation as stored: its source, external id, format, content hash
/// and messages.
pub type ConversationView {
  ConversationView(
    source: Source,
    external_id: Option(String),
    format: String,
    content_hash: String,
    messages: List(store.StoredMessage),
  )
}

pub fn get_conversation(db: Connection, project: Project, reference: String) -> Result(ConversationView, Failure) {
  case find_source(db, project, reference) {
    Error(f) -> Error(f)
    Ok(found) ->
      case store.conversation_of(db, found.id) {
        Ok(#(external_id, format, hash, messages)) ->
          Ok(ConversationView(found, external_id, format, hash, messages))
        Error(message) -> Error(Refused(source.alias(found) <> " is " <> message))
      }
  }
}

/// The conversation as JSON data: the source, what the import kept, and
/// each message with its id and hash. Shared by the CLI and MCP.
pub fn view_snapshot(view: ConversationView) -> json.Json {
  json.JObject([
    #("source", source.snapshot(view.source)),
    #("external_id", case view.external_id {
      Some(id) -> json.JString(id)
      None -> json.JNull
    }),
    #("format", json.JString(view.format)),
    #("content_hash", json.JString(view.content_hash)),
    #(
      "messages",
      json.JArray(
        list.map(view.messages, fn(m) {
          json.JObject([
            #("id", json.JString(m.id)),
            #("position", json.JInt(m.position)),
            #("speaker", case m.speaker {
              Some(v) -> json.JString(v)
              None -> json.JNull
            }),
            #("sent_at", case m.sent_at {
              Some(v) -> json.JString(v)
              None -> json.JNull
            }),
            #("text", json.JString(m.text)),
            #("content_hash", json.JString(m.content_hash)),
          ])
        }),
      ),
    ),
  ])
}

/// The source's own fields, as for any source, followed by what the import
/// kept and the messages. So a client reads `title` or `alias` the same way
/// for every source, and finds `messages` only on a conversation.
pub fn source_view_snapshot(view: ConversationView) -> json.Json {
  case source.snapshot(view.source), view_snapshot(view) {
    json.JObject(own), json.JObject(all) ->
      json.JObject(list.append(own, list.filter(all, fn(field) { field.0 != "source" })))
    own, _ -> own
  }
}

// Compositions -----------------------------------------------------------------

pub fn create_composition(
  db: Connection,
  project: Project,
  title: String,
  form_code: String,
  notes: String,
  ctx: Context,
) -> Result(Composition, Failure) {
  case composition.parse_form(form_code) {
    Error(message) -> Error(Usage(message))
    Ok(form) -> {
      let id = ports.new_id()
      let event_id = ports.new_id()
      case
        store.create_composition(db, project.id, fn(number) {
          composition.create(ctx, project.id, number, id, title, form, notes, event_id)
        })
      {
        Ok(#(made, _)) -> Ok(made)
        Error(message) -> Error(Refused(message))
      }
    }
  }
}

/// Find a composition by `CMP-000001`, `1` or its id.
pub fn find_composition(db: Connection, project: Project, reference: String) -> Result(Composition, Failure) {
  case composition.parse_reference(reference) {
    Error(message) -> Error(Usage(message))
    Ok(r) ->
      case store.get_composition(db, project.id, r) {
        Ok(found) -> Ok(found)
        Error(message) -> Error(Refused(message))
      }
  }
}

pub fn list_compositions(db: Connection, project: Project) -> Result(List(Composition), Failure) {
  case store.list_compositions(db, project.id) {
    Ok(all) -> Ok(all)
    Error(message) -> Error(Storage(message))
  }
}

/// Find a composition by its id in any project (for MCP resources).
pub fn find_composition_anywhere(db: Connection, id: String) -> Result(#(Project, Composition), Failure) {
  case store.list_projects(db) {
    Error(message) -> Error(Storage(message))
    Ok(projects) ->
      case
        list.find_map(projects, fn(p) {
          case store.get_composition(db, p.id, composition.ById(id)) {
            Ok(c) -> Ok(#(p, c))
            Error(_) -> Error(Nil)
          }
        })
      {
        Ok(found) -> Ok(found)
        Error(Nil) -> Error(Refused("no composition with id " <> id))
      }
  }
}

/// One change to a composition. Items are named by position, from 1.
pub type CompositionChange {
  AddItem(artifact: String, pin: PinChoice, note: String, at: Option(Int))
  MoveItem(from: Int, to: Int)
  RemoveItem(position: Int)
  AnnotateItem(position: Int, note: String)
  PinItem(position: Int, pin: PinChoice)
}

/// Apply one change and store it with its event. The change is made from
/// the version read here; a concurrent writer makes it fail, not vanish.
pub fn change_composition(
  db: Connection,
  project: Project,
  reference: String,
  change: CompositionChange,
  ctx: Context,
) -> Result(Composition, Failure) {
  use c <- then(find_composition(db, project, reference))
  let event_id = ports.new_id()
  let applied = case change {
    // FR-CMP-005: a CMP- reference places that composition inside this
    // one; anything else names an artifact.
    AddItem(reference, pin, note, at) ->
      case string.starts_with(string.uppercase(string.trim(reference)), composition.prefix <> "-") {
        True ->
          case pin, find_composition(db, project, reference) {
            composition.FollowLatest, Ok(child) ->
              case store.held_compositions(db, child.id) {
                Error(message) -> Error(Storage(message))
                Ok(holds) ->
                  composition.add_child(
                    ctx,
                    c,
                    ports.new_id(),
                    composition.Child(id: child.id, alias: composition.alias(child), holds: holds),
                    note,
                    at,
                    event_id,
                  )
                  |> refused
              }
            _, Error(f) -> Error(f)
            _, Ok(_) -> Error(Usage("a composition inside another is not pinned: leave out --pin and --pin-current"))
          }
        False ->
          case find(db, project, reference) {
            Error(f) -> Error(f)
            Ok(a) ->
              composition.add_item(ctx, c, ports.new_id(), target_of(a), pin, note, at, event_id)
              |> refused
          }
      }
    MoveItem(from, to) -> composition.move_item(ctx, c, from, to, event_id) |> refused
    RemoveItem(position) -> composition.remove_item(ctx, c, position, event_id) |> refused
    AnnotateItem(position, note) -> composition.annotate_item(ctx, c, position, note, event_id) |> refused
    PinItem(position, pin) ->
      case composition.item_at(c, position) {
        Error(message) -> Error(Refused(message))
        Ok(composition.Item(child: Some(_), ..)) ->
          Error(Refused("item " <> int.to_string(position) <> " is a composition; only artifacts are pinned"))
        Ok(item) ->
          case store.get(db, project.id, ids.ByMachineId(item.artifact_id)) {
            Error(message) -> Error(Storage(message))
            Ok(a) -> composition.pin_item(ctx, c, position, target_of(a), pin, event_id) |> refused
          }
      }
  }
  use #(changed, evt) <- then(applied)
  case store.save_composition(db, c.version, changed, evt) {
    Ok(_) -> Ok(changed)
    Error(message) -> Error(Refused(message))
  }
}

fn then(outcome: Result(a, Failure), next: fn(a) -> Result(b, Failure)) -> Result(b, Failure) {
  case outcome {
    Ok(value) -> next(value)
    Error(f) -> Error(f)
  }
}

fn refused(outcome: Result(a, String)) -> Result(a, Failure) {
  case outcome {
    Ok(value) -> Ok(value)
    Error(message) -> Error(Refused(message))
  }
}

fn target_of(a: Artifact) -> composition.Target {
  composition.Target(artifact_id: a.id, alias: artifact.alias(a), latest_revision: a.revision)
}

/// An item as the author sees it: which artifact, which revision is shown
/// (the pinned one, else the latest) and that revision's title and text.
pub type ItemView {
  ItemView(
    position: Int,
    item: composition.Item,
    alias: String,
    kind: String,
    shown_revision: Int,
    latest_revision: Int,
    title: String,
    content: String,
  )
}

pub fn view_composition(db: Connection, project: Project, c: Composition) -> Result(List(ItemView), Failure) {
  list.index_map(c.items, fn(item, index) { #(index + 1, item) })
  |> list.try_map(fn(pair) {
    let #(position, item) = pair
    case item.child {
      Some(child_id) ->
        case store.get_composition(db, project.id, composition.ById(child_id)) {
          Error(message) -> Error(Storage(message))
          Ok(child) ->
            Ok(ItemView(position, item, composition.alias(child), "composition", 0, 0, child.title, ""))
        }
      None -> view_artifact_item(db, project, position, item)
    }
  })
}

fn view_artifact_item(db: Connection, project: Project, position: Int, item: composition.Item) -> Result(ItemView, Failure) {
    case store.get(db, project.id, ids.ByMachineId(item.artifact_id)) {
      Error(message) -> Error(Storage(message))
      Ok(a) ->
        case item.pin {
          None ->
            Ok(ItemView(position, item, artifact.alias(a), kinds.kind_code(a.kind), a.revision, a.revision, a.title, a.content))
          Some(r) ->
            case store.revisions(db, a.id) {
              Error(message) -> Error(Storage(message))
              Ok(all) ->
                case list.find(all, fn(rev) { rev.revision == r }) {
                  Error(Nil) -> Error(Storage(artifact.alias(a) <> " has no revision " <> int.to_string(r)))
                  Ok(rev) ->
                    Ok(ItemView(position, item, artifact.alias(a), kinds.kind_code(a.kind), r, a.revision, rev.title, rev.content))
                }
            }
        }
    }
}

pub fn item_view_json(v: ItemView) -> json.Json {
  let what = case v.item.child {
    Some(child) -> #("composition_id", json.JString(child))
    None -> #("artifact_id", json.JString(v.item.artifact_id))
  }
  json.JObject([
    #("position", json.JInt(v.position)),
    #("item_id", json.JString(v.item.id)),
    what,
    #("alias", json.JString(v.alias)),
    #("kind", json.JString(v.kind)),
    #("title", json.JString(v.title)),
    #("pinned_revision", case v.item.pin {
      Some(r) -> json.JInt(r)
      None -> json.JNull
    }),
    #("shown_revision", json.JInt(v.shown_revision)),
    #("latest_revision", json.JInt(v.latest_revision)),
    #("note", json.JString(v.item.note)),
  ])
}

/// The composition with its items resolved, for --json and MCP.
pub fn composition_json(c: Composition, views: List(ItemView)) -> json.Json {
  json.JObject([
    #("composition_id", json.JString(c.id)),
    #("alias", json.JString(composition.alias(c))),
    #("number", json.JInt(c.number)),
    #("title", json.JString(c.title)),
    #("form", json.JString(composition.form_code(c.form))),
    #("notes", json.JString(c.notes)),
    #("version", json.JInt(c.version)),
    #("created_by", json.JString(c.created_by)),
    #("created_at", json.JString(c.created_at)),
    #("updated_at", json.JString(c.updated_at)),
    #("items", json.JArray(list.map(views, item_view_json))),
  ])
}

/// `CMP-000001 (chapter): "Chapter one", 3 items`
pub fn composition_line(c: Composition) -> String {
  composition.alias(c)
    <> " ("
    <> composition.form_code(c.form)
    <> "): \""
    <> c.title
    <> "\", "
    <> int.to_string(list.length(c.items))
    <> case list.length(c.items) {
      1 -> " item"
      _ -> " items"
    }
}

/// `CMP-000001 position 2, "Chapter one"`, for an artifact's own view.
pub fn compositions_with(db: Connection, a: Artifact) -> Result(List(#(String, String, Int)), Failure) {
  case store.compositions_with(db, a.id) {
    Ok(found) -> Ok(found)
    Error(message) -> Error(Storage(message))
  }
}

/// The composition as a Markdown manuscript, marked as derived
/// (FR-CMP-006): items in order, each at its pinned or latest revision.
pub fn materialize(
  db: Connection,
  project: Project,
  c: Composition,
  options: manuscript.Options,
  generated_by: String,
  ctx: Context,
) -> Result(String, Failure) {
  case pieces_of(db, project, c) {
    Error(f) -> Error(f)
    Ok(pieces) ->
      Ok(manuscript.render(
        composition.alias(c),
        c.title,
        composition.form_code(c.form),
        c.version,
        ctx.now,
        generated_by,
        pieces,
        options,
      ))
  }
}

/// The pieces in reading order: a composition held inside another gives
/// its own pieces in its place (FR-CMP-005). Cycles are refused when items
/// are added, so the walk ends.
fn pieces_of(db: Connection, project: Project, c: Composition) -> Result(List(manuscript.Piece), Failure) {
  use views <- then(view_composition(db, project, c))
  list.try_map(views, fn(v) {
    case v.item.child {
      Some(child_id) ->
        case store.get_composition(db, project.id, composition.ById(child_id)) {
          Error(message) -> Error(Storage(message))
          Ok(child) -> pieces_of(db, project, child)
        }
      None -> Ok([manuscript.Piece(v.alias, v.shown_revision, option.is_some(v.item.pin), v.title, v.content)])
    }
  })
  |> result.map(list.flatten)
}

// Context builder ------------------------------------------------------------

/// What to build a context package from (FR-CTX-001).
pub type ContextAsk {
  ContextAsk(
    objective: String,
    artifacts: List(String),
    tags: List(Tag),
    kinds: List(ArtifactKind),
    depth: Int,
    max_tokens: Int,
    include_private: Bool,
  )
}

/// Find the candidates with a few queries (the asked artifacts, what they
/// link to within `depth`, what shares the asked tags, or the asked
/// artifacts' own tags when none are given, and the project's constraints
/// and principles), then let the core choose and render.
pub fn build_context(db: Connection, project: Project, ask: ContextAsk) -> Result(context.Package, Failure) {
  use _ <- then(context.check_request(ask.objective, ask.max_tokens) |> as_usage)
  use _ <- then(case ask.depth >= 0 && ask.depth <= 5 {
    True -> Ok(Nil)
    False -> Error(Usage("depth is a number from 0 to 5"))
  })
  use asked <- then(list.try_map(ask.artifacts, fn(r) { find(db, project, r) }))
  use linked <- then(case ask.depth {
    0 -> Ok([])
    d ->
      list.try_map(asked, fn(a) { related(db, project, a, None, d) })
      |> result_map_failure(list.flatten)
  })
  let tag_codes = case ask.tags {
    [] ->
      list.flatten(list.map(asked, fn(a) { a.tags }))
      |> list.filter(fn(t) { t.facet != "privacy" })
      |> list.map(artifact.tag_code)
      |> list.unique
    given -> list.map(given, artifact.tag_code)
  }
  use tagged <- then(
    list.try_map(tag_codes, fn(code) {
      case store.with_tag(db, project.id, code) {
        Ok(found) -> Ok(list.map(found, fn(a) { context.Candidate(a, context.Tagged(code)) }))
        Error(message) -> Error(Storage(message))
      }
    })
    |> result_map_failure(list.flatten),
  )
  use rules <- then(
    list.try_map([kinds.CreativeConstraint, kinds.MethodologicalPrinciple], fn(k) {
      case store.list_artifacts(db, project.id, kinds.kind_code(k)) {
        Ok(found) -> Ok(list.map(found, fn(a) { context.Candidate(a, context.ProjectRule) }))
        Error(message) -> Error(Storage(message))
      }
    })
    |> result_map_failure(list.flatten),
  )
  let candidates =
    list.flatten([
      list.map(asked, fn(a) { context.Candidate(a, context.Asked) }),
      list.map(linked, fn(pair) { context.Candidate(pair.0, context.Linked(pair.1)) }),
      tagged,
      rules,
    ])
    |> list.filter(fn(c) {
      // The kinds filter narrows what is found around the asked artifacts;
      // what was asked for and the author's own rules always stay.
      c.reason == context.Asked
      || c.reason == context.ProjectRule
      || ask.kinds == []
      || list.contains(ask.kinds, c.artifact.kind)
    })
  use size <- then(store.count_artifacts(db, project.id) |> storage)
  use links <- then(store.project_links(db, project.id) |> storage)
  use references <- then(
    list.try_map(candidates, fn(c) {
      case store.spans_of(db, c.artifact.id) {
        Ok(spans) -> Ok(list.map(spans, fn(sp) { #(c.artifact.id, span.describe(sp)) }))
        Error(message) -> Error(Storage(message))
      }
    })
    |> result_map_failure(list.flatten),
  )
  use confirmed <- then(store.list_author_items(db, project.id, None, False) |> storage)
  use inferred <- then(store.list_inferences(db, project.id, "held") |> storage)
  context.build_with_author(
    context.Request(ask.objective, ask.max_tokens, ask.include_private),
    project.name,
    size,
    candidates,
    links,
    list.unique(references),
    inference.author_model(confirmed, inferred),
  )
  |> as_usage
}

fn as_usage(outcome: Result(a, String)) -> Result(a, Failure) {
  case outcome {
    Ok(value) -> Ok(value)
    Error(message) -> Error(Usage(message))
  }
}

fn storage(outcome: Result(a, String)) -> Result(a, Failure) {
  case outcome {
    Ok(value) -> Ok(value)
    Error(message) -> Error(Storage(message))
  }
}

fn result_map_failure(outcome: Result(a, Failure), f: fn(a) -> b) -> Result(b, Failure) {
  case outcome {
    Ok(value) -> Ok(f(value))
    Error(e) -> Error(e)
  }
}

// Revision diff and restore (FR-REV-005, FR-REV-006) -------------------------

/// One stored revision of an artifact.
pub fn revision_of(db: Connection, found: Artifact, number: Int) -> Result(Revision, Failure) {
  use all <- then(history(db, found))
  case list.find(all, fn(r) { r.revision == number }) {
    Ok(r) -> Ok(r)
    Error(Nil) ->
      Error(Refused(
        artifact.alias(found)
        <> " has no revision "
        <> int.to_string(number)
        <> case found.revision {
          1 -> "; it has only revision 1"
          n -> "; it has revisions 1 to " <> int.to_string(n)
        },
      ))
  }
}

/// The line diff between two revisions, oldest side first as given.
pub fn compare_revisions(
  db: Connection,
  found: Artifact,
  from: Int,
  to: Int,
) -> Result(#(Revision, Revision, List(diff.Line)), Failure) {
  use old <- then(revision_of(db, found, from))
  use new <- then(revision_of(db, found, to))
  case diff.compare(old.content, new.content) {
    Ok(lines) -> Ok(#(old, new, lines))
    Error(message) -> Error(Refused(message))
  }
}

/// Bring back revision `number` as a new revision. Nothing is rewritten.
pub fn restore_revision(db: Connection, found: Artifact, number: Int, ctx: Context) -> Result(Artifact, Failure) {
  use old <- then(case number >= 1 && number < found.revision {
    True -> revision_of(db, found, number)
    // Let the core word the refusal for the current or a later number.
    False -> Ok(store.Revision(number, found.title, found.content, found.content_hash, "", ""))
  })
  save(db, artifact.restore(ctx, found, number, old.title, old.content, old.content_hash, ports.new_id()))
}

// Project export (FR-EXP-003 to 006) ------------------------------------------

/// Write the project to a new folder `dir`. The files are written to a
/// sibling folder first and renamed at the end, so a failed export leaves
/// no half-written `dir`. Only the database is read: no setting, key or
/// environment variable goes into the export (FR-EXP-005).
pub fn export_project(
  db: Connection,
  project: Project,
  dir: String,
  include_private: Bool,
  generated_by: String,
  ctx: Context,
) -> Result(export.Summary, Failure) {
  use _ <- then(case glust_fs.kind(dir) {
    glust_fs.Missing -> Ok(Nil)
    _ -> Error(Refused(dir <> " already exists; export writes a new folder"))
  })
  use everything <- then(store.list_artifacts(db, project.id, "") |> storage)
  use compared_through <- then(store.evaluated_seq(db, project.id) |> storage)
  let #(private, public) = list.partition(everything, context.is_private)
  let kept = case include_private {
    True -> everything
    False -> public
  }
  let left_out = case include_private {
    True -> []
    False -> private
  }
  let aliases =
    json.to_string(json.JObject(list.map(kept, fn(a) { #(a.id, json.JString(artifact.alias(a))) })))
  use left_out_ids <- then(
    store.left_out_closure(db, project.id, json.to_string(json.string_list(list.map(left_out, fn(a) { a.id }))))
    |> storage,
  )
  let staging = dir <> ".partial-" <> ports.new_id()
  let outcome = {
    use _ <- then(written(glust_fs.make_dirs(glust_fs.join(staging, "artifacts"))))
    use artifact_entries <- then(
      list.try_map(kept, fn(a) {
        let path = export.artifact_path(a)
        write_entry(staging, path, export.artifact_markdown(a), 1)
      }),
    )
    use record_entries <- then(
      list.try_map(export.record_files(), fn(file) {
        use lines <- then(store.export_lines(db, project.id, file, aliases, left_out_ids) |> storage)
        let text = case lines {
          [] -> ""
          _ -> string.join(lines, "\n") <> "\n"
        }
        write_entry(staging, file, text, list.length(lines))
      }),
    )
    let summary =
      export.Summary(
        project_id: project.id,
        project: project.name,
        project_created_at: project.created_at,
        project_slug: project.slug,
        compared_through: compared_through,
        exported_at: ctx.now,
        generated_by: generated_by,
        include_private: include_private,
        private_left_out: list.length(left_out),
        artifacts: list.length(kept),
        entries: list.append(record_entries, artifact_entries),
      )
    use readme <- then(write_entry(staging, "README.md", export.readme(summary), 1))
    let summary = export.Summary(..summary, entries: [readme, ..summary.entries])
    use _ <- then(written(glust_fs.write_text(
      glust_fs.join(staging, "manifest.json"),
      json.to_pretty_string(export.manifest(summary)) <> "\n",
    )))
    use _ <- then(written(glust_fs.rename(staging, dir)))
    Ok(summary)
  }
  case outcome {
    Ok(summary) -> Ok(summary)
    Error(f) -> {
      let _ = glust_fs.delete_dir_all(staging)
      Error(f)
    }
  }
}

// Project import (FR-CON-004, N14) ------------------------------------------

/// What an import brought in: the project and how many records of each
/// export file.
pub type ImportSummary {
  ImportSummary(project: Project, artifacts: Int, entries: List(export.Entry))
}

/// Read the export folder `dir` and write its project into this database.
/// The manifest and every file's SHA-256 are checked first; a newer format
/// is refused with a message. Ids are kept, so a project that is already
/// here (by id or by name) is refused: import into another database.
pub fn import_project(db: Connection, dir: String, ctx: Context) -> Result(ImportSummary, Failure) {
  let read = fn(path) { glust_fs.read_text(glust_fs.join(dir, path)) }
  use manifest_text <- then(case glust_fs.kind(dir), read("manifest.json") {
    glust_fs.Directory, Ok(text) -> Ok(text)
    glust_fs.Directory, Error(_) -> Error(Refused(dir <> " has no manifest.json; is it a Nabokov export?"))
    _, _ -> Error(Refused("no folder at " <> dir))
  })
  use manifest <- then(
    json_bridge.parse(manifest_text) |> result.map_error(fn(m) { Refused("manifest.json is not JSON: " <> m) }),
  )
  use checked <- then(
    export.check_manifest(manifest, fn(path) {
      case read(path) {
        Ok(text) -> Ok(export.Entry(path, export.records_in(path, text), glust_hash.sha256_text(text)))
        Error(_) -> Error(Nil)
      }
    })
    |> result.map_error(Refused),
  )
  use projects <- then(store.list_projects(db) |> storage)
  use _ <- then(case list.find(projects, fn(p) { p.id == checked.project_id || p.name == checked.project }) {
    Ok(p) if p.id == checked.project_id ->
      Error(Refused("this database already has the project " <> p.name <> " from this export; import into another database"))
    Ok(p) -> Error(Refused("a project named " <> p.name <> " already exists in this database"))
    Error(Nil) -> Ok(Nil)
  })
  use artifacts <- then(list.try_map(checked.artifacts, fn(path) { import_artifact(path, read) }))
  use records <- then(
    list.try_map(export.record_files(), fn(file) {
      case list.any(checked.entries, fn(e) { e.path == file }), read(file) {
        True, Ok(text) -> {
          let lines = list.filter(string.split(text, "\n"), fn(line) { line != "" })
          use lines <- then(list.try_map(lines, fn(line) { with_derived_columns(file, line) }))
          Ok(store.ImportFile(file, "[" <> string.join(lines, ",") <> "]"))
        }
        True, Error(_) -> Error(Refused(file <> " cannot be read"))
        False, _ -> Ok(store.ImportFile(file, "[]"))
      }
    }),
  )
  let slug = case checked.project_slug {
    Some(slug) -> slug
    // An older export names no short name: make one from the name, or from
    // the id when the name has no letter or digit to make it from.
    None -> result.unwrap(project_event.slug_of(checked.project), "project-" <> string.slice(checked.project_id, 0, 8))
  }
  use _ <- then(case list.find(projects, fn(p) { p.slug == slug || p.name == slug || p.slug == checked.project }) {
    Ok(p) -> Error(Refused("the short name " <> slug <> " is taken in this database by the project " <> p.name))
    Error(Nil) -> Ok(Nil)
  })
  let project =
    store.Project(checked.project_id, checked.project, option.unwrap(checked.project_created_at, ctx.now), slug)
  use _ <- then(
    // An older export does not say how far the subscriptions were compared;
    // comparing again from the start finds only pairs that are not known.
    store.import_project(db, project, option.unwrap(checked.compared_through, 0), [
      store.ImportFile("artifacts", json.to_string(json.JArray(artifacts))),
      ..records
    ])
    |> result.map_error(fn(m) { Refused("the export could not be imported, so nothing was written: " <> m) }),
  )
  Ok(ImportSummary(project, list.length(artifacts), checked.entries))
}

/// Add what the database keeps beside a record but the export leaves out
/// because it follows from the record: folded names for entity search, and
/// the bounds of a fuzzy date for period filters.
fn with_derived_columns(file: String, line: String) -> Result(String, Failure) {
  case file {
    "entities.jsonl" | "relationships.jsonl" | "statements.jsonl" -> {
      use record <- then(
        json_bridge.parse(line) |> result.map_error(fn(m) { Refused(file <> " has a line that is not JSON: " <> m) }),
      )
      case record {
        json.JObject(fields) -> {
          use fields <- then(case file {
            "entities.jsonl" -> Ok(folded_names(fields))
            _ -> period_bounds(file, fields) |> result.map(fn(added) { list.append(fields, added) })
          })
          Ok(json.to_string(json.JObject(fields)))
        }
        _ -> Error(Refused(file <> " has a line that is not a JSON object"))
      }
    }
    _ -> Ok(line)
  }
}

fn folded_names(fields: List(#(String, json.Json))) -> List(#(String, json.Json)) {
  let name = case list.key_find(fields, "name") {
    Ok(json.JString(name)) -> name
    _ -> ""
  }
  let fold_value = fn(names) {
    list.map(names, fn(n) {
      case n {
        json.JObject(f) ->
          case list.key_find(f, "value") {
            Ok(json.JString(value)) -> json.JObject(list.append(f, [#("folded", json.JString(entity.fold(value)))]))
            _ -> n
          }
        _ -> n
      }
    })
  }
  let fields =
    list.map(fields, fn(f) {
      case f {
        #("names", json.JArray(names)) -> #("names", json.JArray(fold_value(names)))
        _ -> f
      }
    })
  list.append(fields, [#("folded", json.JString(entity.fold(name)))])
}

fn period_bounds(file: String, fields: List(#(String, json.Json))) -> Result(List(#(String, json.Json)), Failure) {
  let bound = fn(key, start) {
    case list.key_find(fields, key) {
      Ok(json.JString(code)) ->
        case dates.parse(code) {
          Ok(d) -> {
            let #(low, high) = dates.bounds(d)
            Ok(json.JString(case start {
              True -> low
              False -> high
            }))
          }
          Error(m) -> Error(Refused(file <> ": " <> key <> " " <> code <> " is not a date: " <> m))
        }
      _ -> Ok(json.JNull)
    }
  }
  use low <- then(bound("valid_from", True))
  use high <- then(bound("valid_to", False))
  Ok([#("valid_from_low", low), #("valid_to_high", high)])
}

/// One artifact file as its front matter with the text under "content".
fn import_artifact(path: String, read: fn(String) -> Result(String, glust_fs.FsError)) -> Result(json.Json, Failure) {
  use text <- then(read(path) |> result.map_error(fn(_) { Refused(path <> " cannot be read") }))
  use #(raw, body) <- then(export.split_artifact(path, text) |> result.map_error(Refused))
  use fields <- then(
    list.try_map(raw, fn(field) {
      case json_bridge.parse(field.1) {
        Ok(value) -> Ok(#(field.0, value))
        Error(m) -> Error(Refused(path <> ": the value of " <> field.0 <> " is not JSON: " <> m))
      }
    }),
  )
  use hash <- then(case list.key_find(fields, "content_hash") {
    Ok(json.JString(hash)) -> Ok(hash)
    _ -> Error(Refused(path <> " has no content_hash"))
  })
  use content <- then(export.artifact_content(path, body, hash, glust_hash.sha256_text) |> result.map_error(Refused))
  Ok(json.JObject(list.append(fields, [#("content", json.JString(content))])))
}

fn write_entry(root: String, path: String, text: String, records: Int) -> Result(export.Entry, Failure) {
  use _ <- then(written(glust_fs.write_text(glust_fs.join(root, path), text)))
  Ok(export.Entry(path, records, glust_hash.sha256_text(text)))
}

fn written(outcome: Result(Nil, glust_fs.FsError)) -> Result(Nil, Failure) {
  case outcome {
    Ok(Nil) -> Ok(Nil)
    Error(glust_fs.PermissionDenied(path)) -> Error(Refused("cannot write " <> path <> ": permission denied"))
    Error(glust_fs.NotFound(path)) -> Error(Refused("cannot write " <> path <> ": its folder does not exist"))
    Error(glust_fs.AlreadyExists(path)) -> Error(Refused(path <> " already exists"))
    Error(glust_fs.Other(path, message)) -> Error(Refused("cannot write " <> path <> ": " <> message))
    Error(glust_fs.NotText(path)) -> Error(Refused("cannot write " <> path))
  }
}

// Event replay (FR-EVT-005) --------------------------------------------------

/// Rebuild artifacts and links from the event log and compare them with the
/// stored rows. The finding lists the first differences.
pub fn replay_check(db: Connection) -> store.Finding {
  let check = "replay matches stored state"
  case store.replay_inputs(db) {
    Error(message) -> store.Fault(check, message)
    Ok(#(rows, artifacts, links)) -> {
      let parsed =
        list.try_map(rows, fn(row) {
          case json_bridge.parse(row.3) {
            Ok(payload) -> Ok(replay.Logged(row.0, row.1, row.2, payload))
            Error(message) -> Error("event " <> int.to_string(row.0) <> " has a payload that is not JSON: " <> message)
          }
        })
      case parsed {
        Error(message) -> store.Fault(check, message)
        Ok(events) ->
          case stored_codex(db), stored_material(db) {
            Error(message), _ | _, Error(message) -> store.Fault(check, message)
            Ok(stored), Ok(kept) -> {
          let state = replay.run(events)
          let codex = replay.codex(events)
          let material = replay.material(events)
          case
            list.flatten([
              replay.compare(state, list.map(artifacts, fn(a) { #(a.id, artifact.snapshot(a)) }), links),
              replay.compare_material(material, kept),
              replay.compare_codex(codex, stored),
            ])
          {
            [] ->
              store.Passed(
                check
                <> " ("
                <> int.to_string(state.applied + material.applied + codex.applied)
                <> " events rebuilt "
                <> int.to_string(list.length(artifacts))
                <> " artifacts, "
                <> int.to_string(list.length(links))
                <> " links, "
                <> int.to_string(list.length(kept.sources))
                <> " sources, "
                <> int.to_string(list.length(kept.spans))
                <> " spans, "
                <> int.to_string(list.length(kept.compositions))
                <> " compositions, "
                <> int.to_string(list.length(stored.entities))
                <> " entities, "
                <> int.to_string(list.length(stored.relationships))
                <> " relationships, "
                <> int.to_string(list.length(stored.statements))
                <> " statements, "
                <> int.to_string(list.length(stored.author_items))
                <> " author items, "
                <> int.to_string(list.length(stored.proposals))
                <> " proposals, "
                <> int.to_string(list.length(stored.policies))
                <> " policies, "
                <> int.to_string(list.length(stored.runs))
                <> " runs, "
                <> int.to_string(list.length(stored.plans))
                <> " plans, "
                <> int.to_string(list.length(stored.feedback))
                <> " pieces of feedback, "
                <> int.to_string(list.length(stored.candidates))
                <> " candidates, "
                <> int.to_string(list.length(stored.opportunities))
                <> " opportunities, "
                <> int.to_string(list.length(stored.subscriptions))
                <> " subscriptions and "
                <> int.to_string(list.length(stored.inferences))
                <> " inferences)",
              )
            differences ->
              store.Fault(
                check,
                int.to_string(list.length(differences))
                <> " differences: "
                <> string.join(list.take(differences, 3), "; ")
                <> case list.length(differences) > 3 {
                  True -> "; ..."
                  False -> ""
                },
              )
          }
            }
          }
      }
    }
  }
}

/// Every entity, relationship and statement in every project, as the
/// snapshots their events carry, for the replay check.
fn stored_codex(db: Connection) -> Result(replay.StoredCodex, String) {
  use projects <- result_try(store.list_projects(db))
  use parts <- result_try(
    list.try_map(projects, fn(p) {
      use entities <- result_try(store.list_entities(db, p.id, ""))
      use relationships <- result_try(
        store.list_relationships(db, p.id, store.RelationshipFilter(None, None, True, None, True)),
      )
      use statements <- result_try(
        store.list_statements(db, p.id, store.StatementFilter(None, None, True, None, None, True)),
      )
      use items <- result_try(store.list_author_items(db, p.id, None, True))
      use proposals <- result_try(store.list_proposals(db, p.id, None))
      use policies <- result_try(store.list_policies(db, p.id))
      use runs <- result_try(store.list_runs(db, p.id, ""))
      use plans <- result_try(store.list_plans(db, p.id, ""))
      use given <- result_try(store.list_feedback(db, p.id, "", ""))
      use found <- result_try(store.list_candidates(db, p.id, "", ""))
      use chances <- result_try(store.list_opportunities(db, p.id, "", ""))
      use watching <- result_try(store.list_subscriptions(db, p.id, "", ""))
      use guesses <- result_try(store.list_inferences(db, p.id, ""))
      Ok(#(
        list.map(entities, fn(e) { #(e.id, entity.snapshot(e)) }),
        list.map(relationships, fn(r) { #(r.id, relationship.snapshot(r)) }),
        list.map(statements, fn(s) { #(s.id, statement.snapshot(s)) }),
        list.map(items, fn(i) { #(i.id, author.snapshot(i)) }),
        list.map(proposals, fn(x) { #(x.id, proposal.snapshot(x)) }),
        list.map(policies, fn(x) { #(x.id, autonomy.snapshot(x)) }),
        list.map(runs, fn(x) { #(x.id, execution.snapshot(x)) }),
        list.map(plans, fn(x) { #(x.id, plan.snapshot(x)) }),
        list.map(given, fn(x) { #(x.id, feedback.snapshot(x)) }),
        list.map(found, fn(x) { #(x.id, candidate.snapshot(x)) }),
        list.map(chances, fn(x) { #(x.id, opportunity.snapshot(x)) }),
        // Rust gives tuples Debug and PartialEq only up to 12 fields (G0.103).
        #(
          list.map(watching, fn(x) { #(x.id, subscription.snapshot(x)) }),
          list.map(guesses, fn(x) { #(x.id, inference.snapshot(x)) }),
        ),
      ))
    }),
  )
  Ok(replay.StoredCodex(
    entities: list.flat_map(parts, fn(p) { p.0 }),
    relationships: list.flat_map(parts, fn(p) { p.1 }),
    statements: list.flat_map(parts, fn(p) { p.2 }),
    author_items: list.flat_map(parts, fn(p) { p.3 }),
    proposals: list.flat_map(parts, fn(p) { p.4 }),
    policies: list.flat_map(parts, fn(p) { p.5 }),
    runs: list.flat_map(parts, fn(p) { p.6 }),
    plans: list.flat_map(parts, fn(p) { p.7 }),
    feedback: list.flat_map(parts, fn(p) { p.8 }),
    candidates: list.flat_map(parts, fn(p) { p.9 }),
    opportunities: list.flat_map(parts, fn(p) { p.10 }),
    subscriptions: list.flat_map(parts, fn(p) { { p.11 }.0 }),
    inferences: list.flat_map(parts, fn(p) { { p.11 }.1 }),
  ))
}

/// Every source, imported conversation, span and composition, as the
/// snapshots their events carry, for the replay check.
fn stored_material(db: Connection) -> Result(replay.StoredMaterial, String) {
  use projects <- result_try(store.list_projects(db))
  use parts <- result_try(
    list.try_map(projects, fn(p) {
      use sources <- result_try(store.list_sources(db, p.id))
      use compositions <- result_try(store.list_compositions(db, p.id))
      Ok(#(
        list.map(sources, fn(s) { #(s.id, source.snapshot(s)) }),
        list.map(compositions, fn(c) { #(c.id, composition.snapshot(c)) }),
      ))
    }),
  )
  use ids <- result_try(store.conversation_ids(db))
  use conversations <- result_try(
    list.try_map(ids, fn(id) {
      use #(external_id, format, hash, messages) <- result_try(store.conversation_of(db, id))
      Ok(#(
        id,
        json.JObject([
          #("external_id", option_text(external_id)),
          #("format", json.JString(format)),
          #("content_hash", json.JString(hash)),
          #(
            "messages",
            json.JArray(
              list.map(messages, fn(m) {
                json.JObject([
                  #("position", json.JInt(m.position)),
                  #("speaker", option_text(m.speaker)),
                  #("sent_at", option_text(m.sent_at)),
                  #("text", json.JString(m.text)),
                ])
              }),
            ),
          ),
        ]),
      ))
    }),
  )
  use spans <- result_try(store.all_spans(db))
  Ok(replay.StoredMaterial(
    sources: list.flat_map(parts, fn(p) { p.0 }),
    conversations: conversations,
    spans: list.map(spans, fn(s) { #(s.id, span.snapshot(s)) }),
    compositions: list.flat_map(parts, fn(p) { p.1 }),
  ))
}

fn option_text(value: Option(String)) -> json.Json {
  case value {
    Some(v) -> json.JString(v)
    None -> json.JNull
  }
}

fn result_try(r: Result(a, String), next: fn(a) -> Result(b, String)) -> Result(b, String) {
  case r {
    Ok(v) -> next(v)
    Error(e) -> Error(e)
  }
}

// Entities (FR-ENT-001 to FR-ENT-004) -----------------------------------------

/// What the command line or MCP gives to make an entity: codes as typed.
pub type EntityAsk {
  EntityAsk(
    kind: String,
    name: String,
    reality: String,
    names: List(entity.Name),
    notes: String,
    based_on: Option(String),
  )
}

pub fn create_entity(db: Connection, project: Project, ask: EntityAsk, ctx: Context) -> Result(Entity, Failure) {
  use kind <- then(entity.parse_kind(ask.kind) |> usage_error)
  use reality <- then(entity.parse_reality(ask.reality) |> usage_error)
  use base <- then(case ask.based_on {
    None -> Ok(None)
    Some(reference) -> find_entity(db, project, reference) |> some_entity
  })
  let draft = entity.Draft(kind, ask.name, reality, ask.names, ask.notes, base)
  make_entity(db, project, draft, ctx, fn(_) { [] })
}

fn make_entity(
  db: Connection,
  project: Project,
  draft: entity.Draft,
  ctx: Context,
  mentions: fn(Entity) -> List(store.Mention),
) -> Result(Entity, Failure) {
  let id = ports.new_id()
  let event_id = ports.new_id()
  // The core's refusals (an empty name, a real entity based on another)
  // come back from the build closure as plain messages.
  case entity.create(ctx, project.id, 1, draft, id, event_id) {
    Error(message) -> Error(Usage(message))
    Ok(_) ->
      case
        store.create_entity(
          db,
          project.id,
          fn(number) { entity.create(ctx, project.id, number, draft, id, event_id) },
          mentions,
        )
      {
        Ok(made) -> Ok(made)
        Error(message) -> Error(Storage(message))
      }
  }
}

fn usage_error(outcome: Result(a, String)) -> Result(a, Failure) {
  case outcome {
    Ok(value) -> Ok(value)
    Error(message) -> Error(Usage(message))
  }
}

fn some_entity(outcome: Result(Entity, Failure)) -> Result(Option(Entity), Failure) {
  case outcome {
    Ok(e) -> Ok(Some(e))
    Error(f) -> Error(f)
  }
}

/// Find an entity by `CHR-000042`, `42` or its id.
pub fn find_entity(db: Connection, project: Project, reference: String) -> Result(Entity, Failure) {
  case entity.parse_reference(reference) {
    Error(message) -> Error(Usage(message))
    Ok(r) ->
      case store.get_entity(db, project.id, r) {
        Ok(found) ->
          case entity.check_prefix(reference, found) {
            Ok(Nil) -> Ok(found)
            Error(message) -> Error(Refused(message))
          }
        Error(message) -> Error(Refused(message))
      }
  }
}

/// Entities by number; of one kind when `kind` is not "".
pub fn list_entities(db: Connection, project: Project, kind: String) -> Result(List(Entity), Failure) {
  use _ <- then(case kind {
    "" -> Ok(entity.Person)
    k -> entity.parse_kind(k) |> usage_error
  })
  case store.list_entities(db, project.id, kind) {
    Ok(all) -> Ok(all)
    Error(message) -> Error(Storage(message))
  }
}

/// Entities whose name, alias, historical name or external id holds the
/// words, ignoring case and spacing (FR-ENT-003). Each comes with the name
/// that matched.
pub fn search_entities(db: Connection, project: Project, words: String) -> Result(List(#(Entity, String)), Failure) {
  case entity.fold(words) {
    "" -> Error(Usage("say what to look for"))
    folded ->
      case store.search_entities(db, project.id, folded) {
        Ok(found) -> Ok(found)
        Error(message) -> Error(Storage(message))
      }
  }
}

pub fn change_entity_names(
  db: Connection,
  project: Project,
  reference: String,
  add: List(entity.Name),
  remove: List(String),
  ctx: Context,
) -> Result(Entity, Failure) {
  use e <- then(find_entity(db, project, reference))
  use #(changed, evt) <- then(entity.change_names(ctx, e, add, remove, ports.new_id()) |> refused)
  case store.save_entity_names(db, changed, evt) {
    Ok(_) -> Ok(changed)
    Error(message) -> Error(Storage(message))
  }
}

/// The artifact mentions the entity, attached by whoever acts: `via` is
/// their actor code (author, or agent:NAME).
pub fn mention_entity(
  db: Connection,
  project: Project,
  reference: String,
  artifact_ref: String,
  ctx: Context,
) -> Result(#(Entity, Artifact), Failure) {
  use e <- then(find_entity(db, project, reference))
  use a <- then(find(db, project, artifact_ref))
  use already <- then(entities_of(db, project, a))
  case list.any(already, fn(other) { other.id == e.id }) {
    True -> Error(Refused(artifact.alias(a) <> " already mentions " <> entity.alias(e)))
    False -> {
      let via = kinds.actor_code(ctx.actor)
      let m = store.Mention(a.id, via, ctx.now, entity.mention(ctx, e, a.id, via, ports.new_id()))
      case store.add_mentions(db, e, [m]) {
        Ok(_) -> Ok(#(e, a))
        Error(message) -> Error(Storage(message))
      }
    }
  }
}

pub fn unmention_entity(
  db: Connection,
  project: Project,
  reference: String,
  artifact_ref: String,
  ctx: Context,
) -> Result(#(Entity, Artifact), Failure) {
  use e <- then(find_entity(db, project, reference))
  use a <- then(find(db, project, artifact_ref))
  case store.remove_mention(db, e, a.id, entity.unmention(ctx, e, a.id, ports.new_id())) {
    Ok(_) -> Ok(#(e, a))
    Error(message) -> Error(Refused(message))
  }
}

/// The artifacts that mention an entity, with how each was attached.
pub fn mentions_of(db: Connection, project: Project, e: Entity) -> Result(List(#(Artifact, String)), Failure) {
  case store.mentions_of(db, project.id, e.id) {
    Ok(found) -> Ok(found)
    Error(message) -> Error(Storage(message))
  }
}

pub fn entities_of(db: Connection, project: Project, a: Artifact) -> Result(List(Entity), Failure) {
  case store.entities_of(db, project.id, a.id) {
    Ok(found) -> Ok(found)
    Error(message) -> Error(Storage(message))
  }
}

/// What to do when a tag is promoted.
pub type Promotion {
  /// Make a new entity named after the tag value. The kind comes from the
  /// facet unless given; a character is fictional unless said otherwise,
  /// any other kind needs `reality`.
  NewEntity(kind: Option(String), reality: Option(String))
  /// Attach the tagged artifacts to an entity that already exists.
  IntoEntity(reference: String)
}

/// Promote a tag such as `character:Ilse` to an entity (FR-ENT-004): every
/// artifact with the tag is attached to the entity, in the same transaction
/// as the entity itself. The tags stay, so nothing that finds artifacts by
/// tag changes. Returns the entity and how many artifacts were attached.
pub fn promote_tag(
  db: Connection,
  project: Project,
  tag_input: String,
  how: Promotion,
  ctx: Context,
) -> Result(#(Entity, Int), Failure) {
  use tag <- then(artifact.parse_tag(tag_input) |> usage_error)
  let code = artifact.tag_code(tag)
  use tagged <- then(case store.with_tag(db, project.id, code) {
    Ok([]) -> Error(Refused("no artifact has the tag " <> code))
    Ok(found) -> Ok(found)
    Error(message) -> Error(Storage(message))
  })
  let via = "tag:" <> code
  let mention = fn(e: Entity, a: Artifact) {
    store.Mention(a.id, via, ctx.now, entity.mention(ctx, e, a.id, via, ports.new_id()))
  }
  case how {
    IntoEntity(reference) -> {
      use e <- then(find_entity(db, project, reference))
      use held <- then(mentions_of(db, project, e))
      let held_ids = list.map(held, fn(pair) { pair.0.id })
      case list.filter(tagged, fn(a) { !list.contains(held_ids, a.id) }) {
        [] -> Error(Refused("every artifact with the tag " <> code <> " already mentions " <> entity.alias(e)))
        new ->
          case store.add_mentions(db, e, list.map(new, fn(a) { mention(e, a) })) {
            Ok(_) -> Ok(#(e, list.length(new)))
            Error(message) -> Error(Storage(message))
          }
      }
    }
    NewEntity(kind, reality) -> {
      use kind <- then(case kind {
        Some(k) -> entity.parse_kind(k) |> usage_error
        None ->
          case entity.kind_of_facet(tag.facet) {
            Ok(k) -> Ok(k)
            Error(Nil) -> Error(Usage("the facet " <> tag.facet <> " does not say what kind of entity this is; give --kind"))
          }
      })
      use reality <- then(case reality, kind {
        Some(r), _ -> entity.parse_reality(r) |> usage_error
        None, entity.Character -> Ok(entity.Fictional)
        None, _ -> Error(Usage("say whether " <> tag.value <> " is real or fictional: give --reality"))
      })
      let name = entity.name_of_tag_value(tag.value)
      // Keep the tag value as an alias when it reads differently, so a
      // search for it still finds the entity.
      let names = case entity.fold(name) == entity.fold(tag.value) {
        True -> []
        False -> [entity.Name(entity.Alias, tag.value)]
      }
      use same <- then(search_entities(db, project, name))
      use _ <- then(case list.find(same, fn(pair) { entity.fold(pair.1) == entity.fold(name) }) {
        Ok(#(e, _)) ->
          Error(Refused(
            entity.alias(e) <> " is already called " <> name <> "; to attach the tagged artifacts to it, give --into "
            <> entity.alias(e),
          ))
        Error(Nil) -> Ok(Nil)
      })
      let draft = entity.Draft(kind, name, reality, names, "", None)
      use made <- then(make_entity(db, project, draft, ctx, fn(e) { list.map(tagged, fn(a) { mention(e, a) }) }))
      Ok(#(made, list.length(tagged)))
    }
  }
}

/// An entity with the artifacts that mention it, as one JSON object: the
/// entity's fields, then `mentions` by artifact number. The command line
/// (`entity get --json`) and MCP show the same object.
pub fn entity_view(db: Connection, project: Project, e: Entity) -> Result(json.Json, Failure) {
  use mentions <- then(mentions_of(db, project, e))
  let assert json.JObject(fields) = entity.snapshot(e)
  let listed =
    list.map(mentions, fn(pair) {
      let #(a, via) = pair
      json.JObject([
        #("artifact_id", json.JString(a.id)),
        #("alias", json.JString(artifact.alias(a))),
        #("title", json.JString(a.title)),
        #("via", json.JString(via)),
      ])
    })
  Ok(json.JObject(list.append(fields, [#("mentions", json.JArray(listed))])))
}

/// One line for an entity: alias, kind, reality and name.
pub fn entity_line(e: Entity) -> String {
  entity.alias(e) <> "  " <> entity.kind_code(e.kind) <> "  " <> entity.reality_code(e.reality) <> "  " <> e.name
}

// Relationships between entities (N8.2; FR-ENT-005, FR-ENT-006) ---------------

/// What the command line, MCP or a YAML file gives: references and codes
/// as typed. Empty text means "not given".
pub type RelationshipAsk {
  RelationshipAsk(
    subject: String,
    predicate: String,
    object: String,
    /// "", one_way or mutual.
    direction: String,
    context: String,
    valid_from: String,
    valid_to: String,
    /// "" means real when both entities are real, else fictional.
    world: String,
    /// "" means unverified.
    status: String,
    /// Artifact references (NOT-000184) or source references (SRC-000032).
    evidence: List(String),
    /// "" or a whole percent.
    confidence: String,
    supersedes: String,
  )
}

pub fn empty_relationship_ask() -> RelationshipAsk {
  RelationshipAsk("", "", "", "", "", "", "", "", "", [], "", "")
}

/// Turn an ask into a draft the core can check, resolving every reference.
fn relationship_draft(db: Connection, project: Project, ask: RelationshipAsk) -> Result(relationship.Draft, Failure) {
  use subject <- then(required_ref(ask.subject, "a subject") |> then(fn(r) { find_entity(db, project, r) }))
  use object <- then(required_ref(ask.object, "an object") |> then(fn(r) { find_entity(db, project, r) }))
  use direction <- then(case ask.direction {
    "" -> Ok(relationship.OneWay)
    d -> relationship.parse_direction(d) |> usage_error
  })
  use #(w, believer) <- then(case string.trim(ask.world) {
    "" ->
      case subject.reality, object.reality {
        entity.Real, entity.Real -> Ok(#(world.RealWorld, None))
        _, _ -> Ok(#(world.Fiction, None))
      }
    typed ->
      case world.parse(typed) {
        Error(message) -> Error(Usage(message))
        Ok(world.Plain(w)) -> Ok(#(w, None))
        Ok(world.BeliefOfReference(holder)) ->
          find_entity(db, project, holder) |> then(fn(h) { Ok(#(world.BeliefOf(h.id), Some(h))) })
      }
  })
  use status <- then(case ask.status {
    "" -> Ok(kinds.Unverified)
    code -> kinds.parse_epistemic(code) |> usage_error
  })
  use from <- then(optional_date(ask.valid_from, "valid from"))
  use to <- then(optional_date(ask.valid_to, "valid to"))
  use evidence <- then(list.try_map(ask.evidence, fn(r) { find_evidence(db, project, r) }))
  use confidence <- then(parse_confidence(ask.confidence))
  Ok(relationship.Draft(
    subject: subject,
    predicate: ask.predicate,
    object: object,
    direction: direction,
    context: ask.context,
    valid_from: from,
    valid_to: to,
    world: w,
    believer: believer,
    status: status,
    evidence: evidence,
    confidence: confidence,
  ))
}

fn required_ref(value: String, what: String) -> Result(String, Failure) {
  case string.trim(value) {
    "" -> Error(Usage("a relationship needs " <> what))
    v -> Ok(v)
  }
}

fn optional_date(value: String, what: String) -> Result(Option(dates.FuzzyDate), Failure) {
  case string.trim(value) {
    "" -> Ok(None)
    v ->
      case dates.parse(v) {
        Ok(d) -> Ok(Some(d))
        Error(message) -> Error(Usage(what <> ": " <> message))
      }
  }
}

pub fn parse_confidence(value: String) -> Result(Option(Int), Failure) {
  let v = string.trim(value)
  let digits = case string.ends_with(v, "%") {
    True -> string.trim(string.drop_end(v, 1))
    False -> v
  }
  case v, int.parse(digits) {
    "", _ -> Ok(None)
    _, Ok(n) if n >= 0 && n <= 100 -> Ok(Some(n))
    _, _ -> Error(Usage("confidence is a whole percent from 0 to 100: " <> value))
  }
}

/// Evidence is a source when it says SRC, else an artifact. A machine id is
/// looked up as an artifact first, then as a source.
pub fn find_evidence(db: Connection, project: Project, reference: String) -> Result(relationship.Evidence, Failure) {
  let r = string.trim(reference)
  case string.starts_with(string.uppercase(r), source.prefix <> "-"), ids.is_uuid(r) {
    True, _ -> find_source(db, project, r) |> then(fn(s) { Ok(relationship.Evidence(relationship.SourceEvidence, s.id)) })
    False, False -> find(db, project, r) |> then(fn(a) { Ok(relationship.Evidence(relationship.ArtifactEvidence, a.id)) })
    False, True ->
      case find(db, project, r) {
        Ok(a) -> Ok(relationship.Evidence(relationship.ArtifactEvidence, a.id))
        Error(_) ->
          find_source(db, project, r) |> then(fn(s) { Ok(relationship.Evidence(relationship.SourceEvidence, s.id)) })
      }
  }
}

pub fn record_relationship(
  db: Connection,
  project: Project,
  ask: RelationshipAsk,
  ctx: Context,
) -> Result(Relationship, Failure) {
  use draft <- then(relationship_draft(db, project, ask))
  use old <- then(case string.trim(ask.supersedes) {
    "" -> Ok(None)
    r -> find_relationship(db, project, r) |> then(fn(found) { Ok(Some(found)) })
  })
  let id = ports.new_id()
  let event_id = ports.new_id()
  let supersede_event = ports.new_id()
  // Check everything with a placeholder number, so that a refusal is a
  // usage error and not a failed transaction.
  use trial <- then(relationship.create(ctx, project.id, 1, draft, id, event_id) |> usage_error)
  use _ <- then(case old {
    Some(o) -> relationship.supersede(ctx, o, trial.0, supersede_event) |> refused
    None -> Ok(#(trial.0, trial.1))
  })
  let outcome =
    store.create_relationship(
      db,
      project.id,
      fn(number) { relationship.create(ctx, project.id, number, draft, id, event_id) },
      fn(made) {
        case old {
          None -> Ok([])
          Some(o) ->
            case relationship.supersede(ctx, o, made, supersede_event) {
              Ok(pair) -> Ok([pair])
              Error(message) -> Error(message)
            }
        }
      },
    )
  case outcome {
    Ok(made) -> Ok(made)
    Error(message) -> Error(Storage(message))
  }
}

/// Find a relationship by `REL-000001`, `1` or its id.
pub fn find_relationship(db: Connection, project: Project, reference: String) -> Result(Relationship, Failure) {
  case relationship.parse_reference(reference) {
    Error(message) -> Error(Usage(message))
    Ok(r) ->
      case store.get_relationship(db, project.id, r) {
        Ok(found) -> Ok(found)
        Error(message) -> Error(Refused(message))
      }
  }
}

/// What a `relation change` asks for. Empty text means "leave as is";
/// `clear_*` empties an optional field.
pub type RelationshipChange {
  RelationshipChange(
    status: String,
    context: Option(String),
    valid_from: String,
    clear_valid_from: Bool,
    valid_to: String,
    clear_valid_to: Bool,
    confidence: String,
    clear_confidence: Bool,
    direction: String,
    add_evidence: List(String),
    remove_evidence: List(String),
  )
}

pub fn change_relationship(
  db: Connection,
  project: Project,
  reference: String,
  ask: RelationshipChange,
  ctx: Context,
) -> Result(Relationship, Failure) {
  use r <- then(find_relationship(db, project, reference))
  use status <- then(case ask.status {
    "" -> Ok([])
    code -> kinds.parse_epistemic(code) |> usage_error |> then(fn(s) { Ok([relationship.SetStatus(s)]) })
  })
  use from <- then(date_change(ask.valid_from, ask.clear_valid_from, "valid from", relationship.SetValidFrom))
  use to <- then(date_change(ask.valid_to, ask.clear_valid_to, "valid to", relationship.SetValidTo))
  use confidence <- then(case ask.clear_confidence, ask.confidence {
    True, "" -> Ok([relationship.SetConfidence(None)])
    True, _ -> Error(Usage("give --confidence or --no-confidence, not both"))
    False, "" -> Ok([])
    False, c -> parse_confidence(c) |> then(fn(n) { Ok([relationship.SetConfidence(n)]) })
  })
  use direction <- then(case ask.direction {
    "" -> Ok([])
    d -> relationship.parse_direction(d) |> usage_error |> then(fn(d) { Ok([relationship.SetDirection(d)]) })
  })
  use added <- then(
    list.try_map(ask.add_evidence, fn(e) { find_evidence(db, project, e) |> then(fn(e) { Ok(relationship.AddEvidence(e)) }) }),
  )
  use removed <- then(
    list.try_map(ask.remove_evidence, fn(e) {
      find_evidence(db, project, e) |> then(fn(e) { Ok(relationship.RemoveEvidence(e)) })
    }),
  )
  let context = case ask.context {
    Some(t) -> [relationship.SetContext(t)]
    None -> []
  }
  // Removals first, as for statements.
  let changes = list.flatten([removed, status, context, from, to, confidence, direction, added])
  use _ <- then(case changes {
    [] -> Error(Usage("say what to change (see nabokov help)"))
    _ -> Ok(Nil)
  })
  use #(changed, evt) <- then(relationship.change(ctx, r, changes, ports.new_id()) |> refused)
  case store.save_relationship(db, changed, evt) {
    Ok(_) -> Ok(changed)
    Error(message) -> Error(Storage(message))
  }
}

fn date_change(
  value: String,
  clear: Bool,
  what: String,
  make: fn(Option(dates.FuzzyDate)) -> relationship.Change,
) -> Result(List(relationship.Change), Failure) {
  case clear, string.trim(value) {
    True, "" -> Ok([make(None)])
    True, _ -> Error(Usage("give a " <> what <> " date or clear it, not both"))
    False, "" -> Ok([])
    False, v -> optional_date(v, what) |> then(fn(d) { Ok([make(d)]) })
  }
}

/// Which relationships to list. Empty text means "any".
pub type RelationshipQuery {
  RelationshipQuery(entity: String, world: String, at: String, superseded: Bool, with_possible: Bool)
}

pub fn list_relationships(
  db: Connection,
  project: Project,
  q: RelationshipQuery,
) -> Result(List(Relationship), Failure) {
  use entity_id <- then(case string.trim(q.entity) {
    "" -> Ok(None)
    r -> find_entity(db, project, r) |> then(fn(e) { Ok(Some(e.id)) })
  })
  use w <- then(case string.trim(q.world) {
    "" -> Ok(None)
    typed ->
      case world.parse(typed) {
        Error(message) -> Error(Usage(message))
        Ok(world.Plain(w)) -> Ok(Some(world.code(w)))
        Ok(world.BeliefOfReference(holder)) ->
          find_entity(db, project, holder) |> then(fn(h) { Ok(Some(world.code(world.BeliefOf(h.id)))) })
      }
  })
  use at <- then(optional_date(q.at, "at") |> then(fn(d) { Ok(option.map(d, dates.bounds)) }))
  case store.list_relationships(db, project.id, store.RelationshipFilter(entity_id, w, q.with_possible, at, q.superseded)) {
    Ok(found) -> Ok(found)
    Error(message) -> Error(Storage(message))
  }
}

/// Record every relationship in a flat YAML file (spec §14.2). All are
/// checked before any is saved; keys other than the known ones are refused.
pub fn import_relationships_yaml(
  db: Connection,
  project: Project,
  input: String,
  ctx: Context,
) -> Result(List(Relationship), Failure) {
  use records <- then(flatyaml.parse(input) |> usage_error)
  use asks <- then(list.try_map(records, ask_of_record))
  use _ <- then(case asks {
    [] -> Error(Usage("the file has no relationship in it"))
    _ -> Ok(Nil)
  })
  use _ <- then(
    list.try_map(asks, fn(ask) {
      use d <- then(relationship_draft(db, project, ask))
      relationship.create(ctx, project.id, 1, d, "check", "check") |> usage_error
    }),
  )
  list.try_map(asks, fn(ask) { record_relationship(db, project, ask, ctx) })
}

const yaml_keys = [
  "subject", "predicate", "object", "direction", "world", "valid_from", "valid_to", "status", "evidence",
  "confidence", "context", "supersedes",
]

fn ask_of_record(record: flatyaml.Record) -> Result(RelationshipAsk, Failure) {
  case list.find(record, fn(pair) { !list.contains(yaml_keys, pair.0) }) {
    Ok(pair) -> Error(Usage("unknown key " <> pair.0 <> " (known: " <> string.join(yaml_keys, ", ") <> ")"))
    Error(Nil) -> {
      let text = fn(key) {
        case flatyaml.text_of(record, key) {
          Ok(v) -> v
          Error(Nil) -> ""
        }
      }
      case list.find(yaml_keys, fn(k) { k != "evidence" && is_items(record, k) }) {
        Ok(key) -> Error(Usage(key <> " is a single value, not a list"))
        Error(Nil) ->
          Ok(RelationshipAsk(
            subject: text("subject"),
            predicate: text("predicate"),
            object: text("object"),
            direction: text("direction"),
            context: text("context"),
            valid_from: text("valid_from"),
            valid_to: text("valid_to"),
            world: text("world"),
            status: text("status"),
            evidence: flatyaml.items_of(record, "evidence"),
            confidence: text("confidence"),
            supersedes: text("supersedes"),
          ))
      }
    }
  }
}

fn is_items(record: flatyaml.Record, key: String) -> Bool {
  case list.key_find(record, key) {
    Ok(flatyaml.Items(_)) -> True
    _ -> False
  }
}

/// The relationship as flat YAML, in the order of spec §14.2, with
/// readable references. Fields at their defaults are left out, so the
/// spec's example reads back as written.
pub fn relationship_yaml(db: Connection, project: Project, r: Relationship) -> Result(String, Failure) {
  use names <- then(relationship_names(db, project, r))
  let RelationshipNames(subject, object, world_shown, evidence, superseded_by) = names
  let optional = fn(key, value) {
    case value {
      "" -> []
      v -> [#(key, flatyaml.Scalar(v))]
    }
  }
  let record =
    list.flatten([
      [
        #("subject", flatyaml.Scalar(entity.alias(subject))),
        #("predicate", flatyaml.Scalar(r.predicate)),
        #("object", flatyaml.Scalar(entity.alias(object))),
      ],
      case r.direction {
        relationship.Mutual -> [#("direction", flatyaml.Scalar("mutual"))]
        relationship.OneWay -> []
      },
      [#("world", flatyaml.Scalar(world_shown))],
      optional("valid_from", option.map(r.valid_from, dates.to_code) |> option.unwrap("")),
      optional("valid_to", option.map(r.valid_to, dates.to_code) |> option.unwrap("")),
      [#("status", flatyaml.Scalar(kinds.epistemic_code(r.status)))],
      case evidence {
        [] -> []
        _ -> [#("evidence", flatyaml.Items(list.map(evidence, fn(e) { e.1 })))]
      },
      optional("confidence", option.map(r.confidence, int.to_string) |> option.unwrap("")),
      optional("context", r.context),
      optional("superseded_by", superseded_by),
    ])
  Ok(flatyaml.render(record))
}

type RelationshipNames {
  RelationshipNames(
    subject: Entity,
    object: Entity,
    /// The world, with a belief holder by alias.
    world: String,
    /// Each piece of evidence: kind code and alias.
    evidence: List(#(String, String)),
    /// The alias of the replacing relationship, or "".
    superseded_by: String,
  )
}

fn relationship_names(db: Connection, project: Project, r: Relationship) -> Result(RelationshipNames, Failure) {
  use subject <- then(find_entity(db, project, r.subject))
  use object <- then(find_entity(db, project, r.object))
  use world_shown <- then(case r.world {
    world.BeliefOf(id) -> find_entity(db, project, id) |> then(fn(h) { Ok("belief:" <> entity.alias(h)) })
    w -> Ok(world.code(w))
  })
  use evidence <- then(
    list.try_map(r.evidence, fn(e) {
      case e.kind {
        relationship.ArtifactEvidence -> find(db, project, e.id) |> then(fn(a) { Ok(#("artifact", artifact.alias(a))) })
        relationship.SourceEvidence -> find_source(db, project, e.id) |> then(fn(s) { Ok(#("source", source.alias(s))) })
      }
    }),
  )
  use superseded_by <- then(case r.superseded_by {
    None -> Ok("")
    Some(id) -> find_relationship(db, project, id) |> then(fn(n) { Ok(relationship.alias(n)) })
  })
  Ok(RelationshipNames(subject, object, world_shown, evidence, superseded_by))
}

/// The relationship for `--json` and MCP: its stored fields plus readable
/// names for the entities, the world and the evidence.
pub fn relationship_view(db: Connection, project: Project, r: Relationship) -> Result(json.Json, Failure) {
  use names <- then(relationship_names(db, project, r))
  let assert json.JObject(fields) = relationship.snapshot(r)
  let side = fn(e: Entity) {
    json.JObject([
      #("entity_id", json.JString(e.id)),
      #("alias", json.JString(entity.alias(e))),
      #("name", json.JString(e.name)),
    ])
  }
  let evidence =
    list.map(list.zip(r.evidence, names.evidence), fn(pair) {
      json.JObject([
        #("kind", json.JString({ pair.1 }.0)),
        #("id", json.JString({ pair.0 }.id)),
        #("alias", json.JString({ pair.1 }.1)),
      ])
    })
  let replaced = list.map(fields, fn(f) {
    case f.0 {
      "evidence" -> #("evidence", json.JArray(evidence))
      _ -> f
    }
  })
  Ok(json.JObject(
    list.append(replaced, [
      #("subject_entity", side(names.subject)),
      #("object_entity", side(names.object)),
      #("world_shown", json.JString(names.world)),
    ]),
  ))
}

/// One line: alias, subject, predicate, object, world, status and time.
pub fn relationship_line(db: Connection, project: Project, r: Relationship) -> Result(String, Failure) {
  use names <- then(relationship_names(db, project, r))
  let arrow = case r.direction {
    relationship.OneWay -> " " <> r.predicate <> " "
    relationship.Mutual -> " " <> r.predicate <> " (mutual) "
  }
  let period = case r.valid_from, r.valid_to {
    None, None -> ""
    from, to ->
      "  "
      <> option.unwrap(option.map(from, dates.to_code), "")
      <> ".."
      <> option.unwrap(option.map(to, dates.to_code), "")
  }
  let superseded = case names.superseded_by {
    "" -> ""
    by -> "  superseded by " <> by
  }
  Ok(
    relationship.alias(r)
    <> "  "
    <> entity.alias(names.subject)
    <> " "
    <> names.subject.name
    <> arrow
    <> entity.alias(names.object)
    <> " "
    <> names.object.name
    <> "  ["
    <> names.world
    <> ", "
    <> kinds.epistemic_code(r.status)
    <> "]"
    <> period
    <> superseded,
  )
}

// Statements (N8.3; FR-STM-001, FR-STM-002, FR-STM-004) -----------------------

/// What the command line or MCP gives. Empty text means "not given".
pub type StatementAsk {
  StatementAsk(
    subject: String,
    predicate: String,
    /// An entity reference, or "" when `value` is given.
    object: String,
    value: String,
    negated: Bool,
    /// "" means real when every entity is real, else fictional.
    world: String,
    context: String,
    valid_from: String,
    valid_to: String,
    /// "" means unverified.
    status: String,
    supports: List(String),
    contradicts: List(String),
    confidence: String,
    supersedes: String,
    /// How the holder came to it (told, witnessed, inferred, suspects,
    /// could_discover); "" for none. Belief and reader worlds only.
    basis: String,
    /// Who told them, an entity reference; "" for nobody named.
    told_by: String,
  )
}

pub fn empty_statement_ask() -> StatementAsk {
  StatementAsk("", "", "", "", False, "", "", "", "", "", [], [], "", "", "", "")
}

fn resolve_world(
  db: Connection,
  project: Project,
  typed: String,
  all_real: Bool,
) -> Result(#(world.World, Option(Entity)), Failure) {
  case string.trim(typed) {
    "" ->
      case all_real {
        True -> Ok(#(world.RealWorld, None))
        False -> Ok(#(world.Fiction, None))
      }
    typed ->
      case world.parse(typed) {
        Error(message) -> Error(Usage(message))
        Ok(world.Plain(w)) -> Ok(#(w, None))
        Ok(world.BeliefOfReference(holder)) ->
          find_entity(db, project, holder) |> then(fn(h) { Ok(#(world.BeliefOf(h.id), Some(h))) })
      }
  }
}

fn statement_draft(db: Connection, project: Project, ask: StatementAsk) -> Result(statement.Draft, Failure) {
  use subject <- then(case string.trim(ask.subject) {
    "" -> Error(Usage("a statement needs a subject entity"))
    r -> find_entity(db, project, r)
  })
  use object <- then(case string.trim(ask.object), string.trim(ask.value) {
    "", "" -> Error(Usage("a statement needs an object entity or --value TEXT"))
    _, "" -> find_entity(db, project, ask.object) |> then(fn(e) { Ok(statement.DraftEntity(e)) })
    "", v -> Ok(statement.DraftValue(v))
    _, _ -> Error(Usage("give an object entity or --value, not both"))
  })
  let all_real =
    subject.reality == entity.Real
    && case object {
      statement.DraftEntity(e) -> e.reality == entity.Real
      statement.DraftValue(_) -> True
    }
  use #(w, believer) <- then(resolve_world(db, project, ask.world, all_real))
  use status <- then(case ask.status {
    "" -> Ok(kinds.Unverified)
    code -> kinds.parse_epistemic(code) |> usage_error
  })
  use from <- then(optional_date(ask.valid_from, "valid from"))
  use to <- then(optional_date(ask.valid_to, "valid to"))
  use supports <- then(
    list.try_map(ask.supports, fn(r) {
      find_evidence(db, project, r) |> then(fn(e) { Ok(statement.Cited(statement.Supports, e)) })
    }),
  )
  use contradicts <- then(
    list.try_map(ask.contradicts, fn(r) {
      find_evidence(db, project, r) |> then(fn(e) { Ok(statement.Cited(statement.Contradicts, e)) })
    }),
  )
  use confidence <- then(parse_confidence(ask.confidence))
  use basis <- then(case string.trim(ask.basis) {
    "" -> Ok(None)
    code -> statement.parse_basis(code) |> usage_error |> then(fn(b) { Ok(Some(b)) })
  })
  use told_by <- then(case string.trim(ask.told_by), basis {
    "", _ -> Ok(None)
    r, Some(statement.Told) -> find_entity(db, project, r) |> then(fn(e) { Ok(Some(e)) })
    _, _ -> Error(Usage("who told them (--told-by) goes with --basis told"))
  })
  Ok(statement.Draft(
    subject: subject,
    predicate: ask.predicate,
    object: object,
    negated: ask.negated,
    world: w,
    believer: believer,
    basis: basis,
    told_by: told_by,
    context: ask.context,
    valid_from: from,
    valid_to: to,
    status: status,
    evidence: list.append(supports, contradicts),
    confidence: confidence,
  ))
}

pub fn record_statement(db: Connection, project: Project, ask: StatementAsk, ctx: Context) -> Result(Statement, Failure) {
  use draft <- then(statement_draft(db, project, ask))
  use old <- then(case string.trim(ask.supersedes) {
    "" -> Ok(None)
    r -> find_statement(db, project, r) |> then(fn(found) { Ok(Some(found)) })
  })
  let id = ports.new_id()
  let event_id = ports.new_id()
  let supersede_event = ports.new_id()
  use trial <- then(statement.create(ctx, project.id, 1, draft, id, event_id) |> usage_error)
  use _ <- then(case old {
    Some(o) -> statement.supersede(ctx, o, trial.0, supersede_event) |> refused
    None -> Ok(#(trial.0, trial.1))
  })
  let outcome =
    store.create_statement(
      db,
      project.id,
      fn(number) { statement.create(ctx, project.id, number, draft, id, event_id) },
      fn(made) {
        case old {
          None -> Ok([])
          Some(o) ->
            case statement.supersede(ctx, o, made, supersede_event) {
              Ok(pair) -> Ok([pair])
              Error(message) -> Error(message)
            }
        }
      },
    )
  case outcome {
    Ok(made) -> Ok(made)
    Error(message) -> Error(Storage(message))
  }
}

/// Find a statement by `STM-000001`, `1` or its id.
pub fn find_statement(db: Connection, project: Project, reference: String) -> Result(Statement, Failure) {
  case statement.parse_reference(reference) {
    Error(message) -> Error(Usage(message))
    Ok(r) ->
      case store.get_statement(db, project.id, r) {
        Ok(found) -> Ok(found)
        Error(message) -> Error(Refused(message))
      }
  }
}

/// What a `statement change` asks for. Empty text means "leave as is".
pub type StatementChange {
  StatementChange(
    status: String,
    context: Option(String),
    valid_from: String,
    clear_valid_from: Bool,
    valid_to: String,
    clear_valid_to: Bool,
    confidence: String,
    clear_confidence: Bool,
    add_supports: List(String),
    add_contradicts: List(String),
    remove_evidence: List(String),
  )
}

pub fn change_statement(
  db: Connection,
  project: Project,
  reference: String,
  ask: StatementChange,
  ctx: Context,
) -> Result(Statement, Failure) {
  use s <- then(find_statement(db, project, reference))
  use status <- then(case ask.status {
    "" -> Ok([])
    code -> kinds.parse_epistemic(code) |> usage_error |> then(fn(x) { Ok([statement.SetStatus(x)]) })
  })
  use from <- then(statement_date_change(ask.valid_from, ask.clear_valid_from, "valid from", statement.SetValidFrom))
  use to <- then(statement_date_change(ask.valid_to, ask.clear_valid_to, "valid to", statement.SetValidTo))
  use confidence <- then(case ask.clear_confidence, ask.confidence {
    True, "" -> Ok([statement.SetConfidence(None)])
    True, _ -> Error(Usage("give --confidence or --no-confidence, not both"))
    False, "" -> Ok([])
    False, c -> parse_confidence(c) |> then(fn(n) { Ok([statement.SetConfidence(n)]) })
  })
  let cite = fn(refs: List(String), stance) {
    list.try_map(refs, fn(r) {
      find_evidence(db, project, r) |> then(fn(e) { Ok(statement.AddEvidence(statement.Cited(stance, e))) })
    })
  }
  use supports <- then(cite(ask.add_supports, statement.Supports))
  use contradicts <- then(cite(ask.add_contradicts, statement.Contradicts))
  use removed <- then(
    list.try_map(ask.remove_evidence, fn(e) {
      find_evidence(db, project, e) |> then(fn(e) { Ok(statement.RemoveEvidence(e)) })
    }),
  )
  let context = case ask.context {
    Some(t) -> [statement.SetContext(t)]
    None -> []
  }
  // Removals first, so that one change can move evidence from supporting
  // to contradicting.
  let changes = list.flatten([removed, status, context, from, to, confidence, supports, contradicts])
  use _ <- then(case changes {
    [] -> Error(Usage("say what to change (see nabokov help)"))
    _ -> Ok(Nil)
  })
  use #(changed, evt) <- then(statement.change(ctx, s, changes, ports.new_id()) |> refused)
  case store.save_statement(db, changed, evt) {
    Ok(_) -> Ok(changed)
    Error(message) -> Error(Storage(message))
  }
}

fn statement_date_change(
  value: String,
  clear: Bool,
  what: String,
  make: fn(Option(dates.FuzzyDate)) -> statement.Change,
) -> Result(List(statement.Change), Failure) {
  case clear, string.trim(value) {
    True, "" -> Ok([make(None)])
    True, _ -> Error(Usage("give a " <> what <> " date or clear it, not both"))
    False, "" -> Ok([])
    False, v -> optional_date(v, what) |> then(fn(d) { Ok([make(d)]) })
  }
}

/// Which statements to list. Empty text means "any".
pub type StatementQuery {
  StatementQuery(entity: String, world: String, at: String, text: String, superseded: Bool, with_possible: Bool)
}

pub fn list_statements(db: Connection, project: Project, q: StatementQuery) -> Result(List(Statement), Failure) {
  use entity_id <- then(case string.trim(q.entity) {
    "" -> Ok(None)
    r -> find_entity(db, project, r) |> then(fn(e) { Ok(Some(e.id)) })
  })
  use w <- then(case string.trim(q.world) {
    "" -> Ok(None)
    typed -> resolve_world(db, project, typed, False) |> then(fn(pair) { Ok(Some(world.code(pair.0))) })
  })
  use at <- then(optional_date(q.at, "at") |> then(fn(d) { Ok(option.map(d, dates.bounds)) }))
  let words = case text.squash_whitespace(q.text) {
    "" -> None
    t -> Some(t)
  }
  case store.list_statements(db, project.id, store.StatementFilter(entity_id, w, q.with_possible, at, words, q.superseded)) {
    Ok(found) -> Ok(found)
    Error(message) -> Error(Storage(message))
  }
}

type StatementNames {
  StatementNames(
    subject: Entity,
    object: Option(Entity),
    world: String,
    /// Stance code, kind code and alias for each piece of evidence.
    evidence: List(#(String, String, String)),
    superseded_by: String,
    /// Who told the holder, for a told statement.
    teller: Option(Entity),
  )
}

fn statement_names(db: Connection, project: Project, s: Statement) -> Result(StatementNames, Failure) {
  use subject <- then(find_entity(db, project, s.subject))
  use object <- then(case s.object {
    statement.EntityObject(id) -> find_entity(db, project, id) |> then(fn(e) { Ok(Some(e)) })
    statement.Value(_) -> Ok(None)
  })
  use world_shown <- then(case s.world {
    world.BeliefOf(id) -> find_entity(db, project, id) |> then(fn(h) { Ok("belief:" <> entity.alias(h)) })
    w -> Ok(world.code(w))
  })
  use evidence <- then(
    list.try_map(s.evidence, fn(c) {
      let stance = statement.stance_code(c.stance)
      case c.evidence.kind {
        relationship.ArtifactEvidence ->
          find(db, project, c.evidence.id) |> then(fn(a) { Ok(#(stance, "artifact", artifact.alias(a))) })
        relationship.SourceEvidence ->
          find_source(db, project, c.evidence.id) |> then(fn(x) { Ok(#(stance, "source", source.alias(x))) })
      }
    }),
  )
  use superseded_by <- then(case s.superseded_by {
    None -> Ok("")
    Some(id) -> find_statement(db, project, id) |> then(fn(n) { Ok(statement.alias(n)) })
  })
  use teller <- then(case s.told_by {
    Some(id) -> find_entity(db, project, id) |> then(fn(e) { Ok(Some(e)) })
    None -> Ok(None)
  })
  Ok(StatementNames(subject, object, world_shown, evidence, superseded_by, teller))
}

/// The statement for `--json` and MCP: its stored fields plus readable
/// names for the entities, the world and the evidence.
pub fn statement_view(db: Connection, project: Project, s: Statement) -> Result(json.Json, Failure) {
  use names <- then(statement_names(db, project, s))
  let assert json.JObject(fields) = statement.snapshot(s)
  let side = fn(e: Entity) {
    json.JObject([
      #("entity_id", json.JString(e.id)),
      #("alias", json.JString(entity.alias(e))),
      #("name", json.JString(e.name)),
    ])
  }
  let evidence =
    list.map(list.zip(s.evidence, names.evidence), fn(pair) {
      let #(stance, kind, shown) = pair.1
      json.JObject([
        #("stance", json.JString(stance)),
        #("kind", json.JString(kind)),
        #("id", json.JString({ pair.0 }.evidence.id)),
        #("alias", json.JString(shown)),
      ])
    })
  let replaced = list.map(fields, fn(f) {
    case f.0 {
      "evidence" -> #("evidence", json.JArray(evidence))
      _ -> f
    }
  })
  Ok(json.JObject(
    list.append(replaced, [
      #("subject_entity", side(names.subject)),
      #("object_entity", case names.object {
        Some(e) -> side(e)
        None -> json.JNull
      }),
      #("world_shown", json.JString(names.world)),
    ]
    |> list.append(case names.teller {
      Some(e) -> [#("told_by_entity", side(e))]
      None -> []
    })),
  ))
}

/// One line: alias, subject, (not) predicate, object or value, world,
/// status and time.
pub fn statement_line(db: Connection, project: Project, s: Statement) -> Result(String, Failure) {
  use names <- then(statement_names(db, project, s))
  let what = case names.object, s.object {
    Some(e), _ -> entity.alias(e) <> " " <> e.name
    None, statement.Value(v) -> "\"" <> v <> "\""
    None, statement.EntityObject(id) -> id
  }
  let not = case s.negated {
    True -> "NOT "
    False -> ""
  }
  let period = case s.valid_from, s.valid_to {
    None, None -> ""
    from, to ->
      "  "
      <> option.unwrap(option.map(from, dates.to_code), "")
      <> ".."
      <> option.unwrap(option.map(to, dates.to_code), "")
  }
  let superseded = case names.superseded_by {
    "" -> ""
    by -> "  superseded by " <> by
  }
  Ok(
    statement.alias(s)
    <> "  "
    <> entity.alias(names.subject)
    <> " "
    <> names.subject.name
    <> " "
    <> not
    <> s.predicate
    <> " "
    <> what
    <> "  ["
    <> names.world
    <> ", "
    <> kinds.epistemic_code(s.status)
    <> basis_words(s, names.teller)
    <> "]"
    <> period
    <> superseded,
  )
}

/// ", told by CHR-000003 Vera", ", suspects": how a belief was learned.
fn basis_words(s: Statement, teller: Option(Entity)) -> String {
  case s.basis, teller {
    None, _ -> ""
    Some(statement.Told), Some(e) -> ", told by " <> entity.alias(e) <> " " <> e.name
    Some(b), _ -> ", " <> string.replace(statement.basis_code(b), "_", " ")
  }
}

/// Evidence as lines for `statement get`: "supports SRC-000001".
pub fn statement_evidence_lines(db: Connection, project: Project, s: Statement) -> Result(List(String), Failure) {
  use names <- then(statement_names(db, project, s))
  Ok(list.map(names.evidence, fn(e) { e.0 <> " " <> e.2 }))
}

// Canon view and decision history (N8.4; FR-CAN-006) ---------------------------

/// Canon decisions and refused canon changes, oldest first; of one
/// artifact when `reference` is not "".
pub fn canon_history(db: Connection, project: Project, reference: String) -> Result(List(store.CanonDecision), Failure) {
  use artifact_id <- then(case string.trim(reference) {
    "" -> Ok("")
    r -> find(db, project, r) |> then(fn(a) { Ok(a.id) })
  })
  case store.canon_history(db, project.id, artifact_id) {
    Ok(found) -> Ok(found)
    Error(message) -> Error(Storage(message))
  }
}

pub fn canon_decision_json(d: store.CanonDecision) -> json.Json {
  json.JObject([
    #("seq", json.JInt(d.seq)),
    #("occurred_at", json.JString(d.occurred_at)),
    #("actor", json.JString(d.actor)),
    #("artifact", json.JString(d.alias)),
    #("artifact_id", json.JString(d.artifact_id)),
    #("title", json.JString(d.title)),
    #("from", json.JString(d.from)),
    #("to", json.JString(d.to)),
    #("reason", json.JString(d.reason)),
    #("refused", case d.refusal {
      Some(why) -> json.JString(why)
      None -> json.JNull
    }),
  ])
}

// Timeline (N8.5; spec 31.6, FR-WEB-002) -----------------------------------------

/// `world` is typed as for statements ("" for every world but the
/// possible ones, unless `with_possible`); `entity` keeps what mentions
/// that entity or has it as subject or object.
pub type TimelineQuery {
  TimelineQuery(world: String, entity: String, with_possible: Bool)
}

/// Dated artifacts and the periods of current relationships and
/// statements, earliest first.
/// Contradictions among the current statements (FR-STM-005), in one world
/// or all, about one entity or all.
pub fn contradictions(
  db: Connection,
  project: Project,
  entity: String,
  in_world: String,
  with_possible: Bool,
) -> Result(List(Contradiction), Failure) {
  use found <- then(
    list_statements(db, project, StatementQuery(entity:, world: in_world, at: "", text: "", superseded: False, with_possible:)),
  )
  Ok(contradiction.find(found))
}

// Character knowledge and beliefs (N12.2; spec 15.3, FR-STM-002) -------------

/// Whose knowledge is compared with the fiction: a character or a person,
/// or the reader.
pub type Holder {
  Holder(world: world.World, entity: Option(Entity))
}

/// How the holder is named in sentences: "Ilse" or "The reader".
pub fn holder_name(h: Holder) -> String {
  case h.entity {
    Some(e) -> e.name
    None -> "The reader"
  }
}

/// `reference` is an entity reference or `reader`.
pub fn compare_knowledge(db: Connection, project: Project, reference: String) -> Result(#(Holder, List(knowledge.Finding)), Failure) {
  use holder <- then(case string.lowercase(string.trim(reference)) {
    "" -> Error(Usage("whose knowledge: a character or person, or reader"))
    "reader" -> Ok(Holder(world.ReaderKnowledge, None))
    _ ->
      find_entity(db, project, reference)
      |> then(fn(e) {
        case e.kind {
          entity.Character | entity.Person -> Ok(Holder(world.BeliefOf(e.id), Some(e)))
          _ -> Error(Usage("only a character or a person holds beliefs: " <> entity.alias(e)))
        }
      })
  })
  use found <- then(
    list_statements(db, project, StatementQuery(entity: "", world: "", at: "", text: "", superseded: False, with_possible: False)),
  )
  Ok(#(holder, knowledge.compare(holder.world, found)))
}

/// The counts of each kind of finding, in a fixed order.
pub fn knowledge_counts(findings: List(knowledge.Finding)) -> List(#(String, Int)) {
  list.map(["knows", "suspects_rightly", "mistaken", "unconfirmed", "within_reach", "unaware"], fn(kind) {
    #(kind, list.length(list.filter(findings, fn(f) { knowledge.kind_code(f) == kind })))
  })
}

fn knowledge_side(db: Connection, project: Project, s: Option(Statement)) -> Result(json.Json, Failure) {
  case s {
    None -> Ok(json.JNull)
    Some(s) ->
      statement_line(db, project, s)
      |> then(fn(line) {
        Ok(json.JObject([
          #("statement_id", json.JString(s.id)),
          #("alias", json.JString(statement.alias(s))),
          #("line", json.JString(line)),
        ]))
      })
  }
}

/// The comparison for `--json` and MCP.
pub fn knowledge_json(
  db: Connection,
  project: Project,
  holder: Holder,
  findings: List(knowledge.Finding),
) -> Result(json.Json, Failure) {
  use items <- then(
    list.try_map(findings, fn(f) {
      use held <- then(knowledge_side(db, project, knowledge.held(f)))
      use truth <- then(knowledge_side(db, project, knowledge.truth(f)))
      Ok(json.JObject([
        #("kind", json.JString(knowledge.kind_code(f))),
        #("says", json.JString(knowledge.describe(f, holder_name(holder)))),
        #("held", held),
        #("truth", truth),
      ]))
    }),
  )
  let shown = case holder.entity {
    Some(e) -> "belief:" <> entity.alias(e)
    None -> "reader"
  }
  Ok(json.JObject([
    #("holder", json.JObject([
      #("world", json.JString(shown)),
      #("entity", case holder.entity {
        Some(e) ->
          json.JObject([
            #("entity_id", json.JString(e.id)),
            #("alias", json.JString(entity.alias(e))),
            #("name", json.JString(e.name)),
          ])
        None -> json.JNull
      }),
    ])),
    #("counts", json.JObject(list.map(knowledge_counts(findings), fn(p) { #(p.0, json.JInt(p.1)) }))),
    #("findings", json.JArray(items)),
  ]))
}

// Worlds in use (N12.1; spec 15.6, FR-STM-003) ---------------------------------

/// How much current material one world holds. `world` is shown as typed
/// (a belief world by its holder's alias).
pub type WorldCount {
  WorldCount(world: String, possible: Bool, relationships: Int, statements: Int)
}

/// Every world that holds a current relationship or statement, about one
/// entity or all: the canon worlds first (real, fictional, reader, then
/// beliefs), then the possible worlds by name.
pub fn world_counts(db: Connection, project: Project, entity: String) -> Result(List(WorldCount), Failure) {
  use relations <- then(
    list_relationships(db, project, RelationshipQuery(entity:, world: "", at: "", superseded: False, with_possible: True)),
  )
  use statements <- then(
    list_statements(db, project, StatementQuery(entity:, world: "", at: "", text: "", superseded: False, with_possible: True)),
  )
  let rank = fn(w: world.World) {
    case w {
      world.RealWorld -> 0
      world.Fiction -> 1
      world.ReaderKnowledge -> 2
      world.BeliefOf(_) -> 3
      world.Possible(_) -> 4
    }
  }
  let worlds =
    list.flatten([
      list.map(relations, fn(r) { #(r.world, True) }),
      list.map(statements, fn(s) { #(s.world, False) }),
    ])
  // Each piece as (world shown, rank, is a relationship).
  use shown <- then(
    list.try_map(worlds, fn(pair) {
      let #(w, is_relation) = pair
      case w {
        world.BeliefOf(id) ->
          find_entity(db, project, id) |> then(fn(h) { Ok(#("belief:" <> entity.alias(h), rank(w), is_relation)) })
        _ -> Ok(#(world.code(w), rank(w), is_relation))
      }
    }),
  )
  let names =
    shown
    |> list.map(fn(x) {
      let #(name, r, _) = x
      #(r, name)
    })
    |> list.unique
    |> list.sort(fn(a, b) {
      case int.compare(a.0, b.0) {
        order.Eq -> string.compare(a.1, b.1)
        other -> other
      }
    })
  Ok(
    list.map(names, fn(n) {
      let #(r, name) = n
      let mine = list.filter(shown, fn(x) { x.0 == name })
      WorldCount(
        world: name,
        possible: r == 4,
        relationships: list.length(list.filter(mine, fn(x) { x.2 })),
        statements: list.length(list.filter(mine, fn(x) { !x.2 })),
      )
    }),
  )
}

pub fn world_count_json(c: WorldCount) -> json.Json {
  json.JObject([
    #("world", json.JString(c.world)),
    #("possible", json.JBool(c.possible)),
    #("relationships", json.JInt(c.relationships)),
    #("statements", json.JInt(c.statements)),
  ])
}

/// One line: the world and what it holds; a possible world says that
/// canon views leave it out.
pub fn world_count_line(c: WorldCount) -> String {
  let parts =
    list.filter(
      [
        #(c.statements, "statement"),
        #(c.relationships, "relationship"),
      ],
      fn(p) { p.0 > 0 },
    )
    |> list.map(fn(p) {
      int.to_string(p.0)
      <> " "
      <> p.1
      <> case p.0 {
        1 -> ""
        _ -> "s"
      }
    })
  c.world
  <> "  "
  <> string.join(parts, ", ")
  <> case c.possible {
    True -> "  (possible: kept out of canon views)"
    False -> ""
  }
}

/// One finding as JSON: its kind, a sentence, and the statements in full.
pub fn contradiction_json(db: Connection, project: Project, c: Contradiction) -> Result(json.Json, Failure) {
  use views <- then(list.try_map(contradiction.statements(c), fn(s) { statement_view(db, project, s) }))
  Ok(json.JObject([
    #("kind", json.JString(contradiction.kind_code(c))),
    #("summary", json.JString(contradiction.describe(c))),
    #("statements", json.JArray(views)),
  ]))
}

pub fn timeline(db: Connection, project: Project, q: TimelineQuery) -> Result(List(timeline.Entry), Failure) {
  use entity_id <- then(case string.trim(q.entity) {
    "" -> Ok(None)
    r -> find_entity(db, project, r) |> then(fn(e) { Ok(Some(e.id)) })
  })
  use wanted <- then(case string.trim(q.world) {
    "" -> Ok(None)
    typed -> resolve_world(db, project, typed, False) |> then(fn(pair) { Ok(Some(pair.0)) })
  })
  let code = option.map(wanted, world.code)
  use found <- then(case store.dated_artifacts(db, project.id, entity_id) {
    Ok(found) -> Ok(found)
    Error(message) -> Error(Storage(message))
  })
  use relations <- then(case store.list_relationships(db, project.id, store.RelationshipFilter(entity_id, code, q.with_possible, None, False)) {
    Ok(found) -> Ok(found)
    Error(message) -> Error(Storage(message))
  })
  use statements <- then(case store.list_statements(db, project.id, store.StatementFilter(entity_id, code, q.with_possible, None, None, False)) {
    Ok(found) -> Ok(found)
    Error(message) -> Error(Storage(message))
  })
  let timed_relations = list.filter(relations, fn(r) { r.valid_from != None || r.valid_to != None })
  let timed_statements = list.filter(statements, fn(st) { st.valid_from != None || st.valid_to != None })
  use from_relations <- then(
    list.try_map(timed_relations, fn(r) {
      relationship_names(db, project, r)
      |> then(fn(names) {
        let mutual = case r.direction {
          relationship.Mutual -> " (mutual)"
          relationship.OneWay -> ""
        }
        Ok(timeline.of_relationship(
          r,
          names.subject.name <> " " <> r.predicate <> mutual <> " " <> names.object.name,
          names.world,
        ))
      })
    }),
  )
  use from_statements <- then(
    list.try_map(timed_statements, fn(st) {
      statement_names(db, project, st)
      |> then(fn(names) {
        let what = case names.object, st.object {
          Some(e), _ -> e.name
          None, statement.Value(v) -> "\"" <> v <> "\""
          None, statement.EntityObject(id) -> id
        }
        let not = case st.negated {
          True -> "not "
          False -> ""
        }
        Ok(timeline.of_statement(st, names.subject.name <> " " <> not <> st.predicate <> " " <> what, names.world))
      })
    }),
  )
  Ok(
    list.flatten([list.flat_map(found, timeline.of_artifact), list.flatten(from_relations), list.flatten(from_statements)])
    |> timeline.in_world(wanted)
    |> timeline.sort,
  )
}

pub fn timeline_json(e: timeline.Entry) -> json.Json {
  let bound = fn(day) {
    case day {
      "" -> json.JNull
      _ -> json.JString(day)
    }
  }
  json.JObject([
    #("when", json.JString(e.when)),
    #("low", bound(e.low)),
    #("high", bound(e.high)),
    #("world", json.JString(e.world_shown)),
    #("origin", json.JString(timeline.origin_code(e.origin))),
    #("alias", json.JString(e.alias)),
    #("id", json.JString(e.id)),
    #("label", json.JString(e.label)),
    #("status", json.JString(kinds.epistemic_code(e.status))),
  ])
}

// The author model (N9.1, FR-AUT-001) ---------------------------------------------

/// Record a preference, intention or constraint. `kind` is a code as typed.
pub fn record_author_item(
  db: Connection,
  project: Project,
  kind: String,
  item_text: String,
  scope: String,
  ctx: Context,
) -> Result(author.Item, Failure) {
  use k <- then(author.parse_kind(kind) |> usage_error)
  let id = ports.new_id()
  let event_id = ports.new_id()
  use _ <- then(author_rule(author.record(ctx, project.id, 1, k, item_text, scope, id, event_id), ctx))
  case
    store.create_author_item(db, project.id, fn(number) {
      author.record(ctx, project.id, number, k, item_text, scope, id, event_id)
    })
  {
    Ok(item) -> Ok(item)
    Error(message) -> Error(Storage(message))
  }
}

/// An agent asking to speak for the author is refused, and so is a change
/// that conflicts with the item's state (removed, or nothing new); anything
/// else wrong with the request is a usage error.
fn author_rule(outcome: Result(a, String), ctx: Context) -> Result(a, Failure) {
  case outcome, ctx.actor {
    Ok(value), _ -> Ok(value)
    Error(message), kinds.Author ->
      case string.starts_with(message, "nothing to change") || string.ends_with(message, "removed")
        || string.contains(message, " was removed;")
      {
        True -> Error(Refused(message))
        False -> Error(Usage(message))
      }
    Error(message), _ -> Error(Refused(message))
  }
}

/// Find an author item by `AUT-000001`, `1` or its id.
pub fn find_author_item(db: Connection, project: Project, reference: String) -> Result(author.Item, Failure) {
  case author.parse_reference(reference) {
    Error(message) -> Error(Usage(message))
    Ok(r) ->
      case store.get_author_item(db, project.id, r) {
        Ok(found) -> Ok(found)
        Error(message) -> Error(Refused(message))
      }
  }
}

/// Change an item's kind, text or scope; None leaves a part as it is.
pub fn change_author_item(
  db: Connection,
  project: Project,
  reference: String,
  kind: Option(String),
  item_text: Option(String),
  scope: Option(String),
  ctx: Context,
) -> Result(author.Item, Failure) {
  use item <- then(find_author_item(db, project, reference))
  use k <- then(case kind {
    Some(code) -> author.parse_kind(code) |> usage_error |> then(fn(k) { Ok(Some(k)) })
    None -> Ok(None)
  })
  use #(changed, evt) <- then(
    author_rule(author.change(ctx, item, author.Change(k, item_text, scope), ports.new_id()), ctx),
  )
  case store.save_author_item(db, changed, evt) {
    Ok(Nil) -> Ok(changed)
    Error(message) -> Error(Storage(message))
  }
}

/// Mark an item removed, keeping it and the reason.
pub fn remove_author_item(
  db: Connection,
  project: Project,
  reference: String,
  reason: String,
  ctx: Context,
) -> Result(author.Item, Failure) {
  use item <- then(find_author_item(db, project, reference))
  use #(removed, evt) <- then(case author.remove(ctx, item, reason, ports.new_id()) {
    Ok(pair) -> Ok(pair)
    Error(message) -> Error(Refused(message))
  })
  case store.save_author_item(db, removed, evt) {
    Ok(Nil) -> Ok(removed)
    Error(message) -> Error(Storage(message))
  }
}

/// A project's author items; `kind` is a code or "" for every kind.
pub fn list_author_items(
  db: Connection,
  project: Project,
  kind: String,
  include_removed: Bool,
) -> Result(List(author.Item), Failure) {
  use wanted <- then(case string.trim(kind) {
    "" -> Ok(None)
    code -> author.parse_kind(code) |> usage_error |> then(fn(k) { Ok(Some(author.kind_code(k))) })
  })
  case store.list_author_items(db, project.id, wanted, include_removed) {
    Ok(items) -> Ok(items)
    Error(message) -> Error(Storage(message))
  }
}

/// One line for an item: `AUT-000001  preference  (dialogue)  text`.
pub fn author_item_line(item: author.Item) -> String {
  author.alias(item)
  <> "  "
  <> string.pad_end(author.kind_code(item.kind), 19, " ")
  <> "  "
  <> case item.scope {
    "" -> ""
    s -> "(" <> s <> ")  "
  }
  <> item.text
  <> case item.removed {
    Some("") -> "  [removed]"
    Some(why) -> "  [removed: " <> why <> "]"
    None -> ""
  }
}

// Private material and AI tools (FR-AUT-005) --------------------------------

/// Whether AI tools may read this project's private material.
pub fn agents_may_read_private(db: Connection, project: Project) -> Result(Bool, Failure) {
  store.agents_may_read_private(db, project.id) |> storage
}

/// The author allows or stops sending private material to AI tools.
pub fn set_agent_access(
  db: Connection,
  project: Project,
  allow: Bool,
  reason: String,
  ctx: Context,
) -> Result(Bool, Failure) {
  use current <- then(agents_may_read_private(db, project))
  use evt <- then(case privacy.set_agent_access(ctx, project.id, current, allow, reason, ports.new_id()) {
    Ok(evt) -> Ok(evt)
    Error(message) ->
      case ctx.actor, string.starts_with(message, "say why") || string.starts_with(message, "the reason") {
        kinds.Author, True -> Error(Usage(message))
        _, _ -> Error(Refused(message))
      }
  })
  use _ <- then(store.record_event(db, evt) |> storage)
  Ok(allow)
}

/// The private artifacts an AI tool may not see in this project: all of
/// them unless the author allowed it, else none.
pub fn withheld_from_agents(db: Connection, project_id: String) -> Result(List(String), Failure) {
  use allowed <- then(store.agents_may_read_private(db, project_id) |> storage)
  case allowed {
    True -> Ok([])
    False -> store.private_artifact_ids(db, project_id) |> storage
  }
}

/// The ids of the project's private artifacts, whatever the setting.
pub fn private_ids(db: Connection, project: Project) -> Result(List(String), Failure) {
  store.private_artifact_ids(db, project.id) |> storage
}

/// An agent asking for private material in a context package needs the
/// author's permission; the author never does.
pub fn private_context_allowed(db: Connection, project: Project, include_private: Bool, ctx: Context) -> Result(Nil, Failure) {
  case include_private, ctx.actor {
    False, _ -> Ok(Nil)
    True, kinds.Author -> Ok(Nil)
    True, _ -> {
      use allowed <- then(agents_may_read_private(db, project))
      case allowed {
        True -> Ok(Nil)
        False ->
          Error(Refused(
            "include_private needs the author's permission: the author has not allowed AI tools to read private material (FR-AUT-005)",
          ))
      }
    }
  }
}

// Action proposals and the deliberation inbox (N10.2) ------------------------

/// Propose an action without running it (FR-ACT-002). Targets are artifact
/// references; an agent may not name private material unless the author
/// allows it (FR-AUT-005).
pub fn propose_action(
  db: Connection,
  project: Project,
  draft: proposal.Draft,
  ctx: Context,
) -> Result(Proposal, Failure) {
  use level <- then(store.autonomy_level(db, project.id) |> storage)
  use _ <- then(autonomy.may_propose(level, ctx.actor) |> refused)
  use found <- then(list.try_map(draft.targets, fn(r) { find(db, project, r) }))
  use _ <- then(case ctx.actor, found {
    kinds.Author, _ | _, [] -> Ok(Nil)
    _, _ -> {
      use allowed <- then(agents_may_read_private(db, project))
      use private <- then(private_ids(db, project))
      case allowed || !list.any(found, fn(a) { list.contains(private, a.id) }) {
        True -> Ok(Nil)
        False ->
          Error(Refused(
            "a target is private material, and the author has not allowed AI tools to read it (FR-AUT-005)",
          ))
      }
    }
  })
  let ready = proposal.Draft(..draft, targets: list.map(found, fn(a) { a.id }))
  let id = ports.new_id()
  let event_id = ports.new_id()
  use _ <- then(proposal.propose(ctx, project.id, 1, ready, id, event_id) |> usage_error)
  store.create_proposal(db, project.id, fn(number) { proposal.propose(ctx, project.id, number, ready, id, event_id) })
  |> storage
}

// Autonomy levels and policies (N10.3) --------------------------------------

/// Author-only refusals are refusals; any other bad input is a usage error.
fn grant_failure(message: String) -> Failure {
  case
    string.starts_with(message, "only the author")
    || string.contains(message, "is for the author only")
    || string.contains(message, "needs no policy")
    || string.contains(message, "revoked already")
    || string.contains(message, " already")
  {
    True -> Refused(message)
    False -> Usage(message)
  }
}

pub fn autonomy_level(db: Connection, project: Project) -> Result(Level, Failure) {
  store.autonomy_level(db, project.id) |> storage
}

/// Change the project's autonomy level; only the author can.
pub fn set_autonomy_level(
  db: Connection,
  project: Project,
  code: String,
  reason: String,
  ctx: Context,
) -> Result(Level, Failure) {
  use to <- then(autonomy.parse_level(code) |> usage_error)
  use current <- then(autonomy_level(db, project))
  use evt <- then(case autonomy.set_level(ctx, project.id, current, to, reason, ports.new_id()) {
    Ok(evt) -> Ok(evt)
    Error(message) -> Error(grant_failure(message))
  })
  use _ <- then(store.record_event(db, evt) |> storage)
  Ok(to)
}

/// Grant a policy; only the author can.
pub fn grant_policy(db: Connection, project: Project, g: autonomy.Grant, ctx: Context) -> Result(Policy, Failure) {
  let id = ports.new_id()
  let event_id = ports.new_id()
  use _ <- then(case autonomy.grant(ctx, project.id, 1, g, id, event_id) {
    Ok(_) -> Ok(Nil)
    Error(message) -> Error(grant_failure(message))
  })
  store.create_policy(db, project.id, fn(number) { autonomy.grant(ctx, project.id, number, g, id, event_id) })
  |> storage
}

pub fn find_policy(db: Connection, project: Project, reference: String) -> Result(Policy, Failure) {
  use r <- then(autonomy.parse_reference(reference) |> usage_error)
  store.get_policy(db, project.id, r) |> refused
}

pub fn list_policies(db: Connection, project: Project) -> Result(List(Policy), Failure) {
  store.list_policies(db, project.id) |> storage
}

/// Revoke a policy; it covers nothing from the next check on.
pub fn revoke_policy(db: Connection, project: Project, reference: String, reason: String, ctx: Context) -> Result(Policy, Failure) {
  use p <- then(find_policy(db, project, reference))
  case autonomy.revoke(ctx, p, reason, ports.new_id()) {
    Error(message) -> Error(grant_failure(message))
    Ok(#(next, evt)) -> store.save_policy(db, next, evt) |> storage |> then(fn(_) { Ok(next) })
  }
}

/// What a request to run `action` would get now: allowed, needs approval
/// or blocked, with the reason (FR-ACT-003, FR-ACT-004). Nothing runs.
pub fn check_action(
  db: Connection,
  project: Project,
  action_name: String,
  targets: List(String),
  provider: String,
  tokens: Int,
  depth: Int,
  ctx: Context,
) -> Result(Verdict, Failure) {
  use action <- then(act.find(action_name) |> usage_error)
  use found <- then(list.try_map(targets, fn(r) { find(db, project, r) }))
  use private <- then(private_ids(db, project))
  use level <- then(autonomy_level(db, project))
  use policies <- then(list_policies(db, project))
  Ok(autonomy.check(
    level,
    policies,
    autonomy.Request(
      actor: ctx.actor,
      action: action,
      kinds: list.unique(list.map(found, fn(a) { kinds.kind_code(a.kind) })),
      private: list.any(found, fn(a) { list.contains(private, a.id) }),
      provider: provider,
      tokens: tokens,
      depth: depth,
      now: ctx.now,
    ),
  ))
}

/// Whether an actor may change the work directly in this project: the gate
/// on every MCP tool that writes.
pub fn may_write(db: Connection, project_id: String, actor: Actor) -> Result(Nil, Failure) {
  use level <- then(store.autonomy_level(db, project_id) |> storage)
  autonomy.may_write(level, actor) |> refused
}

/// One line for a policy, for lists.
pub fn policy_line(p: Policy, now: String) -> String {
  string.join(
    [
      autonomy.alias(p),
      string.pad_end(autonomy.state_code(p, now), 8, " "),
      string.pad_end(p.action, 18, " "),
      policy_bounds(p),
    ],
    " ",
  )
}

/// A policy's bounds in words.
pub fn policy_bounds(p: Policy) -> String {
  string.join(
    list.filter(
      [
        case p.kinds {
          [] -> "any kind"
          ks -> "kinds " <> string.join(ks, ", ")
        },
        case p.provider {
          "" -> "any provider"
          name -> "provider " <> name
        },
        int.to_string(p.max_tokens) <> " tokens a run",
        "depth " <> int.to_string(p.max_depth),
        case p.private {
          True -> "private material allowed"
          False -> "no private material"
        },
        case p.until {
          "" -> ""
          t -> "until " <> t
        },
      ],
      fn(x) { x != "" },
    ),
    "; ",
  )
}

// Execution records (N10.4) --------------------------------------------------

/// The limits a run is started with; `None` takes the default.
pub type RunLimits {
  RunLimits(max_steps: Option(Int), max_seconds: Option(Int), max_tokens: Option(Int))
}

/// The input fields that name an artifact.
const artifact_fields = ["artifact", "from", "to"]

/// Check one input against the action's input schema (JTD), and turn the
/// artifacts it names into their aliases. Returns the input and the ids.
fn plan_input(
  db: Connection,
  project: Project,
  action: act.Action,
  schema: jtd.Schema,
  n: Int,
  input: json.Json,
) -> Result(#(json.Json, List(String)), Failure) {
  let where = "input " <> int.to_string(n)
  use _ <- then(case jtd.validate(schema, json_bridge.to_glue(input)) {
    [] -> Ok(Nil)
    [first, ..] ->
      Error(Usage(where <> ": " <> schema_problem(first) <> "; see nabokov action show " <> action.id))
  })
  let assert json.JObject(fields) = input
  use _ <- then(case action.id, list.key_find(fields, "details") {
    "annotate", Ok(_) -> Error(Usage(where <> ": a run adds tags; set details with nabokov set"))
    _, _ -> Ok(Nil)
  })
  use _ <- then(case action.id, list.key_find(fields, "kind") {
    "reclassify", Ok(json.JString(code)) ->
      case kinds.parse_kind(code) {
        Ok(_) -> Ok(Nil)
        Error(message) -> Error(Usage(where <> ": " <> message))
      }
    _, _ -> Ok(Nil)
  })
  use fields <- then(case action.id, list.key_find(fields, "source") {
    "extract", Ok(json.JString(reference)) ->
      case find_source(db, project, reference) {
        Error(failure) -> Error(Refused(where <> ": " <> failure_message(failure)))
        Ok(found) ->
          case conversation_messages(db, found) {
            Error(failure) -> Error(Usage(where <> ": " <> failure_message(failure)))
            Ok(_) -> Ok(list.key_set(fields, "source", json.JString(source.alias(found))))
          }
      }
    _, _ -> Ok(fields)
  })
  use resolved <- then(
    list.try_map(fields, fn(f) {
      case list.contains(artifact_fields, f.0), f.1 {
        True, json.JString(reference) ->
          case find(db, project, reference) {
            Ok(a) -> Ok(#(#(f.0, json.JString(artifact.alias(a))), [a.id]))
            Error(failure) -> Error(Refused(where <> ": " <> failure_message(failure)))
          }
        _, _ -> Ok(#(f, []))
      }
    }),
  )
  Ok(#(json.JObject(list.map(resolved, fn(r) { r.0 })), list.flat_map(resolved, fn(r) { r.1 })))
}

/// A JTD validation error in words: a missing input, one the action does
/// not take, or one of the wrong type.
fn schema_problem(e: jtd.ValidationError) -> String {
  let field = fn(path: String) {
    case list.last(string.split(path, "/")) {
      Ok(name) -> name
      Error(Nil) -> path
    }
  }
  case e.instance_path, string.starts_with(e.schema_path, "/properties/") {
    "", True -> field(e.schema_path) <> " is missing"
    "", False -> "the input is not an object"
    path, _ ->
      case e.schema_path {
        "" | "/optionalProperties" | "/properties" -> field(path) <> " is not an input of this action"
        _ -> string.drop_start(path, 1) <> " has the wrong type"
      }
  }
}

/// Who may start this run, and on what authority (FR-ACT-003, FR-ACT-004).
/// The author may run anything. An agent is held to the project's level:
/// what any actor may run, what a policy covers, or what the author
/// accepted in a proposal.
fn authorize_run(
  db: Connection,
  project: Project,
  action: act.Action,
  targets: List(String),
  proposal_ref: String,
  provider_id: String,
  tokens: Int,
  ctx: Context,
) -> Result(#(String, String), Failure) {
  use carried <- then(case string.trim(proposal_ref) {
    "" -> Ok(None)
    r ->
      find_proposal(db, project, r)
      |> then(fn(p) {
        case p.status, p.action == action.id, store.list_feedback(db, project.id, "revoked", p.id) {
          _, _, Error(message) -> Error(Storage(message))
          proposal.Accepted, True, Ok([revoked, ..]) ->
            Error(Refused(
              proposal.alias(p) <> " was revoked by the author (" <> feedback.alias(revoked) <> "): " <> revoked.note,
            ))
          proposal.Accepted, True, Ok([]) ->
            case list.find(targets, fn(t) { !list.contains(p.targets, t) }) {
              Error(Nil) -> Ok(Some(p))
              Ok(other) ->
                Error(Refused(
                  proposal.alias(p)
                  <> " does not name "
                  <> case find(db, project, other) {
                    Ok(a) -> artifact.alias(a)
                    Error(_) -> other
                  }
                  <> "; a run under a proposal touches only its targets",
                ))
            }
          proposal.Accepted, False, _ ->
            Error(Refused(proposal.alias(p) <> " proposes " <> p.action <> ", not " <> action.id))
          other, _, _ ->
            Error(Refused(proposal.alias(p) <> " is " <> proposal.status_code(other) <> "; only an accepted proposal can be run"))
        }
      })
  })
  case ctx.actor, carried {
    kinds.Author, Some(p) -> Ok(#(proposal.alias(p), p.id))
    kinds.Author, None -> Ok(#("author", ""))
    _, _ -> {
      use found <- then(list.try_map(targets, fn(id) { find(db, project, id) }))
      use private <- then(private_ids(db, project))
      use level <- then(autonomy_level(db, project))
      use policies <- then(list_policies(db, project))
      let verdict =
        autonomy.check(
          level,
          policies,
          autonomy.Request(
            actor: ctx.actor,
            action: action,
            kinds: list.unique(list.map(found, fn(a) { kinds.kind_code(a.kind) })),
            private: list.any(found, fn(a) { list.contains(private, a.id) }),
            provider: provider_id,
            tokens: tokens,
            depth: 1,
            now: ctx.now,
          ),
        )
      case verdict, carried, level {
        autonomy.Blocked(why), _, _ -> Error(Refused(why))
        _, _, autonomy.Advisory ->
          Error(Refused("the project is advisory: AI tools may propose actions, not run them"))
        autonomy.Allowed(why), None, _ ->
          Ok(#(
            case string.split_once(why, " covers it") {
              Ok(#(policy, "")) -> policy
              _ -> "any_actor"
            },
            "",
          ))
        _, Some(p), _ -> Ok(#(proposal.alias(p), p.id))
        autonomy.NeedsApproval(why), None, _ -> Error(Refused(why))
      }
    }
  }
}

/// Plan a run of a catalog action, one step per input, and carry it out
/// at once unless `hold` (FR-ACT-005). Every input is checked, and every
/// artifact found, before anything runs.
pub fn start_run(
  db: Connection,
  project: Project,
  action_name: String,
  model: String,
  inputs: List(json.Json),
  proposal_ref: String,
  limits: RunLimits,
  hold: Bool,
  ctx: Context,
) -> Result(Run, Failure) {
  use provider_id <- then(case string.trim(model) {
    "" -> Ok("")
    m -> providers.find(m) |> usage_error |> then(fn(found) {
      let #(p, _) = found
      Ok(p.id)
    })
  })
  let tokens = option.unwrap(limits.max_tokens, 0)
  start_run_with(db, project, action_name, model, inputs, limits, hold, ctx, fn(action, targets) {
    use _ <- then(may_send_private(db, project, provider_id, targets))
    authorize_run(db, project, action, targets, proposal_ref, provider_id, tokens, ctx)
  })
}

/// Private material goes to a provider that is not on this computer only
/// when the author has allowed AI tools to read it (FR-AUT-005).
fn may_send_private(db: Connection, project: Project, provider_id: String, targets: List(String)) -> Result(Nil, Failure) {
  case provider_id == "" || providers.is_local(provider_id) {
    True -> Ok(Nil)
    False -> {
      use private <- then(private_ids(db, project))
      use allowed <- then(agents_may_read_private(db, project))
      case allowed || !list.any(targets, fn(t) { list.contains(private, t) }) {
        True -> Ok(Nil)
        False ->
          Error(Refused(
            "a target is private material, and the author has not allowed sending it to "
            <> provider_id
            <> " (FR-AUT-005)",
          ))
      }
    }
  }
}

/// Check a run's inputs against the action's input schema and find every
/// artifact they name: the inputs with aliases, and the machine ids.
fn check_run_inputs(
  db: Connection,
  project: Project,
  action_name: String,
  inputs: List(json.Json),
) -> Result(#(act.Action, List(json.Json), List(String)), Failure) {
  use action <- then(act.find(action_name) |> usage_error)
  use schema <- then(case jtd.parse(json_bridge.to_glue(act.input_schema(action))) {
    Ok(s) -> Ok(s)
    Error(message) -> Error(Storage("the input schema of " <> action.id <> " is not valid JTD: " <> message))
  })
  use planned <- then(
    list.index_map(inputs, fn(input, i) { #(i + 1, input) })
    |> list.try_map(fn(pair) {
      case pair.1 {
        json.JObject(_) -> plan_input(db, project, action, schema, pair.0, pair.1)
        _ -> Error(Usage("input " <> int.to_string(pair.0) <> " is not a JSON object"))
      }
    }),
  )
  Ok(#(action, list.map(planned, fn(p) { p.0 }), list.unique(list.flat_map(planned, fn(p) { p.1 }))))
}

fn start_run_with(
  db: Connection,
  project: Project,
  action_name: String,
  model: String,
  inputs: List(json.Json),
  limits: RunLimits,
  hold: Bool,
  ctx: Context,
  authorize: fn(act.Action, List(String)) -> Result(#(String, String), Failure),
) -> Result(Run, Failure) {
  use #(action, checked, targets) <- then(check_run_inputs(db, project, action_name, inputs))
  use #(authorized_by, proposal_id) <- then(authorize(action, targets))
  let defaults = execution.default_limits(list.length(inputs))
  let l =
    execution.Limits(
      max_steps: option.unwrap(limits.max_steps, defaults.max_steps),
      max_seconds: option.unwrap(limits.max_seconds, defaults.max_seconds),
      max_tokens: option.unwrap(limits.max_tokens, defaults.max_tokens),
    )
  let run_id = ports.new_id()
  let ctx = Context(..ctx, correlation_id: run_id)
  let plan = fn(number) {
    execution.start_with_model(
      ctx,
      project.id,
      number,
      action.id,
      model,
      checked,
      targets,
      authorized_by,
      proposal_id,
      l,
      hold,
      run_id,
      ports.new_id(),
    )
  }
  use _ <- then(case plan(1) {
    Ok(_) -> Ok(Nil)
    Error(message) -> Error(run_failure(message))
  })
  use r <- then(store.create_run(db, project.id, plan) |> storage)
  case hold {
    True -> Ok(r)
    False -> drive(db, project, r, ctx)
  }
}

fn run_failure(message: String) -> Failure {
  case string.starts_with(message, "only the author") || string.contains(message, " already") || string.contains(message, ", not ") {
    True -> Refused(message)
    False -> Usage(message)
  }
}

pub fn find_run(db: Connection, project: Project, reference: String) -> Result(Run, Failure) {
  use r <- then(execution.parse_reference(reference) |> usage_error)
  store.get_run(db, project.id, r) |> refused
}

pub fn list_runs(db: Connection, project: Project, status: String) -> Result(List(Run), Failure) {
  use code <- then(case string.trim(status) {
    "" -> Ok("")
    s -> execution.parse_status(s) |> usage_error |> then(fn(x) { Ok(execution.status_code(x)) })
  })
  store.list_runs(db, project.id, code) |> storage
}

/// A waiting run starts running now, and is carried out.
pub fn resume_run(db: Connection, project: Project, reference: String, ctx: Context) -> Result(Run, Failure) {
  use r <- then(find_run(db, project, reference))
  let ctx = Context(..ctx, correlation_id: r.id)
  case execution.resume(ctx, r, ports.new_id()) {
    Error(message) -> Error(run_failure(message))
    Ok(#(next, evt)) -> {
      use _ <- then(store.save_run(db, next, evt) |> storage)
      drive(db, project, next, ctx)
    }
  }
}

/// Cancel a run that has not finished. Steps that ran stay, each undoable.
pub fn cancel_run(db: Connection, project: Project, reference: String, reason: String, ctx: Context) -> Result(Run, Failure) {
  use r <- then(find_run(db, project, reference))
  case execution.cancel(Context(..ctx, correlation_id: r.id), r, reason, ports.new_id()) {
    Error(message) -> Error(run_failure(message))
    Ok(#(next, evt)) -> store.save_run(db, next, evt) |> storage |> then(fn(_) { Ok(next) })
  }
}

// Plans with approval gates (N10.5) -----------------------------------------

/// Write a plan. Every step's inputs are checked and their artifacts found
/// now. An AI tool's step that it may not run alone gets a gate, so the
/// author approves it first; the plan says which. Nothing runs.
pub fn create_plan(
  db: Connection,
  project: Project,
  title: String,
  specs: List(plan.StepSpec),
  ctx: Context,
) -> Result(#(Plan, List(Int)), Failure) {
  use level <- then(autonomy_level(db, project))
  use _ <- then(case ctx.actor, level {
    kinds.Author, _ -> Ok(Nil)
    _, autonomy.Manual -> Error(Refused("the project is manual: AI tools may read, not write plans"))
    _, _ -> Ok(Nil)
  })
  use checked <- then(
    list.index_map(specs, fn(spec, i) { #(i + 1, spec) })
    |> list.try_map(fn(pair) {
      let #(n, spec) = pair
      let prefix = "step " <> int.to_string(n) <> ", "
      case check_run_inputs(db, project, spec.action, spec.inputs) {
        Error(Usage(m)) -> Error(Usage(prefix <> m))
        Error(Refused(m)) -> Error(Refused(prefix <> m))
        Error(other) -> Error(other)
        Ok(#(action, inputs, targets)) -> {
          let gated = case spec.gate, ctx.actor {
            True, _ | False, kinds.Author -> spec.gate
            False, _ ->
              case authorize_run(db, project, action, targets, "", "", 0, ctx) {
                Ok(_) -> False
                Error(_) -> True
              }
          }
          Ok(#(plan.StepSpec(..spec, inputs: inputs, gate: gated), targets, gated && !spec.gate, n))
        }
      }
    }),
  )
  let plan_id = ports.new_id()
  let ctx = Context(..ctx, correlation_id: plan_id)
  let build = fn(number) {
    plan.create(ctx, project.id, number, title, list.map(checked, fn(c) { c.0 }), plan_id, ports.new_id())
  }
  use _ <- then(case build(1) {
    Ok(_) -> Ok(Nil)
    Error(message) -> Error(Usage(message))
  })
  use p <- then(store.create_plan(db, project.id, list.flat_map(checked, fn(c) { c.1 }), build) |> storage)
  Ok(#(p, list.filter_map(checked, fn(c) {
    case c.2 {
      True -> Ok(c.3)
      False -> Error(Nil)
    }
  })))
}

pub fn find_plan(db: Connection, project: Project, reference: String) -> Result(Plan, Failure) {
  use r <- then(plan.parse_reference(reference) |> usage_error)
  store.get_plan(db, project.id, r) |> refused
}

pub fn list_plans(db: Connection, project: Project, status: String) -> Result(List(Plan), Failure) {
  use code <- then(case string.trim(status) {
    "" -> Ok("")
    s -> plan.parse_status(s) |> usage_error |> then(fn(st) { Ok(plan.status_code(st)) })
  })
  store.list_plans(db, project.id, code) |> storage
}

fn plan_failure(message: String) -> Failure {
  case string.starts_with(message, "say why") || string.starts_with(message, "a plan") {
    True -> Usage(message)
    False -> Refused(message)
  }
}

fn save_planned(db: Connection, result: Result(#(Plan, DomainEvent), String)) -> Result(Plan, Failure) {
  case result {
    Error(message) -> Error(plan_failure(message))
    Ok(#(next, evt)) -> store.save_plan(db, next, evt) |> storage |> then(fn(_) { Ok(next) })
  }
}

/// The author approves a gated step. Nothing runs until the plan runs.
pub fn approve_plan(db: Connection, project: Project, reference: String, step: Int, ctx: Context) -> Result(Plan, Failure) {
  use p <- then(find_plan(db, project, reference))
  save_planned(db, plan.approve(Context(..ctx, correlation_id: p.id), p, step, ports.new_id()))
}

pub fn cancel_plan(db: Connection, project: Project, reference: String, reason: String, ctx: Context) -> Result(Plan, Failure) {
  use p <- then(find_plan(db, project, reference))
  save_planned(db, plan.cancel(Context(..ctx, correlation_id: p.id), p, reason, ports.new_id()))
}

/// Run a plan's steps in order until it ends or reaches a gate the author
/// has not approved. Each step is a run of its own; a step the actor may
/// not run fails with the reason.
pub fn run_plan(db: Connection, project: Project, reference: String, ctx: Context) -> Result(Plan, Failure) {
  use p <- then(find_plan(db, project, reference))
  use _ <- then(plan.may_run(ctx, p) |> result_map_error(plan_failure))
  advance(db, project, p, ctx)
}

fn result_map_error(r: Result(a, String), f: fn(String) -> Failure) -> Result(a, Failure) {
  case r {
    Ok(v) -> Ok(v)
    Error(m) -> Error(f(m))
  }
}

fn advance(db: Connection, project: Project, p: Plan, ctx: Context) -> Result(Plan, Failure) {
  let ctx = Context(..ctx, now: ports.now())
  let pctx = Context(..ctx, correlation_id: p.id)
  case plan.next(p) {
    plan.Finish(_, _) -> save_planned(db, plan.finish(pctx, p, ports.new_id()))
    plan.AtGate(s) ->
      case plan.wait(pctx, p, s.number, ports.new_id()) {
        Error(_) -> Ok(p)
        Ok(waited) -> save_planned(db, Ok(waited))
      }
    plan.Skip(s, why) -> {
      use next <- then(save_planned(db, plan.record_step(pctx, p, s.number, "", plan.Skipped, why, ports.new_id())))
      advance(db, project, next, ctx)
    }
    plan.RunStep(s) -> {
      let approved = s.gate && s.approved_by != ""
      let outcome =
        start_run_with(db, project, s.action, "", s.inputs, RunLimits(None, None, None), False, ctx, fn(action, targets) {
          case approved {
            True -> Ok(#(plan.alias(p), ""))
            False -> authorize_run(db, project, action, targets, "", "", 0, ctx)
          }
        })
      let #(run_id, status, why) = case outcome {
        Ok(r) ->
          case r.status {
            execution.Succeeded -> #(r.id, plan.StepSucceeded, "")
            execution.Failed -> #(r.id, plan.StepFailed, r.reason)
            other -> #(r.id, plan.StepFailed, execution.status_code(other) <> ": " <> r.reason)
          }
        Error(failure) -> #("", plan.StepFailed, failure_message(failure))
      }
      use next <- then(save_planned(db, plan.record_step(pctx, p, s.number, run_id, status, why, ports.new_id())))
      advance(db, project, next, ctx)
    }
  }
}

pub fn plan_line(p: Plan) -> String {
  string.join(
    [
      plan.alias(p),
      string.pad_end(plan.status_code(p.status), 9, " "),
      string.pad_end(plan.progress(p), 18, " "),
      p.title,
    ],
    " ",
  )
  |> string.trim_end
}

/// Carry out a running run step by step until it is done, a limit stops
/// it, a step fails or someone cancels it. The run is read again before
/// each step, so a cancel from another process stops it there.
fn drive(db: Connection, project: Project, r: Run, ctx: Context) -> Result(Run, Failure) {
  use current <- then(store.get_run(db, project.id, ids.ByMachineId(r.id)) |> storage)
  let ctx = Context(..ctx, now: ports.now())
  let elapsed = case glust_time.from_rfc3339(current.running_since) {
    Ok(since) -> ports.now_ms() - since
    Error(Nil) -> 0
  }
  case current.status {
    execution.Running ->
      case execution.next(current, elapsed, 0) {
        Error(message) -> Error(Refused(message))
        Ok(execution.Done) -> end_run(db, current, execution.Succeeded, "", ctx)
        Ok(execution.Stop(why)) -> end_run(db, current, execution.Stopped, why, ctx)
        Ok(execution.Go(number, input)) -> {
          // A step that calls a model goes ahead only if the budget left
          // covers the most it could spend.
          let estimate = step_estimate(db, project, current, input)
          case execution.next(current, elapsed, estimate) {
            Ok(execution.Stop(why)) -> end_run(db, current, execution.Stopped, why, ctx)
            _ -> carry_out(db, project, current, number, input, ctx)
          }
        }
      }
    _ -> Ok(current)
  }
}

fn carry_out(db: Connection, project: Project, current: Run, number: Int, input: json.Json, ctx: Context) -> Result(Run, Failure) {
  let outcome = case list.contains(execution.model_actions(), current.action) {
    True -> perform_with_model(db, project, current, input, ctx)
    False -> perform(db, project, current.action, input, ctx) |> then(fn(done) { Ok(#(done, 0)) })
  }
  let #(ok, summary, tokens) = case outcome {
    Ok(#(done, spent)) -> #(True, done, spent)
    Error(failure) -> #(False, failure_message(failure), 0)
  }
  case execution.record(ctx, current, ok, summary, tokens, ports.new_id()) {
    Error(message) -> Error(Refused(message))
    Ok(#(next, evt)) -> {
      use _ <- then(store.save_run(db, next, evt) |> storage)
      case ok {
        True -> drive(db, project, next, ctx)
        False -> end_run(db, next, execution.Failed, "step " <> int.to_string(number) <> " failed: " <> summary, ctx)
      }
    }
  }
}

// Steps that call a model (N11) ----------------------------------------------

/// The most output tokens one summary may use.
const summary_tokens = 400

/// The most a step could spend in tokens: its request's input and all of
/// its output. A local step spends none.
fn step_estimate(db: Connection, project: Project, r: Run, input: json.Json) -> Int {
  case model_request(db, project, r, input) {
    Ok(#(_, _, request)) -> provider.estimate_input(request) + request.max_tokens
    Error(_) -> 0
  }
}

/// The most output tokens one extraction may use.
const extraction_tokens = 4000

/// What a step that calls a model reads.
type ModelStep {
  /// `summarize`: the artifact to summarize.
  SummaryOf(Artifact)
  /// `extract`: the conversation and its messages, as `#(position, id, text)`.
  ExtractFrom(Source, List(#(Int, String, String)))
}

/// The provider and request for a step that calls a model, and what it
/// reads.
fn model_request(
  db: Connection,
  project: Project,
  r: Run,
  input: json.Json,
) -> Result(#(provider.Provider, ModelStep, provider.Request), Failure) {
  let fields = case input {
    json.JObject(f) -> f
    _ -> []
  }
  use #(p, model_id) <- then(providers.find(r.model) |> usage_error)
  case r.action {
    "extract" -> {
      use found <- then(find_source(db, project, text_field(fields, "source")))
      use messages <- then(conversation_messages(db, found))
      let request =
        candidate.request(
          model_id,
          source.alias(found),
          found.title,
          messages,
          text_field(fields, "instructions"),
          extraction_tokens,
        )
      Ok(#(p, ExtractFrom(found, messages), request))
    }
    _ -> {
      use a <- then(find(db, project, text_field(fields, "artifact")))
      let instructions = case text_field(fields, "instructions") {
        "" -> ""
        i -> "\n\nThe author asks: " <> i
      }
      let request =
        provider.Request(
          model: model_id,
          messages: [
            provider.Message(
              provider.System,
              "You summarize material for a novelist. Write two or three plain sentences. Keep names, places and dates. Add nothing that is not in the text.",
            ),
            provider.Message(provider.User, "Title: " <> a.title <> "\n\n" <> a.content <> instructions),
          ],
          output: provider.PlainText,
          tools: [],
          max_tokens: summary_tokens,
        )
      Ok(#(p, SummaryOf(a), request))
    }
  }
}

/// The messages of an imported conversation, as spans and extraction read
/// them. Any other source has no stored text.
fn conversation_messages(db: Connection, found: Source) -> Result(List(#(Int, String, String)), Failure) {
  case found.source_type {
    source.ConversationSource ->
      case store.conversation_of(db, found.id) {
        Ok(#(_, _, _, messages)) -> Ok(list.map(messages, fn(m) { #(m.position, m.id, m.text) }))
        Error(message) -> Error(Storage(message))
      }
    other ->
      Error(Usage(
        source.alias(found)
        <> " is a "
        <> source.type_code(other)
        <> " with no stored text; only an imported conversation can be extracted from",
      ))
  }
}

/// A step that calls a model: ask it, then keep what it gave. The step's
/// tokens are what the provider reported.
fn perform_with_model(db: Connection, project: Project, r: Run, input: json.Json, ctx: Context) -> Result(#(String, Int), Failure) {
  use #(p, step, request) <- then(model_request(db, project, r, input))
  let cancelled = fn() {
    case store.get_run(db, project.id, ids.ByMachineId(r.id)) {
      Ok(now) -> now.status == execution.Cancelled
      Error(_) -> False
    }
  }
  use reply <- then(case provider.call(p, fn(req) { providers.complete(p.id, req) }, request, cancelled) {
    Ok(reply) -> Ok(reply)
    Error(provider.Invalid(m)) -> Error(Usage(m))
    Error(f) -> Error(Refused(provider.failure_text(f)))
  })
  let spent = reply.usage.input_tokens + reply.usage.output_tokens
  case step {
    SummaryOf(a) -> keep_summary(db, project, r, a, reply, ctx) |> then(fn(done) { Ok(#(done, spent)) })
    ExtractFrom(found, messages) ->
      keep_candidates(db, project, r, found, messages, reply, ctx) |> then(fn(done) { Ok(#(done, spent)) })
  }
}

/// `summarize`: keep the answer as a new research note that is unverified
/// and tagged `origin:model`, linked to the original.
fn keep_summary(db: Connection, project: Project, r: Run, a: Artifact, reply: provider.Reply, ctx: Context) -> Result(String, Failure) {
  use summary_text <- then(case reply.content {
    provider.Text(t) ->
      case string.trim(t) {
        "" -> Error(Refused(r.model <> " gave an empty summary"))
        t -> Ok(t)
      }
    _ -> Error(Refused(r.model <> " did not answer with text"))
  })
  use origin <- then(artifact.parse_tag("origin:model") |> usage_error)
  let new =
    artifact.NewArtifact(
      kind: kinds.ResearchNote,
      title: text.truncate("Summary of " <> a.title, 200),
      content: summary_text,
      epistemic: kinds.Unverified,
      canon: kinds.NotApplicable,
      tags: [origin],
      dates: [],
      details: details.none(),
    )
  use #(made, _) <- then(capture(db, project, new, ctx))
  use _ <- then(link(db, made, link.DerivedFrom, a, "summary by " <> r.model, kinds.Unverified, ctx))
  Ok(
    "summarized "
    <> artifact.alias(a)
    <> " as "
    <> artifact.alias(made)
    <> " with "
    <> r.model
    <> case reply.stop {
      provider.TokenLimit -> " (cut at the token limit)"
      provider.Finished -> ""
    },
  )
}

/// `extract` (FR-AI-005): read the reply as untrusted data, and hold each
/// contribution that checks out as a pending candidate for the author.
fn keep_candidates(
  db: Connection,
  project: Project,
  r: Run,
  found: Source,
  messages: List(#(Int, String, String)),
  reply: provider.Reply,
  ctx: Context,
) -> Result(String, Failure) {
  let alias = source.alias(found)
  use data <- then(case reply.content {
    provider.Data(d) -> Ok(d)
    _ -> Error(Refused(r.model <> " did not answer with data"))
  })
  let #(checked, dropped) = candidate.read_reply(data, alias, messages)
  use made <- then(case checked {
    [] -> Ok([])
    _ ->
      store.record_candidates(db, project.id, checked, fn(f, number) {
        candidate.extract(ctx, project.id, number, r.id, r.model, found.id, alias, f, ports.new_id(), ports.new_id())
      })
      |> storage
  })
  let what = case made {
    [] -> "found no candidates in " <> alias
    [one] -> "found 1 candidate in " <> alias <> " (" <> candidate.alias(one) <> ")"
    [first, ..] -> {
      let last = list.fold(made, first, fn(_, c) { c })
      "found "
      <> int.to_string(list.length(made))
      <> " candidates in "
      <> alias
      <> " ("
      <> candidate.alias(first)
      <> " to "
      <> candidate.alias(last)
      <> ")"
    }
  }
  let left_out = case dropped {
    [] -> ""
    [why, ..] -> "; left out " <> int.to_string(list.length(dropped)) <> ", such as " <> text.truncate(why, 160)
  }
  Ok(
    what
    <> " with "
    <> r.model
    <> left_out
    <> case reply.stop {
      provider.TokenLimit -> " (cut at the token limit)"
      provider.Finished -> ""
    },
  )
}

fn end_run(db: Connection, r: Run, to: execution.Status, why: String, ctx: Context) -> Result(Run, Failure) {
  case execution.finish(ctx, r, to, why, ports.new_id()) {
    Error(message) -> Error(Refused(message))
    Ok(#(next, evt)) -> store.save_run(db, next, evt) |> storage |> then(fn(_) { Ok(next) })
  }
}

fn text_field(fields: List(#(String, json.Json)), name: String) -> String {
  case list.key_find(fields, name) {
    Ok(json.JString(t)) -> t
    _ -> ""
  }
}

/// One step: the action on one input, through the same use cases the
/// commands use, so every rule and event is the same.
fn perform(db: Connection, project: Project, action: String, input: json.Json, ctx: Context) -> Result(String, Failure) {
  let fields = case input {
    json.JObject(f) -> f
    _ -> []
  }
  let field = fn(name) { text_field(fields, name) }
  case action {
    "annotate" -> {
      let raw = case list.key_find(fields, "tags") {
        Ok(json.JArray(items)) ->
          list.filter_map(items, fn(i) {
            case i {
              json.JString(t) -> Ok(t)
              _ -> Error(Nil)
            }
          })
        _ -> []
      }
      use a <- then(find(db, project, field("artifact")))
      use tags <- then(list.try_map(raw, artifact.parse_tag) |> usage_error)
      use _ <- then(update(db, a, Changes(None, None, None, tags, []), ctx))
      Ok("tagged " <> artifact.alias(a) <> " with " <> string.join(raw, ", "))
    }
    "link" | "contradict" -> {
      let type_code = case action {
        "contradict" -> "contradicts"
        _ -> field("type")
      }
      use from <- then(find(db, project, field("from")))
      use t <- then(link.parse_type(type_code) |> usage_error)
      use to <- then(find(db, project, field("to")))
      use _ <- then(link(db, from, t, to, field("note"), kinds.Unverified, ctx))
      Ok("linked " <> artifact.alias(from) <> " " <> type_code <> " " <> artifact.alias(to))
    }
    "reclassify" -> {
      use a <- then(find(db, project, field("artifact")))
      use k <- then(kinds.parse_kind(field("kind")) |> usage_error)
      use changed <- then(update(db, a, Changes(None, None, Some(k), [], []), ctx))
      Ok("reclassified " <> artifact.alias(a) <> " as " <> field("kind") <> " (now " <> artifact.alias(changed) <> ")")
    }
    "promote_to_canon" -> {
      use a <- then(find(db, project, field("artifact")))
      use _ <- then(change_canon(db, a, kinds.Approved, field("reason"), ctx))
      Ok("approved " <> artifact.alias(a) <> " as canon")
    }
    other -> Error(Usage(other <> " does not run as a run yet"))
  }
}

/// One line for a run, for lists.
pub fn run_line(r: Run) -> String {
  string.join(
    [
      execution.alias(r),
      string.pad_end(execution.status_code(r.status), 9, " "),
      string.pad_end(r.action, 16, " "),
      string.pad_end(execution.progress(execution.steps_done(r), execution.planned(r)), 12, " "),
      case r.reason {
        "" -> ""
        why -> "  " <> why
      },
    ],
    " ",
  )
  |> string.trim_end
}

/// Find a proposal by `PRP-000001`, `1` or its id.
pub fn find_proposal(db: Connection, project: Project, reference: String) -> Result(Proposal, Failure) {
  case proposal.parse_reference(reference) {
    Error(message) -> Error(Usage(message))
    Ok(r) ->
      case store.get_proposal(db, project.id, r) {
        Ok(found) -> Ok(found)
        Error(message) -> Error(Refused(message))
      }
  }
}

/// Accept, decline or withdraw a proposal. Accepting runs nothing.
pub fn decide_proposal(
  db: Connection,
  project: Project,
  reference: String,
  to: proposal.Status,
  reason: String,
  ctx: Context,
) -> Result(Proposal, Failure) {
  use p <- then(find_proposal(db, project, reference))
  case proposal.decide(ctx, p, to, reason, ports.new_id()) {
    Error(message) ->
      case string.starts_with(message, "a proposal needs") || string.contains(message, "longer than") {
        True -> Error(Usage(message))
        False -> Error(Refused(message))
      }
    Ok(#(next, evt)) ->
      case to, ctx.actor, p.created_by {
        // Accepting or declining an AI tool's proposal is feedback on it
        // (FR-AUT-004); a withdrawal or the author's own proposal is not.
        proposal.Accepted, kinds.Author, by | proposal.Declined, kinds.Author, by if by != "author" -> {
          let kind = case to {
            proposal.Accepted -> feedback.Accepted
            _ -> feedback.Rejected
          }
          let subject = proposal_subject(db, project, next)
          store.save_proposal_with_feedback(db, next, evt, fn(number) {
            feedback.record(ctx, project.id, number, subject, kind, reason, ports.new_id(), ports.new_id())
          })
          |> storage
          |> then(fn(_) { Ok(next) })
        }
        _, _, _ -> store.save_proposal(db, next, evt) |> storage |> then(fn(_) { Ok(next) })
      }
  }
}

/// What feedback on a proposal keeps of it: its targets, why it was made
/// and how it stands.
fn proposal_subject(db: Connection, project: Project, p: Proposal) -> feedback.Subject {
  feedback.Subject(
    kind: "proposal",
    id: p.id,
    alias: proposal.alias(p),
    action: p.action,
    suggested_by: p.created_by,
    context: json.JObject([
      #("targets", json.JArray(list.map(proposal_targets(db, project, p), json.JString))),
      #("motivation", json.JString(p.motivation)),
      #("status", json.JString(proposal.status_code(p.status))),
    ]),
  )
}

/// What feedback on a run keeps of it: its targets, authority and outcome.
fn run_subject(db: Connection, project: Project, r: Run) -> feedback.Subject {
  feedback.Subject(
    kind: "run",
    id: r.id,
    alias: execution.alias(r),
    action: r.action,
    suggested_by: r.created_by,
    context: json.JObject([
      #(
        "targets",
        json.JArray(
          list.map(r.targets, fn(id) {
            case store.get(db, project.id, ids.ByMachineId(id)) {
              Ok(a) -> json.JString(artifact.alias(a))
              Error(_) -> json.JString(id)
            }
          }),
        ),
      ),
      #("authorized_by", json.JString(r.authorized_by)),
      #("status", json.JString(execution.status_code(r.status))),
      #("reason", json.JString(r.reason)),
    ]),
  )
}

/// Feedback the author gives on an AI tool's proposal or run (FR-AUT-004).
/// Accepting or declining a proposal records accepted or rejected by
/// itself, so those are given here only for runs.
pub fn give_feedback(
  db: Connection,
  project: Project,
  reference: String,
  kind_code: String,
  note: String,
  ctx: Context,
) -> Result(Feedback, Failure) {
  use kind <- then(feedback.parse_kind(kind_code) |> usage_error)
  let upper = string.uppercase(string.trim(reference))
  use #(subject, targets) <- then(case string.starts_with(upper, "PRP"), string.starts_with(upper, "RUN") {
    True, _ -> {
      use p <- then(find_proposal(db, project, reference))
      let shown = proposal.alias(p)
      use _ <- then(case kind, p.status {
        feedback.Accepted, _ | feedback.Rejected, _ ->
          Error(Refused("accept or decline " <> shown <> " to record that; the decision is the feedback"))
        _, proposal.Accepted -> Ok(Nil)
        _, other ->
          Error(Refused(
            shown
            <> " is "
            <> proposal.status_code(other)
            <> "; feedback that it was "
            <> feedback.kind_code(kind)
            <> " is for an accepted proposal",
          ))
      })
      use _ <- then(case kind, store.list_feedback(db, project.id, "revoked", p.id) {
        _, Error(message) -> Error(Storage(message))
        feedback.Revoked, Ok([_, ..]) -> Error(Refused(shown <> " was revoked already"))
        _, Ok(_) -> Ok(Nil)
      })
      Ok(#(proposal_subject(db, project, p), p.targets))
    }
    False, True -> {
      use r <- then(find_run(db, project, reference))
      let shown = execution.alias(r)
      use _ <- then(case kind, r.finished_at {
        feedback.Revoked, _ -> Error(Refused("revoked is for an accepted proposal, not a run"))
        _, "" -> Error(Refused(shown <> " has not finished; give feedback once it has"))
        _, _ -> Ok(Nil)
      })
      Ok(#(run_subject(db, project, r), r.targets))
    }
    False, False -> Error(Usage("feedback is on a proposal (PRP-000001) or a run (RUN-000001), not " <> reference))
  })
  use _ <- then(case subject.suggested_by {
    "author" -> Error(Refused(subject.alias <> " is the author's own; feedback is on what AI tools suggest"))
    _ -> Ok(Nil)
  })
  store.record_feedback(db, project.id, targets, fn(number) {
    feedback.record(ctx, project.id, number, subject, kind, note, ports.new_id(), ports.new_id())
  })
  |> then_feedback
}

fn then_feedback(outcome: Result(Feedback, String)) -> Result(Feedback, Failure) {
  case outcome {
    Ok(f) -> Ok(f)
    Error(message) ->
      case string.starts_with(message, "only the author") {
        True -> Error(Refused(message))
        False ->
          case string.contains(message, "needs a note") || string.contains(message, "longer than") {
            True -> Error(Usage(message))
            False -> Error(Storage(message))
          }
      }
  }
}

pub fn find_feedback(db: Connection, project: Project, reference: String) -> Result(Feedback, Failure) {
  use r <- then(feedback.parse_reference(reference) |> usage_error)
  store.get_feedback(db, project.id, r) |> refused
}

/// A project's feedback; `kind` a code or "" for all; `about` a proposal
/// or run reference, or "" for all.
pub fn list_feedback(db: Connection, project: Project, kind: String, about: String) -> Result(List(Feedback), Failure) {
  use wanted <- then(case string.trim(kind) {
    "" -> Ok("")
    code -> feedback.parse_kind(code) |> usage_error |> then(fn(k) { Ok(feedback.kind_code(k)) })
  })
  let upper = string.uppercase(string.trim(about))
  use subject_id <- then(case upper, string.starts_with(upper, "RUN") {
    "", _ -> Ok("")
    _, True -> find_run(db, project, about) |> then(fn(r) { Ok(r.id) })
    _, False -> find_proposal(db, project, about) |> then(fn(p) { Ok(p.id) })
  })
  store.list_feedback(db, project.id, wanted, subject_id) |> storage
}

/// One line: `FBK-000001  modified  PRP-000001 link by agent:helper: note`.
pub fn feedback_line(f: Feedback) -> String {
  feedback.alias(f)
  <> "  "
  <> string.pad_end(feedback.kind_code(f.kind), 9, " ")
  <> " "
  <> f.subject.alias
  <> " "
  <> f.subject.action
  <> " by "
  <> f.subject.suggested_by
  <> case f.note {
    "" -> ""
    n -> ": " <> n
  }
}

/// A project's proposals; `status` is a code or "" for all.
pub fn list_proposals(db: Connection, project: Project, status: String) -> Result(List(Proposal), Failure) {
  use wanted <- then(case string.trim(status) {
    "" -> Ok(None)
    code -> proposal.parse_status(code) |> usage_error |> then(fn(st) { Ok(Some(proposal.status_code(st))) })
  })
  store.list_proposals(db, project.id, wanted) |> storage
}

/// The aliases of a proposal's targets, in order.
pub fn proposal_targets(db: Connection, project: Project, p: Proposal) -> List(String) {
  list.map(p.targets, fn(id) {
    case store.get(db, project.id, ids.ByMachineId(id)) {
      Ok(a) -> artifact.alias(a)
      Error(_) -> id
    }
  })
}

/// One line for a proposal: `PRP-000001  pending  link  IDE-000001 IDE-000002  why`.
pub fn proposal_line(db: Connection, project: Project, p: Proposal) -> String {
  string.join(
    [
      proposal.alias(p),
      string.pad_end(proposal.status_code(p.status), 9, " "),
      string.pad_end(p.action, 20, " "),
      case proposal_targets(db, project, p) {
        [] -> "-"
        targets -> string.join(targets, " ")
      },
      " " <> p.motivation,
    ],
    "  ",
  )
}

/// The deliberation inbox (FR-DEL-001): pending proposals by section, the
/// artifacts marked candidate for canon, and the latest decisions.
pub type Inbox {
  Inbox(
    sections: List(#(proposal.Section, List(Proposal))),
    candidates: List(Artifact),
    opportunities: List(Opportunity),
    decided: List(Proposal),
  )
}

/// How many decided proposals the inbox shows, newest first.
pub const inbox_decided = 10

pub fn inbox(db: Connection, project: Project) -> Result(Inbox, Failure) {
  use all <- then(store.list_proposals(db, project.id, None) |> storage)
  use candidates <- then(
    list_artifacts(db, project, filter.Filter(..filter.everything(), canon: Some(kinds.Candidate))),
  )
  use open <- then(store.list_opportunities(db, project.id, "open", "") |> storage)
  let pending = list.filter(all, fn(p) { p.status == proposal.Pending })
  let decided =
    all
    |> list.filter(fn(p) { p.status != proposal.Pending })
    |> list.sort(fn(a, b) { string.compare(b.updated_at, a.updated_at) })
    |> list.take(inbox_decided)
  Ok(Inbox(
    sections: list.filter_map(proposal.all_sections(), fn(section) {
      case section {
        proposal.Decided -> Error(Nil)
        _ -> Ok(#(section, list.filter(pending, fn(p) { proposal.section(p) == section })))
      }
    }),
    candidates: candidates,
    opportunities: open,
    decided: decided,
  ))
}

/// A proposal as JSON: its snapshot and its targets' aliases.
pub fn proposal_json(db: Connection, project: Project, p: Proposal) -> json.Json {
  let assert json.JObject(fields) = proposal.snapshot(p)
  json.JObject(list.append(fields, [#("target_aliases", json.string_list(proposal_targets(db, project, p)))]))
}

/// A proposal in full, for people.
pub fn proposal_text(db: Connection, project: Project, p: Proposal) -> String {
  let lines = fn(title, items: List(String)) {
    case items {
      [] -> []
      _ -> [title <> ":", ..list.map(items, fn(i) { "  - " <> i })]
    }
  }
  let one = fn(title, value) {
    case value {
      "" -> []
      _ -> [title <> ": " <> value]
    }
  }
  string.join(
    list.flatten([
      [
        proposal.alias(p) <> ": " <> p.action <> " (" <> proposal.status_code(p.status) <> ")",
        "proposed by " <> p.created_by <> " at " <> p.created_at,
        "targets: " <> case proposal_targets(db, project, p) {
          [] -> "none"
          targets -> string.join(targets, ", ")
        },
        "motivation: " <> p.motivation,
      ],
      lines("observations", p.observations),
      one("benefit", p.benefit),
      ["cost: " <> p.cost],
      lines("risks", p.risks),
      ["authorization: " <> p.authorization],
      case p.status {
        proposal.Pending -> ["waiting for the author's decision"]
        st ->
          list.flatten([
            [proposal.status_code(st) <> " by " <> p.decided_by <> " at " <> p.updated_at],
            one("reason", p.reason),
            case st {
              proposal.Accepted -> [
                "it runs when started: nabokov run start " <> p.action <> " --proposal " <> proposal.alias(p),
              ]
              _ -> []
            },
          ])
      },
    ]),
    "\n",
  )
}

// Extraction candidates (N11.3, FR-AI-005) -----------------------------------

pub fn find_candidate(db: Connection, project: Project, reference: String) -> Result(Candidate, Failure) {
  use r <- then(candidate.parse_reference(reference) |> usage_error)
  store.get_candidate(db, project.id, r) |> refused
}

/// A project's candidates; `status` a code or "" for all; `from` a source
/// reference or "" for all.
pub fn list_candidates(db: Connection, project: Project, status: String, from: String) -> Result(List(Candidate), Failure) {
  use wanted <- then(case string.trim(status) {
    "" -> Ok("")
    code -> candidate.parse_status(code) |> usage_error |> then(fn(s) { Ok(candidate.status_code(s)) })
  })
  use source_id <- then(case string.trim(from) {
    "" -> Ok("")
    reference -> find_source(db, project, reference) |> then(fn(s) { Ok(s.id) })
  })
  store.list_candidates(db, project.id, wanted, source_id) |> storage
}

/// Keep a candidate: capture an artifact whose text is the quote, with a
/// span back to the message, and mark the candidate kept. The author may
/// change the kind and the title first ("" keeps the candidate's).
pub fn keep_candidate(
  db: Connection,
  project: Project,
  reference: String,
  kind: String,
  title: String,
  ctx: Context,
) -> Result(#(Candidate, Artifact), Failure) {
  use c <- then(find_candidate(db, project, reference))
  // Check before anything is captured: only the author, only once.
  use _ <- then(candidate.keep(ctx, c, "", "") |> refused)
  use k <- then(case string.trim(kind) {
    "" -> Ok(c.found.kind)
    code -> kinds.parse_kind(code) |> usage_error
  })
  let new =
    artifact.NewArtifact(
      kind: k,
      title: case string.trim(title) {
        "" -> c.found.title
        t -> t
      },
      content: "",
      epistemic: kinds.Unverified,
      canon: kinds.NotApplicable,
      tags: [],
      dates: [],
      details: details.none(),
    )
  let ask =
    SpanAsk(
      c.source_id,
      span.Request(
        message: Some(c.found.position),
        start: Some(c.found.start),
        end: Some(c.found.end),
        quote: Some(c.found.quote),
        locator: None,
      ),
    )
  use #(made, _, _) <- then(capture_with_spans(db, project, new, [ask], ctx))
  use #(next, evt) <- then(candidate.keep(ctx, c, made.id, ports.new_id()) |> refused)
  case store.save_candidate(db, next, evt) {
    Ok(_) -> Ok(#(next, made))
    Error(message) ->
      Error(Storage(artifact.alias(made) <> " was captured, but " <> candidate.alias(c) <> " could not be marked kept: " <> message))
  }
}

/// Discard a candidate, with a reason. It stays listed.
pub fn discard_candidate(db: Connection, project: Project, reference: String, reason: String, ctx: Context) -> Result(Candidate, Failure) {
  use c <- then(find_candidate(db, project, reference))
  use #(next, evt) <- then(case candidate.discard(ctx, c, reason, ports.new_id()) {
    Ok(done) -> Ok(done)
    Error(message) ->
      case string.contains(message, "needs a reason") || string.contains(message, "longer than") {
        True -> Error(Usage(message))
        False -> Error(Refused(message))
      }
  })
  store.save_candidate(db, next, evt) |> storage |> then(fn(_) { Ok(next) })
}

/// One line for a candidate: alias, status, kind, title and where it is.
pub fn candidate_line(c: Candidate) -> String {
  candidate.alias(c)
  <> "  "
  <> string.pad_end(candidate.status_code(c.status), 9, " ")
  <> " "
  <> string.pad_end(kinds.kind_code(c.found.kind), 18, " ")
  <> " "
  <> c.found.title
  <> "  ("
  <> c.source_alias
  <> " message "
  <> int.to_string(c.found.position)
  <> ")"
}

// Creative opportunities (N11.5, FR-DEL-002, FR-DEL-003) ----------------------

/// What one discovery made: the new opportunities, the groups left out as
/// too common, and how many more pairs scored than were kept.
pub type Discovered {
  Discovered(made: List(Opportunity), too_common: List(opportunity.Basis), more: Int)
}

/// Look for pairs of artifacts that share entities, sources, themes or
/// dates and are not yet linked or found (FR-DEL-003), and record each as
/// an open opportunity for the author to accept or dismiss (FR-DEL-002).
/// Rejected and superseded canon is left out; an agent needs at least the
/// propose level and does not see private material unless the author
/// allows it (FR-AUT-005).
pub fn discover_opportunities(db: Connection, project: Project, ctx: Context) -> Result(Discovered, Failure) {
  use level <- then(store.autonomy_level(db, project.id) |> storage)
  use _ <- then(autonomy.may_propose(level, ctx.actor) |> refused)
  use withheld <- then(case ctx.actor {
    kinds.Author -> Ok([])
    _ -> withheld_from_agents(db, project.id)
  })
  use #(facts, inputs) <- then(opportunity_facts(db, project, withheld))
  let discovery = opportunity.discover(facts, inputs.known)
  use made <- then(
    store.record_opportunities(db, project.id, discovery.found, fn(found, number) {
      opportunity.record(ctx, project.id, number, found, ports.new_id(), ports.new_id())
    })
    |> storage,
  )
  Ok(Discovered(made: made, too_common: discovery.too_common, more: discovery.more))
}

/// What the rules know of each artifact (rejected and superseded canon and
/// `withheld` ids left out), in number order, with the inputs they came from.
fn opportunity_facts(
  db: Connection,
  project: Project,
  withheld: List(String),
) -> Result(#(List(opportunity.Facts), store.OpportunityInputs), Failure) {
  use artifacts <- then(store.list_artifacts(db, project.id, "") |> storage)
  use entities <- then(store.list_entities(db, project.id, "") |> storage)
  use inputs <- then(store.opportunity_inputs(db, project.id) |> storage)
  let labels =
    list.fold(entities, dict.new(), fn(acc, e) {
      dict.insert(acc, e.id, e.name <> " (" <> entity.alias(e) <> ")")
    })
  let facts =
    artifacts
    |> list.filter(fn(a) {
      a.canon != kinds.Rejected && a.canon != kinds.Superseded && !list.contains(withheld, a.id)
    })
    |> list.map(fn(a) {
      opportunity.Facts(
        id: a.id,
        alias: artifact.alias(a),
        title: a.title,
        themes: list.filter_map(a.tags, fn(t) {
          case t.facet == "theme" {
            True -> Ok(t.value)
            False -> Error(Nil)
          }
        }),
        entities: list.filter_map(inputs.mentions, fn(m) {
          case m.0 == a.id, dict.get(labels, m.1) {
            True, Ok(label) -> Ok(#(m.1, label))
            _, _ -> Error(Nil)
          }
        }),
        sources: list.filter_map(inputs.sources, fn(s) {
          case s.0 == a.id {
            True -> Ok(#(s.1, "SRC-" <> ids.format_number(s.2)))
            False -> Error(Nil)
          }
        }),
        dates: list.map(a.dates, fn(d) { #(artifact.dimension_code(d.dimension), d.date) }),
      )
    })
  Ok(#(facts, inputs))
}

pub fn find_opportunity(db: Connection, project: Project, reference: String) -> Result(Opportunity, Failure) {
  use r <- then(opportunity.parse_reference(reference) |> usage_error)
  store.get_opportunity(db, project.id, r) |> refused
}

/// A project's opportunities; `status` a code or "" for all; `about` an
/// artifact reference or "" for all.
pub fn list_opportunities(db: Connection, project: Project, status: String, about: String) -> Result(List(Opportunity), Failure) {
  use wanted <- then(case string.trim(status) {
    "" -> Ok("")
    code -> opportunity.parse_status(code) |> usage_error |> then(fn(s) { Ok(opportunity.status_code(s)) })
  })
  use artifact_id <- then(case string.trim(about) {
    "" -> Ok("")
    reference -> find(db, project, reference) |> then(fn(a) { Ok(a.id) })
  })
  store.list_opportunities(db, project.id, wanted, artifact_id) |> storage
}

fn decide_opportunity(
  db: Connection,
  project: Project,
  reference: String,
  decide: fn(Opportunity) -> Result(#(Opportunity, DomainEvent), String),
) -> Result(Opportunity, Failure) {
  use o <- then(find_opportunity(db, project, reference))
  use #(next, evt) <- then(case decide(o) {
    Ok(done) -> Ok(done)
    Error(message) ->
      case string.contains(message, "needs a reason") || string.contains(message, "longer than") {
        True -> Error(Usage(message))
        False -> Error(Refused(message))
      }
  })
  store.save_opportunity(db, next, evt) |> storage |> then(fn(_) { Ok(next) })
}

/// Accept an opportunity, with an optional note. Nothing is linked: the
/// next step stays the author's.
pub fn accept_opportunity(db: Connection, project: Project, reference: String, note: String, ctx: Context) -> Result(Opportunity, Failure) {
  decide_opportunity(db, project, reference, fn(o) { opportunity.accept(ctx, o, note, ports.new_id()) })
}

/// Dismiss an opportunity, with a reason. It stays listed, and the pair is
/// not found again.
pub fn dismiss_opportunity(db: Connection, project: Project, reference: String, reason: String, ctx: Context) -> Result(Opportunity, Failure) {
  decide_opportunity(db, project, reference, fn(o) { opportunity.dismiss(ctx, o, reason, ports.new_id()) })
}

/// One line for an opportunity: alias, status, score and the pair.
pub fn opportunity_line(o: Opportunity) -> String {
  opportunity.alias(o)
  <> "  "
  <> string.pad_end(opportunity.status_code(o.status), 9, " ")
  <> " score "
  <> int.to_string(o.score)
  <> "  "
  <> o.first.alias
  <> " + "
  <> o.second.alias
  <> "  ("
  <> string.join(list.map(o.bases, fn(b) { opportunity.mechanism_code(b.mechanism) }), ", ")
  <> ")"
}

// Subscriptions (N11.6, FR-DEL-004) -------------------------------------------

/// Have an artifact watch for new material: its `theme:` tags or entities
/// it mentions (all of them when `watch` is empty). Each item of `watch` is
/// `theme:VALUE` or an entity reference. The author only.
pub fn declare_subscription(
  db: Connection,
  project: Project,
  reference: String,
  watch: List(String),
  reason: String,
  ctx: Context,
) -> Result(Subscription, Failure) {
  use a <- then(find(db, project, reference))
  use wanted <- then(
    list.try_map(watch, fn(w) {
      case string.starts_with(string.trim(w), "theme:") {
        True -> Ok(string.trim(w))
        False -> find_entity(db, project, w) |> then(fn(e) { Ok(e.id) })
      }
    }),
  )
  use #(facts, _) <- then(opportunity_facts(db, project, []))
  use target <- then(case list.find(facts, fn(f) { f.id == a.id }) {
    Ok(f) -> Ok(f)
    Error(_) -> Error(Refused(artifact.alias(a) <> " is rejected or superseded canon; it cannot watch for new material"))
  })
  use chosen <- then(subscription.choose(target, wanted) |> refused)
  use since <- then(store.last_event_seq(db, project.id) |> storage)
  // Check the rules first, so a refusal uses no number.
  use _ <- then(
    subscription.declare(ctx, project.id, 0, target, chosen, since, reason, "", "") |> refused,
  )
  store.record_subscription(db, project.id, fn(number) {
    let assert Ok(made) =
      subscription.declare(ctx, project.id, number, target, chosen, since, reason, ports.new_id(), ports.new_id())
    made
  })
  |> storage
}

pub fn find_subscription(db: Connection, project: Project, reference: String) -> Result(Subscription, Failure) {
  use r <- then(subscription.parse_reference(reference) |> usage_error)
  store.get_subscription(db, project.id, r) |> refused
}

/// A project's subscriptions; `status` a code or "" for all; `about` an
/// artifact reference or "" for all.
pub fn list_subscriptions(db: Connection, project: Project, status: String, about: String) -> Result(List(Subscription), Failure) {
  use wanted <- then(case string.trim(status) {
    "" -> Ok("")
    code -> subscription.parse_status(code) |> usage_error |> then(fn(s) { Ok(subscription.status_code(s)) })
  })
  use artifact_id <- then(case string.trim(about) {
    "" -> Ok("")
    reference -> find(db, project, reference) |> then(fn(a) { Ok(a.id) })
  })
  store.list_subscriptions(db, project.id, wanted, artifact_id) |> storage
}

/// Cancel a subscription, with a reason (the author only).
pub fn cancel_subscription(db: Connection, project: Project, reference: String, reason: String, ctx: Context) -> Result(Subscription, Failure) {
  use s <- then(find_subscription(db, project, reference))
  use #(next, evt) <- then(case subscription.cancel(ctx, s, reason, ports.new_id()) {
    Ok(done) -> Ok(done)
    Error(message) ->
      case string.contains(message, "needs a reason") || string.contains(message, "longer than") {
        True -> Error(Usage(message))
        False -> Error(Refused(message))
      }
  })
  store.save_subscription(db, next, evt) |> storage |> then(fn(_) { Ok(next) })
}

// Inferred author preferences (N11.4, FR-AUT-002, FR-AUT-003) -----------------

/// One piece of evidence by reference: `FBK-`, `PRP-` and `RUN-` name
/// feedback, a proposal or a run; anything else is an artifact.
fn evidence_of(db: Connection, project: Project, reference: String) -> Result(inference.Evidence, Failure) {
  let r = string.trim(reference)
  let head = string.uppercase(case string.split(r, "-") {
    [p, _, ..] -> p
    _ -> ""
  })
  case head {
    "FBK" -> find_feedback(db, project, r) |> then(fn(f) { Ok(inference.Evidence("feedback", f.id, feedback.alias(f))) })
    "PRP" -> find_proposal(db, project, r) |> then(fn(x) { Ok(inference.Evidence("proposal", x.id, proposal.alias(x))) })
    "RUN" -> find_run(db, project, r) |> then(fn(x) { Ok(inference.Evidence("run", x.id, execution.alias(x))) })
    _ -> find(db, project, r) |> then(fn(a) { Ok(inference.Evidence("artifact", a.id, artifact.alias(a))) })
  }
}

fn item_refs(db: Connection, project: Project, references: List(String)) -> Result(List(inference.ItemRef), Failure) {
  list.try_map(references, fn(r) {
    use item <- then(find_author_item(db, project, r))
    case author.is_removed(item) {
      True -> Error(Refused(author.alias(item) <> " was removed; an inference cannot differ from it"))
      False -> Ok(inference.ItemRef(item.id, author.alias(item)))
    }
  })
}

fn inference_rule(outcome: Result(a, String)) -> Result(a, Failure) {
  case outcome {
    Ok(v) -> Ok(v)
    Error(message) ->
      case
        string.contains(message, "needs a reason") || string.contains(message, "longer than")
        || string.starts_with(message, "an inference needs") || string.starts_with(message, "unknown")
        || string.starts_with(message, "an inference names at most")
      {
        True -> Error(Usage(message))
        False -> Error(Refused(message))
      }
  }
}

/// Record an inference about the author, with its evidence (an AI tool or
/// the program, never the author).
pub fn infer_preference(
  db: Connection,
  project: Project,
  kind: String,
  item_text: String,
  scope: String,
  evidence: List(String),
  differs_from: List(String),
  ctx: Context,
) -> Result(Inference, Failure) {
  use k <- then(author.parse_kind(kind) |> usage_error)
  use level <- then(store.autonomy_level(db, project.id) |> storage)
  use _ <- then(case ctx.actor {
    // The author's own word goes in author add; infer says so below.
    kinds.Author -> Ok(Nil)
    _ -> autonomy.may_propose(level, ctx.actor) |> refused
  })
  use ev <- then(list.try_map(evidence, evidence_of(db, project, _)))
  use _ <- then(case ctx.actor {
    kinds.Author -> Ok(Nil)
    _ -> {
      use allowed <- then(agents_may_read_private(db, project))
      use private <- then(private_ids(db, project))
      case allowed || !list.any(ev, fn(e) { e.kind == "artifact" && list.contains(private, e.id) }) {
        True -> Ok(Nil)
        False ->
          Error(Refused(
            "a piece of evidence is private material, and the author has not allowed AI tools to read it (FR-AUT-005)",
          ))
      }
    }
  })
  use refs <- then(item_refs(db, project, differs_from))
  use rejected <- then(store.list_inferences(db, project.id, "rejected") |> storage)
  let rejected = list.map(rejected, fn(r) { #(inference.alias(r), r.text, r.reason) })
  // Check the rules first, so a refusal uses no number.
  use _ <- then(inference.infer(ctx, project.id, 0, k, item_text, scope, ev, refs, rejected, "", "") |> inference_rule)
  store.record_inference(db, project.id, fn(number) {
    inference.infer(ctx, project.id, number, k, item_text, scope, ev, refs, rejected, ports.new_id(), ports.new_id())
  })
  |> storage
}

pub fn find_inference(db: Connection, project: Project, reference: String) -> Result(Inference, Failure) {
  use r <- then(inference.parse_reference(reference) |> usage_error)
  store.get_inference(db, project.id, r) |> refused
}

/// A project's inferences; `status` a code or "" for all.
pub fn list_inferences(db: Connection, project: Project, status: String) -> Result(List(Inference), Failure) {
  use wanted <- then(case string.trim(status) {
    "" -> Ok("")
    code -> inference.parse_status(code) |> usage_error |> then(fn(s) { Ok(inference.status_code(s)) })
  })
  store.list_inferences(db, project.id, wanted) |> storage
}

/// The author edits a held inference. `differs_from` None keeps it as it
/// is; Some([]) clears it.
pub fn change_inference(
  db: Connection,
  project: Project,
  reference: String,
  kind: Option(String),
  item_text: Option(String),
  scope: Option(String),
  differs_from: Option(List(String)),
  ctx: Context,
) -> Result(Inference, Failure) {
  use i <- then(find_inference(db, project, reference))
  use k <- then(case kind {
    Some(code) -> author.parse_kind(code) |> usage_error |> then(fn(k) { Ok(Some(k)) })
    None -> Ok(None)
  })
  use d <- then(case differs_from {
    Some(refs) -> item_refs(db, project, refs) |> then(fn(r) { Ok(Some(r)) })
    None -> Ok(None)
  })
  use #(next, evt) <- then(
    inference.change(ctx, i, inference.Change(k, item_text, scope, d), ports.new_id()) |> inference_rule,
  )
  store.save_inference(db, next, evt) |> storage |> then(fn(_) { Ok(next) })
}

pub fn reject_inference(db: Connection, project: Project, reference: String, reason: String, ctx: Context) -> Result(Inference, Failure) {
  use i <- then(find_inference(db, project, reference))
  use #(next, evt) <- then(inference.reject(ctx, i, reason, ports.new_id()) |> inference_rule)
  store.save_inference(db, next, evt) |> storage |> then(fn(_) { Ok(next) })
}

pub fn revoke_inference(db: Connection, project: Project, reference: String, reason: String, ctx: Context) -> Result(Inference, Failure) {
  use i <- then(find_inference(db, project, reference))
  use #(next, evt) <- then(inference.revoke(ctx, i, reason, ports.new_id()) |> inference_rule)
  store.save_inference(db, next, evt) |> storage |> then(fn(_) { Ok(next) })
}

/// The author confirms an inference: it becomes a confirmed author item in
/// the author's name, with the inference's kind, text and scope.
pub fn confirm_inference(db: Connection, project: Project, reference: String, ctx: Context) -> Result(#(author.Item, Inference), Failure) {
  use i <- then(find_inference(db, project, reference))
  // Check the rules first.
  use _ <- then(inference.confirm(ctx, i, inference.ItemRef("", ""), "") |> inference_rule)
  store.confirm_inference(db, project.id, fn(number) {
    let item_id = ports.new_id()
    use #(item, item_evt) <- result.try(author.record(ctx, project.id, number, i.kind, i.text, i.scope, item_id, ports.new_id()))
    use #(next, evt) <- result.try(inference.confirm(ctx, i, inference.ItemRef(item_id, author.alias(item)), ports.new_id()))
    Ok(#(item, item_evt, next, evt))
  })
  |> storage
}

/// `INF-000001  held       preference (dialogue): Short chapters`
pub fn inference_line(i: Inference) -> String {
  inference.alias(i)
  <> "  "
  <> string.pad_end(inference.status_code(i.status), 10, " ")
  <> " "
  <> string.replace(author.kind_code(i.kind), "_", " ")
  <> case i.scope {
    "" -> ""
    s -> " (" <> s <> ")"
  }
  <> ": "
  <> i.text
}

/// The shared runtime (spec §20): read the events since it last looked,
/// find the artifacts new material reached, and compare each with every
/// active subscription that is older than the material. What scores enough
/// is recorded as an open opportunity, by the system. Runs after the
/// commands that bring material and on `subscription check`.
pub fn react(db: Connection, project: Project) -> Result(List(Opportunity), Failure) {
  use cursor <- then(store.evaluated_seq(db, project.id) |> storage)
  use last <- then(store.last_event_seq(db, project.id) |> storage)
  use active <- then(store.list_subscriptions(db, project.id, "active", "") |> storage)
  use touched <- then(case active, last > cursor {
    [_, ..], True -> store.touched_since(db, project.id, cursor) |> storage
    _, _ -> Ok([])
  })
  use made <- then(case touched {
    [] -> Ok([])
    _ -> {
      use #(facts, inputs) <- then(opportunity_facts(db, project, []))
      let by_id = list.fold(facts, dict.new(), fn(d, f) { dict.insert(d, f.id, f) })
      let found =
        list.fold(active, #([], inputs.known), fn(acc, s) {
          case dict.get(by_id, s.artifact_id) {
            Error(_) -> acc
            Ok(target) ->
              list.fold(touched, acc, fn(acc, t) {
                let #(found, known) = acc
                case t.1 > s.since_seq, dict.get(by_id, t.0) {
                  True, Ok(new) ->
                    case list.contains(known, opportunity.pair_key(target.id, new.id)) {
                      True -> acc
                      False ->
                        case subscription.evaluate(s, target, new) {
                          Some(f) -> #([f, ..found], [opportunity.pair_key(target.id, new.id), ..known])
                          None -> acc
                        }
                    }
                  _, _ -> acc
                }
              })
          }
        }).0
        |> list.reverse
      let system = context(kinds.System)
      store.record_opportunities(db, project.id, found, fn(f, number) {
        opportunity.record(system, project.id, number, f, ports.new_id(), ports.new_id())
      })
      |> storage
    }
  })
  use _ <- then(store.set_evaluated_seq(db, project.id, last) |> storage)
  Ok(made)
}

/// One line for a subscription: alias, status, the artifact and what it watches.
pub fn subscription_line(s: Subscription) -> String {
  subscription.alias(s)
  <> "  "
  <> string.pad_end(subscription.status_code(s.status), 9, " ")
  <> " "
  <> s.artifact_alias
  <> " watches "
  <> string.join(list.map(s.watch, fn(w) { w.label }), ", ")
}

// Search by meaning (N12.3, FR-SRCH-007; ADR 0014) ---------------------------

/// What `meaning index` did for one model.
pub type MeaningIndexed {
  MeaningIndexed(
    model: String,
    /// Artifacts embedded now: new, or changed since they were embedded.
    embedded: Int,
    /// Artifacts whose vector was already for their current revision.
    current: Int,
    /// Private artifacts left out: the model is not on this computer and
    /// the author has not allowed AI tools to read private material.
    private_left_out: Int,
  )
}

/// How many texts go to the model in one request.
const meaning_batch = 64

/// Embed the project's artifacts that have no vector for their current
/// revision with `model`. Off by default: nothing is embedded until this is
/// asked for.
pub fn index_meaning(db: Connection, project: Project, model: String, ctx: Context) -> Result(MeaningIndexed, Failure) {
  use #(p, model_id) <- then(providers.find_embedding(model) |> usage_error)
  let full = p.id <> "/" <> model_id
  use everything <- then(store.list_artifacts(db, project.id, "") |> storage)
  use rows <- then(store.meaning_rows(db, project.id, full) |> storage)
  use private_ok <- then(case providers.is_local(p.id) {
    True -> Ok(True)
    False -> agents_may_read_private(db, project)
  })
  use private <- then(case private_ok {
    True -> Ok([])
    False -> private_ids(db, project)
  })
  let #(held_back, sendable) = list.partition(everything, fn(a) { list.contains(private, a.id) })
  let fresh =
    rows
    |> list.filter(fn(r) { r.revision == r.current_revision })
    |> list.map(fn(r) { r.artifact_id })
  let wanted = list.filter(sendable, fn(a) { !list.contains(fresh, a.id) })
  use vectors <- then(
    list.sized_chunk(wanted, meaning_batch)
    |> list.try_map(fn(batch) {
      provider.embed(p, providers.embedder(p.id), model_id, list.map(batch, fn(a) { semantic.text_of(a.title, a.content) }))
      |> result.map_error(fn(f) { Refused(full <> ": " <> provider.failure_text(f)) })
    })
    |> result.map(list.flatten),
  )
  let dimensions = case vectors {
    [first, ..] -> list.length(first)
    [] -> 0
  }
  use _ <- then(case list.all(vectors, fn(v) { list.length(v) == dimensions && dimensions > 0 }) || vectors == [] {
    True -> Ok(Nil)
    False -> Error(Refused(full <> " gave vectors of different lengths, or empty ones; nothing was kept"))
  })
  let items =
    list.zip(wanted, vectors)
    |> list.map(fn(pair) { #({ pair.0 }.id, { pair.0 }.revision, semantic.encode(pair.1)) })
  use _ <- then(case items {
    [] -> Ok(Nil)
    _ -> store.save_meanings(db, full, dimensions, items, ctx.now) |> storage
  })
  Ok(MeaningIndexed(full, list.length(wanted), list.length(sendable) - list.length(wanted), list.length(held_back)))
}

/// An artifact found by meaning.
pub type MeaningHit {
  MeaningHit(artifact: Artifact, score: Float)
}

/// The result of a search by meaning, with what it could not look at.
pub type MeaningFound {
  MeaningFound(
    model: String,
    hits: List(MeaningHit),
    /// Artifacts changed since they were embedded: left out until indexed again.
    stale: Int,
    /// Artifacts with no vector for this model at all.
    missing: Int,
  )
}

/// Pick the model for a search: the one named, or the only one indexed.
fn meaning_model(db: Connection, project: Project, model: String) -> Result(String, Failure) {
  case string.trim(model) {
    "" -> {
      use models <- then(store.meaning_models(db, project.id) |> storage)
      case models {
        [] ->
          Error(Usage(
            "nothing is indexed for search by meaning yet; it is off until you run nabokov meaning index --model PROVIDER/MODEL",
          ))
        [#(only, _, _)] -> Ok(only)
        _ ->
          Error(Usage(
            "several models are indexed ("
            <> string.join(list.map(models, fn(m) { m.0 }), ", ")
            <> "); name one with --model",
          ))
      }
    }
    named -> {
      use #(p, model_id) <- then(providers.find_embedding(named) |> usage_error)
      Ok(p.id <> "/" <> model_id)
    }
  }
}

/// The artifacts closest in meaning to `words`, best first. `withheld` are
/// artifacts the caller may not see (private material for an AI tool).
pub fn search_meaning(
  db: Connection,
  project: Project,
  words: String,
  model: String,
  limit: Int,
  withheld: List(String),
) -> Result(MeaningFound, Failure) {
  use _ <- then(case string.trim(words), limit >= 1 && limit <= semantic.max_limit {
    "", _ -> Error(Usage("say what to search for"))
    _, False -> Error(Usage("the limit is a number from 1 to " <> int.to_string(semantic.max_limit)))
    _, True -> Ok(Nil)
  })
  use full <- then(meaning_model(db, project, model))
  use #(p, model_id) <- then(providers.find_embedding(full) |> usage_error)
  use rows <- then(store.meaning_rows(db, project.id, full) |> storage)
  use _ <- then(case rows {
    [] ->
      Error(Usage(
        "nothing is indexed with " <> full <> " yet; run nabokov meaning index --model " <> full <> " first",
      ))
    _ -> Ok(Nil)
  })
  use query <- then(
    provider.embed(p, providers.embedder(p.id), model_id, [string.trim(words)])
    |> result.map_error(fn(f) { Refused(full <> ": " <> provider.failure_text(f)) }),
  )
  use query <- then(case query {
    [v] -> Ok(v)
    _ -> Error(Refused(full <> " gave no vector for the query"))
  })
  let #(current, stale) = list.partition(rows, fn(r) { r.revision == r.current_revision })
  let entries =
    current
    |> list.filter(fn(r) { !list.contains(withheld, r.artifact_id) })
    |> list.filter_map(fn(r) {
      semantic.decode(r.vector) |> result.map(fn(v) { semantic.Entry(r.artifact_id, r.revision, v) })
    })
  let ranked = semantic.rank(query, entries, limit)
  use hits <- then(
    list.try_map(ranked, fn(h) {
      store.get(db, project.id, ids.ByMachineId(h.artifact_id))
      |> storage
      |> result.map(fn(a) { MeaningHit(a, h.score) })
    }),
  )
  use total <- then(store.count_artifacts(db, project.id) |> storage)
  Ok(MeaningFound(full, hits, list.length(stale), int.max(0, total - list.length(rows))))
}

/// Per indexed model: how many artifacts have a vector, how many of those
/// are current, and how many artifacts have none.
pub fn meaning_status(db: Connection, project: Project) -> Result(List(#(String, Int, Int, Int)), Failure) {
  use models <- then(store.meaning_models(db, project.id) |> storage)
  use total <- then(store.count_artifacts(db, project.id) |> storage)
  Ok(list.map(models, fn(m) { #(m.0, m.2, m.1 - m.2, int.max(0, total - m.1)) }))
}

/// Drop a model's index for the project: it is derived data, and can be
/// built again. How many vectors were removed.
pub fn drop_meaning(db: Connection, project: Project, model: String) -> Result(Int, Failure) {
  use #(p, model_id) <- then(providers.find_embedding(model) |> usage_error)
  store.drop_meanings(db, project.id, p.id <> "/" <> model_id) |> storage
}

pub fn meaning_hit_json(h: MeaningHit) -> json.Json {
  json.JObject([
    #("artifact_id", json.JString(h.artifact.id)),
    #("alias", json.JString(artifact.alias(h.artifact))),
    #("title", json.JString(h.artifact.title)),
    #("kind", json.JString(kinds.kind_code(h.artifact.kind))),
    #("score", json.JFloat(int.to_float(float.round(h.score *. 1000.0)) /. 1000.0)),
  ])
}

pub fn meaning_found_json(f: MeaningFound) -> json.Json {
  json.JObject([
    #("model", json.JString(f.model)),
    #("hits", json.JArray(list.map(f.hits, meaning_hit_json))),
    #("stale", json.JInt(f.stale)),
    #("missing", json.JInt(f.missing)),
  ])
}
