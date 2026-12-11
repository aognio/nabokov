import gleam/dict
import gleam/int
import gleam/io
import gleam/list
import gleam/option.{None, Some}
import gleam/order
import gleam/result
import gleam/string

fn sum(xs: List(Int), acc: Int) -> Int {
  case xs {
    [] -> acc
    [x, ..rest] -> sum(rest, acc + x)
  }
}

fn classify(a: Int, b: Int) -> String {
  case a, b {
    0, 0 -> "both zero"
    0, _ | _, 0 -> "one zero"
    x, y if x > y -> "first bigger"
    _, _ -> "other"
  }
}

pub fn main() {
  let words = string.split("the cat the dog", " ")
  let counts =
    list.fold(words, dict.new(), fn(d, w) {
      dict.upsert(d, w, fn(c) {
        case c {
          Some(n) -> n + 1
          None -> 1
        }
      })
    })
  io.println(int.to_string(result.unwrap(dict.get(counts, "the"), 0)))
  dict.to_list(counts)
  |> list.sort(fn(a, b) { string.compare(a.0, b.0) })
  |> list.map(fn(p) { p.0 <> "=" <> int.to_string(p.1) })
  |> string.join(",")
  |> io.println
  io.println(int.to_string(sum([1, 2, 3], 0)))
  io.println(classify(0, 1))
  io.println(classify(5, 2))
  [3, 1, 2] |> list.sort(by: int.compare) |> list.map(int.to_string) |> string.concat |> io.println
  case int.compare(2, 3) {
    order.Lt -> io.println("lt")
    _ -> io.println("not lt")
  }
  list.index_map(["a", "b"], fn(x, i) { x <> int.to_string(i) }) |> string.join(" ") |> io.println
  let found = list.find([1, 4, 9], fn(x) { x > 3 })
  io.println(case found { Ok(x) -> int.to_string(x) Error(_) -> "none" })
  let r = int.parse("x") |> result.map_error(fn(_) { "not a number" })
  io.println(result.unwrap_both(r |> result.map(int.to_string)))
  io.println(option.unwrap(option.map(Some(2), fn(x) { x * 10 }), 0) |> int.to_string)
  io.println(string.trim("  hi  ") <> "|" <> string.uppercase("ok"))
  io.println(string.to_graphemes("héllo") |> list.length |> int.to_string)
  let assert Ok(n) = int.parse("42")
  io.println(int.to_string(n + 1))
  let s = <<1, 2, 3>>
  case s {
    <<first, _:bytes>> -> io.println(int.to_string(first))
    _ -> io.println("empty")
  }
  io.println(list.range(1, 4) |> list.map(int.to_string) |> string.join(""))
  io.println(string.inspect(list.key_find([#("a", 1), #("b", 2)], "b")))
}
