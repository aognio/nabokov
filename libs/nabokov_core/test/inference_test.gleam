//// Inferred author preferences: kept apart, with evidence, and never over
//// a confirmed item (FR-AUT-002, FR-AUT-003).

import gleam/option.{None, Some}
import gleam/string
import nabokov_core/author.{Constraint, Preference}
import nabokov_core/event.{Context}
import nabokov_core/inference.{Change, Confirmed, Evidence, Held, ItemRef, Rejected, Revoked}
import nabokov_core/kinds.{Agent, Author}

fn ctx(actor) {
  Context(actor, "2026-12-13T00:00:00Z", "corr")
}

fn helper() {
  ctx(Agent("helper"))
}

fn evidence() {
  [Evidence("artifact", "a3", "SCN-000003"), Evidence("feedback", "f1", "FBK-000001")]
}

fn inferred(text: String, differs, rejected) {
  inference.infer(helper(), "p", 1, Preference, text, "dialogue", evidence(), differs, rejected, "inf-1", "e1")
}

fn confirmed_item(number: Int, kind, text: String) {
  let assert Ok(#(item, _)) =
    author.record(ctx(Author), "p", number, kind, text, "", "aut-" <> string.inspect(number), "ea")
  item
}

pub fn an_inference_keeps_its_evidence_test() {
  let assert Ok(#(i, evt)) = inferred("Prefers  exposition cut from dialogue", [], [])
  let assert "AuthorInferenceRecorded" = evt.event_type
  let assert "INF-000001" = inference.alias(i)
  let assert Held = i.status
  let assert "Prefers exposition cut from dialogue" = i.text
  let assert [Evidence("artifact", "a3", "SCN-000003"), Evidence("feedback", "f1", "FBK-000001")] = i.evidence
  let assert "agent:helper" = i.created_by
}

pub fn an_inference_needs_evidence_and_is_not_the_authors_test() {
  let assert Error(e) =
    inference.infer(helper(), "p", 1, Preference, "x", "", [], [], [], "i", "e")
  let assert True = string.starts_with(e, "an inference needs evidence")
  let assert Error(e2) =
    inference.infer(ctx(Author), "p", 1, Preference, "x", "", evidence(), [], [], "i", "e")
  let assert True = string.starts_with(e2, "the author does not infer")
  let assert Error(e3) =
    inference.infer(helper(), "p", 1, Preference, "x", "", [Evidence("mood", "m", "M")], [], [], "i", "e")
  let assert True = string.starts_with(e3, "unknown evidence kind: mood")
}

pub fn a_rejection_keeps_a_record_and_is_not_inferred_again_test() {
  let assert Ok(#(i, _)) = inferred("Prefers short chapters", [], [])
  let assert Error(e) = inference.reject(helper(), i, "no", "e2")
  let assert "only the author rejects an inference about the author" = e
  let assert Error("rejecting an inference needs a reason") = inference.reject(ctx(Author), i, " ", "e2")
  let assert Ok(#(r, evt)) = inference.reject(ctx(Author), i, "I like long ones", "e2")
  let assert "AuthorInferenceRejected" = evt.event_type
  let assert Rejected = r.status
  let assert "I like long ones" = r.reason
  let assert 2 = r.revision
  let assert Error(again) = inferred("prefers SHORT chapters.", [], [#("INF-000001", r.text, r.reason)])
  let assert "the author rejected this as INF-000001: I like long ones" = again
  let assert Error("INF-000001 is already rejected") = inference.revoke(ctx(Author), r, "x", "e3")
}

pub fn the_tool_that_made_it_or_the_author_revokes_test() {
  let assert Ok(#(i, _)) = inferred("Prefers short chapters", [], [])
  let assert Error(e) = inference.revoke(ctx(Agent("other")), i, "x", "e2")
  let assert "only the author or agent:helper, who made it, revokes INF-000001" = e
  let assert Ok(#(r, evt)) = inference.revoke(helper(), i, "the later drafts say otherwise", "e2")
  let assert "AuthorInferenceRevoked" = evt.event_type
  let assert Revoked = r.status
}

pub fn the_author_edits_and_confirms_test() {
  let assert Ok(#(i, _)) = inferred("Prefers short chapters", [], [])
  let assert Error(_) = inference.change(helper(), i, Change(None, Some("y"), None, None), "e2")
  let assert Error("nothing to change: give a new kind, text, scope or differs-from") =
    inference.change(ctx(Author), i, Change(None, Some("Prefers short chapters"), None, None), "e2")
  let assert Ok(#(c, evt)) =
    inference.change(ctx(Author), i, Change(Some(Constraint), Some("Chapters stay short"), None, None), "e2")
  let assert "AuthorInferenceChanged" = evt.event_type
  let assert "Chapters stay short" = c.text
  let assert Constraint = c.kind
  let assert Ok(#(done, evt2)) = inference.confirm(ctx(Author), c, ItemRef("aut-4", "AUT-000004"), "e3")
  let assert "AuthorInferenceConfirmed" = evt2.event_type
  let assert Confirmed = done.status
  let assert Some(ItemRef("aut-4", "AUT-000004")) = done.confirmed_as
  let assert 3 = done.revision
}

pub fn confirmed_items_win_in_the_author_model_test() {
  let exposition = confirmed_item(1, Constraint, "Exposition goes in dialogue")
  let short = confirmed_item(2, Preference, "Short chapters")
  let assert Ok(#(differs, _)) =
    inference.infer(helper(), "p", 1, Preference, "Exposition in narration", "", evidence(), [
      ItemRef(exposition.id, "AUT-000001"),
    ], [], "i1", "e1")
  let assert Ok(#(same, _)) =
    inference.infer(helper(), "p", 2, Preference, "short chapters.", "", evidence(), [], [], "i2", "e2")
  let assert Ok(#(new, _)) =
    inference.infer(helper(), "p", 3, Preference, "Likes unanswered letters", "", evidence(), [], [], "i3", "e3")
  let #(lines, dropped) = inference.author_model([short, exposition], [new, same, differs])
  let assert [
    "AUT-000001 constraint: Exposition goes in dialogue [confirmed]",
    "AUT-000002 preference: Short chapters [confirmed]",
    "INF-000003 preference: Likes unanswered letters [inferred, not confirmed; evidence SCN-000003, FBK-000001]",
  ] = list_text(lines)
  let assert [
    #("INF-000001", "differs from confirmed AUT-000001, which wins (FR-AUT-003)"),
    #("INF-000002", "says the same as confirmed AUT-000002"),
  ] = dropped
  // Once the confirmed item is removed, the inference that differed is back.
  let assert Ok(#(gone, _)) = author.remove(ctx(Author), exposition, "changed my mind", "e9")
  let #(lines2, _) = inference.author_model([short, gone], [differs])
  let assert ["AUT-000002 preference: Short chapters [confirmed]", _] = list_text(lines2)
}

fn list_text(lines) {
  case lines {
    [] -> []
    [l, ..rest] -> [inference.line_text(l), ..list_text(rest)]
  }
}
