import gleam/list
import gleam/string
import nabokov_core/event.{Context}
import nabokov_core/execution.{
  Cancelled, Done, Failed, Go, Limits, Running, Stop, Stopped, Succeeded, Waiting,
}
import nabokov_core/json.{JObject, JString}
import nabokov_core/kinds.{Agent, Author}

const now = "2026-12-13T03:40:00Z"

fn author() {
  Context(Author, now, "c1")
}

fn agent(name: String) {
  Context(Agent(name), now, "c2")
}

fn input(n: String) {
  JObject([#("artifact", JString(n)), #("tags", json.JArray([JString("theme:sea")]))])
}

fn started(limits, hold) {
  let assert Ok(#(r, e)) =
    execution.start(agent("helper"), "p1", 1, "annotate", [input("1"), input("2"), input("3")], ["a1", "a2", "a3"], "any_actor", "", limits, hold, "r1", "e1")
  #(r, e)
}

fn go(r, elapsed, estimate) {
  let assert Ok(n) = execution.next(r, elapsed, estimate)
  n
}

fn step(r, tokens) {
  let assert Ok(#(r, _)) = execution.record(agent("helper"), r, True, "tagged", tokens, "e")
  r
}

pub fn start_checks_action_inputs_and_limits_test() {
  let assert Ok(#(r, e)) =
    execution.start(author(), "p1", 3, "link", [JObject([]) ], [], "author", "", execution.default_limits(1), False, "r1", "e1")
  assert execution.alias(r) == "RUN-000003"
  assert r.status == Running
  assert r.running_since == now
  assert e.event_type == "RunStarted"
  let assert Error(m) =
    execution.start(author(), "p1", 1, "summarize", [JObject([]) ], [], "author", "", execution.default_limits(1), False, "r", "e")
  assert string.contains(m, "calls a model")
  let assert Error(m) =
    execution.start(author(), "p1", 1, "summarize_all", [JObject([]) ], [], "author", "", execution.default_limits(1), False, "r", "e")
  assert string.contains(m, "does not run as a run yet")
  let assert Error(_) =
    execution.start(author(), "p1", 1, "link", [ ], [], "author", "", execution.default_limits(1), False, "r", "e")
  let assert Error(_) =
    execution.start(author(), "p1", 1, "link", [JString("x") ], [], "author", "", execution.default_limits(1), False, "r", "e")
  let assert Error(m) =
    execution.start(author(), "p1", 1, "link", [JObject([]) ], [], "author", "", Limits(1, 0, 0), False, "r", "e")
  assert string.contains(m, "time limit")
  let assert Error(_) =
    execution.start(author(), "p1", 1, "link", [JObject([]) ], [], "author", "", Limits(101, 60, 0), False, "r", "e")
  let assert Error(_) =
    execution.start(author(), "p1", 1, "link", [JObject([]) ], [], "author", "", Limits(1, 60, -1), False, "r", "e")
  assert execution.default_limits(3) == Limits(3, 60, 0)
}

pub fn steps_run_in_order_until_done_test() {
  let #(r, _) = started(execution.default_limits(3), False)
  let assert Go(1, _) = go(r, 0, 0)
  let r = step(r, 0)
  let assert Go(2, _) = go(r, 10, 0)
  let r = step(step(r, 0), 0)
  assert go(r, 20, 0) == Done
  let assert Error(_) = execution.record(agent("helper"), r, True, "extra", 0, "e")
  let assert Ok(#(r, e)) = execution.finish(agent("helper"), r, Succeeded, "", "e9")
  assert r.status == Succeeded
  assert r.finished_at == now
  assert e.event_type == "RunFinished"
  assert execution.steps_done(r) == 3
}

pub fn step_limit_stops_the_run_test() {
  let #(r, _) = started(Limits(2, 60, 0), False)
  let r = step(step(r, 0), 0)
  let assert Stop(why) = go(r, 0, 0)
  assert why == "the step limit of 2 was reached after 2 of 3 steps"
  let assert Ok(#(r, _)) = execution.finish(agent("helper"), r, Stopped, why, "e")
  assert r.reason == why
  let assert Error(_) = execution.next(r, 0, 0)
}

pub fn time_limit_stops_the_run_test() {
  let #(r, _) = started(Limits(3, 2, 0), False)
  let r = step(r, 0)
  let assert Go(2, _) = go(r, 2000, 0)
  let assert Stop(why) = go(r, 2001, 0)
  assert why == "the time limit of 2 seconds passed after 1 of 3 steps"
}

pub fn token_budget_stops_before_and_after_test() {
  let #(r, _) = started(Limits(3, 60, 100), False)
  let assert Go(1, _) = go(r, 0, 60)
  let r = step(r, 60)
  let assert Stop(why) = go(r, 0, 60)
  assert why == "step 2 would spend 60 tokens, but 40 of the budget of 100 are left after 1 of 3 steps"
  let r = step(r, 70)
  let assert Stop(why) = go(r, 0, 0)
  assert string.starts_with(why, "the token budget of 100 was overspent (130 used)")
}

pub fn hold_resume_and_cancel_test() {
  let #(r, _) = started(execution.default_limits(3), True)
  assert r.status == Waiting
  assert r.running_since == ""
  let assert Error(_) = execution.next(r, 0, 0)
  let assert Error(m) = execution.resume(agent("other"), r, "e")
  assert string.contains(m, "only the author or whoever started RUN-000001")
  let assert Ok(#(r, e)) = execution.resume(agent("helper"), r, "e2")
  assert r.status == Running
  assert e.event_type == "RunResumed"
  let assert Error(_) = execution.resume(author(), r, "e")
  let r = step(r, 0)
  let assert Error(_) = execution.cancel(author(), r, "", "e")
  let assert Ok(#(r, e)) = execution.cancel(author(), r, "wrong chapter", "e3")
  assert r.status == Cancelled
  assert r.reason == "cancelled by author after 1 of 3 steps: wrong chapter"
  assert e.event_type == "RunFinished"
  let assert Error(m) = execution.cancel(author(), r, "again", "e")
  assert m == "RUN-000001 is cancelled already"
}

pub fn a_failed_step_is_recorded_test() {
  let #(r, _) = started(execution.default_limits(3), False)
  let assert Ok(#(r, _)) = execution.record(agent("helper"), r, False, "SCN-000009 does not exist", 0, "e")
  let assert Ok(#(r, _)) = execution.finish(agent("helper"), r, Failed, "step 1 failed: SCN-000009 does not exist", "e")
  assert r.status == Failed
  assert list.map(r.steps, fn(s) { s.ok }) == [False]
  let assert Error(_) = execution.finish(agent("helper"), r, Failed, "", "e")
  let assert Error(_) = execution.finish(author(), r, Cancelled, "x", "e")
}

pub fn references_test() {
  assert execution.parse_reference("RUN-000002") == Ok(execution_ref(2))
  assert execution.parse_reference("run-7") == Ok(execution_ref(7))
  let assert Error(_) = execution.parse_reference("PRP-000001")
  let assert Ok(Waiting) = execution.parse_status("Waiting")
}

fn execution_ref(n: Int) {
  let assert Ok(r) = execution.parse_reference(string.inspect(n))
  r
}

/// N11: a run of a model action names its model and has a token budget;
/// a local action names none. The model is in the record only when set.
pub fn a_model_run_names_its_model_and_budget_test() {
  let start = fn(action, model, tokens) {
    execution.start_with_model(author(), "p1", 1, action, model, [JObject([])], [], "author", "", Limits(1, 60, tokens), False, "r", "e")
  }
  let assert Ok(#(r, e)) = start("summarize", "mock/mock-small", 500)
  assert r.model == "mock/mock-small"
  let assert JObject(fields) = e.payload
  assert list.key_find(fields, "model") == Ok(JString("mock/mock-small"))
  let assert Error(m) = start("summarize", "mock/mock-small", 0)
  assert string.contains(m, "token budget")
  let assert Error(m) = start("summarize", "mock", 500)
  assert string.contains(m, "provider/model")
  let assert Error(m) = start("annotate", "mock/mock-small", 500)
  assert string.contains(m, "calls no model")
  let assert Ok(#(local, e2)) = start("annotate", "", 0)
  assert local.model == ""
  let assert JObject(fields2) = e2.payload
  assert list.key_find(fields2, "model") == Error(Nil)
}
