import gleam/int
import gleam/io
import gleam/list
import gleam/order
import gleam/pair
import gleam/set
import gleam/string

pub fn main() {
  let s = set.from_list([3, 1, 2, 3])
  io.println(int.to_string(set.size(s)))
  io.println(string.inspect(set.contains(s, 2)))
  let both = set.intersection(s, set.from_list([2, 3, 4]))
  io.println(string.inspect(list.sort(set.to_list(both), int.compare)))
  let all = set.union(s, set.from_list([9]))
  io.println(int.to_string(set.size(all)))
  io.println(string.inspect(pair.swap(#(1, "a"))))
  io.println(string.inspect(pair.map_first(#(1, "a"), fn(x) { x + 1 })))
  io.println(string.inspect(order.negate(order.Lt)))
  io.println(int.to_string(int.sum([1, 2, 3])))
  io.println(int.to_string(int.product([2, 3, 4])))
  io.println(int.to_string(int.clamp(15, min: 0, max: 10)))
  io.println(string.inspect(int.modulo(-7, 3)))
  io.println(string.inspect(int.remainder(-7, 3)))
  io.println(string.inspect(int.floor_divide(-7, 3)))
  io.println(int.to_string(-7 / 3))
  io.println(int.to_string(-7 % 3))
  io.println(int.to_string(int.max(3, 9)))
  io.println(string.inspect(int.power(2, 10.0)))
  io.println(int.to_string(string.length("héllo")))
  io.println(int.to_string(string.byte_size("héllo")))
  io.println(string.inspect(string.to_graphemes("abc")))
  io.println(int.to_string(5 / 0))
}
