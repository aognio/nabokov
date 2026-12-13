//// Rebuild current state from the event log (FR-EVT-005) and compare it
//// with the stored state. Pure: the app reads the events and the stored
//// rows; this module folds the events and lists every difference.
////
//// Supported event types: ArtifactCaptured, ArtifactRevised,
//// ArtifactClassified, ArtifactTagged, ArtifactUntagged,
//// CanonDecisionRecorded, ArtifactDetailsChanged (artifacts), and
//// ArtifactLinked, ArtifactUnlinked (links). `material` does the same for
//// sources, conversations, spans and compositions, and `codex` for the
//// author model's items (recorded, changed, removed), action proposals
//// (created, decided), autonomy policies (granted, revoked), execution
//// records (started, resumed, steps, finished) and
//// entities (EntityCreated, EntityNamesChanged), relationships and
//// statements (created, changed, superseded). Other events do not change
//// these records and are skipped.

import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/order
import gleam/string
import nabokov_core/json.{type Json, JArray, JInt, JNull, JObject, JString}
import nabokov_core/plan

/// One logged event, as the app reads it.
pub type Logged {
  Logged(seq: Int, event_type: String, aggregate_id: String, payload: Json)
}

/// The fields of an artifact that events set. Its text, title, kind,
/// statuses, revision, tags, dates and details; not its timestamps, and
/// not its alias, which follows from its kind and number.
pub fn artifact_fields() -> List(String) {
  [
    "kind", "title", "content", "content_hash", "revision", "epistemic_status", "canon_status", "tags",
    "dates", "subtype", "importance", "language", "editorial_status", "metadata",
  ]
}

pub type State {
  State(
    /// Artifact id to its rebuilt fields, sorted by id.
    artifacts: List(#(String, List(#(String, Json)))),
    /// Link id to whether it is still open, sorted by id.
    links: List(#(String, Bool)),
    applied: Int,
    /// Problems with the event that caused each, oldest first.
    problems: List(#(Int, String)),
  )
}

// The events are grouped by artifact (and by link) with one sort, and each
// group is folded on its own. A single fold into a Dict would be quadratic
// under Glust, which copies the whole Dict on every insert (G0.31, G0.33):
// minutes at 50,000 artifacts.

pub fn run(events: List(Logged)) -> State {
  let artifact_groups =
    events
    |> list.filter(fn(e) { is_artifact_event(e.event_type) })
    |> list.sort(fn(x, y) { by_key_then_seq(x.aggregate_id, x.seq, y.aggregate_id, y.seq) })
    |> list.chunk(fn(e) { e.aggregate_id })
    |> list.map(fold_artifact)
  let #(keyed, unkeyed) =
    events
    |> list.filter(fn(e) { e.event_type == "ArtifactLinked" || e.event_type == "ArtifactUnlinked" })
    |> list.partition(fn(e) {
      case get(e.payload, "link_id") {
        Ok(JString(_)) -> True
        _ -> False
      }
    })
  let link_groups =
    keyed
    |> list.map(fn(e) { #(link_id(e), e) })
    |> list.sort(fn(x, y) { by_key_then_seq(x.0, { x.1 }.seq, y.0, { y.1 }.seq) })
    |> list.chunk(fn(pair) { pair.0 })
    |> list.map(fold_link)
  let problems =
    list.flatten([
      list.flat_map(artifact_groups, fn(g) { g.2 }),
      list.flat_map(link_groups, fn(g) { g.2 }),
      list.map(unkeyed, fn(e) { describe(e, "no link id") }),
    ])
    |> list.sort(fn(x, y) { int.compare(x.0, y.0) })
  State(
    artifacts: list.filter_map(artifact_groups, fn(g) {
      case g.0 {
        Some(entry) -> Ok(entry)
        None -> Error(Nil)
      }
    }),
    links: list.filter_map(link_groups, fn(g) {
      case g.0 {
        Some(entry) -> Ok(entry)
        None -> Error(Nil)
      }
    }),
    applied: int.sum(list.map(artifact_groups, fn(g) { g.1 })) + int.sum(list.map(link_groups, fn(g) { g.1 })),
    problems: problems,
  )
}

fn by_key_then_seq(a: String, a_seq: Int, b: String, b_seq: Int) -> order.Order {
  case string.compare(a, b) {
    order.Eq -> int.compare(a_seq, b_seq)
    other -> other
  }
}

fn is_artifact_event(event_type: String) -> Bool {
  list.contains(
    [
      "ArtifactCaptured", "ArtifactRevised", "ArtifactClassified", "CanonDecisionRecorded", "ArtifactDetailsChanged",
      "ArtifactTagged", "ArtifactUntagged",
    ],
    event_type,
  )
}

fn link_id(e: Logged) -> String {
  case get(e.payload, "link_id") {
    Ok(JString(id)) -> id
    _ -> ""
  }
}

fn describe(e: Logged, message: String) -> #(Int, String) {
  #(e.seq, "event " <> int.to_string(e.seq) <> " (" <> e.event_type <> "): " <> message)
}

type Group(a) =
  #(Option(a), Int, List(#(Int, String)))

/// The events of one artifact, oldest first: its fields (if captured), how
/// many events applied, and the problems.
fn fold_artifact(group: List(Logged)) -> Group(#(String, List(#(String, Json)))) {
  let id = case group {
    [first, ..] -> first.aggregate_id
    [] -> ""
  }
  let #(fields, applied, problems) =
    list.fold(group, #(None, 0, []), fn(acc, e) {
      let #(fields, applied, problems) = acc
      case apply(fields, e) {
        Ok(next) -> #(Some(next), applied + 1, problems)
        Error(message) -> #(fields, applied, [describe(e, message), ..problems])
      }
    })
  #(option.map(fields, fn(f) { #(id, f) }), applied, list.reverse(problems))
}

/// The events of one link, oldest first.
fn fold_link(group: List(#(String, Logged))) -> Group(#(String, Bool)) {
  let id = case group {
    [#(first, _), ..] -> first
    [] -> ""
  }
  let #(open, applied, problems) =
    list.fold(group, #(None, 0, []), fn(acc, pair) {
      let #(open, applied, problems) = acc
      let e = pair.1
      case e.event_type, open {
        "ArtifactLinked", _ -> #(Some(True), applied + 1, problems)
        _, Some(True) -> #(Some(False), applied + 1, problems)
        _, Some(False) -> #(open, applied, [describe(e, "closes link " <> id <> " twice"), ..problems])
        _, None -> #(open, applied, [describe(e, "closes link " <> id <> " that no event opened"), ..problems])
      }
    })
  #(option.map(open, fn(o) { #(id, o) }), applied, list.reverse(problems))
}

/// One artifact event on the fields so far (None before it is captured).
fn apply(fields: Option(List(#(String, Json))), e: Logged) -> Result(List(#(String, Json)), String) {
  case e.event_type, fields {
    "ArtifactCaptured", _ ->
      case e.payload {
        JObject(captured) -> Ok(keep(captured))
        _ -> Error("payload is not an object")
      }
    _, None -> Error("changes an artifact that no event captured")
    "ArtifactRevised", Some(f) ->
      set_from(f, e.payload, [#("revision", "revision"), #("title", "title"), #("content", "content"), #("content_hash", "content_hash")])
    "ArtifactClassified", Some(f) -> set_from(f, e.payload, [#("kind", "to")])
    "CanonDecisionRecorded", Some(f) -> set_from(f, e.payload, [#("canon_status", "to")])
    "ArtifactDetailsChanged", Some(f) ->
      case get(e.payload, "changed") {
        Ok(JObject(changed)) -> Ok(list.fold(changed, f, fn(acc, c) { set(acc, c.0, c.1) }))
        _ -> Error("no changed object")
      }
    "ArtifactTagged", Some(f) ->
      case get(e.payload, "added"), get_list(f, "tags") {
        Ok(JArray(added)), Ok(tags) -> Ok(set(f, "tags", JArray(list.append(tags, added))))
        _, _ -> Error("no added tags")
      }
    "ArtifactUntagged", Some(f) ->
      case get(e.payload, "removed"), get_list(f, "tags") {
        Ok(JArray(removed)), Ok(tags) -> Ok(set(f, "tags", JArray(list.filter(tags, fn(t) { !list.contains(removed, t) }))))
        _, _ -> Error("no removed tags")
      }
    _, Some(f) -> Ok(f)
  }
}

fn keep(fields: List(#(String, Json))) -> List(#(String, Json)) {
  list.filter(fields, fn(f) { list.contains(artifact_fields(), f.0) })
}

fn set_from(
  fields: List(#(String, Json)),
  payload: Json,
  pairs: List(#(String, String)),
) -> Result(List(#(String, Json)), String) {
  list.try_fold(pairs, fields, fn(acc, pair) {
    case get(payload, pair.1) {
      Ok(value) -> Ok(set(acc, pair.0, value))
      Error(Nil) -> Error("no " <> pair.1 <> " in the payload")
    }
  })
}

/// Change step `n` of a plan's `steps`.
fn with_step(
  fields: List(#(String, Json)),
  n: Int,
  change: fn(List(#(String, Json))) -> Result(List(#(String, Json)), String),
) -> Result(List(#(String, Json)), String) {
  case get_list(fields, "steps") {
    Error(Nil) -> Error("no steps")
    Ok(steps) ->
      case list.any(steps, fn(s) { get(s, "number") == Ok(JInt(n)) }) {
        False -> Error("no step " <> int.to_string(n))
        True ->
          list.try_map(steps, fn(s) {
            case s, get(s, "number") == Ok(JInt(n)) {
              JObject(step), True -> result_map(change(step), JObject)
              _, _ -> Ok(s)
            }
          })
          |> result_map(fn(steps) { set(fields, "steps", JArray(steps)) })
      }
  }
}

fn set(fields: List(#(String, Json)), key: String, value: Json) -> List(#(String, Json)) {
  case list.any(fields, fn(f) { f.0 == key }) {
    True ->
      list.map(fields, fn(f) {
        case f.0 == key {
          True -> #(key, value)
          False -> f
        }
      })
    False -> list.append(fields, [#(key, value)])
  }
}

fn get(value: Json, key: String) -> Result(Json, Nil) {
  case value {
    JObject(fields) ->
      case list.find(fields, fn(f) { f.0 == key }) {
        Ok(f) -> Ok(f.1)
        Error(Nil) -> Error(Nil)
      }
    _ -> Error(Nil)
  }
}

fn get_list(fields: List(#(String, Json)), key: String) -> Result(List(Json), Nil) {
  case list.find(fields, fn(f) { f.0 == key }) {
    Ok(#(_, JArray(items))) -> Ok(items)
    _ -> Error(Nil)
  }
}

// Comparing -------------------------------------------------------------------

/// Every difference between the replayed state and the stored one:
/// `stored_artifacts` are artifact snapshots by id, `stored_links` link ids
/// with whether they are open. Tags compare as sets. An empty list means
/// replay matches.
pub fn compare(
  state: State,
  stored_artifacts: List(#(String, Json)),
  stored_links: List(#(String, Bool)),
) -> List(String) {
  let artifact_diffs =
    side_by_side(state.artifacts, stored_artifacts)
    |> list.flat_map(fn(item) {
      let #(id, replayed, stored) = item
      case replayed, stored {
        Some(_), None -> ["artifact " <> id <> ": in the events but not stored"]
        None, Some(s) -> [name(s, id) <> ": stored but no event captured it"]
        Some(replayed), Some(JObject(fields) as snapshot) ->
          case canonical(replayed) == canonical(fields) {
            True -> []
            False ->
              list.filter_map(artifact_fields(), fn(field) {
                // Only when the fast check above found a difference. Compare
                // values, not their JSON text: printing every long text was
                // most of the time at 50,000.
                let a = normal(field, value_of(replayed, field))
                let b = normal(field, value_of(fields, field))
                case a == b {
                  True -> Error(Nil)
                  False ->
                    Ok(
                      name(snapshot, id)
                      <> ": "
                      <> field
                      <> " is "
                      <> short(json.to_string(b))
                      <> " but the events give "
                      <> short(json.to_string(a)),
                    )
                }
              })
          }
        _, _ -> ["artifact " <> id <> ": stored state is not an object"]
      }
    })
  let link_diffs =
    side_by_side(state.links, stored_links)
    |> list.filter_map(fn(item) {
      let #(id, replayed, stored) = item
      case replayed, stored {
        Some(a), Some(b) if a == b -> Error(Nil)
        Some(a), Some(_) -> Ok("link " <> id <> ": stored " <> open_word(!a) <> " but the events leave it " <> open_word(a))
        Some(_), None -> Ok("link " <> id <> ": in the events but not stored")
        None, _ -> Ok("link " <> id <> ": stored but no event made it")
      }
    })
  list.flatten([list.map(state.problems, fn(p) { p.1 }), artifact_diffs, link_diffs])
}

/// Pair two lists keyed by id: each id once, in id order, with its value
/// on each side (None where a side lacks it). One sort and one chunk, so it
/// stays linear-ish under Glust.
fn side_by_side(left: List(#(String, a)), right: List(#(String, b))) -> List(#(String, Option(a), Option(b))) {
  list.append(
    list.map(left, fn(p) { #(p.0, 0, Some(p.1), None) }),
    list.map(right, fn(p) { #(p.0, 1, None, Some(p.1)) }),
  )
  |> list.sort(fn(x, y) {
    case string.compare(x.0, y.0) {
      order.Eq -> int.compare(x.1, y.1)
      other -> other
    }
  })
  |> list.chunk(fn(item) { item.0 })
  |> list.map(fn(group) {
    let id = case group {
      [first, ..] -> first.0
      [] -> ""
    }
    let a = list.find_map(group, fn(item) { option.to_result(item.2, Nil) })
    let b = list.find_map(group, fn(item) { option.to_result(item.3, Nil) })
    #(id, option.from_result(a), option.from_result(b))
  })
}

fn open_word(open: Bool) -> String {
  case open {
    True -> "open"
    False -> "closed"
  }
}

fn name(snapshot: Json, id: String) -> String {
  case get(snapshot, "alias") {
    Ok(JString(alias)) -> alias
    _ -> "artifact " <> id
  }
}

fn value_of(fields: List(#(String, Json)), key: String) -> Json {
  case list.find(fields, fn(f) { f.0 == key }) {
    Ok(f) -> f.1
    Error(Nil) -> JNull
  }
}

/// The event-set fields of one artifact in one comparable form: known
/// fields only, nulls dropped (a missing field reads as null), tags as a
/// set, sorted by name. One pass per side, where looking up each field on
/// its own copies the whole field list under Glust (G0.31).
fn canonical(fields: List(#(String, Json))) -> List(#(String, Json)) {
  let known = artifact_fields()
  fields
  |> list.filter(fn(f) { f.1 != JNull && list.contains(known, f.0) })
  |> list.map(fn(f) { #(f.0, normal(f.0, f.1)) })
  |> list.sort(fn(x, y) { string.compare(x.0, y.0) })
}

/// Tags are a set; everything else compares as written.
fn normal(field: String, value: Json) -> Json {
  case field, value {
    "tags", JArray(items) ->
      JArray(list.map(list.sort(list.unique(list.map(items, json.to_string)), string.compare), JString))
    _, _ -> value
  }
}

fn short(text: String) -> String {
  case string.length(text) > 60 {
    True -> string.slice(text, 0, 57) <> "..."
    False -> text
  }
}

// The codex: entities, relationships and statements (N5.9a) ----------------
//
// Each record starts from the full snapshot in its creation event; later
// events set fields. Mentions are checked by the doctor's "mentions match
// events" query, so they are not folded here.

/// The codex rebuilt from events: each record by id with its fields.
pub type Codex {
  Codex(
    entities: List(#(String, List(#(String, Json)))),
    relationships: List(#(String, List(#(String, Json)))),
    statements: List(#(String, List(#(String, Json)))),
    author_items: List(#(String, List(#(String, Json)))),
    proposals: List(#(String, List(#(String, Json)))),
    policies: List(#(String, List(#(String, Json)))),
    runs: List(#(String, List(#(String, Json)))),
    plans: List(#(String, List(#(String, Json)))),
    feedback: List(#(String, List(#(String, Json)))),
    candidates: List(#(String, List(#(String, Json)))),
    opportunities: List(#(String, List(#(String, Json)))),
    subscriptions: List(#(String, List(#(String, Json)))),
    inferences: List(#(String, List(#(String, Json)))),
    applied: Int,
    problems: List(#(Int, String)),
  )
}

/// The stored codex, as snapshots by id: what `compare_codex` checks.
pub type StoredCodex {
  StoredCodex(
    entities: List(#(String, Json)),
    relationships: List(#(String, Json)),
    statements: List(#(String, Json)),
    author_items: List(#(String, Json)),
    proposals: List(#(String, Json)),
    policies: List(#(String, Json)),
    runs: List(#(String, Json)),
    plans: List(#(String, Json)),
    feedback: List(#(String, Json)),
    candidates: List(#(String, Json)),
    opportunities: List(#(String, Json)),
    subscriptions: List(#(String, Json)),
    inferences: List(#(String, Json)),
  )
}

// Sources, conversations, spans and compositions (N5.9a) ---------------------

/// Sources, conversations (their messages), spans and compositions rebuilt
/// from events, by id.
pub type Material {
  Material(
    sources: List(#(String, List(#(String, Json)))),
    conversations: List(#(String, List(#(String, Json)))),
    spans: List(#(String, List(#(String, Json)))),
    compositions: List(#(String, List(#(String, Json)))),
    applied: Int,
    problems: List(#(Int, String)),
  )
}

/// The stored side of `Material`, as snapshots by id. A conversation is
/// `{external_id, format, content_hash, messages}`, keyed by its source id.
pub type StoredMaterial {
  StoredMaterial(
    sources: List(#(String, Json)),
    conversations: List(#(String, Json)),
    spans: List(#(String, Json)),
    compositions: List(#(String, Json)),
  )
}

pub fn material(events: List(Logged)) -> Material {
  // A conversation import registers its source and its messages: two
  // records from one event, each under its own type name.
  let renamed =
    list.flat_map(events, fn(e) {
      case e.event_type {
        "ConversationImported" ->
          case get(e.payload, "source"), e.payload {
            Ok(source), JObject(fields) -> [
              Logged(..e, event_type: "SourceRegistered", payload: source),
              Logged(..e, payload: JObject(list.filter(fields, fn(f) { f.0 != "source" }))),
            ]
            _, _ -> [e]
          }
        "SourceSpanAttached" ->
          case get(e.payload, "span_id") {
            Ok(JString(id)) -> [Logged(..e, aggregate_id: id)]
            _ -> [e]
          }
        _ -> [e]
      }
    })
  let sources = records(renamed, "source", "SourceRegistered", [])
  let conversations = records(renamed, "conversation", "ConversationImported", [])
  let spans = records(renamed, "span", "SourceSpanAttached", [])
  let compositions =
    records(renamed, "composition", "CompositionCreated", [
      "CompositionItemAdded", "CompositionItemMoved", "CompositionItemRemoved", "CompositionItemAnnotated",
      "CompositionItemPinned",
    ])
  let groups = [sources, conversations, spans, compositions]
  Material(
    sources: present(sources),
    conversations: present(conversations),
    spans: present(spans),
    compositions: present(compositions),
    applied: int.sum(list.map(groups, fn(g) { int.sum(list.map(g, fn(r) { r.1 })) })),
    problems: groups
      |> list.flat_map(fn(g) { list.flat_map(g, fn(r) { r.2 }) })
      |> list.sort(fn(x, y) { int.compare(x.0, y.0) }),
  )
}

pub fn compare_material(state: Material, stored: StoredMaterial) -> List(String) {
  list.flatten([
    list.map(state.problems, fn(p) { p.1 }),
    compare_records("source", state.sources, stored.sources),
    compare_records("conversation", state.conversations, stored.conversations),
    compare_records("span", state.spans, stored.spans),
    compare_records("composition", state.compositions, stored.compositions),
  ])
}

/// One composition event on its items: each carries the item as it now is
/// and where it goes.
fn apply_item(fields: List(#(String, Json)), e: Logged) -> Result(List(#(String, Json)), String) {
  case get_list(fields, "items"), get(e.payload, "item"), get(e.payload, "version") {
    Ok(items), Ok(item), Ok(version) -> {
      let count = list.length(items)
      let at = fn(key) {
        case get(e.payload, key) {
          Ok(json.JInt(n)) -> Ok(n)
          _ -> Error("no " <> key <> " in the payload")
        }
      }
      let within = fn(n, top) {
        case n >= 1 && n <= top {
          True -> Ok(n)
          False -> Error("position " <> int.to_string(n) <> " is outside 1 to " <> int.to_string(top))
        }
      }
      let next = case e.event_type {
        "CompositionItemAdded" ->
          at("position")
          |> result_then(within(_, count + 1))
          |> result_map(fn(n) { put_at(items, n, item) })
        "CompositionItemMoved" ->
          case at("from") |> result_then(within(_, count)), at("to") |> result_then(within(_, count)) {
            Ok(from), Ok(to) -> Ok(put_at(drop_at(items, from), to, item))
            Error(m), _ | _, Error(m) -> Error(m)
          }
        "CompositionItemRemoved" -> at("position") |> result_then(within(_, count)) |> result_map(drop_at(items, _))
        _ ->
          at("position")
          |> result_then(within(_, count))
          |> result_map(fn(n) { put_at(drop_at(items, n), n, item) })
      }
      case next {
        Ok(rebuilt) -> Ok(set(set(fields, "items", JArray(rebuilt)), "version", version))
        Error(message) -> Error(message)
      }
    }
    _, _, _ -> Error("no item or version in the payload")
  }
}

fn put_at(items: List(Json), position: Int, item: Json) -> List(Json) {
  let #(before, after) = list.split(items, position - 1)
  list.flatten([before, [item], after])
}

fn drop_at(items: List(Json), position: Int) -> List(Json) {
  let #(before, after) = list.split(items, position - 1)
  list.append(before, list.drop(after, 1))
}

fn result_then(r: Result(a, String), next: fn(a) -> Result(b, String)) -> Result(b, String) {
  case r {
    Ok(v) -> next(v)
    Error(e) -> Error(e)
  }
}

fn result_map(r: Result(a, String), f: fn(a) -> b) -> Result(b, String) {
  case r {
    Ok(v) -> Ok(f(v))
    Error(e) -> Error(e)
  }
}

pub fn codex(events: List(Logged)) -> Codex {
  let entities = records(events, "entity", "EntityCreated", ["EntityNamesChanged"])
  let relationships = records(events, "relationship", "RelationshipRecorded", ["RelationshipChanged", "RelationshipSuperseded"])
  let statements = records(events, "statement", "StatementAsserted", ["StatementChanged", "StatementSuperseded"])
  let author_items = records(events, "author item", "AuthorItemRecorded", ["AuthorItemChanged", "AuthorItemRemoved"])
  let proposals = records(events, "proposal", "ProposalCreated", ["ProposalDecided"])
  let policies = records(events, "policy", "PolicyGranted", ["PolicyRevoked"])
  let runs = records(events, "run", "RunStarted", ["RunResumed", "RunStepRecorded", "RunFinished"])
  let plans = records(events, "plan", "PlanCreated", ["PlanGateApproved", "PlanWaiting", "PlanStepFinished", "PlanFinished"])
  let feedback = records(events, "feedback", "FeedbackRecorded", [])
  let candidates = records(events, "candidate", "CandidateExtracted", ["CandidateKept", "CandidateDiscarded"])
  let opportunities = records(events, "opportunity", "OpportunityFound", ["OpportunityAccepted", "OpportunityDismissed"])
  let subscriptions = records(events, "subscription", "SubscriptionDeclared", ["SubscriptionCancelled"])
  let inferences =
    records(events, "inference", "AuthorInferenceRecorded", [
      "AuthorInferenceChanged", "AuthorInferenceRejected", "AuthorInferenceRevoked", "AuthorInferenceConfirmed",
    ])
  let groups = [
    entities, relationships, statements, author_items, proposals, policies, runs, plans, feedback, candidates, opportunities,
    subscriptions, inferences,
  ]
  Codex(
    entities: present(entities),
    relationships: present(relationships),
    statements: present(statements),
    author_items: present(author_items),
    proposals: present(proposals),
    policies: present(policies),
    runs: present(runs),
    plans: present(plans),
    feedback: present(feedback),
    candidates: present(candidates),
    opportunities: present(opportunities),
    subscriptions: present(subscriptions),
    inferences: present(inferences),
    applied: int.sum(list.map(groups, fn(g) { int.sum(list.map(g, fn(r) { r.1 })) })),
    problems: groups
      |> list.flat_map(fn(g) { list.flat_map(g, fn(r) { r.2 }) })
      |> list.sort(fn(x, y) { int.compare(x.0, y.0) }),
  )
}

fn present(groups: List(Group(#(String, List(#(String, Json)))))) -> List(#(String, List(#(String, Json)))) {
  list.filter_map(groups, fn(g) { option.to_result(g.0, Nil) })
}

fn records(
  events: List(Logged),
  noun: String,
  created: String,
  changes: List(String),
) -> List(Group(#(String, List(#(String, Json))))) {
  events
  |> list.filter(fn(e) { e.event_type == created || list.contains(changes, e.event_type) })
  |> list.sort(fn(x, y) { by_key_then_seq(x.aggregate_id, x.seq, y.aggregate_id, y.seq) })
  |> list.chunk(fn(e) { e.aggregate_id })
  |> list.map(fn(group) {
    let id = case group {
      [first, ..] -> first.aggregate_id
      [] -> ""
    }
    let #(fields, applied, problems) =
      list.fold(group, #(None, 0, []), fn(acc, e) {
        let #(fields, applied, problems) = acc
        case apply_record(noun, created, fields, e) {
          Ok(next) -> #(Some(next), applied + 1, problems)
          Error(message) -> #(fields, applied, [describe(e, message), ..problems])
        }
      })
    #(option.map(fields, fn(f) { #(id, f) }), applied, list.reverse(problems))
  })
}

fn apply_record(
  noun: String,
  created: String,
  fields: Option(List(#(String, Json))),
  e: Logged,
) -> Result(List(#(String, Json)), String) {
  case e.event_type == created, fields {
    True, Some(_) -> Error("creates a " <> noun <> " that an earlier event created")
    True, None ->
      case e.payload {
        JObject(snapshot) -> Ok(snapshot)
        _ -> Error("payload is not an object")
      }
    False, None -> Error("changes a " <> noun <> " that no event created")
    False, Some(f) ->
      case e.event_type {
        "EntityNamesChanged" ->
          case get(e.payload, "added"), get(e.payload, "removed"), get_list(f, "names") {
            Ok(JArray(added)), Ok(JArray(removed)), Ok(names) ->
              Ok(set(f, "names", JArray(list.append(list.filter(names, fn(n) { !list.contains(removed, n) }), added))))
            _, _, _ -> Error("no added or removed names")
          }
        "CompositionItemAdded"
        | "CompositionItemMoved"
        | "CompositionItemRemoved"
        | "CompositionItemAnnotated"
        | "CompositionItemPinned" -> apply_item(f, e)
        "AuthorItemRemoved" -> set_from(f, e.payload, [#("removed", "removed"), #("revision", "revision")])
        "ProposalDecided" ->
          set_from(f, e.payload, [
            #("status", "status"),
            #("reason", "reason"),
            #("decided_by", "decided_by"),
            #("revision", "revision"),
          ])
        "RunResumed" ->
          set_from(f, e.payload, [#("status", "status"), #("running_since", "running_since"), #("revision", "revision")])
        "RunStepRecorded" ->
          case get(e.payload, "step"), get_list(f, "steps") {
            Ok(step), Ok(steps) ->
              set_from(set(f, "steps", JArray(list.append(steps, [step]))), e.payload, [
                #("tokens_used", "tokens_used"),
                #("revision", "revision"),
              ])
            _, _ -> Error("no step, or no steps to add it to")
          }
        "RunFinished" ->
          set_from(f, e.payload, [
            #("status", "status"),
            #("reason", "reason"),
            #("finished_at", "finished_at"),
            #("tokens_used", "tokens_used"),
            #("revision", "revision"),
          ])
        "PlanGateApproved" ->
          case get(e.payload, "step"), get(e.payload, "approved_by") {
            Ok(JInt(n)), Ok(by) ->
              with_step(f, n, fn(step) { Ok(set(step, "approved_by", by)) })
              |> result_then(set_from(_, e.payload, [#("status", "status"), #("revision", "revision")]))
            _, _ -> Error("no step or approved_by")
          }
        "PlanWaiting" -> set_from(set(f, "status", JString("waiting")), e.payload, [#("revision", "revision")])
        "PlanStepFinished" ->
          case get(e.payload, "step") {
            Ok(JInt(n)) ->
              with_step(f, n, fn(step) {
                set_from(step, e.payload, [#("run_id", "run_id"), #("status", "status"), #("reason", "reason")])
              })
              |> result_then(fn(f) { set_from(set(f, "status", JString("open")), e.payload, [#("revision", "revision")]) })
            _ -> Error("no step")
          }
        "PlanFinished" ->
          case get(e.payload, "skipped") {
            Ok(JArray(skipped)) ->
              list.try_fold(skipped, f, fn(acc, n) {
                case n {
                  JInt(n) ->
                    with_step(acc, n, fn(step) {
                      Ok(set(set(step, "status", JString("skipped")), "reason", JString(plan.cancelled_step)))
                    })
                  _ -> Error("a skipped step is not a number")
                }
              })
              |> result_then(set_from(_, e.payload, [
                #("status", "status"),
                #("reason", "reason"),
                #("finished_at", "finished_at"),
                #("revision", "revision"),
              ]))
            _ -> Error("no skipped steps")
          }
        "PolicyRevoked" ->
          set_from(f, e.payload, [#("revoked", "reason"), #("revoked_by", "revoked_by"), #("revision", "revision")])
        "RelationshipSuperseded" | "StatementSuperseded" ->
          set_from(f, e.payload, [#("superseded_by", "superseded_by"), #("revision", "revision")])
        _ ->
          case get(e.payload, "changed") {
            Ok(JObject(changed)) ->
              set_from(list.fold(changed, f, fn(acc, c) { set(acc, c.0, c.1) }), e.payload, [#("revision", "revision")])
            _ -> Error("no changed object")
          }
      }
  }
}

/// Every difference between the rebuilt codex and the stored one. Times of
/// the last change are not compared: no event carries them. Names and
/// evidence compare as sets. An empty list means replay matches.
pub fn compare_codex(state: Codex, stored: StoredCodex) -> List(String) {
  list.flatten([
    list.map(state.problems, fn(p) { p.1 }),
    compare_records("entity", state.entities, stored.entities),
    compare_records("relationship", state.relationships, stored.relationships),
    compare_records("statement", state.statements, stored.statements),
    compare_records("author item", state.author_items, stored.author_items),
    compare_records("proposal", state.proposals, stored.proposals),
    compare_records("policy", state.policies, stored.policies),
    compare_records("run", state.runs, stored.runs),
    compare_records("plan", state.plans, stored.plans),
    compare_records("feedback", state.feedback, stored.feedback),
    compare_records("candidate", state.candidates, stored.candidates),
    compare_records("opportunity", state.opportunities, stored.opportunities),
    compare_records("subscription", state.subscriptions, stored.subscriptions),
    compare_records("inference", state.inferences, stored.inferences),
  ])
}

fn compare_records(
  noun: String,
  rebuilt: List(#(String, List(#(String, Json)))),
  stored: List(#(String, Json)),
) -> List(String) {
  side_by_side(rebuilt, stored)
  |> list.flat_map(fn(item) {
    let #(id, replayed, kept) = item
    case replayed, kept {
      Some(_), None -> [noun <> " " <> id <> ": in the events but not stored"]
      None, Some(s) -> [label(noun, s, id) <> ": stored but no event created it"]
      Some(replayed), Some(JObject(fields) as snapshot) -> {
        let a = comparable(replayed)
        let b = comparable(fields)
        case a == b {
          True -> []
          False ->
            list.append(a, b)
            |> list.map(fn(f) { f.0 })
            |> list.unique
            |> list.sort(string.compare)
            |> list.filter_map(fn(field) {
              let x = value_of(a, field)
              let y = value_of(b, field)
              case x == y {
                True -> Error(Nil)
                False ->
                  Ok(
                    label(noun, snapshot, id)
                    <> ": "
                    <> field
                    <> " is "
                    <> short(json.to_string(y))
                    <> " but the events give "
                    <> short(json.to_string(x)),
                  )
              }
            })
        }
      }
      _, _ -> [noun <> " " <> id <> ": stored state is not an object"]
    }
  })
}

fn label(noun: String, snapshot: Json, id: String) -> String {
  case get(snapshot, "alias") {
    Ok(JString(alias)) -> alias
    _ -> noun <> " " <> id
  }
}

fn comparable(fields: List(#(String, Json))) -> List(#(String, Json)) {
  fields
  |> list.filter(fn(f) { f.0 != "updated_at" })
  |> list.map(fn(f) {
    case f.0, f.1 {
      "names", JArray(items) | "evidence", JArray(items) ->
        #(f.0, JArray(list.map(list.sort(list.unique(list.map(items, json.to_string)), string.compare), JString)))
      _, _ -> f
    }
  })
  |> list.sort(fn(x, y) { string.compare(x.0, y.0) })
}
