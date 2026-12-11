import gleam/int
import gleam/io
import gleam/list

fn make_counter() -> fn(Int) -> fn() -> Int {
  fn(start) { fn() { start + 1 } }
}

fn add3() -> fn(Int) -> fn(Int) -> fn(Int) -> Int {
  fn(a) { fn(b) { fn(c) { a + b + c } } }
}

fn curried_sub(a: Int) -> fn(Int) -> Int {
  fn(b) { a - b }
}

fn apply_curried(f: fn(Int) -> fn(Int) -> Int) -> Int {
  f(10)(3)
}

fn twice(f: fn(a) -> a) -> fn(a) -> a {
  fn(x) { f(f(x)) }
}

fn pick(up: Bool) -> fn(Int) -> fn() -> Int {
  case up {
    True -> fn(n) { fn() { n + 1 } }
    False -> fn(n) { fn() { n - 1 } }
  }
}

fn run(f: fn() -> Int) -> Int {
  f()
}

pub fn main() {
  let next = make_counter()(41)
  io.println(int.to_string(next()))
  io.println(int.to_string(add3()(1)(2)(3)))
  let times = fn(x) { fn(y) { x * y } }
  io.println(int.to_string(times(6)(7)))
  io.println(int.to_string(apply_curried(curried_sub)))
  let adders = list.map([1, 2], fn(n) { fn(x) { x + n } })
  io.println(int.to_string(list.length(adders)))
  let next = pick(True)(41)
  io.println(int.to_string(run(next)))
  io.println(int.to_string(twice(fn(x) { x * 3 })(2)))
  io.println(int.to_string(pick(True)(5)() + pick(False)(5)()))
}
