//// Execution records (spec §21; FR-ACT-005).
////
//// A run carries out one catalog action, once per input, as numbered
//// steps. Every run has an initiating actor, a step limit, a time limit, a
//// token budget, a cancel option and a record: the run itself, and one
//// event for each step, so `nabokov events` shows what happened and why it
//// stopped. The changes a step makes are ordinary events that share the
//// run's correlation id.
////
//// This module decides; it does no I/O. The runner in the app asks `next`
//// before each step, does the step, and reports it with `record`. Time is
//// passed in as milliseconds since the run began running, so the rules are
//// the same in tests and in use.

import gleam/int
import gleam/list
import gleam/string
import nabokov_core/event.{type Context, type DomainEvent}
import nabokov_core/ids
import nabokov_core/json.{type Json, JArray, JBool, JInt, JNull, JObject, JString}
import nabokov_core/kinds.{Author}
import nabokov_core/text

pub const prefix = "RUN"

/// At most this many steps in one run, and the largest step limit.
pub const max_steps = 100

/// The longest time limit, in seconds, and the default.
pub const max_seconds = 3600

pub const default_seconds = 60

/// The longest reason or step summary.
pub const max_text = 2000

/// The local actions a run can carry out. Each is undoable and spends no
/// tokens; plans carry out these.
pub fn runnable() -> List(String) {
  ["annotate", "link", "contradict", "reclassify", "promote_to_canon"]
}

/// The actions a run carries out with an AI model (N11). A run of one names
/// its model, such as `mock/mock-small`, and has a token budget.
pub fn model_actions() -> List(String) {
  ["extract", "summarize"]
}

pub type Status {
  /// Planned and held: it runs when resumed, or is cancelled.
  Waiting
  Running
  Succeeded
  Failed
  /// A limit stopped it.
  Stopped
  Cancelled
}

pub fn status_code(s: Status) -> String {
  case s {
    Waiting -> "waiting"
    Running -> "running"
    Succeeded -> "succeeded"
    Failed -> "failed"
    Stopped -> "stopped"
    Cancelled -> "cancelled"
  }
}

pub fn parse_status(code: String) -> Result(Status, String) {
  case string.lowercase(string.trim(code)) {
    "waiting" -> Ok(Waiting)
    "running" -> Ok(Running)
    "succeeded" -> Ok(Succeeded)
    "failed" -> Ok(Failed)
    "stopped" -> Ok(Stopped)
    "cancelled" -> Ok(Cancelled)
    _ ->
      Error("a run status is waiting, running, succeeded, failed, stopped or cancelled, not " <> code)
  }
}

pub fn is_finished(s: Status) -> Bool {
  case s {
    Waiting | Running -> False
    _ -> True
  }
}

pub type Limits {
  Limits(max_steps: Int, max_seconds: Int, max_tokens: Int)
}

/// The limits when none are given: every planned step, a minute, and no
/// tokens, since the runnable actions spend none.
pub fn default_limits(planned: Int) -> Limits {
  Limits(max_steps: int.min(int.max(planned, 1), max_steps), max_seconds: default_seconds, max_tokens: 0)
}

pub fn check_limits(l: Limits) -> Result(Limits, String) {
  case l.max_steps < 1 || l.max_steps > max_steps, l.max_seconds < 1 || l.max_seconds > max_seconds, l.max_tokens < 0 {
    True, _, _ -> Error("the step limit is 1 to " <> int.to_string(max_steps))
    _, True, _ -> Error("the time limit is 1 to " <> int.to_string(max_seconds) <> " seconds")
    _, _, True -> Error("the token budget is 0 or more")
    False, False, False -> Ok(l)
  }
}

/// One step that ran: its number from 1, whether it worked, what it did or
/// why it failed, and the tokens it spent.
pub type Step {
  Step(number: Int, ok: Bool, summary: String, tokens: Int, at: String)
}

pub type Run {
  Run(
    id: String,
    project_id: String,
    number: Int,
    /// The catalog id of the action.
    action: String,
    /// One input object per planned step, as the action's input schema
    /// describes it.
    inputs: List(Json),
    /// Machine ids of the artifacts the inputs name.
    targets: List(String),
    created_by: String,
    /// What let the actor run it: `author`, `any_actor`, a proposal's or a
    /// policy's alias.
    authorized_by: String,
    /// The proposal it carries out, or "".
    proposal_id: String,
    /// The model it calls, as `provider/model`, or "" for a local action.
    model: String,
    limits: Limits,
    status: Status,
    steps: List(Step),
    tokens_used: Int,
    /// Why it finished as it did; "" until then.
    reason: String,
    /// When it last began running; time limits count from here.
    running_since: String,
    finished_at: String,
    revision: Int,
    created_at: String,
    updated_at: String,
  )
}

pub fn alias(r: Run) -> String {
  prefix <> "-" <> ids.format_number(r.number)
}

pub fn planned(r: Run) -> Int {
  list.length(r.inputs)
}

pub fn steps_done(r: Run) -> Int {
  list.length(r.steps)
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

/// Plan a run of a local action. With `hold`, it waits to be resumed (or
/// cancelled); otherwise it is running at once. Checking each input
/// against the action's input schema, and who may run it, is the caller's
/// job.
pub fn start(
  ctx: Context,
  project_id: String,
  number: Int,
  action: String,
  inputs: List(Json),
  targets: List(String),
  authorized_by: String,
  proposal_id: String,
  limits: Limits,
  hold: Bool,
  run_id: String,
  event_id: String,
) -> Result(#(Run, DomainEvent), String) {
  start_with_model(ctx, project_id, number, action, "", inputs, targets, authorized_by, proposal_id, limits, hold, run_id, event_id)
}

/// Plan a run that may call a model: `model` is `provider/model` for an
/// action in `model_actions`, and "" for a local one.
pub fn start_with_model(
  ctx: Context,
  project_id: String,
  number: Int,
  action: String,
  model: String,
  inputs: List(Json),
  targets: List(String),
  authorized_by: String,
  proposal_id: String,
  limits: Limits,
  hold: Bool,
  run_id: String,
  event_id: String,
) -> Result(#(Run, DomainEvent), String) {
  let model = string.trim(model)
  let local = list.contains(runnable(), action)
  let with_model = list.contains(model_actions(), action)
  use _ <- try(case local, with_model, model, limits.max_tokens {
    False, False, _, _ ->
      Error(
        action
        <> " does not run as a run yet; runs carry out "
        <> string.join(list.append(runnable(), model_actions()), ", ")
        <> ". Propose it instead.",
      )
    True, _, "", _ -> Ok(Nil)
    True, _, _, _ -> Error(action <> " calls no model; leave the model out")
    _, True, "", _ -> Error(action <> " calls a model; name one, such as mock/mock-small")
    _, True, _, 0 -> Error("a run that calls a model needs a token budget of 1 or more")
    _, True, _, _ ->
      case text.split_once(model, "/") {
        Ok(#(p, m)) if p != "" && m != "" -> Ok(Nil)
        _ -> Error("a model is named provider/model, such as mock/mock-small, not " <> model)
      }
  })
  use _ <- try(case list.length(inputs) {
    0 -> Error("a run needs at least one input, one per step")
    n if n > max_steps -> Error("a run has at most " <> int.to_string(max_steps) <> " steps")
    _ -> Ok(Nil)
  })
  use _ <- try(case list.all(inputs, fn(i) {
      case i {
        JObject(_) -> True
        _ -> False
      }
    }) {
    True -> Ok(Nil)
    False -> Error("each input is a JSON object")
  })
  use l <- try(check_limits(limits))
  let r =
    Run(
      id: run_id,
      project_id: project_id,
      number: number,
      action: action,
      inputs: inputs,
      targets: list.unique(targets),
      created_by: kinds.actor_code(ctx.actor),
      authorized_by: authorized_by,
      proposal_id: proposal_id,
      model: model,
      limits: l,
      status: case hold {
        True -> Waiting
        False -> Running
      },
      steps: [],
      tokens_used: 0,
      reason: "",
      running_since: case hold {
        True -> ""
        False -> ctx.now
      },
      finished_at: "",
      revision: 1,
      created_at: ctx.now,
      updated_at: ctx.now,
    )
  Ok(#(r, event.new(ctx, event_id, "RunStarted", project_id, run_id, snapshot(r))))
}

fn may_steer(ctx: Context, r: Run, verb: String) -> Result(Nil, String) {
  case ctx.actor {
    Author -> Ok(Nil)
    _ ->
      case kinds.actor_code(ctx.actor) == r.created_by {
        True -> Ok(Nil)
        False -> Error("only the author or whoever started " <> alias(r) <> " can " <> verb <> " it")
      }
  }
}

/// A waiting run starts running; its time limit counts from now.
pub fn resume(ctx: Context, r: Run, event_id: String) -> Result(#(Run, DomainEvent), String) {
  use _ <- try(may_steer(ctx, r, "resume"))
  use _ <- try(case r.status {
    Waiting -> Ok(Nil)
    other -> Error(alias(r) <> " is " <> status_code(other) <> ", not waiting")
  })
  let next = Run(..r, status: Running, running_since: ctx.now, revision: r.revision + 1, updated_at: ctx.now)
  let payload =
    JObject([
      #("run_id", JString(r.id)),
      #("revision", JInt(next.revision)),
      #("status", JString("running")),
      #("running_since", JString(ctx.now)),
    ])
  Ok(#(next, event.new(ctx, event_id, "RunResumed", r.project_id, r.id, payload)))
}

/// What the runner should do next.
pub type Next {
  /// Run step `number` with this input.
  Go(number: Int, input: Json)
  /// Every planned step ran.
  Done
  /// A limit stops the run here.
  Stop(reason: String)
}

/// "2 of 3 steps", or "0 of 1 step" for a run of one step.
pub fn progress(done: Int, total: Int) -> String {
  int.to_string(done)
  <> " of "
  <> int.to_string(total)
  <> case total {
    1 -> " step"
    _ -> " steps"
  }
}

/// Before each step: is there one left, and do the limits allow it?
/// `elapsed_ms` counts from `running_since`; `estimate` is what the next
/// step would spend, in tokens.
pub fn next(r: Run, elapsed_ms: Int, estimate: Int) -> Result(Next, String) {
  let done = steps_done(r)
  let total = planned(r)
  let after = " after " <> progress(done, total)
  case r.status {
    Running ->
      case list.drop(r.inputs, done) {
        [] -> Ok(Done)
        [input, ..] ->
          case
            done >= r.limits.max_steps,
            elapsed_ms > r.limits.max_seconds * 1000,
            r.tokens_used > r.limits.max_tokens,
            r.tokens_used + estimate > r.limits.max_tokens
          {
            True, _, _, _ -> Ok(Stop("the step limit of " <> int.to_string(r.limits.max_steps) <> " was reached" <> after))
            _, True, _, _ ->
              Ok(Stop("the time limit of " <> int.to_string(r.limits.max_seconds) <> " seconds passed" <> after))
            _, _, True, _ ->
              Ok(Stop(
                "the token budget of "
                <> int.to_string(r.limits.max_tokens)
                <> " was overspent ("
                <> int.to_string(r.tokens_used)
                <> " used)"
                <> after,
              ))
            _, _, _, True ->
              Ok(Stop(
                "step "
                <> int.to_string(done + 1)
                <> " would spend "
                <> int.to_string(estimate)
                <> " tokens, but "
                <> int.to_string(r.limits.max_tokens - r.tokens_used)
                <> " of the budget of "
                <> int.to_string(r.limits.max_tokens)
                <> " are left"
                <> after,
              ))
            False, False, False, False -> Ok(Go(done + 1, input))
          }
      }
    other -> Error(alias(r) <> " is " <> status_code(other) <> ", not running")
  }
}

/// Record the step `next` handed out: whether it worked, what it did or
/// why it failed, and what it spent.
pub fn record(
  ctx: Context,
  r: Run,
  ok: Bool,
  summary: String,
  tokens: Int,
  event_id: String,
) -> Result(#(Run, DomainEvent), String) {
  use _ <- try(case r.status, steps_done(r) < planned(r) {
    Running, True -> Ok(Nil)
    Running, False -> Error(alias(r) <> " has no step left")
    other, _ -> Error(alias(r) <> " is " <> status_code(other) <> ", not running")
  })
  use what <- try(clean(summary, "step summary", True))
  use _ <- try(case tokens < 0 {
    True -> Error("a step cannot spend fewer than 0 tokens")
    False -> Ok(Nil)
  })
  let step = Step(number: steps_done(r) + 1, ok: ok, summary: what, tokens: tokens, at: ctx.now)
  let next =
    Run(
      ..r,
      steps: list.append(r.steps, [step]),
      tokens_used: r.tokens_used + tokens,
      revision: r.revision + 1,
      updated_at: ctx.now,
    )
  let payload =
    JObject([
      #("run_id", JString(r.id)),
      #("revision", JInt(next.revision)),
      #("step", step_json(step)),
      #("tokens_used", JInt(next.tokens_used)),
    ])
  Ok(#(next, event.new(ctx, event_id, "RunStepRecorded", r.project_id, r.id, payload)))
}

/// End a run that is running: it succeeded, failed or was stopped.
pub fn finish(
  ctx: Context,
  r: Run,
  to: Status,
  reason: String,
  event_id: String,
) -> Result(#(Run, DomainEvent), String) {
  use _ <- try(case to {
    Succeeded | Failed | Stopped -> Ok(Nil)
    _ -> Error("a run finishes as succeeded, failed or stopped; cancel it to cancel it")
  })
  use _ <- try(case r.status {
    Running -> Ok(Nil)
    other -> Error(alias(r) <> " is " <> status_code(other) <> ", not running")
  })
  use why <- try(clean(reason, "reason", to != Succeeded))
  end(ctx, r, to, why, event_id)
}

/// The author, or whoever started it, cancels a run that has not finished.
/// Steps that already ran stay, each undoable on its own.
pub fn cancel(ctx: Context, r: Run, reason: String, event_id: String) -> Result(#(Run, DomainEvent), String) {
  use _ <- try(may_steer(ctx, r, "cancel"))
  use _ <- try(case is_finished(r.status) {
    False -> Ok(Nil)
    True -> Error(alias(r) <> " is " <> status_code(r.status) <> " already")
  })
  use why <- try(clean(reason, "reason", True))
  end(
    ctx,
    r,
    Cancelled,
    "cancelled by "
      <> kinds.actor_code(ctx.actor)
      <> " after "
      <> progress(steps_done(r), planned(r))
      <> ": "
      <> why,
    event_id,
  )
}

fn end(ctx: Context, r: Run, to: Status, why: String, event_id: String) -> Result(#(Run, DomainEvent), String) {
  let next = Run(..r, status: to, reason: why, finished_at: ctx.now, revision: r.revision + 1, updated_at: ctx.now)
  let payload =
    JObject([
      #("run_id", JString(r.id)),
      #("revision", JInt(next.revision)),
      #("status", JString(status_code(to))),
      #("reason", JString(why)),
      #("finished_at", JString(ctx.now)),
      #("steps_done", JInt(steps_done(r))),
      #("tokens_used", JInt(r.tokens_used)),
    ])
  Ok(#(next, event.new(ctx, event_id, "RunFinished", r.project_id, r.id, payload)))
}

pub fn step_json(s: Step) -> Json {
  JObject([
    #("number", JInt(s.number)),
    #("ok", JBool(s.ok)),
    #("summary", JString(s.summary)),
    #("tokens", JInt(s.tokens)),
    #("at", JString(s.at)),
  ])
}

fn or_null(t: String) -> Json {
  case t {
    "" -> JNull
    _ -> JString(t)
  }
}

/// The whole run, as `RunStarted` records it and the export writes it.
pub fn snapshot(r: Run) -> Json {
  [
    #("run_id", JString(r.id)),
    #("number", JInt(r.number)),
    #("alias", JString(alias(r))),
    #("action", JString(r.action)),
    #("inputs", JArray(r.inputs)),
    #("targets", JArray(list.map(r.targets, JString))),
    #("created_by", JString(r.created_by)),
    #("authorized_by", JString(r.authorized_by)),
    #("proposal_id", or_null(r.proposal_id)),
  ]
  |> list.append(case r.model {
    "" -> []
    m -> [#("model", JString(m))]
  })
  |> list.append([
    #("max_steps", JInt(r.limits.max_steps)),
    #("max_seconds", JInt(r.limits.max_seconds)),
    #("max_tokens", JInt(r.limits.max_tokens)),
    #("status", JString(status_code(r.status))),
    #("steps", JArray(list.map(r.steps, step_json))),
    #("tokens_used", JInt(r.tokens_used)),
    #("reason", JString(r.reason)),
    #("running_since", or_null(r.running_since)),
    #("finished_at", or_null(r.finished_at)),
    #("revision", JInt(r.revision)),
    #("created_at", JString(r.created_at)),
    #("updated_at", JString(r.updated_at)),
  ])
  |> JObject
}

/// Accepts `7`, `000007`, `RUN-000007` (any case) or a machine id.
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
        _ -> Error("run numbers start at 000001: " <> input)
      }
    False, True -> Ok(ids.ByMachineId(string.lowercase(trimmed)))
    False, False -> Error("not a run reference: " <> input <> " (use RUN-000001, a number or an id)")
  }
}
