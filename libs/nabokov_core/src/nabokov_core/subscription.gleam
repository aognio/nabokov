//// Subscriptions (spec §20; FR-DEL-004): an artifact asks to be compared
//// with new material, without a running agent per artifact.
////
//// The author declares what an artifact watches: some of its `theme:` tags
//// or entities it mentions (all of them by default). One shared runtime
//// reads the new events since it last looked, finds the artifacts they
//// touched, and compares each with every active subscription. New material
//// that carries a watched thing is compared with the subscribed artifact by
//// the same rules as `opportunity.discover`, and the subscription adds one
//// `watched` basis, worth 1: so a new note tagged like an old hypothesis is
//// enough for an opportunity, which a theme alone would not be. Only
//// material that arrived after the subscription counts.
////
//// Declaring and cancelling are the author's: a subscription decides what
//// the program looks at on its own, so an AI tool may not set one.

import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result.{try}
import gleam/string
import nabokov_core/event.{type Context, type DomainEvent}
import nabokov_core/ids
import nabokov_core/json.{type Json, JArray, JInt, JObject, JString}
import nabokov_core/kinds.{Author}
import nabokov_core/opportunity.{type Facts, type Found, Basis, Watched}
import nabokov_core/text

pub const prefix = "SUB"

/// The most things one subscription watches.
pub const max_watch = 20

pub const max_reason = 1000

pub type Status {
  Active
  Cancelled
}

pub fn status_code(s: Status) -> String {
  case s {
    Active -> "active"
    Cancelled -> "cancelled"
  }
}

pub fn parse_status(code: String) -> Result(Status, String) {
  case code {
    "active" -> Ok(Active)
    "cancelled" -> Ok(Cancelled)
    _ -> Error("unknown subscription status: " <> code <> " (active or cancelled)")
  }
}

/// One watched thing: `theme` with the tag's value, or `entity` with the
/// entity's id; `label` is how to show it (`theme:exile`, `Marek (CHR-000001)`).
pub type Watch {
  Watch(kind: String, key: String, label: String)
}

pub type Subscription {
  Subscription(
    id: String,
    project_id: String,
    number: Int,
    artifact_id: String,
    artifact_alias: String,
    watch: List(Watch),
    /// Only events after this sequence number are new to it.
    since_seq: Int,
    status: Status,
    reason: String,
    revision: Int,
    created_by: String,
    created_at: String,
    updated_at: String,
  )
}

pub fn alias(s: Subscription) -> String {
  prefix <> "-" <> ids.format_number(s.number)
}

/// What the author asked to watch: "" for everything the artifact has, or
/// `theme:VALUE` and entity ids, checked against what it has.
pub fn choose(target: Facts, wanted: List(String)) -> Result(List(Watch), String) {
  let own =
    list.append(
      list.map(list.unique(target.themes), fn(t) { Watch("theme", t, "theme:" <> t) }),
      list.map(list.unique(target.entities), fn(e) { Watch("entity", e.0, e.1) }),
    )
  use chosen <- try(case wanted {
    [] -> Ok(own)
    _ ->
      list.try_map(list.unique(wanted), fn(w) {
        case list.find(own, fn(o) { o.key == w && o.kind == "entity" || "theme:" <> o.key == w && o.kind == "theme" }) {
          Ok(found) -> Ok(found)
          Error(_) ->
            Error(target.alias <> " has no " <> w <> " to watch; it can watch its own theme: tags and the entities it mentions")
        }
      })
  })
  case chosen {
    [] -> Error(target.alias <> " has no theme: tags or mentions to watch; tag it or mention an entity first")
    _ ->
      case list.length(chosen) > max_watch {
        True -> Error("a subscription watches at most " <> int.to_string(max_watch) <> " things")
        False -> Ok(chosen)
      }
  }
}

/// Declare a subscription (the author only).
pub fn declare(
  ctx: Context,
  project_id: String,
  number: Int,
  target: Facts,
  watch: List(Watch),
  since_seq: Int,
  reason: String,
  id: String,
  event_id: String,
) -> Result(#(Subscription, DomainEvent), String) {
  use _ <- try(author_only(ctx, "declares"))
  use why <- try(clean(reason))
  let s =
    Subscription(
      id: id,
      project_id: project_id,
      number: number,
      artifact_id: target.id,
      artifact_alias: target.alias,
      watch: watch,
      since_seq: since_seq,
      status: Active,
      reason: why,
      revision: 1,
      created_by: kinds.actor_code(ctx.actor),
      created_at: ctx.now,
      updated_at: ctx.now,
    )
  Ok(#(s, event.new(ctx, event_id, "SubscriptionDeclared", project_id, id, snapshot(s))))
}

/// Cancel an active subscription, with a reason (the author only).
pub fn cancel(ctx: Context, s: Subscription, reason: String, event_id: String) -> Result(#(Subscription, DomainEvent), String) {
  use _ <- try(author_only(ctx, "cancels"))
  use _ <- try(case s.status {
    Active -> Ok(Nil)
    Cancelled -> Error(alias(s) <> " is already cancelled")
  })
  use why <- try(clean(reason))
  use _ <- try(case why {
    "" -> Error("cancelling a subscription needs a reason")
    _ -> Ok(Nil)
  })
  let next = Subscription(..s, status: Cancelled, reason: why, revision: s.revision + 1, updated_at: ctx.now)
  Ok(#(
    next,
    event.new(
      ctx,
      event_id,
      "SubscriptionCancelled",
      s.project_id,
      s.id,
      JObject([
        #("subscription_id", JString(s.id)),
        #("changed", JObject([#("status", JString("cancelled")), #("reason", JString(why))])),
        #("revision", JInt(next.revision)),
      ]),
    ),
  ))
}

fn author_only(ctx: Context, verb: String) -> Result(Nil, String) {
  case ctx.actor {
    Author -> Ok(Nil)
    _ -> Error("only the author " <> verb <> " a subscription: it decides what the program looks at on its own")
  }
}

fn clean(reason: String) -> Result(String, String) {
  let c = text.squash_whitespace(reason)
  case string.length(c) > max_reason {
    True -> Error("the reason is longer than " <> int.to_string(max_reason) <> " characters")
    False -> Ok(c)
  }
}

/// What the subscribed artifact has in common with new material, if the
/// material carries something it watches and the pair scores enough.
/// `target` is the subscribed artifact as it is now.
pub fn evaluate(s: Subscription, target: Facts, new: Facts) -> Option(Found) {
  let hits =
    list.filter(s.watch, fn(w) {
      case w.kind {
        "theme" -> list.contains(new.themes, w.key)
        _ -> list.any(new.entities, fn(e) { e.0 == w.key })
      }
    })
  case s.status, hits, new.id == s.artifact_id {
    Active, [_, ..], False -> {
      let label =
        alias(s) <> " watches " <> string.join(list.map(hits, fn(w) { w.label }), ", ") <> " for " <> s.artifact_alias
      let bases = list.append(opportunity.compare(target, new), [Basis(Watched, alias(s), label)])
      case opportunity.found_from(target, new, bases) {
        Ok(found) -> Some(found)
        Error(_) -> None
      }
    }
    _, _, _ -> None
  }
}

// JSON -------------------------------------------------------------------------

pub fn watch_to_json(w: Watch) -> Json {
  JObject([#("kind", JString(w.kind)), #("key", JString(w.key)), #("label", JString(w.label))])
}

pub fn watch_list_to_json(ws: List(Watch)) -> Json {
  JArray(list.map(ws, watch_to_json))
}

pub fn watch_from_json(value: Json) -> Result(Watch, String) {
  case value {
    JObject(fields) ->
      case list.key_find(fields, "kind"), list.key_find(fields, "key"), list.key_find(fields, "label") {
        Ok(JString(kind)), Ok(JString(key)), Ok(JString(label)) -> Ok(Watch(kind, key, label))
        _, _, _ -> Error("a watched thing needs kind, key and label")
      }
    _ -> Error("a watched thing is an object")
  }
}

pub fn snapshot(s: Subscription) -> Json {
  JObject([
    #("subscription_id", JString(s.id)),
    #("number", JInt(s.number)),
    #("alias", JString(alias(s))),
    #("artifact_id", JString(s.artifact_id)),
    #("artifact_alias", JString(s.artifact_alias)),
    #("watch", watch_list_to_json(s.watch)),
    #("since_seq", JInt(s.since_seq)),
    #("status", JString(status_code(s.status))),
    #("reason", JString(s.reason)),
    #("revision", JInt(s.revision)),
    #("created_by", JString(s.created_by)),
    #("created_at", JString(s.created_at)),
    #("updated_at", JString(s.updated_at)),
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
        _ -> Error("subscription numbers start at 000001: " <> input)
      }
    False, True -> Ok(ids.ByMachineId(string.lowercase(trimmed)))
    False, False -> Error("not a subscription reference: " <> input <> " (use SUB-000001, a number or an id)")
  }
}
