import nabokov_core/event.{Context}
import nabokov_core/json.{JBool, JObject, JString}
import nabokov_core/kinds.{Agent, Author}
import nabokov_core/privacy

fn author() {
  Context(Author, "2026-12-13T02:00:00Z", "c1")
}

pub fn author_allows_with_a_reason_test() {
  let assert Ok(evt) = privacy.set_agent_access(author(), "p1", False, True, "  for the   memoir chapter ", "e1")
  let assert "PrivacyPermissionChanged" = evt.event_type
  let assert "p1" = evt.aggregate_id
  let assert JObject([#("agents_may_read_private", JBool(True)), #("reason", JString("for the memoir chapter"))]) =
    evt.payload
}

pub fn an_agent_cannot_allow_itself_test() {
  let assert Error(message) =
    privacy.set_agent_access(Context(Agent("helper"), "2026-12-13T02:00:00Z", "c1"), "p1", False, True, "please", "e1")
  let assert "only the author can decide whether AI tools may read private material (FR-AUT-005)" = message
}

pub fn a_reason_is_needed_test() {
  let assert Error("say why, with a reason") = privacy.set_agent_access(author(), "p1", False, True, "  ", "e1")
}

pub fn a_change_that_changes_nothing_is_refused_test() {
  let assert Error("private material is kept from AI tools already") =
    privacy.set_agent_access(author(), "p1", False, False, "again", "e1")
}

pub fn withheld_note_counts_test() {
  let assert "1 private item was left out: the author has not allowed AI tools to read private material (FR-AUT-005)." =
    privacy.withheld_note(1)
}
