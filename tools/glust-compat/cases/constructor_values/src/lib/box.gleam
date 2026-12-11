// A module named `box`, a Rust keyword, holding every kind of constructor.
pub type Box {
  Box(Int)
  Pair(Int, Int)
  Empty
}

pub type Named {
  Named(name: String, size: Int)
}

pub type Choice {
  Pick(label: String)
  Skip
}
