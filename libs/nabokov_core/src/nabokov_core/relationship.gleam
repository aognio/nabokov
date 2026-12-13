//// Relationships between entities (spec §14.2; FR-ENT-005, FR-ENT-006).
////
//// A relationship says that a subject entity stands in some relation to an
//// object entity: "CHR-000042 knows CHR-000081". It holds in one world
//// (real, fictional, a character's beliefs, the reader's knowledge, a
//// possible world), for a time (valid from, valid to; both may be partial
//// or uncertain dates), with an epistemic status, evidence (artifacts and
//// sources), and optionally a confidence.
////
//// Relationships are one-way unless marked mutual: "A admires B" says
//// nothing about B. A relationship is never edited away: a change is an
//// event with a new revision, and a replacement supersedes the old one,
//// which stays readable.

import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/order
import gleam/string
import nabokov_core/artifact
import nabokov_core/dates.{type FuzzyDate}
import nabokov_core/entity.{type Entity}
import nabokov_core/event.{type Context, type DomainEvent}
import nabokov_core/ids
import nabokov_core/json.{type Json, JArray, JInt, JNull, JObject, JString}
import nabokov_core/kinds.{type EpistemicStatus}
import nabokov_core/text
import nabokov_core/world.{type World}

pub const prefix = "REL"

pub type Direction {
  OneWay
  Mutual
}

pub fn direction_code(d: Direction) -> String {
  case d {
    OneWay -> "one_way"
    Mutual -> "mutual"
  }
}

pub fn parse_direction(code: String) -> Result(Direction, String) {
  case string.lowercase(string.trim(code)) {
    "one_way" | "one-way" -> Ok(OneWay)
    "mutual" -> Ok(Mutual)
    _ -> Error("direction is one_way or mutual: " <> code)
  }
}

pub type EvidenceKind {
  ArtifactEvidence
  SourceEvidence
}

pub fn evidence_kind_code(k: EvidenceKind) -> String {
  case k {
    ArtifactEvidence -> "artifact"
    SourceEvidence -> "source"
  }
}

pub fn parse_evidence_kind(code: String) -> Result(EvidenceKind, String) {
  case code {
    "artifact" -> Ok(ArtifactEvidence)
    "source" -> Ok(SourceEvidence)
    _ -> Error("evidence is an artifact or a source: " <> code)
  }
}

/// One piece of evidence: the machine id of an artifact or a source.
pub type Evidence {
  Evidence(kind: EvidenceKind, id: String)
}

pub type Relationship {
  Relationship(
    id: String,
    project_id: String,
    number: Int,
    subject: String,
    predicate: String,
    object: String,
    direction: Direction,
    context: String,
    valid_from: Option(FuzzyDate),
    valid_to: Option(FuzzyDate),
    world: World,
    status: EpistemicStatus,
    evidence: List(Evidence),
    /// Whole percent, 0 to 100, when the author gives one.
    confidence: Option(Int),
    /// The relationship that replaced this one.
    superseded_by: Option(String),
    revision: Int,
    created_by: String,
    created_at: String,
    updated_at: String,
  )
}

pub fn alias(r: Relationship) -> String {
  prefix <> "-" <> ids.format_number(r.number)
}

/// What the author gives. Subject, object and a belief world's holder are
/// already resolved to entities.
pub type Draft {
  Draft(
    subject: Entity,
    predicate: String,
    object: Entity,
    direction: Direction,
    context: String,
    valid_from: Option(FuzzyDate),
    valid_to: Option(FuzzyDate),
    world: World,
    /// For a belief world: the entity whose belief it is.
    believer: Option(Entity),
    status: EpistemicStatus,
    evidence: List(Evidence),
    confidence: Option(Int),
  )
}

/// Predicates are lowercase, with spaces turned into underscores:
/// "Works for" becomes "works_for".
pub fn fold_predicate(input: String) -> Result(String, String) {
  let p = string.replace(string.lowercase(text.squash_whitespace(input)), " ", "_")
  case p == "", string.length(p) > 60, string.contains(p, ":") {
    True, _, _ -> Error("a relationship needs a predicate, such as knows or admires")
    _, True, _ -> Error("a predicate has at most 60 characters: " <> input)
    _, _, True -> Error("a predicate has no ':' in it: " <> input)
    _, _, _ -> Ok(p)
  }
}

/// Make a relationship with the given number. Refuses: a mutual
/// relationship of an entity with itself, a real-world relationship that
/// involves a fictional entity, a belief held by something that cannot
/// believe, a time that ends before it starts, a confidence outside 0 to
/// 100, and repeated evidence.
pub fn create(
  ctx: Context,
  project_id: String,
  number: Int,
  draft: Draft,
  relationship_id: String,
  event_id: String,
) -> Result(#(Relationship, DomainEvent), String) {
  use predicate <- try(fold_predicate(draft.predicate))
  use world <- try(check_world(draft))
  use _ <- try(check_period(draft.valid_from, draft.valid_to))
  use _ <- try(check_confidence(draft.confidence))
  use _ <- try(artifact.may_set_epistemic(ctx, draft.status))
  use evidence <- try(check_evidence(draft.evidence))
  let same = draft.subject.id == draft.object.id
  case same, draft.direction, draft.subject.project_id == project_id && draft.object.project_id == project_id {
    _, _, False -> Error("both entities must be in this project")
    True, Mutual, _ -> Error("an entity cannot have a mutual relationship with itself")
    _, _, _ -> {
      let r =
        Relationship(
          id: relationship_id,
          project_id: project_id,
          number: number,
          subject: draft.subject.id,
          predicate: predicate,
          object: draft.object.id,
          direction: draft.direction,
          context: text.squash_whitespace(draft.context),
          valid_from: draft.valid_from,
          valid_to: draft.valid_to,
          world: world,
          status: draft.status,
          evidence: evidence,
          confidence: draft.confidence,
          superseded_by: None,
          revision: 1,
          created_by: kinds.actor_code(ctx.actor),
          created_at: ctx.now,
          updated_at: ctx.now,
        )
      Ok(#(r, event.new(ctx, event_id, "RelationshipRecorded", project_id, relationship_id, snapshot(r))))
    }
  }
}

fn check_world(draft: Draft) -> Result(World, String) {
  case draft.world, draft.believer {
    world.RealWorld, _ ->
      case draft.subject.reality, draft.object.reality {
        entity.Real, entity.Real -> Ok(world.RealWorld)
        _, _ ->
          Error("a real-world relationship is between real entities; use --world fictional for a fictional one")
      }
    world.BeliefOf(_), Some(holder) ->
      case holder.kind {
        entity.Character | entity.Person -> Ok(world.BeliefOf(holder.id))
        _ -> Error("only a character or a person holds beliefs: " <> entity.alias(holder))
      }
    world.BeliefOf(_), None -> Error("a belief world needs whose belief it is")
    other, _ -> Ok(other)
  }
}

pub fn check_period(from: Option(FuzzyDate), to: Option(FuzzyDate)) -> Result(Nil, String) {
  case from, to {
    Some(f), Some(t) -> {
      let #(f_low, _) = dates.bounds(f)
      let #(_, t_high) = dates.bounds(t)
      case string.compare(f_low, t_high) {
        order.Gt -> Error("the relationship ends (" <> dates.to_code(t) <> ") before it starts (" <> dates.to_code(f) <> ")")
        _ -> Ok(Nil)
      }
    }
    _, _ -> Ok(Nil)
  }
}

fn check_confidence(confidence: Option(Int)) -> Result(Nil, String) {
  case confidence {
    Some(c) if c < 0 || c > 100 -> Error("confidence is a whole percent from 0 to 100: " <> int.to_string(c))
    _ -> Ok(Nil)
  }
}

fn check_evidence(evidence: List(Evidence)) -> Result(List(Evidence), String) {
  case list.length(list.unique(evidence)) == list.length(evidence) {
    True -> Ok(evidence)
    False -> Error("the same evidence is given twice")
  }
}

/// What can change after a relationship is recorded. The subject,
/// predicate, object and world do not change: a different claim is a new
/// relationship that supersedes this one.
pub type Change {
  SetStatus(EpistemicStatus)
  SetContext(String)
  SetValidFrom(Option(FuzzyDate))
  SetValidTo(Option(FuzzyDate))
  SetConfidence(Option(Int))
  SetDirection(Direction)
  AddEvidence(Evidence)
  RemoveEvidence(Evidence)
}

/// Apply changes in order. Refuses a change to a superseded relationship,
/// a change that changes nothing, and anything `create` refuses.
pub fn change(
  ctx: Context,
  r: Relationship,
  changes: List(Change),
  event_id: String,
) -> Result(#(Relationship, DomainEvent), String) {
  use _ <- try(case r.superseded_by {
    Some(_) -> Error(alias(r) <> " is superseded; change the relationship that replaced it")
    None -> Ok(Nil)
  })
  use changed <- try(list.try_fold(changes, r, apply))
  use _ <- try(check_period(changed.valid_from, changed.valid_to))
  use _ <- try(check_confidence(changed.confidence))
  use _ <- try(case changed.status == r.status {
    True -> Ok(Nil)
    False -> artifact.may_set_epistemic(ctx, changed.status)
  })
  use _ <- try(case changed.direction, changed.subject == changed.object {
    Mutual, True -> Error("an entity cannot have a mutual relationship with itself")
    _, _ -> Ok(Nil)
  })
  let before = fields(r)
  let after = fields(changed)
  let differences = list.filter(after, fn(pair) { list.key_find(before, pair.0) != Ok(pair.1) })
  case differences {
    [] -> Error("nothing to change: " <> alias(r) <> " already says this")
    _ -> {
      let next = Relationship(..changed, revision: r.revision + 1, updated_at: ctx.now)
      let payload =
        JObject([
          #("relationship_id", JString(r.id)),
          #("revision", JInt(next.revision)),
          #("changed", JObject(differences)),
        ])
      Ok(#(next, event.new(ctx, event_id, "RelationshipChanged", r.project_id, r.id, payload)))
    }
  }
}

fn apply(r: Relationship, c: Change) -> Result(Relationship, String) {
  case c {
    SetStatus(s) -> Ok(Relationship(..r, status: s))
    SetContext(t) -> Ok(Relationship(..r, context: text.squash_whitespace(t)))
    SetValidFrom(d) -> Ok(Relationship(..r, valid_from: d))
    SetValidTo(d) -> Ok(Relationship(..r, valid_to: d))
    SetConfidence(n) -> Ok(Relationship(..r, confidence: n))
    SetDirection(d) -> Ok(Relationship(..r, direction: d))
    AddEvidence(e) ->
      case list.contains(r.evidence, e) {
        True -> Error(alias(r) <> " already has this evidence")
        False -> Ok(Relationship(..r, evidence: list.append(r.evidence, [e])))
      }
    RemoveEvidence(e) ->
      case list.contains(r.evidence, e) {
        True -> Ok(Relationship(..r, evidence: list.filter(r.evidence, fn(x) { x != e })))
        False -> Error(alias(r) <> " does not have this evidence")
      }
  }
}

/// `old` is replaced by `new`. Both must be in one project; a relationship
/// is superseded once, and never by itself.
pub fn supersede(
  ctx: Context,
  old: Relationship,
  new: Relationship,
  event_id: String,
) -> Result(#(Relationship, DomainEvent), String) {
  case old.superseded_by, old.id == new.id, old.project_id == new.project_id {
    Some(_), _, _ -> Error(alias(old) <> " is already superseded")
    _, True, _ -> Error("a relationship cannot supersede itself")
    _, _, False -> Error("the relationships are in different projects")
    None, False, True -> {
      let done =
        Relationship(..old, superseded_by: Some(new.id), revision: old.revision + 1, updated_at: ctx.now)
      let payload =
        JObject([
          #("relationship_id", JString(old.id)),
          #("superseded_by", JString(new.id)),
          #("revision", JInt(done.revision)),
        ])
      Ok(#(done, event.new(ctx, event_id, "RelationshipSuperseded", old.project_id, old.id, payload)))
    }
  }
}

/// Whether a relationship holds at some time: it has no bounds, or the
/// time overlaps its period.
pub fn holds_at(r: Relationship, at: FuzzyDate) -> Bool {
  let #(at_low, at_high) = dates.bounds(at)
  let starts_ok = case r.valid_from {
    None -> True
    Some(f) -> string.compare(dates.bounds(f).0, at_high) != order.Gt
  }
  let ends_ok = case r.valid_to {
    None -> True
    Some(t) -> string.compare(dates.bounds(t).1, at_low) != order.Lt
  }
  starts_ok && ends_ok
}

/// Accepts `7`, `000007`, `REL-000007` (any case) or a machine id.
pub fn parse_reference(input: String) -> Result(ids.Reference, String) {
  let trimmed = string.trim(input)
  let digits = case text.split_once(trimmed, "-") {
    Ok(#(p, rest)) ->
      case string.uppercase(p) == prefix {
        True -> rest
        False -> trimmed
      }
    Error(_) -> trimmed
  }
  case text.is_digits(digits), ids.is_uuid(trimmed) {
    True, _ ->
      case int.parse(digits) {
        Ok(n) if n > 0 -> Ok(ids.ByNumber(n))
        _ -> Error("relationship numbers start at 000001: " <> input)
      }
    False, True -> Ok(ids.ByMachineId(string.lowercase(trimmed)))
    False, False -> Error("not a relationship reference: " <> input <> " (use REL-000001, a number or an id)")
  }
}

fn date_json(d: Option(FuzzyDate)) -> Json {
  case d {
    Some(d) -> JString(dates.to_code(d))
    None -> JNull
  }
}

/// The fields that `change` compares, as stored in events.
fn fields(r: Relationship) -> List(#(String, Json)) {
  [
    #("direction", JString(direction_code(r.direction))),
    #("context", JString(r.context)),
    #("valid_from", date_json(r.valid_from)),
    #("valid_to", date_json(r.valid_to)),
    #("status", JString(kinds.epistemic_code(r.status))),
    #("evidence", evidence_json(r.evidence)),
    #("confidence", case r.confidence {
      Some(c) -> JInt(c)
      None -> JNull
    }),
  ]
}

pub fn evidence_json(evidence: List(Evidence)) -> Json {
  JArray(
    list.map(evidence, fn(e) { JObject([#("kind", JString(evidence_kind_code(e.kind))), #("id", JString(e.id))]) }),
  )
}

pub fn snapshot(r: Relationship) -> Json {
  JObject(
    list.flatten([
      [
        #("relationship_id", JString(r.id)),
        #("number", JInt(r.number)),
        #("alias", JString(alias(r))),
        #("subject", JString(r.subject)),
        #("predicate", JString(r.predicate)),
        #("object", JString(r.object)),
        #("world", JString(world.code(r.world))),
      ],
      fields(r),
      [
        #("superseded_by", case r.superseded_by {
          Some(id) -> JString(id)
          None -> JNull
        }),
        #("revision", JInt(r.revision)),
        #("created_by", JString(r.created_by)),
        #("created_at", JString(r.created_at)),
        #("updated_at", JString(r.updated_at)),
      ],
    ]),
  )
}

fn try(r: Result(a, String), next: fn(a) -> Result(b, String)) -> Result(b, String) {
  case r {
    Ok(v) -> next(v)
    Error(e) -> Error(e)
  }
}
