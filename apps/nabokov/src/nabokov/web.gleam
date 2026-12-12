//// `nabokov serve`: read-only web pages for projects and artifacts (N7.1).
////
//// The shape follows the rest of the app: `route` and the `*_page`
//// functions are pure (a request in, HTML out), and `handle` is the thin
//// part that reads the database. The connection is opened read-only by the
//// caller, so a page can never change the repository. Every piece of
//// author text goes through `url.escape_html` before it reaches a page.
import gleam/int
import gleam/list
import gleam/order
import gleam/result
import gleam/option.{Some}
import gleam/string
import glust_http.{type Request, type Response}
import glust_http/url
import glust_sqlite.{type Connection}
import nabokov/service.{type Failure, Refused, Storage, Usage}
import nabokov/store.{type Project}
import nabokov_core/artifact.{type Artifact}
import nabokov_core/filter
import nabokov_core/ids
import nabokov_core/kinds
import nabokov_core/link.{type Link}
import nabokov_core/source.{type Source}
import nabokov_core/span.{type Span}
import nabokov_core/composition.{type Composition}
import nabokov_core/context
import nabokov_core/dates

/// The pages the server knows.
pub type Route {
  Home
  ProjectPage(project: String)
  ArtifactPage(project: String, reference: String)
  SourcesPage(project: String)
  SourcePage(project: String, reference: String)
  CompositionsPage(project: String)
  ContextPage(project: String)
  CompositionPage(project: String, reference: String)
  NotFound
  MethodNotAllowed
  BadPath
}

/// Which page a request asks for. Only GET is answered.
pub fn route(method: String, path: String) -> Route {
  case method == "GET" {
    False -> MethodNotAllowed
    True ->
      case url.path_segments(path) {
        Error(Nil) -> BadPath
        Ok([]) -> Home
        Ok(["projects", name]) -> ProjectPage(name)
        Ok(["projects", name, "artifacts", reference]) -> ArtifactPage(name, reference)
        Ok(["projects", name, "sources"]) -> SourcesPage(name)
        Ok(["projects", name, "sources", reference]) -> SourcePage(name, reference)
        Ok(["projects", name, "compositions"]) -> CompositionsPage(name)
        Ok(["projects", name, "context"]) -> ContextPage(name)
        Ok(["projects", name, "compositions", reference]) -> CompositionPage(name, reference)
        Ok(_) -> NotFound
      }
  }
}

/// What a project page shows: every artifact, those of one kind, or the
/// hits of a search.
/// The choices on a project page, as the query gives them. "" means not
/// chosen.
pub type Browse {
  Browse(words: String, kind: String, tag: String, canon: String, sort: String, view: String)
}

/// What a project page shows: artifacts (all, or those the filters let
/// through, out of `total`), or the hits of a search.
pub type Listing {
  Shown(artifacts: List(Artifact), total: Int)
  Hits(hits: List(store.Hit), more: Bool)
}

const search_limit = 50

/// What an artifact page shows besides the artifact itself.
pub type Detail {
  Detail(
    /// Each open link as its type (with " (from)" when it points here) and
    /// the artifact at the other end.
    links: List(#(String, Artifact)),
    /// Where it came from: the parts of sources it was taken from.
    spans: List(Span),
    /// Compositions that hold it: alias, title, item position.
    compositions: List(#(String, String, Int)),
    /// Every revision, oldest first.
    revisions: List(store.Revision),
    /// The revision being shown, when it is not the current one.
    showing: option.Option(store.Revision),
  )
}

/// Answer one request from the database.
pub fn handle(db: Connection, request: Request) -> Response {
  case route(request.method, request.path) {
    MethodNotAllowed ->
      glust_http.Response(..error_page(405, "Only GET is answered: these pages are read-only."), headers: [
        #("allow", "GET"),
        #("content-type", "text/html; charset=utf-8"),
      ])
    BadPath -> error_page(400, "The address has a broken %-escape.")
    NotFound -> error_page(404, "There is no page at this address.")
    Home ->
      case service.list_projects(db) {
        Ok(projects) ->
          glust_http.html(
            200,
            home_page(
              list.map(projects, fn(p) {
                case store.count_artifacts(db, p.id) {
                  Ok(n) -> #(p, n)
                  Error(_) -> #(p, -1)
                }
              }),
            ),
          )
        Error(failure) -> failure_page(failure)
      }
    ProjectPage(name) ->
      case service.find_project(db, name), url.parse_query(request.query) {
        Error(failure), _ -> failure_page(failure)
        _, Error(Nil) -> error_page(400, "The query has a broken %-escape.")
        Ok(project), Ok(query) ->
          case listing(db, project, browse_of(query)) {
            Ok(#(choices, shown)) -> glust_http.html(200, project_page(project, choices, shown))
            Error(failure) -> failure_page(failure)
          }
      }
    SourcesPage(name) ->
      case service.find_project(db, name) {
        Error(failure) -> failure_page(failure)
        Ok(project) ->
          case store.list_sources(db, project.id) {
            Ok(found) -> glust_http.html(200, sources_page(project, found))
            Error(message) -> failure_page(Storage(message))
          }
      }
    SourcePage(name, reference) ->
      case service.find_project(db, name) {
        Error(failure) -> failure_page(failure)
        Ok(project) ->
          case service.find_source(db, project, reference) {
            Error(failure) -> failure_page(failure)
            Ok(found) -> {
              let messages = case store.conversation_of(db, found.id) {
                Ok(#(_, _, _, messages)) -> option.Some(messages)
                Error(_) -> option.None
              }
              glust_http.html(200, source_page(project, found, messages))
            }
          }
      }
    CompositionsPage(name) ->
      case service.find_project(db, name) {
        Error(failure) -> failure_page(failure)
        Ok(project) ->
          case service.list_compositions(db, project) {
            Ok(found) -> glust_http.html(200, compositions_page(project, found))
            Error(failure) -> failure_page(failure)
          }
      }
    ContextPage(name) ->
      case service.find_project(db, name), url.parse_query(request.query) {
        Error(failure), _ -> failure_page(failure)
        _, Error(Nil) -> error_page(400, "The query has a broken %-escape.")
        Ok(project), Ok(query) -> {
          let ask = context_ask_of(query)
          case ask.objective {
            "" -> glust_http.html(200, context_page(project, ask, option.None))
            _ ->
              case service.build_context(db, project, ask) {
                Ok(package) -> glust_http.html(200, context_page(project, ask, Some(package)))
                Error(failure) -> failure_page(failure)
              }
          }
        }
      }
    CompositionPage(name, reference) ->
      case service.find_project(db, name) {
        Error(failure) -> failure_page(failure)
        Ok(project) ->
          case service.find_composition(db, project, reference) {
            Error(failure) -> failure_page(failure)
            Ok(c) ->
              case service.view_composition(db, project, c) {
                Ok(views) -> glust_http.html(200, composition_page(project, c, views))
                Error(failure) -> failure_page(failure)
              }
          }
      }
    ArtifactPage(name, reference) ->
      case service.find_project(db, name), url.parse_query(request.query) {
        Error(failure), _ -> failure_page(failure)
        _, Error(Nil) -> error_page(400, "The query has a broken %-escape.")
        Ok(project), Ok(query) ->
          case service.find(db, project, reference) {
            Error(failure) -> failure_page(failure)
            Ok(found) ->
              case detail(db, project, found, first(query, "revision")) {
                Ok(more) -> glust_http.html(200, artifact_page(project, found, more))
                Error(failure) -> failure_page(failure)
              }
          }
      }
  }
}

/// The page's choices from the query. Unknown keys are ignored.
pub fn browse_of(query: List(#(String, String))) -> Browse {
  let get = fn(key) {
    case first(query, key) {
      Ok(value) -> string.trim(value)
      Error(Nil) -> ""
    }
  }
  Browse(get("q"), get("kind"), get("tag"), get("canon"), get("sort"), get("view"))
}

/// The filter the choices ask for, or why it cannot be made.
pub fn filter_of(choices: Browse) -> Result(filter.Filter, String) {
  let none = filter.everything()
  use kind <- result.try(case choices.kind {
    "" -> Ok(none.kind)
    code -> result.map(kinds.parse_kind(code), Some)
  })
  use tags <- result.try(case choices.tag {
    "" -> Ok([])
    code -> result.map(artifact.parse_tag(code), fn(t) { [t] })
  })
  use canon <- result.try(case choices.canon {
    "" -> Ok(none.canon)
    code -> result.map(kinds.parse_canon(code), Some)
  })
  use _ <- result.try(case choices.sort {
    "" | "number" | "title" | "updated" -> Ok(Nil)
    other -> Error("sort is number, title or updated, not " <> other)
  })
  use _ <- result.try(case choices.view {
    "" | "list" | "cards" -> Ok(Nil)
    other -> Error("view is list or cards, not " <> other)
  })
  Ok(filter.Filter(..none, kind: kind, tags: tags, canon: canon))
}

fn listing(db: Connection, project: Project, choices: Browse) -> Result(#(Browse, Listing), Failure) {
  case filter_of(choices) {
    Error(message) -> Error(Usage(message))
    Ok(wanted) ->
      case choices.words {
        "" ->
          case service.list_artifacts(db, project, filter.everything()) {
            Ok(all) ->
              Ok(#(choices, Shown(sort(filter.apply(wanted, all), choices.sort), list.length(all))))
            Error(failure) -> Error(failure)
          }
        words ->
          case service.search(db, project, words, wanted, search_limit) {
            Ok(#(hits, total)) -> Ok(#(choices, Hits(hits, total > list.length(hits))))
            Error(failure) -> Error(failure)
          }
      }
  }
}

/// Number order is the order they were made; "updated" puts the most
/// recently changed first.
pub fn sort(artifacts: List(Artifact), by: String) -> List(Artifact) {
  case by {
    "title" ->
      list.sort(artifacts, fn(a, b) {
        case string.compare(string.lowercase(a.title), string.lowercase(b.title)) {
          order.Eq -> int.compare(a.number, b.number)
          other -> other
        }
      })
    "updated" ->
      list.sort(artifacts, fn(a, b) {
        case string.compare(b.updated_at, a.updated_at) {
          order.Eq -> int.compare(a.number, b.number)
          other -> other
        }
      })
    _ -> artifacts
  }
}

fn detail(db: Connection, project: Project, found: Artifact, wanted: Result(String, Nil)) -> Result(Detail, Failure) {
  case service.links_of(db, found), service.spans_of(db, found), service.compositions_with(db, found), service.history(db, found) {
    Error(f), _, _, _ | _, Error(f), _, _ | _, _, Error(f), _ | _, _, _, Error(f) -> Error(f)
    Ok(links), Ok(spans), Ok(places), Ok(revisions) ->
      case wanted {
        Error(Nil) | Ok("") -> Ok(Detail(linked(db, project, found, links), spans, places, revisions, option.None))
        Ok(text) ->
          case int.parse(text) {
            Ok(n) if n == found.revision -> Ok(Detail(linked(db, project, found, links), spans, places, revisions, option.None))
            Ok(n) ->
              case list.find(revisions, fn(r) { r.revision == n }) {
                Ok(r) -> Ok(Detail(linked(db, project, found, links), spans, places, revisions, Some(r)))
                Error(Nil) -> Error(Refused("no revision " <> text <> " of " <> artifact.alias(found)))
              }
            Error(Nil) -> Error(Usage("revision is a number: " <> text))
          }
      }
  }
}

fn first(pairs: List(#(String, String)), key: String) -> Result(String, Nil) {
  list.key_find(pairs, key)
}

/// Each open link of an artifact, as its type, which way it points, and the
/// artifact at the other end. A link whose other end cannot be read is left
/// out (the doctor command reports those).
fn linked(db: Connection, project: Project, found: Artifact, links: List(Link)) -> List(#(String, Artifact)) {
  list.filter_map(links, fn(l) {
    let #(other, label) = case l.from_id == found.id {
      True -> #(l.to_id, link.type_code(l.link_type))
      False -> #(l.from_id, link.type_code(l.link_type) <> " (from)")
    }
    case store.get(db, project.id, ids.ByMachineId(other)) {
      Ok(a) -> Ok(#(label, a))
      Error(_) -> Error(Nil)
    }
  })
}

fn failure_page(failure: Failure) -> Response {
  case failure {
    Usage(message) -> error_page(400, message)
    Refused(message) -> error_page(404, message)
    Storage(message) -> error_page(500, message)
  }
}

// Pages (pure) ----------------------------------------------------------------

pub fn error_page(status: Int, message: String) -> Response {
  glust_http.html(status, layout(int.to_string(status), "<p>" <> url.escape_html(message) <> "</p>" <> home_link()))
}

pub fn home_page(projects: List(#(Project, Int))) -> String {
  let items = case projects {
    [] -> "<p>No projects yet. Make one with <code>nabokov project create NAME</code>.</p>"
    _ ->
      "<ul>"
      <> string.concat(
        list.map(projects, fn(pair) {
          let #(p, count) = pair
          let counted = case count {
            -1 -> ""
            1 -> " (1 artifact)"
            n -> " (" <> int.to_string(n) <> " artifacts)"
          }
          "<li><a href=\"" <> project_href(p.name) <> "\">" <> url.escape_html(p.name) <> "</a>" <> counted <> "</li>"
        }),
      )
      <> "</ul>"
  }
  layout("Projects", "<h1>Projects</h1>" <> items)
}

pub fn project_page(project: Project, choices: Browse, shown: Listing) -> String {
  let body = case shown {
    Shown(artifacts, total) -> {
      let filtered = choices.kind != "" || choices.tag != "" || choices.canon != ""
      let line = case filtered {
        True -> "<p>" <> int.to_string(list.length(artifacts)) <> " of " <> plural(total, "artifact") <> ".</p>"
        False -> "<p>" <> plural(total, "artifact") <> ".</p>"
      }
      line
      <> case choices.view {
        "cards" -> artifact_cards(project, artifacts)
        _ -> artifact_table(project, artifacts)
      }
    }
    Hits(hits, more) -> hit_list(project, hits, more)
  }
  layout(
    project.name,
    "<h1>"
      <> url.escape_html(project.name)
      <> "</h1><p><a href=\""
      <> project_href(project.name)
      <> "/sources\">Sources and conversations</a> · <a href=\""
      <> project_href(project.name)
      <> "/compositions\">Compositions</a> · <a href=\""
      <> project_href(project.name)
      <> "/context\">Context inspector</a></p>"
      <> controls(project, choices)
      <> body
      <> home_link(),
  )
}

fn plural(n: Int, noun: String) -> String {
  case n {
    1 -> "1 " <> noun
    _ -> int.to_string(n) <> " " <> noun <> "s"
  }
}

/// One GET form for search, filters, sort and view.
fn controls(project: Project, choices: Browse) -> String {
  "<form method=\"get\" action=\""
  <> project_href(project.name)
  <> "\"><p><input name=\"q\" aria-label=\"Search words\" placeholder=\"Search\" value=\""
  <> url.escape_html(choices.words)
  <> "\"> "
  <> choice("kind", "Kind", ["", ..list.map(kinds.all_kinds(), kinds.kind_code)], choices.kind)
  <> " "
  <> choice("canon", "Canon", ["", ..list.map(kinds.all_canon(), kinds.canon_code)], choices.canon)
  <> " <input name=\"tag\" aria-label=\"Tag\" placeholder=\"facet:value\" size=\"12\" value=\""
  <> url.escape_html(choices.tag)
  <> "\"> "
  <> choice("sort", "Sort", ["number", "title", "updated"], choices.sort)
  <> " "
  <> choice("view", "View", ["list", "cards"], choices.view)
  <> " <button>Show</button></p></form>"
}

fn choice(name: String, label: String, options: List(String), current: String) -> String {
  "<select name=\""
  <> name
  <> "\" aria-label=\""
  <> label
  <> "\">"
  <> string.concat(
    list.map(options, fn(o) {
      let shown = case o {
        "" -> "any " <> string.lowercase(label)
        _ -> o
      }
      let selected = case o == current {
        True -> " selected"
        False -> ""
      }
      "<option value=\"" <> url.escape_html(o) <> "\"" <> selected <> ">" <> url.escape_html(shown) <> "</option>"
    }),
  )
  <> "</select>"
}

fn artifact_table(project: Project, artifacts: List(Artifact)) -> String {
  case artifacts {
    [] -> ""
    _ ->
      "<table><tr><th>Ref</th><th>Kind</th><th>Title</th><th>Canon</th></tr>"
      <> string.concat(
        list.map(artifacts, fn(a) {
          "<tr><td><a href=\""
          <> artifact_href(project.name, a)
          <> "\">"
          <> artifact.alias(a)
          <> "</a></td><td>"
          <> kind_link(project, a)
          <> "</td><td>"
          <> url.escape_html(a.title)
          <> "</td><td>"
          <> kinds.canon_code(a.canon)
          <> "</td></tr>"
        }),
      )
      <> "</table>"
  }
}

fn kind_link(project: Project, a: Artifact) -> String {
  let code = kinds.kind_code(a.kind)
  "<a href=\"" <> project_href(project.name) <> "?" <> url.query_to_string([#("kind", code)]) <> "\">" <> code <> "</a>"
}

/// Cards: the title and the start of the text, about 200 characters.
fn artifact_cards(project: Project, artifacts: List(Artifact)) -> String {
  string.concat(
    list.map(artifacts, fn(a) {
      let start = case string.length(a.content) > 200 {
        True -> string.trim_end(string.slice(a.content, 0, 200)) <> "..."
        False -> a.content
      }
      "<article class=\"card\"><h2><a href=\""
      <> artifact_href(project.name, a)
      <> "\">"
      <> artifact.alias(a)
      <> "</a> "
      <> url.escape_html(a.title)
      <> "</h2><p><small>"
      <> kind_link(project, a)
      <> ", "
      <> kinds.canon_code(a.canon)
      <> "</small></p><p>"
      <> url.escape_html(start)
      <> "</p></article>"
    }),
  )
}

fn hit_list(project: Project, hits: List(store.Hit), more: Bool) -> String {
  let more_line = case more {
    True -> "<p>Showing the best " <> int.to_string(list.length(hits)) <> "; there are more.</p>"
    False -> ""
  }
  case hits {
    [] -> "<p>No artifact matches.</p>"
    _ ->
      "<ol>"
      <> string.concat(
        list.map(hits, fn(hit) {
          "<li><a href=\""
          <> artifact_href(project.name, hit.artifact)
          <> "\">"
          <> artifact.alias(hit.artifact)
          <> "</a> "
          <> url.escape_html(hit.artifact.title)
          <> "<br><small>"
          <> url.escape_html(hit.snippet)
          <> "</small></li>"
        }),
      )
      <> "</ol>"
      <> more_line
  }
}

pub fn artifact_page(project: Project, a: Artifact, more: Detail) -> String {
  let alias = artifact.alias(a)
  let here = artifact_href(project.name, a)
  let #(title, content, note) = case more.showing {
    option.None -> #(a.title, a.content, "")
    Some(r) -> #(
      r.title,
      r.content,
      "<p><strong>This is revision "
        <> int.to_string(r.revision)
        <> " of "
        <> int.to_string(a.revision)
        <> ".</strong> <a href=\""
        <> here
        <> "\">Show the current text</a></p>",
    )
  }
  let tags = case a.tags {
    [] -> "none"
    _ -> url.escape_html(string.join(list.map(a.tags, artifact.tag_code), ", "))
  }
  let facts =
    "<dl><dt>Kind</dt><dd>"
    <> kinds.kind_code(a.kind)
    <> "</dd><dt>Canon</dt><dd>"
    <> kinds.canon_code(a.canon)
    <> "</dd><dt>Status</dt><dd>"
    <> kinds.epistemic_code(a.epistemic)
    <> "</dd><dt>Revision</dt><dd>"
    <> int.to_string(a.revision)
    <> "</dd><dt>Tags</dt><dd>"
    <> tags
    <> "</dd><dt>Made by</dt><dd>"
    <> url.escape_html(a.created_by)
    <> ", "
    <> url.escape_html(a.created_at)
    <> "</dd></dl>"
  let related =
    section("Links", more.links, fn(pair) {
      url.escape_html(pair.0)
      <> " <a href=\""
      <> artifact_href(project.name, pair.1)
      <> "\">"
      <> artifact.alias(pair.1)
      <> "</a> "
      <> url.escape_html(pair.1.title)
    })
  let came_from =
    section("Where it came from", more.spans, fn(s) {
      let anchor = case s.position {
        Some(p) -> "#m" <> int.to_string(p)
        option.None -> ""
      }
      "<a href=\""
      <> project_href(project.name)
      <> "/sources/"
      <> span.source_alias(s)
      <> anchor
      <> "\">"
      <> url.escape_html(span.describe(s))
      <> "</a>"
    })
  let held_in =
    section("In compositions", more.compositions, fn(p) {
      p.0 <> " item " <> int.to_string(p.2) <> " " <> url.escape_html(p.1)
    })
  let history = case more.revisions {
    [] | [_] -> ""
    revisions ->
      "<h2>Revisions</h2><table><tr><th>Rev</th><th>When</th><th>By</th><th>Title</th></tr>"
      <> string.concat(
        list.map(list.reverse(revisions), fn(r) {
          "<tr><td><a href=\""
          <> here
          <> "?"
          <> url.query_to_string([#("revision", int.to_string(r.revision))])
          <> "\">"
          <> int.to_string(r.revision)
          <> "</a></td><td>"
          <> url.escape_html(r.created_at)
          <> "</td><td>"
          <> url.escape_html(r.created_by)
          <> "</td><td>"
          <> url.escape_html(r.title)
          <> "</td></tr>"
        }),
      )
      <> "</table>"
  }
  layout(
    alias <> " " <> title,
    "<p><a href=\""
      <> project_href(project.name)
      <> "\">"
      <> url.escape_html(project.name)
      <> "</a></p><h1>"
      <> alias
      <> " "
      <> url.escape_html(title)
      <> "</h1>"
      <> note
      <> facts
      <> paragraphs(content)
      <> related
      <> came_from
      <> held_in
      <> history,
  )
}

pub fn sources_page(project: Project, sources: List(Source)) -> String {
  let rows = case sources {
    [] -> "<p>No sources yet.</p>"
    _ ->
      "<table><tr><th>Ref</th><th>Type</th><th>Title</th><th>Author</th></tr>"
      <> string.concat(
        list.map(sources, fn(s) {
          "<tr><td><a href=\""
          <> source_href(project.name, s)
          <> "\">"
          <> source.alias(s)
          <> "</a></td><td>"
          <> source.type_code(s.source_type)
          <> "</td><td>"
          <> url.escape_html(s.title)
          <> "</td><td>"
          <> url.escape_html(option.unwrap(s.author, ""))
          <> "</td></tr>"
        }),
      )
      <> "</table>"
  }
  layout(
    project.name <> " sources",
    back_to(project) <> "<h1>Sources</h1><p>" <> plural(list.length(sources), "source") <> ".</p>" <> rows,
  )
}

/// A source, and for an imported conversation its messages in order. Each
/// message has an anchor (`#m3`) so a span can point at it.
pub fn source_page(project: Project, s: Source, messages: option.Option(List(store.StoredMessage))) -> String {
  let optional = fn(label, value: option.Option(String)) {
    case value {
      Some(v) -> "<dt>" <> label <> "</dt><dd>" <> url.escape_html(v) <> "</dd>"
      option.None -> ""
    }
  }
  let facts =
    "<dl><dt>Type</dt><dd>"
    <> source.type_code(s.source_type)
    <> "</dd>"
    <> optional("Author", s.author)
    <> optional("Date", option.map(s.date, dates.describe))
    <> optional("Address", s.url)
    <> "<dt>Added</dt><dd>"
    <> url.escape_html(s.created_at)
    <> "</dd></dl>"
  let conversation = case messages {
    option.None -> ""
    Some([]) -> "<h2>Conversation</h2><p>No messages.</p>"
    Some(found) ->
      "<h2>Conversation</h2>"
      <> string.concat(
        list.map(found, fn(m) {
          let who = option.unwrap(m.speaker, "unknown")
          let when = case m.sent_at {
            Some(t) -> ", " <> url.escape_html(t)
            option.None -> ""
          }
          "<section id=\"m"
          <> int.to_string(m.position)
          <> "\"><h3>"
          <> int.to_string(m.position)
          <> ". "
          <> url.escape_html(who)
          <> "<small>"
          <> when
          <> "</small></h3>"
          <> paragraphs(m.text)
          <> "</section>"
        }),
      )
  }
  layout(
    source.alias(s) <> " " <> s.title,
    back_to(project)
      <> "<h1>"
      <> source.alias(s)
      <> " "
      <> url.escape_html(s.title)
      <> "</h1>"
      <> facts
      <> paragraphs(s.notes)
      <> conversation,
  )
}

pub fn compositions_page(project: Project, found: List(Composition)) -> String {
  let rows = case found {
    [] -> "<p>No compositions yet.</p>"
    _ ->
      "<table><tr><th>Ref</th><th>Form</th><th>Title</th><th>Items</th></tr>"
      <> string.concat(
        list.map(found, fn(c) {
          "<tr><td><a href=\""
          <> project_href(project.name)
          <> "/compositions/"
          <> composition.alias(c)
          <> "\">"
          <> composition.alias(c)
          <> "</a></td><td>"
          <> composition.form_code(c.form)
          <> "</td><td>"
          <> url.escape_html(c.title)
          <> "</td><td>"
          <> int.to_string(list.length(c.items))
          <> "</td></tr>"
        }),
      )
      <> "</table>"
  }
  layout(project.name <> " compositions", back_to(project) <> "<h1>Compositions</h1>" <> rows)
}

/// A composition read in order: a contents list, then each item's text as
/// the composition shows it (its pinned revision, or the latest).
pub fn composition_page(project: Project, c: Composition, views: List(service.ItemView)) -> String {
  let state = fn(v: service.ItemView) {
    case v.item.pin {
      option.None -> "latest, revision " <> int.to_string(v.shown_revision)
      Some(r) if r == v.latest_revision -> "pinned to revision " <> int.to_string(r)
      Some(r) -> "pinned to revision " <> int.to_string(r) <> " of " <> int.to_string(v.latest_revision)
    }
  }
  let contents = case views {
    [] -> "<p>No items yet.</p>"
    _ ->
      "<ol>"
      <> string.concat(
        list.map(views, fn(v) {
          "<li><a href=\"#i"
          <> int.to_string(v.position)
          <> "\">"
          <> url.escape_html(v.title)
          <> "</a> <small>"
          <> v.alias
          <> ", "
          <> state(v)
          <> "</small></li>"
        }),
      )
      <> "</ol>"
  }
  let texts =
    string.concat(
      list.map(views, fn(v) {
        let note = case v.item.note {
          "" -> ""
          n -> "<p><small>Note: " <> url.escape_html(n) <> "</small></p>"
        }
        "<section id=\"i"
        <> int.to_string(v.position)
        <> "\"><h2>"
        <> int.to_string(v.position)
        <> ". "
        <> url.escape_html(v.title)
        <> " <small><a href=\""
        <> project_href(project.name)
        <> "/artifacts/"
        <> v.alias
        <> "\">"
        <> v.alias
        <> "</a></small></h2>"
        <> note
        <> paragraphs(v.content)
        <> "</section>"
      }),
    )
  layout(
    composition.alias(c) <> " " <> c.title,
    back_to(project)
      <> "<h1>"
      <> composition.alias(c)
      <> " "
      <> url.escape_html(c.title)
      <> "</h1><p>"
      <> composition.form_code(c.form)
      <> ", "
      <> plural(list.length(views), "item")
      <> ", version "
      <> int.to_string(c.version)
      <> "</p>"
      <> paragraphs(c.notes)
      <> contents
      <> texts,
  )
}

/// The context request from the query: `objective`, `artifacts` (aliases
/// separated by commas or spaces), `depth` and `max_tokens`. Private
/// artifacts are never included from the web pages. A number that does not
/// parse is passed on as -1, so the core's own check refuses it.
pub fn context_ask_of(query: List(#(String, String))) -> service.ContextAsk {
  let get = fn(key, default) {
    case first(query, key) {
      Ok(value) ->
        case string.trim(value) {
          "" -> default
          v -> v
        }
      Error(Nil) -> default
    }
  }
  let number = fn(key, default) {
    case int.parse(get(key, int.to_string(default))) {
      Ok(n) -> n
      Error(Nil) -> -1
    }
  }
  let artifacts =
    get("artifacts", "")
    |> string.replace(",", " ")
    |> string.split(" ")
    |> list.filter(fn(word) { word != "" })
  service.ContextAsk(
    objective: get("objective", ""),
    artifacts: artifacts,
    tags: [],
    kinds: [],
    depth: number("depth", 1),
    max_tokens: number("max_tokens", context.default_max_tokens),
    include_private: False,
  )
}

/// The context inspector: a form, and for a filled-in request the package an
/// agent would get, with why each item is in it and what was left out.
pub fn context_page(project: Project, ask: service.ContextAsk, built: option.Option(context.Package)) -> String {
  let form =
    "<form method=\"get\" action=\""
    <> project_href(project.name)
    <> "/context\"><p><input name=\"objective\" size=\"40\" aria-label=\"Objective\" placeholder=\"What the agent should do\" value=\""
    <> url.escape_html(ask.objective)
    <> "\"></p><p><input name=\"artifacts\" aria-label=\"Artifacts\" placeholder=\"SCN-000001, IDE-000002\" value=\""
    <> url.escape_html(string.join(ask.artifacts, ", "))
    <> "\"> depth <input name=\"depth\" size=\"2\" value=\""
    <> int.to_string(ask.depth)
    <> "\"> tokens <input name=\"max_tokens\" size=\"6\" value=\""
    <> int.to_string(ask.max_tokens)
    <> "\"> <button>Build</button></p></form><p><small>Private artifacts are never included here.</small></p>"
  let result = case built {
    option.None -> ""
    Some(p) -> {
      let items = case p.items {
        [] -> "<p>Nothing was included.</p>"
        _ ->
          "<table><tr><th>Ref</th><th>Title</th><th>Why</th></tr>"
          <> string.concat(
            list.map(p.items, fn(i) {
              "<tr><td><a href=\""
              <> artifact_href(project.name, i.artifact)
              <> "\">"
              <> artifact.alias(i.artifact)
              <> "</a></td><td>"
              <> url.escape_html(i.artifact.title)
              <> "</td><td>"
              <> url.escape_html(context.reason_text(i.reason))
              <> "</td></tr>"
            }),
          )
          <> "</table>"
      }
      let left_out =
        section("Left out", p.omissions, fn(o) {
          o.alias <> " " <> url.escape_html(option.unwrap(o.title, "(private)")) <> ": " <> url.escape_html(o.why)
        })
      "<h2>Included</h2><p>"
      <> int.to_string(list.length(p.items))
      <> " of "
      <> plural(p.project_size, "artifact")
      <> ", from "
      <> int.to_string(p.considered)
      <> " considered.</p>"
      <> items
      <> left_out
      <> "<h2>The package as an agent gets it</h2><pre>"
      <> url.escape_html(context.markdown(p))
      <> "</pre>"
    }
  }
  layout(project.name <> " context", back_to(project) <> "<h1>Context inspector</h1>" <> form <> result)
}

fn back_to(project: Project) -> String {
  "<p><a href=\"" <> project_href(project.name) <> "\">" <> url.escape_html(project.name) <> "</a></p>"
}

fn source_href(project: String, s: Source) -> String {
  project_href(project) <> "/sources/" <> source.alias(s)
}

/// A heading and a list, or nothing when there are no items.
fn section(heading: String, items: List(a), line: fn(a) -> String) -> String {
  case items {
    [] -> ""
    _ -> "<h2>" <> heading <> "</h2><ul>" <> string.concat(list.map(items, fn(item) { "<li>" <> line(item) <> "</li>" })) <> "</ul>"
  }
}

/// The text, a paragraph for each block between blank lines, with its line
/// breaks kept.
fn paragraphs(content: String) -> String {
  string.replace(content, "\r\n", "\n")
  |> string.split("\n\n")
  |> list.map(string.trim)
  |> list.filter(fn(block) { block != "" })
  |> list.map(fn(block) { "<p>" <> string.replace(url.escape_html(block), "\n", "<br>") <> "</p>" })
  |> string.concat
}

fn layout(title: String, body: String) -> String {
  "<!DOCTYPE html><html lang=\"en\"><head><meta charset=\"utf-8\"><title>"
  <> url.escape_html(title)
  <> " - Nabokov</title><style>body{font-family:Georgia,serif;max-width:44em;margin:2em auto;padding:0 1em;line-height:1.5}"
  <> "table{border-collapse:collapse}td,th{padding:.2em .6em;text-align:left;border-bottom:1px solid #ddd}"
  <> "dl{display:grid;grid-template-columns:auto 1fr;gap:0 1em}dd{margin:0}small{color:#555}"
  <> ".card{border:1px solid #ddd;border-radius:6px;padding:0 1em;margin:1em 0}.card h2{font-size:1.1em}pre{white-space:pre-wrap;background:#f6f6f6;padding:1em}</style></head><body>"
  <> body
  <> "</body></html>"
}

fn home_link() -> String {
  "<p><a href=\"/\">All projects</a></p>"
}

fn project_href(name: String) -> String {
  "/projects/" <> url.encode(name)
}

fn artifact_href(project: String, a: Artifact) -> String {
  project_href(project) <> "/artifacts/" <> artifact.alias(a)
}
