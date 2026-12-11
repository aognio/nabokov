//// Line diffs between two revisions of a text (FR-REV-005).
////
//// Myers' O((N+M)D) algorithm: it finds a shortest edit script, so a small
//// change to a long text stays small. Lines are compared exactly. Pure: no
//// I/O, the same inputs always give the same diff.

import gleam/dict.{type Dict}
import gleam/int
import gleam/list
import gleam/string
import nabokov_core/json.{type Json, JArray, JInt, JObject, JString}

pub type Line {
  Same(String)
  Removed(String)
  Added(String)
}

/// Texts longer than this many lines (each) are not compared, so one huge
/// paste cannot make a diff take minutes.
pub const max_lines = 20_000

/// Split a text into lines. A final newline does not make an extra empty
/// line, and an empty text has no lines.
pub fn lines(text: String) -> List(String) {
  case text {
    "" -> []
    _ -> {
      let parts = string.split(text, "\n")
      case list.last(parts) {
        Ok("") -> list.take(parts, list.length(parts) - 1)
        _ -> parts
      }
    }
  }
}

/// The line diff from `old` to `new`, in order.
pub fn compare(old: String, new: String) -> Result(List(Line), String) {
  let a = lines(old)
  let b = lines(new)
  let n = list.length(a)
  let m = list.length(b)
  case n > max_lines || m > max_lines {
    True -> Error("a text has more than " <> int.to_string(max_lines) <> " lines; too long to compare")
    False -> Ok(myers(indexed(a), n, indexed(b), m))
  }
}

pub fn changed(diff: List(Line)) -> Bool {
  list.any(diff, fn(l) {
    case l {
      Same(_) -> False
      _ -> True
    }
  })
}

/// How many lines were added and removed.
pub fn counts(diff: List(Line)) -> #(Int, Int) {
  list.fold(diff, #(0, 0), fn(acc, l) {
    case l {
      Added(_) -> #(acc.0 + 1, acc.1)
      Removed(_) -> #(acc.0, acc.1 + 1)
      Same(_) -> acc
    }
  })
}

fn indexed(items: List(String)) -> Dict(Int, String) {
  list.index_fold(items, dict.new(), fn(d, item, i) { dict.insert(d, i, item) })
}

fn at(d: Dict(Int, a), key: Int, default: a) -> a {
  case dict.get(d, key) {
    Ok(v) -> v
    Error(Nil) -> default
  }
}

// Myers --------------------------------------------------------------------

fn myers(a: Dict(Int, String), n: Int, b: Dict(Int, String), m: Int) -> List(Line) {
  case n, m {
    0, 0 -> []
    _, _ -> {
      let trace = forward(a, n, b, m, 0, dict.from_list([#(1, 0)]), [])
      backtrack(a, b, trace, n, m, [])
    }
  }
}

/// Run rounds d = 0, 1, ... until the end is reached. `trace` holds the
/// furthest-reaching x per diagonal k as it was at the start of each round,
/// newest first, for the walk back.
fn forward(
  a: Dict(Int, String),
  n: Int,
  b: Dict(Int, String),
  m: Int,
  d: Int,
  v: Dict(Int, Int),
  trace: List(#(Int, Dict(Int, Int))),
) -> List(#(Int, Dict(Int, Int))) {
  let trace = [#(d, v), ..trace]
  case round(a, n, b, m, d, 0 - d, v) {
    #(_, True) -> trace
    #(next, False) -> forward(a, n, b, m, d + 1, next, trace)
  }
}

fn round(
  a: Dict(Int, String),
  n: Int,
  b: Dict(Int, String),
  m: Int,
  d: Int,
  k: Int,
  v: Dict(Int, Int),
) -> #(Dict(Int, Int), Bool) {
  case k > d {
    True -> #(v, False)
    False -> {
      let x = case k == 0 - d || { k != d && at(v, k - 1, -1) < at(v, k + 1, -1) } {
        True -> at(v, k + 1, 0)
        False -> at(v, k - 1, 0) + 1
      }
      let x = snake(a, n, b, m, x, x - k)
      let v = dict.insert(v, k, x)
      case x >= n && x - k >= m {
        True -> #(v, True)
        False -> round(a, n, b, m, d, k + 2, v)
      }
    }
  }
}

fn snake(a: Dict(Int, String), n: Int, b: Dict(Int, String), m: Int, x: Int, y: Int) -> Int {
  case x < n && y < m && at(a, x, "") == at(b, y, "") {
    True -> snake(a, n, b, m, x + 1, y + 1)
    False -> x
  }
}

fn backtrack(
  a: Dict(Int, String),
  b: Dict(Int, String),
  trace: List(#(Int, Dict(Int, Int))),
  x: Int,
  y: Int,
  acc: List(Line),
) -> List(Line) {
  case trace {
    [] -> acc
    [#(d, v), ..rest] -> {
      let k = x - y
      let prev_k = case k == 0 - d || { k != d && at(v, k - 1, -1) < at(v, k + 1, -1) } {
        True -> k + 1
        False -> k - 1
      }
      let prev_x = at(v, prev_k, 0)
      let prev_y = prev_x - prev_k
      let #(x, y, acc) = diagonal(a, x, y, prev_x, prev_y, acc)
      case d > 0 {
        False -> acc
        True -> {
          let acc = case x == prev_x {
            True -> [Added(at(b, y - 1, "")), ..acc]
            False -> [Removed(at(a, x - 1, "")), ..acc]
          }
          backtrack(a, b, rest, prev_x, prev_y, acc)
        }
      }
    }
  }
}

fn diagonal(
  a: Dict(Int, String),
  x: Int,
  y: Int,
  prev_x: Int,
  prev_y: Int,
  acc: List(Line),
) -> #(Int, Int, List(Line)) {
  case x > prev_x && y > prev_y {
    True -> diagonal(a, x - 1, y - 1, prev_x, prev_y, [Same(at(a, x - 1, "")), ..acc])
    False -> #(x, y, acc)
  }
}

// Rendering ------------------------------------------------------------------

/// A unified diff: `@@ -start,count +start,count @@` hunks with `context`
/// unchanged lines around each change, lines marked ` `, `-` or `+`.
/// Nothing at all when the texts are the same.
pub fn unified(diff: List(Line), old_label: String, new_label: String, context: Int) -> String {
  case changed(diff) {
    False -> ""
    True -> {
      let numbered = number(diff, 0, 0, [])
      let keep = kept(numbered, context)
      let hunks = group(list.zip(numbered, keep), [], [])
      string.join(
        ["--- " <> old_label, "+++ " <> new_label, ..list.flat_map(hunks, render_hunk)],
        "\n",
      )
      <> "\n"
    }
  }
}

/// Each line with how many old and new lines come before it.
fn number(diff: List(Line), old: Int, new: Int, acc: List(#(Line, Int, Int))) -> List(#(Line, Int, Int)) {
  case diff {
    [] -> list.reverse(acc)
    [l, ..rest] -> {
      let acc = [#(l, old, new), ..acc]
      case l {
        Same(_) -> number(rest, old + 1, new + 1, acc)
        Removed(_) -> number(rest, old + 1, new, acc)
        Added(_) -> number(rest, old, new + 1, acc)
      }
    }
  }
}

/// Whether each line is within `context` lines of a change.
fn kept(numbered: List(#(Line, Int, Int)), context: Int) -> List(Bool) {
  let is_change = list.map(numbered, fn(t) {
    case t.0 {
      Same(_) -> False
      _ -> True
    }
  })
  let after = distances(is_change)
  let before = list.reverse(distances(list.reverse(is_change)))
  list.map2(after, before, fn(x, y) { x <= context || y <= context })
}

/// For each position, how far back the nearest change is (a large number
/// when there is none).
fn distances(is_change: List(Bool)) -> List(Int) {
  list.reverse(
    list.fold(is_change, #(1_000_000_000, []), fn(acc, c) {
      let d = case c {
        True -> 0
        False -> acc.0 + 1
      }
      #(d, [d, ..acc.1])
    }).1,
  )
}

fn group(
  items: List(#(#(Line, Int, Int), Bool)),
  current: List(#(Line, Int, Int)),
  hunks: List(List(#(Line, Int, Int))),
) -> List(List(#(Line, Int, Int))) {
  case items {
    [] -> list.reverse(close(current, hunks))
    [#(t, True), ..rest] -> group(rest, [t, ..current], hunks)
    [#(_, False), ..rest] -> group(rest, [], close(current, hunks))
  }
}

fn close(current: List(#(Line, Int, Int)), hunks: List(List(#(Line, Int, Int)))) -> List(List(#(Line, Int, Int))) {
  case current {
    [] -> hunks
    _ -> [list.reverse(current), ..hunks]
  }
}

fn render_hunk(hunk: List(#(Line, Int, Int))) -> List(String) {
  let #(old_before, new_before) = case hunk {
    [#(_, o, n), ..] -> #(o, n)
    [] -> #(0, 0)
  }
  let old_count = list.count(hunk, fn(t) {
    case t.0 {
      Added(_) -> False
      _ -> True
    }
  })
  let new_count = list.count(hunk, fn(t) {
    case t.0 {
      Removed(_) -> False
      _ -> True
    }
  })
  let header =
    "@@ -" <> range(old_before, old_count) <> " +" <> range(new_before, new_count) <> " @@"
  [
    header,
    ..list.map(hunk, fn(t) {
      case t.0 {
        Same(s) -> " " <> s
        Removed(s) -> "-" <> s
        Added(s) -> "+" <> s
      }
    })
  ]
}

/// Unified diff ranges: the first line (from 1) and the count; an empty
/// range names the line before it.
fn range(before: Int, count: Int) -> String {
  case count {
    0 -> int.to_string(before) <> ",0"
    1 -> int.to_string(before + 1)
    _ -> int.to_string(before + 1) <> "," <> int.to_string(count)
  }
}

pub fn to_json(diff: List(Line)) -> Json {
  JArray(
    list.map(diff, fn(l) {
      case l {
        Same(s) -> JObject([#("op", JString("same")), #("text", JString(s))])
        Removed(s) -> JObject([#("op", JString("removed")), #("text", JString(s))])
        Added(s) -> JObject([#("op", JString("added")), #("text", JString(s))])
      }
    }),
  )
}

pub fn summary_json(diff: List(Line)) -> Json {
  let #(added, removed) = counts(diff)
  JObject([#("added", JInt(added)), #("removed", JInt(removed))])
}
