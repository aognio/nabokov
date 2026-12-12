import gleam/float
import gleam/int
import gleam/list

pub fn main() -> Nil {
  let floats = ["1e5", "1.0e5", "1.5E3", "1.0e+2", "1.0e-2", "inf", "NaN", "+1.5", "1.", "-.5", "1_000.0", " 1.0", "007.50"]
  echo list.map(floats, float.parse)
  let ints = ["0x1F", "1.0", "--1", "007", "-", "+", "9223372036854775807", "1 "]
  echo list.map(ints, int.parse)
  echo #(int.base_parse("ff", 16), int.base_parse("-101", 2), int.base_parse("z", 36), int.base_parse("12", 1))
  Nil
}
