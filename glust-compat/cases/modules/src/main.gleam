import gleam/io
import app/domain/card.{type Card, Card}
import app/domain/card as c

pub fn main() {
  let x = Card(id: 3, title: "Key")
  io.println(c.label(x))
  io.println(c.label(c.new(4, "Stone")))
}
