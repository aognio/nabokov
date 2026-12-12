import gleam/bool
import gleam/dict
import gleam/int
import gleam/io
import gleam/list
import gleam/result
import gleam/string

pub type Error {
  Missing(String)
  Invalid(field: String, value: String)
}

fn field(form: dict.Dict(String, String), name: String) -> Result(String, Error) {
  dict.get(form, name) |> result.replace_error(Missing(name))
}

fn number(form, name) {
  use text <- result.try(field(form, name))
  int.parse(text) |> result.replace_error(Invalid(name, text))
}

fn check(form: dict.Dict(String, String)) -> Result(String, Error) {
  use title <- result.try(field(form, "title"))
  use words <- result.try(number(form, "words"))
  use <- bool.guard(words < 0, Error(Invalid("words", "negative")))
  Ok(title <> " (" <> int.to_string(words) <> ")")
}

fn total(xs: List(Int)) -> Int {
  use acc, x <- list.fold(xs, 0)
  acc + x * 2
}

fn labels(xs: List(Int)) -> List(String) {
  use x <- list.map(xs)
  let tag = case x {
    0 -> "zero"
    n if n < 0 -> "minus"
    _ -> "plus"
  }
  tag <> int.to_string(x)
}

fn first_long(words: List(String)) -> Result(String, Nil) {
  use w <- list.find(words)
  string.length(w) > 3
}

pub fn main() -> Nil {
  let good = dict.from_list([#("title", "Dawn"), #("words", "120")])
  let bad = dict.from_list([#("title", "Dusk"), #("words", "many")])
  let neg = dict.from_list([#("title", "Fog"), #("words", "-1")])
  echo check(good)
  echo check(bad)
  echo check(neg)
  echo check(dict.new())
  echo total([1, 2, 3])
  echo labels([0, -2, 5])
  echo first_long(["to", "be", "never", "again"])
  use x <- list.each([1, 2])
  io.println("item " <> int.to_string(x))
}
