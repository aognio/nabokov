import gleam/list
import nabokov_core/event.{Context}
import nabokov_core/feedback.{Accepted, Corrected, Modified, Rejected, Revoked, Subject}
import nabokov_core/ids
import nabokov_core/json.{JObject, JString}
import nabokov_core/kinds.{Agent, Author}

fn ctx() {
  Context(Author, "2026-12-13T00:00:00Z", "corr")
}

fn subject() {
  Subject(
    kind: "proposal",
    id: "x1",
    alias: "PRP-000001",
    action: "link",
    suggested_by: "agent:helper",
    context: JObject([#("motivation", JString("both mention the lamp"))]),
  )
}

/// FR-AUT-004: each feedback type is stored with its context.
pub fn each_kind_is_recorded_with_its_context_test() {
  let made =
    list.map(feedback.kinds(), fn(k) {
      let assert Ok(#(f, evt)) = feedback.record(ctx(), "p1", 1, subject(), k, "because", "f1", "e1")
      let assert "FeedbackRecorded" = evt.event_type
      let assert True = evt.payload == feedback.snapshot(f)
      feedback.kind_code(f.kind)
    })
  let assert ["accepted", "rejected", "modified", "corrected", "revoked"] = made
  let assert Ok(#(f, _)) = feedback.record(ctx(), "p1", 7, subject(), Accepted, "  ok  then ", "f7", "e7")
  let assert "FBK-000007" = feedback.alias(f)
  let assert "ok then" = f.note
  let assert "author" = f.given_by
  let assert "agent:helper" = f.subject.suggested_by
}

pub fn only_the_author_gives_feedback_test() {
  let agent = Context(Agent("helper"), "2026-12-13T00:00:00Z", "corr")
  let assert Error("only the author gives feedback on a suggestion") =
    feedback.record(agent, "p1", 1, subject(), Rejected, "", "f1", "e1")
}

pub fn some_kinds_need_a_note_test() {
  let assert Ok(_) = feedback.record(ctx(), "p1", 1, subject(), Accepted, "", "f1", "e1")
  let assert Ok(_) = feedback.record(ctx(), "p1", 1, subject(), Rejected, " ", "f1", "e1")
  let assert Error("feedback that a suggestion was modified needs a note: what changed") =
    feedback.record(ctx(), "p1", 1, subject(), Modified, "  ", "f1", "e1")
  let assert Error("feedback that a suggestion was corrected needs a note: what was wrong") =
    feedback.record(ctx(), "p1", 1, subject(), Corrected, "", "f1", "e1")
  let assert Error("feedback that a suggestion was revoked needs a note: why") =
    feedback.record(ctx(), "p1", 1, subject(), Revoked, "", "f1", "e1")
}

pub fn kinds_and_references_parse_test() {
  let assert Ok(Modified) = feedback.parse_kind(" Modified ")
  let assert Error("feedback is accepted, rejected, modified, corrected or revoked, not liked") =
    feedback.parse_kind("liked")
  let assert Ok(ids.ByNumber(3)) = feedback.parse_reference("fbk-000003")
  let assert Ok(ids.ByNumber(3)) = feedback.parse_reference("3")
  let assert Error(_) = feedback.parse_reference("PRP-1")
}
