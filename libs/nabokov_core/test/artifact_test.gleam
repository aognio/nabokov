import gleam/option.{None, Some}
import gleam/string
import nabokov_core/details
import nabokov_core/artifact.{type Artifact, NewArtifact, Tag}
import nabokov_core/event.{Context}
import nabokov_core/json
import nabokov_core/kinds.{
  Agent, Approved, Author, AuthorConfirmed, Candidate, Exploratory, Hypothetical, Idea,
  NotApplicable, Rejected, SceneDraft, Superseded, Unverified,
}

fn author() {
  Context(Author, "2026-12-10T12:00:00Z", "corr-1")
}

fn agent() {
  Context(Agent("researcher"), "2026-12-10T12:05:00Z", "corr-2")
}

fn new(title: String) {
  NewArtifact(
    kind: Idea,
    title: title,
    content: "  A lighthouse keeper who collects lost letters.  ",
    epistemic: Unverified,
    canon: NotApplicable,
    tags: [Tag("theme", "loss"), Tag("theme", "loss"), Tag("place", "coast")],
    dates: [],
    details: details.none(),
  )
}

fn captured() -> Artifact {
  let assert Ok(#(a, _)) =
    artifact.capture(author(), "p1", 7, new("Lighthouse"), "a1", "h1", "e1")
  a
}

pub fn capture_test() {
  let assert Ok(#(a, evt)) =
    artifact.capture(author(), "p1", 7, new(" Lighthouse "), "a1", "h1", "e1")
  let assert "Lighthouse" = a.title
  // The title is trimmed; the author's text is kept exactly as written.
  let assert "  A lighthouse keeper who collects lost letters.  " = a.content
  let assert 1 = a.revision
  let assert [Tag("theme", "loss"), Tag("place", "coast")] = a.tags
  let assert "IDE-000007" = artifact.alias(a)
  let assert "ArtifactCaptured" = evt.event_type
  let assert "a1" = evt.aggregate_id
  let assert "corr-1" = evt.correlation_id
}

pub fn empty_title_is_rejected_test() {
  let assert Error(_) =
    artifact.capture(author(), "p1", 1, new("   "), "a1", "h1", "e1")
}

pub fn agents_cannot_approve_on_capture_test() {
  let input = NewArtifact(..new("Lighthouse"), canon: Approved)
  let assert Error(_) =
    artifact.capture(agent(), "p1", 1, input, "a1", "h1", "e1")
  let proposal = NewArtifact(..new("Lighthouse"), canon: Candidate)
  let assert Ok(_) =
    artifact.capture(agent(), "p1", 1, proposal, "a1", "h1", "e1")
}

// Spec §19: an agent must not present its own claim as the author's.
pub fn only_the_author_confirms_on_capture_test() {
  let claim = NewArtifact(..new("Lighthouse"), epistemic: AuthorConfirmed)
  let assert Error("only the author can mark something author_confirmed") =
    artifact.capture(agent(), "p1", 1, claim, "a1", "h1", "e1")
  let assert Ok(_) = artifact.capture(author(), "p1", 1, claim, "a1", "h1", "e1")
  let guess = NewArtifact(..new("Lighthouse"), epistemic: Hypothetical)
  let assert Ok(_) = artifact.capture(agent(), "p1", 1, guess, "a1", "h1", "e1")
}

pub fn revise_test() {
  let a = captured()
  let assert Ok(#(b, evt)) =
    artifact.revise(author(), a, Some("Lighthouse letters"), "New text", "h2", "e2")
  let assert 2 = b.revision
  let assert "Lighthouse letters" = b.title
  let assert "a1" = b.id
  let assert 7 = b.number
  let assert "ArtifactRevised" = evt.event_type
  let assert Error(_) = artifact.revise(author(), a, None, "same", "h1", "e3")
}

pub fn restore_makes_a_new_revision_test() {
  let a = captured()
  let assert Ok(#(b, _)) = artifact.revise(author(), a, Some("Lighthouse letters"), "New text", "h2", "e2")
  let assert Ok(#(c, evt)) = artifact.restore(author(), b, 1, a.title, a.content, a.content_hash, "e3")
  let assert 3 = c.revision
  let assert True = c.title == a.title && c.content == a.content && c.content_hash == a.content_hash
  let assert "ArtifactRevised" = evt.event_type
  let assert True = string.contains(json.to_string(evt.payload), "\"previous_revision\":2,")
  let assert True = string.ends_with(json.to_string(evt.payload), "\"restored_from\":1}")
  // The current revision, a later one and revision 0 are refused.
  let assert Error(_) = artifact.restore(author(), c, 3, c.title, c.content, c.content_hash, "e4")
  let assert Error(_) = artifact.restore(author(), c, 4, c.title, c.content, c.content_hash, "e4")
  let assert Error(_) = artifact.restore(author(), c, 0, c.title, c.content, c.content_hash, "e4")
  // Revision 1 now has the same text as revision 3.
  let assert Error(message) = artifact.restore(author(), c, 1, a.title, a.content, a.content_hash, "e4")
  let assert "nothing changed: revision 1 has the same title and text as the current revision 3" = message
}

pub fn classify_keeps_identity_test() {
  let a = captured()
  let assert Ok(#(b, _)) = artifact.classify(author(), a, SceneDraft, "e2")
  let assert "a1" = b.id
  let assert 7 = b.number
  let assert "SCN-000007" = artifact.alias(b)
  let assert Error(_) = artifact.classify(author(), b, SceneDraft, "e3")
}

pub fn canon_rules_test() {
  let assert True = artifact.can_move_canon(Approved, Superseded)
  let assert False = artifact.can_move_canon(Candidate, Superseded)
  // FR-CAN-003: restoring an earlier decision is the one way back.
  let assert True = artifact.can_move_canon(Superseded, Approved)
  let assert False = artifact.can_move_canon(Superseded, Candidate)
  let assert Error("superseded is final; it can only be restored to approved") =
    artifact.canon_move_refusal(Superseded, Rejected)
  let assert Error("only approved material can be superseded") =
    artifact.canon_move_refusal(Rejected, Superseded)
  let assert Error("it is already exploratory") = artifact.canon_move_refusal(Exploratory, Exploratory)
  let assert True = artifact.can_move_canon(Rejected, Candidate)
  let assert False = artifact.can_move_canon(Exploratory, Exploratory)
}

pub fn only_the_author_approves_test() {
  let a = captured()
  let assert Error(_) = artifact.change_canon(agent(), a, Approved, "looks good", "e2")
  let assert Ok(#(b, evt)) = artifact.change_canon(author(), a, Approved, "keep", "e2")
  let assert Approved = b.canon
  let assert "CanonDecisionRecorded" = evt.event_type
}

/// FR-CAN-003: superseded is final unless the author restores it to approved.
pub fn only_the_author_restores_superseded_work_test() {
  let a = captured()
  let assert Ok(#(b, _)) = artifact.change_canon(author(), a, Approved, "keep", "e2")
  let assert Ok(#(c, _)) = artifact.change_canon(author(), b, Superseded, "newer version", "e3")
  let assert Error("cannot move canon status from superseded to candidate: superseded is final; it can only be restored to approved") =
    artifact.change_canon(author(), c, Candidate, "again", "e4")
  let assert Error("only the author can mark an artifact approved") =
    artifact.change_canon(agent(), c, Approved, "restore", "e4")
  let assert Ok(#(d, _)) = artifact.change_canon(author(), c, Approved, "the newer one did not work", "e4")
  let assert Approved = d.canon
}

/// FR-CAN-004: rejected material is kept and can be reconsidered.
pub fn rejected_work_can_be_reconsidered_test() {
  let a = captured()
  let assert Ok(#(b, _)) = artifact.change_canon(author(), a, Rejected, "not now", "e2")
  let assert Ok(#(c, _)) = artifact.change_canon(agent(), b, Exploratory, "worth another look", "e3")
  let assert Exploratory = c.canon
  let assert True = c.content == a.content
  let assert Ok(#(d, _)) = artifact.change_canon(author(), b, Candidate, "maybe after all", "e3")
  let assert Candidate = d.canon
}

pub fn add_tags_test() {
  let a = captured()
  let assert Error(_) = artifact.add_tags(author(), a, [Tag("place", "coast")], "e2")
  let assert Ok(#(b, _)) = artifact.add_tags(author(), a, [Tag("mood", "quiet")], "e2")
  let assert [_, _, Tag("mood", "quiet")] = b.tags
}

pub fn parse_tag_test() {
  let assert Ok(Tag("theme", "loss")) = artifact.parse_tag("theme:loss")
  let assert Error("a tag looks like facet:value, such as character:Vera; this one has no colon: loss") =
    artifact.parse_tag("loss")
}

pub fn remove_tags_test() {
  let a = captured()
  let assert Ok(#(b, evt)) =
    artifact.remove_tags(author(), a, [Tag("theme", "loss"), Tag("mood", "none")], "e3")
  let assert [Tag("place", "coast")] = b.tags
  let assert "ArtifactUntagged" = evt.event_type
  let assert Error("no change: the artifact has none of those tags") =
    artifact.remove_tags(author(), b, [Tag("theme", "loss")], "e4")
}

pub fn tag_counts_test() {
  let a = captured()
  let assert Ok(#(b, _)) = artifact.add_tags(author(), a, [Tag("character", "Vera")], "e2")
  let counts = artifact.tag_counts([a, b, b], "")
  let assert [
    #(Tag("character", "Vera"), 2),
    #(Tag("place", "coast"), 3),
    #(Tag("theme", "loss"), 3),
  ] = counts
  let assert [#(Tag("place", "coast"), 3)] = artifact.tag_counts([a, b, b], "place")
  let assert [] = artifact.tag_counts([], "")
}

pub fn canon_refusal_event_records_the_request_test() {
  let assert Ok(#(a, _)) =
    artifact.capture(
      event.Context(kinds.Author, "2026-12-11T07:00:00Z", "c"),
      "p1",
      1,
      artifact.NewArtifact(kinds.Idea, "T", "C", kinds.Unverified, kinds.NotApplicable, [], [], details.none()),
      "a1",
      "h",
      "e1",
    )
  let agent = event.Context(kinds.Agent("reader"), "2026-12-11T07:01:00Z", "c")
  let assert False = artifact.may_set_canon(agent, kinds.Approved)
  let evt = artifact.canon_refused(agent, a, kinds.Approved, "it is good", "e2")
  let assert "CanonChangeRefused" = evt.event_type
  let assert "a1" = evt.aggregate_id
  let assert kinds.Agent("reader") = evt.actor
}
