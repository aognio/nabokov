// A variable returned by a case branch, and used again after the case.
// Glust moved it into the branch result, so the later use did not compile
// (rustc E0382). Found while writing nabokov_core/source.gleam.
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

pub fn main() {
  io.println(pick("long", False))
  io.println(strip("SRC-1"))
  io.println(strip("plain"))
  io.println(first([], "none"))
  io.println(first(["a"], "none"))
}
