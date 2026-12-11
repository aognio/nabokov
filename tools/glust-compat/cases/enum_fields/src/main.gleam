// Reading a field of a type with several variants: a field that every
// variant has (`pet.name`), and a field that only the matched variant has
// (Gleam narrows the variant after `Cat(..) as c`). Glust wrote `pet.name`,
// which Rust refuses for an enum (patch 0028).
import gleam/int
import gleam/io
import gleam/list
import gleam/string

pub type Pet {
  Dog(name: String, bark: Bool)
  Cat(name: String, lives: Int)
}

fn lives(p: Pet) -> Int {
  case p {
    Cat(..) as c -> c.lives
    Dog(..) -> 0
  }
}

pub fn main() {
  let pets = [Dog("rex", True), Cat("tom", 9)]
  io.println(string.join(list.map(pets, fn(p) { p.name }), " "))
  io.println(int.to_string(list.fold(pets, 0, fn(acc, p) { acc + lives(p) })))
  let first = Cat("ada", 7)
  io.println(string.uppercase(first.name) <> " " <> first.name)
}
