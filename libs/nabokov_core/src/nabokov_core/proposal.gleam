//// Action proposals (spec §18.4; FR-ACT-002) and the deliberation inbox
//// they fill (spec §31.8; FR-DEL-001).
////
//// An agent, or the author, can propose an action from the act model's
//// catalog without running it: which action, on which artifacts, why,
//// what was observed, what it would bring, what it would cost and what
//// could go wrong. The proposal waits in the inbox until the author
//// accepts or declines it, or its proposer withdraws it.
////
//// Accepting records the author's approval and nothing more: no action
//// runs from a proposal until execution records exist (FR-ACT-005, N10.4).
//// Every step is an event, and nothing is deleted.

import gleam/int
import gleam/list
import gleam/string
import nabokov_core/act
import nabokov_core/event.{type Context, type DomainEvent}
import nabokov_core/ids
import nabokov_core/json.{type Json, JArray, JInt, JNull, JObject, JString}
import nabokov_core/kinds.{Author}
import nabokov_core/text

pub const prefix = "PRP"

/// The longest motivation, benefit, cost, observation, risk or reason.
pub const max_text = 2000

/// At most this many targets, observations or risks.
pub const max_items = 20

pub type Status {
  Pending
  Accepted
  Declined
  Withdrawn
}

pub fn status_code(s: Status) -> String {
  case s {
    Pending -> "pending"
    Accepted -> "accepted"
    Declined -> "declined"
    Withdrawn -> "withdrawn"
  }
}

pub fn parse_status(code: String) -> Result(Status, String) {
  case string.lowercase(string.trim(code)) {
    "pending" -> Ok(Pending)
    "accepted" -> Ok(Accepted)
    "declined" -> Ok(Declined)
    "withdrawn" -> Ok(Withdrawn)
    _ -> Error("a proposal status is pending, accepted, declined or withdrawn, not " <> code)
  }
}

pub type Proposal {
  Proposal(
    id: String,
    project_id: String,
    number: Int,
    /// The catalog id of the action, such as `link`.
    action: String,
    /// Machine ids of the target artifacts, in the order given.
    targets: List(String),
    motivation: String,
    observations: List(String),
    benefit: String,
    /// The proposer's estimate, in words; the action's cost class is in
    /// the catalog.
    cost: String,
    risks: List(String),
    /// The action's authorization when the proposal was made.
    authorization: String,
    status: Status,
    /// Why it was accepted, declined or withdrawn; "" while pending.
    reason: String,
    decided_by: String,
    revision: Int,
    created_by: String,
    created_at: String,
    updated_at: String,
  )
}

pub fn alias(p: Proposal) -> String {
  prefix <> "-" <> ids.format_number(p.number)
}

/// What a proposal asks for, before the ids are assigned.
pub type Draft {
  Draft(
    action: String,
    targets: List(String),
    motivation: String,
    observations: List(String),
    benefit: String,
    cost: String,
    risks: List(String),
  )
}

fn clean(input: String, what: String, required: Bool) -> Result(String, String) {
  let c = text.squash_whitespace(input)
  case c, string.length(c) > max_text {
    "", _ if required -> Error("a proposal needs a " <> what)
    _, True -> Error("the " <> what <> " is longer than " <> int.to_string(max_text) <> " characters")
    _, False -> Ok(c)
  }
}

fn clean_all(items: List(String), what: String) -> Result(List(String), String) {
  case list.length(items) > max_items {
    True -> Error("at most " <> int.to_string(max_items) <> " " <> what <> "s")
    False ->
      list.try_map(items, fn(i) {
        case clean(i, what, False) {
          Ok("") -> Error("an empty " <> what <> " was given")
          other -> other
        }
      })
  }
}

pub fn propose(
  ctx: Context,
  project_id: String,
  number: Int,
  draft: Draft,
  proposal_id: String,
  event_id: String,
) -> Result(#(Proposal, DomainEvent), String) {
  use action <- try(act.find(draft.action))
  use motivation <- try(clean(draft.motivation, "motivation", True))
  use observations <- try(clean_all(draft.observations, "observation"))
  use risks <- try(clean_all(draft.risks, "risk"))
  use benefit <- try(clean(draft.benefit, "benefit", False))
  use cost <- try(clean(draft.cost, "cost", False))
  use targets <- try(case list.length(draft.targets) > max_items {
    True -> Error("at most " <> int.to_string(max_items) <> " targets")
    False -> Ok(list.unique(draft.targets))
  })
  let p =
    Proposal(
      id: proposal_id,
      project_id: project_id,
      number: number,
      action: action.id,
      targets: targets,
      motivation: motivation,
      observations: observations,
      benefit: benefit,
      cost: case cost {
        "" -> act.cost_code(action.cost)
        _ -> cost
      },
      risks: risks,
      authorization: act.authorization_code(action.authorization),
      status: Pending,
      reason: "",
      decided_by: "",
      revision: 1,
      created_by: kinds.actor_code(ctx.actor),
      created_at: ctx.now,
      updated_at: ctx.now,
    )
  Ok(#(p, event.new(ctx, event_id, "ProposalCreated", project_id, proposal_id, snapshot(p))))
}

/// The author accepts or declines; the proposer or the author withdraws.
pub fn decide(ctx: Context, p: Proposal, to: Status, reason: String, event_id: String) -> Result(#(Proposal, DomainEvent), String) {
  let who = kinds.actor_code(ctx.actor)
  use _ <- try(case to, ctx.actor {
    Pending, _ -> Error("a decision is accepted, declined or withdrawn")
    Withdrawn, Author -> Ok(Nil)
    Withdrawn, _ if who == p.created_by -> Ok(Nil)
    Withdrawn, _ -> Error("only the author or whoever proposed " <> alias(p) <> " can withdraw it")
    _, Author -> Ok(Nil)
    _, _ ->
      Error(
        "only the author can accept or decline a proposal; an agent can propose, and withdraw its own (FR-ACT-002)",
      )
  })
  use _ <- try(case p.status {
    Pending -> Ok(Nil)
    other -> Error(alias(p) <> " is already " <> status_code(other))
  })
  use why <- try(clean(reason, "reason", to == Declined))
  let next =
    Proposal(..p, status: to, reason: why, decided_by: who, revision: p.revision + 1, updated_at: ctx.now)
  let payload =
    JObject([
      #("proposal_id", JString(p.id)),
      #("revision", JInt(next.revision)),
      #("status", JString(status_code(to))),
      #("reason", JString(why)),
      #("decided_by", JString(who)),
    ])
  Ok(#(next, event.new(ctx, event_id, "ProposalDecided", p.project_id, p.id, payload)))
}

/// Accepts `7`, `000007`, `PRP-000007` (any case) or a machine id.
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
        _ -> Error("proposal numbers start at 000001: " <> input)
      }
    False, True -> Ok(ids.ByMachineId(string.lowercase(trimmed)))
    False, False -> Error("not a proposal reference: " <> input <> " (use PRP-000001, a number or an id)")
  }
}

// The deliberation inbox (FR-DEL-001) ----------------------------------------

/// The parts of the inbox, in the order spec §31.8 lists them.
pub type Section {
  Suggestions
  ResearchOpportunities
  Inconsistencies
  PendingApprovals
  Decided
}

pub fn section_title(s: Section) -> String {
  case s {
    Suggestions -> "Suggestions"
    ResearchOpportunities -> "Research opportunities"
    Inconsistencies -> "Inconsistencies"
    PendingApprovals -> "Waiting for your approval"
    Decided -> "Decided"
  }
}

pub fn section_code(s: Section) -> String {
  case s {
    Suggestions -> "suggestions"
    ResearchOpportunities -> "research_opportunities"
    Inconsistencies -> "inconsistencies"
    PendingApprovals -> "pending_approvals"
    Decided -> "decided"
  }
}

pub fn all_sections() -> List(Section) {
  [Suggestions, ResearchOpportunities, Inconsistencies, PendingApprovals, Decided]
}

/// Where a proposal goes in the inbox. Pending proposals for actions that
/// only the author may run, or that need approval, are approvals; research
/// and verification are research opportunities; contradictions and
/// inconsistencies are inconsistencies; the rest are suggestions.
pub fn section(p: Proposal) -> Section {
  case p.status, p.action {
    Pending, "research" | Pending, "verify" -> ResearchOpportunities
    Pending, "contradict" | Pending, "detect_inconsistency" -> Inconsistencies
    Pending, _ ->
      case p.authorization {
        "any_actor" -> Suggestions
        _ -> PendingApprovals
      }
    _, _ -> Decided
  }
}

fn strings(items: List(String)) -> Json {
  JArray(list.map(items, JString))
}

pub fn snapshot(p: Proposal) -> Json {
  JObject([
    #("proposal_id", JString(p.id)),
    #("number", JInt(p.number)),
    #("alias", JString(alias(p))),
    #("action", JString(p.action)),
    #("targets", strings(p.targets)),
    #("motivation", JString(p.motivation)),
    #("observations", strings(p.observations)),
    #("benefit", JString(p.benefit)),
    #("cost", JString(p.cost)),
    #("risks", strings(p.risks)),
    #("authorization", JString(p.authorization)),
    #("status", JString(status_code(p.status))),
    #("reason", JString(p.reason)),
    #("decided_by", case p.decided_by {
      "" -> JNull
      who -> JString(who)
    }),
    #("revision", JInt(p.revision)),
    #("created_by", JString(p.created_by)),
    #("created_at", JString(p.created_at)),
    #("updated_at", JString(p.updated_at)),
  ])
}

fn try(r: Result(a, String), next: fn(a) -> Result(b, String)) -> Result(b, String) {
  case r {
    Ok(v) -> next(v)
    Error(e) -> Error(e)
  }
}
