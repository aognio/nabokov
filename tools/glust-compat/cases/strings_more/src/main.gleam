// Gleam string functions added to Glust in patch 0023.
import gleam/io
import gleam/string

pub fn main() {
  io.println(string.repeat("ab", 3) <> "|" <> string.repeat("x", 0))
  io.println(string.pad_start("7", to: 3, with: "0") <> " " <> string.pad_end("ab", 5, "xy"))
  io.println(string.drop_start("SRC-12", up_to: 4) <> " " <> string.drop_end("word*", 1))
  io.println(string.slice("gleam", at_index: 1, length: 2) <> " " <> string.slice("gleam", -3, 2))
  let pair = case string.split_once("a:b:c", on: ":") {
    Ok(#(before, after)) -> before <> "+" <> after
    Error(Nil) -> "none"
  }
  io.println(pair)
  let ends = case string.first("vera"), string.last("") {
    Ok(f), Error(Nil) -> f <> " none"
    _, _ -> "wrong"
  }
  io.println(ends)
  io.println(string.capitalise("vERA") <> " " <> string.append("har", "bour"))
  io.println(string.join(string.to_graphemes("abc"), ","))
  io.println(string.crop("The harbour light", before: "harbour"))
}
