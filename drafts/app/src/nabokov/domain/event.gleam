//// Domain events (spec section 25). Every change to the repository is
//// recorded as one event in the append-only log, written in the same
//// transaction as the projections it updates.

import gleam/option.{type Option}
import nabokov/domain/kinds.{type Actor}
import nabokov/support/json.{type Json}

/// Bump when the payload shape of any event changes.
pub const schema_version = 1

pub type DomainEvent {
  DomainEvent(
    id: String,
    event_type: String,
    project_id: String,
    aggregate_id: String,
    actor: Actor,
    occurred_at: String,
    schema_version: Int,
    correlation_id: String,
    causation_id: Option(String),
    payload: Json,
  )
}

/// What every command needs to know about the moment it runs. The native
/// layer supplies these values, so domain code stays deterministic in tests.
pub type Context {
  Context(actor: Actor, now: String, correlation_id: String)
}

pub fn new(
  ctx: Context,
  id: String,
  event_type: String,
  project_id: String,
  aggregate_id: String,
  payload: Json,
) -> DomainEvent {
  DomainEvent(
    id,
    event_type,
    project_id,
    aggregate_id,
    ctx.actor,
    ctx.now,
    schema_version,
    ctx.correlation_id,
    option.None,
    payload,
  )
}
