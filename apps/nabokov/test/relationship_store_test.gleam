//// Relationships between entities (FR-ENT-005, FR-ENT-006), through the
//// service, on an in-memory database. Synthetic demo content only.

import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/string
import glust_sqlite
import nabokov/service
import nabokov/store
import nabokov_core/artifact.{NewArtifact}
import nabokov_core/details
import nabokov_core/kinds
import nabokov_core/relationship
import nabokov_core/source

const spec_example = "subject: CHR-000042
predicate: knows
object: CHR-000081
world: fictional
valid_from: 2017
status: hypothetical
evidence:
  - SRC-000032
  - NOT-000184
"

fn book() {
  let assert Ok(db) = store.open(":memory:")
  let assert Ok(project) = service.create_project(db, "Book", service.context(kinds.Author))
  #(db, project)
}

fn character(db, project, name) {
  let assert Ok(e) =
    service.create_entity(
      db,
      project,
      service.EntityAsk("character", name, "fictional", [], "", None),
      service.context(kinds.Author),
    )
  e
}

fn person(db, project, name) {
  let assert Ok(e) =
    service.create_entity(db, project, service.EntityAsk("person", name, "real", [], "", None), service.context(kinds.Author))
  e
}

fn capture(db, project, kind, title) {
  let assert Ok(#(a, _)) =
    service.capture(
      db,
      project,
      NewArtifact(kind, title, title <> ".", kinds.Unverified, kinds.NotApplicable, [], [], details.none()),
      service.context(kinds.Author),
    )
  a
}

fn ask(subject, predicate, object) {
  service.RelationshipAsk(..service.empty_relationship_ask(), subject: subject, predicate: predicate, object: object)
}

/// FR-ENT-005: the spec's YAML example is stored and read back as written.
pub fn the_spec_example_round_trips_test() {
  let #(db, project) = book()
  let ctx = service.context(kinds.Author)
  list.each(list.range(1, 81), fn(n) { character(db, project, "Character " <> int.to_string(n)) })
  list.each(list.range(1, 32), fn(n) {
    let assert Ok(_) =
      service.register_source(db, project, source.Draft("Source " <> int.to_string(n), source.Book, "", "", "", ""), ctx)
  })
  list.each(list.range(1, 183), fn(n) { capture(db, project, kinds.Idea, "Idea " <> int.to_string(n)) })
  let note = capture(db, project, kinds.ResearchNote, "Who met whom")
  let assert 184 = note.number
  let assert Ok([r]) = service.import_relationships_yaml(db, project, spec_example, ctx)
  let assert "REL-000001" = relationship.alias(r)
  let assert kinds.Hypothetical = r.status
  let assert Ok(stored) = service.find_relationship(db, project, "REL-000001")
  let assert Ok(yaml) = service.relationship_yaml(db, project, stored)
  let assert True = yaml == spec_example
  let assert Ok(line) = service.relationship_line(db, project, stored)
  let assert "REL-000001  CHR-000042 Character 42 knows CHR-000081 Character 81  [fictional, hypothetical]  2017.." =
    line
  let _ = glust_sqlite.close(db)
  Nil
}

/// FR-ENT-006: one-way, time-bound, hypothetical, contested, superseded.
pub fn kinds_of_relationship_test() {
  let #(db, project) = book()
  let ctx = service.context(kinds.Author)
  let ilse = character(db, project, "Ilse")
  let marek = character(db, project, "Marek")
  let ada = person(db, project, "Ada Example")
  // "A admires B" without "B knows A".
  let assert Ok(admires) = service.record_relationship(db, project, ask("CHR-000001", "admires", "CHR-000002"), ctx)
  let assert relationship.OneWay = admires.direction
  let assert Ok(of_marek) = service.list_relationships(db, project, service.RelationshipQuery("CHR-000002", "", "", False, False))
  let assert [only] = of_marek
  let assert True = only.subject == ilse.id && only.object == marek.id
  // Time-bound, and found by time.
  let assert Ok(_) =
    service.record_relationship(
      db,
      project,
      service.RelationshipAsk(..ask("1", "works with", "2"), valid_from: "2016", valid_to: "2018-06"),
      ctx,
    )
  let assert Ok(in_2017) = service.list_relationships(db, project, service.RelationshipQuery("", "", "2017", False, False))
  let assert 2 = list.length(in_2017)
  let assert Ok(in_2019) = service.list_relationships(db, project, service.RelationshipQuery("", "", "2019", False, False))
  let assert ["admires"] = list.map(in_2019, fn(r) { r.predicate })
  // A belief that the fiction contradicts: two worlds, two relationships.
  let assert Ok(belief) =
    service.record_relationship(
      db,
      project,
      service.RelationshipAsk(..ask("CHR-000002", "is trustworthy to", "CHR-000001"), world: "belief:CHR-000001"),
      ctx,
    )
  let assert Ok(yaml) = service.relationship_yaml(db, project, belief)
  let assert True = string.contains(yaml, "world: belief:CHR-000001\n")
  let assert Ok(beliefs) =
    service.list_relationships(db, project, service.RelationshipQuery("", "belief:CHR-000001", "", False, False))
  let assert 1 = list.length(beliefs)
  // Contested, then superseded; the old one stays readable.
  let assert Ok(contested) =
    service.change_relationship(
      db,
      project,
      "REL-000001",
      service.RelationshipChange("contested", None, "", False, "", False, "40", False, "", [], []),
      ctx,
    )
  let assert 2 = contested.revision
  let assert Some(40) = contested.confidence
  let assert Ok(replacement) =
    service.record_relationship(
      db,
      project,
      service.RelationshipAsk(..ask("1", "envies", "2"), supersedes: "REL-000001"),
      ctx,
    )
  let assert Ok(old) = service.find_relationship(db, project, "1")
  let assert True = old.superseded_by == Some(replacement.id)
  let assert Ok(current) = service.list_relationships(db, project, service.RelationshipQuery("1", "", "", False, False))
  let assert False = list.any(current, fn(r) { r.id == old.id })
  let assert Ok(all) = service.list_relationships(db, project, service.RelationshipQuery("1", "", "", True, False))
  let assert True = list.any(all, fn(r) { r.id == old.id })
  // A real-world relationship needs real entities.
  let assert Error(service.Usage(_)) =
    service.record_relationship(db, project, service.RelationshipAsk(..ask("1", "met", "PER-000003"), world: "real"), ctx)
  let assert True = ada.number == 3
  let _ = glust_sqlite.close(db)
  Nil
}

/// Bad files are refused whole: nothing is saved.
pub fn a_bad_file_saves_nothing_test() {
  let #(db, project) = book()
  let ctx = service.context(kinds.Author)
  let _ = character(db, project, "Ilse")
  let _ = character(db, project, "Marek")
  let two = "subject: 1\npredicate: knows\nobject: 2\n---\nsubject: 1\npredicate: knows\nobject: 9\n"
  let assert Error(service.Refused(_)) = service.import_relationships_yaml(db, project, two, ctx)
  let assert Error(service.Usage("unknown key mood (known: subject, predicate, object, direction, world, valid_from, valid_to, status, evidence, confidence, context, supersedes)")) =
    service.import_relationships_yaml(db, project, "subject: 1\nmood: grey\n", ctx)
  let assert Error(service.Usage(_)) = service.import_relationships_yaml(db, project, "subject:\n  - 1\n  - 2\n", ctx)
  let assert Ok([]) = service.list_relationships(db, project, service.RelationshipQuery("", "", "", True, False))
  let _ = glust_sqlite.close(db)
  Nil
}
