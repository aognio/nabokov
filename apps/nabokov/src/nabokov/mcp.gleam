//// `nabokov mcp`: the MCP server over stdio. It reads one JSON-RPC message
//// per line from standard input and writes each reply as one line on
//// standard output; logs go to standard error, as the transport requires.
//// The protocol itself lives in the library `mcp_protocol`; this module
//// only holds Nabokov's tools and the read loop.

import gleam/io
import gleam/option.{None, Some}
import glust_fs/process
import glust_json.{type Json}
import glust_sqlite.{type Connection}
import mcp_protocol.{type Server, type Session, type ToolOutcome, Server, ToolSpec}

pub fn server(version: String) -> Server {
  Server(
    name: "nabokov",
    version: version,
    instructions: "Nabokov keeps the fragments of a novel and their history. This server is an early spike: it only has the echo tool.",
    tools: [
      ToolSpec(
        name: "echo",
        description: "Return the given text unchanged. Use it to check that the server answers.",
        input_schema: object_schema([#("text", string_schema("The text to return."))], ["text"]),
      ),
    ],
  )
}

/// Serve until standard input ends.
pub fn serve(db: Connection, version: String) -> Nil {
  io.println_error("nabokov mcp: ready on stdio")
  serve_loop(db, server(version), mcp_protocol.new_session())
}

fn serve_loop(db: Connection, server: Server, session: Session) -> Nil {
  case process.read_line() {
    Error(Nil) -> io.println_error("nabokov mcp: input closed, stopping")
    Ok("") -> serve_loop(db, server, session)
    Ok(line) -> {
      let #(session, reply) =
        mcp_protocol.handle_line(server, session, line, fn(session, name, arguments) {
          call_tool(db, session, name, arguments)
        })
      case reply {
        Some(text) -> io.println(text)
        None -> Nil
      }
      serve_loop(db, server, session)
    }
  }
}

fn call_tool(_db: Connection, _session: Session, name: String, arguments: Json) -> ToolOutcome {
  case name {
    "echo" ->
      case glust_json.field(arguments, "text") {
        Ok(glust_json.String(text)) -> mcp_protocol.ToolText(text, None)
        _ -> mcp_protocol.BadArguments("text is required and must be a string")
      }
    _ -> mcp_protocol.NoSuchTool
  }
}

fn object_schema(properties: List(#(String, Json)), required: List(String)) -> Json {
  glust_json.Object([
    #("type", glust_json.String("object")),
    #("properties", glust_json.Object(properties)),
    #("required", glust_json.Array(list_strings(required))),
    #("additionalProperties", glust_json.Bool(False)),
  ])
}

fn string_schema(description: String) -> Json {
  glust_json.Object([#("type", glust_json.String("string")), #("description", glust_json.String(description))])
}

fn list_strings(items: List(String)) -> List(Json) {
  case items {
    [] -> []
    [first, ..rest] -> [glust_json.String(first), ..list_strings(rest)]
  }
}
