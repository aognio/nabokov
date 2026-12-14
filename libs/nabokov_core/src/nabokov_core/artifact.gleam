//// Creative artifacts and the rules that govern their life cycle.
////
//// Functions here are pure: they check a command against the current state
//// and return the new state plus the event that records the change. Storage
//// happens elsewhere, in one transaction.

import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/order
import gleam/string
import nabokov_core/dates.{type FuzzyDate}
import nabokov_core/details.{type Details}
import nabokov_core/event.{type Context, type DomainEvent}
import nabokov_core/ids
import nabokov_core/kinds.{
  type ArtifactKind, type CanonStatus, type EpistemicStatus, Approved, Author,
  Candidate, Exploratory, NotApplicable, Superseded,
}
import nabokov_core/json.{JArray, JInt, JNull, JObject, JString}
import nabokov_core/text

pub const max_title_length = 200

/// A free classification: `character:Vera`, `theme:exile`, `place:Berlin`.
pub type Tag {
  Tag(facet: String, value: String)
}

/// The kinds of time a date can refer to. Creation time is separate and is
/// always recorded by the system.
pub type TimeDimension {
  Historical
  Fictional
}

pub type DatedReference {
  DatedReference(dimension: TimeDimension, date: FuzzyDate)
}

pub type Artifact {
  Artifact(
    id: String,
    project_id: String,
    number: Int,
    kind: ArtifactKind,
    title: String,
    content: String,
    epistemic: EpistemicStatus,
    canon: CanonStatus,
    revision: Int,
    content_hash: String,
    tags: List(Tag),
    dates: List(DatedReference),
    created_by: String,
    created_at: String,
    updated_at: String,
    details: Details,
  )
}

/// What the author (or an agent) supplies when capturing an artifact.
pub type NewArtifact {
  NewArtifact(
    kind: ArtifactKind,
    title: String,
    content: String,
    epistemic: EpistemicStatus,
    canon: CanonStatus,
    tags: List(Tag),
    dates: List(DatedReference),
    details: Details,
  )
}

pub fn alias(artifact: Artifact) -> String {
  ids.alias(artifact.kind, artifact.number)
}

pub fn dimension_code(dimension: TimeDimension) -> String {
  case dimension {
    Historical -> "historical"
    Fictional -> "fictional"
  }
}

pub fn parse_dimension(code: String) -> Result(TimeDimension, String) {
  case code {
    "historical" -> Ok(Historical)
    "fictional" -> Ok(Fictional)
    _ -> Error("unknown time dimension: " <> code)
  }
}

/// Read a dated reference such as `historical:2017` or `fictional:~1999`.
pub fn parse_dated(code: String) -> Result(DatedReference, String) {
  case text.split_once(code, ":") {
    Error(_) -> Error("dates look like historical:2017 or fictional:~1999: " <> code)
    Ok(#(dimension, date)) ->
      case parse_dimension(dimension), dates.parse(date) {
        Ok(d), Ok(fuzzy) -> Ok(DatedReference(d, fuzzy))
        Error(message), _ -> Error(message)
        _, Error(message) -> Error(message)
      }
  }
}

/// Parse `facet:value`. Facets are lower-case words; values are free text.
pub fn parse_tag(input: String) -> Result(Tag, String) {
  case string.split(input, ":") {
    [facet, ..rest] if rest != [] -> {
      let value = string.trim(join_colon(rest))
      let facet = string.lowercase(string.trim(facet))
      case valid_facet(facet), value {
        False, _ -> Error("tag facets use letters a-z and _: " <> input)
        True, "" -> Error("tag has no value: " <> input)
        True, _ -> Ok(Tag(facet, value))
      }
    }
    _ -> Error("a tag looks like facet:value, such as character:Vera; this one has no colon: " <> input)
  }
}

fn join_colon(parts: List(String)) -> String {
  case parts {
    [] -> ""
    [first, ..rest] -> list.fold(rest, first, fn(acc, p) { acc <> ":" <> p })
  }
}

fn valid_facet(facet: String) -> Bool {
  facet != ""
  && list.fold(string.split(facet, ""), True, fn(ok, c) {
    ok && string.contains("abcdefghijklmnopqrstuvwxyz_", c)
  })
}

pub fn tag_code(tag: Tag) -> String {
  tag.facet <> ":" <> tag.value
}

fn validate_text(title: String, content: String) -> Result(#(String, String), String) {
  let title = string.trim(title)
  case title, string.trim(content) {
    "", _ -> Error("an artifact needs a title")
    _, "" -> Error("an artifact needs some content")
    _, _ ->
      case string.length(title) > max_title_length {
        True -> Error("titles are limited to 200 characters")
        False -> Ok(#(title, content))
      }
  }
}

/// ANNE-P015: canon belongs to the author. Agents may propose
/// (exploratory, candidate) but never approve, reject or supersede.
pub fn may_set_canon(ctx: Context, to: CanonStatus) -> Bool {
  case ctx.actor, to {
    Author, _ -> True
    _, NotApplicable -> True
    _, Exploratory -> True
    _, Candidate -> True
    _, _ -> False
  }
}

/// Spec §19 and ANNE-P017: an agent must not present its own claim as
/// confirmed by the author. Only the author may use `author_confirmed`.
pub fn may_set_epistemic(ctx: Context, to: EpistemicStatus) -> Result(Nil, String) {
  case ctx.actor, to {
    Author, _ -> Ok(Nil)
    _, kinds.AuthorConfirmed -> Error("only the author can mark something author_confirmed")
    _, _ -> Ok(Nil)
  }
}

pub fn capture(
  ctx: Context,
  project_id: String,
  number: Int,
  input: NewArtifact,
  artifact_id: String,
  content_hash: String,
  event_id: String,
) -> Result(#(Artifact, DomainEvent), String) {
  case validate_text(input.title, input.content), details.validate(input.details), may_set_epistemic(ctx, input.epistemic) {
    Error(e), _, _ -> Error(e)
    _, Error(e), _ -> Error(e)
    _, _, Error(e) -> Error(e)
    Ok(#(title, content)), Ok(checked), Ok(Nil) ->
      case may_set_canon(ctx, input.canon) {
        False ->
          Error("only the author can mark an artifact " <> kinds.canon_code(input.canon))
        True -> {
          let artifact =
            Artifact(
              artifact_id,
              project_id,
              number,
              input.kind,
              title,
              content,
              input.epistemic,
              input.canon,
              1,
              content_hash,
              dedupe_tags(input.tags),
              input.dates,
              kinds.actor_code(ctx.actor),
              ctx.now,
              ctx.now,
              checked,
            )
          let evt =
            event.new(ctx, event_id, "ArtifactCaptured", project_id, artifact_id, snapshot(artifact))
          Ok(#(artifact, evt))
        }
      }
  }
}

pub fn revise(
  ctx: Context,
  artifact: Artifact,
  new_title: Option(String),
  new_content: String,
  content_hash: String,
  event_id: String,
) -> Result(#(Artifact, DomainEvent), String) {
  let title = option.unwrap(new_title, artifact.title)
  case validate_text(title, new_content) {
    Error(e) -> Error(e)
    Ok(#(title, content)) ->
      case content_hash == artifact.content_hash && title == artifact.title {
        True -> Error("nothing changed: the new text is the same as revision " <> revision_text(artifact))
        False -> {
          let revised =
            Artifact(
              ..artifact,
              title: title,
              content: content,
              content_hash: content_hash,
              revision: artifact.revision + 1,
              updated_at: ctx.now,
            )
          let payload =
            JObject([
              #("revision", JInt(revised.revision)),
              #("previous_revision", JInt(artifact.revision)),
              #("title", JString(title)),
              #("content", JString(content)),
              #("content_hash", JString(content_hash)),
            ])
          Ok(#(revised, event.new(ctx, event_id, "ArtifactRevised", artifact.project_id, artifact.id, payload)))
        }
      }
  }
}

/// Bring back an earlier revision's title and text as a new revision
/// (FR-REV-006). History is never rewritten: the restored text gets the
/// next revision number, and the event names where it came from.
pub fn restore(
  ctx: Context,
  artifact: Artifact,
  from_revision: Int,
  title: String,
  content: String,
  content_hash: String,
  event_id: String,
) -> Result(#(Artifact, DomainEvent), String) {
  case from_revision >= 1 && from_revision < artifact.revision {
    False ->
      Error(
        "restore takes an earlier revision, from 1 to "
        <> int.to_string(artifact.revision - 1)
        <> "; revision "
        <> revision_text(artifact)
        <> " is the current one",
      )
    True ->
      case content_hash == artifact.content_hash && title == artifact.title {
        True ->
          Error(
            "nothing changed: revision "
            <> int.to_string(from_revision)
            <> " has the same title and text as the current revision "
            <> revision_text(artifact),
          )
        False ->
          case revise(ctx, artifact, Some(title), content, content_hash, event_id) {
            Error(e) -> Error(e)
            Ok(#(restored, evt)) -> {
              let payload = case evt.payload {
                JObject(fields) -> JObject(list.append(fields, [#("restored_from", JInt(from_revision))]))
                other -> other
              }
              Ok(#(restored, event.DomainEvent(..evt, payload: payload)))
            }
          }
      }
  }
}

fn revision_text(artifact: Artifact) -> String {
  int.to_string(artifact.revision)
}

/// Reclassification changes the kind (and so the displayed prefix) but never
/// the machine id or the human number (ANNE-P003).
pub fn classify(
  ctx: Context,
  artifact: Artifact,
  kind: ArtifactKind,
  event_id: String,
) -> Result(#(Artifact, DomainEvent), String) {
  case kind == artifact.kind {
    True -> Error("the artifact is already of kind " <> kinds.kind_code(kind))
    False -> {
      let updated = Artifact(..artifact, kind: kind, updated_at: ctx.now)
      let payload =
        JObject([
          #("from", JString(kinds.kind_code(artifact.kind))),
          #("to", JString(kinds.kind_code(kind))),
        ])
      Ok(#(updated, event.new(ctx, event_id, "ArtifactClassified", artifact.project_id, artifact.id, payload)))
    }
  }
}

/// Allowed canon moves. Rejected work is kept and may be reconsidered
/// (ANNE-P018, FR-CAN-004); only approved work can be superseded, and
/// superseded work is final unless it is restored to approved, which only
/// the author may do (FR-CAN-003).
pub fn can_move_canon(from: CanonStatus, to: CanonStatus) -> Bool {
  canon_move_refusal(from, to) == Ok(Nil)
}

/// Why a canon move is not allowed, in plain words.
pub fn canon_move_refusal(from: CanonStatus, to: CanonStatus) -> Result(Nil, String) {
  case from, to {
    _, _ if from == to -> Error("it is already " <> kinds.canon_code(to))
    Approved, Superseded -> Ok(Nil)
    _, Superseded -> Error("only approved material can be superseded")
    Superseded, Approved -> Ok(Nil)
    Superseded, _ -> Error("superseded is final; it can only be restored to approved")
    _, _ -> Ok(Nil)
  }
}

pub fn change_canon(
  ctx: Context,
  artifact: Artifact,
  to: CanonStatus,
  reason: String,
  event_id: String,
) -> Result(#(Artifact, DomainEvent), String) {
  case may_set_canon(ctx, to), canon_move_refusal(artifact.canon, to) {
    False, _ -> Error("only the author can mark an artifact " <> kinds.canon_code(to))
    True, Error(why) ->
      Error(
        "cannot move canon status from "
        <> kinds.canon_code(artifact.canon)
        <> " to "
        <> kinds.canon_code(to)
        <> ": "
        <> why,
      )
    True, Ok(Nil) -> {
      let updated = Artifact(..artifact, canon: to, updated_at: ctx.now)
      let payload =
        JObject([
          #("from", JString(kinds.canon_code(artifact.canon))),
          #("to", JString(kinds.canon_code(to))),
          #("reason", JString(reason)),
        ])
      Ok(#(updated, event.new(ctx, event_id, "CanonDecisionRecorded", artifact.project_id, artifact.id, payload)))
    }
  }
}

/// The event that records a canon change the actor was not allowed to make
/// (FR-CAN-002: "refused and logged"). The artifact does not change.
pub fn canon_refused(
  ctx: Context,
  artifact: Artifact,
  to: CanonStatus,
  reason: String,
  event_id: String,
) -> DomainEvent {
  event.new(
    ctx,
    event_id,
    "CanonChangeRefused",
    artifact.project_id,
    artifact.id,
    JObject([
      #("from", JString(kinds.canon_code(artifact.canon))),
      #("to", JString(kinds.canon_code(to))),
      #("reason", JString(reason)),
      #("refusal", JString("only the author can mark an artifact " <> kinds.canon_code(to))),
    ]),
  )
}

pub fn add_tags(
  ctx: Context,
  artifact: Artifact,
  tags: List(Tag),
  event_id: String,
) -> Result(#(Artifact, DomainEvent), String) {
  let new_tags = list.filter(dedupe_tags(tags), fn(t) { !list.contains(artifact.tags, t) })
  case new_tags {
    [] -> Error("no change: the artifact already has those tags")
    _ -> {
      let updated =
        Artifact(..artifact, tags: list.append(artifact.tags, new_tags), updated_at: ctx.now)
      let payload = JObject([#("added", json.string_list(list.map(new_tags, tag_code)))])
      Ok(#(updated, event.new(ctx, event_id, "ArtifactTagged", artifact.project_id, artifact.id, payload)))
    }
  }
}

/// FR-ART-013, 014: change the descriptive fields. Only the fields that
/// differ go in the event; the same values again is "no change".
pub fn set_details(
  ctx: Context,
  artifact: Artifact,
  wanted: Details,
  event_id: String,
) -> Result(#(Artifact, DomainEvent), String) {
  case details.validate(wanted) {
    Error(e) -> Error(e)
    Ok(checked) ->
      case details.changes(artifact.details, checked) {
        [] -> Error("no change: the artifact already has those details")
        changed -> {
          let updated = Artifact(..artifact, details: checked, updated_at: ctx.now)
          let payload = JObject([#("changed", JObject(changed))])
          Ok(#(updated, event.new(ctx, event_id, "ArtifactDetailsChanged", artifact.project_id, artifact.id, payload)))
        }
      }
  }
}

/// FR-MET-003: removing tags is an event, not a silent delete. Tags the
/// artifact does not have are ignored; if it has none of them, nothing
/// changes.
pub fn remove_tags(
  ctx: Context,
  artifact: Artifact,
  tags: List(Tag),
  event_id: String,
) -> Result(#(Artifact, DomainEvent), String) {
  let gone = list.filter(dedupe_tags(tags), fn(t) { list.contains(artifact.tags, t) })
  case gone {
    [] -> Error("no change: the artifact has none of those tags")
    _ -> {
      let updated =
        Artifact(
          ..artifact,
          tags: list.filter(artifact.tags, fn(t) { !list.contains(gone, t) }),
          updated_at: ctx.now,
        )
      let payload = JObject([#("removed", json.string_list(list.map(gone, tag_code)))])
      Ok(#(updated, event.new(ctx, event_id, "ArtifactUntagged", artifact.project_id, artifact.id, payload)))
    }
  }
}

/// FR-MET-004: every tag used in these artifacts with how many artifacts
/// carry it, by facet then value. `facet` keeps one facet ("" for all).
pub fn tag_counts(artifacts: List(Artifact), facet: String) -> List(#(Tag, Int)) {
  let counted =
    list.fold(list.flat_map(artifacts, fn(a) { a.tags }), [], fn(acc, t) { bump(acc, t, []) })
  counted
  |> list.filter(fn(pair) { facet == "" || { pair.0 }.facet == facet })
  |> list.sort(fn(x, y) {
    case string.compare({ x.0 }.facet, { y.0 }.facet) {
      order.Eq -> string.compare({ x.0 }.value, { y.0 }.value)
      other -> other
    }
  })
}

fn bump(counts: List(#(Tag, Int)), t: Tag, done: List(#(Tag, Int))) -> List(#(Tag, Int)) {
  case counts {
    [] -> list.reverse([#(t, 1), ..done])
    [#(seen, n), ..rest] if seen == t -> list.append(list.reverse(done), [#(seen, n + 1), ..rest])
    [first, ..rest] -> bump(rest, t, [first, ..done])
  }
}

fn dedupe_tags(tags: List(Tag)) -> List(Tag) {
  list.reverse(
    list.fold(tags, [], fn(seen, tag) {
      case list.contains(seen, tag) {
        True -> seen
        False -> [tag, ..seen]
      }
    }),
  )
}

/// Full state as JSON: the payload of ArtifactCaptured, and `--json` output.
pub fn snapshot(a: Artifact) -> json.Json {
  JObject([
    #("id", JString(a.id)),
    #("project_id", JString(a.project_id)),
    #("number", JString(ids.format_number(a.number))),
    #("alias", JString(alias(a))),
    #("kind", JString(kinds.kind_code(a.kind))),
    #("title", JString(a.title)),
    #("content", JString(a.content)),
    #("epistemic_status", JString(kinds.epistemic_code(a.epistemic))),
    #("canon_status", JString(kinds.canon_code(a.canon))),
    #("revision", JInt(a.revision)),
    #("content_hash", JString(a.content_hash)),
    #("tags", JArray(list.map(a.tags, fn(t) { JString(tag_code(t)) }))),
    #(
      "dates",
      JArray(
        list.map(a.dates, fn(d) {
          JObject([
            #("dimension", JString(dimension_code(d.dimension))),
            #("date", JString(dates.to_code(d.date))),
          ])
        }),
      ),
    ),
    #("created_by", JString(a.created_by)),
    #("created_at", JString(a.created_at)),
    #("updated_at", JString(a.updated_at)),
    ..details.fields(a.details)
  ])
}

pub fn no_value() -> json.Json {
  JNull
}

pub fn maybe(value: Option(String)) -> json.Json {
  case value {
    Some(v) -> JString(v)
    None -> JNull
  }
}
