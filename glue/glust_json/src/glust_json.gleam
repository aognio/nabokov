//// JSON values: build them, encode them to text, and parse text back.
////
//// Objects keep their keys in order, so encoding is stable. Numbers without
//// a fraction or exponent that fit in 64 bits are `Int`; others are `Float`.

pub type Json {
  Null
  Bool(Bool)
  Int(Int)
  Float(Float)
  String(String)
  Array(List(Json))
  Object(List(#(String, Json)))
}

/// Why text is not valid JSON. `line` and `column` start at 1.
pub type ParseError {
  ParseError(message: String, line: Int, column: Int)
}

@external(erlang, "ports_glust_json", "encode")
fn encode(json: Json, pretty: Bool) -> String

@external(erlang, "ports_glust_json", "decode")
fn decode(text: String) -> Result(Json, ParseError)

/// Compact JSON text.
pub fn to_string(json: Json) -> String {
  encode(json, False)
}

/// JSON text indented with two spaces.
pub fn to_string_pretty(json: Json) -> String {
  encode(json, True)
}

/// Parse JSON text.
pub fn parse(text: String) -> Result(Json, ParseError) {
  decode(text)
}

/// The value of an object's key. Error if `json` is not an object or has no
/// such key. With repeated keys, the first one wins.
pub fn field(json: Json, name: String) -> Result(Json, Nil) {
  case json {
    Object(entries) -> find_entry(entries, name)
    _ -> Error(Nil)
  }
}

fn find_entry(entries: List(#(String, Json)), name: String) -> Result(Json, Nil) {
  case entries {
    [] -> Error(Nil)
    [#(key, value), ..rest] ->
      case key == name {
        True -> Ok(value)
        False -> find_entry(rest, name)
      }
  }
}

pub fn as_string(json: Json) -> Result(String, Nil) {
  case json {
    String(s) -> Ok(s)
    _ -> Error(Nil)
  }
}

pub fn as_int(json: Json) -> Result(Int, Nil) {
  case json {
    Int(i) -> Ok(i)
    _ -> Error(Nil)
  }
}

pub fn as_float(json: Json) -> Result(Float, Nil) {
  case json {
    Float(f) -> Ok(f)
    _ -> Error(Nil)
  }
}

pub fn as_bool(json: Json) -> Result(Bool, Nil) {
  case json {
    Bool(b) -> Ok(b)
    _ -> Error(Nil)
  }
}

pub fn as_list(json: Json) -> Result(List(Json), Nil) {
  case json {
    Array(items) -> Ok(items)
    _ -> Error(Nil)
  }
}
