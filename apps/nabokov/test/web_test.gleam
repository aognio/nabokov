import gleam/bit_array
import gleam/option.{None, Some}
import gleam/int
import gleam/list
import gleam/string
import glust_http
import glust_sqlite
import nabokov/service
import nabokov/store
import nabokov/web
import nabokov_core/artifact.{NewArtifact}
import nabokov_core/details
import nabokov_core/filter
import nabokov_core/composition
import nabokov_core/conversation
import nabokov_core/kinds
import nabokov_core/entity
import nabokov_core/source
import nabokov_core/link

fn get(db, path: String, query: String) -> #(Int, String) {
  let response = web.handle(db, glust_http.Request("GET", path, query, [], <<>>))
  let assert Ok(body) = bit_array.to_string(response.body)
  #(response.status, body)
}

fn sample() {
  let assert Ok(db) = store.open(":memory:")
  let ctx = service.context(kinds.Author)
  let assert Ok(project) = service.create_project(db, "Sea & Sky", service.context(kinds.Author))
  let assert Ok(#(dusk, _)) =
    service.capture(
      db,
      project,
      NewArtifact(kinds.SceneDraft, "Dusk <draft>", "The lamp fails.\n\nVera waits.", kinds.Unverified, kinds.NotApplicable, [], [], details.none()),
      ctx,
    )
  let assert Ok(#(idea, _)) =
    service.capture(
      db,
      project,
      NewArtifact(kinds.Idea, "Lamp as clock", "The keeper's lamp marks time.", kinds.Unverified, kinds.NotApplicable, [], [], details.none()),
      ctx,
    )
  let assert Ok(_) = service.link(db, dusk, link.InspiredBy, idea, "", kinds.Unverified, ctx)
  let assert Ok(_) =
    service.update(db, dusk, service.Changes(Some("Dusk"), Some("The lamp holds."), None, [], []), ctx)
  db
}

pub fn routes_test() {
  let assert web.Home = web.route("GET", "/")
  let assert web.ProjectPage("Sea & Sky") = web.route("GET", "/projects/Sea%20%26%20Sky")
  let assert web.ArtifactPage("Book", "SCN-000001") = web.route("GET", "/projects/Book/artifacts/SCN-000001")
  let assert web.NotFound = web.route("GET", "/projects")
  let assert web.MethodNotAllowed = web.route("POST", "/")
  let assert web.BadPath = web.route("GET", "/projects/%ZZ")
}

pub fn home_lists_projects_with_encoded_links_test() {
  let db = sample()
  let assert #(200, body) = get(db, "/", "")
  let assert True = string.contains(body, "<a href=\"/projects/Sea%20%26%20Sky\">Sea &amp; Sky</a> (2 artifacts)")
  let _ = glust_sqlite.close(db)
  Nil
}

pub fn project_page_lists_and_filters_test() {
  let db = sample()
  let assert #(200, all) = get(db, "/projects/Sea%20%26%20Sky", "")
  let assert True = string.contains(all, "2 artifacts.")
  let assert True = string.contains(all, "<td>Dusk</td>")
  let assert True = string.contains(all, "<td>Lamp as clock</td>")
  let assert #(200, ideas) = get(db, "/projects/Sea%20%26%20Sky", "kind=idea")
  let assert True = string.contains(ideas, "1 of 2 artifacts.")
  let assert False = string.contains(ideas, "<td>Dusk</td>")
  let assert True = string.contains(ideas, "<option value=\"idea\" selected>idea</option>")
  let assert #(400, _) = get(db, "/projects/Sea%20%26%20Sky", "kind=poem")
  let assert #(400, _) = get(db, "/projects/Sea%20%26%20Sky", "sort=size")
  let assert #(400, _) = get(db, "/projects/Sea%20%26%20Sky", "view=grid")
  let _ = glust_sqlite.close(db)
  Nil
}

pub fn search_shows_hits_test() {
  let db = sample()
  let assert #(200, body) = get(db, "/projects/Sea%20%26%20Sky", "q=keeper%27s+lamp")
  let assert True = string.contains(body, "IDE-000002")
  let assert True = string.contains(body, "value=\"keeper&#39;s lamp\"")
  let assert False = string.contains(body, "SCN-000001")
  let _ = glust_sqlite.close(db)
  Nil
}

pub fn artifact_page_shows_text_and_links_test() {
  let db = sample()
  let assert #(200, body) = get(db, "/projects/Sea%20%26%20Sky/artifacts/SCN-000001", "")
  let assert True = string.contains(body, "<h1>SCN-000001 Dusk</h1>")
  let assert True = string.contains(body, "<p>The lamp holds.</p>")
  let assert True = string.contains(body, "inspired_by <a href=\"/projects/Sea%20%26%20Sky/artifacts/IDE-000002\">IDE-000002</a>")
  let assert #(200, other) = get(db, "/projects/Sea%20%26%20Sky/artifacts/2", "")
  let assert True = string.contains(other, "inspired_by (from)")
  let _ = glust_sqlite.close(db)
  Nil
}

pub fn missing_things_are_404_test() {
  let db = sample()
  let assert #(404, _) = get(db, "/projects/Nowhere", "")
  let assert #(404, _) = get(db, "/projects/Sea%20%26%20Sky/artifacts/SCN-000009", "")
  let assert #(400, _) = get(db, "/projects/Sea%20%26%20Sky/artifacts/XYZ-1", "")
  let assert #(404, _) = get(db, "/elsewhere", "")
  let response = web.handle(db, glust_http.Request("POST", "/", "", [], <<"x">>))
  let assert 405 = response.status
  let assert Ok("GET") = glust_http.header(glust_http.Request("", "", "", response.headers, <<>>), "allow")
  let _ = glust_sqlite.close(db)
  Nil
}

pub fn old_revisions_can_be_shown_test() {
  let db = sample()
  let page = "/projects/Sea%20%26%20Sky/artifacts/SCN-000001"
  let assert #(200, current) = get(db, page, "")
  let assert True = string.contains(current, "<h2>Revisions</h2>")
  let assert True = string.contains(current, "<a href=\"" <> page <> "?revision=1\">1</a>")
  let assert #(200, old) = get(db, page, "revision=1")
  let assert True = string.contains(old, "<h1>SCN-000001 Dusk &lt;draft&gt;</h1>")
  let assert True = string.contains(old, "<p>The lamp fails.</p><p>Vera waits.</p>")
  let assert True = string.contains(old, "This is revision 1 of 2.")
  let assert #(404, _) = get(db, page, "revision=7")
  let assert #(400, _) = get(db, page, "revision=two")
  let assert #(200, two) = get(db, page, "revision=2")
  let assert False = string.contains(two, "This is revision")
  let _ = glust_sqlite.close(db)
  Nil
}

pub fn tags_sort_and_cards_test() {
  let db = sample()
  let ctx = service.context(kinds.Author)
  let assert Ok(project) = service.find_project(db, "Sea & Sky")
  let assert Ok(idea) = service.find(db, project, "2")
  let assert Ok(tag) = artifact.parse_tag("place:coast")
  let assert Ok(_) = service.update(db, idea, service.Changes(None, None, None, [tag], []), ctx)
  let assert #(200, tagged) = get(db, "/projects/Sea%20%26%20Sky", "tag=place%3Acoast")
  let assert True = string.contains(tagged, "1 of 2 artifacts.")
  let assert True = string.contains(tagged, "<td>Lamp as clock</td>")
  let assert #(400, _) = get(db, "/projects/Sea%20%26%20Sky", "tag=coast")
  let assert #(200, by_title) = get(db, "/projects/Sea%20%26%20Sky", "sort=title")
  let assert Ok(#(before, _)) = string.split_once(by_title, "Lamp as clock")
  let assert True = string.contains(before, "<td>Dusk</td>")
  let assert #(200, cards) = get(db, "/projects/Sea%20%26%20Sky", "view=cards")
  let assert True = string.contains(cards, "<article class=\"card\"><h2><a href=\"/projects/Sea%20%26%20Sky/artifacts/IDE-000002\">IDE-000002</a> Lamp as clock</h2>")
  let assert True = string.contains(cards, "<p>The keeper&#39;s lamp marks time.</p>")
  let _ = glust_sqlite.close(db)
  Nil
}

pub fn sort_by_title_ignores_case_test() {
  let db = sample()
  let assert Ok(project) = service.find_project(db, "Sea & Sky")
  let assert Ok(all) = service.list_artifacts(db, project, filter.everything())
  let assert ["Dusk", "Lamp as clock"] = list.map(web.sort(all, "title"), fn(a) { a.title })
  let assert [1, 2] = list.map(web.sort(all, "number"), fn(a) { a.number })
  let _ = glust_sqlite.close(db)
  Nil
}

pub fn sources_and_conversations_test() {
  let db = sample()
  let ctx = service.context(kinds.Author)
  let assert Ok(project) = service.find_project(db, "Sea & Sky")
  let assert Ok(_) =
    service.register_source(db, project, source.Draft("Tide <tables>", source.Book, "Ada Example", "1955", "", "Notes on tides."), ctx)
  let assert Ok(service.NewConversation(_)) =
    service.import_conversation(db, project, "Ana: Where is the lamp?\n\nBo: On the <hill>.\n", conversation.PlainText, "Talk", ctx)
  let assert #(200, list_page) = get(db, "/projects/Sea%20%26%20Sky/sources", "")
  let assert True = string.contains(list_page, "2 sources.")
  let assert True = string.contains(list_page, "<td>Tide &lt;tables&gt;</td><td>Ada Example</td>")
  let assert #(200, book) = get(db, "/projects/Sea%20%26%20Sky/sources/SRC-000001", "")
  let assert True = string.contains(book, "<p>Notes on tides.</p>")
  let assert False = string.contains(book, "<h2>Conversation</h2>")
  let assert #(200, talk) = get(db, "/projects/Sea%20%26%20Sky/sources/2", "")
  let assert True = string.contains(talk, "<section id=\"m2\"><h3>2. Bo<small></small></h3><p>On the &lt;hill&gt;.</p></section>")
  let assert #(404, _) = get(db, "/projects/Sea%20%26%20Sky/sources/SRC-000009", "")
  let _ = glust_sqlite.close(db)
  Nil
}

pub fn compositions_read_in_order_test() {
  let db = sample()
  let ctx = service.context(kinds.Author)
  let assert Ok(project) = service.find_project(db, "Sea & Sky")
  let assert Ok(c) = service.create_composition(db, project, "Chapter <one>", "chapter", "", ctx)
  let ref = composition.alias(c)
  let assert Ok(_) =
    service.change_composition(db, project, ref, service.AddItem("SCN-000001", composition.PinCurrent, "", None), ctx)
  let assert Ok(_) =
    service.change_composition(db, project, ref, service.AddItem("IDE-000002", composition.FollowLatest, "start here", Some(1)), ctx)
  let assert #(200, list_page) = get(db, "/projects/Sea%20%26%20Sky/compositions", "")
  let assert True = string.contains(list_page, "<td>Chapter &lt;one&gt;</td><td>2</td>")
  let assert #(200, page) = get(db, "/projects/Sea%20%26%20Sky/compositions/CMP-000001", "")
  let assert Ok(#(first, rest)) = string.split_once(page, "<section id=\"i1\">")
  let assert True = string.contains(first, "SCN-000001, pinned to revision 2</small>")
  let assert True = string.contains(rest, "<p><small>Note: start here</small></p><p>The keeper&#39;s lamp marks time.</p>")
  let assert Ok(#(_, second)) = string.split_once(rest, "<section id=\"i2\">")
  let assert True = string.contains(second, "<p>The lamp holds.</p>")
  let assert #(404, _) = get(db, "/projects/Sea%20%26%20Sky/compositions/CMP-000009", "")
  let _ = glust_sqlite.close(db)
  Nil
}

pub fn canon_page_shows_approved_and_decisions_test() {
  let db = sample()
  let assert web.CanonPage("Sea & Sky") = web.route("GET", "/projects/Sea%20%26%20Sky/canon")
  let assert #(200, empty) = get(db, "/projects/Sea%20%26%20Sky/canon", "")
  let assert True = string.contains(empty, "No approved material yet.")
  let assert True = string.contains(empty, "No canon decisions yet.")
  let assert Ok(project) = service.find_project(db, "Sea & Sky")
  let assert Ok(dusk) = service.find(db, project, "SCN-000001")
  let assert Error(_) =
    service.change_canon(db, dusk, kinds.Approved, "<agents> may not", service.context(kinds.Agent("researcher")))
  let assert Ok(_) = service.change_canon(db, dusk, kinds.Approved, "the opening", service.context(kinds.Author))
  let assert #(200, page) = get(db, "/projects/Sea%20%26%20Sky/canon", "")
  let assert True = string.contains(page, "1 approved artifact.")
  let assert True = string.contains(page, "&lt;agents&gt; may not")
  let assert True = string.contains(page, "<small>Refused: only the author can mark an artifact approved</small>")
  let assert True = string.contains(page, "<td>author</td>")
  let assert True = string.contains(page, "not_applicable → approved</td><td>the opening</td>")
  let assert #(200, project_page) = get(db, "/projects/Sea%20%26%20Sky", "")
  let assert True = string.contains(project_page, "/projects/Sea%20%26%20Sky/canon\">Canon</a>")
  let assert #(404, _) = get(db, "/projects/Nope/canon", "")
  let _ = glust_sqlite.close(db)
  Nil
}

pub fn timeline_filters_by_world_and_character_test() {
  let db = sample()
  let ctx = service.context(kinds.Author)
  let assert Ok(project) = service.find_project(db, "Sea & Sky")
  let dated = fn(title, code) {
    let assert Ok(d) = artifact.parse_dated(code)
    let assert Ok(#(a, _)) =
      service.capture(
        db,
        project,
        NewArtifact(kinds.Idea, title, "x", kinds.Unverified, kinds.NotApplicable, [], [d], details.none()),
        ctx,
      )
    a
  }
  let night = dated("The night <ferry>", "fictional:~1999")
  let _ = dated("Lamps automated", "historical:1990..1995")
  let assert Ok(vera) = service.create_entity(db, project, service.EntityAsk("character", "Vera", "fictional", [], "", None), ctx)
  let assert Ok(_) = service.create_entity(db, project, service.EntityAsk("location", "Grey Harbour", "fictional", [], "", None), ctx)
  let assert Ok(_) = service.mention_entity(db, project, "CHR-000001", artifact.alias(night), ctx)
  let assert Ok(_) =
    service.record_relationship(
      db,
      project,
      service.RelationshipAsk(..service.empty_relationship_ask(), subject: "CHR-000001", predicate: "lives_in", object: "LOC-000002", valid_from: "1998", valid_to: "2003"),
      ctx,
    )
  let assert web.TimelinePage("Sea & Sky") = web.route("GET", "/projects/Sea%20%26%20Sky/timeline")
  let path = "/projects/Sea%20%26%20Sky/timeline"
  let assert #(200, all) = get(db, path, "")
  let assert True = string.contains(all, "3 dated items, earliest first.")
  let assert Ok(#(_, after_lamps)) = string.split_once(all, "Lamps automated")
  let assert Ok(#(_, after_relation)) = string.split_once(after_lamps, "Vera lives_in Grey Harbour")
  let assert True = string.contains(after_relation, "The night &lt;ferry&gt;")
  let assert True = string.contains(all, "<option value=\"belief:CHR-000001\">Vera&#39;s beliefs</option>")
  let assert #(200, real) = get(db, path, "world=real")
  let assert True = string.contains(real, "1 dated item, earliest first.")
  let assert True = string.contains(real, "<option value=\"real\" selected>real</option>")
  let assert #(200, hers) = get(db, path, "entity=" <> entity_alias(vera))
  let assert True = string.contains(hers, "2 dated items")
  let assert False = string.contains(hers, "Lamps automated")
  let assert #(200, none) = get(db, path, "world=belief%3ACHR-000001")
  let assert True = string.contains(none, "Nothing dated here yet.")
  let assert #(400, _) = get(db, path, "world=mars")
  let assert #(404, _) = get(db, path, "entity=CHR-000009")
  let _ = glust_sqlite.close(db)
  Nil
}

fn entity_alias(e) -> String {
  entity.alias(e)
}

pub fn codex_browses_entities_test() {
  let db = sample()
  let ctx = service.context(kinds.Author)
  let assert Ok(project) = service.find_project(db, "Sea & Sky")
  let assert Ok(real) =
    service.create_entity(db, project, service.EntityAsk("person", "Ilse Weber", "real", [], "", None), ctx)
  let assert Ok(_) =
    service.create_entity(
      db,
      project,
      service.EntityAsk("character", "Ilse <W>", "fictional", [], "a keeper's daughter", Some(entity.alias(real))),
      ctx,
    )
  let assert Ok(_) = service.create_entity(db, project, service.EntityAsk("location", "Grey Harbour", "fictional", [], "", None), ctx)
  let assert Ok(_) = service.mention_entity(db, project, "CHR-000002", "SCN-000001", ctx)
  let assert Ok(_) =
    service.record_relationship(
      db,
      project,
      service.RelationshipAsk(..service.empty_relationship_ask(), subject: "CHR-000002", predicate: "lives_in", object: "LOC-000003"),
      ctx,
    )
  let assert web.CodexPage("Sea & Sky") = web.route("GET", "/projects/Sea%20%26%20Sky/codex")
  let assert web.EntityPage("Sea & Sky", "CHR-000002") = web.route("GET", "/projects/Sea%20%26%20Sky/codex/CHR-000002")
  let codex = "/projects/Sea%20%26%20Sky/codex"
  let assert #(200, all) = get(db, codex, "")
  let assert True = string.contains(all, "3 entities.")
  let assert True = string.contains(all, "<a href=\"/projects/Sea%20%26%20Sky/codex/CHR-000002\">CHR-000002</a></td><td>character</td><td>Ilse &lt;W&gt;</td><td>fictional</td>")
  let assert #(200, places) = get(db, codex, "kind=location")
  let assert True = string.contains(places, "1 entity.")
  let assert #(200, found) = get(db, codex, "q=ilse&kind=person")
  let assert True = string.contains(found, "1 entity.")
  let assert True = string.contains(found, "Ilse Weber")
  let assert #(400, _) = get(db, codex, "kind=dragon")
  let assert #(200, page) = get(db, codex <> "/CHR-000002", "")
  let assert True = string.contains(page, "<h1>Ilse &lt;W&gt; <small>CHR-000002</small></h1>")
  let assert True = string.contains(page, "<dt>Based on</dt><dd><a href=\"/projects/Sea%20%26%20Sky/codex/PER-000001\">PER-000001</a> Ilse Weber</dd>")
  let assert True = string.contains(page, "<dt>Notes</dt><dd>a keeper&#39;s daughter</dd>")
  let assert True = string.contains(page, "/artifacts/SCN-000001\">SCN-000001</a> Dusk")
  let assert True = string.contains(page, "<h2>Relationships</h2>")
  let assert True = string.contains(page, "lives_in LOC-000003 Grey Harbour")
  let assert True = string.contains(page, "/timeline?entity=CHR-000002\">On the timeline</a>")
  let assert #(404, _) = get(db, codex <> "/CHR-000009", "")
  let _ = glust_sqlite.close(db)
  Nil
}

pub fn context_inspector_test() {
  let db = sample()
  let assert #(200, empty) = get(db, "/projects/Sea%20%26%20Sky/context", "")
  let assert True = string.contains(empty, "<h1>Context inspector</h1>")
  let assert False = string.contains(empty, "<h2>Included</h2>")
  let assert #(200, built) = get(db, "/projects/Sea%20%26%20Sky/context", "objective=Write+the+dusk+scene&artifacts=SCN-000001")
  let assert True = string.contains(built, "IDE-000002</a></td><td>Lamp as clock</td><td>linked</td>")
  let assert True = string.contains(built, "SCN-000001</a></td><td>Dusk</td><td>asked for</td>")
  let assert True = string.contains(built, "<pre># Context package")
  let assert #(400, _) = get(db, "/projects/Sea%20%26%20Sky/context", "objective=x&depth=9")
  let assert #(400, _) = get(db, "/projects/Sea%20%26%20Sky/context", "objective=x&max_tokens=lots")
  let assert #(404, _) = get(db, "/projects/Sea%20%26%20Sky/context", "objective=x&artifacts=SCN-000009")
  let _ = glust_sqlite.close(db)
  Nil
}

// The pages that write (N7.4, N7.5) ----------------------------------------

const key = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"

fn ask(site: web.Site, method: String, path: String, query: String, headers: List(#(String, String)), body: String) -> #(Int, glust_http.Response) {
  let response =
    web.serve_request(site, glust_http.Request(method, path, query, [#("host", "127.0.0.1:8123"), ..headers], bit_array.from_string(body)))
  #(response.status, response)
}

fn unlocked() -> List(#(String, String)) {
  [#("cookie", "other=1; nabokov_key_8123=" <> key)]
}

fn form() -> List(#(String, String)) {
  [#("content-type", "application/x-www-form-urlencoded"), ..unlocked()]
}

fn location(response: glust_http.Response) -> String {
  let assert Ok(to) = glust_http.header(glust_http.Request("", "", "", response.headers, <<>>), "location")
  to
}

fn body_of(response: glust_http.Response) -> String {
  let assert Ok(text) = bit_array.to_string(response.body)
  text
}

pub fn the_key_unlocks_the_pages_test() {
  let db = sample()
  let site = web.Site(db, 8123, Some(key))
  // Only this server's own host name and port are answered.
  let response = web.serve_request(site, glust_http.Request("GET", "/", "", [#("host", "evil.example:8123")], <<>>))
  let assert 403 = response.status
  let response = web.serve_request(site, glust_http.Request("GET", "/", "", [#("host", "127.0.0.1:9999")], <<>>))
  let assert 403 = response.status
  // Every answer carries the guard headers.
  let assert #(200, home) = ask(site, "GET", "/", "", [], "")
  let assert Ok(policy) = glust_http.header(glust_http.Request("", "", "", home.headers, <<>>), "content-security-policy")
  let assert True = string.contains(policy, "frame-ancestors 'none'")
  // A wrong key is refused; the right one sets a cookie for this port.
  let assert #(403, _) = ask(site, "GET", "/", "key=nope", [], "")
  let assert #(303, taken) = ask(site, "GET", "/", "key=" <> key, [], "")
  let assert "/" = location(taken)
  let assert Ok(cookie) = glust_http.header(glust_http.Request("", "", "", taken.headers, <<>>), "set-cookie")
  let assert True = cookie == "nabokov_key_8123=" <> key <> "; HttpOnly; SameSite=Strict; Path=/"
  let _ = glust_sqlite.close(db)
  Nil
}

pub fn changes_need_the_cookie_the_form_key_and_the_same_origin_test() {
  let db = sample()
  let site = web.Site(db, 8123, Some(key))
  let path = "/projects/Sea%20%26%20Sky/compositions/CMP-000001/move"
  let fields = "key=" <> key <> "&version=1&from=1&to=2"
  let no_cookie = [#("content-type", "application/x-www-form-urlencoded")]
  let assert #(403, _) = ask(site, "POST", path, "", no_cookie, fields)
  let wrong_cookie = [#("cookie", "nabokov_key_9999=" <> key), ..no_cookie]
  let assert #(403, _) = ask(site, "POST", path, "", wrong_cookie, fields)
  let assert #(403, _) = ask(site, "POST", path, "", form(), "version=1&from=1&to=2")
  let assert #(403, _) = ask(site, "POST", path, "", form(), "key=nope&version=1&from=1&to=2")
  let assert #(403, _) = ask(site, "POST", path, "", [#("origin", "http://evil.example"), ..form()], fields)
  let assert #(403, _) = ask(site, "POST", path, "", [#("sec-fetch-site", "cross-site"), ..form()], fields)
  let assert #(415, _) = ask(site, "POST", path, "", unlocked(), fields)
  let assert #(405, _) = ask(site, "PUT", "/", "", [], "")
  // Read-only: no forms, and a POST is not allowed at all.
  let read_only = web.Site(db, 8123, None)
  let assert #(405, _) = ask(read_only, "POST", path, "", form(), fields)
  let response = web.serve_request(read_only, glust_http.Request("GET", "/", "", [#("host", "localhost:1")], <<>>))
  let assert 403 = response.status
  let response = web.serve_request(read_only, glust_http.Request("GET", "/", "", [#("host", "localhost:8123")], <<>>))
  let assert 200 = response.status
  let _ = glust_sqlite.close(db)
  Nil
}

pub fn make_an_artifact_from_a_selection_test() {
  let db = sample()
  let ctx = service.context(kinds.Author)
  let assert Ok(project) = service.find_project(db, "Sea & Sky")
  let assert Ok(service.NewConversation(_)) =
    service.import_conversation(db, project, "Ana: Where is the lamp?\n\nBo: On the <hill>, by the sea.\n", conversation.PlainText, "Talk", ctx)
  let site = web.Site(db, 8123, Some(key))
  let page = "/projects/Sea%20%26%20Sky/sources/SRC-000001"
  // Without the cookie the page says how to unlock it and shows no form.
  let assert #(200, locked) = ask(site, "GET", page, "", [], "")
  let assert False = string.contains(body_of(locked), "name=\"key\"")
  let assert True = string.contains(body_of(locked), "nabokov serve printed")
  let assert #(200, open) = ask(site, "GET", page, "", unlocked(), "")
  let assert True =
    string.contains(body_of(open), "<form method=\"post\" action=\"" <> page <> "/artifacts\"><input type=\"hidden\" name=\"key\" value=\"" <> key <> "\"><input type=\"hidden\" name=\"message\" value=\"2\">")
  let fields = "key=" <> key <> "&message=2&kind=idea&title=Hill+%3Clight%3E&quote=On+the+%3Chill%3E%2C%0D%0A"
  let assert #(303, made) = ask(site, "POST", page <> "/artifacts", "", form(), fields)
  let assert "/projects/Sea%20%26%20Sky/artifacts/IDE-000003" = location(made)
  let assert Ok(a) = service.find(db, project, "IDE-000003")
  let assert "Hill <light>" = a.title
  let assert "On the <hill>," = a.content
  let assert Ok([s]) = service.spans_of(db, a)
  let assert Some(_) = s.message_id
  let assert Some("On the <hill>,") = s.quote
  // A quote that is not in the message, or an empty title, changes nothing.
  let assert #(404, _) =
    ask(site, "POST", page <> "/artifacts", "", form(), "key=" <> key <> "&message=1&kind=idea&title=T&quote=hill")
  let assert #(400, _) =
    ask(site, "POST", page <> "/artifacts", "", form(), "key=" <> key <> "&message=2&kind=idea&title=+&quote=hill")
  let assert #(400, _) =
    ask(site, "POST", page <> "/artifacts", "", form(), "key=" <> key <> "&message=2&kind=poem&title=T&quote=hill")
  let assert Ok(3) = store.count_artifacts(db, project.id)
  let _ = glust_sqlite.close(db)
  Nil
}

pub fn move_a_composition_item_test() {
  let db = sample()
  let ctx = service.context(kinds.Author)
  let assert Ok(project) = service.find_project(db, "Sea & Sky")
  let assert Ok(c) = service.create_composition(db, project, "Chapter", "chapter", "", ctx)
  let ref = composition.alias(c)
  let assert Ok(_) = service.change_composition(db, project, ref, service.AddItem("SCN-000001", composition.FollowLatest, "", None), ctx)
  let assert Ok(c) = service.change_composition(db, project, ref, service.AddItem("IDE-000002", composition.FollowLatest, "", None), ctx)
  let site = web.Site(db, 8123, Some(key))
  let page = "/projects/Sea%20%26%20Sky/compositions/" <> ref
  let assert #(200, shown) = ask(site, "GET", page, "", unlocked(), "")
  let text = body_of(shown)
  // The first item can only go down and the last only up.
  let assert True = string.contains(text, "<input type=\"hidden\" name=\"version\" value=\"" <> int_text(c.version) <> "\">")
  let assert 1 = count(text, "aria-label=\"Move up\"")
  let assert 1 = count(text, "aria-label=\"Move down\"")
  let fields = "key=" <> key <> "&version=" <> int_text(c.version) <> "&from=2&to=1"
  let assert #(303, moved) = ask(site, "POST", page <> "/move", "", form(), fields)
  let assert True = location(moved) == page <> "#i1"
  let assert Ok(now) = service.find_composition(db, project, ref)
  let assert Ok(views) = service.view_composition(db, project, now)
  let assert ["IDE-000002", "SCN-000001"] = list.map(views, fn(v) { v.alias })
  // The same form again is out of date: nothing moves.
  let assert #(409, stale) = ask(site, "POST", page <> "/move", "", form(), fields)
  let assert True = string.contains(body_of(stale), "Reload the page")
  let fields = "key=" <> key <> "&version=" <> int_text(now.version) <> "&from=1&to=7"
  let assert #(404, _) = ask(site, "POST", page <> "/move", "", form(), fields)
  let _ = glust_sqlite.close(db)
  Nil
}

fn int_text(n: Int) -> String {
  int.to_string(n)
}

fn count(text: String, part: String) -> Int {
  list.length(string.split(text, part)) - 1
}

// N9.3, FR-WEB-002: the author model page adds, changes and removes items.
pub fn author_model_page_test() {
  let db = sample()
  let assert Ok(project) = service.find_project(db, "Sea & Sky")
  let page = "/projects/Sea%20%26%20Sky/author"
  // Read-only and locked pages show no forms.
  let assert #(200, empty) = ask(web.Site(db, 8123, None), "GET", page, "", [], "")
  let assert True = string.contains(body_of(empty), "No preferences, intentions or constraints yet.")
  let assert False = string.contains(body_of(empty), "<form")
  let site = web.Site(db, 8123, Some(key))
  let fields = "key=" <> key <> "&kind=constraint&scope=part+two&text=No+one+%3Csurvives%3E%0D%0Athe+ferry"
  let assert #(303, added) = ask(site, "POST", page, "", form(), fields)
  let assert True = location(added) == page <> "#AUT-000001"
  let assert Ok(item) = service.find_author_item(db, project, "1")
  // The model squashes whitespace, line breaks included.
  let assert "No one <survives> the ferry" = item.text
  let assert "part two" = item.scope
  let assert #(200, shown) = ask(site, "GET", page, "", unlocked(), "")
  let text = body_of(shown)
  let assert True = string.contains(text, "No one &lt;survives&gt; the ferry")
  let assert 3 = count(text, "<form method=\"post\"")
  // Change it; the same form again is out of date.
  let change = "key=" <> key <> "&revision=1&kind=constraint&scope=&text=Only+the+keeper+survives"
  let assert #(303, _) = ask(site, "POST", page <> "/AUT-000001/change", "", form(), change)
  let assert Ok(item) = service.find_author_item(db, project, "1")
  let assert #("Only the keeper survives", "", 2) = #(item.text, item.scope, item.revision)
  let assert #(409, stale) = ask(site, "POST", page <> "/AUT-000001/change", "", form(), change)
  let assert True = string.contains(body_of(stale), "Reload the page")
  let assert #(400, _) =
    ask(site, "POST", page, "", form(), "key=" <> key <> "&kind=wish&text=x")
  // Remove keeps it, listed apart, with no form.
  let assert #(303, _) =
    ask(site, "POST", page <> "/AUT-000001/remove", "", form(), "key=" <> key <> "&revision=2&reason=changed+my+mind")
  let assert #(200, after) = ask(site, "GET", page, "", unlocked(), "")
  let text = body_of(after)
  let assert True = string.contains(text, "<h2>Removed</h2>")
  let assert True = string.contains(text, "Removed: changed my mind")
  let assert 1 = count(text, "<form method=\"post\"")
  let _ = glust_sqlite.close(db)
  Nil
}

// Remote mode (N13.3): the limit on asks counts the address the proxy
// added last, never one a client wrote in front of it.
pub fn client_of_takes_the_proxys_address_test() {
  let request = fn(headers) { glust_http.Request("POST", "/sign-in", "", headers, <<>>) }
  let assert "local" = web.client_of(request([]))
  let assert "203.0.113.9" = web.client_of(request([#("x-forwarded-for", "203.0.113.9")]))
  let assert "203.0.113.9" = web.client_of(request([#("x-forwarded-for", "10.0.0.1, 203.0.113.9")]))
  let assert "local" = web.client_of(request([#("x-forwarded-for", " ")]))
}
