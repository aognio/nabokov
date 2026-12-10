import gleam/int
import gleam/io
import gleam/list
import shapes.{Dot, Rect, Square}

fn area(s: shapes.Shape) -> Int {
  case s {
    Dot -> 0
    Square(n) -> n * n
    Rect(w, h) -> w * h
  }
}

pub fn main() {
  let all = [Dot, Square(3), Rect(w: 2, h: 5)]
  list.each(all, fn(s) { io.println(int.to_string(area(s))) })
  let make = Square
  io.println(int.to_string(area(make(4))))
}
