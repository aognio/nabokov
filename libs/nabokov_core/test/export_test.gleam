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
    Summary("p1", "Lamp", "2026-12-01T09:00:00Z", 0, "2026-12-11T12:00:00Z", "nabokov 0.1.0", False, 2, 5, [
      Entry("events.jsonl", 9, "abc"),
      Entry("artifacts/SCN-000002.md", 1, "def"),
    ], "lamp")
  let m = json.to_string(export.manifest(s))
  let assert True = string.contains(m, "\"project\":{\"id\":\"p1\",\"slug\":\"lamp\",\"name\":\"Lamp\",")
  let assert True = string.starts_with(m, "{\"format\":\"nabokov-export\",\"format_version\":1,")
  let assert True = string.contains(m, "\"include_private\":false,\"private_artifacts_left_out\":2,\"artifacts\":5,")
  let assert True = string.contains(m, "{\"path\":\"events.jsonl\",\"records\":9,\"sha256\":\"abc\"}")
  let r = export.readme(s)
  let assert True = string.contains(r, "(9).")
  let assert True = string.contains(r, "left out: 2 private artifacts")
}

pub fn every_record_file_is_listed_test() {
  let assert 20 = list.length(export.record_files())
  let assert True = list.all(export.record_files(), fn(f) { string.ends_with(f, ".jsonl") })
}

// Reading an export back (N14.1) --------------------------------------------

fn good_manifest(version: Int) {
  json.JObject([
    #("format", json.JString("nabokov-export")),
    #("format_version", json.JInt(version)),
    #("project", json.JObject([#("id", json.JString("p1")), #("name", json.JString("Harbour"))])),
    #("exported_at", json.JString("2026-12-14T00:00:00Z")),
    #("generated_by", json.JString("nabokov test")),
    #("include_private", json.JBool(True)),
    #("private_artifacts_left_out", json.JInt(0)),
    #("artifacts", json.JInt(1)),
    #(
      "files",
      json.JArray([
        json.JObject([#("path", json.JString("links.jsonl")), #("records", json.JInt(2)), #("sha256", json.JString("aa"))]),
        json.JObject([
          #("path", json.JString("artifacts/SCN-000001.md")),
          #("records", json.JInt(1)),
          #("sha256", json.JString("bb")),
        ]),
      ]),
    ),
  ])
}

fn on_disk(path: String) {
  case path {
    "links.jsonl" -> Ok(Entry("links.jsonl", 2, "aa"))
    "artifacts/SCN-000001.md" -> Ok(Entry(path, 1, "bb"))
    _ -> Error(Nil)
  }
}

pub fn a_good_export_is_accepted_test() {
  let assert Ok(checked) = export.check_manifest(good_manifest(1), on_disk)
  let assert "p1" = checked.project_id
  let assert "Harbour" = checked.project
  let assert ["artifacts/SCN-000001.md"] = checked.artifacts
  let assert 2 = list.length(checked.entries)
}

pub fn a_newer_version_is_refused_with_a_message_test() {
  let assert Error(message) = export.check_manifest(good_manifest(2), on_disk)
  let assert True = string.contains(message, "format version 2")
  let assert True = string.contains(message, "newer Nabokov")
}

pub fn a_changed_or_missing_file_is_refused_test() {
  let changed = fn(path) {
    case path {
      "links.jsonl" -> Ok(Entry(path, 2, "cc"))
      _ -> on_disk(path)
    }
  }
  let assert Error(message) = export.check_manifest(good_manifest(1), changed)
  let assert True = string.contains(message, "links.jsonl changed after the export")
  let missing = fn(path) {
    case path {
      "links.jsonl" -> Error(Nil)
      _ -> on_disk(path)
    }
  }
  let assert Error(message) = export.check_manifest(good_manifest(1), missing)
  let assert True = string.contains(message, "not in the folder")
  let fewer = fn(path) {
    case path {
      "links.jsonl" -> Ok(Entry(path, 1, "aa"))
      _ -> on_disk(path)
    }
  }
  let assert Error(message) = export.check_manifest(good_manifest(1), fewer)
  let assert True = string.contains(message, "has 1 records")
}

pub fn a_manifest_cannot_name_files_outside_the_export_test() {
  let assert json.JObject(fields) = good_manifest(1)
  let outside =
    json.JObject(
      list.map(fields, fn(f) {
        case f.0 {
          "files" ->
            #(
              "files",
              json.JArray([
                json.JObject([
                  #("path", json.JString("artifacts/../../etc/passwd.md")),
                  #("records", json.JInt(1)),
                  #("sha256", json.JString("x")),
                ]),
              ]),
            )
          _ -> f
        }
      }),
    )
  let assert Error(message) = export.check_manifest(outside, on_disk)
  let assert True = string.contains(message, "a file an export does not have")
  let assert Error(message) = export.check_manifest(json.JObject([#("format", json.JString("zip"))]), on_disk)
  let assert True = string.contains(message, "not a Nabokov export")
  let assert 1 = export.records_in("artifacts/SCN-000001.md", "---\na\n---\n\nb\n")
  let assert 2 = export.records_in("links.jsonl", "{}\n{}\n")
  let assert 0 = export.records_in("links.jsonl", "")
}

// A stand-in for SHA-256: the tests only need different texts to differ.
fn fake_hash(text: String) -> String {
  "len" <> string.inspect(string.length(text)) <> ":" <> text
}

pub fn an_artifact_file_splits_back_into_front_matter_and_text_test() {
  let a = scene("The lamp fails.\n---\nGulls.")
  let assert Ok(#(fields, body)) = export.split_artifact("artifacts/SCN-000002.md", export.artifact_markdown(a))
  let assert Ok("\"a1\"") = list.key_find(fields, "id")
  let assert Ok("\"Dusk \\\"at sea\\\"\"") = list.key_find(fields, "title")
  let assert Error(Nil) = list.key_find(fields, "content")
  // The export added a final newline; the hash says it was not there.
  let assert Ok("The lamp fails.\n---\nGulls.") =
    export.artifact_content("x.md", body, fake_hash("The lamp fails.\n---\nGulls."), fake_hash)
  let assert Ok("Ends.\n") = export.artifact_content("x.md", "Ends.\n", fake_hash("Ends.\n"), fake_hash)
  let assert Error("x.md: the text does not match its content_hash") =
    export.artifact_content("x.md", "Changed.\n", fake_hash("Ends.\n"), fake_hash)
}

pub fn a_file_without_front_matter_is_refused_test() {
  let assert Error("a.md: the file does not start with front matter (a --- line)") =
    export.split_artifact("a.md", "Just text.\n")
  let assert Error("a.md: the front matter does not end with a --- line and an empty line") =
    export.split_artifact("a.md", "---\nid: \"a1\"\nText.\n")
  let assert Error("a.md: a front matter line is not `key: value`: oops") =
    export.split_artifact("a.md", "---\nid: \"a1\"\noops\n---\n\nText.\n")
}
