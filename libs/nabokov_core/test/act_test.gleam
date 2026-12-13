import gleam/list
import gleam/string
import nabokov_core/act
import nabokov_core/json

// FR-ACT-001: the catalog of spec §18.2, in its order, every field filled.
pub fn catalog_matches_the_spec_test() {
  let ids = list.map(act.catalog(), fn(a) { a.id })
  let assert [
    "capture", "classify", "annotate", "extract", "summarize", "condense",
    "expand", "split", "merge", "link", "unlink", "compare", "research",
    "verify", "contradict", "reclassify", "generate_variant",
    "detect_inconsistency", "propose_composition", "build_context",
    "suggest_connection", "request_approval", "promote_to_canon",
  ] = ids
  let assert True = list.length(list.unique(ids)) == 23
  list.each(act.catalog(), fn(a) {
    let assert False = a.name == ""
    let assert False = a.description == ""
    let assert False = a.validation == ""
    let assert False = a.effects == []
    let assert False = a.preconditions == []
    let assert False = a.capabilities == []
    let assert True = list.contains(a.capabilities, act.ReadRepository)
    Nil
  })
}

// What needs a model or the web is never shown as available today, and
// what is available names how it runs.
pub fn availability_is_honest_test() {
  list.each(act.catalog(), fn(a) {
    let needs_model = list.contains(a.capabilities, act.CallModel) || list.contains(a.capabilities, act.ReadWeb)
    case a.availability {
      act.Available(through) -> {
        let assert False = needs_model
        let assert False = through == []
        Nil
      }
      act.Partial(through, missing) -> {
        let assert False = through == [] || missing == ""
        Nil
      }
      act.NotBuilt(planned) -> {
        let assert False = planned == ""
        Nil
      }
    }
  })
  let assert act.Partial(_, _) = { let assert Ok(a) = act.find("summarize") a.availability }
  let assert act.NotBuilt(_) = { let assert Ok(a) = act.find("condense") a.availability }
}

// FR-ACT-007, FR-CAN-002: an agent never promotes to canon; reads change
// nothing, and what spends the author's money needs approval.
pub fn authorization_rules_test() {
  let assert Ok(promote) = act.find("promote_to_canon")
  let assert act.AuthorOnly = promote.authorization
  let assert False = act.agent_may_run(promote)
  list.each(act.catalog(), fn(a) {
    case list.contains(a.capabilities, act.WriteRepository) {
      False -> {
        let assert True = a.reversibility == act.NothingToUndo || a.authorization != act.AnyActor
        Nil
      }
      True -> Nil
    }
    case a.cost != act.Local {
      True -> {
        let assert False = act.agent_may_run(a)
        Nil
      }
      False -> Nil
    }
  })
}

pub fn find_by_name_test() {
  let assert Ok(a) = act.find("Build-Context")
  let assert "build_context" = a.id
  let assert Ok(_) = act.find("generate variant")
  let assert Error(message) = act.find("teleport")
  let assert True = string.starts_with(message, "no action is called teleport; the catalog has: capture, ")
}

// The input schema is JTD: required fields under properties, the rest under
// optionalProperties.
pub fn input_schema_is_jtd_test() {
  let assert Ok(a) = act.find("build_context")
  let text = json.to_string(act.input_schema(a))
  let assert True = string.starts_with(text, "{\"properties\":{\"objective\":{\"type\":\"string\",\"metadata\":")
  let assert True = string.contains(text, "\"optionalProperties\":{\"from\":{\"elements\":{\"type\":\"string\"}")
  let assert True = string.contains(text, "\"max_tokens\":{\"type\":\"uint32\"")
  let assert True = string.contains(text, "\"include_private\":{\"type\":\"boolean\"")
  let assert Ok(c) = act.find("compare")
  let assert False = string.contains(json.to_string(act.input_schema(act.Action(..c, input: []))), "optional")
}
