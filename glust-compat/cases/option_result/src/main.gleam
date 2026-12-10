import gleam/io
import gleam/option.{type Option, None, Some}
import gleam/result

fn find(id: Int) -> Result(String, String) {
  case id {
    1 -> Ok("one")
    _ -> Error("missing")
  }
}

fn nickname(o: Option(String)) -> String {
  option.unwrap(o, "anon")
}

fn both(a: Int, b: Int) -> Result(String, String) {
  use x <- result.then(find(a))
  use y <- result.then(find(b))
  Ok(x <> y)
}

pub fn main() {
  io.println(nickname(Some("Al")))
  io.println(nickname(None))
  io.println(result.unwrap(find(2), "default"))
  case both(1, 1) {
    Ok(s) -> io.println(s)
    Error(e) -> io.println(e)
  }
}
