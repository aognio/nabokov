//// Graduated autonomy (spec §19; FR-ACT-003, FR-ACT-004; ANNE-P012).
////
//// A project has one of four levels, which say how far an agent (an AI
//// tool) may act without asking:
////
//// - manual: agents may read, but change nothing and propose nothing;
//// - advisory: agents may read and propose, but change nothing;
//// - approval: agents may run what the catalog lets any actor run (cheap,
////   local and undoable, such as capturing or linking); anything else
////   needs a proposal the author accepts. This is the default, and what
////   Nabokov did before levels existed;
//// - delegated: as approval, and an agent may also run an action that
////   needs approval when an active policy covers it.
////
//// A policy is the author's explicit, scoped permission for one action:
//// which artifact kinds, which provider, how many model tokens per run,
//// until when, whether private material may be touched, and how deep a
//// run may go. The author can revoke it, and a revoked or expired policy
//// covers nothing from the next check on.
////
//// No level and no policy lets an agent run an action the catalog keeps
//// for the author, such as promoting to canon (FR-ACT-007, FR-CAN-002).
//// The author's own commands are never limited by the level.
////
//// Only the author changes the level or grants and revokes policies, with
//// a reason, and each change is an event.

import gleam/int
import gleam/list
import gleam/order
import gleam/string
import nabokov_core/act.{type Action}
import nabokov_core/event.{type Context, type DomainEvent}
import nabokov_core/ids
import nabokov_core/json.{type Json, JArray, JBool, JInt, JNull, JObject, JString}
import nabokov_core/kinds.{type Actor, Author, System}
import nabokov_core/text

pub const level_event = "AutonomyLevelChanged"

pub const prefix = "POL"

/// The longest reason or provider name, in characters.
pub const max_text = 500

/// The deepest a delegated run may go.
pub const max_depth_limit = 5

pub type Level {
  Manual
  Advisory
  ApprovalBased
  Delegated
}

/// What a project starts at: what Nabokov allowed before levels existed.
pub fn default_level() -> Level {
  ApprovalBased
}

pub fn level_code(level: Level) -> String {
  case level {
    Manual -> "manual"
    Advisory -> "advisory"
    ApprovalBased -> "approval"
    Delegated -> "delegated"
  }
}

pub fn all_levels() -> List(Level) {
  [Manual, Advisory, ApprovalBased, Delegated]
}

pub fn parse_level(code: String) -> Result(Level, String) {
  case string.lowercase(string.trim(code)) {
    "manual" -> Ok(Manual)
    "advisory" -> Ok(Advisory)
    "approval" -> Ok(ApprovalBased)
    "delegated" -> Ok(Delegated)
    _ -> Error("an autonomy level is manual, advisory, approval or delegated, not " <> code)
  }
}

/// The level in words, for people.
pub fn level_words(level: Level) -> String {
  case level {
    Manual -> "manual: AI tools may read, but change nothing and propose nothing"
    Advisory -> "advisory: AI tools may read and propose, but change nothing"
    ApprovalBased ->
      "approval: AI tools may run cheap, local, undoable actions; anything else waits for your approval"
    Delegated -> "delegated: as approval, and AI tools may run what an active policy covers"
  }
}

/// Change a project's level. `current` is the level now, so a change that
/// changes nothing is refused rather than logged twice.
pub fn set_level(
  ctx: Context,
  project_id: String,
  current: Level,
  to: Level,
  reason: String,
  event_id: String,
) -> Result(DomainEvent, String) {
  use _ <- try(author_only(ctx, "change the autonomy level"))
  use why <- try(clean(reason, "reason", True))
  case current == to {
    True -> Error("the project is " <> level_code(to) <> " already")
    False ->
      Ok(event.new(
        ctx,
        event_id,
        level_event,
        project_id,
        project_id,
        JObject([
          #("level", JString(level_code(to))),
          #("previous", JString(level_code(current))),
          #("reason", JString(why)),
        ]),
      ))
  }
}

// Policies -------------------------------------------------------------------

pub type Policy {
  Policy(
    id: String,
    project_id: String,
    number: Int,
    /// The catalog id of the action it covers.
    action: String,
    /// Artifact kind codes it covers; empty for any kind.
    kinds: List(String),
    /// The AI provider it covers; "" for any.
    provider: String,
    /// The most model tokens one run may spend; 0 for none.
    max_tokens: Int,
    /// When it stops covering anything, as an RFC 3339 time; "" for never.
    until: String,
    /// Whether a run may touch private material (the project's privacy
    /// setting must allow it too, FR-AUT-005).
    private: Bool,
    /// How many steps deep one run may go, 1 to 5.
    max_depth: Int,
    reason: String,
    /// Why it was revoked; "" while it holds.
    revoked: String,
    revoked_by: String,
    revision: Int,
    created_by: String,
    created_at: String,
    updated_at: String,
  )
}

pub type Grant {
  Grant(
    action: String,
    kinds: List(String),
    provider: String,
    max_tokens: Int,
    until: String,
    private: Bool,
    max_depth: Int,
    reason: String,
  )
}

pub fn alias(p: Policy) -> String {
  prefix <> "-" <> ids.format_number(p.number)
}

/// Give an agent permission for one action, within bounds.
pub fn grant(
  ctx: Context,
  project_id: String,
  number: Int,
  g: Grant,
  policy_id: String,
  event_id: String,
) -> Result(#(Policy, DomainEvent), String) {
  use _ <- try(author_only(ctx, "grant a policy"))
  use action <- try(act.find(g.action))
  use _ <- try(case action.authorization {
    act.AuthorOnly ->
      Error(action.id <> " is for the author only; no policy lets an agent run it (FR-ACT-007)")
    act.AnyActor ->
      Error(action.id <> " needs no policy: agents may run it at the approval and delegated levels")
    act.AgentNeedsApproval -> Ok(Nil)
  })
  use kind_codes <- try(
    list.try_map(g.kinds, fn(k) {
      case kinds.parse_kind(k) {
        Ok(kind) -> Ok(kinds.kind_code(kind))
        Error(message) -> Error(message)
      }
    }),
  )
  use provider <- try(clean(g.provider, "provider", False))
  use _ <- try(case g.max_tokens < 0, action.cost {
    True, _ -> Error("max tokens cannot be negative")
    False, act.Local -> Ok(Nil)
    False, _ if g.max_tokens == 0 ->
      Error(action.id <> " spends model tokens; give the most one run may spend")
    False, _ -> Ok(Nil)
  })
  use until <- try(parse_until(g.until, ctx.now))
  use _ <- try(case g.max_depth < 1 || g.max_depth > max_depth_limit {
    True -> Error("the maximum depth is 1 to " <> int.to_string(max_depth_limit))
    False -> Ok(Nil)
  })
  use why <- try(clean(g.reason, "reason", True))
  let p =
    Policy(
      id: policy_id,
      project_id: project_id,
      number: number,
      action: action.id,
      kinds: list.unique(kind_codes),
      provider: provider,
      max_tokens: g.max_tokens,
      until: until,
      private: g.private,
      max_depth: g.max_depth,
      reason: why,
      revoked: "",
      revoked_by: "",
      revision: 1,
      created_by: kinds.actor_code(ctx.actor),
      created_at: ctx.now,
      updated_at: ctx.now,
    )
  Ok(#(p, event.new(ctx, event_id, "PolicyGranted", project_id, policy_id, snapshot(p))))
}

/// Take a policy back. It covers nothing from the next check on.
pub fn revoke(ctx: Context, p: Policy, reason: String, event_id: String) -> Result(#(Policy, DomainEvent), String) {
  use _ <- try(author_only(ctx, "revoke a policy"))
  use why <- try(clean(reason, "reason", True))
  case p.revoked {
    "" -> {
      let who = kinds.actor_code(ctx.actor)
      let next = Policy(..p, revoked: why, revoked_by: who, revision: p.revision + 1, updated_at: ctx.now)
      let payload =
        JObject([
          #("policy_id", JString(p.id)),
          #("revision", JInt(next.revision)),
          #("reason", JString(why)),
          #("revoked_by", JString(who)),
        ])
      Ok(#(next, event.new(ctx, event_id, "PolicyRevoked", p.project_id, p.id, payload)))
    }
    _ -> Error(alias(p) <> " is revoked already")
  }
}

/// Whether a policy still covers anything at `now`.
pub fn is_active(p: Policy, now: String) -> Bool {
  p.revoked == "" && { p.until == "" || string.compare(now, p.until) == order.Lt }
}

/// "active", "expired" or "revoked".
pub fn state_code(p: Policy, now: String) -> String {
  case p.revoked, is_active(p, now) {
    "", True -> "active"
    "", False -> "expired"
    _, _ -> "revoked"
  }
}

/// `YYYY-MM-DD` means the end of that day, UTC; a full time must be UTC
/// (`…Z`). It must be later than now.
fn parse_until(input: String, now: String) -> Result(String, String) {
  let s = string.trim(input)
  let full = case string.length(s) {
    0 -> Ok("")
    10 -> Ok(s <> "T23:59:59Z")
    20 -> Ok(s)
    _ -> Error(bad_until(s))
  }
  use t <- try(full)
  case t {
    "" -> Ok("")
    _ ->
      case well_formed(t) {
        False -> Error(bad_until(s))
        True ->
          case string.compare(now, t) == order.Lt {
            True -> Ok(t)
            False -> Error("the end time " <> t <> " has passed already")
          }
      }
  }
}

fn bad_until(s: String) -> String {
  "an end time is YYYY-MM-DD or YYYY-MM-DDTHH:MM:SSZ (UTC), not " <> s
}

fn well_formed(t: String) -> Bool {
  let digit = fn(c) { string.contains("0123456789", c) && c != "" }
  let chars = string.to_graphemes(t)
  let pattern = string.to_graphemes("dddd-dd-ddTdd:dd:ddZ")
  list.length(chars) == list.length(pattern)
  && list.all(list.zip(chars, pattern), fn(pair) {
    case pair.1 {
      "d" -> digit(pair.0)
      other -> pair.0 == other
    }
  })
}

// Checking a request ---------------------------------------------------------

/// What an actor wants to do: run one action on material of these kinds.
pub type Request {
  Request(
    actor: Actor,
    action: Action,
    /// Kind codes of the target artifacts.
    kinds: List(String),
    /// Whether any target is private material.
    private: Bool,
    /// The AI provider that would do the work; "" when none.
    provider: String,
    /// The model tokens the run would spend at most.
    tokens: Int,
    /// How many steps deep the run goes; 1 for a single action.
    depth: Int,
    now: String,
  )
}

pub type Verdict {
  /// It may run now.
  Allowed(why: String)
  /// It may not run now, but the actor may propose it to the author.
  NeedsApproval(why: String)
  /// It may not run, and an agent may not propose it either.
  Blocked(why: String)
}

pub fn verdict_code(v: Verdict) -> String {
  case v {
    Allowed(_) -> "allowed"
    NeedsApproval(_) -> "needs_approval"
    Blocked(_) -> "blocked"
  }
}

pub fn verdict_reason(v: Verdict) -> String {
  case v {
    Allowed(why) | NeedsApproval(why) | Blocked(why) -> why
  }
}

/// Decide whether `request` may run at `level`, given the project's
/// policies. Pure: the same inputs give the same verdict.
pub fn check(level: Level, policies: List(Policy), request: Request) -> Verdict {
  let a = request.action
  case request.actor {
    Author -> Allowed("the author's own command; levels limit only AI tools")
    System -> Allowed("Nabokov's own upkeep")
    _ ->
      case a.authorization, level {
        act.AuthorOnly, _ ->
          Blocked(a.id <> " is for the author only; no level or policy lets an agent run it (FR-ACT-007)")
        _, Manual ->
          case changes_work(a) {
            False -> Allowed("manual: reading is allowed")
            True -> Blocked("the project is manual: AI tools may read, but not change or propose anything")
          }
        _, Advisory ->
          case changes_work(a) {
            False -> Allowed("advisory: reading is allowed")
            True -> NeedsApproval("the project is advisory: AI tools may propose " <> a.id <> ", not run it")
          }
        act.AnyActor, _ -> Allowed(a.id <> " is local and undoable, so any actor may run it")
        act.AgentNeedsApproval, ApprovalBased ->
          NeedsApproval("the project is at approval: " <> a.id <> " waits for the author to accept a proposal")
        act.AgentNeedsApproval, Delegated -> covered(policies, request)
      }
  }
}

fn changes_work(a: Action) -> Bool {
  list.contains(a.capabilities, act.WriteRepository) || list.contains(a.capabilities, act.CallModel)
}

fn covered(policies: List(Policy), request: Request) -> Verdict {
  let mine = list.filter(policies, fn(p) { p.action == request.action.id })
  case mine {
    [] -> NeedsApproval("no policy covers " <> request.action.id <> "; propose it, or grant a policy")
    _ ->
      case list.find(mine, fn(p) { miss(p, request) == "" }) {
        Ok(p) -> Allowed(alias(p) <> " covers it")
        Error(Nil) ->
          NeedsApproval(
            string.join(list.map(mine, fn(p) { alias(p) <> " " <> miss(p, request) }), "; ")
            <> "; propose it instead",
          )
      }
  }
}

/// Why `p` does not cover `r`, or "" when it does.
fn miss(p: Policy, r: Request) -> String {
  let outside = list.filter(r.kinds, fn(k) { !list.contains(p.kinds, k) })
  case p.revoked != "", is_active(p, r.now) {
    True, _ -> "is revoked"
    _, False -> "expired at " <> p.until
    _, _ ->
      case p.kinds != [] && outside != [] {
        True -> "does not cover kind " <> string.join(list.unique(outside), ", ")
        False ->
          case p.provider != "" && p.provider != r.provider {
            True -> "covers provider " <> p.provider <> " only"
            False ->
              case r.tokens > p.max_tokens {
                True ->
                  "allows " <> int.to_string(p.max_tokens) <> " tokens a run, not " <> int.to_string(r.tokens)
                False ->
                  case r.private && !p.private {
                    True -> "does not cover private material"
                    False ->
                      case r.depth > p.max_depth {
                        True -> "allows depth " <> int.to_string(p.max_depth) <> ", not " <> int.to_string(r.depth)
                        False -> ""
                      }
                  }
              }
          }
      }
  }
}

/// Whether an agent may propose at all at this level.
pub fn may_propose(level: Level, actor: Actor) -> Result(Nil, String) {
  case actor, level {
    Author, _ | System, _ -> Ok(Nil)
    _, Manual -> Error("the project is manual: AI tools may read, but not change or propose anything")
    _, _ -> Ok(Nil)
  }
}

/// Whether an agent may change the work directly at this level (an MCP
/// tool that writes). Proposing has its own check.
pub fn may_write(level: Level, actor: Actor) -> Result(Nil, String) {
  case actor, level {
    Author, _ | System, _ -> Ok(Nil)
    _, Manual -> Error("the project is manual: AI tools may read, but not change or propose anything")
    _, Advisory -> Error("the project is advisory: AI tools may read and propose, not change the work; use action_propose")
    _, _ -> Ok(Nil)
  }
}

// JSON and helpers -----------------------------------------------------------

pub fn snapshot(p: Policy) -> Json {
  JObject([
    #("policy_id", JString(p.id)),
    #("number", JInt(p.number)),
    #("alias", JString(alias(p))),
    #("action", JString(p.action)),
    #("kinds", JArray(list.map(p.kinds, JString))),
    #("provider", JString(p.provider)),
    #("max_tokens", JInt(p.max_tokens)),
    #("until", case p.until {
      "" -> JNull
      t -> JString(t)
    }),
    #("private", JBool(p.private)),
    #("max_depth", JInt(p.max_depth)),
    #("reason", JString(p.reason)),
    #("revoked", case p.revoked {
      "" -> JNull
      r -> JString(r)
    }),
    #("revoked_by", case p.revoked_by {
      "" -> JNull
      r -> JString(r)
    }),
    #("revision", JInt(p.revision)),
    #("created_by", JString(p.created_by)),
    #("created_at", JString(p.created_at)),
    #("updated_at", JString(p.updated_at)),
  ])
}

/// `POL-000001`, `1` or a policy's id.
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
        _ -> Error("policy numbers start at 000001: " <> input)
      }
    False, True -> Ok(ids.ByMachineId(string.lowercase(trimmed)))
    False, False -> Error("not a policy reference: " <> input <> " (use POL-000001, a number or an id)")
  }
}

fn author_only(ctx: Context, what: String) -> Result(Nil, String) {
  case ctx.actor {
    Author -> Ok(Nil)
    _ -> Error("only the author can " <> what <> " (FR-ACT-004)")
  }
}

fn clean(input: String, what: String, required: Bool) -> Result(String, String) {
  let c = text.squash_whitespace(input)
  case c, string.length(c) > max_text {
    "", _ if required -> Error("say why, with a " <> what)
    _, True -> Error("the " <> what <> " is longer than " <> int.to_string(max_text) <> " characters")
    _, False -> Ok(c)
  }
}

fn try(r: Result(a, String), next: fn(a) -> Result(b, String)) -> Result(b, String) {
  case r {
    Ok(v) -> next(v)
    Error(e) -> Error(e)
  }
}
