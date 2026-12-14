//// Projects (spec section 6). A project holds one novel's material. Making
//// one is a domain event like any other change, so the log tells when each
//// project began and who began it (FR-EVT-001).

import nabokov_core/event.{type Context, type DomainEvent}
import nabokov_core/json.{JObject, JString}

/// The event for a new project. The project is its own aggregate, so the
/// event's project id and aggregate id are both the project's id.
pub fn created(ctx: Context, project_id: String, name: String, event_id: String) -> DomainEvent {
  event.new(
    ctx,
    event_id,
    "ProjectCreated",
    project_id,
    project_id,
    JObject([
      #("project_id", JString(project_id)),
      #("name", JString(name)),
      #("created_at", JString(ctx.now)),
    ]),
  )
}
