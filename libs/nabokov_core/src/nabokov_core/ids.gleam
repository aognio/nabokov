//// Persistent identity (spec section 11).
////
//// Every artifact has a machine id (UUIDv7, made by the native runtime) and a
//// project-local human number that is never recycled. The human number is
//// shown as six digits, optionally with a prefix from the current kind.

import gleam/int
import gleam/string
import nabokov_core/kinds.{type ArtifactKind}
import nabokov_core/text

pub fn format_number(number: Int) -> String {
  text.pad_left(int.to_string(number), 6, "0")
}

pub fn alias(kind: ArtifactKind, number: Int) -> String {
  kinds.kind_prefix(kind) <> "-" <> format_number(number)
}

/// How a user may refer to an artifact on the command line.
pub type Reference {
  ByNumber(Int)
  ByMachineId(String)
}

/// Accepts `184`, `000184`, `NOT-000184` (any known prefix) or a UUID.
pub fn parse_reference(input: String) -> Result(Reference, String) {
  let trimmed = string.trim(input)
  case text.is_digits(trimmed) {
    True -> number_reference(trimmed)
    False ->
      case text.split_once(trimmed, "-") {
        Ok(#(prefix, rest)) ->
          case kinds.is_known_prefix(string.uppercase(prefix)) && text.is_digits(rest) {
            True -> number_reference(rest)
            False ->
              case is_uuid(trimmed), text.is_digits(rest) {
                True, _ -> Ok(ByMachineId(string.lowercase(trimmed)))
                False, True ->
                  Error(
                    "not an artifact reference: "
                    <> input
                    <> " ("
                    <> string.uppercase(prefix)
                    <> " is not a kind code; the codes are "
                    <> string.join(kinds.all_prefixes(), ", ")
                    <> ")",
                  )
                False, False -> Error("not an artifact reference: " <> input)
              }
          }
        Error(_) -> Error("not an artifact reference: " <> input)
      }
  }
}

fn number_reference(digits: String) -> Result(Reference, String) {
  case int.parse(digits) {
    Ok(n) if n > 0 -> Ok(ByNumber(n))
    _ -> Error("artifact numbers start at 000001: " <> digits)
  }
}

pub fn is_uuid(input: String) -> Bool {
  let parts = string.split(input, "-")
  case parts {
    [a, b, c, d, e] ->
      string.length(a) == 8
      && string.length(b) == 4
      && string.length(c) == 4
      && string.length(d) == 4
      && string.length(e) == 12
      && is_hex(string.concat(parts))
    _ -> False
  }
}

fn is_hex(input: String) -> Bool {
  case input {
    "" -> False
    _ ->
      string.lowercase(input)
      |> string.split("")
      |> all_in("0123456789abcdef")
  }
}

fn all_in(chars: List(String), allowed: String) -> Bool {
  case chars {
    [] -> True
    [c, ..rest] -> string.contains(allowed, c) && all_in(rest, allowed)
  }
}
