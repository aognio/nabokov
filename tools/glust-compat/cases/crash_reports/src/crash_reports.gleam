import gleam/int
import gleam/io
import gleam/list

pub type Scene {
  Scene(title: String, words: Int)
}

fn first_word_count(scenes: List(Scene)) -> Int {
  let assert [Scene(words:, ..), ..] = scenes as "no scenes"
  words
}

fn parse(text: String) -> Int {
  let assert Ok(n) = int.parse(text)
  n
}

fn check(n: Int) -> Int {
  assert n > 0
  n
}

fn unfinished() -> Int {
  todo as "write the ending"
}

pub fn main() {
  io.println("start")
  echo first_word_count([Scene("a", 3)])
  echo parse("12")
  echo check(4)
  let pick = list.length([1, 2])
  case pick {
    0 -> echo unfinished()
    1 -> panic as "one"
    _ -> echo parse("twelve")
  }
  io.println("never")
}
