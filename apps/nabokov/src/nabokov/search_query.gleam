//// Turn the author's search words into a safe SQLite FTS5 query.
////
//// FTS5 has its own query language: `-`, `"`, `'`, `(`, `*`, `:`, and the
//// words AND, OR, NOT and NEAR all mean something. Typed straight into
//// MATCH, ordinary words such as `half-burned` or `keeper's` are errors.
//// So every word becomes a quoted string, and the only operator we keep is
//// a trailing `*`, which means "words that start with this".

import gleam/list
import gleam/string

/// `half-burned letter*` becomes `"half-burned" "letter"*`.
/// Words are joined by spaces, which FTS5 reads as AND.
/// Returns `Error(Nil)` when no searchable word is left.
pub fn to_fts(words: String) -> Result(String, Nil) {
  let terms =
    words
    |> string.replace("\t", " ")
    |> string.replace("\n", " ")
    |> string.replace("\r", " ")
    |> string.split(" ")
    |> list.filter_map(term)
  case terms {
    [] -> Error(Nil)
    _ -> Ok(string.join(terms, " "))
  }
}

fn term(word: String) -> Result(String, Nil) {
  let prefix = string.ends_with(word, "*")
  let bare = strip_stars(word)
  case string.is_empty(bare) {
    True -> Error(Nil)
    False -> {
      let quoted = "\"" <> string.replace(bare, "\"", "\"\"") <> "\""
      case prefix {
        True -> Ok(quoted <> "*")
        False -> Ok(quoted)
      }
    }
  }
}

fn strip_stars(word: String) -> String {
  case string.ends_with(word, "*") {
    True -> strip_stars(string.substring(word, 0, string.length(word) - 1))
    False -> word
  }
}
