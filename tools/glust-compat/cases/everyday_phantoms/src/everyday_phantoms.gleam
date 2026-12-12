import gleam/int
import gleam/io
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import stage.{type Draft, type Final, type Text}

pub type Pair(a, b) {
  Pair(first: a, second: b)
}

pub fn swap(p: Pair(a, b)) -> Pair(b, a) {
  Pair(p.second, p.first)
}

pub fn map_first(p: Pair(a, b), f: fn(a) -> c) -> Pair(c, b) {
  Pair(..p, first: f(p.first))
}

fn traverse(items: List(a), f: fn(a) -> Result(b, e)) -> Result(List(b), e) {
  case items {
    [] -> Ok([])
    [x, ..rest] -> {
      use y <- result.try(f(x))
      use ys <- result.map(traverse(rest, f))
      [y, ..ys]
    }
  }
}

fn compose(f: fn(a) -> b, g: fn(b) -> c) -> fn(a) -> c {
  fn(x) { g(f(x)) }
}

fn twice(f: fn(a) -> a) -> fn(a) -> a {
  compose(f, f)
}

fn first_some(items: List(Option(a))) -> Option(a) {
  case items {
    [] -> None
    [Some(x), ..] -> Some(x)
    [None, ..rest] -> first_some(rest)
  }
}

fn group_by_length(words: List(String)) -> List(#(Int, List(String))) {
  words
  |> list.fold([], fn(acc, w) {
    let n = string.length(w)
    case list.key_find(acc, n) {
      Ok(ws) -> list.key_set(acc, n, [w, ..ws])
      Error(Nil) -> [#(n, [w]), ..acc]
    }
  })
  |> list.map(fn(entry) { #(entry.0, list.reverse(entry.1)) })
  |> list.sort(fn(a, b) { int.compare(a.0, b.0) })
}

pub fn main() -> Nil {
  echo stage.draft("  hello  ") |> stage.finish |> stage.publish
  let drafts: List(Text(Draft)) = [stage.draft(" a "), stage.draft("bb")]
  let finals: List(Text(Final)) = list.map(drafts, stage.finish)
  echo list.map(drafts, stage.length)
  echo list.map(finals, stage.length)
  echo finals
  let p = Pair(1, "one")
  echo swap(p)
  echo map_first(p, int.to_string) |> swap
  echo traverse(["1", "2", "3"], int.parse)
  echo traverse(["1", "x", "3"], int.parse)
  let nested: Result(List(Option(Int)), String) = Ok([Some(1), None, Some(3)])
  echo nested |> result.map(option.values)
  echo first_some([None, Some("b"), Some("c")])
  echo first_some([])
  let add_one = fn(x) { x + 1 }
  echo twice(add_one)(5)
  echo twice(twice(fn(s) { s <> "!" }))("hi")
  let shout = compose(string.uppercase, fn(s) { s <> "?" })
  echo list.map(["a", "b"], shout)
  echo group_by_length(["to", "be", "or", "not", "too", "x"])
  let pairs = list.map([1, 2, 3], fn(n) { Pair(n, n * n) })
  echo list.map(pairs, swap) |> list.map(fn(q) { q.first })
  io.println("done")
}
