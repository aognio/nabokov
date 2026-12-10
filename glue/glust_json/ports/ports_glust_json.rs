//! Rust port for `glust_json`: converts between the Gleam `Json` tree and
//! `serde_json::Value`. Objects keep key order (`preserve_order` feature).

use crate::glust_json::{Json, ParseError};
use serde_json::{Map, Number, Value};

pub fn encode(json: Json, pretty: bool) -> String {
    let value = to_value(json);
    let text = if pretty {
        serde_json::to_string_pretty(&value)
    } else {
        serde_json::to_string(&value)
    };
    // Serializing a `Value` cannot fail: keys are strings, numbers are finite.
    text.expect("serialize serde_json::Value")
}

pub fn decode(text: String) -> Result<Json, ParseError> {
    match serde_json::from_str::<Value>(&text) {
        Ok(value) => Ok(from_value(value)),
        Err(error) => Err(ParseError {
            message: error.to_string(),
            line: error.line() as i64,
            column: error.column() as i64,
        }),
    }
}

fn to_value(json: Json) -> Value {
    match json {
        Json::Null => Value::Null,
        Json::Bool(b) => Value::Bool(b),
        Json::Int(i) => Value::Number(i.into()),
        // JSON has no NaN or infinity; they become null.
        Json::Float(f) => Number::from_f64(f).map_or(Value::Null, Value::Number),
        Json::String(s) => Value::String(s),
        Json::Array(items) => Value::Array(items.into_iter().map(to_value).collect()),
        Json::Object(entries) => {
            // A repeated key keeps its first value, as `glust_json.field` does.
            let mut map = Map::new();
            for (key, value) in entries {
                if !map.contains_key(&key) {
                    map.insert(key, to_value(value));
                }
            }
            Value::Object(map)
        }
    }
}

fn from_value(value: Value) -> Json {
    match value {
        Value::Null => Json::Null,
        Value::Bool(b) => Json::Bool(b),
        Value::Number(n) => match n.as_i64() {
            Some(i) => Json::Int(i),
            None => Json::Float(n.as_f64().unwrap_or(f64::NAN)),
        },
        Value::String(s) => Json::String(s),
        Value::Array(items) => Json::Array(items.into_iter().map(from_value).collect()),
        Value::Object(map) => {
            Json::Object(map.into_iter().map(|(k, v)| (k, from_value(v))).collect())
        }
    }
}
