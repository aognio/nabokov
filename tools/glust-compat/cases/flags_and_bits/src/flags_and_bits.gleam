import gleam/bool
import gleam/int
import gleam/io
import gleam/list
import gleam/string

@internal
pub fn helper(n: Int) -> Int {
  n * 3
}

@deprecated("use helper")
pub fn old_helper(n: Int) -> Int {
  n * 3
}

pub type Flags {
  Flags(read: Bool, write: Bool, run: Bool)
}

fn to_bits(f: Flags) -> Int {
  let bit = fn(on, value) { bool.guard(!on, 0, fn() { value }) }
  bit(f.read, 4) |> int.bitwise_or(bit(f.write, 2)) |> int.bitwise_or(bit(f.run, 1))
}

fn from_bits(n: Int) -> Flags {
  Flags(
    read: int.bitwise_and(n, 4) != 0,
    write: int.bitwise_and(n, 2) != 0,
    run: int.bitwise_and(n, 1) != 0,
  )
}

fn describe(f: Flags) -> String {
  [#("r", f.read), #("w", f.write), #("x", f.run)]
  |> list.map(fn(p) {
    let #(letter, on) = p
    case on {
      True -> letter
      False -> "-"
    }
  })
  |> string.concat
}

pub fn main() -> Nil {
  echo helper(2)
  let modes = [7, 5, 0, 6]
  list.each(modes, fn(m) { io.println(int.to_string(m) <> " " <> describe(from_bits(m))) })
  echo list.map(modes, fn(m) { to_bits(from_bits(m)) == m })
  echo #(
    int.bitwise_exclusive_or(12, 10),
    int.bitwise_shift_left(1, 10),
    int.bitwise_shift_right(1024, 3),
    int.bitwise_not(5),
  )
  echo #(bool.and(True, False), bool.or(True, False), bool.negate(True), bool.exclusive_or(True, True))
  echo #(bool.nor(False, False), bool.nand(True, True), bool.to_string(False))
  let #(_, second, _) = #(1, "two", 3.0)
  let assert [_, _, third, ..] = modes
  echo #(second, third)
  echo list.index_map(["a", "b"], fn(s, i) { s <> int.to_string(i) })
  Nil
}
