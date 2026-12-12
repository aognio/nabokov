import gleam/io
import gleam/list

const limit = 10

const marker = "\t"

const origin = #(0, 0)

pub type Point {
  Point(x: Int, y: Int)
}

pub type Wrap {
  Wrap(point: Point, tags: List(String), weight: Float)
}

const home = Point(1, 2)

fn classify(w: Wrap) -> String {
  case w {
    Wrap(point: p, ..) if p == home -> "home"
    Wrap(point: p, ..) if p.x * p.y > limit -> "far"
    Wrap(point: p, weight: wt, ..) if wt >. 1.5 && !{ p.x < 0 } -> "heavy"
    Wrap(tags: t, ..) if t == ["a", "b"] -> "tagged a b"
    Wrap(tags: [first, ..], ..) if first == marker -> "marked"
    Wrap(point: p, ..) if p.x == origin.0 && p.y == origin.1 -> "origin"
    Wrap(point: p, ..) if p.x - p.y == -5 || p.y % 3 == 2 -> "odd shape"
    _ -> "plain"
  }
}

fn pair_guard(t: #(Int, #(String, Float))) -> String {
  case t {
    #(n, inner) if n > 2 && inner.0 == "x" -> "big x"
    #(_, inner) if inner.1 <=. 0.0 -> "non-positive"
    _ -> "other"
  }
}

pub fn main() {
  [
    Wrap(Point(1, 2), [], 0.0),
    Wrap(Point(4, 3), [], 0.0),
    Wrap(Point(1, 1), [], 2.0),
    Wrap(Point(-1, 1), ["a", "b"], 2.0),
    Wrap(Point(1, 1), ["\t", "z"], 0.0),
    Wrap(Point(0, 0), [], 0.0),
    Wrap(Point(0, 5), [], 0.0),
    Wrap(Point(3, 8), [], 0.0),
    Wrap(Point(2, 3), [], 0.0),
  ]
  |> list.map(classify)
  |> list.each(io.println)
  echo pair_guard(#(3, #("x", 1.0)))
  echo pair_guard(#(3, #("y", -1.0)))
  echo pair_guard(#(1, #("x", 0.5)))
}
