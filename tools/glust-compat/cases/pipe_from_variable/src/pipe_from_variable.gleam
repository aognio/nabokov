// A pipeline that starts from a variable, with the variable used again
// afterwards. Rust must not move the variable into the pipeline.
import gleam/int
import gleam/io
import gleam/list

pub type Pair {
  Pair(name: String, items: List(Int))
}

fn evens_and_odds(items: List(Int)) -> String {
  let evens = items |> list.filter(fn(i) { i % 2 == 0 }) |> list.length
  let odds = items |> list.filter(fn(i) { i % 2 == 1 }) |> list.length
  int.to_string(evens) <> "/" <> int.to_string(odds) <> " of " <> int.to_string(list.length(items))
}

fn from_field(p: Pair) -> String {
  let total = p.items |> list.fold(0, int.add)
  p.name <> " " <> int.to_string(total) <> " " <> int.to_string(list.length(p.items))
}

pub fn main() {
  io.println(evens_and_odds([1, 2, 3, 4, 5]))
  io.println(from_field(Pair("sum", [1, 2, 3])))
}
