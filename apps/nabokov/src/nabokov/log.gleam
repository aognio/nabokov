//// Technical logs (NFR-019): one JSON object per line on standard error,
//// for whoever runs the server. A line names what happened and its
//// correlation id, never the arguments or any text from the story, so the
//// log can be kept and shared without private material in it.

import gleam/io
import glust_json.{type Json, Object, String}
import glust_time

/// One log line as text: time, level and message first, then the fields.
pub fn line(level: String, message: String, fields: List(#(String, Json))) -> String {
  glust_json.to_string(
    Object([
      #("time", String(glust_time.now_rfc3339())),
      #("level", String(level)),
      #("msg", String(message)),
      ..fields
    ]),
  )
}

/// Write one line at level info to standard error.
pub fn info(message: String, fields: List(#(String, Json))) -> Nil {
  io.println_error(line("info", message, fields))
}
