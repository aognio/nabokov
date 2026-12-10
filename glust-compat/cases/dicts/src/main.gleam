import gleam/io
import gleam/dict
import gleam/int

pub fn main() {
  let d = dict.new() |> dict.insert("a", 1) |> dict.insert("b", 2)
  case dict.get(d, "b") {
    Ok(v) -> io.println(int.to_string(v))
    Error(_) -> io.println("none")
  }
  io.println(int.to_string(dict.size(d)))
}
