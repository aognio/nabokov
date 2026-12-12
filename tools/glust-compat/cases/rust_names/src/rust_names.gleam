import gleam/io
import gleam/list
import gleam/option
import gleam/string

// Names Gleam allows that Rust's prelude or std also uses.
pub type Option {
  Option(label: String, selected: Bool)
}

pub type Default {
  Default
  Custom(String)
}

pub type Iterator {
  Iterator(items: List(Int), at: Int)
}

pub type Debug {
  Debug(level: Int)
}

pub type Rc {
  Rc(count: Int)
}

pub type Answer {
  Yes
  No
  Some
  Ok
}

pub type Clone {
  Clone(of: String)
}

pub fn next(it: Iterator) -> #(option.Option(Int), Iterator) {
  case list.drop(it.items, it.at) {
    [x, ..] -> #(option.Some(x), Iterator(..it, at: it.at + 1))
    [] -> #(option.None, it)
  }
}

fn drop(xs: List(a)) -> List(a) {
  list.drop(xs, 1)
}

fn clone(c: Clone) -> Clone {
  Clone(c.of <> "'")
}

fn vec(n: Int) -> List(Int) {
  list.range(1, n)
}

fn println(s: String) -> Nil {
  io.println("> " <> s)
}

fn answer(n: Int) -> Answer {
  case n {
    0 -> No
    1 -> Yes
    2 -> Some
    _ -> Ok
  }
}

pub fn main() -> Nil {
  let options = [Option("tea", True), Option("coffee", False)]
  echo list.filter(options, fn(o) { o.selected })
  echo [Default, Custom("x")]
  let it = Iterator([10, 20], 0)
  let #(a, it) = next(it)
  let #(b, it) = next(it)
  let #(c, _) = next(it)
  echo #(a, b, c)
  echo Debug(3).level
  echo Rc(2)
  echo list.map([0, 1, 2, 3], answer)
  echo clone(clone(Clone("x")))
  echo drop(vec(4))
  println("hi")
  let string = "shadow"
  let list = [string, string.uppercase(string)]
  echo list
  let option = option.Some(1)
  echo option.unwrap(option, 0)
  Nil
}
