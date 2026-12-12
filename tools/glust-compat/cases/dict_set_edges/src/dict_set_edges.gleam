import gleam/dict
import gleam/int
import gleam/list
import gleam/option
import gleam/set
import gleam/string

pub fn main() -> Nil {
  let d = dict.from_list([#("b", 2), #("a", 1), #("c", 3), #("a", 10)])
  echo d
  echo #(dict.size(d), dict.get(d, "a"), dict.get(d, "z"), list.sort(dict.keys(d), string.compare), list.sort(dict.values(d), int.compare))
  echo dict.insert(d, "0", 0)
  echo dict.upsert(d, "a", fn(o) { case o { option.Some(n) -> n + 1  option.None -> 0 } })
  echo dict.upsert(d, "q", fn(o) { case o { option.Some(n) -> n + 1  option.None -> 0 } })
  let e = dict.from_list([#("a", 100), #("d", 4)])
  echo #(dict.merge(d, e), dict.combine(d, e, int.add))
  echo #(dict.filter(d, fn(_k, v) { v > 2 }), dict.take(d, ["c", "a", "x"]), dict.drop(d, ["a", "x"]))
  echo dict.fold(d, 0, fn(acc, _k, v) { acc + v })
  echo dict.map_values(d, fn(k, v) { string.repeat(k, v % 4) })
  echo #(dict.delete(d, "zz") == d, dict.is_empty(dict.new()), dict.has_key(d, "b"))
  let n = dict.from_list([#(10, "x"), #(2, "y"), #(-1, "z")])
  echo n
  let s = set.from_list([3, 1, 2, 3, 1])
  echo #(s, set.size(s), set.contains(s, 2), set.size(set.map(s, fn(x) { x % 2 })), set.map(s, fn(x) { x % 2 }))
  let t = set.from_list([2, 3, 4])
  echo #(set.union(s, t), set.intersection(s, t), set.difference(s, t), set.symmetric_difference(s, t))
  echo #(set.is_subset(set.from_list([1]), s), set.is_disjoint(s, set.from_list([9])), set.filter(s, int.is_even))
  echo #(set.insert(s, 0), set.delete(s, 1), set.take(s, [1, 9]), set.drop(s, [1, 9]))
  echo #(set.from_list([10, 2, -3]), set.new() |> set.insert("b") |> set.insert("a"), set.size(set.from_list([1, 1])))
  Nil
}
