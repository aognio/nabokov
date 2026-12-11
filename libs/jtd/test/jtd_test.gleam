import gleam/list
import glust_json
import jtd.{ValidationError}

fn errors(schema: String, instance: String) -> List(#(String, String)) {
  let assert Ok(s) = glust_json.parse(schema)
  let assert Ok(parsed) = jtd.parse(s)
  let assert Ok(value) = glust_json.parse(instance)
  list.map(jtd.validate(parsed, value), fn(e) {
    let ValidationError(instance_path: i, schema_path: p) = e
    #(i, p)
  })
}

fn refused(schema: String) -> Bool {
  let assert Ok(s) = glust_json.parse(schema)
  case jtd.parse(s) {
    Ok(_) -> False
    Error(_) -> True
  }
}

pub fn empty_and_type_test() {
  let assert [] = errors("{}", "null")
  let assert [#("", "/type")] = errors("{\"type\":\"string\"}", "null")
  let assert [] = errors("{\"type\":\"string\",\"nullable\":true}", "null")
  let assert [#("", "/type")] = errors("{\"type\":\"uint8\"}", "256")
  let assert [] = errors("{\"type\":\"int32\"}", "3.0")
  let assert [#("", "/type")] = errors("{\"type\":\"int32\"}", "3.5")
  let assert [#("", "/type")] = errors("{\"type\":\"int32\"}", "true")
  let assert [] = errors("{\"type\":\"float32\"}", "7")
}

pub fn timestamps_test() {
  let assert [] = errors("{\"type\":\"timestamp\"}", "\"1990-12-31T23:59:60Z\"")
  let assert [] = errors("{\"type\":\"timestamp\"}", "\"2026-12-11T21:01:52.105Z\"")
  let assert [] = errors("{\"type\":\"timestamp\"}", "\"2024-02-29t08:00:00+05:30\"")
  let assert [#("", "/type")] = errors("{\"type\":\"timestamp\"}", "\"2026-12-11 21:01\"")
  let assert [#("", "/type")] = errors("{\"type\":\"timestamp\"}", "\"2023-02-29T08:00:00Z\"")
  let assert [#("", "/type")] = errors("{\"type\":\"timestamp\"}", "\"2026-12-11T21:01:52.Z\"")
  let assert False = jtd.is_timestamp("2026-13-01T00:00:00Z")
}

pub fn enum_elements_values_test() {
  let assert [#("", "/enum")] = errors("{\"enum\":[\"a\",\"b\"]}", "\"c\"")
  let assert [#("/1", "/elements/type")] = errors("{\"elements\":{\"type\":\"string\"}}", "[\"a\",1]")
  let assert [#("/a~1b", "/values/type")] = errors("{\"values\":{\"type\":\"string\"}}", "{\"a/b\":1}")
}

pub fn properties_test() {
  let s = "{\"properties\":{\"a\":{\"type\":\"string\"}}}"
  let assert [#("", "/properties/a")] = errors(s, "{}")
  let assert [#("/b", "")] = errors(s, "{\"a\":\"x\",\"b\":1}")
  let assert [#("", "/properties")] = errors(s, "[]")
  let assert [#("/a", "/optionalProperties/a/type")] =
    errors("{\"optionalProperties\":{\"a\":{\"type\":\"string\"}}}", "{\"a\":1}")
  let assert [#("", "/optionalProperties")] = errors("{\"optionalProperties\":{}}", "1")
  let assert [] = errors("{\"properties\":{},\"additionalProperties\":true}", "{\"b\":1}")
}

pub fn ref_and_discriminator_test() {
  let assert [#("", "/definitions/s/type")] =
    errors("{\"definitions\":{\"s\":{\"type\":\"string\"}},\"ref\":\"s\"}", "1")
  let d = "{\"discriminator\":\"k\",\"mapping\":{\"x\":{\"properties\":{\"n\":{\"type\":\"int8\"}}}}}"
  let assert [] = errors(d, "{\"k\":\"x\",\"n\":1}")
  let assert [#("/n", "/mapping/x/properties/n/type")] = errors(d, "{\"k\":\"x\",\"n\":300}")
  let assert [#("/k", "/mapping")] = errors(d, "{\"k\":\"y\"}")
  let assert [#("/k", "/discriminator")] = errors(d, "{\"k\":1}")
  let assert [#("", "/discriminator")] = errors(d, "{}")
}

pub fn errors_come_in_order_test() {
  let s = "{\"properties\":{\"a\":{\"type\":\"string\"},\"b\":{\"type\":\"string\"}}}"
  let assert [#("/a", "/properties/a/type"), #("/b", "/properties/b/type"), #("/c", "")] =
    errors(s, "{\"a\":1,\"b\":2,\"c\":3}")
}

pub fn bad_schemas_test() {
  let bad = [
    "[]", "{\"type\":\"int64\"}", "{\"ref\":\"missing\"}", "{\"type\":\"string\",\"enum\":[\"a\"]}",
    "{\"elements\":{\"definitions\":{}}}", "{\"enum\":[\"a\",\"a\"]}", "{\"enum\":[]}",
    "{\"properties\":{\"a\":{}},\"optionalProperties\":{\"a\":{}}}", "{\"what\":1}",
    "{\"properties\":{},\"additionalProperties\":\"yes\"}", "{\"additionalProperties\":true}",
    "{\"discriminator\":1,\"mapping\":{}}", "{\"mapping\":{}}", "{\"nullable\":\"yes\"}",
    "{\"definitions\":1}", "{\"discriminator\":\"k\",\"mapping\":{\"x\":{\"type\":\"string\"}}}",
    "{\"discriminator\":\"k\",\"mapping\":{\"x\":{\"properties\":{\"k\":{}}}}}",
  ]
  let assert [] = list.filter(bad, fn(s) { !refused(s) })
}
