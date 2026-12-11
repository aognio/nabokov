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

/// The other way: a core value as a glue value, to hand to `glust_json`
/// users such as the MCP protocol library.
pub fn to_glue(value: Json) -> glust_json.Json {
  case value {
    json.JNull -> glust_json.Null
    json.JBool(b) -> glust_json.Bool(b)
    json.JInt(i) -> glust_json.Int(i)
    json.JFloat(f) -> glust_json.Float(f)
    json.JString(s) -> glust_json.String(s)
    json.JArray(items) -> glust_json.Array(list.map(items, to_glue))
    json.JObject(entries) ->
      glust_json.Object(list.map(entries, fn(entry) { #(entry.0, to_glue(entry.1)) }))
  }
}
