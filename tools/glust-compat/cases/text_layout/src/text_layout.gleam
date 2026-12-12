import gleam/dict
import gleam/int
import gleam/io
import gleam/list
import gleam/order
import gleam/string
import gleam/string_tree

const text = "It was a bright cold day in April, and the clocks were striking
thirteen. Winston Smith, his chin nuzzled into his breast in an effort to
escape the vile wind, slipped quickly through the glass doors."

fn words(text: String) -> List(String) {
  text
  |> string.replace("\n", " ")
  |> string.split(" ")
  |> list.filter(fn(w) { w != "" })
}

fn clean(word: String) -> String {
  word
  |> string.lowercase
  |> string.to_graphemes
  |> list.filter(fn(c) { string.lowercase(c) != string.uppercase(c) })
  |> string.concat
}

pub fn wrap(words: List(String), width: Int) -> List(String) {
  let #(lines, current) =
    list.fold(words, #([], ""), fn(state, word) {
      let #(lines, current) = state
      case current {
        "" -> #(lines, word)
        _ ->
          case string.length(current) + 1 + string.length(word) <= width {
            True -> #(lines, current <> " " <> word)
            False -> #([current, ..lines], word)
          }
      }
    })
  list.reverse([current, ..lines])
}

fn title_case(line: String) -> String {
  line
  |> string.split(" ")
  |> list.map(string.capitalise)
  |> string.join(" ")
}

fn justify(line: String, width: Int) -> String {
  let gaps = string.split(line, " ")
  case gaps {
    [] | [_] -> line
    [first, ..rest] -> {
      let spaces = width - string.length(string.replace(line, " ", ""))
      let slots = list.length(rest)
      let base = spaces / slots
      let extra = spaces % slots
      let tree =
        list.index_fold(rest, string_tree.from_string(first), fn(tree, word, i) {
          let pad = case i < extra {
            True -> base + 1
            False -> base
          }
          tree
          |> string_tree.append(string.repeat(" ", pad))
          |> string_tree.append(word)
        })
      string_tree.to_string(tree)
    }
  }
}

pub fn main() -> Nil {
  let ws = words(text)
  echo list.length(ws)
  let lines = wrap(ws, 30)
  list.each(lines, fn(line) { io.println("|" <> string.pad_end(line, 30, " ") <> "|") })
  list.each(lines, fn(line) { io.println("|" <> justify(line, 30) <> "|") })
  io.println(title_case("the ministry of truth"))

  let freq =
    ws
    |> list.map(clean)
    |> list.filter(fn(w) { string.length(w) > 3 })
    |> list.fold(dict.new(), fn(d, w) {
      dict.insert(d, w, { dict.get(d, w) |> unwrap_or(0) } + 1)
    })
  let top =
    dict.to_list(freq)
    |> list.sort(fn(a, b) {
      case int.compare(b.1, a.1) {
        order.Eq -> string.compare(a.0, b.0)
        other -> other
      }
    })
    |> list.take(5)
  echo top
  echo string.first("Winston")
  echo string.last("Smith")
  echo string.byte_size("día")
  echo string.length("día")
  echo list.window_by_2([1, 2, 3])
  echo string.to_utf_codepoints("hé") |> list.map(string.utf_codepoint_to_int)
  echo string.trim_start("  x ") <> "|"
  echo string.ends_with("doors.", ".")
  echo string.split("a b", "") |> list.length
  echo list.map(lines, string.length) |> list.max(int.compare)
  Nil
}

fn unwrap_or(r: Result(a, b), default: a) -> a {
  case r {
    Ok(v) -> v
    Error(_) -> default
  }
}
