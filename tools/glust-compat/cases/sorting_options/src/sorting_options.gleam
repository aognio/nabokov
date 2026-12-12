import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/order.{type Order}
import gleam/result
import gleam/string

pub type Book {
  Book(title: String, year: Int, rating: Option(Int))
}

fn by_year_then_title(a: Book, b: Book) -> Order {
  int.compare(a.year, b.year)
  |> order.lazy_break_tie(fn() { string.compare(a.title, b.title) })
}

fn by_rating_desc(a: Book, b: Book) -> Order {
  let ra = option.unwrap(a.rating, 0)
  let rb = option.unwrap(b.rating, 0)
  order.negate(int.compare(ra, rb))
}

fn parse_book(line: String) -> Result(Book, String) {
  case string.split(line, ";") {
    [title, year, rating] -> {
      use y <- result.try(
        int.parse(string.trim(year)) |> result.replace_error("bad year in " <> title),
      )
      let r = case string.trim(rating) {
        "" -> None
        s -> int.parse(s) |> option.from_result
      }
      Ok(Book(string.trim(title), y, r))
    }
    _ -> Error("wrong field count: " <> line)
  }
}

pub fn main() -> Nil {
  let lines = ["Pale Fire; 1962; 5", "Ada; 1969;", "Lolita;1955;4", "Pnin; 1957; 4"]
  let assert Ok(books) = list.try_map(lines, parse_book)
  echo list.map(list.sort(books, by_year_then_title), fn(b) { b.title })
  echo list.map(list.sort(books, by_rating_desc), fn(b) { b.title })
  echo list.try_map(["X; 19x; 1", "Y; 2000; 2"], parse_book)
  echo parse_book("only one field")
  echo result.all([Ok(1), Error("a"), Error("b")])
  echo list.map(books, fn(b) { option.map(b.rating, fn(r) { r * 2 }) })
  echo option.values(list.map(books, fn(b) { b.rating }))
  echo books |> list.filter_map(fn(b) { option.to_result(b.rating, Nil) }) |> int.sum
  let pairs = list.map(books, fn(b) { #(b.year / 10 * 10, b.title) })
  echo list.sort(pairs, fn(x, y) { int.compare(x.0, y.0) })
  echo #(order.compare(order.Lt, order.Gt), int.max(3, 7), string.compare("b", "a"))
  echo list.max(books |> list.map(fn(b) { b.year }), int.compare)
  echo case books {
    [Book(rating: Some(r), ..), ..] if r > 4 -> "great first"
    [_, ..] -> "first is fine"
    [] -> "none"
  }
  Nil
}
