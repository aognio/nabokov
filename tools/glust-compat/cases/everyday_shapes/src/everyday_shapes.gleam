import gleam/bool
import gleam/int
import gleam/io
import gleam/list
import gleam/result
import gleam/string

pub type Person {
  Person(name: String, age: Int)
}

pub opaque type Counter {
  Counter(value: Int)
}

pub type Names =
  List(String)

pub fn new_counter() -> Counter {
  Counter(0)
}

pub fn bump(c: Counter) -> Counter {
  Counter(value: c.value + 1)
}

fn parse_two(a: String, b: String) -> Result(Int, Nil) {
  use x <- result.try(int.parse(a))
  use y <- result.try(int.parse(b))
  Ok(x + y)
}

fn describe(p: Person) -> String {
  let Person(name:, age:) = p
  use <- bool.guard(when: age < 18, return: name <> " is young")
  name <> " is " <> int.to_string(age)
}

fn greet(name name: String, greeting greeting: String) -> String {
  greeting <> ", " <> name
}

fn names(people: List(Person)) -> Names {
  list.map(people, fn(p) { p.name })
}

pub fn main() {
  let people = [Person("Ana", 30), Person(name: "Bo", age: 12)]
  io.println(int.to_string(result.unwrap(parse_two("2", "3"), 0)))
  io.println(case parse_two("x", "3") { Ok(_) -> "ok" Error(_) -> "bad" })
  list.each(people, fn(p) { io.println(describe(p)) })
  let name = "Cy"
  io.println(greet(name:, greeting: "Hi"))
  io.println(string.join(names(people), "+"))
  let #(total, count) =
    list.fold(people, #(0, 0), fn(acc, p) { #(acc.0 + p.age, acc.1 + 1) })
  io.println(int.to_string(total / count))
  let c = new_counter() |> bump |> bump
  io.println(int.to_string(c.value))
  let pair = "key=" <> "value"
  case pair {
    "key=" <> rest -> io.println(rest)
    _ -> io.println("none")
  }
  let assert [first, ..] = people
  io.println(first.name)
  people
  |> list.filter(fn(p) { p.age > 20 })
  |> list.length
  |> int.to_string
  |> io.println
}
