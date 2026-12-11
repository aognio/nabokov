import gleam/int
import gleam/io

pub type Chain {
  Link(label: String, next: Chain, count: Int)
  End
}

fn size(c: Chain) -> Int {
  case c {
    Link(next: n, ..) -> 1 + size(n)
    End -> 0
  }
}

pub fn main() {
  let c = Link("a", Link("b", End, 2), 1)
  let d = Link(..c, next: End)
  let e = Link(..c, label: "z")
  io.println(int.to_string(size(d)) <> " " <> int.to_string(size(e)))
  case e {
    Link(label: l, count: k, ..) -> io.println(l <> int.to_string(k))
    End -> Nil
  }
}
