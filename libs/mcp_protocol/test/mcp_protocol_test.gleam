import gleam/option.{None, Some}
import gleam/string
import glust_json
import mcp_protocol.{
  BadArguments, CallTool, GetPrompt, Invalid, ListResources, NoSuchTool, NotFound, PromptArgument, PromptMessage,
  PromptMessages, PromptSpec, ReadResource, Resource, ResourceList, ResourceTemplate, ResourceText, Server, ToolAnswer,
  ToolFailed, ToolSpec, ToolText,
}

fn server() -> mcp_protocol.Server {
  Server(name: "demo", version: "0.1.0", instructions: "Say hello.", tools: [
    ToolSpec(
      name: "echo",
      description: "Repeat the text.",
      input_schema: glust_json.Object([#("type", glust_json.String("object"))]),
    ),
    ToolSpec(name: "fail", description: "Always fails.", input_schema: glust_json.Object([])),
    ToolSpec(
      name: "strict",
      description: "Repeat the text; takes nothing else.",
      input_schema: glust_json.Object([
        #("type", glust_json.String("object")),
        #("properties", glust_json.Object([
          #("text", glust_json.Object([#("type", glust_json.String("string"))])),
          #("loud", glust_json.Object([#("type", glust_json.String("boolean"))])),
          #("count", glust_json.Object([#("type", glust_json.String("integer"))])),
          #("mode", glust_json.Object([
            #("type", glust_json.String("string")),
            #("enum", glust_json.Array([glust_json.String("plain"), glust_json.String("fancy")])),
          ])),
          #("tags", glust_json.Object([
            #("type", glust_json.String("array")),
            #("items", glust_json.Object([#("type", glust_json.String("string"))])),
          ])),
        ])),
        #("required", glust_json.Array([glust_json.String("text")])),
        #("additionalProperties", glust_json.Bool(False)),
      ]),
    ),
  ], resource_templates: [], prompts: [])
}

fn answer(session: mcp_protocol.Session, request: mcp_protocol.Call) -> mcp_protocol.Answer {
  case request {
    CallTool(name, arguments) -> ToolAnswer(call(session, name, arguments))
    _ -> Invalid("not here")
  }
}

fn call(_session: mcp_protocol.Session, name: String, arguments: glust_json.Json) -> mcp_protocol.ToolOutcome {
  case name, glust_json.field(arguments, "text") {
    "echo", Ok(glust_json.String(text)) -> ToolText(text, None)
    "echo", _ -> BadArguments("text must be a string")
    "strict", Ok(glust_json.String(text)) -> ToolText(text, None)
    "strict", _ -> BadArguments("text must be a string")
    "fail", _ -> ToolFailed("it broke")
    _, _ -> NoSuchTool
  }
}

fn send(line: String) -> String {
  let #(_, reply) = mcp_protocol.handle_line(server(), mcp_protocol.new_session(), line, answer)
  case reply {
    Some(text) -> text
    None -> "<none>"
  }
}

pub fn initialize_test() {
  let line =
    "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\",\"params\":{\"protocolVersion\":\"2025-03-26\",\"capabilities\":{},\"clientInfo\":{\"name\":\"tester\",\"version\":\"1\"}}}"
  let assert #(session, Some(reply)) =
    mcp_protocol.handle_line(server(), mcp_protocol.new_session(), line, answer)
  let assert Some("tester") = session.client_name
  let assert Some("2025-03-26") = session.protocol_version
  let assert True = string.contains(reply, "\"protocolVersion\":\"2025-03-26\"")
  let assert True = string.contains(reply, "\"serverInfo\":{\"name\":\"demo\",\"version\":\"0.1.0\"}")
  let assert True = string.contains(reply, "\"tools\":{\"listChanged\":false}")
}

pub fn unknown_version_gets_the_newest_test() {
  let line = "{\"jsonrpc\":\"2.0\",\"id\":\"a\",\"method\":\"initialize\",\"params\":{\"protocolVersion\":\"1999-01-01\"}}"
  let assert True = string.contains(send(line), "\"protocolVersion\":\"2025-06-18\"")
}

pub fn notifications_get_no_reply_test() {
  let assert "<none>" = send("{\"jsonrpc\":\"2.0\",\"method\":\"notifications/initialized\"}")
  let assert "<none>" = send("{\"jsonrpc\":\"2.0\",\"method\":\"no/such/notification\"}")
}

pub fn ping_test() {
  let assert "{\"jsonrpc\":\"2.0\",\"id\":7,\"result\":{}}" = send("{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"ping\"}")
}

pub fn tools_list_test() {
  let reply = send("{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"tools/list\"}")
  let assert True =
    string.contains(reply, "{\"name\":\"echo\",\"description\":\"Repeat the text.\",\"inputSchema\":{\"type\":\"object\"}}")
  let assert True = string.contains(reply, "\"name\":\"fail\"")
}

pub fn tools_call_test() {
  let reply =
    send("{\"jsonrpc\":\"2.0\",\"id\":3,\"method\":\"tools/call\",\"params\":{\"name\":\"echo\",\"arguments\":{\"text\":\"hi\"}}}")
  let assert "{\"jsonrpc\":\"2.0\",\"id\":3,\"result\":{\"content\":[{\"type\":\"text\",\"text\":\"hi\"}],\"isError\":false}}" =
    reply
}

pub fn tool_failure_is_a_result_test() {
  let reply = send("{\"jsonrpc\":\"2.0\",\"id\":4,\"method\":\"tools/call\",\"params\":{\"name\":\"fail\"}}")
  let assert True = string.contains(reply, "\"isError\":true")
  let assert True = string.contains(reply, "it broke")
}

pub fn protocol_errors_test() {
  let assert True = string.contains(send("{not json"), "\"code\":-32700")
  let assert True = string.contains(send("{not json"), "\"id\":null")
  let assert True = string.contains(send("{\"id\":1,\"method\":\"ping\"}"), "\"code\":-32600")
  let assert True = string.contains(send("[1,2]"), "\"code\":-32600")
  let assert True = string.contains(send("{\"jsonrpc\":\"2.0\",\"id\":1.5,\"method\":\"ping\"}"), "\"code\":-32600")
  let assert True = string.contains(send("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"nope\"}"), "\"code\":-32601")
  let assert True =
    string.contains(send("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/call\",\"params\":{\"name\":\"zzz\"}}"), "\"code\":-32602")
  let assert True =
    string.contains(
      send("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/call\",\"params\":{\"name\":\"echo\",\"arguments\":{\"text\":3}}}"),
      "Invalid arguments for echo: text must be a string",
    )
  let assert True =
    string.contains(
      send("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/call\",\"params\":{\"name\":\"echo\",\"arguments\":[1]}}"),
      "arguments must be an object",
    )
}

fn call_line(tool: String, arguments: String) -> String {
  "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/call\",\"params\":{\"name\":\"" <> tool <> "\",\"arguments\":" <> arguments <> "}}"
}

pub fn strict_schema_refuses_unknown_arguments_test() {
  let assert True =
    string.contains(
      send(call_line("strict", "{\"text\":\"hi\",\"tag\":\"x\"}")),
      "Invalid arguments for strict: unknown argument tag; this tool takes text, loud, count, mode, tags",
    )
  let assert True =
    string.contains(send(call_line("strict", "{\"a\":1,\"b\":2}")), "unknown arguments a, b; this tool takes text, loud, count, mode, tags")
  let assert True = string.contains(send(call_line("strict", "{\"text\":\"hi\"}")), "\"text\":\"hi\"")
  // A schema without additionalProperties: false accepts anything.
  let assert True = string.contains(send(call_line("echo", "{\"text\":\"hi\",\"tag\":\"x\"}")), "\"isError\":false")
}

pub fn schema_is_checked_before_the_tool_runs_test() {
  let refused = fn(arguments, message) {
    string.contains(send(call_line("strict", arguments)), "Invalid arguments for strict: " <> message)
  }
  let assert True = refused("{}", "text is required")
  let assert True = refused("{\"text\":3}", "text must be a string")
  let assert True = refused("{\"text\":\"a\",\"loud\":\"yes\"}", "loud must be true or false")
  let assert True = refused("{\"text\":\"a\",\"count\":1.5}", "count must be a whole number")
  let assert True = refused("{\"text\":\"a\",\"mode\":\"odd\"}", "mode must be one of plain, fancy; got odd")
  let assert True = refused("{\"text\":\"a\",\"tags\":[\"x\",2]}", "tags must be a list of strings")
  let assert True = refused("{\"text\":\"a\",\"tags\":\"x\"}", "tags must be a list of strings")
  let assert True =
    string.contains(
      send(call_line("strict", "{\"text\":\"a\",\"loud\":true,\"count\":2,\"mode\":\"fancy\",\"tags\":[\"x\"]}")),
      "\"isError\":false",
    )
}

// Resources and prompts --------------------------------------------------

fn library() -> mcp_protocol.Server {
  Server(
    ..server(),
    resource_templates: [ResourceTemplate("demo://notes/{id}", "note", "One note.", "text/plain")],
    prompts: [
      PromptSpec("greet", "Greet someone.", [
        PromptArgument("who", "Their name.", True),
        PromptArgument("tone", "warm or dry", False),
      ]),
    ],
  )
}

fn library_answer(session: mcp_protocol.Session, request: mcp_protocol.Call) -> mcp_protocol.Answer {
  case request {
    CallTool(name, arguments) -> ToolAnswer(call(session, name, arguments))
    ListResources -> ResourceList([Resource("demo://notes/1", "first", "The first note.", "text/plain")])
    ReadResource("demo://notes/1") -> ResourceText("demo://notes/1", "text/plain", "hello")
    ReadResource(uri) -> NotFound("Resource not found: " <> uri)
    GetPrompt("greet", arguments) ->
      case arguments {
        [#("who", who), ..] -> PromptMessages("A greeting.", [PromptMessage("user", "Say hi to " <> who)])
        _ -> Invalid("who comes first")
      }
    GetPrompt(_, _) -> Invalid("no such prompt")
  }
}

fn ask(line: String) -> String {
  let #(_, reply) = mcp_protocol.handle_line(library(), mcp_protocol.new_session(), line, library_answer)
  case reply {
    Some(text) -> text
    None -> "<none>"
  }
}

pub fn capabilities_follow_the_server_test() {
  let init = "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\",\"params\":{}}"
  let assert True = string.contains(ask(init), "\"resources\":{\"subscribe\":false,\"listChanged\":false}")
  let assert True = string.contains(ask(init), "\"prompts\":{\"listChanged\":false}")
  let assert False = string.contains(send(init), "\"resources\"")
  // A server with no resources does not know the methods.
  let assert True =
    string.contains(send("{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"resources/list\"}"), "-32601")
}

pub fn resources_list_templates_and_read_test() {
  let assert True =
    string.contains(
      ask("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"resources/list\"}"),
      "\"resources\":[{\"uri\":\"demo://notes/1\",\"name\":\"first\"",
    )
  let assert True =
    string.contains(
      ask("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"resources/templates/list\"}"),
      "\"uriTemplate\":\"demo://notes/{id}\"",
    )
  let assert "{\"jsonrpc\":\"2.0\",\"id\":3,\"result\":{\"contents\":[{\"uri\":\"demo://notes/1\",\"mimeType\":\"text/plain\",\"text\":\"hello\"}]}}" =
    ask("{\"jsonrpc\":\"2.0\",\"id\":3,\"method\":\"resources/read\",\"params\":{\"uri\":\"demo://notes/1\"}}")
  let assert True =
    string.contains(
      ask("{\"jsonrpc\":\"2.0\",\"id\":4,\"method\":\"resources/read\",\"params\":{\"uri\":\"demo://notes/9\"}}"),
      "\"code\":-32002",
    )
  let assert True =
    string.contains(ask("{\"jsonrpc\":\"2.0\",\"id\":5,\"method\":\"resources/read\",\"params\":{}}"), "-32602")
}

pub fn prompts_list_and_get_test() {
  let assert True =
    string.contains(
      ask("{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"prompts/list\"}"),
      "{\"name\":\"who\",\"description\":\"Their name.\",\"required\":true}",
    )
  let assert "{\"jsonrpc\":\"2.0\",\"id\":2,\"result\":{\"description\":\"A greeting.\",\"messages\":[{\"role\":\"user\",\"content\":{\"type\":\"text\",\"text\":\"Say hi to Vera\"}}]}}" =
    ask(
      "{\"jsonrpc\":\"2.0\",\"id\":2,\"method\":\"prompts/get\",\"params\":{\"name\":\"greet\",\"arguments\":{\"who\":\"Vera\"}}}",
    )
  let assert True =
    string.contains(
      ask("{\"jsonrpc\":\"2.0\",\"id\":3,\"method\":\"prompts/get\",\"params\":{\"name\":\"greet\"}}"),
      "Missing argument for greet: who",
    )
  let assert True =
    string.contains(
      ask("{\"jsonrpc\":\"2.0\",\"id\":4,\"method\":\"prompts/get\",\"params\":{\"name\":\"shout\"}}"),
      "Unknown prompt: shout",
    )
  let assert True =
    string.contains(
      ask(
        "{\"jsonrpc\":\"2.0\",\"id\":5,\"method\":\"prompts/get\",\"params\":{\"name\":\"greet\",\"arguments\":{\"who\":3}}}",
      ),
      "prompt argument who must be a string",
    )
}
