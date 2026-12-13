//// The portable project export (FR-EXP-003 to 006): what goes in each file
//// and how an artifact becomes a Markdown file with YAML front matter. The
//// app reads the database and writes the files; this module decides their
//// names and text. Documented in docs/src/nabokov/export-format.md.

import gleam/int
import gleam/list
import gleam/string
import nabokov_core/artifact.{type Artifact}
import nabokov_core/json.{type Json, JArray, JBool, JInt, JObject, JString}

pub const format = "nabokov-export"

/// Raise when a file changes meaning; readers check it.
pub const format_version = 1

/// The JSON Lines files, in the order they are written and listed.
pub fn record_files() -> List(String) {
  [
    "revisions.jsonl", "links.jsonl", "sources.jsonl", "messages.jsonl", "spans.jsonl",
    "compositions.jsonl", "entities.jsonl", "relationships.jsonl", "statements.jsonl",
    "author.jsonl", "proposals.jsonl", "policies.jsonl", "runs.jsonl", "plans.jsonl",
    "feedback.jsonl", "candidates.jsonl", "opportunities.jsonl", "subscriptions.jsonl", "author_inferences.jsonl", "events.jsonl",
  ]
}

pub fn artifact_path(a: Artifact) -> String {
  "artifacts/" <> artifact.alias(a) <> ".md"
}

/// YAML front matter with every field of the artifact but its text, then
/// the text. Each value is written as JSON, which is valid YAML, so any
/// YAML or JSON reader gets the same values back.
pub fn artifact_markdown(a: Artifact) -> String {
  let fields = case artifact.snapshot(a) {
    JObject(fields) -> list.filter(fields, fn(f) { f.0 != "content" })
    _ -> []
  }
  let body = case string.ends_with(a.content, "\n") || a.content == "" {
    True -> a.content
    False -> a.content <> "\n"
  }
  "---\n"
  <> string.join(list.map(fields, fn(f) { f.0 <> ": " <> json.to_string(f.1) }), "\n")
  <> "\n---\n\n"
  <> body
}

pub type Entry {
  Entry(path: String, records: Int, sha256: String)
}

pub type Summary {
  Summary(
    project_id: String,
    project: String,
    exported_at: String,
    generated_by: String,
    include_private: Bool,
    private_left_out: Int,
    artifacts: Int,
    entries: List(Entry),
  )
}

/// manifest.json: what was exported, when, by what, and a SHA-256 for
/// every file so a reader can check that nothing changed.
pub fn manifest(s: Summary) -> Json {
  JObject([
    #("format", JString(format)),
    #("format_version", JInt(format_version)),
    #("project", JObject([#("id", JString(s.project_id)), #("name", JString(s.project))])),
    #("exported_at", JString(s.exported_at)),
    #("generated_by", JString(s.generated_by)),
    #("include_private", JBool(s.include_private)),
    #("private_artifacts_left_out", JInt(s.private_left_out)),
    #("artifacts", JInt(s.artifacts)),
    #(
      "files",
      JArray(
        list.map(s.entries, fn(e) {
          JObject([#("path", JString(e.path)), #("records", JInt(e.records)), #("sha256", JString(e.sha256))])
        }),
      ),
    ),
  ])
}

/// README.md at the top of the export, for someone who has never heard of
/// Nabokov.
pub fn readme(s: Summary) -> String {
  let count = fn(path) {
    case list.find(s.entries, fn(e) { e.path == path }) {
      Ok(e) -> int.to_string(e.records)
      Error(Nil) -> "0"
    }
  }
  let private_line = case s.include_private, s.private_left_out {
    True, _ -> "Private material (autobiographical memories and items tagged privacy:private) is included."
    False, 0 -> "Private material was left out; this project had none."
    False, n ->
      "Private material was left out: "
      <> int.to_string(n)
      <> " private artifacts, with their revisions, links, spans, composition items and events."
  }
  string.join(
    [
      "# " <> s.project <> ": a Nabokov project export",
      "",
      "Exported " <> s.exported_at <> " by " <> s.generated_by <> ". Format " <> format <> " version "
        <> int.to_string(format_version) <> ".",
      "",
      "Every file is plain text in UTF-8. Nothing here needs Nabokov to be read.",
      "",
      "- `artifacts/ALIAS.md`: each artifact's current text, with its fields as YAML front matter ("
        <> int.to_string(s.artifacts) <> " files).",
      "- `revisions.jsonl`: every revision of every artifact, oldest first (" <> count("revisions.jsonl") <> ").",
      "- `links.jsonl`: typed links between artifacts, closed ones too (" <> count("links.jsonl") <> ").",
      "- `sources.jsonl`: sources, with imported conversations as given (" <> count("sources.jsonl") <> ").",
      "- `messages.jsonl`: the messages of imported conversations, in order (" <> count("messages.jsonl") <> ").",
      "- `spans.jsonl`: which part of a source each artifact came from (" <> count("spans.jsonl") <> ").",
      "- `compositions.jsonl`: compositions with their items in order (" <> count("compositions.jsonl") <> ").",
      "- `entities.jsonl`: entities of the codex with their other names and the artifacts that mention them ("
        <> count("entities.jsonl") <> ").",
      "- `relationships.jsonl`: relationships between entities, with their world, time, status and evidence ("
        <> count("relationships.jsonl") <> ").",
      "- `statements.jsonl`: statements about entities, with their world, time, status and the evidence for and against ("
        <> count("statements.jsonl") <> ").",
      "- `author.jsonl`: the preferences, intentions and constraints the author confirmed, removed ones too ("
        <> count("author.jsonl") <> ").",
      "- `proposals.jsonl`: actions proposed without being run, with why, and the author's decision ("
        <> count("proposals.jsonl") <> ").",
      "- `policies.jsonl`: what the author let AI tools run alone, within which bounds, and what was revoked ("
        <> count("policies.jsonl") <> ").",
      "- `runs.jsonl`: execution records: each run of an action, its limits, its steps and how it ended ("
        <> count("runs.jsonl") <> ").",
      "- `plans.jsonl`: plans: ordered steps, each a run of an action, with their dependencies and approval gates ("
        <> count("plans.jsonl") <> ").",
      "- `feedback.jsonl`: what the author did with each suggestion (accepted, rejected, modified, corrected, revoked), with its context ("
        <> count("feedback.jsonl") <> ").",
      "- `candidates.jsonl`: contributions a model found in a conversation, each with its quote and where it is, and whether the author kept or discarded it ("
        <> count("candidates.jsonl") <> ").",
      "- `opportunities.jsonl`: pairs of artifacts found to share entities, sources, themes or dates, with why, and whether the author accepted or dismissed them ("
        <> count("opportunities.jsonl") <> ").",
      "- `subscriptions.jsonl`: what each artifact watches for in new material, and whether the subscription is still active ("
        <> count("subscriptions.jsonl") <> ").",
      "- `author_inferences.jsonl`: what AI tools inferred about the author, with the evidence and what the author decided ("
        <> count("author_inferences.jsonl") <> ").",
      "- `events.jsonl`: the append-only log of every change, canon decisions included (" <> count("events.jsonl")
        <> ").",
      "- `manifest.json`: the format, the counts and a SHA-256 for every file.",
      "",
      private_line,
      "",
      "To follow one artifact, open its Markdown file, then search the JSON Lines files for its `id`.",
      "",
    ],
    "\n",
  )
}
