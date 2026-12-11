import gleam/int
import gleam/io
import gleam/list
import gleam/string
import shop/model.{type Cart, type Product, Cart, Product}

pub type Event {
  Added(product: Product, qty: Int)
  Removed(id: Int)
  Cleared
}

fn apply(cart: Cart, event: Event) -> Cart {
  case event {
    Added(product:, qty:) -> Cart(..cart, items: [#(product, qty), ..cart.items])
    Removed(id) ->
      Cart(..cart, items: list.filter(cart.items, fn(pair) { { pair.0 }.id != id }))
    Cleared -> model.empty(cart.owner)
  }
}

fn count(cart: Cart) -> Int {
  list.fold(cart.items, 0, fn(sum, pair) {
    let #(_, qty) = pair
    sum + qty
  })
}

fn make_counter() -> fn(Int) -> fn() -> Int {
  fn(start) { fn() { start + 1 } }
}

pub fn main() {
  let pen = Product(1, "pen", ["office"])
  let mug = Product(id: 2, name: "mug", tags: ["kitchen", "gift"])
  let events = [Added(pen, 2), Added(mug, 1), Removed(1), Added(pen, 5)]
  let cart = list.fold(events, model.empty("ana"), apply)
  io.println(cart.owner <> ": " <> int.to_string(count(cart)))
  cart.items
  |> list.map(fn(pair) { { pair.0 }.name })
  |> string.join(",")
  |> io.println
  let named = list.map(["a", "b"], Product(0, _, []))
  io.println(string.inspect(list.map(named, fn(p) { p.name })))
  let tagged =
    list.flat_map([pen, mug], fn(p) { p.tags })
    |> list.unique
  io.println(string.join(tagged, " "))
  let next = make_counter()(41)
  io.println(int.to_string(next()))
  let #(#(a, b), c) = #(#(1, "two"), 3.0)
  io.println(int.to_string(a) <> b <> string.inspect(c))
  let cleared = apply(cart, Cleared)
  io.println(string.inspect(list.length(cleared.items)))
  case cart {
    Cart(owner: "ana", items: [#(Product(name:, ..), _), ..]) -> io.println("top " <> name)
    _ -> io.println("other")
  }
}
