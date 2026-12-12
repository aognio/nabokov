import gleam/int
import gleam/list

pub type Person {
  Person(name: String, age: Int, city: String)
}

fn describe(p: Person) -> String {
  let Person(name:, age:, ..) = p
  name <> " is " <> int.to_string(age)
}

fn city_of(p: Person) -> String {
  case p {
    Person(city: "Lima", name:, ..) -> name <> " lives in Lima"
    Person(city:, ..) -> "somewhere: " <> city
  }
}

fn make(name: String, age: Int) -> Person {
  let city = "Cusco"
  Person(name:, age:, city:)
}

pub fn main() {
  let p = make("Ana", 30)
  echo describe(p)
  echo city_of(p)
  echo city_of(Person(..p, city: "Lima"))
  let assert Ok(n) = int.parse("42") as "should parse"
  echo n
  assert n == 42
  assert list.length([1, 2]) == 2 as "two items"
  let xs = [1, 2, 3]
  assert list.contains(xs, 2)
  let total = {
    let a = 1
    let b = 2
    a + b
  }
  echo total
  echo { 1 + 2 } * 3
  echo -{ 5 - 8 }
  echo !{ 1 > 2 }
  let assert [first, ..] = xs as "non-empty"
  echo first
}
