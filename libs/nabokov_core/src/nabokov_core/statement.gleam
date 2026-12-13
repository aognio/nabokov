//// Statements (spec §16; FR-STM-001, FR-STM-002, FR-STM-004).
////
//// A statement is one piece of structured knowledge about an entity:
//// "EVT-000003 took_place_in 2017", "CHR-000042 knows CHR-000081",
//// "TEC-000005 available_from 2019". It has a subject entity, a predicate,
//// and either an object entity or a plain value. It holds in one world
//// (real, fictional, a character's beliefs, the reader's knowledge, a
//// possible world), for a time, with an epistemic status, evidence that
//// supports it and evidence that contradicts it, and optionally a
//// confidence.
////
//// A statement can also say that something does NOT hold ("negated"), so
//// that "Marek is loyal" can be true in the fiction and false in Ilse's
//// beliefs, as two distinct statements (FR-STM-002).
////
//// A statement in a belief world or in the reader's knowledge can say how
//// its holder came to it (spec §15.3): told (and by whom), witnessed,
//// inferred, only suspected, or not held yet but within reach
//// ("could discover"). The `knowledge` module compares such a world with
//// the fiction.
////
//// Statements are optional (FR-STM-004): prose artifacts never need them.
//// Like relationships, a statement is never deleted: a change is a new
//// revision, and a different claim supersedes it.

import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import nabokov_core/artifact
import nabokov_core/dates.{type FuzzyDate}
import nabokov_core/entity.{type Entity}
import nabokov_core/event.{type Context, type DomainEvent}
import nabokov_core/ids
import nabokov_core/json.{type Json, JArray, JBool, JInt, JNull, JObject, JString}
import nabokov_core/kinds.{type EpistemicStatus}
import nabokov_core/relationship.{type Evidence}
import nabokov_core/text
import nabokov_core/world.{type World}

pub const prefix = "STM"

/// The longest plain value, in characters.
pub const max_value = 500

/// What the statement says about its subject: another entity, or a value.
pub type Object {
  EntityObject(entity_id: String)
  Value(text: String)
}

pub type Stance {
  Supports
  Contradicts
}

pub fn stance_code(s: Stance) -> String {
  case s {
    Supports -> "supports"
    Contradicts -> "contradicts"
  }
}

pub fn parse_stance(code: String) -> Result(Stance, String) {
  case code {
    "supports" -> Ok(Supports)
    "contradicts" -> Ok(Contradicts)
    _ -> Error("evidence supports or contradicts: " <> code)
  }
}

/// How the holder of a belief, or the reader, came to a statement (spec
/// §15.3). Only for statements in a belief world or the reader's knowledge.
pub type Basis {
  /// Someone told them; `told_by` on the statement may name who.
  Told
  /// They saw or lived it.
  Witnessed
  /// They worked it out.
  Inferred
  /// They only suspect it.
  Suspects
  /// They do not hold it yet, but could find it out.
  CouldDiscover
}

pub fn basis_code(b: Basis) -> String {
  case b {
    Told -> "told"
    Witnessed -> "witnessed"
    Inferred -> "inferred"
    Suspects -> "suspects"
    CouldDiscover -> "could_discover"
  }
}

pub fn all_bases() -> List(Basis) {
  [Told, Witnessed, Inferred, Suspects, CouldDiscover]
}

pub fn parse_basis(code: String) -> Result(Basis, String) {
  let wanted = string.replace(string.lowercase(string.trim(code)), "-", "_")
  case list.find(all_bases(), fn(b) { basis_code(b) == wanted }) {
    Ok(b) -> Ok(b)
    Error(Nil) ->
      Error("not a basis: " <> code <> " (use told, witnessed, inferred, suspects or could_discover)")
  }
}

/// A piece of evidence (an artifact or a source) and what it does for the
/// statement.
pub type Cited {
  Cited(stance: Stance, evidence: Evidence)
}

pub type Statement {
  Statement(
    id: String,
    project_id: String,
    number: Int,
    subject: String,
    predicate: String,
    object: Object,
    /// True for "does not hold".
    negated: Bool,
    world: World,
    /// How the holder came to it; belief and reader worlds only.
    basis: Option(Basis),
    /// Who told them, for a told statement; an entity's machine id.
    told_by: Option(String),
    context: String,
    valid_from: Option(FuzzyDate),
    valid_to: Option(FuzzyDate),
    status: EpistemicStatus,
    evidence: List(Cited),
    confidence: Option(Int),
    superseded_by: Option(String),
    revision: Int,
    created_by: String,
    created_at: String,
    updated_at: String,
  )
}

pub fn alias(s: Statement) -> String {
  prefix <> "-" <> ids.format_number(s.number)
}

/// What the author gives, with entities already resolved.
pub type Draft {
  Draft(
    subject: Entity,
    predicate: String,
    object: DraftObject,
    negated: Bool,
    world: World,
    /// For a belief world: whose belief it is.
    believer: Option(Entity),
    basis: Option(Basis),
    told_by: Option(Entity),
    context: String,
    valid_from: Option(FuzzyDate),
    valid_to: Option(FuzzyDate),
    status: EpistemicStatus,
    evidence: List(Cited),
    confidence: Option(Int),
  )
}

pub type DraftObject {
  DraftEntity(Entity)
  DraftValue(String)
}

/// Make a statement with the given number. Refuses what a relationship
/// refuses (a real-world statement about a fictional entity, a belief held
/// by something that cannot believe, a period that ends before it starts,
/// a confidence outside 0 to 100), plus an empty or too long value and the
/// same evidence given twice, in either stance.
pub fn create(
  ctx: Context,
  project_id: String,
  number: Int,
  draft: Draft,
  statement_id: String,
  event_id: String,
) -> Result(#(Statement, DomainEvent), String) {
  use predicate <- try(fold_predicate(draft.predicate))
  use object <- try(check_object(draft.object))
  use _ <- try(check_project(project_id, draft))
  use world <- try(check_world(draft))
  use told_by <- try(check_basis(project_id, draft, world))
  use _ <- try(check_period(draft.valid_from, draft.valid_to))
  use _ <- try(check_confidence(draft.confidence))
  use _ <- try(artifact.may_set_epistemic(ctx, draft.status))
  use evidence <- try(check_evidence(draft.evidence))
  let s =
    Statement(
      id: statement_id,
      project_id: project_id,
      number: number,
      subject: draft.subject.id,
      predicate: predicate,
      object: object,
      negated: draft.negated,
      world: world,
      basis: draft.basis,
      told_by: told_by,
      context: text.squash_whitespace(draft.context),
      valid_from: draft.valid_from,
      valid_to: draft.valid_to,
      status: draft.status,
      evidence: evidence,
      confidence: draft.confidence,
      superseded_by: None,
      revision: 1,
      created_by: kinds.actor_code(ctx.actor),
      created_at: ctx.now,
      updated_at: ctx.now,
    )
  Ok(#(s, event.new(ctx, event_id, "StatementAsserted", project_id, statement_id, snapshot(s))))
}

fn fold_predicate(input: String) -> Result(String, String) {
  case relationship.fold_predicate(input) {
    Ok(p) -> Ok(p)
    Error(why) -> Error(string.replace(why, "a relationship needs", "a statement needs"))
  }
}

fn check_object(object: DraftObject) -> Result(Object, String) {
  case object {
    DraftEntity(e) -> Ok(EntityObject(e.id))
    DraftValue(v) -> {
      let v = text.squash_whitespace(v)
      case v == "", string.length(v) > max_value {
        True, _ -> Error("a statement needs an object entity or a value")
        _, True -> Error("a value has at most " <> int.to_string(max_value) <> " characters")
        _, _ -> Ok(Value(v))
      }
    }
  }
}

fn check_project(project_id: String, draft: Draft) -> Result(Nil, String) {
  let object_ok = case draft.object {
    DraftEntity(e) -> e.project_id == project_id
    DraftValue(_) -> True
  }
  case draft.subject.project_id == project_id && object_ok {
    True -> Ok(Nil)
    False -> Error("the entities must be in this project")
  }
}

fn check_world(draft: Draft) -> Result(World, String) {
  case draft.world, draft.believer {
    world.RealWorld, _ -> {
      let object_real = case draft.object {
        DraftEntity(e) -> e.reality == entity.Real
        DraftValue(_) -> True
      }
      case draft.subject.reality == entity.Real && object_real {
        True -> Ok(world.RealWorld)
        False -> Error("a real-world statement is about real entities; use --world fictional for a fictional one")
      }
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

/// A basis belongs to a belief world or the reader's knowledge; who told
/// them belongs to a told statement, is in this project, can speak, and is
/// not the holder.
fn check_basis(project_id: String, draft: Draft, w: World) -> Result(Option(String), String) {
  let holds = case w {
    world.BeliefOf(_) | world.ReaderKnowledge -> True
    _ -> False
  }
  case draft.basis, draft.told_by, holds {
    Some(_), _, False ->
      Error("how it was learned (--basis) is for a belief world or the reader's knowledge, not " <> world.code(w))
    Some(Told), Some(teller), True ->
      case teller.project_id == project_id, teller.kind {
        False, _ -> Error("the entities must be in this project")
        True, entity.Character | True, entity.Person ->
          case w {
            world.BeliefOf(holder) if holder == teller.id -> Error("someone does not tell themselves: " <> entity.alias(teller))
            _ -> Ok(Some(teller.id))
          }
        True, _ -> Error("only a character or a person tells: " <> entity.alias(teller))
      }
    _, Some(_), _ -> Error("who told them (--told-by) goes with --basis told")
    _, None, _ -> Ok(None)
  }
}

fn check_period(from: Option(FuzzyDate), to: Option(FuzzyDate)) -> Result(Nil, String) {
  case relationship.check_period(from, to) {
    Ok(Nil) -> Ok(Nil)
    Error(why) -> Error(string.replace(why, "the relationship ends", "the statement ends"))
  }
}

fn check_confidence(confidence: Option(Int)) -> Result(Nil, String) {
  case confidence {
    Some(c) if c < 0 || c > 100 -> Error("confidence is a whole percent from 0 to 100: " <> int.to_string(c))
    _ -> Ok(Nil)
  }
}

fn check_evidence(cited: List(Cited)) -> Result(List(Cited), String) {
  let bare = list.map(cited, fn(c) { c.evidence })
  case list.length(list.unique(bare)) == list.length(bare) {
    True -> Ok(cited)
    False -> Error("the same evidence is given twice")
  }
}

/// What can change. Subject, predicate, object, negation and world do not:
/// a different claim is a new statement that supersedes this one.
pub type Change {
  SetStatus(EpistemicStatus)
  SetContext(String)
  SetValidFrom(Option(FuzzyDate))
  SetValidTo(Option(FuzzyDate))
  SetConfidence(Option(Int))
  AddEvidence(Cited)
  RemoveEvidence(Evidence)
}

pub fn change(
  ctx: Context,
  s: Statement,
  changes: List(Change),
  event_id: String,
) -> Result(#(Statement, DomainEvent), String) {
  use _ <- try(case s.superseded_by {
    Some(_) -> Error(alias(s) <> " is superseded; change the statement that replaced it")
    None -> Ok(Nil)
  })
  use changed <- try(list.try_fold(changes, s, apply))
  use _ <- try(check_period(changed.valid_from, changed.valid_to))
  use _ <- try(check_confidence(changed.confidence))
  use _ <- try(case changed.status == s.status {
    True -> Ok(Nil)
    False -> artifact.may_set_epistemic(ctx, changed.status)
  })
  let before = fields(s)
  let after = fields(changed)
  let differences = list.filter(after, fn(pair) { list.key_find(before, pair.0) != Ok(pair.1) })
  case differences {
    [] -> Error("nothing to change: " <> alias(s) <> " already says this")
    _ -> {
      let next = Statement(..changed, revision: s.revision + 1, updated_at: ctx.now)
      let payload =
        JObject([
          #("statement_id", JString(s.id)),
          #("revision", JInt(next.revision)),
          #("changed", JObject(differences)),
        ])
      Ok(#(next, event.new(ctx, event_id, "StatementChanged", s.project_id, s.id, payload)))
    }
  }
}

fn apply(s: Statement, c: Change) -> Result(Statement, String) {
  case c {
    SetStatus(x) -> Ok(Statement(..s, status: x))
    SetContext(t) -> Ok(Statement(..s, context: text.squash_whitespace(t)))
    SetValidFrom(d) -> Ok(Statement(..s, valid_from: d))
    SetValidTo(d) -> Ok(Statement(..s, valid_to: d))
    SetConfidence(n) -> Ok(Statement(..s, confidence: n))
    AddEvidence(cited) ->
      case list.any(s.evidence, fn(x) { x.evidence == cited.evidence }) {
        True -> Error(alias(s) <> " already cites this evidence")
        False -> Ok(Statement(..s, evidence: list.append(s.evidence, [cited])))
      }
    RemoveEvidence(e) ->
      case list.any(s.evidence, fn(x) { x.evidence == e }) {
        True -> Ok(Statement(..s, evidence: list.filter(s.evidence, fn(x) { x.evidence != e })))
        False -> Error(alias(s) <> " does not cite this evidence")
      }
  }
}

/// `old` is replaced by `new`, as for relationships.
pub fn supersede(
  ctx: Context,
  old: Statement,
  new: Statement,
  event_id: String,
) -> Result(#(Statement, DomainEvent), String) {
  case old.superseded_by, old.id == new.id, old.project_id == new.project_id {
    Some(_), _, _ -> Error(alias(old) <> " is already superseded")
    _, True, _ -> Error("a statement cannot supersede itself")
    _, _, False -> Error("the statements are in different projects")
    None, False, True -> {
      let done = Statement(..old, superseded_by: Some(new.id), revision: old.revision + 1, updated_at: ctx.now)
      let payload =
        JObject([
          #("statement_id", JString(old.id)),
          #("superseded_by", JString(new.id)),
          #("revision", JInt(done.revision)),
        ])
      Ok(#(done, event.new(ctx, event_id, "StatementSuperseded", old.project_id, old.id, payload)))
    }
  }
}

/// Accepts `7`, `000007`, `STM-000007` (any case) or a machine id.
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
        _ -> Error("statement numbers start at 000001: " <> input)
      }
    False, True -> Ok(ids.ByMachineId(string.lowercase(trimmed)))
    False, False -> Error("not a statement reference: " <> input <> " (use STM-000001, a number or an id)")
  }
}

/// The evidence that supports, then the evidence that contradicts.
pub fn supporting(s: Statement) -> List(Evidence) {
  list.filter_map(s.evidence, fn(c) {
    case c.stance {
      Supports -> Ok(c.evidence)
      Contradicts -> Error(Nil)
    }
  })
}

pub fn contradicting(s: Statement) -> List(Evidence) {
  list.filter_map(s.evidence, fn(c) {
    case c.stance {
      Contradicts -> Ok(c.evidence)
      Supports -> Error(Nil)
    }
  })
}

fn date_json(d: Option(FuzzyDate)) -> Json {
  case d {
    Some(d) -> JString(dates.to_code(d))
    None -> JNull
  }
}

fn fields(s: Statement) -> List(#(String, Json)) {
  [
    #("context", JString(s.context)),
    #("valid_from", date_json(s.valid_from)),
    #("valid_to", date_json(s.valid_to)),
    #("status", JString(kinds.epistemic_code(s.status))),
    #("evidence", cited_json(s.evidence)),
    #("confidence", case s.confidence {
      Some(c) -> JInt(c)
      None -> JNull
    }),
  ]
}

pub fn cited_json(cited: List(Cited)) -> Json {
  JArray(
    list.map(cited, fn(c) {
      JObject([
        #("stance", JString(stance_code(c.stance))),
        #("kind", JString(relationship.evidence_kind_code(c.evidence.kind))),
        #("id", JString(c.evidence.id)),
      ])
    }),
  )
}

pub fn snapshot(s: Statement) -> Json {
  let #(object, value) = case s.object {
    EntityObject(id) -> #(JString(id), JNull)
    Value(v) -> #(JNull, JString(v))
  }
  JObject(
    list.flatten([
      [
        #("statement_id", JString(s.id)),
        #("number", JInt(s.number)),
        #("alias", JString(alias(s))),
        #("subject", JString(s.subject)),
        #("predicate", JString(s.predicate)),
        #("object", object),
        #("value", value),
        #("negated", JBool(s.negated)),
        #("world", JString(world.code(s.world))),
      ],
      case s.basis {
        Some(b) -> [#("basis", JString(basis_code(b)))]
        None -> []
      },
      case s.told_by {
        Some(id) -> [#("told_by", JString(id))]
        None -> []
      },
      fields(s),
      [
        #("superseded_by", case s.superseded_by {
          Some(id) -> JString(id)
          None -> JNull
        }),
        #("revision", JInt(s.revision)),
        #("created_by", JString(s.created_by)),
        #("created_at", JString(s.created_at)),
        #("updated_at", JString(s.updated_at)),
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
