//// Nabokov's command-line shell. It reads the command, does the I/O (clock,
//// ids, hashes, the database) and calls the pure core in nabokov_core.
//// Exit codes: 0 done, 1 refused by a rule, 2 bad usage, 3 storage error.
import gleam/int
import gleam/io
import gleam/list
import gleam/result
import gleam/option.{type Option, None, Some}
import gleam/string
import glust_build
import glust_fs
import glust_fs/process
import glust_hash
import glust_sqlite.{type Connection}
import glust_time
import glust_uuid
import nabokov/args.{type Args}
import nabokov/json_bridge
import nabokov/mcp
import nabokov/providers
import nabokov/service.{type Failure, Refused, Storage, Usage}
import nabokov/store
import nabokov/web
import nabokov/sign_in
import nabokov_core/signin
import glust_http
import nabokov_core/dates
import nabokov_core/details.{type Details, Details}
import nabokov_core/artifact.{type Artifact, NewArtifact}
import nabokov_core/act
import nabokov_core/author
import nabokov_core/autonomy.{type Policy}
import nabokov_core/privacy
import nabokov_core/proposal.{type Proposal}
import nabokov_core/execution.{type Run}
import nabokov_core/plan.{type Plan}
import nabokov_core/feedback.{type Feedback}
import nabokov_core/candidate.{type Candidate}
import nabokov_core/opportunity.{type Opportunity}
import nabokov_core/inference.{type Inference}
import nabokov_core/subscription.{type Subscription}
import nabokov_core/event.{type Context}
import nabokov_core/filter.{type Filter, Filter}
import nabokov_core/json
import nabokov_core/kinds
import nabokov_core/link.{type Link}
import nabokov_core/manuscript
import nabokov_core/context as context_package
import nabokov_core/diff
import nabokov_core/entity.{type Entity}
import nabokov_core/relationship.{type Relationship}
import nabokov_core/statement.{type Statement}
import nabokov_core/contradiction
import nabokov_core/knowledge
import nabokov_core/semantic
import nabokov_core/composition.{type Composition}
import nabokov_core/conversation
import nabokov_core/span.{type Span}
import nabokov_core/source.{type Source}
import nabokov_core/text

pub const version = "0.1.0"

/// What `nabokov version` prints: this program, the Glust that built it and
/// the SQLite inside it (FR-CLI-007), one per line.
fn version_lines(a: Args) -> String {
  let sqlite = case glust_sqlite.library_version() {
    Ok(number) -> number
    Error(_) -> "unknown"
  }
  case args.has(a, "json") {
    // FR-CLI-003: the same three versions as an object.
    True ->
      json.to_string(json.JObject([
        #("nabokov", json.JString(version)),
        #("glust", json.JString(glust_build.glust_version())),
        #("sqlite", json.JString(sqlite)),
      ]))
    False -> "nabokov " <> version <> "\nglust " <> glust_build.glust_version() <> "\nsqlite " <> sqlite
  }
}

pub fn main() {
  let code = case result.try(args.parse(process.arguments()), known_flags) {
    Error(message) -> report(Usage(message))
    Ok(parsed) ->
      case run(parsed) {
        Ok(output) -> {
          case output {
            "" -> Nil
            _ -> io.println(output)
          }
          0
        }
        Error(failure) -> report(failure)
      }
  }
  process.exit(code)
}

fn report(failure: Failure) -> Int {
  case failure {
    Refused(message) -> {
      io.println_error("nabokov: " <> message)
      1
    }
    Usage(message) -> {
      io.println_error("nabokov: " <> message)
      io.println_error("Run `nabokov help` for the commands.")
      2
    }
    Storage(message) -> {
      io.println_error("nabokov: " <> message)
      3
    }
  }
}

fn run(a: Args) -> Result(String, Failure) {
  case a.words {
    // `nabokov artifact add` is the long form of `nabokov add`.
    ["artifact", ..rest] -> run(args.Args(..a, words: rest))
    [] | ["help"] -> Ok(help())
    ["version"] -> Ok(version_lines(a))
    ["action", "list"] -> list_actions(a)
    ["action", "show", name] -> show_action(name, a)
    ["action", "propose", name] -> with_project(a, fn(db, project) { propose_action(db, project, name, a) })
    ["proposal", "list"] -> with_project(a, fn(db, project) { list_proposals(db, project, a) })
    ["proposal", "get", reference] ->
      with_project(a, fn(db, project) {
        case service.find_proposal(db, project, reference) {
          Ok(p) -> Ok(show_proposal(db, project, p, a))
          Error(f) -> Error(f)
        }
      })
    ["proposal", "accept", reference] ->
      with_project(a, fn(db, project) { decide_proposal(db, project, reference, proposal.Accepted, a) })
    ["proposal", "decline", reference] ->
      with_project(a, fn(db, project) { decide_proposal(db, project, reference, proposal.Declined, a) })
    ["proposal", "withdraw", reference] ->
      with_project(a, fn(db, project) { decide_proposal(db, project, reference, proposal.Withdrawn, a) })
    ["inbox"] -> with_project(a, fn(db, project) { show_inbox(db, project, a) })
    ["autonomy"] -> with_project(a, fn(db, project) { show_autonomy(db, project, a) })
    ["autonomy", "set", level] -> with_project(a, fn(db, project) { set_autonomy(db, project, level, a) })
    ["autonomy", "check", name] -> with_project(a, fn(db, project) { check_autonomy(db, project, name, a) })
    ["policy", "grant", name] -> with_project(a, fn(db, project) { grant_policy(db, project, name, a) })
    ["policy", "list"] -> with_project(a, fn(db, project) { list_policies(db, project, a) })
    ["run", "start", name] -> with_project(a, fn(db, project) { start_run(db, project, name, a) })
    ["models"] -> Ok(show_models(a))
    ["run", "list"] -> with_project(a, fn(db, project) { list_runs(db, project, a) })
    ["run", "get", reference] ->
      with_project(a, fn(db, project) { service.find_run(db, project, reference) |> result.map(fn(r) { show_run(r, a) }) })
    ["run", "resume", reference] ->
      with_project(a, fn(db, project) { service.resume_run(db, project, reference, context(a)) |> result.try(fn(r) { ran(r, a) }) })
    ["plan", "create"] -> with_project(a, fn(db, project) { create_plan(db, project, a) })
    ["feedback", "give", reference, kind] ->
      with_project(a, fn(db, project) {
        service.give_feedback(db, project, reference, kind, args.flag_or(a, "note", ""), context(a))
        |> result.map(fn(f) { show_feedback(f, a) })
      })
    ["feedback", "get", reference] ->
      with_project(a, fn(db, project) { service.find_feedback(db, project, reference) |> result.map(fn(f) { show_feedback(f, a) }) })
    ["feedback", "list"] ->
      with_project(a, fn(db, project) {
        use found <- result.try(service.list_feedback(db, project, args.flag_or(a, "kind", ""), args.flag_or(a, "about", "")))
        case args.has(a, "json"), found {
          True, _ -> Ok(json.to_string(json.JArray(list.map(found, feedback.snapshot))))
          False, [] -> Ok("no feedback")
          False, _ -> Ok(string.join(list.map(found, service.feedback_line), "\n"))
        }
      })
    ["candidate", "list"] ->
      with_project(a, fn(db, project) {
        use found <- result.try(service.list_candidates(db, project, args.flag_or(a, "status", ""), args.flag_or(a, "from", "")))
        case args.has(a, "json"), found {
          True, _ -> Ok(json.to_string(json.JArray(list.map(found, candidate.snapshot))))
          False, [] -> Ok("no candidates")
          False, _ -> Ok(string.join(list.map(found, service.candidate_line), "\n"))
        }
      })
    ["candidate", "get", reference] ->
      with_project(a, fn(db, project) {
        service.find_candidate(db, project, reference) |> result.map(fn(c) { show_candidate(c, a) })
      })
    ["candidate", "keep", reference] ->
      with_project(a, fn(db, project) {
        use #(c, made) <- result.try(service.keep_candidate(
          db,
          project,
          reference,
          args.flag_or(a, "kind", ""),
          args.flag_or(a, "title", ""),
          context(a),
        ))
        case args.has(a, "json") {
          True -> Ok(json.to_string(candidate.snapshot(c)))
          False ->
            Ok(
              "kept "
              <> candidate.alias(c)
              <> " as "
              <> artifact.alias(made)
              <> " ("
              <> kinds.kind_code(made.kind)
              <> "): "
              <> made.title
              <> "\nfrom "
              <> c.source_alias
              <> " message "
              <> int.to_string(c.found.position)
              <> ", unverified",
            )
        }
      })
    ["candidate", "discard", reference] ->
      with_project(a, fn(db, project) {
        service.discard_candidate(db, project, reference, args.flag_or(a, "reason", ""), context(a))
        |> result.map(fn(c) { show_candidate(c, a) })
      })
    ["opportunity", "discover"] ->
      with_project(a, fn(db, project) {
        service.discover_opportunities(db, project, context(a)) |> result.map(fn(d) { show_discovered(d, a) })
      })
    ["opportunity", "list"] ->
      with_project(a, fn(db, project) {
        use found <- result.try(service.list_opportunities(db, project, args.flag_or(a, "status", ""), args.flag_or(a, "about", "")))
        case args.has(a, "json"), found {
          True, _ -> Ok(json.to_string(json.JArray(list.map(found, opportunity.snapshot))))
          False, [] -> Ok("no opportunities")
          False, _ -> Ok(string.join(list.map(found, service.opportunity_line), "\n"))
        }
      })
    ["opportunity", "get", reference] ->
      with_project(a, fn(db, project) {
        service.find_opportunity(db, project, reference) |> result.map(fn(o) { show_opportunity(o, a) })
      })
    ["opportunity", "accept", reference] ->
      with_project(a, fn(db, project) {
        service.accept_opportunity(db, project, reference, args.flag_or(a, "note", ""), context(a))
        |> result.map(fn(o) { show_opportunity(o, a) })
      })
    ["opportunity", "dismiss", reference] ->
      with_project(a, fn(db, project) {
        service.dismiss_opportunity(db, project, reference, args.flag_or(a, "reason", ""), context(a))
        |> result.map(fn(o) { show_opportunity(o, a) })
      })
    ["subscription", "add", reference] ->
      with_project(a, fn(db, project) {
        service.declare_subscription(db, project, reference, args.all(a, "watch"), args.flag_or(a, "reason", ""), context(a))
        |> result.map(fn(s) { show_subscription(s, a) })
      })
    ["subscription", "list"] ->
      with_project(a, fn(db, project) {
        use found <- result.try(service.list_subscriptions(db, project, args.flag_or(a, "status", ""), args.flag_or(a, "about", "")))
        case args.has(a, "json"), found {
          True, _ -> Ok(json.to_string(json.JArray(list.map(found, subscription.snapshot))))
          False, [] -> Ok("no subscriptions")
          False, _ -> Ok(string.join(list.map(found, service.subscription_line), "\n"))
        }
      })
    ["subscription", "get", reference] ->
      with_project(a, fn(db, project) {
        service.find_subscription(db, project, reference) |> result.map(fn(s) { show_subscription(s, a) })
      })
    ["subscription", "cancel", reference] ->
      with_project(a, fn(db, project) {
        service.cancel_subscription(db, project, reference, args.flag_or(a, "reason", ""), context(a))
        |> result.map(fn(s) { show_subscription(s, a) })
      })
    ["inference", "add"] ->
      with_project(a, fn(db, project) {
        service.infer_preference(
          db,
          project,
          args.flag_or(a, "kind", "preference"),
          args.flag_or(a, "text", ""),
          args.flag_or(a, "scope", ""),
          args.all(a, "evidence"),
          args.all(a, "differs-from"),
          context(a),
        )
        |> result.map(fn(i) { show_inference(i, a) })
      })
    ["inference", "list"] ->
      with_project(a, fn(db, project) {
        use found <- result.try(service.list_inferences(db, project, args.flag_or(a, "status", "")))
        case args.has(a, "json"), found {
          True, _ -> Ok(json.to_string(json.JArray(list.map(found, inference.snapshot))))
          False, [] -> Ok("no inferences about you")
          False, _ -> Ok(string.join(list.map(found, service.inference_line), "\n"))
        }
      })
    ["inference", "get", reference] ->
      with_project(a, fn(db, project) {
        service.find_inference(db, project, reference) |> result.map(fn(i) { show_inference(i, a) })
      })
    ["inference", "change", reference] ->
      with_project(a, fn(db, project) {
        let differs = case args.all(a, "differs-from") {
          [] -> None
          ["none"] -> Some([])
          refs -> Some(refs)
        }
        service.change_inference(
          db,
          project,
          reference,
          optional_flag(a, "kind"),
          optional_flag(a, "text"),
          optional_flag(a, "scope"),
          differs,
          context(a),
        )
        |> result.map(fn(i) { show_inference(i, a) })
      })
    ["inference", "reject", reference] ->
      with_project(a, fn(db, project) {
        service.reject_inference(db, project, reference, args.flag_or(a, "reason", ""), context(a))
        |> result.map(fn(i) { show_inference(i, a) })
      })
    ["inference", "revoke", reference] ->
      with_project(a, fn(db, project) {
        service.revoke_inference(db, project, reference, args.flag_or(a, "reason", ""), context(a))
        |> result.map(fn(i) { show_inference(i, a) })
      })
    ["inference", "confirm", reference] ->
      with_project(a, fn(db, project) {
        use #(item, i) <- result.try(service.confirm_inference(db, project, reference, context(a)))
        case args.has(a, "json") {
          True -> Ok(json.to_string(inference.snapshot(i)))
          False ->
            Ok(
              "confirmed "
              <> inference.alias(i)
              <> " as "
              <> author.alias(item)
              <> ", in your name\n"
              <> service.author_item_line(item),
            )
        }
      })
    ["subscription", "check"] ->
      with_project(a, fn(db, project) {
        use made <- result.try(service.react(db, project))
        case args.has(a, "json"), made {
          True, _ -> Ok(json.to_string(json.JArray(list.map(made, opportunity.snapshot))))
          False, [] -> Ok("no new opportunities")
          False, _ -> Ok(string.join(list.map(made, found_line), "\n"))
        }
      })
    ["plan", "list"] -> with_project(a, fn(db, project) { list_plans(db, project, a) })
    ["plan", "get", reference] ->
      with_project(a, fn(db, project) {
        service.find_plan(db, project, reference) |> result.map(fn(p) { show_plan(db, project, p, a) })
      })
    ["plan", "run", reference] ->
      with_project(a, fn(db, project) {
        service.run_plan(db, project, reference, context(a)) |> result.try(fn(p) { planned(db, project, p, a) })
      })
    ["plan", "approve", reference] ->
      with_project(a, fn(db, project) {
        use step <- usage_then(whole(a, "step", 0))
        service.approve_plan(db, project, reference, step, context(a))
        |> result.map(fn(p) { show_plan(db, project, p, a) })
      })
    ["plan", "cancel", reference] ->
      with_project(a, fn(db, project) {
        service.cancel_plan(db, project, reference, args.flag_or(a, "reason", ""), context(a))
        |> result.map(fn(p) { show_plan(db, project, p, a) })
      })
    ["run", "cancel", reference] ->
      with_project(a, fn(db, project) {
        service.cancel_run(db, project, reference, args.flag_or(a, "reason", ""), context(a))
        |> result.map(fn(r) { show_run(r, a) })
      })
    ["policy", "get", reference] ->
      with_project(a, fn(db, project) {
        case service.find_policy(db, project, reference) {
          Ok(p) -> Ok(show_policy(p, a))
          Error(f) -> Error(f)
        }
      })
    ["policy", "revoke", reference] -> with_project(a, fn(db, project) { revoke_policy(db, project, reference, a) })
    ["init"] ->
      with_db(a, fn(db) {
        let ready =
          "database ready: " <> db_path(a) <> " (schema version " <> int.to_string(store.schema_version(db)) <> ")"
        // FR-PRJ-003: a new database gets a project, so `add` works at once.
        case service.list_projects(db) {
          Ok([]) ->
            case service.create_project(db, default_project) {
              Ok(project) ->
                Ok(ready <> "\ncreated the project " <> project.name
                  <> "; commands use it while it is the only project")
              Error(failure) -> Error(failure)
            }
          Ok(_) -> Ok(ready)
          Error(failure) -> Error(failure)
        }
      })
    ["project", "create", name] -> with_db(a, fn(db) { create_project(db, name) })
    ["project", "list"] -> with_db(a, fn(db) { list_projects(db, a) })
    ["add"] -> with_project(a, fn(db, project) { add(db, project, a) |> reacting(db, project, a) })
    ["get", reference] -> with_project(a, fn(db, project) { get(db, project, reference, a) })
    ["list"] -> with_project(a, fn(db, project) { list_artifacts(db, project, a) })
    ["search", ..words] ->
      with_project(a, fn(db, project) { search(db, project, string.join(words, " "), a) })
    ["revise", reference] ->
      with_project(a, fn(db, project) { revise(db, project, reference, a) })
    ["classify", reference, kind] ->
      with_project(a, fn(db, project) { classify(db, project, reference, kind, a) })
    ["canon"] -> with_project(a, fn(db, project) { canon_view(db, project, a) })
    ["canon", "history"] -> with_project(a, fn(db, project) { canon_history(db, project, a) })
    ["canon", reference, status] ->
      with_project(a, fn(db, project) { canon(db, project, reference, status, a) })
    ["events"] -> with_project(a, fn(db, project) { events(db, project, a) })
    ["link", from, link_type, to] ->
      with_project(a, fn(db, project) { link_artifacts(db, project, from, link_type, to, a) })
    ["related", reference] ->
      with_project(a, fn(db, project) { related(db, project, reference, a) })
    ["unlink", from, link_type, to] ->
      with_project(a, fn(db, project) { unlink_artifacts(db, project, from, link_type, to, a) })
    ["diff", reference] -> with_project(a, fn(db, project) { diff_revisions(db, project, reference, None, None, a) })
    ["diff", reference, from] ->
      with_project(a, fn(db, project) {
        use f <- usage_then(revision_word(from))
        diff_revisions(db, project, reference, Some(f), None, a)
      })
    ["diff", reference, from, to] ->
      with_project(a, fn(db, project) {
        use f <- usage_then(revision_word(from))
        use t <- usage_then(revision_word(to))
        diff_revisions(db, project, reference, Some(f), Some(t), a)
      })
    ["history", reference] ->
      with_project(a, fn(db, project) { history(db, project, reference, a) })
    ["show", reference, revision] ->
      with_project(a, fn(db, project) { show_revision(db, project, reference, revision, a) })
    ["tag", reference, ..tags] ->
      with_project(a, fn(db, project) { tag(db, project, reference, tags, a) |> reacting(db, project, a) })
    ["untag", reference, ..tags] ->
      with_project(a, fn(db, project) { untag(db, project, reference, tags, a) })
    ["tags"] -> with_project(a, fn(db, project) { tag_counts(db, project, a) })
    ["set", reference] ->
      with_project(a, fn(db, project) { set_details(db, project, reference, a) })
    ["mcp"] ->
      with_db(a, fn(db) {
        mcp.serve(db, version)
        Ok("")
      })
    ["serve"] ->
      case args.flag(a, "public-url"), args.has(a, "read-only") {
        // Remote mode writes sign-ins even with --read-only, so it opens
        // the database for writing and keeps the novel read-only itself.
        Ok(_), read_only -> with_existing_db(a, fn(db) { serve_remote(db, a, !read_only) })
        Error(Nil), True -> with_db_read_only(a, fn(db) { serve(db, a, False) })
        Error(Nil), False -> with_existing_db(a, fn(db) { serve(db, a, True) })
      }
    ["web", "sessions"] -> with_existing_db(a, fn(db) { web_sessions(db, a) })
    ["web", "sign-out"] -> with_existing_db(a, fn(db) { web_sign_out(db, a) })
    ["doctor"] -> with_db_read_only(a, fn(db) { doctor(db, args.has(a, "replay"), args.has(a, "json")) })
    ["backup", path] -> with_db(a, fn(db) { backup(db, path) })
    ["restore", path] -> restore(path, a)
    ["source", "add"] -> with_project(a, fn(db, project) { add_source(db, project, a) })
    ["source", "get", reference] ->
      with_project(a, fn(db, project) { get_source(db, project, reference, a) })
    ["source", "list"] -> with_project(a, fn(db, project) { list_sources(db, project, a) })
    ["source", "search", ..words] ->
      with_project(a, fn(db, project) { search_sources(db, project, string.join(words, " "), a) })
    ["conversation", "import", path] ->
      with_project(a, fn(db, project) { import_conversation(db, project, path, a) })
    ["conversation", "show", reference] ->
      with_project(a, fn(db, project) { show_conversation(db, project, reference, a) })
    ["conversation", "list"] -> with_project(a, fn(db, project) { list_conversations(db, project, a) })
    ["span", "add", reference] ->
      with_project(a, fn(db, project) { add_span(db, project, reference, a) |> reacting(db, project, a) })
    ["composition", "create"] -> with_project(a, fn(db, project) { create_composition(db, project, a) })
    ["composition", "list"] -> with_project(a, fn(db, project) { list_compositions(db, project, a) })
    ["composition", "show", reference] ->
      with_project(a, fn(db, project) { show_composition(db, project, reference, a) })
    ["composition", "add", reference, artifact_ref] ->
      with_project(a, fn(db, project) {
        use pin <- usage_then(pin_flags(a, service_follow()))
        use at <- usage_then(optional_int_flag(a, "at"))
        change(db, project, reference, service.AddItem(artifact_ref, pin, args.flag_or(a, "note", ""), at), a)
      })
    ["composition", "move", reference, from, to] ->
      with_project(a, fn(db, project) {
        use f <- usage_then(position_word(from))
        use t <- usage_then(position_word(to))
        change(db, project, reference, service.MoveItem(f, t), a)
      })
    ["composition", "remove", reference, position] ->
      with_project(a, fn(db, project) {
        use p <- usage_then(position_word(position))
        change(db, project, reference, service.RemoveItem(p), a)
      })
    ["composition", "note", reference, position, ..words] ->
      with_project(a, fn(db, project) {
        use p <- usage_then(position_word(position))
        change(db, project, reference, service.AnnotateItem(p, string.join(words, " ")), a)
      })
    ["composition", "export", reference] ->
      with_project(a, fn(db, project) { export_composition(db, project, reference, a) })
    ["composition", "pin", reference, position, which] ->
      with_project(a, fn(db, project) {
        use p <- usage_then(position_word(position))
        use pin <- usage_then(pin_word(which))
        change(db, project, reference, service.PinItem(p, pin), a)
      })
    ["entity", "add"] -> with_project(a, fn(db, project) { add_entity(db, project, a) })
    ["entity", "get", reference] -> with_project(a, fn(db, project) { get_entity(db, project, reference, a) })
    ["entity", "list"] -> with_project(a, fn(db, project) { list_entities(db, project, a) })
    ["entity", "search", ..words] ->
      with_project(a, fn(db, project) { search_entities(db, project, string.join(words, " "), a) })
    ["entity", "names", reference] -> with_project(a, fn(db, project) { entity_names(db, project, reference, a) })
    ["entity", "mention", reference, artifact_ref] ->
      with_project(a, fn(db, project) {
        case service.mention_entity(db, project, reference, artifact_ref, context(a)) {
          Ok(#(e, art)) -> Ok(artifact.alias(art) <> " now mentions " <> entity.alias(e) <> " " <> e.name)
          Error(f) -> Error(f)
        }
        |> reacting(db, project, a)
      })
    ["entity", "unmention", reference, artifact_ref] ->
      with_project(a, fn(db, project) {
        case service.unmention_entity(db, project, reference, artifact_ref, context(a)) {
          Ok(#(e, art)) -> Ok(artifact.alias(art) <> " no longer mentions " <> entity.alias(e) <> " " <> e.name)
          Error(f) -> Error(f)
        }
      })
    ["entity", "promote", tag_code] -> with_project(a, fn(db, project) { promote_tag(db, project, tag_code, a) })
    ["entity", "merge", ..] ->
      Error(Refused(
        "entities are never merged: a real person and their fictional version stay two entities; make the fictional one with --based-on to link them",
      ))
    ["relation", "add", subject, predicate, object] ->
      with_project(a, fn(db, project) { add_relation(db, project, subject, predicate, object, a) })
    ["relation", "get", reference] -> with_project(a, fn(db, project) { get_relation(db, project, reference, a) })
    ["relation", "list"] -> with_project(a, fn(db, project) { list_relations(db, project, a) })
    ["relation", "change", reference] ->
      with_project(a, fn(db, project) { change_relation(db, project, reference, a) })
    ["relation", "import", path] -> with_project(a, fn(db, project) { import_relations(db, project, path, a) })
    ["relation", "delete", ..] | ["relation", "remove", ..] ->
      Error(Refused(
        "relationships are not deleted: record the right one with --supersedes REL, and the old one stays readable",
      ))
    ["statement", "add", subject, predicate] ->
      with_project(a, fn(db, project) { add_statement(db, project, subject, predicate, "", a) })
    ["statement", "add", subject, predicate, object] ->
      with_project(a, fn(db, project) { add_statement(db, project, subject, predicate, object, a) })
    ["statement", "get", reference] -> with_project(a, fn(db, project) { get_statement(db, project, reference, a) })
    ["timeline"] -> with_project(a, fn(db, project) { show_timeline(db, project, a) })
    ["contradictions"] -> with_project(a, fn(db, project) { show_contradictions(db, project, a) })
    ["world", "list"] -> with_project(a, fn(db, project) { list_worlds(db, project, a) })
    ["knowledge", holder] -> with_project(a, fn(db, project) { show_knowledge(db, project, holder, a) })
    ["meaning", "index"] -> with_project(a, fn(db, project) { meaning_index(db, project, a) })
    ["meaning", "search", ..words] ->
      with_project(a, fn(db, project) { meaning_search(db, project, string.join(words, " "), a) })
    ["meaning", "status"] -> with_project(a, fn(db, project) { meaning_status(db, project, a) })
    ["meaning", "drop"] -> with_project(a, fn(db, project) { meaning_drop(db, project, a) })
    ["statement", "list"] -> with_project(a, fn(db, project) { list_statements(db, project, "", a) })
    ["statement", "search", ..words] if words != [] ->
      with_project(a, fn(db, project) { list_statements(db, project, string.join(words, " "), a) })
    ["statement", "change", reference] ->
      with_project(a, fn(db, project) { change_statement(db, project, reference, a) })
    ["statement", "delete", ..] | ["statement", "remove", ..] ->
      Error(Refused(
        "statements are not deleted: record the right one with --supersedes STM, and the old one stays readable",
      ))
    ["author", "add"] -> with_project(a, fn(db, project) { add_author_item(db, project, a) })
    ["author", "list"] -> with_project(a, fn(db, project) { list_author_items(db, project, a) })
    ["author", "get", reference] ->
      with_project(a, fn(db, project) {
        case service.find_author_item(db, project, reference) {
          Ok(item) -> Ok(show_author_item(item, a))
          Error(f) -> Error(f)
        }
      })
    ["author", "change", reference] -> with_project(a, fn(db, project) { change_author_item(db, project, reference, a) })
    ["author", "remove", reference] ->
      with_project(a, fn(db, project) {
        case service.remove_author_item(db, project, reference, args.flag_or(a, "reason", ""), context(a)) {
          Ok(item) -> Ok("removed " <> author.alias(item) <> "; it stays readable with author list --all")
          Error(f) -> Error(f)
        }
      })
    ["privacy"] -> with_project(a, fn(db, project) { show_privacy(db, project, a) })
    ["privacy", "allow-agents"] -> with_project(a, fn(db, project) { set_privacy(db, project, True, a) })
    ["privacy", "keep-private"] -> with_project(a, fn(db, project) { set_privacy(db, project, False, a) })
    ["export", dir] -> with_project(a, fn(db, project) { export_project(db, project, dir, a) })
    ["import", dir] ->
      // Check the folder first, so a mistyped path makes no database.
      case glust_fs.kind(dir) {
        glust_fs.Directory -> with_db(a, fn(db) { import_project(db, dir, a) })
        _ -> Error(Usage("no folder at " <> dir))
      }
    ["context", "build"] -> with_project(a, fn(db, project) { build_context(db, project, a) })
    _ -> Error(Usage("unknown command: " <> string.join(a.words, " ")))
  }
}

/// FR-CLI-004, NFR-018 (N15.5): a flag that no command takes is refused,
/// so a typo is not silently dropped. The help text is the list: every flag
/// a command reads is written there (check.sh checks this).
fn known_flags(parsed: Args) -> Result(Args, String) {
  let known = args.flag_names(help())
  case list.find(parsed.flags, fn(f) { !list.contains(known, f.0) }) {
    Ok(#(name, _)) -> Error("unknown option --" <> name)
    Error(Nil) -> Ok(parsed)
  }
}

fn help() -> String {
  "nabokov " <> version <> ": keep and classify the fragments of a novel

Commands:
  init                                  create or upgrade the database
  project create NAME | project list
  add --kind KIND --title TITLE [--content TEXT | --file PATH] [--tag facet:value]...
      [--date historical:DATE | --date fictional:DATE]...
      [--epistemic STATUS] [--canon STATUS] [DETAILS]
      [--from SRC SPAN]   where it came from (see span add)
      (--content - or no text option reads standard input; with
       --from, an empty text takes the quoted part of the source)
  get REF          list [FILTERS]          search WORDS... [FILTERS]
      FILTERS: --kind KIND --tag facet:value (repeat; all must match)
               --canon STATUS --epistemic STATUS
               --historical DATE --fictional DATE (e.g. 2017, 2016..2018)
  revise REF [--title TITLE] [--content TEXT | --file PATH]
  revise REF --restore N   bring back revision N as a new revision
  history REF      show REF REVISION      events [--artifact REF]
  diff REF [FROM [TO]] [--context N]   line diff of two revisions
      (default: the last two; --context lines around each change, 3)
  link FROM TYPE TO [--note TEXT] [--epistemic STATUS]    unlink FROM TYPE TO
  related REF [--type TYPE] [--depth N]   (both directions; depth 1 to 5)
      TYPE: derived_from inspired_by expands condenses contradicts supports
            revises supersedes combines splits references foreshadows explains
  classify REF KIND    canon REF STATUS --reason TEXT
  tag REF facet:value...    untag REF facet:value...    tags [--facet FACET]
  set REF DETAILS   change details; an empty value clears one
      DETAILS: --subtype TEXT --importance low|medium|high|essential
               --language TAG (en, es-PE) --metadata JSON-OBJECT
               --editorial raw|drafted|revised|polished|final
  meaning index --model PROVIDER/MODEL   embed artifacts for search by
      meaning (off until you run this; changed artifacts are embedded again)
  meaning search WORDS... [--model PROVIDER/MODEL] [--limit N]   closest in
      meaning, best first   meaning status   meaning drop --model PROVIDER/MODEL
  source add --type TYPE --title TITLE [--author NAME] [--date DATE]
      [--url URL] [--notes TEXT]          source get SRC-000001    source list
  source search WORDS   search sources and imported messages only
      (search WORDS without filters also lists hits in sources)
      TYPE: book article interview video document personal_note
  conversation import FILE [--format markdown|text|json] [--title TITLE]
      (format from the extension: .md .txt .json; - reads standard input)
  conversation show SRC-000002          conversation list
  span add REF --from SRC SPAN   add where an artifact came from
      SPAN in a conversation: --message N, then --start A --end B
           (characters, from 0, end not included) or --quote TEXT;
           neither means the whole message
      SPAN in another source: [--locator WHERE] [--quote TEXT]
           (WHERE such as p. 112)
  composition create --title TITLE --form FORM [--notes TEXT]
      FORM: scene, sequence, chapter, act, subplot, character_arc,
      montage, manuscript or other
  composition list      composition show CMP-000001
  composition add CMP REF [--at N] [--pin N | --pin-current] [--note TEXT]
      add an artifact; it follows its latest revision unless pinned.
      A REF of CMP-000002 puts that composition inside (never a cycle)
  composition move CMP FROM TO    composition remove CMP N
  composition note CMP N [TEXT]   (no TEXT clears the note)
  composition pin CMP N REVISION|current|latest
      items are named by position, from 1; artifacts are never changed
  composition export CMP [--headings] [--breaks] [--output FILE [--force]]
      the composition as a Markdown manuscript, marked as derived
  context build --objective TEXT [--from REF]... [--tag F:V]... [--kind K]...
                [--depth N] [--max-tokens N] [--include-private]
      a context package for one writing task, within a token budget
  entity add --kind KIND --name NAME --reality real|fictional
      [--alias A]... [--historical H]... [--external-id X]... [--notes TEXT]
      [--based-on REF]   (a fictional entity based on a real one; the two
      stay separate, and entities are never merged)
      KIND: person character organization location event technology
            concept object institution
  entity get CHR-000001    entity list [--kind KIND]    entity search WORDS
      (search looks in names, aliases, historical names and external ids)
  entity names ENT [--alias A]... [--historical H]... [--external-id X]...
      [--remove NAME]...   add or remove other names
  entity mention ENT REF     entity unmention ENT REF
  entity promote facet:value [--kind KIND] [--reality real|fictional]
      [--into ENT]   make an entity from a tag (or use ENT) and attach
      every artifact with the tag; the tags stay
  relation add SUBJECT PREDICATE OBJECT [--mutual] [--world W]
      [--status S] [--from DATE] [--to DATE] [--context TEXT]
      [--evidence REF]... [--confidence PERCENT] [--supersedes REL]
      one-way unless --mutual. W: real, fictional, reader,
      belief:ENT or possible:NAME (default: real if both entities are
      real, else fictional). S: an epistemic status (default unverified).
      Evidence is an artifact or a source (SRC-000001)
  relation get REL [--yaml]   relation import FILE   (flat YAML, as in
      spec 14.2; several relationships are separated by ---)
  relation list [--entity ENT] [--world W] [--at DATE] [--all] [--yaml]
      [--with-possible]   --at keeps those that hold at that time; --all
      adds superseded ones
  world list [--entity ENT] [--json]   the worlds that hold relationships or
      statements, with counts. Possible worlds (possible:NAME) are
      experiments: canon views leave them out unless you name one with
      --world or add --with-possible
  relation change REL [--status S] [--context TEXT] [--from DATE|--no-from]
      [--to DATE|--no-to] [--confidence N|--no-confidence]
      [--direction one_way|mutual] [--add-evidence REF]...
      [--remove-evidence REF]...   each change is a new revision
  canon [--kind KIND] [--tag T]...   the approved canon, and how much was
      superseded or rejected
  canon history [--artifact REF]   every canon decision with its reason and
      who made it, and every refused change
  timeline [--world W] [--entity ENT] [--with-possible]   dated artifacts and the periods of
      relationships and statements, earliest first; --entity keeps what
      mentions it or is about it
  contradictions [--world W] [--entity ENT] [--with-possible]   statements that cannot all
      hold: opposite claims in one world, two values for one predicate
      (may be a conflict), and statements that evidence contradicts
  statement add SUBJECT PREDICATE [OBJECT | --value TEXT] [--not]
      [--world W] [--status S] [--from DATE] [--to DATE] [--context TEXT]
      [--supports REF]... [--contradicts REF]... [--confidence PERCENT]
      [--supersedes STM] [--basis B] [--told-by ENT]   a fact about an entity
      in one world; --not says it does not hold there. In a belief or the
      reader's world, --basis says how they came to it: told (--told-by
      who), witnessed, inferred, suspects, could_discover. Statements are
      optional
  knowledge ENT|reader   what a character, a person or the reader holds,
      against the fiction: knows, mistaken, unconfirmed, could find out,
      and what they do not know
  statement get STM   statement list [--entity ENT] [--world W] [--at DATE]
      [--all] [--with-possible]   statement search WORDS (in predicates, values, context)
  statement change STM [--status S] [--context TEXT] [--from DATE|--no-from]
      [--to DATE|--no-to] [--confidence N|--no-confidence] [--supports REF]...
      [--contradicts REF]... [--remove-evidence REF]...
  author add --kind K --text TEXT [--scope WHERE]   record a confirmed
      preference, current_intention, long_term_intention or constraint
      (the author only)   author list [--kind K] [--all]   author get AUT
  author change AUT [--kind K] [--text TEXT] [--scope WHERE]
  author remove AUT [--reason TEXT]   kept, with the reason, for list --all
  privacy          whether AI tools may read private material (memories and
      items tagged privacy:private); they may not unless the author allows it
  privacy allow-agents --reason WHY   privacy keep-private --reason WHY
  action list [--status available|partial|not_built] [--dimension D]
      the act model: what Nabokov can do, who may do it and whether it
      runs today   action show NAME   one action in full
  action propose ACTION [--target REF]... --motivation TEXT
      [--observation TEXT]... [--benefit TEXT] [--cost TEXT] [--risk TEXT]...
      propose an action without running it; it waits in the inbox
  proposal list [--status pending|accepted|declined|withdrawn]
  proposal get PRP    proposal accept PRP [--reason TEXT]
  proposal decline PRP --reason TEXT    proposal withdraw PRP [--reason TEXT]
      only the author accepts or declines; accepting runs nothing yet
  inbox            what waits for the author: suggestions, research
      opportunities, inconsistencies, approvals, and recent decisions
  autonomy         the project's level: manual, advisory, approval (the
      default) or delegated, and its policies
  autonomy set LEVEL --reason WHY   the author only
  autonomy check ACTION [--target REF]... [--provider P] [--tokens N]
      [--depth N]   allowed, needs approval or blocked, and why; runs nothing
  policy grant ACTION [--kind K]... [--provider P] [--max-tokens N]
      [--until DATE] [--private] [--max-depth N] --reason WHY
      let AI tools run one action alone at the delegated level (the author only)
  policy list   policy get POL   policy revoke POL --reason WHY
  run start ACTION --input JSON [--input JSON]... [--proposal PRP]
      [--model PROVIDER/MODEL] [--max-steps N] [--max-seconds N]
      [--max-tokens N] [--hold]
      carry out an action once per input, within limits, as a recorded run;
      an action that calls a model (extract, summarize) needs --model and
      --max-tokens; exits 1 when a step fails or a limit stops it
  models   the AI models this build knows, as provider/model
  run list [--status S]   run get RUN   run resume RUN
  run cancel RUN --reason WHY   the author or whoever started it
  plan create --title T --step JSON [--step JSON]...
      write a plan: each step is {\"action\": A, \"inputs\": [JSON...]}, with
      optional \"after\": [earlier step numbers] and \"gate\": true; nothing runs
  plan run PLN     run the steps in order, stopping before a gate the author
      has not approved; exits 1 when the plan fails
  plan approve PLN --step N   open a gate (the author only); runs nothing
  plan list [--status S]   plan get PLN   plan cancel PLN --reason WHY
  feedback give PRP|RUN KIND [--note TEXT]   what you did with an AI tool's
      suggestion: modified, corrected or revoked (with a note) for an
      accepted proposal; accepted, rejected, modified or corrected for a
      finished run. Accepting or declining a proposal records it by itself;
      a revoked proposal no longer runs
  feedback list [--kind K] [--about PRP|RUN]   feedback get FBK
  candidate list [--status pending|kept|discarded] [--from SRC]
      what a model found in a conversation (run start extract), waiting for
      review   candidate get CND
  candidate keep CND [--kind K] [--title T]   capture it as an artifact whose
      text is the quote, with a span to the message (the author only)
  candidate discard CND --reason WHY   it stays listed (the author only)
  opportunity discover   pair up artifacts that share entities, sources,
      themes or dates and are not linked yet; each pair is kept open for you
  opportunity list [--status open|accepted|dismissed] [--about ART]
      opportunity get OPP
  opportunity accept OPP [--note TEXT]   opportunity dismiss OPP --reason WHY
      the author only; nothing is linked for you, and a dismissed pair is not
      found again
  inference add --text TEXT --evidence REF... [--kind K] [--scope WHERE]
      [--differs-from AUT]...   an AI tool's hypothesis about the author,
      with the artifacts, FBK-, PRP- or RUN- it rests on (not the author)
  inference list [--status held|confirmed|rejected|revoked]   inference get INF
  inference change INF [--kind K] [--text TEXT] [--scope WHERE]
      [--differs-from AUT|none]...   inference confirm INF (becomes an AUT item)
  inference reject INF --reason WHY   inference revoke INF --reason WHY
  subscription add ART [--watch theme:VALUE|ENT]... [--reason WHY]
      ART watches for new material that carries one of its themes or
      entities (all of them by default); new material is compared with it
      when added, tagged, mentioned or given a span (the author only)
  subscription list [--status active|cancelled] [--about ART]
      subscription get SUB   subscription cancel SUB --reason WHY
  subscription check   compare the new material now (also runs by itself)
  export DIR [--exclude-private]   the whole project as plain files in a
      new folder: Markdown, JSON Lines and a manifest (see the export format)
  import DIR       bring an export folder back as a project in a new
      database; its manifest and hashes are checked first, and ids and
      event numbers are kept
  mcp              serve the database to an AI client over MCP (stdio)
  serve [--port N] [--requests N] [--read-only]
                   web pages on 127.0.0.1 (default port 8080; 0 picks a
                   free one; --requests stops after N requests). The address
                   it prints has a key that lets the pages change data;
                   --read-only opens the database read-only and has no key
  serve --public-url https://HOST --sign-in-to ADDRESS --sender outbox
                   remote mode behind a reverse proxy: every page needs a
                   sign-in by a one-time link. The outbox sender writes the
                   links to a file next to the database and sends nothing
  web sessions [--log]   signed-in browsers, or the sign-in log
  web sign-out --all | --session N   end sessions (for a lost phone)
  doctor [--replay]   check the database (integrity, numbers, events, links);
                   --replay also rebuilds every record from the events
  backup PATH      write a consistent copy, then check it
  restore PATH [--force]   check a backup, then replace the database with it
                           (keeps the old one as FILE.before-restore-TIME)
  version          help

Options: --db FILE (or NABOKOV_DB; default nabokov.db),
         --project NAME (or NABOKOV_PROJECT; not needed while the database
         has one project, and init makes one, My novel),
         --as author|agent:NAME, --json
REF is a number (184), an alias (SCN-000184) or a machine id."
}

// Web pages -------------------------------------------------------------------

/// `nabokov serve`: web pages until stopped, or until `--requests`
/// requests have been answered (for scripts and tests). `writable` is
/// False with `--read-only`.
fn serve(db: Connection, a: Args, writable: Bool) -> Result(String, Failure) {
  use port <- usage_then(whole_number(args.flag_or(a, "port", "8080"), "--port", 0, 65_535))
  use requests <- usage_then(case args.flag(a, "requests") {
    Ok(text) -> result.map(whole_number(text, "--requests", 1, 1_000_000), Some)
    Error(Nil) -> Ok(None)
  })
  // The key that unlocks the pages that write: 32 random bytes, new each
  // time the server starts, never stored.
  use key <- usage_then(case writable {
    False -> Ok(None)
    True ->
      case glust_hash.random_hex(32) {
        Ok(key) -> Ok(Some(key))
        Error(message) -> Error("cannot make a key for the pages that write (" <> message <> "); try --read-only")
      }
  })
  case glust_http.listen(port) {
    Error(glust_http.HttpError(message)) -> Error(Storage("cannot listen on port " <> int.to_string(port) <> ": " <> message))
    Ok(listener) -> {
      let assert Ok(bound) = glust_http.port(listener)
      let address = "http://127.0.0.1:" <> int.to_string(bound) <> "/"
      case key {
        Some(k) -> io.println("serving " <> address <> "?key=" <> k <> " (open this address; the key lets the pages change data)")
        None -> io.println("serving " <> address <> " (read-only)")
      }
      let site = web.Site(db, bound, key)
      let handler = fn(request) { web.serve_request(site, request) }
      case requests {
        Some(n) -> answer(listener, handler, n)
        None -> {
          let glust_http.HttpError(message) = glust_http.serve(listener, handler)
          Error(Storage("the server stopped: " <> message))
        }
      }
    }
  }
}

/// `serve --public-url`: remote mode behind a reverse proxy (N13.3).
fn serve_remote(db: Connection, a: Args, writable: Bool) -> Result(String, Failure) {
  use port <- usage_then(whole_number(args.flag_or(a, "port", "8080"), "--port", 0, 65_535))
  use requests <- usage_then(case args.flag(a, "requests") {
    Ok(text) -> result.map(whole_number(text, "--requests", 1, 1_000_000), Some)
    Error(Nil) -> Ok(None)
  })
  use public <- usage_then(signin.parse_public_url(args.flag_or(a, "public-url", "")))
  use allowed <- usage_then(case args.all(a, "sign-in-to") {
    [] -> Error("remote mode needs the author's address: --sign-in-to ADDRESS")
    typed -> list.try_map(typed, signin.parse_email)
  })
  use sender <- usage_then(case args.flag(a, "sender") {
    Ok("outbox") -> Ok(sign_in.Outbox(sign_in.outbox_path(db_path(a))))
    Ok(other) ->
      Error("no sender " <> other <> " yet; only outbox, which writes links to a file and sends nothing (a real sender waits on the owner's choice)")
    Error(Nil) -> Error("remote mode needs a way to send links: --sender outbox (a file next to the database, for trials)")
  })
  let _ = sign_in.forget_old_links(db, glust_time.now_ms())
  case glust_http.listen(port) {
    Error(glust_http.HttpError(message)) -> Error(Storage("cannot listen on port " <> int.to_string(port) <> ": " <> message))
    Ok(listener) -> {
      let assert Ok(bound) = glust_http.port(listener)
      io.println(
        "serving "
        <> public.origin
        <> "/ through http://127.0.0.1:"
        <> int.to_string(bound)
        <> "/ (remote mode; sign in at "
        <> public.origin
        <> "/sign-in"
        <> case writable {
          True -> ")"
          False -> "; read-only)"
        },
      )
      case sender {
        sign_in.Outbox(path) ->
          io.println("trial sender: links are written to " <> path <> " and sent to no one")
      }
      let remote = web.Remote(db, public, allowed, sender, writable)
      let handler = fn(request) { web.serve_remote(remote, request) }
      case requests {
        Some(n) -> answer(listener, handler, n)
        None -> {
          let glust_http.HttpError(message) = glust_http.serve(listener, handler)
          Error(Storage("the server stopped: " <> message))
        }
      }
    }
  }
}

/// `web sessions`: the signed-in browsers, or with --log the sign-in log.
fn web_sessions(db: Connection, a: Args) -> Result(String, Failure) {
  let json_out = args.has(a, "json")
  case args.has(a, "log") {
    True -> {
      use entries <- result.try(result.map_error(sign_in.log_entries(db, 200), Storage))
      let items =
        list.map(entries, fn(e) {
          json.JObject([
            #("number", json.JInt(e.number)),
            #("at", json.JString(glust_time.to_rfc3339(e.at))),
            #("what", json.JString(e.what)),
            #("channel", json.JString(e.channel)),
            #("address", json.JString(e.address)),
            #("outcome", json.JString(e.outcome)),
            #("client", json.JString(e.client)),
          ])
        })
      case json_out {
        True -> Ok(json.to_string(json.JObject([#("log", json.JArray(items))])))
        False ->
          case entries {
            [] -> Ok("no sign-ins yet")
            _ ->
              Ok(
                list.map(entries, fn(e) {
                  glust_time.to_rfc3339(e.at)
                  <> "  "
                  <> e.what
                  <> case e.address {
                    "" -> ""
                    addr -> "  " <> addr
                  }
                  <> case e.outcome {
                    "" -> ""
                    o -> "  (" <> o <> ")"
                  }
                  <> case e.client {
                    "" -> ""
                    c -> "  from " <> c
                  }
                })
                |> string.join("\n"),
              )
          }
      }
    }
    False -> {
      use found <- result.try(result.map_error(sign_in.sessions(db), Storage))
      let now = glust_time.now_ms()
      let state = fn(st: sign_in.Stored) {
        case signin.session_state(st.session, now) {
          signin.Active -> "active"
          signin.SignedOut -> "signed out"
          signin.Idle -> "ended (idle)"
          signin.TooOld -> "ended (30 days)"
        }
      }
      case json_out {
        True ->
          Ok(
            json.to_string(
              json.JObject([
                #(
                  "sessions",
                  json.JArray(
                    list.map(found, fn(st) {
                      json.JObject([
                        #("number", json.JInt(st.number)),
                        #("address", json.JString(st.session.address.value)),
                        #("started", json.JString(glust_time.to_rfc3339(st.session.created_at))),
                        #("last_used", json.JString(glust_time.to_rfc3339(st.session.last_used_at))),
                        #("state", json.JString(state(st))),
                        #("device", json.JString(st.session.device)),
                      ])
                    }),
                  ),
                ),
              ]),
            ),
          )
        False ->
          case found {
            [] -> Ok("no sessions")
            _ ->
              Ok(
                list.map(found, fn(st) {
                  int.to_string(st.number)
                  <> "  "
                  <> state(st)
                  <> "  "
                  <> st.session.address.value
                  <> "  started "
                  <> glust_time.to_rfc3339(st.session.created_at)
                  <> ", last used "
                  <> glust_time.to_rfc3339(st.session.last_used_at)
                  <> case st.session.device {
                    "" -> ""
                    d -> "  " <> d
                  }
                })
                |> string.join("\n"),
              )
          }
      }
    }
  }
}

/// `web sign-out --all` or `--session N`: end sessions from the command line.
fn web_sign_out(db: Connection, a: Args) -> Result(String, Failure) {
  use which <- usage_then(case args.has(a, "all"), args.flag(a, "session") {
    True, Error(Nil) -> Ok(None)
    False, Ok(text) -> result.map(whole_number(text, "--session", 1, 1_000_000_000), Some)
    True, Ok(_) -> Error("give --all or --session N, not both")
    False, Error(Nil) -> Error("give --all, or --session N from nabokov web sessions")
  })
  use n <- result.try(result.map_error(sign_in.sign_out(db, which, "signed out from the command line", glust_time.now_ms()), Storage))
  case args.has(a, "json") {
    True -> Ok(json.to_string(json.JObject([#("signed_out", json.JInt(n))])))
    False ->
      case n, which {
        0, Some(number) -> Error(Refused("no open session " <> int.to_string(number)))
        1, _ -> Ok("signed out 1 session")
        _, _ -> Ok("signed out " <> int.to_string(n) <> " sessions")
      }
  }
}

fn answer(listener: glust_http.Listener, handler: fn(glust_http.Request) -> glust_http.Response, left: Int) -> Result(String, Failure) {
  case left {
    0 -> {
      let _ = glust_http.close(listener)
      Ok("")
    }
    _ ->
      case glust_http.handle_one(listener, handler) {
        Ok(Nil) -> answer(listener, handler, left - 1)
        Error(glust_http.HttpError(message)) -> Error(Storage("the server stopped: " <> message))
      }
  }
}

fn whole_number(text: String, name: String, low: Int, high: Int) -> Result(Int, String) {
  case int.parse(text) {
    Ok(n) if n >= low && n <= high -> Ok(n)
    _ -> Error(name <> " is a number from " <> int.to_string(low) <> " to " <> int.to_string(high))
  }
}

// Setup ---------------------------------------------------------------------

fn db_path(a: Args) -> String {
  case args.flag(a, "db") {
    Ok(path) -> path
    Error(_) ->
      case process.get_env("NABOKOV_DB") {
        Ok(path) -> path
        Error(_) -> "nabokov.db"
      }
  }
}

fn with_db(a: Args, body: fn(Connection) -> Result(String, Failure)) -> Result(String, Failure) {
  case store.open(db_path(a)) {
    Error(message) -> Error(Storage(message))
    Ok(db) -> {
      let result = body(db)
      let _ = glust_sqlite.close(db)
      result
    }
  }
}

/// Open an existing database for reading and writing. Unlike `with_db`, a
/// missing file is an error, so a mistyped `--db` makes nothing.
fn with_existing_db(a: Args, body: fn(Connection) -> Result(String, Failure)) -> Result(String, Failure) {
  let path = db_path(a)
  case glust_fs.kind(path) {
    glust_fs.File -> with_db(a, body)
    _ -> Error(Storage("no database at " <> path))
  }
}

/// For checks: open the database as it is, read-only, so a check never
/// migrates or changes the file (GL0.8). A missing file is an error.
fn with_db_read_only(a: Args, body: fn(Connection) -> Result(String, Failure)) -> Result(String, Failure) {
  let path = db_path(a)
  case glust_fs.kind(path) {
    glust_fs.File ->
      case glust_sqlite.open_read_only(path) {
        Error(glust_sqlite.SqlError(message)) -> Error(Storage("cannot open " <> path <> ": " <> message))
        Ok(db) -> {
          let result = body(db)
          let _ = glust_sqlite.close(db)
          result
        }
      }
    _ -> Error(Storage("no database at " <> path))
  }
}

fn with_project(
  a: Args,
  body: fn(Connection, store.Project) -> Result(String, Failure),
) -> Result(String, Failure) {
  let name = case args.flag(a, "project") {
    Ok(name) -> Ok(name)
    Error(_) -> process.get_env("NABOKOV_PROJECT")
  }
  case name {
    // FR-PRJ-004: without a name, the only project is the default.
    Error(_) ->
      with_db(a, fn(db) {
        case service.list_projects(db) {
          Error(failure) -> Error(failure)
          Ok([project]) -> body(db, project)
          Ok([]) ->
            Error(Usage("this database has no project yet; run nabokov init, or nabokov project create NAME"))
          Ok(projects) ->
            Error(Usage(
              "say which project with --project NAME or NABOKOV_PROJECT; this database has "
              <> string.join(list.map(projects, fn(p) { p.name }), ", "),
            ))
        }
      })
    Ok(name) ->
      with_db(a, fn(db) {
        case service.find_project(db, name) {
          Error(failure) -> Error(failure)
          Ok(project) -> body(db, project)
        }
      })
  }
}

/// The project `init` makes in a new database (FR-PRJ-003).
const default_project = "My novel"

fn context(a: Args) -> Context {
  service.context(kinds.parse_actor(args.flag_or(a, "as", "author")))
}

// Commands ------------------------------------------------------------------

fn create_project(db: Connection, name: String) -> Result(String, Failure) {
  case service.create_project(db, name) {
    Ok(project) -> Ok("created project " <> project.name)
    Error(failure) -> Error(failure)
  }
}

fn list_projects(db: Connection, a: Args) -> Result(String, Failure) {
  case service.list_projects(db) {
    Error(failure) -> Error(failure)
    Ok(projects) ->
      // FR-PRJ-002: each project with when it was made and how many
      // artifacts it holds.
      case list.try_map(projects, fn(p) {
        result.map(store.count_artifacts(db, p.id), fn(n) { #(p, n) })
      }) {
        Error(message) -> Error(Storage(message))
        Ok(counted) ->
          case args.has(a, "json") {
            True ->
              Ok(json.to_string(json.JArray(list.map(counted, fn(pair) {
                let #(p, n) = pair
                json.JObject([
                  #("id", json.JString(p.id)),
                  #("name", json.JString(p.name)),
                  #("created_at", json.JString(p.created_at)),
                  #("artifact_count", json.JInt(n)),
                ])
              }))))
            False ->
              Ok(string.join(
                list.map(counted, fn(pair) {
                  let #(p, n) = pair
                  p.name <> "  (" <> int.to_string(n) <> case n {
                    1 -> " artifact"
                    _ -> " artifacts"
                  } <> ", created " <> p.created_at <> ")"
                }),
                "\n",
              ))
          }
      }
  }
}

fn add(db: Connection, project: store.Project, a: Args) -> Result(String, Failure) {
  case span_ask(a), new_artifact(a) {
    Error(failure), _ | _, Error(failure) -> Error(failure)
    Ok(ask), Ok(input) ->
      case service.capture_with_spans(db, project, input, case ask {
          Some(one) -> [one]
          None -> []
        }, context(a)) {
        Ok(#(captured, same, spans)) -> {
          warn_duplicates(same)
          Ok(with_spans(captured, spans, a))
        }
        Error(failure) -> Error(failure)
      }
  }
}

/// `--from SRC-000002 --message 3 [--start 10 --end 42 | --quote "..."]`
/// points the artifact at the part of a source it came from. A source with
/// no stored text takes `--locator "p. 112"` and an optional `--quote`.
fn span_ask(a: Args) -> Result(Option(service.SpanAsk), Failure) {
  let number = fn(name) {
    case args.flag(a, name) {
      Error(_) -> Ok(None)
      Ok(raw) ->
        case int.parse(raw) {
          Ok(n) -> Ok(Some(n))
          Error(_) -> Error(Usage("--" <> name <> " must be a whole number; got " <> raw))
        }
    }
  }
  let text = fn(name) { option.from_result(args.flag(a, name)) }
  case args.flag(a, "from"), number("message"), number("start"), number("end") {
    _, Error(f), _, _ | _, _, Error(f), _ | _, _, _, Error(f) -> Error(f)
    Ok(source_ref), Ok(message), Ok(start), Ok(end) ->
      Ok(Some(service.SpanAsk(
        source_ref,
        span.Request(message: message, start: start, end: end, quote: text("quote"), locator: text("locator")),
      )))
    Error(_), Ok(None), Ok(None), Ok(None) ->
      case args.has(a, "quote") || args.has(a, "locator") {
        True -> Error(Usage("--quote and --locator need --from with a source, such as --from SRC-000002"))
        False -> Ok(None)
      }
    Error(_), _, _, _ ->
      Error(Usage("--message, --start and --end need --from with a source, such as --from SRC-000002"))
  }
}

fn with_spans(a: Artifact, spans: List(Span), flags: Args) -> String {
  case args.has(flags, "json"), spans {
    True, _ -> json.to_string(artifact_with_spans(a, spans))
    False, [] -> show(a, flags)
    False, _ -> show(a, flags) <> "\n\n" <> spans_text(spans)
  }
}

fn artifact_with_spans(a: Artifact, spans: List(Span)) -> json.Json {
  case artifact.snapshot(a) {
    json.JObject(fields) -> json.JObject(list.append(fields, [#("source_spans", json.JArray(list.map(spans, span.snapshot)))]))
    other -> other
  }
}

fn spans_text(spans: List(Span)) -> String {
  "from:\n" <> string.join(list.map(spans, fn(s) { "  " <> span.describe(s) }), "\n")
}

/// `span add REF --from SRC-... ...`: add where an artifact came from.
fn add_span(db: Connection, project: store.Project, reference: String, a: Args) -> Result(String, Failure) {
  case span_ask(a) {
    Error(f) -> Error(f)
    Ok(None) -> Error(Usage("say which source with --from, such as --from SRC-000002"))
    Ok(Some(ask)) ->
      case service.attach_span(db, project, reference, ask, context(a)) {
        Error(f) -> Error(f)
        Ok(#(found, s)) ->
          case args.has(a, "json") {
            True -> Ok(json.to_string(span.snapshot(s)))
            False -> Ok(artifact.alias(found) <> " from " <> span.describe(s))
          }
      }
  }
}

/// FR-ART-012: capturing the same text twice is allowed, but the author
/// should know. The warning goes to standard error, so `--json` output
/// stays clean.
fn warn_duplicates(same: List(String)) -> Nil {
  case same {
    [] -> Nil
    _ -> io.println_error("nabokov: note: the same text is already in " <> string.join(same, ", "))
  }
}

/// FR-CLI-002 (N15.6): the text comes from `--content TEXT`, from
/// `--content -` (standard input) or from `--file PATH`. `None` when none
/// is given, so the caller decides (standard input, or keep the old text).
fn given_content(a: Args) -> Result(Option(String), Failure) {
  case args.flag(a, "content"), args.flag(a, "file") {
    Ok(_), Ok(_) -> Error(Usage("give the text with --content or --file, not both"))
    Ok("-"), Error(_) ->
      case process.read_all_input() {
        Ok(text) -> Ok(Some(text))
        Error(_) -> Error(Usage("--content - reads standard input, and it could not be read"))
      }
    Ok(text), Error(_) -> Ok(Some(text))
    Error(_), Ok(path) ->
      case glust_fs.read_text(path) {
        Ok(text) -> Ok(Some(text))
        Error(_) -> Error(Usage("cannot read --file " <> path))
      }
    Error(_), Error(_) -> Ok(None)
  }
}

fn new_artifact(a: Args) -> Result(artifact.NewArtifact, Failure) {
  // With a source, an empty text takes the quoted part of it.
  let from_source = args.has(a, "from")
  let content = case given_content(a) {
    Error(f) -> Error(f)
    Ok(Some(text)) -> Ok(text)
    Ok(None) if from_source -> Ok("")
    Ok(None) ->
      case process.read_all_input() {
        Ok(text) -> Ok(text)
        Error(_) -> Error(Usage("give the text with --content, --file or on standard input"))
      }
  }
  let kind = case args.flag(a, "kind") {
    Ok(code) -> result_usage(kinds.parse_kind(code))
    Error(_) -> Error(Usage("say what kind of artifact with --kind, e.g. --kind idea"))
  }
  case
    content,
    kind,
    args.flag(a, "title"),
    result_usage(kinds.parse_epistemic(args.flag_or(a, "epistemic", "unverified"))),
    result_usage(kinds.parse_canon(args.flag_or(a, "canon", "not_applicable"))),
    parse_tags(args.all(a, "tag")),
    parse_dates(args.all(a, "date"))
  {
    Ok(text), Ok(k), Ok(title), Ok(e), Ok(c), Ok(tags), Ok(dated) ->
      case details_from_flags(a, details.none()) {
        Ok(extra) -> Ok(NewArtifact(k, title, text, e, c, tags, dated, extra))
        Error(f) -> Error(f)
      }
    Error(f), _, _, _, _, _, _ -> Error(f)
    _, Error(f), _, _, _, _, _ -> Error(f)
    _, _, Error(_), _, _, _, _ -> Error(Usage("give a title with --title"))
    _, _, _, Error(f), _, _, _ -> Error(f)
    _, _, _, _, Error(f), _, _ -> Error(f)
    _, _, _, _, _, Error(f), _ -> Error(f)
    _, _, _, _, _, _, Error(f) -> Error(f)
  }
}

/// FR-ART-013, FR-ART-014: `--subtype`, `--importance`, `--language`,
/// `--editorial` and `--metadata` change the matching field of `base`.
/// An empty value clears the field; `--metadata '{}'` clears the metadata.
/// The core checks the rules (lengths, language tag, metadata size).
fn details_from_flags(a: Args, base: Details) -> Result(Details, Failure) {
  let text = fn(name, current) {
    case args.flag(a, name) {
      Ok(value) -> Some(value)
      Error(_) -> current
    }
  }
  let metadata = case args.flag(a, "metadata") {
    Error(_) -> Ok(base.metadata)
    Ok(raw) ->
      case json_bridge.parse(raw) {
        Ok(value) -> Ok(value)
        Error(message) -> Error(Usage("--metadata is not valid JSON: " <> message))
      }
  }
  case
    flag_code(a, "importance", base.importance, details.parse_importance),
    flag_code(a, "editorial", base.editorial, details.parse_editorial),
    metadata
  {
    Ok(importance), Ok(editorial), Ok(m) ->
      Ok(Details(
        subtype: text("subtype", base.subtype),
        importance: importance,
        language: text("language", base.language),
        editorial: editorial,
        metadata: m,
      ))
    Error(f), _, _ -> Error(f)
    _, Error(f), _ -> Error(f)
    _, _, Error(f) -> Error(f)
  }
}

/// A coded flag: absent keeps `current`, empty clears it, anything else is
/// parsed. (A top-level function, because Gleam's local functions are not
/// generic and this one is used for two types.)
fn flag_code(
  a: Args,
  name: String,
  current: Option(t),
  parse: fn(String) -> Result(t, String),
) -> Result(Option(t), Failure) {
  case args.flag(a, name) {
    Error(_) -> Ok(current)
    Ok(value) ->
      case string.trim(value) {
        "" -> Ok(None)
        trimmed ->
          case parse(trimmed) {
            Ok(parsed) -> Ok(Some(parsed))
            Error(message) -> Error(Usage(message))
          }
      }
  }
}

/// `set REF [--subtype S] [--importance I] [--language L] [--editorial E]
/// [--metadata JSON]`: change the details of an artifact. One event lists
/// only the fields that changed.
fn set_details(db: Connection, project: store.Project, reference: String, a: Args) -> Result(String, Failure) {
  case find(db, project, reference) {
    Error(f) -> Error(f)
    Ok(current) ->
      case details_from_flags(a, current.details) {
        Error(f) -> Error(f)
        Ok(wanted) -> save(db, artifact.set_details(context(a), current, wanted, glust_uuid.v7()), a)
      }
  }
}

fn result_usage(result: Result(a, String)) -> Result(a, Failure) {
  case result {
    Ok(value) -> Ok(value)
    Error(message) -> Error(Usage(message))
  }
}

fn parse_tags(codes: List(String)) -> Result(List(artifact.Tag), Failure) {
  list.fold(codes, Ok([]), fn(acc, code) {
    case acc, artifact.parse_tag(code) {
      Ok(tags), Ok(tag) -> Ok(list.append(tags, [tag]))
      Error(f), _ -> Error(f)
      _, Error(message) -> Error(Usage(message))
    }
  })
}

fn parse_dates(codes: List(String)) -> Result(List(artifact.DatedReference), Failure) {
  list.fold(codes, Ok([]), fn(acc, code) {
    case acc, split_dimension(code) {
      Error(f), _ -> Error(f)
      _, Error(message) -> Error(Usage(message))
      Ok(found), Ok(reference) -> Ok(list.append(found, [reference]))
    }
  })
}

fn split_dimension(code: String) -> Result(artifact.DatedReference, String) {
  artifact.parse_dated(code)
}

fn find(db: Connection, project: store.Project, reference: String) -> Result(Artifact, Failure) {
  service.find(db, project, reference)
}

fn get(db: Connection, project: store.Project, reference: String, a: Args) -> Result(String, Failure) {
  case find(db, project, reference) {
    Error(f) -> Error(f)
    Ok(found) ->
      case store.links_of(db, found.id), service.spans_of(db, found), service.compositions_with(db, found) {
        Error(message), _, _ -> Error(Storage(message))
        _, Error(f), _ | _, _, Error(f) -> Error(f)
        Ok(links), Ok(spans), Ok(places) -> {
          let current = list.filter(links, link.is_open)
          case args.has(a, "json") {
            True ->
              case artifact_with_spans(found, spans) {
                json.JObject(fields) ->
                  Ok(json.to_string(json.JObject(list.append(fields, [
                    #("links", json.JArray(list.map(current, link.snapshot))),
                    #("compositions", json.JArray(list.map(places, fn(p) {
                      json.JObject([
                        #("composition", json.JString(p.0)),
                        #("title", json.JString(p.1)),
                        #("position", json.JInt(p.2)),
                      ])
                    }))),
                  ]))))
                other -> Ok(json.to_string(other))
              }
            False -> {
              let links_part = case current {
                [] -> ""
                _ -> "\n\nlinks:\n" <> string.join(list.map(current, fn(l) { link_line(db, found, l) }), "\n")
              }
              let spans_part = case spans {
                [] -> ""
                _ -> "\n\n" <> spans_text(spans)
              }
              let places_part = case places {
                [] -> ""
                _ ->
                  "\n\nin compositions:\n"
                  <> string.join(
                    list.map(places, fn(p) { "  " <> p.0 <> " item " <> int.to_string(p.2) <> "  " <> p.1 }),
                    "\n",
                  )
              }
              Ok(show(found, a) <> links_part <> spans_part <> places_part)
            }
          }
        }
      }
  }
}

/// `-> supports IDE-000003 (note)` for an outgoing link, `<-` for incoming.
fn link_line(db: Connection, here: Artifact, l: Link) -> String {
  let #(arrow, other) = case l.from_id == here.id {
    True -> #("  -> ", l.to_id)
    False -> #("  <- ", l.from_id)
  }
  // FR-LNK-003: the link's own epistemic status, beside its note.
  arrow
  <> link.type_code(l.link_type)
  <> " "
  <> store.alias_of(db, other)
  <> " ["
  <> kinds.epistemic_code(l.epistemic)
  <> "]"
  <> case l.note {
    "" -> ""
    note -> "  (" <> note <> ")"
  }
}

/// FR-LNK-001, 003, 006: a typed, directed link with an optional note.
fn link_artifacts(
  db: Connection,
  project: store.Project,
  from_ref: String,
  type_code: String,
  to_ref: String,
  a: Args,
) -> Result(String, Failure) {
  case
    find(db, project, from_ref),
    result_usage(link.parse_type(type_code)),
    find(db, project, to_ref),
    optional(a, "epistemic", kinds.parse_epistemic)
  {
    Error(f), _, _, _ -> Error(f)
    _, Error(f), _, _ -> Error(f)
    _, _, Error(f), _ -> Error(f)
    _, _, _, Error(f) -> Error(f)
    Ok(from), Ok(t), Ok(to), Ok(epistemic) ->
      case
        service.link(
          db,
          from,
          t,
          to,
          args.flag_or(a, "note", ""),
          option.unwrap(epistemic, kinds.Unverified),
          context(a),
        )
      {
        Error(f) -> Error(f)
        Ok(_) -> Ok("linked " <> artifact.alias(from) <> " " <> type_code <> " " <> artifact.alias(to))
      }
  }
}

/// FR-LNK-005: neighbours, and neighbours of neighbours, each once.
fn related(db: Connection, project: store.Project, reference: String, a: Args) -> Result(String, Failure) {
  let depth = case int.parse(args.flag_or(a, "depth", "1")) {
    Ok(n) if n >= 1 && n <= 5 -> Ok(n)
    _ -> Error(Usage("--depth is a number from 1 to 5"))
  }
  case find(db, project, reference), optional(a, "type", link.parse_type), depth {
    Error(f), _, _ -> Error(f)
    _, Error(f), _ -> Error(f)
    _, _, Error(f) -> Error(f)
    Ok(start), Ok(only), Ok(n) ->
      case service.related(db, project, start, only, n), args.has(a, "json") {
        Error(f), _ -> Error(f)
        // FR-CON-002: the same entries as the MCP tool's `related` list.
        Ok(found), True ->
          Ok(json.to_string(json.JArray(list.map(found, fn(pair) {
            case artifact.snapshot(pair.0) {
              json.JObject(fields) -> json.JObject(list.append(fields, [#("distance", json.JInt(pair.1))]))
              other -> other
            }
          }))))
        Ok([]), False -> Ok("nothing linked to " <> artifact.alias(start))
        Ok(found), False ->
          Ok(string.join(
            list.map(found, fn(pair) {
              let #(other, steps) = pair
              artifact.alias(other) <> "  " <> other.title <> "  (" <> int.to_string(steps) <> case steps {
                1 -> " step)"
                _ -> " steps)"
              }
            }),
            "\n",
          ))
      }
  }
}

/// FR-LNK-004: closing a link keeps it in history.
fn unlink_artifacts(
  db: Connection,
  project: store.Project,
  from_ref: String,
  type_code: String,
  to_ref: String,
  a: Args,
) -> Result(String, Failure) {
  case
    find(db, project, from_ref),
    result_usage(link.parse_type(type_code)),
    find(db, project, to_ref)
  {
    Error(f), _, _ -> Error(f)
    _, Error(f), _ -> Error(f)
    _, _, Error(f) -> Error(f)
    Ok(from), Ok(t), Ok(to) ->
      case store.links_of(db, from.id) {
        Error(message) -> Error(Storage(message))
        Ok(links) ->
          case
            list.find(links, fn(l) {
              link.is_open(l) && l.from_id == from.id && l.to_id == to.id && l.link_type == t
            })
          {
            Error(_) ->
              Error(Refused(
                "no current link: " <> artifact.alias(from) <> " " <> type_code <> " " <> artifact.alias(to),
              ))
            Ok(l) ->
              case link.unlink(context(a), l, glust_uuid.v7()) {
                Error(message) -> Error(Refused(message))
                Ok(#(closed, evt)) ->
                  case store.close_link(db, closed, evt) {
                    Error(message) -> Error(Storage(message))
                    Ok(_) ->
                      Ok(
                        "unlinked "
                        <> artifact.alias(from)
                        <> " "
                        <> type_code
                        <> " "
                        <> artifact.alias(to),
                      )
                  }
              }
          }
      }
  }
}

/// FR-EVT-004: the log for a project, or for one artifact with --artifact.
fn events(db: Connection, project: store.Project, a: Args) -> Result(String, Failure) {
  let artifact_id = case args.flag(a, "artifact") {
    Error(_) -> Ok("")
    Ok(reference) ->
      case find(db, project, reference) {
        Ok(found) -> Ok(found.id)
        Error(f) -> Error(f)
      }
  }
  case artifact_id {
    Error(f) -> Error(f)
    Ok(id) ->
      case store.events(db, project.id, id) {
        Error(message) -> Error(Storage(message))
        Ok([]) -> Ok("no events")
        Ok(logged) ->
          case args.has(a, "json") {
            // The payload is already JSON text, so it is spliced in as is.
            True ->
              Ok("[" <> string.join(list.map(logged, event_json), ",") <> "]")
            False -> Ok(string.join(list.map(logged, event_line), "\n"))
          }
      }
  }
}

fn event_line(e: store.LoggedEvent) -> String {
  int.to_string(e.seq)
  <> "  "
  <> e.occurred_at
  <> "  "
  <> e.actor
  <> "  "
  <> e.event_type
  <> case e.subject {
    "" -> ""
    alias -> "  " <> alias
  }
}

fn event_json(e: store.LoggedEvent) -> String {
  let head =
    json.to_string(json.JObject([
      #("seq", json.JInt(e.seq)),
      #("type", json.JString(e.event_type)),
      #("subject", json.JString(e.subject)),
      #("actor", json.JString(e.actor)),
      #("occurred_at", json.JString(e.occurred_at)),
    ]))
  // Drop the closing brace and add the stored payload.
  string.substring(head, 0, string.length(head) - 1) <> ",\"payload\":" <> e.payload <> "}"
}

/// FR-REV-004: one line per revision, with time, actor and content hash.
fn history(db: Connection, project: store.Project, reference: String, a: Args) -> Result(String, Failure) {
  case find(db, project, reference) {
    Error(f) -> Error(f)
    Ok(found) ->
      case service.history(db, found) {
        Error(f) -> Error(f)
        Ok(revisions) ->
          case args.has(a, "json") {
            True -> Ok(json.to_string(json.JArray(list.map(revisions, revision_json))))
            False ->
              Ok(
                artifact.alias(found)
                <> "  "
                <> found.title
                <> "\n"
                <> string.join(list.map(revisions, revision_line), "\n"),
              )
          }
      }
  }
}

fn revision_line(r: store.Revision) -> String {
  "rev "
  <> int.to_string(r.revision)
  <> "  "
  <> r.created_at
  <> "  "
  <> r.created_by
  <> "  "
  <> string.substring(r.content_hash, 0, 12)
  <> "  "
  <> r.title
}

fn revision_json(r: store.Revision) -> json.Json {
  json.JObject([
    #("revision", json.JInt(r.revision)),
    #("title", json.JString(r.title)),
    #("content", json.JString(r.content)),
    #("content_hash", json.JString(r.content_hash)),
    #("created_by", json.JString(r.created_by)),
    #("created_at", json.JString(r.created_at)),
  ])
}

/// FR-REV-002: any earlier text can be read back exactly as it was.
fn show_revision(
  db: Connection,
  project: store.Project,
  reference: String,
  wanted: String,
  a: Args,
) -> Result(String, Failure) {
  case int.parse(wanted), find(db, project, reference) {
    Error(_), _ -> Error(Usage("a revision is a number, e.g. nabokov show 184 2"))
    _, Error(f) -> Error(f)
    Ok(number), Ok(found) ->
      case store.revisions(db, found.id) {
        Error(message) -> Error(Storage(message))
        Ok(revisions) ->
          case list.find(revisions, fn(r) { r.revision == number }) {
            Error(_) ->
              Error(Refused(
                artifact.alias(found) <> " has no revision " <> wanted,
              ))
            Ok(r) ->
              case args.has(a, "json") {
                True -> Ok(json.to_string(revision_json(r)))
                False ->
                  Ok(
                    artifact.alias(found)
                    <> "  "
                    <> r.title
                    <> "\n"
                    <> revision_line(r)
                    <> "\n\n"
                    <> r.content,
                  )
              }
          }
      }
  }
}

fn list_artifacts(db: Connection, project: store.Project, a: Args) -> Result(String, Failure) {
  case parse_filter(a) {
    Error(f) -> Error(f)
    Ok(wanted) ->
      case service.list_artifacts(db, project, wanted) {
        Error(failure) -> Error(failure)
        Ok(found) -> Ok(show_list(found, a))
      }
  }
}

/// `--kind`, `--tag` (repeatable: all must match), `--canon` and
/// `--epistemic` narrow a list or a search (FR-ART-008); `--historical` and
/// `--fictional` take a date or range (FR-MET-007).
fn parse_filter(a: Args) -> Result(Filter, Failure) {
  case
    optional(a, "kind", kinds.parse_kind),
    parse_tags(args.all(a, "tag")),
    optional(a, "canon", kinds.parse_canon),
    optional(a, "epistemic", kinds.parse_epistemic),
    optional(a, "historical", dates.parse),
    optional(a, "fictional", dates.parse)
  {
    Ok(kind), Ok(tags), Ok(canon), Ok(epistemic), Ok(historical), Ok(fictional) ->
      Ok(Filter(
        kind: kind,
        tags: tags,
        canon: canon,
        epistemic: epistemic,
        historical: historical,
        fictional: fictional,
      ))
    Error(f), _, _, _, _, _ -> Error(f)
    _, Error(f), _, _, _, _ -> Error(f)
    _, _, Error(f), _, _, _ -> Error(f)
    _, _, _, Error(f), _, _ -> Error(f)
    _, _, _, _, Error(f), _ -> Error(f)
    _, _, _, _, _, Error(f) -> Error(f)
  }
}

fn optional(
  a: Args,
  name: String,
  parse: fn(String) -> Result(value, String),
) -> Result(Option(value), Failure) {
  case args.flag(a, name) {
    Error(_) -> Ok(None)
    Ok(code) ->
      case parse(code) {
        Ok(value) -> Ok(Some(value))
        Error(message) -> Error(Usage(message))
      }
  }
}

fn search(db: Connection, project: store.Project, words: String, a: Args) -> Result(String, Failure) {
  case string.trim(words) {
    "" -> Error(Usage("say what to search for: nabokov search WORDS"))
    _ -> {
      use wanted <- result.try(parse_filter(a))
      use limit <- usage_then(case int.parse(args.flag_or(a, "limit", int.to_string(service.default_search_limit))) {
        Ok(n) -> Ok(n)
        Error(Nil) -> Error("--limit is a number from 1 to " <> int.to_string(service.max_search_limit))
      })
      use #(found, total) <- result.try(service.search(db, project, words, wanted, limit))
      // --json keeps its plain list of artifacts; the count is for people.
      let more = case args.has(a, "json") {
        True -> ""
        False -> service.more_hits_line(list.length(found), total, "use --limit N to see more")
      }
      // Filters are about artifacts, and --json keeps its list of
      // artifacts; otherwise sources and messages are searched too.
      case wanted == filter.everything() && !args.has(a, "json") {
        False -> Ok(show_hits(found, a) <> more)
        True ->
          case service.search_sources(db, project, words) {
            Error(failure) -> Error(failure)
            Ok([]) -> Ok(show_hits(found, a) <> more)
            Ok(in_sources) ->
              case found {
                [] -> Ok("no artifacts\n\nin sources:\n" <> source_hit_lines(in_sources))
                _ -> Ok(show_hits(found, a) <> more <> "\n\nin sources:\n" <> source_hit_lines(in_sources))
              }
          }
      }
    }
  }
}

fn source_hit_lines(hits: List(store.SourceHit)) -> String {
  hits
  |> list.map(fn(hit) {
    service.source_hit_place(hit) <> "  " <> hit.title <> "\n    " <> text.squash_whitespace(hit.snippet)
  })
  |> string.join("\n")
}

/// `source search WORDS`: only sources and imported messages.
fn search_sources(db: Connection, project: store.Project, words: String, a: Args) -> Result(String, Failure) {
  case service.search_sources(db, project, words) {
    Error(f) -> Error(f)
    Ok(hits) ->
      case args.has(a, "json"), hits {
        True, _ -> Ok(json.to_string(json.JArray(list.map(hits, service.source_hit_json))))
        False, [] -> Ok("nothing found in sources")
        False, _ -> Ok(source_hit_lines(hits))
      }
  }
}

/// Like `show_list`, with the matching piece of text under each result.
fn show_hits(found: List(store.Hit), options: Args) -> String {
  case args.has(options, "json"), found {
    True, _ ->
      json.to_string(json.JArray(list.map(found, fn(hit) {
        case artifact.snapshot(hit.artifact) {
          json.JObject(fields) ->
            json.JObject(list.append(fields, [#("snippet", json.JString(hit.snippet))]))
          other -> other
        }
      })))
    False, [] -> "no artifacts"
    False, _ ->
      string.join(
        list.map(found, fn(hit) {
          let a = hit.artifact
          artifact.alias(a) <> "  " <> a.title <> "  [" <> kinds.canon_code(a.canon) <> "]\n    "
          <> text.squash_whitespace(hit.snippet)
        }),
        "\n",
      )
  }
}

fn revise(db: Connection, project: store.Project, reference: String, a: Args) -> Result(String, Failure) {
  case find(db, project, reference), args.flag(a, "restore") {
    Error(f), _ -> Error(f)
    Ok(_), Ok(_) -> restore_revision(db, project, reference, a)
    Ok(current), _ -> {
      let title = case args.flag(a, "title") {
        Ok(t) -> Some(t)
        Error(_) -> None
      }
      let content = case given_content(a) {
        Error(f) -> Error(f)
        Ok(Some(text)) -> Ok(text)
        Ok(None) ->
          case title {
            Some(_) -> Ok(current.content)
            None ->
              case process.read_all_input() {
                Ok(text) -> Ok(text)
                Error(_) -> Error(Usage("give the new text with --content, --file or on standard input"))
              }
          }
      }
      case content {
        Error(f) -> Error(f)
        Ok(text) ->
          save(
            db,
            artifact.revise(context(a), current, title, text, glust_hash.sha256_text(text), glust_uuid.v7()),
            a,
          )
      }
    }
  }
}

fn classify(
  db: Connection,
  project: store.Project,
  reference: String,
  kind: String,
  a: Args,
) -> Result(String, Failure) {
  case find(db, project, reference), kinds.parse_kind(kind) {
    Error(f), _ -> Error(f)
    _, Error(message) -> Error(Usage(message))
    Ok(current), Ok(k) -> save(db, artifact.classify(context(a), current, k, glust_uuid.v7()), a)
  }
}

fn canon(
  db: Connection,
  project: store.Project,
  reference: String,
  status: String,
  a: Args,
) -> Result(String, Failure) {
  case find(db, project, reference), kinds.parse_canon(status), args.flag(a, "reason") {
    Error(f), _, _ -> Error(f)
    _, Error(message), _ -> Error(Usage(message))
    _, _, Error(_) -> Error(Usage("say why with --reason"))
    Ok(current), Ok(s), Ok(reason) ->
      case service.change_canon(db, current, s, reason, context(a)) {
        Ok(changed) -> Ok(show(changed, a))
        Error(f) -> Error(f)
      }
  }
}

fn tag(
  db: Connection,
  project: store.Project,
  reference: String,
  codes: List(String),
  a: Args,
) -> Result(String, Failure) {
  case find(db, project, reference), parse_tags(codes) {
    Error(f), _ -> Error(f)
    _, Error(f) -> Error(f)
    _, Ok([]) -> Error(Usage("give at least one tag, e.g. character:Vera"))
    Ok(current), Ok(tags) -> save(db, artifact.add_tags(context(a), current, tags, glust_uuid.v7()), a)
  }
}

fn untag(
  db: Connection,
  project: store.Project,
  reference: String,
  codes: List(String),
  a: Args,
) -> Result(String, Failure) {
  case find(db, project, reference), parse_tags(codes) {
    Error(f), _ -> Error(f)
    _, Error(f) -> Error(f)
    _, Ok([]) -> Error(Usage("give at least one tag, e.g. character:Vera"))
    Ok(current), Ok(tags) ->
      save(db, artifact.remove_tags(context(a), current, tags, glust_uuid.v7()), a)
  }
}

/// FR-MET-004: every tag in the project with how many artifacts carry it.
fn tag_counts(db: Connection, project: store.Project, a: Args) -> Result(String, Failure) {
  case store.list_artifacts(db, project.id, "") {
    Error(message) -> Error(Storage(message))
    Ok(found) -> {
      let counts = artifact.tag_counts(found, args.flag_or(a, "facet", ""))
      case args.has(a, "json"), counts {
        True, _ ->
          Ok(json.to_string(json.JArray(list.map(counts, fn(pair) {
            json.JObject([
              #("facet", json.JString({ pair.0 }.facet)),
              #("value", json.JString({ pair.0 }.value)),
              #("count", json.JInt(pair.1)),
            ])
          }))))
        False, [] -> Ok("no tags")
        False, _ ->
          Ok(string.join(
            list.map(counts, fn(pair) {
              artifact.tag_code(pair.0) <> " (" <> int.to_string(pair.1) <> ")"
            }),
            "\n",
          ))
      }
    }
  }
}

fn save(
  db: Connection,
  outcome: Result(#(Artifact, event.DomainEvent), String),
  a: Args,
) -> Result(String, Failure) {
  case service.save(db, outcome) {
    Ok(changed) -> Ok(show(changed, a))
    Error(f) -> Error(f)
  }
}

// Output --------------------------------------------------------------------

fn show(a: Artifact, options: Args) -> String {
  case args.has(options, "json") {
    True -> json.to_string(artifact.snapshot(a))
    False -> {
      let tags = case a.tags {
        [] -> "none"
        _ -> string.join(list.map(a.tags, artifact.tag_code), ", ")
      }
      artifact.alias(a)
      <> "  "
      <> a.title
      <> "\nkind: "
      <> kinds.kind_code(a.kind)
      <> ", epistemic: "
      <> kinds.epistemic_code(a.epistemic)
      <> ", canon: "
      <> kinds.canon_code(a.canon)
      <> ", revision "
      <> int.to_string(a.revision)
      <> "\ntags: "
      <> tags
      <> details_lines(a.details)
      <> "\nid: "
      <> a.id
      // FR-ART-011: who made it and when.
      <> "\ncreated: "
      <> a.created_at
      <> " by "
      <> a.created_by
      <> "\n\n"
      <> a.content
    }
  }
}

/// One line for the details that are set; nothing when none are.
fn details_lines(d: Details) -> String {
  let parts =
    list.filter_map(details.fields(d), fn(field) {
      case field {
        #(_, json.JNull) -> Error(Nil)
        #("metadata", json.JObject([])) -> Error(Nil)
        #("metadata", value) -> Ok("metadata: " <> json.to_string(value))
        #(name, json.JString(value)) -> Ok(name <> ": " <> value)
        #(name, value) -> Ok(name <> ": " <> json.to_string(value))
      }
    })
  case parts {
    [] -> ""
    _ -> "\n" <> string.join(parts, ", ")
  }
}

fn show_list(found: List(Artifact), options: Args) -> String {
  case args.has(options, "json") {
    True -> json.to_string(json.JArray(list.map(found, artifact.snapshot)))
    False ->
      case found {
        [] -> "no artifacts"
        _ ->
          string.join(
            list.map(found, fn(a) {
              artifact.alias(a) <> "  " <> a.title <> "  [" <> kinds.canon_code(a.canon) <> "]"
            }),
            "\n",
          )
      }
  }
}

// Sources --------------------------------------------------------------------

fn add_source(db: Connection, project: store.Project, a: Args) -> Result(String, Failure) {
  let draft = case args.flag(a, "type"), args.flag(a, "title") {
    Error(_), _ -> Error(Usage("source add needs --type TYPE"))
    _, Error(_) -> Error(Usage("source add needs --title TITLE"))
    Ok(code), Ok(title) ->
      case source.parse_type(code) {
        Error(message) -> Error(Usage(message))
        Ok(t) ->
          Ok(source.Draft(
            title: title,
            source_type: t,
            author: args.flag_or(a, "author", ""),
            date: args.flag_or(a, "date", ""),
            url: args.flag_or(a, "url", ""),
            notes: args.flag_or(a, "notes", ""),
          ))
      }
  }
  case draft {
    Error(failure) -> Error(failure)
    Ok(d) ->
      case service.register_source(db, project, d, context(a)) {
        Ok(s) -> Ok(show_source(s, a))
        Error(f) -> Error(f)
      }
  }
}

fn get_source(db: Connection, project: store.Project, reference: String, a: Args) -> Result(String, Failure) {
  case service.find_source(db, project, reference) {
    Ok(s) -> Ok(show_source(s, a))
    Error(f) -> Error(f)
  }
}

fn list_sources(db: Connection, project: store.Project, a: Args) -> Result(String, Failure) {
  case store.list_sources(db, project.id) {
    Error(message) -> Error(Storage(message))
    Ok(sources) ->
      case args.has(a, "json") {
        True -> Ok(json.to_string(json.JArray(list.map(sources, source.snapshot))))
        False ->
          Ok(string.join(
            list.map(sources, fn(s) {
              source.alias(s) <> "  " <> source.type_code(s.source_type) <> "  " <> s.title
            }),
            "\n",
          ))
      }
  }
}

fn show_source(s: Source, a: Args) -> String {
  case args.has(a, "json") {
    True -> json.to_string(source.snapshot(s))
    False -> {
      let line = fn(label: String, value: Option(String)) {
        case value {
          Some(v) -> [label <> ": " <> v]
          None -> []
        }
      }
      let notes = case s.notes {
        "" -> None
        n -> Some(n)
      }
      string.join(
        list.flatten([
          [source.alias(s) <> "  " <> source.type_code(s.source_type) <> "  " <> s.title],
          line("author", s.author),
          line("date", option.map(s.date, dates.describe)),
          line("url", s.url),
          line("notes", notes),
          ["id: " <> s.id],
        ]),
        "\n",
      )
    }
  }
}

// Compositions ---------------------------------------------------------------

fn service_follow() -> composition.PinChoice {
  composition.FollowLatest
}

fn usage_then(outcome: Result(a, String), next: fn(a) -> Result(b, Failure)) -> Result(b, Failure) {
  case outcome {
    Ok(value) -> next(value)
    Error(message) -> Error(Usage(message))
  }
}

fn position_word(word: String) -> Result(Int, String) {
  case int.parse(word) {
    Ok(n) if n >= 1 -> Ok(n)
    _ -> Error("a position is a whole number from 1; got " <> word)
  }
}

fn optional_int_flag(a: Args, name: String) -> Result(Option(Int), String) {
  case args.flag(a, name) {
    Error(Nil) -> Ok(None)
    Ok(word) ->
      case int.parse(word) {
        Ok(n) -> Ok(Some(n))
        Error(Nil) -> Error("--" <> name <> " needs a whole number; got " <> word)
      }
  }
}

fn pin_flags(a: Args, default: composition.PinChoice) -> Result(composition.PinChoice, String) {
  case args.flag(a, "pin"), args.has(a, "pin-current") {
    Ok(_), True -> Error("use --pin N or --pin-current, not both")
    Ok(word), False ->
      case int.parse(word) {
        Ok(n) -> Ok(composition.PinRevision(n))
        Error(Nil) -> Error("--pin needs a revision number; got " <> word)
      }
    Error(Nil), True -> Ok(composition.PinCurrent)
    Error(Nil), False -> Ok(default)
  }
}

fn pin_word(word: String) -> Result(composition.PinChoice, String) {
  case word, int.parse(word) {
    "current", _ -> Ok(composition.PinCurrent)
    "latest", _ -> Ok(composition.FollowLatest)
    _, Ok(n) -> Ok(composition.PinRevision(n))
    _, Error(Nil) -> Error("pin to a revision number, current or latest; got " <> word)
  }
}

fn create_composition(db: Connection, project: store.Project, a: Args) -> Result(String, Failure) {
  case args.flag(a, "title"), args.flag(a, "form") {
    Error(_), _ -> Error(Usage("composition create needs --title TITLE"))
    _, Error(_) -> Error(Usage("composition create needs --form FORM"))
    Ok(title), Ok(form) ->
      case service.create_composition(db, project, title, form, args.flag_or(a, "notes", ""), context(a)) {
        Error(f) -> Error(f)
        Ok(c) -> render_composition(db, project, c, a)
      }
  }
}

fn change(
  db: Connection,
  project: store.Project,
  reference: String,
  what: service.CompositionChange,
  a: Args,
) -> Result(String, Failure) {
  case service.change_composition(db, project, reference, what, context(a)) {
    Error(f) -> Error(f)
    Ok(c) -> render_composition(db, project, c, a)
  }
}

fn list_compositions(db: Connection, project: store.Project, a: Args) -> Result(String, Failure) {
  case service.list_compositions(db, project) {
    Error(f) -> Error(f)
    Ok(all) ->
      case args.has(a, "json") {
        True -> Ok(json.to_string(json.JArray(list.map(all, composition.snapshot))))
        False -> Ok(string.join(list.map(all, service.composition_line), "\n"))
      }
  }
}

fn show_composition(db: Connection, project: store.Project, reference: String, a: Args) -> Result(String, Failure) {
  case service.find_composition(db, project, reference) {
    Error(f) -> Error(f)
    Ok(c) -> render_composition(db, project, c, a)
  }
}

fn export_composition(db: Connection, project: store.Project, reference: String, a: Args) -> Result(String, Failure) {
  case service.find_composition(db, project, reference) {
    Error(f) -> Error(f)
    Ok(c) -> {
      let options = manuscript.Options(headings: args.has(a, "headings"), breaks: args.has(a, "breaks"))
      case service.materialize(db, project, c, options, "nabokov " <> version, context(a)) {
        Error(f) -> Error(f)
        Ok(text) ->
          case args.flag(a, "output") {
            Error(Nil) -> Ok(string.drop_end(text, 1))
            Ok(path) ->
              case glust_fs.kind(path), args.has(a, "force") {
                glust_fs.File, False -> Error(Refused(path <> " exists; add --force to replace it"))
                glust_fs.Missing, _ | glust_fs.File, True ->
                  case glust_fs.write_text(path, text) {
                    Ok(Nil) ->
                      Ok("wrote " <> path <> " from " <> service.composition_line(c))
                    Error(glust_fs.PermissionDenied(_)) -> Error(Refused("cannot write " <> path <> ": permission denied"))
                    Error(glust_fs.NotFound(_)) -> Error(Refused("cannot write " <> path <> ": its folder does not exist"))
                    Error(glust_fs.Other(_, message)) -> Error(Refused("cannot write " <> path <> ": " <> message))
                    Error(_) -> Error(Refused("cannot write " <> path))
                  }
                _, _ -> Error(Refused(path <> " is not a file"))
              }
          }
      }
    }
  }
}

fn render_composition(db: Connection, project: store.Project, c: Composition, a: Args) -> Result(String, Failure) {
  case service.view_composition(db, project, c) {
    Error(f) -> Error(f)
    Ok(views) ->
      case args.has(a, "json") {
        True -> Ok(json.to_string(service.composition_json(c, views)))
        False -> {
          let notes = case c.notes {
            "" -> []
            n -> ["notes: " <> n]
          }
          let items = list.map(views, fn(v) {
            let state = case v.item.child, v.item.pin {
              Some(_), _ -> "a composition"
              None, None -> "latest, revision " <> int.to_string(v.shown_revision)
              None, Some(r) if r == v.latest_revision -> "pinned to revision " <> int.to_string(r)
              None, Some(r) ->
                "pinned to revision " <> int.to_string(r) <> " of " <> int.to_string(v.latest_revision)
            }
            let note = case v.item.note {
              "" -> ""
              n -> "\n     note: " <> n
            }
            "  " <> int.to_string(v.position) <> ". " <> v.alias <> "  " <> v.title <> "  (" <> state <> ")" <> note
          })
          let inside = case store.compositions_holding(db, c.id) {
            Ok([]) | Error(_) -> []
            Ok(holders) ->
              [
                "inside: "
                <> string.join(
                  list.map(holders, fn(h) { h.0 <> " \"" <> h.1 <> "\" at " <> int.to_string(h.2) }),
                  ", ",
                ),
              ]
          }
          Ok(string.join(list.flatten([[service.composition_line(c)], notes, inside, items, ["id: " <> c.id]]), "\n"))
        }
      }
  }
}

// Backup, restore and doctor --------------------------------------------------

fn doctor(db: Connection, with_replay: Bool, as_json: Bool) -> Result(String, Failure) {
  let findings = case with_replay {
    True -> list.append(store.doctor(db), [service.replay_check(db)])
    False -> store.doctor(db)
  }
  let report = case as_json {
    True -> json.to_string(json.JArray(list.map(findings, finding_json)))
    False -> doctor_report(findings)
  }
  case list.filter(findings, store.is_fault) {
    [] -> Ok(report)
    faults -> {
      io.println(report)
      Error(Refused(int.to_string(list.length(faults)) <> " checks failed"))
    }
  }
}

/// FR-CON-002: one object per check; `detail` is there for a failure
/// or a skip.
fn finding_json(f: store.Finding) -> json.Json {
  case f {
    store.Passed(check) -> json.JObject([#("check", json.JString(check)), #("status", json.JString("ok"))])
    store.Fault(check, detail) ->
      json.JObject([#("check", json.JString(check)), #("status", json.JString("fail")), #("detail", json.JString(detail))])
    store.Skipped(check, reason) ->
      json.JObject([#("check", json.JString(check)), #("status", json.JString("skip")), #("detail", json.JString(reason))])
  }
}

fn doctor_report(findings: List(store.Finding)) -> String {
  string.join(
    list.map(findings, fn(f) {
      case f {
        store.Passed(check) -> "ok    " <> check
        store.Fault(check, detail) -> "FAIL  " <> check <> ": " <> detail
        store.Skipped(check, reason) -> "skip  " <> check <> " (" <> reason <> ")"
      }
    }),
    "\n",
  )
}

fn show_counts(counts: List(#(String, Int))) -> String {
  string.join(
    list.map(counts, fn(pair) { int.to_string(pair.1) <> " " <> pair.0 }),
    ", ",
  )
}

fn backup(db: Connection, path: String) -> Result(String, Failure) {
  case glust_fs.kind(path) {
    glust_fs.Missing ->
      case store.backup_into(db, path) {
        Error(message) -> Error(Storage(message))
        Ok(_) ->
          case checked(path) {
            Error(failure) -> Error(failure)
            Ok(counts) ->
              case counts == store.counts(db) {
                True -> Ok("backup written to " <> path <> " and checked: " <> show_counts(counts))
                False -> Error(Storage("the backup " <> path <> " does not hold the same counts as the database"))
              }
          }
      }
    _ -> Error(Refused(path <> " already exists; choose a new file name"))
  }
}

/// Open a backup as it is (read-only: no migrations, and the file is not
/// changed) and run the doctor checks on it. Returns what it holds.
fn checked(path: String) -> Result(List(#(String, Int)), Failure) {
  case glust_fs.kind(path) {
    glust_fs.File ->
      case glust_sqlite.open_read_only(path) {
        Error(glust_sqlite.SqlError(message)) ->
          Error(Refused(path <> " is not a usable Nabokov backup: " <> message))
        Ok(copy) -> {
          let findings = store.doctor(copy)
          let counts = store.counts(copy)
          let _ = glust_sqlite.close(copy)
          case list.filter(findings, store.is_fault) {
            [] -> Ok(counts)
            faults -> {
              io.println_error(doctor_report(faults))
              Error(Refused(path <> " failed its checks, so it was not used"))
            }
          }
        }
      }
    _ -> Error(Refused("no backup file at " <> path))
  }
}

/// FR-EXP-002: check the backup first; replace an existing database only
/// with --force, and keep the replaced one next to it.
fn restore(path: String, a: Args) -> Result(String, Failure) {
  let target = db_path(a)
  case checked(path) {
    Error(failure) -> Error(failure)
    Ok(_) ->
      case glust_fs.kind(target), args.has(a, "force") {
        glust_fs.File, False ->
          Error(Refused(
            target <> " already exists; restore replaces it, so run again with --force (the old file is kept)",
          ))
        glust_fs.File, True ->
          case keep_old(target) {
            Error(failure) -> Error(failure)
            Ok(kept) -> replace_with(path, target, " (the old database is now " <> kept <> ")")
          }
        _, _ -> replace_with(path, target, "")
      }
  }
}

fn keep_old(target: String) -> Result(String, Failure) {
  let stamp = string.replace(glust_time.now_rfc3339(), ":", "-")
  let kept = target <> ".before-restore-" <> stamp
  case glust_sqlite.open(target) {
    Error(glust_sqlite.SqlError(message)) -> Error(Storage("cannot open " <> target <> ": " <> message))
    Ok(old) -> {
      let saved = store.backup_into(old, kept)
      let _ = glust_sqlite.close(old)
      case saved {
        Ok(_) -> Ok(kept)
        Error(message) -> Error(Storage(message))
      }
    }
  }
}

/// Copy the backup next to the target, then move it into place, so the
/// database is never half written.
fn replace_with(path: String, target: String, note: String) -> Result(String, Failure) {
  let staged = target <> ".restoring"
  let _ = glust_fs.delete_file(staged)
  case glust_sqlite.open_read_only(path) {
    Error(glust_sqlite.SqlError(message)) -> Error(Storage(message))
    Ok(copy) -> {
      let written = store.backup_into(copy, staged)
      let _ = glust_sqlite.close(copy)
      case written {
        Error(message) -> Error(Storage(message))
        // SQLite removes the -wal file when the last connection closes;
        // one still there means another program has the database open.
        Ok(_) ->
          case glust_fs.kind(target <> "-wal") {
            glust_fs.File -> {
              let _ = glust_fs.delete_file(staged)
              Error(Refused(target <> " is open in another program; close it and try again"))
            }
            _ -> move_into_place(staged, path, target, note)
          }
      }
    }
  }
}

fn move_into_place(staged: String, path: String, target: String, note: String) -> Result(String, Failure) {
  case glust_fs.rename(staged, target) {
    Error(_) -> Error(Storage("cannot move the restored copy into place at " <> target))
    Ok(_) ->
      case store.open(target) {
        Error(message) -> Error(Storage(message))
        Ok(db) -> {
          let counts = store.counts(db)
          let _ = glust_sqlite.close(db)
          Ok("restored " <> target <> " from " <> path <> ": " <> show_counts(counts) <> note)
        }
      }
  }
}

// Conversations -------------------------------------------------------------

fn import_conversation(db: Connection, project: store.Project, path: String, a: Args) -> Result(String, Failure) {
  let format = case args.flag(a, "format"), path {
    Ok(code), _ -> conversation.parse_format(code)
    Error(_), "-" -> Error("reading standard input needs --format markdown, text or json")
    Error(_), _ -> conversation.format_for_file(path)
  }
  let text = case path {
    "-" -> process.read_all_input() |> result_fs("standard input")
    _ -> glust_fs.read_text(path) |> result_fs(path)
  }
  case format, text {
    Error(message), _ -> Error(Usage(message))
    _, Error(message) -> Error(Usage(message))
    Ok(f), Ok(input) ->
      case service.import_conversation(db, project, input, f, args.flag_or(a, "title", ""), context(a)) {
        Error(failure) -> Error(failure)
        Ok(service.AlreadyImported(first)) ->
          Ok(case args.has(a, "json") {
            True -> json.to_string(json.JObject([#("already_imported", json.JBool(True)), #("source", source.snapshot(first))]))
            False -> "already imported as " <> source.alias(first) <> "  " <> first.title
          })
        Ok(service.NewConversation(c)) ->
          Ok(case args.has(a, "json") {
            True -> json.to_string(conversation.snapshot(c))
            False ->
              "imported "
              <> source.alias(c.source)
              <> "  "
              <> c.source.title
              <> "\n"
              <> int.to_string(list.length(c.messages))
              <> " messages from "
              <> conversation.format_code(c.format)
          })
      }
  }
}

fn result_fs(outcome: Result(String, glust_fs.FsError), name: String) -> Result(String, String) {
  case outcome {
    Ok(text) -> Ok(text)
    Error(glust_fs.NotFound(_)) -> Error("no such file: " <> name)
    Error(glust_fs.PermissionDenied(_)) -> Error("cannot read " <> name <> ": permission denied")
    Error(glust_fs.NotText(_)) -> Error(name <> " is not UTF-8 text")
    Error(glust_fs.Other(_, message)) -> Error("cannot read " <> name <> ": " <> message)
    Error(_) -> Error("cannot read " <> name)
  }
}

fn show_conversation(db: Connection, project: store.Project, reference: String, a: Args) -> Result(String, Failure) {
  case service.get_conversation(db, project, reference) {
    Error(f) -> Error(f)
    Ok(view) ->
      case args.has(a, "json") {
        True -> Ok(json.to_string(service.view_snapshot(view)))
        False -> {
          let header =
            [source.alias(view.source) <> "  " <> view.source.title]
            |> list.append(case view.external_id {
              Some(id) -> ["external id: " <> id]
              None -> []
            })
            |> list.append(case view.source.url {
              Some(url) -> ["url: " <> url]
              None -> []
            })
            |> list.append([
              "format: " <> view.format <> "  messages: " <> int.to_string(list.length(view.messages)),
            ])
          let messages =
            list.map(view.messages, fn(m) {
              "--- message "
              <> int.to_string(m.position)
              <> case m.speaker {
                Some(name) -> "  " <> name
                None -> ""
              }
              <> case m.sent_at {
                Some(time) -> "  " <> time
                None -> ""
              }
              <> "\n"
              <> m.text
            })
          Ok(string.join(list.append(header, messages), "\n"))
        }
      }
  }
}

fn list_conversations(db: Connection, project: store.Project, a: Args) -> Result(String, Failure) {
  case store.list_sources(db, project.id) {
    Error(message) -> Error(Storage(message))
    Ok(sources) -> {
      let conversations = list.filter(sources, fn(s) { s.source_type == source.ConversationSource })
      case args.has(a, "json"), conversations {
        True, _ -> Ok(json.to_string(json.JArray(list.map(conversations, source.snapshot))))
        False, [] -> Ok("no conversations yet; import one with: nabokov conversation import FILE")
        False, _ -> Ok(string.join(list.map(conversations, fn(s) { source.alias(s) <> "  " <> s.title }), "\n"))
      }
    }
  }
}

/// FR-CTX-001..007: a context package for one writing objective.
fn build_context(db: Connection, project: store.Project, a: Args) -> Result(String, Failure) {
  use tags <- result_then(parse_tags(args.all(a, "tag")))
  use kinds_wanted <- result_then(
    list.try_map(args.all(a, "kind"), fn(code) { result_usage(kinds.parse_kind(code)) }),
  )
  use depth <- usage_then(case int.parse(args.flag_or(a, "depth", "1")) {
    Ok(n) -> Ok(n)
    Error(Nil) -> Error("--depth needs a whole number from 0 to 5")
  })
  use max_tokens <- usage_then(case int.parse(args.flag_or(a, "max-tokens", int.to_string(context_package.default_max_tokens))) {
    Ok(n) -> Ok(n)
    Error(Nil) -> Error("--max-tokens needs a whole number")
  })
  let ask =
    service.ContextAsk(
      objective: args.flag_or(a, "objective", ""),
      artifacts: args.all(a, "from"),
      tags: tags,
      kinds: kinds_wanted,
      depth: depth,
      max_tokens: max_tokens,
      include_private: args.has(a, "include-private"),
    )
  use _ <- result_then(service.private_context_allowed(db, project, ask.include_private, context(a)))
  use package <- result_then(service.build_context(db, project, ask))
  case args.has(a, "json") {
    True -> Ok(json.to_string(context_package.to_json(package)))
    False -> Ok(string.drop_end(context_package.markdown(package), 1))
  }
}

fn result_then(outcome: Result(a, Failure), next: fn(a) -> Result(b, Failure)) -> Result(b, Failure) {
  case outcome {
    Ok(value) -> next(value)
    Error(f) -> Error(f)
  }
}

/// FR-REV-006: `revise REF --restore N` brings back revision N as a new
/// revision.
fn restore_revision(db: Connection, project: store.Project, reference: String, a: Args) -> Result(String, Failure) {
  use number <- usage_then(case args.flag(a, "restore") {
    Ok(word) -> revision_word(word)
    Error(Nil) -> Error("--restore needs a revision number")
  })
  case args.flag(a, "title"), args.flag(a, "content") {
    Error(Nil), Error(Nil) -> {
      use found <- result_then(find(db, project, reference))
      use restored <- result_then(service.restore_revision(db, found, number, context(a)))
      Ok(show(restored, a))
    }
    _, _ -> Error(Usage("--restore brings back a whole revision; use it without --title or --content"))
  }
}

fn revision_word(word: String) -> Result(Int, String) {
  case int.parse(word) {
    Ok(n) if n >= 1 -> Ok(n)
    _ -> Error("a revision is a whole number from 1; got " <> word)
  }
}

/// FR-REV-005: `diff REF [FROM [TO]]`, a line diff between two revisions.
/// With no numbers, the latest revision against the one before it.
fn diff_revisions(
  db: Connection,
  project: store.Project,
  reference: String,
  from: Option(Int),
  to: Option(Int),
  a: Args,
) -> Result(String, Failure) {
  use found <- result_then(find(db, project, reference))
  use lines_of_context <- usage_then(case int.parse(args.flag_or(a, "context", "3")) {
    Ok(n) if n >= 0 && n <= 1000 -> Ok(n)
    _ -> Error("--context is a number of lines from 0 to 1000")
  })
  let to = option.unwrap(to, found.revision)
  let from = option.unwrap(from, to - 1)
  use #(old, new, lines) <- result_then(case from {
    0 -> Error(Refused(artifact.alias(found) <> " has only revision 1; nothing to compare"))
    _ -> service.compare_revisions(db, found, from, to)
  })
  let alias = artifact.alias(found)
  let #(added, removed) = diff.counts(lines)
  case args.has(a, "json") {
    True ->
      Ok(json.to_string(json.JObject([
        #("alias", json.JString(alias)),
        #("from", json.JInt(from)),
        #("to", json.JInt(to)),
        #("title_from", json.JString(old.title)),
        #("title_to", json.JString(new.title)),
        #("content_hash_from", json.JString(old.content_hash)),
        #("content_hash_to", json.JString(new.content_hash)),
        #("added", json.JInt(added)),
        #("removed", json.JInt(removed)),
        #("lines", diff.to_json(lines)),
      ])))
    False -> {
      let title = case old.title == new.title {
        True -> []
        False -> ["title: \"" <> old.title <> "\" became \"" <> new.title <> "\""]
      }
      let body = case diff.changed(lines) {
        False -> ["revisions " <> int.to_string(from) <> " and " <> int.to_string(to) <> " have the same text"]
        True -> [
          string.drop_end(
            diff.unified(
              lines,
              alias <> " revision " <> int.to_string(from),
              alias <> " revision " <> int.to_string(to),
              lines_of_context,
            ),
            1,
          ),
        ]
      }
      Ok(string.join(list.append(title, body), "\n"))
    }
  }
}

/// FR-EXP-003 to 006: `export DIR [--exclude-private]`.
fn import_project(db: Connection, dir: String, a: Args) -> Result(String, Failure) {
  use summary <- result_then(service.import_project(db, dir, context(a)))
  let counts =
    list.filter_map(summary.entries, fn(e) {
      case string.ends_with(e.path, ".jsonl") && e.records > 0 {
        True -> Ok(int.to_string(e.records) <> " " <> string.drop_end(e.path, 6))
        False -> Error(Nil)
      }
    })
  Ok(
    "imported " <> summary.project.name <> " from " <> dir <> ": " <> int.to_string(summary.artifacts)
    <> " artifacts" <> string.concat(list.map(counts, fn(c) { ", " <> c }))
    <> ". Run nabokov doctor to check it",
  )
}

fn export_project(db: Connection, project: store.Project, dir: String, a: Args) -> Result(String, Failure) {
  use summary <- result_then(service.export_project(
    db,
    project,
    dir,
    !args.has(a, "exclude-private"),
    "nabokov " <> version,
    context(a),
  ))
  let count = fn(path) {
    case list.find(summary.entries, fn(e) { e.path == path }) {
      Ok(e) -> e.records
      Error(Nil) -> 0
    }
  }
  let private = case summary.include_private, summary.private_left_out {
    True, _ -> ""
    False, 0 -> "; no private artifacts to leave out"
    False, n -> "; left out " <> int.to_string(n) <> " private artifacts"
  }
  Ok(
    "exported "
    <> project.name
    <> " to "
    <> dir
    <> ": "
    <> int.to_string(summary.artifacts)
    <> " artifacts, "
    <> int.to_string(count("revisions.jsonl"))
    <> " revisions, "
    <> int.to_string(count("links.jsonl"))
    <> " links, "
    <> int.to_string(count("sources.jsonl"))
    <> " sources, "
    <> int.to_string(count("messages.jsonl"))
    <> " messages, "
    <> int.to_string(count("spans.jsonl"))
    <> " spans, "
    <> int.to_string(count("compositions.jsonl"))
    <> " compositions, "
    <> int.to_string(count("entities.jsonl"))
    <> " entities, "
    <> int.to_string(count("relationships.jsonl"))
    <> " relationships, "
    <> int.to_string(count("statements.jsonl"))
    <> " statements, "
    <> int.to_string(count("author.jsonl"))
    <> " author items, "
    <> int.to_string(count("proposals.jsonl"))
    <> " proposals, "
    <> int.to_string(count("policies.jsonl"))
    <> " policies, "
    <> int.to_string(count("runs.jsonl"))
    <> " runs, "
    <> int.to_string(count("plans.jsonl"))
    <> " plans, "
    <> int.to_string(count("feedback.jsonl"))
    <> " pieces of feedback, "
    <> int.to_string(count("candidates.jsonl"))
    <> " candidates, "
    <> int.to_string(count("opportunities.jsonl"))
    <> " opportunities, "
    <> int.to_string(count("subscriptions.jsonl"))
    <> " subscriptions, "
    <> int.to_string(count("author_inferences.jsonl"))
    <> " inferences, "
    <> int.to_string(count("events.jsonl"))
    <> " events"
    <> private,
  )
}

// Entities -------------------------------------------------------------------

fn names_from_flags(a: Args) -> List(entity.Name) {
  list.flatten([
    list.map(args.all(a, "alias"), fn(v) { entity.Name(entity.Alias, v) }),
    list.map(args.all(a, "historical"), fn(v) { entity.Name(entity.HistoricalName, v) }),
    list.map(args.all(a, "external-id"), fn(v) { entity.Name(entity.ExternalId, v) }),
  ])
}

fn add_entity(db: Connection, project: store.Project, a: Args) -> Result(String, Failure) {
  case args.flag(a, "kind"), args.flag(a, "name"), args.flag(a, "reality") {
    Error(_), _, _ -> Error(Usage("entity add needs --kind KIND"))
    _, Error(_), _ -> Error(Usage("entity add needs --name NAME"))
    _, _, Error(_) -> Error(Usage("entity add needs --reality real or --reality fictional"))
    Ok(kind), Ok(name), Ok(reality) -> {
      let ask =
        service.EntityAsk(
          kind: kind,
          name: name,
          reality: reality,
          names: names_from_flags(a),
          notes: args.flag_or(a, "notes", ""),
          based_on: option.from_result(args.flag(a, "based-on")),
        )
      case service.create_entity(db, project, ask, context(a)) {
        Ok(e) -> show_entity(db, project, e, a)
        Error(f) -> Error(f)
      }
    }
  }
}

fn get_entity(db: Connection, project: store.Project, reference: String, a: Args) -> Result(String, Failure) {
  case service.find_entity(db, project, reference) {
    Ok(e) -> show_entity(db, project, e, a)
    Error(f) -> Error(f)
  }
}

fn entity_names(db: Connection, project: store.Project, reference: String, a: Args) -> Result(String, Failure) {
  case service.change_entity_names(db, project, reference, names_from_flags(a), args.all(a, "remove"), context(a)) {
    Ok(e) -> show_entity(db, project, e, a)
    Error(f) -> Error(f)
  }
}

fn promote_tag(db: Connection, project: store.Project, tag_code: String, a: Args) -> Result(String, Failure) {
  let how = case args.flag(a, "into") {
    Ok(reference) -> service.IntoEntity(reference)
    Error(_) ->
      service.NewEntity(option.from_result(args.flag(a, "kind")), option.from_result(args.flag(a, "reality")))
  }
  case args.flag(a, "into"), args.has(a, "kind") || args.has(a, "reality") {
    Ok(_), True -> Error(Usage("--into uses an entity that exists; --kind and --reality are for a new one"))
    _, _ ->
      case service.promote_tag(db, project, tag_code, how, context(a)) {
        Error(f) -> Error(f)
        Ok(#(e, attached)) ->
          case args.has(a, "json") {
            True ->
              Ok(json.to_string(json.JObject([#("entity", entity.snapshot(e)), #("attached", json.JInt(attached))])))
            False ->
              Ok(entity.alias(e) <> " " <> e.name <> ": attached " <> int.to_string(attached) <> " " <> plural(attached, "artifact") <> " with the tag " <> tag_code)
          }
      }
  }
}

fn plural(count: Int, word: String) -> String {
  case count {
    1 -> word
    _ -> word <> "s"
  }
}

fn list_entities(db: Connection, project: store.Project, a: Args) -> Result(String, Failure) {
  case service.list_entities(db, project, args.flag_or(a, "kind", "")) {
    Error(f) -> Error(f)
    Ok(all) ->
      case args.has(a, "json") {
        True -> Ok(json.to_string(json.JArray(list.map(all, entity.snapshot))))
        False -> Ok(string.join(list.map(all, entity_line), "\n"))
      }
  }
}

fn search_entities(db: Connection, project: store.Project, words: String, a: Args) -> Result(String, Failure) {
  case service.search_entities(db, project, words) {
    Error(f) -> Error(f)
    Ok(found) ->
      case args.has(a, "json") {
        True ->
          Ok(json.to_string(
            json.JArray(
              list.map(found, fn(pair) {
                json.JObject([#("entity", entity.snapshot(pair.0)), #("matched", json.JString(pair.1))])
              }),
            ),
          ))
        False ->
          Ok(string.join(
            list.map(found, fn(pair) {
              let #(e, matched) = pair
              case matched == e.name {
                True -> entity_line(e)
                False -> entity_line(e) <> "  (as " <> matched <> ")"
              }
            }),
            "\n",
          ))
      }
  }
}

fn entity_line(e: Entity) -> String {
  service.entity_line(e)
}

fn show_entity(db: Connection, project: store.Project, e: Entity, a: Args) -> Result(String, Failure) {
  case args.has(a, "json") {
    True ->
      case service.entity_view(db, project, e) {
        Ok(view) -> Ok(json.to_string(view))
        Error(f) -> Error(f)
      }
    False ->
      case service.mentions_of(db, project, e) {
        Error(f) -> Error(f)
        Ok(mentions) -> Ok(entity_text(db, project, e, mentions))
      }
  }
}

fn entity_text(db: Connection, project: store.Project, e: Entity, mentions: List(#(Artifact, String))) -> String {
  let base = case e.based_on {
    None -> []
    Some(id) ->
      case store.get_entity(db, project.id, entity.ByMachineId(id)) {
        Ok(b) -> ["based on: " <> entity.alias(b) <> " " <> b.name <> " (" <> entity.reality_code(b.reality) <> ")"]
        Error(_) -> ["based on: " <> id]
      }
  }
  let names =
    list.map(e.names, fn(n) { "also: " <> n.value <> " (" <> string.replace(entity.name_kind_code(n.kind), "_", " ") <> ")" })
  let notes = case e.notes {
    "" -> []
    n -> ["notes: " <> n]
  }
  let mentioned = case mentions {
    [] -> ["mentioned in: nothing yet"]
    _ -> [
      "mentioned in:",
      ..list.map(mentions, fn(pair) {
        let #(art, via) = pair
        "  " <> artifact.alias(art) <> "  " <> art.title <> "  (" <> via <> ")"
      })
    ]
  }
  let related = case
    service.list_relationships(db, project, service.RelationshipQuery(entity.alias(e), "", "", False, False))
  {
    Ok([]) | Error(_) -> []
    Ok(found) -> [
      "relationships:",
      ..list.map(found, fn(r) {
        case service.relationship_line(db, project, r) {
          Ok(line) -> "  " <> line
          Error(_) -> "  " <> relationship.alias(r)
        }
      })
    ]
  }
  let stated = case
    service.list_statements(db, project, service.StatementQuery(entity.alias(e), "", "", "", False, False))
  {
    Ok([]) | Error(_) -> []
    Ok(found) -> [
      "statements:",
      ..list.map(found, fn(st) {
        case service.statement_line(db, project, st) {
          Ok(line) -> "  " <> line
          Error(_) -> "  " <> statement.alias(st)
        }
      })
    ]
  }
  let possible = case service.world_counts(db, project, entity.alias(e)) {
    Error(_) -> []
    Ok(counts) ->
      case list.filter(counts, fn(c) { c.possible }) {
        [] -> []
        found -> [
          "in possible worlds, left out above: "
          <> string.join(list.map(found, fn(c) { c.world }), ", ")
          <> " (see world list and statement list --world NAME)",
        ]
      }
  }
  string.join(
    list.flatten([[entity_line(e)], names, base, notes, mentioned, related, stated, possible, ["id: " <> e.id]]),
    "\n",
  )
}

// Relationships (N8.2) --------------------------------------------------------

fn relation_ask_flags(a: Args) -> service.RelationshipAsk {
  service.RelationshipAsk(
    ..service.empty_relationship_ask(),
    direction: case args.has(a, "mutual") {
      True -> "mutual"
      False -> ""
    },
    context: args.flag_or(a, "context", ""),
    valid_from: args.flag_or(a, "from", ""),
    valid_to: args.flag_or(a, "to", ""),
    world: args.flag_or(a, "world", ""),
    status: args.flag_or(a, "status", ""),
    evidence: args.all(a, "evidence"),
    confidence: args.flag_or(a, "confidence", ""),
    supersedes: args.flag_or(a, "supersedes", ""),
  )
}

fn add_relation(
  db: Connection,
  project: store.Project,
  subject: String,
  predicate: String,
  object: String,
  a: Args,
) -> Result(String, Failure) {
  let ask = service.RelationshipAsk(..relation_ask_flags(a), subject: subject, predicate: predicate, object: object)
  case service.record_relationship(db, project, ask, context(a)) {
    Ok(r) -> show_relation(db, project, r, a)
    Error(f) -> Error(f)
  }
}

fn get_relation(db: Connection, project: store.Project, reference: String, a: Args) -> Result(String, Failure) {
  case service.find_relationship(db, project, reference) {
    Ok(r) -> show_relation(db, project, r, a)
    Error(f) -> Error(f)
  }
}

fn show_relation(db: Connection, project: store.Project, r: Relationship, a: Args) -> Result(String, Failure) {
  case args.has(a, "json"), args.has(a, "yaml") {
    True, True -> Error(Usage("give --json or --yaml, not both"))
    True, False ->
      case service.relationship_view(db, project, r) {
        Ok(view) -> Ok(json.to_string(view))
        Error(f) -> Error(f)
      }
    False, True ->
      case service.relationship_yaml(db, project, r) {
        Ok(yaml) -> Ok(string.drop_end(yaml, 1))
        Error(f) -> Error(f)
      }
    False, False -> relation_text(db, project, r)
  }
}

fn relation_text(db: Connection, project: store.Project, r: Relationship) -> Result(String, Failure) {
  case service.relationship_line(db, project, r), service.relationship_view(db, project, r) {
    Ok(line), Ok(json.JObject(view)) -> {
      let evidence = case list.key_find(view, "evidence") {
        Ok(json.JArray([])) | Error(_) -> ["evidence: none"]
        Ok(json.JArray(items)) -> [
          "evidence:",
          ..list.map(items, fn(item) {
            case item {
              json.JObject(fields) ->
                case list.key_find(fields, "alias") {
                  Ok(json.JString(alias)) -> "  " <> alias
                  _ -> "  ?"
                }
              _ -> "  ?"
            }
          })
        ]
        _ -> []
      }
      let extra =
        list.flatten([
          case r.context {
            "" -> []
            c -> ["context: " <> c]
          },
          case r.confidence {
            Some(c) -> ["confidence: " <> int.to_string(c) <> "%"]
            None -> []
          },
        ])
      Ok(string.join(
        list.flatten([
          [line],
          extra,
          evidence,
          ["revision " <> int.to_string(r.revision) <> ", by " <> r.created_by, "id: " <> r.id],
        ]),
        "\n",
      ))
    }
    Error(f), _ | _, Error(f) -> Error(f)
    _, _ -> Error(Storage("a relationship view is not an object"))
  }
}

fn list_relations(db: Connection, project: store.Project, a: Args) -> Result(String, Failure) {
  let q =
    service.RelationshipQuery(
      entity: args.flag_or(a, "entity", ""),
      world: args.flag_or(a, "world", ""),
      at: args.flag_or(a, "at", ""),
      superseded: args.has(a, "all"),
      with_possible: args.has(a, "with-possible"),
    )
  case service.list_relationships(db, project, q) {
    Error(f) -> Error(f)
    Ok(found) -> relations_out(db, project, found, a)
  }
}

fn relations_out(db: Connection, project: store.Project, found: List(Relationship), a: Args) -> Result(String, Failure) {
  case args.has(a, "json"), args.has(a, "yaml") {
    True, True -> Error(Usage("give --json or --yaml, not both"))
    True, False ->
      list.try_map(found, fn(r) { service.relationship_view(db, project, r) })
      |> result_then(fn(views) { Ok(json.to_string(json.JArray(views))) })
    False, True ->
      list.try_map(found, fn(r) { service.relationship_yaml(db, project, r) })
      |> result_then(fn(docs) { Ok(string.drop_end(string.join(docs, "---\n"), 1)) })
    False, False ->
      list.try_map(found, fn(r) { service.relationship_line(db, project, r) })
      |> result_then(fn(lines) { Ok(string.join(lines, "\n")) })
  }
}

fn change_relation(db: Connection, project: store.Project, reference: String, a: Args) -> Result(String, Failure) {
  let change =
    service.RelationshipChange(
      status: args.flag_or(a, "status", ""),
      context: option.from_result(args.flag(a, "context")),
      valid_from: args.flag_or(a, "from", ""),
      clear_valid_from: args.has(a, "no-from"),
      valid_to: args.flag_or(a, "to", ""),
      clear_valid_to: args.has(a, "no-to"),
      confidence: args.flag_or(a, "confidence", ""),
      clear_confidence: args.has(a, "no-confidence"),
      direction: args.flag_or(a, "direction", ""),
      add_evidence: args.all(a, "add-evidence"),
      remove_evidence: args.all(a, "remove-evidence"),
    )
  case service.change_relationship(db, project, reference, change, context(a)) {
    Ok(r) -> show_relation(db, project, r, a)
    Error(f) -> Error(f)
  }
}

fn import_relations(db: Connection, project: store.Project, path: String, a: Args) -> Result(String, Failure) {
  let text = case path {
    "-" -> process.read_all_input() |> result_fs("standard input")
    _ -> glust_fs.read_text(path) |> result_fs(path)
  }
  case text {
    Error(message) -> Error(Usage(message))
    Ok(input) ->
      case service.import_relationships_yaml(db, project, input, context(a)) {
        Error(f) -> Error(f)
        Ok(made) ->
          case args.has(a, "json") {
            True -> relations_out(db, project, made, a)
            False ->
              relations_out(db, project, made, a)
              |> result_then(fn(lines) {
                Ok("recorded " <> int.to_string(list.length(made)) <> " " <> plural(list.length(made), "relationship") <> "\n" <> lines)
              })
          }
      }
  }
}

// Statements (N8.3) -----------------------------------------------------------

fn add_statement(
  db: Connection,
  project: store.Project,
  subject: String,
  predicate: String,
  object: String,
  a: Args,
) -> Result(String, Failure) {
  let ask =
    service.StatementAsk(
      subject: subject,
      predicate: predicate,
      object: object,
      value: args.flag_or(a, "value", ""),
      negated: args.has(a, "not"),
      world: args.flag_or(a, "world", ""),
      context: args.flag_or(a, "context", ""),
      valid_from: args.flag_or(a, "from", ""),
      valid_to: args.flag_or(a, "to", ""),
      status: args.flag_or(a, "status", ""),
      supports: args.all(a, "supports"),
      contradicts: args.all(a, "contradicts"),
      confidence: args.flag_or(a, "confidence", ""),
      supersedes: args.flag_or(a, "supersedes", ""),
      basis: args.flag_or(a, "basis", ""),
      told_by: args.flag_or(a, "told-by", ""),
    )
  case service.record_statement(db, project, ask, context(a)) {
    Ok(st) -> show_statement(db, project, st, a)
    Error(f) -> Error(f)
  }
}

fn get_statement(db: Connection, project: store.Project, reference: String, a: Args) -> Result(String, Failure) {
  case service.find_statement(db, project, reference) {
    Ok(st) -> show_statement(db, project, st, a)
    Error(f) -> Error(f)
  }
}

fn show_statement(db: Connection, project: store.Project, st: Statement, a: Args) -> Result(String, Failure) {
  case args.has(a, "json") {
    True ->
      case service.statement_view(db, project, st) {
        Ok(view) -> Ok(json.to_string(view))
        Error(f) -> Error(f)
      }
    False ->
      case service.statement_line(db, project, st), service.statement_evidence_lines(db, project, st) {
        Ok(line), Ok(evidence) -> {
          let evidence = case evidence {
            [] -> ["evidence: none"]
            items -> ["evidence:", ..list.map(items, fn(e) { "  " <> e })]
          }
          let extra =
            list.flatten([
              case st.context {
                "" -> []
                c -> ["context: " <> c]
              },
              case st.confidence {
                Some(c) -> ["confidence: " <> int.to_string(c) <> "%"]
                None -> []
              },
            ])
          Ok(string.join(
            list.flatten([
              [line],
              extra,
              evidence,
              ["revision " <> int.to_string(st.revision) <> ", by " <> st.created_by, "id: " <> st.id],
            ]),
            "\n",
          ))
        }
        Error(f), _ | _, Error(f) -> Error(f)
      }
  }
}

fn list_statements(db: Connection, project: store.Project, words: String, a: Args) -> Result(String, Failure) {
  let q =
    service.StatementQuery(
      entity: args.flag_or(a, "entity", ""),
      world: args.flag_or(a, "world", ""),
      at: args.flag_or(a, "at", ""),
      text: words,
      superseded: args.has(a, "all"),
      with_possible: args.has(a, "with-possible"),
    )
  case service.list_statements(db, project, q) {
    Error(f) -> Error(f)
    Ok(found) ->
      case args.has(a, "json") {
        True ->
          list.try_map(found, fn(st) { service.statement_view(db, project, st) })
          |> result_then(fn(views) { Ok(json.to_string(json.JArray(views))) })
        False ->
          list.try_map(found, fn(st) { service.statement_line(db, project, st) })
          |> result_then(fn(lines) { Ok(string.join(lines, "\n")) })
      }
  }
}

fn change_statement(db: Connection, project: store.Project, reference: String, a: Args) -> Result(String, Failure) {
  let change =
    service.StatementChange(
      status: args.flag_or(a, "status", ""),
      context: option.from_result(args.flag(a, "context")),
      valid_from: args.flag_or(a, "from", ""),
      clear_valid_from: args.has(a, "no-from"),
      valid_to: args.flag_or(a, "to", ""),
      clear_valid_to: args.has(a, "no-to"),
      confidence: args.flag_or(a, "confidence", ""),
      clear_confidence: args.has(a, "no-confidence"),
      add_supports: args.all(a, "supports"),
      add_contradicts: args.all(a, "contradicts"),
      remove_evidence: args.all(a, "remove-evidence"),
    )
  case service.change_statement(db, project, reference, change, context(a)) {
    Ok(st) -> show_statement(db, project, st, a)
    Error(f) -> Error(f)
  }
}

// Canon view and decision history (N8.4) ----------------------------------------

/// The approved canon: approved artifacts, narrowed by the usual filters,
/// with a count of what was superseded or rejected (FR-CAN-006).
fn canon_view(db: Connection, project: store.Project, a: Args) -> Result(String, Failure) {
  case parse_filter(a) {
    Error(f) -> Error(f)
    Ok(Filter(canon: Some(_), ..)) -> Error(Usage("canon lists approved material; use list --canon STATUS for others"))
    Ok(wanted) -> {
      let count = fn(status) {
        case service.list_artifacts(db, project, Filter(..wanted, canon: Some(status))) {
          Ok(found) -> Ok(found)
          Error(f) -> Error(f)
        }
      }
      case count(kinds.Approved), count(kinds.Superseded), count(kinds.Rejected) {
        Ok(approved), Ok(superseded), Ok(rejected) ->
          case args.has(a, "json") {
            True -> Ok(show_list(approved, a))
            False -> {
              let lines = list.map(approved, fn(x) { artifact.alias(x) <> "  " <> x.title })
              let others = case list.length(superseded), list.length(rejected) {
                0, 0 -> []
                s, r -> [
                  "also "
                  <> int.to_string(s)
                  <> " superseded and "
                  <> int.to_string(r)
                  <> " rejected; see canon history",
                ]
              }
              Ok(string.join(
                list.flatten([
                  [
                    "approved canon of "
                    <> project.name
                    <> ": "
                    <> int.to_string(list.length(approved))
                    <> " "
                    <> plural(list.length(approved), "artifact"),
                  ],
                  lines,
                  others,
                ]),
                "\n",
              ))
            }
          }
        Error(f), _, _ | _, Error(f), _ | _, _, Error(f) -> Error(f)
      }
    }
  }
}

/// Every canon decision with its reason and actor, and every refused
/// change with why, oldest first (FR-CAN-005, FR-CAN-006).
fn canon_history(db: Connection, project: store.Project, a: Args) -> Result(String, Failure) {
  case service.canon_history(db, project, args.flag_or(a, "artifact", "")) {
    Error(f) -> Error(f)
    Ok(found) ->
      case args.has(a, "json"), found {
        True, _ -> Ok(json.to_string(json.JArray(list.map(found, service.canon_decision_json))))
        False, [] -> Ok("no canon decisions yet")
        False, _ ->
          Ok(string.join(
            list.map(found, fn(d) {
              let outcome = case d.refusal {
                Some(why) -> "  REFUSED: " <> why
                None -> ""
              }
              let reason = case d.reason {
                "" -> ""
                r -> "  \"" <> r <> "\""
              }
              int.to_string(d.seq)
              <> "  "
              <> d.occurred_at
              <> "  "
              <> d.actor
              <> "  "
              <> d.alias
              <> " "
              <> d.title
              <> ": "
              <> d.from
              <> " -> "
              <> d.to
              <> reason
              <> outcome
            }),
            "\n",
          ))
      }
  }
}

// Timeline (N8.5) ---------------------------------------------------------------

/// Dated material in time order, of one world or about one entity.
fn show_timeline(db: Connection, project: store.Project, a: Args) -> Result(String, Failure) {
  let q =
    service.TimelineQuery(
      world: args.flag_or(a, "world", ""),
      entity: args.flag_or(a, "entity", ""),
      with_possible: args.has(a, "with-possible"),
    )
  case service.timeline(db, project, q) {
    Error(f) -> Error(f)
    Ok(entries) ->
      case args.has(a, "json"), entries {
        True, _ -> Ok(json.to_string(json.JArray(list.map(entries, service.timeline_json))))
        False, [] -> Ok("nothing dated yet")
        False, _ ->
          Ok(string.join(
            list.map(entries, fn(e) {
              string.pad_end(e.when, 14, " ")
              <> "  "
              <> string.pad_end(e.world_shown, 10, " ")
              <> "  "
              <> e.alias
              <> "  "
              <> e.label
              <> "  ["
              <> kinds.epistemic_code(e.status)
              <> "]"
            }),
            "\n",
          ))
      }
  }
}

/// A character's or the reader's knowledge against the fiction (N12.2).
fn show_knowledge(db: Connection, project: store.Project, holder: String, a: Args) -> Result(String, Failure) {
  case service.compare_knowledge(db, project, holder) {
    Error(f) -> Error(f)
    Ok(#(h, findings)) ->
      case args.has(a, "json") {
        True -> service.knowledge_json(db, project, h, findings) |> result.map(json.to_string)
        False -> {
          let who = case h.entity {
            Some(e) -> e.name <> " (" <> entity.alias(e) <> ")"
            None -> "The reader"
          }
          let counts =
            service.knowledge_counts(findings)
            |> list.filter(fn(p) { p.1 > 0 })
            |> list.map(fn(p) { int.to_string(p.1) <> " " <> string.replace(p.0, "_", " ") })
          let head = case counts {
            [] -> who <> " against the fiction: nothing to compare yet"
            _ -> who <> " against the fiction: " <> string.join(counts, ", ")
          }
          use lines <- result.try(
            list.try_map(findings, fn(f) {
              use held <- result.try(knowledge_line(db, project, "  held:  ", knowledge.held(f)))
              use truth <- result.try(knowledge_line(db, project, "  truth: ", knowledge.truth(f)))
              Ok(string.join(
                list.flatten([[knowledge.describe(f, service.holder_name(h))], held, truth]),
                "\n",
              ))
            }),
          )
          Ok(string.join([head, ..lines], "\n"))
        }
      }
  }
}

// Search by meaning (N12.3, FR-SRCH-007; ADR 0014) ---------------------------

fn meaning_index(db: Connection, project: store.Project, a: Args) -> Result(String, Failure) {
  case args.flag_or(a, "model", "") {
    "" -> Error(Usage("name the embedding model: nabokov meaning index --model PROVIDER/MODEL (this build has mock/mock-embed)"))
    model -> {
      use done <- result.try(service.index_meaning(db, project, model, context(a)))
      case args.has(a, "json") {
        True ->
          Ok(json.to_string(json.JObject([
            #("model", json.JString(done.model)),
            #("embedded", json.JInt(done.embedded)),
            #("current", json.JInt(done.current)),
            #("private_left_out", json.JInt(done.private_left_out)),
          ])))
        False -> {
          let private = case done.private_left_out {
            0 -> ""
            n ->
              "\n"
              <> int.to_string(n)
              <> " private left out: "
              <> done.model
              <> " is not on this computer and AI tools may not read private material"
          }
          Ok(
            done.model
            <> ": embedded "
            <> int.to_string(done.embedded)
            <> ", already current "
            <> int.to_string(done.current)
            <> private,
          )
        }
      }
    }
  }
}

fn meaning_search(db: Connection, project: store.Project, words: String, a: Args) -> Result(String, Failure) {
  use limit <- result.try(case int.parse(args.flag_or(a, "limit", int.to_string(semantic.default_limit))) {
    Ok(n) -> Ok(n)
    Error(Nil) -> Error(Usage("--limit is a number from 1 to " <> int.to_string(semantic.max_limit)))
  })
  use found <- result.try(service.search_meaning(db, project, words, args.flag_or(a, "model", ""), limit, []))
  case args.has(a, "json") {
    True -> Ok(json.to_string(service.meaning_found_json(found)))
    False -> {
      let lines =
        list.map(found.hits, fn(h) {
          semantic.score_text(h.score) <> "  " <> artifact.alias(h.artifact) <> "  " <> h.artifact.title
        })
      let body = case lines {
        [] -> "no artifacts"
        _ -> string.join(lines, "\n")
      }
      let left_out =
        [#(found.stale, "changed since they were embedded"), #(found.missing, "not embedded")]
        |> list.filter(fn(p) { p.0 > 0 })
        |> list.map(fn(p) { int.to_string(p.0) <> " " <> p.1 })
      let tail = case left_out {
        [] -> ""
        _ ->
          "\nleft out: "
          <> string.join(left_out, ", ")
          <> "; run nabokov meaning index --model "
          <> found.model
      }
      Ok("by meaning with " <> found.model <> ":\n" <> body <> tail)
    }
  }
}

fn meaning_status(db: Connection, project: store.Project, a: Args) -> Result(String, Failure) {
  use models <- result.try(service.meaning_status(db, project))
  case args.has(a, "json") {
    True ->
      Ok(json.to_string(json.JArray(list.map(models, fn(m) {
        json.JObject([
          #("model", json.JString(m.0)),
          #("current", json.JInt(m.1)),
          #("stale", json.JInt(m.2)),
          #("missing", json.JInt(m.3)),
        ])
      }))))
    False ->
      case models {
        [] -> Ok("search by meaning is off: nothing is indexed (nabokov meaning index --model PROVIDER/MODEL)")
        _ ->
          Ok(string.join(
            list.map(models, fn(m) {
              m.0
              <> ": "
              <> int.to_string(m.1)
              <> " current, "
              <> int.to_string(m.2)
              <> " changed since, "
              <> int.to_string(m.3)
              <> " not embedded"
            }),
            "\n",
          ))
      }
  }
}

fn meaning_drop(db: Connection, project: store.Project, a: Args) -> Result(String, Failure) {
  case args.flag_or(a, "model", "") {
    "" -> Error(Usage("name the model whose index to drop: nabokov meaning drop --model PROVIDER/MODEL"))
    model -> {
      use n <- result.try(service.drop_meaning(db, project, model))
      Ok("dropped " <> int.to_string(n) <> " vectors; nothing else changed")
    }
  }
}

fn knowledge_line(db: Connection, project: store.Project, label: String, s: Option(Statement)) -> Result(List(String), Failure) {
  case s {
    None -> Ok([])
    Some(s) -> service.statement_line(db, project, s) |> result.map(fn(line) { [label <> line] })
  }
}

/// The worlds in use, canon worlds first, then the possible ones (N12.1).
fn list_worlds(db: Connection, project: store.Project, a: Args) -> Result(String, Failure) {
  case service.world_counts(db, project, args.flag_or(a, "entity", "")), args.has(a, "json") {
    Error(f), _ -> Error(f)
    Ok(found), True -> Ok(json.to_string(json.JArray(list.map(found, service.world_count_json))))
    Ok([]), False -> Ok("no relationships or statements yet")
    Ok(found), False -> Ok(string.join(list.map(found, service.world_count_line), "\n"))
  }
}

fn show_contradictions(db: Connection, project: store.Project, a: Args) -> Result(String, Failure) {
  case
    service.contradictions(
      db,
      project,
      args.flag_or(a, "entity", ""),
      args.flag_or(a, "world", ""),
      args.has(a, "with-possible"),
    )
  {
    Error(f) -> Error(f)
    Ok(found) ->
      case args.has(a, "json"), found {
        True, _ ->
          list.try_map(found, fn(c) { service.contradiction_json(db, project, c) })
          |> result_then(fn(views) { Ok(json.to_string(json.JArray(views))) })
        False, [] -> Ok("no contradictions found")
        False, _ ->
          list.try_map(found, fn(c) {
            list.try_map(contradiction.statements(c), fn(s) { service.statement_line(db, project, s) })
            |> result_then(fn(lines) {
              Ok(string.join(
                [
                  string.pad_end(contradiction.kind_code(c), 11, " ") <> contradiction.describe(c),
                  ..list.map(lines, fn(l) { "    " <> l })
                ],
                "\n",
              ))
            })
          })
          |> result_then(fn(blocks) { Ok(string.join(blocks, "\n")) })
      }
  }
}

// The author model (N9.1) ------------------------------------------------------

fn optional_flag(a: Args, name: String) -> Option(String) {
  case args.flag(a, name) {
    Ok(value) -> Some(value)
    Error(Nil) -> None
  }
}

fn add_author_item(db: Connection, project: store.Project, a: Args) -> Result(String, Failure) {
  case args.flag(a, "kind"), args.flag(a, "text") {
    Ok(kind), Ok(item_text) ->
      case service.record_author_item(db, project, kind, item_text, args.flag_or(a, "scope", ""), context(a)) {
        Ok(item) -> Ok(show_author_item(item, a))
        Error(f) -> Error(f)
      }
    _, _ ->
      Error(Usage(
        "author add needs --kind (preference, current_intention, long_term_intention, constraint) and --text",
      ))
  }
}

fn change_author_item(db: Connection, project: store.Project, reference: String, a: Args) -> Result(String, Failure) {
  case
    service.change_author_item(
      db,
      project,
      reference,
      optional_flag(a, "kind"),
      optional_flag(a, "text"),
      optional_flag(a, "scope"),
      context(a),
    )
  {
    Ok(item) -> Ok(show_author_item(item, a))
    Error(f) -> Error(f)
  }
}

fn show_author_item(item: author.Item, a: Args) -> String {
  case args.has(a, "json") {
    True -> json.to_string(author.snapshot(item))
    False -> service.author_item_line(item)
  }
}

fn list_author_items(db: Connection, project: store.Project, a: Args) -> Result(String, Failure) {
  case service.list_author_items(db, project, args.flag_or(a, "kind", ""), args.has(a, "all")) {
    Error(f) -> Error(f)
    Ok(items) ->
      case args.has(a, "json"), items {
        True, _ -> Ok(json.to_string(json.JArray(list.map(items, author.snapshot))))
        False, [] -> Ok("no preferences, intentions or constraints yet")
        False, _ -> Ok(string.join(list.map(items, service.author_item_line), "\n"))
      }
  }
}

// The act model (FR-ACT-001) -------------------------------------------------

fn list_actions(a: Args) -> Result(String, Failure) {
  let status = args.flag_or(a, "status", "")
  let dimension = args.flag_or(a, "dimension", "")
  let known = fn(value, codes) { value == "" || list.contains(codes, value) }
  case known(status, ["available", "partial", "not_built"]), known(dimension, ["epistemic", "pragmatic", "both"]) {
    False, _ -> Error(Usage("--status is available, partial or not_built, not " <> status))
    _, False -> Error(Usage("--dimension is epistemic, pragmatic or both, not " <> dimension))
    True, True -> Ok(action_list(a, status, dimension))
  }
}

fn action_list(a: Args, status: String, dimension: String) -> String {
  let actions =
    list.filter(act.catalog(), fn(x) {
      { status == "" || act.availability_code(x.availability) == status }
      && { dimension == "" || act.dimension_code(x.dimension) == dimension }
    })
  case args.has(a, "json") {
    True -> json.to_string(json.JArray(list.map(actions, act.summary_json)))
    False ->
        string.join(
          list.map(actions, fn(x) {
            string.join(
              [
                string.pad_end(x.id, 21, " "),
                string.pad_end(act.dimension_code(x.dimension), 10, " "),
                string.pad_end(act.authorization_code(x.authorization), 21, " "),
                string.pad_end(act.cost_code(x.cost), 14, " "),
                act.availability_code(x.availability),
              ],
              " ",
            )
          }),
          "\n",
        )
        <> "\n"
        <> int.to_string(list.length(actions))
        <> " of "
        <> int.to_string(list.length(act.catalog()))
        <> " actions"
  }
}

fn show_action(name: String, a: Args) -> Result(String, Failure) {
  case act.find(name) {
    Error(message) -> Error(Usage(message))
    Ok(x) ->
      case args.has(a, "json") {
        True -> Ok(json.to_string(act.to_json(x)))
        False -> Ok(action_text(x))
      }
  }
}

fn action_text(x: act.Action) -> String {
  let lines = fn(title, items: List(String)) {
    case items {
      [] -> [title <> ": none"]
      _ -> [title <> ":", ..list.map(items, fn(i) { "  - " <> i })]
    }
  }
  let field = fn(f: act.Field) {
    let kind = case f.kind {
      act.Text -> "text"
      act.TextList -> "list of text"
      act.Count -> "number"
      act.Flag -> "yes or no"
    }
    f.name <> " (" <> kind <> case f.required {
      True -> ")"
      False -> ", optional)"
    } <> ": " <> f.description
  }
  let runs = case x.availability {
    act.Available(through) -> ["runs today through: " <> string.join(through, "; ")]
    act.Partial(through, missing) ->
      ["runs in part through: " <> string.join(through, "; "), "not yet: " <> missing]
    act.NotBuilt(planned) -> ["not built yet; planned in " <> planned]
  }
  string.join(
    list.flatten([
      [x.id <> ": " <> x.name, x.description, ""],
      [
        "dimension: " <> act.dimension_code(x.dimension),
        "applies to: " <> case x.kinds {
          [] -> "any artifact kind"
          kinds -> string.join(kinds, ", ")
        },
      ],
      lines("input", list.map(x.input, field)),
      lines("preconditions", x.preconditions),
      lines("effects", x.effects),
      lines("side effects", x.side_effects),
      [
        "capabilities: " <> string.join(list.map(x.capabilities, act.capability_code), ", "),
        "authorization: " <> act.authorization_code(x.authorization) <> case act.agent_may_run(x) {
          True -> " (an agent may run it)"
          False -> " (an agent may not run it alone)"
        },
        "cost: " <> act.cost_code(x.cost),
        "reversibility: " <> act.reversibility_code(x.reversibility),
        "validation: " <> x.validation,
      ],
      runs,
    ]),
    "\n",
  )
}

// Proposals and the inbox (FR-ACT-002, FR-DEL-001) ---------------------------

fn propose_action(db: Connection, project: store.Project, name: String, a: Args) -> Result(String, Failure) {
  let draft =
    proposal.Draft(
      action: name,
      targets: args.all(a, "target"),
      motivation: args.flag_or(a, "motivation", ""),
      observations: args.all(a, "observation"),
      benefit: args.flag_or(a, "benefit", ""),
      cost: args.flag_or(a, "cost", ""),
      risks: args.all(a, "risk"),
    )
  case service.propose_action(db, project, draft, context(a)) {
    Ok(p) ->
      case args.has(a, "json") {
        True -> Ok(json.to_string(service.proposal_json(db, project, p)))
        False -> Ok("proposed " <> proposal.alias(p) <> " (" <> p.action <> "); it waits in the inbox for the author")
      }
    Error(f) -> Error(f)
  }
}

fn show_proposal(db: Connection, project: store.Project, p: Proposal, a: Args) -> String {
  case args.has(a, "json") {
    True -> json.to_string(service.proposal_json(db, project, p))
    False -> service.proposal_text(db, project, p)
  }
}

fn list_proposals(db: Connection, project: store.Project, a: Args) -> Result(String, Failure) {
  case service.list_proposals(db, project, args.flag_or(a, "status", "")) {
    Error(f) -> Error(f)
    Ok(found) ->
      case args.has(a, "json"), found {
        True, _ -> Ok(json.to_string(json.JArray(list.map(found, fn(p) { service.proposal_json(db, project, p) }))))
        False, [] -> Ok("no proposals")
        False, _ -> Ok(string.join(list.map(found, fn(p) { service.proposal_line(db, project, p) }), "\n"))
      }
  }
}

fn decide_proposal(
  db: Connection,
  project: store.Project,
  reference: String,
  to: proposal.Status,
  a: Args,
) -> Result(String, Failure) {
  case service.decide_proposal(db, project, reference, to, args.flag_or(a, "reason", ""), context(a)) {
    Error(f) -> Error(f)
    Ok(p) ->
      case args.has(a, "json"), to {
        True, _ -> Ok(json.to_string(service.proposal_json(db, project, p)))
        False, proposal.Accepted ->
          Ok(
            "accepted "
            <> proposal.alias(p)
            <> "; nothing has run yet: nabokov run start "
            <> p.action
            <> " --proposal "
            <> proposal.alias(p)
            <> " runs it",
          )
        False, _ -> Ok(proposal.status_code(to) <> " " <> proposal.alias(p))
      }
  }
}

fn show_inbox(db: Connection, project: store.Project, a: Args) -> Result(String, Failure) {
  case service.inbox(db, project) {
    Error(f) -> Error(f)
    Ok(box) ->
      case args.has(a, "json") {
        True ->
          Ok(json.to_string(json.JObject([
            #(
              "sections",
              json.JObject(list.map(box.sections, fn(s) {
                #(proposal.section_code(s.0), json.JArray(list.map(s.1, fn(p) { service.proposal_json(db, project, p) })))
              })),
            ),
            #(
              "canon_candidates",
              json.JArray(list.map(box.candidates, fn(x) {
                json.JObject([
                  #("artifact_id", json.JString(x.id)),
                  #("alias", json.JString(artifact.alias(x))),
                  #("title", json.JString(x.title)),
                ])
              })),
            ),
            #("opportunities", json.JArray(list.map(box.opportunities, opportunity.snapshot))),
            #("decided", json.JArray(list.map(box.decided, fn(p) { service.proposal_json(db, project, p) }))),
          ])))
        False -> {
          let part = fn(title, lines: List(String)) {
            case lines {
              [] -> []
              _ -> [title, ..list.map(lines, fn(l) { "  " <> l })]
            }
          }
          let parts =
            list.flatten([
              list.flat_map(box.sections, fn(s) {
                part(proposal.section_title(s.0), list.map(s.1, fn(p) { service.proposal_line(db, project, p) }))
              }),
              part(
                "Candidates for canon",
                list.map(box.candidates, fn(x) { artifact.alias(x) <> "  " <> x.title }),
              ),
              part("Creative opportunities", list.map(box.opportunities, service.opportunity_line)),
              part("Decided recently", list.map(box.decided, fn(p) { service.proposal_line(db, project, p) })),
            ])
          case parts {
            [] -> Ok("the inbox is empty")
            _ -> Ok(string.join(parts, "\n"))
          }
        }
      }
  }
}

// Private material and AI tools (FR-AUT-005) --------------------------------

fn show_privacy(db: Connection, project: store.Project, a: Args) -> Result(String, Failure) {
  use allowed <- result_then(service.agents_may_read_private(db, project))
  use ids <- result_then(service.private_ids(db, project))
  let count = list.length(ids)
  case args.has(a, "json") {
    // FR-CLI-003
    True ->
      Ok(json.to_string(json.JObject([
        #("project", json.JString(project.name)),
        #("agents_may_read_private", json.JBool(allowed)),
        #("private_items", json.JInt(count)),
      ])))
    False ->
      Ok(
        privacy.state_words(allowed)
        <> " in "
        <> project.name
        <> " ("
        <> int.to_string(count)
        <> case count {
          1 -> " private item)"
          _ -> " private items)"
        },
      )
  }
}

fn set_privacy(db: Connection, project: store.Project, allow: Bool, a: Args) -> Result(String, Failure) {
  use allowed <- result_then(service.set_agent_access(db, project, allow, args.flag_or(a, "reason", ""), context(a)))
  Ok(privacy.state_words(allowed) <> " in " <> project.name)
}

// Autonomy levels and policies (N10.3) --------------------------------------

fn whole(a: Args, name: String, default: Int) -> Result(Int, String) {
  case args.flag(a, name) {
    Error(Nil) -> Ok(default)
    Ok(raw) ->
      case int.parse(string.trim(raw)) {
        Ok(n) -> Ok(n)
        Error(Nil) -> Error("--" <> name <> " needs a whole number, not " <> raw)
      }
  }
}

fn show_autonomy(db: Connection, project: store.Project, a: Args) -> Result(String, Failure) {
  use level <- result.try(service.autonomy_level(db, project))
  use policies <- result.try(service.list_policies(db, project))
  let now = glust_time.now_rfc3339()
  case args.has(a, "json") {
    True ->
      Ok(json.to_string(json.JObject([
        #("level", json.JString(autonomy.level_code(level))),
        #("description", json.JString(autonomy.level_words(level))),
        #("policies", json.JArray(list.map(policies, fn(p) { policy_json(p, now) }))),
      ])))
    False ->
      Ok(
        autonomy.level_words(level)
        <> case policies {
          [] -> "\nno policies"
          _ -> "\n" <> string.join(list.map(policies, fn(p) { service.policy_line(p, now) }), "\n")
        },
      )
  }
}

fn set_autonomy(db: Connection, project: store.Project, level: String, a: Args) -> Result(String, Failure) {
  use to <- result.try(service.set_autonomy_level(db, project, level, args.flag_or(a, "reason", ""), context(a)))
  Ok("the project is now " <> autonomy.level_words(to))
}

fn check_autonomy(db: Connection, project: store.Project, name: String, a: Args) -> Result(String, Failure) {
  use tokens <- usage_then(whole(a, "tokens", 0))
  use depth <- usage_then(whole(a, "depth", 1))
  use verdict <- result.try(service.check_action(
    db,
    project,
    name,
    args.all(a, "target"),
    args.flag_or(a, "provider", ""),
    tokens,
    depth,
    context(a),
  ))
  case args.has(a, "json") {
    True ->
      Ok(json.to_string(json.JObject([
        #("action", json.JString(name)),
        #("verdict", json.JString(autonomy.verdict_code(verdict))),
        #("reason", json.JString(autonomy.verdict_reason(verdict))),
      ])))
    False -> Ok(autonomy.verdict_code(verdict) <> ": " <> autonomy.verdict_reason(verdict))
  }
}

fn grant_policy(db: Connection, project: store.Project, name: String, a: Args) -> Result(String, Failure) {
  use max_tokens <- usage_then(whole(a, "max-tokens", 0))
  use max_depth <- usage_then(whole(a, "max-depth", 1))
  let g =
    autonomy.Grant(
      action: name,
      kinds: args.all(a, "kind"),
      provider: args.flag_or(a, "provider", ""),
      max_tokens: max_tokens,
      until: args.flag_or(a, "until", ""),
      private: args.has(a, "private"),
      max_depth: max_depth,
      reason: args.flag_or(a, "reason", ""),
    )
  use p <- result.try(service.grant_policy(db, project, g, context(a)))
  case args.has(a, "json") {
    True -> Ok(json.to_string(policy_json(p, p.created_at)))
    False ->
      Ok("granted " <> autonomy.alias(p) <> " (" <> p.action <> "): " <> service.policy_bounds(p) <> "; it applies at the delegated level")
  }
}

fn list_policies(db: Connection, project: store.Project, a: Args) -> Result(String, Failure) {
  use found <- result.try(service.list_policies(db, project))
  let now = glust_time.now_rfc3339()
  case args.has(a, "json"), found {
    True, _ -> Ok(json.to_string(json.JArray(list.map(found, fn(p) { policy_json(p, now) }))))
    False, [] -> Ok("no policies")
    False, _ -> Ok(string.join(list.map(found, fn(p) { service.policy_line(p, now) }), "\n"))
  }
}

fn show_policy(p: Policy, a: Args) -> String {
  let now = glust_time.now_rfc3339()
  case args.has(a, "json") {
    True -> json.to_string(policy_json(p, now))
    False ->
      string.join(
        list.filter(
          [
            autonomy.alias(p) <> " " <> autonomy.state_code(p, now) <> ": " <> p.action,
            "bounds: " <> service.policy_bounds(p),
            "reason: " <> p.reason,
            case p.revoked {
              "" -> ""
              why -> "revoked by " <> p.revoked_by <> ": " <> why
            },
            "granted by " <> p.created_by <> " at " <> p.created_at,
          ],
          fn(x) { x != "" },
        ),
        "\n",
      )
  }
}

// Execution records (N10.4) --------------------------------------------------

fn optional_whole(a: Args, name: String) -> Result(Option(Int), String) {
  case args.flag(a, name) {
    Error(Nil) -> Ok(None)
    Ok(_) -> whole(a, name, 0) |> result.map(Some)
  }
}

/// The AI models this build knows (N11). Today only the offline mock.
fn show_models(a: Args) -> String {
  let rows =
    list.flat_map(providers.all(), fn(p) {
      list.map(p.models, fn(m) {
        let #(name, price) = m
        #(p.id, name, price, providers.is_local(p.id))
      })
    })
  case args.has(a, "json") {
    True ->
      json.to_string(
        json.JArray(
          list.map(rows, fn(r) {
            let #(id, name, price, local) = r
            json.JObject([
              #("model", json.JString(id <> "/" <> name)),
              #("provider", json.JString(id)),
              #("local", json.JBool(local)),
              #("input_per_million", json.JInt(price.input_per_million)),
              #("output_per_million", json.JInt(price.output_per_million)),
            ])
          }),
        ),
      )
    False ->
      string.join(
        list.map(rows, fn(r) {
          let #(id, name, price, local) = r
          string.pad_end(id <> "/" <> name, 20, " ")
          <> case local {
            True -> "on this computer, no key"
            False -> "sends text to " <> id
          }
          <> "; per million tokens: "
          <> micro_dollars(price.input_per_million)
          <> " in, "
          <> micro_dollars(price.output_per_million)
          <> " out"
        }),
        "\n",
      )
  }
}

fn micro_dollars(n: Int) -> String {
  "$" <> int.to_string(n / 1_000_000) <> "." <> string.pad_start(int.to_string({ n % 1_000_000 } / 10_000), 2, "0")
}

fn start_run(db: Connection, project: store.Project, name: String, a: Args) -> Result(String, Failure) {
  use inputs <- usage_then(
    list.index_map(args.all(a, "input"), fn(text, i) {
      json_bridge.parse(text) |> result.map_error(fn(e) { "--input " <> int.to_string(i + 1) <> " is not JSON: " <> e })
    })
    |> result.all,
  )
  use steps <- usage_then(optional_whole(a, "max-steps"))
  use seconds <- usage_then(optional_whole(a, "max-seconds"))
  use tokens <- usage_then(optional_whole(a, "max-tokens"))
  use r <- result.try(service.start_run(
    db,
    project,
    name,
    args.flag_or(a, "model", ""),
    inputs,
    args.flag_or(a, "proposal", ""),
    service.RunLimits(steps, seconds, tokens),
    args.has(a, "hold"),
    context(a),
  ))
  ran(r, a)
}

/// A run that ran: its record, or exit 1 when a step failed or a limit
/// stopped it (the record is kept either way).
fn ran(r: Run, a: Args) -> Result(String, Failure) {
  case r.status {
    execution.Failed | execution.Stopped ->
      case args.has(a, "json") {
        True -> Ok(show_run(r, a))
        False -> Error(Refused(show_run(r, a)))
      }
    _ -> Ok(show_run(r, a))
  }
}

fn run_json(r: Run) -> json.Json {
  let assert json.JObject(fields) = execution.snapshot(r)
  json.JObject(
    list.append(fields, [
      #("planned", json.JInt(execution.planned(r))),
      #("steps_done", json.JInt(execution.steps_done(r))),
    ]),
  )
}

fn show_run(r: Run, a: Args) -> String {
  case args.has(a, "json") {
    True -> json.to_string(run_json(r))
    False ->
      string.join(
        list.flatten([
          [
            execution.alias(r)
            <> " "
            <> r.action
            <> ": "
            <> execution.status_code(r.status)
            <> ", "
            <> execution.progress(execution.steps_done(r), execution.planned(r))
            <> ", "
            <> int.to_string(r.tokens_used)
            <> " tokens"
            <> case r.reason {
              "" -> ""
              why -> "; " <> why
            },
            "started by "
              <> r.created_by
              <> " ("
              <> r.authorized_by
              <> "); limits: "
              <> int.to_string(r.limits.max_steps)
              <> " "
              <> plural(r.limits.max_steps, "step")
              <> ", "
              <> int.to_string(r.limits.max_seconds)
              <> " "
              <> plural(r.limits.max_seconds, "second")
              <> ", "
              <> int.to_string(r.limits.max_tokens)
              <> " tokens"
              <> case r.model {
                "" -> ""
                m -> "; model " <> m
              },
          ],
          list.map(r.steps, fn(s) {
            "  "
            <> int.to_string(s.number)
            <> " "
            <> case s.ok {
              True -> "ok    "
              False -> "FAILED"
            }
            <> " "
            <> s.summary
          }),
        ]),
        "\n",
      )
  }
}

fn step_spec(text: String, n: Int) -> Result(plan.StepSpec, String) {
  let where = "--step " <> int.to_string(n) <> ": "
  case json_bridge.parse(text) {
    Error(e) -> Error(where <> "not JSON: " <> e)
    Ok(json.JObject(fields)) -> {
      let known = ["action", "inputs", "input", "after", "gate"]
      case list.find(fields, fn(f) { !list.contains(known, f.0) }) {
        Ok(f) -> Error(where <> f.0 <> " is not part of a step; a step has action, inputs, after and gate")
        Error(Nil) -> {
          let action = case list.key_find(fields, "action") {
            Ok(json.JString(name)) -> Ok(name)
            _ -> Error(where <> "action is missing")
          }
          let inputs = case list.key_find(fields, "inputs"), list.key_find(fields, "input") {
            Ok(json.JArray(items)), Error(Nil) -> Ok(items)
            Error(Nil), Ok(json.JObject(_) as one) -> Ok([one])
            Error(Nil), Error(Nil) -> Error(where <> "inputs is missing")
            _, _ -> Error(where <> "give inputs as a list, or one input object")
          }
          let after = case list.key_find(fields, "after") {
            Error(Nil) -> Ok([])
            Ok(json.JArray(items)) ->
              list.try_map(items, fn(i) {
                case i {
                  json.JInt(d) -> Ok(d)
                  _ -> Error(where <> "after is a list of step numbers")
                }
              })
            Ok(_) -> Error(where <> "after is a list of step numbers")
          }
          let gate = case list.key_find(fields, "gate") {
            Error(Nil) -> Ok(False)
            Ok(json.JBool(b)) -> Ok(b)
            Ok(_) -> Error(where <> "gate is true or false")
          }
          case action, inputs, after, gate {
            Ok(ac), Ok(ins), Ok(af), Ok(g) -> Ok(plan.StepSpec(ac, ins, af, g))
            Error(e), _, _, _ | _, Error(e), _, _ | _, _, Error(e), _ | _, _, _, Error(e) -> Error(e)
          }
        }
      }
    }
    Ok(_) -> Error(where <> "a step is a JSON object")
  }
}

fn create_plan(db: Connection, project: store.Project, a: Args) -> Result(String, Failure) {
  use specs <- usage_then(
    list.index_map(args.all(a, "step"), fn(text, i) { step_spec(text, i + 1) })
    |> result.all,
  )
  use #(p, gated) <- result.try(service.create_plan(db, project, args.flag_or(a, "title", ""), specs, context(a)))
  case args.has(a, "json") {
    True -> Ok(json.to_string(plan_json(p)))
    False ->
      Ok(
        "planned "
        <> plan.alias(p)
        <> " ("
        <> int.to_string(list.length(p.steps))
        <> " "
        <> plural(list.length(p.steps), "step")
        <> "); nothing has run: nabokov plan run "
        <> plan.alias(p)
        <> " runs it"
        <> case gated {
          [] -> ""
          _ ->
            "\n"
            <> plural(list.length(gated), "step")
            <> " "
            <> string.join(list.map(gated, int.to_string), ", ")
            <> " got a gate: an AI tool may not run "
            <> case gated {
              [_] -> "it"
              _ -> "them"
            }
            <> " alone"
        },
      )
  }
}

fn plan_json(p: Plan) -> json.Json {
  let assert json.JObject(fields) = plan.snapshot(p)
  json.JObject(
    list.append(fields, [
      #("steps_run", json.JInt(plan.steps_run(p))),
      #("waiting_at", case p.status, plan.next(p) {
        plan.Waiting, plan.AtGate(s) -> json.JInt(s.number)
        _, _ -> json.JNull
      }),
    ]),
  )
}

/// A plan that ran: its state, or exit 1 when it failed.
fn show_candidate(c: Candidate, a: Args) -> String {
  case args.has(a, "json") {
    True -> json.to_string(candidate.snapshot(c))
    False ->
      string.join(
        list.flatten([
          [
            service.candidate_line(c),
            "quote: " <> c.found.quote,
            "found by " <> c.created_by <> " with " <> c.model <> " at " <> c.created_at,
          ],
          case c.found.reason {
            "" -> []
            why -> ["why: " <> why]
          },
          case c.status {
            candidate.Pending -> ["waiting for review: nabokov candidate keep " <> candidate.alias(c) <> " or discard it"]
            candidate.Kept -> ["kept by " <> c.decided_by <> " at " <> c.updated_at]
            candidate.Discarded -> ["discarded by " <> c.decided_by <> ": " <> c.decision]
          },
        ]),
        "\n",
      )
  }
}

/// After a command that brought new material: let the subscriptions look
/// at it, and say what they found (nothing is added to --json output).
fn reacting(outcome: Result(String, Failure), db: Connection, project: store.Project, a: Args) -> Result(String, Failure) {
  case outcome {
    Error(f) -> Error(f)
    Ok(text) ->
      case service.react(db, project) {
        Error(_) -> Ok(text)
        Ok([]) -> Ok(text)
        Ok(made) ->
          case args.has(a, "json") {
            True -> Ok(text)
            False -> Ok(string.join([text, ..list.map(made, found_line)], "\n"))
          }
      }
  }
}

/// `found OPP-000003: HYP-000001 + RES-000004 (SUB-000001 watches theme:exile for HYP-000001)`
fn found_line(o: Opportunity) -> String {
  let why = case list.find(o.bases, fn(b) { b.mechanism == opportunity.Watched }) {
    Ok(b) -> b.label
    Error(_) -> o.explanation
  }
  "found " <> opportunity.alias(o) <> ": " <> o.first.alias <> " + " <> o.second.alias <> " (" <> why <> ")"
}

fn show_inference(i: Inference, a: Args) -> String {
  case args.has(a, "json") {
    True -> json.to_string(inference.snapshot(i))
    False ->
      string.join(
        list.flatten([
          [
            service.inference_line(i),
            "evidence: " <> string.join(list.map(i.evidence, fn(e) { e.alias <> " (" <> e.kind <> ")" }), ", "),
          ],
          case i.differs_from {
            [] -> []
            refs -> ["differs from: " <> string.join(list.map(refs, fn(r) { r.alias }), ", ")]
          },
          ["inferred by " <> i.created_by <> " at " <> i.created_at],
          case i.status, i.confirmed_as {
            inference.Held, _ -> [
              "not confirmed: it never overrides what you said yourself; confirm, edit, reject or revoke it",
            ]
            inference.Confirmed, Some(r) -> ["confirmed as " <> r.alias <> " at " <> i.updated_at]
            inference.Confirmed, None -> ["confirmed at " <> i.updated_at]
            inference.Rejected, _ -> ["rejected at " <> i.updated_at <> ": " <> i.reason]
            inference.Revoked, _ -> ["revoked at " <> i.updated_at <> ": " <> i.reason]
          },
        ]),
        "\n",
      )
  }
}

fn show_subscription(s: Subscription, a: Args) -> String {
  case args.has(a, "json") {
    True -> json.to_string(subscription.snapshot(s))
    False ->
      string.join(
        list.flatten([
          [service.subscription_line(s), "declared by " <> s.created_by <> " at " <> s.created_at],
          case s.status, s.reason {
            subscription.Active, "" -> []
            subscription.Active, why -> ["why: " <> why]
            subscription.Cancelled, why -> ["cancelled at " <> s.updated_at <> ": " <> why]
          },
          case s.status {
            subscription.Active -> [
              "new material that carries a watched thing is compared with " <> s.artifact_alias
              <> " when it arrives; matches wait in the inbox as opportunities",
            ]
            subscription.Cancelled -> []
          },
        ]),
        "\n",
      )
  }
}

fn show_opportunity(o: Opportunity, a: Args) -> String {
  case args.has(a, "json") {
    True -> json.to_string(opportunity.snapshot(o))
    False ->
      string.join(
        list.flatten([
          [
            service.opportunity_line(o),
            o.first.alias <> "  " <> o.first.title,
            o.second.alias <> "  " <> o.second.title,
            "why: " <> o.explanation,
            "might help: " <> o.benefit,
            "unsure: " <> o.uncertainty,
            "found by " <> o.created_by <> " at " <> o.created_at,
          ],
          case o.status {
            opportunity.Open -> [
              "next: " <> o.next_step,
              "decide: nabokov opportunity accept " <> opportunity.alias(o) <> " or dismiss it with a reason",
            ]
            opportunity.Accepted ->
              list.flatten([
                ["accepted by " <> o.decided_by <> " at " <> o.updated_at],
                case o.decision {
                  "" -> []
                  note -> ["note: " <> note]
                },
                ["next: " <> o.next_step],
              ])
            opportunity.Dismissed -> ["dismissed by " <> o.decided_by <> ": " <> o.decision]
          },
        ]),
        "\n",
      )
  }
}

/// What a discovery found, or why nothing.
fn show_discovered(d: service.Discovered, a: Args) -> String {
  case args.has(a, "json") {
    True ->
      json.to_string(
        json.JObject([
          #("found", json.JArray(list.map(d.made, opportunity.snapshot))),
          #("too_common", opportunity.bases_to_json(d.too_common)),
          #("more", json.JInt(d.more)),
        ]),
      )
    False ->
      string.join(
        list.flatten([
          case d.made {
            [] -> ["no new opportunities"]
            made ->
              list.append(
                [int.to_string(list.length(made)) <> " new " <> case made {
                  [_] -> "opportunity"
                  _ -> "opportunities"
                } <> ":"],
                list.map(made, service.opportunity_line),
              )
          },
          case d.more {
            0 -> []
            n -> [int.to_string(n) <> " more pairs scored; run discover again to record them"]
          },
          case d.too_common {
            [] -> []
            common -> [
              "left out as too common: "
              <> string.join(list.map(common, fn(b) { b.label }), ", "),
            ]
          },
        ]),
        "\n",
      )
  }
}

fn show_feedback(f: Feedback, a: Args) -> String {
  case args.has(a, "json") {
    True -> json.to_string(feedback.snapshot(f))
    False ->
      string.join(
        [
          service.feedback_line(f),
          "given by " <> f.given_by <> " at " <> f.created_at,
          "context: " <> json.to_string(f.subject.context),
        ],
        "\n",
      )
  }
}

fn planned(db: Connection, project: store.Project, p: Plan, a: Args) -> Result(String, Failure) {
  case p.status, args.has(a, "json") {
    plan.Failed, False -> Error(Refused(show_plan(db, project, p, a)))
    _, _ -> Ok(show_plan(db, project, p, a))
  }
}

fn show_plan(db: Connection, project: store.Project, p: Plan, a: Args) -> String {
  case args.has(a, "json") {
    True -> json.to_string(plan_json(p))
    False -> {
      let run_alias = fn(id: String) {
        case id {
          "" -> ""
          _ ->
            case service.find_run(db, project, id) {
              Ok(r) -> " " <> execution.alias(r)
              Error(_) -> " " <> id
            }
        }
      }
      string.join(
        list.flatten([
          [
            plan.alias(p)
            <> " "
            <> plan.status_code(p.status)
            <> ": "
            <> p.title
            <> " ("
            <> plan.progress(p)
            <> ")"
            <> case p.reason {
              "" -> ""
              why -> "; " <> why
            },
            "written by " <> p.created_by,
          ],
          list.map(p.steps, fn(s) {
            "  "
            <> int.to_string(s.number)
            <> " "
            <> string.pad_end(plan.step_status_code(s.status), 10, " ")
            <> s.action
            <> " ("
            <> int.to_string(list.length(s.inputs))
            <> " "
            <> plural(list.length(s.inputs), "input")
            <> ")"
            <> case s.after {
              [] -> ""
              deps -> ", after " <> string.join(list.map(deps, int.to_string), ", ")
            }
            <> case s.gate, s.approved_by {
              False, _ -> ""
              True, "" -> ", gate"
              True, by -> ", gate approved by " <> by
            }
            <> run_alias(s.run_id)
            <> case s.reason {
              "" -> ""
              why -> ": " <> why
            }
          }),
          case p.status, plan.next(p) {
            plan.Waiting, plan.AtGate(s) | plan.Open, plan.AtGate(s) -> [
              "waiting for the author to approve step "
              <> int.to_string(s.number)
              <> ": nabokov plan approve "
              <> plan.alias(p)
              <> " --step "
              <> int.to_string(s.number),
            ]
            _, _ -> []
          },
        ]),
        "\n",
      )
    }
  }
}

fn list_plans(db: Connection, project: store.Project, a: Args) -> Result(String, Failure) {
  use found <- result.try(service.list_plans(db, project, args.flag_or(a, "status", "")))
  case args.has(a, "json"), found {
    True, _ -> Ok(json.to_string(json.JArray(list.map(found, plan_json))))
    False, [] -> Ok("no plans")
    False, _ -> Ok(string.join(list.map(found, service.plan_line), "\n"))
  }
}

fn list_runs(db: Connection, project: store.Project, a: Args) -> Result(String, Failure) {
  use found <- result.try(service.list_runs(db, project, args.flag_or(a, "status", "")))
  case args.has(a, "json"), found {
    True, _ -> Ok(json.to_string(json.JArray(list.map(found, run_json))))
    False, [] -> Ok("no runs")
    False, _ -> Ok(string.join(list.map(found, service.run_line), "\n"))
  }
}

fn policy_json(p: Policy, now: String) -> json.Json {
  let assert json.JObject(fields) = autonomy.snapshot(p)
  json.JObject(list.append(fields, [#("state", json.JString(autonomy.state_code(p, now)))]))
}

fn revoke_policy(db: Connection, project: store.Project, reference: String, a: Args) -> Result(String, Failure) {
  use p <- result.try(service.revoke_policy(db, project, reference, args.flag_or(a, "reason", ""), context(a)))
  case args.has(a, "json") {
    True -> Ok(json.to_string(policy_json(p, p.updated_at)))
    False -> Ok("revoked " <> autonomy.alias(p) <> "; it covers nothing from now on")
  }
}
