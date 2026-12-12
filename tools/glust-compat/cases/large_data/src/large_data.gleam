import gleam/dict
import gleam/int
import gleam/io
import gleam/list
import gleam/string
import gleam/string_tree

fn build(n: Int, acc: String) -> String {
  case n {
    0 -> acc
    _ -> build(n - 1, acc <> "x")
  }
}

fn count_words(words: List(String)) -> dict.Dict(String, Int) {
  list.fold(words, dict.new(), fn(d, w) {
    dict.upsert(d, w, fn(c) {
      case c {
        _ -> 0
      }
      |> fn(_) { 0 }
      |> fn(_) { 1 }
      |> int.add(case dict.get(d, w) { Ok(k) -> k _ -> 0 })
    })
  })
}

pub fn main() -> Nil {
  let n = 200_000
  let xs = list.range(1, n)
  echo xs |> list.map(fn(x) { x * 2 }) |> list.filter(fn(x) { x % 3 == 0 }) |> list.fold(0, int.add)
  echo string.length(build(100_000, ""))
  echo list.fold(list.range(1, 100_000), "", fn(acc, _) { acc <> "y" }) |> string.length
  let tree = list.fold(list.range(1, 100_000), string_tree.new(), fn(t, _) { string_tree.append(t, "z") })
  echo string_tree.to_string(tree) |> string.length
  let words = list.map(list.range(1, 50_000), fn(i) { "w" <> int.to_string(i % 100) })
  let counts = count_words(words)
  echo dict.size(counts)
  echo dict.get(counts, "w7")
  echo list.length(list.reverse(xs)) + list.length(list.append(xs, xs))
  io.println("done")
}
