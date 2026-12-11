// Messages on `assert`, `let assert`, `echo` and `todo` may be any String
// expression, not only a literal. A passing assertion never builds its
// message; `echo` prints its message to stderr, so stdout is unchanged.
import gleam/int
import gleam/io

fn label(n: Int) -> String {
  "n is " <> int.to_string(n)
}

pub fn main() {
  let n = 3
  assert n > 0 as label(n)
  let assert 3 = n as { "expected three, got " <> label(n) }
  let doubled = n * 2 |> echo as label(n)
  io.println(int.to_string(doubled))
  case n > 100 {
    True -> todo as label(n)
    False -> io.println("done")
  }
}
