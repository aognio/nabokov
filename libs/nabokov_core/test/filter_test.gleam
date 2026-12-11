import gleam/option.{Some}
import nabokov_core/details
import nabokov_core/artifact.{
  type Artifact, Artifact, DatedReference, Historical, NewArtifact, Tag,
}
import nabokov_core/dates
import nabokov_core/event.{Context}
import nabokov_core/filter.{Filter}
import nabokov_core/kinds.{
  Author, Candidate, Idea, NotApplicable, SceneDraft, Supported, Unverified,
}

fn make(number: Int, kind, tags, epistemic) -> Artifact {
  let ctx = Context(Author, "2026-12-11T00:00:00Z", "corr")
  let new =
    NewArtifact(
      kind: kind,
      title: "Fragment",
      content: "Synthetic text.",
      epistemic: epistemic,
      canon: NotApplicable,
      tags: tags,
      dates: [],
      details: details.none(),
    )
  let assert Ok(#(a, _)) =
    artifact.capture(ctx, "p1", number, new, "a", "h", "e")
  a
}

fn sample() -> List(Artifact) {
  [
    make(1, Idea, [Tag("theme", "loss")], Unverified),
    make(2, SceneDraft, [Tag("theme", "loss"), Tag("character", "Vera")], Supported),
    make(3, SceneDraft, [Tag("character", "Vera")], Unverified),
  ]
}

fn numbers(found: List(Artifact)) -> List(Int) {
  case found {
    [] -> []
    [a, ..rest] -> [a.number, ..numbers(rest)]
  }
}

pub fn empty_filter_keeps_all_test() {
  let assert [1, 2, 3] = numbers(filter.apply(filter.everything(), sample()))
}

pub fn kind_filter_test() {
  let f = Filter(..filter.everything(), kind: Some(SceneDraft))
  let assert [2, 3] = numbers(filter.apply(f, sample()))
}

pub fn several_tags_mean_all_of_them_test() {
  let f =
    Filter(..filter.everything(), tags: [
      Tag("theme", "loss"),
      Tag("character", "Vera"),
    ])
  let assert [2] = numbers(filter.apply(f, sample()))
}

pub fn epistemic_and_kind_together_test() {
  let f =
    Filter(..filter.everything(), kind: Some(SceneDraft), epistemic: Some(Unverified))
  let assert [3] = numbers(filter.apply(f, sample()))
}

pub fn canon_filter_test() {
  let f = Filter(..filter.everything(), canon: Some(Candidate))
  let assert [] = numbers(filter.apply(f, sample()))
}

pub fn historical_range_test() {
  let assert Ok(d2017) = dates.parse("2017-11")
  let assert Ok(d2019) = dates.parse("2019")
  let assert Ok(range) = dates.parse("2017")
  let with = fn(number, d) {
    let a = make(number, Idea, [], Unverified)
    Artifact(..a, dates: [DatedReference(Historical, d)])
  }
  let found =
    filter.apply(Filter(..filter.everything(), historical: Some(range)), [
      with(1, d2017),
      with(2, d2019),
      make(3, Idea, [], Unverified),
    ])
  let assert [1] = numbers(found)
  // The fictional dimension is separate: a historical date never matches it.
  let assert [] =
    numbers(filter.apply(Filter(..filter.everything(), fictional: Some(range)), [
      with(1, d2017),
    ]))
}
