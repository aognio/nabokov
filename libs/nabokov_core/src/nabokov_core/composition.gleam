//// Compositions (spec §23, FR-CMP-001 to 005): an ordered arrangement of
//// references to artifacts, such as a chapter or a scene sequence.
////
//// A composition never copies artifact text. Each item points at an
//// artifact and either follows its latest revision or pins one revision.
//// Moving, removing, annotating or pinning an item changes the composition
//// only; the artifacts and their history stay as they are. One artifact can
//// be in many compositions, so alternative versions of a chapter can share
//// fragments.
////
//// A composition can also hold other compositions (FR-CMP-005): an act
//// holds its chapters, a chapter its scenes, in order among its fragments.
//// A composition never holds itself, directly or through the ones it
//// holds; that cycle is refused.
////
//// Items are named by their position, from 1, as the author sees them.
//// Compositions have their own number series, shown as CMP-000001.

import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import nabokov_core/event.{type Context, type DomainEvent}
import nabokov_core/ids
import nabokov_core/json.{JArray, JInt, JNull, JObject, JString}
import nabokov_core/kinds

pub const prefix = "CMP"

pub const max_items = 2000

pub const max_note = 2000

pub type Form {
  Scene
  Sequence
  Chapter
  Act
  Subplot
  CharacterArc
  Montage
  Manuscript
  OtherForm
}

pub fn all_forms() -> List(Form) {
  [Scene, Sequence, Chapter, Act, Subplot, CharacterArc, Montage, Manuscript, OtherForm]
}

pub fn form_code(form: Form) -> String {
  case form {
    Scene -> "scene"
    Sequence -> "sequence"
    Chapter -> "chapter"
    Act -> "act"
    Subplot -> "subplot"
    CharacterArc -> "character_arc"
    Montage -> "montage"
    Manuscript -> "manuscript"
    OtherForm -> "other"
  }
}

pub fn parse_form(code: String) -> Result(Form, String) {
  case list.find(all_forms(), fn(f) { form_code(f) == code }) {
    Ok(f) -> Ok(f)
    Error(Nil) ->
      Error(
        "unknown composition form: "
        <> code
        <> " (forms: "
        <> string.join(list.map(all_forms(), form_code), ", ")
        <> ")",
      )
  }
}

/// One entry: an artifact, the revision it is pinned to (None follows the
/// latest), and the author's note on why it is here. An entry that holds
/// another composition has its id in `child`, an empty `artifact_id` and
/// no pin.
pub type Item {
  Item(id: String, artifact_id: String, pin: Option(Int), note: String, child: Option(String))
}

/// What the shell knows about a composition being placed inside another:
/// its id and alias, and the ids of every composition it already holds,
/// at any depth, so a cycle can be refused.
pub type Child {
  Child(id: String, alias: String, holds: List(String))
}

pub type Composition {
  Composition(
    id: String,
    project_id: String,
    number: Int,
    title: String,
    form: Form,
    notes: String,
    items: List(Item),
    version: Int,
    created_by: String,
    created_at: String,
    updated_at: String,
  )
}

pub fn alias(c: Composition) -> String {
  prefix <> "-" <> ids.format_number(c.number)
}

/// `CMP-000003`, `3` or a machine id.
pub type Reference {
  ByNumber(Int)
  ById(String)
}

pub fn parse_reference(input: String) -> Result(Reference, String) {
  let trimmed = string.trim(input)
  let digits = case string.starts_with(trimmed, prefix <> "-") {
    True -> string.drop_start(trimmed, 4)
    False -> trimmed
  }
  case int.parse(digits) {
    Ok(n) if n > 0 -> Ok(ByNumber(n))
    _ ->
      case string.length(trimmed) == 36 && string.contains(trimmed, "-") {
        True -> Ok(ById(trimmed))
        False -> Error("not a composition reference: " <> input <> " (use CMP-000001, 1 or an id)")
      }
  }
}

pub fn create(
  ctx: Context,
  project_id: String,
  number: Int,
  id: String,
  title: String,
  form: Form,
  notes: String,
  event_id: String,
) -> Result(#(Composition, DomainEvent), String) {
  case string.trim(title) {
    "" -> Error("a composition needs a title")
    clean -> {
      let c =
        Composition(
          id: id,
          project_id: project_id,
          number: number,
          title: clean,
          form: form,
          notes: string.trim(notes),
          items: [],
          version: 1,
          created_by: kinds.actor_code(ctx.actor),
          created_at: ctx.now,
          updated_at: ctx.now,
        )
      Ok(#(c, event.new(ctx, event_id, "CompositionCreated", project_id, id, snapshot(c))))
    }
  }
}

/// What the shell knows about an artifact being added: its id and its
/// latest revision number, so a pin can be checked.
pub type Target {
  Target(artifact_id: String, alias: String, latest_revision: Int)
}

/// How to pin when adding: follow the latest, pin a given revision, or pin
/// the revision that is latest now.
pub type PinChoice {
  FollowLatest
  PinRevision(Int)
  PinCurrent
}

/// Add an item at a position (1 to length + 1; None adds at the end).
pub fn add_item(
  ctx: Context,
  c: Composition,
  item_id: String,
  target: Target,
  pin: PinChoice,
  note: String,
  at: Option(Int),
  event_id: String,
) -> Result(#(Composition, DomainEvent), String) {
  let count = list.length(c.items)
  let position = option.unwrap(at, count + 1)
  case count >= max_items, position < 1 || position > count + 1, check_pin(target, pin), check_note(note) {
    True, _, _, _ -> Error(alias(c) <> " already has " <> int.to_string(max_items) <> " items, the most it can hold")
    _, True, _, _ ->
      Error("--at must be from 1 to " <> int.to_string(count + 1) <> " for " <> alias(c) <> "; got " <> int.to_string(position))
    _, _, Error(e), _ -> Error(e)
    _, _, _, Error(e) -> Error(e)
    False, False, Ok(pinned), Ok(clean) -> {
      let item = Item(id: item_id, artifact_id: target.artifact_id, pin: pinned, note: clean, child: None)
      let items = insert_at(c.items, position, item)
      let changed = touch(ctx, Composition(..c, items: items))
      Ok(#(
        changed,
        event.new(
          ctx,
          event_id,
          "CompositionItemAdded",
          c.project_id,
          c.id,
          JObject([
            #("composition", JString(alias(c))),
            #("position", JInt(position)),
            #("item", item_json(item)),
            #("version", JInt(changed.version)),
          ]),
        ),
      ))
    }
  }
}

/// Place a composition inside this one, at a position (None adds at the
/// end). Refused when it would hold itself, directly or through the
/// compositions it holds (FR-CMP-005).
pub fn add_child(
  ctx: Context,
  c: Composition,
  item_id: String,
  child: Child,
  note: String,
  at: Option(Int),
  event_id: String,
) -> Result(#(Composition, DomainEvent), String) {
  let count = list.length(c.items)
  let position = option.unwrap(at, count + 1)
  let cycle = case child.id == c.id, list.contains(child.holds, c.id) {
    True, _ -> Error(alias(c) <> " cannot hold itself")
    _, True ->
      Error(
        child.alias
        <> " already holds "
        <> alias(c)
        <> ", so "
        <> alias(c)
        <> " cannot hold "
        <> child.alias
        <> ": that would be a cycle (FR-CMP-005)",
      )
    False, False -> Ok(Nil)
  }
  case count >= max_items, position < 1 || position > count + 1, cycle, check_note(note) {
    True, _, _, _ -> Error(alias(c) <> " already has " <> int.to_string(max_items) <> " items, the most it can hold")
    _, True, _, _ ->
      Error("--at must be from 1 to " <> int.to_string(count + 1) <> " for " <> alias(c) <> "; got " <> int.to_string(position))
    _, _, Error(e), _ -> Error(e)
    _, _, _, Error(e) -> Error(e)
    False, False, Ok(Nil), Ok(clean) -> {
      let item = Item(id: item_id, artifact_id: "", pin: None, note: clean, child: Some(child.id))
      let changed = touch(ctx, Composition(..c, items: insert_at(c.items, position, item)))
      Ok(#(
        changed,
        event.new(
          ctx,
          event_id,
          "CompositionItemAdded",
          c.project_id,
          c.id,
          JObject([
            #("composition", JString(alias(c))),
            #("position", JInt(position)),
            #("item", item_json(item)),
            #("version", JInt(changed.version)),
          ]),
        ),
      ))
    }
  }
}

/// The compositions this one holds directly, in order.
pub fn children(c: Composition) -> List(String) {
  list.filter_map(c.items, fn(item) { option.to_result(item.child, Nil) })
}

fn check_pin(target: Target, pin: PinChoice) -> Result(Option(Int), String) {
  case pin {
    FollowLatest -> Ok(None)
    PinCurrent -> Ok(Some(target.latest_revision))
    PinRevision(r) ->
      case r >= 1 && r <= target.latest_revision {
        True -> Ok(Some(r))
        False ->
          Error(
            target.alias
            <> " has revisions 1 to "
            <> int.to_string(target.latest_revision)
            <> "; there is no revision "
            <> int.to_string(r),
          )
      }
  }
}

fn check_note(note: String) -> Result(String, String) {
  let clean = string.trim(note)
  case string.length(clean) > max_note {
    True -> Error("a note is at most " <> int.to_string(max_note) <> " characters")
    False -> Ok(clean)
  }
}

/// Move the item at `from` so that it ends at position `to`.
pub fn move_item(ctx: Context, c: Composition, from: Int, to: Int, event_id: String) -> Result(#(Composition, DomainEvent), String) {
  case item_at(c, from), to < 1 || to > list.length(c.items) {
    Error(e), _ -> Error(e)
    _, True -> Error("the new position must be from 1 to " <> int.to_string(list.length(c.items)) <> "; got " <> int.to_string(to))
    Ok(item), False -> {
      let without = remove_at(c.items, from)
      let changed = touch(ctx, Composition(..c, items: insert_at(without, to, item)))
      Ok(#(
        changed,
        change_event(ctx, c, changed, event_id, "CompositionItemMoved", item, [#("from", JInt(from)), #("to", JInt(to))]),
      ))
    }
  }
}

/// Take an item out. The artifact itself is not touched.
pub fn remove_item(ctx: Context, c: Composition, position: Int, event_id: String) -> Result(#(Composition, DomainEvent), String) {
  case item_at(c, position) {
    Error(e) -> Error(e)
    Ok(item) -> {
      let changed = touch(ctx, Composition(..c, items: remove_at(c.items, position)))
      Ok(#(changed, change_event(ctx, c, changed, event_id, "CompositionItemRemoved", item, [#("position", JInt(position))])))
    }
  }
}

/// Set or clear (with "") the note on an item.
pub fn annotate_item(
  ctx: Context,
  c: Composition,
  position: Int,
  note: String,
  event_id: String,
) -> Result(#(Composition, DomainEvent), String) {
  case item_at(c, position), check_note(note) {
    Error(e), _ | _, Error(e) -> Error(e)
    Ok(item), Ok(clean) -> {
      let updated = Item(..item, note: clean)
      let changed = touch(ctx, Composition(..c, items: replace_at(c.items, position, updated)))
      Ok(#(
        changed,
        change_event(ctx, c, changed, event_id, "CompositionItemAnnotated", updated, [#("position", JInt(position))]),
      ))
    }
  }
}

/// Pin an item to a revision, to the current one, or let it follow the
/// latest again.
pub fn pin_item(
  ctx: Context,
  c: Composition,
  position: Int,
  target: Target,
  pin: PinChoice,
  event_id: String,
) -> Result(#(Composition, DomainEvent), String) {
  case item_at(c, position) {
    Error(e) -> Error(e)
    Ok(Item(child: Some(_), ..)) ->
      Error("item " <> int.to_string(position) <> " is a composition; only artifacts are pinned")
    Ok(item) ->
      case item.artifact_id == target.artifact_id, check_pin(target, pin) {
        False, _ -> Error("item " <> int.to_string(position) <> " is not " <> target.alias)
        _, Error(e) -> Error(e)
        True, Ok(pinned) -> {
          let updated = Item(..item, pin: pinned)
          let changed = touch(ctx, Composition(..c, items: replace_at(c.items, position, updated)))
          Ok(#(
            changed,
            change_event(ctx, c, changed, event_id, "CompositionItemPinned", updated, [#("position", JInt(position))]),
          ))
        }
      }
  }
}

pub fn item_at(c: Composition, position: Int) -> Result(Item, String) {
  case position >= 1, list.drop(c.items, position - 1) {
    True, [item, ..] -> Ok(item)
    _, _ ->
      case c.items {
        [] -> Error(alias(c) <> " has no items yet")
        _ ->
          Error(
            alias(c)
            <> " has items 1 to "
            <> int.to_string(list.length(c.items))
            <> "; there is no item "
            <> int.to_string(position),
          )
      }
  }
}

fn touch(ctx: Context, c: Composition) -> Composition {
  Composition(..c, version: c.version + 1, updated_at: ctx.now)
}

fn change_event(
  ctx: Context,
  before: Composition,
  after: Composition,
  event_id: String,
  event_type: String,
  item: Item,
  extra: List(#(String, json.Json)),
) -> DomainEvent {
  event.new(
    ctx,
    event_id,
    event_type,
    before.project_id,
    before.id,
    JObject(
      list.flatten([
        [#("composition", JString(alias(before)))],
        extra,
        [#("item", item_json(item)), #("version", JInt(after.version))],
      ]),
    ),
  )
}

fn insert_at(items: List(Item), position: Int, item: Item) -> List(Item) {
  let #(before, after) = list.split(items, position - 1)
  list.flatten([before, [item], after])
}

fn remove_at(items: List(Item), position: Int) -> List(Item) {
  let #(before, after) = list.split(items, position - 1)
  list.append(before, list.drop(after, 1))
}

fn replace_at(items: List(Item), position: Int, item: Item) -> List(Item) {
  insert_at(remove_at(items, position), position, item)
}

/// An artifact item names `artifact_id`; an item that holds another
/// composition names `composition_id` instead.
pub fn item_json(item: Item) -> json.Json {
  let what = case item.child {
    Some(child) -> #("composition_id", JString(child))
    None -> #("artifact_id", JString(item.artifact_id))
  }
  JObject([
    #("item_id", JString(item.id)),
    what,
    #("pinned_revision", case item.pin {
      Some(r) -> JInt(r)
      None -> JNull
    }),
    #("note", JString(item.note)),
  ])
}

pub fn snapshot(c: Composition) -> json.Json {
  JObject([
    #("composition_id", JString(c.id)),
    #("number", JInt(c.number)),
    #("alias", JString(alias(c))),
    #("title", JString(c.title)),
    #("form", JString(form_code(c.form))),
    #("notes", JString(c.notes)),
    #("items", JArray(list.map(c.items, item_json))),
    #("version", JInt(c.version)),
    #("created_by", JString(c.created_by)),
    #("created_at", JString(c.created_at)),
    #("updated_at", JString(c.updated_at)),
  ])
}
