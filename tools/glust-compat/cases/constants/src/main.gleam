// Module constants that hold records, lists, tuples, strings and prelude
// values, used locally, from another module, in guards and in updates.
import consts/shapes.{type Point, Point}
import gleam/int
import gleam/io
import gleam/list
import gleam/option
import gleam/string

const home = Point(1, 2, "home")

const pair = #(home, "pair")

const names = ["a", "b"]

const limit = 3

pub fn main() {
  io.println(home.label <> " " <> int.to_string(home.x))
  io.println(shapes.origin.label)
  io.println(pair.1 <> " " <> { pair.0 }.label)
  io.println(int.to_string(list.length(shapes.modes)))
  io.println(string.join(names, ","))
  io.println(int.to_string(limit * 2))
  let moved = Point(..shapes.origin, x: 5, label: "moved")
  io.println(moved.label <> " " <> int.to_string(moved.x) <> " " <> int.to_string(moved.y))
  let away = Point(..home, y: 9)
  io.println(int.to_string(away.y) <> " " <> home.label)
  case Point(1, 2, "home") {
    q if q == home -> io.println("guard home")
    _ -> io.println("guard other")
  }
  case shapes.origin {
    q if q == shapes.origin -> io.println("guard origin")
    _ -> io.println("guard other")
  }
  case "hello" {
    s if s == shapes.greeting -> io.println("guard greeting")
    _ -> io.println("guard other")
  }
  case shapes.flag, shapes.maybe, shapes.nothing {
    True, option.Some(x), option.None -> io.println("prelude " <> x)
    _, _, _ -> io.println("prelude other")
  }
  case shapes.modes {
    [shapes.Draft, shapes.Final(v), ..] -> io.println("v" <> int.to_string(v))
    _ -> io.println("other")
  }
}
