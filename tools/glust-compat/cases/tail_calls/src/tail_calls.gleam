// Gleam loops by recursion. Self tail calls must not use the stack: the
// count runs 50 million rounds, and the list walk must not keep a copy of
// the list per round.
import gleam/int
import gleam/io

pub fn count(n: Int, acc: Int) -> Int {
  case n {
    0 -> acc
    _ -> count(n - 1, acc + 1)
  }
}

pub fn sum_list(xs: List(Int), acc: Int) -> Int {
  case xs {
    [] -> acc
    [x, ..rest] -> sum_list(rest, acc + x)
  }
}

pub fn build(n: Int, acc: List(Int)) -> List(Int) {
  case n {
    0 -> acc
    _ -> {
      let n = n - 1
      build(n, [n + 1, ..acc])
    }
  }
}

pub fn last(xs: List(a), _unused: Int) -> Result(a, Nil) {
  case xs {
    [] -> Error(Nil)
    [x] -> Ok(x)
    [_, ..rest] -> last(rest, 0)
  }
}

pub fn find_first(xs: List(a), keep: fn(a) -> Bool) -> Result(a, Nil) {
  case xs {
    [] -> Error(Nil)
    [x, ..rest] ->
      case keep(x) {
        True -> Ok(x)
        False -> find_first(rest, keep)
      }
  }
}

pub fn halve(n: Int, steps: Int) -> Int {
  let assert True = n >= 0
  case n <= 1 {
    True -> steps
    False -> halve(n / 2, steps + 1)
  }
}

pub fn main() {
  io.println(int.to_string(count(50_000_000, 0)))
  io.println(int.to_string(sum_list(build(20_000, []), 0)))
  let assert Ok(l) = last([1, 2, 3], 0)
  io.println(int.to_string(l))
  let assert Ok(f) = find_first([1, 4, 9], fn(x) { x > 3 })
  io.println(int.to_string(f))
  io.println(int.to_string(halve(1024, 0)))
}
