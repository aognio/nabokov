import gleam/io
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string.{inspect}

pub type Point {
  Point(x: Int, y: Int)
}

pub type Shape(a) {
  Dot(at: Point)
  Tagged(label: a, inner: Option(Shape(a)))
}

pub fn main() {
  io.println(string.inspect(1))
  io.println(string.inspect(1.5))
  io.println(string.inspect(2.0))
  io.println(string.inspect("hi\n\"x\""))
  io.println(string.inspect(True))
  io.println(inspect(Nil))
  io.println(string.inspect([1, 2, 3]))
  io.println(string.inspect(Some(#(1, "a"))))
  io.println(string.inspect(Point(x: 1, y: 2)))
  io.println(string.inspect(Tagged("t", Some(Dot(Point(3, 4))))))
  io.println(string.inspect(Ok([None, Some(2)])))
  [Point(5, 6), Point(7, 8)]
  |> list.map(string.inspect)
  |> string.join(" ")
  |> io.println
  let r: Result(Int, String) = Error("no")
  let back = io.debug(r)
  io.println(string.inspect(back == r))
  [Point(9, 9)] |> list.map(io.debug) |> list.length |> string.inspect |> io.println
}
