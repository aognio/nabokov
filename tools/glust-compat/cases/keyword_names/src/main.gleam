import gleam/io
import gleam/int

fn try(x: Int) -> Int {
  x + 1
}

// A keyword bound inside a list pattern (`[_, ref]`) must stay a raw
// identifier where it is used, also in a guard (patch 0026).
fn second(words: List(String)) -> String {
  case words {
    [_, ref] if ref != "" -> ref
    _ -> "none"
  }
}

pub fn main() {
  let type_ = try(1)
  io.println(int.to_string(type_))
  io.println(second(["get", "SRC-1"]) <> " " <> second(["get", ""]))
  io.println("ok")
}
