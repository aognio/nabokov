//// Line diffs between two revisions of a text (FR-REV-005).
////
//// Myers' O((N+M)D) algorithm: it finds a shortest edit script, so a small
//// change to a long text stays small. Lines are compared exactly. Pure: no
//// I/O, the same inputs always give the same diff.

import gleam/dict.{type Dict}
import gleam/int
import gleam/list
import gleam/order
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
  case list.length(a) > max_lines || list.length(b) > max_lines {
    True -> Error("a text has more than " <> int.to_string(max_lines) <> " lines; too long to compare")
    False -> Ok(between(a, b))
  }
}

/// Parts with at most this many lines (both sides together) go to Myers,
/// which gives a shortest edit script. Larger parts are first split at
/// lines that appear once on each side (patience diff), because Myers here
/// is slow on long texts: Glust copies lists and dicts on every use (Glust
/// issue G0.31), so the classic loops cost far more than they should.
const myers_limit = 400

/// Common first and last lines are kept as they are, then the middle is
/// compared. Every step here uses whole-list functions (zip, take_while,
/// sort, chunk), which Glust runs natively in one pass.
fn between(a: List(String), b: List(String)) -> List(Line) {
  let prefix = common_length(a, b)
  let a_rest = list.drop(a, prefix)
  let b_rest = list.drop(b, prefix)
  let suffix = common_length(list.reverse(a_rest), list.reverse(b_rest))
  let a_mid = list.take(a_rest, list.length(a_rest) - suffix)
  let b_mid = list.take(b_rest, list.length(b_rest) - suffix)
  list.flatten([
    list.map(list.take(a, prefix), Same),
    middle(a_mid, b_mid),
    list.map(list.drop(a_rest, list.length(a_rest) - suffix), Same),
  ])
}

fn common_length(a: List(String), b: List(String)) -> Int {
  list.zip(a, b)
  |> list.take_while(fn(pair) { pair.0 == pair.1 })
  |> list.length
}

fn middle(a: List(String), b: List(String)) -> List(Line) {
  let n = list.length(a)
  let m = list.length(b)
  case n, m {
    0, _ -> list.map(b, Added)
    _, 0 -> list.map(a, Removed)
    _, _ if n + m <= myers_limit -> myers(indexed(a), n, indexed(b), m)
    _, _ ->
      case anchors(a, b) {
        // No line is unique on both sides: there is nothing safe to split
        // at, so the part is shown as removed, then added.
        [] -> list.append(list.map(a, Removed), list.map(b, Added))
        found -> split_at(a, b, found)
      }
  }
}

/// Pairs (position in a, position in b) of lines that appear exactly once
/// in a and once in b, keeping the longest run whose positions rise on
/// both sides, so they can all stay unchanged.
fn anchors(a: List(String), b: List(String)) -> List(#(Int, Int)) {
  list.append(
    list.index_map(a, fn(line, i) { #(line, 0, i) }),
    list.index_map(b, fn(line, j) { #(line, 1, j) }),
  )
  |> list.sort(fn(x, y) {
    case string.compare(x.0, y.0) {
      order.Eq -> int.compare(x.1, y.1)
      other -> other
    }
  })
  |> list.chunk(fn(t) { t.0 })
  |> list.filter_map(fn(group) {
    case group {
      [#(_, 0, i), #(_, 1, j)] -> Ok(#(i, j))
      _ -> Error(Nil)
    }
  })
  |> list.sort(fn(x, y) { int.compare(x.0, y.0) })
  |> rising
}

/// The longest subsequence of pairs whose second value rises (the first
/// already does). O(k^2) over k anchors, using only folds.
fn rising(pairs: List(#(Int, Int))) -> List(#(Int, Int)) {
  // Each entry: #(index, j, length of the best run ending here, previous index)
  let table =
    list.index_fold(pairs, [], fn(acc, pair, index) {
      let #(length, previous) =
        list.fold(acc, #(1, -1), fn(best, entry) {
          let #(other, j, run, _) = entry
          case j < pair.1 && run + 1 > best.0 {
            True -> #(run + 1, other)
            False -> best
          }
        })
      [#(index, pair.1, length, previous), ..acc]
    })
  let best =
    list.fold(table, #(-1, 0), fn(best, entry) {
      case entry.2 > best.1 || { entry.2 == best.1 && entry.0 < best.0 } {
        True -> #(entry.0, entry.2)
        False -> best
      }
    })
  let chosen = chain(table, best.0)
  pairs
  |> list.index_map(fn(pair, index) { #(index, pair) })
  |> list.filter(fn(item) { list.contains(chosen, item.0) })
  |> list.map(fn(item) { item.1 })
}

/// The indexes of the run that ends at `index`, oldest first. The table is
/// newest first and each step back goes to a smaller index, so one fold
/// finds them all. (A recursive walk would copy the table at every step
/// and keep each copy alive, since Rust has no tail calls: G0.31.)
fn chain(table: List(#(Int, Int, Int, Int)), index: Int) -> List(Int) {
  list.fold(table, #(index, []), fn(state, entry) {
    let #(wanted, acc) = state
    case entry.0 == wanted {
      True -> #(entry.3, [entry.0, ..acc])
      False -> state
    }
  }).1
}

/// Keep each anchor line unchanged and compare the parts between them.
fn split_at(a: List(String), b: List(String), found: List(#(Int, Int))) -> List(Line) {
  let count = list.length(found)
  let a_parts = segments(a, list.map(found, fn(p) { p.0 }), count)
  let b_parts = segments(b, list.map(found, fn(p) { p.1 }), count)
  list.zip(a_parts, b_parts)
  |> list.index_map(fn(parts, index) {
    let #(a_part, b_part) = parts
    case index < count {
      // Each part but the last ends with its anchor line, the same on both sides.
      True -> {
        let size_a = list.length(a_part) - 1
        let size_b = list.length(b_part) - 1
        list.append(
          between(list.take(a_part, size_a), list.take(b_part, size_b)),
          list.map(list.drop(a_part, size_a), Same),
        )
      }
      False -> between(a_part, b_part)
    }
  })
  |> list.flatten
}

/// Split `items` after each position in `cuts` (rising), giving
/// `count + 1` parts; a part may be empty only at the end.
fn segments(items: List(String), cuts: List(Int), count: Int) -> List(List(String)) {
  let marks = list.map(cuts, fn(i) { #(i, 1, "") })
  let parts =
    list.append(list.index_map(items, fn(line, i) { #(i, 0, line) }), marks)
    |> list.sort(fn(x, y) {
      case int.compare(x.0, y.0) {
        order.Eq -> int.compare(x.1, y.1)
        other -> other
      }
    })
    |> list.scan(#(0, 0, "", False), fn(state, item) {
      let #(part, _, _, _) = state
      case item.1 {
        // A cut mark closes the current part; it is not a line itself.
        1 -> #(part + 1, part, "", False)
        _ -> #(part, part, item.2, True)
      }
    })
    |> list.filter(fn(state) { state.3 })
    |> list.chunk(fn(state) { state.0 })
    |> list.map(fn(group) { list.map(group, fn(state) { state.2 }) })
  case list.length(parts) < count + 1 {
    True -> list.append(parts, list.repeat([], count + 1 - list.length(parts)))
    False -> parts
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
      let numbered = number(diff)
      let keep = kept(numbered, context)
      let hunks = group(list.zip(numbered, keep))
      string.join(
        ["--- " <> old_label, "+++ " <> new_label, ..list.flat_map(hunks, render_hunk)],
        "\n",
      )
      <> "\n"
    }
  }
}

/// Each line with how many old and new lines come before it.
fn number(diff: List(Line)) -> List(#(Line, Int, Int)) {
  // State: #(line, old lines before it, new lines before it, old after, new after)
  list.scan(diff, #(Same(""), 0, 0, 0, 0), fn(state, l) {
    let #(_, _, _, old, new) = state
    case l {
      Same(_) -> #(l, old, new, old + 1, new + 1)
      Removed(_) -> #(l, old, new, old + 1, new)
      Added(_) -> #(l, old, new, old, new + 1)
    }
  })
  |> list.map(fn(state) { #(state.0, state.1, state.2) })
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

/// Runs of kept lines, each run one hunk.
fn group(items: List(#(#(Line, Int, Int), Bool))) -> List(List(#(Line, Int, Int))) {
  items
  |> list.chunk(fn(item) { item.1 })
  |> list.filter_map(fn(run) {
    case run {
      [#(_, True), ..] -> Ok(list.map(run, fn(item) { item.0 }))
      _ -> Error(Nil)
    }
  })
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
