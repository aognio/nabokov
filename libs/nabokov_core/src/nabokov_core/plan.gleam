//// Plans with approval gates (spec §18; FR-ACT-006).
////
//// A plan is an explicit list of steps. Each step is one run of a catalog
//// action (see `execution`), may depend on earlier steps, and may have an
//// approval gate: the plan stops before a gated step until the author
//// approves it. There is no planner: the author or an AI tool writes the
//// plan, and nothing in it runs until someone runs the plan.
////
//// Steps run in order. A step whose dependency did not succeed is skipped;
//// steps that do not depend on it still run. The plan ends when no step is
//// left: succeeded when every step did, failed otherwise.
////
//// This module decides; it does no I/O. The app asks `next`, carries out
//// what it says, and records the outcome with `wait`, `record_step` and
//// `finish`.

import gleam/int
import gleam/list
import gleam/string
import nabokov_core/event.{type Context, type DomainEvent}
import nabokov_core/execution
import nabokov_core/ids
import nabokov_core/json.{type Json, JArray, JBool, JInt, JNull, JObject, JString}
import nabokov_core/kinds.{Author}
import nabokov_core/text

pub const prefix = "PLN"

/// At most this many steps in one plan.
pub const max_steps = 20

/// The longest title.
pub const max_title = 200

/// The longest reason.
pub const max_text = 2000

pub type StepStatus {
  /// Not run yet.
  Pending
  StepSucceeded
  /// Its run failed, stopped or could not start.
  StepFailed
  /// A step it depends on did not succeed, or the plan was cancelled.
  Skipped
}

pub fn step_status_code(s: StepStatus) -> String {
  case s {
    Pending -> "pending"
    StepSucceeded -> "succeeded"
    StepFailed -> "failed"
    Skipped -> "skipped"
  }
}

pub fn parse_step_status(code: String) -> Result(StepStatus, String) {
  case code {
    "pending" -> Ok(Pending)
    "succeeded" -> Ok(StepSucceeded)
    "failed" -> Ok(StepFailed)
    "skipped" -> Ok(Skipped)
    _ -> Error("a plan step is pending, succeeded, failed or skipped, not " <> code)
  }
}

pub type Status {
  /// Ready to run, or running.
  Open
  /// Stopped before a gated step that the author has not approved.
  Waiting
  Succeeded
  Failed
  Cancelled
}

pub fn status_code(s: Status) -> String {
  case s {
    Open -> "open"
    Waiting -> "waiting"
    Succeeded -> "succeeded"
    Failed -> "failed"
    Cancelled -> "cancelled"
  }
}

pub fn parse_status(code: String) -> Result(Status, String) {
  case string.lowercase(string.trim(code)) {
    "open" -> Ok(Open)
    "waiting" -> Ok(Waiting)
    "succeeded" -> Ok(Succeeded)
    "failed" -> Ok(Failed)
    "cancelled" -> Ok(Cancelled)
    _ -> Error("a plan status is open, waiting, succeeded, failed or cancelled, not " <> code)
  }
}

pub fn is_finished(s: Status) -> Bool {
  case s {
    Open | Waiting -> False
    _ -> True
  }
}

/// A step as its author writes it.
pub type StepSpec {
  StepSpec(action: String, inputs: List(Json), after: List(Int), gate: Bool)
}

pub type PlanStep {
  PlanStep(
    number: Int,
    action: String,
    /// One input object per run step, as the action's input schema says.
    inputs: List(Json),
    /// Earlier steps that must succeed first.
    after: List(Int),
    /// Whether the plan stops here until the author approves.
    gate: Bool,
    /// Who approved the gate; "" until then.
    approved_by: String,
    /// The run that carried it out; "" until then.
    run_id: String,
    status: StepStatus,
    /// Why it failed or was skipped; "" otherwise.
    reason: String,
  )
}

pub type Plan {
  Plan(
    id: String,
    project_id: String,
    number: Int,
    title: String,
    steps: List(PlanStep),
    created_by: String,
    status: Status,
    /// Why it failed or was cancelled; "" otherwise.
    reason: String,
    finished_at: String,
    revision: Int,
    created_at: String,
    updated_at: String,
  )
}

pub fn alias(p: Plan) -> String {
  prefix <> "-" <> ids.format_number(p.number)
}

fn try(r: Result(a, String), next: fn(a) -> Result(b, String)) -> Result(b, String) {
  case r {
    Ok(v) -> next(v)
    Error(e) -> Error(e)
  }
}

fn clean(input: String, what: String, limit: Int) -> Result(String, String) {
  let c = text.squash_whitespace(input)
  case c, string.length(c) > limit {
    "", _ -> Error("say why, with a " <> what)
    _, True -> Error("the " <> what <> " is longer than " <> int.to_string(limit) <> " characters")
    _, False -> Ok(c)
  }
}

fn check_step(spec: StepSpec, number: Int) -> Result(PlanStep, String) {
  let where = "step " <> int.to_string(number) <> ": "
  use _ <- try(case list.contains(execution.runnable(), spec.action) {
    True -> Ok(Nil)
    False ->
      Error(
        where
        <> spec.action
        <> " does not run as a run yet; plans carry out "
        <> string.join(execution.runnable(), ", "),
      )
  })
  use _ <- try(case list.length(spec.inputs) {
    0 -> Error(where <> "a step needs at least one input")
    n if n > execution.max_steps ->
      Error(where <> "a step has at most " <> int.to_string(execution.max_steps) <> " inputs")
    _ -> Ok(Nil)
  })
  use _ <- try(case
    list.all(spec.inputs, fn(i) {
      case i {
        JObject(_) -> True
        _ -> False
      }
    })
  {
    True -> Ok(Nil)
    False -> Error(where <> "each input is a JSON object")
  })
  use _ <- try(case list.find(spec.after, fn(d) { d < 1 || d >= number }) {
    Ok(d) ->
      Error(where <> "it can depend only on earlier steps, not on step " <> int.to_string(d))
    Error(Nil) -> Ok(Nil)
  })
  Ok(PlanStep(
    number: number,
    action: spec.action,
    inputs: spec.inputs,
    after: list.unique(list.sort(spec.after, int.compare)),
    gate: spec.gate,
    approved_by: "",
    run_id: "",
    status: Pending,
    reason: "",
  ))
}

/// Write a plan. Dependencies point only backwards, so a plan has no
/// cycles. Checking each input against the action's input schema is the
/// caller's job.
pub fn create(
  ctx: Context,
  project_id: String,
  number: Int,
  title: String,
  specs: List(StepSpec),
  plan_id: String,
  event_id: String,
) -> Result(#(Plan, DomainEvent), String) {
  use t <- try(case clean(title, "title", max_title) {
    Ok(t) -> Ok(t)
    Error(_) if title == "" -> Error("a plan needs a title")
    Error(e) -> Error(e)
  })
  use _ <- try(case list.length(specs) {
    0 -> Error("a plan needs at least one step")
    n if n > max_steps -> Error("a plan has at most " <> int.to_string(max_steps) <> " steps")
    _ -> Ok(Nil)
  })
  use steps <- try(
    list.index_map(specs, fn(s, i) { #(s, i + 1) })
    |> list.try_map(fn(p) { check_step(p.0, p.1) }),
  )
  let p =
    Plan(
      id: plan_id,
      project_id: project_id,
      number: number,
      title: t,
      steps: steps,
      created_by: kinds.actor_code(ctx.actor),
      status: Open,
      reason: "",
      finished_at: "",
      revision: 1,
      created_at: ctx.now,
      updated_at: ctx.now,
    )
  Ok(#(p, event.new(ctx, event_id, "PlanCreated", project_id, plan_id, snapshot(p))))
}

/// What to do next with a plan.
pub type Next {
  /// Run this step now.
  RunStep(step: PlanStep)
  /// Skip this step: a step it depends on did not succeed.
  Skip(step: PlanStep, reason: String)
  /// Stop before this step until the author approves its gate.
  AtGate(step: PlanStep)
  /// No step is left; end the plan with this status and reason.
  Finish(status: Status, reason: String)
}

fn step_of(p: Plan, n: Int) -> Result(PlanStep, Nil) {
  list.find(p.steps, fn(s) { s.number == n })
}

/// The next thing to do, looking at the first pending step.
pub fn next(p: Plan) -> Next {
  case list.find(p.steps, fn(s) { s.status == Pending }) {
    Error(Nil) -> {
      let missed = list.filter(p.steps, fn(s) { s.status != StepSucceeded })
      case missed {
        [] -> Finish(Succeeded, "")
        _ ->
          Finish(
            Failed,
            string.join(
              list.map(missed, fn(s) { "step " <> int.to_string(s.number) <> " " <> step_status_code(s.status) }),
              "; ",
            ),
          )
      }
    }
    Ok(s) -> {
      let blocked =
        list.find(s.after, fn(d) {
          case step_of(p, d) {
            Ok(dep) -> dep.status != StepSucceeded
            Error(Nil) -> True
          }
        })
      case blocked, s.gate && s.approved_by == "" {
        Ok(d), _ -> Skip(s, "step " <> int.to_string(d) <> " did not succeed")
        Error(Nil), True -> AtGate(s)
        Error(Nil), False -> RunStep(s)
      }
    }
  }
}

fn may_steer(ctx: Context, p: Plan, verb: String) -> Result(Nil, String) {
  case ctx.actor {
    Author -> Ok(Nil)
    _ ->
      case kinds.actor_code(ctx.actor) == p.created_by {
        True -> Ok(Nil)
        False -> Error("only the author or whoever wrote " <> alias(p) <> " can " <> verb <> " it")
      }
  }
}

fn open(p: Plan) -> Result(Nil, String) {
  case is_finished(p.status) {
    False -> Ok(Nil)
    True -> Error(alias(p) <> " is " <> status_code(p.status) <> " already")
  }
}

/// Check that this actor may run the plan now.
pub fn may_run(ctx: Context, p: Plan) -> Result(Nil, String) {
  use _ <- try(may_steer(ctx, p, "run"))
  open(p)
}

fn bump(p: Plan, ctx: Context) -> Plan {
  Plan(..p, revision: p.revision + 1, updated_at: ctx.now)
}

/// The author approves a gated step. Approving runs nothing: the next run
/// of the plan carries the step out.
pub fn approve(ctx: Context, p: Plan, number: Int, event_id: String) -> Result(#(Plan, DomainEvent), String) {
  use _ <- try(case ctx.actor {
    Author -> Ok(Nil)
    _ -> Error("only the author approves a plan's gate")
  })
  use _ <- try(open(p))
  use s <- try(case step_of(p, number) {
    Ok(s) -> Ok(s)
    Error(Nil) -> Error(alias(p) <> " has no step " <> int.to_string(number))
  })
  use _ <- try(case s.gate, s.approved_by, s.status {
    False, _, _ -> Error("step " <> int.to_string(number) <> " has no gate")
    True, "", Pending -> Ok(Nil)
    True, "", other -> Error("step " <> int.to_string(number) <> " is " <> step_status_code(other) <> " already")
    True, _, _ -> Error("step " <> int.to_string(number) <> " is approved already")
  })
  let by = kinds.actor_code(ctx.actor)
  let next =
    Plan(
      ..bump(p, ctx),
      status: Open,
      steps: list.map(p.steps, fn(x) {
        case x.number == number {
          True -> PlanStep(..x, approved_by: by)
          False -> x
        }
      }),
    )
  let payload =
    JObject([
      #("plan_id", JString(p.id)),
      #("revision", JInt(next.revision)),
      #("step", JInt(number)),
      #("approved_by", JString(by)),
      #("status", JString(status_code(next.status))),
    ])
  Ok(#(next, event.new(ctx, event_id, "PlanGateApproved", p.project_id, p.id, payload)))
}

/// The plan stops before a gated step. `Error` when it already waits there,
/// so running a waiting plan again writes nothing.
pub fn wait(ctx: Context, p: Plan, number: Int, event_id: String) -> Result(#(Plan, DomainEvent), String) {
  use _ <- try(case p.status {
    Waiting -> Error(alias(p) <> " already waits for the author at step " <> int.to_string(number))
    Open -> Ok(Nil)
    _ -> open(p)
  })
  let next = Plan(..bump(p, ctx), status: Waiting)
  let payload =
    JObject([
      #("plan_id", JString(p.id)),
      #("revision", JInt(next.revision)),
      #("step", JInt(number)),
    ])
  Ok(#(next, event.new(ctx, event_id, "PlanWaiting", p.project_id, p.id, payload)))
}

/// Record how a step ended: succeeded or failed with its run, or skipped.
pub fn record_step(
  ctx: Context,
  p: Plan,
  number: Int,
  run_id: String,
  to: StepStatus,
  reason: String,
  event_id: String,
) -> Result(#(Plan, DomainEvent), String) {
  use _ <- try(open(p))
  use s <- try(case step_of(p, number) {
    Ok(s) -> Ok(s)
    Error(Nil) -> Error(alias(p) <> " has no step " <> int.to_string(number))
  })
  use _ <- try(case s.status, to {
    Pending, Pending -> Error("a step ends as succeeded, failed or skipped")
    Pending, _ -> Ok(Nil)
    other, _ -> Error("step " <> int.to_string(number) <> " is " <> step_status_code(other) <> " already")
  })
  use why <- try(case to, string.trim(reason) {
    StepSucceeded, _ -> Ok("")
    _, "" -> Error("say why step " <> int.to_string(number) <> " did not succeed")
    _, r -> Ok(string.slice(text.squash_whitespace(r), 0, max_text))
  })
  let next =
    Plan(
      ..bump(p, ctx),
      status: Open,
      steps: list.map(p.steps, fn(x) {
        case x.number == number {
          True -> PlanStep(..x, run_id: run_id, status: to, reason: why)
          False -> x
        }
      }),
    )
  let payload =
    JObject([
      #("plan_id", JString(p.id)),
      #("revision", JInt(next.revision)),
      #("step", JInt(number)),
      #("run_id", or_null(run_id)),
      #("status", JString(step_status_code(to))),
      #("reason", JString(why)),
    ])
  Ok(#(next, event.new(ctx, event_id, "PlanStepFinished", p.project_id, p.id, payload)))
}

/// End a plan when `next` says `Finish`.
pub fn finish(ctx: Context, p: Plan, event_id: String) -> Result(#(Plan, DomainEvent), String) {
  use _ <- try(open(p))
  case next(p) {
    Finish(to, why) -> end(ctx, p, to, why, p.steps, event_id)
    _ -> Error(alias(p) <> " has steps left")
  }
}

/// The author, or whoever wrote it, cancels a plan that has not finished.
/// Steps that ran stay; the pending ones are skipped.
pub fn cancel(ctx: Context, p: Plan, reason: String, event_id: String) -> Result(#(Plan, DomainEvent), String) {
  use _ <- try(may_steer(ctx, p, "cancel"))
  use _ <- try(open(p))
  use why <- try(clean(reason, "reason", max_text))
  let steps =
    list.map(p.steps, fn(s) {
      case s.status {
        Pending -> PlanStep(..s, status: Skipped, reason: cancelled_step)
        _ -> s
      }
    })
  end(ctx, p, Cancelled, "cancelled by " <> kinds.actor_code(ctx.actor) <> ": " <> why, steps, event_id)
}

fn end(
  ctx: Context,
  p: Plan,
  to: Status,
  why: String,
  steps: List(PlanStep),
  event_id: String,
) -> Result(#(Plan, DomainEvent), String) {
  let next = Plan(..bump(p, ctx), status: to, reason: why, steps: steps, finished_at: ctx.now)
  // The steps a cancel skipped, so replay can skip them too.
  let skipped =
    list.filter_map(list.zip(p.steps, steps), fn(pair) {
      case pair.0.status, pair.1.status {
        Pending, Skipped -> Ok(JInt(pair.0.number))
        _, _ -> Error(Nil)
      }
    })
  let payload =
    JObject([
      #("plan_id", JString(p.id)),
      #("revision", JInt(next.revision)),
      #("status", JString(status_code(to))),
      #("reason", JString(why)),
      #("finished_at", JString(ctx.now)),
      #("skipped", JArray(skipped)),
    ])
  Ok(#(next, event.new(ctx, event_id, "PlanFinished", p.project_id, p.id, payload)))
}

/// How many steps ran (succeeded or failed); skipped ones did not.
pub fn steps_run(p: Plan) -> Int {
  list.count(p.steps, fn(s) { s.status == StepSucceeded || s.status == StepFailed })
}

/// Steps that ran, of all steps: "1 of 2 steps ran".
pub fn progress(p: Plan) -> String {
  let done = steps_run(p)
  let total = list.length(p.steps)
  int.to_string(done)
  <> " of "
  <> int.to_string(total)
  <> case total {
    1 -> " step"
    _ -> " steps"
  }
  <> " ran"
}

fn or_null(t: String) -> Json {
  case t {
    "" -> JNull
    _ -> JString(t)
  }
}

/// The reason a cancel gives the steps it skips.
pub const cancelled_step = "the plan was cancelled"

pub fn step_json(s: PlanStep) -> Json {
  JObject([
    #("number", JInt(s.number)),
    #("action", JString(s.action)),
    #("inputs", JArray(s.inputs)),
    #("after", JArray(list.map(s.after, JInt))),
    #("gate", JBool(s.gate)),
    #("approved_by", or_null(s.approved_by)),
    #("run_id", or_null(s.run_id)),
    #("status", JString(step_status_code(s.status))),
    #("reason", JString(s.reason)),
  ])
}

/// The whole plan, as `PlanCreated` records it and the export writes it.
pub fn snapshot(p: Plan) -> Json {
  JObject([
    #("plan_id", JString(p.id)),
    #("number", JInt(p.number)),
    #("alias", JString(alias(p))),
    #("title", JString(p.title)),
    #("steps", JArray(list.map(p.steps, step_json))),
    #("created_by", JString(p.created_by)),
    #("status", JString(status_code(p.status))),
    #("reason", JString(p.reason)),
    #("finished_at", or_null(p.finished_at)),
    #("revision", JInt(p.revision)),
    #("created_at", JString(p.created_at)),
    #("updated_at", JString(p.updated_at)),
  ])
}

fn ints(items: List(Json)) -> Result(List(Int), Nil) {
  list.try_map(items, fn(i) {
    case i {
      JInt(n) -> Ok(n)
      _ -> Error(Nil)
    }
  })
}

fn text_or_null(j: Json) -> Result(String, Nil) {
  case j {
    JString(t) -> Ok(t)
    JNull -> Ok("")
    _ -> Error(Nil)
  }
}

/// Read back a step that `step_json` wrote.
pub fn step_from_json(value: Json) -> Result(PlanStep, Nil) {
  case value {
    JObject(f) ->
      case
        list.key_find(f, "number"),
        list.key_find(f, "action"),
        list.key_find(f, "inputs"),
        list.key_find(f, "after"),
        list.key_find(f, "gate"),
        list.key_find(f, "approved_by"),
        list.key_find(f, "run_id"),
        list.key_find(f, "status"),
        list.key_find(f, "reason")
      {
        Ok(JInt(n)),
          Ok(JString(action)),
          Ok(JArray(inputs)),
          Ok(JArray(after)),
          Ok(JBool(gate)),
          Ok(approved),
          Ok(run),
          Ok(JString(status)),
          Ok(JString(reason))
        ->
          case ints(after), text_or_null(approved), text_or_null(run), parse_step_status(status) {
            Ok(a), Ok(ap), Ok(r), Ok(st) ->
              Ok(PlanStep(
                number: n,
                action: action,
                inputs: inputs,
                after: a,
                gate: gate,
                approved_by: ap,
                run_id: r,
                status: st,
                reason: reason,
              ))
            _, _, _, _ -> Error(Nil)
          }
        _, _, _, _, _, _, _, _, _ -> Error(Nil)
      }
    _ -> Error(Nil)
  }
}

/// Accepts `7`, `000007`, `PLN-000007` (any case) or a machine id.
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
        _ -> Error("plan numbers start at 000001: " <> input)
      }
    False, True -> Ok(ids.ByMachineId(string.lowercase(trimmed)))
    False, False -> Error("not a plan reference: " <> input <> " (use PLN-000001, a number or an id)")
  }
}
