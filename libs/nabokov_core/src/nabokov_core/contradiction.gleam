//// Contradictions (FR-STM-005): statements in the same world that cannot
//// all hold, and statements that evidence contradicts.
////
//// Three findings, from the statements alone (superseded ones are left
//// out, since a newer statement replaced them):
////
//// - Opposite: one statement says something holds and another, in the same
////   world, about the same subject, predicate and object, says it does
////   not, and their periods overlap. "Marek is loyal to Ilse" in the
////   fiction and "Marek is NOT loyal to Ilse" in the fiction.
//// - Two values: two statements in the same world give different plain
////   values for one subject and predicate, with overlapping periods. "The
////   dinner took place in 2017" and "... in 2019". This MAY be a conflict:
////   some predicates take more than one value, so it is listed for the
////   author to judge, not called an error.
//// - Evidence: a statement that some evidence contradicts.
////
//// Statements in different worlds never conflict: true in the fiction and
//// false in a character's beliefs is the point of worlds (FR-STM-002).
import gleam/int
import gleam/list
import gleam/option.{None, Some}
import gleam/order
import gleam/string
import nabokov_core/dates
import nabokov_core/relationship.{type Evidence}
import nabokov_core/statement.{type Statement, EntityObject, Value}
import nabokov_core/world

pub type Contradiction {
  Opposite(first: Statement, second: Statement)
  TwoValues(first: Statement, second: Statement)
  AgainstEvidence(statement: Statement, evidence: List(Evidence))
}

pub fn kind_code(c: Contradiction) -> String {
  case c {
    Opposite(..) -> "opposite"
    TwoValues(..) -> "two_values"
    AgainstEvidence(..) -> "evidence"
  }
}

/// The statements a finding is about, in number order.
pub fn statements(c: Contradiction) -> List(Statement) {
  case c {
    Opposite(a, b) | TwoValues(a, b) -> [a, b]
    AgainstEvidence(s, _) -> [s]
  }
}

/// What the finding says, in a sentence, with statements named by alias.
pub fn describe(c: Contradiction) -> String {
  case c {
    Opposite(a, b) ->
      statement.alias(a) <> " and " <> statement.alias(b) <> " say opposite things in the same world"
    TwoValues(a, b) ->
      statement.alias(a)
      <> " and "
      <> statement.alias(b)
      <> " give two values for \""
      <> string.replace(a.predicate, "_", " ")
      <> "\" in the same world; this may be a conflict"
    AgainstEvidence(s, evidence) -> {
      let n = list.length(evidence)
      statement.alias(s)
      <> " is contradicted by "
      <> int.to_string(n)
      <> case n {
        1 -> " piece of evidence"
        _ -> " pieces of evidence"
      }
    }
  }
}

/// Every contradiction among the statements: opposites first, then two
/// values, then evidence, each in statement number order.
pub fn find(statements: List(Statement)) -> List(Contradiction) {
  let current =
    statements
    |> list.filter(fn(s) { s.superseded_by == None })
    |> list.sort(fn(a, b) { int.compare(a.number, b.number) })
  let pairs = pairs_of(current)
  let opposite =
    list.filter_map(pairs, fn(p) {
      let #(a, b) = p
      case same_claim(a, b) && a.negated != b.negated {
        True -> Ok(Opposite(a, b))
        False -> Error(Nil)
      }
    })
  let two_values =
    list.filter_map(pairs, fn(p) {
      let #(a, b) = p
      case a.object, b.object {
        Value(x), Value(y) ->
          case
            same_place(a, b)
            && !a.negated
            && !b.negated
            && string.lowercase(x) != string.lowercase(y)
          {
            True -> Ok(TwoValues(a, b))
            False -> Error(Nil)
          }
        _, _ -> Error(Nil)
      }
    })
  let against =
    list.filter_map(current, fn(s) {
      case statement.contradicting(s) {
        [] -> Error(Nil)
        evidence -> Ok(AgainstEvidence(s, evidence))
      }
    })
  list.flatten([opposite, two_values, against])
}

/// Each unordered pair once, the lower number first.
fn pairs_of(items: List(Statement)) -> List(#(Statement, Statement)) {
  case items {
    [] -> []
    [first, ..rest] -> list.append(list.map(rest, fn(other) { #(first, other) }), pairs_of(rest))
  }
}

/// Same world, subject and predicate, at overlapping times.
fn same_place(a: Statement, b: Statement) -> Bool {
  world.code(a.world) == world.code(b.world)
  && a.subject == b.subject
  && a.predicate == b.predicate
  && periods_overlap(a, b)
}

/// The same claim about the same object, whatever the polarity.
fn same_claim(a: Statement, b: Statement) -> Bool {
  same_place(a, b)
  && case a.object, b.object {
    EntityObject(x), EntityObject(y) -> x == y
    Value(x), Value(y) -> string.lowercase(x) == string.lowercase(y)
    _, _ -> False
  }
}

/// Whether two statements' periods can share a day. A missing side is
/// open: a statement with no period holds at every time.
pub fn periods_overlap(a: Statement, b: Statement) -> Bool {
  let #(a_low, a_high) = period(a)
  let #(b_low, b_high) = period(b)
  not_after(a_low, b_high) && not_after(b_low, a_high)
}

fn period(s: Statement) -> #(String, String) {
  let low = case s.valid_from {
    Some(d) -> dates.bounds(d).0
    None -> ""
  }
  let high = case s.valid_to {
    Some(d) -> dates.bounds(d).1
    None -> ""
  }
  #(low, high)
}

fn not_after(low: String, high: String) -> Bool {
  low == "" || high == "" || string.compare(low, high) != order.Gt
}
