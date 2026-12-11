import gleam/float
import gleam/io
import lib/shapes

pub fn main() {
  io.println(float.to_string(shapes.to_metres(10.0, shapes.Foot)))
  io.println(float.to_string(shapes.metres(2.5)))
  let unit = shapes.default_unit
  io.println(case unit {
    shapes.Metre -> "metre"
    shapes.Foot -> "foot"
  })
}
