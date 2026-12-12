import gleam/int
import gleam/io
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/order
import gleam/result
import gleam/string

pub type Beat {
  Open(scene: String)
  Turn(from: String, to: String)
  Close
}

pub type Machine {
  Machine(current: Option(String), seen: List(String), errors: List(String))
}

fn step(m: Machine, beat: Beat) -> Machine {
  case beat, m.current {
    Open(scene), None -> Machine(..m, current: Some(scene), seen: [scene, ..m.seen])
    Open(scene), Some(cur) ->
      Machine(..m, errors: ["open " <> scene <> " while in " <> cur, ..m.errors])
    Turn(from, to), Some(cur) if cur == from ->
      Machine(..m, current: Some(to), seen: [to, ..m.seen])
    Turn(from, _), _ -> Machine(..m, errors: ["bad turn from " <> from, ..m.errors])
    Close, Some(_) -> Machine(..m, current: None)
    Close, None -> Machine(..m, errors: ["close with nothing open", ..m.errors])
  }
}

fn parse_beat(line: String) -> Result(Beat, String) {
  case string.split(line, " ") {
    ["open", scene] -> Ok(Open(scene))
    ["turn", a, b] -> Ok(Turn(from: a, to: b))
    ["close"] -> Ok(Close)
    _ -> Error("cannot read: " <> line)
  }
}

fn weigh(words: String, factor: String) -> Result(Int, String) {
  use w <- result.try(int.parse(words) |> result.replace_error("words"))
  use f <- result.try(int.parse(factor) |> result.replace_error("factor"))
  let total = w * f
  case total > 1000 {
    True -> Error("too heavy")
    False -> Ok(total)
  }
}

pub fn main() -> Nil {
  let script = ["open dawn", "turn dawn storm", "open night", "turn x y", "close", "close"]
  let beats = list.map(script, parse_beat) |> result.values
  let m = list.fold(beats, Machine(None, [], []), step)
  echo list.reverse(m.seen)
  echo list.reverse(m.errors)
  echo parse_beat("jump")
  echo weigh("12", "3")
  echo weigh("x", "3")
  echo weigh("500", "3")
  let scores = [#("dawn", 3), #("storm", 9), #("night", 3), #("fog", 1)]
  echo list.sort(scores, fn(a, b) {
    int.compare(b.1, a.1) |> order.lazy_break_tie(fn() { string.compare(a.0, b.0) })
  })
  echo list.sort([3, 1, 2], order.reverse(int.compare))
  let #(names, points) = list.unzip(scores)
  echo names
  echo list.zip(names, list.range(1, 4))
  echo list.window_by_2(points)
  echo list.sized_chunk([1, 2, 3, 4, 5], into: 2)
  echo list.chunk([1, 1, 2, 3, 3, 3], by: fn(x) { x })
  echo list.partition(points, int.is_odd)
  echo list.key_find(scores, "night")
  echo list.key_set(scores, "fog", 7) |> list.length
  echo list.find_map(script, fn(l) { string.split_once(l, "turn ") })
  echo list.scan([1, 2, 3], 0, int.add)
  echo list.reduce(points, int.max)
  echo list.unique([1, 2, 1, 3, 2])
  echo list.interleave([[1, 2], [10, 20, 30]])
  echo order.negate(order.Lt)
  echo int.compare(2, 2) == order.Eq
  let label = {
    let n = list.length(script)
    case n % 2 {
      0 -> "even " <> int.to_string(n)
      _ -> "odd"
    }
  }
  io.println(label)
}
