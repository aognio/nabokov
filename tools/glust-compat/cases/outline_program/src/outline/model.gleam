import gleam/list
import gleam/string

pub type Tag {
  Character(name: String)
  Place(name: String)
  Theme(String)
}

pub type Fragment {
  Fragment(id: Int, text: String, tags: List(Tag), day: Int)
}

pub const default_day = 1

pub fn tag_name(tag: Tag) -> String {
  case tag {
    Character(name:) | Place(name:) -> name
    Theme(t) -> "#" <> t
  }
}

pub fn parse_tag(raw: String) -> Result(Tag, String) {
  case string.split_once(raw, ":") {
    Ok(#("c", n)) -> Ok(Character(n))
    Ok(#("p", n)) -> Ok(Place(n))
    Ok(#("t", n)) -> Ok(Theme(n))
    Ok(#(kind, _)) -> Error("unknown kind " <> kind)
    Error(_) -> Error("no colon in " <> raw)
  }
}

pub fn has_character(f: Fragment, name: String) -> Bool {
  list.any(f.tags, fn(t) { t == Character(name) })
}
