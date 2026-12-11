//// A composition as a Markdown manuscript (FR-CMP-006). The manuscript is
//// derived: it is made from the composition's items, in order, each at its
//// pinned revision or its latest one, and it says so at the top. Editing
//// the file changes nothing in Nabokov; the artifacts stay the source.
////
//// Pure: the shell resolves each item's revision and passes the time.

import gleam/int
import gleam/list
import gleam/string

/// One item, resolved: which artifact and revision, and that revision's
/// title and text.
pub type Piece {
  Piece(alias: String, revision: Int, pinned: Bool, title: String, content: String)
}

pub type Options {
  Options(headings: Bool, breaks: Bool)
}

pub fn default_options() -> Options {
  Options(headings: False, breaks: False)
}

/// The Markdown text. YAML front matter marks it as derived and lists the
/// pieces; an HTML comment before each piece names its source, so the text
/// can be traced back without showing anything in a rendered page.
pub fn render(
  composition_alias: String,
  title: String,
  form: String,
  version: Int,
  generated_at: String,
  generated_by: String,
  pieces: List(Piece),
  options: Options,
) -> String {
  let front =
    list.flatten([
      [
        "---",
        "derived: true",
        "derived_from: " <> composition_alias,
        "composition_version: " <> int.to_string(version),
        "form: " <> form,
        "generated_at: " <> generated_at,
        "generated_by: " <> quote(generated_by),
        "note: " <> quote("Made from the composition. Edits here do not change Nabokov."),
        "pieces:",
      ],
      list.map(pieces, fn(p) {
        "  - " <> p.alias <> "@" <> int.to_string(p.revision) <> case p.pinned {
          True -> " # pinned"
          False -> ""
        }
      }),
      ["---"],
    ])
  let body =
    list.map(pieces, fn(p) {
      let mark = "<!-- " <> p.alias <> " revision " <> int.to_string(p.revision) <> " -->"
      let heading = case options.headings {
        True -> ["## " <> one_line(p.title)]
        False -> []
      }
      string.join(list.flatten([[mark], heading, [string.trim(p.content)]]), "\n\n")
    })
  let separator = case options.breaks {
    True -> "\n\n* * *\n\n"
    False -> "\n\n"
  }
  string.join(front, "\n")
  <> "\n\n# "
  <> one_line(title)
  <> "\n\n"
  <> string.join(body, separator)
  <> "\n"
}

fn one_line(text: String) -> String {
  text
  |> string.replace("\r\n", " ")
  |> string.replace("\n", " ")
  |> string.trim
}

/// A YAML double-quoted string.
fn quote(text: String) -> String {
  let escaped =
    text
    |> string.replace("\\", "\\\\")
    |> string.replace("\"", "\\\"")
    |> one_line
  "\"" <> escaped <> "\""
}
