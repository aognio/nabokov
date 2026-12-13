import gleam/option.{None, Some}
import nabokov_core/dates
import nabokov_core/entity
import nabokov_core/event.{Context}
import nabokov_core/kinds.{Author, Contested, Supported, Unverified}
import nabokov_core/relationship.{ArtifactEvidence, Evidence, SourceEvidence}
import nabokov_core/statement.{
  AddEvidence, Cited, Contradicts, Draft, DraftEntity, DraftValue, EntityObject, RemoveEvidence, SetStatus, Supports,
  Value,
}
import nabokov_core/world

fn ctx() {
  Context(Author, "2026-12-13T00:00:00Z", "corr")
}

fn make(id, kind, reality) {
  let assert Ok(#(e, _)) =
    entity.create(ctx(), "p1", 1, entity.Draft(kind, id, reality, [], "", None), id, "ev-" <> id)
  e
}

fn ilse() {
  make("ilse", entity.Character, entity.Fictional)
}

fn marek() {
  make("marek", entity.Character, entity.Fictional)
}

fn dinner() {
  make("dinner", entity.Event, entity.Real)
}

fn draft(subject, object) {
  Draft(
    subject: subject,
    predicate: "is loyal to",
    object: object,
    negated: False,
    world: world.Fiction,
    believer: None,
    basis: None,
    told_by: None,
    context: "",
    valid_from: None,
    valid_to: None,
    status: Unverified,
    evidence: [],
    confidence: None,
  )
}

pub fn value_or_entity_object_test() {
  let assert Ok(#(s, evt)) = statement.create(ctx(), "p1", 1, draft(marek(), DraftEntity(ilse())), "s1", "e1")
  let assert "STM-000001" = statement.alias(s)
  let assert "is_loyal_to" = s.predicate
  let assert EntityObject("ilse") = s.object
  let assert "StatementAsserted" = evt.event_type
  let d = Draft(..draft(dinner(), DraftValue("  a private   room ")), predicate: "took place in", world: world.RealWorld)
  let assert Ok(#(v, _)) = statement.create(ctx(), "p1", 2, d, "s2", "e2")
  let assert Value("a private room") = v.object
  let assert Error("a statement needs an object entity or a value") =
    statement.create(ctx(), "p1", 3, draft(marek(), DraftValue("  ")), "s3", "e3")
}

/// FR-STM-002: true in the fiction, false in Ilse's beliefs: two
/// distinct statements.
pub fn true_in_fiction_false_in_a_belief_test() {
  let assert Ok(#(a, _)) = statement.create(ctx(), "p1", 1, draft(marek(), DraftEntity(ilse())), "s1", "e1")
  let belief =
    Draft(..draft(marek(), DraftEntity(ilse())), negated: True, world: world.BeliefOf(""), believer: Some(ilse()))
  let assert Ok(#(b, _)) = statement.create(ctx(), "p1", 2, belief, "s2", "e2")
  let assert False = a.negated
  let assert True = b.negated
  let assert "fictional" = world.code(a.world)
  let assert "belief:ilse" = world.code(b.world)
}

pub fn real_world_and_believers_are_checked_test() {
  let real = Draft(..draft(marek(), DraftValue("x")), world: world.RealWorld)
  let assert Error("a real-world statement is about real entities; use --world fictional for a fictional one") =
    statement.create(ctx(), "p1", 1, real, "s1", "e1")
  let bad = Draft(..draft(marek(), DraftValue("x")), world: world.BeliefOf(""), believer: Some(dinner()))
  let assert Error("only a character or a person holds beliefs: EVT-000001") =
    statement.create(ctx(), "p1", 1, bad, "s1", "e1")
  let assert Ok(from) = dates.parse("2019")
  let assert Ok(to) = dates.parse("2018")
  let late = Draft(..draft(marek(), DraftValue("x")), valid_from: Some(from), valid_to: Some(to))
  let assert Error("the statement ends (2018) before it starts (2019)") =
    statement.create(ctx(), "p1", 1, late, "s1", "e1")
}

pub fn evidence_supports_and_contradicts_test() {
  let d =
    Draft(..draft(marek(), DraftEntity(ilse())), evidence: [
      Cited(Supports, Evidence(SourceEvidence, "src1")),
      Cited(Contradicts, Evidence(ArtifactEvidence, "a9")),
    ])
  let assert Ok(#(s, _)) = statement.create(ctx(), "p1", 1, d, "s1", "e1")
  let assert [Evidence(SourceEvidence, "src1")] = statement.supporting(s)
  let assert [Evidence(ArtifactEvidence, "a9")] = statement.contradicting(s)
  let twice = Draft(..d, evidence: [Cited(Supports, Evidence(SourceEvidence, "src1")), Cited(Contradicts, Evidence(SourceEvidence, "src1"))])
  let assert Error("the same evidence is given twice") = statement.create(ctx(), "p1", 1, twice, "s1", "e1")
  let assert Ok(#(c, evt)) =
    statement.change(ctx(), s, [SetStatus(Contested), AddEvidence(Cited(Contradicts, Evidence(ArtifactEvidence, "a10")))], "e2")
  let assert 2 = c.revision
  let assert "StatementChanged" = evt.event_type
  let assert 2 = list_length(statement.contradicting(c))
  let assert Ok(#(r, _)) = statement.change(ctx(), c, [RemoveEvidence(Evidence(ArtifactEvidence, "a9"))], "e3")
  let assert [Evidence(ArtifactEvidence, "a10")] = statement.contradicting(r)
  let assert Error("nothing to change: STM-000001 already says this") =
    statement.change(ctx(), r, [SetStatus(Contested)], "e4")
}

pub fn supersede_test() {
  let assert Ok(#(old, _)) = statement.create(ctx(), "p1", 1, draft(marek(), DraftEntity(ilse())), "s1", "e1")
  let assert Ok(#(new, _)) =
    statement.create(ctx(), "p1", 2, Draft(..draft(marek(), DraftEntity(ilse())), status: Supported), "s2", "e2")
  let assert Ok(#(done, evt)) = statement.supersede(ctx(), old, new, "e3")
  let assert Some("s2") = done.superseded_by
  let assert "StatementSuperseded" = evt.event_type
  let assert Error("STM-000001 is superseded; change the statement that replaced it") =
    statement.change(ctx(), done, [SetStatus(Contested)], "e4")
  let assert Error("a statement cannot supersede itself") = statement.supersede(ctx(), new, new, "e5")
}

pub fn references_test() {
  let assert Ok(_) = statement.parse_reference("stm-000007")
  let assert Ok(_) = statement.parse_reference("7")
  let assert Error("not a statement reference: REL-1 (use STM-000001, a number or an id)") =
    statement.parse_reference("REL-1")
}

fn list_length(items: List(a)) -> Int {
  case items {
    [] -> 0
    [_, ..rest] -> 1 + list_length(rest)
  }
}

// ANNE-P017: only the author marks a statement author_confirmed.
pub fn only_the_author_confirms_test() {
  let agent = Context(kinds.Agent("researcher"), "2026-12-13T00:00:00Z", "corr")
  let confirmed = Draft(..draft(marek(), DraftEntity(ilse())), status: kinds.AuthorConfirmed)
  let assert Error("only the author can mark something author_confirmed") =
    statement.create(agent, "p1", 1, confirmed, "s1", "e1")
  let assert Ok(#(s, _)) = statement.create(agent, "p1", 1, draft(marek(), DraftEntity(ilse())), "s1", "e1")
  let assert Error(_) = statement.change(agent, s, [statement.SetStatus(kinds.AuthorConfirmed)], "e2")
  let assert Ok(_) = statement.change(ctx(), s, [statement.SetStatus(kinds.AuthorConfirmed)], "e2")
}
