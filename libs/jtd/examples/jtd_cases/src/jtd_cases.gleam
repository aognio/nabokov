//// Usage: jtd_cases CASES.json
//// CASES.json is an array of {"schema": ..., "instance": ...}. Prints one
//// JSON array with an answer per case, in order: {"schema_error": text}
//// when the schema is refused, else {"errors": [[instance_path, schema_path], ...]}.

import gleam/io
import gleam/list
import glust_fs
import glust_fs/process
import glust_json.{Array, Object, String}
import jtd

pub fn main() {
  case process.arguments() {
    [path] ->
      case glust_fs.read_text(path) {
        Ok(text) ->
          case glust_json.parse(text) {
            Ok(Array(cases)) -> io.println(glust_json.to_string(Array(list.map(cases, answer))))
            _ -> stop("the cases file must be a JSON array")
          }
        Error(_) -> stop("cannot read " <> path)
      }
    _ -> stop("usage: jtd_cases CASES.json")
  }
}

fn answer(case_: glust_json.Json) -> glust_json.Json {
  case glust_json.field(case_, "schema"), glust_json.field(case_, "instance") {
    Ok(schema), Ok(instance) ->
      case jtd.parse(schema) {
        Error(message) -> Object([#("schema_error", String(message))])
        Ok(parsed) ->
          Object([
            #(
              "errors",
              Array(
                list.map(jtd.validate(parsed, instance), fn(e) {
                  Array([String(e.instance_path), String(e.schema_path)])
                }),
              ),
            ),
          ])
      }
    _, _ -> Object([#("schema_error", String("a case needs schema and instance"))])
  }
}

fn stop(message: String) -> Nil {
  io.println_error(message)
  process.exit(2)
}
