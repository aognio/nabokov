//// The guard on what leaves for an AI tool (FR-AUT-005).
////
//// Every MCP answer about a project passes through `scrub` with the ids of
//// the private artifacts the tool may not see. A JSON object that names
//// one of them, in `id` or in any field ending in `_id`, is private, and so
//// is an object holding a private object. Private elements are dropped from
//// arrays and counted; if the answer itself is private, nothing of it is
//// sent. Working on every answer, rather than tool by tool, means a new
//// tool cannot forget the rule.

import gleam/list
import gleam/string
import glust_json.{type Json, Array, Object, String}

pub type Scrubbed {
  /// What may be sent, and how many private elements were dropped.
  Kept(value: Json, dropped: Int)
  /// The answer is itself private material.
  Private
}

pub fn scrub(value: Json, private_ids: List(String)) -> Scrubbed {
  case private_ids {
    [] -> Kept(value, 0)
    _ -> walk(value, private_ids)
  }
}

fn walk(value: Json, ids: List(String)) -> Scrubbed {
  case value {
    Array(items) -> {
      let #(kept, dropped) =
        list.fold(items, #([], 0), fn(acc, item) {
          case walk(item, ids) {
            Private -> #(acc.0, acc.1 + 1)
            Kept(v, n) -> #([v, ..acc.0], acc.1 + n)
          }
        })
      Kept(Array(list.reverse(kept)), dropped)
    }
    Object(fields) ->
      case list.any(fields, fn(f) { names_private(f, ids) }) {
        True -> Private
        False -> walk_fields(fields, ids, [], 0)
      }
    other -> Kept(other, 0)
  }
}

fn walk_fields(fields: List(#(String, Json)), ids: List(String), done: List(#(String, Json)), dropped: Int) -> Scrubbed {
  case fields {
    [] -> Kept(Object(list.reverse(done)), dropped)
    [#(key, value), ..rest] ->
      case walk(value, ids) {
        Private -> Private
        Kept(v, n) -> walk_fields(rest, ids, [#(key, v), ..done], dropped + n)
      }
  }
}

fn names_private(field: #(String, Json), ids: List(String)) -> Bool {
  case field {
    #(key, String(value)) -> { key == "id" || string.ends_with(key, "_id") } && list.contains(ids, value)
    _ -> False
  }
}
