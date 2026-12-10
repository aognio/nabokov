import glust_json.{Array, Bool, Float, Int, Null, Object, ParseError, String}

fn sample() -> glust_json.Json {
  Object([
    #("title", String("Chapter 1")),
    #("words", Int(1200)),
    #("ratio", Float(0.5)),
    #("draft", Bool(True)),
    #("tags", Array([String("ann"), String("bob")])),
    #("parent", Null),
  ])
}

pub fn encode_compact_test() {
  let assert "{\"title\":\"Chapter 1\",\"words\":1200,\"ratio\":0.5,\"draft\":true,\"tags\":[\"ann\",\"bob\"],\"parent\":null}" =
    glust_json.to_string(sample())
}

pub fn encode_pretty_test() {
  let assert "{\n  \"a\": [\n    1\n  ]\n}" =
    glust_json.to_string_pretty(Object([#("a", Array([Int(1)]))]))
}

pub fn round_trip_keeps_key_order_test() {
  let text = glust_json.to_string(sample())
  let assert Ok(parsed) = glust_json.parse(text)
  let assert True = parsed == sample()
}

pub fn unicode_and_escapes_test() {
  let assert Ok(String("Gödel “quoted” 🦋 \n tab\t")) =
    glust_json.parse("\"G\\u00f6del “quoted” 🦋 \\n tab\\t\"")
  let assert "\"a\\\"b\\\\c\\n\"" = glust_json.to_string(String("a\"b\\c\n"))
}

pub fn nesting_test() {
  let assert Ok(json) = glust_json.parse("{\"a\": {\"b\": [1, {\"c\": 2.5}]}}")
  let assert Ok(a) = glust_json.field(json, "a")
  let assert Ok(b) = glust_json.field(a, "b")
  // Glust cannot match a list inside `Ok(...)` yet (TASKS G0.21).
  let assert Ok(items) = glust_json.as_list(b)
  let assert [first, second] = items
  let assert Ok(1) = glust_json.as_int(first)
  let assert Ok(c) = glust_json.field(second, "c")
  let assert Ok(2.5) = glust_json.as_float(c)
}

pub fn numbers_test() {
  let assert Ok(Int(-7)) = glust_json.parse("-7")
  let assert Ok(Float(1.0e3)) = glust_json.parse("1e3")
  // Larger than a 64-bit Int.
  let assert Ok(Float(_)) = glust_json.parse("18446744073709551616")
}

pub fn parse_error_has_position_test() {
  let assert Error(ParseError(_, 2, column)) = glust_json.parse("{\n  \"a\": }")
  let assert True = column > 0
}

pub fn wrong_kind_is_error_test() {
  let assert Error(Nil) = glust_json.field(Int(1), "a")
  let assert Error(Nil) = glust_json.as_string(Int(1))
  let assert Error(Nil) = glust_json.field(sample(), "missing")
}
