//// `nabokov serve`: web pages for projects and artifacts (N7).
////
//// The shape follows the rest of the app: `route` and the `*_page`
//// functions are pure (a request in, HTML out), and `handle` is the thin
//// part that reads the database. Every piece of author text goes through
//// `url.escape_html` before it reaches a page.
////
//// Two pages can change data (N7.4, N7.5): making an artifact from a
//// selection in a conversation, and moving an item in a composition. They
//// are POST forms, answered by `serve_request`, which guards them with a
//// secret key made when the server starts (see `Site`). GET pages never
//// change anything.
import gleam/bit_array
import gleam/int
import gleam/list
import gleam/order
import gleam/result
import gleam/option.{Some}
import gleam/string
import glust_http.{type Request, type Response}
import glust_http/url
import glust_hash
import glust_time
import nabokov/sign_in
import nabokov_core/signin
import glust_sqlite.{type Connection}
import nabokov/service.{type Failure, Refused, Storage, Usage}
import nabokov/store.{type Project}
import nabokov_core/artifact.{type Artifact}
import nabokov_core/details
import nabokov_core/filter
import nabokov_core/ids
import nabokov_core/author
import nabokov_core/kinds
import nabokov_core/privacy
import nabokov_core/link.{type Link}
import nabokov_core/source.{type Source}
import nabokov_core/span.{type Span}
import nabokov_core/composition.{type Composition}
import nabokov_core/context
import nabokov_core/dates
import nabokov_core/entity.{type Entity}
import nabokov_core/timeline

/// The pages the server knows.
pub type Route {
  Home
  ProjectPage(project: String)
  ArtifactPage(project: String, reference: String)
  SourcesPage(project: String)
  SourcePage(project: String, reference: String)
  CompositionsPage(project: String)
  ContextPage(project: String)
  CanonPage(project: String)
  TimelinePage(project: String)
  CodexPage(project: String)
  EntityPage(project: String, reference: String)
  CompositionPage(project: String, reference: String)
  AuthorPage(project: String)
  NotFound
  MethodNotAllowed
  BadPath
}

/// Whether the pages may offer the forms that change data.
pub type Writes {
  /// Started with `--read-only`: no forms, and every POST gets 405.
  ReadOnly
  /// The server can write, but this browser has not shown the key yet.
  Locked
  /// The browser holds the key: the forms carry it as a hidden field.
  Unlocked(key: String)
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
        Ok(["projects", name, "canon"]) -> CanonPage(name)
        Ok(["projects", name, "timeline"]) -> TimelinePage(name)
        Ok(["projects", name, "codex"]) -> CodexPage(name)
        Ok(["projects", name, "codex", reference]) -> EntityPage(name, reference)
        Ok(["projects", name, "compositions", reference]) -> CompositionPage(name, reference)
        Ok(["projects", name, "author"]) -> AuthorPage(name)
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

/// Answer one request from the database, with no forms that write.
pub fn handle(db: Connection, request: Request) -> Response {
  handle_with(db, ReadOnly, request)
}

/// Answer one GET request; `writes` says which forms the pages offer.
pub fn handle_with(db: Connection, writes: Writes, request: Request) -> Response {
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
              glust_http.html(200, source_page(project, found, messages, writes))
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
    CodexPage(name) ->
      case service.find_project(db, name), url.parse_query(request.query) {
        Error(failure), _ -> failure_page(failure)
        _, Error(Nil) -> error_page(400, "The query has a broken %-escape.")
        Ok(project), Ok(query) -> {
          let kind = string.trim(result.unwrap(first(query, "kind"), ""))
          let words = string.trim(result.unwrap(first(query, "q"), ""))
          let found = case words {
            "" ->
              service.list_entities(db, project, kind)
              |> result.map(fn(all) { list.map(all, fn(e) { #(e, "") }) })
            _ ->
              service.list_entities(db, project, kind)
              |> result.then(fn(_) { service.search_entities(db, project, words) })
              |> result.map(fn(hits) {
                list.filter(hits, fn(hit) { kind == "" || entity.kind_code({ hit.0 }.kind) == kind })
              })
          }
          case found {
            Ok(shown) -> glust_http.html(200, codex_page(project, kind, words, shown))
            Error(failure) -> failure_page(failure)
          }
        }
      }
    EntityPage(name, reference) ->
      case service.find_project(db, name) {
        Error(failure) -> failure_page(failure)
        Ok(project) ->
          case entity_detail(db, project, reference) {
            Ok(page) -> glust_http.html(200, page)
            Error(failure) -> failure_page(failure)
          }
      }
    AuthorPage(name) ->
      case service.find_project(db, name) {
        Error(failure) -> failure_page(failure)
        Ok(project) ->
          case service.list_author_items(db, project, "", True), service.agents_may_read_private(db, project) {
            Ok(items), Ok(allowed) -> glust_http.html(200, author_page(project, items, allowed, writes))
            Error(failure), _ | _, Error(failure) -> failure_page(failure)
          }
      }
    TimelinePage(name) ->
      case service.find_project(db, name), url.parse_query(request.query) {
        Error(failure), _ -> failure_page(failure)
        _, Error(Nil) -> error_page(400, "The query has a broken %-escape.")
        Ok(project), Ok(query) -> {
          let wanted = service.TimelineQuery(
            world: result.unwrap(first(query, "world"), ""),
            entity: result.unwrap(first(query, "entity"), ""),
            with_possible: first(query, "possible") == Ok("yes"),
          )
          case store.list_entities(db, project.id, ""), service.timeline(db, project, wanted) {
            Ok(entities), Ok(entries) -> glust_http.html(200, timeline_page(project, wanted, entities, entries))
            Error(message), _ -> failure_page(Storage(message))
            _, Error(failure) -> failure_page(failure)
          }
        }
      }
    CanonPage(name) ->
      case service.find_project(db, name) {
        Error(failure) -> failure_page(failure)
        Ok(project) ->
          case
            service.list_artifacts(db, project, filter.Filter(..filter.everything(), canon: Some(kinds.Approved))),
            service.canon_history(db, project, "")
          {
            Ok(approved), Ok(decisions) -> glust_http.html(200, canon_page(project, approved, decisions))
            Error(failure), _ | _, Error(failure) -> failure_page(failure)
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
                Ok(views) -> glust_http.html(200, composition_page(project, c, views, writes))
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

// Serving, with the pages that write (N7.4, N7.5) -----------------------------

/// What the server answers with: its database, the port it listens on, and
/// the secret key that unlocks the pages that write (`None` when it was
/// started with `--read-only`).
///
/// The key guards against other web pages and other programs on the same
/// computer. A browser gets it once, from the address the server prints
/// (`/?key=...`), and keeps it in a cookie for this port only. A change
/// needs that cookie and the same key in the form itself, so a page on
/// another site cannot make one (it can send neither). Every request must
/// also name this server's own host and port, which stops a site that
/// points its own name at 127.0.0.1 from reading the pages.
pub type Site {
  Site(db: Connection, port: Int, key: option.Option(String))
}

/// Answer one request the way `nabokov serve` does.
pub fn serve_request(site: Site, request: Request) -> Response {
  let response = case host_ok(site, request) {
    False -> error_page(403, "This server answers only at 127.0.0.1 or localhost on its own port.")
    True ->
      case request.method, site.key {
        "GET", _ -> get_page(site, request)
        "POST", Some(key) -> post(site, key, request)
        "POST", option.None -> not_allowed("GET", "This server was started with --read-only, so its pages cannot change data.")
        _, Some(_) -> not_allowed("GET, POST", "Only GET and POST are answered.")
        _, option.None -> not_allowed("GET", "Only GET is answered: these pages are read-only.")
      }
  }
  glust_http.Response(..response, headers: list.append(response.headers, guard_headers))
}

/// Sent with every answer: no framing (so the buttons cannot be hidden under
/// another site's page), no scripts or styles from elsewhere, forms only to
/// this server, and no address in the Referer header.
const guard_headers = [
  #(
    "content-security-policy",
    "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'",
  ),
  #("x-content-type-options", "nosniff"),
  #("referrer-policy", "no-referrer"),
]

/// The name of the cookie that holds the key. Cookies are shared by every
/// port of a host, so the port is part of the name.
pub fn cookie_name(port: Int) -> String {
  "nabokov_key_" <> int.to_string(port)
}

fn host_ok(site: Site, request: Request) -> Bool {
  let port = int.to_string(site.port)
  case glust_http.header(request, "host") {
    Ok(host) -> host == "127.0.0.1:" <> port || host == "localhost:" <> port
    Error(Nil) -> False
  }
}

/// A form may come only from this server's own pages. Browsers send
/// `origin` and `sec-fetch-site` with a POST; a tool like curl sends
/// neither, and that is allowed (it still needs the key).
fn same_origin(site: Site, request: Request) -> Bool {
  let port = int.to_string(site.port)
  let origin = case glust_http.header(request, "origin") {
    Error(Nil) -> True
    Ok(o) -> o == "http://127.0.0.1:" <> port || o == "http://localhost:" <> port
  }
  let fetch = case glust_http.header(request, "sec-fetch-site") {
    Error(Nil) | Ok("same-origin") | Ok("none") -> True
    Ok(_) -> False
  }
  origin && fetch
}

/// Compare two keys without the time taken telling how much of them matched.
fn same_key(given: String, key: String) -> Bool {
  glust_hash.sha256_text(given) == glust_hash.sha256_text(key)
}

fn has_key_cookie(site: Site, key: String, request: Request) -> Bool {
  let name = cookie_name(site.port) <> "="
  case glust_http.header(request, "cookie") {
    Error(Nil) -> False
    Ok(cookies) ->
      string.split(cookies, ";")
      |> list.any(fn(part) {
        case string.split_once(string.trim(part), "=") {
          Ok(#(n, value)) -> n <> "=" == name && same_key(value, key)
          Error(Nil) -> False
        }
      })
  }
}

fn get_page(site: Site, request: Request) -> Response {
  case site.key {
    option.None -> handle_with(site.db, ReadOnly, request)
    Some(key) -> {
      let given = case request.path, url.parse_query(request.query) {
        "/", Ok(query) -> list.key_find(query, "key")
        _, _ -> Error(Nil)
      }
      case given {
        Ok(text) ->
          case same_key(text, key) {
            True ->
              glust_http.Response(
                303,
                [
                  #("location", "/"),
                  #("set-cookie", cookie_name(site.port) <> "=" <> key <> "; HttpOnly; SameSite=Strict; Path=/"),
                  #("content-type", "text/html; charset=utf-8"),
                ],
                bit_array.from_string(layout("Unlocked", "<p>The pages can now change data. <a href=\"/\">Go on</a>.</p>")),
              )
            False -> error_page(403, "That key is not the one this server printed when it started.")
          }
        Error(Nil) ->
          case has_key_cookie(site, key, request) {
            True -> handle_with(site.db, Unlocked(key), request)
            False -> handle_with(site.db, Locked, request)
          }
      }
    }
  }
}

// Remote mode: sign-in by link (N13.3; design/remote-access.md) ----------------

/// What a server in remote mode answers with. The proxy in front ends
/// TLS; this server still listens on 127.0.0.1 only. `writable` is False
/// with `--read-only`: sign-in still works, changes to the novel do not.
pub type Remote {
  Remote(
    db: Connection,
    public: signin.PublicUrl,
    allowed: List(signin.Address),
    sender: sign_in.Sender,
    writable: Bool,
  )
}

/// Answer one request in remote mode. Every page but the sign-in pages
/// needs a session.
pub fn serve_remote(remote: Remote, request: Request) -> Response {
  let response = case glust_http.header(request, "host") {
    Ok(host) if host == remote.public.host -> remote_request(remote, request, glust_time.now_ms())
    _ -> error_page(403, "This server answers only at " <> remote.public.host <> ".")
  }
  glust_http.Response(..response, headers: list.append(response.headers, [
    #("strict-transport-security", "max-age=31536000"),
    #("cache-control", "no-store"),
    ..guard_headers
  ]))
}

fn remote_request(remote: Remote, request: Request, now: Int) -> Response {
  case request.method, request.path {
    "GET", "/sign-in" -> glust_http.html(200, sign_in_page(""))
    "POST", "/sign-in" ->
      remote_form(remote, request, fn(form) {
        let typed = result.unwrap(list.key_find(form, "address"), "")
        case sign_in.ask(remote.db, remote.sender, remote.public, remote.allowed, typed, client_of(request), now) {
          Ok(_) -> glust_http.html(200, sign_in_page(signin.asked_answer))
          Error(_) -> error_page(500, "Signing in is not working just now. Try again later.")
        }
      })
    "GET", "/sign-in/confirm" -> {
      let token = case url.parse_query(request.query) {
        Ok(query) -> result.unwrap(list.key_find(query, "token"), "")
        Error(Nil) -> ""
      }
      glust_http.html(200, confirm_page(token))
    }
    "POST", "/sign-in/confirm" ->
      remote_form(remote, request, fn(form) {
        let token = result.unwrap(list.key_find(form, "token"), "")
        let device = result.unwrap(glust_http.header(request, "user-agent"), "")
        case sign_in.confirm(remote.db, token, device, client_of(request), now) {
          Ok(started) ->
            glust_http.Response(
              303,
              [
                #("location", "/"),
                #("set-cookie", signin.session_cookie(started.token, signin.cookie_max_age(started.session, now))),
                #("content-type", "text/html; charset=utf-8"),
              ],
              bit_array.from_string(layout("Signed in", "<p>You are signed in. <a href=\"/\">Go on</a>.</p>")),
            )
          Error(message) ->
            glust_http.html(400, layout("Sign in", "<h1>Sign in</h1><p>" <> url.escape_html(message) <> "</p><p><a href=\"/sign-in\">Ask for a new link</a></p>"))
        }
      })
    _, _ -> signed_in_request(remote, request, now)
  }
}

fn signed_in_request(remote: Remote, request: Request, now: Int) -> Response {
  let token = case glust_http.header(request, "cookie") {
    Ok(cookies) -> signin.token_in_cookies(cookies)
    Error(Nil) -> option.None
  }
  let session = case token {
    Some(t) -> result.map(sign_in.check(remote.db, t, now), fn(s) { #(t, s) })
    option.None -> Error("not signed in")
  }
  case session, request.method {
    Error(_), "GET" ->
      glust_http.Response(
        303,
        [#("location", "/sign-in"), #("set-cookie", signin.clear_cookie()), #("content-type", "text/html; charset=utf-8")],
        bit_array.from_string(layout("Sign in", "<p>Please <a href=\"/sign-in\">sign in</a>.</p>")),
      )
    Error(_), _ -> error_page(403, "Sign in first.")
    Ok(#(t, stored)), method -> {
      let key = sign_in.form_key(t)
      case method, request.path {
        "GET", "/sign-out" -> glust_http.html(200, sign_out_page(key))
        "POST", "/sign-out" ->
          remote_form(remote, request, fn(form) {
            case same_form_key(form, key) {
              Error(r) -> r
              Ok(Nil) ->
                case sign_in.sign_out(remote.db, Some(stored.number), "signed out on the web", now) {
                  Ok(_) ->
                    glust_http.Response(
                      303,
                      [#("location", "/sign-in"), #("set-cookie", signin.clear_cookie()), #("content-type", "text/html; charset=utf-8")],
                      bit_array.from_string(layout("Signed out", "<p>You are signed out.</p>")),
                    )
                  Error(_) -> error_page(500, "Signing out is not working just now.")
                }
            }
          })
        "GET", _ ->
          handle_with(remote.db, case remote.writable {
            True -> Unlocked(key)
            False -> ReadOnly
          }, request)
        "POST", _ ->
          case remote.writable {
            False -> not_allowed("GET", "This server was started with --read-only, so its pages cannot change data.")
            True ->
              remote_form(remote, request, fn(form) {
                case same_form_key(form, key) {
                  Error(r) -> r
                  Ok(Nil) -> change(remote.db, request.path, form)
                }
              })
          }
        _, _ -> not_allowed("GET, POST", "Only GET and POST are answered.")
      }
    }
  }
}

/// A POST in remote mode: from the public origin (when the browser says
/// where it comes from), as a form.
fn remote_form(remote: Remote, request: Request, body: fn(List(#(String, String))) -> Response) -> Response {
  let origin_ok = case glust_http.header(request, "origin") {
    Error(Nil) -> True
    Ok(o) -> o == remote.public.origin
  }
  let fetch_ok = case glust_http.header(request, "sec-fetch-site") {
    Error(Nil) | Ok("same-origin") | Ok("none") -> True
    Ok(_) -> False
  }
  case origin_ok && fetch_ok {
    False -> error_page(403, "A form must come from this server's own pages.")
    True ->
      case form_of(request) {
        Error(#(status, message)) -> error_page(status, message)
        Ok(form) -> body(form)
      }
  }
}

fn same_form_key(form: List(#(String, String)), key: String) -> Result(Nil, Response) {
  case list.key_find(form, "key") {
    Ok(given) ->
      case same_key(given, key) {
        True -> Ok(Nil)
        False -> Error(error_page(403, "The form's key is not this session's key. Reload the page and try again."))
      }
    Error(Nil) -> Error(error_page(403, "The form has no key. Reload the page and try again."))
  }
}

/// Who is asking, for the limit on asks: the address the proxy adds last
/// to `X-Forwarded-For`. This server listens on 127.0.0.1 only, so every
/// request comes through the proxy or from this computer.
pub fn client_of(request: Request) -> String {
  case glust_http.header(request, "x-forwarded-for") {
    Ok(list_) ->
      case list.last(string.split(list_, ",")) {
        Ok(last) ->
          case string.trim(last) {
            "" -> "local"
            ip -> string.slice(ip, 0, 64)
          }
        Error(Nil) -> "local"
      }
    Error(Nil) -> "local"
  }
}

fn sign_in_page(answer: String) -> String {
  let said = case answer {
    "" -> ""
    text -> "<p><strong>" <> url.escape_html(text) <> "</strong></p>"
  }
  layout(
    "Sign in",
    "<h1>Sign in</h1>"
      <> said
      <> "<form method=\"post\" action=\"/sign-in\"><p><label>Your email address <input type=\"email\" name=\"address\" required autocomplete=\"email\"></label></p>"
      <> "<p><button type=\"submit\">Send me a link</button></p></form>"
      <> "<p><small>The link works once, for "
      <> int.to_string(signin.link_minutes)
      <> " minutes.</small></p>",
  )
}

fn confirm_page(token: String) -> String {
  layout(
    "Sign in",
    "<h1>Sign in</h1><form method=\"post\" action=\"/sign-in/confirm\">"
      <> hidden("token", token)
      <> "<p><button type=\"submit\">Sign in on this device</button></p></form>",
  )
}

fn sign_out_page(key: String) -> String {
  layout(
    "Sign out",
    "<h1>Sign out</h1><form method=\"post\" action=\"/sign-out\">"
      <> hidden("key", key)
      <> "<p><button type=\"submit\">Sign out of this device</button></p></form>"
      <> home_link(),
  )
}

fn not_allowed(allow: String, message: String) -> Response {
  glust_http.Response(..error_page(405, message), headers: [
    #("allow", allow),
    #("content-type", "text/html; charset=utf-8"),
  ])
}

fn post(site: Site, key: String, request: Request) -> Response {
  case same_origin(site, request), has_key_cookie(site, key, request) {
    False, _ -> error_page(403, "A change must come from this server's own pages.")
    _, False ->
      error_page(403, "This browser does not have the key. Open the address that nabokov serve printed when it started, then try again.")
    True, True ->
      case form_of(request) {
        Error(#(status, message)) -> error_page(status, message)
        Ok(form) ->
          case list.key_find(form, "key") {
            Ok(given) ->
              case same_key(given, key) {
                True -> change(site.db, request.path, form)
                False -> error_page(403, "The form's key is not this server's key. Reload the page and try again.")
              }
            Error(Nil) -> error_page(403, "The form has no key. Reload the page and try again.")
          }
      }
  }
}

fn form_of(request: Request) -> Result(List(#(String, String)), #(Int, String)) {
  let kind = result.unwrap(glust_http.header(request, "content-type"), "")
  case string.starts_with(string.lowercase(kind), "application/x-www-form-urlencoded") {
    False -> Error(#(415, "Send the form as application/x-www-form-urlencoded."))
    True ->
      case bit_array.to_string(request.body) {
        Error(Nil) -> Error(#(400, "The form is not UTF-8 text."))
        Ok(text) ->
          case url.parse_query(text) {
            Ok(form) -> Ok(form)
            Error(Nil) -> Error(#(400, "The form has a broken %-escape."))
          }
      }
  }
}

/// The changes the pages can ask for, by address.
fn change(db: Connection, path: String, form: List(#(String, String))) -> Response {
  case url.path_segments(path) {
    Ok(["projects", name, "sources", reference, "artifacts"]) -> from_selection(db, name, reference, form)
    Ok(["projects", name, "compositions", reference, "move"]) -> move(db, name, reference, form)
    Ok(["projects", name, "author"]) -> author_add(db, name, form)
    Ok(["projects", name, "author", reference, "change"]) -> author_change(db, name, reference, form)
    Ok(["projects", name, "author", reference, "remove"]) -> author_remove(db, name, reference, form)
    Ok(_) -> error_page(404, "Nothing can be changed at this address.")
    Error(Nil) -> error_page(400, "The address has a broken %-escape.")
  }
}

fn field(form: List(#(String, String)), name: String) -> Result(String, Response) {
  case list.key_find(form, name) {
    Ok(value) -> Ok(value)
    Error(Nil) -> Error(error_page(400, "The form has no " <> name <> "."))
  }
}

fn number_field(form: List(#(String, String)), name: String) -> Result(Int, Response) {
  use text <- result.try(field(form, name))
  case int.parse(string.trim(text)) {
    Ok(n) -> Ok(n)
    Error(Nil) -> Error(error_page(400, name <> " is a whole number, not " <> text))
  }
}

fn respond(outcome: Result(Response, Response)) -> Response {
  case outcome {
    Ok(r) | Error(r) -> r
  }
}

fn or_failure(found: Result(a, Failure)) -> Result(a, Response) {
  result.map_error(found, failure_page)
}

fn see_other(location: String) -> Response {
  glust_http.Response(
    303,
    [#("location", location), #("content-type", "text/html; charset=utf-8")],
    bit_array.from_string(layout("Done", "<p><a href=\"" <> url.escape_html(location) <> "\">Go on</a>.</p>")),
  )
}

/// N7.4: a new artifact whose text is the selected part of one message, with
/// a span that says where it came from. The core checks that the quote is in
/// that message exactly once.
fn from_selection(db: Connection, name: String, reference: String, form: List(#(String, String))) -> Response {
  respond({
    use project <- result.try(or_failure(service.find_project(db, name)))
    use found <- result.try(or_failure(service.find_source(db, project, reference)))
    use message <- result.try(number_field(form, "message"))
    use code <- result.try(field(form, "kind"))
    use kind <- result.try(result.map_error(kinds.parse_kind(code), fn(m) { error_page(400, m) }))
    use title <- result.try(field(form, "title"))
    use quote <- result.try(field(form, "quote"))
    // Browsers send a textarea's line breaks as CR LF; a pasted selection
    // often ends with one.
    let quote = string.trim(string.replace(quote, "\r\n", "\n"))
    use _ <- result.try(case string.trim(title), quote {
      "", _ -> Error(error_page(400, "Give the new artifact a title."))
      _, "" -> Error(error_page(400, "Select or paste the part of the message to keep."))
      _, _ -> Ok(Nil)
    })
    let input =
      artifact.NewArtifact(kind, string.trim(title), "", kinds.Unverified, kinds.NotApplicable, [], [], details.none())
    let ask =
      service.SpanAsk(source.alias(found), span.Request(Some(message), option.None, option.None, Some(quote), option.None))
    use #(made, _, _) <- result.try(
      or_failure(service.capture_with_spans(db, project, input, [ask], service.context(kinds.Author))),
    )
    Ok(see_other(artifact_href(project.name, made)))
  })
}

/// N7.5: move one item of a composition. The form carries the version the
/// page showed; if the composition changed since, nothing is moved.
fn move(db: Connection, name: String, reference: String, form: List(#(String, String))) -> Response {
  respond({
    use project <- result.try(or_failure(service.find_project(db, name)))
    use c <- result.try(or_failure(service.find_composition(db, project, reference)))
    use version <- result.try(number_field(form, "version"))
    use from <- result.try(number_field(form, "from"))
    use to <- result.try(number_field(form, "to"))
    use _ <- result.try(case version == c.version {
      True -> Ok(Nil)
      False ->
        Error(error_page(
          409,
          "This composition changed since the page was shown (it is now version "
            <> int.to_string(c.version)
            <> "). Reload the page and try again.",
        ))
    })
    let alias = composition.alias(c)
    use _ <- result.try(
      or_failure(service.change_composition(db, project, alias, service.MoveItem(from, to), service.context(kinds.Author))),
    )
    Ok(see_other(project_href(project.name) <> "/compositions/" <> alias <> "#i" <> int.to_string(to)))
  })
}

/// N9.3: the author records a preference, intention or constraint.
fn author_add(db: Connection, name: String, form: List(#(String, String))) -> Response {
  respond({
    use project <- result.try(or_failure(service.find_project(db, name)))
    use kind <- result.try(field(form, "kind"))
    use item_text <- result.try(field(form, "text"))
    let scope = result.unwrap(list.key_find(form, "scope"), "")
    use made <- result.try(
      or_failure(service.record_author_item(db, project, kind, form_text(item_text), scope, service.context(kinds.Author))),
    )
    Ok(see_other(author_href(project.name) <> "#" <> author.alias(made)))
  })
}

/// The form carries the revision the page showed; if the item changed
/// since, nothing is changed.
fn author_current(db: Connection, project: Project, reference: String, form: List(#(String, String))) -> Result(author.Item, Response) {
  use item <- result.try(or_failure(service.find_author_item(db, project, reference)))
  use revision <- result.try(number_field(form, "revision"))
  case revision == item.revision {
    True -> Ok(item)
    False ->
      Error(error_page(
        409,
        author.alias(item)
          <> " changed since the page was shown (it is now revision "
          <> int.to_string(item.revision)
          <> "). Reload the page and try again.",
      ))
  }
}

fn author_change(db: Connection, name: String, reference: String, form: List(#(String, String))) -> Response {
  respond({
    use project <- result.try(or_failure(service.find_project(db, name)))
    use item <- result.try(author_current(db, project, reference, form))
    use kind <- result.try(field(form, "kind"))
    use item_text <- result.try(field(form, "text"))
    use scope <- result.try(field(form, "scope"))
    use changed <- result.try(
      or_failure(service.change_author_item(
        db,
        project,
        author.alias(item),
        Some(kind),
        Some(form_text(item_text)),
        Some(scope),
        service.context(kinds.Author),
      )),
    )
    Ok(see_other(author_href(project.name) <> "#" <> author.alias(changed)))
  })
}

fn author_remove(db: Connection, name: String, reference: String, form: List(#(String, String))) -> Response {
  respond({
    use project <- result.try(or_failure(service.find_project(db, name)))
    use item <- result.try(author_current(db, project, reference, form))
    use reason <- result.try(field(form, "reason"))
    use removed <- result.try(
      or_failure(service.remove_author_item(db, project, author.alias(item), reason, service.context(kinds.Author))),
    )
    Ok(see_other(author_href(project.name) <> "#" <> author.alias(removed)))
  })
}

/// Browsers send a textarea's line breaks as CR LF.
fn form_text(value: String) -> String {
  string.replace(value, "\r\n", "\n")
}

// Pages (pure) ----------------------------------------------------------------

/// N9.3, FR-WEB-002: the author model, with forms to add, change and
/// remove items when the browser holds the key. Removed items are listed
/// apart, with their reason; they cannot be changed.
pub fn author_page(project: Project, items: List(author.Item), agents_may_read: Bool, writes: Writes) -> String {
  let #(removed, current) = list.partition(items, author.is_removed)
  let kind_choice = fn(selected: author.ItemKind) {
    choice("kind", "Kind", list.map(author.all_kinds(), author.kind_code), author.kind_code(selected))
  }
  let editor = fn(item: author.Item) {
    case writes {
      Unlocked(key) ->
        "<details><summary>Change or remove</summary><form method=\"post\" action=\""
        <> author_href(project.name)
        <> "/"
        <> author.alias(item)
        <> "/change\">"
        <> hidden("key", key)
        <> hidden("revision", int.to_string(item.revision))
        <> "<p>"
        <> kind_choice(item.kind)
        <> " <label>Scope <input name=\"scope\" value=\""
        <> url.escape_html(item.scope)
        <> "\"></label></p><p><label>Text<br><textarea name=\"text\" rows=\"3\" cols=\"60\" required>"
        <> url.escape_html(item.text)
        <> "</textarea></label></p><p><button>Save</button></p></form><form method=\"post\" action=\""
        <> author_href(project.name)
        <> "/"
        <> author.alias(item)
        <> "/remove\">"
        <> hidden("key", key)
        <> hidden("revision", int.to_string(item.revision))
        <> "<p><label>Reason <input name=\"reason\" required></label> <button>Remove</button></p></form></details>"
      _ -> ""
    }
  }
  let card = fn(item: author.Item) {
    let scope = case item.scope {
      "" -> "the whole work"
      s -> url.escape_html(s)
    }
    "<div class=\"card\" id=\""
    <> author.alias(item)
    <> "\"><h2>"
    <> author.alias(item)
    <> " <small>"
    <> author.kind_words(item.kind)
    <> ", for "
    <> scope
    <> ", revision "
    <> int.to_string(item.revision)
    <> "</small></h2>"
    <> paragraphs(item.text)
    <> case item.removed {
      Some(why) -> "<p><small>Removed: " <> url.escape_html(why) <> "</small></p>"
      option.None -> editor(item)
    }
    <> "</div>"
  }
  let adder = case writes {
    Unlocked(key) ->
      "<h2>Add</h2><form method=\"post\" action=\""
      <> author_href(project.name)
      <> "\">"
      <> hidden("key", key)
      <> "<p>"
      <> kind_choice(author.Preference)
      <> " <label>Scope <input name=\"scope\" placeholder=\"empty for the whole work\"></label></p>"
      <> "<p><label>Text<br><textarea name=\"text\" rows=\"3\" cols=\"60\" required></textarea></label></p>"
      <> "<p><button>Add</button></p></form>"
    Locked -> "<p><small>" <> locked_note <> "</small></p>"
    ReadOnly -> ""
  }
  let privacy_line =
    "<p><small>"
    <> url.escape_html(privacy.state_words(agents_may_read))
    <> ". Change it with <code>nabokov privacy</code>.</small></p>"
  layout(
    "Author model - " <> project.name,
    back_to(project)
      <> "<h1>Author model</h1><p>What you have confirmed about the work: preferences, intentions and constraints. Only you change them; an AI tool can read them but not write them.</p>"
      <> privacy_line
      <> case current {
        [] -> "<p>No preferences, intentions or constraints yet.</p>"
        _ -> string.concat(list.map(current, card))
      }
      <> adder
      <> case removed {
        [] -> ""
        _ -> "<h2>Removed</h2>" <> string.concat(list.map(removed, card))
      },
  )
}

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
      <> "/context\">Context inspector</a> · <a href=\""
      <> project_href(project.name)
      <> "/canon\">Canon</a> · <a href=\""
      <> project_href(project.name)
      <> "/timeline\">Timeline</a> · <a href=\""
      <> project_href(project.name)
      <> "/codex\">Codex</a> · <a href=\""
      <> project_href(project.name)
      <> "/author\">Author model</a></p>"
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
pub fn source_page(
  project: Project,
  s: Source,
  messages: option.Option(List(store.StoredMessage)),
  writes: Writes,
) -> String {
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
          <> selection_form(project, s, m.position, writes)
          <> "</section>"
        }),
      )
      <> case writes {
        Unlocked(_) -> selection_script
        Locked -> "<p><small>" <> locked_note <> "</small></p>"
        ReadOnly -> ""
      }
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

const locked_note = "To make changes from these pages, open the address that nabokov serve printed when it started (it ends with ?key=...)."

/// N7.4: under each message, a form that makes an artifact from part of it.
fn selection_form(project: Project, s: Source, position: Int, writes: Writes) -> String {
  case writes {
    Unlocked(key) ->
      "<details><summary>Make an artifact from part of this message</summary><form method=\"post\" action=\""
      <> source_href(project.name, s)
      <> "/artifacts\">"
      <> hidden("key", key)
      <> hidden("message", int.to_string(position))
      <> "<p><label>The part to keep (select it above, or paste it)<br><textarea name=\"quote\" rows=\"3\" cols=\"60\" required></textarea></label></p>"
      <> "<p><label>Title <input name=\"title\" required></label> "
      <> choice("kind", "Kind", list.map(kinds.all_kinds(), kinds.kind_code), kinds.kind_code(kinds.Idea))
      <> " <button>Make artifact</button></p></form></details>"
    _ -> ""
  }
}

/// Selecting text in a message opens that message's form with the text in
/// it. The text is only copied into the page's own form; nothing is sent
/// until the button is pressed.
const selection_script = "<script>function take(){var s=document.getSelection();if(!s||s.isCollapsed)return;var n=s.anchorNode,e=n.nodeType==1?n:n.parentElement,m=e&&e.closest('section[id^=m]');if(!m||e.closest('form'))return;var d=m.querySelector('details');if(!d)return;d.open=true;d.querySelector('textarea').value=s.toString().trim();}document.addEventListener('mouseup',take);document.addEventListener('keyup',take);</script>"

fn hidden(name: String, value: String) -> String {
  "<input type=\"hidden\" name=\"" <> name <> "\" value=\"" <> url.escape_html(value) <> "\">"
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
pub fn composition_page(project: Project, c: Composition, views: List(service.ItemView), writes: Writes) -> String {
  let count = list.length(views)
  // N7.5: buttons that move an item one place up or down.
  let mover = fn(v: service.ItemView, to: Int, label: String, sign: String) {
    case writes {
      Unlocked(key) if to >= 1 && to <= count ->
        " <form class=\"move\" method=\"post\" action=\""
        <> project_href(project.name)
        <> "/compositions/"
        <> composition.alias(c)
        <> "/move\">"
        <> hidden("key", key)
        <> hidden("version", int.to_string(c.version))
        <> hidden("from", int.to_string(v.position))
        <> hidden("to", int.to_string(to))
        <> "<button aria-label=\""
        <> label
        <> "\" title=\""
        <> label
        <> "\">"
        <> sign
        <> "</button></form>"
      _ -> ""
    }
  }
  let state = fn(v: service.ItemView) {
    case v.item.child, v.item.pin {
      Some(_), _ -> "a composition"
      option.None, option.None -> "latest, revision " <> int.to_string(v.shown_revision)
      option.None, Some(r) if r == v.latest_revision -> "pinned to revision " <> int.to_string(r)
      option.None, Some(r) -> "pinned to revision " <> int.to_string(r) <> " of " <> int.to_string(v.latest_revision)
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
          <> "</small>"
          <> mover(v, v.position - 1, "Move up", "&uarr;")
          <> mover(v, v.position + 1, "Move down", "&darr;")
          <> "</li>"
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
        <> case v.item.child {
          Some(_) -> "/compositions/"
          option.None -> "/artifacts/"
        }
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
      <> case writes, views {
        Locked, [_, _, ..] -> "<p><small>" <> locked_note <> "</small></p>"
        _, _ -> ""
      }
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

/// The approved canon, then every canon decision and refused change, oldest
/// first, with who made it and why (FR-CAN-006).
pub fn canon_page(project: Project, approved: List(Artifact), decisions: List(store.CanonDecision)) -> String {
  let canon = case approved {
    [] -> "<p>No approved material yet.</p>"
    _ -> "<p>" <> plural(list.length(approved), "approved artifact") <> ".</p>" <> artifact_table(project, approved)
  }
  let history = case decisions {
    [] -> "<p>No canon decisions yet.</p>"
    _ ->
      "<table><tr><th>When</th><th>Who</th><th>Artifact</th><th>Change</th><th>Reason</th></tr>"
      <> string.concat(
        list.map(decisions, fn(d) {
          let outcome = case d.refusal {
            Some(why) -> "<br><small>Refused: " <> url.escape_html(why) <> "</small>"
            option.None -> ""
          }
          "<tr><td>"
          <> url.escape_html(string.slice(d.occurred_at, 0, 16) |> string.replace("T", " "))
          <> "</td><td>"
          <> url.escape_html(d.actor)
          <> "</td><td><a href=\""
          <> project_href(project.name)
          <> "/artifacts/"
          <> d.alias
          <> "\">"
          <> d.alias
          <> "</a> "
          <> url.escape_html(d.title)
          <> "</td><td>"
          <> url.escape_html(d.from)
          <> " → "
          <> url.escape_html(d.to)
          <> outcome
          <> "</td><td>"
          <> url.escape_html(d.reason)
          <> "</td></tr>"
        }),
      )
      <> "</table>"
  }
  layout(
    project.name <> " canon",
    back_to(project) <> "<h1>Canon</h1>" <> canon <> "<h2>Decisions</h2>" <> history,
  )
}

/// Dated material from every world in time order, with a form to keep one
/// world or what concerns one entity (spec 31.6).
pub fn timeline_page(
  project: Project,
  wanted: service.TimelineQuery,
  entities: List(Entity),
  entries: List(timeline.Entry),
) -> String {
  let option_of = fn(value: String, shown: String, current: String) {
    let selected = case value == current {
      True -> " selected"
      False -> ""
    }
    "<option value=\"" <> url.escape_html(value) <> "\"" <> selected <> ">" <> url.escape_html(shown) <> "</option>"
  }
  let holders = list.filter(entities, fn(e) { e.kind == entity.Character || e.kind == entity.Person })
  let worlds =
    list.flatten([
      [
        #("", "every world but the possible ones"),
        #("real", "real"),
        #("fictional", "fictional"),
        #("reader", "what the reader knows"),
      ],
      list.map(holders, fn(e) { #("belief:" <> entity.alias(e), e.name <> "'s beliefs") }),
    ])
  let typed_world = case list.any(worlds, fn(w) { w.0 == wanted.world }) {
    True -> []
    False -> [#(wanted.world, wanted.world)]
  }
  let form =
    "<form method=\"get\" action=\""
    <> project_href(project.name)
    <> "/timeline\"><p><select name=\"world\" aria-label=\"World\">"
    <> string.concat(list.map(list.append(worlds, typed_world), fn(w) { option_of(w.0, w.1, wanted.world) }))
    <> "</select> <select name=\"entity\" aria-label=\"Character\">"
    <> option_of("", "anyone", wanted.entity)
    <> string.concat(list.map(entities, fn(e) { option_of(entity.alias(e), e.name, wanted.entity) }))
    <> "</select> <label><input type=\"checkbox\" name=\"possible\" value=\"yes\""
    <> case wanted.with_possible {
      True -> " checked"
      False -> ""
    }
    <> "> with possible worlds</label> <button>Show</button></p></form>"
  let rows = case entries {
    [] -> "<p>Nothing dated here yet.</p>"
    _ ->
      "<table><tr><th>When</th><th>World</th><th>What</th><th>Status</th></tr>"
      <> string.concat(
        list.map(entries, fn(e) {
          let what = case e.origin {
            timeline.FromArtifact ->
              "<a href=\"" <> project_href(project.name) <> "/artifacts/" <> e.alias <> "\">" <> e.alias <> "</a> "
            _ -> "<small>" <> e.alias <> "</small> "
          }
          "<tr><td>"
          <> url.escape_html(e.when)
          <> "</td><td>"
          <> url.escape_html(e.world_shown)
          <> "</td><td>"
          <> what
          <> url.escape_html(e.label)
          <> "</td><td>"
          <> kinds.epistemic_code(e.status)
          <> "</td></tr>"
        }),
      )
      <> "</table>"
  }
  layout(
    project.name <> " timeline",
    back_to(project)
      <> "<h1>Timeline</h1>"
      <> form
      <> "<p>"
      <> plural(list.length(entries), "dated item")
      <> ", earliest first.</p>"
      <> rows,
  )
}

/// The codex: the project's entities, of one kind or matching some words
/// (FR-WEB-002, spec 31.5). A search hit shows the name that matched.
pub fn codex_page(project: Project, kind: String, words: String, shown: List(#(Entity, String))) -> String {
  let form =
    "<form method=\"get\" action=\""
    <> project_href(project.name)
    <> "/codex\"><p><input name=\"q\" aria-label=\"Name\" placeholder=\"Name or alias\" value=\""
    <> url.escape_html(words)
    <> "\"> "
    <> choice("kind", "Kind", ["", ..list.map(entity.all_kinds(), entity.kind_code)], kind)
    <> " <button>Show</button></p></form>"
  let rows = case shown {
    [] -> "<p>No entities here yet.</p>"
    _ ->
      "<table><tr><th>Ref</th><th>Kind</th><th>Name</th><th>World</th><th>Also</th></tr>"
      <> string.concat(
        list.map(shown, fn(pair) {
          let #(e, matched) = pair
          let also = case matched {
            "" -> list.map(e.names, fn(n) { n.value }) |> string.join(", ")
            m if m == e.name -> list.map(e.names, fn(n) { n.value }) |> string.join(", ")
            m -> "matched: " <> m
          }
          "<tr><td><a href=\""
          <> entity_href(project.name, e)
          <> "\">"
          <> entity.alias(e)
          <> "</a></td><td>"
          <> entity.kind_code(e.kind)
          <> "</td><td>"
          <> url.escape_html(e.name)
          <> "</td><td>"
          <> entity.reality_code(e.reality)
          <> "</td><td>"
          <> url.escape_html(also)
          <> "</td></tr>"
        }),
      )
      <> "</table>"
  }
  layout(
    project.name <> " codex",
    back_to(project)
      <> "<h1>Codex</h1>"
      <> form
      <> "<p>"
      <> case list.length(shown) {
        1 -> "1 entity"
        n -> int.to_string(n) <> " entities"
      }
      <> ".</p>"
      <> rows,
  )
}

fn entity_detail(db: Connection, project: Project, reference: String) -> Result(String, Failure) {
  use e <- result.try(service.find_entity(db, project, reference))
  use mentions <- result.try(service.mentions_of(db, project, e))
  use base <- result.try(case e.based_on {
    option.None -> Ok(option.None)
    Some(id) -> service.find_entity(db, project, id) |> result.map(Some)
  })
  use relations <- result.try(
    service.list_relationships(db, project, service.RelationshipQuery(entity.alias(e), "", "", False, False))
    |> result.then(fn(found) { list.try_map(found, fn(r) { service.relationship_line(db, project, r) }) }),
  )
  use statements <- result.try(
    service.list_statements(db, project, service.StatementQuery(entity.alias(e), "", "", "", False, False))
    |> result.then(fn(found) { list.try_map(found, fn(st) { service.statement_line(db, project, st) }) }),
  )
  use counts <- result.try(service.world_counts(db, project, entity.alias(e)))
  let possible = list.filter_map(counts, fn(c) {
    case c.possible {
      True -> Ok(c.world)
      False -> Error(Nil)
    }
  })
  Ok(entity_page(project, e, base, mentions, relations, statements, possible))
}

/// One entity: its names, what it is based on, where it is mentioned, and
/// its current relationships and statements, each as one line.
pub fn entity_page(
  project: Project,
  e: Entity,
  base: option.Option(Entity),
  mentions: List(#(Artifact, String)),
  relations: List(String),
  statements: List(String),
  possible: List(String),
) -> String {
  let facts =
    "<dl><dt>Kind</dt><dd>"
    <> entity.kind_code(e.kind)
    <> "</dd><dt>World</dt><dd>"
    <> entity.reality_code(e.reality)
    <> "</dd>"
    <> case base {
      Some(b) ->
        "<dt>Based on</dt><dd><a href=\""
        <> entity_href(project.name, b)
        <> "\">"
        <> entity.alias(b)
        <> "</a> "
        <> url.escape_html(b.name)
        <> "</dd>"
      option.None -> ""
    }
    <> case e.notes {
      "" -> ""
      n -> "<dt>Notes</dt><dd>" <> url.escape_html(n) <> "</dd>"
    }
    <> "</dl>"
  let names =
    section("Other names", e.names, fn(n) {
      url.escape_html(n.value) <> " <small>" <> string.replace(entity.name_kind_code(n.kind), "_", " ") <> "</small>"
    })
  let mentioned =
    section("Mentioned in", mentions, fn(pair) {
      let #(a, via) = pair
      "<a href=\""
      <> artifact_href(project.name, a)
      <> "\">"
      <> artifact.alias(a)
      <> "</a> "
      <> url.escape_html(a.title)
      <> " <small>("
      <> url.escape_html(via)
      <> ")</small>"
    })
  let line = fn(l) { "<code>" <> url.escape_html(l) <> "</code>" }
  layout(
    e.name <> " - " <> project.name,
    "<p><a href=\""
      <> project_href(project.name)
      <> "/codex\">Codex</a></p><h1>"
      <> url.escape_html(e.name)
      <> " <small>"
      <> entity.alias(e)
      <> "</small></h1>"
      <> facts
      <> names
      <> mentioned
      <> section("Relationships", relations, line)
      <> section("Statements", statements, line)
      <> case possible {
        [] -> ""
        _ ->
          "<p>Also in possible worlds, which canon views leave out: "
          <> string.join(
            list.map(possible, fn(name) {
              "<a href=\""
              <> project_href(project.name)
              <> "/timeline?world="
              <> url.encode(name)
              <> "&amp;entity="
              <> entity.alias(e)
              <> "\">"
              <> url.escape_html(name)
              <> "</a>"
            }),
            ", ",
          )
          <> ".</p>"
      }
      <> "<p><a href=\""
      <> project_href(project.name)
      <> "/timeline?entity="
      <> entity.alias(e)
      <> "\">On the timeline</a></p>",
  )
}

fn entity_href(project: String, e: Entity) -> String {
  project_href(project) <> "/codex/" <> entity.alias(e)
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
  <> ".card{border:1px solid #ddd;border-radius:6px;padding:0 1em;margin:1em 0}.card h2{font-size:1.1em}form.move{display:inline}pre{white-space:pre-wrap;background:#f6f6f6;padding:1em}</style></head><body>"
  <> body
  <> "</body></html>"
}

fn home_link() -> String {
  "<p><a href=\"/\">All projects</a></p>"
}

fn author_href(project: String) -> String {
  project_href(project) <> "/author"
}

fn project_href(name: String) -> String {
  "/projects/" <> url.encode(name)
}

fn artifact_href(project: String, a: Artifact) -> String {
  project_href(project) <> "/artifacts/" <> artifact.alias(a)
}
