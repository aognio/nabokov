import gleam/io
import gleam/int

pub type Kind {
  Idea
  Note(weight: Int)
  Scene(title: String, words: Int)
}

pub type Card {
  Card(id: Int, kind: Kind, tags: List(String))
}

fn describe(k: Kind) -> String {
  case k {
    Idea -> "idea"
    Note(w) if w > 5 -> "heavy note"
    Note(_) -> "note"
    Scene(title: t, words: n) -> "scene " <> t <> " " <> int.to_string(n)
  }
}

pub fn main() {
  let c = Card(1, Note(7), ["a"])
  let d = Card(..c, kind: Scene("Dinner", 1200))
  io.println(describe(c.kind))
  io.println(describe(d.kind))
  io.println(describe(Idea))
  io.println(int.to_string(d.id))
}
