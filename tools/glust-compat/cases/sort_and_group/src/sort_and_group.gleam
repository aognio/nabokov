import gleam/dict
import gleam/int
import gleam/io
import gleam/list
import gleam/option.{None, Some}
import gleam/order
import gleam/string

pub type Scene {
  Scene(chapter: Int, title: String, pov: String, words: Int)
}

fn by_chapter_then_title(a: Scene, b: Scene) -> order.Order {
  int.compare(a.chapter, b.chapter)
  |> order.break_tie(string.compare(a.title, b.title))
}

fn lazy_order(a: Scene, b: Scene) -> order.Order {
  order.lazy_break_tie(int.compare(b.words, a.words), fn() {
    string.compare(a.pov, b.pov)
  })
}

fn show(s: Scene) -> String {
  int.to_string(s.chapter) <> ":" <> s.title <> "/" <> s.pov <> "/" <> int.to_string(s.words)
}

pub fn main() {
  let scenes = [
    Scene(2, "Storm", "Ana", 900),
    Scene(1, "Dawn", "Bo", 400),
    Scene(2, "Harbor", "Ana", 400),
    Scene(1, "Arrival", "Cy", 900),
    Scene(3, "End", "Bo", 120),
  ]
  scenes |> list.sort(by_chapter_then_title) |> list.map(show) |> echo
  scenes |> list.sort(lazy_order) |> list.map(show) |> echo
  scenes
  |> list.sort(order.reverse(by_chapter_then_title))
  |> list.map(fn(s) { s.title })
  |> echo
  echo order.negate(order.Lt)
  echo order.to_int(order.Gt)
  echo int.compare(3, 3) == order.Eq

  let by_pov = list.group(scenes, fn(s) { s.pov })
  by_pov
  |> dict.to_list
  |> list.sort(fn(a, b) { string.compare(a.0, b.0) })
  |> list.map(fn(e) { #(e.0, list.map(e.1, fn(s) { s.title })) })
  |> echo

  let words =
    list.fold(scenes, dict.new(), fn(acc, s) {
      dict.upsert(acc, s.pov, fn(old) {
        case old {
          Some(n) -> n + s.words
          None -> s.words
        }
      })
    })
  let _ = echo dict.get(words, "Ana")
  let _ = echo dict.get(words, "Zed")
  words
  |> dict.filter(fn(_, n) { n > 500 })
  |> dict.map_values(fn(k, n) { k <> "=" <> int.to_string(n) })
  |> dict.values
  |> list.sort(string.compare)
  |> echo
  echo dict.fold(words, 0, fn(acc, _, n) { acc + n })
  let merged = dict.merge(words, dict.from_list([#("Ana", 1), #("Dee", 2)]))
  let _ = echo dict.get(merged, "Ana")
  echo dict.size(merged)
  echo dict.keys(dict.drop(merged, ["Ana", "Bo"])) |> list.sort(string.compare)
  echo list.unique([3, 1, 3, 2, 1])
  echo list.sort([3, 1, 2], order.reverse(int.compare))
  let assert Ok(longest) = list.max(scenes, fn(a, b) { int.compare(a.words, b.words) })
  io.println(show(longest))
  echo list.chunk([1, 1, 2, 3, 3, 3], fn(x) { x })
  echo list.sized_chunk([1, 2, 3, 4, 5], 2)
  echo list.window_by_2([1, 2, 3])
}
