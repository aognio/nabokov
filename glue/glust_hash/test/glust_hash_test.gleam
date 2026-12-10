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
