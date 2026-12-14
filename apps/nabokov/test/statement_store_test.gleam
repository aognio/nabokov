//// Statements (FR-STM-001, FR-STM-002, FR-STM-004), through the service,
//// on an in-memory database. Synthetic demo content only.

import gleam/option.{None}
import nabokov/service
import nabokov/store
import nabokov_core/artifact.{NewArtifact}
import nabokov_core/details
import nabokov_core/entity
import nabokov_core/kinds
import nabokov_core/statement
import nabokov_core/world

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

fn ask(subject, predicate, object) {
  service.StatementAsk(..service.empty_statement_ask(), subject: subject, predicate: predicate, object: object)
}

/// FR-STM-002: "true in the fiction but false in a character's beliefs is
/// stored twice, distinctly".
pub fn true_in_fiction_false_in_belief_test() {
  let #(db, project) = book()
  let ilse = character(db, project, "Ilse")
  let marek = character(db, project, "Marek")
  let ctx = service.context(kinds.Author)
  let assert Ok(a) =
    service.record_statement(db, project, ask(entity.alias(marek), "is loyal to", entity.alias(ilse)), ctx)
  let assert Ok(b) =
    service.record_statement(
      db,
      project,
      service.StatementAsk(
        ..ask(entity.alias(marek), "is loyal to", entity.alias(ilse)),
        negated: True,
        world: "belief:" <> entity.alias(ilse),
      ),
      ctx,
    )
  let assert True = a.id != b.id
  let assert Ok(fiction) =
    service.list_statements(db, project, service.StatementQuery("", "fictional", "", "", False, False))
  let assert [found] = fiction
  let assert False = found.negated
  let assert Ok([belief]) =
    service.list_statements(db, project, service.StatementQuery("", "belief:" <> entity.alias(ilse), "", "", False, False))
  let assert True = belief.negated
  let assert True = belief.world == world.BeliefOf(ilse.id)
  let assert statement.EntityObject(object) = belief.object
  let assert True = object == ilse.id
  let assert Ok(read) = service.find_statement(db, project, statement.alias(b))
  let assert True = read == b
}

/// FR-STM-004: statements are optional; a project with none works as before.
pub fn statements_are_optional_test() {
  let #(db, project) = book()
  let assert Ok(#(_, _)) =
    service.capture(
      db,
      project,
      NewArtifact(kinds.Idea, "Rain", "Rain on the window.", kinds.Unverified, kinds.NotApplicable, [], [], details.none()),
      service.context(kinds.Author),
    )
  let assert Ok([]) = service.list_statements(db, project, service.StatementQuery("", "", "", "", True, False))
}
