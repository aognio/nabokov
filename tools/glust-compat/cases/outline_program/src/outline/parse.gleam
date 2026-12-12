import gleam/int
import gleam/list
import gleam/result
import gleam/string
import outline/model.{type Fragment, Fragment}

pub type ParseError {
  BadLine(line: Int, reason: String)
}

/// Line format: day|tag,tag|text
pub fn line(n: Int, raw: String) -> Result(Fragment, ParseError) {
  let fail = fn(reason) { BadLine(n, reason) }
  case string.split(raw, "|") {
    [day, tags, text] -> {
      use day <- result.try(case string.trim(day) {
        "" -> Ok(model.default_day)
        d -> int.parse(d) |> result.replace_error(fail("bad day " <> d))
      })
      use tags <- result.try(
        tags
        |> string.split(",")
        |> list.filter(fn(t) { t != "" })
        |> list.try_map(model.parse_tag)
        |> result.map_error(fail),
      )
      Ok(Fragment(id: n, text: string.trim(text), tags:, day:))
    }
    parts -> Error(fail("expected 3 parts, got " <> int.to_string(list.length(parts))))
  }
}

pub fn document(text: String) -> #(List(Fragment), List(ParseError)) {
  text
  |> string.split("\n")
  |> list.index_map(fn(l, i) { #(i + 1, l) })
  |> list.filter(fn(p) { !string.starts_with(p.1, "--") && p.1 != "" })
  |> list.map(fn(p) { line(p.0, p.1) })
  |> result.partition
  |> fn(pair) { #(list.reverse(pair.0), list.reverse(pair.1)) }
}
