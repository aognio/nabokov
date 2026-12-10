import gleam/int

pub type Card {
  Card(id: Int, title: String)
}

pub fn new(id: Int, title: String) -> Card {
  Card(id, title)
}

pub fn label(c: Card) -> String {
  "CRD-" <> int.to_string(c.id) <> " " <> c.title
}
