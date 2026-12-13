//// Creative opportunities from fixed rules (FR-DEL-002, FR-DEL-003).

import gleam/list
import gleam/string
import nabokov_core/dates
import nabokov_core/event.{Context}
import nabokov_core/kinds.{Agent, Author}
import nabokov_core/opportunity.{
  Accepted, Basis, Dismissed, Facts, Open, OverlappingDates, SharedEntity, SharedTheme,
}

fn ctx(actor) {
  Context(actor, "2026-12-13T00:00:00Z", "corr")
}

fn date(code: String) {
  let assert Ok(d) = dates.parse(code)
  d
}

fn facts(id: String, themes, entities, sources, ds) {
  Facts(id, "SCN-" <> id, "Title " <> id, themes, entities, sources, ds)
}

pub fn a_theme_and_a_date_make_one_opportunity_test() {
  let a = facts("1", ["loss"], [], [], [#("fictional", date("1953"))])
  let b = facts("2", ["loss"], [], [], [#("fictional", date("~1953"))])
  let c = facts("3", ["sea"], [], [], [#("fictional", date("1953"))])
  let found = opportunity.discover([a, b, c], [])
  let assert [one] = found.found
  let assert "SCN-1" = one.first.alias
  let assert "SCN-2" = one.second.alias
  let assert 2 = one.score
  let assert [Basis(SharedTheme, "loss", "theme:loss"), Basis(OverlappingDates, "fictional", _)] = one.bases
}

pub fn a_theme_alone_is_not_enough_test() {
  let a = facts("1", ["loss"], [], [], [#("fictional", date("1953"))])
  let b = facts("2", ["loss"], [], [], [#("historical", date("1953"))])
  let assert [] = opportunity.discover([a, b], []).found
}

pub fn one_shared_entity_is_enough_and_ranks_first_test() {
  let marek = #("e1", "Marek (ENT-000001)")
  let a = facts("1", ["loss"], [], [], [#("fictional", date("1953"))])
  let b = facts("2", ["loss"], [marek], [], [#("fictional", date("1953"))])
  let c = facts("3", [], [marek], [#("s1", "SRC-000001")], [])
  let d = facts("4", [], [marek], [#("s1", "SRC-000001")], [])
  let found = opportunity.discover([a, b, c, d], [])
  let assert [first, ..] = found.found
  let assert "SCN-3" = first.first.alias
  let assert "SCN-4" = first.second.alias
  let assert 4 = first.score
  let assert 4 = list.length(found.found)
  let assert [Basis(SharedEntity, "e1", _), ..] = first.bases
}

pub fn open_ended_dates_do_not_count_test() {
  let a = facts("1", ["loss"], [], [], [#("fictional", date("<1960"))])
  let b = facts("2", ["loss"], [], [], [#("fictional", date("1953"))])
  let assert [] = opportunity.discover([a, b], []).found
}

pub fn linked_or_known_pairs_are_skipped_test() {
  let marek = #("e1", "Marek (ENT-000001)")
  let a = facts("1", [], [marek], [], [])
  let b = facts("2", [], [marek], [], [])
  let assert [_] = opportunity.discover([a, b], []).found
  let assert [] = opportunity.discover([a, b], [opportunity.pair_key("2", "1")]).found
}

pub fn a_very_common_theme_is_left_out_and_reported_test() {
  let many =
    list.range(1, opportunity.max_group + 1)
    |> list.map(fn(i) { facts(string.inspect(i), ["sea"], [], [], [#("fictional", date("1953"))]) })
  let found = opportunity.discover(many, [])
  let assert [] = found.found
  let assert [Basis(SharedTheme, "sea", _)] = found.too_common
}

pub fn only_the_author_decides_and_dismissing_needs_a_reason_test() {
  let marek = #("e1", "Marek (ENT-000001)")
  let assert [f] = opportunity.discover([facts("1", [], [marek], [], []), facts("2", [], [marek], [], [])], []).found
  let #(o, e) = opportunity.record(ctx(Author), "p", 1, f, "o1", "ev1")
  let assert "OpportunityFound" = e.event_type
  let assert Open = o.status
  let assert True = string.contains(o.explanation, "SCN-1 and SCN-2 share a mention of Marek (ENT-000001)")
  let assert Error("only the author accepts or dismisses an opportunity") = opportunity.accept(ctx(Agent("helper")), o, "", "ev2")
  let assert Error("dismissing an opportunity needs a reason") = opportunity.dismiss(ctx(Author), o, "  ", "ev2")
  let assert Ok(#(d, _)) = opportunity.dismiss(ctx(Author), o, "same scene", "ev2")
  let assert Dismissed = d.status
  let assert 2 = d.revision
  let assert Error("OPP-000001 is already dismissed") = opportunity.accept(ctx(Author), d, "", "ev3")
  let assert Ok(#(acc, ae)) = opportunity.accept(ctx(Author), o, "", "ev3")
  let assert Accepted = acc.status
  let assert "OpportunityAccepted" = ae.event_type
}

pub fn bases_round_trip_through_json_test() {
  let b = Basis(OverlappingDates, "fictional", "fictional dates 1953 and ~1953")
  let assert Ok(back) = opportunity.basis_from_json(opportunity.basis_to_json(b))
  let assert True = back == b
}
