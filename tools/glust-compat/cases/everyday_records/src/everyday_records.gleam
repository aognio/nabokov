import gleam/bit_array
import gleam/int
import gleam/io
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string

pub type Msg {
  Inc(by: Int)
  Rename(to: String)
  Reset
}

pub type Model(meta) {
  Model(count: Int, name: String, meta: Option(meta))
}

fn update(model: Model(m), msg: Msg) -> Model(m) {
  case msg {
    Inc(by:) -> Model(..model, count: model.count + by)
    Rename(to: new_name) -> Model(..model, name: new_name)
    Reset -> Model(..model, count: 0, meta: None)
  }
}

fn greet(name n: String, greeting g: String) -> String {
  g <> ", " <> n <> "!"
}

fn parse_pair(text: String) -> Result(#(Int, Int), String) {
  use #(a, b) <- result.try(
    string.split_once(text, ":") |> result.replace_error("no colon"),
  )
  use x <- result.try(int.parse(a) |> result.replace_error("bad left"))
  use y <- result.map(int.parse(b) |> result.replace_error("bad right"))
  #(x, y)
}

fn describe(pair: #(List(Int), List(Int))) -> String {
  case pair {
    #([], []) -> "both empty"
    #([x, ..], []) | #([], [x, ..]) -> "one starts with " <> int.to_string(x)
    #([a, ..], [b, ..]) if a == b -> "same start"
    _ -> "different"
  }
}

fn command(line: String) -> String {
  case line {
    "say " <> rest if rest != "" -> string.uppercase(rest)
    "add " <> n -> int.to_string(result.unwrap(int.parse(n), 0) + 1)
    _ -> "?"
  }
}

pub fn main() {
  let m = Model(count: 1, name: "a", meta: Some(#(1, 2)))
  let m = list.fold([Inc(by: 2), Rename(to: "b"), Inc(3)], m, update)
  io.println(m.name <> " " <> int.to_string(m.count))
  io.println(string.inspect(update(m, Reset)))
  io.println(greet(greeting: "Hi", name: "Ana"))
  io.println(string.inspect(parse_pair("3:4")))
  io.println(string.inspect(parse_pair("3-4")))
  io.println(string.inspect(parse_pair("3:x")))
  io.println(describe(#([], [5])))
  io.println(describe(#([1, 2], [1])))
  io.println(describe(#([1], [2])))
  io.println(command("say hi"))
  io.println(command("add 41"))
  io.println(command("say "))
  let bits = <<1, 2, 3>>
  io.println(int.to_string(bit_array.byte_size(bits)))
  let typed: List(String) = ["x"]
  io.println(string.inspect(typed))
}
