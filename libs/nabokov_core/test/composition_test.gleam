import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import nabokov_core/composition.{
  ByNumber, Chapter, FollowLatest, PinCurrent, PinRevision, Target,
}
import nabokov_core/event.{Context}
import nabokov_core/json
import nabokov_core/kinds.{Author}

fn ctx() {
  Context(actor: Author, now: "2026-12-11T11:20:00Z", correlation_id: "c1")
}

fn chapter() {
  let assert Ok(#(c, e)) =
    composition.create(ctx(), "p1", 1, "k1", "  Chapter one  ", Chapter, "", "e0")
  let assert "CompositionCreated" = e.event_type
  c
}

fn target(n: Int) {
  Target(artifact_id: "a" <> int.to_string(n), alias: "ART-00000" <> int.to_string(n), latest_revision: 3)
}

fn with_three() {
  let c = chapter()
  let assert Ok(#(c, _)) = composition.add_item(ctx(), c, "i1", target(1), FollowLatest, "", None, "e1")
  let assert Ok(#(c, _)) = composition.add_item(ctx(), c, "i2", target(2), PinRevision(2), "older ending", None, "e2")
  let assert Ok(#(c, _)) = composition.add_item(ctx(), c, "i3", target(3), PinCurrent, "", None, "e3")
  c
}

fn order(c: composition.Composition) {
  list.map(c.items, fn(i) { i.artifact_id })
}

pub fn create_cleans_the_title_and_refuses_an_empty_one_test() {
  let c = chapter()
  let assert "Chapter one" = c.title
  let assert "CMP-000001" = composition.alias(c)
  let assert 1 = c.version
  let assert Error(_) = composition.create(ctx(), "p1", 2, "k2", "   ", Chapter, "", "e0")
}

pub fn add_appends_or_inserts_and_checks_pins_test() {
  let c = with_three()
  let assert ["a1", "a2", "a3"] = order(c)
  let assert [first, second, third] = c.items
  let assert None = first.pin
  let assert Some(2) = second.pin
  let assert "older ending" = second.note
  let assert Some(3) = third.pin
  let assert 4 = c.version
  let assert Ok(#(c, e)) = composition.add_item(ctx(), c, "i4", target(4), FollowLatest, "", Some(1), "e4")
  let assert ["a4", "a1", "a2", "a3"] = order(c)
  let assert "CompositionItemAdded" = e.event_type
  let assert True = string.contains(json.to_string(e.payload), "\"position\":1")
  let assert Error(bad_pin) = composition.add_item(ctx(), c, "i5", target(5), PinRevision(4), "", None, "e5")
  let assert True = string.contains(bad_pin, "revisions 1 to 3")
  let assert Error(bad_at) = composition.add_item(ctx(), c, "i5", target(5), FollowLatest, "", Some(6), "e5")
  let assert True = string.contains(bad_at, "from 1 to 5")
}

pub fn the_same_artifact_may_appear_twice_test() {
  let c = with_three()
  let assert Ok(#(c, _)) = composition.add_item(ctx(), c, "i4", target(1), FollowLatest, "reprise", None, "e4")
  let assert ["a1", "a2", "a3", "a1"] = order(c)
}

pub fn move_reorders_both_ways_test() {
  let c = with_three()
  let assert Ok(#(down, e)) = composition.move_item(ctx(), c, 1, 3, "e4")
  let assert ["a2", "a3", "a1"] = order(down)
  let assert "CompositionItemMoved" = e.event_type
  let assert Ok(#(up, _)) = composition.move_item(ctx(), c, 3, 1, "e4")
  let assert ["a3", "a1", "a2"] = order(up)
  let assert Ok(#(same, _)) = composition.move_item(ctx(), c, 2, 2, "e4")
  let assert ["a1", "a2", "a3"] = order(same)
  let assert Error(e1) = composition.move_item(ctx(), c, 4, 1, "e4")
  let assert True = string.contains(e1, "no item 4")
  let assert Error(_) = composition.move_item(ctx(), c, 1, 0, "e4")
}

pub fn remove_and_annotate_test() {
  let c = with_three()
  let assert Ok(#(c, e)) = composition.remove_item(ctx(), c, 2, "e4")
  let assert ["a1", "a3"] = order(c)
  let assert "CompositionItemRemoved" = e.event_type
  let assert Ok(#(c, _)) = composition.annotate_item(ctx(), c, 2, "  ends the chapter ", "e5")
  let assert [_, last] = c.items
  let assert "ends the chapter" = last.note
  let assert Ok(#(c, _)) = composition.annotate_item(ctx(), c, 2, "", "e6")
  let assert [_, last] = c.items
  let assert "" = last.note
  let assert Error(_) = composition.annotate_item(ctx(), c, 2, string.repeat("x", 2001), "e7")
}

pub fn pin_sets_and_clears_test() {
  let c = with_three()
  let assert Ok(#(c, e)) = composition.pin_item(ctx(), c, 1, target(1), PinRevision(1), "e4")
  let assert "CompositionItemPinned" = e.event_type
  let assert [first, ..] = c.items
  let assert Some(1) = first.pin
  let assert Ok(#(c, _)) = composition.pin_item(ctx(), c, 1, target(1), FollowLatest, "e5")
  let assert [first, ..] = c.items
  let assert None = first.pin
  let assert Error(wrong) = composition.pin_item(ctx(), c, 1, target(2), PinCurrent, "e6")
  let assert True = string.contains(wrong, "is not ART-000002")
}

pub fn an_empty_composition_says_so_test() {
  let assert Error(e) = composition.remove_item(ctx(), chapter(), 1, "e1")
  let assert True = string.contains(e, "has no items yet")
}

pub fn forms_and_references_parse_test() {
  let assert Ok(composition.CharacterArc) = composition.parse_form("character_arc")
  let assert Error(e) = composition.parse_form("novella")
  let assert True = string.contains(e, "scene, sequence")
  let assert Ok(ByNumber(3)) = composition.parse_reference("CMP-000003")
  let assert Ok(ByNumber(12)) = composition.parse_reference("12")
  let assert Error(_) = composition.parse_reference("CMP-x")
}
