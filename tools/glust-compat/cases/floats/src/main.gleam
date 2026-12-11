// float.to_string must match Gleam: a whole number keeps ".0".
// Glust printed 1.0 as "1" (Rust's `{}` format). Found while adding floats
// to Nabokov's JSON encoder (patch 0022).
import gleam/float
import gleam/io

pub fn main() {
  io.println(float.to_string(1.0))
  io.println(float.to_string(-3.0))
  io.println(float.to_string(2.5))
  io.println(float.to_string(0.1))
  io.println(float.to_string(0.0))
}
