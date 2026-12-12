import gleam/int
import gleam/list
import gleam/string

pub type Bag {
  Bag(name: String, items: List(Int))
}

pub type Chain {
  Link(values: List(Float), next: Chain)
  End
}

fn apply(x: a, f: fn(a) -> b) -> b {
  f(x)
}

fn first_two(bags: List(Bag)) -> String {
  case bags {
    [Bag(name:, items: [a, ..]), Bag(items: [b, c, ..], ..), ..] ->
      apply(name, fn(n) { n <> int.to_string(a + b + c) })
    [Bag(name:, items: []), ..] -> name <> " empty"
    _ -> "?"
  }
}

pub fn main() -> Nil {
  echo case #([1, 2], "x") {
    #([a, ..rest], s) -> list.map(rest, fn(r) { s <> int.to_string(a + r) })
    _ -> []
  }
  echo case Ok([3, 4]) {
    Ok([a, b]) -> apply(a, fn(x) { x * b })
    Ok(_) -> 0
    Error(Nil) -> -1
  }
  echo first_two([Bag("p", [1]), Bag("q", [10, 20, 30])])
  echo first_two([Bag("e", []), Bag("q", [])])
  echo case [[1, 2], [3]] {
    [[a, ..inner], [b], ..] -> list.map(inner, fn(i) { i + a + b })
    _ -> []
  }
  echo case [1, 2, 3] {
    [x, ..] as all -> list.map(all, fn(y) { y * x }) |> list.append([list.length(all)])
    [] -> []
  }
  echo case Link([1.5, 2.5], Link([], End)) {
    Link(values: [v, ..], next: Link(values: [], ..)) -> apply(v, fn(f) { f *. 2.0 })
    _ -> 0.0
  }
  echo case [#("a", [1, 2]), #("b", [3])] {
    [#(k, [n, ..]), ..others] -> list.map(others, fn(o) { k <> o.0 <> int.to_string(n) })
    _ -> []
  }
  echo case ["x", "y"] {
    ["x" as first, second] -> apply(second, fn(s) { string.repeat(first, 2) <> s })
    _ -> ""
  }
  echo case [[True]] {
    [[flag]] -> apply(1, fn(n) { case flag { True -> n False -> 0 } })
    _ -> 0
  }
  Nil
}
