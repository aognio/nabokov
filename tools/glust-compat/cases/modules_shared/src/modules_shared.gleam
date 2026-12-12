import gleam/int
import gleam/list
import modules_shared/model.{type Scene, Draft, Final, Scene}

pub type Tag {
  Tag(String)
}

pub fn main() -> Nil {
  let scenes = [
    Scene("Open", 120, model.default_status, Tag("a")),
    model.Scene(title: "Middle", words: 900, status: model.Final(2), meta: Tag("b")),
    Scene(..model.Scene("End", 50, Draft, Tag("c")), status: Final(version: 1)),
  ]
  echo list.map(scenes, fn(s) {
    case s.status {
      model.Draft -> s.title <> " draft"
      Final(version: v) if v > 1 -> s.title <> " v" <> int.to_string(v)
      model.Final(..) -> s.title <> " final"
    }
  })
  echo model.index(scenes)
  let counter = list.fold(scenes, model.new_counter(), fn(c, s: Scene(Tag)) { model.bump(c, s.words) })
  echo model.count(counter)
  echo list.filter(scenes, fn(s) {
    let assert [low, high] = model.limits
    s.words >= low && s.words <= high
  }) |> list.map(fn(s) { s.meta })
  let idx: model.Index = [#("x", 1)]
  echo idx
  echo scenes |> list.last
  Nil
}
