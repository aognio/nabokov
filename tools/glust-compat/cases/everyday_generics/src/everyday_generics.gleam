import gleam/int
import gleam/io
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

pub type Tree(a) {
  Leaf
  Node(left: Tree(a), value: a, right: Tree(a))
}

pub type Rule {
  Rule(name: String, check: fn(String) -> Bool)
}

pub type Box(a) {
  Box(value: a, label: Option(String))
}

fn insert(tree: Tree(Int), x: Int) -> Tree(Int) {
  case tree {
    Leaf -> Node(Leaf, x, Leaf)
    Node(l, v, r) if x < v -> Node(insert(l, x), v, r)
    Node(l, v, r) -> Node(l, v, insert(r, x))
  }
}

fn map_tree(tree: Tree(a), f: fn(a) -> b) -> Tree(b) {
  case tree {
    Leaf -> Leaf
    Node(l, v, r) -> Node(map_tree(l, f), f(v), map_tree(r, f))
  }
}

fn to_list(tree: Tree(a)) -> List(a) {
  case tree {
    Leaf -> []
    Node(l, v, r) -> list.flatten([to_list(l), [v], to_list(r)])
  }
}

fn run_rules(rules: List(Rule), text: String) -> List(String) {
  rules
  |> list.filter(fn(rule) { !rule.check(text) })
  |> list.map(fn(rule) { rule.name })
}

fn relabel(b: Box(a), label: String) -> Box(a) {
  Box(..b, label: Some(label))
}

pub fn main() -> Nil {
  let tree = list.fold([5, 2, 8, 1, 9, 3], Leaf, insert)
  echo to_list(tree)
  echo to_list(map_tree(tree, fn(x) { int.to_string(x) <> "!" }))
  let rules = [
    Rule("not empty", fn(s) { s != "" }),
    Rule("short", fn(s) { string.length(s) < 10 }),
    Rule(name: "no digits", check: fn(s) { !string.contains(s, "1") }),
  ]
  echo run_rules(rules, "chapter 1 begins")
  echo run_rules(rules, "fine")
  let boxes = [Box(1, None), Box(2, Some("two"))]
  echo list.map(boxes, relabel(_, "x"))
  echo list.map(boxes, fn(b) { b.label |> option.unwrap("none") })
  let parsed = ["1", "2", "x"] |> list.map(int.parse)
  echo result.all(parsed)
  echo list.try_map(["4", "5"], int.parse)
  echo result.values(parsed)
  let rule_names = list.map(rules, fn(r) { r.name })
  echo string.join(rule_names, ", ")
  io.println("generics done")
}
