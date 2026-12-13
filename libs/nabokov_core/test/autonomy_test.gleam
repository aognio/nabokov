import gleam/list
import gleam/string
import nabokov_core/act
import nabokov_core/autonomy.{
  Advisory, Allowed, ApprovalBased, Delegated, Grant, Manual, NeedsApproval, Request,
}
import nabokov_core/event.{Context}
import nabokov_core/json
import nabokov_core/kinds.{type Actor, Agent, Author}

const now = "2026-12-13T03:00:00Z"

fn author() {
  Context(Author, now, "c1")
}

fn agent() {
  Context(Agent("helper"), now, "c2")
}

fn action(name: String) {
  let assert Ok(a) = act.find(name)
  a
}

fn request(actor: Actor, name: String) {
  Request(
    actor: actor,
    action: action(name),
    kinds: ["scene_draft"],
    private: False,
    provider: "mock",
    tokens: 1000,
    depth: 1,
    now: now,
  )
}

fn summarize_grant() {
  Grant(
    action: "summarize",
    kinds: ["scene_draft", "idea"],
    provider: "mock",
    max_tokens: 2000,
    until: "2026-12-31",
    private: False,
    max_depth: 2,
    reason: "summaries of drafts are fine",
  )
}

fn policy() {
  let assert Ok(#(p, _)) = autonomy.grant(author(), "p1", 1, summarize_grant(), "pol1", "e1")
  p
}

// FR-ACT-003: each level allows and blocks the right operations.
pub fn each_level_allows_the_right_operations_test() {
  let bot = Agent("helper")
  let verdict = fn(level, name) { autonomy.verdict_code(autonomy.check(level, [policy()], request(bot, name))) }
  // Reading is allowed at every level.
  let assert ["allowed", "allowed", "allowed", "allowed"] =
    list.map(autonomy.all_levels(), fn(l) { verdict(l, "build_context") })
  // A local, undoable change such as a link.
  let assert ["blocked", "needs_approval", "allowed", "allowed"] =
    list.map(autonomy.all_levels(), fn(l) { verdict(l, "link") })
  // An action that spends model tokens: only a policy at delegated runs it.
  let assert ["blocked", "needs_approval", "needs_approval", "allowed"] =
    list.map(autonomy.all_levels(), fn(l) { verdict(l, "summarize") })
  // The author's own actions are never touched; promote stays the author's.
  let assert ["blocked", "blocked", "blocked", "blocked"] =
    list.map(autonomy.all_levels(), fn(l) { verdict(l, "promote_to_canon") })
  let assert Allowed(_) = autonomy.check(Manual, [], request(Author, "promote_to_canon"))
  let assert Ok(Nil) = autonomy.may_propose(Advisory, bot)
  let assert Error(_) = autonomy.may_propose(Manual, bot)
  let assert Error(message) = autonomy.may_write(Advisory, bot)
  let assert True = string.contains(message, "action_propose")
  let assert Ok(Nil) = autonomy.may_write(Manual, Author)
  let assert ApprovalBased = autonomy.default_level()
}

// FR-ACT-004: a policy is scoped, and every scope is checked.
pub fn a_policy_is_scoped_test() {
  let bot = Agent("helper")
  let base = request(bot, "summarize")
  let check = fn(r) { autonomy.check(Delegated, [policy()], r) }
  let assert Allowed("POL-000001 covers it") = check(base)
  let reason = fn(r) { autonomy.verdict_reason(check(r)) }
  let assert NeedsApproval(_) = check(Request(..base, kinds: ["dialogue"]))
  let assert True = string.contains(reason(Request(..base, kinds: ["dialogue"])), "does not cover kind dialogue")
  let assert True = string.contains(reason(Request(..base, provider: "other")), "covers provider mock only")
  let assert True = string.contains(reason(Request(..base, tokens: 5000)), "allows 2000 tokens a run, not 5000")
  let assert True = string.contains(reason(Request(..base, private: True)), "does not cover private material")
  let assert True = string.contains(reason(Request(..base, depth: 3)), "allows depth 2, not 3")
  let assert True = string.contains(reason(Request(..base, now: "2027-01-01T00:00:00Z")), "expired at 2026-12-31T23:59:59Z")
  let assert True = string.contains(reason(Request(..base, action: action("expand"))), "no policy covers expand")
}

// FR-ACT-004: a revoked policy blocks the next execution.
pub fn a_revoked_policy_covers_nothing_test() {
  let p = policy()
  let r = request(Agent("helper"), "summarize")
  let assert Allowed(_) = autonomy.check(Delegated, [p], r)
  let assert Error(_) = autonomy.revoke(agent(), p, "x", "e2")
  let assert Error(_) = autonomy.revoke(author(), p, "  ", "e2")
  let assert Ok(#(gone, evt)) = autonomy.revoke(author(), p, "too many summaries", "e2")
  let assert "PolicyRevoked" = evt.event_type
  let assert 2 = gone.revision
  let assert "revoked" = autonomy.state_code(gone, now)
  let assert NeedsApproval(why) = autonomy.check(Delegated, [gone], r)
  let assert True = string.contains(why, "POL-000001 is revoked")
  let assert Error("POL-000001 is revoked already") = autonomy.revoke(author(), gone, "again", "e3")
}

// Only the author grants, never for the author's own actions, and every
// bound must make sense.
pub fn granting_rules_test() {
  let g = summarize_grant()
  let assert Error(message) = autonomy.grant(agent(), "p1", 1, g, "pol", "e")
  let assert True = string.contains(message, "only the author")
  let refused = fn(g) {
    let assert Error(message) = autonomy.grant(author(), "p1", 1, g, "pol", "e")
    message
  }
  let assert True = string.contains(refused(Grant(..g, action: "promote_to_canon")), "author only")
  let assert True = string.contains(refused(Grant(..g, action: "link")), "needs no policy")
  let assert True = string.contains(refused(Grant(..g, action: "teleport")), "no action is called")
  let assert True = string.contains(refused(Grant(..g, kinds: ["novel"])), "novel")
  let assert True = string.contains(refused(Grant(..g, max_tokens: 0)), "spends model tokens")
  let assert True = string.contains(refused(Grant(..g, until: "2026-01-01")), "has passed")
  let assert True = string.contains(refused(Grant(..g, until: "next week")), "YYYY-MM-DD")
  let assert True = string.contains(refused(Grant(..g, max_depth: 6)), "1 to 5")
  let assert True = string.contains(refused(Grant(..g, reason: "")), "reason")
  let assert Ok(#(p, evt)) = autonomy.grant(author(), "p1", 7, Grant(..g, until: "", kinds: []), "pol", "e")
  let assert "PolicyGranted" = evt.event_type
  let assert "POL-000007" = autonomy.alias(p)
  let assert "active" = autonomy.state_code(p, "2099-01-01T00:00:00Z")
  let assert True = string.contains(json.to_string(autonomy.snapshot(p)), "\"until\":null")
}

// FR-ACT-003: only the author changes the level, with a reason.
pub fn changing_the_level_test() {
  let assert Error(_) = autonomy.set_level(agent(), "p1", ApprovalBased, Delegated, "x", "e")
  let assert Error(_) = autonomy.set_level(author(), "p1", ApprovalBased, Delegated, "", "e")
  let assert Error("the project is approval already") =
    autonomy.set_level(author(), "p1", ApprovalBased, ApprovalBased, "x", "e")
  let assert Ok(evt) = autonomy.set_level(author(), "p1", ApprovalBased, Manual, "drafting alone this week", "e")
  let assert "AutonomyLevelChanged" = evt.event_type
  let assert True = string.contains(json.to_string(evt.payload), "\"level\":\"manual\"")
  let assert Ok(Delegated) = autonomy.parse_level(" Delegated ")
  let assert Error(_) = autonomy.parse_level("full")
  let assert Ok(_) = autonomy.parse_reference("POL-000003")
  let assert Error(_) = autonomy.parse_reference("PRP-000003")
}
