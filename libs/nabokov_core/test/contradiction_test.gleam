import gleam/list
import gleam/option.{None, Some}
import nabokov_core/contradiction.{AgainstEvidence, Opposite, TwoValues}
import nabokov_core/dates
import nabokov_core/entity
import nabokov_core/event.{Context}
import nabokov_core/kinds.{Author, Unverified}
import nabokov_core/relationship.{ArtifactEvidence, Evidence}
import nabokov_core/statement.{type Statement, Cited, Contradicts, Draft, DraftEntity, DraftValue, Supports}
import nabokov_core/world

fn ctx() {
  Context(Author, "2026-12-13T00:00:00Z", "corr")
}

fn make(id, kind, reality) {
  let assert Ok(#(e, _)) =
    entity.create(ctx(), "p1", 1, entity.Draft(kind, id, reality, [], "", None), id, "ev-" <> id)
  e
}

fn marek() {
  make("marek", entity.Character, entity.Fictional)
}

fn ilse() {
  make("ilse", entity.Character, entity.Fictional)
}

fn dinner() {
  make("dinner", entity.Event, entity.Fictional)
}

fn draft(subject, predicate, object) {
  Draft(
    subject: subject,
    predicate: predicate,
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

fn add(n: Int, d) -> Statement {
  let assert Ok(#(s, _)) = statement.create(ctx(), "p1", n, d, "s" <> statement_id(n), "e")
  s
}

fn statement_id(n: Int) -> String {
  case n {
    1 -> "1"
    2 -> "2"
    3 -> "3"
    4 -> "4"
    _ -> "x"
  }
}

fn date(text: String) {
  let assert Ok(d) = dates.parse(text)
  Some(d)
}

/// FR-STM-005: a seeded contradiction is listed.
pub fn opposite_statements_in_one_world_are_listed_test() {
  let a = add(1, draft(marek(), "is loyal to", DraftEntity(ilse())))
  let b = add(2, Draft(..draft(marek(), "is loyal to", DraftEntity(ilse())), negated: True))
  let assert [Opposite(x, y)] = contradiction.find([b, a])
  let assert 1 = x.number
  let assert 2 = y.number
  let assert "STM-000001 and STM-000002 say opposite things in the same world" =
    contradiction.describe(Opposite(x, y))
}

/// FR-STM-002: true in the fiction and false in a belief is not a conflict.
pub fn different_worlds_do_not_conflict_test() {
  let a = add(1, draft(marek(), "is loyal to", DraftEntity(ilse())))
  let belief =
    Draft(
      ..draft(marek(), "is loyal to", DraftEntity(ilse())),
      negated: True,
      world: world.BeliefOf(""),
      believer: Some(ilse()),
      basis: None,
      told_by: None,
    )
  let b = add(2, belief)
  let assert [] = contradiction.find([a, b])
}

pub fn periods_that_do_not_meet_do_not_conflict_test() {
  let a = add(1, Draft(..draft(marek(), "is loyal to", DraftEntity(ilse())), valid_to: date("1950")))
  let b =
    add(2, Draft(..draft(marek(), "is loyal to", DraftEntity(ilse())), negated: True, valid_from: date("1953")))
  let assert [] = contradiction.find([a, b])
  let c =
    add(3, Draft(..draft(marek(), "is loyal to", DraftEntity(ilse())), negated: True, valid_from: date("~1950")))
  let assert [Opposite(_, _)] = contradiction.find([a, b, c])
}

pub fn two_values_for_one_predicate_may_conflict_test() {
  let a = add(1, draft(dinner(), "took place in", DraftValue("1953")))
  let b = add(2, draft(dinner(), "took place in", DraftValue("1957")))
  let same = add(3, draft(dinner(), "took place in", DraftValue("1953")))
  let found = contradiction.find([a, b, same])
  let assert 2 = list.length(found)
  let assert [TwoValues(x, y), TwoValues(_, _)] = found
  let assert "STM-000001 and STM-000002 give two values for \"took place in\" in the same world; this may be a conflict" =
    contradiction.describe(TwoValues(x, y))
  let assert "two_values" = contradiction.kind_code(TwoValues(x, y))
}

pub fn contradicting_evidence_is_listed_test() {
  let e = Evidence(ArtifactEvidence, "art-1")
  let s =
    add(
      1,
      Draft(
        ..draft(dinner(), "took place in", DraftValue("1953")),
        evidence: [Cited(Contradicts, e), Cited(Supports, Evidence(ArtifactEvidence, "art-2"))],
      ),
    )
  let assert [AgainstEvidence(_, [found])] = contradiction.find([s])
  let assert True = found == e
  let assert "STM-000001 is contradicted by 1 piece of evidence" = contradiction.describe(AgainstEvidence(s, [e]))
}

pub fn superseded_statements_are_left_out_test() {
  let a = add(1, draft(marek(), "is loyal to", DraftEntity(ilse())))
  let b = add(2, Draft(..draft(marek(), "is loyal to", DraftEntity(ilse())), negated: True))
  let gone = statement.Statement(..b, superseded_by: Some("s3"))
  let assert [] = contradiction.find([a, gone])
}
