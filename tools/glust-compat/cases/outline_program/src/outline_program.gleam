import gleam/dict
import gleam/int
import gleam/io
import gleam/list
import gleam/string
import outline/model.{Character, Place, Theme}
import outline/parse.{BadLine}

const source = "-- a tiny outline
1|c:Ana,p:Harbor|Ana waits at the harbor.
3|c:Bo,t:loss|Bo reads the letter.
|c:Ana,c:Bo|They meet.
2|p:Lighthouse|The light goes out.
x|c:Ana|Broken day.
4|q:what|Unknown tag kind.
5|c:Ana
2|c:Bo,p:Harbor,t:loss|Bo at the harbor."

pub fn main() {
  let #(fragments, errors) = parse.document(source)
  io.println("fragments: " <> int.to_string(list.length(fragments)))
  list.each(errors, fn(e) {
    let BadLine(line:, reason:) = e
    io.println("line " <> int.to_string(line) <> ": " <> reason)
  })

  let timeline = list.sort(fragments, fn(a, b) { int.compare(a.day, b.day) })
  list.each(timeline, fn(f) {
    io.println(
      "day "
      <> int.to_string(f.day)
      <> " ["
      <> string.join(list.map(f.tags, model.tag_name), " ")
      <> "] "
      <> f.text,
    )
  })

  let ana = list.filter(fragments, model.has_character(_, "Ana"))
  echo list.map(ana, fn(f) { f.id })

  let counts =
    fragments
    |> list.flat_map(fn(f) { f.tags })
    |> list.fold(dict.new(), fn(acc, t) {
      let key = case t {
        Character(_) -> "character"
        Place(_) -> "place"
        Theme(_) -> "theme"
      }
      dict.insert(acc, key, 1 + { dict.get(acc, key) |> result_or(0) })
    })
  counts
  |> dict.to_list
  |> list.sort(fn(a, b) { string.compare(a.0, b.0) })
  |> echo
}

fn result_or(r: Result(a, e), default: a) -> a {
  case r {
    Ok(v) -> v
    Error(_) -> default
  }
}
