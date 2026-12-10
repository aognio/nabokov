// Bit array patterns: byte literals, byte variables, utf8 literals and a
// final bytes rest; also io.println_error.
import gleam/int
import gleam/io

fn header(data: BitArray) -> String {
  case data {
    <<"GL":utf8, version, _:bytes>> -> "glue v" <> int.to_string(version)
    <<0xFF, 0xD8, _:bytes>> -> "jpeg"
    <<>> -> "empty"
    <<first, _:bytes>> if first > 127 -> "high " <> int.to_string(first)
    _ -> "unknown"
  }
}

fn sum(data: BitArray) -> Int {
  case data {
    <<x, rest:bytes>> -> x + sum(rest)
    _ -> 0
  }
}

pub fn main() {
  io.println(header(<<"GL":utf8, 3, 9>>))
  io.println(header(<<255, 216, 1>>))
  io.println(header(<<>>))
  io.println(header(<<200>>))
  io.println(header(<<7>>))
  io.println(int.to_string(sum(<<1, 2, 3, 250>>)))
  let assert Ok(<<a, b>>) = Ok(<<4, 5>>)
  io.println(int.to_string(a * b))
  io.println_error("this goes to standard error")
}
