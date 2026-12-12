import gleam/float
import gleam/int
import gleam/order

pub fn main() -> Nil {
  echo #(int.power(2, 10.0), int.power(-8, 0.5), int.power(0, -1.0), int.power(2, -1.0))
  echo #(int.square_root(-4), int.square_root(16), int.clamp(15, min: 0, max: 10), int.clamp(5, 10, 0))
  echo #(int.floor_divide(-7, 2), int.floor_divide(7, 0), int.modulo(-7, 3), int.modulo(7, -3), int.modulo(1, 0))
  echo #(int.remainder(-7, 3), int.divide(-7, 2), int.divide(1, 0))
  echo #(int.digits(-123, 10), int.digits(5, 1), int.undigits([1, 2, 3], 10), int.undigits([1, 12], 10))
  echo #(int.to_base_string(255, 16), int.to_base_string(10, 1), int.to_base_string(-255, 16), int.to_base36(35))
  echo #(int.sum([]), int.product([]), int.absolute_value(-5), int.negate(0), int.to_float(3))
  echo #(float.round(-2.5), float.round(2.5), float.truncate(-2.7), float.floor(-2.5), float.ceiling(-2.5))
  echo #(float.to_precision(3.14159, 2), float.to_precision(1234.5, -2), float.to_precision(-1.5, 0))
  echo #(float.logarithm(0.0), float.logarithm(1.0), float.exponential(0.0))
  echo #(float.power(-8.0, 0.5), float.power(0.0, -1.0), float.power(-8.0, 3.0), float.square_root(-1.0))
  echo #(float.modulo(-7.0, 3.0), float.modulo(1.0, 0.0), float.divide(1.0, 0.0), float.divide(1.0, 4.0))
  echo #(float.loosely_equals(0.1 +. 0.2, 0.3, tolerating: 0.0001), 0.1 +. 0.2 == 0.3, float.clamp(1.5, min: 2.0, max: 3.0))
  echo #(order.negate(order.Lt), order.to_int(order.Gt), order.reverse(int.compare)(1, 2), order.break_tie(order.Eq, order.Lt), order.break_tie(order.Gt, order.Lt))
  echo #(float.min(-0.0, 0.0), float.absolute_value(-3.5), float.negate(2.0), float.sum([0.1, 0.2]), float.product([]))
  Nil
}
