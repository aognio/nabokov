import gleam/list
import gleam/option.{None, Some}
import nabokov_core/dates
import nabokov_core/event.{Context}
import nabokov_core/json
import nabokov_core/kinds.{Author}
import nabokov_core/source.{Book, Draft, Interview}

fn ctx() {
  Context(Author, "2026-12-11T01:00:00Z", "corr")
}

fn draft() {
  Draft(
    title: "  A Synthetic Atlas of Harbours  ",
    source_type: Book,
    author: "Ada Example",
    date: "1955",
    url: "https://example.org/atlas",
    notes: "Demo source.",
  )
}

pub fn every_source_type_round_trips_test() {
  let assert 6 = list.length(source.all_types())
  let assert True =
    list.all(source.all_types(), fn(t) { source.parse_type(source.type_code(t)) == Ok(t) })
  let assert Ok(source.PersonalNote) = source.parse_type("personal_note")
  let assert Error(_) = source.parse_type("podcast")
}

pub fn register_keeps_fields_and_numbers_test() {
  let assert Ok(#(s, evt)) = source.register(ctx(), "p1", 1, draft(), "s1", "e1")
  let assert "SRC-000001" = source.alias(s)
  let assert "A Synthetic Atlas of Harbours" = s.title
  let assert Some("Ada Example") = s.author
  let assert Ok(year) = dates.parse("1955")
  let assert True = s.date == Some(year)
  let assert Some("https://example.org/atlas") = s.url
  let assert "author" = s.created_by
  let assert "SourceRegistered" = evt.event_type
  let assert "s1" = evt.aggregate_id
}

pub fn blank_optional_fields_stay_empty_test() {
  let d = Draft(..draft(), author: "  ", date: "", url: "", source_type: Interview)
  let assert Ok(#(s, _)) = source.register(ctx(), "p1", 7, d, "s7", "e7")
  let assert None = s.author
  let assert None = s.date
  let assert None = s.url
  let assert "SRC-000007" = source.alias(s)
  let assert True =
    json.to_string(source.snapshot(s))
    == "{\"source_id\":\"s7\",\"number\":7,\"alias\":\"SRC-000007\",\"title\":\"A Synthetic Atlas of Harbours\",\"type\":\"interview\",\"author\":null,\"date\":null,\"url\":null,\"notes\":\"Demo source.\",\"created_by\":\"author\",\"created_at\":\"2026-12-11T01:00:00Z\"}"
}

pub fn register_refuses_bad_input_test() {
  let assert Error("a source needs a title") =
    source.register(ctx(), "p1", 1, Draft(..draft(), title: "   "), "s", "e")
  let assert Error(_) = source.register(ctx(), "p1", 1, Draft(..draft(), date: "2017-02-30"), "s", "e")
  let assert Error("a source URL must start with http:// or https://") =
    source.register(ctx(), "p1", 1, Draft(..draft(), url: "example.org"), "s", "e")
}

pub fn references_test() {
  let assert Ok(source.ByNumber(1)) = source.parse_reference("SRC-000001")
  let assert Ok(source.ByNumber(12)) = source.parse_reference("src-12")
  let assert Ok(source.ByNumber(3)) = source.parse_reference("3")
  let assert Error(_) = source.parse_reference("SRC-000000")
  let assert Error(_) = source.parse_reference("SCN-000001")
  let assert Ok(source.ByMachineId("0190c6a2-7b1e-7c3d-8e4f-5a6b7c8d9e0f")) =
    source.parse_reference("0190C6A2-7B1E-7C3D-8E4F-5A6B7C8D9E0F")
}
