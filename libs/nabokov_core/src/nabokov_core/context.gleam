//// The context builder (spec §28, FR-CTX-001 to 007): a package of what an
//// AI-assisted task needs, built from a few artifacts, not the whole
//// project.
////
//// The shell finds the candidates (the artifacts asked for, what they link
//// to, what shares their tags, the project's constraints) and passes them
//// in with the links among them and their source references. This module
//// decides, with fixed rules and no clock, what goes in, in what order and
//// in which section, what is left out and why, and renders the package as
//// Markdown and JSON with the same content. The same input always gives
//// the same package (FR-CTX-006).
////
//// Size is estimated, not counted: about four characters per token
//// (`estimate`). The package, as rendered, stays within the budget; what
//// does not fit is named in "What was left out" (FR-CTX-005).

import gleam/int
import gleam/list
import gleam/option.{type Option, None, Some}
import gleam/order
import gleam/string
import nabokov_core/artifact.{type Artifact}
import nabokov_core/details
import nabokov_core/inference.{type ModelLine}
import nabokov_core/json.{type Json, JArray, JBool, JInt, JNull, JObject, JString}
import nabokov_core/kinds
import nabokov_core/link.{type Link}

pub const default_max_tokens = 4000

pub const min_max_tokens = 200

pub const max_max_tokens = 200_000

/// Why a candidate was found. A candidate found several ways keeps the
/// strongest reason.
pub type Reason {
  /// Named in the request.
  Asked
  /// Linked to an asked artifact, this many links away.
  Linked(distance: Int)
  /// Shares this tag (`facet:value`) with the request.
  Tagged(tag: String)
  /// One of the project's constraints or principles, which apply to all
  /// writing.
  ProjectRule
}

pub type Candidate {
  Candidate(artifact: Artifact, reason: Reason)
}

pub type Request {
  Request(objective: String, max_tokens: Int, include_private: Bool)
}

pub type Section {
  CanonSection
  Characters
  Fragments
  Evidence
  Constraints
  Decisions
  Questions
}

pub type Item {
  Item(artifact: Artifact, reason: Reason, section: Section)
}

pub type Omission {
  /// `title` is None for private items: the title itself may be private.
  Omission(alias: String, title: Option(String), why: String)
}

pub type Package {
  Package(
    objective: String,
    project: String,
    project_size: Int,
    considered: Int,
    max_tokens: Int,
    items: List(Item),
    relationships: List(String),
    contradictions: List(String),
    references: List(String),
    omissions: List(Omission),
    /// The author model (FR-AUT-003): confirmed items first, then held
    /// inferences that do not differ from them. Always included.
    author: List(ModelLine),
  )
}

/// About four characters per token, rounded up. Code points, as Glust
/// counts them. Real tokenizers differ; this errs on the large side for
/// English prose and is documented as an estimate.
pub fn estimate(text: String) -> Int {
  { string.length(text) + 3 } / 4
}

pub fn check_request(objective: String, max_tokens: Int) -> Result(Nil, String) {
  case string.trim(objective), max_tokens < min_max_tokens || max_tokens > max_max_tokens {
    "", _ -> Error("a context package needs an objective")
    _, True ->
      Error(
        "max tokens must be from "
        <> int.to_string(min_max_tokens)
        <> " to "
        <> int.to_string(max_max_tokens)
        <> "; got "
        <> int.to_string(max_tokens),
      )
    _, False -> Ok(Nil)
  }
}

/// Is this artifact private? Autobiographical memories are private by
/// default (FR-AUT-005); any artifact tagged `privacy:private` is too.
pub fn is_private(a: Artifact) -> Bool {
  a.kind == kinds.AutobiographicalMemory
  || list.any(a.tags, fn(t) { t.facet == "privacy" && t.value == "private" })
}

pub fn build(
  request: Request,
  project: String,
  project_size: Int,
  candidates: List(Candidate),
  links: List(Link),
  references: List(#(String, String)),
) -> Result(Package, String) {
  build_with_author(request, project, project_size, candidates, links, references, #([], []))
}

/// `build`, with the author model from `inference.author_model`: its lines
/// always go in, ahead of the budget for artifacts, and the inferences it
/// left out are named in "What was left out".
pub fn build_with_author(
  request: Request,
  project: String,
  project_size: Int,
  candidates: List(Candidate),
  links: List(Link),
  references: List(#(String, String)),
  model: #(List(ModelLine), List(#(String, String))),
) -> Result(Package, String) {
  case check_request(request.objective, request.max_tokens) {
    Error(e) -> Error(e)
    Ok(Nil) -> {
      let unique = strongest(candidates)
      let #(allowed, set_aside) = screen(unique, request.include_private)
      let ranked = list.sort(allowed, compare)
      let empty =
        Package(
          objective: string.trim(request.objective),
          project: project,
          project_size: project_size,
          considered: list.length(unique),
          max_tokens: request.max_tokens,
          items: [],
          relationships: [],
          contradictions: [],
          references: [],
          omissions: list.append(list.map(model.1, fn(d) { Omission(d.0, None, d.1) }), set_aside),
          author: model.0,
        )
      // The worst case: nothing fits and every candidate is named as left out.
      let worst = with_items(empty, [], list.append(empty.omissions, list.map(ranked, fn(c) { over_budget(c.artifact) })))
      case estimate(markdown(worst)) > request.max_tokens - lines_reserve() {
        True ->
          Error(
            "max tokens "
            <> int.to_string(request.max_tokens)
            <> " is too small: the headings and the list of what was found need about "
            <> int.to_string(estimate(markdown(worst)) + lines_reserve())
            <> " tokens",
          )
        False -> Ok(fill(empty, ranked, links, references))
      }
    }
  }
}

/// Take candidates in rank order. Each one goes in if the package still
/// fits with every candidate not yet decided counted as left out, so the
/// final package, which names fewer, fits too.
fn choose(empty: Package, ranked: List(Candidate), kept: List(Item), dropped: List(Candidate)) -> #(List(Item), List(Candidate)) {
  case ranked {
    [] -> #(list.reverse(kept), list.reverse(dropped))
    [c, ..rest] -> {
      let trial =
        with_items(
          empty,
          list.reverse([to_item(c), ..kept]),
          omissions_for(empty, list.append(list.reverse(dropped), rest)),
        )
      case estimate(markdown(trial)) <= empty.max_tokens - lines_reserve() {
        True -> choose(empty, rest, [to_item(c), ..kept], dropped)
        False -> choose(empty, rest, kept, [c, ..dropped])
      }
    }
  }
}

fn omissions_for(empty: Package, dropped: List(Candidate)) -> List(Omission) {
  list.append(empty.omissions, list.map(dropped, fn(c) { over_budget(c.artifact) }))
}

/// Add items in rank order while they fit, then the lines about them.
fn fill(
  empty: Package,
  ranked: List(Candidate),
  links: List(Link),
  references: List(#(String, String)),
) -> Package {
  let #(items, dropped) = choose(empty, ranked, [], [])
  let base = with_items(empty, items, omissions_for(empty, dropped))
  let ids = list.map(items, fn(i) { i.artifact.id })
  let alias_of = fn(id: String) {
    case list.find(items, fn(i) { i.artifact.id == id }) {
      Ok(i) -> artifact.alias(i.artifact)
      Error(Nil) -> id
    }
  }
  let between =
    list.filter(links, fn(l) { link.is_open(l) && list.contains(ids, l.from_id) && list.contains(ids, l.to_id) })
    |> list.sort(fn(a, b) { string.compare(alias_of(a.from_id) <> a.id, alias_of(b.from_id) <> b.id) })
  let line = fn(l: Link) {
    alias_of(l.from_id)
    <> " "
    <> link.type_code(l.link_type)
    <> " "
    <> alias_of(l.to_id)
    <> case l.note {
      "" -> ""
      note -> ": " <> one_line(note)
    }
  }
  let relationships = list.map(list.filter(between, fn(l) { l.link_type != link.Contradicts }), line)
  let contradictions = list.map(list.filter(between, fn(l) { l.link_type == link.Contradicts }), line)
  let refs =
    list.filter_map(items, fn(i) {
      case list.filter(references, fn(r) { r.0 == i.artifact.id }) {
        [] -> Error(Nil)
        found ->
          Ok(list.map(found, fn(r) { artifact.alias(i.artifact) <> ": " <> one_line(r.1) }))
      }
    })
    |> list.flatten
  // The lines go in while they fit; whatever does not fit is counted.
  let #(p1, n1) = add_lines(base, RelationshipLines, relationships)
  let #(p2, n2) = add_lines(p1, ContradictionLines, contradictions)
  let #(p3, n3) = add_lines(p2, ReferenceLines, refs)
  case n1 + n2 + n3 {
    0 -> p3
    n ->
      Package(
        ..p3,
        omissions: list.append(p3.omissions, [
          Omission("lines", None, int.to_string(n) <> " relationship or reference lines, over the token budget"),
        ]),
      )
  }
}

/// Room kept for the omission line that counts dropped lines.
fn lines_reserve() -> Int {
  estimate(omission_line(Omission("lines", None, "9999 relationship or reference lines, over the token budget"))) + 1
}

type Lines {
  RelationshipLines
  ContradictionLines
  ReferenceLines
}

fn get_lines(p: Package, which: Lines) -> List(String) {
  case which {
    RelationshipLines -> p.relationships
    ContradictionLines -> p.contradictions
    ReferenceLines -> p.references
  }
}

fn set_lines(p: Package, which: Lines, lines: List(String)) -> Package {
  case which {
    RelationshipLines -> Package(..p, relationships: lines)
    ContradictionLines -> Package(..p, contradictions: lines)
    ReferenceLines -> Package(..p, references: lines)
  }
}

/// Add lines in order while they fit. Room is kept for the one omission
/// line that would count the lines left out. Once one line is left out,
/// the rest are too, so the kept lines are always a prefix.
fn add_lines(p: Package, which: Lines, lines: List(String)) -> #(Package, Int) {
  let room = p.max_tokens - lines_reserve()
  list.fold(lines, #(p, 0), fn(acc, l) {
    let #(current, dropped) = acc
    let trial = set_lines(current, which, list.append(get_lines(current, which), [l]))
    case dropped == 0 && estimate(markdown(trial)) <= room {
      True -> #(trial, dropped)
      False -> #(current, dropped + 1)
    }
  })
}

fn with_items(p: Package, items: List(Item), omissions: List(Omission)) -> Package {
  Package(..p, items: items, omissions: omissions)
}

fn over_budget(a: Artifact) -> Omission {
  Omission(
    artifact.alias(a),
    Some(a.title),
    "over the token budget (about " <> int.to_string(estimate(item_block(to_item(Candidate(a, Asked))))) <> " tokens)",
  )
}

/// Keep each artifact once, with its strongest reason.
fn strongest(candidates: List(Candidate)) -> List(Candidate) {
  list.fold(candidates, [], fn(kept: List(Candidate), c: Candidate) {
    case list.find(kept, fn(k) { k.artifact.id == c.artifact.id }) {
      Error(Nil) -> [c, ..kept]
      Ok(k) ->
        case reason_rank(c.reason) < reason_rank(k.reason) {
          True -> [c, ..list.filter(kept, fn(x) { x.artifact.id != c.artifact.id })]
          False -> kept
        }
    }
  })
  |> list.sort(fn(a, b) { int.compare(a.artifact.number, b.artifact.number) })
}

/// Private items are left out unless allowed; rejected and superseded
/// material is left out unless it was asked for by name.
fn screen(candidates: List(Candidate), include_private: Bool) -> #(List(Candidate), List(Omission)) {
  list.fold(candidates, #([], []), fn(acc, c) {
    let #(keep, out) = acc
    let a = c.artifact
    case is_private(a) && !include_private, c.reason, a.canon {
      True, _, _ -> #(keep, [Omission(artifact.alias(a), None, "private (allow with include private)"), ..out])
      False, Asked, _ -> #([c, ..keep], out)
      False, _, kinds.Rejected -> #(keep, [Omission(artifact.alias(a), Some(a.title), "rejected"), ..out])
      False, _, kinds.Superseded -> #(keep, [Omission(artifact.alias(a), Some(a.title), "superseded"), ..out])
      False, _, _ -> #([c, ..keep], out)
    }
  })
  |> fn(pair) { #(list.reverse(pair.0), list.reverse(pair.1)) }
}

fn reason_rank(r: Reason) -> Int {
  case r {
    Asked -> 0
    ProjectRule -> 1
    Linked(d) -> 1 + d
    Tagged(_) -> 20
  }
}

/// Asked first, then canon, decisions and rules, then by link distance,
/// then tag matches; ties by importance, then by number.
fn compare(a: Candidate, b: Candidate) -> order.Order {
  case int.compare(tier(a), tier(b)) {
    order.Eq ->
      case int.compare(importance_rank(a.artifact), importance_rank(b.artifact)) {
        order.Eq -> int.compare(a.artifact.number, b.artifact.number)
        other -> other
      }
    other -> other
  }
}

fn tier(c: Candidate) -> Int {
  case c.reason, c.artifact.canon, c.artifact.kind {
    Asked, _, _ -> 0
    _, kinds.Approved, _ -> 1
    _, _, kinds.AuthorialDecision -> 2
    ProjectRule, _, _ -> 3
    Linked(d), _, _ -> 3 + d
    Tagged(_), _, _ -> 20
  }
}

fn importance_rank(a: Artifact) -> Int {
  case a.details.importance {
    Some(details.Essential) -> 0
    Some(details.High) -> 1
    Some(details.Medium) -> 2
    None -> 3
    Some(details.Low) -> 4
  }
}

fn to_item(c: Candidate) -> Item {
  Item(c.artifact, c.reason, section_of(c.artifact))
}

pub fn section_of(a: Artifact) -> Section {
  case a.kind, a.canon {
    kinds.CreativeConstraint, _ | kinds.MethodologicalPrinciple, _ -> Constraints
    kinds.AuthorialDecision, _ -> Decisions
    kinds.UnresolvedQuestion, _ -> Questions
    _, kinds.Approved -> CanonSection
    kinds.CharacterInsight, _ -> Characters
    kinds.ResearchNote, _ | kinds.HistoricalHypothesis, _ -> Evidence
    _, _ -> Fragments
  }
}

/// Canon or exploratory (FR-CTX-003): only approved material is canon.
pub fn standing(a: Artifact) -> String {
  case a.canon {
    kinds.Approved -> "canon"
    _ -> "exploratory"
  }
}

/// Why an item is in a package, in a few words.
pub fn reason_text(r: Reason) -> String {
  case r {
    Asked -> "asked for"
    ProjectRule -> "project rule"
    Linked(1) -> "linked"
    Linked(d) -> int.to_string(d) <> " links away"
    Tagged(t) -> "tagged " <> t
  }
}

fn one_line(text: String) -> String {
  text |> string.replace("\r\n", " ") |> string.replace("\n", " ") |> string.trim
}

// Markdown -------------------------------------------------------------------

fn sections() -> List(#(Section, String)) {
  [
    #(CanonSection, "Approved canon"),
    #(Characters, "Characters"),
    #(Fragments, "Fragments"),
    #(Evidence, "Evidence"),
    #(Constraints, "Author constraints"),
    #(Decisions, "Decisions"),
  ]
}

fn item_block(i: Item) -> String {
  let a = i.artifact
  "### "
  <> artifact.alias(a)
  <> " "
  <> one_line(a.title)
  <> " ["
  <> standing(a)
  <> "]\n\n"
  <> kinds.kind_code(a.kind)
  <> ", revision "
  <> int.to_string(a.revision)
  <> ", canon status "
  <> kinds.canon_code(a.canon)
  <> ", "
  <> reason_text(i.reason)
  <> "\n\n"
  <> string.trim(a.content)
}

fn omission_line(o: Omission) -> String {
  "- "
  <> o.alias
  <> case o.title {
    Some(t) -> " \"" <> one_line(t) <> "\""
    None -> ""
  }
  <> ": "
  <> o.why
}

fn lines_or_none(lines: List(String)) -> String {
  case lines {
    [] -> "none"
    _ -> string.join(list.map(lines, fn(l) { "- " <> l }), "\n")
  }
}

fn items_or_none(items: List(Item)) -> String {
  case items {
    [] -> "none"
    _ -> string.join(list.map(items, item_block), "\n\n")
  }
}

/// The package as Markdown. Every section is present; an empty one says
/// "none" (FR-CTX-002).
pub fn markdown(p: Package) -> String {
  let in_section = fn(s: Section) { list.filter(p.items, fn(i) { i.section == s }) }
  let part = fn(title: String, body: String) { "## " <> title <> "\n\n" <> body }
  let questions = in_section(Questions)
  let contradictions_body = case p.contradictions, questions {
    [], [] -> "none"
    ls, [] -> lines_or_none(ls)
    [], qs -> items_or_none(qs)
    ls, qs -> lines_or_none(ls) <> "\n\n" <> items_or_none(qs)
  }
  let by_section = fn(s: Section) {
    case list.find(sections(), fn(pair) { pair.0 == s }) {
      Ok(#(_, title)) -> part(title, items_or_none(in_section(s)))
      Error(Nil) -> ""
    }
  }
  string.join(
    [
      "# Context package",
      part("Objective", one_line(p.objective)),
      part(
        "Project",
        p.project
          <> ": "
          <> int.to_string(list.length(p.items))
          <> " of "
          <> int.to_string(p.project_size)
          <> " artifacts, from "
          <> int.to_string(p.considered)
          <> " considered. Budget "
          <> int.to_string(p.max_tokens)
          <> " tokens, estimated at four characters per token. Only items marked [canon] are approved; [exploratory] items are not settled.",
      ),
      by_section(CanonSection),
      by_section(Characters),
      part("Relationships", lines_or_none(p.relationships)),
      by_section(Fragments),
      by_section(Evidence),
      by_section(Constraints),
      part("Author model", case p.author {
        [] -> "none"
        lines ->
          "Confirmed items are the author's own words and win wherever an inferred item differs.\n\n"
          <> lines_or_none(list.map(lines, inference.line_text))
      }),
      by_section(Decisions),
      part("Open contradictions and questions", contradictions_body),
      part("Source references", lines_or_none(p.references)),
      part("What was left out", case p.omissions {
        [] -> "nothing"
        os -> string.join(list.map(os, omission_line), "\n")
      }),
    ],
    "\n\n",
  )
  <> "\n"
}

// JSON -----------------------------------------------------------------------

fn item_json(i: Item) -> Json {
  let a = i.artifact
  JObject([
    #("alias", JString(artifact.alias(a))),
    #("artifact_id", JString(a.id)),
    #("kind", JString(kinds.kind_code(a.kind))),
    #("title", JString(a.title)),
    #("revision", JInt(a.revision)),
    #("canon_status", JString(kinds.canon_code(a.canon))),
    #("standing", JString(standing(a))),
    #("canon", JBool(a.canon == kinds.Approved)),
    #("why", JString(reason_text(i.reason))),
    #("content", JString(string.trim(a.content))),
  ])
}

/// The same content as `markdown`, as data (FR-CTX-004).
pub fn to_json(p: Package) -> Json {
  let in_section = fn(s: Section) { JArray(list.map(list.filter(p.items, fn(i) { i.section == s }), item_json)) }
  let strings = fn(ls: List(String)) { JArray(list.map(ls, JString)) }
  JObject([
    #("objective", JString(one_line(p.objective))),
    #(
      "project",
      JObject([
        #("name", JString(p.project)),
        #("artifacts", JInt(p.project_size)),
        #("considered", JInt(p.considered)),
        #("included", JInt(list.length(p.items))),
      ]),
    ),
    #("max_tokens", JInt(p.max_tokens)),
    #("estimated_tokens", JInt(estimate(markdown(p)))),
    #("token_estimate", JString("characters of the Markdown package / 4, rounded up")),
    #("canon", in_section(CanonSection)),
    #("characters", in_section(Characters)),
    #("relationships", strings(p.relationships)),
    #("fragments", in_section(Fragments)),
    #("evidence", in_section(Evidence)),
    #("constraints", in_section(Constraints)),
    #("author_model", JArray(list.map(p.author, inference.line_to_json))),
    #("decisions", in_section(Decisions)),
    #("contradictions", strings(p.contradictions)),
    #("questions", in_section(Questions)),
    #("references", strings(p.references)),
    #(
      "omissions",
      JArray(
        list.map(p.omissions, fn(o) {
          JObject([
            #("alias", JString(o.alias)),
            #("title", case o.title {
              Some(t) -> JString(t)
              None -> JNull
            }),
            #("why", JString(o.why)),
          ])
        }),
      ),
    ),
  ])
}
