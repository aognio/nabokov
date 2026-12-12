import gleam/int
import gleam/list
import gleam/string
import gleam/string_tree

fn adder(n: Int) -> fn(Int) -> Int {
  fn(x) { x + n }
}

fn scale(x: Int, by factor: Int, plus offset: Int) -> Int {
  x * factor + offset
}

fn twice(f: fn(a) -> a) -> fn(a) -> a {
  fn(x) { f(f(x)) }
}

fn compose(f: fn(a) -> b, g: fn(b) -> c) -> fn(a) -> c {
  fn(x) { g(f(x)) }
}

pub fn main() -> Nil {
  echo 5 |> adder(10)
  echo 5 |> scale(by: 2, plus: 1)
  echo 5 |> scale(plus: 1, by: 3)
  echo 3 |> scale(10, by: _, plus: 0)
  echo "a" |> string.append("b") |> string.append("c", _)
  echo 1 |> twice(adder(5))
  echo [1, 2, 3] |> list.map(compose(adder(1), int.to_string)) |> string.join("-")
  let inc = adder(1)
  echo [1, 2] |> list.map(inc) |> list.map(twice(inc))
  echo { 1 |> adder(2) } * 10
  let pipeline = fn(s) { s |> string.trim |> string.uppercase }
  echo pipeline("  hi ")
  echo string_tree.new()
    |> string_tree.append("a")
    |> string_tree.prepend("<")
    |> string_tree.append_tree(string_tree.from_strings(["b", "c"]))
    |> string_tree.append(">")
    |> string_tree.to_string
  echo string_tree.from_string("abc") |> string_tree.reverse |> string_tree.to_string
  echo string_tree.byte_size(string_tree.from_strings(["é", "a"]))
  echo string_tree.join([string_tree.from_string("x"), string_tree.from_string("y")], ", ") |> string_tree.to_string
  echo string_tree.split(string_tree.from_string("a,b"), ",") |> list.map(string_tree.to_string)
  echo string_tree.is_equal(string_tree.from_strings(["a", "b"]), string_tree.from_string("ab"))
  echo string_tree.lowercase(string_tree.from_string("AbC")) |> string_tree.to_string
  Nil
}
