//// Source spans (spec §13.2, FR-SRC-006): the exact part of a source an
//// artifact came from.
////
//// In an imported conversation a span names one message and a range of
//// characters in it, `start` to `end` (end not included), counted from 0 in
//// Unicode code points. The quoted text is always taken from the message,
//// never typed in, so it matches the offsets by construction.
////
//// A source with no stored text (a book, an article) has no messages or
//// offsets. A span there can only carry a locator, such as "p. 112", and a
//// quote as the author gave it.

import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import nabokov_core/event.{type Context, type DomainEvent}
import nabokov_core/ids
import nabokov_core/json.{JInt, JNull, JObject, JString}
import nabokov_core/kinds

/// What the author or an agent asked to point at.
pub type Request {
  Request(
    message: Option(Int),
    start: Option(Int),
    end: Option(Int),
    quote: Option(String),
    locator: Option(String),
  )
}

pub fn empty_request() -> Request {
  Request(message: None, start: None, end: None, quote: None, locator: None)
}

/// What the request points into, as the shell found it.
pub type Target {
  /// A conversation, with its messages as `#(position, id, text)`.
  Conversation(source_alias: String, messages: List(#(Int, String, String)))
  /// A source with no stored text.
  NoText(source_alias: String, type_name: String)
}

/// A checked request: where it points and the exact quoted text.
pub type Resolved {
  Resolved(
    message_id: Option(String),
    position: Option(Int),
    start: Option(Int),
    end: Option(Int),
    quote: Option(String),
    locator: Option(String),
  )
}

pub type Span {
  Span(
    id: String,
    project_id: String,
    artifact_id: String,
    source_id: String,
    source_number: Int,
    message_id: Option(String),
    position: Option(Int),
    start: Option(Int),
    end: Option(Int),
    quote: Option(String),
    quote_hash: Option(String),
    locator: Option(String),
    created_by: String,
    created_at: String,
  )
}

pub const max_locator = 200

/// Check a request against what it points into. Refuses rather than
/// guesses: a quote that is not in the message, or is in it twice, is an
/// error, not a pick.
pub fn resolve(target: Target, request: Request) -> Result(Resolved, String) {
  case target {
    NoText(alias, type_name) -> resolve_no_text(alias, type_name, request)
    Conversation(alias, messages) -> resolve_in_conversation(alias, messages, request)
  }
}

fn resolve_no_text(alias: String, type_name: String, request: Request) -> Result(Resolved, String) {
  case request.message, request.start, request.end {
    None, None, None ->
      case request.locator {
        Some(l) ->
          case string.length(l) > max_locator {
            True -> Error("a locator is at most " <> int.to_string(max_locator) <> " characters")
            False -> Ok(Resolved(None, None, None, None, non_empty(request.quote), Some(l)))
          }
        None -> Ok(Resolved(None, None, None, None, non_empty(request.quote), None))
      }
    _, _, _ ->
      Error(
        alias
        <> " is a "
        <> type_name
        <> " with no stored text, so it has no messages or offsets; give a locator such as \"p. 112\" instead",
      )
  }
}

fn resolve_in_conversation(
  alias: String,
  messages: List(#(Int, String, String)),
  request: Request,
) -> Result(Resolved, String) {
  case request.locator {
    Some(_) -> Error("a span in a conversation names a message and offsets, not a locator")
    None ->
      case request.message {
        None -> Error(alias <> " is a conversation: say which message (1 to " <> int.to_string(list.length(messages)) <> ")")
        Some(position) ->
          case list.find(messages, fn(m) { m.0 == position }) {
            Error(_) ->
              Error(
                alias
                <> " has "
                <> plural(list.length(messages), "message")
                <> "; there is no message "
                <> int.to_string(position),
              )
            Ok(#(_, message_id, text)) ->
              case select(text, position, request) {
                Error(e) -> Error(e)
                Ok(#(start, end, quote)) ->
                  Ok(Resolved(Some(message_id), Some(position), Some(start), Some(end), Some(quote), None))
              }
          }
      }
  }
}

/// The range and quoted text inside one message's text.
fn select(text: String, position: Int, request: Request) -> Result(#(Int, Int, String), String) {
  let length = string.length(text)
  let where = "message " <> int.to_string(position)
  case request.start, request.end, non_empty(request.quote) {
    None, None, None -> Ok(#(0, length, text))
    Some(_), None, _ | None, Some(_), _ -> Error("give both start and end, or neither")
    Some(start), Some(end), quote ->
      case start < 0 || end <= start || end > length {
        True ->
          Error(
            "start and end must satisfy 0 <= start < end <= "
            <> int.to_string(length)
            <> " ("
            <> where
            <> " has "
            <> plural(length, "character")
            <> "); got "
            <> int.to_string(start)
            <> " and "
            <> int.to_string(end),
          )
        False -> {
          let found = string.slice(text, start, end - start)
          case quote {
            Some(q) if q != found ->
              Error(
                "the quote does not match the text of "
                <> where
                <> " at "
                <> int.to_string(start)
                <> " to "
                <> int.to_string(end)
                <> ", which is: "
                <> found,
              )
            _ -> Ok(#(start, end, found))
          }
        }
      }
    None, None, Some(q) -> {
      let parts = string.split(text, q)
      case parts {
        [before, _] -> {
          let start = string.length(before)
          Ok(#(start, start + string.length(q), q))
        }
        [_] -> Error("the quote is not in " <> where <> "; it must match the text exactly")
        _ ->
          Error(
            "the quote appears "
            <> int.to_string(list.length(parts) - 1)
            <> " times in "
            <> where
            <> "; give start and end to say which",
          )
      }
    }
  }
}

/// Make the span for an artifact. `quote_hash` is the SHA-256 of the quote,
/// computed by the shell.
pub fn make(
  ctx: Context,
  span_id: String,
  project_id: String,
  artifact_id: String,
  source_id: String,
  source_number: Int,
  resolved: Resolved,
  quote_hash: Option(String),
) -> Span {
  Span(
    id: span_id,
    project_id: project_id,
    artifact_id: artifact_id,
    source_id: source_id,
    source_number: source_number,
    message_id: resolved.message_id,
    position: resolved.position,
    start: resolved.start,
    end: resolved.end,
    quote: resolved.quote,
    quote_hash: quote_hash,
    locator: resolved.locator,
    created_by: kinds.actor_code(ctx.actor),
    created_at: ctx.now,
  )
}

pub fn attached(ctx: Context, event_id: String, s: Span) -> DomainEvent {
  event.new(ctx, event_id, "SourceSpanAttached", s.project_id, s.artifact_id, snapshot(s))
}

pub fn source_alias(s: Span) -> String {
  "SRC-" <> ids.format_number(s.source_number)
}

/// One line for people: `SRC-000002 message 3, 10 to 42: "..."`.
pub fn describe(s: Span) -> String {
  let place = case s.position, s.start, s.end, s.locator {
    Some(p), Some(a), Some(b), _ ->
      " message " <> int.to_string(p) <> ", " <> int.to_string(a) <> " to " <> int.to_string(b)
    _, _, _, Some(l) -> " " <> l
    _, _, _, None -> ""
  }
  let quoted = case s.quote {
    Some(q) -> ": \"" <> q <> "\""
    None -> ""
  }
  source_alias(s) <> place <> quoted
}

pub fn snapshot(s: Span) -> json.Json {
  JObject([
    #("span_id", JString(s.id)),
    #("artifact_id", JString(s.artifact_id)),
    #("source_id", JString(s.source_id)),
    #("source", JString(source_alias(s))),
    #("message_id", maybe_text(s.message_id)),
    #("message", maybe_int(s.position)),
    #("start", maybe_int(s.start)),
    #("end", maybe_int(s.end)),
    #("quote", maybe_text(s.quote)),
    #("quote_hash", maybe_text(s.quote_hash)),
    #("locator", maybe_text(s.locator)),
    #("created_by", JString(s.created_by)),
    #("created_at", JString(s.created_at)),
  ])
}

fn non_empty(value: Option(String)) -> Option(String) {
  case value {
    Some("") -> None
    other -> other
  }
}

fn plural(n: Int, word: String) -> String {
  case n {
    1 -> "1 " <> word
    _ -> int.to_string(n) <> " " <> word <> "s"
  }
}

fn maybe_text(value: Option(String)) -> json.Json {
  case value {
    Some(v) -> JString(v)
    None -> JNull
  }
}

fn maybe_int(value: Option(Int)) -> json.Json {
  case value {
    Some(v) -> JInt(v)
    None -> JNull
  }
}
