import gleam/list
import gleam/string
import nabokov_core/artifact.{NewArtifact, Tag}
import nabokov_core/details
import nabokov_core/event.{Context}
import nabokov_core/export.{Entry, Summary}
import nabokov_core/json
import nabokov_core/kinds.{Author, NotApplicable, SceneDraft, Unverified}

// Synthetic demo text only.
fn scene(content: String) {
  let ctx = Context(Author, "2026-12-11T12:00:00Z", "c1")
  let draft =
    NewArtifact(
      kind: SceneDraft,
      title: "Dusk \"at sea\"",
      content: content,
      epistemic: Unverified,
      canon: NotApplicable,
      tags: [Tag("place", "tower")],
      dates: [],
      details: details.none(),
    )
  let assert Ok(#(a, _)) = artifact.capture(ctx, "p1", 2, draft, "a1", "h1", "e1")
  a
}

pub fn artifact_file_has_front_matter_then_text_test() {
  let a = scene("The lamp fails.\n---\nGulls.")
  let assert "artifacts/SCN-000002.md" = export.artifact_path(a)
  let text = export.artifact_markdown(a)
  let assert True = string.starts_with(text, "---\nid: \"a1\"\n")
  // Values are JSON, which YAML reads the same way; quotes are escaped.
  let assert True = string.contains(text, "\ntitle: \"Dusk \\\"at sea\\\"\"\n")
  let assert True = string.contains(text, "\ntags: [\"place:tower\"]\n")
  let assert False = string.contains(text, "\ncontent:")
  // The text follows the first closing line, even if it has its own "---".
  let assert True = string.ends_with(text, "\n---\n\nThe lamp fails.\n---\nGulls.\n")
}

pub fn manifest_lists_every_file_with_its_hash_test() {
  let s =
    Summary("p1", "Lamp", "2026-12-11T12:00:00Z", "nabokov 0.1.0", False, 2, 5, [
      Entry("events.jsonl", 9, "abc"),
      Entry("artifacts/SCN-000002.md", 1, "def"),
    ])
  let m = json.to_string(export.manifest(s))
  let assert True = string.starts_with(m, "{\"format\":\"nabokov-export\",\"format_version\":1,")
  let assert True = string.contains(m, "\"include_private\":false,\"private_artifacts_left_out\":2,\"artifacts\":5,")
  let assert True = string.contains(m, "{\"path\":\"events.jsonl\",\"records\":9,\"sha256\":\"abc\"}")
  let r = export.readme(s)
  let assert True = string.contains(r, "(9).")
  let assert True = string.contains(r, "left out: 2 private artifacts")
}

pub fn every_record_file_is_listed_test() {
  let assert 11 = list.length(export.record_files())
  let assert True = list.all(export.record_files(), fn(f) { string.ends_with(f, ".jsonl") })
}
