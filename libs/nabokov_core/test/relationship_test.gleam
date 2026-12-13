import gleam/option.{None, Some}
import nabokov_core/dates
import nabokov_core/entity
import nabokov_core/event.{Context}
import nabokov_core/ids
import nabokov_core/kinds.{Author, Contested, Hypothetical, Unverified}
import nabokov_core/relationship.{
  AddEvidence, ArtifactEvidence, Draft, Evidence, Mutual, OneWay, RemoveEvidence, SetStatus, SetValidTo,
  SourceEvidence,
}
import nabokov_core/world

fn ctx() {
  Context(Author, "2026-12-13T00:00:00Z", "corr")
}

fn person(id, kind, reality) {
  let assert Ok(#(e, _)) =
    entity.create(ctx(), "p1", 1, entity.Draft(kind, id, reality, [], "", None), id, "ev-" <> id)
  e
}

fn ilse() {
  person("ilse", entity.Character, entity.Fictional)
}

fn marek() {
  person("marek", entity.Character, entity.Fictional)
}

fn draft(subject, object) {
  Draft(
    subject: subject,
    predicate: "Knows",
    object: object,
    direction: OneWay,
    context: "",
    valid_from: None,
    valid_to: None,
    world: world.Fiction,
    believer: None,
    status: Unverified,
    evidence: [],
    confidence: None,
  )
}

fn date(text) {
  let assert Ok(d) = dates.parse(text)
  d
}

pub fn the_spec_example_test() {
  let d =
    Draft(
      ..draft(ilse(), marek()),
      valid_from: Some(date("2017")),
      status: Hypothetical,
      evidence: [Evidence(SourceEvidence, "s32"), Evidence(ArtifactEvidence, "a184")],
    )
  let assert Ok(#(r, evt)) = relationship.create(ctx(), "p1", 1, d, "r1", "e1")
  let assert "REL-000001" = relationship.alias(r)
  let assert "knows" = r.predicate
  let assert "RelationshipRecorded" = evt.event_type
  let assert 1 = r.revision
  let assert True = relationship.holds_at(r, date("2018"))
  let assert False = relationship.holds_at(r, date("2016"))
  let assert True = relationship.holds_at(r, date("2016..2017"))
}

pub fn one_way_is_allowed_and_mutual_with_itself_is_not_test() {
  let assert Ok(#(r, _)) =
    relationship.create(ctx(), "p1", 2, Draft(..draft(ilse(), marek()), predicate: "admires"), "r2", "e2")
  let assert OneWay = r.direction
  let assert Ok(_) = relationship.create(ctx(), "p1", 3, Draft(..draft(ilse(), ilse()), predicate: "doubts"), "r3", "e3")
  let assert Error("an entity cannot have a mutual relationship with itself") =
    relationship.create(ctx(), "p1", 3, Draft(..draft(ilse(), ilse()), direction: Mutual), "r3", "e3")
}

pub fn worlds_are_checked_test() {
  let real_a = person("ada", entity.Person, entity.Real)
  let real_b = person("bo", entity.Person, entity.Real)
  let assert Ok(_) = relationship.create(ctx(), "p1", 1, Draft(..draft(real_a, real_b), world: world.RealWorld), "r", "e")
  let assert Error(_) = relationship.create(ctx(), "p1", 1, Draft(..draft(real_a, marek()), world: world.RealWorld), "r", "e")
  let belief = Draft(..draft(marek(), real_a), world: world.BeliefOf("ignored"), believer: Some(ilse()))
  let assert Ok(#(r, _)) = relationship.create(ctx(), "p1", 1, belief, "r", "e")
  let assert "belief:ilse" = world.code(r.world)
  let place = person("harbour", entity.Location, entity.Fictional)
  let assert Error("only a character or a person holds beliefs: LOC-000001") =
    relationship.create(ctx(), "p1", 1, Draft(..belief, believer: Some(place)), "r", "e")
  let assert Error(_) = relationship.create(ctx(), "p1", 1, Draft(..belief, believer: None), "r", "e")
}

pub fn bad_drafts_are_refused_test() {
  let d = draft(ilse(), marek())
  let assert Error(_) = relationship.create(ctx(), "p1", 1, Draft(..d, predicate: "  "), "r", "e")
  let assert Error(_) = relationship.create(ctx(), "p1", 1, Draft(..d, predicate: "a:b"), "r", "e")
  let assert Error(_) =
    relationship.create(ctx(), "p1", 1, Draft(..d, valid_from: Some(date("2019")), valid_to: Some(date("2018"))), "r", "e")
  let assert Ok(_) =
    relationship.create(ctx(), "p1", 1, Draft(..d, valid_from: Some(date("2018-05")), valid_to: Some(date("2018"))), "r", "e")
  let assert Error(_) = relationship.create(ctx(), "p1", 1, Draft(..d, confidence: Some(101)), "r", "e")
  let assert Error(_) =
    relationship.create(ctx(), "p1", 1, Draft(..d, evidence: [Evidence(SourceEvidence, "s"), Evidence(SourceEvidence, "s")]), "r", "e")
  let assert Error("both entities must be in this project") = relationship.create(ctx(), "p2", 1, d, "r", "e")
  let assert Ok("works_for") = relationship.fold_predicate(" Works  for ")
}

pub fn changes_make_revisions_test() {
  let assert Ok(#(r, _)) = relationship.create(ctx(), "p1", 1, draft(ilse(), marek()), "r1", "e1")
  let assert Ok(#(r, evt)) =
    relationship.change(ctx(), r, [SetStatus(Contested), AddEvidence(Evidence(SourceEvidence, "s1"))], "e2")
  let assert 2 = r.revision
  let assert "RelationshipChanged" = evt.event_type
  let assert Error("nothing to change: REL-000001 already says this") =
    relationship.change(ctx(), r, [SetStatus(Contested)], "e3")
  let assert Error(_) = relationship.change(ctx(), r, [AddEvidence(Evidence(SourceEvidence, "s1"))], "e3")
  let assert Error(_) = relationship.change(ctx(), r, [RemoveEvidence(Evidence(SourceEvidence, "s9"))], "e3")
  let assert Ok(#(r, _)) = relationship.change(ctx(), r, [RemoveEvidence(Evidence(SourceEvidence, "s1"))], "e3")
  let assert [] = r.evidence
  let assert Error(_) =
    relationship.change(ctx(), relationship.Relationship(..r, valid_from: Some(date("2020"))), [SetValidTo(Some(date("2019")))], "e4")
}

pub fn supersession_keeps_the_old_one_test() {
  let assert Ok(#(old, _)) = relationship.create(ctx(), "p1", 1, draft(ilse(), marek()), "r1", "e1")
  let assert Ok(#(new, _)) =
    relationship.create(ctx(), "p1", 2, Draft(..draft(ilse(), marek()), predicate: "distrusts"), "r2", "e2")
  let assert Ok(#(done, evt)) = relationship.supersede(ctx(), old, new, "e3")
  let assert Some("r2") = done.superseded_by
  let assert "RelationshipSuperseded" = evt.event_type
  let assert Error(_) = relationship.supersede(ctx(), done, new, "e4")
  let assert Error(_) = relationship.supersede(ctx(), new, new, "e4")
  let assert Error(_) = relationship.change(ctx(), done, [SetStatus(Contested)], "e5")
}

pub fn references_and_worlds_parse_test() {
  let assert Ok(ids.ByNumber(7)) = relationship.parse_reference("rel-000007")
  let assert Ok(ids.ByNumber(7)) = relationship.parse_reference("7")
  let assert Error(_) = relationship.parse_reference("0")
  let assert Error(_) = relationship.parse_reference("CHR-000007")
  let assert Ok(world.Plain(world.Fiction)) = world.parse("Fictional")
  let assert Ok(world.BeliefOfReference("CHR-000042")) = world.parse("belief:CHR-000042")
  let assert Ok(world.Plain(world.Possible("if-marek-stays"))) = world.parse("possible:if marek stays")
  let assert Error(_) = world.parse("possible:")
  let assert Error(_) = world.parse("belief:")
  let assert Error(_) = world.parse("dream")
  let assert Ok(world.BeliefOf("x")) = world.from_code("belief:x")
}

// ANNE-P017: an agent may not present a relationship as confirmed by the
// author, when recording it or when changing its status.
pub fn only_the_author_confirms_test() {
  let agent = Context(kinds.Agent("researcher"), "2026-12-13T00:00:00Z", "corr")
  let confirmed = Draft(..draft(ilse(), marek()), status: kinds.AuthorConfirmed)
  let assert Error("only the author can mark something author_confirmed") =
    relationship.create(agent, "p1", 1, confirmed, "r1", "e1")
  let assert Ok(_) = relationship.create(ctx(), "p1", 1, confirmed, "r1", "e1")
  let assert Ok(#(r, _)) = relationship.create(agent, "p1", 1, draft(ilse(), marek()), "r1", "e1")
  let assert Error(_) = relationship.change(agent, r, [SetStatus(kinds.AuthorConfirmed)], "e2")
  let assert Ok(_) = relationship.change(agent, r, [SetStatus(Contested)], "e2")
  let assert Ok(_) = relationship.change(ctx(), r, [SetStatus(kinds.AuthorConfirmed)], "e2")
}
