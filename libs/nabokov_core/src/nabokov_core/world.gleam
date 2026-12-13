//// Worlds (spec §15; FR-STM-002): where a relationship or a statement
//// holds. The real world, the novel's fictional world, what one character
//// believes, what the reader knows so far, or a named possible world.
//// Keeping them apart lets "Ilse trusts Marek" be true in Ilse's beliefs
//// and false in the fiction at the same time.

import gleam/option
import gleam/string
import nabokov_core/text

pub type World {
  RealWorld
  Fiction
  /// What one entity (a character or a person) believes; its machine id.
  BeliefOf(entity_id: String)
  ReaderKnowledge
  /// A named possible world, such as "draft-b" or "if-marek-stays".
  Possible(name: String)
}

/// Codes as stored: `real`, `fictional`, `belief:<entity id>`, `reader`,
/// `possible:<name>`.
pub fn code(world: World) -> String {
  case world {
    RealWorld -> "real"
    Fiction -> "fictional"
    BeliefOf(id) -> "belief:" <> id
    ReaderKnowledge -> "reader"
    Possible(name) -> "possible:" <> name
  }
}

/// What the author types. A belief world names its holder by any entity
/// reference (`belief:CHR-000042`); the caller resolves it to a machine id.
pub type Spoken {
  Plain(World)
  BeliefOfReference(String)
}

pub fn parse(input: String) -> Result(Spoken, String) {
  case string.lowercase(string.trim(input)) {
    "real" -> Ok(Plain(RealWorld))
    "fictional" | "fiction" -> Ok(Plain(Fiction))
    "reader" -> Ok(Plain(ReaderKnowledge))
    "belief:" <> _ ->
      case text.split_once(string.trim(input), ":") {
        Ok(#(_, holder)) ->
          case string.trim(holder) {
            "" -> Error("belief: needs whose belief it is, such as belief:CHR-000042")
            holder -> Ok(BeliefOfReference(holder))
          }
        Error(Nil) -> Error("not a world: " <> input)
      }
    "possible:" <> name ->
      case possible_name(name) {
        Ok(name) -> Ok(Plain(Possible(name)))
        Error(why) -> Error(why)
      }
    _ ->
      Error(
        "not a world: "
        <> input
        <> " (use real, fictional, reader, belief:ENTITY or possible:NAME)",
      )
  }
}

/// A stored code back to a world.
pub fn from_code(stored: String) -> Result(World, String) {
  case stored {
    "real" -> Ok(RealWorld)
    "fictional" -> Ok(Fiction)
    "reader" -> Ok(ReaderKnowledge)
    "belief:" <> id if id != "" -> Ok(BeliefOf(id))
    "possible:" <> name if name != "" -> Ok(Possible(name))
    _ -> Error("not a stored world: " <> stored)
  }
}

/// Possible-world names are lowercase words joined by hyphens.
fn possible_name(name: String) -> Result(String, String) {
  let folded = string.replace(text.squash_whitespace(name), " ", "-")
  let ok =
    folded != ""
    && string.length(folded) <= 60
    && !string.contains(folded, ":")
    && !string.contains(folded, "/")
  case ok {
    True -> Ok(folded)
    False -> Error("a possible world needs a short name, such as possible:draft-b")
  }
}

/// A possible world is an experiment (spec §15.6): an alternative ending,
/// another decision, a different meeting. It never counts as canon.
pub fn is_possible(w: World) -> Bool {
  case w {
    Possible(_) -> True
    _ -> False
  }
}

/// Which worlds a view shows (FR-STM-003). Canon views and default
/// context packages use `CanonWorlds`: every world but the possible ones.
/// Asking for one world by name shows it, possible or not.
pub type Scope {
  CanonWorlds
  AllWorlds
  OnlyWorld(World)
}

pub fn in_scope(w: World, scope: Scope) -> Bool {
  case scope {
    CanonWorlds -> !is_possible(w)
    AllWorlds -> True
    OnlyWorld(wanted) -> w == wanted
  }
}

/// The scope a view asks for: a world by name, or none. With no world,
/// possible worlds are shown only when the caller asks for them.
pub fn scope(wanted: option.Option(World), with_possible: Bool) -> Scope {
  case wanted, with_possible {
    option.Some(w), _ -> OnlyWorld(w)
    option.None, True -> AllWorlds
    option.None, False -> CanonWorlds
  }
}
