import gleam/io
import gleam/int

fn sum(xs: List(Int)) -> Int {
  case xs {
    [] -> 0
    [x, ..rest] -> x + sum(rest)
  }
}

fn pairs(xs: List(String)) -> String {
  case xs {
    [a, b, ..] -> a <> "+" <> b
    [a] -> a
    [] -> "empty"
  }
}

fn count(xs: List(String)) -> Int {
  case xs {
    [] -> 0
    all -> length(all)
  }
}

fn length(xs: List(a)) -> Int {
  case xs {
    [] -> 0
    [_, ..rest] -> 1 + length(rest)
  }
}

pub fn main() {
  io.println(int.to_string(sum([1, 2, 3, 4])))
  io.println(pairs(["p", "q", "r"]))
  io.println(pairs(["solo"]))
  io.println(int.to_string(count(["a", "b", "c"])))
  let assert [head, ..] = [9, 8]
  io.println(int.to_string(head))
}
