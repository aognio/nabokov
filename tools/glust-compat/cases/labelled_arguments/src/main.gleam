// Records built with positional, labelled and mixed arguments.
import gleam/int
import gleam/io

pub type Point {
  Point(x: Int, y: Int, label: String)
}

fn show(p: Point) -> String {
  p.label <> " " <> int.to_string(p.x) <> " " <> int.to_string(p.y)
}

pub fn main() {
  io.println(show(Point(1, 2, "positional")))
  io.println(show(Point(label: "labelled", y: 4, x: 3)))
  io.println(show(Point(5, label: "mixed", y: 6)))
  io.println(show(Point(7, 8, label: "last")))
}
