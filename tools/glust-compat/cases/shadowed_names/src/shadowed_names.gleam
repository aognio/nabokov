import gleam/float
import gleam/int
import gleam/list
import gleam/result

pub type Tree {
  Node(left: Tree, value: Int, right: Tree)
  Leaf
}

fn apply(x: a, f: fn(a) -> b) -> b {
  f(x)
}

pub fn main() -> Nil {
  let xs = [1, 2, 3]
  echo case xs {
    [a, b, ..rest] -> {
      let a = a * 10
      let f = fn(m) { m + a + b }
      #(f(1), list.length(rest))
    }
    _ -> #(0, 0)
  }
  echo case [1.5, 2.5] {
    [x, y] -> apply(x, fn(x) { apply(y, fn(z) { x +. z }) })
    _ -> 0.0
  }
  echo case [True, False] {
    [flag, ..] -> list.map([1, 2], fn(n) { case flag { True -> n False -> 0 } })
    _ -> []
  }
  echo case [#(1, "a"), #(2, "b")] {
    [#(n, s), ..] -> apply(n, fn(n) { list.map([s], fn(t) { int.to_string(n) <> t }) })
    _ -> []
  }
  echo case xs {
    [n, ..] -> {
      use n <- apply(n + 100)
      use m <- apply(n * 2)
      fn() { m + n }()
    }
    _ -> 0
  }
  echo case xs {
    [n, ..] -> list.map([10, 20], fn(x) { case x { n -> n + 1 } })
    _ -> []
  }
  echo case xs {
    [n, ..] -> {
      let #(n, k) = #(float.round(int.to_float(n) *. 2.5), 7)
      list.map([1], fn(x) { x + n + k })
    }
    _ -> []
  }
  echo case Node(Leaf, 5, Node(Leaf, 6, Leaf)) {
    Node(right: Node(value: v, ..), value: w, ..) -> apply(v, fn(v) { list.map([w], fn(q) { q + v }) })
    _ -> []
  }
  echo case xs {
    [n, ..] -> result.try(Ok(n * 3), fn(n) { Ok(list.fold([1, 2], n, fn(acc, i) { acc + i * n })) })
    _ -> Error(Nil)
  }
  Nil
}
