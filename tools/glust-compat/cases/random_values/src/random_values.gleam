import gleam/float
import gleam/int
import gleam/io
import gleam/list
import gleam/string

// int.random, float.random, list.shuffle and list.sample. The values are
// random, so the program prints only what must hold for every run.

fn check(label: String, ok: Bool) -> Nil {
  io.println(label <> ": " <> case ok {
    True -> "yes"
    False -> "NO"
  })
}

pub fn main() {
  let dice = list.map(list.range(1, 500), fn(_) { int.random(6) })
  check("dice stay from 0 to 5", list.all(dice, fn(d) { d >= 0 && d < 6 }))
  check("every face comes up", list.all(list.range(0, 5), fn(f) { list.contains(dice, f) }))
  check("random(0) is 0", int.random(0) == 0)
  let floats = list.map(list.range(1, 500), fn(_) { float.random() })
  check("floats stay from 0.0 up to 1.0", list.all(floats, fn(f) { f >=. 0.0 && f <. 1.0 }))

  let chapters = ["Prologue", "One", "Two", "Three", "Four", "Five", "Six", "Seven"]
  let shuffled = list.shuffle(chapters)
  check("a shuffle keeps every chapter", list.sort(shuffled, by: string.compare) == list.sort(chapters, by: string.compare))
  check("shuffles change the order", list.any(list.range(1, 40), fn(_) { list.shuffle(chapters) != chapters }))

  let three = list.sample(chapters, 3)
  check("a sample of 3 has 3", list.length(three) == 3)
  check("a sample repeats nothing", list.length(list.unique(three)) == 3)
  check("a sample takes from the list", list.all(three, fn(c) { list.contains(chapters, c) }))
  check("a sample larger than the list is all of it", list.length(list.sample(chapters, 20)) == 8)
  check("a sample of 0 is empty", list.sample(chapters, 0) == [])
}

