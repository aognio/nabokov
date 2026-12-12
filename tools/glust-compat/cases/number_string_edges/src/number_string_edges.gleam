import gleam/float
import gleam/int
import gleam/string

pub fn main() -> Nil {
  let zero = 0
  echo #(7 / zero, 7 % zero, -7 / 2, -7 % 2, 7 % -2)
  echo #(int.modulo(-7, 2), int.floor_divide(-7, 2), int.remainder(-7, 2), int.divide(1, 0))
  echo #(1.0 /. 0.0, -3.0 /. 2.0, float.modulo(-7.0, 2.0), float.divide(1.0, 0.0))
  echo #(int.parse("+5"), int.parse("-0"), int.parse(" 1"), int.parse("1_000"), int.parse(""))
  echo #(float.parse("1"), float.parse("1.5"), float.parse("-0.5"), float.parse(".5"))
  echo #(string.slice("hello", -3, 2), string.slice("hello", 1, 100), string.slice("hi", 5, 1))
  echo #(string.split("a,,b", ","), string.split("abc", ""), string.split("", ","))
  echo #(string.replace("aaa", "a", "bb"), string.replace("abc", "", "-"))
  echo #(string.drop_start("hello", 10), string.drop_end("hello", 2), string.crop("hello world", "o"))
  echo #(string.pad_start("7", 3, "0"), string.pad_end("ab", 5, "xy"), string.pad_start("long", 2, "0"))
  echo "line\nbreak\r\u{0}end"
  echo #(int.to_string(-0), int.absolute_value(-5), int.clamp(15, 0, 10), int.is_even(-2))
  echo #(float.round(2.5), float.round(-2.5), float.truncate(-2.7), float.floor(-2.5), float.ceiling(2.1))
  echo #(int.to_float(3), float.absolute_value(-1.5), float.negate(2.0), float.min(1.0, -1.0))
  echo #(string.starts_with("", ""), string.ends_with("abc", ""), string.contains("abc", ""))
  echo string.to_utf_codepoints("añ") |> fn(cps) { #(cps, string.from_utf_codepoints(cps)) }
  Nil
}
