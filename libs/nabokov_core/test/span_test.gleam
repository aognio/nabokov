import gleam/option.{None, Some}
import gleam/string
import nabokov_core/event.{Context}
import nabokov_core/kinds.{Author}
import nabokov_core/span.{Conversation, NoText, Request, Resolved}

// Synthetic demo conversation.
fn talk() {
  Conversation("SRC-000002", [
    #(1, "m1", "What if the lamp fails?"),
    #(2, "m2", "Then the keeper reads the ledger aloud. The ledger is wet."),
    #(3, "m3", "Señora Vera dice: ¿quién lee el cuaderno?"),
  ])
}

fn ask(message, start, end, quote) {
  Request(message: message, start: start, end: end, quote: quote, locator: None)
}

pub fn offsets_take_the_quote_from_the_message_test() {
  let assert Ok(Resolved(Some("m2"), Some(2), Some(5), Some(15), Some("the keeper"), None)) =
    span.resolve(talk(), ask(Some(2), Some(5), Some(15), None))
}

pub fn a_quote_alone_is_found_once_or_refused_test() {
  let assert Ok(Resolved(_, _, Some(5), Some(15), Some("the keeper"), _)) =
    span.resolve(talk(), ask(Some(2), None, None, Some("the keeper")))
  let assert Error(twice) = span.resolve(talk(), ask(Some(2), None, None, Some("ledger")))
  let assert True = string.contains(twice, "appears 2 times in message 2")
  let assert Error(missing) = span.resolve(talk(), ask(Some(2), None, None, Some("the Keeper")))
  let assert True = string.contains(missing, "not in message 2")
}

pub fn a_quote_with_offsets_must_match_test() {
  let assert Ok(_) = span.resolve(talk(), ask(Some(2), Some(5), Some(15), Some("the keeper")))
  let assert Error(e) = span.resolve(talk(), ask(Some(2), Some(5), Some(15), Some("the ledger")))
  let assert True = string.contains(e, "which is: the keeper")
}

pub fn no_selection_means_the_whole_message_test() {
  let assert Ok(Resolved(_, Some(1), Some(0), Some(23), Some("What if the lamp fails?"), _)) =
    span.resolve(talk(), ask(Some(1), None, None, None))
}

pub fn offsets_count_code_points_test() {
  // "Señora Vera dice: " is 18 code points; ñ and ¿ count as one each.
  let assert Ok(Resolved(_, _, Some(18), Some(41), Some("¿quién lee el cuaderno?"), _)) =
    span.resolve(talk(), ask(Some(3), None, None, Some("¿quién lee el cuaderno?")))
  let assert Ok(Resolved(_, _, _, _, Some("Señora"), _)) = span.resolve(talk(), ask(Some(3), Some(0), Some(6), None))
}

pub fn bad_requests_are_refused_test() {
  let assert Error(e1) = span.resolve(talk(), ask(None, None, None, None))
  let assert True = string.contains(e1, "say which message (1 to 3)")
  let assert Error(e2) = span.resolve(talk(), ask(Some(9), None, None, None))
  let assert True = string.contains(e2, "has 3 messages; there is no message 9")
  let assert Error(e3) = span.resolve(talk(), ask(Some(1), Some(3), None, None))
  let assert True = string.contains(e3, "both start and end")
  let assert Error(e4) = span.resolve(talk(), ask(Some(1), Some(10), Some(24), None))
  let assert True = string.contains(e4, "0 <= start < end <= 23")
  let assert Error(e5) = span.resolve(talk(), ask(Some(1), Some(4), Some(4), None))
  let assert True = string.contains(e5, "got 4 and 4")
  let assert Error(e6) =
    span.resolve(talk(), Request(message: Some(1), start: None, end: None, quote: None, locator: Some("p. 3")))
  let assert True = string.contains(e6, "not a locator")
}

pub fn a_source_without_text_takes_a_locator_test() {
  let book = NoText("SRC-000001", "book")
  let assert Ok(Resolved(None, None, None, None, Some("the sea reads"), Some("p. 112"))) =
    span.resolve(book, Request(message: None, start: None, end: None, quote: Some("the sea reads"), locator: Some("p. 112")))
  let assert Error(e) = span.resolve(book, ask(Some(1), None, None, None))
  let assert True = string.contains(e, "SRC-000001 is a book with no stored text")
  let assert Error(long) =
    span.resolve(book, Request(message: None, start: None, end: None, quote: None, locator: Some(string.repeat("x", 201))))
  let assert True = string.contains(long, "at most 200")
}

pub fn the_span_records_who_and_when_test() {
  let ctx = Context(Author, "2026-12-11T11:00:00Z", "c")
  let assert Ok(r) = span.resolve(talk(), ask(Some(2), Some(5), Some(15), None))
  let s = span.make(ctx, "s1", "p1", "a1", "src2", 2, r, Some("hash"))
  let assert "author" = s.created_by
  let assert "SRC-000002 message 2, 5 to 15: \"the keeper\"" = span.describe(s)
  let evt = span.attached(ctx, "e1", s)
  let assert "SourceSpanAttached" = evt.event_type
  let assert "a1" = evt.aggregate_id
}
