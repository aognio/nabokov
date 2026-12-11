//// Sources the author works from (spec FR-SRC-001): a book, an article, an
//// interview, a video, a document or a personal note.
////
//// Sources have their own number series, shown as SRC-000001. Like artifact
//// numbers, a source number is never reused.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import nabokov_core/dates.{type FuzzyDate}
import nabokov_core/event.{type Context, type DomainEvent}
import nabokov_core/ids
import nabokov_core/json.{JInt, JNull, JObject, JString}
import nabokov_core/kinds
import nabokov_core/text

pub type SourceType {
  Book
  Article
  Interview
  Video
  Document
  PersonalNote
  /// An imported conversation (FR-SRC-002); made by `conversation`, never
  /// registered by hand.
  ConversationSource
}

/// The types an author registers by hand. Conversations are imported.
pub fn all_types() -> List(SourceType) {
  [Book, Article, Interview, Video, Document, PersonalNote]
}

pub fn type_code(t: SourceType) -> String {
  case t {
    Book -> "book"
    Article -> "article"
    Interview -> "interview"
    Video -> "video"
    Document -> "document"
    PersonalNote -> "personal_note"
    ConversationSource -> "conversation"
  }
}

pub fn parse_type(code: String) -> Result(SourceType, String) {
  case list.find([ConversationSource, ..all_types()], fn(t) { type_code(t) == code }) {
    Ok(t) -> Ok(t)
    Error(_) ->
      Error(
        "unknown source type: "
        <> code
        <> " (use one of: "
        <> text.join(list.map(all_types(), type_code), ", ")
        <> ")",
      )
  }
}

pub type Source {
  Source(
    id: String,
    project_id: String,
    number: Int,
    title: String,
    source_type: SourceType,
    author: Option(String),
    date: Option(FuzzyDate),
    url: Option(String),
    notes: String,
    created_by: String,
    created_at: String,
  )
}

pub const prefix = "SRC"

pub fn alias(s: Source) -> String {
  prefix <> "-" <> ids.format_number(s.number)
}

/// What the author typed to register a source. Blank optional fields count
/// as missing; nothing is guessed.
pub type Draft {
  Draft(
    title: String,
    source_type: SourceType,
    author: String,
    date: String,
    url: String,
    notes: String,
  )
}

/// Make a source with the given number. Refuses an empty title, a date that
/// does not parse and a URL without http:// or https://.
pub fn register(
  ctx: Context,
  project_id: String,
  number: Int,
  draft: Draft,
  source_id: String,
  event_id: String,
) -> Result(#(Source, DomainEvent), String) {
  let title = string.trim(draft.title)
  let url = string.trim(draft.url)
  case title, parse_date(draft.date), url_ok(url) {
    _, _, _ if draft.source_type == ConversationSource ->
      Error("conversations are imported, not registered: use conversation import")
    "", _, _ -> Error("a source needs a title")
    _, Error(message), _ -> Error(message)
    _, _, False -> Error("a source URL must start with http:// or https://")
    _, Ok(date), True -> {
      let s =
        Source(
          id: source_id,
          project_id: project_id,
          number: number,
          title: title,
          source_type: draft.source_type,
          author: optional(draft.author),
          date: date,
          url: optional(url),
          notes: draft.notes,
          created_by: kinds.actor_code(ctx.actor),
          created_at: ctx.now,
        )
      Ok(#(s, event.new(ctx, event_id, "SourceRegistered", project_id, source_id, snapshot(s))))
    }
  }
}

fn parse_date(input: String) -> Result(Option(FuzzyDate), String) {
  case string.trim(input) {
    "" -> Ok(None)
    trimmed ->
      case dates.parse(trimmed) {
        Ok(d) -> Ok(Some(d))
        Error(message) -> Error(message)
      }
  }
}

fn url_ok(url: String) -> Bool {
  url == "" || string.starts_with(url, "http://") || string.starts_with(url, "https://")
}

fn optional(value: String) -> Option(String) {
  case string.trim(value) {
    "" -> None
    trimmed -> Some(trimmed)
  }
}

/// Accepts `1`, `000001`, `SRC-000001` (any case) or a machine id.
pub type Reference {
  ByNumber(Int)
  ByMachineId(String)
}

pub fn parse_reference(input: String) -> Result(Reference, String) {
  let trimmed = string.trim(input)
  let digits = case text.split_once(trimmed, "-") {
    Ok(#(p, rest)) ->
      case string.uppercase(p) == prefix {
        True -> rest
        False -> trimmed
      }
    Error(_) -> trimmed
  }
  case text.is_digits(digits), ids.is_uuid(trimmed) {
    True, _ ->
      case ids.parse_reference(digits) {
        Ok(ids.ByNumber(n)) -> Ok(ByNumber(n))
        _ -> Error("source numbers start at SRC-000001: " <> input)
      }
    False, True -> Ok(ByMachineId(string.lowercase(trimmed)))
    False, False -> Error("not a source reference: " <> input)
  }
}

pub fn snapshot(s: Source) -> json.Json {
  JObject([
    #("source_id", JString(s.id)),
    #("number", JInt(s.number)),
    #("alias", JString(alias(s))),
    #("title", JString(s.title)),
    #("type", JString(type_code(s.source_type))),
    #("author", maybe(s.author)),
    #("date", case s.date {
      Some(d) -> JString(dates.to_code(d))
      None -> JNull
    }),
    #("url", maybe(s.url)),
    #("notes", JString(s.notes)),
    #("created_by", JString(s.created_by)),
    #("created_at", JString(s.created_at)),
  ])
}

fn maybe(value: Option(String)) -> json.Json {
  case value {
    Some(v) -> JString(v)
    None -> JNull
  }
}
