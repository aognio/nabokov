//// Typed, directed links between artifacts (spec FR-LNK-001 to 006).
////
//// A link points from one artifact to another by their machine ids, never
//// by title, so renaming keeps links. Unlinking closes a link with an event;
//// the link stays in history.

import gleam/list
import gleam/option.{type Option, None, Some}
import nabokov_core/artifact.{type Artifact}
import nabokov_core/event.{type Context, type DomainEvent}
import nabokov_core/json.{JNull, JObject, JString}
import nabokov_core/kinds.{type EpistemicStatus}

pub type LinkType {
  DerivedFrom
  InspiredBy
  Expands
  Condenses
  Contradicts
  Supports
  Revises
  Supersedes
  Combines
  Splits
  References
  Foreshadows
  Explains
}

pub fn all_types() -> List(LinkType) {
  [
    DerivedFrom, InspiredBy, Expands, Condenses, Contradicts, Supports, Revises,
    Supersedes, Combines, Splits, References, Foreshadows, Explains,
  ]
}

pub fn type_code(t: LinkType) -> String {
  case t {
    DerivedFrom -> "derived_from"
    InspiredBy -> "inspired_by"
    Expands -> "expands"
    Condenses -> "condenses"
    Contradicts -> "contradicts"
    Supports -> "supports"
    Revises -> "revises"
    Supersedes -> "supersedes"
    Combines -> "combines"
    Splits -> "splits"
    References -> "references"
    Foreshadows -> "foreshadows"
    Explains -> "explains"
  }
}

pub fn parse_type(code: String) -> Result(LinkType, String) {
  case list.find(all_types(), fn(t) { type_code(t) == code }) {
    Ok(t) -> Ok(t)
    Error(_) -> Error("unknown link type: " <> code)
  }
}

pub type Link {
  Link(
    id: String,
    project_id: String,
    from_id: String,
    to_id: String,
    link_type: LinkType,
    note: String,
    epistemic: EpistemicStatus,
    created_by: String,
    created_at: String,
    closed_at: Option(String),
  )
}

pub fn is_open(l: Link) -> Bool {
  l.closed_at == None
}

/// Link `from` to `to`. `existing` holds the links already stored for
/// `from`; an open link of the same type to the same artifact is refused.
pub fn link(
  ctx: Context,
  from: Artifact,
  link_type: LinkType,
  to: Artifact,
  note: String,
  epistemic: EpistemicStatus,
  existing: List(Link),
  link_id: String,
  event_id: String,
) -> Result(#(Link, DomainEvent), String) {
  let duplicate =
    list.any(existing, fn(l) {
      is_open(l) && l.from_id == from.id && l.to_id == to.id && l.link_type == link_type
    })
  case from.id == to.id, from.project_id == to.project_id, duplicate, artifact.may_set_epistemic(ctx, epistemic) {
    True, _, _, _ -> Error("an artifact cannot link to itself")
    _, False, _, _ -> Error("both artifacts must be in the same project")
    _, _, _, Error(e) -> Error(e)
    _, _, True, _ ->
      Error(
        artifact.alias(from) <> " already " <> type_code(link_type) <> " " <> artifact.alias(to),
      )
    False, True, False, Ok(Nil) -> {
      let l =
        Link(
          id: link_id,
          project_id: from.project_id,
          from_id: from.id,
          to_id: to.id,
          link_type: link_type,
          note: note,
          epistemic: epistemic,
          created_by: kinds.actor_code(ctx.actor),
          created_at: ctx.now,
          closed_at: None,
        )
      Ok(#(l, event.new(ctx, event_id, "ArtifactLinked", from.project_id, from.id, snapshot(l))))
    }
  }
}

/// Close a link. Closing an already closed link is refused.
pub fn unlink(ctx: Context, l: Link, event_id: String) -> Result(#(Link, DomainEvent), String) {
  case l.closed_at {
    Some(_) -> Error("that link is already closed")
    None -> {
      let closed = Link(..l, closed_at: Some(ctx.now))
      let payload =
        JObject([
          #("link_id", JString(l.id)),
          #("from_id", JString(l.from_id)),
          #("to_id", JString(l.to_id)),
          #("type", JString(type_code(l.link_type))),
        ])
      Ok(#(closed, event.new(ctx, event_id, "ArtifactUnlinked", l.project_id, l.from_id, payload)))
    }
  }
}

pub fn snapshot(l: Link) -> json.Json {
  JObject([
    #("link_id", JString(l.id)),
    #("from_id", JString(l.from_id)),
    #("to_id", JString(l.to_id)),
    #("type", JString(type_code(l.link_type))),
    #("note", JString(l.note)),
    #("epistemic", JString(kinds.epistemic_code(l.epistemic))),
    #("created_by", JString(l.created_by)),
    #("created_at", JString(l.created_at)),
    #("closed_at", case l.closed_at {
      Some(at) -> JString(at)
      None -> JNull
    }),
  ])
}

/// FR-LNK-005: artifacts linked to `start`, in both directions, up to
/// `depth` steps away, each once, nearest first. Only current links count;
/// `only` keeps one link type. Returns machine ids with their distance.
pub fn related(
  start: String,
  links: List(Link),
  only: Option(LinkType),
  depth: Int,
) -> List(#(String, Int)) {
  let usable =
    list.filter(links, fn(l) {
      is_open(l)
      && case only {
        None -> True
        Some(t) -> l.link_type == t
      }
    })
  walk([start], 1, depth, usable, [start], [])
}

fn walk(
  frontier: List(String),
  level: Int,
  depth: Int,
  links: List(Link),
  seen: List(String),
  found: List(#(String, Int)),
) -> List(#(String, Int)) {
  case frontier, level > depth {
    [], _ -> list.reverse(found)
    _, True -> list.reverse(found)
    _, False -> {
      let next =
        list.fold(list.flat_map(frontier, fn(id) { neighbours(id, links) }), [], fn(acc, id) {
          case list.contains(seen, id) || list.contains(acc, id) {
            True -> acc
            False -> list.append(acc, [id])
          }
        })
      walk(
        next,
        level + 1,
        depth,
        links,
        list.append(seen, next),
        list.append(list.reverse(list.map(next, fn(id) { #(id, level) })), found),
      )
    }
  }
}

fn neighbours(id: String, links: List(Link)) -> List(String) {
  list.filter_map(links, fn(l) {
    case l.from_id == id, l.to_id == id {
      True, _ -> Ok(l.to_id)
      _, True -> Ok(l.from_id)
      _, _ -> Error(Nil)
    }
  })
}
