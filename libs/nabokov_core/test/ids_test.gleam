import gleam/list
import gleam/string
import nabokov_core/ids.{ByMachineId, ByNumber}
import nabokov_core/kinds

pub fn numbers_are_six_digits_test() {
  let assert "000184" = ids.format_number(184)
}

pub fn references_test() {
  let assert Ok(ByNumber(184)) = ids.parse_reference("184")
  let assert Ok(ByNumber(184)) = ids.parse_reference("000184")
  let alias = ids.alias(kinds.SceneDraft, 184)
  let assert Ok(ByNumber(184)) = ids.parse_reference(alias)
  let assert Ok(ByMachineId("0193b1a2-7c3d-7e4f-8a9b-0c1d2e3f4a5b")) =
    ids.parse_reference("0193B1A2-7C3D-7E4F-8A9B-0C1D2E3F4A5B")
}

pub fn bad_references_test() {
  let assert Error(_) = ids.parse_reference("0")
  let assert Error(_) = ids.parse_reference("XYZ-000001")
  let assert Error(_) = ids.parse_reference("hello")
}

pub fn an_unknown_kind_code_lists_the_codes_test() {
  let assert Error(message) = ids.parse_reference("UNQ-000003")
  let assert True = string.contains(message, "UNQ is not a kind code; the codes are IDE, OBS, NOT")
  let assert True = string.contains(message, "QST")
  // HYP serves two kinds but is listed once.
  let assert 1 = list.length(list.filter(kinds.all_prefixes(), fn(p) { p == "HYP" }))
  let assert Error("not an artifact reference: hello") = ids.parse_reference("hello")
}
