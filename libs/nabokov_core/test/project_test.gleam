import nabokov_core/event.{Context}
import nabokov_core/json
import nabokov_core/kinds.{Author}
import nabokov_core/project

pub fn created_names_the_project_test() {
  let evt = project.created(Context(Author, "2026-12-14T23:00:00Z", "corr"), "p1", "My novel", "e1")
  let assert "ProjectCreated" = evt.event_type
  let assert "p1" = evt.project_id
  let assert "p1" = evt.aggregate_id
  let assert "corr" = evt.correlation_id
  let assert "{\"project_id\":\"p1\",\"name\":\"My novel\",\"created_at\":\"2026-12-14T23:00:00Z\"}" =
    json.to_string(evt.payload)
}
