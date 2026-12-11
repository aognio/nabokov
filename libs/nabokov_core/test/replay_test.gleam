import gleam/list
import gleam/option.{None, Some}
import gleam/string
import nabokov_core/artifact.{type Artifact, NewArtifact, Tag}
import nabokov_core/details.{Details, High}
import nabokov_core/event.{type DomainEvent, Context}
import nabokov_core/link.{Supports}
import nabokov_core/kinds.{Approved, Author, Candidate, Idea, NotApplicable, SceneDraft, Unverified}
import nabokov_core/replay.{Logged}

// Synthetic demo text only.
fn ctx() {
  Context(Author, "2026-12-11T12:00:00Z", "c1")
}

fn logged(events: List(DomainEvent)) -> List(replay.Logged) {
  list.index_map(events, fn(e, i) { Logged(i + 1, e.event_type, e.aggregate_id, e.payload) })
}

/// An artifact taken through every supported change, and its events.
fn history() -> #(Artifact, List(DomainEvent)) {
  let draft =
    NewArtifact(Idea, "Lamp", "The lamp fails.", Unverified, NotApplicable, [Tag("place", "tower")], [], details.none())
  let assert Ok(#(a, e1)) = artifact.capture(ctx(), "p1", 1, draft, "a1", "h1", "e1")
  let assert Ok(#(a, e2)) = artifact.revise(ctx(), a, None, "The lamp fails at dusk.", "h2", "e2")
  let assert Ok(#(a, e3)) = artifact.classify(ctx(), a, SceneDraft, "e3")
  let assert Ok(#(a, e4)) = artifact.add_tags(ctx(), a, [Tag("character", "keeper")], "e4")
  let assert Ok(#(a, e5)) = artifact.remove_tags(ctx(), a, [Tag("place", "tower")], "e5")
  let assert Ok(#(a, e6)) = artifact.change_canon(ctx(), a, Candidate, "promising", "e6")
  let assert Ok(#(a, e7)) = artifact.change_canon(ctx(), a, Approved, "keep it", "e7")
  let assert Ok(#(a, e8)) =
    artifact.set_details(ctx(), a, Details(..details.none(), importance: Some(High), language: Some("es")), "e8")
  let assert Ok(#(a, e9)) = artifact.restore(ctx(), a, 1, "Lamp", "The lamp fails.", "h1", "e9")
  #(a, [e1, e2, e3, e4, e5, e6, e7, e8, e9])
}

pub fn replay_matches_the_artifact_test() {
  let #(a, events) = history()
  let state = replay.run(logged(events))
  let assert 9 = state.applied
  let assert [] = replay.compare(state, [#(a.id, artifact.snapshot(a))], [])
}

pub fn a_changed_stored_field_is_reported_test() {
  let #(a, events) = history()
  let state = replay.run(logged(events))
  let tampered = artifact.Artifact(..a, title: "Lantern", revision: 7)
  let assert [first, second] = replay.compare(state, [#(a.id, artifact.snapshot(tampered))], [])
  let assert "SCN-000001: title is \"Lantern\" but the events give \"Lamp\"" = first
  let assert "SCN-000001: revision is 7 but the events give 3" = second
}

pub fn missing_rows_and_events_are_reported_test() {
  let #(a, events) = history()
  let assert ["artifact a1: in the events but not stored"] = replay.compare(replay.run(logged(events)), [], [])
  let assert ["SCN-000001: stored but no event captured it"] =
    replay.compare(replay.run([]), [#(a.id, artifact.snapshot(a))], [])
  // A change before the capture is a problem in the log itself.
  let assert [problem, ..] = replay.compare(replay.run(logged(list.drop(events, 1))), [], [])
  let assert True = string.contains(problem, "changes an artifact that no event captured")
}

/// Uses the real link events, so a change to their payload breaks this test
/// and not only the app (the first version read the wrong field).
pub fn links_open_and_close_test() {
  let assert Ok(#(a, _)) =
    artifact.capture(ctx(), "p1", 1, NewArtifact(Idea, "Lamp", "Text.", Unverified, NotApplicable, [], [], details.none()), "a1", "h", "c1")
  let assert Ok(#(b, _)) =
    artifact.capture(ctx(), "p1", 2, NewArtifact(Idea, "Keeper", "Text.", Unverified, NotApplicable, [], [], details.none()), "a2", "h", "c2")
  let assert Ok(#(l, opened)) = link.link(ctx(), a, Supports, b, "", Unverified, [], "l1", "e1")
  let assert Ok(#(_, closed)) = link.unlink(ctx(), l, "e2")
  let state = replay.run(logged([opened, closed]))
  let assert [] = replay.compare(state, [], [#("l1", False)])
  let assert ["link l1: stored open but the events leave it closed"] = replay.compare(state, [], [#("l1", True)])
  let assert [twice] = replay.compare(replay.run(logged([opened, closed, closed])), [], [#("l1", False)])
  let assert True = string.contains(twice, "closes link l1 twice")
}
