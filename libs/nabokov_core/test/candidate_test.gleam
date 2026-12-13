//// Extraction into candidates (FR-AI-005), with the mock provider: the
//// reply is read as untrusted data, and the author reviews what is kept.

import gleam/string
import nabokov_core/candidate.{Discarded, Found, Kept, Pending}
import nabokov_core/event.{Context}
import nabokov_core/json.{JArray, JInt, JObject, JString}
import nabokov_core/kinds.{Agent, Author, Idea, SceneDraft}
import nabokov_core/mock.{Rule, Say}
import nabokov_core/provider.{Data, Structured, User}

fn messages() {
  [
    #(1, "m1", "Hello! Shall we talk about the book?"),
    #(2, "m2", "Yes. What if the keeper answers letters that were never sent? The lamp is lit every night."),
    #(3, "m3", "The lamp is lit every night, even after the keeper dies."),
  ]
}

fn item(kind: String, title: String, message: Int, quote: String) {
  JObject([
    #("kind", JString(kind)),
    #("title", JString(title)),
    #("message", JInt(message)),
    #("quote", JString(quote)),
  ])
}

fn ctx(actor) {
  Context(actor, "2026-12-13T00:00:00Z", "corr")
}

pub fn the_request_shows_numbered_messages_and_asks_for_data_test() {
  let r = candidate.request("mock-small", "SRC-000002", "Storm", messages(), "only ideas", 3000)
  let assert Structured(_) = r.output
  let assert [_, user] = r.messages
  let assert User = user.role
  let assert True = string.contains(user.text, "Conversation SRC-000002: Storm")
  let assert True = string.contains(user.text, "[2]\nYes. What if")
  let assert True = string.contains(user.text, "The author asks: only ideas")
}

/// FR-AI-005: mock extraction produces candidates that wait for review.
pub fn mock_extraction_gives_checked_candidates_test() {
  let reply =
    JObject([
      #(
        "candidates",
        JArray([
          item("idea", "Unsent letters", 2, "What if the keeper answers letters that were never sent?"),
          item("scene_draft", "The lamp after death", 3, "The lamp is lit every night, even after the keeper dies."),
          item("idea", "Made up", 2, "The keeper is a ghost."),
          item("idea", "Twice", 0, "lamp"),
          item("novel", "Wrong kind", 1, "Hello!"),
          item("idea", "", 1, "Hello!"),
          item("idea", "Unsent letters again", 2, "What if the keeper answers letters that were never sent?"),
        ]),
      ),
    ])
  let rules = [Rule("Conversation SRC-000002", Say(Data(reply)))]
  let request = candidate.request("mock-small", "SRC-000002", "Storm", messages(), "", 3000)
  let assert Ok(answer) =
    provider.call(mock.provider(), fn(r) { mock.complete(rules, r) }, request, fn() { False })
  let assert Data(data) = answer.content
  let #(found, dropped) = candidate.read_reply(data, "SRC-000002", messages())
  let assert [first, second] = found
  let assert Found(2, "m2", 5, 61, _, Idea, "Unsent letters", "") = first
  let assert Found(3, "m3", 0, _, _, SceneDraft, _, _) = second
  let assert [
    "candidate 3: the quote is not in message 2; it must match the text exactly",
    "candidate 4: SRC-000002 has 3 messages; there is no message 0",
    "candidate 5: " <> _,
    "candidate 6: no title",
  ] = dropped
}

pub fn a_reply_without_candidates_gives_none_test() {
  let assert #([], ["the reply has no list of candidates"]) =
    candidate.read_reply(JObject([]), "SRC-000002", messages())
  // The mock's plainest value for the schema is an empty list.
  let request = candidate.request("mock-small", "SRC-000002", "Storm", messages(), "", 3000)
  let assert Ok(answer) = provider.call(mock.provider(), fn(r) { mock.complete([], r) }, request, fn() { False })
  let assert Data(data) = answer.content
  let assert #([], []) = candidate.read_reply(data, "SRC-000002", messages())
}

pub fn only_the_author_reviews_and_only_once_test() {
  let found = Found(2, "m2", 5, 61, "What if…", Idea, "Unsent letters", "")
  let #(c, evt) =
    candidate.extract(ctx(Agent("helper")), "p1", 1, "r1", "mock/mock-small", "s1", "SRC-000002", found, "c1", "e1")
  let assert "CandidateExtracted" = evt.event_type
  let assert True = evt.payload == candidate.snapshot(c)
  let assert "CND-000001" = candidate.alias(c)
  let assert Pending = c.status
  let assert "agent:helper" = c.created_by
  let assert Error("only the author keeps or discards a candidate") = candidate.keep(ctx(Agent("helper")), c, "a1", "e2")
  let assert Ok(#(kept, evt)) = candidate.keep(ctx(Author), c, "a1", "e2")
  let assert "CandidateKept" = evt.event_type
  let assert Kept = kept.status
  let assert "a1" = kept.artifact_id
  let assert 2 = kept.revision
  let assert Error("CND-000001 is already kept") = candidate.discard(ctx(Author), kept, "no", "e3")
  let assert Error("discarding a candidate needs a reason") = candidate.discard(ctx(Author), c, "  ", "e3")
  let assert Ok(#(gone, _)) = candidate.discard(ctx(Author), c, "  not  mine ", "e3")
  let assert Discarded = gone.status
  let assert "not mine" = gone.decision
}

pub fn references_and_statuses_test() {
  let assert Ok(_) = candidate.parse_reference("cnd-000004")
  let assert Error(_) = candidate.parse_reference("PRP-1")
  let assert Ok(Pending) = candidate.parse_status("Pending")
  let assert Error(_) = candidate.parse_status("maybe")
}
