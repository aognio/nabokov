import gleam/dict
import gleam/int
import gleam/io
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/set
import gleam/string

pub type Character {
  Character(name: String, scenes: set.Set(Int))
}

fn show_ints(items: List(Int)) -> String {
  items |> list.sort(int.compare) |> list.map(int.to_string) |> string.join(",")
}

fn show_set(s: set.Set(Int)) -> String {
  show_ints(set.to_list(s))
}

fn show_dict(d: dict.Dict(String, Int)) -> String {
  d
  |> dict.to_list
  |> list.sort(fn(a, b) { string.compare(a.0, b.0) })
  |> list.map(fn(p) { p.0 <> "=" <> int.to_string(p.1) })
  |> string.join(" ")
}

pub fn main() {
  let words = dict.from_list([#("ada", 1200), #("ben", 800), #("cy", 300)])
  io.println(show_dict(dict.delete(from: words, delete: "cy")))
  io.println(show_dict(dict.drop(from: words, drop: ["ada", "zed"])))
  io.println(show_dict(dict.take(from: words, keeping: ["ben", "cy"])))
  io.println(show_dict(dict.filter(in: words, keeping: fn(_k, v) { v >= 800 })))
  io.println(show_dict(dict.merge(into: words, from: dict.from_list([#("cy", 1), #("dee", 2)]))))
  io.println(show_dict(dict.combine(words, dict.from_list([#("ada", 5)]), with: fn(a, b) { a + b })))
  io.println(int.to_string(dict.fold(over: words, from: 0, with: fn(acc, _k, v) { acc + v })))
  io.println(show_dict(dict.map_values(in: words, with: fn(_k, v) { v / 100 })))
  io.println(string.inspect(dict.is_empty(dict.new())) <> " " <> string.inspect(dict.has_key(words, "ben")))

  let a = set.from_list([1, 2, 3, 4])
  let b = set.from_list([3, 4, 5])
  io.println(show_set(set.insert(into: a, this: 9)))
  io.println(string.inspect(set.contains(in: a, this: 2)))
  io.println(show_set(set.delete(from: a, this: 1)))
  io.println(show_set(set.union(of: a, and: b)))
  io.println(show_set(set.intersection(of: a, and: b)))
  io.println(show_set(set.difference(from: a, minus: b)))
  io.println(show_set(set.symmetric_difference(of: a, and: b)))
  io.println(string.inspect(set.is_subset(set.from_list([3]), of: b)))
  io.println(string.inspect(set.is_disjoint(a, from: set.from_list([7]))))
  io.println(show_set(set.filter(in: a, keeping: int.is_even)))
  io.println(show_set(set.map(a, with: fn(x) { x * 10 })))
  io.println(int.to_string(set.fold(over: a, from: 0, with: fn(acc, x) { acc + x })))
  io.println(show_set(set.take(from: a, keeping: [1, 9])))
  io.println(show_set(set.drop(from: a, drop: [1, 2])))
  io.println(string.inspect(set.is_empty(set.new())))
  let total = set.size(a)
  set.each(set.from_list([7]), fn(x) { io.println("each " <> int.to_string(x + total)) })

  let cast = [
    Character("Ada", set.from_list([1, 3, 4])),
    Character("Ben", set.from_list([2, 3])),
  ]
  let shared =
    list.fold(cast, set.from_list([1, 2, 3, 4]), fn(acc, c) {
      set.intersection(of: acc, and: c.scenes)
    })
  io.println("shared " <> show_set(shared))
  let by_scene =
    list.fold(cast, dict.new(), fn(acc, c) {
      set.fold(over: c.scenes, from: acc, with: fn(acc2, scene) {
        dict.upsert(in: acc2, update: int.to_string(scene), with: fn(found) {
          case found {
            option_value -> 1 + option_count(option_value)
          }
        })
      })
    })
  io.println(show_dict(by_scene))
}


fn option_count(found: Option(Int)) -> Int {
  case found {
    Some(n) -> n
    None -> 0
  }
}
