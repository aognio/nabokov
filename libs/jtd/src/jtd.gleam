//// JSON Type Definition (RFC 8927) in pure Gleam.
////
//// `parse` checks that a JSON value is a valid schema (section 2) and turns
//// it into a `Schema`. `validate` checks a JSON value against a schema
//// (section 3.3) and returns the errors the RFC defines: pairs of JSON
//// Pointers, the place in the instance and the place in the schema.
////
//// ```gleam
//// let assert Ok(schema) = jtd.parse(schema_json)
//// jtd.validate(schema, value)
//// // [ValidationError(instance_path: "/age", schema_path: "/properties/age/type")]
//// ```

import gleam/float
import gleam/int
import gleam/list
import gleam/result
import gleam/string
import glust_json.{type Json}

/// A schema that passed `parse`: its root and its definitions, as trees.
pub opaque type Schema {
  Schema(root: Node, definitions: List(#(String, Node)))
}

/// One error: where in the instance, and which rule of the schema.
pub type ValidationError {
  ValidationError(instance_path: String, schema_path: String)
}

/// A schema node: its form and whether `null` is also accepted.
type Node {
  Node(nullable: Bool, form: Form)
}

/// The eight forms of RFC 8927 section 2.2. `Elements`, `Values` and the
/// members hold nodes, so the type is recursive (Glust boxes those fields).
type Form {
  Empty
  Ref(name: String)
  Type(name: String)
  Enum(values: List(String))
  Elements(of: Node)
  Values(of: Node)
  /// `named_required` says the `properties` keyword is there (even `{}`),
  /// which decides the schema path of a non-object instance.
  Properties(
    required: List(#(String, Node)),
    optional: List(#(String, Node)),
    additional: Bool,
    named_required: Bool,
  )
  Discriminator(tag: String, mapping: List(#(String, Node)))
}

const types: List(String) = [
  "boolean", "string", "timestamp", "float32", "float64", "int8", "uint8", "int16", "uint16", "int32", "uint32",
]

const shared: List(String) = ["metadata", "nullable", "definitions"]

/// Check that `json` is a valid JTD schema. The error says what is wrong
/// and where, as a JSON Pointer into the schema.
pub fn parse(json: Json) -> Result(Schema, String) {
  case json {
    glust_json.Object(fields) -> {
      let definitions = case lookup(fields, "definitions") {
        Ok(glust_json.Object(defs)) -> Ok(defs)
        Ok(_) -> Error("/definitions: must be an object")
        Error(Nil) -> Ok([])
      }
      case definitions {
        Error(e) -> Error(e)
        Ok(defs) -> {
          let names = list.map(defs, fn(d) { d.0 })
          let checked =
            list.try_map(defs, fn(d) {
              node(d.1, "/definitions/" <> escape(d.0), names, False)
              |> result.map(fn(n) { #(d.0, n) })
            })
          case checked, node(json, "", names, True) {
            Error(e), _ | _, Error(e) -> Error(e)
            Ok(nodes), Ok(root) -> Ok(Schema(root: root, definitions: nodes))
          }
        }
      }
    }
    _ -> Error("the schema must be a JSON object")
  }
}

fn node(json: Json, at: String, names: List(String), is_root: Bool) -> Result(Node, String) {
  case json {
    glust_json.Object(fields) -> {
      let keys = list.map(fields, fn(f) { f.0 })
      let nullable = case lookup(fields, "nullable") {
        Error(Nil) -> Ok(False)
        Ok(glust_json.Bool(b)) -> Ok(b)
        Ok(_) -> Error(at <> "/nullable: must be a boolean")
      }
      let metadata = case lookup(fields, "metadata") {
        Error(Nil) | Ok(glust_json.Object(_)) -> Ok(Nil)
        Ok(_) -> Error(at <> "/metadata: must be an object")
      }
      case nullable, metadata, !is_root && list.contains(keys, "definitions") {
        Error(e), _, _ -> Error(e)
        _, Error(e), _ -> Error(e)
        _, _, True -> Error(at <> ": definitions are only allowed at the root")
        Ok(nullable), Ok(Nil), False ->
          form(fields, keys, at, names)
          |> result.map(fn(f) { Node(nullable: nullable, form: f) })
      }
    }
    _ -> Error(at <> ": a schema must be a JSON object")
  }
}

fn form(fields: List(#(String, Json)), keys: List(String), at: String, names: List(String)) -> Result(Form, String) {
  let has = fn(k) { list.contains(keys, k) }
  let forms =
    list.filter(
      [
        #("ref", has("ref")),
        #("type", has("type")),
        #("enum", has("enum")),
        #("elements", has("elements")),
        #("properties", has("properties") || has("optionalProperties") || has("additionalProperties")),
        #("values", has("values")),
        #("discriminator", has("discriminator") || has("mapping")),
      ],
      fn(f) { f.1 },
    )
  case forms {
    [] -> only(keys, [], at, Empty)
    [#(name, _)] -> one_form(name, fields, keys, at, names)
    _ -> Error(at <> ": keywords of more than one form")
  }
}

/// `Ok(form)` if no keyword outside `allowed` and the shared ones is there.
fn only(keys: List(String), allowed: List(String), at: String, form: Form) -> Result(Form, String) {
  case list.filter(keys, fn(k) { !list.contains(allowed, k) && !list.contains(shared, k) }) {
    [] -> Ok(form)
    unknown -> Error(at <> ": unknown keywords " <> string.join(unknown, ", "))
  }
}

fn one_form(
  name: String,
  fields: List(#(String, Json)),
  keys: List(String),
  at: String,
  names: List(String),
) -> Result(Form, String) {
  let get = fn(k) { lookup(fields, k) }
  case name {
    "ref" ->
      case get("ref") {
        Ok(glust_json.String(r)) ->
          case list.contains(names, r) {
            True -> only(keys, ["ref"], at, Ref(r))
            False -> Error(at <> "/ref: no definition named " <> r)
          }
        _ -> Error(at <> "/ref: must be a string")
      }
    "type" ->
      case get("type") {
        Ok(glust_json.String(t)) ->
          case list.contains(types, t) {
            True -> only(keys, ["type"], at, Type(t))
            False -> Error(at <> "/type: unknown type " <> t)
          }
        _ -> Error(at <> "/type: must be a string")
      }
    "enum" ->
      case get("enum") {
        Ok(glust_json.Array(items)) -> {
          let values = list.filter_map(items, glust_json.as_string)
          let count = list.length(items)
          case count > 0 && list.length(values) == count && list.length(list.unique(values)) == count {
            True -> only(keys, ["enum"], at, Enum(values))
            False -> Error(at <> "/enum: must be a non-empty list of different strings")
          }
        }
        _ -> Error(at <> "/enum: must be an array")
      }
    "elements" | "values" ->
      case get(name) {
        Ok(inner) ->
          case node(inner, at <> "/" <> name, names, False) {
            Ok(of) if name == "elements" -> only(keys, [name], at, Elements(of))
            Ok(of) -> only(keys, [name], at, Values(of))
            Error(e) -> Error(e)
          }
        Error(Nil) -> Error(at <> ": no " <> name)
      }
    "properties" -> properties_form(fields, keys, at, names)
    _ -> discriminator_form(fields, keys, at, names)
  }
}

fn members(
  fields: List(#(String, Json)),
  key: String,
  at: String,
  names: List(String),
) -> Result(List(#(String, Node)), String) {
  case lookup(fields, key) {
    Error(Nil) -> Ok([])
    Ok(glust_json.Object(entries)) ->
      list.try_map(entries, fn(e) {
        node(e.1, at <> "/" <> key <> "/" <> escape(e.0), names, False)
        |> result.map(fn(n) { #(e.0, n) })
      })
    Ok(_) -> Error(at <> "/" <> key <> ": must be an object")
  }
}

fn properties_form(fields: List(#(String, Json)), keys: List(String), at: String, names: List(String)) -> Result(Form, String) {
  let has = fn(k) { list.contains(keys, k) }
  let additional = case lookup(fields, "additionalProperties") {
    Error(Nil) -> Ok(False)
    Ok(glust_json.Bool(b)) -> Ok(b)
    Ok(_) -> Error(at <> "/additionalProperties: must be a boolean")
  }
  case has("properties") || has("optionalProperties"), additional {
    False, _ -> Error(at <> ": additionalProperties needs properties or optionalProperties")
    _, Error(e) -> Error(e)
    True, Ok(additional) ->
      case members(fields, "properties", at, names), members(fields, "optionalProperties", at, names) {
        Error(e), _ | _, Error(e) -> Error(e)
        Ok(required), Ok(optional) ->
          case list.find(required, fn(r) { list.any(optional, fn(o) { o.0 == r.0 }) }) {
            Ok(both) -> Error(at <> ": " <> both.0 <> " is both required and optional")
            Error(Nil) ->
              only(
                keys,
                ["properties", "optionalProperties", "additionalProperties"],
                at,
                Properties(required, optional, additional, has("properties")),
              )
          }
      }
  }
}

fn discriminator_form(fields: List(#(String, Json)), keys: List(String), at: String, names: List(String)) -> Result(Form, String) {
  case lookup(fields, "discriminator"), lookup(fields, "mapping") {
    Ok(glust_json.String(tag)), Ok(glust_json.Object(_)) ->
      case members(fields, "mapping", at, names) {
        Error(e) -> Error(e)
        Ok(mapping) ->
          case list.find(mapping, fn(m) { !good_mapping(m.1, tag) }) {
            Ok(bad) ->
              Error(
                at <> "/mapping/" <> escape(bad.0)
                <> ": must be a properties form, not nullable, that does not name the tag",
              )
            Error(Nil) -> only(keys, ["discriminator", "mapping"], at, Discriminator(tag, mapping))
          }
      }
    Ok(glust_json.String(_)), Ok(_) -> Error(at <> "/mapping: must be an object")
    Ok(_), Ok(_) -> Error(at <> "/discriminator: must be a string")
    _, _ -> Error(at <> ": a discriminator form needs both discriminator and mapping")
  }
}

/// A mapping value: a properties form, not nullable, without the tag.
fn good_mapping(n: Node, tag: String) -> Bool {
  case n {
    Node(nullable: False, form: Properties(required, optional, ..)) ->
      !list.any(required, fn(r) { r.0 == tag }) && !list.any(optional, fn(o) { o.0 == tag })
    _ -> False
  }
}

// Validation (section 3.3) ---------------------------------------------------

/// The errors of `instance` against `schema`; [] when it is valid. Errors
/// come in the order the schema and the instance are walked.
pub fn validate(schema: Schema, instance: Json) -> List(ValidationError) {
  list.reverse(check(schema.definitions, schema.root, instance, "", "", "", []))
}

/// Whether `instance` is valid against `schema`.
pub fn is_valid(schema: Schema, instance: Json) -> Bool {
  validate(schema, instance) == []
}

// Errors are gathered in reverse, newest first, so each step is O(1).
fn check(
  definitions: List(#(String, Node)),
  node: Node,
  instance: Json,
  ipath: String,
  spath: String,
  tag: String,
  errors: List(ValidationError),
) -> List(ValidationError) {
  let fail = fn(i, s) { [ValidationError(i, s), ..errors] }
  case node.nullable, instance {
    True, glust_json.Null -> errors
    _, _ ->
      case node.form {
        Empty -> errors
        Ref(name) ->
          case lookup(definitions, name) {
            Ok(target) -> check(definitions, target, instance, ipath, "/definitions/" <> escape(name), "", errors)
            Error(Nil) -> errors
          }
        Type(t) ->
          case type_ok(t, instance) {
            True -> errors
            False -> fail(ipath, spath <> "/type")
          }
        Enum(values) ->
          case instance {
            glust_json.String(s) ->
              case list.contains(values, s) {
                True -> errors
                False -> fail(ipath, spath <> "/enum")
              }
            _ -> fail(ipath, spath <> "/enum")
          }
        Elements(of) ->
          case instance {
            glust_json.Array(items) ->
              list.index_fold(items, errors, fn(acc, item, i) {
                check(definitions, of, item, ipath <> "/" <> int.to_string(i), spath <> "/elements", "", acc)
              })
            _ -> fail(ipath, spath <> "/elements")
          }
        Values(of) ->
          case instance {
            glust_json.Object(entries) ->
              list.fold(entries, errors, fn(acc, e) {
                check(definitions, of, e.1, ipath <> "/" <> escape(e.0), spath <> "/values", "", acc)
              })
            _ -> fail(ipath, spath <> "/values")
          }
        Discriminator(name, mapping) ->
          case instance {
            glust_json.Object(entries) ->
              case lookup(entries, name) {
                Error(Nil) -> fail(ipath, spath <> "/discriminator")
                Ok(glust_json.String(value)) ->
                  case lookup(mapping, value) {
                    Ok(target) ->
                      check(definitions, target, instance, ipath, spath <> "/mapping/" <> escape(value), name, errors)
                    Error(Nil) -> fail(ipath <> "/" <> escape(name), spath <> "/mapping")
                  }
                Ok(_) -> fail(ipath <> "/" <> escape(name), spath <> "/discriminator")
              }
            _ -> fail(ipath, spath <> "/discriminator")
          }
        Properties(required, optional, additional, named_required) ->
          check_properties(definitions, required, optional, additional, named_required, instance, ipath, spath, tag, errors)
      }
  }
}

fn check_properties(
  definitions: List(#(String, Node)),
  required: List(#(String, Node)),
  optional: List(#(String, Node)),
  additional: Bool,
  named_required: Bool,
  instance: Json,
  ipath: String,
  spath: String,
  tag: String,
  errors: List(ValidationError),
) -> List(ValidationError) {
  case instance {
    glust_json.Object(entries) -> {
      let after_required =
        list.fold(required, errors, fn(acc, r) {
          let at = spath <> "/properties/" <> escape(r.0)
          case lookup(entries, r.0) {
            Ok(value) -> check(definitions, r.1, value, ipath <> "/" <> escape(r.0), at, "", acc)
            Error(Nil) -> [ValidationError(ipath, at), ..acc]
          }
        })
      let after_optional =
        list.fold(optional, after_required, fn(acc, o) {
          case lookup(entries, o.0) {
            Ok(value) ->
              check(
                definitions,
                o.1,
                value,
                ipath <> "/" <> escape(o.0),
                spath <> "/optionalProperties/" <> escape(o.0),
                "",
                acc,
              )
            Error(Nil) -> acc
          }
        })
      case additional {
        True -> after_optional
        False ->
          list.fold(entries, after_optional, fn(acc, e) {
            let known =
              e.0 == tag || list.any(required, fn(r) { r.0 == e.0 }) || list.any(optional, fn(o) { o.0 == e.0 })
            case known {
              True -> acc
              False -> [ValidationError(ipath <> "/" <> escape(e.0), spath), ..acc]
            }
          })
      }
    }
    _ ->
      case named_required {
        True -> [ValidationError(ipath, spath <> "/properties"), ..errors]
        False -> [ValidationError(ipath, spath <> "/optionalProperties"), ..errors]
      }
  }
}

fn type_ok(t: String, instance: Json) -> Bool {
  case t, instance {
    "boolean", glust_json.Bool(_) -> True
    "string", glust_json.String(_) -> True
    "timestamp", glust_json.String(s) -> is_timestamp(s)
    "float32", glust_json.Int(_) | "float32", glust_json.Float(_) -> True
    "float64", glust_json.Int(_) | "float64", glust_json.Float(_) -> True
    _, glust_json.Int(n) -> in_range(t, n)
    _, glust_json.Float(x) ->
      // 3.0 is an integer too (section 3.3.3); so is 1e2.
      case float.floor(x) == x && float.absolute_value(x) <. 1.0e10 {
        True -> in_range(t, float.truncate(x))
        False -> False
      }
    _, _ -> False
  }
}

fn in_range(t: String, n: Int) -> Bool {
  case t {
    "int8" -> n >= -128 && n <= 127
    "uint8" -> n >= 0 && n <= 255
    "int16" -> n >= -32_768 && n <= 32_767
    "uint16" -> n >= 0 && n <= 65_535
    "int32" -> n >= -2_147_483_648 && n <= 2_147_483_647
    "uint32" -> n >= 0 && n <= 4_294_967_295
    _ -> False
  }
}

// RFC 3339 timestamps: YYYY-MM-DDTHH:MM:SS[.fraction](Z|+HH:MM|-HH:MM).
// Second 60 is allowed, for a leap second (section 3.3.3).

/// Whether `text` is an RFC 3339 date-time, as JTD's `timestamp` asks.
pub fn is_timestamp(text: String) -> Bool {
  let chars = string.to_graphemes(text)
  case chars {
    [y1, y2, y3, y4, "-", m1, m2, "-", d1, d2, t, h1, h2, ":", n1, n2, ":", s1, s2, ..rest] -> {
      let year = digits([y1, y2, y3, y4])
      let month = digits([m1, m2])
      let day = digits([d1, d2])
      let hour = digits([h1, h2])
      let minute = digits([n1, n2])
      let second = digits([s1, s2])
      { t == "T" || t == "t" }
      && year >= 0
      && month >= 1
      && month <= 12
      && day >= 1
      && day <= days_in(year, month)
      && hour >= 0
      && hour <= 23
      && minute >= 0
      && minute <= 59
      && second >= 0
      && second <= 60
      && zone_ok(fraction_then(rest))
    }
    _ -> False
  }
}

/// The value of two or four ASCII digits, or -1.
fn digits(chars: List(String)) -> Int {
  list.fold(chars, 0, fn(acc, c) {
    case acc, int.parse(c) {
      -1, _ -> -1
      _, Ok(d) if d >= 0 && d <= 9 -> acc * 10 + d
      _, _ -> -1
    }
  })
}

/// What follows an optional fraction: "." and one or more digits.
fn fraction_then(rest: List(String)) -> List(String) {
  case rest {
    [".", ..more] ->
      case list.split_while(more, is_digit) {
        #([], _) -> ["!"]
        #(_, after) -> after
      }
    _ -> rest
  }
}

fn is_digit(c: String) -> Bool {
  digits([c]) >= 0
}

fn zone_ok(rest: List(String)) -> Bool {
  case rest {
    ["Z"] | ["z"] -> True
    [sign, h1, h2, ":", m1, m2] if sign == "+" || sign == "-" -> {
      let h = digits([h1, h2])
      let m = digits([m1, m2])
      h >= 0 && h <= 23 && m >= 0 && m <= 59
    }
    _ -> False
  }
}

fn days_in(year: Int, month: Int) -> Int {
  case month {
    2 ->
      case { year % 4 == 0 && year % 100 != 0 } || year % 400 == 0 {
        True -> 29
        False -> 28
      }
    4 | 6 | 9 | 11 -> 30
    _ -> 31
  }
}

// Helpers -------------------------------------------------------------------

fn lookup(pairs: List(#(String, a)), key: String) -> Result(a, Nil) {
  case list.find(pairs, fn(p) { p.0 == key }) {
    Ok(p) -> Ok(p.1)
    Error(Nil) -> Error(Nil)
  }
}

/// A JSON Pointer token: "~" becomes "~0" and "/" becomes "~1".
fn escape(token: String) -> String {
  token |> string.replace("~", "~0") |> string.replace("/", "~1")
}
