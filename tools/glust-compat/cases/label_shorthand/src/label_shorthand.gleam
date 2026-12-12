import gleam/int
import gleam/io
import gleam/list
import gleam/string

pub type Scene {
  Scene(title: String, chapter: Int, words: Int)
}

fn make(title title: String, chapter chapter: Int, words words: Int) -> Scene {
  Scene(title:, chapter:, words:)
}

fn describe(scene: Scene) -> String {
  let Scene(title:, chapter:, words:) = scene
  title <> " (ch " <> int.to_string(chapter) <> ", " <> int.to_string(words) <> " words)"
}

fn pad(text: String, to width: Int, with fill: String) -> String {
  string.pad_start(text, to: width, with: fill)
}

fn between(low low: Int, high high: Int, value value: Int) -> Bool {
  value >= low && value <= high
}

pub fn main() {
  let title = "Arrival"
  let words = 1200
  let a = make(words:, title:, chapter: 3)
  let b = make(chapter: 1, words: 800, title: "Departure")
  let c = Scene(..a, title: "Return", chapter: 7)
  [a, b, c]
  |> list.map(describe)
  |> list.each(io.println)

  let in_range = between(low: 2, high: 5, value: _)
  [1, 3, 5, 6]
  |> list.filter(in_range)
  |> echo

  let pad5 = pad(_, to: 5, with: "0")
  ["7", "42", "12345"]
  |> list.map(pad5)
  |> string.join(",")
  |> io.println

  [a, b, c]
  |> list.map(fn(s) { s.words })
  |> list.fold(0, int.add)
  |> int.to_string
  |> pad(with: ".", to: 8)
  |> io.println

  let Scene(chapter:, ..) = c
  echo chapter
  case b {
    Scene(title: "Departure", words:, ..) if words < 1000 -> io.println("short departure")
    _ -> io.println("other")
  }
}
