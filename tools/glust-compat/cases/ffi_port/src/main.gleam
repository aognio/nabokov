import gleam/io
import gleam/list
import gleam/int

@external(erlang, "ports_demo", "split_words")
fn split_words(s: String) -> List(String)

@external(erlang, "ports_demo", "lookup")
fn lookup(key: String) -> Result(#(String, Int), String)

pub fn main() {
  list.each(split_words("a bb ccc"), io.println)
  case lookup("pi") {
    Ok(#(name, n)) -> {
      io.println(name)
      io.println(int.to_string(n))
    }
    Error(e) -> io.println(e)
  }
  case lookup("x") {
    Ok(_) -> io.println("?")
    Error(e) -> io.println(e)
  }
}
