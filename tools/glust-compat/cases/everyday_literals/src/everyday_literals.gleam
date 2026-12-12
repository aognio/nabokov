import gleam/int
import gleam/io
import gleam/list
import gleam/string

pub type Span {
  Span(start: Int, end: Int, label: String)
}

fn make(label label: String, from start: Int, to end: Int) -> Span {
  Span(start:, end:, label:)
}

fn shift(span: Span, by offset: Int) -> Span {
  Span(..span, start: span.start + offset, end: span.end + offset)
}

pub fn main() -> Nil {
  echo [1_000_000, 0xFF, 0o17, 0b1010, -42]
  echo [1.5e3, 2.0e-2, 0.5, -1.25, 1_000.5]
  echo "tab\there"
  echo "quote \" and backslash \\"
  echo "smile \u{1F600} e\u{301}"
  echo "form\ffeed"
  echo "line one
line two"
  echo make(from: 2, to: 5, label: "x")
  echo make("y", to: 9, from: 1)
  echo make(to: 3, label: "z", from: 0) |> shift(by: 10)
  let shifted = list.map([make("a", 0, 1)], shift(_, by: 5))
  echo shifted
  echo list.fold(over: [1, 2, 3], from: 10, with: int.add)
  echo string.pad_start("7", to: 3, with: "0")
  echo int.to_base_string(255, 16)
  echo int.to_base2(5)
  echo int.to_base16(255)
  echo int.to_base36(35)
  echo 7 / 0
  echo 7 % 0
  echo -7 / 2
  echo -7 % 2
  echo 1.0 /. 0.0
  echo int.remainder(-7, by: 2)
  echo int.modulo(-7, by: 2)
  echo int.floor_divide(-7, by: 2)
  echo int.divide(7, by: 0)
  let assert Ok(n) = int.parse("12") as "should parse {n}"
  echo n
  io.println("done")
}
