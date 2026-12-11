//// Guards with arithmetic, field and tuple access, constants and `<>`;
//// division and remainder by zero, which Gleam defines as zero; constants
//// built with `<>` (patch 0037).

import gleam/float
import gleam/int
import gleam/io
import gleam/list
import gleam/string

pub type Pt {
  Pt(x: Int, y: Int)
}

pub type Wrap {
  Wrap(Pt, String)
}

const greeting = "hello" <> ", " <> "world"

const limit = 10

const origin = Pt(0, 0)

const pair = #(limit, greeting)

const names = ["a", greeting]

fn g(p: Pt, w: Wrap, t: #(Int, #(String, Float)), s: String) -> String {
  case p {
    _ if p.x + 1 > limit -> "big x"
    _ if { p.y * 2 } - 1 == 5 && !{ p.x == 0 } -> "y three"
    _ if p == origin -> "origin"
    _ if s <> "!" == "hi!" -> "hi"
    _ if t.1.1 >. 2.5 -> "float"
    _ if t.1.0 == greeting -> "greeting"
    _ if pair.0 == p.y -> "pair"
    _ if w == Wrap(Pt(1, 1), "w") -> "wrap"
    _ if p.x / 0 + 1 == 1 && 2 + p.x % 0 == 2 -> "div zero"
    _ -> "none"
  }
}

pub fn main() {
  let w = Wrap(Pt(9, 9), "v")
  let t = #(0, #("", 0.0))
  io.println(g(Pt(10, 0), w, t, ""))
  io.println(g(Pt(1, 3), w, t, ""))
  io.println(g(Pt(0, 0), w, t, ""))
  io.println(g(Pt(5, 5), w, t, "hi"))
  io.println(g(Pt(5, 5), w, #(0, #("", 3.0)), ""))
  io.println(g(Pt(5, 5), w, #(0, #("hello, world", 0.0)), ""))
  io.println(g(Pt(5, 10), w, t, ""))
  io.println(g(Pt(5, 5), Wrap(Pt(1, 1), "w"), t, ""))
  io.println(g(Pt(5, 5), w, t, ""))
  // division semantics
  let zero = 0
  io.println(string.join(list.map([7 / zero, 7 % zero, 1 + 7 / zero * 3, 7 / zero - 1, -7 / 2, -7 % 2, 7 % -2, int.remainder(-7, 2) |> result_or], int.to_string), ","))
  io.println(float.to_string(1.0 /. 0.0))
  io.println(float.to_string(-7.5 /. 2.0))
  io.println(string.join(names, "|"))
}

fn result_or(r: Result(Int, Nil)) -> Int {
  case r {
    Ok(v) -> v
    Error(_) -> -99
  }
}
