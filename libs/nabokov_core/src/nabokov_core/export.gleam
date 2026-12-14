//// The portable project export (FR-EXP-003 to 006): what goes in each file
//// and how an artifact becomes a Markdown file with YAML front matter. The
//// app reads the database and writes the files; this module decides their
//// names and text. Documented in docs/src/nabokov/export-format.md.

import gleam/int
import gleam/option.{type Option, None, Some}
import gleam/result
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
    project_created_at: String,
    /// The last event the subscriptions were compared with (spec §20).
    compared_through: Int,
    exported_at: String,
    generated_by: String,
    include_private: Bool,
    private_left_out: Int,
    artifacts: Int,
    entries: List(Entry),
    /// The project's short name (FR-PRJ-001).
    project_slug: String,
  )
}

/// manifest.json: what was exported, when, by what, and a SHA-256 for
/// every file so a reader can check that nothing changed.
pub fn manifest(s: Summary) -> Json {
  JObject([
    #("format", JString(format)),
    #("format_version", JInt(format_version)),
    #(
      "project",
      JObject([
        #("id", JString(s.project_id)),
        #("slug", JString(s.project_slug)),
        #("name", JString(s.project)),
        #("created_at", JString(s.project_created_at)),
        #("compared_through", JInt(s.compared_through)),
      ]),
    ),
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

// Reading an export back (FR-CON-004, N14.1) --------------------------------

/// What an export's manifest says, once every file it lists was found
/// unchanged.
pub type Checked {
  Checked(
    project_id: String,
    project: String,
    /// None for an export written before the manifest named it.
    project_slug: Option(String),
    /// None for an export written before the manifest named it.
    project_created_at: Option(String),
    /// None for an export written before the manifest named it.
    compared_through: Option(Int),
    format_version: Int,
    include_private: Bool,
    artifacts: List(String),
    entries: List(Entry),
  )
}

/// Check `manifest.json` (already parsed) before anything is imported:
/// the format's name, its version (a newer one is refused, since this
/// Nabokov cannot know what its files mean), the project, and every file
/// it lists. `found` reads a listed file and gives its line count and
/// SHA-256 as an `Entry`, or `Error(Nil)` when the file is missing. A file
/// of `record_files()` that the manifest does not list is read as empty:
/// exports from before that file existed still import.
pub fn check_manifest(manifest: Json, found: fn(String) -> Result(Entry, Nil)) -> Result(Checked, String) {
  case manifest {
    JObject(fields) -> {
      let text = fn(name) {
        case list.key_find(fields, name) {
          Ok(JString(value)) -> Ok(value)
          _ -> Error("manifest.json has no " <> name)
        }
      }
      case list.key_find(fields, "format") {
        Ok(JString(name)) if name == format -> check_version(fields, text, found)
        Ok(JString(name)) -> Error("this folder is not a Nabokov export: manifest.json says its format is " <> name)
        _ -> Error("this folder is not a Nabokov export: manifest.json does not name the format")
      }
    }
    _ -> Error("this folder is not a Nabokov export: manifest.json is not a JSON object")
  }
}

fn check_version(
  fields: List(#(String, Json)),
  text: fn(String) -> Result(String, String),
  found: fn(String) -> Result(Entry, Nil),
) -> Result(Checked, String) {
  case list.key_find(fields, "format_version") {
    Ok(JInt(version)) if version > format_version ->
      Error(
        "this export is format version " <> int.to_string(version) <> "; this Nabokov reads version "
        <> int.to_string(format_version) <> " and older. Import it with a newer Nabokov",
      )
    Ok(JInt(version)) if version >= 1 -> {
      let project = case list.key_find(fields, "project") {
        Ok(JObject(p)) ->
          case list.key_find(p, "id"), list.key_find(p, "name") {
            Ok(JString(id)), Ok(JString(name)) ->
              Ok(#(
                id,
                name,
                case list.key_find(p, "created_at") {
                  Ok(JString(at)) -> Some(at)
                  _ -> None
                },
                case list.key_find(p, "compared_through") {
                  Ok(JInt(seq)) -> Some(seq)
                  _ -> None
                },
                case list.key_find(p, "slug") {
                  Ok(JString(slug)) -> Some(slug)
                  _ -> None
                },
              ))
            _, _ -> Error("manifest.json has no project id and name")
          }
        _ -> Error("manifest.json has no project")
      }
      case project, text("exported_at"), list.key_find(fields, "include_private"), list.key_find(fields, "files") {
        Ok(#(id, name, created_at, compared, slug)), Ok(_), Ok(JBool(include_private)), Ok(JArray(files)) ->
          case list.try_map(files, listed_entry) {
            Error(message) -> Error(message)
            Ok(entries) -> check_files(#(id, name, created_at, compared, slug), version, include_private, fields, entries, found)
          }
        Error(message), _, _, _ -> Error(message)
        _, Error(message), _, _ -> Error(message)
        _, _, _, _ -> Error("manifest.json has no include_private or files")
      }
    }
    _ -> Error("manifest.json has no usable format_version")
  }
}

fn listed_entry(file: Json) -> Result(Entry, String) {
  case file {
    JObject(f) ->
      case list.key_find(f, "path"), list.key_find(f, "records"), list.key_find(f, "sha256") {
        Ok(JString(path)), Ok(JInt(records)), Ok(JString(sha)) ->
          case expected_path(path) {
            True -> Ok(Entry(path, records, sha))
            False -> Error("manifest.json lists a file an export does not have: " <> path)
          }
        _, _, _ -> Error("manifest.json lists a file without path, records and sha256")
      }
    _ -> Error("manifest.json lists a file that is not an object")
  }
}

/// Only the files an export writes, so a manifest cannot make the import
/// read anything outside the folder.
fn expected_path(path: String) -> Bool {
  case path {
    "README.md" -> True
    "artifacts/" <> name ->
      string.ends_with(name, ".md")
      && !string.contains(name, "/")
      && !string.contains(name, "\\")
      && !string.starts_with(name, ".")
    _ -> list.contains(record_files(), path)
  }
}

fn check_files(
  project: #(String, String, Option(String), Option(Int), Option(String)),
  version: Int,
  include_private: Bool,
  fields: List(#(String, Json)),
  entries: List(Entry),
  found: fn(String) -> Result(Entry, Nil),
) -> Result(Checked, String) {
  let artifacts = list.filter(entries, fn(e) { string.starts_with(e.path, "artifacts/") })
  let counted = case list.key_find(fields, "artifacts") {
    Ok(JInt(n)) -> n == list.length(artifacts)
    _ -> False
  }
  let duplicate = list.length(list.unique(list.map(entries, fn(e) { e.path }))) != list.length(entries)
  case counted, duplicate {
    False, _ -> Error("manifest.json's artifact count does not match the artifact files it lists")
    _, True -> Error("manifest.json lists a file twice")
    True, False -> {
      let checked =
        list.try_each(entries, fn(listed) {
          case found(listed.path) {
            Error(Nil) -> Error(listed.path <> " is listed in manifest.json but is not in the folder")
            Ok(actual) if actual.sha256 != listed.sha256 ->
              Error(listed.path <> " changed after the export: its SHA-256 differs from manifest.json")
            Ok(actual) if actual.records != listed.records ->
              Error(
                listed.path <> " has " <> int.to_string(actual.records) <> " records; manifest.json says "
                <> int.to_string(listed.records),
              )
            Ok(_) -> Ok(Nil)
          }
        })
      case checked {
        Error(message) -> Error(message)
        Ok(Nil) ->
          Ok(Checked(
            project_id: project.0,
            project: project.1,
            project_slug: project.4,
            project_created_at: project.2,
            compared_through: project.3,
            format_version: version,
            include_private: include_private,
            artifacts: list.map(artifacts, fn(e) { e.path }),
            entries: entries,
          ))
      }
    }
  }
}

/// How the manifest counts a file's records: one for a Markdown file, one
/// per line for JSON Lines.
pub fn records_in(path: String, text: String) -> Int {
  case string.ends_with(path, ".md") {
    True -> 1
    False -> list.length(list.filter(string.split(text, "\n"), fn(line) { line != "" }))
  }
}

/// Split `artifacts/ALIAS.md` into its front matter, as `key` and the JSON
/// text of its value, and the text below it. The inverse of
/// `artifact_markdown`; the values are parsed by the caller.
pub fn split_artifact(path: String, text: String) -> Result(#(List(#(String, String)), String), String) {
  case string.split_once(text, "---\n") {
    Ok(#("", rest)) ->
      case string.split_once(rest, "\n---\n\n") {
        Ok(#(head, body)) ->
          list.try_map(string.split(head, "\n"), fn(line) {
            case string.split_once(line, ": ") {
              Ok(#(key, value)) if key != "" -> Ok(#(key, value))
              _ -> Error(path <> ": a front matter line is not `key: value`: " <> line)
            }
          })
          |> result.map(fn(fields) { #(fields, body) })
        Error(Nil) -> Error(path <> ": the front matter does not end with a --- line and an empty line")
      }
    _ -> Error(path <> ": the file does not start with front matter (a --- line)")
  }
}

/// The artifact's own text from the text below its front matter. The
/// export adds a final newline when the text had none, so the one that
/// matches `content_hash` is kept. `hash` is the app's SHA-256.
pub fn artifact_content(
  path: String,
  body: String,
  content_hash: String,
  hash: fn(String) -> String,
) -> Result(String, String) {
  let without_newline = case string.ends_with(body, "\n") {
    True -> string.drop_end(body, 1)
    False -> body
  }
  case hash(body) == content_hash, hash(without_newline) == content_hash {
    True, _ -> Ok(body)
    _, True -> Ok(without_newline)
    False, False -> Error(path <> ": the text does not match its content_hash")
  }
}
