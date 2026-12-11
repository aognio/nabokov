import gleam/option.{None, Some}
import gleam/string
import glust_json
import mcp_protocol.{BadArguments, NoSuchTool, Server, ToolFailed, ToolSpec, ToolText}

fn server() -> mcp_protocol.Server {
  Server(name: "demo", version: "0.1.0", instructions: "Say hello.", tools: [
    ToolSpec(
      name: "echo",
      description: "Repeat the text.",
      input_schema: glust_json.Object([#("type", glust_json.String("object"))]),
    ),
    ToolSpec(name: "fail", description: "Always fails.", input_schema: glust_json.Object([])),
  ])
}

fn call(_session: mcp_protocol.Session, name: String, arguments: glust_json.Json) -> mcp_protocol.ToolOutcome {
  case name, glust_json.field(arguments, "text") {
    "echo", Ok(glust_json.String(text)) -> ToolText(text, None)
    "echo", _ -> BadArguments("text must be a string")
    "fail", _ -> ToolFailed("it broke")
    _, _ -> NoSuchTool
  }
}

fn send(line: String) -> String {
  let #(_, reply) = mcp_protocol.handle_line(server(), mcp_protocol.new_session(), line, call)
  case reply {
    Some(text) -> text
    None -> "<none>"
  }
}

pub fn initialize_test() {
  let line =
    "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"initialize\",\"params\":{\"protocolVersion\":\"2025-03-26\",\"capabilities\":{},\"clientInfo\":{\"name\":\"tester\",\"version\":\"1\"}}}"
  let assert #(session, Some(reply)) =
    mcp_protocol.handle_line(server(), mcp_protocol.new_session(), line, call)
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
