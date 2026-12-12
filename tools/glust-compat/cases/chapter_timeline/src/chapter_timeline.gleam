import gleam/dict.{type Dict}
import gleam/int
import gleam/io
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/order
import gleam/string

pub type Chapter {
  Chapter(number: Int, title: String, day: Int, pov: String, text: String)
}

pub type Stats {
  Stats(words: Int, sentences: Int, longest: Option(String))
}

fn words(text: String) -> List(String) {
  text
  |> string.replace("\n", " ")
  |> string.split(" ")
  |> list.map(string.trim)
  |> list.filter(fn(w) { w != "" })
}

fn stats(c: Chapter) -> Stats {
  let ws = words(c.text)
  let sentences =
    c.text
    |> string.to_graphemes
    |> list.filter(fn(g) { g == "." || g == "!" || g == "?" })
    |> list.length
  let longest =
    list.fold(ws, None, fn(best, w) {
      case best {
        None -> Some(w)
        Some(b) ->
          case string.length(w) > string.length(b) {
            True -> Some(w)
            False -> best
          }
      }
    })
  Stats(list.length(ws), sentences, longest)
}

fn by_pov(chapters: List(Chapter)) -> Dict(String, List(Int)) {
  list.fold(chapters, dict.new(), fn(acc, c) {
    dict.upsert(acc, c.pov, fn(existing) {
      case existing {
        Some(ns) -> [c.number, ..ns]
        None -> [c.number]
      }
    })
  })
  |> dict.map_values(fn(_, ns) { list.reverse(ns) })
}

fn row(c: Chapter, s: Stats) -> String {
  string.pad_start(int.to_string(c.number), 3, " ")
  <> "  "
  <> string.pad_end(c.title, 18, ".")
  <> " day "
  <> string.pad_start(int.to_string(c.day), 2, "0")
  <> "  "
  <> string.pad_start(int.to_string(s.words), 4, " ")
  <> " w  "
  <> int.to_string(s.sentences)
  <> " s  "
  <> option.unwrap(s.longest, "-")
}

fn gaps(chapters: List(Chapter)) -> List(#(Int, Int)) {
  chapters
  |> list.sort(fn(a, b) { int.compare(a.day, b.day) })
  |> list.window_by_2
  |> list.filter_map(fn(pair) {
    let #(a, b) = pair
    case b.day - a.day > 1 {
      True -> Ok(#(a.day, b.day))
      False -> Error(Nil)
    }
  })
}

pub fn main() {
  let chapters = [
    Chapter(1, "The harbour", 1, "Ines", "Rain came early. Ines waited by the boats."),
    Chapter(2, "Letters", 2, "Tomas", "He read the letter twice!\nThen he burned it."),
    Chapter(3, "", 5, "Ines", ""),
    Chapter(4, "Market day", 4, "Odile", "Bread, fish, salt. Odile counted coins? No."),
    Chapter(5, "Return", 9, "Tomas", "Nine days later the ship returned."),
  ]
  let all = list.map(chapters, fn(c) { #(c, stats(c)) })
  list.each(all, fn(p) { io.println(row(p.0, p.1)) })

  let total = list.fold(all, 0, fn(acc, p) { acc + { p.1 }.words })
  io.println("total words: " <> int.to_string(total))

  let empty = list.filter(all, fn(p) { { p.1 }.words == 0 })
  echo list.map(empty, fn(p) { { p.0 }.number })

  let povs = by_pov(chapters)
  povs
  |> dict.to_list
  |> list.sort(fn(a, b) { string.compare(a.0, b.0) })
  |> list.each(fn(p) {
    io.println(p.0 <> ": " <> string.join(list.map(p.1, int.to_string), ", "))
  })

  echo gaps(chapters)

  let longest_chapter =
    list.reduce(all, fn(a, b) {
      case int.compare({ a.1 }.words, { b.1 }.words) {
        order.Lt -> b
        _ -> a
      }
    })
  case longest_chapter {
    Ok(#(c, s)) -> io.println("longest: " <> c.title <> " (" <> int.to_string(s.words) <> ")")
    Error(_) -> io.println("no chapters")
  }

  let chrono =
    chapters
    |> list.sort(fn(a, b) {
      int.compare(a.day, b.day)
      |> order.break_tie(int.compare(a.number, b.number))
    })
    |> list.map(fn(c) { c.number })
  echo chrono
  echo list.map(all, fn(p) { p.1 })
}
