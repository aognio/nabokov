import gleam/list
import gleam/string
import nabokov_core/event.{Context}
import nabokov_core/json.{JObject, JString}
import nabokov_core/kinds.{Agent, Author}
import nabokov_core/plan.{
  AtGate, Cancelled, Failed, Finish, Open, Pending, RunStep, Skip, Skipped, StepFailed, StepSpec, StepSucceeded,
  Succeeded, Waiting,
}

const now = "2026-12-13T04:00:00Z"

fn author() {
  Context(Author, now, "c1")
}

fn agent(name: String) {
  Context(Agent(name), now, "c2")
}

fn tag(n: String) {
  JObject([#("artifact", JString(n)), #("tags", json.JArray([JString("theme:sea")]))])
}

fn spec(action: String, after: List(Int), gate: Bool) {
  StepSpec(action, [tag("1")], after, gate)
}

/// Annotate, then (gated, after step 1) promote to canon.
fn two_step() {
  let assert Ok(#(p, e)) =
    plan.create(
      agent("helper"),
      "p1",
      1,
      "Tag the ferry, then make it canon",
      [spec("annotate", [], False), spec("promote_to_canon", [1], True)],
      "pl1",
      "e1",
    )
  assert e.event_type == "PlanCreated"
  p
}

fn step_number(n: plan.Next) -> Int {
  case n {
    RunStep(s) -> s.number
    AtGate(s) -> s.number
    Skip(s, _) -> s.number
    Finish(_, _) -> 0
  }
}

pub fn create_checks_steps_test() {
  let p = two_step()
  assert plan.alias(p) == "PLN-000001"
  assert p.status == Open
  assert p.created_by == "agent:helper"
  let assert Error(m) = plan.create(author(), "p1", 1, "", [spec("link", [], False)], "x", "e")
  assert string.contains(m, "title")
  let assert Error(_) = plan.create(author(), "p1", 1, "t", [], "x", "e")
  let assert Error(m) = plan.create(author(), "p1", 1, "t", [spec("summarize", [], False)], "x", "e")
  assert string.contains(m, "step 1: summarize does not run")
  // A step may depend only on earlier steps: no cycles, no forward links.
  let assert Error(m) = plan.create(author(), "p1", 1, "t", [spec("link", [2], False), spec("link", [], False)], "x", "e")
  assert string.contains(m, "only on earlier steps, not on step 2")
  let assert Error(_) = plan.create(author(), "p1", 1, "t", [spec("link", [1], False)], "x", "e")
  let assert Error(m) = plan.create(author(), "p1", 1, "t", [StepSpec("link", [], [], False)], "x", "e")
  assert string.contains(m, "at least one input")
  let assert Error(_) =
    plan.create(author(), "p1", 1, "t", list.repeat(spec("link", [], False), 21), "x", "e")
}

pub fn a_two_step_plan_waits_at_its_gate_test() {
  let p = two_step()
  assert step_number(plan.next(p)) == 1
  let assert RunStep(_) = plan.next(p)
  let assert Ok(#(p, _)) = plan.record_step(agent("helper"), p, 1, "r1", StepSucceeded, "", "e2")
  let assert AtGate(s) = plan.next(p)
  assert s.number == 2
  let assert Ok(#(p, e)) = plan.wait(agent("helper"), p, 2, "e3")
  assert e.event_type == "PlanWaiting"
  assert p.status == Waiting
  // Waiting again writes nothing.
  let assert Error(_) = plan.wait(agent("helper"), p, 2, "e4")
  // Only the author opens the gate.
  let assert Error(m) = plan.approve(agent("helper"), p, 2, "e5")
  assert string.contains(m, "only the author")
  let assert Error(m) = plan.approve(author(), p, 1, "e5")
  assert string.contains(m, "no gate")
  let assert Ok(#(p, e)) = plan.approve(author(), p, 2, "e5")
  assert e.event_type == "PlanGateApproved"
  assert p.status == Open
  let assert Error(_) = plan.approve(author(), p, 2, "e6")
  let assert RunStep(s) = plan.next(p)
  assert s.approved_by == "author"
  let assert Ok(#(p, _)) = plan.record_step(agent("helper"), p, 2, "r2", StepSucceeded, "", "e7")
  assert plan.next(p) == Finish(Succeeded, "")
  let assert Ok(#(p, e)) = plan.finish(agent("helper"), p, "e8")
  assert e.event_type == "PlanFinished"
  assert p.status == Succeeded
  assert plan.progress(p) == "2 of 2 steps done"
  let assert Error(_) = plan.cancel(author(), p, "late", "e9")
}

pub fn a_failed_step_skips_what_depends_on_it_test() {
  let assert Ok(#(p, _)) =
    plan.create(
      author(),
      "p1",
      2,
      "Three steps",
      [spec("link", [], False), spec("annotate", [1], False), spec("annotate", [], False)],
      "pl2",
      "e1",
    )
  let assert Ok(#(p, _)) = plan.record_step(author(), p, 1, "r1", StepFailed, "RUN-000001 failed", "e2")
  let assert Skip(s, why) = plan.next(p)
  assert s.number == 2
  assert why == "step 1 did not succeed"
  let assert Ok(#(p, _)) = plan.record_step(author(), p, 2, "", Skipped, why, "e3")
  // Step 3 depends on nothing, so it still runs.
  let assert RunStep(s) = plan.next(p)
  assert s.number == 3
  let assert Error(_) = plan.record_step(author(), p, 3, "r3", Pending, "", "e")
  let assert Error(_) = plan.record_step(author(), p, 3, "r3", StepFailed, "", "e")
  let assert Ok(#(p, _)) = plan.record_step(author(), p, 3, "r3", StepSucceeded, "", "e4")
  let assert Error(_) = plan.record_step(author(), p, 3, "r3", StepSucceeded, "", "e")
  assert plan.next(p) == Finish(Failed, "step 1 failed; step 2 skipped")
  let assert Ok(#(p, _)) = plan.finish(author(), p, "e5")
  assert p.reason == "step 1 failed; step 2 skipped"
}

pub fn cancel_skips_pending_steps_test() {
  let p = two_step()
  let assert Error(m) = plan.cancel(agent("other"), p, "no", "e")
  assert string.contains(m, "only the author or whoever wrote PLN-000001")
  let assert Error(_) = plan.cancel(author(), p, " ", "e")
  let assert Ok(#(p, e)) = plan.cancel(agent("helper"), p, "wrong artifact", "e2")
  assert e.event_type == "PlanFinished"
  assert p.status == Cancelled
  assert p.reason == "cancelled by agent:helper: wrong artifact"
  assert list.all(p.steps, fn(s) { s.status == Skipped })
  assert json.to_string(e.payload) |> string.contains("\"skipped\":[1,2]")
  assert list.map(p.steps, fn(s) { plan.step_from_json(plan.step_json(s)) }) == list.map(p.steps, Ok)
  let assert Error(m) = plan.may_run(author(), p)
  assert string.contains(m, "cancelled already")
  let assert Error(m) = plan.may_run(agent("other"), two_step())
  assert string.contains(m, "only the author or whoever wrote")
}

pub fn references_test() {
  let assert Ok(_) = plan.parse_reference("PLN-000002")
  let assert Ok(_) = plan.parse_reference("pln-2")
  let assert Ok(_) = plan.parse_reference("2")
  let assert Error(_) = plan.parse_reference("0")
  let assert Error(_) = plan.parse_reference("RUN-000002")
}
