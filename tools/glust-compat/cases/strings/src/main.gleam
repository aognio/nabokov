import gleam/io
import gleam/int
import gleam/list
import gleam/string

pub fn main() {
  let text = "line one\nline two\tTabbed \"quoted\" \\ back"
  let lines = string.split(text, "\n")
  io.println(int.to_string(list.length(lines)))
  io.println(string.uppercase("ñandú"))
  io.println(int.to_string(string.length("ñandú")))
  io.println(string.replace("a-b-c", "-", "+"))
  io.println(case string.contains(text, "quoted") {
    True -> "has quote"
    False -> "no"
  })
  io.println("\u{1F4D6} book")
}
