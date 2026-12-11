// `==` on a type variable. Gleam allows equality on every type, so a
// generic function may compare two values of its type parameter.
import gleam/io
import gleam/option.{type Option, None, Some}

pub type Colour {
  Red
  Blue
}

fn same(wanted: Option(a), actual: a) -> Bool {
  case wanted {
    None -> True
    Some(value) -> value == actual
  }
}

fn count_equal(items: List(a), target: a) -> Int {
  case items {
    [] -> 0
    [x, ..rest] ->
      case x == target {
        True -> 1 + count_equal(rest, target)
        False -> count_equal(rest, target)
      }
  }
}

fn say(b: Bool) -> String {
  case b {
    True -> "yes"
    False -> "no"
  }
}

pub fn main() {
  io.println(say(same(Some(Red), Red)))
  io.println(say(same(Some(Red), Blue)))
  io.println(say(same(None, Blue)))
  io.println(say(same(Some("a"), "a")))
  case count_equal([Red, Blue, Red], Red) {
    2 -> io.println("two")
    _ -> io.println("wrong")
  }
}
