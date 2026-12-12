import gleam/dict.{type Dict}
import gleam/int
import gleam/io
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string

pub type Tree(a) {
  Leaf
  Node(left: Tree(a), value: a, right: Tree(a))
}

fn insert(t: Tree(Int), x: Int) -> Tree(Int) {
  case t {
    Leaf -> Node(Leaf, x, Leaf)
    Node(l, v, r) if x < v -> Node(insert(l, x), v, r)
    Node(l, v, r) if x > v -> Node(l, v, insert(r, x))
    Node(..) -> t
  }
}

fn fold(t: Tree(a), acc: b, f: fn(b, a) -> b) -> b {
  case t {
    Leaf -> acc
    Node(l, v, r) -> fold(r, f(fold(l, acc, f), v), f)
  }
}

fn depth(t: Tree(a)) -> Int {
  case t {
    Leaf -> 0
    Node(left:, right:, ..) -> 1 + int.max(depth(left), depth(right))
  }
}

// Mutually recursive types.
pub type Block {
  Block(label: String, items: List(Item))
}

pub type Item {
  Text(String)
  Nested(Block)
  Choice(options: List(Block), default: Option(Block))
}

fn count(b: Block) -> Int {
  list.fold(b.items, 1, fn(acc, item) { acc + count_item(item) })
}

fn count_item(i: Item) -> Int {
  case i {
    Text(_) -> 0
    Nested(b) -> count(b)
    Choice(options:, default: Some(d)) -> count(d) + list.fold(options, 0, fn(a, b) { a + count(b) })
    Choice(options:, default: None) -> list.fold(options, 0, fn(a, b) { a + count(b) })
  }
}

pub type Json {
  JNull
  JBool(Bool)
  JInt(Int)
  JStr(String)
  JArr(List(Json))
  JObj(Dict(String, Json))
}

fn encode(j: Json) -> String {
  case j {
    JNull -> "null"
    JBool(True) -> "true"
    JBool(False) -> "false"
    JInt(n) -> int.to_string(n)
    JStr(s) -> "\"" <> string.replace(s, "\"", "\\\"") <> "\""
    JArr(xs) -> "[" <> string.join(list.map(xs, encode), ",") <> "]"
    JObj(d) ->
      "{"
      <> d
      |> dict.to_list
      |> list.sort(fn(a, b) { string.compare(a.0, b.0) })
      |> list.map(fn(p) { encode(JStr(p.0)) <> ":" <> encode(p.1) })
      |> string.join(",")
      <> "}"
  }
}

pub fn main() {
  let t = list.fold([5, 3, 8, 1, 4, 7, 9, 3], Leaf, insert)
  echo fold(t, [], fn(acc, x) { [x, ..acc] }) |> list.reverse
  echo depth(t)
  echo fold(t, 0, fn(a, b) { a + b })
  let strings = fold(t, Leaf, fn(acc, x) { insert(acc, x * 10) })
  echo depth(strings)

  let doc =
    Block("root", [
      Text("intro"),
      Nested(Block("a", [Text("x")])),
      Choice([Block("b", []), Block("c", [Nested(Block("d", []))])], Some(Block("e", []))),
      Choice([], None),
    ])
  echo count(doc)
  echo doc.items |> list.length

  let j =
    JObj(dict.from_list([
      #("name", JStr("Ines \"the\" sailor")),
      #("chapters", JArr([JInt(1), JInt(2), JNull])),
      #("meta", JObj(dict.from_list([#("draft", JBool(True))]))),
    ]))
  io.println(encode(j))
  echo JArr([JBool(False), JArr([])])
  echo Node(Leaf, "x", Leaf)
}
