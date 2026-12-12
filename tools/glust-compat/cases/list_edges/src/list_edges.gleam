import gleam/int
import gleam/list
import gleam/string

pub fn main() -> Nil {
  let xs = [1, 2, 3]
  echo #(list.range(3, 1), list.range(2, 2), list.take(xs, -1), list.drop(xs, -1))
  echo #(list.repeat("x", -1), list.split(xs, -1), list.split(xs, 10), string.repeat("ab", -2))
  echo #(list.last([]), list.first(xs), list.rest([]), list.strict_zip([1], [1, 2]))
  echo #(list.transpose([[1, 2], [3]]), list.interleave([[1, 2], [3], [4, 5, 6]]))
  echo list.permutations([1, 1, 2])
  echo #(list.combination_pairs([1, 2, 3]), list.combinations([1, 2, 3], 2))
  echo #(list.unique([3, 1, 3, 2, 1]), list.pop(xs, fn(x) { x > 1 }), list.key_find([#("a", 1)], "b"))
  echo #(list.chunk([1, 1, 2, 3, 3], fn(x) { x }), list.split_while(xs, fn(x) { x < 2 }))
  echo #(list.reduce([], fn(a, b) { a + b }), list.fold_right(["a", "b"], "", string.append))
  echo #(list.contains(xs, 4), list.is_empty([]), list.length([]), list.sort([], fn(a, b) { string.compare(a, b) }))
  echo list.group([1, 2, 3, 4, 5], fn(x) { x % 2 })
  echo list.group(["ant", "bee", "ape"], string.slice(_, 0, 1))
  echo #(list.min([3, 1, 2], int.compare), list.min([], int.compare))
  echo list.pop_map(["a", "7", "8"], int.parse)
  Nil
}
