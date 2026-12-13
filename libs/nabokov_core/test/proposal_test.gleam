import gleam/list
import gleam/string
import nabokov_core/event.{Context}
import nabokov_core/json
import nabokov_core/kinds.{Agent, Author}
import nabokov_core/proposal.{Draft}

fn author() {
  Context(Author, "2026-12-13T03:00:00Z", "c1")
}

fn agent() {
  Context(Agent("helper"), "2026-12-13T03:00:00Z", "c2")
}

fn draft(action: String) {
  Draft(
    action: action,
    targets: ["a1", "a2", "a1"],
    motivation: "  Both scenes   mention the ferry ",
    observations: ["IDE-000002 says 1952", "SCN-000003 says 1953"],
    benefit: "",
    cost: "",
    risks: ["the link may be wrong"],
  )
}

// FR-ACT-002: an agent proposes without running anything.
pub fn an_agent_proposes_test() {
  let assert Ok(#(p, evt)) = proposal.propose(agent(), "p1", 1, draft("link"), "x1", "e1")
  let assert "ProposalCreated" = evt.event_type
  let assert "PRP-000001" = proposal.alias(p)
  let assert ["a1", "a2"] = p.targets
  let assert "Both scenes mention the ferry" = p.motivation
  let assert "local" = p.cost
  let assert "any_actor" = p.authorization
  let assert proposal.Pending = p.status
  let assert "agent:helper" = p.created_by
  let assert proposal.Suggestions = proposal.section(p)
  let assert True = string.contains(json.to_string(proposal.snapshot(p)), "\"decided_by\":null")
}

pub fn a_proposal_needs_a_known_action_and_a_motivation_test() {
  let assert Error(e) = proposal.propose(agent(), "p1", 1, draft("teleport"), "x1", "e1")
  let assert True = string.starts_with(e, "no action is called teleport")
  let assert Error("a proposal needs a motivation") =
    proposal.propose(agent(), "p1", 1, Draft(..draft("link"), motivation: "  "), "x1", "e1")
  let assert Error("an empty observation was given") =
    proposal.propose(agent(), "p1", 1, Draft(..draft("link"), observations: [" "]), "x1", "e1")
  let many = list.repeat("a", 21)
  let assert Error("at most 20 risks") =
    proposal.propose(agent(), "p1", 1, Draft(..draft("link"), risks: many), "x1", "e1")
}

// FR-DEL-001: each pending proposal goes to its part of the inbox.
pub fn inbox_sections_test() {
  let section = fn(action) {
    let assert Ok(#(p, _)) = proposal.propose(agent(), "p1", 1, draft(action), "x1", "e1")
    proposal.section(p)
  }
  let assert proposal.ResearchOpportunities = section("research")
  let assert proposal.ResearchOpportunities = section("verify")
  let assert proposal.Inconsistencies = section("contradict")
  let assert proposal.Inconsistencies = section("detect_inconsistency")
  let assert proposal.PendingApprovals = section("promote_to_canon")
  let assert proposal.PendingApprovals = section("summarize")
  let assert proposal.Suggestions = section("propose_composition")
}

// Only the author accepts or declines; a decline says why.
pub fn the_author_decides_test() {
  let assert Ok(#(p, _)) = proposal.propose(agent(), "p1", 1, draft("promote_to_canon"), "x1", "e1")
  let assert Error(e) = proposal.decide(agent(), p, proposal.Accepted, "", "e2")
  let assert True = string.starts_with(e, "only the author can accept or decline")
  let assert Error("a proposal needs a reason") = proposal.decide(author(), p, proposal.Declined, " ", "e2")
  let assert Ok(#(d, evt)) = proposal.decide(author(), p, proposal.Declined, "not yet", "e2")
  let assert "ProposalDecided" = evt.event_type
  let assert #(proposal.Declined, "not yet", "author", 2) = #(d.status, d.reason, d.decided_by, d.revision)
  let assert proposal.Decided = proposal.section(d)
  let assert Error("PRP-000001 is already declined") = proposal.decide(author(), d, proposal.Accepted, "", "e3")
  let assert Ok(#(a, _)) = proposal.decide(author(), p, proposal.Accepted, "", "e3")
  let assert proposal.Accepted = a.status
}

// The proposer, or the author, may withdraw; another agent may not.
pub fn withdrawing_test() {
  let assert Ok(#(p, _)) = proposal.propose(agent(), "p1", 1, draft("link"), "x1", "e1")
  let other = Context(Agent("other"), "2026-12-13T03:00:00Z", "c3")
  let assert Error(e) = proposal.decide(other, p, proposal.Withdrawn, "", "e2")
  let assert True = string.starts_with(e, "only the author or whoever proposed PRP-000001")
  let assert Ok(#(w, _)) = proposal.decide(agent(), p, proposal.Withdrawn, "found a better link", "e2")
  let assert #(proposal.Withdrawn, "agent:helper") = #(w.status, w.decided_by)
  let assert Ok(_) = proposal.decide(author(), p, proposal.Withdrawn, "", "e2")
  let assert Error(_) = proposal.decide(author(), p, proposal.Pending, "", "e2")
}

pub fn references_test() {
  let assert Ok(_) = proposal.parse_reference("prp-000003")
  let assert Ok(_) = proposal.parse_reference("3")
  let assert Error(_) = proposal.parse_reference("AUT-000003")
  let assert Ok(proposal.Withdrawn) = proposal.parse_status(" Withdrawn")
  let assert Error(_) = proposal.parse_status("done")
}
