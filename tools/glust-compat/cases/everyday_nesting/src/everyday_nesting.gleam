import gleam/int
import gleam/io
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/order
import gleam/string

pub type Place {
  Place(name: String, floor: Int)
}

pub type Scene {
  Scene(title: String, place: Option(Place), tags: List(String), words: Int)
}

pub type Book {
  Book(title: String, opening: Scene, scenes: List(Scene))
}

const base_words = 100

const sizes = [base_words, 200]

const label = "words: " <> "many"

const kitchen = Place("kitchen", 0)

const first = Scene("Dawn", Some(kitchen), ["calm"], base_words)

fn where(scene: Scene) -> String {
  case scene {
    Scene(place: Some(Place(name: n, floor: 0)), ..) -> n <> " (ground)"
    Scene(place: Some(Place(name:, floor:)), ..) -> name <> " (" <> int.to_string(floor) <> ")"
    Scene(place: None, title:, ..) -> title <> " (nowhere)"
  }
}

fn move_opening(book: Book, to place: Place) -> Book {
  Book(..book, opening: Scene(..book.opening, place: Some(place), words: book.opening.words + 1))
}

fn by_words_then_title(a: Scene, b: Scene) -> order.Order {
  case int.compare(b.words, a.words) {
    order.Eq -> string.compare(a.title, b.title)
    other -> other
  }
}

pub fn main() -> Nil {
  echo sizes
  echo label
  echo where(first)
  let attic = Place("attic", 3)
  let storm = Scene(..first, title: "Storm", place: Some(attic), words: 300)
  let night = Scene("Night", None, [], 300)
  echo list.map([first, storm, night], where)
  let book = Book("Saffron", first, [storm, night])
  let moved = move_opening(book, to: attic)
  echo moved.opening
  echo book.opening.words
  echo list.sort([first, storm, night], by_words_then_title) |> list.map(fn(s) { s.title })
  let x = 1
  let x = x + 1
  let x = { x * 10 }
  echo x
  echo fn(n) { n * 3 }(7)
  let #(a, #(b, c)) = #(1, #("two", [3]))
  echo #(c, b, a)
  let assert Book(title: t, opening: Scene(tags: [tag, ..], ..), ..) = book
  echo t <> "/" <> tag
  echo case moved.opening.place {
    Some(p) if p.floor > 2 -> "high " <> p.name
    Some(_) -> "low"
    None -> "none"
  }
  io.println("done")
}
