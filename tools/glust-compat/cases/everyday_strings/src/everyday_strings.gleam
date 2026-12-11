import gleam/int
import gleam/io
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

pub type Tree {
  Leaf
  Node(left: Tree, value: Int, right: Tree)
}

fn insert(tree: Tree, v: Int) -> Tree {
  case tree {
    Leaf -> Node(Leaf, v, Leaf)
    Node(l, x, r) if v < x -> Node(insert(l, v), x, r)
    Node(l, x, r) -> Node(l, x, insert(r, v))
  }
}

fn to_list(tree: Tree) -> List(Int) {
  case tree {
    Leaf -> []
    Node(l, x, r) -> list.flatten([to_list(l), [x], to_list(r)])
  }
}

fn first_word(s: String) -> Option(String) {
  case string.split(string.trim(s), " ") {
    [""] -> None
    [w, ..] -> Some(w)
    [] -> None
  }
}

pub fn main() {
  let tree = list.fold([5, 2, 8, 1], Leaf, insert)
  io.println(string.inspect(to_list(tree)))
  let squares = {
    use x <- list.map([1, 2, 3])
    x * x
  }
  io.println(string.inspect(squares))
  io.println(string.inspect(first_word("  hello world ")))
  io.println(string.inspect(first_word("   ")))
  let parsed = ["1", "2", "x"] |> list.map(int.parse) |> result.all
  io.println(string.inspect(parsed))
  let x = 1
  let x = x + 1
  io.println(int.to_string(x))
  case string.pop_grapheme("abc") {
    Ok(#(head, rest)) -> io.println(head <> "/" <> rest)
    Error(_) -> io.println("empty")
  }
  io.println(string.lowercase("MiXeD") <> string.repeat("!", 2))
  io.println(string.inspect(string.contains("haystack", "st")))
  io.println(string.inspect(string.starts_with("gleam", "gl")))
  list.each([1, 2], fn(n) { io.println("item " <> int.to_string(n)) })
  io.println(string.inspect(list.filter_map(["1", "a", "3"], int.parse)))
  io.println(string.inspect(list.drop([1, 2, 3], 1) |> list.first))
}
