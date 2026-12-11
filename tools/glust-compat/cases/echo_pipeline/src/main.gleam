// `echo` as a pipeline step prints the value (to stderr) and passes it on.
import gleam/int
import gleam/io
import gleam/list

pub fn main() {
  let total =
    [1, 2, 3]
    |> list.map(fn(n) { n * 2 })
    |> echo
    |> list.fold(0, int.add)
  io.println(int.to_string(total))
  let last =
    "word"
    |> echo as "the word"
  io.println(last)
  io.println(int.to_string(echo 5 + 1))
}
