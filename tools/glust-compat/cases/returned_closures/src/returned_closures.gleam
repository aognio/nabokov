import gleam/function
import gleam/list
import gleam/string

fn adder(n: Int) -> fn(Int) -> Int {
  fn(x) { x + n }
}

fn compose(f: fn(a) -> b, g: fn(b) -> c) -> fn(a) -> c {
  fn(x) { g(f(x)) }
}

fn twice(f: fn(a) -> a) -> fn(a) -> a {
  fn(x) { f(f(x)) }
}

fn prefixer(p: String) -> fn(String) -> String {
  fn(s) { p <> s }
}


fn counter_from(words: List(String)) -> fn(String) -> Int {
  fn(w) { list.count(words, fn(x) { x == w }) }
}

pub fn main() {
  let add5 = adder(5)
  echo add5(10)
  echo adder(1)(2)
  let inc_then_double = compose(adder(1), fn(x) { x * 2 })
  echo inc_then_double(4)
  echo twice(adder(3))(0)
  echo twice(prefixer("ab"))("!")
  echo list.map([1, 2, 3], adder(100))
  let count = counter_from(string.split("a b a", " "))
  echo count("a")
  echo count("z")
  let shout = compose(string.uppercase, prefixer(">> "))
  echo shout("hi")
  echo function.identity(3)
  let mul = fn(a, b) { a * b }
  let triple = mul(3, _)
  echo triple(5)
}
