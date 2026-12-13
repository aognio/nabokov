//// Subscriptions: new material compared with what an artifact watches
//// (FR-DEL-004).

import gleam/option.{None, Some}
import gleam/string
import nabokov_core/event.{Context}
import nabokov_core/kinds.{Agent, Author}
import nabokov_core/opportunity.{Basis, Facts, SharedEntity, SharedTheme, Watched}
import nabokov_core/subscription.{Active, Cancelled, Watch}

fn ctx(actor) {
  Context(actor, "2026-12-13T00:00:00Z", "corr")
}

fn facts(id: String, alias: String, themes, entities) {
  Facts(id, alias, "Title " <> id, themes, entities, [], [])
}

fn declared(target, wanted) {
  let assert Ok(watch) = subscription.choose(target, wanted)
  let assert Ok(#(s, evt)) =
    subscription.declare(ctx(Author), "p", 1, target, watch, 40, "follow the exile idea", "sub-1", "e1")
  #(s, evt)
}

pub fn a_new_note_tagged_like_an_old_hypothesis_makes_an_opportunity_test() {
  let hypothesis = facts("h", "HYP-000001", ["exile"], [])
  let #(s, evt) = declared(hypothesis, [])
  let assert "SubscriptionDeclared" = evt.event_type
  let assert [Watch("theme", "exile", "theme:exile")] = s.watch
  let note = facts("n", "RES-000002", ["exile", "sea"], [])
  let assert Some(found) = subscription.evaluate(s, hypothesis, note)
  let assert "HYP-000001" = found.first.alias
  let assert "RES-000002" = found.second.alias
  let assert 2 = found.score
  let assert [Basis(SharedTheme, "exile", _), Basis(Watched, "SUB-000001", label)] = found.bases
  let assert "SUB-000001 watches theme:exile for HYP-000001" = label
}

pub fn material_without_a_watched_thing_is_ignored_test() {
  let hypothesis = facts("h", "HYP-000001", ["exile"], [#("e1", "Marek (CHR-000001)")])
  let #(s, _) = declared(hypothesis, ["theme:exile"])
  // Shares Marek, which is not watched: the subscription says nothing.
  let other = facts("o", "OBS-000003", ["sea"], [#("e1", "Marek (CHR-000001)")])
  let assert None = subscription.evaluate(s, hypothesis, other)
  // The subscribed artifact itself is never new material.
  let assert None = subscription.evaluate(s, hypothesis, hypothesis)
}

pub fn an_entity_watch_adds_to_a_shared_mention_test() {
  let hypothesis = facts("h", "HYP-000001", [], [#("e1", "Marek (CHR-000001)")])
  let #(s, _) = declared(hypothesis, ["e1"])
  let other = facts("o", "OBS-000003", [], [#("e1", "Marek (CHR-000001)")])
  let assert Some(found) = subscription.evaluate(s, hypothesis, other)
  let assert 3 = found.score
  let assert [Basis(SharedEntity, "e1", _), Basis(Watched, _, _)] = found.bases
}

pub fn only_what_the_artifact_has_can_be_watched_test() {
  let bare = facts("h", "HYP-000001", [], [])
  let assert Error(message) = subscription.choose(bare, [])
  let assert True = string.contains(message, "no theme: tags or mentions")
  let tagged = facts("h", "HYP-000001", ["exile"], [])
  let assert Error(other) = subscription.choose(tagged, ["theme:sea"])
  let assert True = string.contains(other, "has no theme:sea")
}

pub fn only_the_author_declares_and_cancels_test() {
  let hypothesis = facts("h", "HYP-000001", ["exile"], [])
  let assert Ok(watch) = subscription.choose(hypothesis, [])
  let assert Error(_) =
    subscription.declare(ctx(Agent("helper")), "p", 1, hypothesis, watch, 0, "", "s", "e")
  let #(s, _) = declared(hypothesis, [])
  let assert Error(_) = subscription.cancel(ctx(Agent("helper")), s, "no", "e2")
  let assert Error(needs) = subscription.cancel(ctx(Author), s, "  ", "e2")
  let assert True = string.contains(needs, "needs a reason")
  let assert Ok(#(gone, evt)) = subscription.cancel(ctx(Author), s, "the idea is settled", "e2")
  let assert Cancelled = gone.status
  let assert 2 = gone.revision
  let assert "SubscriptionCancelled" = evt.event_type
  let assert Error(_) = subscription.cancel(ctx(Author), gone, "again", "e3")
  // A cancelled subscription finds nothing.
  let note = facts("n", "RES-000002", ["exile"], [])
  let assert None = subscription.evaluate(gone, hypothesis, note)
  let assert Active = s.status
}

pub fn watched_things_round_trip_through_json_test() {
  let w = Watch("entity", "e1", "Marek (CHR-000001)")
  let assert Ok(back) = subscription.watch_from_json(subscription.watch_to_json(w))
  let assert True = back == w
}
