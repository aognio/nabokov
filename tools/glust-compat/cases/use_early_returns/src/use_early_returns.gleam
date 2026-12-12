import gleam/bool
import gleam/dict
import gleam/int
import gleam/io
import gleam/list
import gleam/result
import gleam/string

pub type Draft {
  Draft(name: String, scenes: List(String), notes: dict.Dict(String, String))
}

fn adder(n: Int) -> fn(Int) -> Int {
  fn(x) { x + n }
}

fn compose(f: fn(a) -> b, g: fn(b) -> c) -> fn(a) -> c {
  fn(x) { g(f(x)) }
}

fn check(draft: Draft) -> Result(String, String) {
  use <- bool.guard(draft.name == "", Error("no name"))
  use <- bool.lazy_guard(list.is_empty(draft.scenes), fn() {
    Error(draft.name <> " has no scenes")
  })
  use first <- result.try(list.first(draft.scenes) |> result.replace_error("?"))
  use note <- result.try(
    dict.get(draft.notes, first)
    |> result.map_error(fn(_) { "no note for " <> first }),
  )
  Ok(draft.name <> ": " <> first <> " -> " <> note)
}

fn count_with(items: List(String), pred: fn(String) -> Bool) -> Int {
  use total, item <- list.fold(items, 0)
  case pred(item) {
    True -> total + 1
    False -> total
  }
}

pub fn main() {
  let scenes = ["dawn", "storm", "harbor"]
  let notes = dict.from_list([#("dawn", "quiet"), #("storm", "loud")])
  let has = fn(s) { list.contains(scenes, s) }
  let d = Draft("Tide", scenes, notes)
  echo has("storm")
  echo scenes
  echo list.length(d.scenes)
  let lengths = list.map(scenes, string.length)
  echo lengths
  let tagged = list.map(scenes, fn(s) { #(s, dict.has_key(notes, s)) })
  echo tagged
  echo dict.size(notes)

  [d, Draft("", [], notes), Draft("Empty", [], notes),
   Draft("Late", ["harbor"], notes)]
  |> list.map(check)
  |> list.each(fn(r) {
    case r {
      Ok(s) -> io.println("ok " <> s)
      Error(e) -> io.println("error " <> e)
    }
  })

  let add3 = adder(3)
  let twice = compose(add3, add3)
  let show = compose(twice, int.to_string)
  echo show(10)
  echo count_with(scenes, fn(s) { string.length(s) > 4 })
  let long = fn(s) { string.length(s) > 4 }
  echo count_with(scenes, long)
  echo list.filter(scenes, long)
  echo d.name
  let d2 = Draft(..d, scenes: list.reverse(d.scenes))
  echo d2.scenes
  echo d.scenes
}
