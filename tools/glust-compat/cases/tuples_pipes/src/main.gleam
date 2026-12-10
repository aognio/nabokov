import gleam/io
import gleam/list
import gleam/int
import gleam/string

pub fn main() {
  let #(a, b) = #("left", 2)
  io.println(a <> int.to_string(b))
  [3, 1, 2]
  |> list.map(fn(x) { x * 2 })
  |> list.filter(fn(x) { x > 2 })
  |> list.map(int.to_string)
  |> string.concat
  |> io.println
  let add = fn(x) { fn(y) { x + y } }
  io.println(int.to_string(add(2)(3)))
}
