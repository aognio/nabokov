import gleam/list
import gleam/option.{None, Some}
import nabokov_core/entity.{
  Alias, Character, Draft, ExternalId, Fictional, HistoricalName, Location, Name, Person, Real,
}
import nabokov_core/event.{Context}
import nabokov_core/json
import nabokov_core/kinds.{Author}

fn ctx() {
  Context(Author, "2026-12-12T23:30:00Z", "corr")
}

fn make(kind, name, reality, names, based_on) {
  entity.create(ctx(), "p1", 42, Draft(kind, name, reality, names, "Notes.", based_on), "e1", "ev1")
}

pub fn kinds_and_realities_round_trip_test() {
  let assert 9 = list.length(entity.all_kinds())
  let assert True = list.all(entity.all_kinds(), fn(k) { entity.parse_kind(entity.kind_code(k)) == Ok(k) })
  let prefixes = list.map(entity.all_kinds(), entity.kind_prefix)
  let assert 9 = list.length(list.unique(prefixes))
  let assert Error(_) = entity.parse_kind("planet")
  let assert Ok(Real) = entity.parse_reality("real")
  let assert Ok(Fictional) = entity.parse_reality("fictional")
  let assert Error(_) = entity.parse_reality("maybe")
  let assert Ok(entity.HistoricalName) = entity.parse_name_kind("historical")
}

pub fn create_cleans_names_test() {
  let assert Ok(#(e, evt)) =
    make(Character, "  Ilse   Varga ", Fictional, [
      Name(Alias, " Ilse "),
      Name(Alias, "ilse"),
      Name(Alias, "ILSE VARGA"),
      Name(HistoricalName, "Ilse Kovacs"),
      Name(ExternalId, "demo:ilse"),
    ], None)
  let assert "CHR-000042" = entity.alias(e)
  let assert "Ilse Varga" = e.name
  // A repeat, and the canonical name itself, are dropped.
  let assert [Name(Alias, "Ilse"), Name(HistoricalName, "Ilse Kovacs"), Name(ExternalId, "demo:ilse")] = e.names
  let assert "EntityCreated" = evt.event_type
  let assert "e1" = evt.aggregate_id
  let assert True = json.to_string(evt.payload) == json.to_string(entity.snapshot(e))
  let assert Error("an entity needs a name") = make(Person, "  ", Real, [], None)
  let assert Error(_) = make(Person, "A", Real, [Name(Alias, " ")], None)
}

pub fn a_fictional_entity_is_based_on_a_real_one_test() {
  let assert Ok(#(real, _)) = make(Person, "Ilse Varga", Real, [], None)
  let assert Ok(#(fiction, _)) = make(Character, "Ilse", Fictional, [], Some(real))
  let assert Some("e1") = fiction.based_on
  // Never the other way round, and never fiction on fiction.
  let assert Error(_) = make(Person, "Someone", Real, [], Some(real))
  let assert Error(_) = make(Character, "Ilse 2", Fictional, [], Some(fiction))
  let other = entity.Entity(..real, project_id: "p2")
  let assert Error("the real entity is in another project") = make(Character, "X", Fictional, [], Some(other))
}

pub fn change_names_test() {
  let assert Ok(#(e, _)) = make(Location, "Casa Alvor", Fictional, [Name(Alias, "the Alvor")], None)
  let later = Context(Author, "2026-12-13T00:00:00Z", "corr2")
  let assert Ok(#(changed, evt)) =
    entity.change_names(later, e, [Name(HistoricalName, "Casa Velha"), Name(Alias, "casa alvor")], ["THE ALVOR"], "ev2")
  let assert [Name(HistoricalName, "Casa Velha")] = changed.names
  let assert "2026-12-13T00:00:00Z" = changed.updated_at
  let assert "EntityNamesChanged" = evt.event_type
  let assert "{\"entity_id\":\"e1\",\"added\":[{\"kind\":\"historical\",\"value\":\"Casa Velha\"}],\"removed\":[{\"kind\":\"alias\",\"value\":\"the Alvor\"}]}" =
    json.to_string(evt.payload)
  let assert Error(_) = entity.change_names(later, changed, [Name(Alias, "Casa Velha")], [], "ev3")
  let assert Error(_) = entity.change_names(later, changed, [], ["nowhere"], "ev3")
}

pub fn mentions_and_tags_test() {
  let assert Ok(#(e, _)) = make(Character, "Ilse", Fictional, [], None)
  let evt = entity.mention(ctx(), e, "a1", "tag:character:Ilse", "ev4")
  let assert "EntityMentioned" = evt.event_type
  let assert "{\"entity_id\":\"e1\",\"artifact_id\":\"a1\",\"via\":\"tag:character:Ilse\"}" = json.to_string(evt.payload)
  let assert "EntityUnmentioned" = entity.unmention(ctx(), e, "a1", "ev5").event_type
  let assert Ok(Character) = entity.kind_of_facet("character")
  let assert Ok(Location) = entity.kind_of_facet("place")
  let assert Error(Nil) = entity.kind_of_facet("thread")
  let assert "Casa Alvor" = entity.name_of_tag_value("Casa-Alvor")
}

pub fn references_test() {
  let assert Ok(entity.ByNumber(42)) = entity.parse_reference("CHR-000042")
  let assert Ok(entity.ByNumber(42)) = entity.parse_reference("loc-42")
  let assert Ok(entity.ByNumber(7)) = entity.parse_reference("7")
  let assert Ok(entity.ByMachineId("0193a6f0-1111-7000-8000-000000000001")) =
    entity.parse_reference("0193A6F0-1111-7000-8000-000000000001")
  let assert Error(_) = entity.parse_reference("SCN-000001")
  let assert Error(_) = entity.parse_reference("CHR-0")
  let assert "ilse varga" = entity.fold("  Ilse\tVARGA ")
}

// N12.5: a prefix must be the found entity's own.
pub fn reference_prefix_must_match_test() {
  let assert Ok(#(e, _)) = make(Character, "Ilse Varga", Fictional, [], None)
  let assert Ok(Nil) = entity.check_prefix("CHR-000042", e)
  let assert Ok(Nil) = entity.check_prefix(" chr-42 ", e)
  let assert Ok(Nil) = entity.check_prefix("42", e)
  let assert Ok(Nil) = entity.check_prefix("0193a6f0-1111-7000-8000-000000000001", e)
  let assert Error("no entity OBJ-000042: number 42 is CHR-000042, a character") = entity.check_prefix("OBJ-000042", e)
}
