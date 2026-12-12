import gleam/dict
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

pub type Index =
  dict.Dict(String, List(Int))

pub opaque type Stack(a) {
  Stack(items: List(a), size: Int)
}

pub fn empty() -> Stack(a) {
  Stack([], 0)
}

pub fn push(stack: Stack(a), item: a) -> Stack(a) {
  Stack([item, ..stack.items], stack.size + 1)
}

pub fn pop(stack: Stack(a)) -> Result(#(a, Stack(a)), Nil) {
  case stack.items {
    [] -> Error(Nil)
    [top, ..rest] -> Ok(#(top, Stack(rest, stack.size - 1)))
  }
}

pub type Pair(a, b) {
  Pair(left: a, right: b)
}

pub type Labelled(t) {
  Labelled(label: String, value: t)
  Unlabelled(value: t)
}

fn swap(p: Pair(a, b)) -> Pair(b, a) {
  Pair(p.right, p.left)
}

fn map_value(l: Labelled(a), f: fn(a) -> b) -> Labelled(b) {
  case l {
    Labelled(label, v) -> Labelled(label, f(v))
    Unlabelled(v) -> Unlabelled(f(v))
  }
}

fn index(words: List(String)) -> Index {
  list.index_fold(words, dict.new(), fn(acc, w, i) {
    dict.upsert(acc, w, fn(old) { [i, ..option.unwrap(old, [])] })
  })
}

fn first_long(words: List(String)) -> Option(String) {
  list.find(words, fn(w) { string.length(w) > 4 }) |> option.from_result
}

pub fn main() {
  let s = empty() |> push(1) |> push(2) |> push(3)
  let assert Ok(#(top, s2)) = pop(s)
  echo top
  echo s2.size
  let strs = empty() |> push("a")
  let _ = echo pop(strs) |> result.map(fn(p) { p.0 })
  echo pop(empty()) |> result.is_error

  echo swap(Pair(1, "one"))
  echo map_value(Labelled("n", 4), int.to_string)
  echo map_value(Unlabelled([1, 2]), list.length)

  let idx = index(["a", "b", "a", "c", "a"])
  echo dict.get(idx, "a") |> result.unwrap([])

  let words = ["sea", "harbor", "dawn", "lighthouse"]
  echo first_long(words)
  echo first_long(["a"])
  echo first_long(words) |> option.map(string.uppercase)
  echo option.then(Some(3), fn(x) { case x > 2 { True -> Some(x * 2) False -> None } })
  echo option.or(None, Some(1))
  echo option.values([Some(1), None, Some(3)])
  echo option.all([Some(1), Some(2)])
  echo option.all([Some(1), None])
  echo option.is_some(None)
  let _ = echo result.all([Ok(1), Ok(2)])
  let _ = echo result.all([Ok(1), Error("x"), Error("y")])
  echo result.partition([Ok(1), Error("a"), Ok(2), Error("b")])
  let _ = echo list.try_map(["1", "2", "x"], int.parse)
  let _ = echo list.try_map(["1", "2"], int.parse)
  let _ = echo list.key_find([#("a", 1), #("b", 2)], "b")
  echo result.values([Ok(1), Error(Nil), Ok(3)])
  let _ = echo result.flatten(Ok(Ok(5)))
  echo result.unwrap_both(Error(7))
  let _ = echo result.lazy_or(Error(1), fn() { Ok(2) })
}
