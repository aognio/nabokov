// Alternative patterns (`a | b -> body`): Glust kept only the first one and
// dropped the rest without a word (patch 0025). Found when `nabokov help`
// said "unknown command: help" and June 31 passed as a date.
import gleam/int
import gleam/io

fn days(month: Int) -> Int {
  case month {
    2 -> 28
    4 | 6 | 9 | 11 -> 30
    _ -> 31
  }
}

fn command(words: List(String)) -> String {
  case words {
    [] | ["help"] -> "help"
    ["get", id] | ["show", id] -> "get " <> id
    _ -> "unknown"
  }
}

fn pair(a: Int, b: String) -> String {
  case a, b {
    0, _ | _, "" -> "empty"
    _, _ -> "full"
  }
}

pub fn main() {
  io.println(int.to_string(days(4)) <> " " <> int.to_string(days(6)) <> " " <> int.to_string(days(11)) <> " " <> int.to_string(days(12)))
  io.println(command([]) <> ", " <> command(["help"]) <> ", " <> command(["show", "7"]) <> ", " <> command(["x"]))
  io.println(pair(0, "a") <> " " <> pair(1, "") <> " " <> pair(1, "a"))
}
