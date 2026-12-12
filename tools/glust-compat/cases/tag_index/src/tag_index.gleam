import gleam/dict.{type Dict}
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/order
import gleam/set
import gleam/string
import gleam/string_tree

pub type Fragment {
  Fragment(id: Int, date: String, tags: List(String), text: String)
}

pub type Query {
  Query(all_tags: List(String), from: Option(String), until: Option(String))
}

fn fragments() -> List(Fragment) {
  [
    Fragment(1, "1951-03-02", ["lolita", "motel"], "A neon sign hums."),
    Fragment(2, "1949-11-20", ["pale", "zembla"], "The waxwing slain."),
    Fragment(3, "1951-01-15", ["lolita", "road"], "Miles of asphalt."),
    Fragment(4, "1950-07-04", ["road", "motel"], "A key on a wooden tag."),
    Fragment(5, "1952-05-30", ["zembla", "road"], "A king in exile drives."),
  ]
}

fn index(fs: List(Fragment)) -> Dict(String, List(Int)) {
  use acc, f <- list.fold(fs, dict.new())
  use acc, tag <- list.fold(f.tags, acc)
  dict.upsert(acc, tag, fn(ids) {
    case ids {
      Some(ids) -> [f.id, ..ids]
      None -> [f.id]
    }
  })
}

fn in_range(date: String, q: Query) -> Bool {
  let after = case q.from {
    Some(from) -> string.compare(date, from) != order.Lt
    None -> True
  }
  let before = case q.until {
    Some(until) -> string.compare(date, until) != order.Gt
    None -> True
  }
  after && before
}

fn search(fs: List(Fragment), idx: Dict(String, List(Int)), q: Query) -> List(Fragment) {
  let ids = case q.all_tags {
    [] -> set.from_list(list.map(fs, fn(f) { f.id }))
    [first, ..rest] -> {
      let start = set.from_list(dict.get(idx, first) |> option.from_result |> option.unwrap([]))
      use acc, tag <- list.fold(rest, start)
      let these = case dict.get(idx, tag) {
        Ok(ids) -> set.from_list(ids)
        Error(_) -> set.new()
      }
      set.intersection(acc, these)
    }
  }
  fs
  |> list.filter(fn(f) { set.contains(ids, f.id) && in_range(f.date, q) })
  |> list.sort(fn(a, b) { string.compare(a.date, b.date) })
}

fn render(fs: List(Fragment)) -> String {
  fs
  |> list.map(fn(f) {
    string_tree.from_strings([
      int.to_string(f.id), " ", f.date, " [", string.join(f.tags, ","), "] ", f.text,
    ])
  })
  |> string_tree.join("\n")
  |> string_tree.to_string
}

pub fn main() {
  let fs = fragments()
  let idx = index(fs)
  echo dict.keys(idx) |> list.sort(string.compare)
  echo dict.get(idx, "road") |> option.from_result |> option.map(list.sort(_, int.compare))
  let q1 = Query(["road"], None, None)
  search(fs, idx, q1) |> render |> echo
  let q2 = Query(["road", "motel"], Some("1950-01-01"), Some("1951-12-31"))
  search(fs, idx, q2) |> list.map(fn(f) { f.id }) |> echo
  let q3 = Query([], Some("1951-01-01"), None)
  search(fs, idx, q3) |> list.map(fn(f) { f.id }) |> echo
  let q4 = Query(["nothing"], None, None)
  search(fs, idx, q4) |> list.length |> echo
  let tag_counts =
    dict.to_list(idx)
    |> list.map(fn(p) { #(p.0, list.length(p.1)) })
    |> list.sort(fn(a, b) {
      int.compare(b.1, a.1) |> order.break_tie(string.compare(a.0, b.0))
    })
  echo tag_counts
}
