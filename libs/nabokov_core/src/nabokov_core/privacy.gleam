//// Private material and AI tools (spec §17.6; FR-AUT-005).
////
//// Autobiographical memories, and anything tagged `privacy:private`, are
//// private by default. An AI tool (an agent, such as an MCP client) works
//// for an outside provider, so private material is not sent to it unless
//// the author has allowed that for the project. Only the author changes
//// the setting, always with a reason, and each change is an event, so the
//// log shows when private material could leave and why.
////
//// The author's own terminal and web pages are not affected: the author
//// may always read their own material.

import gleam/int
import gleam/string
import nabokov_core/event.{type Context, type DomainEvent}
import nabokov_core/json.{JBool, JObject, JString}
import nabokov_core/kinds.{Author}
import nabokov_core/text

pub const event_type = "PrivacyPermissionChanged"

/// The longest reason, in characters.
pub const max_reason = 500

/// Allow or stop sending private material to AI tools in one project.
/// `current` is the setting now, so a change that changes nothing is
/// refused rather than logged twice.
pub fn set_agent_access(
  ctx: Context,
  project_id: String,
  current: Bool,
  allow: Bool,
  reason: String,
  event_id: String,
) -> Result(DomainEvent, String) {
  let why = text.squash_whitespace(reason)
  case ctx.actor {
    Author ->
      case why == "", string.length(why) > max_reason, current == allow {
        True, _, _ -> Error("say why, with a reason")
        _, True, _ -> Error("the reason is longer than " <> int.to_string(max_reason) <> " characters")
        _, _, True -> Error(state_words(allow) <> " already")
        False, False, False ->
          Ok(
            event.new(
              ctx,
              event_id,
              event_type,
              project_id,
              project_id,
              JObject([#("agents_may_read_private", JBool(allow)), #("reason", JString(why))]),
            ),
          )
      }
    _ -> Error("only the author can decide whether AI tools may read private material (FR-AUT-005)")
  }
}

/// The setting in words, for messages and `privacy` output.
pub fn state_words(allowed: Bool) -> String {
  case allowed {
    True -> "AI tools may read private material"
    False -> "private material is kept from AI tools"
  }
}

/// What an AI tool is told when private items were left out of an answer.
pub fn withheld_note(count: Int) -> String {
  int.to_string(count)
  <> case count {
    1 -> " private item was"
    _ -> " private items were"
  }
  <> " left out: the author has not allowed AI tools to read private material (FR-AUT-005)."
}
