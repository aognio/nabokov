//// Patterns found by the third G0.23 probe: `as` patterns, string literals
//// under `as`, mixed positional and labelled record patterns, guards and
//// the same names bound inside and outside lists (patch 0036).

import gleam/float
import gleam/int
import gleam/io
import gleam/list
import gleam/string

pub type Shape {
  Rect(w: Int, h: Int, label: String)
  Dot
}

pub type Pt {
  Pt(x: Int, y: Int)
}

fn describe(s: Shape) -> String {
  case s {
    Rect(h: hh, w: ww, ..) if ww == hh -> "square " <> int.to_string(ww)
    Rect(label: "big" as l, ..) -> l
    Rect(label: lab, ..) as r if lab == "z" -> "rect " <> r.label <> lab
    Rect(..) as r -> "rect " <> r.label
    Dot -> "dot"
  }
}

fn width(s: Shape) -> Int {
  case s {
    Rect(w, label: "wide", ..) -> w * 2
    Rect(w, h, label: _) -> w + h
    Dot -> 0
  }
}

fn prefix(s: String) -> String {
  case s {
    "ab" as p <> rest -> p <> "|" <> rest
    "x" <> rest -> "x|" <> rest
    "" -> "empty"
    other -> "other " <> other
  }
}

fn nums(n: Int) -> String {
  case n {
    -1 -> "minus one"
    0xFF -> "ff"
    1_000 -> "thousand"
    _ -> "n"
  }
}

fn floats(f: Float) -> String {
  case f {
    0.5 -> "half"
    -2.0 -> "minus two"
    _ -> "f"
  }
}

fn lists(xs: List(Int)) -> String {
  case xs {
    [] -> "none"
    [a] -> "one " <> int.to_string(a)
    [a, b, ..] as all if a < b -> "rising " <> int.to_string(list.length(all))
    [_, ..rest] -> "tail " <> int.to_string(list.length(rest))
  }
}

fn guards(p: Pt, t: #(Int, String), f: Float) -> String {
  case p, t {
    Pt(x, _), #(n, s) if x > n && s != "skip" -> "a"
    _, #(_, s) if s == "skip" || f >=. 1.5 -> "b"
    pt, tup if pt.y == tup.0 -> "c"
    _, _ if f <. 0.0 -> "d"
    _, _ -> "e"
  }
}

fn nested(v: #(Pt, List(Pt))) -> Int {
  case v {
    #(Pt(x: 0, y: _), [Pt(x, y) as first, ..]) -> x + y + first.x
    #(Pt(x, y) as p, []) -> x + y + p.y
    #(_, [_, Pt(..) as second, ..]) -> second.y
    _ -> -1
  }
}

pub fn main() {
  list.each([Rect(2, 2, "s"), Rect(1, 2, "big"), Rect(1, 3, "z"), Dot], fn(s) { io.println(describe(s)) })
  list.each(["abcd", "xyz", "", "q"], fn(s) { io.println(prefix(s)) })
  list.each([-1, 255, 1000, 7], fn(n) { io.println(nums(n)) })
  list.each([0.5, -2.0, 3.0], fn(f) { io.println(floats(f)) })
  list.each([[], [4], [1, 2, 3], [3, 1]], fn(xs) { io.println(lists(xs)) })
  io.println(guards(Pt(5, 0), #(1, "go"), 0.0))
  io.println(guards(Pt(0, 0), #(1, "skip"), 0.0))
  io.println(guards(Pt(0, 1), #(1, "go"), 0.0))
  io.println(guards(Pt(0, 9), #(1, "go"), -1.0))
  io.println(guards(Pt(0, 9), #(1, "go"), 1.0))
  io.println(int.to_string(nested(#(Pt(0, 0), [Pt(3, 4)]))))
  io.println(int.to_string(nested(#(Pt(2, 5), []))))
  io.println(int.to_string(nested(#(Pt(1, 1), [Pt(0, 0), Pt(7, 8)]))))
  let assert [first, ..] = [10, 20]
  let #(a, #(b, c)) = #(1, #(2, 3))
  let Pt(x: px, ..) = Pt(4, 5)
  io.println(string.join(list.map([first, a, b, c, px], int.to_string), ","))
  io.println(float.to_string(int.to_float(first) /. 4.0))
  io.println(string.join(list.map([Rect(3, 1, "wide"), Rect(3, 1, "x"), Dot], fn(s) { int.to_string(width(s)) }), ","))
}
