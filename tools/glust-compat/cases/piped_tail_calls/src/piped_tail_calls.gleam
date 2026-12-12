// Self tail calls written as the last step of a pipeline must loop too:
// both counts run 50 million rounds (patch 0072).
import gleam/int
import gleam/io
import gleam/string

fn piped_count(n: Int, acc: Int) -> Int {
  case n {
    0 -> acc
    _ -> acc + 1 |> piped_count(n - 1, _)
  }
}

fn piped_first(acc: Int, n: Int) -> Int {
  case n {
    0 -> acc
    _ -> acc + 1 |> piped_first(n - 1)
  }
}

fn piped_steps(items: List(Int), acc: List(Int)) -> List(Int) {
  case items {
    [] -> acc
    [x, ..rest] -> x * 2 |> fn(y) { [y, ..acc] } |> piped_steps(rest, _)
  }
}

pub fn main() {
  io.println(int.to_string(piped_count(50_000_000, 0)))
  io.println(int.to_string(piped_first(0, 50_000_000)))
  io.println(string.inspect(piped_steps([1, 2, 3], [])))
}
