//// Character knowledge and beliefs (N12.2, FR-STM-002, spec §15.3):
//// belief against truth.

import gleam/int
import gleam/list
import gleam/option.{None, Some}
import nabokov_core/entity
import nabokov_core/event.{Context}
import nabokov_core/kinds.{Author, Unverified}
import nabokov_core/knowledge
import nabokov_core/statement.{Draft, DraftEntity, DraftValue}
import nabokov_core/world

fn ctx() {
  Context(Author, "2026-12-13T00:00:00Z", "corr")
}

fn make(id, kind) {
  let assert Ok(#(e, _)) =
    entity.create(ctx(), "p1", 1, entity.Draft(kind, id, entity.Fictional, [], "", None), id, "ev-" <> id)
  e
}

fn ilse() {
  make("ilse", entity.Character)
}

fn marek() {
  make("marek", entity.Character)
}

fn vera() {
  make("vera", entity.Character)
}

fn letter() {
  make("letter", entity.Object)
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

fn in_ilses_mind(d: statement.Draft, basis) {
  Draft(..d, world: world.BeliefOf(""), believer: Some(ilse()), basis: basis)
}

fn add(n: Int, d: statement.Draft) {
  let id = "s" <> int.to_string(n)
  let assert Ok(#(s, _)) = statement.create(ctx(), "p1", n, d, id, "e" <> id)
  s
}

/// Truth: Marek is loyal to Ilse, Vera wrote the letter, the dinner year is
/// 1949, Marek is Vera's brother. Ilse: believes Marek is NOT loyal
/// (mistaken), was told by Vera that Vera wrote the letter (knows),
/// suspects the year is 1951 (mistaken), believes Marek loves Vera (the
/// fiction does not say), and could find out that Marek is Vera's brother.
pub fn belief_against_truth_test() {
  let t1 = add(1, draft(marek(), "is loyal to", DraftEntity(ilse())))
  let t2 = add(2, draft(vera(), "wrote", DraftEntity(letter())))
  let t3 = add(3, draft(letter(), "year", DraftValue("1949")))
  let t4 = add(4, draft(marek(), "brother of", DraftEntity(vera())))
  let b1 = add(5, in_ilses_mind(Draft(..draft(marek(), "is loyal to", DraftEntity(ilse())), negated: True), None))
  let told = Draft(..in_ilses_mind(draft(vera(), "wrote", DraftEntity(letter())), Some(statement.Told)), told_by: Some(vera()))
  let b2 = add(6, told)
  let b3 = add(7, in_ilses_mind(draft(letter(), "year", DraftValue("1951")), Some(statement.Suspects)))
  let b4 = add(8, in_ilses_mind(draft(marek(), "loves", DraftEntity(vera())), None))
  let b5 = add(9, in_ilses_mind(draft(marek(), "brother of", DraftEntity(vera())), Some(statement.CouldDiscover)))
  let assert Some("vera") = b2.told_by
  let all = [t1, t2, t3, t4, b1, b2, b3, b4, b5]
  let findings = knowledge.compare(world.BeliefOf("ilse"), all)
  let assert ["knows", "mistaken", "mistaken", "unconfirmed", "within_reach"] =
    list.map(findings, knowledge.kind_code)
  let assert [
    knowledge.Agrees(_, k),
    knowledge.Mistaken(m1, w1),
    knowledge.Mistaken(_, w2),
    knowledge.Unconfirmed(u),
    knowledge.WithinReach(r, Some(rt)),
  ] = findings
  let assert True = k.id == t2.id && m1.id == b1.id && w1.id == t1.id && w2.id == t3.id
  let assert True = u.id == b4.id && r.id == b5.id && rt.id == t4.id
  let assert "Ilse is mistaken in STM-000005: the fiction says otherwise (STM-000001)" =
    knowledge.describe(knowledge.Mistaken(b1, t1), "Ilse")
  // Without the belief statements, Ilse knows none of the four truths;
  // the one she could discover is not also listed as unknown.
  let assert ["unaware", "unaware", "unaware", "unaware"] =
    list.map(knowledge.compare(world.BeliefOf("ilse"), [t1, t2, t3, t4]), knowledge.kind_code)
  let assert ["within_reach", "unaware", "unaware", "unaware"] =
    list.map(knowledge.compare(world.BeliefOf("ilse"), [t1, t2, t3, t4, b5]), knowledge.kind_code)
  // The reader, so far, knows only the letter's writer, rightly suspected.
  let r1 = add(8, Draft(..draft(vera(), "wrote", DraftEntity(letter())), world: world.ReaderKnowledge, basis: Some(statement.Suspects)))
  let assert ["suspects_rightly", "unaware", "unaware", "unaware"] =
    list.map(knowledge.compare(world.ReaderKnowledge, [t1, t2, t3, t4, r1]), knowledge.kind_code)
  let assert Error(_) = knowledge.may_compare(world.Fiction)
  let assert Ok(Nil) = knowledge.may_compare(world.ReaderKnowledge)
}

pub fn basis_is_checked_test() {
  let fiction = Draft(..draft(vera(), "wrote", DraftEntity(letter())), basis: Some(statement.Told))
  let assert Error(_) = statement.create(ctx(), "p1", 1, fiction, "s1", "e1")
  let self_told = Draft(..in_ilses_mind(draft(vera(), "wrote", DraftEntity(letter())), Some(statement.Told)), told_by: Some(ilse()))
  let assert Error("someone does not tell themselves: CHR-000001") = statement.create(ctx(), "p1", 1, self_told, "s1", "e1")
  let not_told = Draft(..in_ilses_mind(draft(vera(), "wrote", DraftEntity(letter())), Some(statement.Witnessed)), told_by: Some(vera()))
  let assert Error(_) = statement.create(ctx(), "p1", 1, not_told, "s1", "e1")
  let by_object = Draft(..in_ilses_mind(draft(vera(), "wrote", DraftEntity(letter())), Some(statement.Told)), told_by: Some(letter()))
  let assert Error(_) = statement.create(ctx(), "p1", 1, by_object, "s1", "e1")
  let assert Ok(statement.CouldDiscover) = statement.parse_basis("could-discover")
  let assert Error(_) = statement.parse_basis("guessed")
}
