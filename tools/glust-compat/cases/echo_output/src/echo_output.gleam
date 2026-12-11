import gleam/dict
import gleam/io
import gleam/option.{type Option, None, Some}

pub type Tree {
  Leaf
  Node(left: Tree, value: Int, right: Tree)
}

pub type Pair(a, b) {
  Pair(a, b)
}

pub type Point {
  Point(x: Float, y: Float)
}

pub fn main() {
  echo 1
  echo "a\"b\n"
  echo [1, 2]
  echo [72, 105]
  echo #(True, Nil, 1.5)
  echo Node(Leaf, 2, Leaf)
  echo Pair("x", Some(3))
  echo Point(1.0, -2.5) as "point"
  let r: Result(Int, Option(String)) = Error(None)
  echo r
  echo dict.from_list([#(2, "b"), #(1, "a")])
  echo <<104, 105>>
  echo fn(x) { x + 1 }
  let total = [3] |> echo
  io.println("done " <> case total { [n] if n == 3 -> "ok" _ -> "no" })
}
