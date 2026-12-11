// A variable taken apart with `let #(a, b) = state` and then used whole
// again. Rust must not move the variable into the pattern.
import gleam/int
import gleam/io
import gleam/list

fn keep_if_first(state: #(Int, List(Int)), item: Int) -> #(Int, List(Int)) {
  let #(wanted, acc) = state
  case item == wanted {
    True -> #(wanted - 1, [item, ..acc])
    False -> state
  }
}

pub type Box {
  Box(label: String, count: Int)
}

fn describe(box: Box) -> String {
  let Box(label, count) = box
  label <> "=" <> int.to_string(count) <> " again " <> box.label
}

pub fn main() {
  let #(_, kept) = list.fold([5, 4, 9, 3, 2], #(4, []), keep_if_first)
  io.println("kept " <> int.to_string(list.length(kept)))
  io.println(describe(Box("lamp", 2)))
}
