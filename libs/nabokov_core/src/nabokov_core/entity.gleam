//// Entities of the codex (spec §9.2, §14; FR-ENT-001 to FR-ENT-004): the
//// people, characters, places, organizations and ideas the novel is about,
//// kept apart from the artifacts that mention them.
////
//// An entity has a kind, a canonical name, other names (aliases, historical
//// names, external ids) and is either real or fictional. A fictional entity
//// may be based on a real one: the two stay separate entities, linked by
//// `based_on`, and are never merged (FR-ENT-002).
////
//// Entities have their own number series, shown with a prefix for their
//// kind (CHR-000042 for a character, as in the spec). The number alone
//// names the entity; the prefix only helps the reader.

import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import nabokov_core/event.{type Context, type DomainEvent}
import nabokov_core/ids
import nabokov_core/json.{JArray, JInt, JNull, JObject, JString}
import nabokov_core/kinds
import nabokov_core/text

pub type EntityKind {
  Person
  Character
  Organization
  Location
  Event
  Technology
  Concept
  Object
  Institution
}

pub fn all_kinds() -> List(EntityKind) {
  [Person, Character, Organization, Location, Event, Technology, Concept, Object, Institution]
}

pub fn kind_code(kind: EntityKind) -> String {
  case kind {
    Person -> "person"
    Character -> "character"
    Organization -> "organization"
    Location -> "location"
    Event -> "event"
    Technology -> "technology"
    Concept -> "concept"
    Object -> "object"
    Institution -> "institution"
  }
}

/// The prefix shown before an entity's number. CHR is the spec's own
/// example; note that the artifact kind `character_insight` also shows as
/// CHR. Commands always know which of the two they expect.
pub fn kind_prefix(kind: EntityKind) -> String {
  case kind {
    Person -> "PER"
    Character -> "CHR"
    Organization -> "ORG"
    Location -> "LOC"
    Event -> "EVT"
    Technology -> "TEC"
    Concept -> "CPT"
    Object -> "OBJ"
    Institution -> "INS"
  }
}

pub fn parse_kind(code: String) -> Result(EntityKind, String) {
  case list.find(all_kinds(), fn(k) { kind_code(k) == code }) {
    Ok(kind) -> Ok(kind)
    Error(_) ->
      Error("unknown entity kind: " <> code <> " (use one of: " <> text.join(list.map(all_kinds(), kind_code), ", ") <> ")")
  }
}

pub type Reality {
  Real
  Fictional
}

pub fn reality_code(reality: Reality) -> String {
  case reality {
    Real -> "real"
    Fictional -> "fictional"
  }
}

pub fn parse_reality(code: String) -> Result(Reality, String) {
  case code {
    "real" -> Ok(Real)
    "fictional" -> Ok(Fictional)
    _ -> Error("an entity is real or fictional, not " <> code)
  }
}

/// The kinds of other name an entity can have (FR-ENT-003).
pub type NameKind {
  Alias
  HistoricalName
  ExternalId
}

pub fn name_kind_code(kind: NameKind) -> String {
  case kind {
    Alias -> "alias"
    HistoricalName -> "historical"
    ExternalId -> "external_id"
  }
}

pub fn parse_name_kind(code: String) -> Result(NameKind, String) {
  case code {
    "alias" -> Ok(Alias)
    "historical" -> Ok(HistoricalName)
    "external_id" -> Ok(ExternalId)
    _ -> Error("a name is an alias, historical or external_id, not " <> code)
  }
}

pub type Name {
  Name(kind: NameKind, value: String)
}

pub type Entity {
  Entity(
    id: String,
    project_id: String,
    number: Int,
    kind: EntityKind,
    name: String,
    /// Other names, in the order they were added.
    names: List(Name),
    reality: Reality,
    /// For a fictional entity: the id of the real entity it is based on.
    based_on: Option(String),
    notes: String,
    created_by: String,
    created_at: String,
    updated_at: String,
  )
}

pub fn alias(e: Entity) -> String {
  kind_prefix(e.kind) <> "-" <> ids.format_number(e.number)
}

/// How names are compared: case and surrounding spaces do not count.
pub fn fold(name: String) -> String {
  string.lowercase(text.squash_whitespace(name))
}

/// What the author gives to make an entity.
pub type Draft {
  Draft(
    kind: EntityKind,
    name: String,
    reality: Reality,
    names: List(Name),
    notes: String,
    /// The real entity a fictional one is based on.
    based_on: Option(Entity),
  )
}

/// Make an entity with the given number. Refuses an empty name, an empty
/// other name, and `based_on` unless a fictional entity is based on a real
/// one. Other names are trimmed; repeats (and a repeat of the canonical
/// name) are dropped.
pub fn create(
  ctx: Context,
  project_id: String,
  number: Int,
  draft: Draft,
  entity_id: String,
  event_id: String,
) -> Result(#(Entity, DomainEvent), String) {
  let name = text.squash_whitespace(draft.name)
  use names <- try(clean_names(draft.names))
  use based_on <- try(case draft.based_on, draft.reality {
    None, _ -> Ok(None)
    Some(base), Fictional ->
      case base.reality, base.project_id == project_id {
        Real, True -> Ok(Some(base.id))
        Real, False -> Error("the real entity is in another project")
        Fictional, _ -> Error(alias(base) <> " is fictional; a fictional entity can only be based on a real one")
      }
    Some(_), Real -> Error("only a fictional entity is based on another one; a real entity stands for itself")
  })
  case name {
    "" -> Error("an entity needs a name")
    _ -> {
      let e =
        Entity(
          id: entity_id,
          project_id: project_id,
          number: number,
          kind: draft.kind,
          name: name,
          names: without(names, [name]),
          reality: draft.reality,
          based_on: based_on,
          notes: draft.notes,
          created_by: kinds.actor_code(ctx.actor),
          created_at: ctx.now,
          updated_at: ctx.now,
        )
      Ok(#(e, event.new(ctx, event_id, "EntityCreated", project_id, entity_id, snapshot(e))))
    }
  }
}

/// Add and remove other names. A removed name is matched by its folded
/// text, of any kind. Refuses a change that changes nothing, and removing
/// a name the entity does not have.
pub fn change_names(
  ctx: Context,
  e: Entity,
  add: List(Name),
  remove: List(String),
  event_id: String,
) -> Result(#(Entity, DomainEvent), String) {
  use add <- try(clean_names(add))
  let held = list.map(e.names, fn(n) { fold(n.value) })
  let missing = list.filter(remove, fn(r) { !list.contains(held, fold(r)) })
  case missing {
    [first, ..] -> Error(alias(e) <> " has no other name " <> first)
    [] -> {
      let removed = list.filter(e.names, fn(n) { list.contains(list.map(remove, fold), fold(n.value)) })
      let kept = list.filter(e.names, fn(n) { !list.contains(removed, n) })
      let added = without(add, [e.name, ..list.map(kept, fn(n) { n.value })])
      case added, removed {
        [], [] -> Error("nothing to change: " <> alias(e) <> " already has these names")
        _, _ -> {
          let changed = Entity(..e, names: list.append(kept, added), updated_at: ctx.now)
          let payload =
            JObject([
              #("entity_id", JString(e.id)),
              #("added", names_json(added)),
              #("removed", names_json(removed)),
            ])
          Ok(#(changed, event.new(ctx, event_id, "EntityNamesChanged", e.project_id, e.id, payload)))
        }
      }
    }
  }
}

/// An artifact mentions an entity (FR-ENT-004). `via` says how: the actor
/// who attached it ("author", "agent:NAME"),
/// or "tag:character:Ilse" for a promotion.
pub fn mention(ctx: Context, e: Entity, artifact_id: String, via: String, event_id: String) -> DomainEvent {
  event.new(
    ctx,
    event_id,
    "EntityMentioned",
    e.project_id,
    e.id,
    JObject([#("entity_id", JString(e.id)), #("artifact_id", JString(artifact_id)), #("via", JString(via))]),
  )
}

pub fn unmention(ctx: Context, e: Entity, artifact_id: String, event_id: String) -> DomainEvent {
  event.new(
    ctx,
    event_id,
    "EntityUnmentioned",
    e.project_id,
    e.id,
    JObject([#("entity_id", JString(e.id)), #("artifact_id", JString(artifact_id))]),
  )
}

/// The entity kind a tag facet stands for when a tag is promoted, if it
/// is clear from the facet alone.
pub fn kind_of_facet(facet: String) -> Result(EntityKind, Nil) {
  case facet {
    "character" -> Ok(Character)
    "person" -> Ok(Person)
    "place" | "location" -> Ok(Location)
    "organization" | "org" | "company" -> Ok(Organization)
    "event" -> Ok(Event)
    "technology" -> Ok(Technology)
    "concept" -> Ok(Concept)
    "object" -> Ok(Object)
    "institution" -> Ok(Institution)
    _ -> Error(Nil)
  }
}

/// The canonical name a promoted tag value gives: `Casa-Alvor` becomes
/// `Casa Alvor`, since tag values cannot hold spaces.
pub fn name_of_tag_value(value: String) -> String {
  text.squash_whitespace(string.replace(value, "-", " "))
}

/// Accepts `42`, `000042`, `CHR-000042` (any entity prefix, any case) or a
/// machine id.
pub type Reference {
  ByNumber(Int)
  ByMachineId(String)
}

pub fn parse_reference(input: String) -> Result(Reference, String) {
  let trimmed = string.trim(input)
  let prefixes = list.map(all_kinds(), kind_prefix)
  let digits = case text.split_once(trimmed, "-") {
    Ok(#(p, rest)) ->
      case list.contains(prefixes, string.uppercase(p)) {
        True -> rest
        False -> trimmed
      }
    Error(_) -> trimmed
  }
  case text.is_digits(digits), ids.is_uuid(trimmed) {
    True, _ ->
      case ids.parse_reference(digits) {
        Ok(ids.ByNumber(n)) -> Ok(ByNumber(n))
        _ -> Error("entity numbers start at 000001: " <> input)
      }
    False, True -> Ok(ByMachineId(string.lowercase(trimmed)))
    False, False ->
      Error("not an entity reference: " <> input <> " (use a number, or a prefix such as " <> text.join(prefixes, ", ") <> ")")
  }
}

/// A reference written with a prefix must carry the found entity's own
/// prefix (N12.5). Numbers are shared by every kind of entity, so without
/// this `OBJ-000001` would quietly find the character `CHR-000001`.
pub fn check_prefix(input: String, e: Entity) -> Result(Nil, String) {
  let prefixes = list.map(all_kinds(), kind_prefix)
  case text.split_once(string.trim(input), "-") {
    Ok(#(p, _)) -> {
      let given = string.uppercase(p)
      case list.contains(prefixes, given) && given != kind_prefix(e.kind) {
        True ->
          Error(
            "no entity "
            <> string.trim(input)
            <> ": number "
            <> int.to_string(e.number)
            <> " is "
            <> alias(e)
            <> ", a "
            <> kind_code(e.kind),
          )
        False -> Ok(Nil)
      }
    }
    Error(_) -> Ok(Nil)
  }
}

pub fn snapshot(e: Entity) -> json.Json {
  JObject([
    #("entity_id", JString(e.id)),
    #("number", JInt(e.number)),
    #("alias", JString(alias(e))),
    #("kind", JString(kind_code(e.kind))),
    #("name", JString(e.name)),
    #("names", names_json(e.names)),
    #("reality", JString(reality_code(e.reality))),
    #("based_on", case e.based_on {
      Some(id) -> JString(id)
      None -> JNull
    }),
    #("notes", JString(e.notes)),
    #("created_by", JString(e.created_by)),
    #("created_at", JString(e.created_at)),
    #("updated_at", JString(e.updated_at)),
  ])
}

pub fn names_json(names: List(Name)) -> json.Json {
  JArray(list.map(names, fn(n) { JObject([#("kind", JString(name_kind_code(n.kind))), #("value", JString(n.value))]) }))
}

fn clean_names(names: List(Name)) -> Result(List(Name), String) {
  let cleaned = list.map(names, fn(n) { Name(n.kind, text.squash_whitespace(n.value)) })
  case list.find(cleaned, fn(n) { n.value == "" }) {
    Ok(n) -> Error("an empty " <> name_kind_code(n.kind) <> " is not a name")
    Error(Nil) -> Ok(cleaned)
  }
}

/// `names` without repeats, and without any name in `taken`, by folded text.
fn without(names: List(Name), taken: List(String)) -> List(Name) {
  let #(kept, _) =
    list.fold(names, #([], list.map(taken, fold)), fn(acc, n) {
      let #(kept, seen) = acc
      let folded = fold(n.value)
      case list.contains(seen, folded) {
        True -> acc
        False -> #([n, ..kept], [folded, ..seen])
      }
    })
  list.reverse(kept)
}

fn try(outcome: Result(a, String), next: fn(a) -> Result(b, String)) -> Result(b, String) {
  case outcome {
    Ok(value) -> next(value)
    Error(message) -> Error(message)
  }
}
