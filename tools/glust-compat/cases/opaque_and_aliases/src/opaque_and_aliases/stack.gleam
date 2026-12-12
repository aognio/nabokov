import gleam/list

pub opaque type Stack(a) {
  Stack(items: List(a), size: Int)
}

pub type Pair(a) =
  #(a, a)

pub const empty_name = "stack"

pub fn new() -> Stack(a) {
  Stack([], 0)
}

pub fn push(s: Stack(a), x: a) -> Stack(a) {
  Stack([x, ..s.items], s.size + 1)
}

pub fn pop(s: Stack(a)) -> Result(#(a, Stack(a)), Nil) {
  case s.items {
    [] -> Error(Nil)
    [x, ..rest] -> Ok(#(x, Stack(rest, s.size - 1)))
  }
}

pub fn size(s: Stack(a)) -> Int {
  s.size
}

pub fn to_list(s: Stack(a)) -> List(a) {
  s.items
}

pub fn top_two(s: Stack(a)) -> Result(Pair(a), Nil) {
  case s.items {
    [a, b, ..] -> Ok(#(a, b))
    _ -> Error(Nil)
  }
}

@deprecated("use push")
pub fn add(s: Stack(a), x: a) -> Stack(a) {
  push(s, x)
}

pub fn from_list(xs: List(a)) -> Stack(a) {
  list.fold(xs, new(), push)
}
