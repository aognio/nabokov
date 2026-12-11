import nabokov_core/json.{JArray, JInt, JObject, JString}

pub fn strings_are_escaped_test() {
  let value = JString("say \"hi\"\\ now\nnext\tcol\rend")
  let assert "\"say \\\"hi\\\"\\\\ now\\nnext\\tcol\\rend\"" = json.to_string(value)
}

pub fn a_backslash_before_a_quote_is_escaped_once_each_test() {
  let assert "\"\\\\\\\"\"" = json.to_string(JString("\\\""))
}

pub fn objects_keep_their_key_order_test() {
  let value = JObject([#("b", JInt(1)), #("a", JArray([JString("x")]))])
  let assert "{\"b\":1,\"a\":[\"x\"]}" = json.to_string(value)
}
