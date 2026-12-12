//// An opaque type in its own module.
pub opaque type Shelf {
  Shelf(name: String, items: List(String), limit: Int)
}

pub type Label =
  String

pub const default_limit = 3

pub fn new(name: Label) -> Shelf {
  Shelf(name:, items: [], limit: default_limit)
}

pub fn add(shelf: Shelf, item: String) -> Result(Shelf, String) {
  case shelf.items {
    items if items == [] -> Ok(Shelf(..shelf, items: [item]))
    items -> {
      let count = count_items(items, 0)
      case count >= shelf.limit {
        True -> Error(shelf.name <> " is full")
        False -> Ok(Shelf(..shelf, items: [item, ..items]))
      }
    }
  }
}

fn count_items(items: List(a), acc: Int) -> Int {
  case items {
    [] -> acc
    [_, ..rest] -> count_items(rest, acc + 1)
  }
}

pub fn items(shelf: Shelf) -> List(String) {
  shelf.items
}
