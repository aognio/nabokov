import gleam/int
import gleam/list
import gleam/string

pub type Tree {
  Leaf
  Node(left: Tree, value: Int, right: Tree)
}

fn insert(tree: Tree, v: Int) -> Tree {
  case tree {
    Leaf -> Node(Leaf, v, Leaf)
    Node(l, x, r) if v < x -> Node(insert(l, v), x, r)
    Node(l, x, r) if v > x -> Node(l, x, insert(r, v))
    Node(_, _, _) -> tree
  }
}

fn to_list(tree: Tree, acc: List(Int)) -> List(Int) {
  case tree {
    Leaf -> acc
    Node(l, x, r) -> to_list(l, [x, ..to_list(r, acc)])
  }
}

fn depth(tree: Tree) -> Int {
  case tree {
    Leaf -> 0
    Node(l, _, r) -> 1 + int.max(depth(l), depth(r))
  }
}

fn sum_to(n: Int, acc: Int) -> Int {
  case n {
    0 -> acc
    _ -> sum_to(n - 1, acc + n)
  }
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

fn count_words(words: List(String), acc: List(#(String, Int))) -> List(#(String, Int)) {
  case words {
    [] -> list.reverse(acc)
    [w, ..rest] -> {
      let #(same, others) = list.partition(rest, fn(x) { x == w })
      count_words(others, [#(w, 1 + list.length(same)), ..acc])
    }
  }
}

fn collatz(n: Int, steps: Int) -> Int {
  case n {
    1 -> steps
    _ if n % 2 == 0 -> collatz(n / 2, steps + 1)
    _ -> collatz(3 * n + 1, steps + 1)
  }
}

fn ackermann(m: Int, n: Int) -> Int {
  case m, n {
    0, _ -> n + 1
    _, 0 -> ackermann(m - 1, 1)
    _, _ -> ackermann(m - 1, ackermann(m, n - 1))
  }
}

fn flatten(xs: List(List(a)), acc: List(a)) -> List(a) {
  case xs {
    [] -> list.reverse(acc)
    [[], ..rest] -> flatten(rest, acc)
    [[y, ..ys], ..rest] -> flatten([ys, ..rest], [y, ..acc])
  }
}

fn build(n: Int) -> List(Int) {
  list.range(1, n)
}

fn digits(n: Int, acc: List(Int)) -> List(Int) {
  case n < 10 {
    True -> [n, ..acc]
    False -> digits(n / 10, [n % 10, ..acc])
  }
}

pub fn main() {
  let tree = list.fold([5, 3, 8, 1, 4, 7, 9, 3, 5], Leaf, insert)
  echo to_list(tree, [])
  echo depth(tree)
  echo sum_to(1_000_000, 0)
  echo is_even(100_001)
  echo is_odd(7)
  echo count_words(string.split("a b a c b a", " "), [])
  echo collatz(27, 0)
  echo ackermann(2, 3)
  echo flatten([[1, 2], [], [3], [4, 5, 6]], [])
  echo list.length(build(200_000))
  echo digits(90_210, [])
  echo list.fold(build(100), 0, fn(a, b) { a + b })
}
