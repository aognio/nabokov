//// UTC time as milliseconds since 1970-01-01, and as RFC 3339 text.

/// Milliseconds since 1970-01-01T00:00:00Z, from the system clock.
@external(erlang, "ports_glust_time", "now_ms")
pub fn now_ms() -> Int

/// `millis` as RFC 3339 UTC text with milliseconds:
/// `2026-12-10T21:20:00.123Z`. Works for years 0 to 9999.
@external(erlang, "ports_glust_time", "to_rfc3339")
pub fn to_rfc3339(millis: Int) -> String

/// Parse RFC 3339 text with a `Z` or `+hh:mm` offset, with or without
/// fractional seconds, into milliseconds since 1970.
@external(erlang, "ports_glust_time", "from_rfc3339")
pub fn from_rfc3339(text: String) -> Result(Int, Nil)

/// The current time as RFC 3339 UTC text.
pub fn now_rfc3339() -> String {
  to_rfc3339(now_ms())
}
