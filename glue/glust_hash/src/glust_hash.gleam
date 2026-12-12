//// SHA-256 digests as lowercase hexadecimal text.

/// SHA-256 of the UTF-8 bytes of `text`.
@external(erlang, "ports_glust_hash", "sha256_text")
pub fn sha256_text(text: String) -> String

/// SHA-256 of `bytes`.
@external(erlang, "ports_glust_hash", "sha256_bytes")
pub fn sha256_bytes(bytes: BitArray) -> String

@external(erlang, "ports_glust_hash", "random_hex")
fn random_hex_port(count: Int) -> Result(String, String)

/// `count` random bytes (1 to 1024) from the operating system, as lowercase
/// hexadecimal text: `2 * count` characters. Good for secret keys. Reads
/// `/dev/urandom`, so it works on Linux, macOS and the BSDs, and returns an
/// error elsewhere or when `count` is out of range.
pub fn random_hex(count: Int) -> Result(String, String) {
  random_hex_port(count)
}
