import gleam/io
import gleam/int

fn count_down(n: Int, acc: Int) -> Int {
  case n {
    0 -> acc
    _ -> count_down(n - 1, acc + 1)
  }
}

pub fn main() {
  io.println(int.to_string(count_down(1000000, 0)))
}
