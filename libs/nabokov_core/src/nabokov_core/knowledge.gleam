//// Character knowledge and beliefs (spec §15.3; FR-STM-002): what one
//// character, or the reader, holds compared with what is true in the
//// fiction.
////
//// A holder's statements live in their own world (`belief:CHR-...` or
//// `reader`). The truth is the fictional world. Each current statement the
//// holder has gets one finding, and so does each fictional statement the
//// holder has nothing on:
////
//// - Agrees: the fiction says the same, with the same polarity and
////   object, at an overlapping time. With a basis of told, witnessed or
////   inferred (or none) the holder knows it; with suspects, they suspect
////   rightly.
//// - Mistaken: the fiction says the opposite (one of the two is negated),
////   or gives another plain value for the same subject and predicate.
//// - Unconfirmed: the fiction says nothing on that subject and predicate.
////   The holder believes it; whether it is so is open.
//// - Unaware: a fictional statement on a subject and predicate the holder
////   holds nothing about. The holder does not know it.
//// - Within reach: a statement the holder could discover but does not hold
////   yet (basis could_discover), with the fictional statement it matches,
////   if any. Within reach counts as holding nothing, so its truth is not
////   also listed as unaware.
////
//// Superseded statements are left out on both sides, and so are possible
//// worlds: the truth is the fiction only.

import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import nabokov_core/contradiction
import nabokov_core/statement.{type Statement, EntityObject, Value}
import nabokov_core/world.{type World}

pub type Finding {
  Agrees(held: Statement, truth: Statement)
  Mistaken(held: Statement, truth: Statement)
  Unconfirmed(held: Statement)
  Unaware(truth: Statement)
  WithinReach(held: Statement, truth: Option(Statement))
}

pub fn kind_code(f: Finding) -> String {
  case f {
    Agrees(held, _) ->
      case held.basis {
        Some(statement.Suspects) -> "suspects_rightly"
        _ -> "knows"
      }
    Mistaken(..) -> "mistaken"
    Unconfirmed(..) -> "unconfirmed"
    Unaware(..) -> "unaware"
    WithinReach(..) -> "within_reach"
  }
}

/// The holder's statement and the fictional one a finding is about.
pub fn held(f: Finding) -> Option(Statement) {
  case f {
    Agrees(h, _) | Mistaken(h, _) | Unconfirmed(h) | WithinReach(h, _) -> Some(h)
    Unaware(_) -> None
  }
}

pub fn truth(f: Finding) -> Option(Statement) {
  case f {
    Agrees(_, t) | Mistaken(_, t) | Unaware(t) -> Some(t)
    WithinReach(_, t) -> t
    Unconfirmed(_) -> None
  }
}

/// Whose world can be compared: a belief world or the reader's knowledge.
pub fn may_compare(w: World) -> Result(Nil, String) {
  case w {
    world.BeliefOf(_) | world.ReaderKnowledge -> Ok(Nil)
    other -> Error("only a character's beliefs or the reader's knowledge is compared with the fiction, not " <> world.code(other))
  }
}

/// Compare the holder's world with the fiction, among all the statements
/// given (others are ignored). Findings come in this order: knows and
/// suspects rightly, mistaken, unconfirmed, within reach (each by the
/// holder's statement number), then unaware (by the fictional number).
pub fn compare(holder: World, statements: List(Statement)) -> List(Finding) {
  let current =
    statements
    |> list.filter(fn(s) { s.superseded_by == None })
    |> list.sort(fn(a, b) { int.compare(a.number, b.number) })
  let code = world.code(holder)
  let mine = list.filter(current, fn(s) { world.code(s.world) == code })
  let truths = list.filter(current, fn(s) { s.world == world.Fiction })
  let judged = list.map(mine, fn(h) { judge(h, truths) })
  let held_now = list.filter(mine, fn(h) { h.basis != Some(statement.CouldDiscover) })
  let unaware =
    truths
    |> list.filter(fn(t) { !list.any(held_now, fn(h) { same_topic(h, t) }) })
    |> list.filter(fn(t) { !list.any(judged, fn(f) { reaches(f, t) }) })
    |> list.map(Unaware)
  list.flatten([
    list.filter(judged, fn(f) { rank(f) == 0 }),
    list.filter(judged, fn(f) { rank(f) == 1 }),
    list.filter(judged, fn(f) { rank(f) == 2 }),
    list.filter(judged, fn(f) { rank(f) == 3 }),
    unaware,
  ])
}

fn rank(f: Finding) -> Int {
  case f {
    Agrees(..) -> 0
    Mistaken(..) -> 1
    Unconfirmed(..) -> 2
    WithinReach(..) -> 3
    Unaware(..) -> 4
  }
}

fn reaches(f: Finding, t: Statement) -> Bool {
  case f {
    WithinReach(_, Some(x)) -> x.id == t.id
    _ -> False
  }
}

fn judge(h: Statement, truths: List(Statement)) -> Finding {
  let agree = list.find(truths, fn(t) { same_claim(h, t) && h.negated == t.negated })
  let opposite =
    list.find(truths, fn(t) {
      { same_claim(h, t) && h.negated != t.negated } || other_value(h, t)
    })
  case h.basis, agree, opposite {
    Some(statement.CouldDiscover), Ok(t), _ -> WithinReach(h, Some(t))
    Some(statement.CouldDiscover), Error(Nil), _ -> WithinReach(h, None)
    _, Ok(t), _ -> Agrees(h, t)
    _, Error(Nil), Ok(t) -> Mistaken(h, t)
    _, Error(Nil), Error(Nil) -> Unconfirmed(h)
  }
}

/// Same subject and predicate at an overlapping time, whatever the world.
fn same_topic(a: Statement, b: Statement) -> Bool {
  a.subject == b.subject && a.predicate == b.predicate && contradiction.periods_overlap(a, b)
}

fn same_claim(a: Statement, b: Statement) -> Bool {
  same_topic(a, b)
  && case a.object, b.object {
    EntityObject(x), EntityObject(y) -> x == y
    Value(x), Value(y) -> string.lowercase(x) == string.lowercase(y)
    _, _ -> False
  }
}

fn other_value(a: Statement, b: Statement) -> Bool {
  case a.object, b.object {
    Value(x), Value(y) ->
      same_topic(a, b) && !a.negated && !b.negated && string.lowercase(x) != string.lowercase(y)
    _, _ -> False
  }
}

/// What a finding says, with statements named by alias and the holder
/// named as given ("Ilse", "The reader").
pub fn describe(f: Finding, holder: String) -> String {
  case f {
    Agrees(h, t) ->
      case h.basis {
        Some(statement.Suspects) ->
          holder <> " suspects " <> statement.alias(h) <> ", rightly: the fiction agrees (" <> statement.alias(t) <> ")"
        _ -> holder <> " knows " <> statement.alias(h) <> ": the fiction agrees (" <> statement.alias(t) <> ")"
      }
    Mistaken(h, t) ->
      holder <> " is mistaken in " <> statement.alias(h) <> ": the fiction says otherwise (" <> statement.alias(t) <> ")"
    Unconfirmed(h) ->
      holder <> " believes " <> statement.alias(h) <> ", which the fiction does not settle"
    Unaware(t) -> holder <> " does not know " <> statement.alias(t)
    WithinReach(h, Some(t)) ->
      holder <> " could find out " <> statement.alias(h) <> ", which is true (" <> statement.alias(t) <> ")"
    WithinReach(h, None) ->
      holder <> " could find out " <> statement.alias(h) <> ", which the fiction does not confirm"
  }
}
