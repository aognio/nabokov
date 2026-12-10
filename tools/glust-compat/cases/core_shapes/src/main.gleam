// Shapes that ordinary domain code uses, found while building
// nabokov_core: string prefix patterns, reading a field and then the
// record, reusing case subjects, block operands, typed constants and
// empty lists.
import gleam/int
import gleam/io
import gleam/list

pub const limit = 3

pub type Note {
  Note(title: String, tags: List(String))
}

fn describe(title: String, note: Note) -> String {
  title <> " has " <> int.to_string(list.length(note.tags)) <> " tags"
}

fn approx(text: String) -> String {
  case text {
    "~" as mark <> rest -> "around " <> rest <> " (" <> mark <> ")"
    "before " <> rest if rest != "" -> "until " <> rest
    _ -> "exact " <> text
  }
}

fn changed(from: String, to: String) -> Bool {
  case from, to {
    "", _ -> False
    _, _ -> from != to
  }
}

fn leap(y: Int) -> Bool {
  { y % 4 == 0 && y % 100 != 0 } || y % 400 == 0
}

fn more_than_one(xs: List(String)) -> Bool {
  case xs {
    [_, ..rest] if rest != [] -> True
    _ -> False
  }
}

pub fn main() {
  let note = Note("Rain", ["weather", "mood"])
  io.println(describe(note.title, note))
  let renamed = Note(..note, title: note.title <> "fall")
  io.println(renamed.title <> " / " <> note.title)
  io.println(approx("~2017"))
  io.println(approx("before 2018"))
  io.println(approx("2019"))
  io.println(case changed("a", "b"), changed("a", "a") {
    True, False -> "changed works"
    _, _ -> "changed broken"
  })
  io.println(case leap(2000), leap(1900), leap(2024) {
    True, False, True -> "leap works"
    _, _, _ -> "leap broken"
  })
  io.println(int.to_string(limit))
  let kept = list.fold(note.tags, [], fn(acc, t) { [t, ..acc] })
  io.println(case more_than_one(kept), more_than_one([]) {
    True, False -> "empty lists work"
    _, _ -> "empty lists broken"
  })
}
