//// A minimal JSON encoder. Event payloads and `--json` output use it.
//// Decoding is not needed yet: payloads are written by Nabokov and read back
//// through SQL projections.

import gleam/float
import gleam/int
import gleam/list
import gleam/string
import nabokov_core/text

pub type Json {
  JNull
  JBool(Bool)
  JInt(Int)
  JFloat(Float)
  JString(String)
  JArray(List(Json))
  JObject(List(#(String, Json)))
}

pub fn to_string(value: Json) -> String {
  case value {
    JNull -> "null"
    JBool(True) -> "true"
    JBool(False) -> "false"
    JInt(n) -> int.to_string(n)
    JFloat(x) -> float.to_string(x)
    JString(s) -> quote(s)
    JArray(items) -> "[" <> text.join(list.map(items, to_string), ",") <> "]"
    JObject(fields) ->
      "{"
      <> text.join(
        list.map(fields, fn(field) {
          let #(key, inner) = field
          quote(key) <> ":" <> to_string(inner)
        }),
        ",",
      )
      <> "}"
  }
}

/// Pretty-print with two-space indentation, for people reading CLI output.
pub fn to_pretty_string(value: Json) -> String {
  pretty(value, 0)
}

fn pretty(value: Json, depth: Int) -> String {
  let pad = text.repeat("  ", depth + 1)
  let close = text.repeat("  ", depth)
  case value {
    JArray([]) -> "[]"
    JObject([]) -> "{}"
    JArray(items) ->
      "[\n"
      <> text.join(list.map(items, fn(item) { pad <> pretty(item, depth + 1) }), ",\n")
      <> "\n"
      <> close
      <> "]"
    JObject(fields) ->
      "{\n"
      <> text.join(
        list.map(fields, fn(field) {
          let #(key, inner) = field
          pad <> quote(key) <> ": " <> pretty(inner, depth + 1)
        }),
        ",\n",
      )
      <> "\n"
      <> close
      <> "}"
    other -> to_string(other)
  }
}

fn quote(s: String) -> String {
  "\"" <> escape(s) <> "\""
}

// Native replaces, backslash first. Splitting into one string per
// character was the slowest part of printing long texts under Glust.
fn escape(s: String) -> String {
  s
  |> string.replace("\\", "\\\\")
  |> string.replace("\"", "\\\"")
  |> string.replace("\n", "\\n")
  |> string.replace("\r", "\\r")
  |> string.replace("\t", "\\t")
}

pub fn string_list(items: List(String)) -> Json {
  JArray(list.map(items, JString))
}
