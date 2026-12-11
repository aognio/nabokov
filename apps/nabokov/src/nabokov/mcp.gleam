//// `nabokov mcp`: the MCP server over stdio. It reads one JSON-RPC message
//// per line from standard input and writes each reply as one line on
//// standard output; logs go to standard error, as the transport requires.
//// The protocol itself lives in the library `mcp_protocol`; this module
//// holds Nabokov's tools and the read loop. Every tool goes through
//// `nabokov/service`, the same operations the command line uses
//// (FR-MCP-006), and acts as the agent named by the client (FR-MCP-008).
////
//// Glust cannot keep functions in a list yet, so the tools are described as
//// data in `server` and run by name in `call_tool`. A test checks that the
//// two lists agree.

import gleam/int
import gleam/io
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/result
import gleam/string
import glust_fs/process
import glust_json.{type Json}
import glust_sqlite.{type Connection}
import mcp_protocol.{type Server, type Session, type ToolOutcome, Server, ToolSpec}
import nabokov/json_bridge
import nabokov/service.{type Failure, Refused, Storage, Usage}
import nabokov/store.{type Project}
import nabokov_core/artifact.{type Artifact, NewArtifact}
import nabokov_core/details
import nabokov_core/filter.{Filter}
import nabokov_core/kinds

const instructions = "Nabokov keeps the fragments of a novel (artifacts: ideas, scenes, notes, research) inside projects, with tags, dates and a full history. Every change you make is recorded under your client name as an agent. Find a project with project_list, then use artifact_search to find material before creating new artifacts, so you do not add the same idea twice. Refer to an artifact by its alias, such as IDE-000001 (the letters come from its kind) or by its number."

pub fn server(version: String) -> Server {
  Server(name: "nabokov", version: version, instructions: instructions, tools: tools())
}

fn tools() -> List(mcp_protocol.ToolSpec) {
  [
    ToolSpec(
      name: "project_list",
      description: "List every project in this database: name, id and when it was created.",
      input_schema: object_schema([], []),
    ),
    ToolSpec(
      name: "project_get",
      description: "Get one project by name, with how many artifacts it holds.",
      input_schema: object_schema([#("project", string_schema("The project's name."))], ["project"]),
    ),
    ToolSpec(
      name: "project_create",
      description: "Create a new, empty project. The name must be new.",
      input_schema: object_schema([#("name", string_schema("A name for the project."))], ["name"]),
    ),
    ToolSpec(
      name: "artifact_create",
      description: "Save a new artifact (a fragment of the novel or a note about it) in a project. Returns its alias, such as IDE-000007. Saving the same text twice is allowed; the result then names the artifacts that already hold it.",
      input_schema: object_schema(
        [
          #("project", string_schema("The project's name.")),
          #("kind", enum_schema("What sort of artifact this is.", list.map(kinds.all_kinds(), kinds.kind_code))),
          #("title", string_schema("A short title.")),
          #("content", string_schema("The text itself.")),
          #(
            "epistemic",
            enum_schema("How sure the author is of it. Default: unverified.", [
              "unverified", "hypothetical", "supported", "contested", "contradicted", "author_confirmed",
              "fictionally_established",
            ]),
          ),
          #("tags", tags_schema()),
        ],
        ["project", "kind", "title", "content"],
      ),
    ),
    ToolSpec(
      name: "artifact_get",
      description: "Get one artifact with its full text, tags, dates and details.",
      input_schema: object_schema(
        [
          #("project", string_schema("The project's name.")),
          #("reference", string_schema("The artifact's alias (IDE-000001), number (1) or id.")),
        ],
        ["project", "reference"],
      ),
    ),
    ToolSpec(
      name: "artifact_search",
      description: "Find artifacts in a project. With `query`, a full-text search over titles and text, each hit with a snippet; without it, every artifact. `kind` and `tags` narrow either one.",
      input_schema: object_schema(
        [
          #("project", string_schema("The project's name.")),
          #("query", string_schema("Words to search for. Leave out to list everything.")),
          #("kind", enum_schema("Only artifacts of this kind.", list.map(kinds.all_kinds(), kinds.kind_code))),
          #("tags", tags_schema()),
        ],
        ["project"],
      ),
    ),
  ]
}

/// The names of the tools `server` lists, for the test that every one of
/// them is handled.
pub fn tool_names() -> List(String) {
  list.map(tools(), fn(tool) { tool.name })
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

/// Run one tool by name.
pub fn call_tool(db: Connection, session: Session, name: String, arguments: Json) -> ToolOutcome {
  case name {
    "project_list" -> project_list(db)
    "project_get" -> with_project(db, arguments, fn(project) { project_get(db, project) })
    "project_create" -> project_create(db, arguments)
    "artifact_create" ->
      with_project(db, arguments, fn(project) { artifact_create(db, session, project, arguments) })
    "artifact_get" -> with_project(db, arguments, fn(project) { artifact_get(db, project, arguments) })
    "artifact_search" ->
      with_project(db, arguments, fn(project) { artifact_search(db, project, arguments) })
    _ -> mcp_protocol.NoSuchTool
  }
}

// Tools ----------------------------------------------------------------------

fn project_list(db: Connection) -> ToolOutcome {
  use projects <- done(service.list_projects(db))
  let text = case projects {
    [] -> "no projects yet; create one with project_create"
    _ -> string.join(list.map(projects, fn(p) { p.name }), "\n")
  }
  structured(text, glust_json.Object([#("projects", glust_json.Array(list.map(projects, project_json)))]))
}

fn project_get(db: Connection, project: Project) -> ToolOutcome {
  use found <- done(service.list_artifacts(db, project, filter.everything()))
  let count = list.length(found)
  structured(
    project.name <> ": " <> int.to_string(count) <> " artifacts",
    case project_json(project) {
      glust_json.Object(fields) -> glust_json.Object(list.append(fields, [#("artifacts", glust_json.Int(count))]))
      other -> other
    },
  )
}

fn project_create(db: Connection, arguments: Json) -> ToolOutcome {
  use name <- argument(required_string(arguments, "name"))
  use project <- done(service.create_project(db, name))
  structured("created project " <> project.name, project_json(project))
}

fn artifact_create(db: Connection, session: Session, project: Project, arguments: Json) -> ToolOutcome {
  use input <- argument(new_artifact(arguments))
  use #(saved, same) <- done(service.capture(db, project, input, service.context(actor(session))))
  let note = case same {
    [] -> ""
    _ -> "\nthe same text is already in " <> string.join(same, ", ")
  }
  structured(
    "saved " <> artifact.alias(saved) <> "  " <> saved.title <> note,
    case artifact_json(saved) {
      glust_json.Object(fields) ->
        glust_json.Object(
          list.append(fields, [#("same_text_in", glust_json.Array(list.map(same, glust_json.String)))]),
        )
      other -> other
    },
  )
}

fn artifact_get(db: Connection, project: Project, arguments: Json) -> ToolOutcome {
  use reference <- argument(required_string(arguments, "reference"))
  use found <- done(service.find(db, project, reference))
  structured(artifact.alias(found) <> "  " <> found.title <> "\n\n" <> found.content, artifact_json(found))
}

fn artifact_search(db: Connection, project: Project, arguments: Json) -> ToolOutcome {
  use wanted <- argument(search_filter(arguments))
  use query <- argument(optional_string(arguments, "query"))
  case query {
    None -> {
      use found <- done(service.list_artifacts(db, project, wanted))
      structured(
        list_text(list.map(found, line)),
        glust_json.Object([#("artifacts", glust_json.Array(list.map(found, artifact_json)))]),
      )
    }
    Some(words) -> {
      use hits <- done(service.search(db, project, words, wanted))
      structured(
        list_text(list.map(hits, fn(hit) { line(hit.artifact) <> "\n    " <> hit.snippet })),
        glust_json.Object([
          #(
            "artifacts",
            glust_json.Array(
              list.map(hits, fn(hit) {
                case artifact_json(hit.artifact) {
                  glust_json.Object(fields) ->
                    glust_json.Object(list.append(fields, [#("snippet", glust_json.String(hit.snippet))]))
                  other -> other
                }
              }),
            ),
          ),
        ]),
      )
    }
  }
}

// Arguments ------------------------------------------------------------------

fn new_artifact(arguments: Json) -> Result(artifact.NewArtifact, String) {
  use kind_code <- result.try(required_string(arguments, "kind"))
  use kind <- result.try(kinds.parse_kind(kind_code))
  use title <- result.try(required_string(arguments, "title"))
  use content <- result.try(required_string(arguments, "content"))
  use epistemic_code <- result.try(optional_string(arguments, "epistemic"))
  use epistemic <- result.try(kinds.parse_epistemic(option.unwrap(epistemic_code, "unverified")))
  use tags <- result.try(tags(arguments))
  Ok(NewArtifact(kind, title, content, epistemic, kinds.NotApplicable, tags, [], details.none()))
}

fn search_filter(arguments: Json) -> Result(filter.Filter, String) {
  use kind_code <- result.try(optional_string(arguments, "kind"))
  use kind <- result.try(case kind_code {
    None -> Ok(None)
    Some(code) -> result.map(kinds.parse_kind(code), Some)
  })
  use tags <- result.try(tags(arguments))
  Ok(Filter(..filter.everything(), kind: kind, tags: tags))
}

fn tags(arguments: Json) -> Result(List(artifact.Tag), String) {
  case glust_json.field(arguments, "tags") {
    Error(Nil) -> Ok([])
    Ok(glust_json.Null) -> Ok([])
    Ok(glust_json.Array(items)) ->
      list.try_map(items, fn(item) {
        case item {
          glust_json.String(code) -> artifact.parse_tag(code)
          _ -> Error("each tag must be a string such as \"theme:memory\"")
        }
      })
    Ok(_) -> Error("tags must be a list of strings")
  }
}

fn required_string(arguments: Json, name: String) -> Result(String, String) {
  case glust_json.field(arguments, name) {
    Ok(glust_json.String(value)) -> Ok(value)
    Ok(_) -> Error(name <> " must be a string")
    Error(Nil) -> Error(name <> " is required")
  }
}

fn optional_string(arguments: Json, name: String) -> Result(Option(String), String) {
  case glust_json.field(arguments, name) {
    Ok(glust_json.String(value)) -> Ok(Some(value))
    Ok(glust_json.Null) -> Ok(None)
    Ok(_) -> Error(name <> " must be a string")
    Error(Nil) -> Ok(None)
  }
}

/// MCP clients name themselves in `initialize`; each change they make is
/// recorded as that agent (FR-MCP-008).
fn actor(session: Session) -> kinds.Actor {
  kinds.Agent(option.unwrap(session.client_name, "mcp-client"))
}

// Results --------------------------------------------------------------------

fn with_project(db: Connection, arguments: Json, body: fn(Project) -> ToolOutcome) -> ToolOutcome {
  use name <- argument(required_string(arguments, "project"))
  use project <- done(service.find_project(db, name))
  body(project)
}

/// Bad arguments are a protocol error the client sees as such (-32602).
fn argument(parsed: Result(a, String), body: fn(a) -> ToolOutcome) -> ToolOutcome {
  case parsed {
    Ok(value) -> body(value)
    Error(message) -> mcp_protocol.BadArguments(message)
  }
}

/// A refusal or a storage failure is a tool result with `isError`, so the
/// model reads the message and can try again; a usage failure is a bad
/// argument.
fn done(outcome: Result(a, Failure), body: fn(a) -> ToolOutcome) -> ToolOutcome {
  case outcome {
    Ok(value) -> body(value)
    Error(Usage(message)) -> mcp_protocol.BadArguments(message)
    Error(Refused(message)) -> mcp_protocol.ToolFailed(message)
    Error(Storage(message)) -> mcp_protocol.ToolFailed("storage: " <> message)
  }
}

fn structured(text: String, value: Json) -> ToolOutcome {
  mcp_protocol.ToolText(text, Some(value))
}

fn project_json(p: Project) -> Json {
  glust_json.Object([
    #("id", glust_json.String(p.id)),
    #("name", glust_json.String(p.name)),
    #("created_at", glust_json.String(p.created_at)),
  ])
}

fn artifact_json(a: Artifact) -> Json {
  json_bridge.to_glue(artifact.snapshot(a))
}

fn line(a: Artifact) -> String {
  artifact.alias(a) <> "  " <> a.title <> "  [" <> kinds.kind_code(a.kind) <> "]"
}

fn list_text(lines: List(String)) -> String {
  case lines {
    [] -> "no artifacts"
    _ -> string.join(lines, "\n")
  }
}

// Schemas --------------------------------------------------------------------

fn object_schema(properties: List(#(String, Json)), required: List(String)) -> Json {
  glust_json.Object([
    #("type", glust_json.String("object")),
    #("properties", glust_json.Object(properties)),
    #("required", glust_json.Array(list.map(required, glust_json.String))),
    #("additionalProperties", glust_json.Bool(False)),
  ])
}

fn string_schema(description: String) -> Json {
  glust_json.Object([#("type", glust_json.String("string")), #("description", glust_json.String(description))])
}

fn enum_schema(description: String, values: List(String)) -> Json {
  glust_json.Object([
    #("type", glust_json.String("string")),
    #("description", glust_json.String(description)),
    #("enum", glust_json.Array(list.map(values, glust_json.String))),
  ])
}

fn tags_schema() -> Json {
  glust_json.Object([
    #("type", glust_json.String("array")),
    #("description", glust_json.String("Tags as dimension:value, such as theme:memory or character:vera.")),
    #("items", glust_json.Object([#("type", glust_json.String("string"))])),
  ])
}
