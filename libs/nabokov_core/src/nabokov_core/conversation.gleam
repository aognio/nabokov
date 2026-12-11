//// Conversations imported from Markdown, plain text or JSON
//// (FR-SRC-002 to FR-SRC-005, FR-SRC-008).
////
//// A conversation is a source of type `conversation` (SRC- numbers) with
//// its messages in order. This module reads Markdown and plain text into
//// messages and checks them; the app reads JSON (it owns the JSON parser)
//// and hands the fields to `from_fields`. Nothing is guessed: a speaker,
//// a time, a title, an id or a URL is kept only when the text gives it.
//// Imported text is data: nothing here looks at what the messages say.
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import nabokov_core/event.{type Context, type DomainEvent}
import nabokov_core/json.{JArray, JInt, JNull, JObject, JString}
import nabokov_core/kinds
import nabokov_core/source.{type Source, ConversationSource, Source}
import nabokov_core/text

pub type Format {
  Markdown
  PlainText
  JsonFormat
}

pub fn format_code(format: Format) -> String {
  case format {
    Markdown -> "markdown"
    PlainText -> "text"
    JsonFormat -> "json"
  }
}

fn format_name(format: Format) -> String {
  case format {
    Markdown -> "Markdown"
    PlainText -> "plain text"
    JsonFormat -> "JSON"
  }
}

pub fn parse_format(code: String) -> Result(Format, String) {
  case string.lowercase(string.trim(code)) {
    "markdown" | "md" -> Ok(Markdown)
    "text" | "txt" | "plain" -> Ok(PlainText)
    "json" -> Ok(JsonFormat)
    other -> Error("unknown conversation format: " <> other <> " (use markdown, text or json)")
  }
}

/// The format from a file name's extension. Content is never sniffed.
pub fn format_for_file(name: String) -> Result(Format, String) {
  let lower = string.lowercase(name)
  case
    string.ends_with(lower, ".md") || string.ends_with(lower, ".markdown"),
    string.ends_with(lower, ".txt") || string.ends_with(lower, ".text"),
    string.ends_with(lower, ".json")
  {
    True, _, _ -> Ok(Markdown)
    _, True, _ -> Ok(PlainText)
    _, _, True -> Ok(JsonFormat)
    _, _, _ -> Error("cannot tell the format of " <> name <> " from its name; give --format markdown, text or json")
  }
}

/// One message as imported. `position` starts at 1.
pub type Message {
  Message(position: Int, speaker: Option(String), sent_at: Option(String), text: String)
}

/// What a file holds, before it is stored.
pub type Parsed {
  Parsed(title: Option(String), external_id: Option(String), url: Option(String), messages: List(Message))
}

// Markdown ------------------------------------------------------------------

/// Markdown conversations:
///
/// - An optional `# Title` as the first line that is not blank.
/// - Before the first message, optional `External id: ...` and `URL: ...`
///   lines. Other text there is kept as a message with no speaker.
/// - Each `## Speaker` heading starts a message. `## Speaker (2026-03-01
///   10:15)` also gives its time, kept as written, when the part in
///   brackets starts with a four-digit year.
/// - Headings inside fenced code blocks (``` or ~~~) are message text, and
///   so are `###` and deeper headings.
pub fn parse_markdown(input: String) -> Result(Parsed, String) {
  let lines = string.split(normalize_newlines(input), "\n")
  let #(title, rest) = markdown_title(lines)
  let blocks = markdown_blocks(rest, False, [], None, [])
  case blocks {
    [] -> Error("the conversation has no messages")
    [#(None, preamble), ..messages] -> {
      let #(external_id, url, leftover) = preamble_fields(preamble, None, None, [])
      let first = case is_blank(leftover) {
        True -> []
        False -> [#(None, leftover)]
      }
      build(title, external_id, url, list.append(first, messages))
    }
    messages -> build(title, None, None, messages)
  }
}

fn markdown_title(lines: List(String)) -> #(Option(String), List(String)) {
  case lines {
    [] -> #(None, [])
    [line, ..rest] ->
      case string.trim(line) {
        "" -> markdown_title(rest)
        trimmed ->
          case string.starts_with(trimmed, "# ") {
            True -> #(optional(string.drop_start(trimmed, 2)), rest)
            False -> #(None, lines)
          }
      }
  }
}

/// Splits lines into (heading, lines) blocks. The first block's heading is
/// None and holds what comes before the first `##` heading; it is left out
/// when empty and a heading comes first.
fn markdown_blocks(
  lines: List(String),
  in_fence: Bool,
  current: List(String),
  heading: Option(String),
  done: List(#(Option(String), String)),
) -> List(#(Option(String), String)) {
  case lines {
    [] -> list.reverse(close_block(heading, current, done))
    [line, ..rest] -> {
      let trimmed = string.trim_start(line)
      let fence = string.starts_with(trimmed, "```") || string.starts_with(trimmed, "~~~")
      case in_fence, fence, string.starts_with(line, "## ") {
        False, False, True ->
          markdown_blocks(rest, False, [], Some(string.drop_start(line, 3)), close_block(heading, current, done))
        _, True, _ -> markdown_blocks(rest, !in_fence, [line, ..current], heading, done)
        _, _, _ -> markdown_blocks(rest, in_fence, [line, ..current], heading, done)
      }
    }
  }
}

fn close_block(
  heading: Option(String),
  current: List(String),
  done: List(#(Option(String), String)),
) -> List(#(Option(String), String)) {
  let body = string.join(list.reverse(current), "\n")
  case heading, done, is_blank(body) {
    None, [], True -> done
    _, _, _ -> [#(heading, body), ..done]
  }
}

fn preamble_fields(
  lines: String,
  external_id: Option(String),
  url: Option(String),
  kept: List(String),
) -> #(Option(String), Option(String), String) {
  scan_preamble(string.split(lines, "\n"), external_id, url, kept)
}

fn scan_preamble(
  lines: List(String),
  external_id: Option(String),
  url: Option(String),
  kept: List(String),
) -> #(Option(String), Option(String), String) {
  case lines {
    [] -> #(external_id, url, string.join(list.reverse(kept), "\n"))
    [line, ..rest] ->
      case field_line(line, "external id:"), field_line(line, "url:") {
        Ok(value), _ if external_id == None -> scan_preamble(rest, optional(value), url, kept)
        _, Ok(value) if url == None -> scan_preamble(rest, external_id, optional(value), kept)
        _, _ -> scan_preamble(rest, external_id, url, [line, ..kept])
      }
  }
}

fn field_line(line: String, key: String) -> Result(String, Nil) {
  let trimmed = string.trim(line)
  case string.starts_with(string.lowercase(trimmed), key) {
    True -> Ok(string.trim(string.drop_start(trimmed, string.length(key))))
    False -> Error(Nil)
  }
}

/// `Ana (2026-03-01 10:15)` gives speaker `Ana` and time `2026-03-01 10:15`.
fn heading_parts(heading: String) -> #(Option(String), Option(String)) {
  let trimmed = string.trim(heading)
  case string.ends_with(trimmed, ")"), text.split_once(trimmed, " (") {
    True, Ok(#(name, rest)) -> {
      let time = string.drop_end(rest, 1)
      case starts_with_year(time) {
        True -> #(optional(name), optional(time))
        False -> #(optional(trimmed), None)
      }
    }
    _, _ -> #(optional(trimmed), None)
  }
}

fn starts_with_year(value: String) -> Bool {
  text.is_digits(string.slice(value, 0, 4)) && string.length(value) >= 4
}

// Plain text ----------------------------------------------------------------

/// Plain-text conversations, as pasted from a chat:
///
/// - A message starts at a speaker line: `Name:` alone, or `Name: text`,
///   at the start of the text or after a blank line. A name is up to four
///   words and 40 characters of letters, digits, spaces, `.`, `_`, `-` and
///   `'`, starting with a letter (`You said:`, `Ana:`).
/// - Text before the first speaker line is a message with no speaker.
/// - With no speaker lines at all, the text is one message with no speaker.
/// - Plain text has no title, times, id or URL.
///
/// A paragraph that starts like `Note: ...` after a blank line also starts
/// a message; write such text as Markdown or JSON when that matters.
pub fn parse_plain(input: String) -> Result(Parsed, String) {
  let lines = string.split(normalize_newlines(input), "\n")
  build(None, None, None, plain_blocks(lines, True, [], None, False, []))
}

fn plain_blocks(
  lines: List(String),
  after_blank: Bool,
  current: List(String),
  speaker: Option(String),
  started: Bool,
  done: List(#(Option(String), String)),
) -> List(#(Option(String), String)) {
  case lines {
    [] -> list.reverse(close_plain(speaker, current, started, done))
    [line, ..rest] -> {
      let blank = string.trim(line) == ""
      case after_blank, speaker_line(line) {
        True, Ok(#(name, first)) -> {
          let body = case first {
            "" -> []
            _ -> [first]
          }
          plain_blocks(rest, False, body, Some(name), True, close_plain(speaker, current, started, done))
        }
        _, _ -> plain_blocks(rest, blank, [line, ..current], speaker, started, done)
      }
    }
  }
}

fn close_plain(
  speaker: Option(String),
  current: List(String),
  started: Bool,
  done: List(#(Option(String), String)),
) -> List(#(Option(String), String)) {
  let body = string.join(list.reverse(current), "\n")
  case started, is_blank(body) {
    False, True -> done
    _, _ -> [#(speaker, body), ..done]
  }
}

fn speaker_line(line: String) -> Result(#(String, String), Nil) {
  case text.split_once(line, ":") {
    Ok(#(name, rest)) ->
      case speaker_name(name) {
        True -> Ok(#(name, string.trim(rest)))
        False -> Error(Nil)
      }
    Error(Nil) -> Error(Nil)
  }
}

fn speaker_name(name: String) -> Bool {
  let letters = string.to_graphemes(name)
  case letters {
    [first, ..] ->
      string.length(name) <= 40
      && is_letter(first)
      && list.length(string.split(name, " ")) <= 4
      && list.all(letters, name_character)
    [] -> False
  }
}

fn is_letter(c: String) -> Bool {
  string.lowercase(c) != string.uppercase(c)
}

fn name_character(c: String) -> Bool {
  is_letter(c) || text.is_digits(c) || c == " " || c == "." || c == "_" || c == "-" || c == "'"
}

// JSON fields and checks ----------------------------------------------------

/// For JSON, read by the app: each message is (speaker, time, text), with
/// None where the file has no value. Blank strings count as missing.
pub fn from_fields(
  title: Option(String),
  external_id: Option(String),
  url: Option(String),
  messages: List(#(Option(String), Option(String), String)),
) -> Result(Parsed, String) {
  let numbered = number_messages(messages, 1, [])
  check(Parsed(
    title: option.then(title, optional),
    external_id: option.then(external_id, optional),
    url: option.then(url, optional),
    messages: numbered,
  ))
}

fn number_messages(
  messages: List(#(Option(String), Option(String), String)),
  position: Int,
  done: List(Message),
) -> List(Message) {
  case messages {
    [] -> list.reverse(done)
    [#(speaker, sent_at, body), ..rest] ->
      number_messages(rest, position + 1, [
        Message(
          position: position,
          speaker: option.then(speaker, optional),
          sent_at: option.then(sent_at, optional),
          text: clean_text(body),
        ),
        ..done
      ])
  }
}

fn build(
  title: Option(String),
  external_id: Option(String),
  url: Option(String),
  blocks: List(#(Option(String), String)),
) -> Result(Parsed, String) {
  let messages =
    list.map(blocks, fn(block) {
      let #(speaker, sent_at) = case block.0 {
        Some(heading) -> heading_parts(heading)
        None -> #(None, None)
      }
      #(speaker, sent_at, block.1)
    })
  from_fields(title, external_id, url, messages)
}

fn check(parsed: Parsed) -> Result(Parsed, String) {
  case parsed.messages, list.find(parsed.messages, fn(m) { m.text == "" }), parsed.url {
    [], _, _ -> Error("the conversation has no messages")
    _, Ok(m), _ -> Error("message " <> int.to_string(m.position) <> " has no text")
    _, _, Some(url) ->
      case string.starts_with(url, "http://") || string.starts_with(url, "https://") {
        True -> Ok(parsed)
        False -> Error("a conversation URL must start with http:// or https://")
      }
    _, _, None -> Ok(parsed)
  }
}

/// What the content hash covers: the messages in order (speaker, time and
/// text), not the title or the file's layout. So the same conversation from
/// a Markdown file and from a JSON file is found as the same one.
pub fn canonical(parsed: Parsed) -> String {
  parsed.messages
  |> list.map(fn(m) {
    int.to_string(m.position)
    <> "\u{1f}"
    <> option.unwrap(m.speaker, "")
    <> "\u{1f}"
    <> option.unwrap(m.sent_at, "")
    <> "\u{1f}"
    <> m.text
  })
  |> string.join("\u{1e}")
}

// Import --------------------------------------------------------------------

/// A stored conversation: its source record and what the import kept.
pub type Imported {
  Imported(source: Source, external_id: Option(String), format: Format, content_hash: String, messages: List(Message))
}

/// Make the source for a parsed conversation with the given number. The
/// title is the one given, else the file's; with neither, the import is
/// refused rather than a title made up from the text.
pub fn import_conversation(
  ctx: Context,
  project_id: String,
  number: Int,
  parsed: Parsed,
  title: String,
  format: Format,
  content_hash: String,
  source_id: String,
  event_id: String,
) -> Result(#(Imported, DomainEvent), String) {
  let chosen = case optional(title) {
    Some(given) -> Some(given)
    None -> parsed.title
  }
  case chosen {
    None -> Error("a conversation needs a title: the " <> format_name(format) <> " has none, so give one")
    Some(title) -> {
      let s =
        Source(
          id: source_id,
          project_id: project_id,
          number: number,
          title: title,
          source_type: ConversationSource,
          author: None,
          date: None,
          url: parsed.url,
          notes: "",
          created_by: kinds.actor_code(ctx.actor),
          created_at: ctx.now,
        )
      let imported =
        Imported(source: s, external_id: parsed.external_id, format: format, content_hash: content_hash, messages: parsed.messages)
      Ok(#(imported, event.new(ctx, event_id, "ConversationImported", project_id, source_id, snapshot(imported))))
    }
  }
}

pub fn snapshot(c: Imported) -> json.Json {
  JObject([
    #("source", source.snapshot(c.source)),
    #("external_id", maybe(c.external_id)),
    #("format", JString(format_code(c.format))),
    #("content_hash", JString(c.content_hash)),
    #("messages", JArray(list.map(c.messages, message_json))),
  ])
}

pub fn message_json(m: Message) -> json.Json {
  JObject([
    #("position", JInt(m.position)),
    #("speaker", maybe(m.speaker)),
    #("sent_at", maybe(m.sent_at)),
    #("text", JString(m.text)),
  ])
}

fn maybe(value: Option(String)) -> json.Json {
  case value {
    Some(v) -> JString(v)
    None -> JNull
  }
}

// Text helpers --------------------------------------------------------------

fn normalize_newlines(input: String) -> String {
  string.replace(input, "\r\n", "\n")
}

/// Drops blank lines before and after a message and spaces at its end;
/// keeps everything inside exactly, indentation included.
fn clean_text(body: String) -> String {
  normalize_newlines(body)
  |> string.split("\n")
  |> list.drop_while(fn(line) { string.trim(line) == "" })
  |> list.reverse
  |> list.drop_while(fn(line) { string.trim(line) == "" })
  |> list.reverse
  |> string.join("\n")
  |> string.trim_end
}

fn is_blank(body: String) -> Bool {
  string.trim(body) == ""
}

fn optional(value: String) -> Option(String) {
  case string.trim(value) {
    "" -> None
    trimmed -> Some(trimmed)
  }
}
