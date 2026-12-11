//// Recursive custom types: a type that holds itself directly, through an
//// Option, through another type of the same module, or generically; built,
//// matched (also nested and in guards), read, updated and passed as a
//// constructor value. Glust keeps such fields in a Box (patch 0051).

import gleam/int
import gleam/io
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import outline

pub type Tree {
  Leaf
  Node(left: Tree, value: Int, right: Tree)
}

type Chain {
  Chain(head: Int, next: Option(Chain))
}

type Expr {
  Num(Int)
  Add(Expr, Expr)
  Neg(Expr)
  Group(items: List(Expr))
}

type Wrapped {
  Wrapped(shape: Shape, label: String)
}

type Shape {
  Point
  Inside(Wrapped)
}

type Rose(a) {
  Rose(value: a, children: List(Rose(a)), first: Option(Rose(a)))
}

const small: Tree = Node(Leaf, 5, Leaf)

fn insert(tree: Tree, x: Int) -> Tree {
  case tree {
    Leaf -> Node(Leaf, x, Leaf)
    Node(l, v, r) if x < v -> Node(insert(l, x), v, r)
    Node(l, v, r) -> Node(l, v, insert(r, x))
  }
}

fn to_list(tree: Tree) -> List(Int) {
  case tree {
    Leaf -> []
    Node(l, v, r) -> list.flatten([to_list(l), [v], to_list(r)])
  }
}

fn shape(tree: Tree) -> String {
  case tree {
    Leaf -> "empty"
    Node(Leaf, v, Leaf) -> "single " <> int.to_string(v)
    Node(Node(_, a, _), v, Leaf) if a < v -> "left-leaning"
    Node(l, _, _) if l == Leaf -> "right only"
    Node(..) -> "full"
  }
}

fn chain_sum(c: Chain) -> Int {
  case c.next {
    None -> c.head
    Some(rest) -> c.head + chain_sum(rest)
  }
}

fn chain_len(c: Chain) -> Int {
  case c {
    Chain(_, None) -> 1
    Chain(_, Some(Chain(_, None))) -> 2
    Chain(_, Some(rest)) -> 1 + chain_len(rest)
  }
}

fn eval(e: Expr) -> Int {
  case e {
    Num(n) -> n
    Add(a, b) -> eval(a) + eval(b)
    Neg(Neg(inner)) -> eval(inner)
    Neg(inner) -> 0 - eval(inner)
    Group(items) -> list.fold(items, 0, fn(acc, item) { acc + eval(item) })
  }
}

fn rename(w: Wrapped, label: String) -> Wrapped {
  Wrapped(..w, label: label)
}

fn deepen(w: Wrapped) -> Wrapped {
  Wrapped(Inside(w), w.label <> "+")
}

fn layers(w: Wrapped) -> Int {
  case w.shape {
    Point -> 1
    Inside(inner) -> 1 + layers(inner)
  }
}

fn rose_size(r: Rose(a)) -> Int {
  list.fold(r.children, 1, fn(acc, c) { acc + rose_size(c) })
}

fn first_value(r: Rose(a)) -> Option(a) {
  case r.first {
    Some(f) -> Some(f.value)
    None -> None
  }
}

pub fn main() -> Nil {
  let t = list.fold([5, 3, 8, 1, 4], Leaf, insert)
  io.println(to_list(t) |> list.map(int.to_string) |> string.join(","))
  io.println(shape(t))
  io.println(shape(Leaf))
  io.println(shape(small))
  io.println(shape(insert(small, 2)))
  io.println(shape(insert(small, 9)))

  let c = Chain(1, Some(Chain(2, Some(Chain(3, None)))))
  io.println(int.to_string(chain_sum(c)) <> " " <> int.to_string(chain_len(c)))

  let e = Add(Num(2), Neg(Neg(Group([Num(1), Num(4), Neg(Num(3))]))))
  io.println(int.to_string(eval(e)))
  io.println(
    list.map([Num(1), Num(2)], Neg)
    |> list.map(eval)
    |> list.map(int.to_string)
    |> string.join(","),
  )

  let w2 = deepen(deepen(Wrapped(Point, "a")))
  let renamed = rename(w2, "z")
  io.println(
    int.to_string(layers(w2))
    <> " "
    <> w2.label
    <> " "
    <> renamed.label
    <> " "
    <> int.to_string(layers(renamed)),
  )
  let Wrapped(s, l) = w2
  let inner_label = case s {
    Inside(inner) -> inner.label
    Point -> "point"
  }
  io.println(l <> " " <> inner_label)

  let assert Node(Node(_, x, _), _, _) = t
  io.println(int.to_string(x))

  let described = case [t, Leaf] {
    [Node(left, v, _), ..rest] ->
      int.to_string(v)
      <> " "
      <> int.to_string(list.length(to_list(left)))
      <> " "
      <> int.to_string(list.length(rest))
    _ -> "none"
  }
  io.println(described)

  let r =
    Rose(1, [Rose(2, [], None), Rose(3, [Rose(4, [], None)], None)], Some(Rose(9, [], None)))
  let first = case first_value(r) {
    Some(v) -> int.to_string(v)
    None -> "none"
  }
  io.println(int.to_string(rose_size(r)) <> " " <> first)

  let o = outline.Part("one", outline.Part("two", outline.End))
  let second = case o {
    outline.Part(_, outline.Part(t, _)) -> t
    _ -> "?"
  }
  io.println(string.join(outline.titles(o), "/") <> " " <> second)
}
