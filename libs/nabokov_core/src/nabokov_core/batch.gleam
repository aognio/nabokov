//// Many contributions saved as one step (FR-MCP-003): an agent reads a
//// conversation and hands over several ideas, notes and scenes at once,
//// with the links it proposes between them. Either every item is valid and
//// all are saved, or nothing is, and the error names the bad item.
////
//// This module is pure. The caller supplies the ids, hashes and the first
//// free number, resolves links to artifacts that already exist, and saves
//// the plan in one transaction.

import gleam/int
import gleam/list
import nabokov_core/artifact.{type Artifact, type NewArtifact}
import nabokov_core/event.{type Context, type DomainEvent}
import nabokov_core/kinds.{type EpistemicStatus}
import nabokov_core/link.{type Link, type LinkType}

/// The most items one batch may hold.
pub const limit = 50

/// Where a proposed link points: another item of the same batch (counted
/// from 1) or an artifact that is already saved.
pub type Target {
  InBatch(Int)
  Existing(Artifact)
}

pub type ProposedLink {
  ProposedLink(
    link_type: LinkType,
    target: Target,
    note: String,
    epistemic: EpistemicStatus,
    link_id: String,
    event_id: String,
  )
}

pub type Contribution {
  Contribution(
    input: NewArtifact,
    links: List(ProposedLink),
    artifact_id: String,
    content_hash: String,
    event_id: String,
  )
}

pub type Plan {
  Plan(artifacts: List(#(Artifact, DomainEvent)), links: List(#(Link, DomainEvent)))
}

/// Check every item and build what to save. Item `i` (from 1) gets number
/// `first_number + i - 1`. Links are made after all artifacts, in item
/// order, so an item may link to a later one.
pub fn plan(
  ctx: Context,
  project_id: String,
  first_number: Int,
  items: List(Contribution),
) -> Result(Plan, String) {
  let count = list.length(items)
  case count {
    0 -> Error("the batch is empty")
    _ if count > limit ->
      Error("a batch holds at most " <> int.to_string(limit) <> " items; this one has " <> int.to_string(count))
    _ ->
      case capture_all(ctx, project_id, first_number, items, 1, []) {
        Error(message) -> Error(message)
        Ok(captured) -> {
          let made = list.map(captured, fn(pair) { pair.0 })
          case link_all(ctx, items, made, 1, []) {
            Error(message) -> Error(message)
            Ok(links) -> Ok(Plan(captured, links))
          }
        }
      }
  }
}

fn capture_all(
  ctx: Context,
  project_id: String,
  first_number: Int,
  items: List(Contribution),
  index: Int,
  done: List(#(Artifact, DomainEvent)),
) -> Result(List(#(Artifact, DomainEvent)), String) {
  case items {
    [] -> Ok(list.reverse(done))
    [item, ..rest] ->
      case
        artifact.capture(
          ctx,
          project_id,
          first_number + index - 1,
          item.input,
          item.artifact_id,
          item.content_hash,
          item.event_id,
        )
      {
        Error(message) -> Error(item_error(index, message))
        Ok(pair) -> capture_all(ctx, project_id, first_number, rest, index + 1, [pair, ..done])
      }
  }
}

fn link_all(
  ctx: Context,
  items: List(Contribution),
  made: List(Artifact),
  index: Int,
  done: List(#(Link, DomainEvent)),
) -> Result(List(#(Link, DomainEvent)), String) {
  case items {
    [] -> Ok(list.reverse(done))
    [item, ..rest] ->
      case nth(made, index) {
        Error(Nil) -> Error(item_error(index, "missing from the batch"))
        Ok(from) ->
          case link_one(ctx, from, item.links, made, index, done) {
            Error(message) -> Error(message)
            Ok(more) -> link_all(ctx, rest, made, index + 1, more)
          }
      }
  }
}

fn link_one(
  ctx: Context,
  from: Artifact,
  proposed: List(ProposedLink),
  made: List(Artifact),
  index: Int,
  done: List(#(Link, DomainEvent)),
) -> Result(List(#(Link, DomainEvent)), String) {
  case proposed {
    [] -> Ok(done)
    [p, ..rest] -> {
      let target = case p.target {
        Existing(a) -> Ok(a)
        InBatch(k) ->
          case nth(made, k) {
            Ok(a) -> Ok(a)
            Error(Nil) ->
              Error(
                "a link points to item "
                <> int.to_string(k)
                <> ", but the batch has "
                <> case list.length(made) {
                  1 -> "1 item"
                  n -> int.to_string(n) <> " items"
                },
              )
          }
      }
      case target {
        Error(message) -> Error(item_error(index, message))
        Ok(to) ->
          case
            link.link(
              ctx,
              from,
              p.link_type,
              to,
              p.note,
              p.epistemic,
              list.map(done, fn(pair) { pair.0 }),
              p.link_id,
              p.event_id,
            )
          {
            Error(message) -> Error(item_error(index, message))
            Ok(pair) -> link_one(ctx, from, rest, made, index, [pair, ..done])
          }
      }
    }
  }
}

fn nth(xs: List(a), index: Int) -> Result(a, Nil) {
  case index >= 1 {
    False -> Error(Nil)
    True -> list.first(list.drop(xs, index - 1))
  }
}

fn item_error(index: Int, message: String) -> String {
  "item " <> int.to_string(index) <> ": " <> message
}
