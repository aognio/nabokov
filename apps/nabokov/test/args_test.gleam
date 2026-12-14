import nabokov/args.{Args}

pub fn words_and_flags_test() {
  let assert Ok(Args(["add"], [#("kind", "idea"), #("json", "true"), #("tag", "a:b")])) =
    args.parse(["add", "--kind", "idea", "--json", "--tag", "a:b"])
}

pub fn repeated_flags_test() {
  let assert Ok(a) = args.parse(["--tag", "a:1", "--tag", "b:2", "--tag", "c:3"])
  let assert ["a:1", "b:2", "c:3"] = args.all(a, "tag")
  let assert Ok("c:3") = args.flag(a, "tag")
}

pub fn missing_value_test() {
  let assert Error("--kind needs a value") = args.parse(["add", "--kind"])
}

/// Switches take no value, so the word after one stays a word. A switch
/// missing from the list silently ate the next word (found in N5.4 with
/// `--pin-current`).
pub fn composition_switches_take_no_value_test() {
  let assert Ok(Args(["composition", "add", "1", "2"], [#("pin-current", "true"), #("headings", "true"), #("breaks", "true")])) =
    args.parse(["composition", "add", "--pin-current", "1", "--headings", "--breaks", "2"])
}

/// A bare `--` ends the options, so text that starts with dashes can be
/// searched for or used as a title.
pub fn double_dash_ends_options_test() {
  let assert Ok(Args(["search", "--dry", "-x"], [#("json", "true")])) =
    args.parse(["search", "--json", "--", "--dry", "-x"])
  let assert Ok(Args(["search"], [])) = args.parse(["search", "--"])
}
