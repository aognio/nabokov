pub type Product {
  Product(id: Int, name: String, tags: List(String))
}

pub type Cart {
  Cart(owner: String, items: List(#(Product, Int)))
}

pub fn empty(owner: String) -> Cart {
  Cart(owner:, items: [])
}
