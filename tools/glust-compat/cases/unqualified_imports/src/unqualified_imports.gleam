import gleam/io
import gleam/int
import gleam/list.{map}
import gleam/string.{join, uppercase as up}
import unq_helper.{limit, names, twice}

pub fn main() {
  io.println(int.to_string(twice(limit)))
  names |> map(up) |> join(",") |> io.println
  map([1, 2], with: twice) |> list.length |> int.to_string |> io.println
  case int.max(5, 1) {
    n if n > limit -> io.println("big")
    _ -> io.println("small")
  }
}
