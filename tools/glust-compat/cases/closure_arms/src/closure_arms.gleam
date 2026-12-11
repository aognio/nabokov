import gleam/int
import gleam/io

pub type Tree {
  Node(left: Tree, value: Int)
  Leaf
}

fn pick(name: String) -> fn(Int) -> Int {
  case name {
    "double" -> fn(x) { x * 2 }
    "inc" -> fn(x) { x + 1 }
    _ -> fn(x) { x }
  }
}

fn adder(n: Int) -> fn(Int) -> Int {
  case n > 0 {
    True -> fn(x) { x + n }
    False -> pick("none")
  }
}

fn from_tree(t: Tree) -> fn(Int) -> Int {
  case t {
    Node(_, v) -> fn(x) { x + v }
    Leaf -> fn(x) { x }
  }
}

fn constant_or(flag: Bool, value: a) -> fn(a) -> a {
  case flag {
    True -> fn(_) { value }
    False -> fn(x) { x }
  }
}

fn twice(f: fn(Int) -> Int, pick_first: Bool) -> fn(Int) -> Int {
  case pick_first {
    True -> f
    False -> fn(x) { f(f(x)) }
  }
}

pub fn main() {
  io.println(int.to_string(pick("double")(5)) <> " " <> int.to_string(pick("inc")(5)))
  io.println(int.to_string(adder(3)(1)) <> " " <> int.to_string(adder(0)(1)))
  let f = case 1 > 0 {
    True -> fn(x: Int) { x * 10 }
    False -> fn(x: Int) { x }
  }
  io.println(int.to_string(f(2)) <> " " <> int.to_string(from_tree(Node(Leaf, 4))(1)))
  io.println(constant_or(True, "kept")("given") <> " " <> constant_or(False, "kept")("given"))
  io.println(int.to_string(twice(pick("inc"), True)(0)) <> " " <> int.to_string(twice(adder(5), False)(0)))
}
