// A record update whose base is a field of another record must leave the
// owner whole: Glust bound the field by value and moved it out (patch 0024).
import gleam/io
import gleam/int

pub type Inner {
  Inner(name: String, age: Int)
}

pub type Outer {
  Outer(inner: Inner, tag: String)
}

pub fn main() {
  let o = Outer(Inner("vera", 30), "pov")
  let older = Inner(..o.inner, age: 31)
  let pair = #(Inner("ada", 1), "x")
  let renamed = Inner(..pair.0, name: "ana")
  io.println(older.name <> " " <> int.to_string(older.age) <> " / " <> o.inner.name <> " " <> int.to_string(o.inner.age) <> " " <> o.tag)
  io.println(renamed.name <> " " <> pair.0.name)
}
