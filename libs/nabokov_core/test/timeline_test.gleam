import gleam/int
import gleam/list
import gleam/option.{None, Some}
import nabokov_core/artifact
import nabokov_core/dates
import nabokov_core/details
import nabokov_core/kinds
import nabokov_core/relationship
import nabokov_core/timeline
import nabokov_core/world

fn dated(number: Int, codes: List(String)) {
  let refs =
    list.map(codes, fn(c) {
      let assert Ok(d) = artifact.parse_dated(c)
      d
    })
  artifact.Artifact(
    "a" <> int.to_string(number), "p", number, kinds.Idea, "Idea " <> int.to_string(number), "x",
    kinds.Unverified, kinds.NotApplicable, 1, "h", [], refs, "author", "t", "t", details.none(),
  )
}

fn date(text: String) {
  let assert Ok(d) = dates.parse(text)
  d
}

fn rel(from, to) {
  relationship.Relationship(
    "r1", "p", 1, "s", "loyal_to", "o", relationship.OneWay, "", from, to, world.Fiction,
    kinds.Supported, [], None, None, 1, "author", "t", "t",
  )
}

pub fn artifact_dates_become_entries_in_their_world_test() {
  let assert [real, fiction] = timeline.of_artifact(dated(1, ["historical:2017-11", "fictional:~1999"]))
  let assert world.RealWorld = real.world
  let assert "2017-11-01" = real.low
  let assert "2017-11-30" = real.high
  let assert world.Fiction = fiction.world
  let assert "~1999" = fiction.when
  let assert "IDE-000001" = real.alias
  let assert [] = timeline.of_artifact(dated(2, []))
}

pub fn periods_open_at_either_end_test() {
  let assert [] = timeline.of_relationship(rel(None, None), "x", "fictional")
  let assert [e] = timeline.of_relationship(rel(Some(date("2016")), None), "x", "fictional")
  let assert #("2016-01-01", "", "2016..") = #(e.low, e.high, e.when)
  let assert [e] = timeline.of_relationship(rel(None, Some(date("2018-06"))), "x", "fictional")
  let assert #("", "2018-06-30", "..2018-06") = #(e.low, e.high, e.when)
  let assert [e] = timeline.of_relationship(rel(Some(date("2017")), Some(date("2017"))), "x", "fictional")
  let assert "2017" = e.when
}

pub fn sorted_by_time_with_open_ends_last_test() {
  let entries =
    list.flatten([
      timeline.of_artifact(dated(1, ["fictional:2001"])),
      timeline.of_artifact(dated(2, ["fictional:~1999"])),
      timeline.of_relationship(rel(Some(date("1999")), None), "r", "fictional"),
      timeline.of_relationship(rel(None, Some(date("1990"))), "r", "fictional"),
    ])
  let assert ["..1990", "~1999", "1999..", "2001"] = list.map(timeline.sort(entries), fn(e) { e.when })
}

pub fn filtered_by_world_test() {
  let entries = timeline.of_artifact(dated(1, ["historical:2017", "fictional:2017"]))
  let assert [only] = timeline.in_world(entries, Some(world.RealWorld))
  let assert world.RealWorld = only.world
  let assert 2 = list.length(timeline.in_world(entries, None))
  let assert [] = timeline.in_world(entries, Some(world.BeliefOf("e1")))
}
