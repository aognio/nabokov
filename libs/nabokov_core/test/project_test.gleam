import gleam/string
import nabokov_core/event.{Context}
import nabokov_core/json
import nabokov_core/kinds.{Author}
import nabokov_core/project

pub fn created_names_the_project_test() {
  let evt =
    project.created(Context(Author, "2026-12-14T23:00:00Z", "corr"), "p1", "my-novel", "My novel", "e1")
  let assert "ProjectCreated" = evt.event_type
  let assert "p1" = evt.project_id
  let assert "p1" = evt.aggregate_id
  let assert "corr" = evt.correlation_id
  let assert "{\"project_id\":\"p1\",\"slug\":\"my-novel\",\"name\":\"My novel\",\"created_at\":\"2026-12-14T23:00:00Z\"}" =
    json.to_string(evt.payload)
}

pub fn good_slugs_pass_test() {
  let assert Ok("novel") = project.check_slug("novel")
  let assert Ok("book-2") = project.check_slug("book-2")
  let assert Ok("2026") = project.check_slug("2026")
}

pub fn bad_slugs_are_refused_test() {
  let assert Error(_) = project.check_slug("")
  let assert Error(_) = project.check_slug("-novel")
  let assert Error(_) = project.check_slug("Novel")
  let assert Error(_) = project.check_slug("my novel")
  let assert Error(_) = project.check_slug("café")
  let assert Error(_) = project.check_slug("a/b")
  let assert Ok(_) = project.check_slug(repeat("a", 60))
  let assert Error(_) = project.check_slug(repeat("a", 61))
}

pub fn slug_of_a_name_test() {
  let assert Ok("my-novel") = project.slug_of("My novel")
  let assert Ok("sea-sky") = project.slug_of("Sea & Sky")
  let assert Ok("the-lighthouse") = project.slug_of("  The -- Lighthouse!  ")
  let assert Ok("caf") = project.slug_of("Café")
  let assert Error(Nil) = project.slug_of("Новелла")
  let assert Error(Nil) = project.slug_of("---")
}

pub fn slug_of_a_long_name_keeps_the_limit_test() {
  let assert Ok(slug) = project.slug_of(repeat("ab ", 40))
  let assert True = string.length(slug) <= 60
  let assert Ok(_) = project.check_slug(slug)
}

fn repeat(s: String, n: Int) -> String {
  case n {
    0 -> ""
    _ -> s <> repeat(s, n - 1)
  }
}
