//// Rebuild current state from the event log (FR-EVT-005) and compare it
//// with the stored state. Pure: the app reads the events and the stored
//// rows; this module folds the events and lists every difference.
////
//// Supported event types: ArtifactCaptured, ArtifactRevised,
//// ArtifactClassified, ArtifactTagged, ArtifactUntagged,
//// CanonDecisionRecorded, ArtifactDetailsChanged (artifacts), and
//// ArtifactLinked, ArtifactUnlinked (links). Other events do not change
//// these records and are skipped.

import gleam/dict.{type Dict}
import gleam/int
import gleam/list
import gleam/string
import nabokov_core/json.{type Json, JArray, JNull, JObject, JString}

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
    artifacts: Dict(String, List(#(String, Json))),
    /// Link id to whether it is still open.
    links: Dict(String, Bool),
    applied: Int,
    problems: List(String),
  )
}

pub fn run(events: List(Logged)) -> State {
  list.fold(events, State(dict.new(), dict.new(), 0, []), apply)
}

fn apply(state: State, e: Logged) -> State {
  case e.event_type {
    "ArtifactCaptured" ->
      case e.payload {
        JObject(fields) ->
          applied(State(
            ..state,
            artifacts: dict.insert(state.artifacts, e.aggregate_id, keep(fields)),
          ))
        _ -> problem(state, e, "payload is not an object")
      }
    "ArtifactRevised" ->
      change(state, e, fn(fields) {
        set_from(fields, e.payload, [#("revision", "revision"), #("title", "title"), #("content", "content"), #("content_hash", "content_hash")])
      })
    "ArtifactClassified" -> change(state, e, fn(fields) { set_from(fields, e.payload, [#("kind", "to")]) })
    "CanonDecisionRecorded" -> change(state, e, fn(fields) { set_from(fields, e.payload, [#("canon_status", "to")]) })
    "ArtifactDetailsChanged" ->
      change(state, e, fn(fields) {
        case get(e.payload, "changed") {
          Ok(JObject(changed)) -> Ok(list.fold(changed, fields, fn(acc, c) { set(acc, c.0, c.1) }))
          _ -> Error("no changed object")
        }
      })
    "ArtifactTagged" ->
      change(state, e, fn(fields) {
        case get(e.payload, "added"), get_list(fields, "tags") {
          Ok(JArray(added)), Ok(tags) -> Ok(set(fields, "tags", JArray(list.append(tags, added))))
          _, _ -> Error("no added tags")
        }
      })
    "ArtifactUntagged" ->
      change(state, e, fn(fields) {
        case get(e.payload, "removed"), get_list(fields, "tags") {
          Ok(JArray(removed)), Ok(tags) ->
            Ok(set(fields, "tags", JArray(list.filter(tags, fn(t) { !list.contains(removed, t) }))))
          _, _ -> Error("no removed tags")
        }
      })
    "ArtifactLinked" ->
      case get(e.payload, "link_id") {
        Ok(JString(id)) -> applied(State(..state, links: dict.insert(state.links, id, True)))
        _ -> problem(state, e, "no link id")
      }
    "ArtifactUnlinked" ->
      case get(e.payload, "link_id") {
        Ok(JString(id)) ->
          case dict.get(state.links, id) {
            Ok(True) -> applied(State(..state, links: dict.insert(state.links, id, False)))
            Ok(False) -> problem(state, e, "closes link " <> id <> " twice")
            Error(Nil) -> problem(state, e, "closes link " <> id <> " that no event opened")
          }
        _ -> problem(state, e, "no link id")
      }
    _ -> state
  }
}

fn change(
  state: State,
  e: Logged,
  f: fn(List(#(String, Json))) -> Result(List(#(String, Json)), String),
) -> State {
  case dict.get(state.artifacts, e.aggregate_id) {
    Error(Nil) -> problem(state, e, "changes an artifact that no event captured")
    Ok(fields) ->
      case f(fields) {
        Ok(next) -> applied(State(..state, artifacts: dict.insert(state.artifacts, e.aggregate_id, next)))
        Error(message) -> problem(state, e, message)
      }
  }
}

fn applied(state: State) -> State {
  State(..state, applied: state.applied + 1)
}

fn problem(state: State, e: Logged, message: String) -> State {
  State(..state, problems: [
    "event " <> int.to_string(e.seq) <> " (" <> e.event_type <> "): " <> message,
    ..state.problems
  ])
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
  let stored = dict.from_list(stored_artifacts)
  let artifact_ids =
    list.unique(list.append(dict.keys(state.artifacts), list.map(stored_artifacts, fn(p) { p.0 })))
    |> list.sort(string.compare)
  let artifact_diffs =
    list.flat_map(artifact_ids, fn(id) {
      case dict.get(state.artifacts, id), dict.get(stored, id) {
        Ok(_), Error(Nil) -> ["artifact " <> id <> ": in the events but not stored"]
        Error(Nil), Ok(s) -> [name(s, id) <> ": stored but no event captured it"]
        Ok(replayed), Ok(JObject(fields) as snapshot) ->
          list.filter_map(artifact_fields(), fn(field) {
            let a = normal(field, value_of(replayed, field))
            let b = normal(field, value_of(fields, field))
            case a == b {
              True -> Error(Nil)
              False ->
                Ok(name(snapshot, id) <> ": " <> field <> " is " <> short(b) <> " but the events give " <> short(a))
            }
          })
        _, _ -> ["artifact " <> id <> ": stored state is not an object"]
      }
    })
  let links = dict.from_list(stored_links)
  let link_ids =
    list.unique(list.append(dict.keys(state.links), list.map(stored_links, fn(p) { p.0 })))
    |> list.sort(string.compare)
  let link_diffs =
    list.filter_map(link_ids, fn(id) {
      case dict.get(state.links, id), dict.get(links, id) {
        Ok(a), Ok(b) if a == b -> Error(Nil)
        Ok(a), Ok(_) -> Ok("link " <> id <> ": stored " <> open_word(!a) <> " but the events leave it " <> open_word(a))
        Ok(_), Error(Nil) -> Ok("link " <> id <> ": in the events but not stored")
        Error(Nil), _ -> Ok("link " <> id <> ": stored but no event made it")
      }
    })
  list.flatten([list.reverse(state.problems), artifact_diffs, link_diffs])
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

/// Tags are a set; everything else compares as written.
fn normal(field: String, value: Json) -> String {
  case field, value {
    "tags", JArray(items) ->
      json.to_string(JArray(list.map(list.sort(list.unique(list.map(items, json.to_string)), string.compare), JString)))
    _, _ -> json.to_string(value)
  }
}

fn short(text: String) -> String {
  case string.length(text) > 60 {
    True -> string.slice(text, 0, 57) <> "..."
    False -> text
  }
}
