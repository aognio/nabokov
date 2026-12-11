import gleam/dict
import gleam/int
import gleam/io
import gleam/list
import gleam/string

pub fn main() {
  let d = dict.from_list([#("pear", 3), #("apple", 1), #("fig", 2)])
  // Gleam does not promise an order for dict keys, so sort them.
  io.println(string.join(list.sort(dict.keys(d), string.compare), ","))
  io.println(string.inspect(d))
  io.println(string.inspect(dict.filter(d, fn(_, v) { v > 1 }) |> dict.size))
  io.println(string.inspect(list.intersperse([1, 2, 3], 0)))
  io.println(string.inspect(list.window_by_2([1, 2, 3])))
  io.println(string.inspect(list.sized_chunk([1, 2, 3, 4, 5], into: 2)))
  io.println(string.inspect(list.chunk([1, 1, 2, 3, 3], by: fn(x) { x })))
  io.println(string.inspect(list.repeat("ab", times: 3)))
  io.println(string.reverse("gleam"))
  io.println(int.to_base16(255))
  io.println(string.inspect(list.take_while([1, 2, 5, 1], fn(x) { x < 3 })))
  io.println(string.inspect(list.find([1, 4, 9], fn(x) { x > 3 })))
  io.println(string.inspect(list.count([1, 2, 3, 4], fn(x) { int.is_even(x) })))
  io.println(string.inspect(list.sort(["b", "C", "a"], string.compare)))
  io.println(string.inspect(list.transpose([[1, 2, 3], [101, 102]])))
}
