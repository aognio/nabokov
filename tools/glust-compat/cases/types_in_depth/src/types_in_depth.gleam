import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string

pub type Shape {
  Circle(name: String, radius: Float)
  Square(name: String, side: Float)
}

pub type Pair(a, b) {
  Pair(first: a, second: b)
}

pub type Tree(a) {
  Leaf
  Node(left: Tree(a), value: a, right: Tree(a))
}

pub opaque type Meters {
  Meters(Int)
}

pub type Id(kind) {
  Id(Int)
}

pub type User

pub type Lookup =
  List(#(String, Int))

const origin = Pair(first: 0, second: 0)

const shapes = [Circle("c", 1.0), Square("s", 2.0)]

fn meters(n: Int) -> Meters {
  Meters(n)
}

fn add_meters(a: Meters, b: Meters) -> Meters {
  let Meters(x) = a
  let Meters(y) = b
  Meters(x + y)
}

fn insert(tree: Tree(a), x: a, compare: fn(a, a) -> order) -> Tree(a) {
  case tree {
    Leaf -> Node(Leaf, x, Leaf)
    Node(l, v, r) ->
      case compare(x, v) {
        _ if x == v -> tree
        _ -> Node(l, v, insert(r, x, compare))
      }
  }
}

fn to_list(tree: Tree(a)) -> List(a) {
  case tree {
    Leaf -> []
    Node(l, v, r) -> list.flatten([to_list(l), [v], to_list(r)])
  }
}

fn swap(p: Pair(a, b)) -> Pair(b, a) {
  Pair(first: p.second, second: p.first)
}

fn user_id(n: Int) -> Id(User) {
  Id(n)
}

fn lookup(table: Lookup, key: String) -> Option(Int) {
  case list.key_find(table, key) {
    Ok(v) -> Some(v)
    Error(_) -> None
  }
}

pub fn main() -> Nil {
  echo list.map(shapes, fn(s) { s.name })
  echo Pair(..origin, second: 5)
  echo swap(Pair("a", 1))
  let t = list.fold([3, 1, 2, 3], Leaf, fn(acc, x) { insert(acc, x, int.compare) })
  echo to_list(t)
  echo t
  let Meters(total) = add_meters(meters(2), meters(3))
  echo total
  echo user_id(7)
  echo #(lookup([#("a", 1)], "a"), lookup([], "b"))
  let assert [first, ..] = shapes
  echo case first {
    Circle(radius: r, ..) if r >. 0.5 -> "big circle " <> string.inspect(r)
    Circle(..) -> "small circle"
    Square(side:, name:) -> name <> float_text(side)
  }
  echo Square(..Square("x", 1.0), side: 3.0)
  Nil
}

fn float_text(f: Float) -> String {
  string.inspect(f)
}
