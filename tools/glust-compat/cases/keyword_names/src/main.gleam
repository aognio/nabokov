import gleam/io
import gleam/int

fn try(x: Int) -> Int {
  x + 1
}

pub fn main() {
  let type_ = try(1)
  io.println(int.to_string(type_))
  io.println("ok")
}
