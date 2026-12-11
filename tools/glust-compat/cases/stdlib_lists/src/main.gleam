// gleam/list, gleam/int and gleam/option functions added in patch 0033,
// called the way Gleam's docs show them, with labels, on custom types too.
import gleam/int
import gleam/io
import gleam/list
import gleam/option.{None, Some}
import gleam/string

pub type Scene {
  Scene(chapter: Int, title: String)
}

fn ints(xs: List(Int)) -> String {
  "[" <> string.join(list.map(xs, with: int.to_string), ",") <> "]"
}

pub fn main() {
  let scenes = [Scene(1, "a"), Scene(1, "b"), Scene(2, "c"), Scene(1, "a")]
  io.println(int.to_string(list.count(scenes, where: fn(s) { s.chapter == 1 })))
  io.println(int.to_string(list.length(list.unique(scenes))))
  list.chunk(scenes, by: fn(s) { s.chapter })
  |> list.map(fn(run) { int.to_string(list.length(run)) })
  |> string.join("-")
  |> io.println
  let #(first, rest) = list.partition(scenes, with: fn(s) { s.chapter == 2 })
  io.println(int.to_string(list.length(first)) <> " " <> int.to_string(list.length(rest)))
  io.println(ints(list.range(from: 3, to: 1)))
  io.println(ints(list.scan(over: [1, 2, 3], from: 100, with: int.add)))
  io.println(ints(list.index_map([5, 5, 5], with: fn(x, i) { x * i })))
  io.println(ints(list.map2([1, 2, 3], [10, 20], with: int.add)))
  io.println(int.to_string(list.fold(over: [1, 2, 3], from: 0, with: int.add)))
  io.println(int.to_string(list.fold_right([1, 2, 3], 0, fn(acc, x) { acc * 10 + x })))
  case list.try_map(["1", "x"], with: int.parse) {
    Ok(_) -> io.println("all parsed")
    Error(Nil) -> io.println("one failed")
  }
  case list.reduce([3, 9, 2], with: int.max), list.max([3, 9, 2], with: int.compare) {
    Ok(a), Ok(b) -> io.println(int.to_string(a) <> " " <> int.to_string(b))
    _, _ -> io.println("empty")
  }
  let kw = [#("tone", "dark"), #("pov", "first")]
  case list.key_find(kw, find: "pov") {
    Ok(v) -> io.println(v)
    Error(Nil) -> io.println("none")
  }
  io.println(int.to_string(list.length(list.key_set(kw, "tone", "light"))))
  io.println(ints(list.flatten(list.sized_chunk([1, 2, 3, 4, 5], into: 2))))
  io.println(ints(list.take_while([1, 2, 5, 1], satisfying: fn(x) { x < 3 })))
  io.println(ints(list.intersperse([1, 2, 3], with: 0)))
  io.println(int.to_string(list.length(list.window_by_2([1, 2, 3]))))
  io.println(ints(list.prepend([2, 3], this: 1)))
  io.println(ints(list.drop([1, 2, 3], up_to: 1)) <> ints(list.take(from: [1, 2, 3], up_to: 1)))
  // int
  io.println(int.to_string(int.sum([1, 2, 3])) <> " " <> int.to_string(int.product([2, 3])))
  case int.modulo(-13, by: 4), int.floor_divide(-7, by: 2), int.to_base_string(255, 16) {
    Ok(m), Ok(d), Ok(h) -> io.println(int.to_string(m) <> " " <> int.to_string(d) <> " " <> h)
    _, _, _ -> io.println("int error")
  }
  case int.digits(234, 10), int.base_parse("ff", 16) {
    Ok(ds), Ok(n) -> io.println(ints(ds) <> " " <> int.to_string(n))
    _, _ -> io.println("digits error")
  }
  io.println(case int.is_even(4), int.is_odd(4) {
    True, False -> "even"
    _, _ -> "odd"
  })
  // option
  case option.all([Some(1), Some(2)]), option.values([Some(1), None, Some(3)]) {
    Some(xs), ys -> io.println(ints(xs) <> ints(ys))
    None, _ -> io.println("none")
  }
  io.println(int.to_string(option.lazy_unwrap(None, or: fn() { 7 })))
  io.println(int.to_string(option.unwrap(option.map(Some(1), with: fn(x) { x + 1 }), or: 0)))
  case option.to_result(None, "missing") {
    Ok(_) -> io.println("found")
    Error(e) -> io.println(e)
  }
}
