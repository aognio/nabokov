// A record field read as the value of a case branch or an if-like case,
// with the record used again afterwards. Rust must not move the field out.
import gleam/io
import gleam/string

pub type Link {
  Link(from: String, to: String, note: String)
}

fn other_end(l: Link, me: String) -> String {
  let other = case l.from == me {
    True -> l.to
    False -> l.from
  }
  let direction = case l.from == me {
    True -> "out"
    False -> "in"
  }
  direction <> ":" <> other <> ":" <> l.note
}

fn pick(pair: #(String, String), first: Bool) -> String {
  let chosen = case first {
    True -> pair.0
    False -> pair.1
  }
  chosen <> pair.0 <> pair.1
}

pub fn main() {
  let l = Link("a", "b", "n")
  io.println("ends " <> other_end(l, "a") <> " " <> other_end(l, "b"))
  io.println("pick " <> pick(#("x", "y"), True) <> " " <> pick(#("x", "y"), False))
  let links = [Link("a", "c", "1"), Link("d", "a", "2")]
  io.println("map " <> string.join(list_ends(links), ","))
}

fn list_ends(links: List(Link)) -> List(String) {
  case links {
    [] -> []
    [l, ..rest] -> [other_end(l, "a"), ..list_ends(rest)]
  }
}
