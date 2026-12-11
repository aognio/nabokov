import gleam/list
import gleam/option.{None, Some}
import nabokov_core/details
import nabokov_core/artifact.{type Artifact, Artifact, NewArtifact}
import nabokov_core/event.{Context}
import nabokov_core/kinds.{Agent, Author, AuthorConfirmed, Idea, NotApplicable, Supported, Unverified}
import nabokov_core/link.{Contradicts, Supports}

fn ctx() {
  Context(Author, "2026-12-11T01:00:00Z", "corr")
}

fn make(id: String, number: Int) -> Artifact {
  let new =
    NewArtifact(
      kind: Idea,
      title: "Fragment " <> id,
      content: "Synthetic text.",
      epistemic: Unverified,
      canon: NotApplicable,
      tags: [],
      dates: [],
      details: details.none(),
    )
  let assert Ok(#(a, _)) = artifact.capture(ctx(), "p1", number, new, id, "h", "e")
  a
}

pub fn every_link_type_round_trips_test() {
  let assert 13 = list.length(link.all_types())
  let assert True =
    list.all(link.all_types(), fn(t) { link.parse_type(link.type_code(t)) == Ok(t) })
  let assert Error(_) = link.parse_type("loves")
}

pub fn only_the_author_confirms_a_link_test() {
  let agent = Context(Agent("reader"), "2026-12-11T01:00:00Z", "corr")
  let assert Error("only the author can mark something author_confirmed") =
    link.link(agent, make("a", 1), Supports, make("b", 2), "", AuthorConfirmed, [], "l1", "e1")
  let assert Ok(_) =
    link.link(ctx(), make("a", 1), Supports, make("b", 2), "", AuthorConfirmed, [], "l1", "e1")
  let assert Ok(_) =
    link.link(agent, make("a", 1), Supports, make("b", 2), "", Supported, [], "l1", "e1")
}

pub fn link_records_ids_and_event_test() {
  let assert Ok(#(l, evt)) =
    link.link(ctx(), make("a", 1), Supports, make("b", 2), "same harbour", Supported, [], "l1", "e1")
  let assert "a" = l.from_id
  let assert "b" = l.to_id
  let assert "same harbour" = l.note
  let assert True = link.is_open(l)
  let assert "ArtifactLinked" = evt.event_type
  let assert "a" = evt.aggregate_id
}

pub fn self_link_refused_test() {
  let a = make("a", 1)
  let assert Error("an artifact cannot link to itself") =
    link.link(ctx(), a, Supports, a, "", Unverified, [], "l1", "e1")
}

pub fn other_project_refused_test() {
  let other = Artifact(..make("b", 2), project_id: "p2")
  let assert Error("both artifacts must be in the same project") =
    link.link(ctx(), make("a", 1), Supports, other, "", Unverified, [], "l1", "e1")
}

pub fn duplicate_open_link_refused_but_other_type_allowed_test() {
  let a = make("a", 1)
  let b = make("b", 2)
  let assert Ok(#(first, _)) = link.link(ctx(), a, Supports, b, "", Unverified, [], "l1", "e1")
  let assert Error(_) = link.link(ctx(), a, Supports, b, "", Unverified, [first], "l2", "e2")
  let assert Ok(_) = link.link(ctx(), a, Contradicts, b, "", Unverified, [first], "l3", "e3")
}

pub fn unlink_closes_once_test() {
  let assert Ok(#(l, _)) =
    link.link(ctx(), make("a", 1), Supports, make("b", 2), "", Unverified, [], "l1", "e1")
  let assert Ok(#(closed, evt)) = link.unlink(ctx(), l, "e2")
  let assert Some(_) = closed.closed_at
  let assert "ArtifactUnlinked" = evt.event_type
  let assert Error(_) = link.unlink(ctx(), closed, "e3")
  // After closing, the same link may be made again.
  let assert Ok(_) =
    link.link(ctx(), make("a", 1), Supports, make("b", 2), "", Unverified, [closed], "l4", "e4")
  let assert None = l.closed_at
}

fn connect(from: String, t, to: String) -> link.Link {
  link.Link(
    id: from <> to,
    project_id: "p1",
    from_id: from,
    to_id: to,
    link_type: t,
    note: "",
    epistemic: Unverified,
    created_by: "author",
    created_at: "2026-12-11T01:00:00Z",
    closed_at: None,
  )
}

/// a -> b -> c, d -> a, b -> d (a loop), and a closed link a -> e.
fn graph() -> List(link.Link) {
  [
    connect("a", Supports, "b"),
    connect("b", Supports, "c"),
    connect("d", Contradicts, "a"),
    connect("b", Supports, "d"),
    link.Link(..connect("a", Supports, "e"), closed_at: Some("2026-12-11T02:00:00Z")),
  ]
}

pub fn related_one_step_both_directions_test() {
  let assert [#("b", 1), #("d", 1)] = link.related("a", graph(), None, 1)
}

pub fn related_depth_two_each_once_test() {
  // The acceptance test of FR-LNK-005: neighbours of neighbours, once each,
  // never the start, and never through a closed link.
  let assert [#("b", 1), #("d", 1), #("c", 2)] = link.related("a", graph(), None, 2)
}

pub fn related_by_type_test() {
  let assert [#("d", 1)] = link.related("a", graph(), Some(Contradicts), 3)
  let assert [] = link.related("a", graph(), None, 0)
}
