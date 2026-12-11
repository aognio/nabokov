import gleam/string
import nabokov_core/manuscript.{Options, Piece}

// Synthetic demo text only.
fn pieces() {
  [
    Piece("SCN-000003", 1, False, "Dawn", "Gulls at dawn.\n"),
    Piece("SCN-000002", 1, True, "Ledger", "The keeper reads the ledger."),
  ]
}

fn render(options) {
  manuscript.render("CMP-000001", "Chapter one", "chapter", 5, "2026-12-11T11:30:00Z", "nabokov 0.1.0", pieces(), options)
}

pub fn the_manuscript_is_marked_as_derived_and_in_order_test() {
  let text = render(manuscript.default_options())
  let assert True = string.starts_with(text, "---\nderived: true\nderived_from: CMP-000001\ncomposition_version: 5\n")
  let assert True = string.contains(text, "pieces:\n  - SCN-000003@1\n  - SCN-000002@1 # pinned\n---\n\n# Chapter one\n\n")
  let assert True =
    string.ends_with(
      text,
      "<!-- SCN-000003 revision 1 -->\n\nGulls at dawn.\n\n<!-- SCN-000002 revision 1 -->\n\nThe keeper reads the ledger.\n",
    )
}

pub fn headings_and_breaks_are_options_test() {
  let text = render(Options(headings: True, breaks: True))
  let assert True = string.contains(text, "## Dawn\n\nGulls at dawn.\n\n* * *\n\n<!-- SCN-000002 revision 1 -->\n\n## Ledger\n\n")
}

pub fn quotes_in_front_matter_are_escaped_test() {
  let text =
    manuscript.render("CMP-000002", "A \"quiet\"\nchapter", "chapter", 1, "t", "say \"hi\"", [], manuscript.default_options())
  let assert True = string.contains(text, "generated_by: \"say \\\"hi\\\"\"")
  let assert True = string.contains(text, "# A \"quiet\" chapter\n")
}
