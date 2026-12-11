import gleam/float
import gleam/int
import gleam/io
import gleam/list
import gleam/string

pub type Item {
  Item(name: String, price: Float, qty: Int)
}

const default_item = Item(name: "none", price: 0.0, qty: 0)

fn add(a: Int, b: Int) -> Int {
  a + b
}

fn total(items: List(Item)) -> Float {
  items
  |> list.map(fn(i) { i.price *. int.to_float(i.qty) })
  |> float.sum
}

fn apply_twice(f: fn(a) -> a, x: a) -> a {
  f(f(x))
}

pub fn main() {
  let add_one = add(1, _)
  io.println(int.to_string(add_one(41)))
  io.println(int.to_string(apply_twice(add(_, 10), 1)))
  let items = [Item("pen", 1.5, 2), Item(name: "ink", price: 3.25, qty: 1)]
  io.println(float.to_string(total(items)))
  io.println(default_item.name)
  let names = list.map(items, fn(i) { i.name })
  io.println(string.join(names, ", "))
  let assert Ok(#(left, right)) = string.split_once("a:b:c", ":")
  io.println(left <> "|" <> right)
  let n: Int = list.length(items)
  assert n == 2
  let doubled = list.map([1, 2, 3], int.multiply(_, 2))
  io.println(string.inspect(doubled))
  let #(evens, odds) = list.partition([1, 2, 3, 4], int.is_even)
  io.println(string.inspect(#(evens, odds)))
  let cheap = list.filter(items, fn(i) { i.price <. 2.0 })
  io.println(string.inspect(list.length(cheap)))
  io.println(float.to_string(float.round(2.6) |> int.to_float))
  io.println(int.to_string(list.fold(list.repeat(3, times: 4), 0, int.add)))
  let words = ["b", "a", "c"]
  io.println(list.sort(words, string.compare) |> string.concat)
  io.println(string.inspect(list.zip([1, 2], ["x", "y"])))
  io.println(string.inspect(list.unique([1, 1, 2])))
  io.println(string.inspect(int.max(3, 7)))
  io.println(string.inspect(list.last([1, 2, 3])))
  io.println(string.inspect(list.reverse([1, 2])))
}
