//// `nabokov serve`: read-only web pages for projects and artifacts (N7.1).
////
//// The shape follows the rest of the app: `route` and the `*_page`
//// functions are pure (a request in, HTML out), and `handle` is the thin
//// part that reads the database. The connection is opened read-only by the
//// caller, so a page can never change the repository. Every piece of
//// author text goes through `url.escape_html` before it reaches a page.
import gleam/int
import gleam/list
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

/// The pages the server knows.
pub type Route {
  Home
  ProjectPage(project: String)
  ArtifactPage(project: String, reference: String)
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
        Ok(_) -> NotFound
      }
  }
}

/// What a project page shows: every artifact, those of one kind, or the
/// hits of a search.
pub type Listing {
  All(artifacts: List(Artifact))
  OfKind(kind: String, artifacts: List(Artifact))
  Hits(words: String, hits: List(store.Hit), total: Int)
}

const search_limit = 50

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
        Ok(projects) -> glust_http.html(200, home_page(projects))
        Error(failure) -> failure_page(failure)
      }
    ProjectPage(name) ->
      case service.find_project(db, name), url.parse_query(request.query) {
        Error(failure), _ -> failure_page(failure)
        _, Error(Nil) -> error_page(400, "The query has a broken %-escape.")
        Ok(project), Ok(query) ->
          case listing(db, project, query) {
            Ok(shown) -> glust_http.html(200, project_page(project, shown))
            Error(failure) -> failure_page(failure)
          }
      }
    ArtifactPage(name, reference) ->
      case service.find_project(db, name) {
        Error(failure) -> failure_page(failure)
        Ok(project) ->
          case service.find(db, project, reference) {
            Error(failure) -> failure_page(failure)
            Ok(found) ->
              case service.links_of(db, found) {
                Error(failure) -> failure_page(failure)
                Ok(links) ->
                  glust_http.html(200, artifact_page(project, found, linked(db, project, found, links)))
              }
          }
      }
  }
}

fn listing(db: Connection, project: Project, query: List(#(String, String))) -> Result(Listing, Failure) {
  case first(query, "q"), first(query, "kind") {
    Ok(words), _ if words != "" ->
      case service.search(db, project, words, filter.everything(), search_limit) {
        Ok(#(hits, total)) -> Ok(Hits(words, hits, total))
        Error(failure) -> Error(failure)
      }
    _, Ok(code) if code != "" ->
      case kinds.parse_kind(code) {
        Error(message) -> Error(Usage(message))
        Ok(kind) ->
          case service.list_artifacts(db, project, filter.Filter(..filter.everything(), kind: Some(kind))) {
            Ok(found) -> Ok(OfKind(code, found))
            Error(failure) -> Error(failure)
          }
      }
    _, _ ->
      case service.list_artifacts(db, project, filter.everything()) {
        Ok(found) -> Ok(All(found))
        Error(failure) -> Error(failure)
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

pub fn home_page(projects: List(Project)) -> String {
  let items = case projects {
    [] -> "<p>No projects yet. Make one with <code>nabokov project create NAME</code>.</p>"
    _ ->
      "<ul>"
      <> string.concat(
        list.map(projects, fn(p) { "<li><a href=\"" <> project_href(p.name) <> "\">" <> url.escape_html(p.name) <> "</a></li>" }),
      )
      <> "</ul>"
  }
  layout("Projects", "<h1>Projects</h1>" <> items)
}

pub fn project_page(project: Project, shown: Listing) -> String {
  let name = url.escape_html(project.name)
  let search_form =
    "<form method=\"get\" action=\""
    <> project_href(project.name)
    <> "\"><input name=\"q\" aria-label=\"Search\" value=\""
    <> url.escape_html(searched(shown))
    <> "\"> <button>Search</button></form>"
  let body = case shown {
    All(artifacts) -> count_line(list.length(artifacts), "") <> artifact_table(project, artifacts)
    OfKind(code, artifacts) ->
      count_line(list.length(artifacts), " of kind " <> url.escape_html(code))
      <> artifact_table(project, artifacts)
      <> "<p><a href=\""
      <> project_href(project.name)
      <> "\">Show every kind</a></p>"
    Hits(_, hits, total) -> hit_list(project, hits, total)
  }
  layout(project.name, "<h1>" <> name <> "</h1>" <> search_form <> body <> home_link())
}

fn searched(shown: Listing) -> String {
  case shown {
    Hits(words, _, _) -> words
    _ -> ""
  }
}

fn count_line(count: Int, what: String) -> String {
  let noun = case count {
    1 -> " artifact"
    _ -> " artifacts"
  }
  "<p>" <> int.to_string(count) <> noun <> what <> ".</p>"
}

fn artifact_table(project: Project, artifacts: List(Artifact)) -> String {
  case artifacts {
    [] -> ""
    _ ->
      "<table><tr><th>Ref</th><th>Kind</th><th>Title</th><th>Canon</th></tr>"
      <> string.concat(
        list.map(artifacts, fn(a) {
          let code = kinds.kind_code(a.kind)
          "<tr><td><a href=\""
          <> artifact_href(project.name, a)
          <> "\">"
          <> artifact.alias(a)
          <> "</a></td><td><a href=\""
          <> project_href(project.name)
          <> "?"
          <> url.query_to_string([#("kind", code)])
          <> "\">"
          <> code
          <> "</a></td><td>"
          <> url.escape_html(a.title)
          <> "</td><td>"
          <> kinds.canon_code(a.canon)
          <> "</td></tr>"
        }),
      )
      <> "</table>"
  }
}

fn hit_list(project: Project, hits: List(store.Hit), total: Int) -> String {
  let shown = list.length(hits)
  let more = case total > shown {
    True -> "<p>Showing the best " <> int.to_string(shown) <> "; there are more.</p>"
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
      <> more
  }
}

pub fn artifact_page(project: Project, a: Artifact, links: List(#(String, Artifact))) -> String {
  let alias = artifact.alias(a)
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
    <> "</dd></dl>"
  let related = case links {
    [] -> ""
    _ ->
      "<h2>Links</h2><ul>"
      <> string.concat(
        list.map(links, fn(pair) {
          "<li>"
          <> url.escape_html(pair.0)
          <> " <a href=\""
          <> artifact_href(project.name, pair.1)
          <> "\">"
          <> artifact.alias(pair.1)
          <> "</a> "
          <> url.escape_html(pair.1.title)
          <> "</li>"
        }),
      )
      <> "</ul>"
  }
  layout(
    alias <> " " <> a.title,
    "<p><a href=\""
      <> project_href(project.name)
      <> "\">"
      <> url.escape_html(project.name)
      <> "</a></p><h1>"
      <> alias
      <> " "
      <> url.escape_html(a.title)
      <> "</h1>"
      <> facts
      <> paragraphs(a.content)
      <> related,
  )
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
  <> "dl{display:grid;grid-template-columns:auto 1fr;gap:0 1em}dd{margin:0}small{color:#555}</style></head><body>"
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
