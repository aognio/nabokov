import gleam/io
import gleam/list
import gleam/int

pub type Box(a) {
  Box(value: a, label: String)
}

fn map_box(b: Box(a), f: fn(a) -> b) -> Box(b) {
  Box(f(b.value), b.label)
}

fn first_or(xs: List(a), default: a) -> a {
  case list.first(xs) {
    Ok(x) -> x
    Error(_) -> default
  }
}

pub fn main() {
  let b = map_box(Box(2, "two"), fn(n) { n * 10 })
  io.println(b.label)
  io.println(int.to_string(b.value))
  io.println(first_or(["x", "y"], "none"))
  io.println(first_or([], "none"))
}
