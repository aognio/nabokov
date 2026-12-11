//// A Model Context Protocol (MCP) server, transport-free.
////
//// Each call to `handle_line` takes one JSON-RPC message (one line of the
//// stdio transport) and returns the line to write back, if any. The server
//// knows the protocol: the `initialize` handshake, `ping`, `tools/list` and
//// `tools/call`. What a tool does is up to the caller, through the
//// `call_tool` function, so this module stays free of I/O and of Nabokov.
////
//// Tools are plain data (`ToolSpec`); the caller dispatches on the tool name.
//// Glust cannot keep functions inside lists or records yet.

import gleam/list
import gleam/option.{type Option, None, Some}
import glust_json.{type Json}

/// The protocol versions this server speaks, newest first. The server
/// answers `initialize` with the client's version when it is in this list,
/// and with the newest otherwise, as the specification says.
pub const protocol_versions = ["2025-06-18", "2025-03-26", "2024-11-05"]

/// What the server tells clients about itself.
pub type Server {
  Server(name: String, version: String, instructions: String, tools: List(ToolSpec))
}

/// A tool as clients see it in `tools/list`. `input_schema` is a JSON Schema
/// object.
pub type ToolSpec {
  ToolSpec(name: String, description: String, input_schema: Json)
}

/// What the server remembers between messages of one connection.
pub type Session {
  Session(client_name: Option(String), protocol_version: Option(String))
}

/// What a tool call gives back. `ToolFailed` is an error the model should
/// see and can act on (MCP's `isError: true`), not a protocol error.
pub type ToolOutcome {
  ToolText(text: String, structured: Option(Json))
  ToolFailed(message: String)
  /// The arguments were wrong; the client gets JSON-RPC error -32602.
  BadArguments(message: String)
  /// The tool name is not known; the client gets JSON-RPC error -32602.
  NoSuchTool
}

pub const parse_error = -32_700

pub const invalid_request = -32_600

pub const method_not_found = -32_601

pub const invalid_params = -32_602

pub fn new_session() -> Session {
  Session(client_name: None, protocol_version: None)
}

/// Handle one line. Returns the new session and the reply line, if the
/// message wants one (notifications get none).
pub fn handle_line(
  server: Server,
  session: Session,
  line: String,
  call_tool: fn(Session, String, Json) -> ToolOutcome,
) -> #(Session, Option(String)) {
  case glust_json.parse(line) {
    Error(glust_json.ParseError(message, _, _)) -> #(
      session,
      Some(error_line(glust_json.Null, parse_error, "Parse error: " <> message)),
    )
    Ok(message) -> {
      let #(session, reply) = handle(server, session, message, call_tool)
      #(session, option.map(reply, glust_json.to_string))
    }
  }
}

/// Handle one parsed message.
pub fn handle(
  server: Server,
  session: Session,
  message: Json,
  call_tool: fn(Session, String, Json) -> ToolOutcome,
) -> #(Session, Option(Json)) {
  let id = glust_json.field(message, "id")
  let method = glust_json.field(message, "method") |> result_string
  case id, method, valid_id(id), is_json_rpc(message) {
    _, _, _, False ->
      #(session, Some(error(id_or_null(id), invalid_request, "Invalid Request: expected a JSON-RPC 2.0 object")))
    Ok(_), _, False, _ ->
      #(session, Some(error(glust_json.Null, invalid_request, "Invalid Request: id must be a string or an integer")))
    // A notification: never answered, even when unknown.
    Error(Nil), Ok(name), _, _ -> #(notify(session, name), None)
    Error(Nil), Error(Nil), _, _ -> #(session, None)
    Ok(id), Error(Nil), _, _ ->
      #(session, Some(error(id, invalid_request, "Invalid Request: no method")))
    Ok(id), Ok(name), _, _ -> {
      let params = glust_json.field(message, "params") |> result_or(glust_json.Object([]))
      request(server, session, id, name, params, call_tool)
    }
  }
}

fn request(
  server: Server,
  session: Session,
  id: Json,
  method: String,
  params: Json,
  call_tool: fn(Session, String, Json) -> ToolOutcome,
) -> #(Session, Option(Json)) {
  case method {
    "initialize" -> {
      let session = initialize(params)
      #(session, Some(result(id, initialize_result(server, session))))
    }
    "ping" -> #(session, Some(result(id, glust_json.Object([]))))
    "tools/list" -> #(session, Some(result(id, tools_list(server))))
    "tools/call" -> #(session, Some(tools_call(server, session, id, params, call_tool)))
    _ -> #(session, Some(error(id, method_not_found, "Method not found: " <> method)))
  }
}

fn notify(session: Session, _method: String) -> Session {
  // `notifications/initialized` and `notifications/cancelled` need no
  // state yet: every request is answered before the next is read.
  session
}

fn initialize(params: Json) -> Session {
  let asked = glust_json.field(params, "protocolVersion") |> result_string
  let version = case asked {
    Ok(v) ->
      case list.contains(protocol_versions, v) {
        True -> v
        False -> newest_version()
      }
    Error(Nil) -> newest_version()
  }
  let client =
    glust_json.field(params, "clientInfo")
    |> result_then(glust_json.field(_, "name"))
    |> result_string
  Session(client_name: option.from_result(client), protocol_version: Some(version))
}

fn newest_version() -> String {
  case protocol_versions {
    [newest, ..] -> newest
    [] -> ""
  }
}

fn initialize_result(server: Server, session: Session) -> Json {
  glust_json.Object([
    #("protocolVersion", glust_json.String(option.unwrap(session.protocol_version, newest_version()))),
    #("capabilities", glust_json.Object([#("tools", glust_json.Object([#("listChanged", glust_json.Bool(False))]))])),
    #(
      "serverInfo",
      glust_json.Object([#("name", glust_json.String(server.name)), #("version", glust_json.String(server.version))]),
    ),
    #("instructions", glust_json.String(server.instructions)),
  ])
}

fn tools_list(server: Server) -> Json {
  glust_json.Object([
    #(
      "tools",
      glust_json.Array(
        list.map(server.tools, fn(tool) {
          glust_json.Object([
            #("name", glust_json.String(tool.name)),
            #("description", glust_json.String(tool.description)),
            #("inputSchema", tool.input_schema),
          ])
        }),
      ),
    ),
  ])
}

fn tools_call(
  server: Server,
  session: Session,
  id: Json,
  params: Json,
  call_tool: fn(Session, String, Json) -> ToolOutcome,
) -> Json {
  let name = glust_json.field(params, "name") |> result_string
  let arguments = glust_json.field(params, "arguments") |> result_or(glust_json.Object([]))
  case name {
    Error(Nil) -> error(id, invalid_params, "Invalid params: tools/call needs a tool name")
    Ok(name) ->
      case list.any(server.tools, fn(tool) { tool.name == name }), arguments {
        False, _ -> error(id, invalid_params, "Unknown tool: " <> name)
        True, glust_json.Object(_) -> outcome(id, name, call_tool(session, name, arguments))
        True, _ -> error(id, invalid_params, "Invalid params: arguments must be an object")
      }
  }
}

fn outcome(id: Json, name: String, outcome: ToolOutcome) -> Json {
  case outcome {
    ToolText(text, structured) ->
      result(id, glust_json.Object(list.append(
        [#("content", text_content(text)), #("isError", glust_json.Bool(False))],
        case structured {
          Some(value) -> [#("structuredContent", value)]
          None -> []
        },
      )))
    ToolFailed(message) ->
      result(id, glust_json.Object([#("content", text_content(message)), #("isError", glust_json.Bool(True))]))
    BadArguments(message) -> error(id, invalid_params, "Invalid arguments for " <> name <> ": " <> message)
    NoSuchTool -> error(id, invalid_params, "Unknown tool: " <> name)
  }
}

fn text_content(text: String) -> Json {
  glust_json.Array([glust_json.Object([#("type", glust_json.String("text")), #("text", glust_json.String(text))])])
}

/// A JSON-RPC success response.
pub fn result(id: Json, value: Json) -> Json {
  glust_json.Object([#("jsonrpc", glust_json.String("2.0")), #("id", id), #("result", value)])
}

/// A JSON-RPC error response.
pub fn error(id: Json, code: Int, message: String) -> Json {
  glust_json.Object([
    #("jsonrpc", glust_json.String("2.0")),
    #("id", id),
    #("error", glust_json.Object([#("code", glust_json.Int(code)), #("message", glust_json.String(message))])),
  ])
}

fn error_line(id: Json, code: Int, message: String) -> String {
  glust_json.to_string(error(id, code, message))
}

fn is_json_rpc(message: Json) -> Bool {
  case message, glust_json.field(message, "jsonrpc") {
    glust_json.Object(_), Ok(glust_json.String("2.0")) -> True
    _, _ -> False
  }
}

fn valid_id(id: Result(Json, Nil)) -> Bool {
  case id {
    Ok(glust_json.String(_)) | Ok(glust_json.Int(_)) | Error(Nil) -> True
    Ok(_) -> False
  }
}

fn id_or_null(id: Result(Json, Nil)) -> Json {
  case id {
    Ok(glust_json.String(_) as value) | Ok(glust_json.Int(_) as value) -> value
    _ -> glust_json.Null
  }
}

fn result_string(value: Result(Json, Nil)) -> Result(String, Nil) {
  result_then(value, glust_json.as_string)
}

fn result_then(value: Result(a, Nil), next: fn(a) -> Result(b, Nil)) -> Result(b, Nil) {
  case value {
    Ok(v) -> next(v)
    Error(Nil) -> Error(Nil)
  }
}

fn result_or(value: Result(a, Nil), default: a) -> a {
  case value {
    Ok(v) -> v
    Error(Nil) -> default
  }
}
