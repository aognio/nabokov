//// Optional descriptive fields of an artifact (spec FR-ART-013 and 014):
//// subtype, importance, language, editorial status and bounded custom
//// metadata. The value lists are a first choice (decision note
//// 2026-12-11-artifact-details), easy to change before M1 ships.

import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/string
import nabokov_core/json.{type Json, JNull, JObject, JString}
import nabokov_core/text

pub type Importance {
  Low
  Medium
  High
  Essential
}

pub fn all_importance() -> List(Importance) {
  [Low, Medium, High, Essential]
}

pub fn importance_code(i: Importance) -> String {
  case i {
    Low -> "low"
    Medium -> "medium"
    High -> "high"
    Essential -> "essential"
  }
}

pub fn parse_importance(code: String) -> Result(Importance, String) {
  case list.find(all_importance(), fn(i) { importance_code(i) == code }) {
    Ok(i) -> Ok(i)
    Error(_) ->
      Error("unknown importance: " <> code <> " (use " <> text.join(list.map(all_importance(), importance_code), ", ") <> ")")
  }
}

/// How finished the writing is, apart from canon (is it part of the story)
/// and epistemic status (is it true).
pub type Editorial {
  Raw
  Drafted
  Revised
  Polished
  Final
}

pub fn all_editorial() -> List(Editorial) {
  [Raw, Drafted, Revised, Polished, Final]
}

pub fn editorial_code(e: Editorial) -> String {
  case e {
    Raw -> "raw"
    Drafted -> "drafted"
    Revised -> "revised"
    Polished -> "polished"
    Final -> "final"
  }
}

pub fn parse_editorial(code: String) -> Result(Editorial, String) {
  case list.find(all_editorial(), fn(e) { editorial_code(e) == code }) {
    Ok(e) -> Ok(e)
    Error(_) ->
      Error("unknown editorial status: " <> code <> " (use " <> text.join(list.map(all_editorial(), editorial_code), ", ") <> ")")
  }
}

pub type Details {
  Details(
    subtype: Option(String),
    importance: Option(Importance),
    language: Option(String),
    editorial: Option(Editorial),
    metadata: Json,
  )
}

pub fn none() -> Details {
  Details(None, None, None, None, JObject([]))
}

/// Custom metadata is limited to this many bytes of JSON.
pub const metadata_limit = 4096

pub const subtype_limit = 80

/// Trim the text fields and check every rule. Blank text counts as missing.
pub fn validate(d: Details) -> Result(Details, String) {
  let d = Details(..d, subtype: blank_to_none(d.subtype), language: blank_to_none(d.language))
  let too_long = case d.subtype {
    Some(s) -> string.length(s) > subtype_limit
    None -> False
  }
  case too_long, d.language {
    True, _ -> Error("subtypes are limited to 80 characters")
    False, Some(l) ->
      case is_language_tag(l) {
        True -> check_metadata(d)
        False -> Error("a language is a tag like en, es or es-PE: " <> l)
      }
    False, None -> check_metadata(d)
  }
}

fn check_metadata(d: Details) -> Result(Details, String) {
  case d.metadata {
    JObject(_) ->
      case string.byte_size(json.to_string(d.metadata)) > metadata_limit {
        True -> Error("custom metadata is limited to 4096 bytes of JSON")
        False -> Ok(d)
      }
    _ -> Error("custom metadata must be a JSON object, like {\"pov\": \"Vera\"}")
  }
}

fn blank_to_none(value: Option(String)) -> Option(String) {
  case value {
    Some(v) ->
      case string.trim(v) {
        "" -> None
        trimmed -> Some(trimmed)
      }
    None -> None
  }
}

/// A simple BCP 47 shape: a 2 or 3 letter language, then optional parts of
/// 2 to 8 letters or digits, joined by "-" (en, es-PE, zh-Hant).
pub fn is_language_tag(tag: String) -> Bool {
  case string.split(tag, "-") {
    [first, ..rest] ->
      { string.length(first) == 2 || string.length(first) == 3 }
      && only(first, "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ")
      && list.all(rest, fn(part) {
        string.length(part) >= 2
        && string.length(part) <= 8
        && only(part, "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
      })
    [] -> False
  }
}

fn only(s: String, allowed: String) -> Bool {
  list.all(string.split(s, ""), fn(c) { string.contains(allowed, c) })
}

/// The fields that differ, as name and new value, for event payloads.
pub fn changes(from: Details, to: Details) -> List(#(String, Json)) {
  list.filter(fields(to), fn(field) { !list.contains(fields(from), field) })
}

/// Every field as JSON, in a fixed order; missing values are null.
pub fn fields(d: Details) -> List(#(String, Json)) {
  [
    #("subtype", text_or_null(d.subtype)),
    #("importance", text_or_null(option.map(d.importance, importance_code))),
    #("language", text_or_null(d.language)),
    #("editorial_status", text_or_null(option.map(d.editorial, editorial_code))),
    #("metadata", d.metadata),
  ]
}

fn text_or_null(value: Option(String)) -> Json {
  case value {
    Some(v) -> JString(v)
    None -> JNull
  }
}
