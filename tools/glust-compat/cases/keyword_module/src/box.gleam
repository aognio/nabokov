//// A top-level module whose name is a Rust keyword.

pub type Crate {
  Crate(label: String, items: Int)
}

pub const empty = Crate("empty", 0)

pub fn fill(c: Crate, n: Int) -> Crate {
  Crate(..c, items: c.items + n)
}
