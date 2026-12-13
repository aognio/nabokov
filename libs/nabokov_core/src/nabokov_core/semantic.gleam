//// Search by meaning (N12.3, FR-SRCH-007; ADR 0014): the pure part.
////
//// An embedding model turns a text into a vector of numbers; texts that
//// mean similar things get vectors that point the same way. The app keeps
//// one vector per artifact and model, and ranks them against the vector of
//// a query by cosine similarity: 1 for the same direction, 0 for none in
//// common, -1 for the opposite. Rows for an older revision of an artifact
//// are stale: they are left out until the artifact is embedded again.
////
//// Vectors are stored as text, numbers separated by single spaces, so the
//// store needs nothing beyond plain columns.

import gleam/float
import gleam/int
import gleam/list
import gleam/order
import gleam/result
import gleam/string

/// The most characters of an artifact that are embedded: its title, an
/// empty line, and the start of its content.
pub const max_text = 8000

/// The most hits a search by meaning shows.
pub const max_limit = 100

pub const default_limit = 10

/// One artifact's vector, for the revision it was made from.
pub type Entry {
  Entry(artifact_id: String, revision: Int, vector: List(Float))
}

/// An artifact found by meaning, with its cosine similarity to the query.
pub type Hit {
  Hit(artifact_id: String, score: Float)
}

/// The text embedded for an artifact.
pub fn text_of(title: String, content: String) -> String {
  string.slice(title <> "\n\n" <> content, 0, max_text)
}

pub fn encode(vector: List(Float)) -> String {
  vector |> list.map(float.to_string) |> string.join(" ")
}

/// The vector stored as text; an error for anything that is not a list of
/// numbers.
pub fn decode(stored: String) -> Result(List(Float), Nil) {
  case string.trim(stored) {
    "" -> Error(Nil)
    s ->
      string.split(s, " ")
      |> list.try_map(fn(part) {
        case float.parse(part) {
          Ok(f) -> Ok(f)
          Error(Nil) -> int.parse(part) |> result.map(int.to_float)
        }
      })
  }
}

/// Cosine similarity of two vectors of the same length; an error when the
/// lengths differ or either vector is all zeros.
pub fn cosine(a: List(Float), b: List(Float)) -> Result(Float, Nil) {
  case list.length(a) == list.length(b) {
    False -> Error(Nil)
    True -> {
      let dot = list.fold(list.zip(a, b), 0.0, fn(acc, p) { acc +. p.0 *. p.1 })
      let norm_a = list.fold(a, 0.0, fn(acc, x) { acc +. x *. x })
      let norm_b = list.fold(b, 0.0, fn(acc, x) { acc +. x *. x })
      case norm_a == 0.0 || norm_b == 0.0 {
        True -> Error(Nil)
        False -> {
          use na <- result.try(float.square_root(norm_a))
          use nb <- result.try(float.square_root(norm_b))
          Ok(float.clamp(dot /. { na *. nb }, -1.0, 1.0))
        }
      }
    }
  }
}

/// The `limit` entries closest in meaning to `query`, best first. Ties keep
/// the order of `entries`. Entries with nothing in common with the query
/// (a score of 0 or less) or whose vector cannot be compared (another
/// length, all zeros) are left out.
pub fn rank(query: List(Float), entries: List(Entry), limit: Int) -> List(Hit) {
  entries
  |> list.filter_map(fn(e) {
    cosine(query, e.vector) |> result.map(fn(score) { Hit(e.artifact_id, score) })
  })
  |> list.filter(fn(h) { h.score >. 0.0 })
  |> list.sort(fn(x, y) { order.negate(float.compare(x.score, y.score)) })
  |> list.take(limit)
}

/// A score with three decimals, such as 0.873 or -0.250.
pub fn score_text(score: Float) -> String {
  let thousandths = float.round(score *. 1000.0)
  let sign = case thousandths < 0 {
    True -> "-"
    False -> ""
  }
  let n = int.absolute_value(thousandths)
  sign
  <> int.to_string(n / 1000)
  <> "."
  <> string.pad_start(int.to_string(n % 1000), 3, "0")
}
