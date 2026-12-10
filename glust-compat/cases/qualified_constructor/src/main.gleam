import gleam/io
import gleam/option

pub fn main() {
  let x = option.Some("q")
  io.println(option.unwrap(x, "none"))
}

pub fn describe(o: option.Option(String)) -> String {
  case o {
    option.Some(s) -> s
    option.None -> "nothing"
  }
}
