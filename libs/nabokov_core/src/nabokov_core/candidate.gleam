//// Extraction candidates (spec §13.1; FR-AI-005): the creative
//// contributions a model found in an imported conversation, held for the
//// author's review before anything becomes an artifact.
////
//// The pipeline is: build a request that shows the model the conversation
//// with numbered messages and asks for structured output; read the reply
//// as untrusted data and keep only candidates whose kind is known, whose
//// title is short and whose quote appears exactly once in the message they
//// name; record each one as pending. The author then keeps a candidate,
//// which captures an artifact whose text is the quote, with a source span
//// back to the message, or discards it with a reason. Nothing is deleted:
//// a discarded candidate stays listed.
////
//// The quote, never a paraphrase, is what is kept: the artifact holds the
//// author's own words from the conversation (spec §13.2).

import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import nabokov_core/event.{type Context, type DomainEvent}
import nabokov_core/ids
import nabokov_core/json.{type Json, JArray, JInt, JObject, JString}
import nabokov_core/kinds.{type ArtifactKind, Author}
import nabokov_core/provider.{type Request, Message, Request, Structured, System, User}
import nabokov_core/span
import nabokov_core/text

pub const prefix = "CND"

/// At most this many candidates are taken from one reply.
pub const max_candidates = 50

pub const max_title = 200

pub const max_reason = 1000

/// The longest message text shown to the model, in characters; longer
/// messages are cut, so a quote must come from the part shown.
pub const max_message = 4000

pub type Status {
  Pending
  Kept
  Discarded
}

pub fn status_code(s: Status) -> String {
  case s {
    Pending -> "pending"
    Kept -> "kept"
    Discarded -> "discarded"
  }
}

pub fn parse_status(code: String) -> Result(Status, String) {
  case string.lowercase(string.trim(code)) {
    "pending" -> Ok(Pending)
    "kept" -> Ok(Kept)
    "discarded" -> Ok(Discarded)
    _ -> Error("a candidate is pending, kept or discarded, not " <> code)
  }
}

/// One contribution the model found, checked against the conversation.
pub type Found {
  Found(
    position: Int,
    message_id: String,
    start: Int,
    end: Int,
    quote: String,
    kind: ArtifactKind,
    title: String,
    reason: String,
  )
}

pub type Candidate {
  Candidate(
    id: String,
    project_id: String,
    number: Int,
    /// The run that found it.
    run_id: String,
    /// The model that found it, as provider/model.
    model: String,
    source_id: String,
    source_alias: String,
    found: Found,
    status: Status,
    /// The artifact made when it was kept; "" otherwise.
    artifact_id: String,
    /// Why it was discarded; "" otherwise.
    decision: String,
    decided_by: String,
    revision: Int,
    created_by: String,
    created_at: String,
    updated_at: String,
  )
}

pub fn alias(c: Candidate) -> String {
  prefix <> "-" <> ids.format_number(c.number)
}

// The request -----------------------------------------------------------------

/// The JTD schema the model's reply must match.
pub fn schema() -> Json {
  let s = fn(description) { JObject([#("type", JString("string")), #("metadata", described(description))]) }
  JObject([
    #(
      "properties",
      JObject([
        #(
          "candidates",
          JObject([
            #(
              "elements",
              JObject([
                #(
                  "properties",
                  JObject([
                    #(
                      "kind",
                      JObject([
                        #("enum", JArray(list.map(kinds.all_kinds(), fn(k) { JString(kinds.kind_code(k)) }))),
                        #("metadata", described("what sort of contribution it is")),
                      ]),
                    ),
                    #("title", s("a short title, at most 200 characters")),
                    #(
                      "message",
                      JObject([#("type", JString("uint32")), #("metadata", described("the number of the message it is in"))]),
                    ),
                    #("quote", s("the contribution, copied exactly from that message")),
                  ]),
                ),
                #("optionalProperties", JObject([#("reason", s("why it is worth keeping, in a sentence"))])),
              ]),
            ),
          ]),
        ),
      ]),
    ),
  ])
}

fn described(d: String) -> Json {
  JObject([#("description", JString(d))])
}

const instructions = "You help a novelist find their creative contributions in a conversation: ideas, scene drafts, character insights, places, decisions and questions that the author or the assistant put forward and that are worth keeping. For each one, give its kind, a short title, the number of the message it is in, and the quote: the exact words, copied from that message without any change, long enough to stand alone. Take only what the conversation says; add nothing. Leave out greetings, thanks and talk about the conversation itself. If there is nothing worth keeping, give an empty list."

/// The request for one conversation. `messages` are `#(position, id,
/// text)`, as for spans; `ask` is what the author or agent wants, or "".
pub fn request(
  model: String,
  source_alias: String,
  title: String,
  messages: List(#(Int, String, String)),
  ask: String,
  max_tokens: Int,
) -> Request {
  let shown =
    list.map(messages, fn(m) { "[" <> int.to_string(m.0) <> "]\n" <> string.slice(m.2, 0, max_message) })
    |> string.join("\n\n")
  let header = "Conversation " <> source_alias <> ": " <> title
  let asked = case string.trim(ask) {
    "" -> ""
    a -> "\n\nThe author asks: " <> a
  }
  Request(
    model: model,
    messages: [Message(System, instructions), Message(User, header <> "\n\n" <> shown <> asked)],
    output: Structured(schema()),
    tools: [],
    max_tokens: max_tokens,
  )
}

// Reading the reply -----------------------------------------------------------

/// Read a structured reply. Returns the candidates that check out, and one
/// line for each that does not ("candidate 2: ..."). The reply is
/// untrusted: nothing in it is taken without a check.
pub fn read_reply(data: Json, source_alias: String, messages: List(#(Int, String, String))) -> #(List(Found), List(String)) {
  let items = case data {
    JObject(fields) ->
      case list.key_find(fields, "candidates") {
        Ok(JArray(items)) -> Ok(items)
        _ -> Error("the reply has no list of candidates")
      }
    _ -> Error("the reply is not an object")
  }
  case items {
    Error(why) -> #([], [why])
    Ok(items) -> {
      let #(taken, extra) = list.split(items, max_candidates)
      let read =
        list.index_map(taken, fn(item, i) {
          case read_one(item, source_alias, messages) {
            Ok(f) -> Ok(f)
            Error(why) -> Error("candidate " <> int.to_string(i + 1) <> ": " <> why)
          }
        })
      let found = list.filter_map(read, fn(r) { r })
      let dropped =
        list.filter_map(read, fn(r) {
          case r {
            Error(why) -> Ok(why)
            Ok(_) -> Error(Nil)
          }
        })
      let too_many = case extra {
        [] -> []
        _ -> [int.to_string(list.length(extra)) <> " more candidates past the first " <> int.to_string(max_candidates)]
      }
      #(unique(found), list.append(dropped, too_many))
    }
  }
}

/// The same quote from the same message is one candidate.
fn unique(found: List(Found)) -> List(Found) {
  list.fold(found, [], fn(acc, f) {
    case list.any(acc, fn(g: Found) { g.position == f.position && g.start == f.start && g.end == f.end }) {
      True -> acc
      False -> [f, ..acc]
    }
  })
  |> list.reverse
}

fn read_one(item: Json, source_alias: String, messages: List(#(Int, String, String))) -> Result(Found, String) {
  case item {
    JObject(fields) -> {
      use kind <- try(case list.key_find(fields, "kind") {
        Ok(JString(code)) -> kinds.parse_kind(code)
        _ -> Error("no kind")
      })
      use title <- try(case list.key_find(fields, "title") {
        Ok(JString(t)) ->
          case text.squash_whitespace(t) {
            "" -> Error("no title")
            clean ->
              case string.length(clean) > max_title {
                True -> Error("the title is longer than " <> int.to_string(max_title) <> " characters")
                False -> Ok(clean)
              }
          }
        _ -> Error("no title")
      })
      use position <- try(case list.key_find(fields, "message") {
        Ok(JInt(n)) -> Ok(n)
        _ -> Error("no message number")
      })
      use quote <- try(case list.key_find(fields, "quote") {
        Ok(JString(q)) ->
          case string.trim(q) {
            "" -> Error("no quote")
            _ -> Ok(q)
          }
        _ -> Error("no quote")
      })
      let reason = case list.key_find(fields, "reason") {
        Ok(JString(r)) -> text.truncate(text.squash_whitespace(r), max_reason)
        _ -> ""
      }
      let shown = list.map(messages, fn(m) { #(m.0, m.1, string.slice(m.2, 0, max_message)) })
      let ask = span.Request(message: Some(position), start: None, end: None, quote: Some(quote), locator: None)
      use resolved <- try(span.resolve(span.Conversation(source_alias, shown), ask))
      case resolved.message_id, resolved.start, resolved.end {
        Some(message_id), Some(start), Some(end) -> Ok(Found(position, message_id, start, end, quote, kind, title, reason))
        _, _, _ -> Error("the quote could not be placed")
      }
    }
    _ -> Error("not an object")
  }
}

// Recording and review ----------------------------------------------------------

/// Record a candidate the model found.
pub fn extract(
  ctx: Context,
  project_id: String,
  number: Int,
  run_id: String,
  model: String,
  source_id: String,
  source_alias: String,
  found: Found,
  id: String,
  event_id: String,
) -> #(Candidate, DomainEvent) {
  let c =
    Candidate(
      id: id,
      project_id: project_id,
      number: number,
      run_id: run_id,
      model: model,
      source_id: source_id,
      source_alias: source_alias,
      found: found,
      status: Pending,
      artifact_id: "",
      decision: "",
      decided_by: "",
      revision: 1,
      created_by: kinds.actor_code(ctx.actor),
      created_at: ctx.now,
      updated_at: ctx.now,
    )
  #(c, event.new(ctx, event_id, "CandidateExtracted", project_id, id, snapshot(c)))
}

/// Only the author reviews, and only a pending candidate.
fn reviewable(ctx: Context, c: Candidate) -> Result(Nil, String) {
  case ctx.actor, c.status {
    Author, Pending -> Ok(Nil)
    Author, _ -> Error(alias(c) <> " is already " <> status_code(c.status))
    _, _ -> Error("only the author keeps or discards a candidate")
  }
}

/// Keep a candidate: `artifact_id` is the artifact just captured from it.
pub fn keep(ctx: Context, c: Candidate, artifact_id: String, event_id: String) -> Result(#(Candidate, DomainEvent), String) {
  use _ <- try(reviewable(ctx, c))
  let next =
    Candidate(
      ..c,
      status: Kept,
      artifact_id: artifact_id,
      decided_by: kinds.actor_code(ctx.actor),
      revision: c.revision + 1,
      updated_at: ctx.now,
    )
  Ok(#(next, changed(ctx, event_id, "CandidateKept", next)))
}

/// Discard a candidate, with a reason. It stays listed.
pub fn discard(ctx: Context, c: Candidate, reason: String, event_id: String) -> Result(#(Candidate, DomainEvent), String) {
  use _ <- try(reviewable(ctx, c))
  let clean = text.squash_whitespace(reason)
  use _ <- try(case clean, string.length(clean) > max_reason {
    "", _ -> Error("discarding a candidate needs a reason")
    _, True -> Error("the reason is longer than " <> int.to_string(max_reason) <> " characters")
    _, False -> Ok(Nil)
  })
  let next =
    Candidate(
      ..c,
      status: Discarded,
      decision: clean,
      decided_by: kinds.actor_code(ctx.actor),
      revision: c.revision + 1,
      updated_at: ctx.now,
    )
  Ok(#(next, changed(ctx, event_id, "CandidateDiscarded", next)))
}

fn changed(ctx: Context, event_id: String, event_type: String, c: Candidate) -> DomainEvent {
  event.new(
    ctx,
    event_id,
    event_type,
    c.project_id,
    c.id,
    JObject([
      #("candidate_id", JString(c.id)),
      #(
        "changed",
        JObject([
          #("status", JString(status_code(c.status))),
          #("artifact_id", JString(c.artifact_id)),
          #("decision", JString(c.decision)),
          #("decided_by", JString(c.decided_by)),
        ]),
      ),
      #("revision", JInt(c.revision)),
    ]),
  )
}

/// The whole record, as stored in its first event and shown by `--json`.
pub fn snapshot(c: Candidate) -> Json {
  JObject([
    #("candidate_id", JString(c.id)),
    #("number", JInt(c.number)),
    #("alias", JString(alias(c))),
    #("run_id", JString(c.run_id)),
    #("model", JString(c.model)),
    #("source_id", JString(c.source_id)),
    #("source_alias", JString(c.source_alias)),
    #("message", JInt(c.found.position)),
    #("message_id", JString(c.found.message_id)),
    #("start", JInt(c.found.start)),
    #("end", JInt(c.found.end)),
    #("quote", JString(c.found.quote)),
    #("kind", JString(kinds.kind_code(c.found.kind))),
    #("title", JString(c.found.title)),
    #("reason", JString(c.found.reason)),
    #("status", JString(status_code(c.status))),
    #("artifact_id", JString(c.artifact_id)),
    #("decision", JString(c.decision)),
    #("decided_by", JString(c.decided_by)),
    #("revision", JInt(c.revision)),
    #("created_by", JString(c.created_by)),
    #("created_at", JString(c.created_at)),
    #("updated_at", JString(c.updated_at)),
  ])
}

/// CND-000001, a number or a machine id.
pub fn parse_reference(input: String) -> Result(ids.Reference, String) {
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
      case int.parse(digits) {
        Ok(n) if n > 0 -> Ok(ids.ByNumber(n))
        _ -> Error("candidate numbers start at 000001: " <> input)
      }
    False, True -> Ok(ids.ByMachineId(string.lowercase(trimmed)))
    False, False -> Error("not a candidate reference: " <> input <> " (use CND-000001, a number or an id)")
  }
}

fn try(r: Result(a, String), next: fn(a) -> Result(b, String)) -> Result(b, String) {
  case r {
    Ok(v) -> next(v)
    Error(e) -> Error(e)
  }
}
