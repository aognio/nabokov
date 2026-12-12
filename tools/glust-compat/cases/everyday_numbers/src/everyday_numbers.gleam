//// Floats as Gleam on Erlang writes them, and the number helpers from
//// glust patches 0075 and 0076. Synthetic values only.
import gleam/float
import gleam/int
import gleam/io
import gleam/list
import gleam/string

pub fn main() -> Nil {
  [1.0, 100.0, 1000.0, 1024.0, 1500.0, 12_000.0, 123_456.0, 0.5, 0.001, 0.0001,
    0.00001, 0.000123, -1000.0, 1.0e300, 1.5e-300, 0.1 +. 0.2]
  |> list.map(float.to_string)
  |> string.join(" ")
  |> io.println

  io.println(string.inspect([1000.0, 2.5]))
  io.println(string.inspect(float.divide(1.0, by: 0.0)))
  io.println(string.inspect(float.divide(3.0, by: 2.0)))
  io.println(string.inspect(float.to_precision(3.14159, 2)))
  io.println(string.inspect(float.to_precision(1234.5, -2)))
  io.println(string.inspect(float.logarithm(1.0)))
  io.println(string.inspect(float.logarithm(-1.0)))
  io.println(string.inspect(float.exponential(0.0)))
  io.println(string.inspect(float.loosely_compare(1.0, with: 1.05, tolerating: 0.1)))
  io.println(string.inspect(float.loosely_compare(1.0, with: 2.0, tolerating: 0.1)))

  let words = 1234
  let pages = int.to_float(words) /. 250.0
  io.println("pages: " <> float.to_string(float.to_precision(pages, 1)))

  [
    int.bitwise_and(12, 10),
    int.bitwise_or(12, 10),
    int.bitwise_exclusive_or(12, 10),
    int.bitwise_not(0),
    int.bitwise_shift_left(1, 4),
    int.bitwise_shift_right(-16, 2),
  ]
  |> string.inspect
  |> io.println
  echo 1.0e3
  Nil
}
