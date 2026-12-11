//// Which artifacts a list or a search should show (FR-ART-008).
////
//// Every part of a filter must match. An empty filter matches everything.
//// Several tags mean "has all of these tags". A date range keeps artifacts
//// with a date in that dimension that can fall inside it.

import gleam/list
import gleam/option.{type Option, None, Some}
import nabokov_core/artifact.{
  type Artifact, type Tag, type TimeDimension, Fictional, Historical,
}
import nabokov_core/dates.{type FuzzyDate}
import nabokov_core/kinds.{type ArtifactKind, type CanonStatus, type EpistemicStatus}

pub type Filter {
  Filter(
    kind: Option(ArtifactKind),
    tags: List(Tag),
    canon: Option(CanonStatus),
    epistemic: Option(EpistemicStatus),
    historical: Option(FuzzyDate),
    fictional: Option(FuzzyDate),
  )
}

/// A filter that lets every artifact through.
pub fn everything() -> Filter {
  Filter(
    kind: None,
    tags: [],
    canon: None,
    epistemic: None,
    historical: None,
    fictional: None,
  )
}

pub fn matches(filter: Filter, a: Artifact) -> Bool {
  same(filter.kind, a.kind)
  && same(filter.canon, a.canon)
  && same(filter.epistemic, a.epistemic)
  && list.all(filter.tags, fn(tag) { list.contains(a.tags, tag) })
  && dated(filter.historical, Historical, a)
  && dated(filter.fictional, Fictional, a)
}

/// With a date range, the artifact needs a date in that dimension that can
/// fall inside it. Artifacts without such a date do not match.
fn dated(wanted: Option(FuzzyDate), dimension: TimeDimension, a: Artifact) -> Bool {
  case wanted {
    None -> True
    Some(range) ->
      list.any(a.dates, fn(d) {
        d.dimension == dimension && dates.overlaps(d.date, range)
      })
  }
}

/// Keep the matching artifacts, in the same order.
pub fn apply(filter: Filter, artifacts: List(Artifact)) -> List(Artifact) {
  list.filter(artifacts, fn(a) { matches(filter, a) })
}

fn same(wanted: Option(a), actual: a) -> Bool {
  case wanted {
    None -> True
    Some(value) -> value == actual
  }
}
