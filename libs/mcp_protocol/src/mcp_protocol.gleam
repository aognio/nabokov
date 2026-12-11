//// A Model Context Protocol (MCP) server, transport-free.
////
//// Each call to `handle_line` takes one JSON-RPC message (one line of the
//// stdio transport) and returns the line to write back, if any. The server
//// knows the protocol: the `initialize` handshake, `ping`, tools, resources
//// and prompts. What a tool, resource or prompt holds is up to the caller,
//// through one `answer` function that gets a `Call` and gives back an
//// `Answer`, so this module stays free of I/O and of Nabokov.
////
//// Tools, resource templates and prompts are plain data; the caller
//// dispatches on names. Glust cannot keep functions inside lists or records
//// yet, which is also why there is one `answer` function, not one each.

import gleam/list
import gleam/option.{type Option, None, Some}
import glust_json.{type Json}

/// The protocol versions this server speaks, newest first. The server
/// answers `initialize` with the client's version when it is in this list,
/// and with the newest otherwise, as the specification says.
pub const protocol_versions = ["2025-06-18", "2025-03-26", "2024-11-05"]

/// What the server tells clients about itself.
pub type Server {
  Server(
    name: String,
    version: String,
    instructions: String,
    tools: List(ToolSpec),
    resource_templates: List(ResourceTemplate),
    prompts: List(PromptSpec),
  )
}

/// A family of resources, such as `nabokov://artifacts/{id}`.
pub type ResourceTemplate {
  ResourceTemplate(uri_template: String, name: String, description: String, mime_type: String)
}

/// One concrete resource, as listed by `resources/list`.
pub type Resource {
  Resource(uri: String, name: String, description: String, mime_type: String)
}

/// A prompt as clients see it in `prompts/list`.
pub type PromptSpec {
  PromptSpec(name: String, description: String, arguments: List(PromptArgument))
}

pub type PromptArgument {
  PromptArgument(name: String, description: String, required: Bool)
}

/// One message of a prompt. `role` is "user" or "assistant".
pub type PromptMessage {
  PromptMessage(role: String, text: String)
}

/// What a client asks the caller for. The protocol has already checked the
/// parts it can: the tool and prompt names exist, required prompt arguments
/// are there, and arguments have the right JSON shape.
pub type Call {
  CallTool(name: String, arguments: Json)
  ListResources
  ReadResource(uri: String)
  GetPrompt(name: String, arguments: List(#(String, String)))
}

/// The caller's answer to a `Call`.
pub type Answer {
  ToolAnswer(ToolOutcome)
  ResourceList(List(Resource))
  /// The text of a resource, with its MIME type.
  ResourceText(uri: String, mime_type: String, text: String)
  PromptMessages(description: String, messages: List(PromptMessage))
  /// No such resource: JSON-RPC error -32002, as the specification says.
  NotFound(message: String)
  /// The request was wrong: JSON-RPC error -32602.
  Invalid(message: String)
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

pub const internal_error = -32_603

pub const resource_not_found = -32_002

pub fn new_session() -> Session {
  Session(client_name: None, protocol_version: None)
}

/// Handle one line. Returns the new session and the reply line, if the
/// message wants one (notifications get none).
pub fn handle_line(
  server: Server,
  session: Session,
  line: String,
  answer: fn(Session, Call) -> Answer,
) -> #(Session, Option(String)) {
  case glust_json.parse(line) {
    Error(glust_json.ParseError(message, _, _)) -> #(
      session,
      Some(error_line(glust_json.Null, parse_error, "Parse error: " <> message)),
    )
    Ok(message) -> {
      let #(session, reply) = handle(server, session, message, answer)
      #(session, option.map(reply, glust_json.to_string))
    }
  }
}

/// Handle one parsed message.
pub fn handle(
  server: Server,
  session: Session,
  message: Json,
  answer: fn(Session, Call) -> Answer,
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
      request(server, session, id, name, params, answer)
    }
  }
}

fn request(
  server: Server,
  session: Session,
  id: Json,
  method: String,
  params: Json,
  answer: fn(Session, Call) -> Answer,
) -> #(Session, Option(Json)) {
  case method {
    "initialize" -> {
      let session = initialize(params)
      #(session, Some(result(id, initialize_result(server, session))))
    }
    "ping" -> #(session, Some(result(id, glust_json.Object([]))))
    "tools/list" -> #(session, Some(result(id, tools_list(server))))
    "tools/call" -> #(session, Some(tools_call(server, session, id, params, answer)))
    "resources/list" | "resources/templates/list" | "resources/read" if server.resource_templates == [] ->
      #(session, Some(error(id, method_not_found, "Method not found: " <> method)))
    "resources/list" -> #(session, Some(resources_list(session, id, answer)))
    "resources/templates/list" -> #(session, Some(result(id, templates_list(server))))
    "resources/read" -> #(session, Some(resources_read(session, id, params, answer)))
    "prompts/list" | "prompts/get" if server.prompts == [] ->
      #(session, Some(error(id, method_not_found, "Method not found: " <> method)))
    "prompts/list" -> #(session, Some(result(id, prompts_list(server))))
    "prompts/get" -> #(session, Some(prompts_get(server, session, id, params, answer)))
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
    #("capabilities", glust_json.Object(capabilities(server))),
    #(
      "serverInfo",
      glust_json.Object([#("name", glust_json.String(server.name)), #("version", glust_json.String(server.version))]),
    ),
    #("instructions", glust_json.String(server.instructions)),
  ])
}

fn capabilities(server: Server) -> List(#(String, Json)) {
  let unchanged = #("listChanged", glust_json.Bool(False))
  list.flatten([
    [#("tools", glust_json.Object([unchanged]))],
    case server.resource_templates {
      [] -> []
      _ -> [#("resources", glust_json.Object([#("subscribe", glust_json.Bool(False)), unchanged]))]
    },
    case server.prompts {
      [] -> []
      _ -> [#("prompts", glust_json.Object([unchanged]))]
    },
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
  answer: fn(Session, Call) -> Answer,
) -> Json {
  let name = glust_json.field(params, "name") |> result_string
  let arguments = glust_json.field(params, "arguments") |> result_or(glust_json.Object([]))
  case name {
    Error(Nil) -> error(id, invalid_params, "Invalid params: tools/call needs a tool name")
    Ok(name) ->
      case list.find(server.tools, fn(tool) { tool.name == name }), arguments {
        Error(Nil), _ -> error(id, invalid_params, "Unknown tool: " <> name)
        Ok(tool), glust_json.Object(given) ->
          case check_arguments(tool.input_schema, given) {
            Error(message) -> error(id, invalid_params, "Invalid arguments for " <> name <> ": " <> message)
            Ok(Nil) ->
              case answer(session, CallTool(name, arguments)) {
                ToolAnswer(tool_outcome) -> outcome(id, name, tool_outcome)
                other -> unexpected(id, other)
              }
          }
        Ok(_), _ -> error(id, invalid_params, "Invalid params: arguments must be an object")
      }
  }
}

/// Checks the arguments against the parts of the tool's JSON Schema that
/// clients most often get wrong, before the tool runs: unlisted arguments
/// (when `additionalProperties` is false), missing required ones, the JSON
/// type of each listed one (string, integer, number, boolean, array with
/// typed items, object) and string `enum`s. So a bad call gets the same
/// -32602 error whatever the database holds, and the schema a client reads
/// is the schema the server applies. Tools still check meaning themselves.
fn check_arguments(schema: Json, given: List(#(String, Json))) -> Result(Nil, String) {
  let properties = case glust_json.field(schema, "properties") {
    Ok(glust_json.Object(properties)) -> properties
    _ -> []
  }
  let required = case glust_json.field(schema, "required") {
    Ok(glust_json.Array(names)) -> list.filter_map(names, json_string)
    _ -> []
  }
  use _ <- then_check(unknown_arguments(schema, given))
  use _ <- then_check(missing_arguments(required, given))
  each_ok(given, fn(argument) {
    case list.key_find(properties, argument.0) {
      Ok(spec) -> check_value(argument.0, spec, argument.1)
      Error(Nil) -> Ok(Nil)
    }
  })
}

fn missing_arguments(required: List(String), given: List(#(String, Json))) -> Result(Nil, String) {
  each_ok(required, fn(name) {
    case list.key_find(given, name) {
      Ok(_) -> Ok(Nil)
      Error(Nil) -> Error(name <> " is required")
    }
  })
}

fn check_value(name: String, spec: Json, value: Json) -> Result(Nil, String) {
  let kind = glust_json.field(spec, "type") |> result_string
  case kind, value {
    Ok("string"), glust_json.String(text) -> check_enum(name, spec, text)
    Ok("string"), _ -> Error(name <> " must be a string")
    Ok("integer"), glust_json.Int(_) -> Ok(Nil)
    Ok("integer"), _ -> Error(name <> " must be a whole number")
    Ok("number"), glust_json.Int(_) | Ok("number"), glust_json.Float(_) -> Ok(Nil)
    Ok("number"), _ -> Error(name <> " must be a number")
    Ok("boolean"), glust_json.Bool(_) -> Ok(Nil)
    Ok("boolean"), _ -> Error(name <> " must be true or false")
    Ok("object"), glust_json.Object(_) -> Ok(Nil)
    Ok("object"), _ -> Error(name <> " must be an object")
    Ok("array"), glust_json.Array(items) -> check_items(name, spec, items)
    Ok("array"), _ -> Error(name <> " must be " <> list_of(spec))
    _, _ -> Ok(Nil)
  }
}

fn check_enum(name: String, spec: Json, text: String) -> Result(Nil, String) {
  case glust_json.field(spec, "enum") {
    Ok(glust_json.Array(choices)) -> {
      let choices = list.filter_map(choices, json_string)
      case list.contains(choices, text) {
        True -> Ok(Nil)
        False -> Error(name <> " must be one of " <> join(choices) <> "; got " <> text)
      }
    }
    _ -> Ok(Nil)
  }
}

fn check_items(name: String, spec: Json, items: List(Json)) -> Result(Nil, String) {
  case glust_json.field(spec, "items") {
    Ok(item_spec) ->
      case list.all(items, fn(item) { check_value(name, item_spec, item) == Ok(Nil) }) {
        True -> Ok(Nil)
        False -> Error(name <> " must be " <> list_of(spec))
      }
    Error(Nil) -> Ok(Nil)
  }
}

/// "a list of strings", "a list of objects", or "a list".
fn list_of(spec: Json) -> String {
  case glust_json.field(spec, "items") {
    Ok(item_spec) ->
      case glust_json.field(item_spec, "type") |> result_string {
        Ok("string") -> "a list of strings"
        Ok("object") -> "a list of objects"
        Ok("integer") -> "a list of whole numbers"
        _ -> "a list"
      }
    Error(Nil) -> "a list"
  }
}

fn json_string(value: Json) -> Result(String, Nil) {
  case value {
    glust_json.String(text) -> Ok(text)
    _ -> Error(Nil)
  }
}

/// The first error `check` gives for an item, or Ok. (The Glust standard
/// library has no `list.try_each` yet.)
fn each_ok(items: List(a), check: fn(a) -> Result(Nil, String)) -> Result(Nil, String) {
  case items {
    [] -> Ok(Nil)
    [first, ..rest] ->
      case check(first) {
        Ok(Nil) -> each_ok(rest, check)
        Error(message) -> Error(message)
      }
  }
}

fn then_check(value: Result(a, e), next: fn(a) -> Result(b, e)) -> Result(b, e) {
  case value {
    Ok(v) -> next(v)
    Error(e) -> Error(e)
  }
}

/// A schema with `"additionalProperties": false` refuses arguments it does
/// not list, so a misspelt argument (`tag` for `tags`) is an error, not
/// silently dropped. Other schemas accept anything, as JSON Schema says.
fn unknown_arguments(schema: Json, given: List(#(String, Json))) -> Result(Nil, String) {
  case glust_json.field(schema, "additionalProperties"), glust_json.field(schema, "properties") {
    Ok(glust_json.Bool(False)), Ok(glust_json.Object(properties)) -> {
      let known = list.map(properties, fn(p) { p.0 })
      case list.filter(given, fn(g) { !list.contains(known, g.0) }) {
        [] -> Ok(Nil)
        unknown ->
          Error(
            plural(list.length(unknown), "unknown argument ", "unknown arguments ")
            <> join(list.map(unknown, fn(u) { u.0 }))
            <> "; this tool takes "
            <> join(known),
          )
      }
    }
    _, _ -> Ok(Nil)
  }
}

fn plural(count: Int, one: String, many: String) -> String {
  case count {
    1 -> one
    _ -> many
  }
}

fn join(names: List(String)) -> String {
  case names {
    [] -> "nothing"
    [only] -> only
    [first, ..rest] -> first <> ", " <> join(rest)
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

fn resources_list(session: Session, id: Json, answer: fn(Session, Call) -> Answer) -> Json {
  case answer(session, ListResources) {
    ResourceList(resources) ->
      result(
        id,
        glust_json.Object([
          #(
            "resources",
            glust_json.Array(
              list.map(resources, fn(r) {
                glust_json.Object([
                  #("uri", glust_json.String(r.uri)),
                  #("name", glust_json.String(r.name)),
                  #("description", glust_json.String(r.description)),
                  #("mimeType", glust_json.String(r.mime_type)),
                ])
              }),
            ),
          ),
        ]),
      )
    other -> unexpected(id, other)
  }
}

fn templates_list(server: Server) -> Json {
  glust_json.Object([
    #(
      "resourceTemplates",
      glust_json.Array(
        list.map(server.resource_templates, fn(t) {
          glust_json.Object([
            #("uriTemplate", glust_json.String(t.uri_template)),
            #("name", glust_json.String(t.name)),
            #("description", glust_json.String(t.description)),
            #("mimeType", glust_json.String(t.mime_type)),
          ])
        }),
      ),
    ),
  ])
}

fn resources_read(session: Session, id: Json, params: Json, answer: fn(Session, Call) -> Answer) -> Json {
  case glust_json.field(params, "uri") |> result_string {
    Error(Nil) -> error(id, invalid_params, "Invalid params: resources/read needs a uri")
    Ok(uri) ->
      case answer(session, ReadResource(uri)) {
        ResourceText(uri, mime_type, text) ->
          result(
            id,
            glust_json.Object([
              #(
                "contents",
                glust_json.Array([
                  glust_json.Object([
                    #("uri", glust_json.String(uri)),
                    #("mimeType", glust_json.String(mime_type)),
                    #("text", glust_json.String(text)),
                  ]),
                ]),
              ),
            ]),
          )
        other -> unexpected(id, other)
      }
  }
}

fn prompts_list(server: Server) -> Json {
  glust_json.Object([
    #(
      "prompts",
      glust_json.Array(
        list.map(server.prompts, fn(p) {
          glust_json.Object([
            #("name", glust_json.String(p.name)),
            #("description", glust_json.String(p.description)),
            #(
              "arguments",
              glust_json.Array(
                list.map(p.arguments, fn(a) {
                  glust_json.Object([
                    #("name", glust_json.String(a.name)),
                    #("description", glust_json.String(a.description)),
                    #("required", glust_json.Bool(a.required)),
                  ])
                }),
              ),
            ),
          ])
        }),
      ),
    ),
  ])
}

fn prompts_get(
  server: Server,
  session: Session,
  id: Json,
  params: Json,
  answer: fn(Session, Call) -> Answer,
) -> Json {
  let name = glust_json.field(params, "name") |> result_string
  let arguments = glust_json.field(params, "arguments") |> result_or(glust_json.Object([]))
  case name, prompt_arguments(arguments) {
    Error(Nil), _ -> error(id, invalid_params, "Invalid params: prompts/get needs a prompt name")
    _, Error(message) -> error(id, invalid_params, "Invalid params: " <> message)
    Ok(name), Ok(given) ->
      case list.find(server.prompts, fn(p) { p.name == name }) {
        Error(Nil) -> error(id, invalid_params, "Unknown prompt: " <> name)
        Ok(spec) ->
          case
            list.find(spec.arguments, fn(a) {
              a.required && !list.any(given, fn(pair) { pair.0 == a.name && pair.1 != "" })
            })
          {
            Ok(missing) ->
              error(id, invalid_params, "Missing argument for " <> name <> ": " <> missing.name)
            Error(Nil) ->
              case answer(session, GetPrompt(name, given)) {
                PromptMessages(description, messages) ->
                  result(
                    id,
                    glust_json.Object([
                      #("description", glust_json.String(description)),
                      #(
                        "messages",
                        glust_json.Array(
                          list.map(messages, fn(m) {
                            glust_json.Object([
                              #("role", glust_json.String(m.role)),
                              #(
                                "content",
                                glust_json.Object([
                                  #("type", glust_json.String("text")),
                                  #("text", glust_json.String(m.text)),
                                ]),
                              ),
                            ])
                          }),
                        ),
                      ),
                    ]),
                  )
                other -> unexpected(id, other)
              }
          }
      }
  }
}

/// Prompt arguments are a JSON object of strings, as the specification says.
fn prompt_arguments(value: Json) -> Result(List(#(String, String)), String) {
  case value {
    glust_json.Null -> Ok([])
    glust_json.Object(fields) ->
      list.try_map(fields, fn(field) {
        case field.1 {
          glust_json.String(text) -> Ok(#(field.0, text))
          _ -> Error("prompt argument " <> field.0 <> " must be a string")
        }
      })
    _ -> Error("prompt arguments must be an object")
  }
}

/// Answers shared by every kind of call, and answers of the wrong kind.
fn unexpected(id: Json, answer: Answer) -> Json {
  case answer {
    NotFound(message) -> error(id, resource_not_found, message)
    Invalid(message) -> error(id, invalid_params, "Invalid params: " <> message)
    _ -> error(id, internal_error, "Internal error: the server gave the wrong kind of answer")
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
