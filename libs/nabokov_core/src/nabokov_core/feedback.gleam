//// Feedback on suggestions (FR-AUT-004): what the author did with an AI
//// tool's suggestion, recorded with its context so that it can be listed
//// later and, one day, learned from.
////
//// Five kinds: accepted, rejected, modified (taken, but changed first),
//// corrected (it ran or was taken, and its result was wrong) and revoked
//// (an acceptance taken back). A suggestion is a proposal or a run. Only
//// the author gives feedback; accepting or declining a proposal records
//// accepted or rejected by itself. Feedback is never changed or deleted:
//// a later piece of feedback says what changed.
////
//// The context is a copy of what the suggestion was when the feedback was
//// given (its action, who suggested it, its targets and why), so the
//// record stays readable even if the suggestion changes later.
import gleam/int
import gleam/string
import nabokov_core/event.{type Context, type DomainEvent}
import nabokov_core/ids
import nabokov_core/json.{type Json, JInt, JObject, JString}
import nabokov_core/kinds.{Author}
import nabokov_core/text

pub const prefix = "FBK"

/// The longest note, in characters.
pub const max_note = 2000

pub type Kind {
  Accepted
  Rejected
  Modified
  Corrected
  Revoked
}

pub fn kinds() -> List(Kind) {
  [Accepted, Rejected, Modified, Corrected, Revoked]
}

pub fn kind_code(k: Kind) -> String {
  case k {
    Accepted -> "accepted"
    Rejected -> "rejected"
    Modified -> "modified"
    Corrected -> "corrected"
    Revoked -> "revoked"
  }
}

pub fn parse_kind(code: String) -> Result(Kind, String) {
  case string.lowercase(string.trim(code)) {
    "accepted" -> Ok(Accepted)
    "rejected" -> Ok(Rejected)
    "modified" -> Ok(Modified)
    "corrected" -> Ok(Corrected)
    "revoked" -> Ok(Revoked)
    _ -> Error("feedback is accepted, rejected, modified, corrected or revoked, not " <> code)
  }
}

/// What the feedback is about, as it stands when the feedback is given.
pub type Subject {
  Subject(
    /// "proposal" or "run".
    kind: String,
    id: String,
    alias: String,
    /// The catalog id of the action.
    action: String,
    /// Who made the suggestion, such as agent:helper.
    suggested_by: String,
    /// A copy of the suggestion: targets, motivation, status and the like.
    context: Json,
  )
}

pub type Feedback {
  Feedback(
    id: String,
    project_id: String,
    number: Int,
    subject: Subject,
    kind: Kind,
    note: String,
    given_by: String,
    created_at: String,
  )
}

pub fn alias(f: Feedback) -> String {
  prefix <> "-" <> ids.format_number(f.number)
}

/// Record feedback with the given number. Only the author gives it.
/// Modified, corrected and revoked need a note: what changed, what was
/// wrong, or why it was taken back.
pub fn record(
  ctx: Context,
  project_id: String,
  number: Int,
  subject: Subject,
  kind: Kind,
  note: String,
  id: String,
  event_id: String,
) -> Result(#(Feedback, DomainEvent), String) {
  use _ <- try(case ctx.actor {
    Author -> Ok(Nil)
    _ -> Error("only the author gives feedback on a suggestion")
  })
  let clean = text.squash_whitespace(note)
  use _ <- try(case string.length(clean) > max_note {
    True -> Error("the note is longer than " <> int.to_string(max_note) <> " characters")
    False -> Ok(Nil)
  })
  use _ <- try(case kind, clean {
    Modified, "" -> Error("feedback that a suggestion was modified needs a note: what changed")
    Corrected, "" -> Error("feedback that a suggestion was corrected needs a note: what was wrong")
    Revoked, "" -> Error("feedback that a suggestion was revoked needs a note: why")
    _, _ -> Ok(Nil)
  })
  let f =
    Feedback(
      id: id,
      project_id: project_id,
      number: number,
      subject: subject,
      kind: kind,
      note: clean,
      given_by: kinds.actor_code(ctx.actor),
      created_at: ctx.now,
    )
  Ok(#(f, event.new(ctx, event_id, "FeedbackRecorded", project_id, id, snapshot(f))))
}

/// The whole record, as stored in its event.
pub fn snapshot(f: Feedback) -> Json {
  JObject([
    #("feedback_id", JString(f.id)),
    #("number", JInt(f.number)),
    #("alias", JString(alias(f))),
    #("subject_kind", JString(f.subject.kind)),
    #("subject_id", JString(f.subject.id)),
    #("subject_alias", JString(f.subject.alias)),
    #("action", JString(f.subject.action)),
    #("suggested_by", JString(f.subject.suggested_by)),
    #("kind", JString(kind_code(f.kind))),
    #("note", JString(f.note)),
    #("context", f.subject.context),
    #("given_by", JString(f.given_by)),
    #("created_at", JString(f.created_at)),
  ])
}

/// FBK-000001, a number or a machine id.
pub fn parse_reference(input: String) -> Result(ids.Reference, String) {
  let trimmed = string.trim(input)
  let digits = case text.split_once(trimmed, "-") {
    Ok(#(p, rest)) ->
      case string.uppercase(p) == prefix {
        True -> rest
        False -> trimmed
      }
    Error(_) -> trimmed
  }
  case text.is_digits(digits), ids.is_uuid(trimmed) {
    True, _ ->
      case int.parse(digits) {
        Ok(n) if n > 0 -> Ok(ids.ByNumber(n))
        _ -> Error("feedback numbers start at 000001: " <> input)
      }
    False, True -> Ok(ids.ByMachineId(string.lowercase(trimmed)))
    False, False -> Error("not a feedback reference: " <> input <> " (use FBK-000001, a number or an id)")
  }
}

fn try(r: Result(a, String), next: fn(a) -> Result(b, String)) -> Result(b, String) {
  case r {
    Ok(v) -> next(v)
    Error(e) -> Error(e)
  }
}
