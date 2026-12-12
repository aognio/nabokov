import gleam/float
import gleam/int
import gleam/io
import gleam/list

pub type Shape {
  Circle(name: String, radius: Float)
  Rect(name: String, width: Float, height: Float)
  Dot(name: String)
}

pub type Fragment {
  Scene(id: Int, title: String, words: Int, place: String)
  Letter(id: Int, title: String, words: Int, from: String, to: String)
}

fn area(s: Shape) -> Float {
  case s {
    Circle(..) as c -> 3.0 *. c.radius *. c.radius
    Rect(..) as r -> r.width *. r.height
    Dot(..) -> 0.0
  }
}

fn grow(s: Shape) -> Shape {
  case s {
    Circle(..) -> Circle(..s, radius: s.radius *. 2.0)
    Rect(..) -> Rect(..s, width: s.width +. 1.0)
    Dot(..) -> s
  }
}

fn label(f: Fragment) -> String {
  "#" <> int.to_string(f.id) <> " " <> f.title <> " (" <> int.to_string(f.words) <> ")"
}

fn retitle(f: Fragment, title: String) -> Fragment {
  case f {
    Scene(..) -> Scene(..f, title:)
    Letter(..) -> Letter(..f, title: title, words: f.words + 1)
  }
}

pub fn main() {
  let shapes = [Circle("c", 1.5), Rect("r", 2.0, 3.0), Dot("d")]
  list.each(shapes, fn(s) {
    io.println(s.name <> " " <> float.to_string(area(s)))
  })
  echo list.map(shapes, grow)
  echo list.map(shapes, fn(s) { s.name })

  let frags = [
    Scene(1, "Harbour", 800, "port"),
    Letter(2, "To Ines", 120, "Tomas", "Ines"),
  ]
  list.each(frags, fn(f) { io.println(label(f)) })
  echo list.map(frags, retitle(_, "New"))
  let total = list.fold(frags, 0, fn(acc, f) { acc + f.words })
  echo total
  let letter = Letter(3, "Reply", 90, "Ines", "Tomas")
  case letter {
    Letter(..) -> io.println(letter.from <> " -> " <> letter.to)
    Scene(..) -> io.println("scene")
  }
  let updated = Letter(..letter, to: "Odile")
  echo updated
  echo updated.to
}
