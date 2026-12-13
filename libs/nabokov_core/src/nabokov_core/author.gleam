//// The author model, confirmed part (spec §17; FR-AUT-001).
////
//// The author records what they want from the book in their own words:
//// preferences ("dialogue carries the exposition"), current intentions
//// ("chapter three ends unresolved"), long-term intentions ("the dinner is
//// never shown directly") and constraints ("no real person is slandered").
//// Each item has a kind, a text and an optional scope saying where it
//// applies.
////
//// These are confirmed items: only the author records, changes or removes
//// them. What an agent infers about the author is a different thing,
//// stored apart with its evidence (FR-AUT-002, M6), and never overrides a
//// confirmed item (FR-AUT-003).
////
//// Nothing is deleted: removing an item marks it removed, with a reason,
//// and the events keep every version.

import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import nabokov_core/event.{type Context, type DomainEvent}
import nabokov_core/ids
import nabokov_core/json.{type Json, JInt, JNull, JObject, JString}
import nabokov_core/kinds.{Author}
import nabokov_core/text

pub const prefix = "AUT"

/// The longest text of an item, in characters.
pub const max_text = 1000

/// The longest scope, in characters.
pub const max_scope = 200

pub type ItemKind {
  Preference
  CurrentIntention
  LongTermIntention
  Constraint
}

pub fn all_kinds() -> List(ItemKind) {
  [Preference, CurrentIntention, LongTermIntention, Constraint]
}

pub fn kind_code(k: ItemKind) -> String {
  case k {
    Preference -> "preference"
    CurrentIntention -> "current_intention"
    LongTermIntention -> "long_term_intention"
    Constraint -> "constraint"
  }
}

/// How a kind reads in a sentence: "preference", "current intention".
pub fn kind_words(k: ItemKind) -> String {
  string.replace(kind_code(k), "_", " ")
}

pub fn parse_kind(code: String) -> Result(ItemKind, String) {
  let wanted = string.replace(string.lowercase(string.trim(code)), "-", "_")
  case list.find(all_kinds(), fn(k) { kind_code(k) == wanted }) {
    Ok(k) -> Ok(k)
    Error(Nil) ->
      Error(
        "unknown author item kind: "
        <> code
        <> " (kinds: "
        <> string.join(list.map(all_kinds(), kind_code), ", ")
        <> ")",
      )
  }
}

pub type Item {
  Item(
    id: String,
    project_id: String,
    number: Int,
    kind: ItemKind,
    text: String,
    /// Where it applies ("dialogue", "chapter 3"); "" for the whole work.
    scope: String,
    /// Why it was removed, once it is; None while it holds.
    removed: Option(String),
    revision: Int,
    created_by: String,
    created_at: String,
    updated_at: String,
  )
}

pub fn alias(item: Item) -> String {
  prefix <> "-" <> ids.format_number(item.number)
}

pub fn is_removed(item: Item) -> Bool {
  option.is_some(item.removed)
}

/// Only the author speaks for the author.
fn only_the_author(ctx: Context, what: String) -> Result(Nil, String) {
  case ctx.actor {
    Author -> Ok(Nil)
    _ ->
      Error(
        "only the author can "
        <> what
        <> " confirmed preferences, intentions and constraints; what an agent infers is kept apart (FR-AUT-002)",
      )
  }
}

fn clean_text(input: String) -> Result(String, String) {
  let clean = text.squash_whitespace(input)
  case clean, string.length(clean) > max_text {
    "", _ -> Error("an author item needs a text")
    _, True -> Error("the text is longer than " <> int.to_string(max_text) <> " characters")
    _, False -> Ok(clean)
  }
}

fn clean_scope(input: String) -> Result(String, String) {
  let clean = text.squash_whitespace(input)
  case string.length(clean) > max_scope {
    True -> Error("the scope is longer than " <> int.to_string(max_scope) <> " characters")
    False -> Ok(clean)
  }
}

pub fn record(
  ctx: Context,
  project_id: String,
  number: Int,
  kind: ItemKind,
  item_text: String,
  scope: String,
  item_id: String,
  event_id: String,
) -> Result(#(Item, DomainEvent), String) {
  use _ <- try(only_the_author(ctx, "record"))
  use clean <- try(clean_text(item_text))
  use scope <- try(clean_scope(scope))
  let item =
    Item(
      id: item_id,
      project_id: project_id,
      number: number,
      kind: kind,
      text: clean,
      scope: scope,
      removed: None,
      revision: 1,
      created_by: kinds.actor_code(ctx.actor),
      created_at: ctx.now,
      updated_at: ctx.now,
    )
  Ok(#(item, event.new(ctx, event_id, "AuthorItemRecorded", project_id, item_id, snapshot(item))))
}

/// A change to an item: a new kind, text or scope. Each is optional.
pub type Change {
  Change(kind: Option(ItemKind), text: Option(String), scope: Option(String))
}

pub fn change(ctx: Context, item: Item, c: Change, event_id: String) -> Result(#(Item, DomainEvent), String) {
  use _ <- try(only_the_author(ctx, "change"))
  use _ <- try(case item.removed {
    Some(_) -> Error(alias(item) <> " was removed; record a new item instead")
    None -> Ok(Nil)
  })
  use new_text <- try(case c.text {
    Some(t) -> clean_text(t)
    None -> Ok(item.text)
  })
  use new_scope <- try(case c.scope {
    Some(s) -> clean_scope(s)
    None -> Ok(item.scope)
  })
  let changed = Item(..item, kind: option.unwrap(c.kind, item.kind), text: new_text, scope: new_scope)
  let before = fields(item)
  let differences = list.filter(fields(changed), fn(pair) { list.key_find(before, pair.0) != Ok(pair.1) })
  case differences {
    [] -> Error("nothing to change: " <> alias(item) <> " already says this")
    _ -> {
      let next = Item(..changed, revision: item.revision + 1, updated_at: ctx.now)
      let payload =
        JObject([
          #("item_id", JString(item.id)),
          #("revision", JInt(next.revision)),
          #("changed", JObject(differences)),
        ])
      Ok(#(next, event.new(ctx, event_id, "AuthorItemChanged", item.project_id, item.id, payload)))
    }
  }
}

/// Mark an item removed. The reason is kept; it may be empty.
pub fn remove(ctx: Context, item: Item, reason: String, event_id: String) -> Result(#(Item, DomainEvent), String) {
  use _ <- try(only_the_author(ctx, "remove"))
  case item.removed {
    Some(_) -> Error(alias(item) <> " is already removed")
    None -> {
      let why = text.squash_whitespace(reason)
      let next = Item(..item, removed: Some(why), revision: item.revision + 1, updated_at: ctx.now)
      let payload =
        JObject([
          #("item_id", JString(item.id)),
          #("revision", JInt(next.revision)),
          #("removed", JString(why)),
        ])
      Ok(#(next, event.new(ctx, event_id, "AuthorItemRemoved", item.project_id, item.id, payload)))
    }
  }
}

/// Accepts `7`, `000007`, `AUT-000007` (any case) or a machine id.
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
        _ -> Error("author item numbers start at 000001: " <> input)
      }
    False, True -> Ok(ids.ByMachineId(string.lowercase(trimmed)))
    False, False -> Error("not an author item reference: " <> input <> " (use AUT-000001, a number or an id)")
  }
}

fn fields(item: Item) -> List(#(String, Json)) {
  [
    #("kind", JString(kind_code(item.kind))),
    #("text", JString(item.text)),
    #("scope", JString(item.scope)),
  ]
}

pub fn snapshot(item: Item) -> Json {
  JObject(
    list.flatten([
      [
        #("item_id", JString(item.id)),
        #("number", JInt(item.number)),
        #("alias", JString(alias(item))),
      ],
      fields(item),
      [
        #("removed", case item.removed {
          Some(why) -> JString(why)
          None -> JNull
        }),
        #("revision", JInt(item.revision)),
        #("created_by", JString(item.created_by)),
        #("created_at", JString(item.created_at)),
        #("updated_at", JString(item.updated_at)),
      ],
    ]),
  )
}

fn try(r: Result(a, String), next: fn(a) -> Result(b, String)) -> Result(b, String) {
  case r {
    Ok(v) -> next(v)
    Error(e) -> Error(e)
  }
}
