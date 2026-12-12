import gleam/dict
import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/order
import gleam/result
import gleam/string

pub type Date {
  Date(year: Int, month: Int, day: Int)
}

pub type Fragment {
  Fragment(date: Option(Date), tags: List(String), people: List(String), text: String)
}

pub type ParseError {
  BadDate(String)
  Empty
}

fn parse_date(text: String) -> Result(Date, ParseError) {
  case string.split(text, "-") |> list.map(int.parse) {
    [Ok(y), Ok(m), Ok(d)] if m >= 1 && m <= 12 && d >= 1 && d <= 31 -> Ok(Date(y, m, d))
    _ -> Error(BadDate(text))
  }
}

fn parse(line: String) -> Result(Fragment, ParseError) {
  use <- bool_guard(string.trim(line) == "", Error(Empty))
  let #(head, text) = string.split_once(line, ": ") |> result.unwrap(#("", line))
  let words = string.split(head, " ") |> list.filter(fn(w) { w != "" })
  let #(date_words, rest) = list.partition(words, fn(w) { string.contains(w, "-") })
  use date <- result.try(case date_words {
    [] -> Ok(None)
    [d, ..] -> parse_date(d) |> result.map(Some)
  })
  let tags = list.filter_map(rest, fn(w) {
    case w {
      "#" <> tag -> Ok(tag)
      _ -> Error(Nil)
    }
  })
  let people = list.filter_map(rest, fn(w) {
    case w {
      "@" <> who -> Ok(string.capitalise(who))
      _ -> Error(Nil)
    }
  })
  Ok(Fragment(date:, tags:, people:, text: string.trim(text)))
}

fn bool_guard(when: Bool, return: a, otherwise: fn() -> a) -> a {
  case when {
    True -> return
    False -> otherwise()
  }
}

fn compare_dates(a: Option(Date), b: Option(Date)) -> order.Order {
  case a, b {
    None, None -> order.Eq
    None, Some(_) -> order.Gt
    Some(_), None -> order.Lt
    Some(x), Some(y) ->
      int.compare(x.year, y.year)
      |> order.break_tie(int.compare(x.month, y.month))
      |> order.break_tie(int.compare(x.day, y.day))
  }
}

pub fn main() -> Nil {
  let lines = [
    "2026-03-02 #plot @anna: She leaves the house.",
    "#mood @boris @anna: Rain all day.",
    "2025-12-31 #plot: The letter arrives.",
    "",
    "2026-13-01 #plot: Bad month.",
    "No header at all",
  ]
  let #(good, bad) = list.map(lines, parse) |> result.partition
  echo bad
  let sorted = list.sort(good, fn(a, b) { compare_dates(a.date, b.date) })
  echo list.map(sorted, fn(f) { f.text })
  let by_tag =
    list.flat_map(sorted, fn(f) { list.map(f.tags, fn(t) { #(t, f.text) }) })
    |> list.group(fn(pair) { pair.0 })
    |> dict.map_values(fn(_, pairs) { list.map(pairs, fn(p) { p.1 }) |> list.reverse })
  echo by_tag
  echo list.flat_map(good, fn(f) { f.people }) |> list.unique |> list.sort(string.compare)
  echo list.find(sorted, fn(f) { f.date == None }) |> result.map(fn(f) { f.people })
  Nil
}
