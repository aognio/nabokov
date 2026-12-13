import gleam/list
import gleam/option.{None, Some}
import gleam/string
import nabokov_core/author.{Change, Constraint, LongTermIntention, Preference}
import nabokov_core/event.{Context}
import nabokov_core/ids
import nabokov_core/json.{JObject, JString}
import nabokov_core/kinds.{Agent, Author}

fn field(value, key) {
  case value {
    JObject(fields) -> list.key_find(fields, key)
    _ -> Error(Nil)
  }
}

// Synthetic demo text only.
fn ctx() {
  Context(Author, "2026-12-13T01:40:00Z", "c1")
}

fn agent() {
  Context(Agent("helper"), "2026-12-13T01:40:00Z", "c1")
}

fn first() {
  let assert Ok(#(item, _)) =
    author.record(ctx(), "p1", 1, Preference, "  Dialogue carries   the exposition. ", "dialogue", "a1", "e1")
  item
}

pub fn record_an_item_test() {
  let assert Ok(#(item, evt)) =
    author.record(ctx(), "p1", 1, Preference, "  Dialogue carries   the exposition. ", " dialogue ", "a1", "e1")
  let assert "AUT-000001" = author.alias(item)
  let assert "Dialogue carries the exposition." = item.text
  let assert "dialogue" = item.scope
  let assert "author" = item.created_by
  let assert "AuthorItemRecorded" = evt.event_type
  let assert Ok(JString("preference")) = field(evt.payload, "kind")
}

pub fn only_the_author_speaks_for_the_author_test() {
  let assert Error(message) = author.record(agent(), "p1", 1, Constraint, "No slander.", "", "a1", "e1")
  let assert True = string.contains(message, "only the author can record")
  let assert Error(_) = author.change(agent(), first(), Change(None, Some("Other."), None), "e2")
  let assert Error(_) = author.remove(agent(), first(), "", "e2")
}

pub fn refuse_empty_and_long_texts_test() {
  let assert Error("an author item needs a text") = author.record(ctx(), "p1", 1, Preference, "   ", "", "a1", "e1")
  let assert Error(_) = author.record(ctx(), "p1", 1, Preference, string.repeat("x", 1001), "", "a1", "e1")
  let assert Error(_) = author.record(ctx(), "p1", 1, Preference, "Fine.", string.repeat("s", 201), "a1", "e1")
}

pub fn change_and_remove_test() {
  let assert Ok(#(item, evt)) =
    author.change(ctx(), first(), Change(Some(LongTermIntention), None, Some("")), "e2")
  let assert 2 = item.revision
  let assert LongTermIntention = item.kind
  let assert "" = item.scope
  let assert Ok(JObject(changed)) = field(evt.payload, "changed")
  let assert [#("kind", JString("long_term_intention")), #("scope", JString(""))] = changed
  let assert Error(_) = author.change(ctx(), item, Change(Some(LongTermIntention), None, None), "e3")
  let assert Ok(#(gone, evt)) = author.remove(ctx(), item, "  Too strict. ", "e3")
  let assert True = author.is_removed(gone)
  let assert Some("Too strict.") = gone.removed
  let assert 3 = gone.revision
  let assert "AuthorItemRemoved" = evt.event_type
  let assert Error(_) = author.remove(ctx(), gone, "", "e4")
  let assert Error(_) = author.change(ctx(), gone, Change(None, Some("Again."), None), "e4")
}

pub fn kinds_and_references_test() {
  let assert Ok(author.CurrentIntention) = author.parse_kind("current-intention")
  let assert Error(_) = author.parse_kind("wish")
  let assert "long term intention" = author.kind_words(LongTermIntention)
  let assert Ok(ids.ByNumber(7)) = author.parse_reference("aut-000007")
  let assert Error(_) = author.parse_reference("STM-000001")
}
