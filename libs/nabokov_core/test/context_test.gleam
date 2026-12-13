import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import nabokov_core/artifact.{type Artifact, Artifact, Tag}
import nabokov_core/context.{Asked, Candidate, Linked, ProjectRule, Request, Tagged}
import nabokov_core/details
import nabokov_core/author
import nabokov_core/event
import nabokov_core/inference
import nabokov_core/json
import nabokov_core/kinds
import nabokov_core/link.{Link}

// Synthetic demo material only.
fn art(number: Int, kind, title: String, content: String, canon) -> Artifact {
  Artifact(
    id: "a" <> int.to_string(number),
    project_id: "p",
    number: number,
    kind: kind,
    title: title,
    content: content,
    epistemic: kinds.Unverified,
    canon: canon,
    revision: 1,
    content_hash: "h",
    tags: [],
    dates: [],
    created_by: "author",
    created_at: "t",
    updated_at: "t",
    details: details.none(),
  )
}

fn scene() {
  art(1, kinds.SceneDraft, "Later dinner", "Pedro remembers the dinner.", kinds.Candidate)
}

fn candidates() {
  [
    Candidate(scene(), Asked),
    Candidate(art(2, kinds.CharacterInsight, "Pedro", "Pedro never orders first.", kinds.NotApplicable), Linked(1)),
    Candidate(art(3, kinds.ResearchNote, "Guest list", "Three guests are confirmed.", kinds.NotApplicable), Linked(2)),
    Candidate(art(4, kinds.CreativeConstraint, "No real names", "Use no real private persons.", kinds.Approved), ProjectRule),
    Candidate(art(5, kinds.AuthorialDecision, "Dinner in 2017", "The dinner happens in 2017.", kinds.Approved), Linked(1)),
    Candidate(art(6, kinds.Idea, "Old idea", "The dinner was in 2015.", kinds.Rejected), Linked(1)),
    Candidate(art(7, kinds.AutobiographicalMemory, "My uncle", "A private memory.", kinds.NotApplicable), Tagged("character:pedro")),
    Candidate(art(8, kinds.UnresolvedQuestion, "Who paid?", "Who paid for the dinner?", kinds.NotApplicable), Linked(1)),
    Candidate(art(9, kinds.Idea, "Fact the scene uses", "The wine was local.", kinds.Approved), Tagged("place:dinner")),
    // The same artifact found twice keeps its strongest reason.
    Candidate(art(2, kinds.CharacterInsight, "Pedro", "Pedro never orders first.", kinds.NotApplicable), Tagged("character:pedro")),
  ]
}

fn links() {
  [
    Link("l1", "p", "a1", "a2", link.References, "", kinds.Unverified, "author", "t", None),
    Link("l2", "p", "a3", "a5", link.Contradicts, "only two guests in one account", kinds.Unverified, "author", "t", None),
    Link("l3", "p", "a1", "a7", link.InspiredBy, "", kinds.Unverified, "author", "t", None),
    Link("l4", "p", "a1", "a8", link.References, "", kinds.Unverified, "author", "t", Some("closed")),
  ]
}

fn request(max) {
  Request("Continue the later dinner scene", max, False)
}

fn build(max) {
  context.build(request(max), "Demo", 40, candidates(), links(), [#("a1", "SRC-000001 message 2: \"the dinner\"")])
}

pub fn every_section_is_present_test() {
  let assert Ok(p) = build(4000)
  let md = context.markdown(p)
  list.each(
    [
      "## Objective", "## Project", "## Approved canon", "## Characters", "## Relationships", "## Fragments",
      "## Evidence", "## Author constraints", "## Decisions", "## Open contradictions and questions",
      "## Source references", "## What was left out",
    ],
    fn(h) {
      let assert True = string.contains(md, h <> "\n\n")
    },
  )
  let assert True = string.contains(md, "Demo: 7 of 40 artifacts, from 9 considered.")
}

pub fn items_go_to_their_sections_and_are_labeled_test() {
  let assert Ok(p) = build(4000)
  let md = context.markdown(p)
  let assert True = string.contains(md, "## Approved canon\n\n### IDE-000009 Fact the scene uses [canon]")
  let assert True = string.contains(md, "## Characters\n\n### CHR-000002 Pedro [exploratory]")
  let assert True = string.contains(md, "## Fragments\n\n### SCN-000001 Later dinner [exploratory]")
  let assert True = string.contains(md, "## Evidence\n\n### NOT-000003 Guest list [exploratory]")
  let assert True = string.contains(md, "## Author constraints\n\n### CST-000004 No real names [canon]")
  let assert True = string.contains(md, "## Decisions\n\n### DEC-000005 Dinner in 2017 [canon]")
  let assert True = string.contains(md, "NOT-000003 contradicts DEC-000005: only two guests in one account")
  let assert True = string.contains(md, "### QST-000008 Who paid? [exploratory]")
  let assert True = string.contains(md, "## Relationships\n\n- SCN-000001 references CHR-000002\n")
  let assert True = string.contains(md, "## Source references\n\n- SCN-000001: SRC-000001 message 2")
  let assert True = string.contains(md, "linked")
}

pub fn private_and_rejected_items_are_left_out_test() {
  let assert Ok(p) = build(4000)
  let md = context.markdown(p)
  let assert False = string.contains(md, "My uncle")
  let assert False = string.contains(md, "A private memory")
  let assert True = string.contains(md, "- MEM-000007: private (allow with include private)")
  let assert True = string.contains(md, "- IDE-000006 \"Old idea\": rejected")
  // The link to the private memory is not shown either.
  let assert False = string.contains(md, "inspired_by")
  let assert Ok(open) = context.build(Request("x", 4000, True), "Demo", 40, candidates(), links(), [])
  let assert True = string.contains(context.markdown(open), "### MEM-000007 My uncle")
}

pub fn a_small_budget_drops_low_ranked_items_and_names_them_test() {
  let assert Ok(full) = build(4000)
  let size = context.estimate(context.markdown(full))
  let assert Ok(small) = build(size - 40)
  let md = context.markdown(small)
  let assert True = context.estimate(md) <= size - 40
  // The asked-for scene and canon stay; the lowest ranked goes first.
  let assert True = string.contains(md, "### SCN-000001")
  let assert True = string.contains(md, "### IDE-000009")
  let assert True = string.contains(md, "over the token budget (about ")
  let assert True = list.length(small.items) < list.length(full.items)
}

pub fn the_budget_holds_for_every_size_test() {
  list.each(list.range(400, 900), fn(max) {
    case build(max) {
      Ok(p) -> {
        let assert True = context.estimate(context.markdown(p)) <= max
        Nil
      }
      Error(e) -> {
        let assert True = string.contains(e, "is too small")
        Nil
      }
    }
  })
}

pub fn the_same_input_gives_the_same_package_test() {
  let assert Ok(a) = build(4000)
  let assert Ok(b) =
    context.build(request(4000), "Demo", 40, list.reverse(candidates()), list.reverse(links()), [
      #("a1", "SRC-000001 message 2: \"the dinner\""),
    ])
  let assert True = context.markdown(a) == context.markdown(b)
  let assert True = json.to_string(context.to_json(a)) == json.to_string(context.to_json(b))
}

pub fn json_has_the_same_content_test() {
  let assert Ok(p) = build(4000)
  let text = json.to_string(context.to_json(p))
  let assert True = string.contains(text, "\"standing\":\"canon\"")
  let assert True = string.contains(text, "\"alias\":\"MEM-000007\",\"title\":null,\"why\":\"private")
  let assert True = string.contains(text, "\"estimated_tokens\":" <> int.to_string(context.estimate(context.markdown(p))))
}

pub fn bad_requests_are_refused_test() {
  let assert Error(e1) = context.build(Request("  ", 4000, False), "Demo", 1, [], [], [])
  let assert True = string.contains(e1, "needs an objective")
  let assert Error(e2) = context.build(Request("x", 10, False), "Demo", 1, [], [], [])
  let assert True = string.contains(e2, "from 200 to")
  let assert Ok(empty) = context.build(Request("x", 400, False), "Demo", 1, [], [], [])
  let assert True = string.contains(context.markdown(empty), "## Fragments\n\nnone")
  let assert True = string.contains(context.markdown(empty), "## What was left out\n\nnothing")
  let _ = Tag("a", "b")
  Nil
}

pub fn confirmed_author_items_win_in_the_package_test() {
  let author_ctx = event.Context(kinds.Author, "2026-12-13T00:00:00Z", "c")
  let agent_ctx = event.Context(kinds.Agent("helper"), "2026-12-13T00:00:00Z", "c")
  let assert Ok(#(rule, _)) =
    author.record(author_ctx, "p", 1, author.Constraint, "Exposition goes in dialogue", "", "u1", "e1")
  let evidence = [inference.Evidence("artifact", "a1", "SCN-000001")]
  let assert Ok(#(differs, _)) =
    inference.infer(agent_ctx, "p", 1, author.Preference, "Exposition in narration", "", evidence, [
      inference.ItemRef("u1", "AUT-000001"),
    ], [], "i1", "e2")
  let assert Ok(#(other, _)) =
    inference.infer(agent_ctx, "p", 2, author.Preference, "Likes unsent letters", "", evidence, [], [], "i2", "e3")
  let model = inference.author_model([rule], [differs, other])
  let assert Ok(p) =
    context.build_with_author(request(4000), "Demo", 40, candidates(), links(), [], model)
  let md = context.markdown(p)
  let assert True =
    string.contains(
      md,
      "## Author model\n\nConfirmed items are the author's own words and win wherever an inferred item differs.\n\n- AUT-000001 constraint: Exposition goes in dialogue [confirmed]\n- INF-000002 preference: Likes unsent letters [inferred, not confirmed; evidence SCN-000001]",
    )
  let assert False = string.contains(md, "Exposition in narration")
  let assert True =
    string.contains(md, "- INF-000001: differs from confirmed AUT-000001, which wins (FR-AUT-003)")
  let assert True = context.estimate(md) <= 4000
  let assert True = string.contains(context.markdown(build_plain()), "## Author model\n\nnone")
}

fn build_plain() {
  let assert Ok(p) = context.build(request(4000), "Demo", 40, candidates(), links(), [])
  p
}
