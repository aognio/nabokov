//// Projects (spec section 6). A project holds one novel's material. It has
//// a short name, its slug, for commands (`--project novel`), and a display
//// name for people ("The Novel"); both are unique in a database
//// (FR-PRJ-001). Making one is a domain event like any other change, so the
//// log tells when each project began and who began it (FR-EVT-001).

import gleam/list
import gleam/string
import nabokov_core/event.{type Context, type DomainEvent}
import nabokov_core/json.{JObject, JString}

/// The longest slug, in characters.
pub const slug_limit = 60

/// A slug is 1 to 60 lowercase ASCII letters, digits and hyphens, and starts
/// with a letter or digit, so it can be typed in any shell and used in a
/// file name or a web address as it is.
pub fn check_slug(slug: String) -> Result(String, String) {
  let chars = string.to_graphemes(slug)
  case chars {
    [] -> Error("a short name cannot be empty")
    ["-", ..] -> Error("a short name starts with a letter or a digit: " <> slug)
    _ ->
      case list.length(chars) > slug_limit, list.all(chars, slug_char) {
        True, _ -> Error("a short name has at most 60 characters: " <> slug)
        _, False ->
          Error("a short name uses only a to z, 0 to 9 and hyphens: " <> slug)
        False, True -> Ok(slug)
      }
  }
}

/// The slug a display name gives when no slug is named: lower case, each run
/// of other characters one hyphen, no hyphen at either end, at most 60
/// characters. "My novel" gives "my-novel". A name with no ASCII letter or
/// digit gives none.
pub fn slug_of(name: String) -> Result(String, Nil) {
  let #(parts, current) =
    list.fold(string.to_graphemes(string.lowercase(name)), #([], ""), fn(acc, c) {
      let #(parts, current) = acc
      case slug_char(c) && c != "-" {
        True -> #(parts, current <> c)
        False ->
          case current {
            "" -> #(parts, "")
            word -> #([word, ..parts], "")
          }
      }
    })
  let words = case current {
    "" -> parts
    word -> [word, ..parts]
  }
  case string.join(list.reverse(words), "-") {
    "" -> Error(Nil)
    slug ->
      Ok(
        string.slice(slug, 0, slug_limit)
        |> trim_hyphens,
      )
  }
}

fn trim_hyphens(slug: String) -> String {
  case string.ends_with(slug, "-") {
    True -> trim_hyphens(string.drop_end(slug, 1))
    False -> slug
  }
}

fn slug_char(c: String) -> Bool {
  string.contains("abcdefghijklmnopqrstuvwxyz0123456789-", c) && c != ""
}

/// The event for a new project. The project is its own aggregate, so the
/// event's project id and aggregate id are both the project's id.
pub fn created(
  ctx: Context,
  project_id: String,
  slug: String,
  name: String,
  event_id: String,
) -> DomainEvent {
  event.new(
    ctx,
    event_id,
    "ProjectCreated",
    project_id,
    project_id,
    JObject([
      #("project_id", JString(project_id)),
      #("slug", JString(slug)),
      #("name", JString(name)),
      #("created_at", JString(ctx.now)),
    ]),
  )
}
