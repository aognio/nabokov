// A variable returned by a case branch, and used again after the case.
// Glust moved it into the branch result, so the later use did not compile
// (rustc E0382). Found while writing nabokov_core/source.gleam (patch 0019).
// The same for the last expression of a nested block: a field read such as
// `{ pair.0 }.name`, or a variable from before the block (patch 0021, found
// while writing tag counts).
import gleam/io
import gleam/string

fn pick(s: String, short: Bool) -> String {
  let chosen = case short {
    True -> "short"
    False -> s
  }
  chosen <> "/" <> s
}

fn strip(s: String) -> String {
  let rest = case string.split(s, "-") {
    [_, tail] -> tail
    _ -> s
  }
  rest <> "|" <> s
}

fn first(items: List(String), fallback: String) -> String {
  let found = case items {
    [x, ..] -> x
    [] -> fallback
  }
  found <> " or " <> fallback
}

pub type Named {
  Named(name: String)
}

fn names(pairs: List(#(Named, Int))) -> String {
  case pairs {
    [x, ..] -> { x.0 }.name <> ":" <> { x.0 }.name
    [] -> "none"
  }
}

fn kept(s: String) -> String {
  let t = {
    let unused = 1
    s
  }
  t <> "+" <> s
}

pub fn main() {
  io.println(pick("long", False))
  io.println(strip("SRC-1"))
  io.println(strip("plain"))
  io.println(first([], "none"))
  io.println(first(["a"], "none"))
  io.println(names([#(Named("vera"), 1)]))
  io.println(kept("same"))
}
