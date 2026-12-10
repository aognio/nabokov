// Lists inside other patterns, and a Result whose Ok type nothing fixes.
import gleam/io

type Shape {
  Group(name: String, members: List(String))
}

fn describe(r: Result(List(List(Int)), String)) -> String {
  case r {
    Ok([[x], ..]) if x > 10 -> "big single"
    Ok([[x, y], [z]]) -> "pair then one: " <> show(x + y + z)
    Ok([]) -> "empty"
    Ok(_) -> "other"
    Error("boom") -> "boom"
    Error(_) -> "error"
  }
}

fn show(n: Int) -> String {
  case n {
    3 -> "3"
    6 -> "6"
    _ -> "?"
  }
}

fn group(s: Shape) -> String {
  case s {
    Group("solo", [only]) -> "solo " <> only
    Group(name, [first, ..] as all) -> name <> " starts with " <> first <> case all {
      [_, _] -> " (two)"
      _ -> ""
    }
    Group(name, []) -> name <> " is empty"
  }
}

fn run(body: fn() -> Result(a, String)) -> String {
  case body() {
    Ok(_) -> "ok"
    Error(e) -> "failed: " <> e
  }
}

pub fn main() {
  io.println(describe(Ok([[11]])))
  io.println(describe(Ok([[1, 2], [3]])))
  io.println(describe(Ok([])))
  io.println(describe(Ok([[1], [2]])))
  io.println(describe(Error("boom")))
  io.println(describe(Error("x")))
  io.println(group(Group("solo", ["Vera"])))
  io.println(group(Group("pair", ["Ada", "Lin"])))
  io.println(group(Group("none", [])))
  let assert Ok([[a, b]]) = Ok([[4, 2]])
  io.println(show(a + b))
  let assert #([first], [second, ..]) = #(["x"], ["y", "z"])
  io.println(first <> second)
  io.println(run(fn() { Error("stop") }))
}
