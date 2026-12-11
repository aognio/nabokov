// Constructors used as values (passed to a function, not called), local and
// imported, with and without labels, through a module alias that is a Rust
// keyword (patch 0040).
import gleam/int
import gleam/io
import gleam/list
import gleam/option.{type Option, Some}
import lib/box.{type Box, type Choice, type Named, Pick}

pub type Local {
  Local(name: String, size: Int)
}

pub type Wrap {
  Wrap(Int)
}

pub fn main() {
  // Imported, unlabelled, through the keyword alias.
  io.println("boxes " <> show_boxes(list.map([1, 2], box.Box)))
  io.println("pairs " <> show_boxes(list.map2([1, 2], [3, 4], box.Pair)))
  io.println("empty " <> show_boxes([box.Empty]))
  // Labelled records: imported and local.
  io.println("named " <> show_named(list.map2(["x", "y"], [1, 2], box.Named)))
  io.println(
    "local "
    <> list.fold(list.map2(["p"], [9], Local), "", fn(acc, l) { acc <> l.name <> int.to_string(l.size) }),
  )
  // A labelled variant, qualified and unqualified.
  io.println("picks " <> show_choices(list.append(list.map(["r"], box.Pick), list.map(["s"], Pick))))
  // Local unlabelled and the prelude's own.
  let wraps = list.map([7, 8], Wrap)
  io.println("wraps " <> int.to_string(list.fold(wraps, 0, fn(acc, w) { let Wrap(n) = w acc + n })))
  let somes: List(Option(Int)) = list.map([5], Some)
  io.println("somes " <> int.to_string(list.length(somes)))
  // A constructor kept in a variable and called later.
  let make = box.Named
  let made = make("z", 3)
  io.println("made " <> made.name <> int.to_string(made.size))
}

fn show_boxes(items: List(Box)) -> String {
  list.fold(items, "", fn(acc, item) {
    case item {
      box.Box(n) -> acc <> "B" <> int.to_string(n)
      box.Pair(x, y) -> acc <> "P" <> int.to_string(x) <> int.to_string(y)
      box.Empty -> acc <> "E"
    }
  })
}

fn show_named(items: List(Named)) -> String {
  list.fold(items, "", fn(acc, n) { acc <> n.name <> int.to_string(n.size) })
}

fn show_choices(items: List(Choice)) -> String {
  list.fold(items, "", fn(acc, c) {
    case c {
      box.Pick(label) -> acc <> "pick:" <> label <> " "
      box.Skip -> acc <> "skip "
    }
  })
}
