import glust_json
import glust_sqlite
import gleam/list
import mcp_protocol
import nabokov/mcp
import nabokov/store

/// The tools are listed as data and run by name (Glust cannot keep
/// functions in a list yet), so check that the two agree: every listed
/// tool is handled, and an unknown name is not.
pub fn every_listed_tool_is_handled_test() {
  let assert Ok(db) = store.open(":memory:")
  let session = mcp_protocol.new_session()
  let unhandled =
    list.filter(mcp.tool_names(), fn(name) {
      case mcp.call_tool(db, session, name, glust_json.Object([])) {
        mcp_protocol.NoSuchTool -> True
        _ -> False
      }
    })
  let assert [] = unhandled
  let assert mcp_protocol.NoSuchTool =
    mcp.call_tool(db, session, "no_such_tool", glust_json.Object([]))
  let _ = glust_sqlite.close(db)
  Nil
}

pub fn tools_have_the_required_names_test() {
  let assert True =
    list.all(
      ["project_list", "project_get", "project_create", "artifact_create", "artifact_get", "artifact_search"],
      fn(name) { list.contains(mcp.tool_names(), name) },
    )
}
