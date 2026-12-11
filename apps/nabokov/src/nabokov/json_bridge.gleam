//// Turn text into the core's JSON values. The core only encodes JSON; the
//// glue package `glust_json` parses it. This module joins the two, so the
//// core stays free of I/O and ports.

import gleam/int
import gleam/list
import glust_json
import nabokov_core/json.{type Json}

/// Parse JSON text into a core value. The error says where the text is wrong.
pub fn parse(text: String) -> Result(Json, String) {
  case glust_json.parse(text) {
    Ok(value) -> Ok(from_glue(value))
    Error(glust_json.ParseError(message, line, column)) ->
      Error(message <> " at line " <> int.to_string(line) <> ", column " <> int.to_string(column))
  }
}

pub fn from_glue(value: glust_json.Json) -> Json {
  case value {
    glust_json.Null -> json.JNull
    glust_json.Bool(b) -> json.JBool(b)
    glust_json.Int(i) -> json.JInt(i)
    glust_json.Float(f) -> json.JFloat(f)
    glust_json.String(s) -> json.JString(s)
    glust_json.Array(items) -> json.JArray(list.map(items, from_glue))
    glust_json.Object(entries) ->
      json.JObject(list.map(entries, fn(entry) { #(entry.0, from_glue(entry.1)) }))
  }
}
