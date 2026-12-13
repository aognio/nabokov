//// Inferred author preferences (spec §17.2, §17.6; FR-AUT-002, FR-AUT-003).
////
//// An AI tool may form a hypothesis about the author from the work: "the
//// author keeps cutting exposition from dialogue". It is kept apart from
//// what the author said (the confirmed items in `author`), always with the
//// evidence it rests on: the artifacts, feedback, proposals or runs it was
//// drawn from. It is a hypothesis, so:
////
//// - the author can edit it, reject it (the record stays, with the reason,
////   and the same text is not inferred again), confirm it (it becomes a
////   confirmed author item, in the author's name) or revoke it;
//// - the tool that made it can revoke it too;
//// - the author cannot record one: what the author says is confirmed, and
////   goes in `nabokov author add`.
////
//// Confirmed items always win (FR-AUT-003). `author_model` puts confirmed
//// items first, marks the rest as inferred and unconfirmed, and leaves out
//// any inference that names a confirmed item it differs from. Nothing here
//// reads the text: a difference is declared when the inference is made, or
//// by the author afterwards, not guessed.

import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result.{try}
import gleam/string
import nabokov_core/author.{type ItemKind}
import nabokov_core/event.{type Context, type DomainEvent}
import nabokov_core/ids
import nabokov_core/json.{type Json, JArray, JInt, JNull, JObject, JString}
import nabokov_core/kinds.{Agent, Author, System}
import nabokov_core/text

pub const prefix = "INF"

/// The most pieces of evidence one inference names.
pub const max_evidence = 20

/// The most confirmed items one inference can name as differing from it.
pub const max_differs = 10

pub const max_reason = 1000

pub type Status {
  Held
  Confirmed
  Rejected
  Revoked
}

pub fn all_statuses() -> List(Status) {
  [Held, Confirmed, Rejected, Revoked]
}

pub fn status_code(s: Status) -> String {
  case s {
    Held -> "held"
    Confirmed -> "confirmed"
    Rejected -> "rejected"
    Revoked -> "revoked"
  }
}

pub fn parse_status(code: String) -> Result(Status, String) {
  let wanted = string.lowercase(string.trim(code))
  case list.find(all_statuses(), fn(s) { status_code(s) == wanted }) {
    Ok(s) -> Ok(s)
    Error(Nil) ->
      Error(
        "unknown inference status: " <> code <> " (statuses: " <> string.join(list.map(all_statuses(), status_code), ", ") <> ")",
      )
  }
}

/// What an inference rests on. `kind` is artifact, feedback, proposal or
/// run; `id` is the machine id and `alias` the readable one, as it was.
pub type Evidence {
  Evidence(kind: String, id: String, alias: String)
}

pub const evidence_kinds = ["artifact", "feedback", "proposal", "run"]

/// A confirmed author item, as an inference names it.
pub type ItemRef {
  ItemRef(id: String, alias: String)
}

pub type Inference {
  Inference(
    id: String,
    project_id: String,
    number: Int,
    kind: ItemKind,
    text: String,
    scope: String,
    evidence: List(Evidence),
    /// Confirmed items this inference differs from; while any of them holds,
    /// the inference is left out of context packages.
    differs_from: List(ItemRef),
    status: Status,
    /// Why it was rejected or revoked; "" otherwise.
    reason: String,
    /// The confirmed item it became, once confirmed.
    confirmed_as: Option(ItemRef),
    revision: Int,
    created_by: String,
    created_at: String,
    updated_at: String,
  )
}

pub fn alias(i: Inference) -> String {
  prefix <> "-" <> ids.format_number(i.number)
}

/// The text as compared with rejected ones: lower case, spaces squashed,
/// a final full stop dropped.
pub fn normal(t: String) -> String {
  let s = string.lowercase(text.squash_whitespace(t))
  case string.ends_with(s, ".") {
    True -> string.drop_end(s, 1)
    False -> s
  }
}

fn clean_text(input: String) -> Result(String, String) {
  let clean = text.squash_whitespace(input)
  case clean, string.length(clean) > author.max_text {
    "", _ -> Error("an inference needs a text")
    _, True -> Error("the text is longer than " <> int.to_string(author.max_text) <> " characters")
    _, False -> Ok(clean)
  }
}

fn clean_scope(input: String) -> Result(String, String) {
  let clean = text.squash_whitespace(input)
  case string.length(clean) > author.max_scope {
    True -> Error("the scope is longer than " <> int.to_string(author.max_scope) <> " characters")
    False -> Ok(clean)
  }
}

fn clean_reason(reason: String, what: String) -> Result(String, String) {
  let why = text.squash_whitespace(reason)
  case why, string.length(why) > max_reason {
    "", _ -> Error(what <> " an inference needs a reason")
    _, True -> Error("the reason is longer than " <> int.to_string(max_reason) <> " characters")
    _, False -> Ok(why)
  }
}

fn dedupe_evidence(items: List(Evidence)) -> List(Evidence) {
  list.fold(items, [], fn(acc, e) {
    case list.any(acc, fn(x: Evidence) { x.id == e.id }) {
      True -> acc
      False -> [e, ..acc]
    }
  })
  |> list.reverse
}

fn dedupe_refs(items: List(ItemRef)) -> List(ItemRef) {
  list.fold(items, [], fn(acc, r) {
    case list.any(acc, fn(x: ItemRef) { x.id == r.id }) {
      True -> acc
      False -> [r, ..acc]
    }
  })
  |> list.reverse
}

/// Record an inference. Only an AI tool or the program infers; the author
/// says what they mean as a confirmed item. `rejected` holds the author's
/// rejected inferences (alias, text, reason): the same text is refused, so
/// a rejection is not argued with.
pub fn infer(
  ctx: Context,
  project_id: String,
  number: Int,
  kind: ItemKind,
  item_text: String,
  scope: String,
  evidence: List(Evidence),
  differs_from: List(ItemRef),
  rejected: List(#(String, String, String)),
  id: String,
  event_id: String,
) -> Result(#(Inference, DomainEvent), String) {
  use _ <- try(case ctx.actor {
    Author ->
      Error(
        "the author does not infer: say it as a confirmed item with nabokov author add; inferences are an AI tool's hypotheses about you",
      )
    Agent(_) | System -> Ok(Nil)
  })
  use clean <- try(clean_text(item_text))
  use scope <- try(clean_scope(scope))
  let evidence = dedupe_evidence(evidence)
  let differs_from = dedupe_refs(differs_from)
  use _ <- try(case evidence, list.length(evidence) > max_evidence {
    [], _ -> Error("an inference needs evidence: name the artifacts, feedback, proposals or runs it rests on")
    _, True -> Error("an inference names at most " <> int.to_string(max_evidence) <> " pieces of evidence")
    _, False -> Ok(Nil)
  })
  use _ <- try(case list.find(evidence, fn(e) { !list.contains(evidence_kinds, e.kind) }) {
    Ok(e) -> Error("unknown evidence kind: " <> e.kind <> " (kinds: " <> string.join(evidence_kinds, ", ") <> ")")
    Error(Nil) -> Ok(Nil)
  })
  use _ <- try(case list.length(differs_from) > max_differs {
    True -> Error("an inference names at most " <> int.to_string(max_differs) <> " confirmed items it differs from")
    False -> Ok(Nil)
  })
  use _ <- try(case list.find(rejected, fn(r) { normal(r.1) == normal(clean) }) {
    Ok(#(a, _, why)) -> Error("the author rejected this as " <> a <> ": " <> why)
    Error(Nil) -> Ok(Nil)
  })
  let inf =
    Inference(
      id: id,
      project_id: project_id,
      number: number,
      kind: kind,
      text: clean,
      scope: scope,
      evidence: evidence,
      differs_from: differs_from,
      status: Held,
      reason: "",
      confirmed_as: None,
      revision: 1,
      created_by: kinds.actor_code(ctx.actor),
      created_at: ctx.now,
      updated_at: ctx.now,
    )
  Ok(#(inf, event.new(ctx, event_id, "AuthorInferenceRecorded", project_id, id, snapshot(inf))))
}

fn author_only(ctx: Context, verb: String) -> Result(Nil, String) {
  case ctx.actor {
    Author -> Ok(Nil)
    _ -> Error("only the author " <> verb <> " an inference about the author")
  }
}

fn held_only(i: Inference) -> Result(Nil, String) {
  case i.status {
    Held -> Ok(Nil)
    s -> Error(alias(i) <> " is already " <> status_code(s))
  }
}

pub type Change {
  Change(
    kind: Option(ItemKind),
    text: Option(String),
    scope: Option(String),
    differs_from: Option(List(ItemRef)),
  )
}

/// The author edits a held inference: its kind, text, scope, or the
/// confirmed items it differs from. The evidence stays as it was found.
pub fn change(ctx: Context, i: Inference, c: Change, event_id: String) -> Result(#(Inference, DomainEvent), String) {
  use _ <- try(author_only(ctx, "edits"))
  use _ <- try(held_only(i))
  use t <- try(case c.text {
    Some(t) -> clean_text(t)
    None -> Ok(i.text)
  })
  use s <- try(case c.scope {
    Some(s) -> clean_scope(s)
    None -> Ok(i.scope)
  })
  let k = option.unwrap(c.kind, i.kind)
  let d = case c.differs_from {
    Some(refs) -> dedupe_refs(refs)
    None -> i.differs_from
  }
  use _ <- try(case list.length(d) > max_differs {
    True -> Error("an inference names at most " <> int.to_string(max_differs) <> " confirmed items it differs from")
    False -> Ok(Nil)
  })
  let changed =
    list.flatten([
      case k == i.kind {
        True -> []
        False -> [#("kind", JString(author.kind_code(k)))]
      },
      case t == i.text {
        True -> []
        False -> [#("text", JString(t))]
      },
      case s == i.scope {
        True -> []
        False -> [#("scope", JString(s))]
      },
      case d == i.differs_from {
        True -> []
        False -> [#("differs_from", refs_to_json(d))]
      },
    ])
  case changed {
    [] -> Error("nothing to change: give a new kind, text, scope or differs-from")
    _ -> {
      let next =
        Inference(..i, kind: k, text: t, scope: s, differs_from: d, revision: i.revision + 1, updated_at: ctx.now)
      Ok(#(next, event.new(ctx, event_id, "AuthorInferenceChanged", i.project_id, i.id, payload(next, changed))))
    }
  }
}

/// The author says the inference is wrong. The record stays, with the
/// reason, and the same text is not inferred again.
pub fn reject(ctx: Context, i: Inference, reason: String, event_id: String) -> Result(#(Inference, DomainEvent), String) {
  use _ <- try(author_only(ctx, "rejects"))
  use _ <- try(held_only(i))
  use why <- try(clean_reason(reason, "rejecting"))
  let next = Inference(..i, status: Rejected, reason: why, revision: i.revision + 1, updated_at: ctx.now)
  Ok(#(
    next,
    event.new(
      ctx,
      event_id,
      "AuthorInferenceRejected",
      i.project_id,
      i.id,
      payload(next, [#("status", JString("rejected")), #("reason", JString(why))]),
    ),
  ))
}

/// Withdraw a held inference: the author, or the tool that made it, when
/// it no longer holds. Unlike a rejection, it may be inferred again.
pub fn revoke(ctx: Context, i: Inference, reason: String, event_id: String) -> Result(#(Inference, DomainEvent), String) {
  use _ <- try(case ctx.actor {
    Author -> Ok(Nil)
    other ->
      case kinds.actor_code(other) == i.created_by {
        True -> Ok(Nil)
        False -> Error("only the author or " <> i.created_by <> ", who made it, revokes " <> alias(i))
      }
  })
  use _ <- try(held_only(i))
  use why <- try(clean_reason(reason, "revoking"))
  let next = Inference(..i, status: Revoked, reason: why, revision: i.revision + 1, updated_at: ctx.now)
  Ok(#(
    next,
    event.new(
      ctx,
      event_id,
      "AuthorInferenceRevoked",
      i.project_id,
      i.id,
      payload(next, [#("status", JString("revoked")), #("reason", JString(why))]),
    ),
  ))
}

/// The author confirms a held inference. The shell records the confirmed
/// item (`author.record`, in the author's name) and passes it here.
pub fn confirm(ctx: Context, i: Inference, item: ItemRef, event_id: String) -> Result(#(Inference, DomainEvent), String) {
  use _ <- try(author_only(ctx, "confirms"))
  use _ <- try(held_only(i))
  let next = Inference(..i, status: Confirmed, confirmed_as: Some(item), revision: i.revision + 1, updated_at: ctx.now)
  Ok(#(
    next,
    event.new(
      ctx,
      event_id,
      "AuthorInferenceConfirmed",
      i.project_id,
      i.id,
      payload(next, [#("status", JString("confirmed")), #("confirmed_as", ref_to_json(item))]),
    ),
  ))
}

fn payload(i: Inference, changed: List(#(String, Json))) -> Json {
  JObject([#("inference_id", JString(i.id)), #("changed", JObject(changed)), #("revision", JInt(i.revision))])
}

// The author model in a context package ---------------------------------------

/// One line of the author model: a confirmed item or a held inference.
pub type ModelLine {
  ModelLine(alias: String, standing: String, kind: String, scope: String, text: String, evidence: List(String))
}

/// The author model for a context package (FR-AUT-003): every confirmed
/// item that holds, in number order, then the held inferences, marked as
/// unconfirmed. An inference that names a confirmed item it differs from,
/// while that item holds, is left out, with why; so is any inference whose
/// text says the same as a confirmed item (it adds nothing).
pub fn author_model(confirmed: List(author.Item), inferred: List(Inference)) -> #(List(ModelLine), List(#(String, String))) {
  let holding =
    confirmed
    |> list.filter(fn(i) { !author.is_removed(i) })
    |> list.sort(fn(a, b) { int.compare(a.number, b.number) })
  let held =
    inferred
    |> list.filter(fn(i) { i.status == Held })
    |> list.sort(fn(a, b) { int.compare(a.number, b.number) })
  let confirmed_lines =
    list.map(holding, fn(i) {
      ModelLine(author.alias(i), "confirmed", author.kind_code(i.kind), i.scope, i.text, [])
    })
  let #(kept, dropped) =
    list.fold(held, #([], []), fn(acc, inf) {
      let #(kept, dropped) = acc
      let differs = list.filter(holding, fn(c) { list.any(inf.differs_from, fn(r) { r.id == c.id }) })
      let same = list.find(holding, fn(c) { normal(c.text) == normal(inf.text) })
      case differs, same {
        [_, ..], _ -> #(kept, [
          #(
            alias(inf),
            "differs from confirmed "
              <> string.join(list.map(differs, author.alias), ", ")
              <> ", which wins (FR-AUT-003)",
          ),
          ..dropped
        ])
        [], Ok(c) -> #(kept, [#(alias(inf), "says the same as confirmed " <> author.alias(c)), ..dropped])
        [], Error(Nil) -> #(
          [
            ModelLine(
              alias(inf),
              "inferred",
              author.kind_code(inf.kind),
              inf.scope,
              inf.text,
              list.map(inf.evidence, fn(e) { e.alias }),
            ),
            ..kept
          ],
          dropped,
        )
      }
    })
  #(list.append(confirmed_lines, list.reverse(kept)), list.reverse(dropped))
}

/// `AUT-000001 constraint (dialogue): Avoid exposition. [confirmed]`
pub fn line_text(l: ModelLine) -> String {
  l.alias
  <> " "
  <> string.replace(l.kind, "_", " ")
  <> case l.scope {
    "" -> ""
    s -> " (" <> s <> ")"
  }
  <> ": "
  <> l.text
  <> case l.standing, l.evidence {
    "inferred", [] -> " [inferred, not confirmed]"
    "inferred", es -> " [inferred, not confirmed; evidence " <> string.join(es, ", ") <> "]"
    s, _ -> " [" <> s <> "]"
  }
}

pub fn line_to_json(l: ModelLine) -> Json {
  JObject([
    #("alias", JString(l.alias)),
    #("standing", JString(l.standing)),
    #("kind", JString(l.kind)),
    #("scope", JString(l.scope)),
    #("text", JString(l.text)),
    #("evidence", json.string_list(l.evidence)),
  ])
}

// JSON -----------------------------------------------------------------------

pub fn evidence_to_json(e: Evidence) -> Json {
  JObject([#("kind", JString(e.kind)), #("id", JString(e.id)), #("alias", JString(e.alias))])
}

pub fn evidence_from_json(value: Json) -> Result(Evidence, String) {
  case value {
    JObject(fields) ->
      case list.key_find(fields, "kind"), list.key_find(fields, "id"), list.key_find(fields, "alias") {
        Ok(JString(k)), Ok(JString(i)), Ok(JString(a)) -> Ok(Evidence(k, i, a))
        _, _, _ -> Error("a piece of evidence needs kind, id and alias")
      }
    _ -> Error("a piece of evidence is an object")
  }
}

pub fn ref_to_json(r: ItemRef) -> Json {
  JObject([#("item_id", JString(r.id)), #("alias", JString(r.alias))])
}

pub fn refs_to_json(rs: List(ItemRef)) -> Json {
  JArray(list.map(rs, ref_to_json))
}

pub fn ref_from_json(value: Json) -> Result(ItemRef, String) {
  case value {
    JObject(fields) ->
      case list.key_find(fields, "item_id"), list.key_find(fields, "alias") {
        Ok(JString(i)), Ok(JString(a)) -> Ok(ItemRef(i, a))
        _, _ -> Error("an item reference needs item_id and alias")
      }
    _ -> Error("an item reference is an object")
  }
}

pub fn snapshot(i: Inference) -> Json {
  JObject([
    #("inference_id", JString(i.id)),
    #("number", JInt(i.number)),
    #("alias", JString(alias(i))),
    #("kind", JString(author.kind_code(i.kind))),
    #("text", JString(i.text)),
    #("scope", JString(i.scope)),
    #("evidence", JArray(list.map(i.evidence, evidence_to_json))),
    #("differs_from", refs_to_json(i.differs_from)),
    #("status", JString(status_code(i.status))),
    #("reason", JString(i.reason)),
    #("confirmed_as", case i.confirmed_as {
      Some(r) -> ref_to_json(r)
      None -> JNull
    }),
    #("revision", JInt(i.revision)),
    #("created_by", JString(i.created_by)),
    #("created_at", JString(i.created_at)),
    #("updated_at", JString(i.updated_at)),
  ])
}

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
        _ -> Error("inference numbers start at 000001: " <> input)
      }
    False, True -> Ok(ids.ByMachineId(string.lowercase(trimmed)))
    False, False -> Error("not an inference reference: " <> input <> " (use INF-000001, a number or an id)")
  }
}
