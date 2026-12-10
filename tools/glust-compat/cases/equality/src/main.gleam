import gleam/io
import gleam/option.{type Option, None, Some}

pub type Tree {
  Leaf(Int)
  Node(List(Tree))
}

pub type Box(a) {
  Box(value: a, note: Option(String))
}

pub type Point {
  Point(x: Float, y: Float)
}

fn say(label: String, b: Bool) -> Nil {
  case b {
    True -> io.println(label <> ": equal")
    False -> io.println(label <> ": different")
  }
}

pub fn main() {
  say("tree", Node([Leaf(1), Node([])]) == Node([Leaf(1), Node([])]))
  say("tree 2", Node([Leaf(1)]) == Node([Leaf(2)]))
  say("generic", Box(Leaf(3), Some("x")) == Box(Leaf(3), Some("x")))
  say("generic 2", Box(1, None) != Box(1, Some("y")))
  say("record", Point(1.5, 2.0) == Point(x: 1.5, y: 2.0))
}
