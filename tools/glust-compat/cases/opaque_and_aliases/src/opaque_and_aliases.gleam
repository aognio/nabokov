import gleam/int
import gleam/list
import gleam/result
import opaque_and_aliases/stack.{type Pair, type Stack}

type Score =
  Int

type Named(a) =
  #(String, a)

fn best(xs: List(Named(Score))) -> Named(Score) {
  let assert Ok(b) =
    list.reduce(xs, fn(a, b) {
      case a.1 >= b.1 {
        True -> a
        False -> b
      }
    })
  b
}

fn sum_pair(p: Pair(Int)) -> Int {
  p.0 + p.1
}

fn drain(s: Stack(Int), acc: Int) -> Int {
  case stack.pop(s) {
    Ok(#(x, rest)) -> drain(rest, acc + x)
    Error(Nil) -> acc
  }
}

pub fn main() {
  let s = stack.new() |> stack.push(1) |> stack.push(2) |> stack.push(3)
  echo stack.size(s)
  echo stack.to_list(s)
  echo stack.top_two(s) |> result.map(sum_pair)
  echo drain(s, 0)
  echo stack.empty_name
  echo stack.from_list([4, 5, 6]) |> stack.to_list
  echo best([#("a", 3), #("b", 9), #("c", 9)])
  let p: Pair(String) = #("x", "y")
  echo p
  echo stack.pop(stack.new()) |> result.is_error
  echo int.to_string(stack.size(stack.from_list(list.range(1, 10))))
}
