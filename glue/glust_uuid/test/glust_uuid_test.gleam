import gleam/string
import glust_uuid

pub fn v7_has_version_7_test() {
  let id = glust_uuid.v7()
  let assert 36 = string.length(id)
  let assert Ok(7) = glust_uuid.version(id)
  let assert True = glust_uuid.parse(id) == Ok(id)
}

pub fn v7_ids_increase_test() {
  let a = glust_uuid.v7()
  let b = glust_uuid.v7()
  let c = glust_uuid.v7()
  let assert True = string.compare(a, b) == order_lt()
  let assert True = string.compare(b, c) == order_lt()
}

pub fn v7_from_is_repeatable_test() {
  let a = glust_uuid.v7_from(1_796_937_600_123, 1)
  let assert True = a == glust_uuid.v7_from(1_796_937_600_123, 1)
  let assert Ok(7) = glust_uuid.version(a)
  let assert True = glust_uuid.parse(a) == Ok(a)
  let assert True = string.starts_with(a, "01a2")
  let b = glust_uuid.v7_from(1_796_937_600_123, 2)
  let c = glust_uuid.v7_from(1_796_937_600_124, 0)
  let assert True = string.compare(a, b) == order_lt()
  let assert True = string.compare(b, c) == order_lt()
}

fn order_lt() {
  string.compare("a", "b")
}

pub fn parse_normalises_test() {
  let assert Ok("67e55044-10b1-426f-9247-bb680e5fe0c8") =
    glust_uuid.parse("67E5504410B1426F9247BB680E5FE0C8")
  let assert Ok("67e55044-10b1-426f-9247-bb680e5fe0c8") =
    glust_uuid.parse("{67e55044-10b1-426f-9247-bb680e5fe0c8}")
  let assert Ok(4) = glust_uuid.version("67e55044-10b1-426f-9247-bb680e5fe0c8")
}

pub fn bad_text_is_an_error_test() {
  let assert Error(Nil) = glust_uuid.parse("not-a-uuid")
  let assert Error(Nil) = glust_uuid.parse("67e55044-10b1-426f-9247-bb680e5fe0c")
  let assert Error(Nil) = glust_uuid.version("")
}
