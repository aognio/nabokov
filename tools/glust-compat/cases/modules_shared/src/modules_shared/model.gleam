import gleam/list

pub type Status {
  Draft
  Final(version: Int)
}

pub type Scene(meta) {
  Scene(title: String, words: Int, status: Status, meta: meta)
}

pub opaque type Counter {
  Counter(count: Int)
}

pub type Index =
  List(#(String, Int))

pub const default_status = Draft

pub const limits = [100, 1000]

pub fn new_counter() -> Counter {
  Counter(0)
}

pub fn bump(c: Counter, by: Int) -> Counter {
  Counter(c.count + by)
}

pub fn count(c: Counter) -> Int {
  c.count
}

pub fn index(scenes: List(Scene(m))) -> Index {
  list.map(scenes, fn(s) { #(s.title, s.words) })
}
