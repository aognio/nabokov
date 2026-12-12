import nabokov_core/flatyaml.{Items, Scalar}

const spec_example = "subject: CHR-000042
predicate: knows
object: CHR-000081
world: fictional
valid_from: 2017
status: hypothetical
evidence:
  - SRC-000032
  - NOT-000184
"

pub fn the_spec_example_reads_test() {
  let assert Ok([record]) = flatyaml.parse(spec_example)
  let assert [
    #("subject", Scalar("CHR-000042")),
    #("predicate", Scalar("knows")),
    #("object", Scalar("CHR-000081")),
    #("world", Scalar("fictional")),
    #("valid_from", Scalar("2017")),
    #("status", Scalar("hypothetical")),
    #("evidence", Items(["SRC-000032", "NOT-000184"])),
  ] = record
  let assert Ok("knows") = flatyaml.text_of(record, "predicate")
  let assert ["SRC-000032", "NOT-000184"] = flatyaml.items_of(record, "evidence")
  let assert Error(Nil) = flatyaml.text_of(record, "evidence")
}

pub fn render_reads_back_the_same_test() {
  let assert Ok([record]) = flatyaml.parse(spec_example)
  let assert True = flatyaml.render(record) == spec_example
  let tricky = [
    #("context", Scalar("met at: the harbour # not a comment")),
    #("quote", Scalar("she said \"no\"")),
    #("empty", Scalar("")),
    #("dash", Scalar("-5")),
    #("list", Items([])),
    #("lead", Scalar(" spaced ")),
  ]
  let assert Ok([back]) = flatyaml.parse(flatyaml.render(tricky))
  let assert True = back == tricky
}

pub fn comments_documents_and_flow_lists_test() {
  let input =
    "# two relationships\nsubject: CHR-1 # who\npredicate: 'admires'\nevidence: [SRC-1, \"NOT-2\"]\n---\n\nsubject: CHR-2\nnote: a#b\n---\n"
  let assert Ok([first, second]) = flatyaml.parse(input)
  let assert [#("subject", Scalar("CHR-1")), #("predicate", Scalar("admires")), #("evidence", Items(["SRC-1", "NOT-2"]))] =
    first
  let assert [#("subject", Scalar("CHR-2")), #("note", Scalar("a#b"))] = second
  let assert Ok([[#("items", Items(["a", "b"]))]]) = flatyaml.parse("items:\n- a\n- b\n")
  let assert Ok([[#("items", Scalar(""))]]) = flatyaml.parse("items:\n")
}

pub fn anything_else_is_refused_with_its_line_test() {
  let assert Error("line 2: nested values are not supported") = flatyaml.parse("a: 1\n  b: 2\n")
  let assert Error("line 1: a list item needs a key above it") = flatyaml.parse("- x\n")
  let assert Error("line 2: a is given twice") = flatyaml.parse("a: 1\na: 2\n")
  let assert Error("line 1: multi-line values are not supported") = flatyaml.parse("a: |\n")
  let assert Error("line 1: expected 'key: value'") = flatyaml.parse("just words\n")
  let assert Error("line 1: a double-quoted value must end on the same line") = flatyaml.parse("a: \"open\n")
  let assert Error(_) = flatyaml.parse("a: b: c\n")
  let assert Error(_) = flatyaml.parse("a: [x, [y]]\n")
  let assert Error(_) = flatyaml.parse("a: &anchor x\n")
}
