import gleam/io
import gleam/list
import gleam/string

const tab = "\t"

const quote_mark = "\""

fn kind(s: String) -> String {
  case s {
    "\n" -> "newline"
    "\t" -> "tab"
    "\"" -> "quote"
    "\\" -> "backslash"
    "\u{00E9}" -> "e-acute"
    "a\nb" -> "two lines"
    _ -> "other"
  }
}

fn prefix(s: String) -> String {
  case s {
    "\t" <> rest -> "tab then " <> rest
    "\"" <> rest -> "quote then " <> rest
    "\\n" <> rest -> "backslash-n then " <> rest
    "\u{1F4D6}" <> rest -> "book then " <> rest
    "\r\n" <> rest -> "crlf then " <> rest
    _ -> "no prefix"
  }
}

fn bytes(b: BitArray) -> String {
  case b {
    <<"\n":utf8, _:bytes>> -> "starts with newline"
    <<"\u{00E9}":utf8, _:bytes>> -> "starts with e-acute"
    <<"\"q\"":utf8>> -> "quoted q"
    _ -> "other bytes"
  }
}

pub fn main() {
  ["\n", "\t", "\"", "\\", "é", "a\nb", "x"]
  |> list.each(fn(s) { io.println(kind(s)) })
  ["\tx", "\"y", "\\nz", "📖w", "\r\nv", "n"]
  |> list.each(fn(s) { io.println(prefix(s)) })
  io.println(bytes(<<"\nabc":utf8>>))
  io.println(bytes(<<"éa":utf8>>))
  io.println(bytes(<<"\"q\"":utf8>>))
  io.println(bytes(<<"q":utf8>>))
  echo tab == "\t"
  echo string.length(quote_mark <> tab)
  echo string.inspect("\t\"\\\u{00E9}\r\n")
  echo "\u{1F600}\u{0007}"
}
