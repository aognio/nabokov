//// UUIDs as lowercase hyphenated text (`0193a6f0-...`).

/// A new version 7 UUID: time-ordered, so later ones sort after earlier
/// ones (within one process, even in the same millisecond).
@external(erlang, "ports_glust_uuid", "v7")
pub fn v7() -> String

/// A version 7 UUID made from a given time and sequence number, with no
/// randomness: the same two numbers always give the same id. `millis` is
/// milliseconds since 1970 (0 to 2^48 - 1); `sequence` fills the bits a
/// v7 id would make random. For test clocks and replayable fixtures;
/// real ids come from `v7()`.
@external(erlang, "ports_glust_uuid", "v7_from")
pub fn v7_from(millis: Int, sequence: Int) -> String

/// Check and normalise a UUID in any common form (hyphens or not, any case,
/// braces or `urn:uuid:`) to lowercase hyphenated text.
@external(erlang, "ports_glust_uuid", "parse")
pub fn parse(text: String) -> Result(String, Nil)

/// The version number of a valid UUID (7 for `v7()`).
@external(erlang, "ports_glust_uuid", "version")
pub fn version(text: String) -> Result(Int, Nil)
