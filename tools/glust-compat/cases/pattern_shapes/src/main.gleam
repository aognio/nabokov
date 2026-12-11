// Pattern shapes that Glust had no case for: number bases and signs, float
// patterns, record patterns with `..` and `as`, guards on fields, list `as`,
// nested tuples, byte patterns and string prefixes with `as`. All passed when
// first run; the variant-narrowed `r.h` needed patch 0028.
import gleam/float
import gleam/int
import gleam/io
import gleam/string

pub type Shape {
  Circle(r: Int)
  Rect(w: Int, h: Int)
}

fn n(x: Int) -> String {
  case x {
    -1 -> "minus one"
    0x10 -> "sixteen"
    1_000 -> "thousand"
    0b11 -> "three"
    0o10 -> "eight"
    _ -> "other"
  }
}

fn f(x: Float) -> String {
  case x {
    1.5 -> "one and a half"
    -0.5 -> "minus half"
    _ -> "float"
  }
}

fn shape(s: Shape) -> String {
  case s {
    Rect(w: 1, ..) as r -> "thin " <> int.to_string(r.h)
    Rect(h: h, w: w) if w == h -> "square " <> int.to_string(w)
    Circle(..) -> "circle"
    Rect(_, _) -> "rect"
  }
}

fn lists(xs: List(Int)) -> String {
  case xs {
    [first, ..rest] as all -> int.to_string(first) <> "/" <> int.to_string(list_len(rest)) <> "/" <> int.to_string(list_len(all))
    [] -> "empty"
  }
}

fn list_len(xs: List(Int)) -> Int {
  case xs {
    [] -> 0
    [_, ..t] -> 1 + list_len(t)
  }
}

fn tuples(t: #(Int, #(String, Bool))) -> String {
  case t {
    #(0, #(s, True)) -> "zero " <> s
    #(_, #(_, False)) -> "false"
    #(k, _) -> int.to_string(k)
  }
}

fn bits(b: BitArray) -> String {
  case b {
    <<1, rest:bytes>> -> "one then " <> int.to_string(bit_len(rest))
    <<x, _:bytes>> -> "starts " <> int.to_string(x)
    _ -> "empty"
  }
}

fn bit_len(b: BitArray) -> Int {
  case b {
    <<_, rest:bytes>> -> 1 + bit_len(rest)
    _ -> 0
  }
}

fn prefixes(s: String) -> String {
  case s {
    "" -> "blank"
    "a" <> _ -> "a-word"
    "b" as b <> rest -> b <> ":" <> rest
    _ -> string.uppercase(s)
  }
}

pub fn main() {
  io.println(string.join([n(-1), n(16), n(1000), n(3), n(8), n(5)], ", "))
  io.println(f(1.5) <> ", " <> f(-0.5) <> ", " <> f(2.0) <> ", " <> float.to_string(-0.5))
  io.println(string.join([shape(Rect(1, 9)), shape(Rect(4, 4)), shape(Circle(2)), shape(Rect(2, 3))], ", "))
  io.println(lists([7, 8, 9]) <> ", " <> lists([]))
  io.println(tuples(#(0, #("z", True))) <> ", " <> tuples(#(1, #("y", False))) <> ", " <> tuples(#(5, #("x", True))))
  io.println(bits(<<1, 2, 3>>) <> ", " <> bits(<<9, 1>>) <> ", " <> bits(<<>>))
  io.println(string.join([prefixes(""), prefixes("apple"), prefixes("bean"), prefixes("cat")], ", "))
}
