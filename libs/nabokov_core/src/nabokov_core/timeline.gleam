//// The timeline (spec §31.6, FR-WEB-002): dated material from every world,
//// in time order.
////
//// Three things have time: an artifact's dated references (historical or
//// fictional), and the periods of relationships and statements. Each becomes
//// an `Entry` with the lower and upper bounds of its time, so fuzzy dates
//// ("~1999", "2016..2018", "before 2018-06") sort together with exact ones.
//// The functions here are pure; the app gathers the material and names.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/order.{type Order}
import gleam/string
import nabokov_core/artifact.{type Artifact}
import nabokov_core/dates.{type FuzzyDate}
import nabokov_core/kinds.{type EpistemicStatus}
import nabokov_core/relationship.{type Relationship}
import nabokov_core/statement.{type Statement}
import nabokov_core/world.{type World}

pub type Origin {
  FromArtifact
  FromRelationship
  FromStatement
}

pub type Entry {
  Entry(
    /// Earliest day it can mean, `YYYY-MM-DD`; "" when open at the start.
    low: String,
    /// Latest day it can mean; "" when open at the end.
    high: String,
    /// The time as the author wrote it: `~1999`, `2017-11..2018`.
    when: String,
    world: World,
    /// The world for people: a belief holder by alias.
    world_shown: String,
    origin: Origin,
    alias: String,
    id: String,
    label: String,
    status: EpistemicStatus,
  )
}

pub fn origin_code(origin: Origin) -> String {
  case origin {
    FromArtifact -> "artifact"
    FromRelationship -> "relationship"
    FromStatement -> "statement"
  }
}

/// One entry for each dated reference: a historical date is in the real
/// world, a fictional one in the fiction.
pub fn of_artifact(a: Artifact) -> List(Entry) {
  list.map(a.dates, fn(d) {
    let w = case d.dimension {
      artifact.Historical -> world.RealWorld
      artifact.Fictional -> world.Fiction
    }
    let #(low, high) = dates.bounds(d.date)
    Entry(low, high, dates.to_code(d.date), w, world.code(w), FromArtifact, artifact.alias(a), a.id, a.title, a.epistemic)
  })
}

/// An entry when the relationship has a period; none when it has no time.
pub fn of_relationship(r: Relationship, label: String, world_shown: String) -> List(Entry) {
  period(r.valid_from, r.valid_to, fn(low, high, when) {
    Entry(low, high, when, r.world, world_shown, FromRelationship, relationship.alias(r), r.id, label, r.status)
  })
}

/// An entry when the statement has a period; none when it has no time.
pub fn of_statement(s: Statement, label: String, world_shown: String) -> List(Entry) {
  period(s.valid_from, s.valid_to, fn(low, high, when) {
    Entry(low, high, when, s.world, world_shown, FromStatement, statement.alias(s), s.id, label, s.status)
  })
}

fn period(
  from: Option(FuzzyDate),
  to: Option(FuzzyDate),
  make: fn(String, String, String) -> Entry,
) -> List(Entry) {
  case from, to {
    None, None -> []
    Some(f), None -> [make(dates.bounds(f).0, "", dates.to_code(f) <> "..")]
    None, Some(t) -> [make("", dates.bounds(t).1, ".." <> dates.to_code(t))]
    Some(f), Some(t) ->
      case f == t {
        True -> [make(dates.bounds(f).0, dates.bounds(t).1, dates.to_code(f))]
        False -> [make(dates.bounds(f).0, dates.bounds(t).1, dates.to_code(f) <> ".." <> dates.to_code(t))]
      }
  }
}

/// Earliest first. An open start sorts before any date and an open end
/// after; ties go by the end, then the alias, so the order is stable.
pub fn sort(entries: List(Entry)) -> List(Entry) {
  list.sort(entries, compare)
}

fn compare(a: Entry, b: Entry) -> Order {
  case string.compare(a.low, b.low) {
    order.Eq ->
      case string.compare(end(a.high), end(b.high)) {
        order.Eq -> string.compare(a.alias, b.alias)
        other -> other
      }
    other -> other
  }
}

fn end(high: String) -> String {
  case high {
    "" -> "~"
    _ -> high
  }
}

/// The entries of one world; every entry when `wanted` is None.
pub fn in_world(entries: List(Entry), wanted: Option(World)) -> List(Entry) {
  case wanted {
    None -> entries
    Some(w) -> list.filter(entries, fn(e) { e.world == w })
  }
}
