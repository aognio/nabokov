import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import nabokov_core/author
import nabokov_core/autonomy
import nabokov_core/artifact.{type Artifact, NewArtifact, Tag}
import nabokov_core/details.{Details, High}
import nabokov_core/event.{type DomainEvent, Context}
import nabokov_core/link.{Supports}
import nabokov_core/kinds.{Approved, Author, Candidate, Idea, NotApplicable, SceneDraft, Unverified}
import nabokov_core/composition
import nabokov_core/entity
import nabokov_core/json.{JObject, JString}
import nabokov_core/relationship
import nabokov_core/replay.{Logged}
import nabokov_core/proposal
import nabokov_core/execution
import nabokov_core/plan
import nabokov_core/feedback
import nabokov_core/candidate
import nabokov_core/opportunity
import nabokov_core/statement
import nabokov_core/subscription
import nabokov_core/inference
import nabokov_core/world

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

// The codex (N5.9a) -----------------------------------------------------------

fn character(name: String, number: Int) {
  let assert Ok(#(e, evt)) =
    entity.create(ctx(), "p1", number, entity.Draft(entity.Character, name, entity.Fictional, [], "", None), name, "ev-" <> name)
  #(e, evt)
}

fn rel_draft(subject, object, predicate: String) {
  relationship.Draft(
    subject: subject,
    predicate: predicate,
    object: object,
    direction: relationship.OneWay,
    context: "",
    valid_from: None,
    valid_to: None,
    world: world.Fiction,
    believer: None,
    status: Unverified,
    evidence: [],
    confidence: None,
  )
}

/// Two characters with a renamed one, a changed and superseded
/// relationship, and a changed statement: the records and their events.
fn codex_history() {
  let #(ilse, c1) = character("Ilse", 1)
  let #(marek, c2) = character("Marek", 2)
  let assert Ok(#(ilse, c3)) =
    entity.change_names(ctx(), ilse, [entity.Name(entity.Alias, "the keeper's niece")], [], "c3")
  let assert Ok(#(r1, c4)) = relationship.create(ctx(), "p1", 1, rel_draft(ilse, marek, "knows"), "r1", "c4")
  let assert Ok(#(r1, c5)) = relationship.change(ctx(), r1, [relationship.SetStatus(kinds.Hypothetical)], "c5")
  let assert Ok(#(r2, c6)) = relationship.create(ctx(), "p1", 2, rel_draft(ilse, marek, "distrusts"), "r2", "c6")
  let assert Ok(#(r1, c7)) = relationship.supersede(ctx(), r1, r2, "c7")
  let assert Ok(#(s1, c8)) =
    statement.create(
      ctx(),
      "p1",
      1,
      statement.Draft(
        subject: ilse,
        predicate: "keeps",
        object: statement.DraftValue("a ledger"),
        negated: False,
        world: world.Fiction,
        believer: None,
        basis: None,
        told_by: None,
        context: "",
        valid_from: None,
        valid_to: None,
        status: Unverified,
        evidence: [],
        confidence: None,
      ),
      "s1",
      "c8",
    )
  let assert Ok(#(s1, c9)) = statement.change(ctx(), s1, [statement.SetContext("after the storm")], "c9")
  let stored =
    replay.StoredCodex(
      entities: [#("Ilse", entity.snapshot(ilse)), #("Marek", entity.snapshot(marek))],
      relationships: [#("r1", relationship.snapshot(r1)), #("r2", relationship.snapshot(r2))],
      statements: [#("s1", statement.snapshot(s1))],
      author_items: [],
      proposals: [],
      policies: [],
      runs: [],
      plans: [],
      feedback: [],
      candidates: [],
      opportunities: [],
      subscriptions: [],
      inferences: [],
    )
  #(stored, logged([c1, c2, c3, c4, c5, c6, c7, c8, c9]))
}

pub fn replay_rebuilds_the_codex_test() {
  let #(stored, events) = codex_history()
  let state = replay.codex(events)
  let assert 9 = state.applied
  let assert [] = replay.compare_codex(state, stored)
}

pub fn a_changed_codex_row_is_reported_test() {
  let #(stored, events) = codex_history()
  let assert [#(id, JObject(fields)), other] = stored.relationships
  let tampered =
    JObject(list.map(fields, fn(f) {
      case f.0 {
        "status" -> #("status", JString("author_confirmed"))
        _ -> f
      }
    }))
  let assert [difference] =
    replay.compare_codex(replay.codex(events), replay.StoredCodex(..stored, relationships: [#(id, tampered), other]))
  let assert True = string.contains(difference, "REL-000001: status is \"author_confirmed\"")
}

pub fn codex_events_out_of_order_are_reported_test() {
  let #(stored, events) = codex_history()
  // Drop Marek's creation: the relationship events still name him, but
  // the entity is stored without its event.
  let events = list.filter(events, fn(e) { e.aggregate_id != "Marek" })
  let assert [difference] = replay.compare_codex(replay.codex(events), stored)
  let assert True = string.contains(difference, "CHR-000002: stored but no event created it")
  // A change with no creation is a problem with that event.
  let orphan = [Logged(1, "StatementChanged", "s9", JObject([#("changed", JObject([])), #("revision", json.JInt(2))]))]
  let assert [problem] = replay.compare_codex(replay.codex(orphan), replay.StoredCodex([], [], [], [], [], [], [], [], [], [], [], [], []))
  let assert True = string.contains(problem, "changes a statement that no event created")
}

// Compositions (N5.9a) ----------------------------------------------------------

fn target(n: Int) {
  composition.Target("a" <> int.to_string(n), "IDE-00000" <> int.to_string(n), 2)
}

pub fn replay_rebuilds_a_composition_test() {
  let assert Ok(#(c, k1)) = composition.create(ctx(), "p1", 1, "k1", "Chapter one", composition.Chapter, "", "k1")
  let assert Ok(#(c, k2)) = composition.add_item(ctx(), c, "i1", target(1), composition.FollowLatest, "", None, "k2")
  let assert Ok(#(c, k3)) = composition.add_item(ctx(), c, "i2", target(2), composition.PinCurrent, "", None, "k3")
  let assert Ok(#(c, k4)) = composition.add_item(ctx(), c, "i3", target(3), composition.FollowLatest, "", Some(1), "k4")
  let assert Ok(#(c, k5)) = composition.move_item(ctx(), c, 1, 3, "k5")
  let assert Ok(#(c, k6)) = composition.annotate_item(ctx(), c, 2, "slower here", "k6")
  let assert Ok(#(c, k7)) = composition.pin_item(ctx(), c, 1, target(1), composition.PinRevision(1), "k7")
  let assert Ok(#(c, k8)) = composition.remove_item(ctx(), c, 2, "k8")
  let events = logged([k1, k2, k3, k4, k5, k6, k7, k8])
  let state = replay.material(events)
  let assert 8 = state.applied
  let stored = replay.StoredMaterial([], [], [], [#("k1", composition.snapshot(c))])
  let assert [] = replay.compare_material(state, stored)
  // The same items in another order are found.
  let assert JObject(fields) = composition.snapshot(c)
  let swapped =
    JObject(list.map(fields, fn(f) {
      case f {
        #("items", json.JArray(items)) -> #("items", json.JArray(list.reverse(items)))
        _ -> f
      }
    }))
  let assert [difference] =
    replay.compare_material(state, replay.StoredMaterial([], [], [], [#("k1", swapped)]))
  let assert True = string.contains(difference, "CMP-000001: items is")
}

pub fn replay_rebuilds_author_items_test() {
  let assert Ok(#(item, a1)) = author.record(ctx(), "p1", 1, author.Preference, "Short chapters.", "", "u1", "a1")
  let assert Ok(#(item, a2)) =
    author.change(ctx(), item, author.Change(None, Some("Short chapters, long scenes."), Some("structure")), "a2")
  let assert Ok(#(item, a3)) = author.remove(ctx(), item, "Changed my mind.", "a3")
  let state = replay.codex(logged([a1, a2, a3]))
  let assert 3 = state.applied
  let assert [] = replay.compare_codex(state, replay.StoredCodex([], [], [], [#("u1", author.snapshot(item))], [], [], [], [], [], [], [], [], []))
  let assert [difference] =
    replay.compare_codex(state, replay.StoredCodex([], [], [], [#("u1", author.snapshot(author.Item(..item, removed: None)))], [], [], [], [], [], [], [], [], []))
  let assert True = string.contains(difference, "AUT-000001: removed is null but the events give \"Changed my mind.\"")
}

pub fn replay_rebuilds_proposals_test() {
  let agent = Context(kinds.Agent("helper"), "2026-12-13T03:00:00Z", "c1")
  let draft = proposal.Draft("link", ["a1", "a2"], "They share a date.", ["both say 1952"], "", "", [])
  let assert Ok(#(p, e1)) = proposal.propose(agent, "p1", 1, draft, "x1", "e1")
  let assert Ok(#(p, e2)) = proposal.decide(ctx(), p, proposal.Declined, "Not related.", "e2")
  let state = replay.codex(logged([e1, e2]))
  let assert 2 = state.applied
  let assert [] = replay.compare_codex(state, replay.StoredCodex([], [], [], [], [#("x1", proposal.snapshot(p))], [], [], [], [], [], [], [], []))
  let assert [difference] =
    replay.compare_codex(
      state,
      replay.StoredCodex([], [], [], [], [#("x1", proposal.snapshot(proposal.Proposal(..p, status: proposal.Accepted)))], [], [], [], [], [], [], [], []),
    )
  let assert True = string.contains(difference, "PRP-000001: status is \"accepted\" but the events give \"declined\"")
}

pub fn replay_rebuilds_policies_test() {
  let grant = autonomy.Grant("summarize", ["idea"], "", 500, "", False, 1, "Short summaries are fine.")
  let assert Ok(#(p, e1)) = autonomy.grant(ctx(), "p1", 1, grant, "y1", "e1")
  let assert Ok(#(p, e2)) = autonomy.revoke(ctx(), p, "Not this week.", "e2")
  let state = replay.codex(logged([e1, e2]))
  let assert 2 = state.applied
  let assert [] = replay.compare_codex(state, replay.StoredCodex([], [], [], [], [], [#("y1", autonomy.snapshot(p))], [], [], [], [], [], [], []))
  let assert [difference] =
    replay.compare_codex(
      state,
      replay.StoredCodex([], [], [], [], [], [#("y1", autonomy.snapshot(autonomy.Policy(..p, max_tokens: 9000)))], [], [], [], [], [], [], []),
    )
  let assert True = string.contains(difference, "POL-000001: max_tokens")
}

pub fn replay_rebuilds_runs_test() {
  let input = JObject([#("artifact", JString("SCN-000001")), #("tags", json.JArray([JString("theme:sea")]))])
  let assert Ok(#(r, e1)) =
    execution.start(ctx(), "p1", 1, "annotate", [input, input], ["a1"], "author", "", execution.default_limits(2), True, "z1", "e1")
  let assert Ok(#(r, e2)) = execution.resume(ctx(), r, "e2")
  let assert Ok(#(r, e3)) = execution.record(ctx(), r, True, "tagged SCN-000001", 0, "e3")
  let assert Ok(#(r, e4)) = execution.cancel(ctx(), r, "enough", "e4")
  let state = replay.codex(logged([e1, e2, e3, e4]))
  let assert 4 = state.applied
  let assert [] = replay.compare_codex(state, replay.StoredCodex([], [], [], [], [], [], [#("z1", execution.snapshot(r))], [], [], [], [], [], []))
  let assert [difference] =
    replay.compare_codex(
      state,
      replay.StoredCodex([], [], [], [], [], [], [#("z1", execution.snapshot(execution.Run(..r, steps: [])))], [], [], [], [], [], []),
    )
  let assert True = string.contains(difference, "RUN-000001: steps")
}

pub fn replay_rebuilds_plans_test() {
  let input = JObject([#("artifact", JString("SCN-000001")), #("tags", json.JArray([JString("theme:sea")]))])
  let assert Ok(#(p, e1)) =
    plan.create(
      ctx(),
      "p1",
      1,
      "Tag, then canon",
      [plan.StepSpec("annotate", [input], [], False), plan.StepSpec("promote_to_canon", [input], [1], True), plan.StepSpec("link", [input], [], False)],
      "w1",
      "e1",
    )
  let assert Ok(#(p, e2)) = plan.record_step(ctx(), p, 1, "z1", plan.StepSucceeded, "", "e2")
  let assert Ok(#(p, e3)) = plan.wait(ctx(), p, 2, "e3")
  let assert Ok(#(p, e4)) = plan.approve(ctx(), p, 2, "e4")
  let assert Ok(#(p, e5)) = plan.cancel(ctx(), p, "enough", "e5")
  let state = replay.codex(logged([e1, e2, e3, e4, e5]))
  let assert 5 = state.applied
  let assert [] =
    replay.compare_codex(state, replay.StoredCodex([], [], [], [], [], [], [], [#("w1", plan.snapshot(p))], [], [], [], [], []))
  let assert [difference] =
    replay.compare_codex(
      state,
      replay.StoredCodex([], [], [], [], [], [], [], [#("w1", plan.snapshot(plan.Plan(..p, status: plan.Succeeded)))], [], [], [], [], []),
    )
  let assert True = string.contains(difference, "PLN-000001: status")
}

pub fn replay_rebuilds_feedback_test() {
  let subject = feedback.Subject("proposal", "x1", "PRP-000001", "link", "agent:helper", JObject([]))
  let assert Ok(#(f, e1)) = feedback.record(ctx(), "p1", 1, subject, feedback.Modified, "kept one link", "f1", "e1")
  let state = replay.codex(logged([e1]))
  let assert [] =
    replay.compare_codex(state, replay.StoredCodex([], [], [], [], [], [], [], [], [#("f1", feedback.snapshot(f))], [], [], [], []))
  let assert [difference] =
    replay.compare_codex(
      state,
      replay.StoredCodex([], [], [], [], [], [], [], [], [#("f1", feedback.snapshot(feedback.Feedback(..f, kind: feedback.Accepted)))], [], [], [], []),
    )
  let assert True = string.contains(difference, "FBK-000001: kind")
}

pub fn replay_rebuilds_candidates_test() {
  let found = candidate.Found(2, "m2", 5, 9, "What", Idea, "Unsent letters", "")
  let #(c, e1) = candidate.extract(ctx(), "p1", 1, "r1", "mock/mock-small", "s1", "SRC-000002", found, "c1", "e1")
  let assert Ok(#(kept, e2)) = candidate.keep(ctx(), c, "a9", "e2")
  let state = replay.codex(logged([e1, e2]))
  let assert [] =
    replay.compare_codex(state, replay.StoredCodex([], [], [], [], [], [], [], [], [], [#("c1", candidate.snapshot(kept))], [], [], []))
  let assert [_, _, _, difference] =
    replay.compare_codex(state, replay.StoredCodex([], [], [], [], [], [], [], [], [], [#("c1", candidate.snapshot(c))], [], [], []))
  let assert "CND-000001: status is \"pending\" but the events give \"kept\"" = difference
}

pub fn replay_rebuilds_opportunities_test() {
  let side = fn(id) { opportunity.Side(id, "SCN-00000" <> id, "T" <> id) }
  let found =
    opportunity.Found(side("1"), side("2"), [opportunity.Basis(opportunity.SharedEntity, "e1", "Marek (ENT-000001)")], 2)
  let #(o, e1) = opportunity.record(ctx(), "p1", 1, found, "o1", "e1")
  let assert Ok(#(dismissed, e2)) = opportunity.dismiss(ctx(), o, "same scene", "e2")
  let state = replay.codex(logged([e1, e2]))
  let assert [] =
    replay.compare_codex(state, replay.StoredCodex([], [], [], [], [], [], [], [], [], [], [#("o1", opportunity.snapshot(dismissed))], [], []))
  let assert [_, _, _, difference] =
    replay.compare_codex(state, replay.StoredCodex([], [], [], [], [], [], [], [], [], [], [#("o1", opportunity.snapshot(o))], [], []))
  let assert True = string.contains(difference, "OPP-000001: ")
}

pub fn replay_rebuilds_subscriptions_test() {
  let target = opportunity.Facts("h1", "HYP-000001", "T", ["exile"], [], [], [])
  let assert Ok(watch) = subscription.choose(target, [])
  let assert Ok(#(s, e1)) = subscription.declare(ctx(), "p1", 1, target, watch, 3, "", "s1", "e1")
  let assert Ok(#(gone, e2)) = subscription.cancel(ctx(), s, "settled", "e2")
  let state = replay.codex(logged([e1, e2]))
  let assert [] =
    replay.compare_codex(state, replay.StoredCodex([], [], [], [], [], [], [], [], [], [], [], [#("s1", subscription.snapshot(gone))], []))
  let assert [_, ..] =
    replay.compare_codex(state, replay.StoredCodex([], [], [], [], [], [], [], [], [], [], [], [#("s1", subscription.snapshot(s))], []))
}

pub fn replay_rebuilds_inferences_test() {
  let agent = Context(kinds.Agent("helper"), "2026-12-11T12:00:00Z", "c1")
  let evidence = [inference.Evidence("artifact", "a1", "SCN-000001")]
  let assert Ok(#(i, e1)) =
    inference.infer(agent, "p1", 1, author.Preference, "Short chapters", "", evidence, [], [], "i1", "e1")
  let assert Ok(#(i2, e2)) =
    inference.change(
      ctx(),
      i,
      inference.Change(None, Some("Chapters stay short"), Some("part one"), Some([inference.ItemRef("u1", "AUT-000001")])),
      "e2",
    )
  let assert Ok(#(done, e3)) = inference.confirm(ctx(), i2, inference.ItemRef("u2", "AUT-000002"), "e3")
  let state = replay.codex(logged([e1, e2, e3]))
  let stored = fn(x) { replay.StoredCodex([], [], [], [], [], [], [], [], [], [], [], [], [#("i1", inference.snapshot(x))]) }
  let assert [] = replay.compare_codex(state, stored(done))
  let assert [_, ..] = replay.compare_codex(state, stored(i2))
  let assert Ok(#(r, e4)) = inference.reject(ctx(), i, "not me", "e4")
  let assert [] = replay.compare_codex(replay.codex(logged([e1, e4])), stored(r))
}
