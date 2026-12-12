import gleam/string
import glust_hash

// Known values from FIPS 180-2 and common references.
pub fn empty_test() {
  let assert "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855" =
    glust_hash.sha256_text("")
}

pub fn abc_test() {
  let assert "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad" =
    glust_hash.sha256_text("abc")
  let assert True = glust_hash.sha256_bytes(<<97, 98, 99>>) == glust_hash.sha256_text("abc")
}

pub fn unicode_is_hashed_as_utf8_test() {
  let assert True =
    glust_hash.sha256_text("é") == glust_hash.sha256_bytes(<<0xC3, 0xA9>>)
}


pub fn random_hex_test() {
  let assert Ok(a) = glust_hash.random_hex(32)
  let assert Ok(b) = glust_hash.random_hex(32)
  let assert 64 = string.length(a)
  let assert True = a != b
  let assert True =
    string.to_graphemes(a)
    |> list_all(fn(c) { string.contains("0123456789abcdef", c) })
  let assert Error(_) = glust_hash.random_hex(0)
  let assert Error(_) = glust_hash.random_hex(1025)
}

fn list_all(items: List(String), keep: fn(String) -> Bool) -> Bool {
  case items {
    [] -> True
    [first, ..rest] -> keep(first) && list_all(rest, keep)
  }
}
