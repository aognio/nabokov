import gleam/int
import gleam/list
import gleam/string
import nabokov_core/artifact.{type Artifact, NewArtifact}
import nabokov_core/batch.{Contribution, Existing, InBatch, ProposedLink}
import nabokov_core/details
import nabokov_core/event.{Context}
import nabokov_core/kinds.{Agent, Idea, NotApplicable, SceneDraft, Unverified}
import nabokov_core/link.{Expands, Supports}

fn ctx() {
  Context(Agent("reader"), "2026-12-11T07:00:00Z", "corr")
}

fn item(n: String, title: String, links) {
  Contribution(
    input: NewArtifact(
      kind: Idea,
      title: title,
      content: "Synthetic text " <> n,
      epistemic: Unverified,
      canon: NotApplicable,
      tags: [],
      dates: [],
      details: details.none(),
    ),
    links: links,
    artifact_id: "a" <> n,
    content_hash: "h" <> n,
    event_id: "e" <> n,
  )
}

fn to(target, n: String) {
  ProposedLink(Expands, target, "", Unverified, "l" <> n, "le" <> n)
}

fn saved() -> Artifact {
  let assert Ok(#(a, _)) =
    artifact.capture(
      ctx(),
      "p1",
      3,
      NewArtifact(SceneDraft, "Old scene", "Old text.", Unverified, NotApplicable, [], [], details.none()),
      "old",
      "h",
      "e",
    )
  a
}

pub fn five_items_get_five_numbers_in_order_test() {
  let items = list.map(["1", "2", "3", "4", "5"], fn(n) { item(n, "Idea " <> n, []) })
  let assert Ok(plan) = batch.plan(ctx(), "p1", 8, items)
  let assert [8, 9, 10, 11, 12] = list.map(plan.artifacts, fn(pair) { { pair.0 }.number })
  let assert [] = plan.links
  let assert True = list.all(plan.artifacts, fn(pair) { { pair.0 }.created_by == "agent:reader" })
}

pub fn one_bad_item_fails_the_batch_and_is_named_test() {
  let items = [item("1", "Good", []), item("2", "   ", []), item("3", "Also good", [])]
  let assert Error(message) = batch.plan(ctx(), "p1", 1, items)
  let assert True = string.starts_with(message, "item 2: ")
}

pub fn links_within_the_batch_and_to_saved_artifacts_test() {
  let items = [
    item("1", "Idea", []),
    item("2", "Scene", [to(InBatch(1), "1"), ProposedLink(Supports, Existing(saved()), "n", Unverified, "l2", "le2")]),
    // An item may point forward to a later one.
    item("3", "Note", [to(InBatch(4), "3")]),
    item("4", "Later", []),
  ]
  let assert Ok(plan) = batch.plan(ctx(), "p1", 1, items)
  let assert [#("a2", "a1"), #("a2", "old"), #("a3", "a4")] =
    list.map(plan.links, fn(pair) { #({ pair.0 }.from_id, { pair.0 }.to_id) })
}

pub fn bad_links_are_named_by_item_test() {
  let assert Error("item 1: a link points to item 7, but the batch has 2 items") =
    batch.plan(ctx(), "p1", 1, [item("1", "A", [to(InBatch(7), "1")]), item("2", "B", [])])
  let assert Error("item 1: a link points to item 5, but the batch has 1 item") =
    batch.plan(ctx(), "p1", 1, [item("1", "A", [to(InBatch(5), "1")])])
  let assert Error("item 2: an artifact cannot link to itself") =
    batch.plan(ctx(), "p1", 1, [item("1", "A", []), item("2", "B", [to(InBatch(2), "2")])])
  let assert Error(message) =
    batch.plan(ctx(), "p1", 1, [item("1", "A", [to(InBatch(2), "1"), to(InBatch(2), "9")]), item("2", "B", [])])
  let assert True = string.contains(message, "already expands")
}

pub fn empty_and_oversized_batches_are_refused_test() {
  let assert Error("the batch is empty") = batch.plan(ctx(), "p1", 1, [])
  let many = list.map(list.range(1, 51), fn(i) { item(int.to_string(i), "T", []) })
  let assert Error("a batch holds at most 50 items; this one has 51") = batch.plan(ctx(), "p1", 1, many)
}
