//// A small, strict subset of YAML for flat records such as the
//// relationship example in spec §14.2:
////
//// ```yaml
//// subject: CHR-000042
//// predicate: knows
//// evidence:
////   - SRC-000032
////   - NOT-000184
//// ```
////
//// Supported: `key: value` lines, a key followed by `- item` lines (or a
//// flow list `[a, b]`), comments, blank lines, `---` between documents,
//// and values in double or single quotes. Every value is read as text;
//// the caller decides what it means. Anything else (nested maps,
//// multi-line text, anchors) is refused with its line number, so a file
//// is never half understood. Needs no YAML library.

import gleam/int
import gleam/list
import gleam/result
import gleam/string
import nabokov_core/text

pub type Value {
  Scalar(String)
  Items(List(String))
}

/// One record: its keys in file order.
pub type Record =
  List(#(String, Value))

/// Read every document in `input`. Empty documents are skipped.
pub fn parse(input: String) -> Result(List(Record), String) {
  let lines =
    input
    |> string.replace("\r\n", "\n")
    |> string.split("\n")
    |> list.index_map(fn(line, i) { #(i + 1, line) })
  use records <- result.try(parse_lines(lines, [], [], Closed))
  Ok(list.filter(records, fn(r) { r != [] }))
}

type Open {
  Closed
  /// A key whose `- item` lines are being read.
  ListOf(key: String, line: Int, items: List(String))
}

fn parse_lines(
  lines: List(#(Int, String)),
  current: Record,
  done: List(Record),
  open: Open,
) -> Result(List(Record), String) {
  case lines {
    [] -> {
      let current = close(current, open)
      Ok(list.reverse([list.reverse(current), ..done]))
    }
    [#(n, raw), ..rest] -> {
      let line = strip_comment(raw)
      let trimmed = string.trim(line)
      case trimmed {
        "" -> parse_lines(rest, current, done, open)
        "---" ->
          parse_lines(rest, [], [list.reverse(close(current, open)), ..done], Closed)
        "- " <> item | "-" <> item if trimmed != "-" -> {
          case open, string.starts_with(line, " ") || string.starts_with(line, "-") {
            ListOf(key, at, items), True -> {
              use value <- result.try(scalar(string.trim(item), n))
              parse_lines(rest, current, done, ListOf(key, at, [value, ..items]))
            }
            _, _ -> Error("line " <> int.to_string(n) <> ": a list item needs a key above it")
          }
        }
        _ ->
          case string.starts_with(line, " ") || string.starts_with(line, "\t") {
            True -> Error("line " <> int.to_string(n) <> ": nested values are not supported")
            False -> {
              use #(key, value) <- result.try(key_value(trimmed, n))
              let current = close(current, open)
              case list.any(current, fn(pair) { pair.0 == key }) {
                True -> Error("line " <> int.to_string(n) <> ": " <> key <> " is given twice")
                False ->
                  case value {
                    "" -> parse_lines(rest, current, done, ListOf(key, n, []))
                    "[" <> _ -> {
                      use items <- result.try(flow_list(value, n))
                      parse_lines(rest, [#(key, Items(items)), ..current], done, Closed)
                    }
                    _ -> {
                      use v <- result.try(scalar(value, n))
                      parse_lines(rest, [#(key, Scalar(v)), ..current], done, Closed)
                    }
                  }
              }
            }
          }
      }
    }
  }
}

fn close(current: Record, open: Open) -> Record {
  case open {
    Closed -> current
    ListOf(key, _, []) -> [#(key, Scalar("")), ..current]
    ListOf(key, _, items) -> [#(key, Items(list.reverse(items))), ..current]
  }
}

fn key_value(line: String, n: Int) -> Result(#(String, String), String) {
  let split = case text.split_once(line, ": ") {
    Ok(pair) -> Ok(pair)
    Error(Nil) ->
      case string.ends_with(line, ":") {
        True -> Ok(#(string.drop_end(line, 1), ""))
        False -> Error(Nil)
      }
  }
  case split {
    Ok(#(key, value)) -> {
      let key = string.trim(key)
      case key == "" || string.contains(key, " ") || string.contains(key, "\"") || string.contains(key, "'") {
        True -> Error("line " <> int.to_string(n) <> ": not a plain key: " <> key)
        False -> Ok(#(key, string.trim(value)))
      }
    }
    Error(Nil) -> Error("line " <> int.to_string(n) <> ": expected 'key: value'")
  }
}

/// A comment starts with `#` at the start of a line, or after a space,
/// outside quotes.
fn strip_comment(line: String) -> String {
  walk(string.to_graphemes(line), "", NoQuote, " ")
}

type Quote {
  NoQuote
  InDouble
  InSingle
}

fn walk(chars: List(String), acc: String, quote: Quote, previous: String) -> String {
  case chars {
    [] -> acc
    [c, ..rest] ->
      case quote, c {
        NoQuote, "#" if previous == " " || previous == "\t" -> acc
        NoQuote, "\"" -> walk(rest, acc <> c, InDouble, c)
        NoQuote, "'" -> walk(rest, acc <> c, InSingle, c)
        InDouble, "\\" ->
          case rest {
            [next, ..more] -> walk(more, acc <> c <> next, InDouble, next)
            [] -> acc <> c
          }
        InDouble, "\"" -> walk(rest, acc <> c, NoQuote, c)
        InSingle, "'" -> walk(rest, acc <> c, NoQuote, c)
        _, _ -> walk(rest, acc <> c, quote, c)
      }
  }
}

fn scalar(value: String, n: Int) -> Result(String, String) {
  let bad = fn(why) { Error("line " <> int.to_string(n) <> ": " <> why) }
  case value {
    "\"" <> rest ->
      case string.ends_with(rest, "\"") && rest != "" {
        True -> unescape_double(string.to_graphemes(string.drop_end(rest, 1)), "", n)
        False -> bad("a double-quoted value must end on the same line")
      }
    "'" <> rest ->
      case string.ends_with(rest, "'") && rest != "" {
        True -> Ok(string.replace(string.drop_end(rest, 1), "''", "'"))
        False -> bad("a single-quoted value must end on the same line")
      }
    "|" <> _ | ">" <> _ -> bad("multi-line values are not supported")
    "&" <> _ | "*" <> _ | "!" <> _ -> bad("anchors, aliases and tags are not supported")
    "{" <> _ -> bad("nested values are not supported")
    _ ->
      case text.split_once(value, ": ") {
        Ok(_) -> bad("nested values are not supported; quote a value that contains ': '")
        Error(Nil) -> Ok(value)
      }
  }
}

fn unescape_double(chars: List(String), acc: String, n: Int) -> Result(String, String) {
  case chars {
    [] -> Ok(acc)
    ["\\", c, ..rest] ->
      case c {
        "\"" | "\\" -> unescape_double(rest, acc <> c, n)
        "n" -> unescape_double(rest, acc <> "\n", n)
        "t" -> unescape_double(rest, acc <> "\t", n)
        _ -> Error("line " <> int.to_string(n) <> ": unknown escape \\" <> c)
      }
    ["\"", ..] -> Error("line " <> int.to_string(n) <> ": a quote inside a double-quoted value needs \\\"")
    [c, ..rest] -> unescape_double(rest, acc <> c, n)
  }
}

fn flow_list(value: String, n: Int) -> Result(List(String), String) {
  case string.ends_with(value, "]") {
    False -> Error("line " <> int.to_string(n) <> ": a list in [ ] must end on the same line")
    True -> {
      let inner = string.trim(string.drop_end(string.drop_start(value, 1), 1))
      case inner {
        "" -> Ok([])
        _ ->
          inner
          |> string.split(",")
          |> list.try_map(fn(item) {
            case string.trim(item) {
              "" -> Error("line " <> int.to_string(n) <> ": an empty item in a list")
              "[" <> _ -> Error("line " <> int.to_string(n) <> ": nested lists are not supported")
              item -> scalar(item, n)
            }
          })
      }
    }
  }
}

/// The text of one key, if it is a single value.
pub fn text_of(record: Record, key: String) -> Result(String, Nil) {
  case list.key_find(record, key) {
    Ok(Scalar(v)) -> Ok(v)
    _ -> Error(Nil)
  }
}

/// The items of one key. A single value counts as one item; an absent or
/// empty key as none.
pub fn items_of(record: Record, key: String) -> List(String) {
  case list.key_find(record, key) {
    Ok(Items(items)) -> items
    Ok(Scalar("")) -> []
    Ok(Scalar(v)) -> [v]
    Error(Nil) -> []
  }
}

/// Write one record. Values that would read back differently are quoted.
pub fn render(record: Record) -> String {
  record
  |> list.map(fn(pair) {
    case pair.1 {
      Scalar(v) -> pair.0 <> ": " <> quote(v) <> "\n"
      Items([]) -> pair.0 <> ": []\n"
      Items(items) -> pair.0 <> ":\n" <> string.concat(list.map(items, fn(i) { "  - " <> quote(i) <> "\n" }))
    }
  })
  |> string.concat
}

fn quote(v: String) -> String {
  let plain =
    v != ""
    && string.trim(v) == v
    && !string.contains(v, ": ")
    && !string.contains(v, " #")
    && !string.contains(v, "\n")
    && !string.contains(v, "\t")
    && !string.ends_with(v, ":")
    && !list.any(["\"", "'", "#", "-", "[", "{", "|", ">", "&", "*", "!", "%", "@", "`", ","], fn(p) {
      string.starts_with(v, p)
    })
    && v != "---"
  case plain {
    True -> v
    False ->
      "\""
      <> v
      |> string.replace("\\", "\\\\")
      |> string.replace("\"", "\\\"")
      |> string.replace("\n", "\\n")
      |> string.replace("\t", "\\t")
      <> "\""
  }
}
