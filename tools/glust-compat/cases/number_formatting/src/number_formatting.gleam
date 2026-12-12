import gleam/float
import gleam/int
import gleam/io
import gleam/list
import gleam/string
import gleam/string_tree

fn percent(part: Int, whole: Int) -> String {
  let p = int.to_float(part * 1000 / whole) /. 10.0
  float.to_string(p) <> "%"
}

fn bar(n: Int) -> String {
  string.repeat("#", n / 100) <> string.repeat(".", 10 - n / 100)
}

pub fn main() {
  let counts = [#("Ana", 850), #("Bruno", 120), #("Chen", 1000), #("Dee", 0)]
  let total = list.fold(counts, 0, fn(acc, c) { acc + c.1 })
  let report =
    counts
    |> list.fold(string_tree.new(), fn(tree, c) {
      tree
      |> string_tree.append(string.pad_end(c.0, 6, " "))
      |> string_tree.append(bar(c.1))
      |> string_tree.append(" ")
      |> string_tree.append(string.pad_start(int.to_string(c.1), 5, " "))
      |> string_tree.append(" ")
      |> string_tree.append(percent(c.1, total))
      |> string_tree.append("\n")
    })
    |> string_tree.prepend("Words per author\n")
    |> string_tree.to_string
  io.print(report)
  echo string.length(report)
  echo float.round(2.5)
  echo float.round(-2.5)
  echo float.truncate(-3.7)
  echo float.floor(-3.2)
  echo float.ceiling(3.2)
  echo int.to_base16(255)
  echo int.to_base2(10)
  echo int.to_base36(1295)
  let _ = echo int.parse("-042")
  let _ = echo int.parse("4_2")
  let _ = echo float.parse("1.5e3")
  let _ = echo float.parse("3")
  echo float.to_string(1.0e10)
  echo float.to_string(0.1 +. 0.2)
  let _ = echo int.digits(1203, 10)
  let _ = echo int.undigits([1, 2, 0, 3], 10)
  echo float.to_precision(3.14159, 2)
  echo int.clamp(15, min: 0, max: 10)
  echo string.slice("chapter twelve", 8, 3)
  echo string.trim("  spaced \n")
  echo string.capitalise("hELLO")
}
