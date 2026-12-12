import gleam/dict
import gleam/int
import gleam/io
import gleam/list
import gleam/option.{None, Some}
import gleam/order
import gleam/string

pub type Mark {
  Mark(tag: String, weight: Int)
}

pub fn main() -> Nil {
  // Constructor and labelled captures.
  let tags = ["plot", "voice", "plot", "place"]
  echo list.map(tags, Mark(_, 1))
  echo list.map([3, 1], Mark(tag: "x", weight: _))
  echo list.map([10, 3], int.clamp(_, min: 4, max: 8))

  // Strings.
  echo string.split("a,b,,c", ",")
  echo string.split_once("key=value=more", "=")
  echo string.trim("  padded \n")
  echo string.replace("the cat the hat", "the", "a")
  echo string.slice("chapter", 2, 3)
  echo string.pad_start("7", to: 3, with: "0")
  echo string.pad_end("ab", 5, ".")
  echo string.reverse("stressed")
  echo string.contains("manuscript", "script")
  echo string.capitalise("hELLO")
  echo string.repeat("ab", 3)
  echo string.drop_start("chapter", 3)
  echo string.drop_end("chapter", 3)
  echo string.to_graphemes("abc")
  echo string.compare("a", "b")
  echo string.starts_with("draft-2", "draft")

  // Integers.
  echo int.to_base16(255)
  echo int.to_base2(10)
  echo int.digits(1234, 10)
  echo int.undigits([1, 2, 3], 10)
  echo int.is_even(4)
  echo int.sum([1, 2, 3])
  echo int.product([2, 3, 4])
  echo int.compare(2, 1)

  // Lists.
  echo list.range(5, 1)
  echo list.repeat("x", 3)
  echo list.interleave([[1, 4], [2, 5], [3]])
  echo list.unique([1, 2, 1, 3, 2])
  echo list.key_find([#("a", 1), #("b", 2)], "b")
  echo list.key_set([#("a", 1), #("b", 2)], "a", 9)
  echo list.sized_chunk([1, 2, 3, 4, 5], 2)
  echo list.split_while([1, 2, 5, 1], fn(x) { x < 3 })
  echo list.max([3, 9, 2], int.compare)
  echo list.count(tags, fn(t) { t == "plot" })
  echo list.index_map(["a", "b"], fn(x, i) { #(i, x) })
  echo list.last([1, 2, 3])
  echo list.take_while([1, 2, 3, 1], fn(x) { x < 3 })
  echo list.partition([1, 2, 3, 4], int.is_even)
  echo list.scan([1, 2, 3], 0, fn(acc, x) { acc + x })
  echo list.combination_pairs([1, 2, 3])
  echo list.flat_map([1, 2], fn(x) { [x, x * 10] })
  echo list.reduce([1, 2, 3], int.max)
  echo list.sort(["b", "C", "a"], string.compare)
  echo list.sort([3, 1, 2], order.reverse(int.compare))

  // Dicts.
  let counts =
    list.fold(tags, dict.new(), fn(acc, tag) {
      dict.upsert(acc, tag, fn(old) {
        case old {
          Some(n) -> n + 1
          None -> 1
        }
      })
    })
  echo dict.to_list(counts) |> list.sort(fn(a, b) { string.compare(a.0, b.0) })
  echo dict.fold(counts, 0, fn(acc, _key, value) { acc + value })
  echo dict.filter(counts, fn(_key, value) { value > 1 }) |> dict.to_list
  echo dict.map_values(counts, fn(_key, value) { value * 100 }) |> dict.get("voice")
  let merged = dict.merge(counts, dict.from_list([#("plot", 0), #("time", 5)]))
  echo dict.get(merged, "plot")
  echo dict.size(merged)
  echo dict.keys(merged) |> list.sort(string.compare)
  echo dict.has_key(merged, "time")
  echo dict.drop(merged, ["plot", "time"]) |> dict.size
  echo dict.take(merged, ["voice"]) |> dict.to_list
  io.println("done")
  Nil
}
