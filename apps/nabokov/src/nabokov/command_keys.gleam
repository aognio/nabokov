//// Idempotency keys for commands (FR-EVT-009, N15.3).
////
//// A command that changes something may carry a key. The first time a key
//// is seen, the command runs and its answer is kept under the key, in the
//// same transaction as the changes. A repeat with the same key and the same
//// request gets that answer back and changes nothing. The same key with a
//// different request is refused, because it is almost always a client bug.
////
//// Keys belong to the database, not to a project: `project_create` has no
//// project yet. They are not part of the novel: no events, never exported.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import glust_hash
import glust_json.{type Json}
import glust_sqlite.{type Connection, Text}

/// The longest key accepted, in characters.
pub const max_length = 200

/// What was kept for a key.
pub type Kept {
  Kept(command: String, request_hash: String, answer: String)
}

/// Take `idempotency_key` out of a command's arguments. `Ok(None)` when it
/// is not there; an error when it is not a usable key.
pub fn take_key(arguments: Json) -> Result(#(Option(String), Json), String) {
  case arguments {
    glust_json.Object(fields) ->
      case list.key_find(fields, "idempotency_key") {
        Error(Nil) -> Ok(#(None, arguments))
        Ok(glust_json.String(key)) -> {
          let length = string.length(key)
          case length > 0 && length <= max_length && string.trim(key) == key {
            True ->
              Ok(#(Some(key), glust_json.Object(list.filter(fields, fn(f) { f.0 != "idempotency_key" }))))
            False ->
              Error(
                "idempotency_key must be 1 to 200 characters with no space at either end",
              )
          }
        }
        Ok(_) -> Error("idempotency_key must be a string")
      }
    _ -> Ok(#(None, arguments))
  }
}

/// The same request gives the same hash however its object keys are
/// ordered, so a client that rebuilds the arguments still matches.
pub fn request_hash(command: String, arguments: Json) -> String {
  glust_hash.sha256_text(command <> "\n" <> glust_json.to_string(canonical(arguments)))
}

fn canonical(json: Json) -> Json {
  case json {
    glust_json.Object(fields) ->
      fields
      |> list.map(fn(f) { #(f.0, canonical(f.1)) })
      |> list.sort(fn(a, b) { string.compare(a.0, b.0) })
      |> glust_json.Object
    glust_json.Array(items) -> glust_json.Array(list.map(items, canonical))
    other -> other
  }
}

/// What was kept for `key`, if anything.
pub fn find(db: Connection, key: String) -> Result(Option(Kept), String) {
  case
    glust_sqlite.query(db, "SELECT command, request_hash, answer FROM command_keys WHERE idempotency_key = ?", [
      Text(key),
    ])
  {
    Ok([[Text(command), Text(hash), Text(answer)]]) -> Ok(Some(Kept(command, hash, answer)))
    Ok([]) -> Ok(None)
    Ok(_) -> Error("command_keys: unexpected row")
    Error(glust_sqlite.SqlError(message)) -> Error(message)
  }
}

/// Keep the first answer for `key`. Fails if the key is already kept.
pub fn keep(db: Connection, key: String, kept: Kept, at: String) -> Result(Nil, String) {
  case
    glust_sqlite.execute(
      db,
      "INSERT INTO command_keys (idempotency_key, command, request_hash, answer, created_at) VALUES (?, ?, ?, ?, ?)",
      [Text(key), Text(kept.command), Text(kept.request_hash), Text(kept.answer), Text(at)],
    )
  {
    Ok(_) -> Ok(Nil)
    Error(glust_sqlite.SqlError(message)) -> Error(message)
  }
}
