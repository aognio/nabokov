import gleam/dict.{type Dict}
import gleam/int
import gleam/io
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

// A tiny scene markup: "@tag text" lines, "*bold*" spans, "[ref]" links.

pub type Span {
  Text(String)
  Bold(List(Span))
  Ref(String)
}

pub type Line {
  Line(tag: Option(String), spans: List(Span))
}

pub type Tree(a) {
  Leaf(a)
  Node(Tree(a), Tree(a))
}

pub type Stack(a) {
  Stack(items: List(a), size: Int)
}

fn push(stack: Stack(a), item: a) -> Stack(a) {
  Stack([item, ..stack.items], stack.size + 1)
}

fn pop(stack: Stack(a)) -> Result(#(a, Stack(a)), Nil) {
  case stack.items {
    [] -> Error(Nil)
    [top, ..rest] -> Ok(#(top, Stack(rest, stack.size - 1)))
  }
}

// Mutually recursive span parser.
fn spans(text: String, acc: String, out: List(Span)) -> #(List(Span), String) {
  case string.pop_grapheme(text) {
    Error(Nil) -> #(list.reverse(flush(acc, out)), "")
    Ok(#("*", rest)) ->
      case acc, out {
        _, _ -> {
          let #(inner, after) = bold(rest, "", [])
          spans(after, "", [Bold(inner), ..flush(acc, out)])
        }
      }
    Ok(#("[", rest)) -> {
      let #(name, after) = reference(rest, "")
      spans(after, "", [Ref(name), ..flush(acc, out)])
    }
    Ok(#(c, rest)) -> spans(rest, acc <> c, out)
  }
}

fn bold(text: String, acc: String, out: List(Span)) -> #(List(Span), String) {
  case string.pop_grapheme(text) {
    Error(Nil) -> #(list.reverse(flush(acc, out)), "")
    Ok(#("*", rest)) -> #(list.reverse(flush(acc, out)), rest)
    Ok(#("[", rest)) -> {
      let #(name, after) = reference(rest, "")
      bold(after, "", [Ref(name), ..flush(acc, out)])
    }
    Ok(#(c, rest)) -> bold(rest, acc <> c, out)
  }
}

fn reference(text: String, acc: String) -> #(String, String) {
  case string.pop_grapheme(text) {
    Error(Nil) -> #(acc, "")
    Ok(#("]", rest)) -> #(acc, rest)
    Ok(#(c, rest)) -> reference(rest, acc <> c)
  }
}

fn flush(acc: String, out: List(Span)) -> List(Span) {
  case acc {
    "" -> out
    _ -> [Text(acc), ..out]
  }
}

fn parse_line(raw: String) -> Line {
  case raw {
    "@" <> rest ->
      case string.split_once(rest, " ") {
        Ok(#(tag, body)) -> Line(Some(tag), spans(body, "", []).0)
        Error(Nil) -> Line(Some(rest), [])
      }
    _ -> Line(None, spans(raw, "", []).0)
  }
}

fn render(span: Span) -> String {
  case span {
    Text(t) -> t
    Bold(inner) -> "<b>" <> string.concat(list.map(inner, render)) <> "</b>"
    Ref(name) -> "<a>" <> name <> "</a>"
  }
}

fn is_even(n: Int) -> Bool {
  case n {
    0 -> True
    _ -> is_odd(n - 1)
  }
}

fn is_odd(n: Int) -> Bool {
  case n {
    0 -> False
    _ -> is_even(n - 1)
  }
}

fn depth(tree: Tree(a)) -> Int {
  case tree {
    Leaf(_) -> 1
    Node(l, r) -> 1 + int.max(depth(l), depth(r))
  }
}

fn map_tree(tree: Tree(a), f: fn(a) -> b) -> Tree(b) {
  case tree {
    Leaf(x) -> Leaf(f(x))
    Node(l, r) -> Node(map_tree(l, f), map_tree(r, f))
  }
}

fn leaves(tree: Tree(a)) -> List(a) {
  case tree {
    Leaf(x) -> [x]
    Node(l, r) -> list.append(leaves(l), leaves(r))
  }
}

fn index(lines: List(Line)) -> Dict(String, List(Int)) {
  list.index_fold(lines, dict.new(), fn(acc, line, i) {
    case line.tag {
      None -> acc
      Some(tag) ->
        dict.upsert(acc, tag, fn(existing) {
          case existing {
            None -> [i]
            Some(found) -> list.append(found, [i])
          }
        })
    }
  })
}

pub fn main() {
  let source = [
    "@ada She opened the *sealed [letter]* at dawn.",
    "Rain on the glass.",
    "@ben He read [ada]'s note *twice*.",
    "@ada *Silence.*",
    "@solo",
  ]
  let lines = list.map(source, parse_line)
  list.each(lines, fn(line) {
    let tag = option.unwrap(line.tag, "-")
    io.println(tag <> ": " <> string.concat(list.map(line.spans, render)))
  })
  let idx = index(lines)
  idx
  |> dict.to_list
  |> list.sort(fn(a, b) { string.compare(a.0, b.0) })
  |> list.each(fn(pair) {
    io.println(pair.0 <> " -> " <> string.join(list.map(pair.1, int.to_string), ","))
  })
  io.println(string.inspect(dict.get(idx, "ada") |> result.map(list.length)))
  io.println(string.inspect(is_even(10)) <> " " <> string.inspect(is_odd(7)))
  let tree = Node(Node(Leaf(1), Leaf(2)), Leaf(3))
  io.println(int.to_string(depth(tree)))
  io.println(string.inspect(leaves(map_tree(tree, fn(x) { int.to_string(x * 10) }))))
  let stack = Stack([], 0) |> push("a") |> push("b")
  case pop(stack) {
    Ok(#(top, rest)) -> io.println(top <> " " <> int.to_string(rest.size))
    Error(Nil) -> io.println("empty")
  }
  io.println(string.inspect(lines |> list.first |> result.map(fn(l) { l.spans })))
}
