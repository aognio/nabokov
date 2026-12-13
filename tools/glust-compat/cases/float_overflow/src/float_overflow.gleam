import gleam/float
import gleam/io

// G0.100: on Erlang a Float operator whose result is too large raises
// `badarith`, and `gleam run` reports it as an error outside Gleam.
fn scale(words: Float, factor: Float) -> Float {
  words *. factor
}

pub fn main() {
  io.println(float.to_string(scale(1200.0, 1.5)))
  io.println(float.to_string(scale(1.0e300, 1.0e10)))
  io.println("not reached")
}
