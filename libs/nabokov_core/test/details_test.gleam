import gleam/list
import gleam/option.{None, Some}
import gleam/string
import nabokov_core/artifact.{NewArtifact}
import nabokov_core/details.{Details, Drafted, Essential, High, Polished}
import nabokov_core/event.{Context}
import nabokov_core/json.{JArray, JFloat, JInt, JObject, JString}
import nabokov_core/kinds.{Author, Idea, NotApplicable, Unverified}

fn ctx() {
  Context(Author, "2026-12-11T01:30:00Z", "corr")
}

fn input(d) {
  NewArtifact(
    kind: Idea,
    title: "Harbour light",
    content: "Synthetic text.",
    epistemic: Unverified,
    canon: NotApplicable,
    tags: [],
    dates: [],
    details: d,
  )
}

pub fn codes_round_trip_test() {
  let assert True =
    list.all(details.all_importance(), fn(i) {
      details.parse_importance(details.importance_code(i)) == Ok(i)
    })
  let assert True =
    list.all(details.all_editorial(), fn(e) {
      details.parse_editorial(details.editorial_code(e)) == Ok(e)
    })
  let assert Error(_) = details.parse_importance("huge")
  let assert Error(_) = details.parse_editorial("done")
}

pub fn capture_keeps_details_test() {
  let d =
    Details(
      subtype: Some("  letter  "),
      importance: Some(High),
      language: Some("es-PE"),
      editorial: Some(Drafted),
      metadata: JObject([#("pov", JString("Vera")), #("weight", JFloat(1.0))]),
    )
  let assert Ok(#(a, evt)) = artifact.capture(ctx(), "p1", 1, input(d), "a1", "h", "e1")
  let assert Some("letter") = a.details.subtype
  let assert Some("es-PE") = a.details.language
  let assert True =
    string.contains(
      json.to_string(evt.payload),
      "\"subtype\":\"letter\",\"importance\":\"high\",\"language\":\"es-PE\",\"editorial_status\":\"drafted\",\"metadata\":{\"pov\":\"Vera\",\"weight\":1.0}",
    )
}

pub fn blank_text_counts_as_missing_test() {
  let d = Details(..details.none(), subtype: Some("  "), language: Some(""))
  let assert Ok(checked) = details.validate(d)
  let assert None = checked.subtype
  let assert None = checked.language
}

pub fn bad_details_refused_test() {
  let assert Error(_) =
    details.validate(Details(..details.none(), language: Some("english")))
  let assert Error(_) = details.validate(Details(..details.none(), language: Some("e")))
  let assert Ok(_) = details.validate(Details(..details.none(), language: Some("zh-Hant")))
  let assert Error("custom metadata must be a JSON object, like {\"pov\": \"Vera\"}") =
    details.validate(Details(..details.none(), metadata: JArray([JInt(1)])))
  let big = JObject([#("text", JString(string.repeat("x", 5000)))])
  let assert Error("custom metadata is limited to 4096 bytes of JSON") =
    details.validate(Details(..details.none(), metadata: big))
  let assert Error(_) =
    details.validate(Details(..details.none(), subtype: Some(string.repeat("s", 81))))
}

pub fn set_details_records_only_changes_test() {
  let assert Ok(#(a, _)) = artifact.capture(ctx(), "p1", 1, input(details.none()), "a1", "h", "e1")
  let wanted = Details(..a.details, importance: Some(Essential), editorial: Some(Polished))
  let assert Ok(#(b, evt)) = artifact.set_details(ctx(), a, wanted, "e2")
  let assert "ArtifactDetailsChanged" = evt.event_type
  let assert "{\"changed\":{\"importance\":\"essential\",\"editorial_status\":\"polished\"}}" =
    json.to_string(evt.payload)
  let assert Error("no change: the artifact already has those details") =
    artifact.set_details(ctx(), b, wanted, "e3")
}
