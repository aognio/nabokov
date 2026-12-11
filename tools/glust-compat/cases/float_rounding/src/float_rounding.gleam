// G0.39: float.floor and float.ceiling return a Float, as in Gleam's stdlib.
import gleam/float
import gleam/int
import gleam/io

pub fn main() {
  io.println(float.to_string(float.floor(2.5)))
  io.println(float.to_string(float.ceiling(-1.5)))
  io.println(int.to_string(float.round(2.5)))
  io.println(int.to_string(float.truncate(-2.7)))
  let x = 3.0
  io.println(case float.floor(x) == x {
    True -> "whole"
    False -> "fraction"
  })
}
