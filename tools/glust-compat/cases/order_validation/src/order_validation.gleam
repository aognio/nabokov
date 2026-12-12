import gleam/int
import gleam/io
import gleam/list
import gleam/result
import gleam/string

pub type Order {
  Order(id: Int, item: String, qty: Int, price: Int)
}

fn parse_qty(s: String) -> Result(Int, String) {
  case int.parse(s) {
    Ok(n) if n > 0 -> Ok(n)
    Ok(_) -> Error("quantity must be positive")
    Error(_) -> Error("not a number: " <> s)
  }
}

fn make(id id: Int, item item: String, qty qty: String, price price: Int) {
  use q <- result.try(parse_qty(qty))
  use <- bool_guard(string.is_empty(item), Error("empty item"))
  Ok(Order(id:, item:, qty: q, price:))
}

fn bool_guard(when: Bool, return: a, otherwise: fn() -> a) -> a {
  case when {
    True -> return
    False -> otherwise()
  }
}

fn total(orders: List(Order)) -> Int {
  use acc, o <- list.fold(orders, 0)
  acc + o.qty * o.price
}

fn label(o: Order) -> String {
  let Order(item:, qty:, ..) = o
  item <> " x" <> int.to_string(qty)
}

pub fn main() -> Nil {
  let results = [
    make(id: 1, item: "pen", qty: "3", price: 2),
    make(price: 5, qty: "0", item: "ink", id: 2),
    make(1, "cup", "x", 4),
    make(id: 4, item: "", qty: "1", price: 1),
    make(id: 5, price: 10, item: "lamp", qty: "2"),
  ]
  echo results
  let #(good, bad) = result.partition(results)
  echo bad
  echo total(good)
  good |> list.map(label) |> string.join(", ") |> io.println
  let add = fn(a, b) { a + b }
  let add3 = add(3, _)
  echo list.map([1, 2], add3)
  let sub = int.subtract(_, 1)
  echo list.map([5, 6], sub)
  echo list.map(good, fn(o) { Order(..o, price: o.price * 2).price })
  let assert [first, ..] = good
  echo first.id
  Nil
}
