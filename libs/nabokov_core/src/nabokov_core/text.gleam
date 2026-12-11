//// Small text helpers that the Glust standard library does not provide yet.

import gleam/list
import gleam/string

/// Join strings with a separator. Uses the native string.join: a fold with
/// `<>` copies the joined text at every step in Glust (G0.31).
pub fn join(parts: List(String), separator: String) -> String {
  string.join(parts, separator)
}

/// Pad a string on the left with `fill` until it has `width` characters.
pub fn pad_left(text: String, width: Int, fill: String) -> String {
  case string.length(text) < width {
    True -> pad_left(fill <> text, width, fill)
    False -> text
  }
}

/// Repeat a string `times` times.
pub fn repeat(text: String, times: Int) -> String {
  case times <= 0 {
    True -> ""
    False -> text <> repeat(text, times - 1)
  }
}

/// True when every character is an ASCII digit and there is at least one.
pub fn is_digits(text: String) -> Bool {
  case text {
    "" -> False
    _ ->
      list.fold(string.split(text, ""), True, fn(ok, c) {
        ok && string.contains("0123456789", c)
      })
  }
}

/// Split on the first occurrence of `separator`.
pub fn split_once(text: String, separator: String) -> Result(#(String, String), Nil) {
  case string.split(text, separator) {
    [] -> Error(Nil)
    [_] -> Error(Nil)
    [head, ..rest] -> Ok(#(head, join(rest, separator)))
  }
}

/// Shorten text to at most `max` characters, adding an ellipsis when cut.
pub fn truncate(text: String, max: Int) -> String {
  case string.length(text) > max {
    True -> string.substring(text, 0, max - 1) <> "…"
    False -> text
  }
}

/// Collapse every run of whitespace (space, tab, newline) into one space.
pub fn squash_whitespace(text: String) -> String {
  let words =
    text
    |> string.replace("\n", " ")
    |> string.replace("\t", " ")
    |> string.replace("\r", " ")
    |> string.split(" ")
    |> list.filter(fn(w) { w != "" })
  join(words, " ")
}
