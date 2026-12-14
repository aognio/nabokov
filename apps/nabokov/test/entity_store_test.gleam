//// Entities in the database (FR-ENT-001 to FR-ENT-004), through the
//// service, on an in-memory database.

import gleam/list
import gleam/option.{None, Some}
import gleam/string
import glust_sqlite
import nabokov/service
import nabokov/store
import nabokov_core/artifact.{NewArtifact}
import nabokov_core/details
import nabokov_core/entity
import nabokov_core/kinds

fn book() {
  let assert Ok(db) = store.open(":memory:")
  let assert Ok(project) = service.create_project(db, "Book", service.context(kinds.Author))
  #(db, project)
}

fn capture(db, project, title: String, tags: List(String)) {
  let tags = list.map(tags, fn(code) {
    let assert Ok(t) = artifact.parse_tag(code)
    t
  })
  let assert Ok(#(a, _)) =
    service.capture(
      db,
      project,
      NewArtifact(kinds.Idea, title, title <> ".", kinds.Unverified, kinds.NotApplicable, tags, [], details.none()),
      service.context(kinds.Author),
    )
  a
}

/// FR-ENT-004: promotion attaches every tagged artifact, and the tags stay.
pub fn promotion_keeps_every_tagged_artifact_test() {
  let #(db, project) = book()
  let ctx = service.context(kinds.Author)
  let a = capture(db, project, "Station", ["character:Ilse"])
  let _ = capture(db, project, "Other", ["character:Bruno"])
  let c = capture(db, project, "Leaving", ["character:Ilse", "place:Casa-Alvor"])
  let assert Ok(#(e, 2)) = service.promote_tag(db, project, "character:Ilse", service.NewEntity(None, None), ctx)
  let assert entity.Character = e.kind
  let assert entity.Fictional = e.reality
  let assert "CHR-000001" = entity.alias(e)
  let assert Ok(mentions) = service.mentions_of(db, project, e)
  let assert [#(first, "tag:character:Ilse"), #(second, _)] = mentions
  let assert True = first.id == a.id && second.id == c.id
  let assert Ok(still) = store.with_tag(db, project.id, "character:Ilse")
  let assert 2 = list.length(still)
  // A second promotion of the same name is refused and points to --into.
  let assert Error(service.Refused(message)) =
    service.promote_tag(db, project, "character:Ilse", service.NewEntity(None, None), ctx)
  let assert True = string.contains(message, "--into CHR-000001")
  // Another tag can be attached to the same entity.
  let assert Ok(#(_, 1)) = service.promote_tag(db, project, "character:Bruno", service.IntoEntity("1"), ctx)
  let _ = glust_sqlite.close(db)
  Nil
}

/// A place facet gives a location; its reality must be said, and the tag
/// value stays as an alias when the name reads differently.
pub fn promoting_a_place_needs_its_reality_test() {
  let #(db, project) = book()
  let ctx = service.context(kinds.Author)
  let _ = capture(db, project, "Leaving", ["place:Casa-Alvor", "mood:grey"])
  let assert Error(service.Usage(_)) =
    service.promote_tag(db, project, "place:Casa-Alvor", service.NewEntity(None, None), ctx)
  let assert Error(service.Refused(_)) =
    service.promote_tag(db, project, "place:Nowhere", service.NewEntity(None, Some("fictional")), ctx)
  let assert Error(service.Usage(_)) =
    service.promote_tag(db, project, "mood:grey", service.NewEntity(None, Some("fictional")), ctx)
  let assert Ok(#(e, 1)) =
    service.promote_tag(db, project, "place:Casa-Alvor", service.NewEntity(None, Some("fictional")), ctx)
  let assert "Casa Alvor" = e.name
  let assert [entity.Name(entity.Alias, "Casa-Alvor")] = e.names
  // The refused attempts used no number.
  let assert "LOC-000001" = entity.alias(e)
  let _ = glust_sqlite.close(db)
  Nil
}

/// FR-ENT-002 and FR-ENT-003: a fictional entity is linked to the real
/// one it is based on; other names are found by search.
pub fn real_and_fictional_stay_apart_and_names_are_searchable_test() {
  let #(db, project) = book()
  let ctx = service.context(kinds.Author)
  let real =
    service.EntityAsk(
      kind: "person",
      name: "Ilse Weber",
      reality: "real",
      names: [entity.Name(entity.HistoricalName, "Ilse Kaufmann"), entity.Name(entity.ExternalId, "Q12_3%")],
      notes: "",
      based_on: None,
    )
  let assert Ok(person) = service.create_entity(db, project, real, ctx)
  let assert Ok(character) =
    service.create_entity(
      db,
      project,
      service.EntityAsk(..real, kind: "character", name: "Ilse", reality: "fictional", names: [], based_on: Some("PER-000001")),
      ctx,
    )
  let assert True = character.based_on == Some(person.id)
  let assert Error(service.Usage(_)) =
    service.create_entity(db, project, service.EntityAsk(..real, name: "Other", based_on: Some("CHR-000002")), ctx)
  let assert Ok([#(found, "Ilse Kaufmann")]) = service.search_entities(db, project, "  KAUFMANN ")
  let assert True = found.id == person.id
  // % and _ are plain characters in a search, not wildcards.
  let assert Ok([#(_, "Q12_3%")]) = service.search_entities(db, project, "2_3%")
  let assert Ok([]) = service.search_entities(db, project, "q1%3")
  let assert Ok(both) = service.search_entities(db, project, "ilse")
  let assert 2 = list.length(both)
  let assert Ok(renamed) =
    service.change_entity_names(db, project, "1", [entity.Name(entity.Alias, "I. W.")], ["ilse kaufmann"], ctx)
  let assert Ok(stored) = service.find_entity(db, project, "PER-000001")
  let assert True = stored.names == renamed.names
  let assert [entity.Name(entity.ExternalId, _), entity.Name(entity.Alias, "I. W.")] = stored.names
  let assert Ok([]) = service.search_entities(db, project, "kaufmann")
  let _ = glust_sqlite.close(db)
  Nil
}

pub fn mention_and_unmention_test() {
  let #(db, project) = book()
  let ctx = service.context(kinds.Author)
  let a = capture(db, project, "Station", [])
  let assert Ok(e) =
    service.create_entity(db, project, service.EntityAsk("concept", "Exile", "fictional", [], "", None), ctx)
  let assert Ok(_) = service.mention_entity(db, project, "CPT-000001", "1", ctx)
  let assert Error(service.Refused(_)) = service.mention_entity(db, project, "1", "1", ctx)
  let assert Ok([found]) = service.entities_of(db, project, a)
  let assert True = found.id == e.id
  let assert Ok(_) = service.unmention_entity(db, project, "1", "1", ctx)
  let assert Error(service.Refused(_)) = service.unmention_entity(db, project, "1", "1", ctx)
  let assert Ok([]) = service.entities_of(db, project, a)
  let assert True = list.all(store.doctor(db), fn(f) { !store.is_fault(f) })
  let _ = glust_sqlite.close(db)
  Nil
}
