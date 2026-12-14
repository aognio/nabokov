//// Command-line arguments: positional words and `--flag value` options.
//// A bare `--` ends the options: every word after it is positional, so
//// `nabokov search -- --dry` looks for the text `--dry`.
//// `--json`, `--help`, `--force`, `--pin-current`, `--headings` and
//// `--breaks` (and the other names in `switches`) take no value. A flag given twice keeps every value.
import gleam/list
import gleam/string

pub type Args {
  Args(words: List(String), flags: List(#(String, String)))
}

const switches = ["json", "help", "force", "pin-current", "headings", "breaks", "include-private", "exclude-private", "replay", "read-only", "mutual", "yaml", "all", "no-from", "no-to", "no-confidence", "not", "private", "hold", "with-possible", "log"]

pub fn parse(raw: List(String)) -> Result(Args, String) {
  collect(raw, [], [])
}

fn collect(
  raw: List(String),
  words: List(String),
  flags: List(#(String, String)),
) -> Result(Args, String) {
  case raw {
    [] -> Ok(Args(list.reverse(words), list.reverse(flags)))
    ["--", ..rest] -> Ok(Args(list.append(list.reverse(words), rest), list.reverse(flags)))
    ["--" <> name, ..rest] ->
      case list.contains(switches, name), rest {
        True, _ -> collect(rest, words, [#(name, "true"), ..flags])
        False, [value, ..more] -> collect(more, words, [#(name, value), ..flags])
        False, [] -> Error("--" <> name <> " needs a value")
      }
    [word, ..rest] -> collect(rest, [word, ..words], flags)
  }
}

/// The last value of a flag.
pub fn flag(args: Args, name: String) -> Result(String, Nil) {
  list.fold(args.flags, Error(Nil), fn(found, pair) {
    case pair.0 == name {
      True -> Ok(pair.1)
      False -> found
    }
  })
}

pub fn flag_or(args: Args, name: String, default: String) -> String {
  case flag(args, name) {
    Ok(value) -> value
    Error(_) -> default
  }
}

/// Every value of a repeatable flag, in order.
pub fn all(args: Args, name: String) -> List(String) {
  list.filter_map(args.flags, fn(pair) {
    case pair.0 == name {
      True -> Ok(pair.1)
      False -> Error(Nil)
    }
  })
}

pub fn has(args: Args, name: String) -> Bool {
  case flag(args, name) {
    Ok(_) -> True
    Error(_) -> False
  }
}

/// Every `--name` written in `text`, such as a help page.
pub fn flag_names(text: String) -> List(String) {
  text
  |> string.split("--")
  |> list.drop(1)
  |> list.map(fn(rest) { take_name(string.to_graphemes(rest), "") })
  |> list.filter(fn(name) { name != "" })
  |> list.unique
}

fn take_name(chars: List(String), name: String) -> String {
  case chars {
    [c, ..rest] ->
      case string.contains("abcdefghijklmnopqrstuvwxyz0123456789-", c) {
        True -> take_name(rest, name <> c)
        False -> name
      }
    [] -> name
  }
}
