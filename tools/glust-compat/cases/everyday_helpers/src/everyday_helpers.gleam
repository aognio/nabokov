import gleam/int
import gleam/io
import gleam/list
import gleam/option.{None, Some}
import gleam/order
import gleam/result
import gleam/string

pub type Scene {
  Scene(title: String, words: Int, pov: option.Option(String))
}

fn parse_words(raw: String) -> Result(Int, String) {
  int.parse(raw) |> result.replace_error("not a number: " <> raw)
}

fn total(raws: List(String)) -> Result(Int, String) {
  use counts <- result.try(list.try_map(raws, parse_words))
  Ok(int.sum(counts))
}

pub fn main() {
  let scenes = [
    Scene("Arrival", 1200, Some("Ada")),
    Scene("Storm", 800, None),
    Scene("Letter", 1500, Some("Ben")),
    Scene("Dawn", 800, Some("Ada")),
  ]
  // sort by words, then title
  let sorted =
    list.sort(scenes, by: fn(a, b) {
      int.compare(a.words, b.words)
      |> order.break_tie(string.compare(a.title, b.title))
    })
  io.println(string.join(list.map(sorted, fn(s) { s.title }), ","))
  // reverse order
  let desc = list.sort(scenes, by: order.reverse(fn(a: Scene, b: Scene) { int.compare(a.words, b.words) }))
  io.println(string.join(list.map(desc, fn(s) { s.title }), ","))
  // option handling
  let povs = list.map(scenes, fn(s) { option.unwrap(s.pov, "none") })
  io.println(string.join(povs, ","))
  let named = option.values(list.map(scenes, fn(s) { s.pov }))
  io.println(int.to_string(list.length(named)))
  io.println(option.map(Some(3), fn(x) { x * 2 }) |> option.unwrap(0) |> int.to_string)
  io.println(option.then(None, fn(x: Int) { Some(x) }) |> option.is_none |> string.inspect)
  // result chains
  io.println(string.inspect(total(["1", "2", "3"])))
  io.println(string.inspect(total(["1", "x", "3"])))
  io.println(result.unwrap(parse_words("9"), or: 0) |> int.to_string)
  io.println(result.unwrap_error(parse_words("9"), or: "fine"))
  io.println(string.inspect(result.partition([Ok(1), Error("a"), Ok(2), Error("b")])))
  io.println(string.inspect(result.try_recover(Error(1), with: fn(e) { Ok(e + 10) })))
  // folds
  let #(acc, doubled) = list.map_fold(over: [1, 2, 3], from: 0, with: fn(acc, x) { #(acc + x, x * 2) })
  io.println(int.to_string(acc) <> " " <> string.inspect(doubled))
  io.println(string.inspect(list.fold_until(over: [1, 2, 3, 4], from: 0, with: fn(acc, x) {
    case x > 2 {
      True -> list.Stop(acc)
      False -> list.Continue(acc + x)
    }
  })))
  io.println(string.inspect(list.window(["a", "b", "c", "d"], by: 3)))
  io.println(string.inspect(list.combination_pairs([1, 2, 3])))
  io.println(string.inspect(list.key_pop([#("a", 1), #("b", 2)], "a")))
  io.println(string.inspect(list.interleave([[1, 2], [10, 20, 30]])))
  io.println(string.inspect(list.strict_zip([1, 2], ["x"])))
  io.println(string.inspect(list.try_each([1, 2, 3], fn(x) {
    case x < 3 {
      True -> Ok(Nil)
      False -> Error(x)
    }
  })))
}
