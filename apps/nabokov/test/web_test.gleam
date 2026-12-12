import gleam/bit_array
import gleam/option.{None, Some}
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
  let assert Ok(project) = service.create_project(db, "Sea & Sky")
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
