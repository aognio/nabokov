import box.{Crate}
import gleam/int
import gleam/io
import gleam/list
import match

pub fn main() {
  let c = box.fill(box.empty, 3)
  io.println(c.label <> " " <> int.to_string(c.items))
  let made = list.map(["a", "b"], fn(l) { Crate(l, 1) })
  io.println(int.to_string(list.length(made)))
  io.println(int.to_string(match.pick(2, 7)))
}
