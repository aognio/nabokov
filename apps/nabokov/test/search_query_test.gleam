import nabokov/search_query

pub fn plain_words_are_quoted_test() {
  let assert Ok("\"lost\" \"letters\"") = search_query.to_fts("lost letters")
}

pub fn hyphen_and_apostrophe_are_safe_test() {
  let assert Ok("\"half-burned\" \"keeper's\"") =
    search_query.to_fts("half-burned keeper's")
}

pub fn double_quote_is_doubled_test() {
  let assert Ok("\"keeper\"\"s\"") = search_query.to_fts("keeper\"s")
}

pub fn operators_become_plain_words_test() {
  let assert Ok("\"OR\" \"NEAR\" \"title:x\" \"(\"") =
    search_query.to_fts("OR NEAR title:x (")
}

pub fn trailing_star_keeps_prefix_search_test() {
  let assert Ok("\"letter\"*") = search_query.to_fts("letter**")
}

pub fn nothing_left_is_an_error_test() {
  let assert Error(Nil) = search_query.to_fts("  * \t ")
}
