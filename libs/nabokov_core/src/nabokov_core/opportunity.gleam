//// Creative opportunities (spec §22; FR-DEL-002, FR-DEL-003): pairs of
//// artifacts that may belong together, found by fixed rules the author can
//// read, and held for the author to accept or dismiss.
////
//// Discovery looks only at what is recorded about each artifact, never at
//// its text: the entities it mentions, the sources it points to, its
//// `theme:` tags and its dates. Each shared thing is a basis with a weight:
//// a shared entity or source counts 2, a shared theme or overlapping date
//// counts 1. A pair needs 2 to become an opportunity, so one shared
//// character is enough, a theme and a date together are enough, and a
//// theme alone is not. Dates only add to a pair that already shares
//// something else, because almost everything overlaps some date.
////
//// A thing shared by more than `max_group` artifacts says little (a theme
//// on half the book), so it is left out and reported. Pairs that are
//// already linked, or that already have an opportunity in any status, are
//// skipped: a dismissed opportunity stays dismissed.
////
//// Accepting an opportunity runs nothing. It records that the author wants
//// to follow it; the suggested next step (usually a link) is theirs to take.

import gleam/dict.{type Dict}
import gleam/int
import gleam/list
import gleam/order.{Eq}
import gleam/string
import nabokov_core/dates.{type FuzzyDate}
import nabokov_core/event.{type Context, type DomainEvent}
import nabokov_core/ids
import nabokov_core/json.{type Json, JArray, JInt, JObject, JString}
import nabokov_core/kinds.{Author}
import nabokov_core/text

pub const prefix = "OPP"

/// A thing shared by more artifacts than this is too common to suggest.
pub const max_group = 25

/// At most this many new opportunities come from one discovery.
pub const max_found = 50

/// A pair needs this score.
pub const min_score = 2

pub const max_note = 1000

pub type Mechanism {
  SharedEntity
  SharedReference
  SharedTheme
  OverlappingDates
  /// A subscription (N11.6, FR-DEL-004) asked to hear about new material
  /// like this: the author's declared interest counts as evidence.
  Watched
}

pub fn mechanism_code(m: Mechanism) -> String {
  case m {
    SharedEntity -> "shared_entity"
    SharedReference -> "shared_reference"
    SharedTheme -> "shared_theme"
    OverlappingDates -> "overlapping_dates"
    Watched -> "watched"
  }
}

pub fn parse_mechanism(code: String) -> Result(Mechanism, String) {
  case code {
    "shared_entity" -> Ok(SharedEntity)
    "shared_reference" -> Ok(SharedReference)
    "shared_theme" -> Ok(SharedTheme)
    "overlapping_dates" -> Ok(OverlappingDates)
    "watched" -> Ok(Watched)
    _ -> Error("unknown discovery mechanism: " <> code)
  }
}

pub fn weight(m: Mechanism) -> Int {
  case m {
    SharedEntity | SharedReference -> 2
    SharedTheme | OverlappingDates | Watched -> 1
  }
}

pub type Status {
  Open
  Accepted
  Dismissed
}

pub fn status_code(s: Status) -> String {
  case s {
    Open -> "open"
    Accepted -> "accepted"
    Dismissed -> "dismissed"
  }
}

pub fn parse_status(code: String) -> Result(Status, String) {
  case string.lowercase(string.trim(code)) {
    "open" -> Ok(Open)
    "accepted" -> Ok(Accepted)
    "dismissed" -> Ok(Dismissed)
    _ -> Error("an opportunity is open, accepted or dismissed, not " <> code)
  }
}

/// What discovery knows about one artifact. The app builds these from the
/// store; discovery never reads text.
pub type Facts {
  Facts(
    id: String,
    alias: String,
    title: String,
    /// `theme:` tag values.
    themes: List(String),
    /// Entities it mentions: id and a label such as `Marek (ENT-000002)`.
    entities: List(#(String, String)),
    /// Sources it points to through spans: id and alias.
    sources: List(#(String, String)),
    /// Dates with their dimension: `historical` or `fictional`.
    dates: List(#(String, FuzzyDate)),
  )
}

/// One shared thing: what it is and how to show it.
pub type Basis {
  Basis(mechanism: Mechanism, key: String, label: String)
}

pub type Side {
  Side(id: String, alias: String, title: String)
}

/// A pair found by discovery, before it is recorded.
pub type Found {
  Found(first: Side, second: Side, bases: List(Basis), score: Int)
}

/// What one discovery found, and what it left out.
pub type Discovery {
  Discovery(found: List(Found), too_common: List(Basis), more: Int)
}

pub type Opportunity {
  Opportunity(
    id: String,
    project_id: String,
    number: Int,
    first: Side,
    second: Side,
    bases: List(Basis),
    score: Int,
    explanation: String,
    benefit: String,
    uncertainty: String,
    /// The catalog action it suggests, such as suggest_connection.
    next_action: String,
    /// The step itself, in words and a command.
    next_step: String,
    status: Status,
    /// The author's note when accepted, or the reason when dismissed.
    decision: String,
    decided_by: String,
    revision: Int,
    created_by: String,
    created_at: String,
    updated_at: String,
  )
}

pub fn alias(o: Opportunity) -> String {
  prefix <> "-" <> ids.format_number(o.number)
}

// Discovery -------------------------------------------------------------------

/// Find pairs worth a look. `facts` should be in artifact number order;
/// `skip` holds pair keys (see `pair_key`) that are linked or already found.
pub fn discover(facts: List(Facts), skip: List(String)) -> Discovery {
  let indexed = list.index_map(facts, fn(f, i) { #(i, f) })
  let by_index = dict.from_list(indexed)
  // Every shared-thing key, with the artifacts that have it.
  let groups =
    indexed
    |> list.flat_map(fn(item) {
      let #(i, f) = item
      list.map(keyed(f), fn(b) { #(b, i) })
    })
    |> list.fold(dict.new(), fn(d: Dict(String, #(Basis, List(Int))), entry) {
      let #(b, i) = entry
      let k = mechanism_code(b.mechanism) <> "\n" <> b.key
      case dict.get(d, k) {
        Ok(#(first, members)) ->
          case list.contains(members, i) {
            True -> d
            False -> dict.insert(d, k, #(first, [i, ..members]))
          }
        Error(_) -> dict.insert(d, k, #(b, [i]))
      }
    })
    |> dict.values
  let too_common =
    groups
    |> list.filter(fn(g) { list.length(g.1) > max_group })
    |> list.map(fn(g) { g.0 })
    |> list.sort(fn(a, b) { string.compare(a.label, b.label) })
  let pairs =
    groups
    |> list.filter(fn(g) {
      let n = list.length(g.1)
      n >= 2 && n <= max_group
    })
    |> list.fold(dict.new(), fn(d: Dict(String, #(Int, Int, List(Basis))), g) {
      let #(b, members) = g
      let sorted = list.sort(members, int.compare)
      list.fold(pairs_of(sorted), d, fn(d, pair) {
        let #(i, j) = pair
        let k = int.to_string(i) <> ":" <> int.to_string(j)
        case dict.get(d, k) {
          Ok(#(_, _, bases)) -> dict.insert(d, k, #(i, j, [b, ..bases]))
          Error(_) -> dict.insert(d, k, #(i, j, [b]))
        }
      })
    })
    |> dict.values
  let found =
    pairs
    |> list.filter_map(fn(p) {
      let #(i, j, bases) = p
      case dict.get(by_index, i), dict.get(by_index, j) {
        Ok(a), Ok(b) -> {
          let all = list.append(sort_bases(bases), overlapping_dates(a, b))
          let score = int.sum(list.map(all, fn(x) { weight(x.mechanism) }))
          case score >= min_score && !list.contains(skip, pair_key(a.id, b.id)) {
            True -> Ok(#(i, j, Found(side(a), side(b), all, score)))
            False -> Error(Nil)
          }
        }
        _, _ -> Error(Nil)
      }
    })
    |> list.sort(fn(x, y) {
      let #(xi, xj, xf) = x
      let #(yi, yj, yf) = y
      case int.compare(yf.score, xf.score) {
        Eq ->
          case int.compare(xi, yi) {
            Eq -> int.compare(xj, yj)
            other -> other
          }
        other -> other
      }
    })
    |> list.map(fn(x) { x.2 })
  Discovery(
    found: list.take(found, max_found),
    too_common: too_common,
    more: int.max(0, list.length(found) - max_found),
  )
}

/// The key of an unordered pair of artifact ids.
pub fn pair_key(a: String, b: String) -> String {
  case string.compare(a, b) {
    order.Gt -> b <> "|" <> a
    _ -> a <> "|" <> b
  }
}

fn side(f: Facts) -> Side {
  Side(id: f.id, alias: f.alias, title: f.title)
}

fn keyed(f: Facts) -> List(Basis) {
  list.flatten([
    list.map(f.entities, fn(e) { Basis(SharedEntity, e.0, e.1) }),
    list.map(f.sources, fn(s) { Basis(SharedReference, s.0, s.1) }),
    list.map(f.themes, fn(t) { Basis(SharedTheme, t, "theme:" <> t) }),
  ])
}

fn pairs_of(items: List(Int)) -> List(#(Int, Int)) {
  case items {
    [] -> []
    [first, ..rest] -> list.append(list.map(rest, fn(x) { #(first, x) }), pairs_of(rest))
  }
}

fn sort_bases(bases: List(Basis)) -> List(Basis) {
  list.sort(bases, fn(a, b) {
    case int.compare(weight(b.mechanism), weight(a.mechanism)) {
      Eq -> string.compare(a.label, b.label)
      other -> other
    }
  })
}

/// One basis per time dimension in which the two have bounded dates that
/// overlap. Open-ended dates (`<1950`) are left out: they overlap too much.
fn overlapping_dates(a: Facts, b: Facts) -> List(Basis) {
  ["historical", "fictional"]
  |> list.filter_map(fn(dimension) {
    let mine = bounded(a.dates, dimension)
    let theirs = bounded(b.dates, dimension)
    let matches =
      list.flat_map(mine, fn(x) {
        list.filter_map(theirs, fn(y) {
          case dates.overlaps(x, y) {
            True -> Ok(#(x, y))
            False -> Error(Nil)
          }
        })
      })
    case matches {
      [#(x, y), ..] ->
        Ok(Basis(
          OverlappingDates,
          dimension,
          dimension <> " dates " <> dates.to_code(x) <> " and " <> dates.to_code(y),
        ))
      [] -> Error(Nil)
    }
  })
}

fn bounded(all: List(#(String, FuzzyDate)), dimension: String) -> List(FuzzyDate) {
  list.filter_map(all, fn(d) {
    let #(low, high) = dates.bounds(d.1)
    case d.0 == dimension && low != "" && high != "" {
      True -> Ok(d.1)
      False -> Error(Nil)
    }
  })
}

/// What two artifacts share, by the same rules as `discover`, for one pair
/// (the subscription runtime compares new material with what it watches).
pub fn compare(a: Facts, b: Facts) -> List(Basis) {
  let theirs = list.map(keyed(b), fn(x) { mechanism_code(x.mechanism) <> "\n" <> x.key })
  let shared =
    keyed(a)
    |> list.filter(fn(x) { list.contains(theirs, mechanism_code(x.mechanism) <> "\n" <> x.key) })
    |> list.unique
  list.append(sort_bases(shared), overlapping_dates(a, b))
}

/// A found pair from its bases; `Error` when they score under `min_score`.
pub fn found_from(a: Facts, b: Facts, bases: List(Basis)) -> Result(Found, Nil) {
  let score = int.sum(list.map(bases, fn(x) { weight(x.mechanism) }))
  case score >= min_score {
    True -> Ok(Found(side(a), side(b), bases, score))
    False -> Error(Nil)
  }
}

// Recording and review --------------------------------------------------------

/// Record what discovery found as an open opportunity.
pub fn record(
  ctx: Context,
  project_id: String,
  number: Int,
  found: Found,
  id: String,
  event_id: String,
) -> #(Opportunity, DomainEvent) {
  let o =
    Opportunity(
      id: id,
      project_id: project_id,
      number: number,
      first: found.first,
      second: found.second,
      bases: found.bases,
      score: found.score,
      explanation: explain(found),
      benefit: benefit(found.bases),
      uncertainty: uncertainty(found.bases),
      next_action: "suggest_connection",
      next_step: "if they belong together, link them (nabokov link "
        <> found.first.alias
        <> " TYPE "
        <> found.second.alias
        <> ") or put both in a composition",
      status: Open,
      decision: "",
      decided_by: "",
      revision: 1,
      created_by: kinds.actor_code(ctx.actor),
      created_at: ctx.now,
      updated_at: ctx.now,
    )
  #(o, event.new(ctx, event_id, "OpportunityFound", project_id, id, snapshot(o)))
}

fn explain(found: Found) -> String {
  let #(watched, shared) = list.partition(found.bases, fn(b) { b.mechanism == Watched })
  let what = case shared {
    [] -> " were paired"
    _ -> " share " <> join_words(list.map(shared, describe_basis))
  }
  found.first.alias
    <> " and "
    <> found.second.alias
    <> what
    <> string.concat(list.map(watched, fn(b) { "; " <> b.label }))
}

fn describe_basis(b: Basis) -> String {
  case b.mechanism {
    SharedEntity -> "a mention of " <> b.label
    SharedReference -> "the source " <> b.label
    SharedTheme -> b.label
    OverlappingDates -> b.label <> ", which overlap"
    Watched -> b.label
  }
}

fn join_words(items: List(String)) -> String {
  case list.reverse(items) {
    [] -> ""
    [one] -> one
    [last, ..rest] -> string.join(list.reverse(rest), ", ") <> " and " <> last
  }
}

fn has(bases: List(Basis), m: Mechanism) -> Bool {
  list.any(bases, fn(b) { b.mechanism == m })
}

fn benefit(bases: List(Basis)) -> String {
  case has(bases, Watched), has(bases, SharedEntity), has(bases, SharedReference) {
    True, _, _ ->
      "new material arrived of the kind the author asked to watch for; it may support, change or contradict the earlier piece"
    False, e, r -> benefit_shared(e, r)
  }
}

fn benefit_shared(entity: Bool, reference: Bool) -> String {
  case entity, reference {
    True, _ ->
      "they may show the same person, place or thing from two sides; linking them lets a context package bring both"
    False, True ->
      "they come from the same source; linking them keeps that research together"
    False, False ->
      "they touch the same theme at the same time; one may feed the other, or both may fit one scene"
  }
}

fn uncertainty(bases: List(Basis)) -> String {
  let base =
    "found by fixed rules from mentions, sources, theme tags and dates, not from the text; the link may be a coincidence"
  case has(bases, OverlappingDates) {
    True -> base <> "; fuzzy dates can overlap without meaning the same moment"
    False -> base
  }
}

/// Only the author decides, and only an open opportunity.
fn decidable(ctx: Context, o: Opportunity) -> Result(Nil, String) {
  case ctx.actor, o.status {
    Author, Open -> Ok(Nil)
    Author, _ -> Error(alias(o) <> " is already " <> status_code(o.status))
    _, _ -> Error("only the author accepts or dismisses an opportunity")
  }
}

fn clean_note(note: String) -> Result(String, String) {
  let clean = text.squash_whitespace(note)
  case string.length(clean) > max_note {
    True -> Error("the note is longer than " <> int.to_string(max_note) <> " characters")
    False -> Ok(clean)
  }
}

/// Accept: the author wants to follow it. Nothing runs.
pub fn accept(ctx: Context, o: Opportunity, note: String, event_id: String) -> Result(#(Opportunity, DomainEvent), String) {
  use _ <- try(decidable(ctx, o))
  use clean <- try(clean_note(note))
  let next = decided(ctx, o, Accepted, clean)
  Ok(#(next, changed(ctx, event_id, "OpportunityAccepted", next)))
}

/// Dismiss, with a reason. It stays listed, and the pair is not found again.
pub fn dismiss(ctx: Context, o: Opportunity, reason: String, event_id: String) -> Result(#(Opportunity, DomainEvent), String) {
  use _ <- try(decidable(ctx, o))
  use clean <- try(clean_note(reason))
  use _ <- try(case clean {
    "" -> Error("dismissing an opportunity needs a reason")
    _ -> Ok(Nil)
  })
  let next = decided(ctx, o, Dismissed, clean)
  Ok(#(next, changed(ctx, event_id, "OpportunityDismissed", next)))
}

fn decided(ctx: Context, o: Opportunity, status: Status, note: String) -> Opportunity {
  Opportunity(
    ..o,
    status: status,
    decision: note,
    decided_by: kinds.actor_code(ctx.actor),
    revision: o.revision + 1,
    updated_at: ctx.now,
  )
}

fn changed(ctx: Context, event_id: String, event_type: String, o: Opportunity) -> DomainEvent {
  event.new(
    ctx,
    event_id,
    event_type,
    o.project_id,
    o.id,
    JObject([
      #("opportunity_id", JString(o.id)),
      #(
        "changed",
        JObject([
          #("status", JString(status_code(o.status))),
          #("decision", JString(o.decision)),
          #("decided_by", JString(o.decided_by)),
        ]),
      ),
      #("revision", JInt(o.revision)),
    ]),
  )
}

// JSON ------------------------------------------------------------------------

pub fn basis_to_json(b: Basis) -> Json {
  JObject([
    #("mechanism", JString(mechanism_code(b.mechanism))),
    #("key", JString(b.key)),
    #("label", JString(b.label)),
  ])
}

pub fn bases_to_json(bases: List(Basis)) -> Json {
  JArray(list.map(bases, basis_to_json))
}

pub fn basis_from_json(value: Json) -> Result(Basis, String) {
  case value {
    JObject(fields) ->
      case list.key_find(fields, "mechanism"), list.key_find(fields, "key"), list.key_find(fields, "label") {
        Ok(JString(m)), Ok(JString(k)), Ok(JString(l)) ->
          parse_mechanism(m) |> result_map(fn(mech) { Basis(mech, k, l) })
        _, _, _ -> Error("a basis needs mechanism, key and label")
      }
    _ -> Error("a basis is an object")
  }
}

fn side_json(s: Side) -> Json {
  JObject([#("artifact_id", JString(s.id)), #("alias", JString(s.alias)), #("title", JString(s.title))])
}

/// The whole record, as stored in its first event and shown by `--json`.
pub fn snapshot(o: Opportunity) -> Json {
  JObject([
    #("opportunity_id", JString(o.id)),
    #("number", JInt(o.number)),
    #("alias", JString(alias(o))),
    #("artifacts", JArray([side_json(o.first), side_json(o.second)])),
    #("bases", bases_to_json(o.bases)),
    #("score", JInt(o.score)),
    #("explanation", JString(o.explanation)),
    #("benefit", JString(o.benefit)),
    #("uncertainty", JString(o.uncertainty)),
    #("next_action", JString(o.next_action)),
    #("next_step", JString(o.next_step)),
    #("status", JString(status_code(o.status))),
    #("decision", JString(o.decision)),
    #("decided_by", JString(o.decided_by)),
    #("revision", JInt(o.revision)),
    #("created_by", JString(o.created_by)),
    #("created_at", JString(o.created_at)),
    #("updated_at", JString(o.updated_at)),
  ])
}

/// OPP-000001, a number or a machine id.
pub fn parse_reference(input: String) -> Result(ids.Reference, String) {
  let trimmed = string.trim(input)
  let digits = case text.split_once(trimmed, "-") {
    Ok(#(p, rest)) ->
      case string.uppercase(p) == prefix {
        True -> rest
        False -> trimmed
      }
    Error(_) -> trimmed
  }
  case text.is_digits(digits), ids.is_uuid(trimmed) {
    True, _ ->
      case int.parse(digits) {
        Ok(n) if n > 0 -> Ok(ids.ByNumber(n))
        _ -> Error("opportunity numbers start at 000001: " <> input)
      }
    False, True -> Ok(ids.ByMachineId(string.lowercase(trimmed)))
    False, False -> Error("not an opportunity reference: " <> input <> " (use OPP-000001, a number or an id)")
  }
}

fn try(r: Result(a, String), next: fn(a) -> Result(b, String)) -> Result(b, String) {
  case r {
    Ok(v) -> next(v)
    Error(e) -> Error(e)
  }
}

fn result_map(r: Result(a, String), f: fn(a) -> b) -> Result(b, String) {
  case r {
    Ok(v) -> Ok(f(v))
    Error(e) -> Error(e)
  }
}
