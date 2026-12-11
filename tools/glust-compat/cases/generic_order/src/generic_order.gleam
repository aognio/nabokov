import gleam/int
import gleam/io

pub type Three(a, b, c) {
  Three(first: a, second: b, third: c)
}

pub type Either(l, r) {
  Left(l)
  Right(r)
}

fn describe(t: Three(Int, String, Bool), e: Either(Int, String)) -> String {
  let side = case e {
    Left(n) -> int.to_string(n)
    Right(s) -> s
  }
  int.to_string(t.first) <> t.second <> side
}

pub fn main() {
  io.println(describe(Three(1, "a", True), Left(2)))
  io.println(describe(Three(3, "b", False), Right("c")))
}
