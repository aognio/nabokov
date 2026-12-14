import glust_build
import gleam/string

pub fn the_glust_version_starts_with_a_version_number_test() {
  let version = glust_build.glust_version()
  let assert True = string.starts_with(version, "0.") || string.starts_with(version, "1.")
  let assert [_, _, _] = string.split(version |> string.split(" ") |> first, ".")
}

fn first(words: List(String)) -> String {
  case words {
    [word, ..] -> word
    [] -> ""
  }
}
