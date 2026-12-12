import gleam/int
import gleam/io
import gleam/list
import gleam/string

pub type Handler(a) {
  Handler(name: String, run: fn(a) -> a, next: List(Handler(a)))
}

fn is_even(n: Int) -> Bool {
  case n {
    0 -> True
    _ -> is_odd(n - 1)
  }
}

fn is_odd(n: Int) -> Bool {
  case n {
    0 -> False
    _ -> is_even(n - 1)
  }
}

fn apply_all(h: Handler(a), x: a) -> a {
  let y = h.run(x)
  list.fold(h.next, y, fn(acc, child) { apply_all(child, acc) })
}

fn names(h: Handler(a)) -> List(String) {
  [h.name, ..list.flat_map(h.next, names)]
}

fn compose2(f: fn(a) -> b, g: fn(b) -> c) -> fn(a) -> c {
  fn(x) { g(f(x)) }
}

fn make_step(by: Int) -> fn(Int) -> Int {
  fn(n) { n + by }
}

pub fn main() -> Nil {
  echo list.map([0, 1, 7, 10], is_even)
  let tree =
    Handler("root", fn(x) { x * 2 }, [
      Handler("a", fn(x) { x + 1 }, []),
      Handler("b", fn(x) { x - 3 }, [Handler("b1", fn(x) { x * x }, [])]),
    ])
  echo apply_all(tree, 5)
  echo names(tree)
  let shout = compose2(compose2(string.trim, string.uppercase), fn(s) { s <> "!" })
  io.println(shout("  hello "))
  let step = make_step(5)
  let value = {
    let v = step(1)
    let v = step(v)
    v * 10
  }
  io.println("n=" <> int.to_string(value))
  let pick = fn(b) {
    case b {
      True -> fn(s: String) { string.length(s) }
      False -> fn(s: String) { -string.length(s) }
    }
  }
  echo #(pick(True)("abc"), pick(False)("ab"))
  echo "tab\there \u{1F600} \"q\""
  Nil
}
